# 二维码 · 技术说明

> 依据当前代码整理；文件路径以仓库根目录为准。

## 1. 代码结构

| 文件 | 职责 |
| --- | --- |
| `lib/core/qr_style.dart` | `QrStyle` 样式模型与 `QrStyleStore`（读写 `qr_style.json`） |
| `lib/services/qr_render_service.dart` | 二维码构建校验、样式映射、几何计算、卡片 PNG 渲染 `renderQrCardPng` |
| `lib/services/qr_decode_service.dart` | 纯 Dart 图片二维码识别：后台 isolate、超时、缩放、裁剪兜底、字符集兜底 |
| `lib/ui/qr_image_pick.dart` | 选择本地图片并显示不可关闭的解码进度弹框 |
| `lib/ui/screens/qr_tools_screen.dart` | 二维码工具页：生成 / 识别两个页签、样式面板入口、保存图片 |
| `lib/ui/screens/qr_scanner_screen.dart` | 通用摄像头扫码页（复用组件） |
| `lib/ui/dialogs/qr_style_sheet.dart` | 样式选择底部面板（预设/颜色/形状/图标大小/实时预览） |
| `lib/ui/dialogs/qr_color_picker.dart` | 自定义取色弹框 |

## 2. 样式模型与持久化

`QrStyle` 字段与默认值：

| 字段 | 默认 | 说明 |
| --- | --- | --- |
| `foreground` | `0xFF111111` | 前景色（ARGB int） |
| `background` | `0xFFFFFFFF` | 背景色 |
| `dotShape` | `'square'` | `'square'` / `'circle'` |
| `eyeShape` | `'square'` | `'square'` / `'circle'` |
| `iconScale` | `0.16` | 读入时钳制在 `0.12–0.22` |

- 持久化：`QrStyleStore(path)` 读写 `<dataDir>/qr_style.json`，写入用 `writeAtomic`；文件缺失或解析失败返回默认样式。
- 预设：经典（全部默认）、圆润（`circle/circle/0.16`）、品牌（前景 `0xFF3F5BD9`、`dotShape: circle`、方角、`0.16`）。
- 可选颜色：前景 8 色，背景 3 色（白、暖白 `0xFFFAF7F1`、冷白 `0xFFF1F5FA`）；图标大小 `0.14 / 0.16 / 0.19`。

## 3. 生成与渲染

### 3.1 构建校验

`tryBuildQrCode(data, {required highEcc})`：

- 空串返回 `null`；
- 使用 `QrCode.fromData`（纠错级别 `highEcc ? H : M`）后实例化 `QrImage` 真正触发长度校验，超长等异常时返回 `null`，避免渲染阶段抛错；
- 页面预览与保存前都先走这个校验，超长显示「内容过长」而非出码。

### 3.2 样式映射与几何

- `qrEyeStyleFor` / `qrDataModuleStyleFor`：把 `QrStyle` 映射为 `QrEyeStyle` / `QrDataModuleStyle`（圆/方、前景色）。
- `qrIconGeometry(codeSide, scale)`：
  - `logo = codeSide * scale`；
  - `padding = codeSide * 0.018`（白边）；
  - `block = logo + 2 * padding`；
  - `radius = logo * 0.24`。
- 中心图标存在时纠错级别使用 `H`，否则 `M`。

### 3.3 卡片 PNG（`renderQrCardPng`）

- 画布固定 720×920：底色 `0xFFF1F3F8`；白色卡片（内缩 24、圆角 34、带偏移模糊阴影和 `0xFFE7E9F0` 描边）。
- 二维码块：`Rect.fromLTWH(60, 76, 600, 600)`，圆角 24，用样式背景色铺底作为静区。
- 码面：`codeSide = 512`，居中绘制在二维码块内；`QrPainter(version: auto, errorCorrectionLevel: M/H, gapless: true, eyeStyle, dataModuleStyle)`。
- 中心图标：以二维码块中心为圆心，绘制圆角底（样式背景色）后把图标按 `contain` 绘入白边区内的目标矩形，高质量过滤。
- 页脚：`y = 722` 分割线；品牌字标 `deer`、可选品牌图标（应用图标）与说明文案（`qr.card_caption`）。
- 返回 PNG 字节。

### 3.4 工具页生成页签

- 状态：`_mode`（generate / recognize）、`_style`（启动时从 `QrStyleStore` 读取）、`_useCenterIcon`（默认 `false`）、`_customIcon`、`_deerIcon`（`rootBundle` 加载 `assets/icon.png` 并 `decodeImageFromList`）。
- 样式修改：点击样式摘要行展开 `showQrStyleSheet` 并传当前内容与中心图标做实时预览；完成后写回 `QrStyleStore`。
- 自定义图标：`FilePicker` 选图 → `instantiateImageCodec(bytes, targetWidth: 256)` → 替换图标并自动打开中心图标开关。
- 保存：校验空/超长 → `renderQrCardPng` → 移动端 `Gal.putImageBytes(bytes, name: 'deer-qr-<毫秒时间戳>')`（不加扩展名，由 gal 补全）→ 桌面端 `FilePicker.saveFile`（失败/取消回退 `RssController.writeBinaryFile` 写到导出目录）→ `showFileReadyDialog`。

