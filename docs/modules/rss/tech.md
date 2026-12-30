# RSS 资讯 · 技术说明

## 1. 代码结构

| 位置 | 职责 |
| --- | --- |
| `lib/core/rss_models.dart` | `FeedSource`、`RssArticle`、`RssFolder`、`RecommendedFeed`、`PubrssFacet` 等模型 |
| `lib/core/rss_database.dart` | 本地 SQLite（`deer_rss.db`）建表、索引、查询、批量状态更新、统计与清理 |
| `lib/core/rss_settings.dart` | `RssSettings` 与 `RssSettingsStore`（`rss_settings.json`），含公共源池与更新源配置 |
| `lib/core/recommended_feeds.dart` | 加载 `assets/recommended_feeds.json` 并校验 |
| `lib/core/share_text.dart` | 文章分享文本（标题 + 链接 + `[deer]` 落款） |
| `lib/rss/rss_fetcher.dart` | HTTP 抓取：大小/超时限制、字符集解码、证书信任、条件请求、HTML 误判 |
| `lib/rss/rss_parser.dart` | RSS 2.0 / RSS 1.0 / Atom / JSON Feed 解析、日期解析、摘要/图片提取，单源上限 400 |
| `lib/rss/rss_importer.dart` | OPML 2.0 与 CSV 导入导出（`RssExchange`） |
| `lib/rss/rss_probe.dart` | 只读实时探测（不写库） |
| `lib/rss/rss_offline.dart` | 离线图片存储（`RssOfflineImages`）与预取队列（`RssOfflinePrefetcher`） |
| `lib/rss/pubrss_client.dart` | 公共源池客户端：HMAC 签名分页目录、公开分享详情、分享码解析 |
| `lib/state/rss_controller.dart` | 唯一状态入口：订阅/文件夹/信息流/同步/离线预取/导入导出/备份 |
| `lib/state/discovery_feed_state.dart` | 发现页查询、分页、失败回退与竞态丢弃 |
| `lib/ui/screens/` | `rss_screen`、`rss_reader_screen`、`starred_screen`、`feeds_screen`、`recommended_feeds_screen`、`pubrss_share_screen` |
| `lib/ui/dialogs/rss_dialogs.dart` | 添加/编辑订阅、菜单、详情、分享海报、公共源池凭据、文件导入导出等弹框 |
| `lib/ui/widgets/rss_cards.dart` 等 | 文章/订阅/文件夹卡片、正文 HTML 渲染、探测面板、图片组件 |

## 2. 数据存储

### 2.1 SQLite 表（`deer_rss.db`）

```text
feed_sources
  id, title, url(UNIQUE), site_url, feed_type, icon_url, category,
  sync_enabled, offline_enabled, sort_order, unread_count,
  last_synced_at, last_sync_error, etag, last_modified_header, created_at

articles
  id, feed_source_id, guid, title, link, author, summary, content,
  image_url, published_at, sort_at, created_at, is_read, is_starred
  UNIQUE(feed_source_id, guid)

rss_folders
  id, name, description, created_at

rss_folder_items
  folder_id, source_id, created_at
  PRIMARY KEY(folder_id, source_id)
  唯一索引 folder_items_source(source_id)  // 一个源只能属于一个文件夹
```

- 索引：文章排序 `(sort_at DESC, id DESC)`、按源分页 `(feed_source_id, sort_at DESC, id DESC)`、`is_read`、`is_starred`；订阅源 `(sort_order, created_at)`。
- 旧库升级采用「建表 + 列探测 `_ensureColumn`」补 `offline_enabled`、`etag`、`last_modified_header`；启动时收敛旧的源多文件夹归属。
- 启动同步前执行未读数校准与保留天数清理。

### 2.2 本地文件

| 文件/目录 | 内容 |
| --- | --- |
| `<dataDir>/deer_rss.db` | 订阅、文章、星标、文件夹 |
| `<dataDir>/rss_settings.json` | 全部 RSS 偏好、公共源池正式/测试参数、`updateBaseUrl`、`lastBackupAt` |
| `<dataDir>/rss_backups/rss_<ISO时间>.opml` | OPML 自动/手动备份（保留最近 3 份） |
| `<dataDir>/rss_offline_images/` | 离线图片，按 URL sha256 命名 |
| `<downloadDir>/rss/` | 导出文件、二维码海报的兜底保存目录 |

