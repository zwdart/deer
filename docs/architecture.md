# 全局架构

> 依据当前代码整理；文件路径以仓库根目录为准。模块内细节见 `docs/README.md` 的导航表。

## 1. 技术栈与目录分层

- Flutter 3.47.5 / Dart `^3.13.4`；状态管理为 `Provider` + `ChangeNotifier`（MVVM 风格）；SQLite 使用 `sqflite_common_ffi`（桌面）与 `sqflite`（移动）。
- 代码按职责分层：

```text
lib/
  core/      基础模型、设置、路径、数据库、国际化、通用工具（helpers）
  rss/       RSS/Atom/JSON Feed 抓取、解析、导入导出、离线图片、公共源池客户端、探测
  nearby/    近聊快传：发现、协议帧、模型、存储、控制器
  net/       文件共享 HTTP 服务（ShareServer）；旧 zchat 协议代码保留但网络层未启用
  state/     ChatController、NearbyController、RssController、NotesController、
             HomeViewModel、UpdateViewModel、DiscoveryFeedState 等状态
  services/  桌面托盘/快捷键/退出、移动端桥接、语音录制与播放、通知、常亮、
             更新服务、文件夹/浏览器打开、Android 分享接入、QR 编解码
  ui/        自适应组件、主题、导航、页面（screens）、对话框、通用组件
```

- 依赖方向：`ui → state/services → core/rss/nearby/net`；`state` 之间不互相直接依赖（`app.dart` 负责组装）。
- 平台自适应：`lib/ui/adaptive.dart` 根据 `AppPlatform`（桌面 / Android / iOS）选择 Material 或 Cupertino 组件、操作表、路由动画；桌面端另由 `DesktopChrome` 包一层菜单栏。

## 2. 启动顺序（`lib/main.dart`）

1. 确保 Flutter 绑定初始化；桌面端初始化 `windowManager`，并为 Linux/Windows/macOS 初始化 `sqflite_common_ffi`。
2. `AppPaths().init()`：解析并创建数据目录、下载目录、图片/缓存子目录。
3. `ChatController(paths)..init()`：加载国际化、应用版本、设置、个人资料与状态、旧聊天数据库、共享服务预配置、通知服务等（见第 4 节）。
4. `NearbyController(paths, deviceName, preferredPort, discoveryPort)..init()`：建立身份、恢复托管文件、启动 TCP 监听与 500ms 定时器。
5. 设置解码图片内存 LRU（`imageCache` 上限 800 张 / 128MB）。
6. `RssOfflineImages.instance.init(...)` → `RssController.loadRecommended()` → `RssController(paths)..init()`。
7. `HomeViewModel()` 与 `DesktopService(controller, home, nearby)..init()`（仅在支持的桌面平台初始化托盘与窗口行为）。
8. `runApp(DeerApp(...))`；首帧后 `ShareIntake.instance.start(nearby)`（Android 系统分享接入）。

## 3. 状态注册与生命周期（`lib/app.dart`）

`DeerApp` 通过 `MultiProvider` 注册：

| Provider | 来源 | 说明 |
| --- | --- | --- |
| `ChatController` | `main` 创建并初始化 | 个人资料、设置、共享服务（`share`）、旧聊天数据、`version` |
| `NearbyController` | `main` 创建并初始化 | 近聊设备/连接/消息/群组/文件托管/语音播放状态 |
| `RssController` | `main` 创建并初始化 | RSS 订阅、文章、文件夹、设置、导出备份；`updateBaseUrl` 供更新模块读取 |
| `HomeViewModel` | `main` 创建 | 主导航索引与「打开某页面」信号 |
| `NotesController` | `app` 内懒创建并 `init()` | 记事本，依赖 `controller.paths` |
| `UpdateViewModel` | `app` 内创建 | 读取 `rss.settings.updateBaseUrl`；桌面端传入 `desktop.quit` 作为 `quitForInstall` |

- 生命周期（`WidgetsBindingObserver`）：
  - `resumed` 视为前台，`paused/detached` 视为后台；桌面端窗口失焦**不**休眠，移动端切后台视为休眠。
  - 后台时：`controller.setAppVisible(false)`、`nearby.setAppForeground(false)`（移动端断开近聊连接）；`paused/detached` 时立刻 `controller.flushSaves()`、`nearby.flush()`、`NearbyVoicePlayer.instance.stop()`。
  - 屏幕常亮：`KeepAwakeService` 按 `settings.keepAwakeMode`（off/smart/always）与 `idleMinutes` 配置，输入事件（按键/指针）调用 `touch()` 续期；旧聊天传输或近聊传输进行中时保持常亮。
