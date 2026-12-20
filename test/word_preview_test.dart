import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:project/data/services/word_preview.dart';
import 'package:project/domain/models/lecture.dart';

void main() {
  late Directory dir;
  late Lecture book;
  late File pdf;
  late WordPreview previews;
  var calls = 0;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('word-preview-');
    book = Lecture(
      id: 7,
      name: 'كتاب.docx',
      fileType: 'docx',
      filePath: '${dir.path}/original.docx',
    );
    await File(book.filePath).writeAsString('original');
    pdf = await File(book.readerPath).writeAsString('previous');
    calls = 0;
    previews = WordPreview((source, output) async {
      calls++;
      await File(output).writeAsString('%PDF-1.7\n${'x' * 120}');
    });
  });
  tearDown(() => dir.delete(recursive: true));

  test('refresh once, keep the original and reuse the layout', () async {
    expect(await previews.needsUpgrade(book, bookmarked: false), isTrue);
    await Future.wait([
      previews.create(book.filePath),
      previews.create(book.filePath),
    ]);
    expect(calls, 1);
    expect(await pdf.readAsString(), startsWith('%PDF-'));
    expect(await File(book.filePath).readAsString(), 'original');
    expect(await previews.needsUpgrade(book, bookmarked: false), isFalse);
  });

  test('preserve page coordinates for bookmarks and ink', () async {
    expect(await previews.needsUpgrade(book, bookmarked: true), isFalse);
    await File('${dir.path}/quickstudy_notes/7_ink.json')
        .create(recursive: true);
    expect(await previews.needsUpgrade(book, bookmarked: false), isFalse);
  });

  test('an invalid export cannot overwrite a readable old copy', () async {
    final invalid = WordPreview((_, target) async {
      await File(target).writeAsString('broken');
    });
    await expectLater(invalid.create(book.filePath), throwsFormatException);
    expect(await pdf.readAsString(), 'previous');
    expect(await File('${book.filePath}.partial.pdf').exists(), isFalse);
    expect(await previews.needsUpgrade(book, bookmarked: false), isTrue);
  });
}
