# 近聊快传 · 技术说明

> 依据当前代码整理；文件路径以仓库根目录为准。

## 1. 代码结构

| 文件 | 职责 |
| --- | --- |
| `lib/nearby/nearby_protocol.dart` | 帧格式与 `LanConnection`（串行写队列、读帧、`pendingAcks`、`lastInbound/lastOutbound`） |
| `lib/nearby/nearby_discovery.dart` | UDP 发现：绑定自定义端口与默认端口、组播/广播发送、300ms 去重、10 秒广播目标缓存 |
| `lib/nearby/nearby_models.dart` | 设备/群组/消息/目标/托管文件模型、二维码载荷生成与解析、协议版本与默认端口常量 |
| `lib/nearby/nearby_store.dart` | JSON 持久化：`nearby_devices.json`、`nearby_messages/<peerId>.json`、`nearby_groups.json`、`nearby_group_messages/<gid>.json`；串行写链 `_enqueue` 与 `flush()` |
| `lib/nearby/nearby_controller.dart` | 核心状态机：身份、服务端监听、发现、连接、收发、群组、文件托管、重试、草稿、转发 |
| `lib/services/nearby_voice.dart` | 录音（`record`，AAC-LC 16kHz 32kbps）、播放器单例 `NearbyVoicePlayer`、失败分类 |
| `lib/services/nearby_voice_linux.dart` | Linux 播放后端 `LinuxVoicePlayerBackend`：探测并调用 `gst-launch-1.0` / `ffplay` / `mpv` |
| `lib/services/share_intake.dart` | Android 系统分享接入，`stageSharedContent` 写入待发草稿 |
| `lib/ui/screens/nearby_screen.dart` | 列表页：连接开关、设备分组、群组、草稿卡片、扫码/地址入口、更多菜单 |
| `lib/ui/screens/nearby_chat_screen.dart` | 单聊：消息列表、气泡、拖放区、输入区（`NearbyComposer`，含语音按住说话） |
| `lib/ui/screens/nearby_group_chat_screen.dart` | 群聊：复用输入/拖放能力，展示发送者名与「部分未送达」 |
| `lib/ui/screens/nearby_files_screen.dart` | 清理缓存页（多选删除、使用中跳过、清空全部） |
| `lib/ui/screens/nearby_message_actions.dart` | 长按/右键消息菜单、文字选择、转发对话框 |
| `lib/ui/screens/nearby_info_dialogs.dart` | 关于、对端信息、群邀请/加入/群信息弹框 |
| `lib/ui/screens/nearby_qr_dialog.dart` | 本机地址二维码弹框 |

## 2. 端口与常量

| 常量 | 值 | 位置 |
| --- | --- | --- |
| `defaultNearbyPort`（TCP） | 42224 | `nearby_models.dart` |
| `nearbyDiscoveryPort`（UDP） | 42223 | `nearby_discovery.dart` |
| `nearbyDiscoveryGroup` | `239.255.77.77` | `nearby_discovery.dart` |
| `nearbyProtocolVersion` | 2 | `nearby_models.dart` |
| `nearbyFreshWindow` | 6 秒 | `nearby_models.dart` |
| `nearbyMaxFrame` | 2 MiB | `nearby_protocol.dart` |
| `nearbyChunkSize` | 64 KiB | `nearby_protocol.dart` |
| `nearbyMobileMaxFileSize` | 1 GiB（仅移动端附件校验） | `nearby_chat_screen.dart` |
| 语音时长 | 最短 1 秒 / 最长 60 秒；取消上滑距离 56 | `nearby_chat_screen.dart` |

TCP 监听：先尝试设置中的首选端口，连续尝试 20 个端口后仍不可用则退回系统分配端口；监听 `anyIPv4`。设置页修改端口后调用 `applyPreferredPort`，只影响后续新连接，不强制断开现有连接。

## 3. 控制器生命周期与状态

- 构造参数：`deviceName`、`preferredPort`（默认 42224）、`discoveryPort`（默认 42223）、`enabled`（近聊连接开关，默认开启，变化时回调 `onEnabledChanged` 持久化到设置）。`init()` 依次建立本机身份、刷新本机 IP、加载存储、恢复托管文件状态、开关开启时启动监听、启动 500ms tick 定时器。
- 页面存在感与开关：列表 / 单聊 / 群聊页面通过 `enterNearby` / `leaveNearby` 引用计数登记；`setEnabled` 控制连接开关。`_present`（开关开启 + 停留在近聊模块 + 前台）时保持监听与每 2 秒一次的 `hello` 公告；关闭开关会停发现、关监听、`_disconnectAll` 并拒绝新入站；`setAppForeground(false)` 同样停发现、断开连接并关闭监听，回到前台在近聊页内重新绑定与开始发现。
- 重连：`reconnectDevice(peerId)` 清理界面已断开但底层残留的半开连接，补发一次 `hello`，用最新地址调用 `connectDevice`；若拨号期间地址变化（或短暂等待公告刷新后地址变化）则用新地址再重试一次。
- 心跳（tick 每 500ms）：
  - 前台每 5 秒检查连接：超过 15 秒无入站则断开并标记 `disconnected`；超过 5 秒无出站则发送 `ping`。
  - 超过新鲜窗口的断开设备：无历史直接删除；有历史则清空 `seenAt` 归入「最近连接」。
- 连接建立：
  - 主动连接：拨号 3 秒内完成握手（对端 `hello` 校验），失败不留设备记录；
  - 被动接受：3 秒内读取对端 `hello`，回 `hello` 并挂接连接。
