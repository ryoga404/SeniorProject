# SeniorProject
KCSK 令和８年度卒業研究（令和９卒）リポジトリ

## iOS アプリの導入・更新（SideStore）

Apple Developer Program 未加入（無料 Apple ID）環境では、SideStore ＋ 公式 WireGuard アプリ経由で Nexus をインストール・PC なしで更新できます。

- **対応 OS**: iOS 15.0 以降（初回セットアップ時のみ PC・USB ケーブルが必要）
- **SideStore ソース URL**:
  `https://ryoga404.github.io/SeniorProject/source.json`

### 事前準備：SideStore ＋ WireGuard の導入（初回のみ PC 必要）

StosVPN / LocalDevVPN が App Store から削除されているため、App Store の公式 **WireGuard** アプリを使用します。

1. **iPhone に WireGuard をインストール**
   App Store から公式の **WireGuard**（無料）をインストールする。
2. **`SideStore.conf` を WireGuard へ読み込む**
   SideStore 公式ドキュメント（https://docs.sidestore.io ）の WireGuard ガイドから `SideStore.conf` を iPhone にダウンロードし、WireGuard アプリの **`+` →「ファイルまたはアーカイブから作成」** でインポートする。
3. **PC から SideStore 本体をインストール**
   PC（Mac / Windows / Linux）に **iLoader**（または **AltServer**。Windows のみ Microsoft Store 版以外の iTunes / iCloud も必要）をインストールし、USB 接続した iPhone へ SideStore 本体を転送する（iLoader を使用するとペアリングファイルも同時に配置されます）。
4. **iPhone 側の信頼・デベロッパモード設定**
   - **設定 > 一般 > VPN とデバイス管理** で自分の Apple Account を **信頼** する。
   - iOS 16 以降は **設定 > プライバシーとセキュリティ > デベロッパモード** をオンにして再起動する。
5. **WireGuard をオンにして SideStore を初回リフレッシュ**
   **Wi-Fi 接続中**に WireGuard の `SideStore` トンネルをオンにし、SideStore を開いて手順 3 と同じ Apple Account でサインインする。**My Apps** タブから SideStore 本体の初回リフレッシュを実行すれば準備完了（以降は USB ケーブルを外して運用できます）。

### Nexus のインストール手順

1. **Wi-Fi 接続中**に WireGuard の `SideStore` トンネルをオンにする。
2. iPhone / iPad で **SideStore** を開く。
3. 下部メニューの **Sources** を開き、右上の **`+`** をタップする。
4. 上記のソース URL を貼り付けて追加する。
5. 追加されたソース（**Nexus**）から **Nexus** を選び、**Install**（または **GET**）をタップしてインストールする。

### アップデート手順

1. **Wi-Fi 接続中**に WireGuard の `SideStore` トンネルをオンにする。
2. SideStore を開き、**Sources** または **My Apps** を最新の状態に更新する。
3. Nexus に新しいバージョンが表示されたら、アップデートを実行する。

### 無料 Apple ID 利用時の注意

- サイドロードしたアプリは **7 日ごとに SideStore 上でのリフレッシュ（再署名）** が必要です（実行時は Wi-Fi 接続 ＋ WireGuard の `SideStore` トンネルをオンにしてください）。
- WireGuard 方式は **Wi-Fi 接続時のみ動作**します（普段のアプリ利用時は WireGuard をオフにして問題ありません）。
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

