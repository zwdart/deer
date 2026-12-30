# 近聊快传 · 协议说明

> 本文件描述近聊快传的局域网发现与直连协议（`nearbyProtocolVersion = 2`）。内容与 `lib/nearby/nearby_models.dart`、`nearby_protocol.dart`、`nearby_discovery.dart`、`nearby_controller.dart` 中的实现一致。协议为自定义私有协议，无兼容旧版 v1 的保证（发现与握手均校验版本 `2`）。

## 1. 传输概览

| 用途 | 协议 | 默认端口 | 说明 |
| --- | --- | --- | --- |
| 设备发现 | UDP | 42223 | 组播 `239.255.77.77` + 网段广播；同时绑定设置的自定义发现端口与默认端口 |
| 聊天与文件传输 | TCP | 42224 | 文字、控制帧、文件分块共用同一条连接流（不再另开传输端口） |

## 2. UDP 发现

### 2.1 发送

仅在查找中、页面可见且应用在前台时，每 2 秒发送一次公告；停止查找或切后台时发送 `bye`。

公告 `hello`（UTF-8 JSON）：

```json
{
  "app": "deer",
  "v": 2,
  "kind": "hello",
  "id": "本机设备ID",
  "name": "设备名称",
  "platform": "linux",
  "port": 42224,
  "ts": 1730000000000
}
```

退出公告 `bye`：

```json
{ "app": "deer", "v": 2, "kind": "bye", "id": "本机设备ID" }
```

发送目标：每个通道向组播地址 `239.255.77.77` 发送，同时向本机各 IPv4 网卡推算的 `/24` 与 `/16` 广播地址（跳过 127 段的 `/16`）发送；广播目标缓存 10 秒。多播跳数 1、允许回环。

### 2.2 接收与校验

- 丢弃超过 4096 字节的数据报；必须是 JSON 对象。
- 校验 `app == "deer"`、`v == 2`，忽略自身 `id`。
- 同一 `id` 的公告 300ms 内去重（自定义端口与默认端口会各收到一次）。
- `kind == "bye"`：若该设备处于断开状态，无历史则移除，有历史则清空 `seenAt` 归入「最近连接」。
- `hello`：更新或新建设备（`ip` 取数据报来源地址，`port` 取公告字段，`seenAt` 更新）。

## 3. TCP 帧格式

```text
[4 字节总长 N（大端）][4 字节头长 H（大端）][H 字节 UTF-8 JSON 头][N - 4 - H 字节二进制负载]
```

- `N` 必须满足 `4 <= N <= nearbyMaxFrame`（2 MiB），否则抛格式错误并断开。
- `H` 必须满足 `1 <= H <= N - 4`；头必须是 JSON 对象。
- 单连接发送串行化（写队列），一帧失败不影响后续帧的发送队列状态；连接关闭时未完成的 `ack` 以异常结束。
- 帧头公共字段 `t` 表示类型。
- 记录 `lastInbound` / `lastOutbound` 用于心跳。

### 3.1 握手

1. 建立 TCP 连接后，接收方 3 秒内读取一帧 `hello`；
2. 主动方同样发送 `hello` 并等待对端 `hello`（3 秒超时）；
3. 双方 `hello` 帧字段：

```json
{ "t": "hello", "v": 2, "id": "设备ID", "name": "设备名", "platform": "linux", "port": 42224 }
```

握手成功后记录连接与设备（`link = connected`，更新 `lastConnectedAt`）。握手失败或超时直接断开，不创建假的设备记录。

### 3.2 心跳与断开

- 每 5 秒检查：`now - lastInbound > 15s` 则视为断线，关闭连接并把设备标为 `disconnected`；`now - lastOutbound >= 5s` 则发送 `{"t":"ping"}`。
- 收到 `ping` 立即回 `{"t":"pong"}`；`pong` 与 `bye` 只用于刷新活动时间，不改变业务状态（`bye` 帧当前仅接收不触发额外逻辑，离线判断以入站超时为准）。
- 应用切后台时主动 `bye`（UDP）并断开全部 TCP 连接。

## 4. 帧类型

| `t` | 方向 | 字段 | 说明 |
| --- | --- | --- | --- |
| `hello` | 双向 | `v, id, name, platform, port` | 握手 |
| `ping` / `pong` | 双向 | 无 | 保活 |
| `bye` | 双向 | 无 | 预留，当前不处理业务 |
| `text` | 发送→接收 | `id, text, [gid, from, fromName, members]` | 单聊/群聊文字；接收方回 `ack` |
| `ack` | 接收→发送 | `id` | 文本送达回执（4 秒超时） |
| `file-meta` | 发送→接收 | `id, name, size, mime, [voiceMs, gid, from, fromName, members]` | 开始传输文件/语音 |
| `file-chunk` | 发送→接收 | `id, [gid]`，负载为原始字节（每块最多 64 KiB） | 文件分块 |
| `file-done` | 发送→接收 | `id, [gid]` | 发送完成 |
| `file-abort` | 发送→接收 | `id, [gid]` | 中止传输，接收方删除临时文件并标记失败 |
| `group-join` | 加入方→群成员 | `id(请求号), gid, gname` | 请求加入群 |
| `group-join-ok` | 群成员→加入方 | `id(请求号), gid, gname, members, from, fromName` | 同意并下发群元信息 |
| `group-join-fail` | 群成员→加入方 | `id(请求号), gid` | 群不存在或拒绝 |
| `group-sync` | 群成员→群成员 | `gid, gname, members, from, fromName` | 群名称/成员变更同步 |

