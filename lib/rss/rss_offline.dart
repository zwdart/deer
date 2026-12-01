import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:html/parser.dart' as html_parser;
import 'package:path/path.dart' as p;

import '../core/helpers.dart';
import 'rss_fetcher.dart';

/// 离线图片仓库：星标文章、开启离线订阅源的正文图片固定存在应用支持目录。
/// 文件名取 URL 的 sha256，和正文里的 URL 一一对应，不需要额外的索引表；
/// 清理时按数据库当前需要的 URL 集合对账（[reconcile]）。
class RssOfflineImages {
  RssOfflineImages._();

  static final RssOfflineImages instance = RssOfflineImages._();

  String? _dir;
  final Set<String> _present = <String>{};

  bool get ready => _dir != null;

  Future<void> init(String dir) async {
    _dir = dir;
    final directory = Directory(dir);
    await directory.create(recursive: true);
    _present.clear();
    try {
      await for (final entity in directory.list(followLinks: false)) {
        if (entity is File && entity.path.endsWith('.img')) {
          _present.add(p.basenameWithoutExtension(entity.path));
        }
      }
    } catch (_) {}
  }

  /// 命中离线文件时返回，供 Image.file 直接解码；未命中走网络缓存。
  File? fileFor(String url) {
    final dir = _dir;
    if (dir == null || url.isEmpty) return null;
    final hash = sha256Hex(url);
    if (!_present.contains(hash)) return null;
    return File(p.join(dir, '$hash.img'));
  }

  bool contains(String url) {
    final dir = _dir;
    if (dir == null || url.isEmpty) return false;
    return _present.contains(sha256Hex(url));
  }

  Future<void> save(String url, List<int> bytes) async {
    final file = fileFor(url) ?? _fileForWrite(url);
    if (file == null) return;
    await writeAtomic(file.path, bytes);
    _present.add(p.basenameWithoutExtension(file.path));
  }

  File? _fileForWrite(String url) {
    final dir = _dir;
    if (dir == null || url.isEmpty) return null;
    return File(p.join(dir, '${sha256Hex(url)}.img'));
  }

  /// 只保留 [keepUrls] 还需要的文件，返回是否有删除动作。
  Future<bool> reconcile(Set<String> keepUrls) async {
    final dir = _dir;
    if (dir == null) return false;
    final keep = keepUrls.map(sha256Hex).toSet();
    final removed = _present.difference(keep);
    var changed = false;
    for (final hash in removed) {
      try {
        await File(p.join(dir, '$hash.img')).delete();
        changed = true;
      } catch (_) {}
    }
    // 目录里可能有上次对账失败留下的文件，重新扫一遍保证内存集合与磁盘一致。
    try {
      final actual = <String>{};
      await for (final entity in Directory(dir).list(followLinks: false)) {
        if (entity is File && entity.path.endsWith('.img')) {
          actual.add(p.basenameWithoutExtension(entity.path));
        }
      }
      _present
        ..clear()
        ..addAll(actual.intersection(keep));
    } catch (_) {
      _present.removeAll(removed);
    }
    return changed;
  }

  Future<int> diskSize() async {
    final dir = _dir;
    if (dir == null) return 0;
    var total = 0;
    try {
      await for (final entity in Directory(dir).list(followLinks: false)) {
        if (entity is File) {
          try {
            total += await entity.length();
          } catch (_) {}
        }
      }
    } catch (_) {}
    return total;
  }

  Future<void> clear() async {
    final dir = _dir;
    if (dir == null) return;
    try {
      await for (final entity in Directory(dir).list(followLinks: false)) {
        if (entity is File) {
          try {
            await entity.delete();
          } catch (_) {}
        }
      }
    } catch (_) {}
    _present.clear();
  }
}

/// 从正文 HTML 里抽出所有真实可下载的图片地址（http/https，绝对化，去重）。
/// 覆盖懒加载常见的 data-src / data-original。
List<String> rssImageUrls(String html, {String? baseUrl}) {
  if (html.trim().isEmpty) return const [];
  final urls = <String>[];
  final seen = <String>{};

  void add(String? raw) {
    final resolved = resolveRssImageUrl(raw ?? '', baseUrl);
    if (resolved == null) return;
    if (seen.add(resolved)) urls.add(resolved);
  }

  try {
    final fragment = html_parser.parseFragment(html);
    for (final img in fragment.querySelectorAll('img')) {
      add(img.attributes['src']);
      add(img.attributes['data-src']);
      add(img.attributes['data-original']);
    }
  } catch (_) {
    final re = RegExp(r'''<img[^>]+src=["']([^"']+)["']''', caseSensitive: false);
    for (final match in re.allMatches(html)) {
      add(match.group(1));
    }
  }
  return urls;
}

