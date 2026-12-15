# SeniorProject
KCSK 令和８年度卒業研究（令和９卒）リポジトリ

## iOS アプリの導入・更新（AltStore Classic / SideStore）

Apple Developer Program 未加入（無料 Apple ID）環境では、カスタムソース URL を使って **AltStore Classic** または **SideStore** 経由で Nexus をインストール・更新できます。

- **対応 OS**: iOS 15.0 以降
- **カスタムソース URL（AltStore / SideStore 共通）**:
  `https://ryoga404.github.io/SeniorProject/source.json`

### 方法 1：AltStore Classic（推奨・VPN アプリ不要）

ループバック VPN アプリ（StosVPN / LocalDevVPN 等）が不要で、SideStore のバージョン依存（0.6.4 以前のサインイン 503 エラー等）の影響を受けずに安定して利用できます。  
※Nexus のインストール・アップデート・7 日ごとのリフレッシュ時は、PC で **AltServer** を起動し、iPhone と **USB ケーブル接続（最も確実）** または **同じ Wi-Fi（Wi-Fi 同期有効）** で通信できる状態にします。

#### 事前準備（Windows の場合）

公式手順：https://faq.altstore.io/altstore-classic/how-to-install-altstore-windows

1. **Microsoft Store から最新版の iTunes をインストール**
   Microsoft Store で **iTunes** を検索してインストールする（**iCloud for Windows は不要**）。
2. **AltServer をインストールして管理者として起動**
   - 公式サイト（https://altstore.io ）から Windows 用 **AltServer**（`AltInstaller.zip`）をダウンロードし、ZIP を展開して **`Setup.exe`** を実行する。
   - Windows タスクバーの検索で **`AltServer`** を探し、**「管理者として実行」** で起動する。
   - Windows ファイアウォールの確認が出たら **プライベートネットワークへのアクセスを許可** する（タスクバー右下の通知領域 `^` 内に AltServer アイコンが表示される）。
3. **iPhone を USB 接続して iTunes で認識させる**
   - iPhone のロックを解除して USB ケーブルで PC に接続し、iPhone 側で **「このコンピュータを信頼」** をタップ（パスコード入力）。
   - **iTunes** を起動して Apple Account でサインインする。
   - 無線（同じ Wi-Fi）でも更新したい場合は、iTunes 左上の iPhone アイコン → 概要の **「Wi-Fi 経由でこの iPhone と同期」** にチェックを入れて **適用** する（※USB 有線接続のまま使う場合は省略しても動作します）。
4. **AltStore 本体を iPhone へ転送**
   タスクバー右下の **AltServer アイコン**をクリック → **「Install AltStore」→ 自分の iPhone** を選択し、Apple Account のメールアドレスとパスワードを入力する（完了後、ホーム画面に AltStore が表示されない場合は iPhone を再起動）。
5. **iPhone 側の信頼・デベロッパモード設定**
   - **設定 > 一般 > VPN とデバイス管理** で自分の Apple Account をタップし、**信頼** する（iOS 18 以降は **「許可して再起動」** が出たら指示に従って再起動）。
   - iOS 16 以降は **設定 > プライバシーとセキュリティ > デベロッパモード** をオンにして再起動する。

#### 事前準備（macOS の場合）

1. 公式サイト（https://altstore.io ）から macOS 用 **AltServer** をインストールして起動する。
2. iPhone を USB ケーブルで接続して「このコンピュータを信頼」をタップし、無線更新も使う場合は Finder で **「Wi-Fi 接続時にこの iPhone を表示」** を有効化する。
3. メニューバーの **AltServer → Install AltStore → 自分の iPhone** から転送し、iPhone 側で上記手順 5（信頼・デベロッパモード）を実施する。

#### Nexus のインストール・アップデート（Windows / macOS 共通）

1. PC で **AltServer** を起動し、iPhone を **USB ケーブルで接続**（または Wi-Fi 同期有効状態で **同じ Wi-Fi** に接続）する。
   - ※学内 Wi-Fi 等で端末間通信が遮断されている環境や「Could not find AltServer」が出る場合は **USB 有線接続** を使用してください。
