import 'dart:js_interop';
import 'dart:js_interop_unsafe';

/// Chrome / Android Chrome の WebRTC 音声受信バッファ（NetEQ）肥大化を抑えるためのヒント設定。
///
/// 未対応ブラウザ（Safari 等）では安全にスキップする。
void applyAudioJitterBufferHint(Object? receiver, {int targetMs = 50}) {
  if (receiver == null) return;
  try {
    final dynamic dyn = receiver;
    final Object? rawJs = dyn.jsRtpReceiver;
    if (rawJs == null) return;
    final jsObj = rawJs as JSObject;
    if (jsObj.hasProperty('jitterBufferTarget'.toJS).toDart) {
      jsObj.setProperty('jitterBufferTarget'.toJS, targetMs.toJS);
    }
    if (jsObj.hasProperty('playoutDelayHint'.toJS).toDart) {
      jsObj.setProperty('playoutDelayHint'.toJS, (targetMs / 1000.0).toJS);
    }
  } catch (_) {}
}
