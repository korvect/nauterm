<p align="center">
  <img src="assets/icons/app_icon.png" width="112" alt="Nauterm 应用图标">
</p>

<h1 align="center">Nauterm</h1>

<p align="center">
  桌面终端、SSH 与 SFTP 客户端，数据全程加密，始终由你掌控。
</p>

<p align="center">
  <a href="https://github.com/korvect/nauterm/releases"><img alt="GitHub 版本" src="https://img.shields.io/github/v/release/korvect/nauterm?display_name=tag&sort=semver"></a>
  <a href="LICENSE"><img alt="许可证：源码可用" src="https://img.shields.io/badge/license-MIT%20with%20Commons%20Clause-blue"></a>
  <img alt="平台：macOS、Linux、Windows" src="https://img.shields.io/badge/platforms-macOS%20%7C%20Linux%20%7C%20Windows-5c6ac4">
</p>

<p align="center">
  <a href="README.md">English</a> · 简体中文 · <a href="README.zh-Hant.md">繁體中文</a> · <a href="README.es.md">Español</a> · <a href="README.eo.md">Esperanto</a>
</p>

Nauterm 将本地终端、远程连接、文件传输、端口转发、可复用命令和加密同步整合到一个桌面应用中。数据存放在哪里由你决定：本地数据始终加密保存，同步服务商只能看到密文。

![Nauterm 工作区](assets/screenshots/workspace.png)

> [!IMPORTANT]
> Nauterm 仍在积极开发中。`0.x` 系列版本可能会调整配置或存储格式，在重要的工作设备上升级前，请先阅读版本说明。当前重点是完善现有功能，而不是增加新功能。

## 两个客户端，同一个内核

Nauterm 提供两个功能相同、共用 Rust 内核的桌面客户端，区别仅在于界面技术栈。

