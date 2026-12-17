/// 教育機関コードと名称の組。
class Institution {
  const Institution({required this.code, required this.name});

  final String code;
  final String name;

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is Institution && other.code == code && other.name == name;
  }

  @override
  int get hashCode => Object.hash(code, name);

  @override
  String toString() => 'Institution(code: $code, name: $name)';
}

/// 教育機関コードの表記をトリム＋大文字に正規化する。
String normalizeInstitutionCode(String value) => value.trim().toUpperCase();
