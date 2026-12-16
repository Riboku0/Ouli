import '../../../data/repositories/lecture/lecture_repository.dart';
import '../../../data/repositories/subjects/subject_repository.dart';
import '../../../data/services/file_picker_service.dart';
import '../../../domain/models/lecture.dart';
import '../../../domain/models/subject.dart';
import '../../../utils/result.dart';

class PdfDestinationViewModel {
  const PdfDestinationViewModel({
    required this.staged,
    required this.subjects,
    required this.lectures,
  });

  final Future<Result<SelectedFile>> staged;
  final SubjectRepository subjects;
  final LectureRepository lectures;

  Future<Result<Lecture>> saveToStudy({
    int? subjectId,
    SubjectDraft? newSubject,
  }) async {
    final result = await staged;
    if (result is Err<SelectedFile>) return Result.error(result.error);
    if (!lectures.isLoaded) {
      final loaded = await lectures.load();
      if (loaded is Err<void>) return Result.error(loaded.error);
    }
    return subjects.importExternalPdf(
      (result as Ok<SelectedFile>).value,
      subjectId: subjectId,
      newSubject: newSubject,
    );
  }
}
