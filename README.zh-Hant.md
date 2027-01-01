<p align="center">
  <img src="assets/icons/app_icon.png" width="112" alt="Nauterm 應用程式圖示">
</p>

<h1 align="center">Nauterm</h1>

<p align="center">
  桌面終端、SSH 與 SFTP 客戶端，資料全程加密，始終由你掌控。
</p>

<p align="center">
  <a href="https://github.com/korvect/nauterm/releases"><img alt="GitHub 版本" src="https://img.shields.io/github/v/release/korvect/nauterm?display_name=tag&sort=semver"></a>
  <a href="LICENSE"><img alt="授權條款：原始碼可用" src="https://img.shields.io/badge/license-MIT%20with%20Commons%20Clause-blue"></a>
  <img alt="平台：macOS、Linux、Windows" src="https://img.shields.io/badge/platforms-macOS%20%7C%20Linux%20%7C%20Windows-5c6ac4">
</p>

<p align="center">
  <a href="README.md">English</a> · <a href="README.zh-CN.md">简体中文</a> · 繁體中文 · <a href="README.es.md">Español</a> · <a href="README.eo.md">Esperanto</a>
</p>

Nauterm 將本地終端、遠端連線、檔案傳輸、連接埠轉發、可重用的命令和加密同步整合到一個桌面應用程式中。資料存放在哪裡由你決定：本地資料始終加密保存，同步服務商只能看到密文。

![Nauterm 工作區](assets/screenshots/workspace.png)

> [!IMPORTANT]
> Nauterm 仍在積極開發中。`0.x` 系列版本可能會調整設定或儲存格式，在重要的工作裝置上升級前，請先閱讀版本說明。目前的重點是完善現有功能，而不是增加新功能。

## 兩個客戶端，同一個內核

Nauterm 提供兩個功能相同、共用 Rust 內核的桌面客戶端，區別僅在於介面技術棧。

