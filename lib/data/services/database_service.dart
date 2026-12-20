import 'package:path/path.dart';
import 'package:sqflite/sqflite.dart';

// الوصول المباشر إلى SQLite فقط (بدون منطق).
// نفس اسم قاعدة البيانات والجدول السابقين، فالملفات المحفوظة تبقى كما هي.
class DatabaseService {
  static const String _fileName = 'quickstudy.db';

  Future<Database>? _opening;

  Future<Database> _open() => _opening ??= _connect().catchError(
    (Object error, StackTrace stack) {
      _opening = null;
      Error.throwWithStackTrace(error, stack);
    },
  );

  Future<Database> _connect() async {
    final path = join(await getDatabasesPath(), _fileName);

    return openDatabase(
      path,
      // النسخة 2: المواد والشباتر. 3: مكان الملف (مكتبة / مذاكرة). 4: أيقونة المادة وصورة غلافها. 5: تصنيف الكتاب
      version: 5,
      onCreate: (db, version) async {
        await db.execute('''
          CREATE TABLE lectures (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            name TEXT NOT NULL,
            filePath TEXT NOT NULL,
            fileType TEXT NOT NULL,
            dateAdded TEXT NOT NULL,
            origin TEXT NOT NULL DEFAULT 'library',
            category TEXT
          )
        ''');
        await _createStudyTables(db);
      },
      onUpgrade: (db, oldVersion, newVersion) async {
        if (oldVersion < 2) await _createStudyTables(db);
        if (oldVersion < 3) {
          await db.execute(
            "ALTER TABLE lectures ADD COLUMN origin TEXT NOT NULL DEFAULT 'library'",
          );
          // ما كان في مادة يصير ملف مذاكرة، والباقي يبقى في المكتبة
          await db.execute(
            "UPDATE lectures SET origin = 'study' "
            "WHERE id IN (SELECT lectureId FROM chapters)",
          );
        }
        // جداول النسخة 2 الجديدة فيها العمودان أصلًا
        if (oldVersion >= 2 && oldVersion < 4) {
          await db.execute("ALTER TABLE subjects ADD COLUMN icon TEXT");
          await db.execute("ALTER TABLE subjects ADD COLUMN coverPath TEXT");
        }
        if (oldVersion < 5) {
          await db.execute('ALTER TABLE lectures ADD COLUMN category TEXT');
        }
      },
    );

  }

  // كل ملف PDF في مادة واحدة فقط (lectureId UNIQUE)
  static Future<void> _createStudyTables(Database db) async {
    await db.execute('''
      CREATE TABLE subjects (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        name TEXT NOT NULL,
        color INTEGER NOT NULL,
        icon TEXT,
        coverPath TEXT,
        createdAt TEXT NOT NULL
      )
    ''');
    await db.execute('''
      CREATE TABLE chapters (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        subjectId INTEGER NOT NULL,
        lectureId INTEGER NOT NULL UNIQUE,
        title TEXT,
        sortOrder INTEGER NOT NULL,
        createdAt TEXT NOT NULL
      )
    ''');
  }

  Future<List<Map<String, Object?>>> getLectures() async {
    final db = await _open();
    return db.query('lectures', orderBy: 'id DESC');
  }

  Future<int> insertLecture({
    required String name,
    required String filePath,
    required String fileType,
    required DateTime dateAdded,
    String origin = 'library',
    String? category,
    DatabaseExecutor? transaction,
  }) async {
    final db = transaction ?? await _open();

    return db.insert('lectures', {
      'name': name,
      'filePath': filePath,
      'fileType': fileType,
      'dateAdded': dateAdded.toIso8601String(),
      'origin': origin,
      'category': category,
    });
  }