### 4.1 群元信息字段

`_groupHeaderFields(group)` 生成：

```json
{
  "gid": "g_xxx",
  "gname": "群名",
  "members": [
    { "id": "...", "name": "...", "platform": "linux", "ip": "192.168.1.2", "port": 42224 }
  ],
  "from": "发送者ID",
  "fromName": "发送者名称"
}
```

- 入站处理 `_applyIncomingGroupMeta(h, senderId, {senderName, trustName})`：
  - 本地不存在该群时新建，未提供群名时默认「群聊」；
  - 只有 `trustName == true`（`group-sync` 与 `group-join-ok`）时允许更新群名；普通 `text`/`file-meta` 附带成员名单只用于补全成员，不覆盖群名，避免旧成员发来的消息把新群名改回去；
  - 成员名单**只增不减**，已有成员按 id 更新名称/平台/IP/端口。
- `group-join` 处理：目标群存在时把请求方加入成员、保存并回 `group-join-ok`，同时向其他成员发 `group-sync`；群不存在回 `group-join-fail`。加入方等待回复 5 秒，超时为 `timeout`，未连接为 `unreachable`，`group-join-fail` 为 `notFound`。
- 群二维码载荷不含成员名单，成员变化不需要更换二维码。

### 4.2 文件与语音传输

- 发送前先打开源文件再发 `file-meta`，源文件不可读时不会让接收方进入接收状态。
- `file-chunk` 以 64 KiB 为单位循环发送；每 120ms 通知一次进度。
- 语音消息复用文件传输：`file-meta` 携带 `voiceMs`（毫秒，>0 表示语音），`mime` 由文件名 MIME 推断（`.m4a` → `audio/mp4`），消息模型仍为文件类消息，通过 `voiceMs > 0` 识别为语音。
- 群文件的 `file-meta`、`file-chunk`、`file-done`、`file-abort` 携带 `gid`（以及 `file-meta` 的发送者字段）。
- 接收方按 `id`（群聊为 `gid + senderId + id`）维护接收会话；写入完成后落盘到托管目录并通知界面。
- 失败重试：发送端 `file-abort` 后消息标为失败，可手动重试；接收端因写盘等失败留下的记录允许对端重新发 `file-meta` 复用并覆盖（`_canRestartIncoming`）。
- 群发文件对每个成员独立发送，4 秒等待成员确认，部分失败只重试失败成员。

## 5. 二维码与手动地址

### 5.1 设备/群二维码

URI 形式（`Uri` 编码）：

```text
deer://nearby?ip=<IPv4>&port=<端口>&id=<设备ID>&name=<设备名>&platform=<平台>[&gid=<群ID>&gname=<群名>]
```

- 设备二维码必带 `id/name/platform` 中非空项；群二维码额外带 `gid` 与非空 `gname`，**不带成员名单**。
- 解析规则（`parseNearbyTarget`）：
  - 含 `://` 时必须是 `scheme == deer` 且 `host == nearby`，`ip` 必须为合法 IPv4，`port` 缺失时取 42224，必须是 1–65535；
  - 否则按 `IP` 或 `IP:端口` 解析（`IP` 用默认端口 42224），同样校验 IPv4 与端口范围；
  - 解析失败返回 `null`，界面提示无效，不发起连接。

### 5.2 列表页扫码结果

- 扫码得到近聊地址：若指向本机（同 IP 同端口或同设备 ID）提示不可连接；可连接时弹窗确认后发起连接；若带 `gid` 走扫码加入群流程。
- 扫码得到其他文本/链接：按普通内容展示（不发起连接）。

## 6. 安全与兼容

- 连接无认证与加密，任何能访问该端口的设备都可发起握手与文件传输；仅限可信局域网使用。
- 版本校验：发现报文与握手均要求 `v == 2`，不兼容旧版本。
- 协议不跨公网、不穿透 NAT；无中继服务器。
- 端口冲突处理：TCP 首选端口不可用时尝试后续 20 个端口再退回随机端口，并在 UI 显示实际端口；UDP 发现同时绑定默认端口兜底，双端口都不可用退回随机端口（只能发不能收）。
