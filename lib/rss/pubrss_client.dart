import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;

import '../core/rss_models.dart';

/// 公共 RSS 源随机接口客户端。
///
/// 对接 `GET /open/v1/pubrss-sources`，HMAC-SHA256 签名，返回管理员维护的公共 RSS 源池随机结果。
/// 服务地址与凭据都由用户在设置里填写，代码里不保留环境相关的硬编码域名。
/// 文档见 `docs/pubrss-api.md`。
class PubrssClient {
  static const String _path = '/open/v1/pubrss-sources';

  /// 接口凭据由用户在设置里填写，代码里不保留默认值；未配置时请求直接报错。
  final String appKey;
  final String appSecret;

  /// 公共源池服务地址，如 `https://www.dart.xin`；结尾斜杠自动忽略。
  final String baseUrl;

  const PubrssClient({
    required this.appKey,
    required this.appSecret,
    required this.baseUrl,
  });

  /// 去掉首尾空白与结尾斜杠后的服务地址。
  String get origin => baseUrl.trim().replaceAll(RegExp(r'/+$'), '');

  /// 扫码后按 rssid 读取公共源详情（公开只读，无需 AppKey/签名）。
  ///
  /// 接受 rssid 本身或完整分享 URL，只识别本站 `/pubrss/s/<rssid>` 形式。
  Future<RecommendedFeed> fetchSharedSource(String input) async {
    final rssid = parseShareRssid(input);
    if (rssid == null) {
      throw const PubrssException('无效的订阅源分享码');
    }
    final client = http.Client();
    try {
      final uri = Uri.parse('$origin/pubrss/s/$rssid/json');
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

  /// 解析分享内容，命中 `/pubrss/s/<rssid>` 短链或纯 rssid 时返回 rssid。
  ///
  /// 不校验域名：二维码由服务端按其配置域名生成，扫码方只需按本地设置的服务
  /// 地址取详情；限制域名会导致自建服务或域名调整后旧码全部失效。
  static String? parseShareRssid(String raw) {
    final value = raw.trim();
    if (value.isEmpty) return null;
    // 直接就是 rssid（12 位去歧义 base62）。
    if (RegExp(r'^[A-HJ-NP-Za-km-z2-9]{12}$').hasMatch(value)) return value;
    final uri = Uri.tryParse(value);
    if (uri == null) return null;
    if (uri.scheme != 'http' && uri.scheme != 'https') return null;
    final match = RegExp(r'^/pubrss/s/([A-HJ-NP-Za-km-z2-9]{12})/?$')
        .firstMatch(uri.path);
    return match?.group(1);
  }

  /// 拉取一批随机公共 RSS 源；返回条数由服务端 `pubrss_count` 配置决定（1–100）。
  ///
  /// 内部自建临时 http.Client，用完即关，无需外部管理生命周期。
  /// 返回 [PubrssResult]：items 一定有（可能为空列表），introTitle / introBody
  /// 只有后端在 `data` 里返回了才会填，否则为 null —— 调用方应 fallback 到本地文案。
  Future<PubrssResult> fetchSources() async {
    final client = http.Client();
    try {
      return await _fetchWith(client);
    } finally {
      client.close();
    }
  }

  Future<PubrssResult> _fetchWith(http.Client client) async {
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
    final uri = Uri.parse('$base$_path');
    final timestamp = (DateTime.now().millisecondsSinceEpoch ~/ 1000)
        .toString();
    final nonce = _randomNonce();

    // payload = HTTP_METHOD + lastPathSegment + APP_KEY + TIMESTAMP + APP_SECRET + NONCE
    const method = 'GET';
    const lastSeg = 'pubrss-sources';
    final payload = '$method$lastSeg$key$timestamp$secret$nonce';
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
    return PubrssResult(
      items: feeds,
      total: total is num ? total.toInt() : null,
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

/// 接口返回的完整结果：RSS 源列表 + 可选介绍文案（后端未返回时为 null）。
class PubrssResult {
  final List<RecommendedFeed> items;

  /// 当前启用的公共源总数（`data.total`，后端未返回时为 null）。
  final int? total;
  final String? introTitle;
  final String? introBody;

  const PubrssResult({
    required this.items,
    this.total,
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
