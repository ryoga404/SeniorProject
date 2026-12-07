import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 「共通」科目の学年の値（subject.dart の kCommonGrade と同じ 0）。
/// subject.dart から循環して読み込まないよう、ここでも持つ
const int _kCommonGradeValue = 0;

/// 登録できる学期の最大数
const int kMaxAcademicTerms = 6;

/// 登録できる学年の最大数
const int kMaxAcademicGrades = 12;

/// 旧仕様（前期・後期の固定）の学期キー。既存データは、この2つを1番目・2番目の学期として読む
const String kTermId1 = 'term1';
const String kTermId2 = 'term2';

/// 学期（保存するのは [id]。画面には [label] を出す）
class AcademicTerm {
  const AcademicTerm({required this.id, required this.label});

  /// 固定のキー（term1、term2…）。名前を変えても変わらない
  final String id;

  /// 画面に出す名前（前期・夏期・1学期など）
  final String label;

  AcademicTerm copyWith({String? label}) =>
      AcademicTerm(id: id, label: label ?? this.label);

  Map<String, Object?> toJson() => {'id': id, 'label': label};

  @override
  bool operator ==(Object other) =>
      other is AcademicTerm && other.id == id && other.label == label;

  @override
  int get hashCode => Object.hash(id, label);
}

/// 学期・学年の設定。管理者が設定画面で変え、全ユーザーが同じものを見る。
///
/// - 学期: 1〜[kMaxAcademicTerms] 個。並び順がそのまま学期の順
/// - 学年: 1〜[kMaxAcademicGrades] 個の名前（「1年」「初級」など）。DB上は 1 からの整数のまま、
///   0 は常に「共通」
class AcademicConfig {
  const AcademicConfig({
    this.terms = kDefaultAcademicTerms,
    this.gradeLabels = kDefaultGradeLabels,
  });

  final List<AcademicTerm> terms;

  /// 学年1から順の名前。長さが学年の数
  final List<String> gradeLabels;

  int get gradeCount => gradeLabels.length;

  /// APIで受け渡すJSON: `{"terms":[{"id","label"}], "grades":{"count":4,"labels":[...]}}`
  Map<String, Object?> toJson() => {
        'terms': [for (final t in terms) t.toJson()],
        'grades': {'count': gradeLabels.length, 'labels': gradeLabels},
      };

  /// JSONから読む。形が不正なときは null（呼び出し側で既定値や端末内の値を使う）
  static AcademicConfig? tryParse(Object? raw) {
    if (raw is! Map) return null;
    final rawTerms = raw['terms'];
    final rawGrades = raw['grades'];
    if (rawTerms is! List || rawGrades is! Map) return null;
    final terms = <AcademicTerm>[];
    for (final item in rawTerms) {
      if (item is! Map) return null;
      final id = item['id'];
      final label = item['label'];
      if (id is! String || label is! String) return null;
      terms.add(AcademicTerm(id: id, label: label));
    }
    final rawLabels = rawGrades['labels'];
    if (rawLabels is! List) return null;
    final labels = [for (final l in rawLabels) if (l is String) l];
    final config = AcademicConfig(terms: terms, gradeLabels: labels);
    return config.validate() == null ? config : null;
  }

  /// 設定として正しければ null、間違いがあればその理由を返す
  String? validate() {
    if (terms.isEmpty) return '学期を1つ以上登録してください';
    if (terms.length > kMaxAcademicTerms) {
      return '学期は$kMaxAcademicTerms個まで登録できます';
    }
    final ids = <String>{};
    final labels = <String>{};
    for (final term in terms) {
      if (term.id.trim().isEmpty) return '学期のキーが空です';
      if (!ids.add(term.id)) return '学期のキーが重複しています';
      final label = term.label.trim();
      if (label.isEmpty) return '学期の名前を入力してください';
      if (!labels.add(label)) return '「$label」が重複しています';
    }
    if (gradeLabels.isEmpty) return '学年を1つ以上登録してください';
    if (gradeLabels.length > kMaxAcademicGrades) {
      return '学年は$kMaxAcademicGrades個まで登録できます';
    }
    final gradeNames = <String>{'共通'};
    for (final label in gradeLabels) {
      final name = label.trim();
      if (name.isEmpty) return '学年の名前を入力してください';
      if (!gradeNames.add(name)) return '学年の名前「$name」が重複しています';
    }
    return null;
  }

  /// 学期のキーの並び（学期の順）
  List<String> get termIds => [for (final t in terms) t.id];

  /// 旧仕様や名前で保存された値（firstHalf・前期・後期など）を、学期のキーにそろえる。
  /// 見つからない値はそのまま返す（画面にはその値が出る）
  String normalizeTermKey(String raw) {
    final value = raw.trim();
    if (value.isEmpty) return terms.first.id;
    for (final t in terms) {
      if (t.id == value) return t.id;
    }
    switch (value) {
      case 'firstHalf':
      case '前期':
        return kTermId1;
      case 'secondHalf':
      case '後期':
        return kTermId2;
    }
    for (final t in terms) {
      if (t.label == value) return t.id;
    }
    return value;
  }

