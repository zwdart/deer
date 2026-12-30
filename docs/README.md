# 文档索引

本目录是 deer 的**项目文档（非代码）**。所有内容依据当前源码整理，按「功能」与「技术/协议」拆分到独立文件，便于分别查阅。

> 约定：
> - **实现现状**：可在对应源码直接核对；
> - **额外说明**：澄清边界、历史遗留或实现细节；
> - **建议扩展 / 未实现**：当前代码**没有**该功能，写出来仅供规划参考，不代表现已支持。

## 模块文档导航

| 模块 | 功能说明 | 技术说明 | 协议说明 | 主要代码 | 相关测试 |
| --- | --- | --- | --- | --- | --- |
| 本地资讯（RSS） | [feature](modules/rss/feature.md) | [tech](modules/rss/tech.md) | — | `lib/rss/`、`lib/state/rss_controller.dart`、`lib/state/discovery_feed_state.dart`、`lib/ui/screens/rss_*` 等 | `rss_test.dart`、`rss_folders_test.dart`、`rss_sync_304_test.dart` 等 |
| 近聊快传 | [feature](modules/nearby/feature.md) | [tech](modules/nearby/tech.md) | [protocol](modules/nearby/protocol.md) | `lib/nearby/`、`lib/services/nearby_voice*.dart`、`lib/services/share_intake.dart`、`lib/ui/screens/nearby_*` | `nearby_controller_test.dart`、`nearby_screen_test.dart`、`nearby_voice*_test.dart` 等 |
| 文件共享 | [feature](modules/file-share/feature.md) | [tech](modules/file-share/tech.md) | [protocol](modules/file-share/protocol.md) | `lib/net/share_server.dart`、`lib/ui/screens/share_screen.dart`、`lib/state/chat_controller.dart` | `share_about_test.dart`（HTTP 服务本身暂无自动化测试，见文档） |
| 二维码 | [feature](modules/qr/feature.md) | [tech](modules/qr/tech.md) | — | `lib/core/qr_style.dart`、`lib/services/qr_*`、`lib/ui/qr_image_pick.dart`、`lib/ui/screens/qr_*` | `qr_tools_test.dart`、`qr_render_test.dart` |
| 记事本 | [feature](modules/notes/feature.md) | [tech](modules/notes/tech.md) | — | `lib/core/notes.dart`、`lib/state/notes_controller.dart`、`lib/ui/screens/notes_screen.dart`、`note_editor_screen.dart` | `notes_test.dart`、`notes_ui_test.dart`、`notes_about_test.dart` |
| 版本更新 | [feature](modules/update/feature.md) | [tech](modules/update/tech.md) | — | `lib/services/update/`、`lib/state/update_view_model.dart`、`lib/ui/dialogs/update_*` | `update_service_test.dart`、`update_install_dialog_test.dart` |

全局架构、分层与数据目录见 [architecture.md](architecture.md)。

## 推荐阅读路径

- **第一次了解项目**：根目录 [README](../README.md) → [architecture.md](architecture.md) → 按兴趣挑模块的 `feature.md`。
- **排查/改动代码**：对应模块 `tech.md`；涉及跨设备或浏览器交互时再看 `protocol.md`。
- **接自己的服务端**：RSS 公共源池与订阅分享见 `modules/rss/tech.md`；自建更新源见 `modules/update/tech.md`；文件共享 HTTP 契约见 `modules/file-share/protocol.md`。
- **看限制与规划**：每个 `feature.md` 末尾的「边界与限制」「未实现 / 建议扩展」表。

## 文档与代码的对应关系

- 本目录只包含 Markdown 文档，不参与构建、不被打包进应用；修改文档不影响代码功能。
- 功能变化时，优先更新对应模块的 `feature.md` 与 `tech.md`；协议字段、帧类型、HTTP 路由变化时同步更新 `protocol.md`。
- 每个模块文档末尾都列出了相关测试文件，便于改代码时同步补测试。
- 已清理的过期文档：旧版 `docs/UPDATE.md`（内容已并入 `modules/update/`）、`docs/CHAT_REDESIGN.md`（设计草案，现行规则并入 `modules/nearby/`）、`docs/SYNC.md`（未实现的设计草案）。
