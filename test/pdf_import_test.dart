import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:project/data/repositories/lecture/lecture_repository_local.dart';
import 'package:project/data/repositories/subjects/subject_repository.dart';
import 'package:project/data/services/database_service.dart';
import 'package:project/data/services/file_picker_service.dart';
import 'package:project/data/services/file_storage_service.dart';
import 'package:project/ui/incoming_pdf/view_models/pdf_destination_view_model.dart';
import 'package:project/ui/incoming_pdf/widgets/pdf_destination_screen.dart';
import 'package:project/utils/result.dart';
import 'package:sqflite/sqflite.dart';

class _Database extends DatabaseService {
  int reads = 0;
  int next = 100;

  @override
  Future<List<Map<String, Object?>>> getLectures() async {
    reads++;
    return [
      for (var i = 100; i > 0; i--)
        {
          'id': i,
          'name': 'book$i.pdf',
          'filePath': 'book$i',
          'fileType': 'pdf',
        },
    ];
  }

  @override
  Future<List<Map<String, Object?>>> getSubjects() async => [
    for (var i = 1; i <= 500; i++) {'id': i, 'name': 'Course $i'},
  ];

  @override
  Future<List<Map<String, Object?>>> getChapters() async => [];

  @override
  Future<int> insertLecture({
    required String name,
    required String filePath,
    required String fileType,
    required DateTime dateAdded,
    String origin = 'library',
    String? category,
    DatabaseExecutor? transaction,
  }) async => ++next;

  @override
  Future<int> insertPdfChapter({
    required String name,
    required String filePath,
    required DateTime dateAdded,
    int? subjectId,
    String? subjectName,
    String? icon,
    String? coverPath,
  }) async => ++next;
}

class _Storage extends FileStorageService {
  int checks = 0;
  int active = 0;
  int peak = 0;
  @override
  Future<int?> fileSizeIfPresent(String path) async {
    checks++;
    active++;
    if (active > peak) peak = active;
    await Future<void>.value();
    active--;
    return path == 'book1' ? null : 128;
  }

  @override
  Future<int> sizeOf(String path) async => 128;

  @override
  Future<String> copyIntoApp(String sourcePath, String fileName) async =>
      'saved/$fileName';
}

void main() {
  late _Database db;
  late _Storage storage;
  late LocalLectureRepository books;
  late SubjectRepository subjects;
  const file = SelectedFile(name: 'chapter.pdf', path: 'incoming');
  setUp(() {
    db = _Database();
    storage = _Storage();
    books = LocalLectureRepository(database: db, storage: storage);
    subjects = SubjectRepository(
      database: db,
      storage: storage,
      lectures: books,
    );
  });

  for (final ext in ['doc', 'docx', 'pptx', 'ppsx']) {
    test('Office $ext uses the PDF reader in both destinations', () async {
      final word = SelectedFile(name: 'درس.${ext.toUpperCase()}', path: 'word');
      expect(FilePickerService.books, contains(ext));
      await books.load();
      await books.importFiles([word], category: 'كتب');
      final book = books.lectures.first;
      expect(book.category, 'كتب');
      expect(book.isStudy, isFalse);
      expect(book.fileType, ext);
      expect(book.usesPdfReader && book.isBook, isTrue);
      expect(book.readerPath, '${book.filePath}.pdf');
      await books.importFiles([word]);
      expect(books.lectures.length, 101);
      await subjects.importExternalPdf(word, subjectId: 1);
      final chapter = books.lectures.first;
      expect(chapter.isStudy, isTrue);
      expect(chapter.fileType, ext);
      expect(chapter.readerPath, 'saved/${word.name}.pdf');
      expect(chapter.id, isNot(book.id));
    });
  }

  test(
    'Concurrent loads share one scan and imports only inspect incoming files',
    () async {
      await Future.wait([books.load(), books.load()]);
      expect(storage.checks, 100);
      expect(storage.peak, inInclusiveRange(1, 8));
      expect(books.lectures.last.exists, isFalse);
      var updates = 0;
      books.addListener(() => updates++);
      await books.importFiles([
        file,
        file,
        const SelectedFile(name: 'second.pdf', path: 'other'),
      ]);
      expect(books.lectures.take(3).map((e) => e.id), [102, 101, 100]);
      await books.importFiles([file]);
      expect(updates, 1);
      expect(storage.checks, 104);
      expect(db.reads, 1);
    },
  );

  testWidgets('Study builds visible subjects and saves without rescanning', (
    tester,
  ) async {
    final model = PdfDestinationViewModel(
      staged: Future.value(const Result.ok(file)),
      subjects: subjects,
      lectures: books,
    );
    final navigator = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      MaterialApp(navigatorKey: navigator, home: const SizedBox()),
    );
    final saved = navigator.currentState!.push(
      MaterialPageRoute<Object>(
        builder: (_) => PdfDestinationScreen(
          name: 'A long document title for layout checks.pdf',
          viewModel: model,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Study'));
    await tester.tap(find.text('Study'));
    await tester.pumpAndSettle();
    expect(find.text('Course 1'), findsOneWidget);
    expect(find.text('Course 500'), findsNothing);
    await tester.ensureVisible(find.text('Course 1'));
    await tester.tap(find.text('Course 1'));
    await tester.pumpAndSettle();
    expect(await saved, same(books.lectures.first));
    expect(books.lectures.first.isStudy, isTrue);
    expect(books.lectures.first.name, file.name);
    expect(db.reads, 1);
    expect(storage.checks, 100);
  });

  testWidgets('Destination choices remain reachable across window sizes', (
    tester,
  ) async {
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final model = PdfDestinationViewModel(
      staged: Future.value(const Result.ok(file)),
      subjects: subjects,
      lectures: books,
    );
    for (final size in const [
      Size(320, 568),
      Size(720, 320),
      Size(1024, 768),
    ]) {
      await tester.binding.setSurfaceSize(size);
      await tester.pumpWidget(
        MaterialApp(
          home: Directionality(
            textDirection: TextDirection.rtl,
            child: PdfDestinationScreen(
              name: 'ملف طويل للاختبار.pdf',
              viewModel: model,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Study'));
      await tester.pumpAndSettle();
      expect(find.text('Study').hitTestable(), findsOneWidget);
      expect(find.text('Library').hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
    }
  });
}