### 3.5 工具页识别页签

- 移动端显示「摄像头扫码」（`QrScannerScreen`），全平台显示「从图片识别」（`pickQrImageFromDevice`）；下方始终显示桌面提示文案。
- 结果区：`SelectableText`、复制、`SharePlus` 分享；`http`/`https` 时显示打开链接（`openUrl`）；宽度 ≥ 420 时三按钮一行，否则「打开链接」单独一行。

## 4. 解码实现（`QrDecodeService`）

- 常量：`timeout = 10s`、`maxSide = 1800`、`maxFileBytes = 40 MB`。
- `decodeFile(path)`：超过 40 MB 直接 `null`；读字节后调用 `decodeBytesAsync`；任何异常返回 `null`。
- `decodeBytesAsync(bytes)`：`Isolate.spawn` 后台执行 `decodeSync`，通过 `ReceivePort.first.timeout(10s)` 等待结果；结束（无论成功/超时/异常）都 `isolate.kill` 并关闭端口；返回非空字符串或 `null`。
- `decodeSync(bytes)`：
  1. `img.decodeImage` 解码，失败返回 `null`；
  2. 最长边超过 1800 时等比缩小（`Interpolation.average`）；
  3. 整图尝试 `_decodeImage`，失败则裁中心 70% 区域再试一次（裁剪区域任一边 < 40 像素则放弃）；
- `_decodeImage(image)`：转 RGBA（复制以避开 `getBytes()` 视图偏移导致的 4 字节对齐问题）→ `RGBLuminanceSource` → 依次用 `HybridBinarizer`、`GlobalHistogramBinarizer` 构造 `BinaryBitmap`，`QRCodeReader().decode` 取首个成功结果。
- `_textOf(result)`：优先使用 `ResultMetadataType.byteSegments` 的原始字节按 UTF-8 解码；UTF-8 解码失败或结果含替换字符 `U+FFFD` 时尝试 GBK（`allowMalformed`）且要求不含替换字符；都失败回退 `result.text`。截图/拍屏/中文内容均走这一路径。

## 5. 通用扫码页与图片选择

- `QrScannerScreen(hint)`：`MobileScannerController(detectionSpeed: noDuplicates, facing: back, formats: [qrCode])`；识别到非空内容即 `Navigator.pop(value)` 并加 `_handled` 防重复弹出；移动端 AppBar 显示切换摄像头与闪光灯（图标随状态变化）；桌面端隐藏。
- 错误态：相机不可用时显示错误提示（引导用图片识别）。
- `pickQrImageFromDevice(context)`：`FilePicker.pickFiles(type: image)`；读取失败提示；取消返回 `null`；选中后显示 `_DecodeDialog`（`barrierDismissible: false`、`PopScope(canPop: false)`），等待 `decodeFile` 结果后 `pop(value ?? '')`：识别失败为空字符串，调用方据此提示「未找到二维码」。
- 各业务扫码入口复用 `QrScannerScreen` 并自行处理返回值（详见 `nearby/protocol.md`、`file-share/feature.md`、`rss/feature.md`）。

## 6. 权限与平台

- Android：`CAMERA`（摄像头扫码）、相册图片读取（`READ_MEDIA_IMAGES` / 旧版存储权限）；保存到相册使用 gal。
- iOS：`NSCameraUsageDescription`、`NSPhotoLibraryUsageDescription`、`NSPhotoLibraryAddUsageDescription`。
- 桌面端：无相机权限概念，扫码页只保留图片识别。

## 7. 测试覆盖

| 测试文件 | 覆盖内容 |
| --- | --- |
| `test/qr_tools_test.dart` | 输入即出码、切换中心图标、样式弹框自定义并在关闭后显示摘要、超长提示、桌面识别页仅提供图片识别、关于弹框 |
| `test/qr_render_test.dart` | 默认卡片样式可被识别回读、中文内容可识别、圆点 + 品牌色 + 中心图标可识别回读 |

**未覆盖（如实标注）**：`QrDecodeService` 的 isolate 超时/异常回收、中心裁剪兜底、GBK 兜底、40 MB 文件跳过逻辑，以及 `pickQrImageFromDevice` 的取消/失败路径目前没有独立单元测试（仅通过渲染→识别往返间接覆盖基本识别能力）。

## 8. 建议扩展（未实现）

- 为解码兜底路径补充单元测试（可构造模糊/小图/GBK 内容样本）。
- 生成前校验前景与背景对比度。
- 识别历史与批量识别。
- 统一各业务二维码的样式接入。
