import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform;

import '../24/f24_flag.dart';
import 'ar_gate_env.dart';

const String _digest =
    '3c102dddef2ee282ac50e98aabf02a5a57d6e14da36e224b7c8f0c094961a367';

/// ログイン欄の入力が隠し機能の起動コードと一致するか判定する。
///
/// スマホ（Android / iOS）および対応 XR ヘッドセット（PICO 4 等）だけが対象。
class ArGate {
  ArGate._();

  /// スマホ端末（Android / iOS）または対応 XR ヘッドセットで動作しているか。
  static bool isSupportedPlatform() {
    if (!kF24On) return false;
    return defaultTargetPlatform == TargetPlatform.android ||
        defaultTargetPlatform == TargetPlatform.iOS ||
        isXrHeadsetEnvironment();
  }

  /// 入力文字列が起動コードと一致すれば true を返す。
  static bool matches(String input) {
    if (!isSupportedPlatform()) return false;
    final normalized = input.trim().toLowerCase();
    if (normalized.isEmpty) return false;
    return sha256.convert(utf8.encode(normalized)).toString() == _digest;
  }
}
