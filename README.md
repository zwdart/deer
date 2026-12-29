# deer

deer 是一个本地优先的资讯阅读与局域网工具客户端：主界面为 RSS/Atom 资讯阅读，配套「近聊快传」、本地笔记本、二维码工具和桌面文件共享。无需账号或服务器，订阅、文章、笔记与聊天记录全部只存本机。

- 主导航为资讯 / 发现 / 收藏 / 我的；近聊快传、笔记、二维码工具、文件共享和设置从「我的」或桌面托盘/菜单按需进入。
- 支持 Windows、Linux、macOS、Android、iOS。

## 平台支持

| 平台 | 界面习惯 | 说明 |
| --- | --- | --- |
| Windows / Linux | 侧边栏 + 菜单栏 + 右键菜单 + 键盘快捷键 + 系统托盘 | Enter 发送，Shift+Enter 换行 |
| macOS | Cupertino 风格操作表 + 菜单栏 + 托盘 + 快捷键 | Enter 发送，Shift+Enter 换行 |
| Android | Material 3、底部导航、底部操作表、长按菜单、拍照/录音、扫码 | 按需申请相机、麦克风与局域网权限，随启动申请通知权限 |
| iOS | Cupertino 底部导航、操作表、长按菜单、相册/相机/录音 | 需要 `NSLocalNetworkUsageDescription` 等权限说明 |

所有平台共用同一套协议、数据库和文件缓存；界面层根据平台选择 Material / Cupertino 组件与交互方式。

## 主要功能

### 近聊快传（局域网点对点）

- 按需查找设备：UDP 组播 + 定向/受限广播发现，也可手动输入 `IP` 或 `IP:端口`、扫描设备/群二维码连接。
- 设备列表按「已连接 / 连接中 / 在附近 / 最近连接」分组；有历史记录的设备点开先看记录，同时后台尝试重连。
- 单聊与群聊：文字、语音、图片、文件；桌面拖放发送，发送失败可重试，消息可复制、分享、转发。
- 语音消息：移动端按住说话（60 秒上限，不足 1 秒丢弃），全平台点击播放，老版本收到时按普通音频文件显示。
- 文件传输：单 TCP 端口分块直传，带进度与速率；桌面拖放、移动端拍照/选文件，缓存可按引用清理；Android 收到 APK 可直接安装。
- 群聊：建群、扫码邀请入群、群改名、逐成员送达状态与失败定向重试。
- 屏幕常亮按「关闭 / 智能 / 常亮」三档，未关闭时常亮在聊天与文件传输期间自动保持唤醒。
- 离开近聊页会停止发现但保留已有连接；移动端切后台主动断开连接，回前台需重连，不支持后台收消息与系统推送。

### 文件与共享

- 局域网 HTTP 文件共享（仅桌面可主机，移动端作接收方）：只读共享目录浏览下载、可选上传目录（网页上传，单次最大 8 GiB）。
- 展示访问 URL 与二维码，可复制到近聊会话或浏览器打开。

### 笔记与二维码工具

- 本地笔记本：纯文本标题与正文，从文章「写笔记」可带入标题与来源快照，自动保存、置顶、删除可撤销、CSV 导入导出。
- 二维码工具：生成（自定义前景/背景色、圆点圆眼、中心图标，导出带品牌页脚的 PNG）与识别（移动端摄像头、全平台图片识别）。

### 本地资讯（RSS）

- 直接抓取用户自己添加的 RSS 2.0 / RSS 1.0 / Atom / JSON Feed，没有服务器模式，订阅与文章全部存在本机 SQLite。
- 信息流按发布时间倒序分页加载，卡片只显示标题、摘要与出处；可按全部 / 待读 / 单源 / 文件夹筛选并搜索本机文章。
- 订阅源在「我的订阅」中按文件夹分组管理（新建/重命名/删除文件夹、多选批量移动），卡片直接显示未读数与同步错误；「发现」页可分类搜索公共源池并一键订阅，或扫码关注分享码。
- 收藏页集中回看星标文章，可按来源筛选；文章详情是新闻客户端式排版：封面、标题、出处标签、字号/行距/正文列宽可调，图片单独渲染避免溢出。
- 离线阅读：正文随文章落库可离线阅读；收藏文章与开启离线预取的订阅源（最近 40 篇）会在 Wi-Fi 下缓存正文图片。
- 抓取限制：单响应 4 MiB、15 秒超时、只允许 http/https，不跳过证书校验；批量同步并发 4，支持条件请求，连续失败的源自动降频。
- OPML 2.0（含嵌套分组）与 CSV（含文件夹列）导入导出；启动应用时自动备份订阅为 OPML（每 7 天一次，保留最近 3 份），支持按天数清理历史文章。

### 版本更新

- 从 GitHub Releases JSON 检查最新版本，支持替换为自有更新服务器。
- 按 Windows / Linux / macOS / Android / iOS 分别选择安装包。
- 支持应用内直接下载、复制下载链接、浏览器打开。
- 详细配置与 JSON 格式见 [`docs/UPDATE.md`](docs/UPDATE.md)。

### 设置与数据

- 跟随系统 / 浅色 / 深色主题，切换立即生效。
- 跟随系统 / 简体中文 / English 国际化。
- 触感反馈、屏幕常亮（关闭 / 智能 / 常亮，智能模式可设无操作息屏时长）。
- 共享端口、近聊 TCP 端口、近聊 UDP 发现端口可配置。
- SQLite 聊天记录、数据库整理、清空记录、近聊文件占用与未引用文件清理。
- 资讯：自动同步与间隔、打开即已读、显示图片、仅 Wi-Fi 预取、最新优先、自动备份（启动每 7 天一次）、文章保留天数、二维码海报质量、公共源池服务配置、离线图片缓存清理。
- 桌面端关闭窗口留在托盘、开机自动共享。设置是独立页面，托盘与 `Ctrl/⌘+,` 均可打开。

