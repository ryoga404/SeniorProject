/// 対応していない環境用の入れ物。通常は使われない（Web か dart:io のどちらかが必ず選ばれる）。
void initializeDatabaseFactory() {
  throw UnsupportedError('この環境ではデータベースを初期化できません');
}
