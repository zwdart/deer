import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:package_info_plus/package_info_plus.dart';
import '../services/folder_opener.dart';
import '../services/url_opener.dart';
import '../services/update/rurss_update_source.dart';
import '../services/update/update_models.dart';
import '../services/update/update_platform.dart';
import '../services/update/update_service.dart';

enum UpdateStatus {
  idle,
  checking,
  upToDate,
  available,
  noAsset,
  downloading,
  downloaded,
  error,
}

class UpdateViewModel extends ChangeNotifier {
  final UpdateService service;
  final UpdatePlatform platform;
  final String? _architecture;
  final String Function()? readUpdateBaseUrl;

  /// 桌面端打开安装包后调用，用于先退出当前版本再让安装器覆盖文件。
  /// 移动端为 null：系统安装器会自行处理旧进程。
  final Future<void> Function()? quitForInstall;

  UpdateStatus status = UpdateStatus.idle;
  UpdateCheckResult? result;
  String? error;
  String localVersion = '';
  int received = 0;
  int total = 0;
  File? downloadedFile;
  bool _disposed = false;

  UpdateViewModel({
    UpdateService? service,
    UpdatePlatform? platform,
    String? architecture,
    this.readUpdateBaseUrl,
    this.quitForInstall,
  }) : service = service ?? UpdateService(),
       platform = platform ?? UpdatePlatform.current,
       // ignore: prefer_initializing_formals
       _architecture = architecture;

  /// 当前生效的更新源：填写了 rurss 地址则用该服务端，否则 GitHub 官方。
  /// 每次检查时现读设置，保存后立即生效，无需重启。
  UpdateService _sourceForCheck() {
    final baseUrl = readUpdateBaseUrl?.call().trim() ?? '';
    if (baseUrl.isEmpty) return service;
    return UpdateService(
      feedUrl: baseUrl,
      jsonLoader: () => RurssUpdateSource.fetchJson(baseUrl, platform),
    );
  }

  String get architecture => _architecture ?? platform.architecture;

  /// 当前更新源的可读名称，供界面展示切换是否生效。
  String get sourceLabel {
    final base = readUpdateBaseUrl?.call().trim() ?? '';
    if (base.isEmpty) return 'GitHub';
    final uri = Uri.tryParse(base);
    final host = uri?.host ?? '';
    return host.isEmpty ? base : host;
  }

  bool get busy =>
      status == UpdateStatus.checking || status == UpdateStatus.downloading;

  double get progress {
    if (total <= 0) return 0;
    return (received / total).clamp(0.0, 1.0);
  }

  String? get link => result?.downloadUrl;

  Future<void> check({String? localVersion, String? localBuild}) async {
    if (busy) return;
    status = UpdateStatus.checking;
    error = null;
    result = null;
    received = 0;
    total = 0;
    _notify();

    var version = localVersion?.trim() ?? '';
    var build = localBuild?.trim() ?? '';
    try {
      if (version.isEmpty) {
        final info = await PackageInfo.fromPlatform();
        version = info.version;
        if (build.isEmpty) build = info.buildNumber;
      }
      this.localVersion = version;
      var source = _sourceForCheck();
      UpdateCheckResult checked;
      try {
        checked = await source.check(
          localVersion: version,
          localBuild: build,
          platform: platform,
          architecture: architecture,
        );
      } on UpdateNoReleaseException {
        // rurss 尚未发布当前平台版本时回退到 GitHub 官方更新源。
        source = service;
        checked = await service.check(
          localVersion: version,
          localBuild: build,
          platform: platform,
          architecture: architecture,
        );
      }
      result = checked;
      if (!checked.hasUpdate) {
        downloadedFile = null;
        status = UpdateStatus.upToDate;
      } else if (!checked.hasAsset) {
        downloadedFile = null;
        status = UpdateStatus.noAsset;
      } else {
        // 同一版本的安装包若已完整下载，直接复用，不重复下载。
        downloadedFile = await source.findCached(
          checked.asset!,
          version: checked.release.version,
        );
        if (downloadedFile != null) {
          received = checked.asset!.size;
          total = checked.asset!.size;
          status = UpdateStatus.downloaded;
        } else {
          status = UpdateStatus.available;
        }
      }
    } catch (e) {
      downloadedFile = null;
      status = UpdateStatus.error;
      error = e is UpdateException ? e.message : e.toString();
    }
    _notify();
  }

  Future<void> download() async {
    final asset = result?.asset;
    if (asset == null || status == UpdateStatus.downloading) return;
    status = UpdateStatus.downloading;
    error = null;
    received = 0;
    total = asset.size;
    _notify();
    try {
      final directory = await UpdateService.defaultDownloadDirectory();
      downloadedFile = await _sourceForCheck().download(
        asset,
        version: result?.release.version ?? '',
        directory: directory,
        onProgress: (r, t) {
          received = r;
          total = t;
          _notify();
        },
      );
      status = UpdateStatus.downloaded;
    } catch (e) {
      status = UpdateStatus.error;
      error = e is UpdateException ? e.message : e.toString();
    }
    _notify();
  }

  Future<String?> openDownloaded() async {
    final file = downloadedFile;
    if (file == null) return '安装包尚未下载';
    try {
      await service.openDownloaded(file);
      // 安装包已交给系统，桌面端此时退出当前进程：
      // 关闭到托盘时窗口只是隐藏，旧进程仍占用 deer.exe，安装器会卡住。
      final quit = quitForInstall;
      if (quit != null) {
        unawaited(quit().catchError((_) {}));
      }
      return null;
    } catch (e) {
      return e is UpdateException ? e.message : e.toString();
    }
  }

  /// 分享已下载的安装包。返回 null 表示已唤起系统分享面板；
  /// 返回 'update.share_unsupported' 表示平台不支持，调用方降级为定位文件。
  Future<String?> shareDownloaded() async {
    final file = downloadedFile;
    if (file == null) return 'update.package_missing';
    try {
      final ok = await service.shareDownloaded(file);
      return ok ? null : 'update.share_unsupported';
    } catch (e) {
      return e is UpdateException ? e.message : e.toString();
    }
  }

  /// 桌面端在文件管理器中定位到已下载的安装包。
  Future<String?> revealDownloaded() async {
    final file = downloadedFile;
    if (file == null) return 'update.package_missing';
    try {
      final opened = await FolderOpener.open(file.path);
      return opened ? null : 'ui.could_not_open_download_folder';
    } catch (_) {
      return 'ui.could_not_open_download_folder';
    }
  }

  Future<bool> copyLink() async {
    final value = link;
    if (value == null || value.isEmpty) return false;
    await Clipboard.setData(ClipboardData(text: value));
    return true;
  }

  Future<String?> openInBrowser() async {
    final value = link;
    if (value == null || value.isEmpty) return '没有可用的下载链接';
    try {
      final ok = await openUrl(value);
      return ok ? null : '无法打开浏览器';
    } catch (_) {
      return '无法打开浏览器';
    }
  }

  void reset() {
    if (busy) return;
    status = UpdateStatus.idle;
    result = null;
    error = null;
    downloadedFile = null;
    received = 0;
    total = 0;
    _notify();
  }

  void _notify() {
    if (_disposed) return;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