  // تصنيف كتاب المكتبة (رواية، دراسة...) أو null بلا تصنيف
  Future<void> updateLectureCategory(int id, String? category) async {
    final db = await _open();
    await db.update(
      'lectures',
      {'category': category},
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  // حذف الملف يحذف شابتره أيضًا
  Future<void> deleteLecture(int id) async {
    final db = await _open();
    await db.transaction((txn) async {
      await txn.delete('chapters', where: 'lectureId = ?', whereArgs: [id]);
      await txn.delete('lectures', where: 'id = ?', whereArgs: [id]);
    });
  }

  // ---------------------------------------------------------------------------
  // المواد والشباتر
  // ---------------------------------------------------------------------------

  Future<List<Map<String, Object?>>> getSubjects() async {
    final db = await _open();
    return db.query('subjects', orderBy: 'id ASC');
  }

  Future<List<Map<String, Object?>>> getChapters() async {
    final db = await _open();
    return db.query(
      'chapters',
      orderBy: 'subjectId ASC, sortOrder ASC, id ASC',
    );
  }

  // color بقي في الجدول (0) ولم يعد يُستخدم في الواجهة
  Future<int> insertSubject({
    required String name,
    String? icon,
    String? coverPath,
    DatabaseExecutor? transaction,
  }) async {
    final db = transaction ?? await _open();
    return db.insert('subjects', {
      'name': name,
      'color': 0,
      'icon': icon,
      'coverPath': coverPath,
      'createdAt': DateTime.now().toIso8601String(),
    });
  }

  Future<void> updateSubject(
    int id, {
    required String name,
    String? icon,
    String? coverPath,
  }) async {
    final db = await _open();
    await db.update(
      'subjects',
      {'name': name, 'icon': icon, 'coverPath': coverPath},
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  // يحذف المادة وشباترها فقط، والملفات تبقى في المكتبة
  Future<void> deleteSubject(int id) async {
    final db = await _open();
    await db.transaction((txn) async {
      await txn.delete('chapters', where: 'subjectId = ?', whereArgs: [id]);
      await txn.delete('subjects', where: 'id = ?', whereArgs: [id]);
    });
  }

  Future<void> insertChapters(
    int subjectId,
    List<int> lectureIds,
    int firstOrder,
  ) async {
    final db = await _open();
    final now = DateTime.now().toIso8601String();
    await db.transaction((txn) async {
      for (final (i, lectureId) in lectureIds.indexed) {
        await txn.insert(
          'chapters',
          {
            'subjectId': subjectId,
            'lectureId': lectureId,
            'sortOrder': firstOrder + i,
            'createdAt': now,
          },
          // ملف موجود في مادة أخرى لا يُضاف مرتين
          conflictAlgorithm: ConflictAlgorithm.ignore,
        );
      }
    });
  }

  Future<int> insertPdfChapter({
    required String name,
    required String filePath,
    required DateTime dateAdded,
    int? subjectId,
    String? subjectName,
    String? icon,
    String? coverPath,
  }) async {
    final db = await _open();
    return db.transaction((txn) async {
      final target =
          subjectId ??
          await insertSubject(
            name: subjectName!,
            icon: icon,
            coverPath: coverPath,
            transaction: txn,
          );
      if (subjectId != null) {
        final rows = await txn.query(
          'subjects',
          columns: ['id'],
          where: 'id = ?',
          whereArgs: [target],
          limit: 1,
        );
        if (rows.isEmpty) throw StateError('Subject no longer exists');
      }
      final order = await txn.rawQuery(
        'SELECT MAX(sortOrder) AS lastOrder FROM chapters WHERE subjectId = ?',
        [target],
      );
      final lecture = await insertLecture(
        name: name,
        filePath: filePath,
        fileType: name.split('.').last.toLowerCase(),
        dateAdded: dateAdded,
        origin: 'study',
        transaction: txn,
      );
      await txn.insert('chapters', {
        'subjectId': target,
        'lectureId': lecture,
        'sortOrder': ((order.single['lastOrder'] as int?) ?? -1) + 1,
        'createdAt': dateAdded.toIso8601String(),
      });
      return lecture;
    });
  }

  Future<void> renameChapter(int id, String? title) async {
    final db = await _open();
    await db.update(
      'chapters',
      {'title': title},
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  Future<void> deleteChapter(int id) async {
    final db = await _open();
    await db.delete('chapters', where: 'id = ?', whereArgs: [id]);
  }

  Future<void> reorderChapters(List<int> orderedIds) async {
    final db = await _open();
    await db.transaction((txn) async {
      for (final (i, id) in orderedIds.indexed) {
        await txn.update(
          'chapters',
          {'sortOrder': i},
          where: 'id = ?',
          whereArgs: [id],
        );
      }
    });
  }
}
