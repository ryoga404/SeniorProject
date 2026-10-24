import 'subject.dart';

/// テスト専用のサンプルデータ。アプリ本体の初期データには使わない
/// （科目は、教員が科目機能で登録したものだけを使う）。
const List<Subject> sampleSubjects = [
  Subject(
    id: 'IT101',
    name: 'プログラミング基礎',
    term: Term.firstHalf,
    grade: 1,
    department: '情報システム科',
  ),
  Subject(
    id: 'IT102',
    name: 'データベース基礎',
    term: Term.secondHalf,
    grade: 1,
    department: '情報システム科',
  ),
  Subject(
    id: 'IT201',
    name: 'Webアプリケーション開発',
    term: Term.firstHalf,
    grade: 2,
    department: '情報システム科',
  ),
  Subject(
    id: 'IT301',
    name: '卒業研究',
    term: Term.firstHalf,
    grade: 3,
    department: '情報システム科',
  ),
  Subject(
    id: 'GE101',
    name: '英語コミュニケーション',
    term: Term.firstHalf,
    grade: 1,
    department: '共通教育',
  ),
];
