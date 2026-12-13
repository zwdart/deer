import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;

import '../core/rss_models.dart';

/// 公共 RSS 源接口客户端。
///
/// 对接 `GET /open/v1/pubrss`，HMAC-SHA256 签名，返回管理员维护的公共 RSS 源。
/// 支持 `q` 关键词，对名称、RSS 地址与站点域名模糊匹配。
/// 服务地址与凭据都由用户在设置里填写，代码里不保留环境相关的硬编码域名。
class PubrssClient {
  static const String _path = '/open/v1/pubrss';

  /// 服务端按「路径最后一段」校验签名（query 不参与）。
  /// 从 [_path] 自动提取，改路径时签名不会漏改。
  static String get _signatureSegment =>
      _path.split('/').where((e) => e.isNotEmpty).last;

  /// 接口凭据由用户在设置里填写，代码里不保留默认值；未配置时请求直接报错。
  final String appKey;
  final String appSecret;

  /// 公共源池服务地址，如 `https://www.dart.xin`；结尾斜杠自动忽略。
  final String baseUrl;

  /// 仅用于测试注入假 http.Client；正常调用无需传。
  final http.Client? httpClient;

  const PubrssClient({
    required this.appKey,
    required this.appSecret,
    required this.baseUrl,
    this.httpClient,
  });

  /// 去掉首尾空白与结尾斜杠后的服务地址。
  String get origin => baseUrl.trim().replaceAll(RegExp(r'/+$'), '');

  /// 扫码后按 rssid 读取公共源详情（公开只读，无需 AppKey/签名）。
  ///
  /// 接受 rssid 本身或完整分享 URL，只识别 `/pubrss/s/<rssid>` 形式。
  /// 二维码里带了域名时先用它的服务端（兼容别人自建的部署），失败再回退到
  /// 本地设置的服务地址（域名调整后旧码仍可用）。
  ///
  /// 一并返回实际读到数据的那台服务器，界面据此标注来源，避免用户分不清
  /// 内容是来自自己配置的服务还是别人自建的部署。
  Future<({RecommendedFeed feed, String server})> fetchSharedSource(
    String input,
  ) async {
    final share = parseShareCode(input);
    if (share == null) {
      throw const PubrssException('无效的订阅源分享码');
    }
    final servers = <String>{
      if (share.origin != null) share.origin!,
      origin,
    }.where((e) => e.isNotEmpty).toList();

    Object? lastError;
    for (final server in servers) {
      try {
        return (feed: await _fetchShared(server, share.rssid), server: server);
      } catch (e) {
        lastError = e;
      }
    }
    if (lastError is PubrssException) throw lastError;
    throw PubrssException('${lastError ?? '加载失败'}');
  }

  Future<RecommendedFeed> _fetchShared(String server, String rssid) async {
    final client = http.Client();
    try {
      final uri = Uri.parse('$server/pubrss/s/$rssid/json');
      final response = await client
          .get(uri)
          .timeout(const Duration(seconds: 15));
      if (response.statusCode == 404) {
        throw const PubrssException('该订阅源已下架');
      }
      if (response.statusCode != 200) {
        throw PubrssException('HTTP ${response.statusCode}');
      }
      final body = jsonDecode(utf8.decode(response.bodyBytes)) as Map;
      if (body['code'] != 0) {
        throw PubrssException('API code=${body['code']}');
      }
      final data = body['data'] as Map<String, dynamic>? ?? const {};
      return RecommendedFeed.fromJson(data);
    } finally {
      client.close();
    }
  }

  /// 解析分享内容：返回 rssid 与二维码里附带的来源域名（纯 rssid 时 origin 为空）。
  ///
  /// 不强制校验域名：二维码由服务端按生成时的域名生成，扫码方优先用它自己的
  /// 服务端，取不到再回退本地设置，既兼容自建部署，也不怕域名调整。
  static ({String rssid, String? origin})? parseShareCode(String raw) {
    final value = raw.trim();
    if (value.isEmpty) return null;
    // 直接就是 rssid（12 位去歧义 base62）。
    if (_rssidPattern.hasMatch(value)) return (rssid: value, origin: null);
    final uri = Uri.tryParse(value);
    if (uri == null) return null;
    if (uri.scheme != 'http' && uri.scheme != 'https') return null;
    final match = _sharePathPattern.firstMatch(uri.path);
    if (match == null || uri.host.isEmpty) return null;
    // 只保留 scheme + host[:port]，忽略可能存在的 userinfo / 查询串。
    final host = uri.hasPort ? '${uri.host}:${uri.port}' : uri.host;
    return (rssid: match.group(1)!, origin: '${uri.scheme}://$host');
  }

  /// 只取 rssid，用于判断扫码内容是否是订阅源分享码。
  static String? parseShareRssid(String raw) => parseShareCode(raw)?.rssid;

  static final RegExp _rssidPattern = RegExp(r'^[A-HJ-NP-Za-km-z2-9]{12}$');
  static final RegExp _sharePathPattern = RegExp(
    r'^/pubrss/s/([A-HJ-NP-Za-km-z2-9]{12})/?$',
  );

  /// 拉取公共 RSS 源分页目录。
  ///
  /// [search] 非空时按名称 / 域名模糊匹配，透传给服务端 `q` 参数；为空时返回全部。
  /// [category] 非空时按分类精确筛选，只影响 items，不影响返回的 categories。
  /// [page] 从 1 开始，[size] 服务端收敛到 1–60。
  /// 内部自建临时 http.Client，用完即关，无需外部管理生命周期。
  /// 返回 [PubrssResult]：items 一定有（可能为空列表），并带上分页与分类分面信息。
  Future<PubrssResult> fetchSources({
    String? search,
    String? category,
    int page = 1,
    int size = 24,
  }) async {
    final client = httpClient ?? http.Client();
    try {
      return await _fetchWith(
        client,
        search: search,
        category: category,
        page: page,
        size: size,
      );
    } finally {
      // 注入的 client 由测试自行管理生命周期。
      if (httpClient == null) client.close();
    }
  }

