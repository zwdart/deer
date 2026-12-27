import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'update_models.dart';
import 'update_platform.dart';

/// rurss 服务端尚未发布当前平台的版本（HTTP 404 或 data 为空）。
/// 上层据此回退到 GitHub 官方更新源。
class UpdateNoReleaseException implements Exception {
  const UpdateNoReleaseException();
}

/// 从 rurss 服务端读取最新版本，并转成 deer 现有解析器认识的格式。
///
/// rurss 的 `GET /api/versions/latest?platform=xxx` 返回统一信封：
/// ```json
/// { "code": 0, "message": "ok", "data": { ... }, "requestId": "req_..." }
/// ```
/// 拆出 `data` 后包成 `assets: [data]`，`UpdateFeedParser` 已兼容其中的
/// `changelog` / `file_name` / `download_url` / `file_size` 字段。
class RurssUpdateSource {
  RurssUpdateSource._();

  /// 把 rurss 的统一信封转成 deer 现有解析器认识的格式。
  /// 抛 [UpdateNoReleaseException] 表示当前平台没有发布版本。
  static Map<String, dynamic> convert(Object? decoded) {
    if (decoded is! Map) {
      throw const UpdateException('更新接口返回的数据格式不正确');
    }
    if (decoded['code'] != 0) {
      throw UpdateException(
        '更新服务器返回错误：${decoded['message'] ?? decoded['code']}',
      );
    }
    final data = decoded['data'];
    if (data is! Map) {
      throw const UpdateNoReleaseException();
    }
    final map = Map<String, dynamic>.from(data);
    return {
      ...map,
      'published_at': map['release_date'],
      'assets': [map],
    };
  }

  static Future<Object?> fetchJson(
    String baseUrl,
    UpdatePlatform platform, {
    Duration timeout = const Duration(seconds: 15),
  }) async {
    final origin = baseUrl.trim().replaceAll(RegExp(r'/+$'), '');
    final uri = Uri.parse('$origin/api/versions/latest').replace(
      queryParameters: {'platform': platform.id.toLowerCase()},
    );
    final client = HttpClient()..connectionTimeout = timeout;
    try {
      final request = await client.getUrl(uri).timeout(timeout);
      request.headers.set(HttpHeaders.acceptHeader, 'application/json');
      request.headers.set(HttpHeaders.userAgentHeader, 'deer-updater');
      final response = await request.close().timeout(timeout);
      final body = await utf8.decoder.bind(response).join().timeout(timeout);
      if (response.statusCode == 404) {
        throw const UpdateNoReleaseException();
      }
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw UpdateException('更新服务器返回错误：HTTP ${response.statusCode}');
      }
      return convert(jsonDecode(body));
    } on UpdateException {
      rethrow;
    } on UpdateNoReleaseException {
      rethrow;
    } on TimeoutException {
      throw const UpdateException('检查更新超时，请稍后重试');
    } on SocketException {
      throw const UpdateException('无法连接更新服务器，请检查网络');
    } on HttpException {
      throw const UpdateException('更新服务器返回了无效的响应');
    } on FormatException {
      throw const UpdateException('更新接口返回的 JSON 无法解析');
    } finally {
      client.close(force: true);
    }
  }
}
