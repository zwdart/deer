import 'dart:io';

import 'package:deer/services/nearby_voice.dart';
import 'package:deer/services/nearby_voice_linux.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('Linux 语音播放后端', skip: !Platform.isLinux ? 'Linux only' : null, () {
    late Directory tempDir;

    setUp(() {
      tempDir = Directory.systemTemp.createTempSync('deer-voice-linux-');
    });

    tearDown(() {
      if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
    });

    String writeScript(String name, String body) {
      final bin = Directory('${tempDir.path}/bin')..createSync();
      final file = File('${bin.path}/$name')
        ..writeAsStringSync('#!/bin/sh\n$body\n');
      Process.runSync('chmod', ['+x', file.path]);
      return bin.path;
    }

    test('PATH 中没有播放器时不可用', () {
      final empty = Directory('${tempDir.path}/empty')..createSync();
      final backend = LinuxVoicePlayerBackend(
        environment: {'PATH': empty.path},
      );
      expect(backend.available, isFalse);
    });

    test('发现系统中已有的 ffplay 时可用', () {
      final path = writeScript('ffplay', 'exit 0');
      final backend = LinuxVoicePlayerBackend(environment: {'PATH': path});
      expect(backend.available, isTrue);
    });

    test('播放器正常退出会触发完成回调', () async {
      final path = writeScript('ffplay', 'exit 0');
      final backend = LinuxVoicePlayerBackend(
        environment: {'PATH': path},
        startupGrace: const Duration(milliseconds: 100),
      );
      var completed = 0;
      final failure = await backend.play(
        '/tmp/voice.m4a',
        onComplete: () => completed++,
      );
      expect(failure, isNull);
      expect(completed, 1);
    });

    test('首选播放器失败时回退到下一个候选', () async {
      final path = writeScript('gst-launch-1.0', 'exit 1');
      writeScript('ffplay', 'exit 0');
      final backend = LinuxVoicePlayerBackend(
        environment: {'PATH': path},
        startupGrace: const Duration(milliseconds: 100),
      );
      var completed = 0;
      final failure = await backend.play(
        '/tmp/voice.m4a',
        onComplete: () => completed++,
      );
      expect(failure, isNull);
      expect(completed, 1);
    });

    test('播放器缺少音频输出设备时返回对应失败原因', () async {
      final path = writeScript(
        'gst-launch-1.0',
        'echo "Could not open audio device for playback." >&2; exit 1',
      );
      final backend = LinuxVoicePlayerBackend(
        environment: {'PATH': path},
        startupGrace: const Duration(milliseconds: 100),
      );
      final failure = await backend.play('/tmp/voice.m4a', onComplete: () {});
      expect(failure, VoicePlayFailure.noOutputDevice);
    });

    test('停止播放会终止进程且不触发完成回调', () async {
      final path = writeScript('ffplay', 'exec sleep 5');
      final backend = LinuxVoicePlayerBackend(
        environment: {'PATH': path},
        startupGrace: const Duration(milliseconds: 80),
      );
      addTearDown(backend.stop);
      var completed = 0;
      final failure = await backend.play(
        '/tmp/voice.m4a',
        onComplete: () => completed++,
      );
      expect(failure, isNull);
      expect(backend.available, isTrue);
      await backend.stop();
      await Future<void>.delayed(const Duration(milliseconds: 80));
      expect(completed, 0);
    });
  });
}
