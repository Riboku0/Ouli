import 'dart:io';
import 'dart:ui' as ui;

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:pdfrx/pdfrx.dart';
import 'package:project/data/services/file_storage_service.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('DOCX produces selectable pages and preserves the source', (
    tester,
  ) async {
    final temp = await Directory.systemTemp.createTemp('ouli_word_');
    final storage = FileStorageService();
    final source = File('${temp.path}/sample.docx');
    final archive = Archive()
      ..addFile(
        ArchiveFile.string('[Content_Types].xml', '''
<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">
<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>
<Default Extension="xml" ContentType="application/xml"/>
<Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/>
</Types>'''),
      )
      ..addFile(
        ArchiveFile.string('_rels/.rels', '''
<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="word/document.xml"/>
</Relationships>'''),
      )
      ..addFile(
        ArchiveFile.string('word/document.xml', '''
<w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">
<w:body>
<w:p><w:pPr><w:jc w:val="center"/></w:pPr>
<w:r><w:rPr><w:b/><w:color w:val="FF0000"/><w:sz w:val="48"/></w:rPr>
<w:t>Reading test</w:t></w:r></w:p>
<w:tbl><w:tblPr><w:tblW w:w="5000" w:type="pct"/></w:tblPr>
<w:tblGrid><w:gridCol w:w="4000"/><w:gridCol w:w="4000"/></w:tblGrid>
<w:tr><w:tc><w:tcPr><w:shd w:val="clear" w:fill="0000FF"/></w:tcPr>
<w:p><w:r><w:t>A</w:t></w:r></w:p></w:tc>
<w:tc><w:p><w:r><w:t>B</w:t></w:r></w:p></w:tc></w:tr></w:tbl>
<w:p><w:r><w:br w:type="page"/><w:t>مرحبا بالعالم</w:t></w:r></w:p>
<w:sectPr><w:pgSz w:w="15840" w:h="12240" w:orient="landscape"/>
<w:pgMar w:top="1000" w:bottom="1000" w:left="1200" w:right="1200"/></w:sectPr>
</w:body></w:document>'''),
      );
    final bytes = ZipEncoder().encode(archive);
    String? saved;
    try {
      await source.writeAsBytes(bytes);
      saved = await storage.copyIntoApp(source.path, 'sample.docx');
      expect(await File(saved).readAsBytes(), bytes);
      await pdfrxFlutterInitialize();
      final pdf = await PdfDocument.openFile('$saved.pdf');
      try {
        expect(pdf.pages.length, 2);
        final page = pdf.pages.first;
        expect(page.width, closeTo(792, 2));
        expect(page.height, closeTo(612, 2));
        final raster = (await page.render())!;
        try {
          final image = await raster.createImage();
          try {
            final pixels = (await image.toByteData(
              format: ui.ImageByteFormat.rawRgba,
            ))!;
            var red = 0;
            var blue = 0;
            for (var i = 0; i < pixels.lengthInBytes; i += 4) {
              final r = pixels.getUint8(i);
              final g = pixels.getUint8(i + 1);
              final b = pixels.getUint8(i + 2);
              if (r > 180 && g < 80 && b < 80) red++;
              if (b > 180 && r < 80 && g < 80) blue++;
            }
            expect(red, greaterThan(50), reason: 'Word heading color');
            expect(blue, greaterThan(500), reason: 'Word table cell fill');
          } finally {
            image.dispose();
          }
        } finally {
          raster.dispose();
        }
        final first = await pdf.pages.first.loadStructuredText();
        final last = await pdf.pages.last.loadStructuredText();
        expect(first.fullText, contains('Reading'));
        expect(last.fullText, matches(RegExp(r'[ء-ي]')));
      } finally {
        await pdf.dispose();
      }
    } finally {
      if (saved != null) await storage.deleteIfExists(saved);
      await temp.delete(recursive: true);
    }
    expect(await File('$saved.pdf').exists(), isFalse);
  });
}
