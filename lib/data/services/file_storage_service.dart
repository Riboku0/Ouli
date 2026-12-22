import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'word_preview.dart';

// كل التعامل مع ملفات مجلد التطبيق في مكان واحد.
class FileStorageService {
  static final previews = WordPreview((source, output) async {
    await const MethodChannel('ouli/pdf_open')
        .invokeMethod<void>('renderOffice', {'path': source, 'output': output});
  });

  Future<Directory> _documents() => getApplicationDocumentsDirectory();

  // نسخ ملف من الهاتف إلى مجلد التطبيق (الأصل لا يتغير)
  Future<String> copyIntoApp(String sourcePath, String fileName) async {
    final directory = await _documents();
    final savedName =
        '${DateTime.now().microsecondsSinceEpoch}_${p.basename(fileName)}';
    final savedPath = p.join(directory.path, savedName);

    try {
      await File(sourcePath).copy(savedPath);
      if (_needsPreview(savedPath)) {
        await previews.create(savedPath);
      }
      return savedPath;
    } catch (_) {
      await deleteIfExists(savedPath);
      rethrow;
    }
  }

  bool _needsPreview(String path) => const {
    '.doc',
    '.docx',
    '.pptx',
    '.ppsx',
  }.contains(p.extension(path).toLowerCase());

  Future<bool> exists(String path) => File(path).exists();

  Future<int?> fileSizeIfPresent(String path) async {
    final stat = await FileStat.stat(path);
    return stat.type == FileSystemEntityType.file ? stat.size : null;
  }

  Future<int> sizeOf(String path) => File(path).length();

  Future<void> deleteIfExists(String path) async {
    if (_needsPreview(path)) {
      await deleteIfExists('$path.pdf');
      await deleteIfExists(WordPreview.marker(path));
      await deleteIfExists('$path.partial.pdf');
    }
    final file = File(path);
    if (await file.exists()) await file.delete();
  }

  // حذف نسخة الملف + ملاحظاته وتحديداته (العارض) + نصه المعدّل (المحرر)
  Future<void> deleteLectureData({
    required int lectureId,
    required String filePath,
  }) async {
    final directory = await _documents();

    await deleteIfExists(filePath);
    await deleteIfExists(
      p.join(directory.path, 'quickstudy_notes', '${lectureId}_notes.json'),
    );
    await deleteIfExists(
      p.join(directory.path, 'quickstudy_notes', '${lectureId}_marks.json'),
    );
    // الرسم الحر (العارض الجديد)
    await deleteIfExists(
      p.join(directory.path, 'quickstudy_notes', '${lectureId}_ink.json'),
    );
    // المذكرات (بطاقات الكتابة والرسم)
    await deleteIfExists(
      p.join(directory.path, 'quickstudy_notes', '${lectureId}_cards.json'),
    );
    // مرفقات الصفحات (صوت وصورة): قائمتها وملفاتها
    await deleteIfExists(
      p.join(
        directory.path,
        'quickstudy_notes',
        '${lectureId}_attachments.json',
      ),
    );
    final attachments = Directory(
      p.join(directory.path, 'quickstudy_notes', 'attachments', '$lectureId'),
    );
    if (await attachments.exists()) await attachments.delete(recursive: true);
    await deleteIfExists(
      p.join(directory.path, 'quickstudy_edits', '${lectureId}_edited.txt'),
    );
    // نتائج التعرف الضوئي للصفحات
    final ocr = Directory(
      p.join(directory.path, 'quickstudy_ocr', '$lectureId'),
    );
    if (await ocr.exists()) await ocr.delete(recursive: true);
  }
}
