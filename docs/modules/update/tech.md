# 版本更新 · 技术说明

> 依据当前代码整理；文件路径以仓库根目录为准。本文件替代旧版根目录 `docs/UPDATE.md`。

## 1. 代码结构

| 文件 | 职责 |
| --- | --- |
| `lib/services/update/update_platform.dart` | `UpdatePlatform` 枚举、当前平台识别、本机架构、Linux 首选包格式、各平台扩展名/名称/架构提示词 |
| `lib/services/update/update_models.dart` | `AppVersion` 解析与比较、`UpdateAsset`/`UpdateRelease`/`UpdateCheckResult`、`UpdateException`、`UpdateFeedParser` |
| `lib/services/update/update_service.dart` | HTTP 获取、`selectAsset`、缓存命名与查找、下载（`.part` + 进度 + 完整性）、打开/分享安装包 |
| `lib/services/update/rurss_update_source.dart` | 自建 rurss 更新源：`fetchJson` 与响应转换 `convert`、`UpdateNoReleaseException` |
| `lib/state/update_view_model.dart` | `UpdateViewModel`：状态机、源选择与回退、缓存复用、下载、打开/分享/定位/复制/浏览器 |
| `lib/ui/dialogs/update_dialog.dart` | 更新对话框：各状态视图、按钮、更多菜单、桌面端退出确认 |
| `lib/ui/dialogs/update_source_dialog.dart` | 更新源设置弹框（读写 `rss.settings.updateBaseUrl`） |
| `lib/app.dart` | 注册 `UpdateViewModel(readUpdateBaseUrl: () => rss.settings.updateBaseUrl, quitForInstall: desktop ? desktop.quit : null)` |
| `lib/core/rss_settings.dart` | 字段 `updateBaseUrl`（默认空串）及持久化 |
| `.github/installer/deer.iss` | Windows Inno Setup 安装脚本 |

## 2. 平台与资源选择（`update_platform.dart`）

- `UpdatePlatform{android, ios, macOS, windows, linux}`，`current` 按运行平台判断（Web 视为 linux）。
- `id` = 枚举名（`android/ios/macOS/windows/linux`），rurss 查询时转小写。
- `architecture`：由 `ffi.Abi.current()` 映射：含 `arm64` → `arm64`；含 `arm` → `arm`；含 `x64`/`amd64` → `x64`；含 `ia32`/`x86` → `x86`；否则空串。
- `preferredPackageExtension`（仅 Linux）：
  - 环境变量 `APPIMAGE` 非空 → `.appimage`；
  - `Platform.resolvedExecutable` 以 `/opt/` 开头时读 `/etc/os-release` 的 `ID` 与 `ID_LIKE`：含 `arch` → `.pkg.tar.zst`；含 `fedora/rhel/centos/suse/rocky/almalinux/amzn` 任一 → `.rpm`；读取失败或均不匹配 → `.deb`；
  - 其他情况（如直接从目录运行）返回 `null`。
- 扩展名：

| 平台 | `extensions` |
| --- | --- |
| android | `.apk` |
| ios | `.ipa`, `.zip` |
| macOS | `.dmg`, `.pkg`, `.zip` |
| windows | `.exe`, `.msi`, `.zip` |
| linux | `.appimage`, `.deb`, `.rpm`, `.pkg.tar.zst`, `.tar.gz`, `.tar.xz`, `.zip` |

- `nameHints`：android `android/apk`；ios `ios/iphone/ipad/ipa`；macOS `macos/mac/darwin/dmg`；windows `windows/win/win64/exe`；linux `linux/appimage/deb/rpm`。
- `architectureHints`：android `universal/arm64/aarch64/arm`；ios `universal/arm64`；macOS `universal/arm64/x64/x86_64`；windows `x64/x86_64/amd64/win64`；linux `x64/x86_64/amd64`。

## 3. 版本与模型（`update_models.dart`）

### 3.1 `AppVersion`