2. iPhone / iPad で **AltStore** を開き、**Sources > `+`** に上記のソース URL を貼り付けて追加する。
3. 追加されたソース（**Nexus**）から **Nexus** を選び、インストールする。
4. アップデートや 7 日ごとのリフレッシュも、AltServer 起動中（USB 有線または同じ Wi-Fi）に AltStore から実行できます。

### 方法 2：SideStore ＋ 公式 WireGuard アプリ（PC なしで更新したい場合）

StosVPN / LocalDevVPN が App Store から削除されているため、App Store の公式 **WireGuard** アプリを使用します。  
※SideStore は **`0.7.0-alpha` 以降（または最新の `nightly`）** を使用してください（`0.6.4` 以前は Apple サーバー側変更によりサインイン時に 503 エラーとなり、`0.6.2` は WireGuard 非対応です）。

#### 事前準備（初回のみ PC・USB 接続が必要）

公式手順：https://docs.sidestore.io/docs/installation/prerequisites

1. **iPhone に WireGuard をインストール**
   App Store から公式の **WireGuard**（無料）をインストールする。
2. **`SideStore.conf` を WireGuard へ読み込む**
   SideStore 公式ドキュメント（https://docs.sidestore.io ）の WireGuard ガイドから `SideStore.conf` を iPhone にダウンロードし、WireGuard アプリの **`+` →「ファイルまたはアーカイブから作成」** でインポートする。
3. **PC（Windows / macOS / Linux）から SideStore 本体をインストール**
   - **Windows の場合（64-bit 版 Windows 8 以降。32-bit 版・Windows 10 on ARM は非対応）**：
     1. **iTunes** をインストールする（Microsoft Store 版または Apple 公式配布版 https://www.apple.com/itunes/download/win64 。SideStore 公式では Apple 公式配布版を推奨。どちらでも認識しない場合は Microsoft Store の **Apple デバイス** アプリを試す。**iCloud は不要**）。
     2. **iLoader** のインストーラー（`.msi` 推奨、または `.exe`）を実行してインストールする。
   - **共通操作**：iPhone を USB ケーブルで接続して「信頼」をタップ → **iLoader** を起動して Apple Account でサインイン（**大文字・小文字を区別**）→ 自分の iPhone を選択して SideStore をインストールする（ペアリングファイルも同時に配置されます）。
4. **iPhone 側の信頼・デベロッパモード設定**
   - **設定 > 一般 > VPN とデバイス管理** で自分の Apple Account を **信頼** する（iOS 18 以降は **「許可して再起動」** に従う）。
   - iOS 16 以降は **設定 > プライバシーとセキュリティ > デベロッパモード** をオンにして再起動する。
5. **WireGuard をオンにして SideStore を初回リフレッシュ**
   **Wi-Fi 接続中**に WireGuard の `SideStore` トンネルをオンにし、SideStore を開いて手順 3 と同じ Apple Account でサインインする。**My Apps** タブから SideStore 横の残り日数ボタンをタップして初回リフレッシュを実行すれば準備完了（以降は USB ケーブルを外して運用できます）。

#### Nexus のインストール・アップデート

1. **Wi-Fi 接続中**に WireGuard の `SideStore` トンネルをオンにする。
2. iPhone / iPad で **SideStore** を開く。
3. 初回は **Sources > `+`** に上記のソース URL を貼り付けて追加し、**Nexus** をインストールする。
4. アップデート時は **Sources** または **My Apps** を最新の状態に更新し、Nexus のアップデートを実行する。

### 無料 Apple ID 利用時の注意

- サイドロードしたアプリは **7 日ごとにリフレッシュ（再署名）** が必要です（AltStore Classic は PC の AltServer 起動状態で USB 有線または同じ Wi-Fi から実行、SideStore は Wi-Fi 接続 ＋ WireGuard の `SideStore` トンネルをオンにして実行）。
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

