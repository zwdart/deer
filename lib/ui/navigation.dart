import 'package:flutter/widgets.dart';
import 'package:provider/provider.dart';

import '../core/notes.dart';
import '../core/rss_models.dart';
import '../state/chat_controller.dart';
import '../state/chat_view_model.dart';
import 'adaptive.dart';
import 'screens/chat_screen.dart';
import 'screens/nearby_screen.dart';
import 'screens/feeds_screen.dart';
import 'screens/note_editor_screen.dart';
import 'screens/notes_screen.dart';
import 'screens/qr_tools_screen.dart';
import 'screens/rss_reader_screen.dart';
import 'screens/settings_screen.dart';
import 'screens/share_screen.dart';

/// 全局 Navigator 入口：桌面菜单栏挂在 Navigator 之外的 Overlay 里，
/// 菜单项触发的页面和弹框只能通过这个 key 找到主 Navigator。
final GlobalKey<NavigatorState> deerNavigatorKey = GlobalKey<NavigatorState>();

Future<void> openChatScreen(BuildContext context, String conversationId) {
  final controller = context.read<ChatController>();
  controller.openConversation(conversationId);
  return Navigator.of(context).push<void>(
    adaptivePageRoute(
      ChangeNotifierProvider<ChatViewModel>(
        create: (_) => ChatViewModel(controller, conversationId),
        child: ChatScreen(conversationId: conversationId),
      ),
    ),
  );
}

/// 设置从标签页改成独立页面后，托盘、菜单栏和详情页都需要一个不带 BuildContext 的入口。
Future<void> openSettingsScreen(BuildContext context) {
  return Navigator.of(context)
      .push<void>(adaptivePageRoute(const SettingsScreen()));
}

/// 「我的订阅」从「我的」页入栈，不再占用主导航。
Future<void> openFeedsScreen(BuildContext context) {
  return Navigator.of(context)
      .push<void>(adaptivePageRoute(const FeedsScreen()));
}

/// 近聊快传（连接、文字、文件）与发现设备合并后的唯一入口。
Future<void> openNearbyScreen(BuildContext context) {
  return Navigator.of(context)
      .push<void>(adaptivePageRoute(const NearbyScreen()));
}

/// 文件共享从「更多」入口按需入栈，不再占主导航。
Future<void> openShareScreen(BuildContext context) {
  return Navigator.of(context)
      .push<void>(adaptivePageRoute(const ShareScreen()));
}

/// 二维码工具从「我的」独立进入：生成与识别不再依附文件共享页。
Future<void> openQrToolsScreen(BuildContext context) {
  return Navigator.of(context)
      .push<void>(adaptivePageRoute(const QrToolsScreen()));
}

/// 本地笔记本列表。
Future<void> openNotesScreen(BuildContext context) {
  return Navigator.of(context)
      .push<void>(adaptivePageRoute(const NotesScreen()));
}

/// 笔记编辑：传 [note] 编辑已有内容，传 [draft] 从文章带入标题与来源。
Future<void> openNoteEditor(
  BuildContext context, {
  Note? note,
  NoteDraft? draft,
}) {
  return Navigator.of(context).push<void>(
    adaptivePageRoute(NoteEditorScreen(note: note, draft: draft)),
  );
}

/// 文章详情走微信读书式排版：正文列宽、字号由资讯设置控制。
/// 是否标记已读由详情页自己按设置处理。
/// [articles] 用于从收藏页进入时保持「上一篇/下一篇」列表与来源一致。
Future<void> openRssReader(
  BuildContext context,
  RssArticle article, {
  List<RssArticle>? articles,
}) {
  return Navigator.of(context).push<void>(
    adaptivePageRoute(RssReaderScreen(article: article, articles: articles)),
  );
}