- `parse(raw, {build})`：忽略 `v` 前缀；解析 `major.minor.patch`、`+build`、`-preRelease`；缺省段按 0。
- `compareTo`：
  1. `major` → `minor` → `patch`；
  2. 仅当双方都提供构建号时比较构建号；
  3. 主版本相同时比较预发布：双方都无 → 相等；一方有 → 无预发布者更大；都有则按段比较（数字段按数值、字母段按字典序，段数不齐时缺少段更小），例如 `2.0.0-beta < 2.0.0-beta.2 < 2.0.0-rc.1 < 2.0.0`。
- `display`/`toString` 输出原始版本字符串。

### 3.2 解析（`UpdateFeedParser.parseRelease(json)`）

- 顶层为列表时：取第一条非 `draft` 且非 `prerelease` 的发布；若全部被过滤则取第一条；空列表抛 `UpdateException`。
- 顶层为对象时按以下字段兼容读取：

| 标准字段 | 兼容字段 |
| --- | --- |
| `version` / `tag_name` / `tag` / `title` | 版本取 `version` 优先，其次 `tag_name`/`tag`/`title` |
| `name` | `title`、`release_name` |
| `body` | `notes`、`changelog`、`description` |
| `html_url` | `release_url`、`releaseUrl`、`url` |
| `published_at` | `publishedAt`、`date` |
| `build` | `build_number`、`buildNumber` |
| `prerelease` | 布尔 |
| `assets[].name` | `filename`、`file_name` |
| `assets[].browser_download_url` | `download_url`、`url`、`href` |
| `assets[].size` | `bytes`、`file_size` |
| `assets[].content_type` | `contentType`、`type` |

- `assets[].name` 为空时从 URL 取文件名；单个损坏的 asset 会被忽略。
- 版本为空抛 `UpdateException('更新接口缺少版本号')`。
- `UpdateAsset.fromJson`：`url` 为空时视为无效资源。

### 3.3 `UpdateCheckResult`

- 字段：`localVersion`、`remoteVersion`、`release`、`asset`、`platform`。
- `hasUpdate`：`remoteVersion > localVersion`。
- `hasAsset`：`asset != null`。
- `downloadUrl`：`asset?.url ?? release.htmlUrl`（无安装包时指向发布页）。

## 4. 更新服务（`update_service.dart`）

### 4.1 构造与请求

- 默认 `feedUrl = 'https://api.github.com/repos/zwdart/deer/releases/latest'`，另有 `githubReleases` 常量。
- 构造参数：`feedUrl`、`userAgent`（默认 `deer-updater`）、`authorization`（可选）、`timeout`（默认 15 秒）、`jsonLoader`（测试或自定义源注入）。
- `fetchLatest()`：
  - 提供 `jsonLoader` 时直接使用其返回值解析；
  - 否则 `HttpClient` 连接超时 15 秒，请求头 `Accept: application/vnd.github+json`、`User-Agent`、可选 `Authorization`，读取响应体同样受超时约束；
  - 响应处理：2xx 解析 JSON；否则 `_httpError`：
    - 403 且响应体含 `rate limit` → 「GitHub API 访问频率受限，请稍后重试或使用浏览器打开」；
    - 404 → 「没有找到发布版本」；
    - 其他 → 「更新服务器返回错误：HTTP <status>」。
  - 超时 → 「检查更新超时，请稍后重试」；`SocketException` → 「无法连接更新服务器，请检查网络」；`HttpException` → 「更新服务器返回了无效的响应」；`FormatException` → 「更新接口返回的 JSON 无法解析」。
- `check({localVersion, localBuild, platform, architecture})`：解析本机版本 → `fetchLatest()` 解析发布 → `selectAsset(...)` → 返回 `UpdateCheckResult`。

### 4.2 资源选择评分（`selectAsset`）

对每个 asset 计算分数：

1. 扩展名匹配：`probe = (name + ' ' + url).toLowerCase()` 包含任一平台扩展名才纳入候选，基础分 `1000 - 扩展名序号 * 20`；不匹配则跳过。
2. `preferredExtension` 优先：`name.toLowerCase().endsWith(preferredExtension)` +200。
3. `nameHints` 命中 +220。
4. `architectureHints` 命中 +35。
5. 本机架构匹配：传入 `architecture` 归一化为 token 集合（`arm`/`aarch64` → `{arm64, aarch64}`；`x86`/`x64`/`amd64` → `{x64, x86_64, amd64}`；其他取自身）；命中 +300，命中其他已知架构（`arm64/aarch64/armv7/arm/x64/x86_64/amd64/x86`）则 -120。
6. 名称含 `setup` 或 `installer` +120。
7. 名称含 `debug`、`symbols`、`sha256`、`.sig`、`.txt` 任一 -900（大幅降权而非硬剔除）。
8. 排序：分数降序，同分按 `name` 字典序；返回最高分或 `null`。

