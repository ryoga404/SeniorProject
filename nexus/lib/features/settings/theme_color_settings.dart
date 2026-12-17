import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

enum ThemeColorOption {
  blue(
    '薄い青',
    Color(0xFFDCEBFF),
    darkColor: Color(0xFF1D3554),
    darkOnColor: Color(0xFFD6E8FF),
    darkAccentColor: Color(0xFF7CB3F5),
    darkSwatchColor: Color(0xFF2E5D9F),
  ),
  green(
    '薄い緑',
    Color(0xFFDDF4E4),
    darkColor: Color(0xFF19392B),
    darkOnColor: Color(0xFFD0F4DF),
    darkAccentColor: Color(0xFF6EE7B7),
    darkSwatchColor: Color(0xFF286B49),
  ),
  yellow(
    '薄い黄',
    Color(0xFFFFF3C4),
    darkColor: Color(0xFF3E3216),
    darkOnColor: Color(0xFFFEF0C7),
    darkAccentColor: Color(0xFFFCD34D),
    darkSwatchColor: Color(0xFF9F7A22),
  ),
  red(
    '薄い赤',
    Color(0xFFFFE0E0),
    darkColor: Color(0xFF441F25),
    darkOnColor: Color(0xFFFFDADE),
    darkAccentColor: Color(0xFFFCA5A5),
    darkSwatchColor: Color(0xFFA13842),
  ),
  orange(
    '薄い橙',
    Color(0xFFFFE8D6),
    darkColor: Color(0xFF432A19),
    darkOnColor: Color(0xFFFFE4CC),
    darkAccentColor: Color(0xFFFDBA74),
    darkSwatchColor: Color(0xFFA65928),
  );

  const ThemeColorOption(
    this.label,
    this.color, {
    required this.darkColor,
    required this.darkOnColor,
    required this.darkAccentColor,
    required this.darkSwatchColor,
  });

  final String label;
  final Color color;

  /// ダークモード時の選択背景色（サイドバー選択・チャット吹き出し・ナビ指標など）
  final Color darkColor;

  /// ダークモード時の選択背景の上に載せる文字・アイコン色
  final Color darkOnColor;

  /// ダークモード時のスイッチ・スライダー等のアクセント色
  final Color darkAccentColor;

  /// ダークモード時の設定画面スウォッチ色
  final Color darkSwatchColor;

  Color colorFor(Brightness brightness) =>
      brightness == Brightness.dark ? darkColor : color;

  Color onColorFor(Brightness brightness) =>
      brightness == Brightness.dark ? darkOnColor : const Color(0xFF111111);

  Color swatchColorFor(Brightness brightness) =>
      brightness == Brightness.dark ? darkSwatchColor : color;
}

/// 文字の大きさの倍率の範囲（1.0 が標準）と、スライダーの目盛りの数（0.1刻み）
const double kMinTextScale = 0.8;
const double kMaxTextScale = 2.0;
const int kTextScaleDivisions = 12;

/// 端末内だけで使う表示の個人設定（テーマカラー・ダークモード・文字の大きさ）。
class ThemeColorSettings extends ChangeNotifier {
  ThemeColorSettings({SharedPreferences? preferences})
    : this._(ThemeColorOption.blue, false, 1.0, preferences);

  ThemeColorSettings._(
    this._color,
    this._isDarkMode,
    this._textScale,
    this._preferences,
  );

  static Future<ThemeColorSettings> load() async {
    final preferences = await SharedPreferences.getInstance();
    return ThemeColorSettings.fromPreferences(preferences);
  }

  factory ThemeColorSettings.fromPreferences(SharedPreferences preferences) {
    final savedName = preferences.getString(storageKey);
    final color = ThemeColorOption.values.firstWhere(
      (option) => option.name == savedName,
      orElse: () => ThemeColorOption.blue,
    );
    return ThemeColorSettings._(
      color,
      preferences.getBool(darkModeStorageKey) ?? false,
      _normalizeTextScale(preferences.getDouble(textScaleStorageKey) ?? 1.0),
      preferences,
    );
  }

  @visibleForTesting
  static const storageKey = 'theme_color_option';

  @visibleForTesting
  static const darkModeStorageKey = 'theme_dark_mode';

  @visibleForTesting
  static const textScaleStorageKey = 'text_scale';

  /// 範囲内に収めて、0.1刻みにそろえる
  static double _normalizeTextScale(double value) =>
      (value.clamp(kMinTextScale, kMaxTextScale) * 10).round() / 10;

  ThemeColorOption _color;
  bool _isDarkMode;
  double _textScale;
  final SharedPreferences? _preferences;

  ThemeColorOption get color => _color;
  bool get isDarkMode => _isDarkMode;

  /// 文字の大きさの倍率。端末の文字サイズ設定に掛け合わせて使う
  double get textScale => _textScale;

  Future<bool> setTextScale(double value) async {
    final next = _normalizeTextScale(value);
    if (_textScale == next) return true;
    final saved =
        await _preferences?.setDouble(textScaleStorageKey, next) ?? true;
    if (!saved) return false;
    _textScale = next;
    notifyListeners();
    return true;
  }

  Future<bool> setColor(ThemeColorOption value) async {
    if (_color == value) return true;
    final saved = await _preferences?.setString(storageKey, value.name) ?? true;
    if (!saved) return false;
    _color = value;
    notifyListeners();
    return true;
  }

  Future<bool> setDarkMode(bool value) async {
    if (_isDarkMode == value) return true;
    final saved = await _preferences?.setBool(darkModeStorageKey, value) ?? true;
    if (!saved) return false;
    _isDarkMode = value;
    notifyListeners();
    return true;
  }
}
