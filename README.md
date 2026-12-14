# SeniorProject
KCSK 令和８年度卒業研究（令和９卒）リポジトリ

## iOS アプリの導入・更新（SideStore）

Apple Developer Program 未加入（無料 Apple ID）環境では、SideStore 経由で Nexus をインストール・更新できます。

- **対応 OS**: iOS 15.0 以降（SideStore 導入済み端末）
- **SideStore ソース URL**:
  `https://ryoga404.github.io/SeniorProject/source.json`

### 初回インストール手順

1. iPhone / iPad で **SideStore** を開く。
2. 下部メニューの **Sources** を開き、右上の **`+`** をタップする。
3. 上記のソース URL を貼り付けて追加する。
4. 追加されたソース（**Nexus**）から **Nexus** を選び、**Install**（または **GET**）をタップしてインストールする。

### アップデート手順

1. SideStore を開き、**Sources** または **My Apps** を最新の状態に更新する。
2. Nexus に新しいバージョンが表示されたら、アップデートを実行する。

### 無料 Apple ID 利用時の注意

- サイドロードしたアプリは **7 日ごとに SideStore 上でのリフレッシュ（再署名）** が必要です。
- 無料 Apple ID では **同時アクティブ最大 3 アプリ・週 10 App ID** の制限があります（Nexus は App Extension を持たないため App ID を 1 個のみ消費します）。

## iOS リリース手順（開発者向け）

- **タグプッシュによる公開**:
  `git tag v1.0.0 && git push origin v1.0.0` を実行すると、[`.github/workflows/build-ios-ipa.yml`](.github/workflows/build-ios-ipa.yml) が未署名 `.ipa` をビルドして GitHub Releases へ公開し、`gh-pages` ブランチの `source.json` を自動更新します。
- **手動実行**:
  GitHub の **Actions** タブから **Build and Release iOS IPA (SideStore)** → **Run workflow** を実行できます（`publish_release` をオフにすると Artifact 出力のみの確認ができます）。
- **初回リリース前の GitHub リポジトリ設定**:
  1. リポジトリの公開範囲が **Public** であること。
  2. **Settings > Actions > General > Workflow permissions** で **Read and write permissions** が有効であること。
  3. 初回リリースにより `gh-pages` ブランチが作成された後、**Settings > Pages > Build and deployment** で Source を **Deploy from a branch**、Branch を **`gh-pages` / `/ (root)`** に設定すること。

