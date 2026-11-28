import 'package:flutter/widgets.dart';

final RegExp _kanaOnly = RegExp(r'^[\u3041-\u3096\u30A1-\u30FA\u30FC]+$');

bool _isKana(String text) => text.isNotEmpty && _kanaOnly.hasMatch(text);

/// 姓・名の入力欄（[source]）に漢字が入力（確定）されたとき、ふりがなの欄（[target]）に
/// 読みを自動で入れる。
///
/// 日本語入力（IME）で変換中の「ひらがなの読み」を覚えておき、確定した時点でふりがなの欄に足す。
/// 読みが取れない入力（貼り付けなど）でも、ひらがな・カタカナだけの文字は、そのままふりがなにする。
///
/// ふりがなの欄は、あとから自由に編集できる。手で編集したあとは自動入力しない
/// （姓・名の欄を空にすると、また自動入力が始まる）。
/// 使い終わったら [dispose] を呼ぶ。
class KanaAutoFill {
  KanaAutoFill({required this.source, required this.target}) {
    source.addListener(_onSourceChanged);
  }

  final TextEditingController source;
  final TextEditingController target;

  /// 変換中の読み（ひらがな）。確定したらふりがなに足す
  String _reading = '';

  /// 確定済みの読みの合計
  String _base = '';

  /// 最後に自動入力で書いたふりがな。これと違えば、手で編集したとみなす
  String _lastWritten = '';

  /// 直前の姓・名の文字列（確定した文字が増えたことの判定用）
  String _previousText = '';

  void dispose() => source.removeListener(_onSourceChanged);

  void _write(String text) {
    _lastWritten = text;
    if (target.text == text) return;
    target.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
  }

  void _onSourceChanged() {
    final value = source.value;
    final text = value.text;

    // 空にしたら最初からやり直す
    if (text.isEmpty) {
      _reading = '';
      _base = '';
      _previousText = '';
      _write('');
      return;
    }

    // ふりがなを手で編集していたら、自動入力はしない
    if (target.text != _lastWritten) {
      _reading = '';
      _previousText = text;
      return;
    }

    final composing = value.composing;
    final composingNow = composing.isValid &&
        !composing.isCollapsed &&
        composing.end <= text.length;

    if (composingNow) {
      // 変換中。ひらがなだけの間は、それを読みとして覚える（漢字に変換されても読みは残る）
      final inside = composing.textInside(text);
      if (_isKana(inside)) _reading = inside;
      if (_reading.isNotEmpty) _write(_base + _reading);
    } else if (_reading.isNotEmpty) {
      // 確定した。変換中の読みを、確定済みの読みに足す
      _base += _reading;
      _reading = '';
      _write(_base);
    } else if (text.length > _previousText.length &&
        text.startsWith(_previousText)) {
      // 日本語入力を通さずに増えた文字（貼り付けなど）。かなだけならそのまま読みにする
      final added = text.substring(_previousText.length);
      if (_isKana(added)) {
        _base += added;
        _write(_base);
      }
    }
    _previousText = text;
  }
}
