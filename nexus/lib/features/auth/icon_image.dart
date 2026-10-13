import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

/// アイコン画像の一辺のピクセル数。保存する画像はこの大きさの正方形（PNG）にそろえる。
const int kIconSize = 256;

/// アイコンに選べる元画像の大きさの上限（5MB）。これより大きい画像は読み込まずに断る
const int kMaxIconSourceBytes = 5 * 1024 * 1024;

/// アイコン画像を使えなかった（大きすぎる・画像として読めない）。メッセージはそのまま画面に出せる
class IconImageException implements Exception {
  const IconImageException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// 選んだ画像を、アイコン用の [kIconSize]×[kIconSize] の PNG にする。
///
/// 縦横の短いほうに合わせて中央を正方形に切り取り、縮小する（表示のときに丸く切り抜く）。
/// 大きな写真でもDBに入れる大きさは小さくなる。画像として読めなければ [IconImageException]。
Future<Uint8List> prepareIconImage(Uint8List source) async {
  if (source.isEmpty) {
    throw const IconImageException('画像が空です');
  }
  if (source.length > kMaxIconSourceBytes) {
    throw IconImageException(
      '画像が大きすぎます（${kMaxIconSourceBytes ~/ (1024 * 1024)}MB以内にしてください）',
    );
  }

  ui.Image image;
  try {
    final codec = await ui.instantiateImageCodec(source);
    try {
      image = (await codec.getNextFrame()).image;
    } finally {
      codec.dispose();
    }
  } catch (_) {
    throw const IconImageException('画像として読み込めませんでした（PNG・JPEG などを選んでください）');
  }

  try {
    final side = math.min(image.width, image.height).toDouble();
    final from = ui.Rect.fromLTWH(
      (image.width - side) / 2,
      (image.height - side) / 2,
      side,
      side,
    );
    final to = ui.Rect.fromLTWH(0, 0, kIconSize.toDouble(), kIconSize.toDouble());

    final recorder = ui.PictureRecorder();
    ui.Canvas(recorder, to).drawImageRect(
      image,
      from,
      to,
      ui.Paint()..filterQuality = ui.FilterQuality.high,
    );
    final picture = recorder.endRecording();
    final resized = await picture.toImage(kIconSize, kIconSize);
    try {
      final data = await resized.toByteData(format: ui.ImageByteFormat.png);
      if (data == null) {
        throw const IconImageException('画像を変換できませんでした');
      }
      return data.buffer.asUint8List();
    } finally {
      resized.dispose();
      picture.dispose();
    }
  } finally {
    image.dispose();
  }
}
