import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:pdfrx/pdfrx.dart';
import 'package:project/data/services/file_storage_service.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'PowerPoint follows relationship order and preserves the source',
    (tester) async {
      final temp = await Directory.systemTemp.createTemp('ouli_slides_');
      final storage = FileStorageService();
      const rel =
          'http://schemas.openxmlformats.org/officeDocument/2006/relationships';
      const ns = 'http://schemas.openxmlformats.org/presentationml/2006/main';
      final archive = Archive();
      void part(String name, String body) {
        archive.addFile(ArchiveFile.string('ppt/$name', body));
      }

      part('presentation.xml', '''
<p:presentation xmlns:p="$ns" xmlns:r="$rel">
<p:sldIdLst><p:sldId r:id="second" id="256"/><p:sldId id="257" r:id="first"/></p:sldIdLst>
<p:sldSz cx="12192000" cy="6858000"/></p:presentation>''');
      part('_rels/presentation.xml.rels', '''
<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
<Relationship Type="$rel/slide" Id="first" Target="slides/slide1.xml"/>
<Relationship Type="$rel/slide" Id="second" Target="slides/slide2.xml"/>
</Relationships>''');
      for (final i in [1, 2]) {
        part('slides/slide$i.xml', '''
<p:sld xmlns:p="$ns" xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main">
<p:cSld><p:spTree><p:sp><p:spPr><a:xfrm>
<a:off x="200000" y="200000"/><a:ext cx="6000000" cy="1000000"/>
</a:xfrm></p:spPr><p:txBody><a:bodyPr/><a:p><a:r>
<a:t>${i == 2 ? 'Welcome' : 'مرحبا'}</a:t></a:r></a:p></p:txBody>
</p:sp></p:spTree></p:cSld></p:sld>''');
      }
      final bytes = ZipEncoder().encode(archive);
      final source = File('${temp.path}/slides.PPTX');
      String? saved;
      try {
        await source.writeAsBytes(bytes);
        saved = await storage.copyIntoApp(source.path, 'slides.PPTX');
        expect(await File(saved).readAsBytes(), bytes);
        await pdfrxFlutterInitialize();
        final pdf = await PdfDocument.openFile('$saved.pdf');
        try {
          expect(pdf.pages.length, 2);
          expect(pdf.pages.first.width, closeTo(960, 1));
          expect(pdf.pages.first.height, closeTo(540, 1));
          final first = await pdf.pages.first.loadStructuredText();
          final last = await pdf.pages.last.loadStructuredText();
          expect(first.fullText, contains('Welcome'));
          expect(last.fullText, matches(RegExp(r'[ء-ي]')));
        } finally {
          await pdf.dispose();
        }
      } finally {
        if (saved != null) await storage.deleteIfExists(saved);
        await temp.delete(recursive: true);
      }
      expect(await File('$saved.pdf').exists(), isFalse);
    },
  );
}