  /// 学期の表示名。設定に無い学期は、旧仕様の名前（term1＝前期、term2＝後期）か、キーのまま
  String termLabel(String raw) {
    final key = normalizeTermKey(raw);
    for (final t in terms) {
      if (t.id == key) return t.label;
    }
    if (key == kTermId1) return '前期';
    if (key == kTermId2) return '後期';
    return key;
  }

  /// 学期の順番（設定に無い学期は最後）
  int termIndex(String raw) {
    final key = normalizeTermKey(raw);
    final index = terms.indexWhere((t) => t.id == key);
    return index < 0 ? terms.length : index;
  }

  /// 学年の表示名。0 は「共通」、設定の範囲外は「◯年」
  String gradeLabel(int grade) {
    if (grade == _kCommonGradeValue) return '共通';
    if (grade >= 1 && grade <= gradeLabels.length) return gradeLabels[grade - 1];
    return '$grade年';
  }

  @override
  bool operator ==(Object other) =>
      other is AcademicConfig &&
      listEquals(other.terms, terms) &&
      listEquals(other.gradeLabels, gradeLabels);

  @override
  int get hashCode => Object.hash(Object.hashAll(terms), Object.hashAll(gradeLabels));
}

const List<AcademicTerm> kDefaultAcademicTerms = [
  AcademicTerm(id: kTermId1, label: '前期'),
  AcademicTerm(id: kTermId2, label: '後期'),
];

const List<String> kDefaultGradeLabels = ['1年', '2年', '3年', '4年'];

/// 設定を全ユーザーで共通にするための保存先（AWS）。
abstract class AcademicConfigStore {
  /// サーバーの設定。まだ保存されていなければ null
  Future<AcademicConfig?> load();

  Future<void> save(AcademicConfig config);
}

/// [AcademicSettings.save] の結果
enum AcademicSaveResult {
  /// サーバーに保存した（全ユーザーに反映される）
  saved,

  /// サーバーに保存できず、この端末にだけ反映した
  localOnly,
}

/// 学期・学年の設定を持つ。変更すると通知される。
///
/// 学期や学年の名前は、科目・成績・出席の画面など、アプリのあちこちで使うため、
/// [shared] を全体で共有する（[current] で今の設定を読める）。
class AcademicSettings extends ChangeNotifier {
  AcademicSettings({
    AcademicConfig config = const AcademicConfig(),
    this.store,
    SharedPreferences? preferences,
  })  : _config = config,
        _preferences = preferences;

  /// アプリ全体で共有する設定。main.dart で保存先をつないで初期化する
  static AcademicSettings shared = AcademicSettings();

  /// 今の設定
  static AcademicConfig get current => shared.config;

  @visibleForTesting
  static const preferencesKey = 'academic_config_v1';

  /// 全ユーザー共通の保存先。省略すると端末内だけ
  final AcademicConfigStore? store;
  final SharedPreferences? _preferences;
  AcademicConfig _config;

  AcademicConfig get config => _config;

  /// 端末に保存した前回の設定を読む（起動直後。サーバーに繋がる前に使う）
  Future<void> loadCached() async {
    final preferences = _preferences ?? await SharedPreferences.getInstance();
    final raw = preferences.getString(preferencesKey);
    if (raw == null) return;
    try {
      final parsed = AcademicConfig.tryParse(jsonDecode(raw));
      if (parsed != null) _apply(parsed);
    } on FormatException {
      // 壊れた値は無視して既定値のまま使う
    }
  }

  /// サーバーの設定を読み直す。繋がらない・まだ保存されていないときは今の設定のまま
  Future<void> refresh() async {
    final remote = store;
    if (remote == null) return;
    try {
      final fetched = await remote.load();
      if (fetched == null || fetched.validate() != null) return;
      _apply(fetched);
      await _cache(fetched);
    } catch (_) {
      // 通信できなければ、端末に保存した設定で動き続ける
    }
  }

  /// 設定を変える。サーバーに保存できたら [AcademicSaveResult.saved]。
  /// 保存先が無い・保存できなかったときは、この端末にだけ反映して [AcademicSaveResult.localOnly]
  Future<AcademicSaveResult> save(AcademicConfig next) async {
    final problem = next.validate();
    if (problem != null) throw ArgumentError(problem);
    var result = AcademicSaveResult.localOnly;
    final remote = store;
    if (remote != null) {
      try {
        await remote.save(next);
        result = AcademicSaveResult.saved;
      } catch (_) {
        result = AcademicSaveResult.localOnly;
      }
    }
    _apply(next);
    await _cache(next);
    return result;
  }

  void _apply(AcademicConfig next) {
    if (next == _config) return;
    _config = next;
    notifyListeners();
  }

  Future<void> _cache(AcademicConfig config) async {
    try {
      final preferences = _preferences ?? await SharedPreferences.getInstance();
      await preferences.setString(preferencesKey, jsonEncode(config.toJson()));
    } catch (_) {
      // 端末に保存できなくても、設定そのものは反映済み
    }
  }
}
