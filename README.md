# SeniorProject
KCSK 令和８年度卒業研究（令和９卒）リポジトリ

## iOS アプリの導入・更新（AltStore Classic / SideStore）

Apple Developer Program 未加入（無料 Apple ID）環境では、カスタムソース URL を使って **AltStore Classic** または **SideStore** 経由で Nexus をインストール・更新できます。

- **対応 OS**: iOS 15.0 以降
- **カスタムソース URL（AltStore / SideStore 共通）**:
  `https://ryoga404.github.io/SeniorProject/source.json`

### 方法 1：AltStore Classic（推奨・VPN アプリ不要）

ループバック VPN アプリ（StosVPN / LocalDevVPN 等）が不要で、SideStore のバージョン依存（0.6.4 以前のサインイン 503 エラー等）の影響を受けずに安定して利用できます。  
※アップデートや 7 日ごとのリフレッシュ時は、iPhone と同じ Wi-Fi 上で PC の AltServer を起動しておく必要があります。

#### 事前準備（初回のみ USB 接続）

1. **PC に AltServer をインストール**
   公式サイト（https://altstore.io ）から Mac / Windows 用の **AltServer** をダウンロードしてインストールする（Windows は **Microsoft Store 版の最新 iTunes** もインストール。iCloud は不要）。
2. **iPhone に AltStore を転送**
   iPhone と PC を USB ケーブルで接続して「このコンピュータを信頼」をタップし、iTunes（Windows）または Finder（Mac）で Wi-Fi 同期を有効化する。その後、PC のメニューバー（Mac）／タスクトレイ（Windows）の **AltServer → Install AltStore → 自分の iPhone** を選択して Apple Account でサインインする。
3. **iPhone 側の信頼・デベロッパモード設定**
   - **設定 > 一般 > VPN とデバイス管理** で自分の Apple Account を **信頼** する。
   - iOS 16 以降は **設定 > プライバシーとセキュリティ > デベロッパモード** をオンにして再起動する。

#### Nexus のインストール・アップデート

1. PC と iPhone が同じ Wi-Fi に接続され、PC で **AltServer** が起動している状態にする。
2. iPhone / iPad で **AltStore** を開き、**Sources > `+`** に上記のソース URL を貼り付けて追加する。
3. 追加されたソース（**Nexus**）から **Nexus** を選び、インストールする。
4. アップデートや 7 日ごとのリフレッシュも、同じ Wi-Fi 上で AltServer が起動していれば AltStore から無線で実行できます。

### 方法 2：SideStore ＋ 公式 WireGuard アプリ（PC なしで更新したい場合）

StosVPN / LocalDevVPN が App Store から削除されているため、App Store の公式 **WireGuard** アプリを使用します。  
※SideStore は **`0.7.0-alpha` 以降（または最新の `nightly`）** を使用してください（`0.6.4` 以前は Apple サーバー側変更によりサインイン時に 503 エラーとなり、`0.6.2` は WireGuard 非対応です）。

#### 事前準備（初回のみ PC 必要）

1. **iPhone に WireGuard をインストール**
   App Store から公式の **WireGuard**（無料）をインストールする。
2. **`SideStore.conf` を WireGuard へ読み込む**
   SideStore 公式ドキュメント（https://docs.sidestore.io ）の WireGuard ガイドから `SideStore.conf` を iPhone にダウンロードし、WireGuard アプリの **`+` →「ファイルまたはアーカイブから作成」** でインポートする。
3. **PC から SideStore 本体をインストール**
   PC（Mac / Windows / Linux）に **iLoader**（または **AltServer**。Windows は iTunes も必要。iCloud は不要）をインストールし、USB 接続した iPhone へ SideStore 本体を転送する（iLoader を使用するとペアリングファイルも同時に配置されます）。
4. **iPhone 側の信頼・デベロッパモード設定**
   - **設定 > 一般 > VPN とデバイス管理** で自分の Apple Account を **信頼** する。
   - iOS 16 以降は **設定 > プライバシーとセキュリティ > デベロッパモード** をオンにして再起動する。
5. **WireGuard をオンにして SideStore を初回リフレッシュ**
   **Wi-Fi 接続中**に WireGuard の `SideStore` トンネルをオンにし、SideStore を開いて手順 3 と同じ Apple Account でサインインする。**My Apps** タブから SideStore 本体の初回リフレッシュを実行すれば準備完了（以降は USB ケーブルを外して運用できます）。

#### Nexus のインストール・アップデート

1. **Wi-Fi 接続中**に WireGuard の `SideStore` トンネルをオンにする。
2. iPhone / iPad で **SideStore** を開く。
3. 初回は **Sources > `+`** に上記のソース URL を貼り付けて追加し、**Nexus** をインストールする。
4. アップデート時は **Sources** または **My Apps** を最新の状態に更新し、Nexus のアップデートを実行する。

### 無料 Apple ID 利用時の注意

- サイドロードしたアプリは **7 日ごとにリフレッシュ（再署名）** が必要です（AltStore Classic は同じ Wi-Fi 上の PC AltServer 起動状態で実行、SideStore は Wi-Fi 接続 ＋ WireGuard の `SideStore` トンネルをオンにして実行）。
- SideStore ＋ WireGuard 方式は **Wi-Fi 接続時のみ動作**します（普段のアプリ利用時は WireGuard をオフにして問題ありません）。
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