| 客戶端 | 介面技術棧 | 發布名稱 |
| --- | --- | --- |
| **Nauterm** | Flutter，透過 FFI 調用 Rust 內核 | `Nauterm X.Y.Z` |
| **Nauterm RS** | 基於 [GPUI](https://www.gpui.rs) 的原生 Rust 客戶端 | `Nauterm RS X.Y.Z` |

兩個客戶端各自保存本地資料庫、設定、系統憑證和工作區狀態，但使用相同的同步格式。只要設定同一個同步目標和主密鑰，就能在兩者之間同步主機等資源。

## 功能

**終端與連線**

- 本地 Shell，以及 SSH、Mosh、Telnet 和串口連線
- 多分頁、分屏和以工作區為中心的導覽
- 針對高延遲 SSH 連線的自適應本地預測回顯
- 主機密鑰驗證，並託管 `known_hosts` 檔案
- 支援密碼、私鑰、憑證、FIDO2 安全密鑰、可重用身份、代理和啟動命令
- 後量子 SSH：支援 `mlkem768x25519` 和 `sntrup761x25519` 金鑰交換，以及與 OpenSSH 10.7 相容的 `MLDSA44-ED25519`、`MLDSA87-P384` 混合密鑰
- 本地、遠端和動態（SOCKS5）連接埠轉發
- 可從其他應用程式開啟 `ssh://`、`sftp://` 和 `telnet://` 連結

**檔案與日常工作流程**

- SFTP 檔案瀏覽器，支援並行、分塊和續傳
- 使用你慣用的本地編輯器編輯遠端檔案
- 從 CSV、OpenSSH、PuTTY、MobaXterm 和 SecureCRT 匯入主機
- 支援全域、分組和主機三種範圍的代碼片段套件
- 可搜尋的 Shell 歷史記錄，以及可選的加密終端錄製
- 淺色與深色終端主題，可自訂字體和顏色

**加密同步與備份**

- GitHub 儲存庫和私有 Gist
- S3 相容儲存（Amazon S3、Cloudflare R2、Backblaze B2、Wasabi、DigitalOcean Spaces、MinIO 等）
- WebDAV、Azure Blob Storage、Google Cloud Storage、Google Drive、OneDrive 和 Dropbox
- 自動同步、合併策略、版本歷史，每次同步前自動建立本地備份

**可選的 AI 助手（Alpha）**

- 支援 OpenAI、Anthropic、Google Gemini 和 Ollama 通訊協定
- 能理解目前終端上下文的對話，以及命令草擬
- 生成的命令必須經過你確認，才會傳送到終端
- 設定 AI 服務商之前不會啟用

> [!NOTE]
> 官方建置中的 Google Drive 和 Google Cloud Storage 共用一個尚在驗證中的 Google OAuth 專案，目前最多支援 100 位用戶。達到上限後，在驗證完成前，新用戶將無法授權這兩種 Google 同步方式。其他服務商不受影響。

<details>
<summary>更多截圖</summary>

![主機](assets/screenshots/hosts.png)
![終端](assets/screenshots/terminal.png)
![SFTP](assets/screenshots/sftp.png)

</details>

## 安裝

| 平台 | 架構 | 安裝套件 |
| --- | --- | --- |
| macOS | Apple Silicon、Intel | DMG、應用程式 ZIP |
| Linux | x86_64、arm64 | AppImage（`.tar.gz` 封裝）、DEB、RPM |
| Windows | x86_64、arm64 | 安裝程式、免安裝版 ZIP |

暫不支援 Android、iOS 和 Web。

**Homebrew（macOS）**

```sh
brew install --cask korvect/nauterm/nauterm
```

之後請繼續使用 `brew upgrade --cask nauterm` 升級，以確保已安裝版本與 cask 保持一致。

**手動下載**

從 [GitHub Releases](https://github.com/korvect/nauterm/releases) 下載對應平台和客戶端的安裝套件。每個版本都附帶 `SHA256SUMS.txt`，可用於校驗下載檔案。AppImage 封裝在 `.tar.gz` 中以保留可執行權限，執行前請先解壓縮。

**更新**

macOS 版本透過 Sparkle 更新。Windows 和 Linux 版本會從 GitHub Releases 尋找相容的安裝套件，並使用發布的校驗和進行驗證。

## 快速上手

1. 建立本地或遠端主機。
2. 使用 SSH 時，填寫位址、用戶名稱和驗證方式。
3. 信任新的主機密鑰前，請先核對伺服器指紋。
4. 從主機開啟終端、SFTP 會話或連接埠轉發。
5. 如有需要，在 **設定 → 同步與備份** 中設定加密同步。

Mosh 需要遠端主機安裝相容的 `mosh-server`。Telnet 不加密，僅應在受信任的網絡中或透過安全隧道使用。

### 連線連結

`ssh://user@example.com:22`、`sftp://user@example.com/home/user`、`telnet://example.com:23` 等連結會開啟臨時會話，並照常執行驗證和主機密鑰檢查。無論 Nauterm 是否已在執行，都可以開啟這些連結。

- SFTP 連結可以包含遠端目錄；空格等保留字元需使用百分比編碼。
- 連結中包含的密碼會被忽略；不接受查詢字串和片段。
- 在 **設定 → 一般設定 → 連線連結** 中可以查看 Nauterm 是否為各通訊協定的預設應用程式，並進行變更。在 Windows 上，這會開啟系統的預設應用程式設定。
- Windows 由安裝程式註冊通訊協定，Linux 由桌面項目檔宣告通訊協定。

## 私隱與安全

### 資料如何受到保護

- 本地 SQLite 資料庫使用 SQLCipher 加密，其隨機密鑰保存在 macOS 鑰匙圈、Windows 憑證管理員或 Linux Secret Service 中。
- 連線憑證和同步服務商憑證都保存在該加密資料庫中。
- 終端錄製在寫入磁碟前即已加密。
- 同步資料使用隨機生成的同步資料密鑰（DEK）加密。主密鑰僅用於封裝和解封裝該密鑰，不會保存在裝置上。服務商只能收到密文。

任何設計都無法在作業系統已被攻破時保護正在執行且已解鎖的應用程式。請及時為作業系統、憑證儲存和伺服器安裝更新。

報告問題時，請勿附帶憑證、私鑰、資料庫檔案或原始終端錄製。

### 使用統計

官方建置會向 PostHog 傳送三種啟動事件，用於統計首次啟動以及每日、每週活躍安裝數：

- `first_open`：僅傳送一次，包含首次啟動時間
- `$screen` 和 `app_started`：每次啟動時傳送

每個事件包含 Nauterm 生成的隨機安裝 ID（每個客戶端各一個，與硬體和帳號無關）、作業系統、應用程式名稱、識別碼、版本號、建置號和事件時間。可透過 `$app_namespace` 屬性區分兩個客戶端。

Nauterm 絕不會傳送主機、用戶名稱、終端內容、命令、檔案、憑證、同步資料、AI 對話或日誌。GeoIP 解析已關閉，不會根據 IP 位址推斷位置。未設定 `NAUTERM_POSTHOG_API_KEY` 的建置不會傳送任何事件。

## 從原始碼建置

### 前置條件

- Flutter `3.50.1`（Dart `3.14`）
- Rust `1.100.1`，並安裝 `rustfmt` 和 `clippy`（版本固定在 `rust-toolchain.toml` 中）
- Zig `0.17.1`，用於建置固定版本的 `libghostty-vt 1.0.2`
- Git、CMake，以及目標平台的原生桌面工具鏈

在 Linux 上，還需安裝 `pkg-config` 以及 D-Bus、GTK 3、udev、X11 和 Xi 開發標頭檔：

```sh
sudo apt install pkg-config libdbus-1-dev libgtk-3-dev libudev-dev libx11-dev libxi-dev
```

Nauterm RS 在 Linux 上還需要額外的套件，詳見[其 README](nauterm-rs/README.md#development)。

### 執行

```sh
git clone --recurse-submodules https://github.com/korvect/nauterm.git
cd nauterm
flutter pub get

make flutter-run   # Nauterm（Flutter）
make rs-run        # Nauterm RS
```

如需與日常資料隔離的測試環境，可以為客戶端指定獨立的資料目錄：

```sh
NAUTERM_DATA_DIR=/tmp/nauterm-test make flutter-run
NAUTERM_RS_DATA_DIR=/tmp/nauterm-rs-test make rs-run
```

執行 `make help` 可查看全部命令，包括打包和圖示生成。OAuth 客戶端 ID 等可選建置設定、測試命令和發版流程，請參閱 [CONTRIBUTING.md](CONTRIBUTING.md)。

### 儲存庫結構

| 路徑 | 內容 |
| --- | --- |
| `lib/` | Flutter 客戶端：介面、設定、工作區、終端和 FFI 綁定 |
| `nauterm-rs/` | Nauterm RS，即 GPUI 客戶端（[README](nauterm-rs/README.md)） |
| `native/nauterm_core/` | 共用 Rust 內核：儲存、加密、終端、SSH、串口、同步和傳輸 |
| `assets/` | 翻譯、主題、圖示、預設值和第三方聲明 |
| `macos/`、`linux/`、`windows/` | Flutter 桌面 Runner 和平台建置整合 |
| `scripts/` | 開發、資源生成、打包和 CI 腳本 |
| `third_party/` | 隨附原始碼和經過校驗的原生建置產物 |
| `test/`、`test_integration/` | Flutter 單元與 Widget 測試；跨平台整合測試 |

## 路線圖

- [ ] 統一的能力註冊中心（Capability Registry），透過 MCP 向外部 Agent 和內建 AI 助手開放

## 參與貢獻

歡迎提交問題報告和範圍明確的 Pull Request，尤其是在正確性、易用性、無障礙、效能、可靠性、安全性、平台支援、翻譯、測試和文件方面的改進。

新功能會結合長期維護成本審慎評估；在現有功能趨於穩定之前，較大的提案可能會延後處理。提交前請先搜尋 [Issue 列表](https://github.com/korvect/nauterm/issues)，並閱讀 [CONTRIBUTING.md](CONTRIBUTING.md)。

## 致謝

Nauterm 建置於以下優秀的開源專案之上：

- [alacritty_terminal](https://github.com/alacritty/alacritty) 和 [libghostty-vt](https://github.com/ghostty-org/ghostty) — 終端模擬
- [Russh](https://github.com/warp-tech/russh) 和 [russh-sftp](https://github.com/AspectUnk/russh-sftp) — Rust 實作的 SSH 與 SFTP
- [rusqlite](https://github.com/rusqlite/rusqlite) — SQLite 與 SQLCipher
- [keyring-rs](https://github.com/hwchen/keyring-rs) — 系統憑證儲存
- [Apache OpenDAL](https://github.com/apache/opendal) — 雲端儲存存取
- [GPUI](https://www.gpui.rs) — Nauterm RS 的介面框架
- [NativeAPI](https://github.com/libnativeapi/nativeapi-flutter)、[lucide_icons_flutter](https://github.com/vqh2602/lucide-flutter-main) 和 [flutter_markdown_plus](https://github.com/foresightmobile/flutter_markdown_plus) — Flutter 的桌面整合、圖示與 Markdown 渲染

衷心感謝這些專案的維護者和貢獻者。

## 授權條款

Nauterm 採用 [MIT License with Commons Clause License Condition v1.0](LICENSE) 發布。

你可以使用、研究、修改和再散佈原始碼，但不得銷售其價值主要來源於 Nauterm 的產品或服務。這是**原始碼可用授權條款，而非 OSI 認可的開源授權條款**。再散佈 Nauterm 或將其用於商業用途前，請閱讀完整授權條款。
