# 版本更新 · 功能说明

> 依据当前代码整理。**「建议扩展」表示当前未实现**；**「额外说明」**用于澄清边界或实现细节。

## 1. 模块定位

版本更新负责：读取本机版本 → 从更新源获取最新版本信息 → 按平台/架构选择安装包 → 应用内下载并复用缓存 → 打开或分享安装包；同时允许把更新源从默认的 GitHub Releases 切换为自建的 rurss 更新服务器。

- 入口：
  - 「设置 → 关于」区四个图标之一「检查更新」；
  - 「我的」页「检查更新」入口；
  - 「设置 → 关于」旁的「更新源设置」入口（`showUpdateSourceDialog`）。
- 相关代码：`lib/services/update/`、`lib/state/update_view_model.dart`、`lib/ui/dialogs/update_dialog.dart`、`lib/ui/dialogs/update_source_dialog.dart`、`lib/app.dart`（注册 `UpdateViewModel`）、`lib/ui/screens/settings_screen.dart` / `profile_screen.dart`（入口）。
- 所有网络请求只用于检查与下载更新；不上传任何用户数据。

## 2. 功能清单

### 2.1 检查更新

- 读取本机版本：优先使用调用方传入的版本号/构建号，缺失时用 `package_info_plus` 读取（当前 `pubspec.yaml` 版本 `0.0.2+1`）。
- 更新源：
  - **默认 GitHub**：`https://api.github.com/repos/zwdart/deer/releases/latest`；
  - **自定义更新服务器**：在更新源设置里填写地址后立即生效（无需重启），请求 `{地址}/api/versions/latest?platform=<平台>`；若该服务器返回 404 或当前平台未发布（无 `data`），自动回退 GitHub 官方源。
- 比较规则（语义化版本）：`major.minor.patch`，仅当双方都带构建号时比较构建号，再比较预发布后缀（`beta.2 > beta.1`，`2.0.0-rc.1 < 2.0.0`）。只有远端版本大于本机才视为有更新。
- 结果状态：已是最新 / 有新版本 / 有新版本但无当前平台安装包 / 检查失败（展示错误原因）。
- 「重新检查」可直接再次检查；检查期间会禁用重复操作。

### 2.2 选择安装包

- 按当前平台可选扩展名筛选：
  - Android `.apk`；iOS `.ipa`、`.zip`；macOS `.dmg`、`.pkg`、`.zip`；Windows `.exe`、`.msi`、`.zip`；Linux `.AppImage`、`.deb`、`.rpm`、`.pkg.tar.zst`、`.tar.gz`、`.tar.xz`、`.zip`。
- 优先规则（综合评分）：
  - 扩展名匹配且文件名包含平台关键词；
  - Linux 下优先与当前安装方式一致的包：AppImage 运行时优先 `.appimage`；`/opt/` 下安装时按发行版区分 `.deb`/`.rpm`/`.pkg.tar.zst`；
  - 命中本机架构（`x64` / `arm64` 等）优先，命中其他架构降权；
  - 文件名含 `setup` / `installer` 的完整安装器优先于便携包；
  - 名称含 `debug`、`symbols`、`sha256`、`.sig`、`.txt` 的文件被排除。
- 没有匹配资源时进入「无安装包」状态，引导到发布页面用浏览器打开。

### 2.3 下载与缓存

- 确认更新后点击「下载」，下载到系统下载目录下的 `xin.dart.deer/updates/`（无法获取下载目录时依次回退到外部存储目录、应用文档目录）。
- 下载过程显示进度条、百分比与已下载/总大小；可点「隐藏」关闭对话框，下载在后台继续（**额外说明**：再次打开检查更新时，若文件已完整下载会直接显示为已下载状态）。
- **缓存复用**：安装包按「版本 + 文件名 + 下载地址 + 大小」生成稳定缓存名；同一版本已完整下载的文件会直接复用，不重复下载；大小不符的缓存文件会被清理后重新下载。
- 下载先写 `.part` 临时文件，完整后才改为正式文件名；失败会删除临时文件；下载不完整（与声明的文件大小不符）会报错。
- 下载完成后显示保存路径，并可直接打开/分享。

### 2.4 打开与分享安装包

