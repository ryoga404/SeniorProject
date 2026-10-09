/// 実行環境（Web / Linux・Windows・モバイル）に合わせた sqflite の初期化。
///
/// Web 専用のパッケージ（sqflite_common_ffi_web）と、dart:ffi を使うパッケージ
/// （sqflite_common_ffi）は、片方の環境ではコンパイルできない。
/// そのため、環境ごとにファイルを分けて、条件付きエクスポートで切り替える。
///
/// - Web: database_factory_web.dart
/// - Linux / Windows / Android / iOS / macOS: database_factory_io.dart
export 'database_factory_stub.dart'
    if (dart.library.js_interop) 'database_factory_web.dart'
    if (dart.library.io) 'database_factory_io.dart';
