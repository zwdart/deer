# 记事本 · 技术说明

> 依据当前代码整理；文件路径以仓库根目录为准。

## 1. 代码结构

| 文件 | 职责 |
| --- | --- |
| `lib/core/notes.dart` | `Note`/`NoteDraft` 模型、`NotesStore`（SQLite `notes.db`）、CSV 序列化/反序列化与字符集解码 |
| `lib/state/notes_controller.dart` | `NotesController`：加载、查询、增删改、置顶、撤销恢复、导入去重、导出排序与回退写文件 |
| `lib/ui/screens/notes_screen.dart` | 列表页：搜索、排序展示、长按菜单、删除撤销、导出/导入 CSV、关于弹框 |
| `lib/ui/screens/note_editor_screen.dart` | 编辑页：标题/正文、来源区、防抖自动保存、置顶、删除、离开兜底保存 |
| `lib/state/home_view_model.dart` / `lib/state/chat_controller.dart` | 启动时初始化 `NotesController`（`Provider` 注册于 `app.dart`） |

## 2. 数据模型（`lib/core/notes.dart`）

### 2.1 `Note`

| 字段 | 类型 | 说明 |
| --- | --- | --- |
| `id` | `int?` | 未保存为 null |
| `title` | `String` | 标题 |
| `body` | `String` | 正文 |
| `sourceTitle` | `String` | 来源标题（如 RSS 文章标题/日志） |
| `sourceUrl` | `String` | 来源链接 |
| `sourceId` | `String` | 来源标识（文章 id 的字符串形式），仅入库，界面与 CSV 均未使用 |
| `pinned` | `bool` | 置顶 |
| `createdAt` / `updatedAt` | `DateTime` | 创建/更新时间 |

- `displayTitle`：标题非空用标题，否则取正文首行（去空白）；仍为空返回空串，界面显示「无标题」。
- `copyWith`、`detached()`（去掉 `id`，用于删除撤销时重新插入）、`toMap`/`fromMap`。
- `NoteDraft{title, sourceTitle, sourceUrl, sourceId}`：从文章生成笔记时的草稿，仅作为编辑页初始值，不落库。

### 2.2 `NotesStore`

- 打开 `<dataDir>/notes.db`（version 1），`PRAGMA journal_mode = WAL`。
- 表结构：

```sql
CREATE TABLE notes(
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  title TEXT NOT NULL DEFAULT '',
  body TEXT NOT NULL DEFAULT '',
  source_title TEXT NOT NULL DEFAULT '',
  source_url TEXT NOT NULL DEFAULT '',
  source_id TEXT NOT NULL DEFAULT '',
  pinned INTEGER NOT NULL DEFAULT 0,
  created_at INTEGER NOT NULL DEFAULT 0,
  updated_at INTEGER NOT NULL DEFAULT 0
)
```

（时间以毫秒/纪元整数保存，映射在 `toMap/fromMap` 中完成。）

- 方法：`open()`、`all()`（读取全部笔记）、`save(note)`（`id == null` 插入并返回带新 id 的对象，否则更新）、`delete(id)`、`close()`。

### 2.3 CSV 格式

- 表头常量 `notesCsvHeader = ['title','body','source_title','source_url','created_at','updated_at','pinned']`（**不含 `source_id`**）。
- `notesToCsv`：以 UTF-8 BOM `\uFEFF` 开头，CRLF 换行，字段按 `_csvField` 转义（含逗号、引号、换行时加引号并将 `"` 转义为 `""`）；时间写 ISO-8601；`pinned` 写 `1/0`。
- `decodeNotesCsv(bytes)`：按 BOM 识别 UTF-16 LE/BE；否则先按 UTF-8 严格解码；失败再按 GBK（`GbkCodec(allowMalformed: true)`）解码。
- `notesFromCsv(text)`：
  - `_parseCsvRows` 支持带引号字段、转义引号与多行文本；
  - 表头按小写匹配；若 `title` 与 `body` 列都不存在返回空列表；否则按表头定位相对列逐行读取，缺列按空串；
  - 空标题且空正文的行跳过；
  - `created_at/updated_at` 解析失败兜底：`updatedAt` 用当前时间，`createdAt` 用 `updatedAt`；
  - `pinned` 为 `1`/`true`/`yes` 视为 true。
- `noteSignature(note)`：`'${title}\u0000${body}\u0000${sourceUrl}'`，用于导入去重。

## 3. `NotesController`

- 字段：`notes`、`loaded`、`query`、`count`、`store`（懒加载）、`visibleNotes`。
- `init()`：打开库并读取全部笔记，置 `loaded = true`，通知界面。
- `setQuery(value)`：仅更新查询词并通知。
- `save(note)`：写库并同步内存列表（按 id 替换或追加）。
- `remove(note)`：按 id 删除并返回原对象（供撤销）；`restore(note)` 用 `detached()` 重新插入（生成新 id）。
- `togglePin(note)`：取反后走 `save`。
- `importCsv(text)`：解析后与现有笔记的 `noteSignature` 比较，重复跳过，逐条写入；返回 `(added, skipped)`。
- `exportCsv()`：对 `_sorted(notes)`（置顶优先、`updatedAt` 倒序）调用 `notesToCsv`。
- `writeExport(filename, content)`：写到 `paths.notesExportDir`（系统下载目录下的 `xin.dart.deer/notes/`），目录不存在时递归创建，返回文件路径。
- `dispose()`：关闭 `NotesStore`。
- 启动：`app.dart` 中 `NotesController(paths)..init()` 注册为 `ChangeNotifierProvider`。

