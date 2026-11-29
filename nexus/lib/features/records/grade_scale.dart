/// 成績の評価の段階（高い方から）
enum GradeLevel {
  shu('秀'),
  yu('優'),
  ryo('良'),
  ka('可'),
  fuka('不可');

  const GradeLevel(this.label);

  final String label;
}

/// 点数→評価（秀・優・良・可・不可）の換算表。管理者が成績設定で決める。
///
/// 「◯点以上が秀」「◯点以上が優」「◯点以上が良」「◯点以上が可」を指定し、
/// 可の点数に届かなければ不可。必ず 秀 > 優 > 良 > 可 の順に点数が小さくなる
/// （[kMinGradeThreshold]〜[kMaxGradeThreshold] の範囲）。
class GradeScale {
  const GradeScale({
    this.shu = kDefaultShuThreshold,
    this.yu = kDefaultYuThreshold,
    this.ryo = kDefaultRyoThreshold,
    this.ka = kDefaultKaThreshold,
  }) : assert(shu <= kMaxGradeThreshold),
       assert(shu > yu),
       assert(yu > ryo),
       assert(ryo > ka),
       assert(ka >= kMinGradeThreshold);

  /// 秀になる最低点
  final int shu;

  /// 優になる最低点
  final int yu;

  /// 良になる最低点
  final int ryo;

  /// 可になる最低点（これ未満は不可）
  final int ka;

  /// [level] の最低点。不可は「可の最低点未満」なので 0 を返す
  int thresholdOf(GradeLevel level) => switch (level) {
    GradeLevel.shu => shu,
    GradeLevel.yu => yu,
    GradeLevel.ryo => ryo,
    GradeLevel.ka => ka,
    GradeLevel.fuka => 0,
  };

  /// 点数の評価
  GradeLevel levelOf(int score) {
    if (score >= shu) return GradeLevel.shu;
    if (score >= yu) return GradeLevel.yu;
    if (score >= ryo) return GradeLevel.ryo;
    if (score >= ka) return GradeLevel.ka;
    return GradeLevel.fuka;
  }

  /// 点数の評価の表示（「秀」「優」「良」「可」「不可」）
  String evaluate(int score) => levelOf(score).label;

  /// [level] の最低点を [value] にした換算表。前後の段階と順序が崩れないよう、範囲内に収める
  GradeScale withThreshold(GradeLevel level, int value) {
    switch (level) {
      case GradeLevel.shu:
        return GradeScale(
          shu: value.clamp(yu + 1, kMaxGradeThreshold),
          yu: yu,
          ryo: ryo,
          ka: ka,
        );
      case GradeLevel.yu:
        return GradeScale(
          shu: shu,
          yu: value.clamp(ryo + 1, shu - 1),
          ryo: ryo,
          ka: ka,
        );
      case GradeLevel.ryo:
        return GradeScale(
          shu: shu,
          yu: yu,
          ryo: value.clamp(ka + 1, yu - 1),
          ka: ka,
        );
      case GradeLevel.ka:
        return GradeScale(
          shu: shu,
          yu: yu,
          ryo: ryo,
          ka: value.clamp(kMinGradeThreshold, ryo - 1),
        );
      case GradeLevel.fuka:
        return this;
    }
  }

  /// 保存された値から換算表を作る。順序が崩れている・範囲外のときは既定値にする
  factory GradeScale.fromValues(int shu, int yu, int ryo, int ka) {
    final valid = shu <= kMaxGradeThreshold &&
        shu > yu &&
        yu > ryo &&
        ryo > ka &&
        ka >= kMinGradeThreshold;
    return valid
        ? GradeScale(shu: shu, yu: yu, ryo: ryo, ka: ka)
        : const GradeScale();
  }

  @override
  bool operator ==(Object other) =>
      other is GradeScale &&
      other.shu == shu &&
      other.yu == yu &&
      other.ryo == ryo &&
      other.ka == ka;

  @override
  int get hashCode => Object.hash(shu, yu, ryo, ka);
}

/// 最低点に指定できる範囲
const int kMinGradeThreshold = 1;
const int kMaxGradeThreshold = 100;

/// 既定の換算（90点以上が秀、80点以上が優、70点以上が良、60点以上が可）
const int kDefaultShuThreshold = 90;
const int kDefaultYuThreshold = 80;
const int kDefaultRyoThreshold = 70;
const int kDefaultKaThreshold = 60;
