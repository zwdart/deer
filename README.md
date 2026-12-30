# deer

deer 是一个本地优先的 RSS 阅读与局域网工具客户端：主界面是 RSS/Atom 资讯阅读，配套「近聊快传」、局域网文件共享、二维码工具、记事本与版本更新。无需账号或服务器，订阅、文章、笔记与聊天记录全部只存本机。

- 主导航：资讯 / 发现 / 收藏 / 我的；近聊快传、记事本、二维码工具、文件共享、设置从「我的」、桌面菜单栏或托盘按需进入。
- 支持 Windows、Linux、macOS、Android、iOS。

## 文档导航

完整文档在 [`docs/`](docs/README.md)，按功能模块拆分，每块区分功能、技术（协议）。所有文档依据当前代码整理；未实现的能力都会标注「建议扩展 / 未实现」。

| 模块 | 文档 |
| --- | --- |
| 全局架构 | [docs/architecture.md](docs/architecture.md) |
| 本地资讯（RSS） | [功能](docs/modules/rss/feature.md) · [技术](docs/modules/rss/tech.md) |
| 近聊快传 | [功能](docs/modules/nearby/feature.md) · [技术](docs/modules/nearby/tech.md) · [协议](docs/modules/nearby/protocol.md) |
| 文件共享 | [功能](docs/modules/file-share/feature.md) · [技术](docs/modules/file-share/tech.md) · [协议](docs/modules/file-share/protocol.md) |
| 二维码 | [功能](docs/modules/qr/feature.md) · [技术](docs/modules/qr/tech.md) |
| 记事本 | [功能](docs/modules/notes/feature.md) · [技术](docs/modules/notes/tech.md) |
| 版本更新 | [功能](docs/modules/update/feature.md) · [技术](docs/modules/update/tech.md) |

## 功能概览

- **本地资讯（RSS）**：直接抓取 RSS 2.0 / RSS 1.0 / Atom / JSON Feed；信息流按时间分页、全部/待读/单源/文件夹筛选、搜索本机文章；订阅源文件夹管理与多选批量移动/已读；「发现」页可分类搜索公共源池并订阅，或扫分享码关注；收藏页按来源筛选；阅读页可调字号/行距/列宽；OPML 2.0 与 CSV 导入导出；自动备份与历史清理；离线阅读与图片缓存。
- **近聊快传**：局域网 UDP 发现 + 单 TCP 端口直传；文字、图片、文件、语音（含群聊）；扫码/手动地址连接；桌面拖放发送；群聊创建、二维码邀请、部分失败定向重试；Android 系统分享接入待发草稿；托管文件清理。
- **文件共享**：桌面端局域网 HTTP 共享（移动端仅访问）；只读共享目录浏览下载与可选上传目录（单次上限 8 GiB）；支持 `Range`；二维码与地址一键发给近聊。
- **二维码工具**：生成自定义样式二维码（颜色、圆点/圆眼、中心图标）并导出卡片 PNG；摄像头/图片识别（全平台支持图片识别）。
- **记事本**：纯文本笔记，支持置顶、搜索、删除撤销、CSV 导入导出；RSS 文章可一键「写笔记」并带入来源。
- **版本更新**：从 GitHub Releases 或自建更新服务器检查更新，按平台/架构选择安装包、下载缓存复用、打开或分享安装包。

## 平台支持

| 平台 | 界面与交互 | 说明 |
| --- | --- | --- |
| Windows / Linux / macOS | 桌面布局：侧边栏、菜单栏、托盘、右键菜单、快捷键 | `Ctrl/⌘+F` 近聊、`Ctrl/⌘+,` 设置、`Ctrl/⌘+1–4` 切换首页标签、`Ctrl/⌘+Shift+D` 唤出窗口；默认关闭窗口留在托盘 |
| Android | Material 3、底部导航、操作表、扫码、拍照/录音 | 首次启动按需申请权限；支持系统分享到待发草稿；APK 可直接安装 |
| iOS | Cupertino 底部导航、操作表、相册/相机/录音 | 需要相机、麦克风、相册与本地网络权限说明 |

各平台共用同一套协议、数据库与文件缓存，界面按平台自适应。

## 语音与 Linux 说明

非 Linux 平台语音使用 `audioplayers` 播放、`record` 录制。Linux 平台**不依赖 GStreamer 开发包**，构建产物也不链接 GStreamer 运行库：

