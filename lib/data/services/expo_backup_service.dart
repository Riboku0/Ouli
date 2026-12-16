import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:archive/archive_io.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'database_service.dart';

class ExpoBackupService {
  const ExpoBackupService(this.database);

  final DatabaseService database;

  Future<File> export({
    Directory? documentsDirectory,
    Directory? temporaryDirectory,
  }) async {
    final documents =
        documentsDirectory ?? await getApplicationDocumentsDirectory();
    final target = temporaryDirectory ?? await getTemporaryDirectory();
    final identity = File(p.join(documents.path, 'quickstudy_transfer_id'));
    if (!await identity.exists()) {
      final random = Random.secure();
      final id = List.generate(24, (_) => random.nextInt(256));
      await identity.writeAsString(base64UrlEncode(id), flush: true);
    }

    final subjects = await database.getSubjects();
    final chapters = await database.getChapters();
    final lectures = await database.getLectures();
    final files = <({String entry, File file})>[];
    String? include(String? path) {
      if (path == null || path.isEmpty) return null;
      final file = File(path);
      if (!file.existsSync()) return null;
      final entry = 'files/${files.length}';
      files.add((entry: entry, file: file));
      return entry;
    }

    const stateFiles = <String>[
      'quickstudy_settings.json',
      'quickstudy_progress.json',
      'quickstudy_reader.json',
      'quickstudy_bookmarks.json',
      'quickstudy_stats.json',
      'quickstudy_epub.json',
      'quickstudy_epub_annotations.json',
    ];
    final state = <String, String>{};
    for (final name in stateFiles) {
      final file = File(p.join(documents.path, name));
      if (await file.exists()) state[name] = await file.readAsString();
    }

    final books = <Map<String, Object?>>[];
    for (final lecture in lectures) {
      final id = lecture['id'] as int;
      final annotations = <String, String>{};
      for (final kind in ['notes', 'marks', 'ink', 'cards', 'attachments']) {
        final file = File(
          p.join(documents.path, 'quickstudy_notes', '${id}_$kind.json'),
        );
        if (await file.exists()) annotations[kind] = await file.readAsString();
      }
      final attachments = <String, String>{};
      final attachmentFolder = Directory(
        p.join(documents.path, 'quickstudy_notes', 'attachments', '$id'),
      );
      if (await attachmentFolder.exists()) {
        await for (final entity in attachmentFolder.list(followLinks: false)) {
          if (entity is File) {
            final entry = include(entity.path);
            if (entry != null) attachments[p.basename(entity.path)] = entry;
          }
        }
      }
      books.add({
        'id': id,
        'name': lecture['name'],
        'fileType': lecture['fileType'],
        'category': lecture['category'],
        'entry': include(lecture['filePath'] as String?),
        'annotations': annotations,
        'attachments': attachments,
        'edited': include(
          p.join(documents.path, 'quickstudy_edits', '${id}_edited.txt'),
        ),
      });
    }

    final manifest = <String, Object?>{
      'format': 'quickstudy-transfer',
      'version': 1,
      'source': (await identity.readAsString()).trim(),
      'createdAt': DateTime.now().toUtc().toIso8601String(),
      'subjects': [
        for (final subject in subjects)
          {
            'id': subject['id'],
            'name': subject['name'],
            'icon': subject['icon'],
            'cover': include(subject['coverPath'] as String?),
          },
      ],
      'chapters': chapters,
      'books': books,
      'state': state,
    };

    final file = File(
      p.join(
        target.path,
        'QuickStudy-${DateTime.now().millisecondsSinceEpoch}.zip',
      ),
    );
    final encoder = ZipFileEncoder()..create(file.path);
    try {
      encoder.addArchiveFile(
        ArchiveFile.string('quickstudy.json', jsonEncode(manifest)),
      );
      for (final part in files) {
        await encoder.addFile(part.file, part.entry, ZipFileEncoder.store);
      }
    } catch (_) {
      await encoder.close();
      if (await file.exists()) await file.delete();
      rethrow;
    }
    await encoder.close();
    return file;
  }
}
