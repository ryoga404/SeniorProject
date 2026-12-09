import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform;
import 'package:flutter/services.dart';

import 'f24_flag.dart';

const String _digest =
    '538d7d9fe78e7baac47a9fbd6f2c68845ecca72dbdc2b47b4c5a0f5620ab8e93';

const int _length = 5;

/// 続けて押されたキーが、登録済みのハッシュと一致するか調べる。
///
/// PC のキー操作だけが対象。スマホ・タブレット（ブラウザを含む）では常に一致しない
class F24Gate {
  String _typed = '';

  void clear() => _typed = '';

  /// キー入力を1つ受け取り、並びがそろったら true を返す
  bool accept(KeyEvent event) {
    if (!kF24On) return false;
    if (defaultTargetPlatform == TargetPlatform.android ||
        defaultTargetPlatform == TargetPlatform.iOS) {
      return false;
    }
    // 離したときと、長押しの繰り返しは数えない
    if (event is! KeyDownEvent) return false;

    // 修飾キー（Shift など）だけの入力は無視する
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.shiftLeft ||
        key == LogicalKeyboardKey.shiftRight ||
        key == LogicalKeyboardKey.capsLock) {
      return false;
    }

    // 文字キー（a〜z）。大文字・小文字は区別しない
    final label = key.keyLabel.toLowerCase();
    if (label.length != 1 ||
        label.codeUnitAt(0) < 0x61 ||
        label.codeUnitAt(0) > 0x7a) {
      // それ以外のキーを挟んだら、最初からやり直し
      clear();
      return false;
    }

    _typed += label;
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
}
