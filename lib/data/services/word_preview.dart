import 'dart:io';

import 'package:path/path.dart' as p;

import '../../domain/models/lecture.dart';

typedef RenderWord = Future<void> Function(String source, String output);

/// Keep page coordinates stable once a user has annotated a preview.
class WordPreview {
  WordPreview(this.render);

  final RenderWord render;
  final _pending = <String, Future<void>>{};

  static String marker(String source) => '$source.layout-v2';

  Future<void> create(String source) => _pending.putIfAbsent(
    source,
    () => _write(source).whenComplete(() {
      _pending.remove(source);
    }),
  );

  Future<void> _write(String source) async {
    final target = '$source.pdf';
    final temp = File('$source.partial.pdf');
    try {
      await render(source, temp.path);
      final header = await temp.open();
      try {
        if (String.fromCharCodes(await header.read(5)) != '%PDF-' ||
            await header.length() < 100) {
          throw const FormatException('Invalid Office preview');
        }
      } finally {
        await header.close();
      }
      if (!await File(source).exists()) throw StateError('Source removed');
      await temp.rename(target);
      await File(marker(source)).create();
    } finally {
      if (await temp.exists()) await temp.delete();
    }
  }

  Future<bool> needsUpgrade(Lecture book, {required bool bookmarked}) async {
    if (!book.needsPreview ||
        bookmarked ||
        await File(marker(book.filePath)).exists()) {
      return false;
    }
    final dir = File(book.filePath).parent.path;
    for (final kind in ['notes', 'marks', 'ink', 'cards', 'attachments']) {
      final path = p.join(dir, 'quickstudy_notes', '${book.id}_$kind.json');
      if (await File(path).exists()) return false;
    }
    return true;
  }
}
