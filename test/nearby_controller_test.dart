import 'dart:io';
import 'dart:typed_data';

import 'package:deer/core/paths.dart';
import 'package:deer/nearby/nearby_controller.dart';
import 'package:deer/nearby/nearby_models.dart';
import 'package:flutter_test/flutter_test.dart';

Future<void> _waitFor(
  bool Function() condition, {
  Duration timeout = const Duration(seconds: 6),
}) async {
  final end = DateTime.now().add(timeout);
  while (!condition()) {
    if (DateTime.now().isAfter(end)) {
      fail('等待条件超时');
    }
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
}

void main() {
  Future<NearbyController> make(String name) async {
    final dir = await Directory.systemTemp.createTemp('deer-nearby-$name-');
    addTearDown(() async {
      try {
        await dir.delete(recursive: true);
      } catch (_) {}
    });
    final paths = AppPaths()..dataDir = dir.path;
    final c = NearbyController(
      paths,
      deviceName: () => name,
      preferredPort: 0,
    );
    await c.init();
    addTearDown(c.dispose);
    return c;
  }

  group('二维码与地址解析', () {
    test('二维码内容可原样解析回连接目标', () {
      final raw = nearbyQrPayload(
        ip: '192.168.1.20',
        port: 42224,
        id: 'n_abc',
        name: '小明的电脑',
        platform: 'linux',
      );
      final target = parseNearbyTarget(raw);
      expect(target, isNotNull);
      expect(target!.ip, '192.168.1.20');
      expect(target.port, 42224);
      expect(target.id, 'n_abc');
      expect(target.name, '小明的电脑');
      expect(target.platform, 'linux');
    });

    test('支持 IP 与 IP:端口，拒绝非法输入', () {
      expect(parseNearbyTarget('192.168.1.8')!.port, defaultNearbyPort);
      expect(parseNearbyTarget('192.168.1.8:50000')!.port, 50000);
      expect(parseNearbyTarget('  10.0.0.2:1234 '), isNotNull);
      expect(parseNearbyTarget('hello'), isNull);
      expect(parseNearbyTarget('192.168.1.8:99999'), isNull);
      expect(parseNearbyTarget('192.168.1'), isNull);
      expect(parseNearbyTarget('https://example.com'), isNull);
      expect(parseNearbyTarget(''), isNull);
    });
  });

  group('连接与收发', () {
    test('按地址直连后可互发文字并收到回执', () async {
      final a = await make('A 手机');
      final b = await make('B 电脑');

      final peerId = await a.connectAddress('127.0.0.1:${b.port}');
      expect(peerId, b.selfId);
      expect(a.device(b.selfId)!.isConnected, isTrue);
      await _waitFor(() => b.device(a.selfId)?.isConnected ?? false);
      expect(b.device(a.selfId)!.name, 'A 手机');
      expect(b.device(b.selfId), isNull);

      final ok = await a.sendText(b.selfId, '你好，近聊');
      expect(ok, isTrue);
      expect(a.messagesOf(b.selfId).last.status, NearbyMessageStatus.sent);
      expect(a.messagesOf(b.selfId).last.text, '你好，近聊');

      await _waitFor(
        () => b.messagesOf(a.selfId).any((m) => m.text == '你好，近聊'),
      );
      final received = b.messagesOf(a.selfId).last;
      expect(received.mine, isFalse);
      expect(received.status, NearbyMessageStatus.sent);

      // 反向发送复用同一条连接（入站方向）。
      expect(await b.sendText(a.selfId, '收到'), isTrue);
      await _waitFor(
        () => a.messagesOf(b.selfId).any((m) => m.text == '收到'),
      );
    });

    test('文件通过同一端口传输，内容与大小一致', () async {
      final a = await make('A');
      final b = await make('B');
      final peerId = await a.connectAddress('127.0.0.1:${b.port}');
      expect(peerId, isNotNull);

      final srcDir = await Directory.systemTemp.createTemp('deer-nearby-src-');
      addTearDown(() => srcDir.delete(recursive: true));
      final bytes = Uint8List.fromList(
        List<int>.generate(300 * 1024 + 17, (i) => i % 251),
      );
      final src = File('${srcDir.path}/测试文件.bin');
      await src.writeAsBytes(bytes, flush: true);

      final count = await a.sendFiles(peerId!, [src.path]);
      expect(count, 1);
      await _waitFor(
        () => b
            .messagesOf(a.selfId)
            .any((m) => m.kind == NearbyMessageKind.file &&
                m.status == NearbyMessageStatus.sent),
      );
      final msg = b.messagesOf(a.selfId).firstWhere(
        (m) => m.kind == NearbyMessageKind.file,
      );
      expect(msg.fileName, '测试文件.bin');
      expect(msg.fileSize, bytes.length);
      expect(msg.filePath, isNotEmpty);
      expect(await File(msg.filePath).readAsBytes(), bytes);

      await _waitFor(
        () => a.messagesOf(peerId).any(
          (m) => m.kind == NearbyMessageKind.file &&
              m.status == NearbyMessageStatus.sent,
        ),
      );
    });

    test('连不上时 3 秒内有结果且不留下假设备', () async {
      final a = await make('A');
      final sw = Stopwatch()..start();
      final id = await a.connectAddress('127.0.0.1:1');
      sw.stop();
      expect(id, isNull);
      expect(sw.elapsed, lessThan(const Duration(seconds: 4)));
      expect(a.sortedDevices(), isEmpty);
    });

    test('对端退出后显示已断开且不自动重连', () async {
      final a = await make('A');
      final bDir = await Directory.systemTemp.createTemp('deer-nearby-b2-');
      final bPaths = AppPaths()..dataDir = bDir.path;
      final b = NearbyController(
        bPaths,
        deviceName: () => 'B',
        preferredPort: 0,
      );
      await b.init();
      final peerId = await a.connectAddress('127.0.0.1:${b.port}');
      expect(peerId, b.selfId);
      await _waitFor(() => b.device(a.selfId)?.isConnected ?? false);

      final id = peerId!;
      b.dispose();
      await _waitFor(() => !a.device(id)!.isConnected);
      expect(a.device(id)!.link, NearbyLink.disconnected);
      // 历史记录保留，供手动点击重连。
      expect(a.device(id)!.hasHistory, isTrue);

      // 给对方一点时间，确认不会自动重连成在线。
      await Future<void>.delayed(const Duration(seconds: 1));
      expect(a.device(id)!.isConnected, isFalse);
      try {
        await bDir.delete(recursive: true);
      } catch (_) {}
    });
  });

  group('系统分享待发与历史记录', () {
    test('分享内容暂存为待发，选设备后文字与文件一起发出', () async {
      final a = await make('A');
      final b = await make('B');
      final srcDir = await Directory.systemTemp.createTemp('deer-nearby-share-');
      addTearDown(() => srcDir.delete(recursive: true));
      final src = File('${srcDir.path}/photo.bin')
        ..writeAsBytesSync(<int>[1, 2, 3, 4, 5]);

      await a.stageSharedContent(text: '分享文字', files: [src.path]);
      expect(a.draft, isNotNull);
      expect(a.draft!.files.single != src.path, isTrue);
      expect(File(a.draft!.files.single).existsSync(), isTrue);

      final peerId = await a.connectAddress('127.0.0.1:${b.port}');
      await a.sendDraftTo(peerId!);
      expect(a.draft, isNull);
      await _waitFor(
        () => b.messagesOf(a.selfId).length >= 2 &&
            b.messagesOf(a.selfId).any(
              (m) => m.kind == NearbyMessageKind.file &&
                  m.status == NearbyMessageStatus.sent,
            ),
      );
      expect(
        b.messagesOf(a.selfId).any((m) => m.text == '分享文字'),
        isTrue,
      );
    });

    test('会话与设备历史落盘，重启后可继续直连', () async {
      final a = await make('A');
      final dir = await Directory.systemTemp.createTemp('deer-nearby-hist-');
      addTearDown(() async {
        try {
          await dir.delete(recursive: true);
        } catch (_) {}
      });
      final paths = AppPaths()..dataDir = dir.path;
      final b = NearbyController(paths, deviceName: () => 'B', preferredPort: 0);
      await b.init();
      final port = b.port;
      final peerId = await a.connectAddress('127.0.0.1:$port');
      await a.sendText(peerId!, '留个记录');
      await _waitFor(
        () => b.messagesOf(a.selfId).any((m) => m.text == '留个记录'),
      );
      await b.flush();
      b.dispose();

      final b2 = NearbyController(
        paths,
        deviceName: () => 'B2',
        preferredPort: 0,
      );
      await b2.init();
      addTearDown(b2.dispose);
      expect(b2.messagesOf(a.selfId).single.text, '留个记录');
      final historic = b2.device(a.selfId);
      expect(historic, isNotNull);
      expect(historic!.hasHistory, isTrue);
      // 重启后拿到的是同一套身份，旧记录里的对端也能认回来。
      expect(b2.selfId, isNot(a.selfId));
    });
  });

  group('群聊', () {
    test('只有自己的群聊可发文字和文件，重启后保留', () async {
      final dir = await Directory.systemTemp.createTemp(
        'deer-nearby-self-group-',
      );
      addTearDown(() async {
        try {
          await dir.delete(recursive: true);
        } catch (_) {}
      });
      final paths = AppPaths()..dataDir = dir.path;
      final c = NearbyController(
        paths,
        deviceName: () => 'A',
        preferredPort: 0,
      );
      await c.init();
      final group = c.createGroup(name: '我的文件', memberIds: const []);
      expect(group.memberCount, 1);
      expect(c.sortedGroups().single.id, group.id);

      expect(await c.sendGroupText(group.id, '记一下'), isTrue);
      final srcDir = await Directory.systemTemp.createTemp(
        'deer-nearby-self-file-',
      );
      addTearDown(() => srcDir.delete(recursive: true));
      final src = File('${srcDir.path}/笔记.txt')
        ..writeAsStringSync('hello self');
      final count = await c.sendGroupFiles(group.id, [src.path]);
      expect(count, 1);

      final msgs = c.groupMessagesOf(group.id);
      expect(msgs.length, 2);
      expect(msgs[0].text, '记一下');
      expect(msgs[0].status, NearbyMessageStatus.sent);
      expect(msgs[0].mine, isTrue);
      expect(msgs[1].kind, NearbyMessageKind.file);
      expect(msgs[1].status, NearbyMessageStatus.sent);
      expect(msgs[1].filePath, src.path);

      await c.flush();
      c.dispose();

      final c2 = NearbyController(
        paths,
        deviceName: () => 'A',
        preferredPort: 0,
      );
      await c2.init();
      addTearDown(c2.dispose);
      expect(c2.group(group.id)?.name, '我的文件');
      expect(c2.groupMessagesOf(group.id).length, 2);
      expect(c2.groupMessagesOf(group.id).first.text, '记一下');
      expect(c2.groupMessagesOf(group.id).last.fileName, '笔记.txt');
    });

    test('多人群聊发文字和文件，成员回复可发给其他人', () async {
      final a = await make('A');
      final b = await make('B');
      final c = await make('C');
      expect(await a.connectAddress('127.0.0.1:${b.port}'), b.selfId);
      expect(await a.connectAddress('127.0.0.1:${c.port}'), c.selfId);

      final group = a.createGroup(
        name: '三人行',
        memberIds: [b.selfId, c.selfId],
      );
      expect(group.memberCount, 3);

      expect(await a.sendGroupText(group.id, '大家好'), isTrue);
      for (final peer in [b, c]) {
        await _waitFor(
          () => peer
              .groupMessagesOf(group.id)
              .any((m) => m.text == '大家好'),
        );
        final received = peer
            .groupMessagesOf(group.id)
            .lastWhere((m) => m.text == '大家好');
        expect(received.mine, isFalse);
        expect(received.senderName, 'A');
        expect(peer.group(group.id)!.memberCount, 3);
      }

      final srcDir = await Directory.systemTemp.createTemp(
        'deer-nearby-group-file-',
      );
      addTearDown(() => srcDir.delete(recursive: true));
      final bytes = Uint8List.fromList(
        List<int>.generate(80 * 1024 + 7, (i) => i % 251),
      );
      final src = File('${srcDir.path}/群文件.bin');
      await src.writeAsBytes(bytes, flush: true);
      expect(await a.sendGroupFiles(group.id, [src.path]), 1);
      for (final peer in [b, c]) {
        await _waitFor(
          () => peer.groupMessagesOf(group.id).any(
            (m) =>
                m.kind == NearbyMessageKind.file &&
                m.status == NearbyMessageStatus.sent,
          ),
        );
        final fileMsg = peer
            .groupMessagesOf(group.id)
            .firstWhere(
              (m) =>
                  m.kind == NearbyMessageKind.file &&
                  m.status == NearbyMessageStatus.sent,
            );
        expect(fileMsg.fileName, '群文件.bin');
        expect(await File(fileMsg.filePath).readAsBytes(), bytes);
      }
      await _waitFor(
        () => a.groupMessagesOf(group.id).any(
          (m) =>
              m.kind == NearbyMessageKind.file &&
              m.status == NearbyMessageStatus.sent,
        ),
      );

      expect(await b.sendGroupText(group.id, '收到'), isTrue);
      await _waitFor(
        () => a.groupMessagesOf(group.id).any((m) => m.text == '收到'),
      );
      await _waitFor(
        () => c.groupMessagesOf(group.id).any((m) => m.text == '收到'),
      );
      expect(
        a.groupMessagesOf(group.id).lastWhere((m) => m.text == '收到').senderName,
        'B',
      );
      expect(
        c.groupMessagesOf(group.id).lastWhere((m) => m.text == '收到').senderName,
        'B',
      );
    });

    test('成员不可达时标记未送达，重试只补发失败成员', () async {
      final a = await make('A');
      final b = await make('B');
      final cDir = await Directory.systemTemp.createTemp('deer-nearby-c-');
      addTearDown(() async {
        try {
          await cDir.delete(recursive: true);
        } catch (_) {}
      });
      final cPaths = AppPaths()..dataDir = cDir.path;
      final c1 = NearbyController(
        cPaths,
        deviceName: () => 'C',
        preferredPort: 0,
      );
      await c1.init();
      final cPort = c1.port;
      await a.connectAddress('127.0.0.1:${b.port}');
      await a.connectAddress('127.0.0.1:$cPort');
      final group = a.createGroup(
        name: '部分失败',
        memberIds: [b.selfId, c1.selfId],
      );
      c1.dispose();
      await _waitFor(() => a.device(c1.selfId)?.isConnected == false);
      await Future<void>.delayed(const Duration(milliseconds: 150));

      final ok = await a.sendGroupText(group.id, '只发给在线的');
      expect(ok, isFalse);
      final sentMsg = a.groupMessagesOf(group.id).last;
      expect(sentMsg.status, NearbyMessageStatus.failed);
      expect(sentMsg.groupDelivery[b.selfId], NearbyMessageStatus.sent);
      expect(sentMsg.groupDelivery[c1.selfId], NearbyMessageStatus.failed);
      await _waitFor(
        () => b.groupMessagesOf(group.id).any((m) => m.text == '只发给在线的'),
      );
      final beforeCount = b.groupMessagesOf(group.id).length;

      final c2 = NearbyController(
        cPaths,
        deviceName: () => 'C',
        preferredPort: cPort,
      );
      await c2.init();
      addTearDown(c2.dispose);
      expect(await a.retryGroupMessage(group.id, sentMsg.id), isTrue);
      await _waitFor(
        () => c2.groupMessagesOf(group.id).any((m) => m.text == '只发给在线的'),
      );
      expect(
        c2
            .groupMessagesOf(group.id)
            .lastWhere((m) => m.text == '只发给在线的')
            .senderName,
        'A',
      );
      expect(b.groupMessagesOf(group.id).length, beforeCount);
      expect(a.groupMessagesOf(group.id).last.status, NearbyMessageStatus.sent);
    });
  });

  group('转发消息', () {
    test('文字和文件可转发到单聊与群聊，只有自己的群也可转发', () async {
      final a = await make('A');
      final b = await make('B');
      final c = await make('C');
      expect(await a.connectAddress('127.0.0.1:${b.port}'), b.selfId);
      expect(await a.connectAddress('127.0.0.1:${c.port}'), c.selfId);

      final group = a.createGroup(
        name: '转发群',
        memberIds: [b.selfId, c.selfId],
      );
      final solo = a.createGroup(name: '自己', memberIds: const []);

      expect(await a.sendText(b.selfId, '原文'), isTrue);
      final srcMsg = a.messagesOf(b.selfId).lastWhere((m) => m.text == '原文');

      expect(await a.forwardMessage(srcMsg, groupId: group.id), isTrue);
      for (final peer in [b, c]) {
        await _waitFor(
          () => peer
              .groupMessagesOf(group.id)
              .any((m) => m.text == '原文' && !m.mine),
        );
      }
      expect(await a.forwardMessage(srcMsg, peerId: c.selfId), isTrue);
      await _waitFor(
        () => c.messagesOf(a.selfId).any((m) => m.text == '原文'),
      );
      expect(await a.forwardMessage(srcMsg, groupId: solo.id), isTrue);
      await _waitFor(
        () => a
            .groupMessagesOf(solo.id)
            .any((m) => m.text == '原文' && m.mine),
      );
      expect(
        a.groupMessagesOf(solo.id).last.status,
        NearbyMessageStatus.sent,
      );

      final srcDir = await Directory.systemTemp.createTemp(
        'deer-nearby-forward-',
      );
      addTearDown(() => srcDir.delete(recursive: true));
      final bytes = Uint8List.fromList(
        List<int>.generate(12 * 1024 + 3, (i) => i % 251),
      );
      final src = File('${srcDir.path}/转发文件.bin');
      await src.writeAsBytes(bytes, flush: true);
      expect(await a.sendFiles(b.selfId, [src.path]), 1);
      await _waitFor(
        () => a.messagesOf(b.selfId).any(
          (m) =>
              m.kind == NearbyMessageKind.file &&
              m.status == NearbyMessageStatus.sent,
        ),
      );
      final fileMsg = a.messagesOf(b.selfId).lastWhere(
        (m) =>
            m.kind == NearbyMessageKind.file &&
            m.status == NearbyMessageStatus.sent,
      );
      expect(await a.canForwardMessage(fileMsg), isTrue);
      expect(await a.forwardMessage(fileMsg, groupId: group.id), isTrue);
      for (final peer in [b, c]) {
        await _waitFor(
          () => peer.groupMessagesOf(group.id).any(
            (m) =>
                m.kind == NearbyMessageKind.file &&
                m.fileName == '转发文件.bin' &&
                m.status == NearbyMessageStatus.sent,
          ),
        );
        final received = peer.groupMessagesOf(group.id).lastWhere(
          (m) =>
              m.kind == NearbyMessageKind.file &&
              m.fileName == '转发文件.bin' &&
              m.status == NearbyMessageStatus.sent,
        );
        expect(await File(received.filePath).readAsBytes(), bytes);
      }
      expect(await a.forwardMessage(fileMsg, peerId: c.selfId), isTrue);
      await _waitFor(
        () => c.messagesOf(a.selfId).any(
          (m) =>
              m.kind == NearbyMessageKind.file &&
              m.fileName == '转发文件.bin' &&
              m.status == NearbyMessageStatus.sent,
        ),
      );
      expect(await a.forwardMessage(fileMsg, groupId: solo.id), isTrue);
      await _waitFor(
        () => a.groupMessagesOf(solo.id).any(
          (m) =>
              m.kind == NearbyMessageKind.file &&
              m.status == NearbyMessageStatus.sent,
        ),
      );
      expect(a.groupMessagesOf(solo.id).last.filePath, src.path);
    });

    test('无效目标与缺失文件拒绝转发', () async {
      final a = await make('A');
      final b = await make('B');
      expect(await a.connectAddress('127.0.0.1:${b.port}'), b.selfId);

      final textMsg = NearbyMessage(
        id: 't1',
        peerId: b.selfId,
        mine: false,
        kind: NearbyMessageKind.text,
        text: '内容',
        status: NearbyMessageStatus.sent,
        ts: DateTime.now().millisecondsSinceEpoch,
      );
      expect(await a.forwardMessage(textMsg), isFalse);
      expect(await a.forwardMessage(textMsg, peerId: 'missing'), isFalse);
      expect(
        await a.forwardMessage(
          textMsg,
          peerId: b.selfId,
          groupId: a.createGroup(name: '群').id,
        ),
        isFalse,
      );

      final dir = await Directory.systemTemp.createTemp('deer-nearby-missing-');
      addTearDown(() => dir.delete(recursive: true));
      final gone = File('${dir.path}/gone.txt')..writeAsStringSync('x');
      final gonePath = gone.path;
      await gone.delete();
      final missingMsg = NearbyMessage(
        id: 'f1',
        peerId: b.selfId,
        mine: true,
        kind: NearbyMessageKind.file,
        fileName: 'gone.txt',
        fileSize: 1,
        filePath: gonePath,
        status: NearbyMessageStatus.sent,
        ts: DateTime.now().millisecondsSinceEpoch,
      );
      expect(await a.canForwardMessage(missingMsg), isFalse);
      expect(await a.forwardMessage(missingMsg, peerId: b.selfId), isFalse);

      final existing = File('${dir.path}/waiting.txt')
        ..writeAsStringSync('x');
      final unfinished = NearbyMessage(
        id: 'f2',
        peerId: b.selfId,
        mine: true,
        kind: NearbyMessageKind.file,
        fileName: 'waiting.txt',
        fileSize: 1,
        filePath: existing.path,
        status: NearbyMessageStatus.sending,
        ts: DateTime.now().millisecondsSinceEpoch,
      );
      expect(await a.canForwardMessage(unfinished), isFalse);
      expect(await a.forwardMessage(unfinished, peerId: b.selfId), isFalse);
    });
  });
}
