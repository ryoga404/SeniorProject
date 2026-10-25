import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'chat.dart';

/// 装飾の種類。値は記号の文字（`[b]` の b など）
enum ChatFormat {
  bold('b'),
  italic('i'),
  underline('u');

  const ChatFormat(this.code);

  final String code;
}

/// 入力欄の選択範囲に装飾を付ける（すでに付いていれば外す）。
///
/// 範囲の前後に `[b]` と `[/b]` のような記号を挟む。何も選んでいなければ、記号を対で入れて
/// その間にカーソルを置く（そのまま打ち始めれば装飾つきになる）。
/// 選択範囲のすぐ外側がちょうどその記号なら、記号を取り除く（もう一度押すと元に戻る）。
TextEditingValue toggleChatFormat(TextEditingValue value, ChatFormat format) {
  final open = '[${format.code}]';
  final close = '[/${format.code}]';
  final text = value.text;
  final selection = value.selection;
  // 入力欄にフォーカスが無いなど、選択が無いときは末尾にカーソルがあるものとする
  final start = selection.isValid ? selection.start : text.length;
  final end = selection.isValid ? selection.end : text.length;

  final before = text.substring(0, start);
  final middle = text.substring(start, end);
  final after = text.substring(end);

  if (before.endsWith(open) && after.startsWith(close)) {
    return TextEditingValue(
      text:
          before.substring(0, before.length - open.length) +
          middle +
          after.substring(close.length),
      selection: TextSelection(
        baseOffset: start - open.length,
        extentOffset: end - open.length,
      ),
    );
  }
  return TextEditingValue(
    text: '$before$open$middle$close$after',
    selection: TextSelection(
      baseOffset: start + open.length,
      extentOffset: end + open.length,
    ),
  );
}

TextStyle _segmentStyle(ChatSegment segment) => TextStyle(
  fontWeight: segment.bold ? FontWeight.bold : null,
  fontStyle: segment.italic ? FontStyle.italic : null,
  decoration: segment.underline ? TextDecoration.underline : null,
);

/// 表示用の本文。装飾の記号は取り除き、太字・斜体・下線を付ける
TextSpan chatMessageSpan(String body, {TextStyle? style}) {
  return TextSpan(
    style: style,
    children: [
      for (final segment in parseChatMarkup(body))
        if (!segment.isTag)
          TextSpan(text: segment.text, style: _segmentStyle(segment)),
    ],
  );
}

/// 入力欄の文字に、その場で装飾を見せるコントローラー。
///
/// 装飾の記号（`[b]` など）は消さずに薄い色で残し、その間の文字だけに太字・斜体・下線を付ける。
/// 日本語入力の変換中の下線は、そのまま残す。
class ChatRichTextController extends TextEditingController {
  ChatRichTextController({super.text});

  @override
  TextSpan buildTextSpan({
    required BuildContext context,
    TextStyle? style,
    required bool withComposing,
  }) {
    final base = style ?? const TextStyle();
    final tagColor = Theme.of(context).colorScheme.outline;
    final composing = withComposing && value.isComposingRangeValid
        ? value.composing
        : TextRange.empty;

    final children = <InlineSpan>[];
    var offset = 0;
    for (final segment in parseChatMarkup(text)) {
      final start = offset;
      final end = start + segment.text.length;
      offset = end;
      final segmentStyle = segment.isTag
          ? TextStyle(color: tagColor)
          : _segmentStyle(segment);

      final overlaps =
          !composing.isCollapsed &&
          composing.start < end &&
          composing.end > start;
      if (!overlaps) {
        children.add(TextSpan(text: segment.text, style: segmentStyle));
        continue;
      }
      // 変換中の範囲だけに下線を付けるため、この部分を最大3つに分ける
      final from = math.max(composing.start, start) - start;
      final to = math.min(composing.end, end) - start;
      if (from > 0) {
        children.add(
          TextSpan(text: segment.text.substring(0, from), style: segmentStyle),
        );
      }
      children.add(
        TextSpan(
          text: segment.text.substring(from, to),
          style: segmentStyle.merge(
            const TextStyle(decoration: TextDecoration.underline),
          ),
        ),
      );
      if (to < segment.text.length) {
        children.add(
          TextSpan(text: segment.text.substring(to), style: segmentStyle),
        );
      }
    }
    return TextSpan(style: base, children: children);
  }
}
