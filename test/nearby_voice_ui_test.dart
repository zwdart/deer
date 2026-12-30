import 'dart:io';

import 'package:deer/nearby/nearby_models.dart';
import 'package:deer/services/nearby_voice.dart';
import 'package:deer/services/nearby_voice_linux.dart';
import 'package:deer/ui/screens/nearby_chat_screen.dart';
import 'package:deer/ui/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// 测试机可能没有或没有安装系统播放器，显式注入 Linux 能力避免依赖宿主机。
void useLinuxVoiceBackend({required bool available}) {
  if (!Platform.isLinux) return;
  final dir = Directory.systemTemp.createTempSync('deer-voice-backend-');
  final bin = Directory('${dir.path}/bin')..createSync();
  if (available) {
    final script = File('${bin.path}/ffplay')
      ..writeAsStringSync('#!/bin/sh\nexit 0\n');
    Process.runSync('chmod', ['+x', script.path]);
  }
  NearbyVoicePlayer.instance.debugSetLinuxBackend(
    LinuxVoicePlayerBackend(environment: {'PATH': bin.path}),
  );
  addTearDown(() {
    NearbyVoicePlayer.instance.debugSetLinuxBackend(null);
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });
}

void main() {
  Widget wrap(Widget child) {
    return MaterialApp(
      theme: buildAppTheme(
        brightness: Brightness.light,
        platform: TargetPlatform.linux,
      ),
      home: Scaffold(body: child),
    );
  }

  testWidgets('语音入口可按需显示，并与文字输入一键切换', (tester) async {
    final controller = TextEditingController();
    addTearDown(controller.dispose);
    var sent = 0;

    await tester.pumpWidget(
      wrap(
        NearbyComposer(
          controller: controller,
          voiceEnabled: true,
          createVoicePath: () async => '/tmp/unused.m4a',
          onSendVoice: (_, _) => sent++,
          onPick: () {},
          onSend: () {},
        ),
      ),
    );

    expect(find.byTooltip('发送文件或图片'), findsOneWidget);
    expect(find.byTooltip('切换到语音'), findsOneWidget);
    // 语音切换在最左，输入框居中，附件在输入框右侧（与微信一致）。
    final voiceX = tester.getCenter(find.byTooltip('切换到语音')).dx;
    final inputX = tester.getCenter(find.byType(TextField)).dx;
    final attachX = tester.getCenter(find.byTooltip('发送文件或图片')).dx;
    expect(voiceX, lessThan(inputX));
    expect(inputX, lessThan(attachX));

    await tester.tap(find.byTooltip('切换到语音'));
    await tester.pump();
    expect(find.text('按住 说话'), findsOneWidget);
    expect(find.byType(TextField), findsNothing);
    expect(find.byTooltip('切换到键盘'), findsOneWidget);

    await tester.tap(find.byTooltip('切换到键盘'));
    await tester.pump();
    expect(find.byType(TextField), findsOneWidget);
    expect(find.byTooltip('切换到语音'), findsOneWidget);
    expect(sent, 0);
  });

  testWidgets('默认不在桌面端显示语音入口', (tester) async {
    final controller = TextEditingController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      wrap(
        NearbyComposer(
          controller: controller,
          createVoicePath: () async => '/tmp/unused.m4a',
          onSendVoice: (_, _) {},
          onPick: () {},
          onSend: () {},
        ),
      ),
    );
    expect(find.byTooltip('切换到语音'), findsNothing);
  });

  testWidgets('桌面端输入区保持附件-输入-发送顺序，按钮统一为小圆框', (tester) async {
    final controller = TextEditingController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      wrap(
        NearbyComposer(
          controller: controller,
          onPick: () {},
          onSend: () {},
        ),
      ),
    );

    final attach = find.byTooltip('发送文件或图片');
    final input = find.byType(TextField);
    final send = find.byTooltip('发送');
    expect(attach, findsOneWidget);
    expect(send, findsOneWidget);

    // 桌面端保持“附件在左、输入居中、发送在右”。
    final attachX = tester.getCenter(attach).dx;
    final inputX = tester.getCenter(input).dx;
    final sendX = tester.getCenter(send).dx;
    expect(attachX, lessThan(inputX));
    expect(inputX, lessThan(sendX));

    // 桌面端热区 36，图标 18；发送按钮空输入时禁用。
    expect(tester.getSize(attach), const Size(36, 36));
    expect(tester.getSize(send), const Size(36, 36));
    expect(tester.getSize(find.byIcon(Icons.add_rounded)), const Size(18, 18));
    expect(
      tester.getSize(find.byIcon(Icons.arrow_upward_rounded)),
      const Size(18, 18),
    );
    expect(
      tester.widget<IconButton>(
        find.widgetWithIcon(IconButton, Icons.arrow_upward_rounded),
      ).onPressed,
      isNull,
    );

    // 输入文字后发送可用，圆框保持 32×32。
    await tester.enterText(input, '你好');
    await tester.pump();
    final sendButton = find.widgetWithIcon(
      IconButton,
      Icons.arrow_upward_rounded,
    );
    expect(tester.widget<IconButton>(sendButton).onPressed, isNotNull);
    final circle = tester.widget<Container>(
      find
          .descendant(of: sendButton, matching: find.byType(Container))
          .first,
    );
    expect(circle.constraints, BoxConstraints.tightFor(width: 32, height: 32));
  });

  testWidgets('语音气泡显示时长；文件缺失时点击给出提示', (tester) async {
    final dir = Directory.systemTemp.createTempSync('deer-voice-ui-');
    addTearDown(() {
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    });
    final existing = File('${dir.path}/voice_1.m4a');
    existing.writeAsBytesSync([1, 2, 3, 4], flush: true);

    NearbyMessage msg(String id, String path) => NearbyMessage(
      id: id,
      peerId: 'peer',
      mine: true,
      kind: NearbyMessageKind.file,
      fileName: 'voice_1.m4a',
      fileSize: 4,
      filePath: path,
      mime: 'audio/mp4',
      voiceMs: 3400,
      status: NearbyMessageStatus.sent,
      ts: 1000,
    );

    await tester.pumpWidget(
      wrap(
        ListView(
          children: [
            NearbyMessageBubble(message: msg('v_ok', existing.path)),
            NearbyMessageBubble(
              message: msg('v_missing', '${dir.path}/nope.m4a'),
            ),
          ],
        ),
      ),
    );
    await tester.pump();
    expect(find.text('4″'), findsNWidgets(2));
    expect(find.text('voice_1.m4a'), findsNothing);

    await tester.tap(find.text('4″').last);
    await tester.pump();
    expect(find.text('语音文件已不存在'), findsOneWidget);
  });

  testWidgets('未完成的语音气泡不响应点击', (tester) async {
    await tester.pumpWidget(
      wrap(
        NearbyMessageBubble(
          message: NearbyMessage(
            id: 'v_sending',
            peerId: 'peer',
            mine: false,
            kind: NearbyMessageKind.file,
            fileName: 'voice_2.m4a',
            fileSize: 4096,
            filePath: '/tmp/voice_2.m4a',
            mime: 'audio/mp4',
            voiceMs: 5200,
            status: NearbyMessageStatus.sending,
            ts: 1000,
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('6″'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
  });

  testWidgets('自己发送的语音在部分成员失败时仍可点击播放', (tester) async {
    useLinuxVoiceBackend(available: true);
    final dir = Directory.systemTemp.createTempSync('deer-voice-mine-');
    addTearDown(() {
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    });
    final existing = File('${dir.path}/voice_3.m4a');
    existing.writeAsBytesSync([1, 2, 3, 4], flush: true);

    await tester.pumpWidget(
      wrap(
        NearbyMessageBubble(
          message: NearbyMessage(
            id: 'v_group_failed',
            peerId: 'group',
            mine: true,
            kind: NearbyMessageKind.file,
            fileName: 'voice_3.m4a',
            fileSize: 4,
            filePath: existing.path,
            mime: 'audio/mp4',
            voiceMs: 2800,
            status: NearbyMessageStatus.failed,
            ts: 1000,
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('3″'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    final gestures = tester.widgetList<GestureDetector>(
      find.descendant(
        of: find.byType(NearbyMessageBubble),
        matching: find.byType(GestureDetector),
      ),
    );
    expect(gestures.any((g) => g.onTap != null), isTrue);
  });

  testWidgets('Linux 缺少系统播放器时语音气泡禁用播放', (tester) async {
    useLinuxVoiceBackend(available: false);
    final dir = Directory.systemTemp.createTempSync('deer-voice-disabled-');
    addTearDown(() {
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    });
    final existing = File('${dir.path}/voice_4.m4a');
    existing.writeAsBytesSync([1, 2, 3, 4], flush: true);

    await tester.pumpWidget(
      wrap(
        NearbyMessageBubble(
          message: NearbyMessage(
            id: 'v_disabled',
            peerId: 'peer',
            mine: true,
            kind: NearbyMessageKind.file,
            fileName: 'voice_4.m4a',
            fileSize: 4,
            filePath: existing.path,
            mime: 'audio/mp4',
            voiceMs: 3000,
            status: NearbyMessageStatus.sent,
            ts: 1000,
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.byIcon(Icons.volume_off_rounded), findsOneWidget);
    final gestures = tester.widgetList<GestureDetector>(
      find.descendant(
        of: find.byType(NearbyMessageBubble),
        matching: find.byType(GestureDetector),
      ),
    );
    expect(gestures.where((g) => g.onTap != null), isEmpty);
    await tester.tap(find.text('3″'), warnIfMissed: false);
    await tester.pump();
    expect(find.text('语音播放失败，请检查耳机或扬声器是否已连接后重试'), findsNothing);
    expect(NearbyVoicePlayer.instance.playingId, isNull);
  }, skip: !Platform.isLinux);
}
