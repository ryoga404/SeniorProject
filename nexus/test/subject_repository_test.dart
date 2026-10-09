import 'package:flutter_test/flutter_test.dart';
import 'package:nexus/features/subject/subject.dart';
import 'package:nexus/features/subject/subject_csv.dart';
import 'package:nexus/features/subject/subject_repository.dart';
import 'package:nexus/features/subject/subject_sample_data.dart';

void main() {
  const math = Subject(
    id: 'M1',
    name: '数学',
    term: Term.firstHalf,
    grade: 1,
    department: '共通',
  );

  group('InMemorySubjectRepository', () {
    test('作成した科目を取得できる', () async {
      final repo = InMemorySubjectRepository();
      await repo.create(math);
      expect(await repo.findById('M1'), math);
    });

    test('同じIDで作成すると DuplicateSubjectException', () async {
      final repo = InMemorySubjectRepository(seed: [math]);
      expect(() => repo.create(math), throwsA(isA<DuplicateSubjectException>()));
    });

    test('更新できる / 存在しないIDの更新は SubjectNotFoundException', () async {
      final repo = InMemorySubjectRepository(seed: [math]);
      await repo.update(math.copyWith(name: '数学I'));
      expect((await repo.findById('M1'))?.name, '数学I');

      expect(
        () => repo.update(const Subject(
          id: 'X',
          name: 'x',
          term: Term.firstHalf,
          grade: 1,
          department: 'x',
        )),
        throwsA(isA<SubjectNotFoundException>()),
      );
    });

    test('削除できる / 存在しないIDの削除は SubjectNotFoundException', () async {
      final repo = InMemorySubjectRepository(seed: [math]);
      await repo.delete('M1');
      expect(await repo.findById('M1'), isNull);
      expect(() => repo.delete('M1'), throwsA(isA<SubjectNotFoundException>()));
    });

    test('学年 → 学期 → ID の順に並ぶ', () async {
      final repo = InMemorySubjectRepository(seed: sampleSubjects);
      final ids = (await repo.search(const SubjectQuery())).map((s) => s.id);
      expect(ids, ['GE101', 'IT101', 'IT102', 'IT201', 'IT301']);
    });

    test('キーワード・学期・学年・学科で絞り込める', () async {
      final repo = InMemorySubjectRepository(seed: sampleSubjects);

      final byKeyword =
          await repo.search(const SubjectQuery(keyword: 'データベース'));
      expect(byKeyword.map((s) => s.id), ['IT102']);

      final byTerm =
          await repo.search(const SubjectQuery(term: Term.secondHalf));
      expect(byTerm.map((s) => s.id), ['IT102']);

      final byGrade = await repo.search(const SubjectQuery(grade: 2));
      expect(byGrade.map((s) => s.id), ['IT201']);

      final byDepartment =
          await repo.search(const SubjectQuery(department: '共通教育'));
      expect(byDepartment.map((s) => s.id), ['GE101']);
    });

    test('学科名一覧は重複なし', () async {
      final repo = InMemorySubjectRepository(seed: sampleSubjects);
      expect((await repo.departments()).toSet().length,
          (await repo.departments()).length);
      expect(await repo.departments(), containsAll(['共通教育', '情報システム科']));
    });
  });

  group('subjectsToCsv', () {
    test('ヘッダーと各行を出力する', () {
      expect(
        subjectsToCsv([math]),
        '科目ID,科目名,学期,学年,学科名\r\nM1,数学,前期,1,共通',
      );
    });

    test('カンマ・引用符を含む値はエスケープする', () {
      final csv = subjectsToCsv([
        math.copyWith(name: 'A,B', department: 'say "hi"'),
      ]);
      expect(csv.split('\r\n').last, 'M1,"A,B",前期,1,"say ""hi"""');
    });
  });
}
