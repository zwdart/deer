# 文件共享 · 技术说明

> 依据当前代码整理；文件路径以仓库根目录为准。

## 1. 代码结构

| 文件 | 职责 |
| --- | --- |
| `lib/net/share_server.dart` | `ShareServer`：HTTP 服务、传输登记、目录页、文件响应（Range/HEAD）、多部分上传 |
| `lib/state/chat_controller.dart` | 持有 `ShareServer` 实例，负责 `startShare/stopShare/ensureShareServer/setShareDirs/setSharePort`、`shareUrls()/shareUrl()` |
| `lib/ui/screens/share_screen.dart` | 共享页界面、关于弹框、扫码/结果页、分享地址到近聊 |
| `lib/core/settings.dart` | `shareDir/uploadDir/sharePort/shareOnStart` 字段（端口非法时回落 42230） |
| `lib/core/paths.dart` | `httpTransfersPath` → `<dataDir>/transfers.json` |
| `lib/core/helpers.dart` | `newHttpToken`、`sanitizeFileName`、`truncateRunes`、`writeAtomic` |

## 2. 常量与上限

| 常量 | 值 | 位置 |
| --- | --- | --- |
| `maxUploadSize` | 8 GiB（单次上传累计总量） | `share_server.dart` |
| 默认 `sharePort` | 42230 | `settings.dart`（非法端口回落） |
| 端口有效范围（UI 校验） | 1024–65535 | `share_screen.dart` |
| 上传文件名长度上限 | 120 字符（runes） | `share_server.dart` |
| 上传 `next` 字段读取上限 | 2048 字节 | `share_server.dart` |
| 传输记录持久化 | `<dataDir>/transfers.json` | `paths.dart` |
| 文件 MIME 嗅探 | 扩展名优先，头部 512 字节兜底，未知 `application/octet-stream` | `ShareServer.sniffMime` |
| 进度回调节流 | 150ms | `_serveFile` |

## 3. `ShareServer` 实现要点

### 3.1 生命周期与状态

- 字段：`dir`（共享目录）、`uploadDir`（上传目录）、`running`、`port`、`onProgress`、`onError`。
- `start(port)`：先 `stop()`，再 `HttpServer.bind(InternetAddress.anyIPv4, port)`；监听请求并交给 `_handle`；异常写入 500 并回调 `onError`。
- `stop()`：关闭服务并重置 `port = 0`。
- `loadTransfers()`：读取 `transfers.json`，跳过字段缺失或磁盘文件已不存在的记录；`addTransfer(path)` 拒绝目录、生成随机 token 并持久化；`removeTransfer(token)` 删除记录。
- 辅助：`primaryHost(ips)` 跳过 `127.` 与 `169.254.` 取首个可用地址；`urls(ips)` 生成所有 `http://<ip>:<port>/`；`transferUrl(host, tr, ips)` 生成 `http://<host>:<port>/t/<token>/<编码后的文件名>`。

### 3.2 请求分发（`_handle`）

所有响应默认带 `X-Content-Type-Options: nosniff`。路径段第一段为 `t` → `_serveTransfer`；精确路径 `/health` → 纯文本 `zchat\n`；`/upload` → `_serveUpload`；其余 → `_serveDir`。任何未捕获异常由监听回调统一转 500。

### 3.3 旧附件传输（`/t/<token>/<name>`）

- 路径段不足 2 直接 404；token 未登记返回 404 + `X-Zchat-Error-Code: not_found`；磁盘文件不存在返回 404 + `X-Zchat-Error-Code: file_missing`。
- 文件名后缀不参与校验，仅用于展示名 `tr.name`。
- 命中后走 `_serveFile`，传入 `progressToken = token` 供 `onProgress` 上报进度。

### 3.4 文件响应（`_serveFile`）

- `Range` 解析（仅 `GET`/`HEAD`）：支持 `bytes=start-`（到结尾）与 `bytes=-suffix`（末尾 N 字节），不支持多段（含逗号视为非法）。非法或超出大小返回 **416** 并带 `Content-Range: bytes */<size>`；合法返回 **206** 与 `Content-Range: bytes <start>-<end>/<size>`；无 Range 或 `HEAD` 返回 **200**。
- 头信息：`Accept-Ranges: bytes`、`Last-Modified`、嗅探得到的 `Content-Type`；查询参数 `?download=1` 时设置 `Content-Disposition: attachment; filename*=UTF-8''<编码名>`。
- `HEAD` 只写响应头；文件大小为 0 时同样不写正文并上报进度。
- 正文按块写出并按 150ms 节流调用 `onProgress`（`_progress` 记录上次时间）。

### 3.5 目录页（`_serveDir`）

- 未设置 `dir`：返回提示页；若上传可用则提示页内直接带上传表单。
- `_safeJoin(dir, segments)`：规范化根目录、解析符号链接；拒绝 `.`、`..`、空字节段；拼接后再次确认仍在根目录下，越界抛异常 → **400**。
- 路径不存在 → **404**；指向普通文件时按 `_serveFile` 返回（`progressToken` 为空）；其他类型 → **404**。
- 目录列表：`Directory.list(followLinks: false)` 忽略点文件；`?q=` 做小写子串匹配；条目链接用百分号编码；排序为目录优先再按名称小写比较。
- 页面元素：搜索表单、当前数量/搜索结果数、`?uploaded=N` 蓝色提示条、返回上级、条目卡片（图标、名称、大小/日期）、空目录提示、页脚；上传可用时附带上传表单（`enctype="multipart/form-data"`，隐藏 `next` 为当前路径，`multiple` 选择文件）。
- 页面为内联 HTML + CSS（含深色模式媒体查询），文案走 i18n（`share.*` / `ui.*`），全部输出经 `_esc` 转义。

