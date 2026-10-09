/// 時間割クラスの種別
enum TimetableClassKind {
  /// 通常クラス（学年・学科などの所属クラス）
  regular('通常クラス'),

  /// 特別クラス（国家試験対策クラスなど）
  special('特別クラス');

  const TimetableClassKind(this.label);

  /// 画面表示用の名称
  final String label;
}

/// 時間割を持つ単位（通常クラス／特別クラス）。
///
/// 時間割は、このクラスごとに1枚ずつ持つ。
class TimetableClass {
  const TimetableClass({
    required this.id,
    required this.name,
    this.kind = TimetableClassKind.regular,
  });

  /// クラスID
  final String id;

  /// クラス名（例: 情報システム科1年A組 / 国家試験対策クラス）
  final String name;

  /// 通常クラスか特別クラスか
  final TimetableClassKind kind;

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is TimetableClass &&
            other.id == id &&
            other.name == name &&
            other.kind == kind;
  }

  @override
  int get hashCode => Object.hash(id, name, kind);

  @override
  String toString() => 'TimetableClass(id: $id, name: $name, kind: ${kind.label})';
}
