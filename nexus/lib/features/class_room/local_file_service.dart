import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show kIsWeb;

/// 端末のファイル選択ダイアログで選ばれたファイル。
///
/// 中身は大きいことがあるので、選んだ時点では読み込まず、必要になったとき
/// [readBytes] で読む（大きさの確認は [size] でできる）。
class PickedLocalFile {
  const PickedLocalFile({
    required this.name,
    required this.size,
    required this.readBytes,
  });

  /// ファイル名（フォルダを含まない）
  final String name;

  /// ファイルサイズ（バイト）
  final int size;

  /// ファイルの中身を読む
  final Future<Uint8List> Function() readBytes;
}

/// 端末のローカルファイルとのやり取り（選んでアップロード・保存してダウンロード）。
///
/// 画面から直接プラグインを呼ばず、この窓口を通す。テストでは偽物に差し替える。
abstract class LocalFileService {
  /// ファイル選択ダイアログを開いて、選ばれたファイル（複数可）を返す。
  /// キャンセルされたら空のリスト
  Future<List<PickedLocalFile>> pickFiles();

  /// 保存先を選ぶダイアログを開いて、[bytes] を [name] として保存する。
  /// 保存したら true、キャンセルされたら false
  Future<bool> saveFile(String name, Uint8List bytes);
}

/// `file_picker` を使った実装。
///
/// Linux では `zenity` か `kdialog` が必要（無いとダイアログが開かない）。
///
/// Web（ブラウザ）ではファイルのパスがない（`PlatformFile.path` に触ると例外になる）ので、
/// 選んだ時点で中身をメモリに読み込んで渡す。保存はブラウザのダウンロードになる。
class FilePickerLocalFileService implements LocalFileService {
  const FilePickerLocalFileService();

  @override
  Future<List<PickedLocalFile>> pickFiles() async {
    final result = await FilePicker.platform.pickFiles(
      allowMultiple: true,
      withData: kIsWeb,
    );
    if (result == null) return const [];

    final picked = <PickedLocalFile>[];
    for (final file in result.files) {
      if (kIsWeb) {
        final bytes = file.bytes;
        if (bytes == null) continue;
        picked.add(
          PickedLocalFile(
            name: file.name,
            size: file.size,
            readBytes: () async => bytes,
          ),
        );
      } else {
        final path = file.path;
        if (path == null) continue;
        picked.add(
          PickedLocalFile(
            name: file.name,
            size: file.size,
            readBytes: () => File(path).readAsBytes(),
          ),
        );
      }
    }
    return picked;
  }

  @override
  Future<bool> saveFile(String name, Uint8List bytes) async {
    final path = await FilePicker.platform.saveFile(
      dialogTitle: 'ファイルを保存',
      fileName: name,
      bytes: bytes,
    );
    // ブラウザは bytes を渡すとダウンロードが始まる（保存先のパスは返らない）
    if (kIsWeb) return true;
    if (path == null) return false;
    // モバイルは bytes を渡すだけで保存される。デスクトップは保存先のパスだけが返るので自分で書く
    if (!Platform.isAndroid && !Platform.isIOS) {
      await File(path).writeAsBytes(bytes, flush: true);
    }
    return true;
  }
}