## 架构

采用 MVVM + Provider：

```
lib/
  core/      模型、设置、数据库、路径、国际化、工具函数
  rss/       RSS/Atom/JSON Feed 抓取、解析、OPML 与 CSV 导入导出、离线图片
  nearby/    近聊快传：UDP 发现、单 TCP 端口协议、连接与文件传输
  net/       HTTP 文件共享服务（旧 zchat 协议代码保留但网络层未启用）
  state/     ChatController、NearbyController、RssController、NotesController 等（ChangeNotifier）
  services/  桌面托盘/快捷键、移动端桥接、语音录制与播放、通知、常亮、版本更新
  ui/        自适应组件、主题、页面与对话框
```

- 资讯、近聊、笔记各自维护独立的 SQLite 与偏好设置，互不影响；`ChatController` 负责个人资料、文件共享服务与全局设置。
- 通过 `Provider` / `Selector` / `context.watch` 订阅业务状态，页面负责布局与事件转发。
- 近聊聊天能力的设计与演进说明见 [`docs/CHAT_REDESIGN.md`](docs/CHAT_REDESIGN.md)。

## 协议说明

当前近聊快传使用 deer 独立协议：UDP 组播/广播发现（默认 `42223`），单 TCP 端口（默认 `42224`）复用文字、控制与分块文件传输；语音以「文件消息 + 可选 `voiceMs` 字段」实现，老版本忽略未知字段后按普通音频文件显示。文件共享 HTTP 服务默认 `42230`，支持 `Range` 下载与网页上传。二维码连接格式为 `deer://nearby?...`。

仓库保留了早期 `zchat` `v=1` 与 Go 客户端互通的实现（UDP `42223` / TCP `42224`、`42225`、HTTP `42230`），其网络层已从界面启动流程中停用，仅保留资料、共享服务与设置等基础能力。

## 开发

环境要求：Flutter 3.47.5+（Dart 3.13+）。

```bash
flutter pub get
flutter analyze
flutter test
flutter run -d linux      # 或 windows / macos / android / ios
```

### 平台补充

- Linux 构建依赖：`clang cmake ninja-build pkg-config libgtk-3-dev liblzma-dev libstdc++-12-dev libayatana-appindicator3-dev libgstreamer1.0-dev libgstreamer-plugins-base1.0-dev`。
- Linux 语音播放基于 GStreamer：`.deb` / `.rpm` 会自动安装运行库与插件；`AppImage` / `.tar.gz` 需要系统已有 `gstreamer1.0-plugins-base gstreamer1.0-plugins-good gstreamer1.0-libav`（多数桌面发行版已预装，缺失时仅语音播放不可用）。
- macOS / iOS 使用 Swift Package Manager；iOS 首次构建需要 Xcode。
- Android 使用 Java 17、minSdk 24；发布包默认使用 debug 签名，正式发布请配置自己的签名。
- iOS 真机运行需要配置开发团队；文件共享与本地网络权限已写入 `Info.plist`。

## 打包

```bash
flutter build linux --release     # build/linux/x64/release/bundle
flutter build windows --release   # build/windows/x64/runner/Release
flutter build macos --release     # build/macos/Build/Products/Release/deer.app
flutter build apk --release       # build/app/outputs/flutter-apk/app-release.apk
flutter build apk --split-per-abi
flutter build ios --release --no-codesign
```

## CI 全平台打包

- `.github/workflows/ci.yml`：`analyze`、`test`，并构建 Android APK、iOS（未签名）、macOS、Linux、Windows 产物。
- `.github/workflows/release.yml`：推送 `v*` 标签时构建全部平台并上传到 GitHub Release。

```
git add pubspec.yaml
git commit -m "chore: release v1.0.0"
git push github master

git tag -a v1.0.0 -m "deer v1.0.0"
git push github v1.0.0
```

产物命名：

| 平台 | 文件 |
| --- | --- |
| Android | `deer-android.apk` |
| iOS | `deer-ios-unsigned.zip` |
| macOS | `deer-macos.zip` |
| Linux | `deer-linux-x64.tar.gz` |
| Windows | `deer-windows-x64.zip` |

## 数据目录

| 平台 | 位置 |
| --- | --- |
| Windows | `%APPDATA%\xin.dart.deer` |
| macOS | `~/Library/Application Support/xin.dart.deer` |
| Linux | `~/.local/share/xin.dart.deer` |
| Android / iOS | 应用私有支持目录 |

下载目录默认为系统下载目录下的 `xin.dart.deer`。

资讯数据在同一目录下另存 `deer_rss.db`（订阅、文章、星标、文件夹）与 `rss_settings.json`（阅读与同步偏好），OPML 自动备份写入 `rss_backups`（每 7 天一次，保留最近 3 份），手动导出文件写入下载目录的 `rss`。笔记存于 `notes.db`，近聊的设备、消息与托管文件存于应用私有目录的 `nearby_*`。

## 安全说明

近聊快传与文件共享默认运行在可信局域网，明文传输，没有 TLS、签名或设备认证。请勿将 42223/42224/42230 暴露到公网，跨不可信网络请使用 VPN 或额外隧道。

资讯抓取只访问用户自己添加的 http/https 地址：单响应上限 4 MiB、15 秒超时、不跳过证书校验，重定向同样受限；正文按排版渲染文本与图片，链接交给系统浏览器打开。