- 消息状态：文本发送等待 `ack` 4 秒，超时标记失败；群消息为每个成员维护送达状态 `groupDelivery`，进度由 `_recalcGroupProgress` 汇总。
- 接收文件状态机：`file-meta` → `file-chunk`（按 `id`、群聊按 `gid+peerId` 聚合）→ `file-done`；`file-abort` 或写盘异常调用 `_abortIncoming` 清理。接收端失败时允许对端重发复用同一消息（`_canRestartIncoming`）。
- 去重与重放：`_incomingKey(id, {gid, senderId})` 区分单聊与群聊同一消息；已存在且不可重启的 `file-meta` 直接忽略。

## 4. 存储与文件托管

- 设备/群组/消息按 JSON 文件保存（见第 1 节），写入经 `_enqueue` 串行化，应用生命周期 `paused/detached` 时调用 `flush()`。
- 托管文件：
  - 发送附件会先经过 `_adoptOwnedFile` 纳入托管目录（外部文件复制进 `nearby_files/outgoing/` 或标记为 staged）；
  - 接收文件保存到 `nearby_files/<safePeer>`；
  - 暂存/草稿文件位于 `nearby_shared/`；
  - `nearbyManagedFiles()` 扫描托管目录并结合消息引用标记「使用中」；`deleteNearbyFiles` 删除可删项并返回释放空间；`cleanupNearbyOrphanFiles` 清理未被任何消息引用的文件；`nearbyFilesUsage()` 提供给设置页展示。
- 语音文件：`newVoiceRecordingPath()` 返回 `nearby_files/outgoing/voice_<id>.m4a`。

## 5. 语音技术细节

- 录音：`record` 包，AAC-LC / 32kbps / 16kHz / 单声道；`record_linux` 走 `parecord`/`ffmpeg`，不链接 GStreamer 开发库。
- 播放：
  - 非 Linux：`audioplayers`（Linux 由 `third_party/audioplayers_linux` 空插件覆盖，不引入 GStreamer 链接）。
  - Linux：`LinuxVoicePlayerBackend` 按顺序探测可执行文件（PATH 可执行位）：`gst-launch-1.0`、`ffplay`、`mpv`。播放时启动子进程，400ms 内若早退且退出码非 0 则尝试下一个候选；成功后记录首选后端。停止发 SIGTERM，1 秒后未退出补 SIGKILL。
  - `NearbyVoicePlayer.instance.available == false` 时，所有语音气泡置灰并禁用播放，不发起播放。
- 失败分类：`classifyVoicePlayFailure` 区分不可用/权限/其他，用于界面提示。

## 6. 平台差异

| 能力 | Linux | Windows/macOS | Android | iOS |
| --- | --- | --- | --- | --- |
| 发现/连接/收发 | 支持 | 支持 | 支持（需多播锁，`MobileBridge.acquireMulticast`） | 支持（需本地网络权限说明） |
| 扫码（摄像头） | 不支持，使用图片识别 | 不支持，使用图片识别 | 支持 | 支持 |
| 文件选择 | 文件/图片 | 文件/图片 | 拍照/图片/文件，单文件 ≤1 GiB | 同 Android |
| 语音播放 | 系统有 `gst-launch-1.0`/`ffplay`/`mpv` 之一才可用 | `audioplayers` | `audioplayers` | `audioplayers` |
| 系统分享接入 | 无 | 无 | 有（待发草稿） | 无 |
| 打开文件 | 系统默认打开 | 系统默认打开 | APK 调系统安装，其他系统打开 | 系统打开 |

## 7. 测试覆盖

| 测试文件 | 覆盖内容 |
| --- | --- |
| `test/nearby_controller_test.dart` | 二维码/地址解析、连接收发、失败不留假设备、对端退出不自动重连、设备 id 变化清理、切后台断连后重试、已完成重试无副作用、文件不足中止、系统分享待发、历史持久化、群创建/改名/同步、多人群聊、部分失败只重试失败成员、扫码加群 |
| `test/nearby_screen_test.dart` | 附件选项、拍照、空状态、连接开关切换与关闭态、跨页保持存在感、清理缓存入口、关于、二维码弹框、扫码结果、设备状态与重连、群聊页面、部分失败、群关于滚动、改名、邀请、加入加载与失败重试、消息操作与右键菜单、复制路径 |
| `test/nearby_files_screen_test.dart` | 清理缓存页扫描、排序、多选删除、使用中跳过、清空全部、结果提示 |
| `test/nearby_voice_test.dart` | 录音/播放封装与失败分类 |
| `test/nearby_voice_ui_test.dart` | 语音气泡置灰、按住说话交互、权限拒绝提示 |
| `test/nearby_voice_linux_test.dart` | Linux 后端探测顺序、早退切换候选、停止流程 |
| `test/nearby_transfer_meter_test.dart` | 传输速率/剩余时间估算 |
| `test/lifecycle_sleep_test.dart`、`test/keep_awake_test.dart` | 生命周期与休眠相关 |
| `test/share_intake_test.dart` | Android 分享接入的旧路径兼容 |
| `test/settings_nearby_files_test.dart` | 设置页近聊文件占用显示与清理入口 |

**未覆盖（如实标注）**：真实双机/多网卡环境下的 UDP 发现与打洞类网络互通、移动端原生多播锁、系统安装 APK 流程，均依赖设备环境，自动化测试仅用内存/模拟方式覆盖核心状态机。

## 8. 建议扩展（未实现）

- 传输加密/鉴权（当前明文）。
- 断点续传与失败分块定位。
- 群成员管理（移除/退群）与成员在线状态刷新策略。
- 消息搜索与导出。
- 多文件队列的并发度与限速配置。
