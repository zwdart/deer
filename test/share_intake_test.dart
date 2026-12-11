import 'dart:io';

import 'package:deer/core/models.dart';
import 'package:deer/core/paths.dart';
import 'package:deer/core/settings.dart';
import 'package:deer/state/chat_controller.dart';
import 'package:flutter_test/flutter_test.dart';

/// 只依赖内存状态的控制器：不初始化数据库、不起网络节点。
class _FakeChatController extends ChatController {
  _FakeChatController(super.paths) {
    settings = Settings();
    profile = Profile(id: 'u_self', name: 'Me');
  }
}

void main() {
  Future<(AppPaths, _FakeChatController)> setup() async {
    final root = await Directory.systemTemp.createTemp('deer-share-test-');
    addTearDown(() => root.delete(recursive: true));
    final paths = AppPaths()..dataDir = root.path;
    final controller = _FakeChatController(paths);
    addTearDown(controller.dispose);
    return (paths, controller);
  }

  test('系统分享的文字和文件落到「我的分享」会话', () async {
    final (paths, controller) = await setup();
    final source = File('${paths.dataDir}/picked.png')
      ..writeAsBytesSync(<int>[1, 2, 3, 4]);

    final added = await controller.receiveSharedContent(
      text: 'https://example.com/a',
      files: [source.path],
    );

    expect(added, 2);
    final conv = controller.conversation(ChatController.selfConvId);
    expect(conv, isNotNull);
    expect(conv!.kind, ConvKind.group);
    expect(conv.members, ['u_self']);
    expect(conv.title, isNotEmpty);

    final list = controller.msgs[ChatController.selfConvId]!;
    expect(list.length, 2);
    expect(list.first.kind, MessageKind.text);
    expect(list.first.text, 'https://example.com/a');
    expect(list.last.kind, MessageKind.image);
    expect(list.last.file?.mime, 'image/png');

    // 分享来的临时文件会复制进应用数据目录，原路径随后可能被系统清掉。
    final copied = list.last.file!.path;
    expect(copied, isNot(source.path));
    expect(copied.startsWith('${paths.dataDir}/shared_inbox/'), isTrue);
    expect(File(copied).existsSync(), isTrue);

    // 这次分享的消息会交给界面提示「要发送给附近设备？」。
    expect(controller.sharePromptNotifier.value, list);
  });

  test('再次分享复用同一个会话，不重复创建', () async {
    final (_, controller) = await setup();

    await controller.receiveSharedContent(text: 'first');
    await controller.receiveSharedContent(text: 'second');

    expect(controller.convs.containsKey(ChatController.selfConvId), isTrue);
    expect(controller.msgs[ChatController.selfConvId]!.length, 2);
  });

  test('空内容不产生消息', () async {
    final (_, controller) = await setup();

    final added = await controller.receiveSharedContent(text: '   ');

    expect(added, 0);
    expect(controller.convs.containsKey(ChatController.selfConvId), isFalse);
    expect(controller.sharePromptNotifier.value, isNull);
  });
}
