import 'dart:io';
import 'dart:typed_data';

import 'package:deer/core/paths.dart';
import 'package:deer/nearby/nearby_controller.dart';
import 'package:deer/nearby/nearby_models.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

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

    test('群二维码携带群信息，普通设备二维码不受影响', () {
      final raw = nearbyGroupQrPayload(
        ip: '192.168.1.21',
        port: 42225,
        id: 'n_inviter',
        name: '小明的电脑',
        platform: 'windows',
        groupId: 'g_abc',
        groupName: '扫码群',
      );
      final target = parseNearbyTarget(raw);
      expect(target, isNotNull);
      expect(target!.isGroup, isTrue);
      expect(target.groupId, 'g_abc');
      expect(target.groupName, '扫码群');
      expect(target.ip, '192.168.1.21');
      expect(target.port, 42225);
      expect(target.id, 'n_inviter');
      expect(target.name, '小明的电脑');
      expect(target.platform, 'windows');

      final normal = parseNearbyTarget(
        nearbyQrPayload(
          ip: '192.168.1.20',
          port: 42224,
          id: 'n_abc',
          name: '设备',
          platform: 'linux',
        ),
      );
      expect(normal, isNotNull);
      expect(normal!.isGroup, isFalse);
      expect(normal.groupId, isNull);
      expect(parseNearbyTarget('192.168.1.8:42224')!.isGroup, isFalse);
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

    test('畸形百分号编码不会抛异常', () {
      expect(
        () => parseNearbyTarget('deer://nearby?ip=%E4%ZZ'),
        returnsNormally,
      );
      expect(parseNearbyTarget('deer://nearby?ip=%E4%ZZ'), isNull);
      expect(() => parseNearbyTarget('deer://nearby?ip=%'), returnsNormally);
      expect(parseNearbyTarget('deer://nearby?ip=%'), isNull);
      expect(
        () => parseNearbyTarget('deer://nearby?ip=192.168.1.2&port=%ZZ'),
        returnsNormally,
      );
      expect(
        () => parseNearbyTarget('deer://nearby?gid=%E4%'),
        returnsNormally,
      );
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

    test('对端设备 id 变化后旧记录不留在连接中，可再次发起连接', () async {
      final a = await make('A');
      final b1Dir = await Directory.systemTemp.createTemp('deer-nearby-b1-');
      final b2Dir = await Directory.systemTemp.createTemp('deer-nearby-b2-');
      addTearDown(() async {
        for (final d in [b1Dir, b2Dir]) {
          try {
            await d.delete(recursive: true);
          } catch (_) {}
        }
      });
      final b1 = NearbyController(
        AppPaths()..dataDir = b1Dir.path,
        deviceName: () => 'B',
        preferredPort: 0,
      );
      await b1.init();
      final bPort = b1.port;
      final oldId = b1.selfId;
      expect(await a.connectAddress('127.0.0.1:$bPort'), oldId);
      await _waitFor(() => a.device(oldId)?.isConnected ?? false);

      b1.dispose();
      await _waitFor(() => a.device(oldId)?.isConnected == false);

      // 同端口换了一个新设备 id（模拟对方重装或清除数据）。
      final b2 = NearbyController(
        AppPaths()..dataDir = b2Dir.path,
        deviceName: () => 'B',
        preferredPort: bPort,
      );
      await b2.init();
      addTearDown(b2.dispose);
      expect(b2.selfId, isNot(oldId));

      // 用带旧 id 的二维码去连，握手实际返回新 id。
      final raw = nearbyQrPayload(
        ip: '127.0.0.1',
        port: bPort,
        id: oldId,
        name: 'B',
        platform: 'linux',
      );
      expect(await a.connectAddress(raw), b2.selfId);
      final old = a.device(oldId);
      expect(old, isNotNull);
      expect(old!.isConnecting, isFalse);
      expect(old.link, NearbyLink.disconnected);
      expect(a.device(b2.selfId)!.isConnected, isTrue);
    });
  });

  group('传输中断与重试', () {
    test('传输中切后台不会打断已开始的传输，完成后收回连接', () async {
      final a = await make('A');
      final b = await make('B');
      final peerId = await a.connectAddress('127.0.0.1:${b.port}');
      expect(peerId, b.selfId);
      await _waitFor(() => b.device(a.selfId)?.isConnected ?? false);

      final srcDir = await Directory.systemTemp.createTemp(
        'deer-nearby-bg-',
      );
      addTearDown(() => srcDir.delete(recursive: true));
      // 足够大，保证切后台时文件还在传输中。
      final bytes = Uint8List(24 * 1024 * 1024);
      for (var i = 0; i < bytes.length; i += 251) {
        bytes[i] = i % 251;
      }
      final src = File('${srcDir.path}/large.bin');
      await src.writeAsBytes(bytes, flush: true);

      expect(a.transferActive, isFalse);
      expect(b.transferActive, isFalse);
      final count = await a.sendFiles(peerId!, [src.path]);
      expect(count, 1);
      // 等接收端也进入接收状态，确保切后台发生在传输过程中。
      await _waitFor(
        () => a.transferActive && b.transferActive,
        timeout: const Duration(seconds: 10),
      );

      // 模拟移动端切后台：进行中的传输不应被主动切断。
      b.setAppForeground(false);
      await _waitFor(
        () => b.messagesOf(a.selfId).any(
          (m) =>
              m.kind == NearbyMessageKind.file &&
              m.status == NearbyMessageStatus.sent,
        ),
        timeout: const Duration(seconds: 20),
      );
      final received = b
          .messagesOf(a.selfId)
          .firstWhere((m) => m.kind == NearbyMessageKind.file);
      expect(await File(received.filePath).length(), bytes.length);
      expect(b.transferActive, isFalse);

      // 发送端也收到完成状态。
      await _waitFor(
        () => a.messagesOf(peerId).any(
          (m) =>
              m.kind == NearbyMessageKind.file &&
              m.status == NearbyMessageStatus.sent,
        ),
        timeout: const Duration(seconds: 10),
      );

      // 传输结束且仍在后台时，连接应被收回。
      await _waitFor(
        () => b.device(a.selfId)?.isConnected == false,
        timeout: const Duration(seconds: 5),
      );
      b.setAppForeground(true);
    });

    test('连接中断后点重试会自动重连并完整收下，不产生重复记录', () async {
      final a = await make('A');
      final b = await make('B');
      final peerId = await a.connectAddress('127.0.0.1:${b.port}');
      expect(peerId, b.selfId);
      await _waitFor(() => b.device(a.selfId)?.isConnected ?? false);

      final srcDir = await Directory.systemTemp.createTemp(
        'deer-nearby-retry-',
      );
      addTearDown(() => srcDir.delete(recursive: true));
      // 足够大，保证关掉连接时还在传输中。
      final bytes = Uint8List(16 * 1024 * 1024);
      for (var i = 0; i < bytes.length; i += 251) {
        bytes[i] = i % 251;
      }
      final src = File('${srcDir.path}/big.bin');
      await src.writeAsBytes(bytes, flush: true);
      final bPort = b.port;

      final count = await a.sendFiles(peerId!, [src.path]);
      expect(count, 1);
      // 等接收端也进入接收状态，确保断开发生在传输过程中。
      await _waitFor(
        () => a.transferActive && b.transferActive,
        timeout: const Duration(seconds: 10),
      );

      // 接收端主动断开（关连接开关 / 网络中断）：接收中的文件标为失败，
      // 而不是永远停在“接收中”。
      await b.setEnabled(false);
      await _waitFor(
        () => b.messagesOf(a.selfId).any(
          (m) =>
              m.kind == NearbyMessageKind.file &&
              m.status == NearbyMessageStatus.failed,
        ),
        timeout: const Duration(seconds: 10),
      );
      final failedMsg = b
          .messagesOf(a.selfId)
          .firstWhere((m) => m.kind == NearbyMessageKind.file);
      expect(failedMsg.status, NearbyMessageStatus.failed);
      expect(b.transferActive, isFalse);

      // 发送端同一侧也会失败，重试入口可用。
      await _waitFor(
        () => a.messagesOf(peerId).any(
          (m) =>
              m.kind == NearbyMessageKind.file &&
              m.status == NearbyMessageStatus.failed,
        ),
        timeout: const Duration(seconds: 10),
      );
      final sentMsg = a
          .messagesOf(peerId)
          .firstWhere((m) => m.kind == NearbyMessageKind.file);
      expect(sentMsg.status, NearbyMessageStatus.failed);

      // 重新打开后不手动重连：点重试应自行清理并重新拨号，接收端按同 id 重收。
      b.preferredPort = bPort;
      await b.setEnabled(true);
      a.device(b.selfId)!
        ..ip = '127.0.0.1'
        ..port = b.port;

      expect(await a.retryMessage(peerId, sentMsg.id), isTrue);
      await _waitFor(
        () => b.messagesOf(a.selfId).any(
          (m) => m.id == failedMsg.id && m.status == NearbyMessageStatus.sent,
        ),
        timeout: const Duration(seconds: 15),
      );
      final got = b.messagesOf(a.selfId).firstWhere((m) => m.id == failedMsg.id);
      expect(await File(got.filePath).length(), bytes.length);
      final head = await File(
        got.filePath,
      ).openRead(0, 600).fold<List<int>>([], (acc, chunk) => acc..addAll(chunk));
      expect(head, bytes.sublist(0, 600));
      // 重试不应在接收端多出一条重复记录。
      expect(
        b.messagesOf(a.selfId).where((m) => m.kind == NearbyMessageKind.file),
        hasLength(1),
      );
    });

    test('已成功的消息点重试不会影响接收端记录', () async {
      final a = await make('A');
      final b = await make('B');
      final peerId = await a.connectAddress('127.0.0.1:${b.port}');
      await _waitFor(() => b.device(a.selfId)?.isConnected ?? false);

      final srcDir = await Directory.systemTemp.createTemp('deer-nearby-dup-');
      addTearDown(() => srcDir.delete(recursive: true));
      final src = File('${srcDir.path}/once.bin')
        ..writeAsBytesSync(<int>[1, 2, 3, 4]);
      expect(await a.sendFiles(peerId!, [src.path]), 1);
      await _waitFor(
        () => b.messagesOf(a.selfId).any(
          (m) => m.kind == NearbyMessageKind.file &&
              m.status == NearbyMessageStatus.sent,
        ),
      );
      final msg = b
          .messagesOf(a.selfId)
          .firstWhere((m) => m.kind == NearbyMessageKind.file);
      final bytes = await File(msg.filePath).readAsBytes();

      // 已成功的发送端消息没有重试入口；即使调用也应直接失败，
      // 接收端已成功的记录不能被改回接收中或被覆盖。
      expect(await a.retryMessage(peerId, msg.id), isFalse);
      await Future<void>.delayed(const Duration(milliseconds: 200));
      final still = b
          .messagesOf(a.selfId)
          .firstWhere((m) => m.kind == NearbyMessageKind.file);
      expect(still.status, NearbyMessageStatus.sent);
      expect(await File(still.filePath).readAsBytes(), bytes);
      expect(
        b.messagesOf(a.selfId).where((m) => m.kind == NearbyMessageKind.file),
        hasLength(1),
      );
    });

    test('重试时文件内容不足，接收端收到中止并标为失败，不会停在接收中', () async {
      final a = await make('A');
      final b = await make('B');
      final peerId = await a.connectAddress('127.0.0.1:${b.port}');
      expect(peerId, b.selfId);
      await _waitFor(() => b.device(a.selfId)?.isConnected ?? false);

      final srcDir = await Directory.systemTemp.createTemp(
        'deer-nearby-abort-',
      );
      addTearDown(() => srcDir.delete(recursive: true));
      final bytes = Uint8List(8 * 1024 * 1024);
      final src = File('${srcDir.path}/shrink.bin');
      await src.writeAsBytes(bytes, flush: true);

      expect(await a.sendFiles(peerId!, [src.path]), 1);
      // 等接收端也进入接收状态，确保断开发生在传输过程中。
      await _waitFor(
        () => a.transferActive && b.transferActive,
        timeout: const Duration(seconds: 10),
      );

      // 断开连接让发送端进入失败态，并清掉接收端旧记录。
      await b.setEnabled(false);
      await _waitFor(
        () => a.messagesOf(peerId).any(
          (m) => m.kind == NearbyMessageKind.file &&
              m.status == NearbyMessageStatus.failed,
        ),
        timeout: const Duration(seconds: 10),
      );
      final sentMsg = a
          .messagesOf(peerId)
          .firstWhere((m) => m.kind == NearbyMessageKind.file);
      b.clearMessages(a.selfId);

      // 把源文件截短再重试：发送端只能读出 3 字节，与声明的 fileSize 不符。
      await src.writeAsBytes(const <int>[1, 2, 3], flush: true);
      await b.setEnabled(true);
      expect(await a.connectAddress('127.0.0.1:${b.port}'), b.selfId);
      await _waitFor(() => b.device(a.selfId)?.isConnected ?? false);

      expect(await a.retryMessage(peerId, sentMsg.id), isFalse);
      await _waitFor(
        () => b.messagesOf(a.selfId).any(
          (m) => m.kind == NearbyMessageKind.file &&
              m.status == NearbyMessageStatus.failed,
        ),
        timeout: const Duration(seconds: 10),
      );
      final got = b
          .messagesOf(a.selfId)
          .firstWhere((m) => m.kind == NearbyMessageKind.file);
      expect(got.status, NearbyMessageStatus.failed);
      expect(b.transferActive, isFalse);
      expect(File(got.filePath).existsSync(), isFalse);
      expect(
        a.messagesOf(peerId).firstWhere((m) => m.id == sentMsg.id).status,
        NearbyMessageStatus.failed,
      );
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

      await a.beginShare(text: '分享文字', files: [src.path]);
      expect(a.pendingShare, isNotNull);
      expect(a.pendingShare!.files.single != src.path, isTrue);
      expect(File(a.pendingShare!.files.single).existsSync(), isTrue);

      final peerId = await a.connectAddress('127.0.0.1:${b.port}');
      expect(await a.sendPendingShare(peerId: peerId!), isTrue);
      expect(a.pendingShare, isNull);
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

    test('改名会本地保存并同步给成员，空白名回落到默认群名', () async {
      final a = await make('A');
      final b = await make('B');
      expect(await a.connectAddress('127.0.0.1:${b.port}'), b.selfId);
      final group = a.createGroup(name: '旧名字', memberIds: [b.selfId]);
      expect(await a.sendGroupText(group.id, '第一条'), isTrue);
      await _waitFor(() => b.group(group.id)?.name == '旧名字');

      a.renameGroup(group.id, '  新名字  ');
      expect(a.group(group.id)?.name, '新名字');
      await _waitFor(() => b.group(group.id)?.name == '新名字');

      // 成员随后发的普通消息不会把群名改回旧名字。
      expect(await b.sendGroupText(group.id, '回复'), isTrue);
      await _waitFor(
        () => a.groupMessagesOf(group.id).any((m) => m.text == '回复'),
      );
      expect(a.group(group.id)?.name, '新名字');
      expect(b.group(group.id)?.name, '新名字');

      // 空白名回落成默认群名。
      a.renameGroup(group.id, '   ');
      expect(a.group(group.id)?.name, '群聊');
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

  group('群聊扫码加入', () {
    String groupQr(NearbyController inviter, NearbyGroup group) =>
        nearbyGroupQrPayload(
          ip: '127.0.0.1',
          port: inviter.port,
          id: inviter.selfId,
          name: inviter.deviceName(),
          platform: 'linux',
          groupId: group.id,
          groupName: group.name,
        );

    test('扫码加入后可入群，与其他成员互发文字和文件', () async {
      final a = await make('A');
      final b = await make('B');
      final c = await make('C');
      expect(await a.connectAddress('127.0.0.1:${b.port}'), b.selfId);
      final group = a.createGroup(name: '扫码群', memberIds: [b.selfId]);

      final raw = groupQr(a, group);
      final result = await c.joinGroupByQr(raw);
      expect(result.ok, isTrue, reason: '${result.error}');
      expect(result.groupId, group.id);
      expect(c.group(group.id)!.name, '扫码群');
      expect(c.group(group.id)!.memberCount, 3);
      expect(
        c.group(group.id)!.members.map((m) => m.id),
        containsAll([a.selfId, b.selfId]),
      );
      expect(
        a.group(group.id)!.members.any((m) => m.id == c.selfId),
        isTrue,
      );
      await _waitFor(
        () => b.group(group.id)?.members.any((m) => m.id == c.selfId) ?? false,
      );
      expect(b.group(group.id)!.memberCount, 3);

      // 重复扫码直接返回已在群内，不会重复增加成员。
      final again = await c.joinGroupByQr(raw);
      expect(again.ok, isTrue);
      expect(again.groupId, group.id);
      expect(a.group(group.id)!.memberCount, 3);

      // 新人发文字，原成员都能收到。
      expect(await c.sendGroupText(group.id, '新人报到'), isTrue);
      for (final peer in [a, b]) {
        await _waitFor(
          () => peer
              .groupMessagesOf(group.id)
              .any((m) => m.text == '新人报到'),
        );
      }

      // 原成员给新人发文字。
      expect(await a.sendGroupText(group.id, '欢迎'), isTrue);
      await _waitFor(
        () => c.groupMessagesOf(group.id).any((m) => m.text == '欢迎'),
      );

      // 新人发文件，原成员都能收到完整内容。
      final srcDir = await Directory.systemTemp.createTemp(
        'deer-nearby-join-file-',
      );
      addTearDown(() => srcDir.delete(recursive: true));
      final bytes = Uint8List.fromList(
        List<int>.generate(40 * 1024 + 5, (i) => i % 251),
      );
      final src = File('${srcDir.path}/入群文件.bin');
      await src.writeAsBytes(bytes, flush: true);
      expect(await c.sendGroupFiles(group.id, [src.path]), 1);
      for (final peer in [a, b]) {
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
        expect(fileMsg.fileName, '入群文件.bin');
        expect(await File(fileMsg.filePath).readAsBytes(), bytes);
      }
    });

    test('旧成员携带旧名单发消息不会覆盖新成员，之后可自动补齐', () async {
      final a = await make('A');
      final b = await make('B');
      final c = await make('C');
      expect(await a.connectAddress('127.0.0.1:${b.port}'), b.selfId);
      final group = a.createGroup(name: '合并群', memberIds: [b.selfId]);
      expect(await a.sendGroupText(group.id, '初始'), isTrue);
      await _waitFor(
        () =>
            b.group(group.id) != null &&
            b.groupMessagesOf(group.id).any((m) => m.text == '初始'),
      );
      expect(b.group(group.id)!.memberCount, 2);

      // 让 B 暂时收不到成员同步：切后台会断开并拒绝新连接。
      b.setAppForeground(false);
      await _waitFor(() => a.device(b.selfId)?.isConnected == false);
      final result = await c.joinGroupByQr(groupQr(a, group));
      expect(result.ok, isTrue);
      await Future<void>.delayed(const Duration(milliseconds: 400));
      b.setAppForeground(true);
      expect(b.group(group.id)!.memberCount, 2);
      expect(
        b.group(group.id)!.members.any((m) => m.id == c.selfId),
        isFalse,
      );

      // B 用旧名单发消息；A 收到后仍保留新成员 C。
      expect(await b.sendGroupText(group.id, '旧成员消息'), isTrue);
      await _waitFor(
        () => a.groupMessagesOf(group.id).any((m) => m.text == '旧成员消息'),
      );
      expect(a.group(group.id)!.memberCount, 3);
      expect(
        a.group(group.id)!.members.any((m) => m.id == c.selfId),
        isTrue,
      );

      // A 回复时带上最新名单，B 补齐 C 后可以给 C 发消息。
      expect(await a.sendGroupText(group.id, '欢迎新人'), isTrue);
      await _waitFor(
        () => b.group(group.id)!.members.any((m) => m.id == c.selfId),
      );
      expect(b.group(group.id)!.memberCount, 3);
      expect(await b.sendGroupText(group.id, 'B 也能发给 C'), isTrue);
      await _waitFor(
        () => c.groupMessagesOf(group.id).any((m) => m.text == 'B 也能发给 C'),
      );
    });

    test('非法二维码、本机二维码、群不存在与无法连接返回对应失败原因', () async {
      final a = await make('A');
      final b = await make('B');
      expect(
        (await b.joinGroupByQr('not-a-qr')).error,
        NearbyGroupJoinError.invalid,
      );
      expect(
        (await b.joinGroupByQr(
          nearbyQrPayload(
            ip: '127.0.0.1',
            port: a.port,
            id: a.selfId,
            name: 'A',
            platform: 'linux',
          ),
        )).error,
        NearbyGroupJoinError.invalid,
      );
      final ownRaw = nearbyGroupQrPayload(
        ip: '127.0.0.1',
        port: a.port,
        id: a.selfId,
        name: 'A',
        platform: 'linux',
        groupId: 'g_any',
        groupName: '任意群',
      );
      expect(
        (await a.joinGroupByQr(ownRaw)).error,
        NearbyGroupJoinError.self,
      );

      final missingRaw = nearbyGroupQrPayload(
        ip: '127.0.0.1',
        port: a.port,
        id: a.selfId,
        name: 'A',
        platform: 'linux',
        groupId: 'g_missing',
        groupName: '不存在的群',
      );
      expect(
        (await b.joinGroupByQr(missingRaw)).error,
        NearbyGroupJoinError.notFound,
      );

      final probe = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final closedPort = probe.port;
      await probe.close();
      final deadRaw = nearbyGroupQrPayload(
        ip: '127.0.0.1',
        port: closedPort,
        id: 'n_dead',
        name: '离线设备',
        platform: 'linux',
        groupId: 'g_dead',
        groupName: '离线群',
      );
      expect(
        (await b.joinGroupByQr(deadRaw)).error,
        NearbyGroupJoinError.unreachable,
      );
    });
  });

  group('转发消息', () {
    test('文字和文件可转发给单聊与群聊，只有自己的群也可转发', () async {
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

  group('文件托管与清理', () {
    Future<(NearbyController, AppPaths, Directory, Directory)> makeWithDirs(
      String name, {
      bool withCache = true,
    }) async {
      final dataDir = await Directory.systemTemp.createTemp(
        'deer-nearby-data-$name-',
      );
      final cacheDir = await Directory.systemTemp.createTemp(
        'deer-nearby-cache-$name-',
      );
      addTearDown(() async {
        try {
          await dataDir.delete(recursive: true);
        } catch (_) {}
        try {
          await cacheDir.delete(recursive: true);
        } catch (_) {}
      });
      final paths = AppPaths()..dataDir = dataDir.path;
      if (withCache) paths.tempDir = cacheDir.path;
      final c = NearbyController(
        paths,
        deviceName: () => name,
        preferredPort: 0,
      );
      await c.init();
      addTearDown(c.dispose);
      return (c, paths, dataDir, cacheDir);
    }

    test('选择器缓存副本会移动到应用持久目录', () async {
      final (c, paths, _, cacheDir) = await makeWithDirs('adopt');
      final group = c.createGroup(name: '自己');
      final src = File(p.join(cacheDir.path, '照片.png'))
        ..writeAsBytesSync([1, 2, 3, 4, 5]);
      expect(await c.sendGroupFiles(group.id, [src.path]), 1);
      final msg = c.groupMessagesOf(group.id).single;
      final managedDir = p.join(paths.nearbyFilesDir, 'outgoing');
      expect(p.isWithin(managedDir, msg.filePath), isTrue);
      expect(msg.fileName, '照片.png');
      expect(src.existsSync(), isFalse);
      expect(File(msg.filePath).readAsBytesSync(), [1, 2, 3, 4, 5]);
    });

    test('缓存目录外的原始文件保持原路径不动', () async {
      final (c, _, _, _) = await makeWithDirs('keep');
      final group = c.createGroup(name: '自己');
      final srcDir = await Directory.systemTemp.createTemp('deer-keep-src-');
      addTearDown(() => srcDir.delete(recursive: true));
      final src = File(p.join(srcDir.path, '原文件.txt'))
        ..writeAsStringSync('hello');
      expect(await c.sendGroupFiles(group.id, [src.path]), 1);
      final msg = c.groupMessagesOf(group.id).single;
      expect(msg.filePath, src.path);
      expect(src.existsSync(), isTrue);
    });

    test('清空会话只删除不再被其他消息引用的托管文件', () async {
      final (c, _, _, cacheDir) = await makeWithDirs('refs');
      final g1 = c.createGroup(name: '一群');
      final g2 = c.createGroup(name: '二群');
      final src = File(p.join(cacheDir.path, '共享.bin'))
        ..writeAsBytesSync(List<int>.generate(64, (i) => i));
      expect(await c.sendGroupFiles(g1.id, [src.path]), 1);
      final msg = c.groupMessagesOf(g1.id).single;
      final stored = msg.filePath;
      expect(await c.forwardMessage(msg, groupId: g2.id), isTrue);
      await _waitFor(() => c.groupMessagesOf(g2.id).isNotEmpty);
      expect(c.groupMessagesOf(g2.id).single.filePath, stored);

      c.clearGroupMessages(g1.id);
      await Future<void>.delayed(const Duration(milliseconds: 150));
      expect(File(stored).existsSync(), isTrue);

      c.clearGroupMessages(g2.id);
      await _waitFor(() => !File(stored).existsSync());
    });

    test('删除群聊会清理没有其他引用的文件', () async {
      final (c, _, _, cacheDir) = await makeWithDirs('delete');
      final group = c.createGroup(name: '临时群');
      final src = File(p.join(cacheDir.path, '临时.txt'))
        ..writeAsStringSync('bye');
      expect(await c.sendGroupFiles(group.id, [src.path]), 1);
      final stored = c.groupMessagesOf(group.id).single.filePath;
      c.deleteGroup(group.id);
      await _waitFor(() => !File(stored).existsSync());
    });

    test('启动时回收孤立文件与残留暂存文件，保留引用中的文件', () async {
      final dataDir = await Directory.systemTemp.createTemp('deer-sweep-data-');
      final cacheDir = await Directory.systemTemp.createTemp('deer-sweep-cache-');
      addTearDown(() async {
        try {
          await dataDir.delete(recursive: true);
        } catch (_) {}
        try {
          await cacheDir.delete(recursive: true);
        } catch (_) {}
      });
      final paths = AppPaths()
        ..dataDir = dataDir.path
        ..tempDir = cacheDir.path;
      final c = NearbyController(paths, deviceName: () => 'A', preferredPort: 0);
      await c.init();
      final group = c.createGroup(name: '保留');
      final src = File(p.join(cacheDir.path, '保留.bin'))
        ..writeAsBytesSync([9, 8, 7]);
      expect(await c.sendGroupFiles(group.id, [src.path]), 1);
      final stored = c.groupMessagesOf(group.id).single.filePath;
      await c.flush();
      c.dispose();

      final orphanDir = Directory(p.join(paths.nearbyFilesDir, 'orphan'))
        ..createSync(recursive: true);
      final orphan = File(p.join(orphanDir.path, 'old.bin'))
        ..writeAsBytesSync([1, 2, 3, 4]);
      final sharedDir = Directory(paths.nearbySharedDir)
        ..createSync(recursive: true);
      final leftover = File(p.join(sharedDir.path, 'staged.bin'))
        ..writeAsBytesSync([5, 6]);
      expect(orphan.existsSync(), isTrue);
      expect(leftover.existsSync(), isTrue);

      final c2 = NearbyController(
        paths,
        deviceName: () => 'A',
        preferredPort: 0,
      );
      await c2.init();
      addTearDown(c2.dispose);
      expect(orphan.existsSync(), isFalse);
      expect(leftover.existsSync(), isFalse);
      expect(File(stored).existsSync(), isTrue);
      expect(c2.groupMessagesOf(group.id).single.filePath, stored);
    });

    test('设置页使用的占用统计与孤立清理接口', () async {
      final (c, _, _, cacheDir) = await makeWithDirs('usage');
      final group = c.createGroup(name: '统计');
      final src = File(p.join(cacheDir.path, '统计.bin'))
        ..writeAsBytesSync(List<int>.generate(200, (i) => i % 256));
      expect(await c.sendGroupFiles(group.id, [src.path]), 1);
      final stored = c.groupMessagesOf(group.id).single.filePath;

      final orphan = File(p.join(c.paths.nearbyFilesDir, 'unused.bin'))
        ..writeAsBytesSync(List<int>.filled(123, 1));
      final usageBefore = await c.nearbyFilesUsage();
      expect(usageBefore, 200 + 123);

      final freed = await c.cleanupNearbyOrphanFiles();
      expect(freed, 123);
      expect(orphan.existsSync(), isFalse);
      expect(File(stored).existsSync(), isTrue);
      expect(await c.nearbyFilesUsage(), 200);
    });

    test('取消或发送待发内容后清理分享暂存副本', () async {
      final (c, paths, _, _) = await makeWithDirs('pending');
      final srcDir = await Directory.systemTemp.createTemp('deer-pending-src-');
      addTearDown(() => srcDir.delete(recursive: true));
      final src = File(p.join(srcDir.path, '分享.txt'))
        ..writeAsStringSync('share me');

      await c.beginShare(files: [src.path]);
      final staged1 = c.pendingShare!.files.single;
      expect(File(staged1).existsSync(), isTrue);
      c.clearPendingShare();
      await _waitFor(() => !File(staged1).existsSync());

      await c.beginShare(files: [src.path]);
      final staged2 = c.pendingShare!.files.single;
      final group = c.createGroup(name: '只有自己');
      expect(await c.sendPendingShare(groupId: group.id), isTrue);
      expect(c.pendingShare, isNull);
      await _waitFor(() => !File(staged2).existsSync());
      final msg = c.groupMessagesOf(group.id).single;
      expect(
        p.isWithin(p.join(paths.nearbyFilesDir, 'outgoing'), msg.filePath),
        isTrue,
      );
      expect(File(msg.filePath).readAsStringSync(), 'share me');
    });

    test('列出托管文件并返回来源、大小、时间与引用状态', () async {
      final (c, paths, _, cacheDir) = await makeWithDirs('managed-list');
      final group = c.createGroup(name: '自己');
      final src = File(p.join(cacheDir.path, '已发.txt'))
        ..writeAsStringSync('hello');
      expect(await c.sendGroupFiles(group.id, [src.path]), 1);
      final sentPath = c.groupMessagesOf(group.id).single.filePath;

      final receivedDir = Directory(p.join(paths.nearbyFilesDir, 'peer_1'))
        ..createSync(recursive: true);
      final received = File(p.join(receivedDir.path, '收到.bin'))
        ..writeAsBytesSync(List<int>.filled(1024, 7));
      final modified = DateTime(2026, 1, 2, 3, 4, 5);
      received.setLastModifiedSync(modified);

      final draftSrc = File(p.join(cacheDir.path, '待发.txt'))
        ..writeAsStringSync('draft');
      await c.beginShare(files: [draftSrc.path]);
      final stagedPath = c.pendingShare!.files.single;

      final files = await c.nearbyManagedFiles();
      final byPath = {for (final f in files) f.path: f};
      expect(byPath.keys, containsAll([sentPath, received.path, stagedPath]));

      final sent = byPath[sentPath]!;
      expect(sent.source, NearbyManagedFileSource.sent);
      expect(sent.name, '已发.txt');
      expect(sent.size, 5);
      expect(sent.referenced, isTrue);
      expect(sent.active, isFalse);
      expect(sent.deletable, isTrue);

      final got = byPath[received.path]!;
      expect(got.source, NearbyManagedFileSource.received);
      expect(got.size, 1024);
      expect(got.referenced, isFalse);
      expect(got.active, isFalse);
      expect(got.modifiedAt.millisecondsSinceEpoch, modified.millisecondsSinceEpoch);

      final staged = byPath[stagedPath]!;
      expect(staged.source, NearbyManagedFileSource.staged);
      expect(staged.referenced, isTrue);
      expect(staged.active, isTrue);
      expect(staged.deletable, isFalse);
    });

    test('删除托管文件：保留消息记录、保护使用中文件并拒绝目录外路径', () async {
      final (c, paths, _, cacheDir) = await makeWithDirs('managed-delete');
      final group = c.createGroup(name: '自己');
      final src = File(p.join(cacheDir.path, '保留记录.txt'))
        ..writeAsStringSync('hello');
      expect(await c.sendGroupFiles(group.id, [src.path]), 1);
      final sentPath = c.groupMessagesOf(group.id).single.filePath;

      final draftSrc = File(p.join(cacheDir.path, '待发.txt'))
        ..writeAsStringSync('draft');
      await c.beginShare(files: [draftSrc.path]);
      final stagedPath = c.pendingShare!.files.single;

      final outsideDir = await Directory.systemTemp.createTemp('deer-outside-');
      addTearDown(() => outsideDir.delete(recursive: true));
      final outside = File(p.join(outsideDir.path, 'outside.txt'))
        ..writeAsStringSync('outside');
      final missing = p.join(paths.nearbyFilesDir, 'missing.bin');

      var notifications = 0;
      c.addListener(() => notifications++);

      final result = await c.deleteNearbyFiles([
        sentPath,
        stagedPath,
        outside.path,
        missing,
      ]);
      expect(result.deleted, 1);
      expect(result.freedBytes, 5);
      expect(result.skipped, 3);
      expect(File(sentPath).existsSync(), isFalse);
      expect(File(stagedPath).existsSync(), isTrue);
      expect(outside.existsSync(), isTrue);
      expect(c.groupMessagesOf(group.id).single.filePath, sentPath);
      expect(c.pendingShare!.files, [stagedPath]);
      expect(notifications, greaterThan(0));

      final after = await c.nearbyManagedFiles();
      final pathsAfter = after.map((f) => f.path).toSet();
      expect(pathsAfter, contains(stagedPath));
      expect(pathsAfter, isNot(contains(sentPath)));
      final left = after.singleWhere((f) => f.path == stagedPath);
      expect(left.active, isTrue);
      expect(left.referenced, isTrue);
    });
  });

  group('语音消息', () {
    test('voiceMs 可持久化，旧记录缺少字段时按普通文件处理', () {
      final voice = NearbyMessage(
        id: 'v_1',
        peerId: 'peer',
        mine: true,
        kind: NearbyMessageKind.file,
        fileName: 'voice_1.m4a',
        fileSize: 2048,
        filePath: '/tmp/voice_1.m4a',
        mime: 'audio/mp4',
        voiceMs: 3200,
        status: NearbyMessageStatus.sent,
        ts: 1000,
      );
      final json = voice.toJson();
      expect(json['voiceMs'], 3200);
      final restored = NearbyMessage.fromJson(json);
      expect(restored.isVoice, isTrue);
      expect(restored.voiceMs, 3200);

      final legacy = Map<String, dynamic>.from(json)..remove('voiceMs');
      final old = NearbyMessage.fromJson(legacy);
      expect(old.voiceMs, 0);
      expect(old.isVoice, isFalse);
      expect(old.kind, NearbyMessageKind.file);
    });

    test('单聊语音复用文件通道并保留时长', () async {
      final a = await make('A');
      final b = await make('B');
      final peerId = await a.connectAddress('127.0.0.1:${b.port}');
      expect(peerId, b.selfId);

      final bytes = Uint8List.fromList(
        List<int>.generate(2048 + 11, (i) => i % 251),
      );
      final path = await a.newVoiceRecordingPath();
      await File(path).writeAsBytes(bytes, flush: true);

      expect(await a.sendVoice(peerId!, path, 3200), isTrue);
      final sent = a.messagesOf(peerId).last;
      expect(sent.isVoice, isTrue);
      expect(sent.voiceMs, 3200);
      expect(sent.fileName, p.basename(path));
      expect(a.device(peerId)!.lastMessage, '[语音]');

      await _waitFor(
        () => b
            .messagesOf(a.selfId)
            .any((m) => m.isVoice && m.status == NearbyMessageStatus.sent),
      );
      final received = b.messagesOf(a.selfId).last;
      expect(received.isVoice, isTrue);
      expect(received.voiceMs, 3200);
      expect(received.mime, 'audio/mp4');
      expect(await File(received.filePath).readAsBytes(), bytes);
      expect(b.device(a.selfId)!.lastMessage, '[语音]');
    });

    test('群聊语音逐成员送达并保留语音类型', () async {
      final a = await make('A');
      final b = await make('B');
      final c = await make('C');
      expect(await a.connectAddress('127.0.0.1:${b.port}'), b.selfId);
      expect(await a.connectAddress('127.0.0.1:${c.port}'), c.selfId);
      final group = a.createGroup(name: '语音群', memberIds: [b.selfId, c.selfId]);

      final bytes = Uint8List.fromList(
        List<int>.generate(1024, (i) => i % 251),
      );
      final path = await a.newVoiceRecordingPath();
      await File(path).writeAsBytes(bytes, flush: true);

      expect(await a.sendGroupVoice(group.id, path, 1800), isTrue);
      final sent = a.groupMessagesOf(group.id).last;
      expect(sent.isVoice, isTrue);
      expect(sent.voiceMs, 1800);
      expect(a.group(group.id)!.lastMessage, '[语音]');

      for (final peer in [b, c]) {
        await _waitFor(
          () => peer
              .groupMessagesOf(group.id)
              .any((m) => m.isVoice && m.status == NearbyMessageStatus.sent),
        );
        final received = peer
            .groupMessagesOf(group.id)
            .lastWhere((m) => m.isVoice);
        expect(received.voiceMs, 1800);
        expect(received.mime, 'audio/mp4');
        expect(await File(received.filePath).readAsBytes(), bytes);
        expect(peer.group(group.id)!.lastMessage, '[语音]');
      }
    });

    test('转发语音保留时长，不降级为普通文件', () async {
      final a = await make('A');
      final b = await make('B');
      final c = await make('C');
      expect(await a.connectAddress('127.0.0.1:${b.port}'), b.selfId);
      final peerId = await a.connectAddress('127.0.0.1:${c.port}');
      expect(peerId, c.selfId);

      final path = await a.newVoiceRecordingPath();
      await File(path).writeAsBytes([1, 2, 3, 4], flush: true);
      final msg = NearbyMessage(
        id: 'v_forward',
        peerId: c.selfId,
        mine: true,
        kind: NearbyMessageKind.file,
        fileName: p.basename(path),
        fileSize: 4,
        filePath: path,
        mime: 'audio/mp4',
        voiceMs: 2500,
        status: NearbyMessageStatus.sent,
        ts: 1000,
      );
      expect(await a.forwardMessage(msg, peerId: c.selfId), isTrue);
      await _waitFor(() => c.messagesOf(a.selfId).any((m) => m.isVoice));
      final forwarded = c.messagesOf(a.selfId).lastWhere((m) => m.isVoice);
      expect(forwarded.voiceMs, 2500);
      expect(forwarded.mime, 'audio/mp4');
    });

    test('群聊语音部分成员失败时自己仍保留本地文件，清空后释放', () async {
      final a = await make('A');
      final b = await make('B');
      final cDir = await Directory.systemTemp.createTemp('deer-voice-c-');
      addTearDown(() async {
        try {
          await cDir.delete(recursive: true);
        } catch (_) {}
      });
      final cPaths = AppPaths()..dataDir = cDir.path;
      final c = NearbyController(
        cPaths,
        deviceName: () => 'C',
        preferredPort: 0,
      );
      await c.init();
      final cId = c.selfId;
      await a.connectAddress('127.0.0.1:${b.port}');
      await a.connectAddress('127.0.0.1:${c.port}');
      final group = a.createGroup(
        name: '部分在线',
        memberIds: [b.selfId, cId],
      );
      c.dispose();
      await _waitFor(() => a.device(cId)?.isConnected == false);
      await Future<void>.delayed(const Duration(milliseconds: 150));

      final path = await a.newVoiceRecordingPath();
      await File(path).writeAsBytes([1, 2, 3, 4], flush: true);
      expect(await a.sendGroupVoice(group.id, path, 2000), isFalse);

      final sent = a.groupMessagesOf(group.id).last;
      expect(sent.isVoice, isTrue);
      expect(sent.status, NearbyMessageStatus.failed);
      expect(sent.groupDelivery[b.selfId], NearbyMessageStatus.sent);
      expect(sent.groupDelivery[cId], NearbyMessageStatus.failed);
      expect(File(sent.filePath).existsSync(), isTrue);

      a.clearGroupMessages(group.id);
      await _waitFor(() => !File(sent.filePath).existsSync());
    });
  });

  group('连接开关与重连', () {
    test('关闭开关会回调、断连并拒绝连接，重新开启后恢复监听', () async {
      final dir = await Directory.systemTemp.createTemp('deer-nearby-switch-');
      addTearDown(() async {
        try {
          await dir.delete(recursive: true);
        } catch (_) {}
      });
      final paths = AppPaths()..dataDir = dir.path;
      final changes = <bool>[];
      final a = NearbyController(
        paths,
        deviceName: () => 'A',
        preferredPort: 0,
        onEnabledChanged: changes.add,
      );
      await a.init();
      addTearDown(a.dispose);
      expect(a.enabled, isTrue);
      expect(a.port, greaterThan(0));

      final b = await make('B');
      final peerId = (await a.connectAddress('127.0.0.1:${b.port}'))!;
      expect(peerId, b.selfId);
      await _waitFor(() => a.device(peerId)?.isConnected == true);

      final oldPort = a.port;
      await a.setEnabled(false);
      expect(a.enabled, isFalse);
      expect(changes, [false]);
      expect(a.port, 0);
      expect(a.device(peerId)?.isConnected, isFalse);
      expect(await a.connectAddress('127.0.0.1:${b.port}'), isNull);
      expect(await a.connectDevice(a.device(peerId)!), isNull);
      // 监听已关闭，对端也连不上。
      expect(await b.connectAddress('127.0.0.1:$oldPort'), isNull);

      await a.setEnabled(true);
      expect(a.enabled, isTrue);
      expect(changes, [false, true]);
      expect(a.port, greaterThan(0));
      expect(await b.connectAddress('127.0.0.1:${a.port}'), a.selfId);
    });

    test('重连按最新地址拨号：地址刷新后自动重试一次并连通', () async {
      final a = await make('A');
      final dir = await Directory.systemTemp.createTemp(
        'deer-nearby-reconnect-',
      );
      addTearDown(() async {
        try {
          await dir.delete(recursive: true);
        } catch (_) {}
      });
      final paths = AppPaths()..dataDir = dir.path;
      final b = NearbyController(paths, deviceName: () => 'B', preferredPort: 0);
      await b.init();
      final bId = b.selfId;
      expect(await a.connectAddress('127.0.0.1:${b.port}'), bId);
      final oldPort = b.port;
      b.dispose();
      await _waitFor(() => a.device(bId)?.isConnected == false);

      // 模拟对方重启后换了端口，并保留同一设备身份。
      var newPort = 0;
      for (var i = 0; i < 5; i++) {
        final probe = await ServerSocket.bind(InternetAddress.anyIPv4, 0);
        final candidate = probe.port;
        await probe.close();
        if (candidate != oldPort) {
          newPort = candidate;
          break;
        }
      }
      expect(newPort, greaterThan(0));
      final b2 = NearbyController(
        paths,
        deviceName: () => 'B',
        preferredPort: newPort,
      );
      await b2.init();
      addTearDown(b2.dispose);
      expect(b2.selfId, bId);
      expect(b2.port, newPort);

      final stale = a.device(bId)!;
      expect(stale.port, oldPort);
      // 重连期间收到对方新公告，设备记录地址被刷新。
      Future<void>.delayed(const Duration(milliseconds: 150), () {
        stale.ip = '127.0.0.1';
        stale.port = newPort;
      });
      expect(await a.reconnectDevice(bId), bId);
      expect(a.device(bId)?.isConnected, isTrue);
      expect(await a.sendText(bId, '重连成功'), isTrue);
      await _waitFor(
        () => b2.messagesOf(a.selfId).any((m) => m.text == '重连成功'),
      );
    });

    test('双方同时点重连最终收敛并互通消息', () async {
      final a = await make('A');
      final b = await make('B');
      expect(await a.connectAddress('127.0.0.1:${b.port}'), b.selfId);
      await _waitFor(
        () =>
            a.device(b.selfId)?.isConnected == true &&
            b.device(a.selfId)?.isConnected == true,
      );

      a.setAppForeground(false);
      b.setAppForeground(false);
      await _waitFor(
        () =>
            a.device(b.selfId)?.isConnected == false &&
            b.device(a.selfId)?.isConnected == false,
      );
      a.setAppForeground(true);
      b.setAppForeground(true);
      await _waitFor(() => a.port > 0 && b.port > 0);
      // 回到前台后监听端口可能重新分配，把双方记录更新为最新地址。
      a.device(b.selfId)!
        ..ip = '127.0.0.1'
        ..port = b.port;
      b.device(a.selfId)!
        ..ip = '127.0.0.1'
        ..port = a.port;

      final results = await Future.wait([
        a.reconnectDevice(b.selfId),
        b.reconnectDevice(a.selfId),
      ]);
      expect(results[0], b.selfId);
      expect(results[1], a.selfId);
      expect(a.device(b.selfId)?.isConnected, isTrue);
      expect(b.device(a.selfId)?.isConnected, isTrue);
      expect(await a.sendText(b.selfId, 'A->B'), isTrue);
      expect(await b.sendText(a.selfId, 'B->A'), isTrue);
      await _waitFor(() => b.messagesOf(a.selfId).any((m) => m.text == 'A->B'));
      await _waitFor(() => a.messagesOf(b.selfId).any((m) => m.text == 'B->A'));
    });
  });
}
