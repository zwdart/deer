import 'dart:async';
import 'dart:io' show Platform;

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart';
import 'package:record/record.dart';

import 'nearby_voice_linux.dart';

/// 近聊语音录制：只做采集，不关心会话、传输与存储。
class NearbyVoiceRecorder {
  final AudioRecorder _recorder = AudioRecorder();

  static const RecordConfig _config = RecordConfig(
    encoder: AudioEncoder.aacLc,
    bitRate: 32000,
    sampleRate: 16000,
    numChannels: 1,
  );

  Future<bool> hasPermission() => _recorder.hasPermission();

  Future<void> start(String path) => _recorder.start(_config, path: path);

  Future<String?> stop() => _recorder.stop();

  Future<void> cancel() async {
    try {
      await _recorder.cancel();
    } catch (_) {}
  }

  Future<void> dispose() => _recorder.dispose();
}

/// 语音播放失败原因，用于给出更明确的提示。
enum VoicePlayFailure {
  /// 没有可用的音频输出设备（未插耳机、扬声器被禁用等）。
  noOutputDevice,

  /// 其他原因：文件损坏、格式不支持等。
  other,
}

/// 判断播放异常是否由“没有可用的音频输出设备”引起。
/// 各平台错误文案不同，Windows 还会随系统语言本地化，这里按关键词宽松匹配。
VoicePlayFailure classifyVoicePlayFailure(Object error) {
  final text = error.toString().toLowerCase();
  const hints = [
    'no audio',
    'audio device',
    'audio playback',
    'audio endpoint',
    'audio renderer',
    'output device',
    'playback device',
    '0x88890004',
    '0x8889000a',
    '0x88890010',
    '0xc00d36fa',
    '音频设备',
    '音频输出',
    '输出设备',
    '播放设备',
    '声卡',
  ];
  if (hints.any(text.contains)) return VoicePlayFailure.noOutputDevice;
  return VoicePlayFailure.other;
}

/// 近聊语音播放：全局单实例，同一时间只播一条语音。
class NearbyVoicePlayer extends ChangeNotifier {
  NearbyVoicePlayer._();

  static final NearbyVoicePlayer instance = NearbyVoicePlayer._();

  AudioPlayer? _player;
  StreamSubscription<void>? _completeSub;
  String? _playingId;
  int _seq = 0;
  final bool _linux = Platform.isLinux;
  LinuxVoicePlayerBackend? _linuxBackend;

  LinuxVoicePlayerBackend get _linuxPlayer =>
      _linuxBackend ??= LinuxVoicePlayerBackend();

  /// Linux 上取决于系统是否有可用的播放器；其他平台保持始终可用。
  bool get available => !_linux || _linuxPlayer.available;

  @visibleForTesting
  void debugSetLinuxBackend(LinuxVoicePlayerBackend? backend) {
    _linuxBackend = backend;
  }

  String? get playingId => _playingId;

  bool isPlaying(String messageId) => _playingId == messageId;

  AudioPlayer _ensurePlayer() {
    final existing = _player;
    if (existing != null) return existing;
    final player = AudioPlayer();
    _completeSub = player.onPlayerComplete.listen((_) {
      if (_playingId == null) return;
      _playingId = null;
      notifyListeners();
    });
    _player = player;
    return player;
  }

  /// 播放或停止指定消息；返回 null 表示成功（或已停止），否则返回失败原因。
  Future<VoicePlayFailure?> toggle(String messageId, String path) async {
    if (_playingId == messageId) {
      await stop();
      return null;
    }
    if (_linux) return _toggleLinux(messageId, path);
    final seq = ++_seq;
    _playingId = messageId;
    notifyListeners();
    try {
      final player = _ensurePlayer();
      await player.stop();
      if (seq != _seq) return null;
      await player.play(DeviceFileSource(path));
      return null;
    } catch (error) {
      if (kDebugMode) {
        debugPrint('[NearbyVoice] playback failed: $error');
      }
      if (seq == _seq) {
        _playingId = null;
        notifyListeners();
      }
      return classifyVoicePlayFailure(error);
    }
  }

  Future<VoicePlayFailure?> _toggleLinux(String messageId, String path) async {
    final backend = _linuxPlayer;
    if (!backend.available) return null;
    final seq = ++_seq;
    _playingId = messageId;
    notifyListeners();
    try {
      final failure = await backend.play(
        path,
        onComplete: () {
          if (seq != _seq || _playingId != messageId) return;
          _playingId = null;
          notifyListeners();
        },
      );
      if (failure != null) {
        if (seq == _seq) {
          _playingId = null;
          notifyListeners();
        }
        return failure;
      }
      return null;
    } catch (error) {
      if (kDebugMode) {
        debugPrint('[NearbyVoice] playback failed: $error');
      }
      if (seq == _seq) {
        _playingId = null;
        notifyListeners();
      }
      return classifyVoicePlayFailure(error);
    }
  }

  Future<void> stop() async {
    _seq++;
    final hadPlaying = _playingId != null;
    _playingId = null;
    if (hadPlaying) notifyListeners();
    if (_linux) {
      try {
        await _linuxBackend?.stop();
      } catch (_) {}
      return;
    }
    final player = _player;
    if (player == null) return;
    try {
      await player.stop();
    } catch (_) {}
  }

  /// 释放底层播放器；单例常驻，仅在应用退出等场景显式调用。
  Future<void> release() async {
    await stop();
    await _completeSub?.cancel();
    _completeSub = null;
    await _player?.dispose();
    _player = null;
  }
}
