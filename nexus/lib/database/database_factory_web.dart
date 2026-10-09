import 'package:sqflite/sqflite.dart';
import 'package:sqflite_common_ffi_web/sqflite_ffi_web.dart';

/// Web（ブラウザ）では、sqlite3 の WebAssembly 版を使う。データはブラウザ内（IndexedDB）に保存される。
///
/// 事前に `dart run sqflite_common_ffi_web:setup` を実行して、`web/` に
/// `sqlite3.wasm` と `sqflite_sw.js` を置いておく必要がある（無いと起動時にエラーになる）。
void initializeDatabaseFactory() {
  databaseFactory = databaseFactoryFfiWeb;
}