- 全局快捷键（由 `app.dart`/`DesktopService` 注册）：`Ctrl/⌘+F` 近聊、`Ctrl/⌘+,` 设置、`Ctrl/⌘+1–4` 切换首页四个标签、`Ctrl/⌘+Shift+D` 唤出窗口。
- 主题：`Selector` 监听 `appearance`、`language`、`fontFamily`，`themeMode` 取 system/light/dark；桌面端 `DesktopChrome` 位于 `Navigator` 之外，保证路由入栈后菜单栏仍可用。
- 启动引导：`launch_intro.dart` 在首次启动/更新后展示轻量引导（不影响业务流程）。

## 4. 旧 zchat 网络层现状（重要）

当前版本保留大量早期 zchat 代码，但**旧网络层不启动**：

- `ChatController.init()` 仍会：加载 `settings.json`、`state.json`、`deer.db`（`MessageDatabase`，旧私聊消息表）、旧 `peers/conversations/outbox` 数据、个人资料；初始化 `NotificationService`（旧通知，`onSelect` 仍指向旧会话打开逻辑）。
- `PeerNode`（旧 UDP 发现与旧协议连接）**不再创建**；`TransferServer` 仅创建、加载注册表（`transfers-tcp.json`），**不 `start()`**；`ensureTransfer()` 仍存在但旧聊天界面已不可达。
- `ShareServer`（文件共享）独立运行，**仍在用**；`ensureShareServer()` 仅作为旧附件链接兜底（见 `docs/modules/file-share/tech.md`）。
- `Settings` 中仍保留旧字段（`port`、`transferPort`、`discovery`、`notifications`、`autoDownloadImages`、`uploadDir`、`shareDir` 等），其中共享相关（`shareDir/uploadDir/sharePort/shareOnStart`）与端口设置在现行界面中仍可配置；`port/transferPort/discovery/notifications/autoDownloadImages` 为兼容保留，新界面不再暴露（**额外说明**：旧字段仍随 `settings.json` 读写，勿随意删除以免配置迁移异常）。
- 「设置 → 关于」仍显示历史文案 `zchat v1`，而近聊协议实际为 `v2`（见 `docs/modules/update/tech.md` 的说明）。

## 5. 平台适配

| 能力 | 实现 |
| --- | --- |
| 桌面托盘/窗口/退出 | `DesktopService`：托盘菜单（打开 / 资讯 / 发现 / 近聊快传 / 文件共享 / 设置 / 退出）、`closeToTray`（默认 true）、`windowShown`、`quit()` |
| 桌面菜单栏 | `ui/widgets/desktop_chrome.dart`：工具子菜单（近聊快传 / 文件共享 / 二维码工具）、设置、关于 |
| 移动桥接 | `MobileBridge`（MethodChannel `xin.dart.deer/mobile`）：多播锁、剪贴板图片、设备名、保存到公共下载目录、打开链接选择器、打开文件夹、安装未知应用权限、安装 APK |
| 分享接入 | `services/share_intake.dart`（仅 Android）：系统分享文字/文件 → 5 秒内去重 → 暂存为近聊待发草稿 |
| 打开文件/文件夹 | `services/folder_opener.dart`、`services/url_opener.dart`、`ApkInstaller` |
| 通知 | `services/notification_service.dart`（旧聊天通知，仍初始化） |

权限与配置：

- Android `AndroidManifest.xml`：`INTERNET`、`ACCESS_NETWORK_STATE`、`ACCESS_WIFI_STATE`、`CHANGE_WIFI_MULTICAST_STATE`、`CAMERA`、`RECORD_AUDIO`、`POST_NOTIFICATIONS`、`READ_MEDIA_IMAGES`、`READ_MEDIA_VIDEO`、`READ_EXTERNAL_STORAGE`、`WRITE_EXTERNAL_STORAGE`、`REQUEST_INSTALL_PACKAGES`。
- iOS `Info.plist`：`NSCameraUsageDescription`、`NSMicrophoneUsageDescription`、`NSPhotoLibraryUsageDescription`、`NSPhotoLibraryAddUsageDescription`、`NSLocalNetworkUsageDescription`。
- macOS entitlements（DebugProfile/Release）：`network.client`、`network.server`、`files.user-selected.read-write`、`files.downloads.read-write`。（**现状说明**：entitlements 中当前没有查到 `audio-input`，若在 macOS 沙盒下使用录音需要另行确认配置。）

## 6. 数据目录（`AppPaths`）

