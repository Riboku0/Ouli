import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:archive/archive.dart';
import 'package:flutter/foundation.dart' show compute, debugPrint;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:pdfrx/pdfrx.dart';

class ThumbnailCache {
  ThumbnailCache({this.maxBytes = 8 * 1024 * 1024, this.maxEntries = 64});
  final int maxBytes;
  final int maxEntries;
  final Map<String, Uint8List> _entries = {};
  int _bytes = 0;

  Uint8List? operator [](String key) {
    final value = _entries.remove(key);
    if (value != null) _entries[key] = value;
    return value;
  }

  void operator []=(String key, Uint8List value) {
    remove(key);
    if (value.length > maxBytes || maxEntries <= 0) return;
    while (_entries.length >= maxEntries || _bytes + value.length > maxBytes) {
      remove(_entries.keys.first);
    }
    _entries[key] = value;
    _bytes += value.length;
  }

  void remove(String key) {
    _bytes -= _entries.remove(key)?.length ?? 0;
  }

  void clear() {
    _entries.clear();
    _bytes = 0;
  }
}

// معاينة الصفحة الأولى من ملفات PDF.
// تُرسم مرة واحدة بدقة منخفضة، ثم تُحفظ في الذاكرة وفي مجلد مؤقت،
// فلا تتكرر عملية الرسم عند التمرير أو عند فتح التطبيق مرة أخرى.
class ThumbnailService {
  ThumbnailService._();

  // نسخة واحدة مشتركة لكل التطبيق (لا تحتاج provider)
  static final ThumbnailService instance = ThumbnailService._();

  static const double _dpi = 56; // كافية لمعاينة صغيرة وخفيفة

  final _memory = ThumbnailCache();
  void clearMemory() => _memory.clear();
  final Map<String, Future<Uint8List?>> _inFlight = {};

  // طابور: صفحة واحدة تُرسم في كل مرة حتى لا تتجمد الواجهة
  Future<void> _queue = Future.value();

  // المعاينة إن كانت في الذاكرة الآن (بدون انتظار)، لتظهر فورًا بلا وميض
  Uint8List? peek(String pdfPath) => _memory[pdfPath];

  Future<Uint8List?> pdfFirstPage(String pdfPath) {
    final cached = _memory[pdfPath];
    if (cached != null) return Future.value(cached);

    // تنبيه: الدالة بأقواس {} حتى لا تُرجع شيئًا. لو كانت () => _inFlight.remove(...)
    // لأرجعت الطلب نفسه، و whenComplete تنتظر ما يُرجع، فيبقى الطلب ينتظر نفسه للأبد.
    return _inFlight[pdfPath] ??= _load(pdfPath).whenComplete(() {
      _inFlight.remove(pdfPath);
    });
  }

  Future<Uint8List?> epubCover(String epubPath) {
    final cached = _memory[epubPath];
    if (cached != null) return Future.value(cached);
    return _inFlight[epubPath] ??= _loadEpubCover(epubPath).whenComplete(() {
      _inFlight.remove(epubPath);
    });
  }

  Future<Uint8List?> _loadEpubCover(String epubPath) async {
    try {
      final result = _queue.then((_) => compute(_extractCover, epubPath));
      _queue = result.then((_) {}, onError: (_) {});
      final bytes = await result;
      if (bytes != null) _memory[epubPath] = bytes;
      return bytes;
    } catch (e) {
      debugPrint('[Thumbnail] EPUB cover failed: $e');
      return null;
    }
  }