## 4. 列表页实现（`notes_screen.dart`）

- AppBar：标题、新建按钮、更多菜单（导出 CSV、导入 CSV、关于）。
- 搜索输入 300ms 防抖（`_search` 控制器/Timer），更新 `notes.setQuery`。
- 列表项显示置顶标记、标题（空则「无标题」）、正文摘要、更新时间；点击进编辑页；长按弹出 `showAdaptiveActionSheet`（置顶/取消置顶、删除）。
- 删除：`notes.remove` 后弹出带「撤销」动作的 SnackBar，点击调用 `notes.restore(removed)`。
- 导出 `_exportCsv`：文件名 `notes_<yyyy-MM-dd>.csv`；`FilePicker.saveFile` 保存 UTF-8 字节，取消或异常回退 `notes.writeExport`；移动端若目标不是本地文件（content URI）再写一份本地副本作为 `sharePath`；最后 `showFileReadyDialog`。
- 导入 `_importCsv`：`FilePicker.pickFiles(type: custom, allowedExtensions: ['csv'])` → 读取字节 → `decodeNotesCsv` → 先用 `notesFromCsv(...).isNotEmpty` 判断可解析性 → 调用 `notes.importCsv` → 提示 `notes.imported [added, skipped]` 或 `notes.import_failed`。
- 空状态区分搜索无结果与无笔记；无笔记时提供新建引导。

## 5. 编辑页实现（`note_editor_screen.dart`）

- 入参：`note`（编辑已有）或 `draft`（从文章带入初始来源信息）二者之一。
- 初始值：标题/正文/来源取自 note 或 draft；`_sourceTitle/_sourceUrl/_sourceId` 随输入变化同步到待保存对象。
- 自动保存：
  - `_onChanged` 忽略仅光标/选区变化，只在文本实际改变时置 `_userEdited = true` 并启动 600ms 防抖定时器 `_debounce`，到点调用 `_persist`；
  - `_pendingSave` 判定：新建笔记且从未编辑（`_note == null && !_userEdited`）不保存，避免从文章带入标题但未输入时留下空笔记；新建笔记且标题正文都为空不保存；已有笔记内容与库中一致不保存；否则生成待保存对象（沿用创建时间与来源字段，更新 `updatedAt`）；
  - `_persist` 保存后更新 `_note`、关闭保存中状态并标记已保存过；`dispose()` 中若有待保存对象则 `unawaited(_notes.save(pending))` 兜底。
- 置顶 `_togglePin`：先 `_persist()` 保证内容落库，再 `togglePin` 并刷新当前对象。
- 删除 `_delete`：确认弹框 → `notes.remove` → 返回上一页并提示已删除（无撤销）。
- 来源区：存在来源标题或链接时展示来源行与「打开原文」按钮（`openUrl(_sourceUrl)`）。
- 底栏：左侧字数统计（`notes.arg_0__chars`），右侧保存状态；桌面端内容约束最大宽度 780。
- 顶栏：标题（新笔记显示「新建笔记」）、置顶/取消置顶、删除。

## 6. 从 RSS 写笔记

`lib/ui/dialogs/rss_dialogs.dart` 的文章操作 `runArticleAction` 中 `note` 分支：

```dart
NoteEditorScreen(draft: NoteDraft(
  title: article.title,
  sourceTitle: feedTitle,
  sourceUrl: article.link,
  sourceId: article.id?.toString() ?? '',
))
```

- 只打开不输入时 `_onChanged` 不触发，`_note == null && !_userEdited` 使 `_pendingSave` 返回 `null`，因此**不会**产生记录；一旦输入内容才开始自动保存。

## 7. 测试覆盖

| 测试文件 | 覆盖内容 |
| --- | --- |
| `test/notes_test.dart` | CSV 往返（中文、逗号、引号、多行）、UTF-8 与 GBK 解码、缺表头/空行不产生笔记、`NotesController` 新增/编辑/删除/撤销、置顶排序、搜索标题/正文/来源、重复导入去重 |
| `test/notes_ui_test.dart` | 从文章写笔记（标题与来源自动带入、正文输入后自动保存、只打开不输入不产生空笔记、文章菜单含「写笔记」且顺序分组正确） |
| `test/notes_about_test.dart` | 记事本关于弹框内容 |

## 8. 建议扩展（未实现）

- 回收站/软删除与撤销窗口。
- CSV 导出补充 `source_id` 或提供可配置列。
- 标签/文件夹与多选批量操作。
- 富文本或 Markdown 预览。
