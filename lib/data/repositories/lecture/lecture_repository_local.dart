import '../../../domain/models/lecture.dart';
import '../../../utils/result.dart';
import '../../services/database_service.dart';
import '../../services/file_picker_service.dart';
import '../../services/file_storage_service.dart';
import 'lecture_repository.dart';

// تخزين محلي: SQLite للمعلومات + مجلد التطبيق للملفات
class LocalLectureRepository extends LectureRepository {
  LocalLectureRepository({
    required DatabaseService database,
    required FileStorageService storage,
  }) : _database = database,
       _storage = storage;

  final DatabaseService _database;
  final FileStorageService _storage;

  List<Lecture> _lectures = const [];
  bool _loaded = false;
  Future<Result<void>>? _loading;

  @override
  List<Lecture> get lectures => _lectures;

  @override
  bool get isLoaded => _loaded;

  @override
  Future<Result<void>> load() =>
      _loading ??= _readAll().whenComplete(() => _loading = null);

  Future<Result<void>> _readAll() async {
    try {
      final rows = await _database.getLectures();

      // Bound pending filesystem requests even for very large libraries.
      final items = rows.map(Lecture.fromMap).toList(growable: false);
      var next = 0;
      Future<void> inspect() async {
        while (next < items.length) {
          final index = next++;
          final lecture = items[index];
          final size = await _storage.fileSizeIfPresent(lecture.filePath);
          items[index] = lecture.copyWith(exists: size != null, size: size);
        }
      }

      await Future.wait([
        for (var i = 0; i < 8 && i < items.length; i++) inspect(),
      ]);

      _lectures = List.unmodifiable(items);
      _loaded = true;
      notifyListeners();

      return const Result.ok(null);
    } catch (e) {
      return Result.error(asException(e));
    }
  }

  @override
  Future<Result<void>> recordImported(List<Lecture> added) async {
    if (_loading != null) await _loading;
    if (!_loaded) return load();
    if (added.isEmpty) return const Result.ok(null);
    // SQLite returns descending IDs. Normally a batch only needs prepending.
    if (_lectures.isEmpty || added.first.id > _lectures.first.id) {
      _lectures = List.unmodifiable([...added.reversed, ..._lectures]);
    } else {
      final rows = {
        for (final item in added.followedBy(_lectures)) item.id: item,
      };
      _lectures = List.unmodifiable(
        rows.values.toList()..sort((a, b) => b.id.compareTo(a.id)),
      );
    }
    notifyListeners();
    return const Result.ok(null);
  }

  @override
  Future<Result<ImportSummary>> importFiles(
    List<SelectedFile> files, {
    LectureOrigin origin = LectureOrigin.library,
    List<int>? ids,
    String? category,
  }) async {
    final added = <Lecture>[];
    var skipped = 0;

    try {
      for (final file in files) {
        final path = file.path;
        final ext = file.name.split('.').last.toLowerCase();

        if (path == null ||
            !FilePickerService.allowedExtensions.contains(ext)) {
          skipped++;
          continue;
        }

        // نفس الاسم ونفس الحجم = ملف مكرر
        final size = await _storage.fileSizeIfPresent(path);
        if (size == null ||
            _lectures
                .followedBy(added)
                .any(
                  (l) =>
                      l.exists &&
                      l.origin == origin &&
                      l.name == file.name &&
                      l.size == size,
                )) {
          skipped++;
          continue;
        }

        final savedPath = await _storage.copyIntoApp(path, file.name);

        try {
          final date = DateTime.now();
          final id = await _database.insertLecture(
            name: file.name,
            filePath: savedPath,
            fileType: ext,
            dateAdded: date,
            origin: origin.name,
            category: category,
          );
          ids?.add(id);
          added.add(
            Lecture(
              id: id,
              name: file.name,
              filePath: savedPath,
              fileType: ext,
              dateAdded: date,
              origin: origin,
              category: category,
              size: size,
            ),
          );
        } catch (_) {
          // لا نترك نسخة يتيمة إذا فشل الحفظ في قاعدة البيانات
          await _storage.deleteIfExists(savedPath);
          rethrow;
        }
      }

      final reload = await recordImported(added);
      if (reload is Err<void>) return Result.error(reload.error);

      return Result.ok(ImportSummary(added: added.length, skipped: skipped));
    } catch (e) {
      if (added.isNotEmpty) await load();
      return Result.error(asException(e));
    }
  }

  @override
  Future<Result<void>> setCategory(Lecture lecture, String? category) async {
    try {
      await _database.updateLectureCategory(lecture.id, category);
      _lectures = List.unmodifiable([
        for (final l in _lectures)
          l.id == lecture.id ? l.withCategory(category) : l,
      ]);
      notifyListeners();
      return const Result.ok(null);
    } catch (e) {
      return Result.error(asException(e));
    }
  }

  @override
  Future<Result<void>> delete(Lecture lecture) async {
    try {
      await _database.deleteLecture(lecture.id);
      await _storage.deleteLectureData(
        lectureId: lecture.id,
        filePath: lecture.filePath,
      );

      _lectures = List.unmodifiable(_lectures.where((l) => l.id != lecture.id));
      notifyListeners();

      return const Result.ok(null);
    } catch (e) {
      return Result.error(asException(e));
    }
  }
}
