/// 成績の評価の1段階（高い方から並べる）。
///
/// 上位の段階は [minScore] 点以上（[kMinGradeThreshold]〜[kMaxGradeThreshold]）で
/// その評価になり、最下位の段階は [minScore] が 0（1つ上の段階の最低点未満）になる。
class GradeBand {
  const GradeBand({required this.label, this.minScore = 0});

  /// 評価の表示名（例: 秀・優・良・可・不可、5・4・3・2・1、合格・不合格）
  final String label;

  /// この段階になる最低点。最下位の段階は 0（すぐ上の段階の最低点未満）
  final int minScore;

  GradeBand copyWith({String? label, int? minScore}) => GradeBand(
        label: label ?? this.label,
        minScore: minScore ?? this.minScore,
      );

  Map<String, Object?> toJson() => {
        'label': label,
        'minScore': minScore,
      };

  static GradeBand? tryParse(Object? raw) {
    if (raw is! Map) return null;
    final label = raw['label'];
    final minScore = raw['minScore'];
    if (label is! String || minScore is! int) return null;
    return GradeBand(label: label, minScore: minScore);
  }

  @override
  bool operator ==(Object other) =>
      other is GradeBand && other.label == label && other.minScore == minScore;

  @override
  int get hashCode => Object.hash(label, minScore);
}

/// 点数→評価の換算表。管理者が成績設定で決める。
///
/// 段階数（[kMinGradeLevelCount]〜[kMaxGradeLevelCount]）と各段階の評価名・基準点を
/// 自由に設定できる（秀・優・良・可・不可、5・4・3・2・1、3段階の優・良・可、
/// 2段階の合格・不合格など）。
/// 上から順に「◯点以上」の基準点を指定し、最後の段階はそれ未満の点数を受け持つ。
class GradeScale {
  const GradeScale({this.bands = kDefaultGradeBands});

  /// 高い評価から順に並べた段階の一覧
  final List<GradeBand> bands;

  /// 段階数
  int get levelCount => bands.length;

  /// 最下位より1つ上の段階の最低点（この点数未満が最下位の評価になる）
  int get lowestThreshold => bands[bands.length - 2].minScore;

  /// [index] 番目の段階の最低点に指定できる最小値（上位段階用）
  int minAllowedFor(int index) => index == bands.length - 2
      ? kMinGradeThreshold
      : bands[index + 1].minScore + 1;

  /// [index] 番目の段階の最低点に指定できる最大値（上位段階用）
  int maxAllowedFor(int index) =>
      index == 0 ? kMaxGradeThreshold : bands[index - 1].minScore - 1;

  /// 点数に対応する評価の段階
  GradeBand bandOf(int score) {
    for (var i = 0; i < bands.length - 1; i++) {
      if (score >= bands[i].minScore) return bands[i];
    }
    return bands.last;
  }

  /// 点数の評価の表示
  String evaluate(int score) => bandOf(score).label;

  /// [index] 番目の段階の最低点を [value] にした換算表。
  /// 前後の段階と順序が崩れないよう、範囲内に収める
  GradeScale withThreshold(int index, int value) {
    if (index < 0 || index >= bands.length - 1) return this;
    final clamped = value.clamp(minAllowedFor(index), maxAllowedFor(index));
    if (clamped == bands[index].minScore) return this;
    return GradeScale(
      bands: [
        for (var i = 0; i < bands.length; i++)
          i == index ? bands[i].copyWith(minScore: clamped) : bands[i],
      ],
    );
  }

  /// [index] 番目の段階の評価名を変えた換算表
  GradeScale withLabel(int index, String label) {
    if (index < 0 || index >= bands.length) return this;
    return GradeScale(
      bands: [
        for (var i = 0; i < bands.length; i++)
          i == index ? bands[i].copyWith(label: label) : bands[i],
      ],
    );
  }

  /// 段階数を [nextCount] に変えた換算表（[kMinGradeLevelCount]〜[kMaxGradeLevelCount]）。
  ///
  /// 減らすときは最下位の1つ上（最後の基準点付き段階）から落とし、
  /// 増やすときは最下位のすぐ上に新しい段階を挿入する。
  GradeScale withLevelCount(int nextCount) {
    final target = nextCount.clamp(kMinGradeLevelCount, kMaxGradeLevelCount);
    var current = this;
    while (current.bands.length > target) {
      current = current.removeBandAt(current.bands.length - 2);
    }
    while (current.bands.length < target) {
      current = current._appendUpperBand();
    }
    return current;
  }

  /// [index] 番目の段階を削除した換算表。段階数が最小のときは変えない
  GradeScale removeBandAt(int index) {
    if (bands.length <= kMinGradeLevelCount) return this;
    if (index < 0 || index >= bands.length) return this;
    final next = [
      for (var i = 0; i < bands.length; i++)
        if (i != index) bands[i],
    ];
    // 最下位を削除した場合は、新しい最下位の基準点を 0（未満扱い）にする
    next[next.length - 1] = next.last.copyWith(minScore: 0);
    return GradeScale(bands: next);
  }