String? resolveRssImageUrl(String src, String? baseUrl) {
  final raw = src.trim();
  if (raw.isEmpty || raw.startsWith('data:')) return null;
  final uri = Uri.tryParse(raw);
  if (uri == null) return null;
  Uri? resolved;
  if (uri.hasScheme) {
    resolved = uri;
  } else {
    final base = baseUrl == null ? null : Uri.tryParse(baseUrl);
    if (base == null || !base.hasScheme) return null;
    try {
      resolved = base.resolveUri(uri);
    } catch (_) {
      return null;
    }
  }
  if (!(resolved.isScheme('http') || resolved.isScheme('https'))) return null;
  return resolved.toString();
}

class OfflineImageTask {
  final String url;
  final String referer;

  const OfflineImageTask(this.url, {this.referer = ''});
}

class RssPrefetchResult {
  final int total;
  final int saved;
  final int failed;
  final bool cancelled;

  const RssPrefetchResult({
    this.total = 0,
    this.saved = 0,
    this.failed = 0,
    this.cancelled = false,
  });
}

/// 串行度受限的图片预取队列：同时最多 3 张，单张 8MB 上限、20 秒超时。
/// [networkAllowed] 每张下载前询问一次，切到移动数据后可以立刻停下。
class RssOfflinePrefetcher {
  RssOfflinePrefetcher._();

  static final RssOfflinePrefetcher instance = RssOfflinePrefetcher._();

  static const int maxConcurrency = 3;
  static const int maxImageBytes = 8 * 1024 * 1024;
  static const Duration timeout = Duration(seconds: 20);

  bool _running = false;

  bool get running => _running;

  Future<RssPrefetchResult> prefetch(
    List<OfflineImageTask> tasks, {
    required Future<bool> Function() networkAllowed,
    void Function(int done, int total)? onProgress,
  }) async {
    if (_running) {
      return const RssPrefetchResult(cancelled: true);
    }
    final store = RssOfflineImages.instance;
    final jobs = <OfflineImageTask>[];
    final seen = <String>{};
    for (final task in tasks) {
      if (task.url.isEmpty) continue;
      if (!seen.add(task.url)) continue;
      if (store.contains(task.url)) continue;
      jobs.add(task);
    }
    if (jobs.isEmpty) return const RssPrefetchResult();

    _running = true;
    var next = 0;
    var done = 0;
    var saved = 0;
    var failed = 0;
    var cancelled = false;
    onProgress?.call(0, jobs.length);

    Future<void> worker() async {
      while (true) {
        if (next >= jobs.length) return;
        if (!cancelled && !await networkAllowed()) {
          cancelled = true;
        }
        if (cancelled) return;
        final task = jobs[next++];
        if (await _download(task)) {
          saved++;
        } else {
          failed++;
        }
        done++;
        onProgress?.call(done, jobs.length);
      }
    }

    try {
      final workers = jobs.length < maxConcurrency ? jobs.length : maxConcurrency;
      await Future.wait(List.generate(workers, (_) => worker()));
    } finally {
      _running = false;
    }
    return RssPrefetchResult(
      total: jobs.length,
      saved: saved,
      failed: failed,
      cancelled: cancelled,
    );
  }

  Future<bool> _download(OfflineImageTask task) async {
    final uri = Uri.tryParse(task.url);
    if (uri == null || !(uri.isScheme('http') || uri.isScheme('https'))) {
      return false;
    }
    HttpClient? client;
    try {
      client = await RssFetcher.newHttpClient();
      final request = await client.getUrl(uri).timeout(timeout);
      request.headers.set(HttpHeaders.acceptHeader, 'image/*,*/*;q=0.8');
      if (task.referer.isNotEmpty) {
        request.headers.set(HttpHeaders.refererHeader, task.referer);
      }
      final response = await request.close().timeout(timeout);
      if (response.statusCode < 200 || response.statusCode >= 300) {
        try {
          await response.drain<void>();
        } catch (_) {}
        return false;
      }
      final bytes = BytesBuilder(copy: false);
      await for (final chunk in response.timeout(timeout)) {
        bytes.add(chunk);
        if (bytes.length > maxImageBytes) return false;
      }
      final data = bytes.takeBytes();
      if (data.isEmpty) return false;
      await RssOfflineImages.instance.save(task.url, data);
      return true;
    } catch (_) {
      return false;
    } finally {
      client?.close(force: true);
    }
  }
}

/// 只在「仅 Wi-Fi 预取」打开时拦截移动数据；判断不了网络类型时放行，
/// 下载失败本身是静默的，不必因为系统接口异常挡掉功能。
Future<bool> prefetchNetworkAllowed({required bool wifiOnly}) async {
  if (!wifiOnly) return true;
  try {
    final results = await Connectivity().checkConnectivity();
    if (results.contains(ConnectivityResult.wifi) ||
        results.contains(ConnectivityResult.ethernet)) {
      return true;
    }
    return !results.contains(ConnectivityResult.mobile);
  } catch (_) {
    return true;
  }
}
