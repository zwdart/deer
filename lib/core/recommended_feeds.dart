import 'dart:convert';

import 'package:flutter/services.dart';

import 'rss_models.dart';

/// 内置精选列表所在的 asset。
const String recommendedFeedsAsset = 'assets/recommended_feeds.json';

/// 解析精选列表 JSON。
///
/// 单条缺名称或地址、类型不对、整体格式错误都跳过；返回空列表表示不可用，
/// 调用方据此保留内置兜底。URL 重复的条目只保留第一条。
List<RecommendedFeed> parseRecommendedFeeds(String text) {
  try {
    final decoded = jsonDecode(text);
    if (decoded is! List) return const [];

    final result = <RecommendedFeed>[];
    final seen = <String>{};
    for (final item in decoded) {
      if (item is! Map) continue;
      final feed = RecommendedFeed.fromJson(Map<String, dynamic>.from(item));
      if (feed.name.isEmpty || feed.url.isEmpty) continue;
      if (!seen.add(feed.url)) continue;
      result.add(feed);
    }
    return result;
  } catch (_) {
    return const [];
  }
}

/// 从 asset 读取精选列表。
///
/// [bundle] 便于测试注入；读取失败或解析结果为空时返回 null，
/// 由调用方决定是否保留当前列表。
Future<List<RecommendedFeed>?> loadRecommendedFeeds({
  AssetBundle? bundle,
  String asset = recommendedFeedsAsset,
}) async {
  try {
    final text = await (bundle ?? rootBundle).loadString(asset);
    final feeds = parseRecommendedFeeds(text);
    return feeds.isEmpty ? null : feeds;
  } catch (_) {
    return null;
  }
}