`downloaded` 默认根目录为系统下载目录下的 `xin.dart.deer`。

## 3. 抓取与解析

### 3.1 `RssFetcher`

- 常量：`maxBytes = 4 MiB`、`timeout = 15s`、`maxRedirects = 5`；仅允许 `http`/`https`。
- 请求头：自定义浏览器 UA、`Accept` 覆盖 RSS/Atom/JSON/XML、`Accept-Language: zh-CN,zh;q=0.9,en;q=0.8`。
- 条件请求：传入 `etag` 与 `ifModifiedSince`；收到 304 返回 `FeedResponse.notModified()`。
- 响应流按上限累积，超限直接失败；非 2xx 返回错误；`3xx` 已被 `followRedirects` 处理。
- 字符集：`Content-Type` 的 charset → XML 声明的 encoding → 头部采样自动探测（`charset` 包）→ UTF-8 → latin1 兜底。
- 返回 HTML 检测：`Content-Type` 为 HTML 或正文以 HTML 开头时判为失败（避免把 WAF 拦截页当空源）。
- HTTPS 信任：稳定版 `assets/cacert.pem`（Mozilla CA）构造 `SecurityContext` 完全替换系统信任库；资源缺失时回退 `SecurityContext.defaultContext`；HTTP 源不加载该资产。`newHttpClient()` 复用同一策略供离线图片下载使用。
- 注意：证书校验始终开启，不存在跳过校验的分支。

### 3.2 `RssParser`

- 判定顺序：以 `{` / `[` 开头走 JSON Feed；否则解析 XML，只接受根元素 `rss` / `RDF` / `feed`。
- 命名空间标签按 local name 匹配（`content:encoded` 等），支持常见媒体与作者字段。
- 每源最多 `maxArticlesPerFeed = 400`；文本字段做 HTML 去标签、摘要裁剪、相对 URL 解析。
- 日期解析支持 RFC 822、ISO 8601 与常见时区缩写；缺失时回退入库时间用于排序。
- `ParsedFeed` 携带源标题、站点地址、图标与识别出的 `feedType`。

### 3.3 同步流程（`RssController`）

- 常量：`pageSize = 24`、`_syncBatchSize = 4`、`_failureBackoff = 3`、`offlinePerFeedLimit = 40`。
- 单个源 `syncFeed`：
  1. 本地无文章时不带条件请求头（防止陈旧 ETag 导致永远 304）；已有文章才带上 ETag / Last-Modified。
  2. 304：更新同步时间、清失败计数，返回 0。
  3. 失败/解析失败：写入 `last_sync_error` 并累加失败计数。
  4. 成功：`insertArticles` 单事务批量写入（旧→新），随后补全源图标/站点/类型，记录新旧 ETag/Last-Modified，清失败计数，重置同步状态。
- 批量同步 `_syncSources`：候选为启用的源；`force=false` 时，失败次数达到 3 的源仅在每 3 轮（`_cycle % 3 == 0`）重试一次；每批 4 个源并发；进度通过 `syncDone/syncTotal/syncTarget` 暴露给横幅。
- `syncAll` 后台同步完成后不重载已有列表；`refreshCurrentScope` 按范围筛选目标、忽略失败降频、完成后 `reload()`，并返回 `refreshed/paused/busy/empty`。
- 定时器：`_applyTimer` 随设置重建 `Timer.periodic`；设置变更后立即调整。
- `markFeedsRead(Set<int>)` 单事务更新并只触发一次通知；`markAllRead` 仅针对未读计数 > 0 的源。

### 3.4 分页与搜索