- **打开**：
  - 桌面端（macOS / Windows / Linux）：先弹出确认框，说明安装前将退出应用，确认后交给系统默认程序打开安装包并退出 deer（Linux 的 AppImage 会先加可执行权限）；打开失败不会退出。
  - Android：走专用安装通道（先检查/引导「安装未知应用」权限，再交给系统安装器）；非 `.apk` 文件会提示无效。
  - iOS：不直接安装，改为打开系统分享面板（`SharePlus`），仅接受 `.ipa` / `.zip`。
- **分享**：已下载状态下，非 Linux 平台显示「分享安装包」按钮；Linux 因系统分享能力限制**不显示**该按钮，改用「更多 → 在文件夹中显示」；其他平台若系统分享不可用（例如旧版 Windows 回退到邮件），会自动降级为定位到文件并提示。
- **在文件夹中显示**：桌面端已下载状态下「更多」菜单提供该操作（Linux 也只能通过这里定位文件）。
- **更多菜单**：复制下载链接、在浏览器打开（可用浏览器手动下载）。
- 下载文件缺失时给出对应提示。

### 2.5 更新源设置

- 设置项：`rss_settings` 中的 `updateBaseUrl`（「更新源设置」弹框修改）。
- 校验/规范化：去掉首尾空白与末尾斜杠；留空表示使用 GitHub 官方源；无协议时自动补 `https://`；提供「重置」清空输入。
- 当前源名称会在更新对话框顶部显示（GitHub 或所填地址的主机名），便于确认切换是否生效。
- rurss 更新源协议（`GET /api/versions/latest?platform=...`）见 `update/tech.md`。

### 2.6 安装器配合（Windows）

- Windows 安装包由 Inno Setup 生成（`.github/installer/deer.iss`）：
  - 关闭 Inno 的自动关闭/重启应用行为（`CloseApplications=no`、`RestartApplications=no`）；
  - 安装前检测 `deer.exe` 是否在运行（包括隐藏在托盘的情况）：交互安装询问「关闭 deer 并继续」或取消，确认后强制结束进程；静默安装检测到仍在运行则直接报错退出，要求先手动退出 deer。

## 3. 发布产物与命名

当前 CI 发布脚本（`.github/workflows/release.yml`，`FLUTTER_VERSION: "3.47.5"`，tag `v*` 触发）生成以下产物并平铺上传到 GitHub Release：

| 平台 | 产物 |
| --- | --- |
| Android | `deer-<版本>-android-{armeabi-v7a,arm64-v8a,x86_64,universal}.apk` 与 `deer-<版本>-android.aab` |
| Windows | `deer-<版本>-windows-{x64,arm64}-portable.exe`、`-portable.zip`、`-setup.exe` |
| Linux | `deer-<版本>-linux-{amd64,arm64}-portable.AppImage`、`-portable.tar.gz`、`deer-<版本>-linux-{amd64,arm64}.deb`、`.rpm` |
| macOS | `deer-<版本>-macos-{arm64,x64}.zip`、`deer-<版本>-macos-{arm64,x64}.dmg`（ad-hoc 签名） |

**额外说明**：以上命名包含平台与架构关键字，可被当前资源选择评分规则识别；旧文档中 `deer-android.apk`、`deer-linux-x64.tar.gz` 等命名已不再生成。

## 4. 边界与限制

- 不自动检查更新，仅在用户点击入口时检查（**建议扩展**：启动后定时检查）。
- 不做签名/哈希校验（**建议扩展**：校验 SHA256 或安装包签名）；依赖 HTTPS 与系统安装器自身校验。
- 不支持增量更新/静默安装；iOS 未签名包只能分享，无法直接安装。
- 桌面端打开安装包前会退出应用，正在进行的传输会中断。
- 应用内没有「忽略此版本」或强制更新机制。
- 下载进度在对话框隐藏后通过模型状态保留，但界面没有独立的后台下载通知（**建议扩展**）。
- 自定义更新源仅支持 rurss 风格接口与 GitHub 兼容 JSON（**额外说明**：填写自建地址时请求的是 `{地址}/api/versions/latest`，不是直接把填写地址当 JSON 文件地址）。

## 5. 未实现 / 建议扩展一览

| 项目 | 状态 |
| --- | --- |
| 启动后自动检查更新 | 建议扩展（未实现） |
| 安装包 SHA256/签名校验 | 建议扩展（未实现） |
| 增量更新、静默安装 | 未实现 |
| 忽略版本 / 强制更新策略 | 建议扩展（未实现） |
| 后台下载通知与断点续传 | 建议扩展（未实现） |
| 应用内镜像/CDN 切换 | 建议扩展（未实现） |
