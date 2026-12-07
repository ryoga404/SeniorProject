import '../features/subject/subject.dart';
import '../features/subject/subject_repository.dart';
import 'api_client.dart';

/// AWS HTTP API を使う [SubjectRepository] 実装。
class ApiSubjectRepository implements SubjectRepository {
  ApiSubjectRepository(this._client);

  final ApiClient _client;

  Never _rethrowSubject(ApiException e) {
    switch (e.code) {
      case 'DUPLICATE_SUBJECT':
        throw DuplicateSubjectException(
          (e.details['subjectId'] as String?) ?? '',
        );
      case 'SUBJECT_NOT_FOUND':
        throw SubjectNotFoundException(
          (e.details['subjectId'] as String?) ?? '',
        );
      default:
        throw SubjectRepositoryException(e.message);
    }
  }

  @override
  Future<List<Subject>> search(SubjectQuery query) async {
    try {
      final data = await _client.getJson('/subjects');
      final list = data['subjects'] as List<dynamic>? ?? const [];
      final results = [
        for (final item in list.cast<Map<String, dynamic>>()) _parse(item),
      ].where(query.matches).toList()
        ..sort(_compare);
      return results;
    } on ApiException catch (e) {
      _rethrowSubject(e);
    }
  }

  @override
  Future<Subject?> findById(String id) async {
    try {
      final data = await _client.getJson('/subjects/${Uri.encodeComponent(id)}');
      final s = data['subject'] as Map<String, dynamic>?;
      return s == null ? null : _parse(s);
    } on ApiException catch (e) {
      _rethrowSubject(e);
    }
  }

  @override
  Future<void> create(Subject subject) async {
    try {
      await _client.postJson('/subjects', body: _toJson(subject));
    } on ApiException catch (e) {
      _rethrowSubject(e);
    }
  }

  @override
  Future<void> update(Subject subject) async {
    try {
      await _client.putJson(
        '/subjects/${Uri.encodeComponent(subject.id)}',
        body: _toJson(subject),
      );
    } on ApiException catch (e) {
      _rethrowSubject(e);
    }
  }

  @override
  Future<void> delete(String id) async {
    try {
      await _client.deleteJson('/subjects/${Uri.encodeComponent(id)}');
    } on ApiException catch (e) {
      _rethrowSubject(e);
    }
  }

  @override
  Future<List<String>> departments() async {
    try {
      final data = await _client.getJson('/subjects/departments');
      return [
        for (final d in (data['departments'] as List<dynamic>? ?? const []))
          d as String,
      ];
    } on ApiException catch (e) {
      _rethrowSubject(e);
    }
  }

  static Map<String, Object?> _toJson(Subject s) => {
        'id': s.id,
        'name': s.name,
        'term': s.term.name,
        'grade': s.grade,
        'department': s.department,
        'absenceLimit': s.absenceLimit,
        // 未登録のときは送らない（単位に対応していないサーバーでも保存できるように）
        if (s.credits != null) 'credits': s.credits,
        'teacherNumbers': s.teacherNumbers,
      };

  static Subject _parse(Map<String, dynamic> map) => Subject(
        id: map['id'] as String,
        name: map['name'] as String,
        term: Term.values.firstWhere(
          (t) => t.name == map['term'],
          orElse: () => Term.firstHalf,
        ),
        grade: (map['grade'] as num).toInt(),
        department: (map['department'] as String?) ?? '',
        absenceLimit: (map['absenceLimit'] as num?)?.toInt(),
        credits: (map['credits'] as num?)?.toInt(),
        teacherNumbers: [
          for (final t in (map['teacherNumbers'] as List<dynamic>? ?? const []))
            t as String,
        ],
      );

  static int _compare(Subject a, Subject b) {
    final byGrade = a.grade.compareTo(b.grade);
    if (byGrade != 0) return byGrade;
    final byTerm = a.term.index.compareTo(b.term.index);
    if (byTerm != 0) return byTerm;
    return a.id.compareTo(b.id);
  }
}
