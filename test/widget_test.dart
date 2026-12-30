import 'package:deer/core/helpers.dart';
import 'package:deer/core/models.dart';
import 'package:deer/core/settings.dart';
import 'package:deer/ui/dialogs/dialogs.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('helpers', () {
    test('share token parsing only accepts /t/<hex>', () {
      const token = '0123456789abcdef0123456789abcdef';
      expect(
        shareTokenFromUrl('http://192.168.1.2:42230/t/$token/photo.png'),
        token,
      );
      expect(
        shareTokenFromUrl('http://192.168.1.2:42230/t/not-a-token/photo.png'),
        isNull,
      );
      expect(shareTokenFromUrl('http://192.168.1.2:42230/health'), isNull);
    });

    test('sanitizes file names', () {
      expect(sanitizeFileName('../../etc/passwd'), 'passwd');
      expect(sanitizeFileName('a:b*c?.txt'), 'a_b_c_.txt');
      expect(sanitizeFileName('..'), 'file');
      expect(sanitizeFileName(''), 'file');
    });

    test('truncates by runes and appends ellipsis', () {
      expect(truncateRunes('hello', 5), 'hello');
      expect(truncateRunes('hello!', 5), 'hello…');
      expect(truncateRunes('你好世界', 2), '你好…');
    });

    test('rfc3339 timestamps round-trip with milliseconds', () {
      final time = DateTime(2026, 11, 17, 8, 9, 10, 123, 456);
      final encoded = rfc3339(time);
      expect(encoded, contains('2026-11-17T08:09:10.123456'));
      final decoded = parseTime(encoded);
      expect(decoded, isNotNull);
      expect(decoded!.millisecondsSinceEpoch, time.millisecondsSinceEpoch);
    });

    test('formatting helpers handle edge cases', () {
      expect(humanSize(0), '0 B');
      expect(humanSize(1536), '1.5 KB');
      expect(chatPreview('text', 'line\nbreak', '', false), 'line break');
      expect(chatPreview('file', '', 'a.pdf', false), '[文件] a.pdf');
      expect(chatPreview('text', 'hello', '', true), '消息已撤回');
    });

    test('new ids include a prefix and random suffix', () {
      final first = newId('m');
      final second = newId('m');
      expect(first, startsWith('m_'));
      expect(first.length, greaterThan(10));
      expect(first, isNot(second));
    });
  });

  group('Settings', () {
    test('round-trips through JSON', () {
      final defaults = Settings(downloadDir: '/downloads');
      final original = Settings(
        appearance: 'dark',
        language: 'en',
        status: Presence.busy,
        notifications: false,
        autoDownloadImages: false,
        discovery: false,
        port: 45000,
        transferPort: 45001,
        sharePort: 45002,
        downloadDir: '/downloads',
        shareDir: '/share',
        uploadDir: '/upload',
        haptics: false,
        notifyPreview: false,
      );
      final restored = Settings.fromJson(original.toJson(), defaults);
      expect(restored.appearance, 'dark');
      expect(restored.language, 'en');
      expect(restored.status, Presence.busy);
      expect(restored.notifications, isFalse);
      expect(restored.autoDownloadImages, isFalse);
      expect(restored.discovery, isFalse);
      expect(restored.port, 45000);
      expect(restored.transferPort, 45001);
      expect(restored.sharePort, 45002);
      expect(restored.shareDir, '/share');
      expect(restored.uploadDir, '/upload');
      expect(restored.haptics, isFalse);
      expect(restored.notifyPreview, isFalse);
    });

    test('fills invalid ports with defaults', () {
      final defaults = Settings(downloadDir: '/downloads');
      final restored = Settings.fromJson({
        'port': 0,
        'transferPort': 0,
        'sharePort': 0,
        'language': '',
      }, defaults);
      expect(restored.port, 42224);
      expect(restored.transferPort, 42225);
      expect(restored.sharePort, 42230);
      expect(restored.language, 'system');
    });

    test('近聊快传端口可以持久化，非法值回落默认', () {
      final defaults = Settings(downloadDir: '/downloads');
      final original = Settings(nearbyPort: 43000, nearbyDiscoveryPort: 43001);
      final restored = Settings.fromJson(original.toJson(), defaults);
      expect(restored.nearbyPort, 43000);
      expect(restored.nearbyDiscoveryPort, 43001);

      final invalid = Settings.fromJson({
        'nearbyPort': 0,
        'nearbyDiscoveryPort': 0,
      }, defaults);
      expect(invalid.nearbyPort, 42224);
      expect(invalid.nearbyDiscoveryPort, 42223);
    });

    test('近聊连接开关默认开启并可持久化关闭状态', () {
      final defaults = Settings();
      expect(defaults.nearbyEnabled, isTrue);
      final off = Settings(nearbyEnabled: false);
      final restored = Settings.fromJson(off.toJson(), defaults);
      expect(restored.nearbyEnabled, isFalse);
      final legacy = Settings.fromJson(const {}, defaults);
      expect(legacy.nearbyEnabled, isTrue);
    });
  });

  testWidgets('端口弹框的恢复默认只填值，仍需确认', (tester) async {
    String? saved;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async {
              saved = await promptText(
                context,
                title: 'port',
                initial: '45000',
                resetValue: '42224',
              );
            },
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    // 弹框里的第一个 TextButton 是「恢复默认」：只把输入框填回默认值。
    final dialogButtons = find.descendant(
      of: find.byType(AlertDialog),
      matching: find.byType(TextButton),
    );
    await tester.tap(dialogButtons.first);
    await tester.pump();
    final field = tester.widget<TextField>(find.byType(TextField));
    expect(field.controller?.text, '42224');
    expect(saved, isNull);

    await tester.tap(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(FilledButton),
      ),
    );
    await tester.pumpAndSettle();
    expect(saved, '42224');
  });

  group('models', () {
    test('Message preview and wire JSON omit local paths', () {
      final message = Message(
        id: 'm_1',
        convId: 'u_bob',
        senderId: 'u_alice',
        kind: MessageKind.file,
        file: FileMeta(
          name: 'photo.png',
          size: 123,
          mime: 'image/png',
          path: '/private/photo.png',
          token: 't_1',
        ),
        sentAt: DateTime(2026, 1, 2, 3, 4),
      );
      expect(message.preview, '[文件] photo.png');
      final wire = message.wireJson();
      expect(wire['file'], isNot(contains('path')));
      final stored = message.toJson(includePath: true);
      expect(stored['file']['path'], '/private/photo.png');
    });

    test('Peer display name prefers alias and exposes addresses', () {
      final peer = Peer(
        id: 'u_bob',
        name: 'Bob',
        alias: 'Bobby',
        ip: '192.168.1.10',
        port: 42224,
        transferPort: 42225,
        connected: true,
        status: Presence.online,
      );
      expect(peer.displayName, 'Bobby');
      expect(peer.addr, '192.168.1.10:42224');
      expect(peer.transferAddr, '192.168.1.10:42225');
      expect(peer.available, isTrue);
    });
  });
}
