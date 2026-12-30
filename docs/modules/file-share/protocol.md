# 文件共享 · 协议说明（HTTP 契约）

> 本文件描述 `lib/net/share_server.dart` 实际实现的 HTTP 行为。它不是一个跨应用标准协议，而是 deer 桌面端共享页与浏览器之间的本地 HTTP 契约。所有响应均带 `X-Content-Type-Options: nosniff`。

## 1. 监听与地址

- 监听：`HttpServer.bind(InternetAddress.anyIPv4, port)`，默认端口 42230（可在 1024–65535 修改）。
- 访问地址：`http://<局域网IP>:<port>/`，展示时跳过 `127.` 与 `169.254.`。
- 仅桌面端提供；移动端只能作为客户端访问。

## 2. 路由总览

| 方法与路径 | 说明 |
| --- | --- |
| `GET /`、`GET /<path>` | 浏览共享目录/直接获取共享目录中的文件；`HEAD` 同样支持文件 |
| `GET /?q=<词>` | 在当前目录按名称（不区分大小写）子串筛选 |
| `GET /?download=1` | 对共享目录中的文件强制 `Content-Disposition: attachment` |
| `GET /health` | 健康检查，返回 `200`，正文 `zchat\n`（`text/plain; charset=utf-8`） |
| `GET /upload`、`POST /upload` | 上传入口：`GET` 返回 405；`POST` 处理 `multipart/form-data` |
| `GET /t/<token>/<name>`、`HEAD` | 旧聊天附件下载（按 token 查 `transfers.json` 登记），支持 Range |
| 其他未匹配路径 | 按共享目录内路径处理；不存在返回 404 |

## 3. 文件响应语义

### 3.1 状态码

| 状态码 | 触发条件 |
| --- | --- |
| `200 OK` | 正常 GET/HEAD 或共享目录页面 |
| `206 Partial Content` | 带合法 `Range` 的文件请求 |
| `303 See Other` | 上传成功，跳转回 `next` 并附 `uploaded=N` |
| `400 Bad Request` | 路径越界/非法（`_safeJoin` 失败）、上传非 multipart、无文件、`next` 非法等 |
| `403 Forbidden` | 访问 `/upload` 但未配置有效上传目录 |
| `404 Not Found` | 共享目录/文件不存在；`/t/` 路径不完整、token 不存在、文件已丢失 |
| `405 Method Not Allowed` | `/upload` 非 POST（带 `Allow: POST`） |
| `413 Payload Too Large` | 上传总大小（`Content-Length` 或流式累计）超过 8 GiB |
| `416 Range Not Satisfiable` | `Range` 非法或起点超出文件大小（带 `Content-Range: bytes */<size>`） |
| `500 Internal Server Error` | 未捕获异常兜底 |

### 3.2 Range 规则

- 仅处理单段区间，`bytes=a-b` 的多段写法（含逗号）视为非法。
- 支持 `bytes=start-`（从 start 到末尾）与 `bytes=-suffix`（最后 suffix 字节；suffix ≥ 文件大小时从头返回完整内容，状态 206）。
- 语法错误、start 为负、start ≥ 文件大小 → 返回 416。
- 响应头：`Accept-Ranges: bytes`、`Last-Modified`（HTTP 日期格式）、`Content-Type`（按扩展名，未知时读头部 512 字节嗅探，仍未知为 `application/octet-stream`）；分段时带 `Content-Range: bytes start-end/size`。

### 3.3 附件下载

- `/t/<token>/...`：`token` 必填且已登记；`<name>` 不参与校验，实际下载名取登记时的 `tr.name`。
- 共享目录页面中的文件链接不带 `download=1`（由浏览器决定内联或下载）；手动追加 `?download=1` 可强制附件下载，文件名以 `filename*=UTF-8''<百分号编码>` 给出。

### 3.4 错误标识头（旧兼容）

`/t/` 路由下：

- token 未登记：`404` + `X-Zchat-Error-Code: not_found`，正文 `not found`；
- 登记的文件已不在磁盘：`404` + `X-Zchat-Error-Code: file_missing`，正文「文件已不存在」。

## 4. 目录页

- 请求 `/` 或子目录路径；不含共享目录时返回提示页（上传可用时附带上传表单）。
- 列表规则：隐藏以 `.` 开头的条目；`q` 参数做名称子串筛选；目录排在文件前，同类按名称小写升序。
- 页面包含：搜索表单（`GET /`，参数 `q`）、当前条目数或搜索结果数、`uploaded` 提示（`uploaded=N` 且 N>0）、返回上级链接、每个条目的链接（相对路径逐段百分号编码，目录以 `/` 结尾）、上传表单（仅上传可用时）。
- 页脚提示当前模式（只读 / 允许上传）。
- 页面语言随应用语言（中文或英文），文案与 `share.*`/`ui.*` i18n 键一致；HTML 输出统一转义。

## 5. 上传契约

### 5.1 请求

```http
POST /upload HTTP/1.1
Host: <ip>:<port>
Content-Type: multipart/form-data; boundary=----deer
Content-Length: <总长度，可为分块传输>

--boundary
Content-Disposition: form-data; name="next"

/<当前目录路径>
--boundary
Content-Disposition: form-data; name="files"; filename="报告.pdf"
Content-Type: application/pdf

<二进制内容>
--boundary--
```

- 可包含多个文件 part。
- `next` 可选，默认 `/`；仅接受站内绝对路径，`//`、`/upload`、带 scheme/host 的地址都会被回退为 `/`；最多读取 2048 字节。
- `filename` 可能带 `filename*=UTF-8''...` 形式，服务端会解码。

### 5.2 处理规则

- 文件名经 `sanitizeFileName` 处理后，空值或清洗为 `file` 时改用 `upload`；过长截断到 120 个字符。
- 同名文件不覆盖：生成不冲突的新文件名（`uniquePath`）。
- 上传总字节数（所有文件合计）超过 `maxUploadSize = 8 GiB`：中止并删除本次已落盘的文件，返回 413。
- `Content-Length` 大于 8 GiB 时在读取正文前直接返回 413。
- 解析异常、未收到任何文件：返回 400，并清理本次已写入的文件。

### 5.3 响应

- 成功：`303 See Other`，`Location: <next>?uploaded=<文件数>`（`next` 本身若带查询参数会被替换为仅保留 `uploaded`）。
- 失败：见状态码表，正文为对应提示文案（纯文本或 i18n 文案）。

## 6. 兼容与安全

- `/t/<token>/<name>` 与 `/health` 是早期版本留下的接口；当前应用内没有新的创建入口，`transfers.json` 仅保存已有登记。
- 无认证与 HTTPS：任何能访问端口的局域网设备都可读取（以及在上传目录开启时写入）共享内容；不应在不可信网络开启，也不建议把敏感目录设为共享目录。
- 路径穿越防护：拒绝 `..`、`.`、空字节段，并在文件系统解析符号链接后二次校验目标仍位于共享根目录内；越界返回 400。
- 上传仅允许写入上传目录，且不会覆盖已有文件。
- 返回目录页时对 `q`、文件名、标题、提示文案均做 HTML 转义。
