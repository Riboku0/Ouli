import 'dart:io';
import 'dart:ui' as ui;

import 'package:archive/archive.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:project/data/services/thumbnail_service.dart';
import 'package:project/data/services/epub_metadata_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final service = ThumbnailService.instance;
  late Directory sandbox;
  const channel = MethodChannel('plugins.flutter.io/path_provider');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  setUp(() async {
    sandbox = await Directory.systemTemp.createTemp('ouli-preview-');
    messenger.setMockMethodCallHandler(channel, (_) async => sandbox.path);
  });
  tearDown(() async {
    messenger.setMockMethodCallHandler(channel, null);
    service.clearMemory();
    await sandbox.delete(recursive: true);
  });

  test(
    'A large PDF page renders within 720 pixels and reuses the disk cache',
    () async {
      final pdf = pw.Document();
      pdf.addPage(
        pw.Page(
          pageFormat: const PdfPageFormat(1800, 2400),
          build: (_) => pw.Container(color: PdfColors.blue),
        ),
      );
      final file = File('${sandbox.path}/large.pdf');
      await file.writeAsBytes(await pdf.save());
      final request = service.pdfFirstPage(file.path);
      expect(service.pdfFirstPage(file.path), same(request));
      final bytes = await request;
      expect(bytes, isNotNull);
      final codec = await ui.instantiateImageCodec(bytes!);
      final frame = await codec.getNextFrame();
      expect(frame.image.height, 720);
      expect(frame.image.width, 540);
      frame.image.dispose();
      codec.dispose();
      service.clearMemory();
      await file.delete();
      expect(await service.pdfFirstPage(file.path), bytes);
    },
  );

  test('EPUB reads the referenced cover from a nested folder', () async {
    final archive = Archive()
      ..addFile(
        ArchiveFile.string(
          'META-INF/container.xml',
          '<rootfile full-path="OPS/main.opf"/>',
        ),
      )
      ..addFile(
        ArchiveFile.string(
          'OPS/main.opf',
          '<dc:language>ar</dc:language><item id="cover" properties="cover-image" href="img/cover.png"/>',
        ),
      )
      ..addFile(ArchiveFile.bytes('OPS/img/cover.png', [10, 20, 30]));
    final file = File('${sandbox.path}/book.epub');
    await file.writeAsBytes(ZipEncoder().encode(archive));
    expect(await service.epubCover(file.path), [10, 20, 30]);
    expect((await EpubMetadataService.read(file.path)).direction, 'rtl');
  });
}