- `RssFilter` 支持 `feedId`、`feedIds`、`starred`、`unread`、`keyword` 组合。
- 游标分页：`sort_at` + `id` 组合游标（`beforeSortAt`/`beforeId`），支持正序/倒序；`loadMore` 追加并推进游标。
- 关键词使用 `LIKE ... ESCAPE '\'` 匹配 `title` / `summary` / `content`，转义通配符。
- 收藏页独立调用 `loadStarredArticles(limit: 200)`，不复用全局 scope。

## 4. 公共源池与扫码关注

### 4.1 `PubrssClient`

- 分页目录：`GET {baseUrl}/open/v1/pubrss?page=&size=&q=&category=`；`size` 收敛到 1–60；超时 15 秒。
- 签名：`HMAC-SHA256(appSecret, "GET" + "pubrss" + appKey + timestamp + appSecret + nonce)`，输出小写十六进制；请求头 `X-App-Key`、`X-Timestamp`（秒）、`X-Nonce`（16 字节随机十六进制）、`X-Signature`；query 不参与签名；路径最后一段 `pubrss` 自动提取。
- 响应统一信封：`{code, message, data}`，`code == 0` 才解析；`data.items` 用 `RecommendedFeed.fromJson`（兼容 `feed_url` 与旧 `url`），过滤空名/空地址；`data.categories`、`total`、`totalPages`、`page`、`size`、`intro_title`、`intro_body` 可选。
- 分享详情：`GET {server}/pubrss/s/{rssid}/json`，公开只读、不带签名；接受 rssid（12 位去歧义 Base62）或 `/pubrss/s/<rssid>` 链接；若二维码带来源域名，先试该域名失败再试本地配置地址；返回实际服务来源。
- 环境：`RssSettings.activePubrss` 根据 `pubrssEnv`（`prod` / `test`）返回对应三元组；正式环境默认地址与默认凭据来自 `RssSettings` 默认值，测试环境默认为空；设置弹框支持独立编辑、切换与测试连接。
- 页面竞态：`DiscoveryFeedState` 以 `query.key` 标识查询，迟到响应校验当前查询，不一致直接丢弃。

### 4.2 推荐与兜底

- `RssController.loadRecommended()` 在 `runApp` 前加载 `assets/recommended_feeds.json`，失败保留内置 8 条兜底。
- 发现页失败时 `localFallback` 对本地精选按关键词与分类过滤；`applyFailure` 区分「保留当前列表」与「回退本地精选」。

## 5. 离线图片

- `RssOfflineImages`：初始化目录；按 URL 的 sha256（加扩展名）保存；提供 `contains/save/diskSize/reconcile`（按目标集合删除多余文件）。
- `RssOfflinePrefetcher`：同时 3 个 worker；单图 8 MiB 上限、20 秒超时；每张下载前调用 `networkAllowed`；请求带 `Referer`；返回 `RssPrefetchResult{total,saved,failed,cancelled}`，同一时间只跑一轮。
- 目标提取：数据库 `offlineArticles(perFeedLimit: 40)` 取「所有星标 + 每个 `offline_enabled=1` 源的最近 40 篇」；解析封面与正文图片 URL，按 URL 去重。
- 网络判断：`connectivity_plus` 检查 Wi-Fi / 以太网；仅当 `wifiOnlyPrefetch=true` 且不是 Wi-Fi/以太网时拦截；判断异常时放行。
- 调度：同步 / 开关变更 / 删除收藏 / 启动后延迟触发（启动 3 秒，后续 1–2 秒）。

## 6. 导入导出、备份与清理

- `RssExchange`：
  - OPML 导出：`opml version="2.0"`，文件夹嵌套 `<outline>`，有成员的文件夹输出分组，未分组订阅平铺。
  - OPML 解析：递归遍历 `outline`，带 `xmlUrl`（大小写兼容）视为源，否则视为文件夹；按 URL 去重；解析错误保留已解析部分。
  - CSV：标准表头 `title,url,site_url,feed_type,category,folder`，支持引号、换行与旧版无 folder 列。