数据根目录：`getApplicationSupportDirectory()`，应用文件夹名 `xin.dart.deer`（旧名称 `xin.dart.zchat` 仅作为迁移常量保留）。
下载根目录：`getDownloadsDirectory()`（不可用时回退应用文档目录）下的 `xin.dart.deer`。

| 路径 | 内容 |
| --- | --- |
| `settings.json` | `Settings`（外观/语言/字体、桌面托盘、共享目录与端口、近聊端口、常亮等） |
| `state.json` | 旧 `AppState`（个人资料、旧会话/好友/发件箱） |
| `deer.db` | 旧聊天 SQLite（`messages`、`meta` 等） |
| `deer_rss.db` | RSS SQLite（订阅源、文章、文件夹、成员关系） |
| `rss_settings.json` | RSS 阅读/同步偏好（含 `updateBaseUrl`、`activePubrss` 等） |
| `qr_style.json` | 二维码工具样式 |
| `notes.db` | 记事本 SQLite |
| `fonts/` | 自定义字体文件 |
| `rss_backups/` | RSS 自动/手动 OPML 备份（保留最近 3 份） |
| `rss_offline_images/` | 收藏/离线源文章图片缓存 |
| `transfers-tcp.json` | 旧 TCP 传输注册表（旧网络层未启动） |
| `transfers.json` | 文件共享 `/t/<token>` 旧附件记录 |
| `nearby_files/`、`nearby_shared/` | 近聊托管文件（发送/接收/暂存） |
| `nearby_devices.json`、`nearby_messages/`、`nearby_groups.json`、`nearby_group_messages/` | 近聊设备、单聊消息、群组、群消息 |
| `cache/images/`、`cache/transfers/` | 图片与传输临时缓存 |
| `<downloadDir>/rss/`、`<downloadDir>/notes/` | RSS、记事本导出回退目录 |
| `<downloadDir>/Screenshots/` 或图片目录 | 截图/保存图片相关目录 |
| `<downloadDir>/deer-updates/`（系统下载目录） | 更新安装包下载目录（`UpdateService.defaultDownloadDirectory()`） |

## 7. 模块边界与依赖

| 模块 | 依赖 | 被谁使用 |
| --- | --- | --- |
| 近聊快传 | `core`（路径、helpers）、`services`（语音、MobileBridge） | 文件共享页「发送到聊天」、Android 分享接入、托盘/菜单入口 |
| 文件共享 | `core`、`L10n`（页面文案）、`ChatController` | 设置页/共享页；旧附件兜底 |
| 二维码 | `core`（qr_style/helpers） | 二维码工具、RSS 扫码、共享扫码、近聊扫码/二维码海报 |
| 记事本 | `core`（paths/helpers） | 「我的」入口、RSS 文章「写笔记」 |
| RSS | `core`、`services`（浏览器打开、文件保存对话框） | 首页资讯/发现/收藏、设置中的 RSS 同步与备份 |
| 版本更新 | `core`（rss_settings）、`services`（打开/分享） | 设置页、我的页 |

## 8. 安全边界

- 近聊快传：局域网明文 TCP，无鉴权、无加密；仅可信局域网使用。
- 文件共享：局域网明文 HTTP，无认证；共享目录对同网段可见，上传受 8 GiB 上限与路径校验保护。
- RSS：仅访问用户自己添加的 http/https 地址，单响应 4 MiB 上限、15 秒超时、HTTPS 使用内置 CA 库（`assets/cacert.pem`）校验证书；正文按排版渲染，不执行脚本。
- 更新：默认通过 HTTPS 访问 GitHub，可切换自建 HTTPS 更新源；当前不做安装包签名/哈希校验（见 `modules/update/feature.md` 的扩展建议）。
- 本地数据：全部存放在应用数据目录，不上传云端；分享/导出由用户主动触发。

## 9. 构建与发布（摘要）

- 本地构建：`flutter pub get`、`flutter analyze`、`flutter test`；`flutter build <platform> --release` 各平台命令见根 README。
- Linux 构建依赖：`clang cmake ninja-build pkg-config libgtk-3-dev liblzma-dev libx11-dev libxi-dev libstdc++-12-dev libayatana-appindicator3-dev`（已不含 GStreamer 开发包，语音播放见 `modules/nearby/tech.md`）。
- CI：`.github/workflows/ci.yml` 包含 `analyze`（`flutter analyze` + `flutter test`）及 Android、iOS、macOS、Linux、Windows 构建任务；`.github/workflows/release.yml` 在 `v*` 标签时构建并上传 Release 产物（命名见 `modules/update/feature.md` 第 3 节）。
