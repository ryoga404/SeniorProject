import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform;
import 'package:flutter/services.dart';

const String _digest =
    'bfa0ec8bdf2946547879d50a68687ea32e2fa628db187357415858b633d194d9';

const int _length = 4;

/// 数字キー（上段とテンキー）。並び順がそのまま数字になる
final List<List<LogicalKeyboardKey>> _digitKeys = [
  [
    LogicalKeyboardKey.digit0,
    LogicalKeyboardKey.digit1,
    LogicalKeyboardKey.digit2,
    LogicalKeyboardKey.digit3,
    LogicalKeyboardKey.digit4,
    LogicalKeyboardKey.digit5,
    LogicalKeyboardKey.digit6,
    LogicalKeyboardKey.digit7,
    LogicalKeyboardKey.digit8,
    LogicalKeyboardKey.digit9,
  ],
  [
    LogicalKeyboardKey.numpad0,
    LogicalKeyboardKey.numpad1,
    LogicalKeyboardKey.numpad2,
    LogicalKeyboardKey.numpad3,
    LogicalKeyboardKey.numpad4,
    LogicalKeyboardKey.numpad5,
    LogicalKeyboardKey.numpad6,
    LogicalKeyboardKey.numpad7,
    LogicalKeyboardKey.numpad8,
    LogicalKeyboardKey.numpad9,
  ],
];

/// 続けて押されたキーが、登録済みのハッシュと一致するか調べる。
///
/// PC のキー操作だけが対象。スマホ・タブレット（ブラウザを含む）では常に一致しない
class F24Gate {
  String _typed = '';

  void clear() => _typed = '';

  /// キー入力を1つ受け取り、並びがそろったら true を返す
  bool accept(KeyEvent event) {
    if (defaultTargetPlatform == TargetPlatform.android ||
        defaultTargetPlatform == TargetPlatform.iOS) {
      return false;
    }
    // 離したときと、長押しの繰り返しは数えない
    if (event is! KeyDownEvent) return false;

    for (final keys in _digitKeys) {
      final digit = keys.indexOf(event.logicalKey);
      if (digit < 0) continue;
      _typed += '$digit';
      if (_typed.length > _length) {
        _typed = _typed.substring(_typed.length - _length);
      }
      if (_typed.length < _length) return false;
      if (sha256.convert(utf8.encode(_typed)).toString() != _digest) {
        return false;
      }
      clear();
      return true;
    }
    // 数字以外のキーを挟んだら、最初からやり直し
    clear();
    return false;
  }
}
