import 'dart:io';

import 'package:flutter/foundation.dart';

import '../../../data/repositories/lecture/lecture_repository.dart';
import '../../../data/repositories/settings/settings_repository.dart';
import '../../../data/services/file_picker_service.dart';
import '../../../domain/models/lecture.dart';
import '../../../utils/command.dart';
import '../../../utils/result.dart';
import 'home_view_model.dart';

// نتيجة الحفظ (الواجهة تحوّلها لرسالة)
enum AddBookOutcome { added, duplicate, needsFile, needsName }

// نموذج إضافة كتاب للمكتبة: الملف، الاسم (يبدأ باسم الملف)، والتصنيف.
class AddBookViewModel extends ChangeNotifier {
  AddBookViewModel({
    required LectureRepository lectures,
    required FilePickerService picker,
    required SettingsRepository settings,
    String? initialCategory,
    SelectedFile? initialFile,
  }) : _lectures = lectures,
       _picker = picker,
       _settings = settings,
       _category = initialCategory,
       _file = initialFile {
    _name = suggestedName;
    pickFile = Command0<void>(_pickFile);
    save = Command0<AddBookOutcome>(_save);
    _settings.addListener(notifyListeners);
  }

  final LectureRepository _lectures;
  final FilePickerService _picker;
  final SettingsRepository _settings;

  late final Command0<void> pickFile;
  late final Command0<AddBookOutcome> save;

  SelectedFile? _file;
  String _name = '';
  String? _category;
  Lecture? savedLecture;

  SelectedFile? get file => _file;
  String get name => _name;
  String? get category => _category;

  // الاسم المقترح بعد اختيار الملف (الواجهة تضعه في الحقل)
  String get suggestedName {
    final n = _file?.name ?? '';
    final dot = n.lastIndexOf('.');
    return dot > 0 ? n.substring(0, dot) : n;
  }

  List<String> get categories => [
    ...HomeViewModel.categories,
    ..._settings.bookCategories,
  ];

  void setName(String value) => _name = value;

  void setCategory(String? value) {
    if (value == _category) return;
    _category = value;
    notifyListeners();
  }

  // يضيف التصنيف ويختاره مباشرة
  Future<void> addCategory(String name) async {
    final added = await _settings.addBookCategory(
      name,
      taken: HomeViewModel.categories,
    );
    if (added != null) setCategory(added);
  }

  Future<Result<void>> _pickFile() async {
    try {
      final picked = await _picker.pickLectureFiles(
        extensions: FilePickerService.books,
      );
      if (picked.isEmpty) return const Result.ok(null);
      _file = picked.first;
      _name = suggestedName;
      notifyListeners();
      return const Result.ok(null);
    } catch (e) {
      return Result.error(asException(e));
    }
  }

  Future<Result<AddBookOutcome>> _save() async {
    final file = _file;
    if (file == null) return const Result.ok(AddBookOutcome.needsFile);

    // أحرف لا يقبلها اسم ملف
    final clean = _name.replaceAll(RegExp(r'[\\/:*?"<>|]'), ' ').trim();
    if (clean.isEmpty) return const Result.ok(AddBookOutcome.needsName);

    final ext = file.name.split('.').last.toLowerCase();
    final ids = <int>[];
    final filename = '$clean.$ext';
    if (!_lectures.isLoaded) {
      final loaded = await _lectures.load();
      if (loaded is Err<void>) return Result.error(loaded.error);
    }
    final result = await _lectures.importFiles(
      [SelectedFile(name: filename, path: file.path)],
      ids: ids,
      category: _category,
    );

    switch (result) {
      case Err(:final error):
        return Result.error(error);
      case Ok():
        if (ids.isEmpty) {
          final path = file.path;
          if (path != null) {
            try {
              final size = await File(path).length();
              for (final lecture in _lectures.lectures) {
                if (lecture.exists &&
                    !lecture.isStudy &&
                    lecture.name == filename &&
                    lecture.size == size) {
                  savedLecture = lecture;
                  break;
                }
              }
            } catch (error) {
              return Result.error(asException(error));
            }
          }
          return const Result.ok(AddBookOutcome.duplicate);
        }
    }

    savedLecture = _lectures.lectures
        .where((l) => l.id == ids.first)
        .firstOrNull;
    return const Result.ok(AddBookOutcome.added);
  }

  @override
  void dispose() {
    _settings.removeListener(notifyListeners);
    pickFile.dispose();
    save.dispose();
    super.dispose();
  }
}