### 3.6 上传（`_serveUpload`）

1. 非 `POST` → **405**（带 `Allow: POST`）；未配置可用上传目录 → **403**；`Content-Length > maxUploadSize` → **413**。
2. `Content-Type` 必须是 `multipart/form-data` 且带 boundary，否则 **400**。
3. 用 `MimeMultipartTransformer(boundary)` 流式解析：
   - 无 `filename` 的 part 若 `name == next`，最多读 2048 字节作为返回路径；
   - 有 `filename` 的 part：文件名经 `sanitizeFileName`，空名回退 `upload`，截断到 120 字符，经 `uniquePath(uploadDir, name)` 防覆盖，流式写入文件；
   - 累计字节数超过 `maxUploadSize` 抛内部 `_TooLarge`（对 `Content-Length` 为 -1 的分块上传同样有效）。
4. 失败处理：`_TooLarge` 时删除本次已写入文件并返回 **413**；其他解析异常同样清理后返回 **400**；没有任何文件保存 → **400**。
5. 成功：**303 See Other**，`Location` 为清理后的 `next` 加上 `uploaded=<保存数量>`。`_cleanUploadNext` 仅接受站内绝对路径：拒绝 `//`、带 scheme 或 host、路径为 `/upload` 等情况，异常回退 `/`。

## 4. 控制器侧状态管理（`ChatController`）

- 初始化时构造 `ShareServer(paths.httpTransfersPath)`，`loadTransfers()` 后按设置中有效的共享/上传目录赋值；若 `shareOnStart` 且非移动端且（共享目录或上传目录非空）则调用 `startShare(announce:false, quiet:true)`。
- `startShare({announce, quiet})`：移动端直接提示 `share.file_sharing_desktop_only`；校验配置目录存在性（配置了但不存在时分别提示共享目录/上传目录不存在）；赋值 `dir/uploadDir` 后 `start(settings.sharePort)`；失败提示 `could_not_start_file_sharing`；成功后 `shareExplicit = true`，`announce` 为真时把 `shareOnStart` 写为 true 并保存；非 `quiet` 时提示已开启。
- `stopShare()`：停服务、清空运行时 `uploadDir`、`shareExplicit = false`、`shareOnStart = false` 并保存。
- `ensureShareServer()`：服务已运行直接返回 true；否则设置 `dir` 为有效共享目录、**清空 `uploadDir`**、`shareExplicit = false` 后启动；供旧聊天附件链接兜底使用，不接受上传。
- `setShareDirs(shareDir, uploadDir)`：写设置；`dir` 立即刷新，运行中同时刷新 `uploadDir`。
- `setSharePort(port)`：写设置；运行中则停止后用新端口重启，成功保留原 `shareExplicit`，失败提示（新端口未生效，需用户改回或重开）。
- 查询：`shareRunning`、`sharePortActual`、`shareUrls()`、`shareUrl()`（取第一个地址）。

## 5. 界面（`share_screen.dart`）

- `showShareAboutDialog`：三条要点（HTTP 访问、只读说明、局域网）。
- `ShareScreen`：
  - 标题「文件共享」，关于按钮；移动端额外显示扫码按钮；
  - 主开关卡片：状态文案、是否可达/说明、移动端显示仅桌面端可用；
  - 运行时展示二维码（`urls.first`）、地址列表（点击复制）、「在浏览器打开」、「发送给朋友」；
  - 共享文件夹 / 上传文件夹两行：选择目录、清空目录，未配置时显示占位说明；
  - 服务设置卡片：共享端口（点击弹窗输入，校验 1024–65535，失败提示）、本地地址、运行状态；
  - 扫码：`QrScannerScreen` → 结果 `http/https` 打开 `_ScanResultScreen`（可复制、分享、浏览器打开），否则按地址文本走旧的手动连接逻辑。
- 「发送给朋友」`_sendLinkToChat`：优先发给 `nearby.activeChatId` 当前会话；否则从近聊设备中选一个（未连接先连接），通过 `nearby.sendText` 发送含地址的文本（文案 `share.i_shared_a_folder_with_zchat`），失败给提示。

## 6. 测试覆盖

| 测试文件 | 覆盖内容 |
| --- | --- |
| `test/share_about_test.dart` | 共享页关于弹框、共享页入口卡片 |

**未覆盖（如实标注）**：`ShareServer` 的 HTTP 路由、`Range/HEAD`、目录页渲染、上传解析与上限、`_safeJoin` 越界防护、`ChatController` 的启停/端口切换逻辑目前**没有自动化测试**；需要时可按 `docs/modules/file-share/protocol.md` 中的路由契约补测试。

## 7. 建议扩展（未实现）

- 鉴权/令牌、只读开关。
- 上传/下载限速与并发限制。
- 网页端文件管理操作。
- 服务端事件或轮询刷新目录。
- 为 `ShareServer` 补充集成测试（绑定回环端口发起真实 HTTP 请求）。