  static Uint8List? _extractCover(String epubPath) {
    final input = InputFileStream(epubPath);
    try {
      final archive = ZipDecoder().decodeStream(input);
      final container = archive.findFile('META-INF/container.xml');
      if (container == null) return null;
      final containerXml = String.fromCharCodes(container.content as List<int>);
      final root = RegExp(r'''full-path\s*=\s*["']([^"']+)["']''')
          .firstMatch(containerXml)
          ?.group(1);
      if (root == null) return null;
      final opfFile = archive.findFile(root);
      if (opfFile == null) return null;
      final opf = String.fromCharCodes(opfFile.content as List<int>);
      final coverId = RegExp(
        r'''<meta\b[^>]*name\s*=\s*["']cover["'][^>]*content\s*=\s*["']([^"']+)["']''',
        caseSensitive: false,
      ).firstMatch(opf)?.group(1);
      final manifest = RegExp(
        r'''<item\b[^>]*>''',
        caseSensitive: false,
      ).allMatches(opf).map((m) => m.group(0)!).toList();
      String? href;
      for (final item in manifest) {
        final id = RegExp(r'''\bid\s*=\s*["']([^"']+)["']''')
            .firstMatch(item)
            ?.group(1);
        final properties = RegExp(r'''\bproperties\s*=\s*["']([^"']+)["']''')
            .firstMatch(item)
            ?.group(1);
        if ((coverId != null && id == coverId) ||
            (properties?.split(' ').contains('cover-image') ?? false)) {
          href = RegExp(r'''\bhref\s*=\s*["']([^"']+)["']''')
              .firstMatch(item)
              ?.group(1);
          if (href != null) break;
        }
      }
      if (href == null) return null;
      final coverPath = p
          .normalize(p.join(p.dirname(root), Uri.decodeComponent(href)))
          .replaceAll('\\', '/');
      final cover = archive.findFile(coverPath);
      if (cover == null || cover.size > 16 * 1024 * 1024) return null;
      final bytes = Uint8List.fromList(cover.content as List<int>);
      if (bytes.isEmpty) return null;
      return bytes;
    } finally {
      input.closeSync();
    }
  }

  Future<Uint8List?> _load(String pdfPath) async {
    final cacheFile = await _cacheFileFor(pdfPath);

    if (await cacheFile.exists()) {
      final bytes = await cacheFile.readAsBytes();
      if (_isPng(bytes)) {
        _memory[pdfPath] = bytes;
        return bytes;
      }
      // ملف مؤقت تالف (كتابة لم تكتمل): نحذفه ونرسم من جديد
      debugPrint('[Thumbnail] bad cache file, re-rendering: ${cacheFile.path}');
      try {
        await cacheFile.delete();
      } catch (_) {}
    }

    // حد زمني: رسم معلّق لا يوقف بقية المعاينات في الطابور
    final result = _queue.then(
      (_) => _render(pdfPath, cacheFile).timeout(
        const Duration(seconds: 20),
        onTimeout: () {
          debugPrint('[Thumbnail] timed out: $pdfPath');
          return null;
        },
      ),
    );
    _queue = result.then((_) {}, onError: (_) {});
    return result;
  }

  Future<Uint8List?> _render(String pdfPath, File cacheFile) async {
    try {
      final png = await _firstPagePng(pdfPath);
      if (png == null || !_isPng(png)) return null;
      _memory[pdfPath] = png;
      try {
        await cacheFile.parent.create(recursive: true);
        await cacheFile.writeAsBytes(png);
      } catch (_) {
        // التخزين المؤقت اختياري
      }
      return png;
    } catch (e, st) {
      // ملف تالف أو غير قابل للرسم: تظهر أيقونة بدل المعاينة
      debugPrint('[Thumbnail] render failed for $pdfPath: $e\n$st');
      return null;
    }
  }

  static Future<Uint8List?> _firstPagePng(String path) async {
    await pdfrxFlutterInitialize();
    final document = await PdfDocument.openFile(
      path,
      useProgressiveLoading: true,
    );
    try {
      if (document.pages.isEmpty) return null;
      final page = document.pages.first;
      final scale = math.min(
        _dpi / 72,
        720 / math.max(page.width, page.height),
      );
      final raster = await page.render(
        fullWidth: page.width * scale,
        fullHeight: page.height * scale,
        backgroundColor: 0xffffffff,
      );
      if (raster == null) return null;
      try {
        final image = await raster.createImage();
        try {
          final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
          return bytes == null ? null : Uint8List.sublistView(bytes);
        } finally {
          image.dispose();
        }
      } finally {
        raster.dispose();
      }
    } finally {
      await document.dispose();
    }
  }

  // معاينة لم تُفتح كصورة: نحذفها من الذاكرة والقرص لتُرسم من جديد
  Future<void> evict(String pdfPath) async {
    _memory.remove(pdfPath);
    try {
      final file = await _cacheFileFor(pdfPath);
      if (await file.exists()) await file.delete();
    } catch (_) {}
  }

  // توقيع PNG في أول 8 بايت
  static bool _isPng(Uint8List b) =>
      b.length > 64 &&
      b[0] == 0x89 &&
      b[1] == 0x50 &&
      b[2] == 0x4E &&
      b[3] == 0x47;

  Future<File> _cacheFileFor(String pdfPath) async {
    final temp = await getTemporaryDirectory();
    // أسماء الملفات المحفوظة فريدة (تبدأ بطابع زمني)
    final name = '${p.basenameWithoutExtension(pdfPath)}.png';
    return File(p.join(temp.path, 'quickstudy_thumbnails', name));
  }
}