- 播放时按顺序探测系统已有的 `gst-launch-1.0`、`ffplay`、`mpv`；
- 三者都不存在时仅禁用语音播放（语音气泡置灰并提示），构建、启动、文字/文件收发均不受影响；
- 录制走 `record` 的系统后端（`parecord` / `ffmpeg`）。

## 快速开始

环境要求：Flutter 3.47.5（Dart `^3.13.4`，见 `pubspec.yaml`）。

```bash
flutter pub get
flutter analyze
flutter test
flutter run -d linux        # 或 windows / macos / android / ios
```

### 平台补充

- Linux 构建依赖（与 CI 一致）：`clang cmake ninja-build pkg-config libgtk-3-dev liblzma-dev libx11-dev libxi-dev libstdc++-12-dev libayatana-appindicator3-dev`。
- macOS / iOS 使用 Swift Package Manager；iOS 首次构建需要 Xcode，真机需要配置开发团队。
- Android 使用 Java 17、minSdk 24；发布包签名在 release 工作流中按 secrets 配置，缺少时使用调试签名。
- 桌面托盘菜单、快捷键、常亮与安全退出见 [`docs/architecture.md`](docs/architecture.md)。

## 构建与打包

```bash
flutter build linux --release       # build/linux/x64/release/bundle
flutter build windows --release     # build/windows/x64/runner/Release
flutter build macos --release       # build/macos/Build/Products/Release/deer.app
flutter build apk --release         # 或 --split-per-abi
flutter build ios --release --no-codesign
```

### CI 与发布

- `.github/workflows/ci.yml`：`analyze`（`flutter analyze` + `flutter test`）以及 Android、iOS（未签名）、macOS、Linux、Windows 构建。
- `.github/workflows/release.yml`：推送 `v*` 标签时构建并上传全部产物（`FLUTTER_VERSION: 3.47.5`，`APP_NAME: deer`）。

发布产物命名（`<版本>` 来自 `pubspec.yaml` 或标签解析）：

| 平台 | 产物 |
| --- | --- |
| Android | `deer-<版本>-android-{armeabi-v7a,arm64-v8a,x86_64,universal}.apk`、`deer-<版本>-android.aab` |
| Windows | `deer-<版本>-windows-{x64,arm64}-portable.exe`、`-portable.zip`、`-setup.exe` |
| Linux | `deer-<版本>-linux-{amd64,arm64}-portable.AppImage`、`-portable.tar.gz`、`deer-<版本>-linux-{amd64,arm64}.deb`、`.rpm` |
| macOS | `deer-<版本>-macos-{arm64,x64}.zip`、`.dmg`（ad-hoc 签名） |

Windows 安装包使用 Inno Setup（`.github/installer/deer.iss`）：安装前会检测正在运行的 `deer.exe`，交互安装可选择关闭后继续；静默安装若检测到运行会直接报错。

## 数据目录

| 平台 | 应用数据目录 |
| --- | --- |
| Windows | `%APPDATA%\xin.dart.deer` |
| macOS | `~/Library/Application Support/xin.dart.deer` |
| Linux | `~/.local/share/xin.dart.deer` |
| Android / iOS | 应用私有支持目录 |

- 下载目录：系统下载目录下的 `xin.dart.deer`（RSS 导出 `rss/`、记事本导出 `notes/`）。
- 主要文件：`deer_rss.db`（订阅/文章/文件夹）、`rss_settings.json`（含更新源地址）、`deer.db`（旧聊天数据，保留兼容）、`notes.db`、`qr_style.json`、`rss_backups/`、`rss_offline_images/`、`nearby_files/`、`nearby_shared/`、`transfers.json`。完整清单见 [`docs/architecture.md`](docs/architecture.md)。

## 安全说明

- 近聊快传与文件共享仅面向可信局域网，**明文传输，无 TLS、无设备认证**；请勿将 42223 / 42224 / 42230 端口暴露到公网。
- 文件共享同一网段内可浏览共享目录；开启上传目录后同一网段可上传文件（单次上限 8 GiB，不覆盖已有文件）。
- RSS 抓取只访问用户自己添加的 http/https 地址：单响应上限 4 MiB、15 秒超时、HTTPS 使用内置 CA 证书包校验。
- 更新下载当前不做签名/哈希校验，仅依赖 HTTPS 与系统安装器校验；详细限制见 [`docs/modules/update/feature.md`](docs/modules/update/feature.md)。