### 4.3 缓存与下载

- `cachedFileName(version, asset)`：对 `'$version|${name}|${url}|${size}'` 做 SHA-256，取前 16 位十六进制 + 安全扩展名；复合扩展名 `.tar.gz`、`.tar.xz`、`.pkg.tar.zst` 原样保留，其余取 `p.extension`。
- `findCachedDownload(version, asset, {directory})`：默认在 `defaultDownloadDirectory()` 查找；文件存在且 `asset.size > 0` 时要求大小完全一致，否则删除返回 `null`。
- `download(asset, {version, directory, onProgress})`：
  - 目标目录默认 `defaultDownloadDirectory()` 并递归创建；
  - 目标文件用 `cachedFileName`，写入同目录的 `<name>.part`（先删旧 `.part`）；
  - `HttpClient(autoUncompress: false)`，请求 URL 为 `_resolve(asset.url)`：相对地址以 `feedUrl` 解析；
  - 非 2xx 抛「下载失败：HTTP <status>」；
  - 总大小取 `contentLength > 0 ? contentLength : asset.size`；
  - 流式写入，每累计 256 KiB 或达到总大小时回调一次进度；
  - 结束后若 `asset.size > 0 && received != asset.size` 抛「下载不完整，请重试」；
  - 删除旧目标文件后 `.part` 重命名为正式文件；失败时清理 `.part`；
  - 错误映射：`UpdateException` 原样抛出；超时 →「下载超时，请稍后重试」；`SocketException` →「下载失败，请检查网络连接」。
- `defaultDownloadDirectory()`：`getDownloadsDirectory()` → 失败则 `getExternalStorageDirectory()` → 再失败用 `getApplicationDocumentsDirectory()`；返回 `<root>/xin.dart.deer/updates`。

### 4.4 打开与分享

- `openDownloaded(file)`：
  - 文件不存在抛 `update.package_missing`；
  - Android 非 `.apk`、iOS 非 `.ipa`/`.zip` 抛 `update.package_invalid`；
  - Linux 且 `.appimage`：`chmod +x`（失败忽略）；
  - iOS：`SharePlus` 分享文件；
  - Android：调用 `ApkInstaller.install(file.path)`，返回错误则抛 `UpdateException(error)`；
  - 桌面：`OpenFilex.open(file.path)`，结果非 `done` 时抛「无法打开安装包」或系统返回的 message。
- `shareDownloaded(file)`：文件不存在抛错；Linux 直接返回 `false`；其他平台调 `SharePlus`，结果 `unavailable` 或 `UnimplementedError` 返回 `false`，其余返回 `true`。

## 5. 自建更新源（`rurss_update_source.dart`）

- 接口：`GET {baseUrl}/api/versions/latest?platform=<平台小写 id>`，`Accept: application/json`，`User-Agent: deer-updater`；`baseUrl` 去除首尾空白与尾部斜杠；超时 15 秒。
- 响应为统一信封：

```json
{
  "code": 0,
  "message": "ok",
  "data": {
    "version": "1.3.0",
    "changelog": "更新说明",
    "release_date": "2026-02-01",
    "file_name": "deer-1.3.0-linux-x64.deb",
    "download_url": "https://.../deer-1.3.0-linux-x64.deb",
    "file_size": 43210000
  },
  "requestId": "req_..."
}
```

- `convert(decoded)`：
  - 非 Map → 抛「更新接口返回的数据格式不正确」；
  - `code != 0` → 抛「更新服务器返回错误：<message 或 code>」；
  - `data` 非 Map → 抛 `UpdateNoReleaseException`（当前平台无发布版本）；
  - 否则返回 `{...data, 'published_at': data['release_date'], 'assets': [data]}`，交给 `UpdateFeedParser` 解析。`data` 中的 `changelog`、`file_name`、`download_url`、`file_size` 等由解析器兼容字段读取；**不把 `version_code` 映射为 build**。
