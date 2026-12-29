import 'package:deer/services/nearby_voice.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('语音播放失败原因识别', () {
    test('Windows 无音频输出设备时归为 noOutputDevice', () {
      final error = PlatformException(
        code: 'WindowsAudioError',
        message: 'Failed to set source.',
        details: 'No audio playback device was found.',
      );
      expect(classifyVoicePlayFailure(error), VoicePlayFailure.noOutputDevice);
    });

    test('中文系统错误文案同样能识别', () {
      final error = PlatformException(
        code: '2',
        message: 'MediaEngine error',
        details: '找不到音频输出设备',
      );
      expect(classifyVoicePlayFailure(error), VoicePlayFailure.noOutputDevice);
    });

    test('常见音频端点 HRESULT 归为 noOutputDevice', () {
      expect(
        classifyVoicePlayFailure('0x88890004 device invalidated'),
        VoicePlayFailure.noOutputDevice,
      );
    });

    test('文件损坏或格式不支持归为 other', () {
      final error = PlatformException(
        code: 'WindowsAudioError',
        message: 'Failed to set source.',
        details: 'The byte stream type of the given URL is unsupported.',
      );
      expect(classifyVoicePlayFailure(error), VoicePlayFailure.other);
    });
  });
}