| 客户端 | 界面技术栈 | 发布名称 |
| --- | --- | --- |
| **Nauterm** | Flutter，通过 FFI 调用 Rust 内核 | `Nauterm X.Y.Z` |
| **Nauterm RS** | 基于 [GPUI](https://www.gpui.rs) 的原生 Rust 客户端 | `Nauterm RS X.Y.Z` |

两个客户端各自保存本地数据库、设置、系统凭据和工作区状态，但使用相同的同步格式。只要配置同一个同步目标和主密钥，就能在两者之间同步主机等资源。

## 功能

**终端与连接**

- 本地 Shell，以及 SSH、Mosh、Telnet 和串口连接
- 多标签页、分屏和面向工作区的导航
- 针对高延迟 SSH 连接的自适应本地预测回显
- 主机密钥验证，并托管 `known_hosts` 文件
- 支持密码、私钥、证书、FIDO2 安全密钥、可复用身份、代理和启动命令
- 后量子 SSH：支持 `mlkem768x25519` 和 `sntrup761x25519` 密钥交换，以及与 OpenSSH 10.7 兼容的 `MLDSA44-ED25519`、`MLDSA87-P384` 混合密钥
- 本地、远程和动态（SOCKS5）端口转发
- 可从其他应用打开 `ssh://`、`sftp://` 和 `telnet://` 链接

**文件与日常工作流**

- SFTP 文件浏览器，支持并发、分片和断点续传
- 使用你常用的本地编辑器编辑远程文件
- 从 CSV、OpenSSH、PuTTY、MobaXterm 和 SecureCRT 导入主机
- 支持全局、分组和主机三种作用域的代码片段包
- 可搜索的 Shell 历史记录，以及可选的加密终端录制
- 浅色与深色终端主题，可自定义字体和颜色

**加密同步与备份**

- GitHub 仓库和私有 Gist
- S3 兼容存储（Amazon S3、Cloudflare R2、Backblaze B2、Wasabi、DigitalOcean Spaces、MinIO 等）
- WebDAV、Azure Blob Storage、Google Cloud Storage、Google Drive、OneDrive 和 Dropbox
- 自动同步、合并策略、版本历史，每次同步前自动创建本地备份

**可选的 AI 助手（Alpha）**

- 支持 OpenAI、Anthropic、Google Gemini 和 Ollama 协议
- 能理解当前终端上下文的对话，以及命令草拟
- 生成的命令必须经过你确认，才会发送到终端
- 配置 AI 服务商之前不会启用

> [!NOTE]
> 官方构建中的 Google Drive 和 Google Cloud Storage 共用一个尚在验证中的 Google OAuth 项目，目前最多支持 100 位用户。达到上限后，在验证完成前，新用户将无法授权这两种 Google 同步方式。其他服务商不受影响。

<details>
<summary>更多截图</summary>

![主机](assets/screenshots/hosts.png)
![终端](assets/screenshots/terminal.png)
![SFTP](assets/screenshots/sftp.png)

</details>

## 安装

| 平台 | 架构 | 安装包 |
| --- | --- | --- |
| macOS | Apple Silicon、Intel | DMG、应用 ZIP |
| Linux | x86_64、arm64 | AppImage（`.tar.gz` 封装）、DEB、RPM |
| Windows | x86_64、arm64 | 安装程序、便携版 ZIP |

暂不支持 Android、iOS 和 Web。

**Homebrew（macOS）**

```sh
brew install --cask korvect/nauterm/nauterm
```

之后请继续使用 `brew upgrade --cask nauterm` 升级，以保证已安装版本与 cask 一致。

**手动下载**

从 [GitHub Releases](https://github.com/korvect/nauterm/releases) 下载对应平台和客户端的安装包。每个版本都附带 `SHA256SUMS.txt`，可用于校验下载文件。AppImage 封装在 `.tar.gz` 中以保留可执行权限，运行前请先解压。

**更新**

macOS 版本通过 Sparkle 更新。Windows 和 Linux 版本会从 GitHub Releases 查找兼容的安装包，并使用发布的校验和进行验证。

## 快速上手

1. 创建本地或远程主机。
2. 使用 SSH 时，填写地址、用户名和认证方式。
3. 信任新的主机密钥前，请先核对服务器指纹。
4. 从主机打开终端、SFTP 会话或端口转发。
5. 如有需要，在 **设置 → 同步与备份** 中配置加密同步。

Mosh 需要远程主机安装兼容的 `mosh-server`。Telnet 不加密，仅应在受信任的网络中或通过安全隧道使用。

### 连接链接

`ssh://user@example.com:22`、`sftp://user@example.com/home/user`、`telnet://example.com:23` 等链接会打开临时会话，并照常执行认证和主机密钥检查。无论 Nauterm 是否已在运行，都可以打开这些链接。

- SFTP 链接可以包含远程目录；空格等保留字符需使用百分号编码。
- 链接中包含的密码会被忽略；不接受查询参数和片段。
- 在 **设置 → 常规 → 连接链接** 中可以查看 Nauterm 是否为各协议的默认应用，并进行更改。在 Windows 上，这会打开系统的默认应用设置。
- Windows 由安装程序注册协议，Linux 由桌面入口文件声明协议。

## 隐私与安全

### 数据如何受到保护

- 本地 SQLite 数据库使用 SQLCipher 加密，其随机密钥保存在 macOS 钥匙串、Windows 凭据管理器或 Linux Secret Service 中。
- 连接凭据和同步服务商凭据都保存在该加密数据库中。
- 终端录制在写入磁盘前即已加密。
- 同步数据使用随机生成的同步数据密钥（DEK）加密。主密钥仅用于保护该密钥，不会保存在设备上。服务商只能收到密文。

任何设计都无法在操作系统已被攻破时保护正在运行且已解锁的应用。请及时为操作系统、凭据存储和服务器安装更新。

报告问题时，请勿附带凭据、私钥、数据库文件或原始终端录制。

### 使用统计

官方构建会向 PostHog 发送三种启动事件，用于统计首次启动以及每日、每周活跃安装数：

- `first_open`：仅发送一次，包含首次启动时间
- `$screen` 和 `app_started`：每次启动时发送

每个事件包含 Nauterm 生成的随机安装 ID（每个客户端各一个，与硬件和账号无关）、操作系统、应用名称、标识符、版本号、构建号和事件时间。可通过 `$app_namespace` 属性区分两个客户端。

Nauterm 绝不会发送主机、用户名、终端内容、命令、文件、凭据、同步数据、AI 对话或日志。GeoIP 解析已关闭，不会根据 IP 地址推断位置。未配置 `NAUTERM_POSTHOG_API_KEY` 的构建不会发送任何事件。

## 从源码构建

### 前置条件

- Flutter `3.50.1`（Dart `3.14`）
- Rust `1.100.1`，并安装 `rustfmt` 和 `clippy`（版本固定在 `rust-toolchain.toml` 中）
- Zig `0.17.1`，用于构建固定版本的 `libghostty-vt 1.0.2`
- Git、CMake，以及目标平台的原生桌面工具链

在 Linux 上，还需安装 `pkg-config` 以及 D-Bus、GTK 3、udev、X11 和 Xi 开发头文件：

```sh
sudo apt install pkg-config libdbus-1-dev libgtk-3-dev libudev-dev libx11-dev libxi-dev
```

Nauterm RS 在 Linux 上还需要额外的软件包，详见[其 README](nauterm-rs/README.md#development)。

### 运行

```sh
git clone --recurse-submodules https://github.com/korvect/nauterm.git
cd nauterm
flutter pub get

make flutter-run   # Nauterm（Flutter）
make rs-run        # Nauterm RS
```

如需与日常数据隔离的测试环境，可以为客户端指定单独的数据目录：

```sh
NAUTERM_DATA_DIR=/tmp/nauterm-test make flutter-run
NAUTERM_RS_DATA_DIR=/tmp/nauterm-rs-test make rs-run
```

运行 `make help` 可查看全部命令，包括打包和图标生成。OAuth 客户端 ID 等可选构建配置、测试命令和发版流程，请参阅 [CONTRIBUTING.md](CONTRIBUTING.md)。

### 仓库结构

| 路径 | 内容 |
| --- | --- |
| `lib/` | Flutter 客户端：界面、设置、工作区、终端和 FFI 绑定 |
| `nauterm-rs/` | Nauterm RS，即 GPUI 客户端（[README](nauterm-rs/README.md)） |
| `native/nauterm_core/` | 共享 Rust 内核：存储、加密、终端、SSH、串口、同步和传输 |
| `assets/` | 翻译、主题、图标、预设和第三方声明 |
| `macos/`、`linux/`、`windows/` | Flutter 桌面 Runner 和平台构建集成 |
| `scripts/` | 开发、资源生成、打包和 CI 脚本 |
| `third_party/` | 随附源码和经过校验的原生构建产物 |
| `test/`、`test_integration/` | Flutter 单元与 Widget 测试；跨平台集成测试 |

## 路线图

- [ ] 统一的能力注册中心（Capability Registry），通过 MCP 向外部 Agent 和内置 AI 助手开放

## 参与贡献

欢迎提交问题报告和范围明确的 Pull Request，尤其是在正确性、易用性、无障碍、性能、可靠性、安全性、平台支持、翻译、测试和文档方面的改进。

新功能会结合长期维护成本审慎评估；在现有功能趋于稳定之前，较大的提案可能会延后处理。提交前请先搜索 [Issue 列表](https://github.com/korvect/nauterm/issues)，并阅读 [CONTRIBUTING.md](CONTRIBUTING.md)。

## 致谢

Nauterm 构建于以下优秀的开源项目之上：

- [alacritty_terminal](https://github.com/alacritty/alacritty) 和 [libghostty-vt](https://github.com/ghostty-org/ghostty) — 终端仿真
- [Russh](https://github.com/warp-tech/russh) 和 [russh-sftp](https://github.com/AspectUnk/russh-sftp) — Rust 实现的 SSH 与 SFTP
- [rusqlite](https://github.com/rusqlite/rusqlite) — SQLite 与 SQLCipher
- [keyring-rs](https://github.com/hwchen/keyring-rs) — 系统凭据存储
- [Apache OpenDAL](https://github.com/apache/opendal) — 云存储访问
- [GPUI](https://www.gpui.rs) — Nauterm RS 的界面框架
- [NativeAPI](https://github.com/libnativeapi/nativeapi-flutter)、[lucide_icons_flutter](https://github.com/vqh2602/lucide-flutter-main) 和 [flutter_markdown_plus](https://github.com/foresightmobile/flutter_markdown_plus) — Flutter 的桌面集成、图标与 Markdown 渲染

衷心感谢这些项目的维护者和贡献者。

## 许可证

Nauterm 采用 [MIT License with Commons Clause License Condition v1.0](LICENSE) 发布。

你可以使用、研究、修改和再分发源码，但不得销售其价值主要来源于 Nauterm 的产品或服务。这是**源码可用许可证，而非 OSI 认可的开源许可证**。再分发 Nauterm 或将其用于商业用途前，请阅读完整许可证。