- `fetchJson(baseUrl, platform, {timeout})`：
  - HTTP 404 → `UpdateNoReleaseException`；
  - 非 2xx → 「更新服务器返回错误：HTTP <status>」；
  - 其他异常映射同 `UpdateService`（超时/连接/协议/JSON 解析）。
- 回退机制：`UpdateNoReleaseException` 由 `UpdateViewModel` 捕获后改用默认 GitHub 服务重新检查。

## 6. 状态机（`UpdateViewModel`）

- 构造参数：`service`（默认 `UpdateService()`）、`platform`（默认当前平台）、`architecture`（默认平台推断）、`readUpdateBaseUrl`（每次检查时现读更新源设置）、`quitForInstall`（桌面端退出回调，移动端为 null）。
- 状态枚举 `UpdateStatus{idle, checking, upToDate, available, noAsset, downloading, downloaded, error}`；字段 `result`、`error`、`localVersion`、`received`、`total`、`downloadedFile`；派生 `busy`（checking/downloading）、`progress`（`total > 0 ? received/total : 0`）、`link`（`result?.downloadUrl`）、`sourceLabel`（空 → `GitHub`；否则 URL host 或原串）。
- `_sourceForCheck()`：现读 `updateBaseUrl`；空则用注入的 `service`；否则构造 `UpdateService(feedUrl: baseUrl, jsonLoader: () => RurssUpdateSource.fetchJson(baseUrl, platform))`。
- `check({localVersion, localBuild})`：
  - `busy` 时忽略；先重置 `result/error/received/total` 并通知；
  - 版本/构建未传时由 `PackageInfo.fromPlatform()` 读取；
  - 调用源 `check`，捕获 `UpdateNoReleaseException` 回退 GitHub `service.check`；
  - 无更新 → `upToDate` 并清空 `downloadedFile`；
  - 无匹配 asset → `noAsset` 并清空 `downloadedFile`；
  - 有更新有 asset：对**当前生效源**调用 `findCached(asset, version)`；命中则 `received = total = asset.size`、状态 `downloaded`（复用缓存）；否则 `available`；
  - 任何异常 → `error`，`error` 为 `UpdateException.message` 或异常字符串。
- `download()`：无 asset 或正在下载时忽略；设置 `downloading` 与初始 `total = asset.size`；调用 `_sourceForCheck().download(asset, version, directory: defaultDownloadDirectory(), onProgress)` 更新 `received/total`；成功 → `downloaded`，失败 → `error`。
- `openDownloaded()`：无文件返回「安装包尚未下载」；调用 `service.openDownloaded(file)` 成功后若 `quitForInstall != null` 则 `unawaited(quit())`（不阻塞返回）；异常返回错误串。
- `shareDownloaded()`：无文件返回 `update.package_missing`；`service.shareDownloaded` 返回 false → `update.share_unsupported`；异常返回错误串。
- `revealDownloaded()`：`FolderOpener.open(path)`，失败返回 `ui.could_not_open_download_folder`。
- `copyLink()`：写剪贴板；`openInBrowser()`：无链接返回「没有可用的下载链接」，`openUrl` 失败返回「无法打开浏览器」。
- `reset()`：非 busy 时回到 `idle` 并清空结果、错误、进度与文件。

## 7. 界面（`update_dialog.dart` / `update_source_dialog.dart`）

- `showUpdateDialog(context, model)`：内部 `ChangeNotifierProvider.value`；弹框最大宽 460、最大高 86% 屏高；头部状态图标、标题、副标题（包含当前源 `update.source_current`）。
- 标题映射：`idle` → 版本更新；`checking` → 正在检查更新；`available`/`noAsset` → 发现新版本；`upToDate`、`downloading`、`downloaded`、`error`（检查失败）各有对应文案。
- 内容区：
  - `idle`/`checking`：加载指示；
  - `upToDate`：当前版本；
  - `noAsset`：提示无当前平台安装包，可去发布页手动下载；
  - `available`：当前版本 → 最新版本、发布日期、平台、包名、包大小（有 size 时）、更新说明（无则提示无更新说明）；
  - `downloading`：进度条、百分比、已下载/总大小；
  - `downloaded`：保存路径；
  - `error`：错误文案。
