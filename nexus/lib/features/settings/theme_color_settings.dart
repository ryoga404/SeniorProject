import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

enum ThemeColorOption {
  blue('薄い青', Color(0xFFDCEBFF)),
  green('薄い緑', Color(0xFFDDF4E4)),
  yellow('薄い黄', Color(0xFFFFF3C4)),
  red('薄い赤', Color(0xFFFFE0E0)),
  orange('薄い橙', Color(0xFFFFE8D6));

  const ThemeColorOption(this.label, this.color);

  final String label;
  final Color color;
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
