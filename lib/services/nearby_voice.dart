import 'dart:async';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart';
import 'package:record/record.dart';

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

/// 近聊语音播放：全局单实例，同一时间只播一条语音。
class NearbyVoicePlayer extends ChangeNotifier {
  NearbyVoicePlayer._();

  static final NearbyVoicePlayer instance = NearbyVoicePlayer._();

  AudioPlayer? _player;
  StreamSubscription<void>? _completeSub;
  String? _playingId;
  int _seq = 0;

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

  /// 播放或停止指定消息；返回 false 表示播放失败（文件损坏等）。
  Future<bool> toggle(String messageId, String path) async {
    if (_playingId == messageId) {
      await stop();
      return true;
    }
    final seq = ++_seq;
    _playingId = messageId;
    notifyListeners();
    try {
      final player = _ensurePlayer();
      await player.stop();
      if (seq != _seq) return true;
      await player.play(DeviceFileSource(path));
      return true;
    } catch (_) {
      if (seq == _seq) {
        _playingId = null;
        notifyListeners();
      }
      return false;
    }
  }

  Future<void> stop() async {
    _seq++;
    final hadPlaying = _playingId != null;
    _playingId = null;
    if (hadPlaying) notifyListeners();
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