  GradeScale _appendUpperBand() {
    if (bands.length >= kMaxGradeLevelCount) return this;
    final label = _nextUnusedLabel(bands);
    final lowest = lowestThreshold;
    if (lowest > kMinGradeThreshold) {
      final candidate = lowest > 10
          ? lowest - 10
          : (lowest ~/ 2).clamp(kMinGradeThreshold, lowest - 1);
      final next = [
        ...bands.sublist(0, bands.length - 1),
        GradeBand(label: label, minScore: candidate),
        bands.last,
      ];
      return GradeScale(bands: next);
    }

    // すでに最小基準点 1 まで詰まっている場合は、隣接する基準点の最も広い隙間を半分に割る
    final upper = [
      kMaxGradeThreshold + 1,
      for (var i = 0; i < bands.length - 1; i++) bands[i].minScore,
      kMinGradeThreshold - 1,
    ];
    var bestPos = 0;
    var bestGap = -1;
    for (var i = 0; i < upper.length - 1; i++) {
      final gap = upper[i] - upper[i + 1];
      if (gap > bestGap) {
        bestGap = gap;
        bestPos = i;
      }
    }
    final newScore = (upper[bestPos] + upper[bestPos + 1]) ~/ 2;
    final next = List<GradeBand>.from(bands)
      ..insert(bestPos, GradeBand(label: label, minScore: newScore));
    return GradeScale(bands: next);
  }

  static String _nextUnusedLabel(List<GradeBand> existing) {
    final used = {for (final b in existing) b.label.trim()};
    for (var n = 1;; n++) {
      final candidate = '評価$n';
      if (!used.contains(candidate)) return candidate;
    }
  }

  /// 設定が正しいかを確かめる。問題があれば日本語のエラー文、正しければ null
  String? validate() {
    if (bands.length < kMinGradeLevelCount) {
      return '評価は$kMinGradeLevelCount段階以上にしてください';
    }
    if (bands.length > kMaxGradeLevelCount) {
      return '評価は$kMaxGradeLevelCount段階まで設定できます';
    }
    final seen = <String>{};
    for (final band in bands) {
      final name = band.label.trim();
      if (name.isEmpty) {
        return '評価名を入力してください';
      }
      if (!seen.add(name)) {
        return '評価名「$name」が重複しています';
      }
    }
    for (var i = 0; i < bands.length - 1; i++) {
      final score = bands[i].minScore;
      if (score < kMinGradeThreshold || score > kMaxGradeThreshold) {
        return '基準点は$kMinGradeThreshold〜$kMaxGradeThreshold点の間で設定してください';
      }
      if (i < bands.length - 2 && score <= bands[i + 1].minScore) {
        return '上の評価ほど高い基準点にしてください';
      }
    }
    if (bands.last.minScore != 0) {
      return '最下位の評価の基準点が不正です';
    }
    return null;
  }

  /// 前後の空白を整えた換算表を返す
  GradeScale normalized() => GradeScale(
        bands: [
          for (var i = 0; i < bands.length; i++)
            GradeBand(
              label: bands[i].label.trim(),
              minScore: i == bands.length - 1 ? 0 : bands[i].minScore,
            ),
        ],
      );

  Map<String, Object?> toJson() => {
        'bands': [for (final band in bands) band.toJson()],
      };

  /// 保存された JSON から換算表を作る。不正なときは null
  static GradeScale? tryParse(Object? raw) {
    final rawBands = switch (raw) {
      {'bands': final list} => list,
      List() => raw,
      _ => null,
    };
    if (rawBands is! List) return null;
    if (rawBands.length < kMinGradeLevelCount ||
        rawBands.length > kMaxGradeLevelCount) {
      return null;
    }
    final parsed = <GradeBand>[];
    for (var i = 0; i < rawBands.length; i++) {
      final band = GradeBand.tryParse(rawBands[i]);
      if (band == null) return null;
      final isLast = i == rawBands.length - 1;
      parsed.add(
        GradeBand(
          label: band.label.trim(),
          minScore: isLast ? 0 : band.minScore,
        ),
      );
    }
    final scale = GradeScale(bands: parsed);
    return scale.validate() == null ? scale : null;
  }

  /// 旧バージョン（秀・優・良・可・不可の4つの基準点のみ）から変換する。
  /// 範囲外や順序不正のときは既定値にする
  factory GradeScale.fromLegacyThresholds(int shu, int yu, int ryo, int ka) {
    final candidate = GradeScale(
      bands: [
        GradeBand(label: '秀', minScore: shu),
        GradeBand(label: '優', minScore: yu),
        GradeBand(label: '良', minScore: ryo),
        GradeBand(label: '可', minScore: ka),
        const GradeBand(label: '不可', minScore: 0),
      ],
    );
    return candidate.validate() == null ? candidate : const GradeScale();
  }

  @override
  bool operator ==(Object other) {
    if (other is! GradeScale || other.bands.length != bands.length) {
      return false;
    }
    for (var i = 0; i < bands.length; i++) {
      if (other.bands[i] != bands[i]) return false;
    }
    return true;
  }

  @override
  int get hashCode => Object.hashAll(bands);
}

/// 最低点に指定できる範囲
const int kMinGradeThreshold = 1;
const int kMaxGradeThreshold = 100;

/// 評価段階数の範囲
const int kMinGradeLevelCount = 2;
const int kMaxGradeLevelCount = 10;

/// 既定の換算（90点以上が秀、80点以上が優、70点以上が良、60点以上が可、60点未満は不可）
const int kDefaultShuThreshold = 90;
const int kDefaultYuThreshold = 80;
const int kDefaultRyoThreshold = 70;
const int kDefaultKaThreshold = 60;

const List<GradeBand> kDefaultGradeBands = [
  GradeBand(label: '秀', minScore: kDefaultShuThreshold),
  GradeBand(label: '優', minScore: kDefaultYuThreshold),
  GradeBand(label: '良', minScore: kDefaultRyoThreshold),
  GradeBand(label: '可', minScore: kDefaultKaThreshold),
  GradeBand(label: '不可', minScore: 0),
];
