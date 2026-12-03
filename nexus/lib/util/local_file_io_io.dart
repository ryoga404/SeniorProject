import 'dart:io';
import 'dart:typed_data';

Future<Uint8List> readLocalFileBytes(String path) => File(path).readAsBytes();

Future<void> writeDesktopLocalFileBytes(String path, Uint8List bytes) async {
  // モバイルは bytes を渡すだけで保存される。デスクトップは保存先のパスだけが返るので自分で書く
  if (!Platform.isAndroid && !Platform.isIOS) {
    await File(path).writeAsBytes(bytes, flush: true);
  }
}
