import 'package:flutter/material.dart';

/// 「重要」を示す色。ホームの「重要」カードと、重要な通知のアイコンで使う

/// 薄い赤の背景
const Color kImportantSoft = Color(0xFFFDECEC);

/// 薄い赤の枠線
const Color kImportantLine = Color(0xFFF2C6C6);

/// 薄い赤の背景に載せる文字・アイコンの濃い赤
const Color kImportantInk = Color(0xFFA32D2D);

/// ライト／ダークに応じた「重要」カラー一式
class ImportantPalette {
  const ImportantPalette._({
    required this.soft,
    required this.line,
    required this.ink,
  });

  final Color soft;
  final Color line;
  final Color ink;

  static const light = ImportantPalette._(
    soft: kImportantSoft,
    line: kImportantLine,
    ink: kImportantInk,
  );

  static const dark = ImportantPalette._(
    soft: Color(0xFF351B1F),
    line: Color(0xFF6E313A),
    ink: Color(0xFFFCA5A5),
  );

  static ImportantPalette of(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark ? dark : light;
}
