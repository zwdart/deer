/// 分享文本末尾的固定品牌落款。
const String kShareSignature = '[deer]';

/// 文章分享文本：标题、原文链接（有则带），最后一行追加品牌落款。
///
/// 无链接时只保留标题；标题和链接都为空时退化为只剩落款。
String buildArticleShareText({required String title, String link = ''}) {
  final trimmedTitle = title.trim();
  final trimmedLink = link.trim();
  final lines = [
    if (trimmedTitle.isNotEmpty) trimmedTitle,
    if (trimmedLink.isNotEmpty) trimmedLink,
    kShareSignature,
  ];
  return lines.join('\n');
}
