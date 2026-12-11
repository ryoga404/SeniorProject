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

/// 端末内だけで使うテーマカラー設定。
class ThemeColorSettings extends ChangeNotifier {
  ThemeColorSettings({SharedPreferences? preferences})
    : this._(ThemeColorOption.blue, preferences);

  ThemeColorSettings._(this._color, this._preferences);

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
    return ThemeColorSettings._(color, preferences);
  }

  @visibleForTesting
  static const storageKey = 'theme_color_option';

  ThemeColorOption _color;
  final SharedPreferences? _preferences;

  ThemeColorOption get color => _color;

  Future<bool> setColor(ThemeColorOption value) async {
    if (_color == value) return true;
    final saved = await _preferences?.setString(storageKey, value.name) ?? true;
    if (!saved) return false;
    _color = value;
    notifyListeners();
    return true;
  }
}
