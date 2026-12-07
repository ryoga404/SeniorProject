import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexus/features/records/grade_report_pdf.dart';
import 'package:nexus/features/records/grade_scale.dart';
import 'package:nexus/features/records/records.dart';
import 'package:nexus/features/settings/academic_config.dart';
import 'package:nexus/features/settings/academic_settings_view.dart';
import 'package:nexus/features/subject/subject.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeStore implements AcademicConfigStore {
  _FakeStore({this.remote, this.failSave = false});

  AcademicConfig? remote;
  final bool failSave;
  AcademicConfig? saved;

  @override
  Future<AcademicConfig?> load() async => remote;

  @override
  Future<void> save(AcademicConfig config) async {
    if (failSave) throw Exception('offline');
    saved = config;
  }
}

const _summerWinter = AcademicConfig(
  terms: [
    AcademicTerm(id: 'term1', label: '夏期'),
    AcademicTerm(id: 'term2', label: '冬期'),
    AcademicTerm(id: 'term3', label: '春期'),
  ],
  gradeLabels: ['初級', '中級', '上級'],
);

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    AcademicSettings.shared = AcademicSettings();
  });

  tearDown(() {
    AcademicSettings.shared = AcademicSettings();
  });

  group('AcademicConfig', () {
    test('既定は前期・後期と1〜4年', () {
      const config = AcademicConfig();
      expect(config.terms.map((t) => t.label), ['前期', '後期']);
      expect(config.gradeCount, 4);
      expect(config.gradeLabel(0), '共通');
      expect(config.gradeLabel(3), '3年');
      expect(config.validate(), isNull);
    });

    test('旧データ（firstHalf・前期など）は1番目・2番目の学期として読む', () {
      const config = _summerWinter;
      expect(config.normalizeTermKey('firstHalf'), 'term1');
      expect(config.normalizeTermKey('前期'), 'term1');
      expect(config.normalizeTermKey('secondHalf'), 'term2');
      expect(config.normalizeTermKey('後期'), 'term2');
      expect(config.normalizeTermKey('term3'), 'term3');
      expect(config.normalizeTermKey('冬期'), 'term2');
      expect(config.normalizeTermKey(''), 'term1');
      // 設定に無い値は、そのまま返す
      expect(config.normalizeTermKey('term9'), 'term9');
    });

    test('学期の表示名と順番は設定に従う（設定に無いキーは最後）', () {
      const config = _summerWinter;
      expect(config.termLabel('前期'), '夏期');
      expect(config.termLabel('term3'), '春期');
      expect(config.termIndex('後期'), 1);
      expect(config.termIndex('term9'), 3);
      expect(const AcademicConfig().termLabel('term2'), '後期');
    });

    test('学年の名前は設定どおりで、範囲外は「◯年」', () {
      const config = _summerWinter;
      expect(config.gradeLabel(1), '初級');
      expect(config.gradeLabel(3), '上級');
      expect(config.gradeLabel(5), '5年');
    });

    test('設定の間違いを見つける', () {
      expect(const AcademicConfig(terms: []).validate(), isNotNull);
      expect(
        const AcademicConfig(terms: [
          AcademicTerm(id: 'term1', label: '前期'),
          AcademicTerm(id: 'term1', label: '後期'),
        ]).validate(),
        isNotNull,
      );
      expect(
        const AcademicConfig(terms: [
          AcademicTerm(id: 'term1', label: '前期'),
          AcademicTerm(id: 'term2', label: '前期'),
        ]).validate(),
        isNotNull,
      );
      expect(
        const AcademicConfig(terms: [AcademicTerm(id: 'term1', label: ' ')])
            .validate(),
        isNotNull,
      );
      expect(const AcademicConfig(gradeLabels: []).validate(), isNotNull);
      expect(const AcademicConfig(gradeLabels: ['1年', '1年']).validate(), isNotNull);
      expect(const AcademicConfig(gradeLabels: ['共通']).validate(), isNotNull);
    });

    test('JSONに変換して読み戻せる。不正な形は null', () {
      final json = _summerWinter.toJson();
      expect(AcademicConfig.tryParse(json), _summerWinter);
      expect(AcademicConfig.tryParse(null), isNull);
      expect(AcademicConfig.tryParse({'terms': []}), isNull);
      expect(
        AcademicConfig.tryParse({
          'terms': [],
          'grades': {'labels': ['1年']},
        }),
        isNull,
      );
    });
  });

  group('Term・学年の表示', () {
    test('Term は設定を変えると表示名と順番が変わる', () async {
      final settings = AcademicSettings();
      AcademicSettings.shared = settings;
      expect(Term.values.map((t) => t.label), ['前期', '後期']);
      expect(Term.firstHalf.label, '前期');

      await settings.save(_summerWinter);

      expect(Term.values.map((t) => t.label), ['夏期', '冬期', '春期']);
      expect(Term.firstHalf.label, '夏期');
      expect(Term.fromKey('secondHalf'), Term.secondHalf);
      expect(Term.fromKey('term3').label, '春期');
      expect(Term.fromKey('term3').index, 2);
      expect(subjectGradeLabel(2), '中級');
      expect(subjectGradeCount, 3);
    });

    test('成績の学期は、旧データの「前期」と新しいキーを同じ学期として比べる', () async {
      final settings = AcademicSettings();
      AcademicSettings.shared = settings;
      await settings.save(_summerWinter);

      expect(sameGradeTerm('前期', 'term1'), isTrue);
      expect(sameGradeTerm('後期', 'term1'), isFalse);
      expect(gradeTermLabel('前期'), '夏期');
      expect(kGradeTerms, ['term1', 'term2', 'term3']);
    });

    test('成績表の行は、設定した学期の順に並ぶ', () async {
      final settings = AcademicSettings();
      AcademicSettings.shared = settings;
      await settings.save(_summerWinter);

      GradeRecord grade(String subject, String term) => GradeRecord(
            id: 0,
            classId: 'C',
            studentId: 'S',
            subjectId: subject,
            term: term,
            score: 80,
            recordedBy: 'T',
          );

      final rows = buildGradeReportRows(
        grades: [
          grade('B', 'term3'),
          grade('C', '後期'),
          grade('A', 'term1'),
        ],
        subjectNames: const {'A': 'あ', 'B': 'い', 'C': 'う'},
        scale: const GradeScale(),
      );
      expect(rows.map((r) => r.subjectName), ['あ', 'う', 'い']);
    });
  });

  group('AcademicSettings', () {
    test('保存先に保存できたら saved、できなければこの端末にだけ反映', () async {
      final okStore = _FakeStore();
      final ok = AcademicSettings(store: okStore);
      expect(await ok.save(_summerWinter), AcademicSaveResult.saved);
      expect(okStore.saved, _summerWinter);
      expect(ok.config, _summerWinter);

      final ng = AcademicSettings(store: _FakeStore(failSave: true));
      expect(await ng.save(_summerWinter), AcademicSaveResult.localOnly);
      expect(ng.config, _summerWinter);

      expect(await AcademicSettings().save(_summerWinter),
          AcademicSaveResult.localOnly);
    });

    test('間違った設定は保存できない', () async {
      final settings = AcademicSettings();
      expect(
        () => settings.save(const AcademicConfig(terms: [])),
        throwsArgumentError,
      );
    });

    test('サーバーの設定を読み込み、端末に保存した設定を次回の起動で復元する', () async {
      final store = _FakeStore(remote: _summerWinter);
      final first = AcademicSettings(store: store);
      await first.refresh();
      expect(first.config, _summerWinter);

      // 次回の起動（サーバーに繋がる前）は、端末に保存した設定で始まる
      final second = AcademicSettings();
      await second.loadCached();
      expect(second.config, _summerWinter);
    });

    test('サーバーに設定が無い・通信できないときは、今の設定のまま', () async {
      final settings = AcademicSettings(store: _FakeStore());
      await settings.refresh();
      expect(settings.config, const AcademicConfig());
    });
  });

  group('学期・学年の設定画面', () {
    Future<void> pump(WidgetTester tester, AcademicSettings settings,
        {Future<Set<String>> Function()? used, Future<int> Function()? maxGrade}) async {
      tester.view.physicalSize = const Size(900, 3200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AcademicSettingsView(
              settings: settings,
              loadUsedTermIds: used,
              loadMaxUsedGrade: maxGrade,
            ),
          ),
        ),
      );
    }

    testWidgets('変更するまで保存できず、名前を変えて保存すると反映される', (tester) async {
      final settings = AcademicSettings();
      await pump(tester, settings);

      FilledButton saveButton() =>
          tester.widget<FilledButton>(find.byKey(kAcademicSaveKey));
      expect(saveButton().onPressed, isNull);

      await tester.enterText(find.byKey(academicTermFieldKey(0)), '夏期');
      await tester.enterText(find.byKey(academicTermFieldKey(1)), '冬期');
      await tester.pump();
      expect(saveButton().onPressed, isNotNull);

      await tester.tap(find.byKey(kAcademicSaveKey));
      await tester.pumpAndSettle();

      expect(settings.config.terms.map((t) => t.label), ['夏期', '冬期']);
      // キーは変わらない（保存済みの科目は壊れない）
      expect(settings.config.termIds, ['term1', 'term2']);
      expect(saveButton().onPressed, isNull);
    });

    testWidgets('学期を追加でき、名前が空のままでは保存できない', (tester) async {
      final settings = AcademicSettings();
      await pump(tester, settings);

      await tester.tap(find.byKey(kAcademicTermAddKey));
      await tester.pump();
      expect(find.byKey(academicTermFieldKey(2)), findsOneWidget);
      expect(
        tester.widget<FilledButton>(find.byKey(kAcademicSaveKey)).onPressed,
        isNull,
      );

      await tester.enterText(find.byKey(academicTermFieldKey(2)), '集中講座');
      await tester.pump();
      await tester.tap(find.byKey(kAcademicSaveKey));
      await tester.pumpAndSettle();

      expect(settings.config.terms.last.id, 'term3');
      expect(settings.config.terms.last.label, '集中講座');
    });

    testWidgets('学年の数を増減して名前を付けられる', (tester) async {
      final settings = AcademicSettings();
      await pump(tester, settings);

      await tester.tap(find.byKey(kAcademicGradeDownKey));
      await tester.tap(find.byKey(kAcademicGradeDownKey));
      await tester.pump();
      expect(find.text('2'), findsWidgets);
      expect(find.byKey(academicGradeFieldKey(2)), findsNothing);

      await tester.enterText(find.byKey(academicGradeFieldKey(0)), '初級');
      await tester.enterText(find.byKey(academicGradeFieldKey(1)), '上級');
      await tester.pump();
      await tester.tap(find.byKey(kAcademicSaveKey));
      await tester.pumpAndSettle();

      expect(settings.config.gradeLabels, ['初級', '上級']);
    });

    testWidgets('科目で使われている学期は削除できない', (tester) async {
      final settings = AcademicSettings();
      await pump(
        tester,
        settings,
        used: () async => {'firstHalf', 'term2'},
      );

      await tester.tap(find.byKey(academicTermDeleteKey(1)));
      await tester.pump();
      await tester.tap(find.byKey(kAcademicSaveKey));
      await tester.pumpAndSettle();

      expect(find.textContaining('科目で使われている学期は削除できません'), findsOneWidget);
      expect(settings.config.terms.length, 2);
    });

    testWidgets('科目がある学年より学年の数を減らせない', (tester) async {
      final settings = AcademicSettings();
      await pump(tester, settings, maxGrade: () async => 4);

      await tester.tap(find.byKey(kAcademicGradeDownKey));
      await tester.pump();
      await tester.tap(find.byKey(kAcademicSaveKey));
      await tester.pumpAndSettle();

      expect(settings.config.gradeCount, 4);
      expect(find.textContaining('減らせません'), findsOneWidget);
    });
  });
}