- 导入落库 `_applyImport`：已存在 URL 复用；新源创建；同名的已有文件夹复用，否则新建；未分组新源放入「默认」文件夹；返回 `(新增订阅数, 新建文件夹数)`。
- 导出：`FilePicker.saveFile` 优先；异常/取消回退 `writeExport()` 到 `<downloadDir>/rss`；移动端 content URI 额外准备应用内副本用于分享。
- 备份：`backupNow()` 写 `rss_backups/rss_<timestamp>.opml`，按文件名倒序保留 3 份，更新 `lastBackupAt`；`_maybeAutoBackup()` 仅在 `autoBackup=true` 且距上次 ≥7 天执行。
- 清理：`init()` 中按 `keepDays` 调 `clearHistory(before:)`；`clearHistory()` 删文章并 `_resetSyncMarkers` 重置源条件请求头，避免 304 导致清空后同步不回来；`clearFeedArticles` 同样重置标记。

## 7. 界面结构

- `RssScreen`：信息流 + 标题筛选 + 搜索 + 刷新 + 更多菜单；桌面端限制 780 最大列宽；空状态按 scope 给出引导。
- `RssReaderScreen`：仅选择性订阅排版设置字段，避免后台同步触发整页重建；正文由 `RssHtmlSliver` 渲染；全屏图库、图片保存、代码复制、关于卡片；文章操作复用 `showArticleMenu/runArticleAction`。
- `FeedsScreen`：文件夹区 + 订阅源区 + 批量选择栏 + 导入导出菜单；点击范围时切回首页资讯标签并打开对应 scope。
- `StarredScreen`：独立加载星标文章与来源筛选；桌面端仅保留刷新，无关于入口。
- `RecommendedFeedsScreen`：发现页；`_RecommendCard` 展示描述/logo 占位，订阅按钮直订，卡片点开详情；搜索防抖 350ms，分页加载更多。
- `PubrssShareScreen`：扫码关注详情；展示来源服务器标记与订阅/查看文章。
- 海报：`_renderQrCard` 用 `dart:ui` 绘制 720×960（按质量 1.0/1.5/2.0 缩放）纯白底海报，含订阅源头像/首字、二维码（H 级）、中心圆形标识、提示与 rssid；手机写相册，桌面保存或回退导出目录。

## 8. 测试覆盖

相关测试文件（`test/`）：

- 解析与导入导出：`rss_test.dart`（解析格式、字符集解码、OPML/CSV、HTML 分块、代码块/表格/视频、文章排序）、`rss_folders_test.dart`（文件夹唯一性、默认文件夹、批量移动）。
- 抓取与同步：`rss_sync_304_test.dart`（条件请求、清空重置、失败刷新提示）、`rss_refresh_scope_test.dart`（范围刷新、暂停态、后台不重载）、`rss_fetcher_trust_test.dart`（CA 资产回退）、`rss_probe_test.dart`、`feed_probe_panel_test.dart`。
- 页面与交互：`rss_more_menu_test.dart`、`rss_reader_layout_test.dart`、`rss_screen_sync_error_test.dart`、`starred_screen_test.dart`、`recommended_feeds_test.dart`、`discovery_feed_state_test.dart`、`pubrss_list_test.dart`。
- 公共源池：`pubrss_list_test.dart`、`discovery_feed_state_test.dart`、`recommended_feeds_test.dart`。
- 说明：文章列表多选批量操作尚未实现，因此没有对应测试；HTTP 服务器级抓取未做集成测试（主要靠注入数据与单测）。

## 9. 扩展建议（均未实现）

- 文章列表多选：数据层可复用 `setRead/setStarred/deleteArticle` 的批量版本（需新增批量 SQL 与单次通知），页面增加选择态。
- 跨端同步：此前 `SYNC.md` 草案已删除；如重启需要重新设计并实现客户端与服务端契约。
- 文献/全文归档：可在 `rss_offline.dart` 旁增加正文归档存储与设置开关。
- 过滤规则：在 `syncFeed` 入库前按规则跳过或标记，避免污染现有文章表。
- 建议为 `ShareServer`-无关的 RSS HTTP 抓取增加基于本地 `HttpServer` 的集成测试，覆盖 304/重定向/超限/HTML 拦截。
