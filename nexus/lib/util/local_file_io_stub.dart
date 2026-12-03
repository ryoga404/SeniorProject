import 'dart:typed_data';

Future<Uint8List> readLocalFileBytes(String path) {
  throw UnsupportedError('Local file path reading is not supported on Web.');
}

Future<void> writeDesktopLocalFileBytes(String path, Uint8List bytes) async {}
