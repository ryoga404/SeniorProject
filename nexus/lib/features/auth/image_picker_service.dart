import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show kIsWeb;

import '../../util/local_file_io.dart';
import '../class_room/local_file_service.dart' show PickedLocalFile;

/// アイコンにする画像を、端末から選ぶ窓口。
///
/// 画面から直接プラグインを呼ばず、この窓口を通す。テストでは偽物に差し替える。
abstract class ImagePickerService {
  /// 画像を選ぶダイアログを開いて、選ばれたファイルを返す。キャンセルされたら null
  Future<PickedLocalFile?> pickImage();
}

/// `file_picker` を使った実装（画像ファイルだけを選べる）。
///
/// Linux では `zenity` か `kdialog` が必要（無いとダイアログが開かない）。
class FilePickerImagePicker implements ImagePickerService {
  const FilePickerImagePicker();

  @override
  Future<PickedLocalFile?> pickImage() async {
    // Web ではファイルのパスが無いので、中身を一緒に受け取る
    final result = await FilePicker.platform.pickFiles(
      type: FileType.image,
      withData: kIsWeb,
    );
    if (result == null || result.files.isEmpty) return null;

    final file = result.files.first;
    final bytes = file.bytes;
    final path = kIsWeb ? null : file.path;
    if (bytes == null && path == null) return null;

    return PickedLocalFile(
      name: file.name,
      size: file.size,
      readBytes: () async => bytes ?? await readLocalFileBytes(path!),
    );
  }
}