- 底部按钮：
  - `idle`：检查更新（弹框通常在检查开始后才展示，此状态短暂）；`checking`：隐藏；
  - `upToDate`：重新检查；
  - `noAsset`：浏览器打开（主按钮）+ 关闭；
  - `available`：下载（平台按钮文案：Android `ui.download_apk`、iOS `share.download_share`、桌面 `update.download_package`）+ 稍后 + 更多菜单；
  - `downloading`：隐藏；
  - `downloaded`：打开安装包（iOS 文案为分享安装包、Android/桌面为打开安装包）；非 Linux 额外显示「分享安装包」+ 更多菜单；Linux 不显示分享按钮；
  - `error`：有匹配安装包时主按钮为「重试下载」（调用 `download()`），否则为「重新检查」（调用 `check()`）；次按钮关闭。
- 更多菜单：桌面端已下载时显示「在文件夹中显示」；复制下载链接、在浏览器打开。
- `_openDownloaded`：桌面端且 `quitForInstall != null` 时先弹出确认框（标题 `update.quit_before_install_title`、内容 `update.quit_before_install_message`、确认按钮 `update.quit_before_install_confirm`），确认后才调用 `model.openDownloaded()`；错误用提示条展示。
- `_shareDownloaded`：返回 `update.share_unsupported` 时降级调用 `revealDownloaded()` 并提示已定位文件（Linux 上该按钮不显示，见上文）。
- `showUpdateSourceDialog`：编辑 `updateBaseUrl`，保存时 `_normalize`（去空白、去末尾斜杠、无协议补 `https://`、空串保留），「重置」清空；显示当前源标签与输入提示。

## 8. 设置页入口

- 「设置 → 关于」区四个图标：检查更新（先 `update.reset()` 再 `update.check(localVersion: c.version)` 后弹出对话框）、更新源设置（`showUpdateSourceDialog`）、项目主页（GitHub 仓库）、关于链接编辑。
- 「我的」页提供「检查更新」入口（逻辑同上）。
- 「设置 → 关于」同时显示应用版本 `c.version` 与协议文案 `zchat v1`（**现状说明**：该文案为历史遗留展示，当前近聊协议实际为 v2，见 `nearby/protocol.md`；如需统一可单独调整）。

## 9. Windows 安装器（`.github/installer/deer.iss`）

- Inno Setup 6 脚本；`CloseApplications=no`、`RestartApplications=no`。
- `IsDeerRunning()` 通过 `taskkill`/进程检测判断 `deer.exe` 是否运行。
- `PrepareToInstall`：交互安装提示选择关闭 deer 或取消（选关闭则 `taskkill.exe /IM deer.exe /F`）；静默模式检测到运行直接返回错误（`Setup was cancelled because deer is still running...`）。
- `[Run]` 提供安装完成后启动选项。

## 10. 测试覆盖

| 测试文件 | 覆盖内容 |
| --- | --- |
| `test/update_service_test.dart` | 版本解析与比较（构建号仅双方存在时比较、预发布顺序）、GitHub/自定义 JSON 解析、发布列表取首个稳定版、非法载荷拒绝；全平台资源选择、同格式优先、完整安装器优先于便携包、架构提示、无匹配返回 null；缓存文件名稳定、缓存复用跳过下载、大小不符重新开始；`shareDownloaded` 降级与成功；桌面端打开成功触发退出、失败不退出、移动端无退出回调；rurss `convert` 不映射 `version_code` 到 build、无版本/业务错误抛错、`fetchJson` 路径与平台小写、404 时回退 GitHub |
| `test/update_install_dialog_test.dart` | 桌面端打开确认框取消不退出不打开、确认后打开并请求退出、移动端无确认框 |

## 11. 建议扩展（未实现）

- 启动后定时检查更新与忽略版本。
- 下载前/后校验 SHA256 或签名。
- 断点续传与后台下载通知。
- 统一自建源的路径约定（当前固定为 `/api/versions/latest`）。
- 修正「设置 → 关于」中「zchat v1」历史文案。