  Future<PubrssResult> _fetchWith(
    http.Client client, {
    String? search,
    String? category,
    required int page,
    required int size,
  }) async {
    final key = appKey.trim();
    final secret = appSecret.trim();
    final base = origin;
    if (base.isEmpty ||
        (Uri.tryParse(base)?.scheme != 'http' &&
            Uri.tryParse(base)?.scheme != 'https')) {
      throw const PubrssException('公共源服务地址无效');
    }
    if (key.isEmpty || secret.isEmpty) {
      throw PubrssException('pubrss AppKey/AppSecret 未配置');
    }
    // q / category 都参与结果过滤，但都不参与签名（query 本就不签名）。
    final keyword = search?.trim() ?? '';
    final cat = category?.trim() ?? '';
    final query = <String, String>{
      'page': page.clamp(1, 1 << 30).toString(),
      'size': size.clamp(1, 60).toString(),
      if (keyword.isNotEmpty) 'q': keyword,
      if (cat.isNotEmpty) 'category': cat,
    };
    final uri = Uri.parse('$base$_path').replace(queryParameters: query);
    final timestamp = (DateTime.now().millisecondsSinceEpoch ~/ 1000)
        .toString();
    final nonce = _randomNonce();

    // payload = HTTP_METHOD + lastPathSegment + APP_KEY + TIMESTAMP + APP_SECRET + NONCE
    // query 不参与签名；末段从 _path 取，避免路径改了签名漏改。
    const method = 'GET';
    final payload = '$method$_signatureSegment$key$timestamp$secret$nonce';
    final signature = _hmacSha256Hex(secret, payload);

    final headers = {
      'X-App-Key': key,
      'X-Timestamp': timestamp,
      'X-Nonce': nonce,
      'X-Signature': signature,
      'Accept': 'application/json',
    };

    final response = await client
        .get(uri, headers: headers)
        .timeout(const Duration(seconds: 15));

    if (response.statusCode != 200) {
      throw PubrssException('HTTP ${response.statusCode}: ${response.body}');
    }

    final body = jsonDecode(utf8.decode(response.bodyBytes)) as Map;
    final code = body['code'];
    if (code != 0) {
      throw PubrssException('API code=$code message=${body['message'] ?? ''}');
    }

    final data = body['data'] as Map<String, dynamic>? ?? const {};
    final items = data['items'] as List<dynamic>? ?? const [];
    final feeds = items
        .whereType<Map<String, dynamic>>()
        .map(RecommendedFeed.fromJson)
        // 接口偶尔返回空 title 或空 url，过滤掉避免后续 addFeed 炸掉
        .where((f) => f.name.isNotEmpty && f.url.isNotEmpty)
        .toList();

    // 介绍字段是可选扩展：后端暂未返回时为 null，客户端 fallback 到本地 i18n。
    // 后端以后只需在 data 里补 intro_title / intro_body 两个字段即可自动生效。
    String? pick(String key) {
      final v = data[key];
      if (v is String) {
        final s = v.trim();
        if (s.isNotEmpty) return s;
      }
      return null;
    }

    final total = data['total'];
    final totalPages = data['totalPages'];
    final rawCategories = data['categories'];
    final categories = <PubrssFacet>[];
    if (rawCategories is List) {
      for (final c in rawCategories) {
        if (c is Map<String, dynamic>) {
          final facet = PubrssFacet.fromJson(c);
          if (facet.name.isNotEmpty) categories.add(facet);
        }
      }
    }
    return PubrssResult(
      items: feeds,
      total: total is num ? total.toInt() : null,
      page: data['page'] is num ? (data['page'] as num).toInt() : null,
      size: data['size'] is num ? (data['size'] as num).toInt() : null,
      totalPages: totalPages is num ? totalPages.toInt() : null,
      categories: categories,
      introTitle: pick('intro_title'),
      introBody: pick('intro_body'),
    );
  }

  // ---- helpers ----

  static String _hmacSha256Hex(String key, String message) {
    final hmac = Hmac(sha256, utf8.encode(key));
    final digest = hmac.convert(utf8.encode(message));
    return digest.toString(); // crypto.HexCodec 输出已是小写十六进制
  }

  static final _rng = Random.secure();
  static String _randomNonce() {
    final bytes = Uint8List(16);
    for (int i = 0; i < 16; i++) {
      bytes[i] = _rng.nextInt(256);
    }
    return bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  }
}

/// 接口返回的完整结果：RSS 源列表 + 分页信息 + 分类分面 + 可选介绍文案。
class PubrssResult {
  final List<RecommendedFeed> items;

  /// 当前启用的公共源总数（`data.total`，后端未返回时为 null）。
  final int? total;
  final int? page;
  final int? size;
  final int? totalPages;

  /// 全部分类及数量。只受关键词影响、不受当前选中分类影响，
  /// 后端未返回时为空列表（老服务端兼容）。
  final List<PubrssFacet> categories;

  /// 介绍文案：分页接口不返回，保留字段兼容其它来源。
  final String? introTitle;
  final String? introBody;

  const PubrssResult({
    required this.items,
    this.total,
    this.page,
    this.size,
    this.totalPages,
    this.categories = const [],
    this.introTitle,
    this.introBody,
  });
}

class PubrssException implements Exception {
  final String message;
  const PubrssException(this.message);
  @override
  String toString() => 'PubrssException: $message';
}
