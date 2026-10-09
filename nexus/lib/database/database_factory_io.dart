import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform;
import 'package:sqflite/sqflite.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart'
    show databaseFactoryFfi, sqfliteFfiInit;

/// Linux / Windows では標準の sqflite が動かないため、FFI 版に切り替える。
/// Android / iOS / macOS では何もしない（標準の sqflite をそのまま使う）。
void initializeDatabaseFactory() {
  switch (defaultTargetPlatform) {
    case TargetPlatform.linux:
    case TargetPlatform.windows:
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
    case TargetPlatform.android:
    case TargetPlatform.iOS:
    case TargetPlatform.macOS:
    case TargetPlatform.fuchsia:
      break;
  }
}
