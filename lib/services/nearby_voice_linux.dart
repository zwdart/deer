import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import 'nearby_voice.dart';

/// Linux 语音播放后端：不链接 GStreamer，运行时探测系统已有播放器并以后台
/// 子进程播放。找不到任何可用播放器时 [available] 为 false，由界面直接禁用
/// 语音播放；不会弹出安装依赖提示。
class LinuxVoicePlayerBackend {
  LinuxVoicePlayerBackend({
    Map<String, String>? environment,
    this.startupGrace = const Duration(milliseconds: 400),
  }) : _environment = environment ?? Platform.environment;

  final Map<String, String> _environment;

  /// 启动后等待进程早退的时间窗口：早退且退出码非 0 视为该播放器不可用，
  /// 继续尝试下一个候选，并让调用方拿到失败原因。
  final Duration startupGrace;

  Process? _process;
  List<_ResolvedCandidate>? _resolved;
  String? _preferred;

  static final List<_CommandSpec> _specs = [
    _CommandSpec(
      'gst-launch-1.0',
      (path) => ['-q', 'playbin', 'uri=${Uri.file(path)}'],
    ),
    _CommandSpec(
      'ffplay',
      (path) => ['-nodisp', '-autoexit', '-loglevel', 'quiet', path],
    ),
    _CommandSpec('mpv', (path) => ['--no-video', '--really-quiet', path]),
  ];

  /// 系统上是否至少存在一个可执行的播放命令。
  bool get available => _resolveCandidates().isNotEmpty;

  /// 播放 [path]，返回 null 表示已开始或正常结束，返回失败原因表示启动失败。
  Future<VoicePlayFailure?> play(
    String path, {
    required void Function() onComplete,
  }) async {
    await stop();
    final candidates = _orderedCandidates();
    if (candidates.isEmpty) return VoicePlayFailure.other;

    Object? lastError;
    for (final candidate in candidates) {
      Process process;
      try {
        process = await Process.start(
          candidate.executable,
          candidate.spec.args(path),
        );
      } catch (error) {
        lastError = error;
        continue;
      }

      final stderrTail = _TailBuffer();
      final stdoutSub = process.stdout.listen((_) {});
      final stderrSub = process.stderr
          .transform(const Utf8Decoder(allowMalformed: true))
          .listen(stderrTail.add);

      _process = process;
      int? earlyCode;
      try {
        earlyCode = await process.exitCode.timeout(startupGrace);
      } on TimeoutException {
        earlyCode = null;
      }

      if (earlyCode == null) {
        // 还在播放：挂起退出监听，正常退出时通知上层清除播放状态。
        if (!identical(_process, process)) {
          await _cancelStreams(stdoutSub, stderrSub);
          return null;
        }
        _preferred = candidate.spec.name;
        unawaited(
          process.exitCode.then((_) async {
            await _cancelStreams(stdoutSub, stderrSub);
            if (!identical(_process, process)) return;
            _process = null;
            onComplete();
          }),
        );
        return null;
      }

      await _cancelStreams(stdoutSub, stderrSub);
      if (!identical(_process, process)) return null;
      _process = null;
      if (earlyCode == 0) {
        onComplete();
        return null;
      }
      if (_preferred == candidate.spec.name) _preferred = null;
      final stderrText = stderrTail.text.trim();
      lastError =
          '${candidate.spec.name} exit $earlyCode'
          '${stderrText.isEmpty ? '' : '\n$stderrText'}';
    }

    return classifyVoicePlayFailure(lastError ?? '');
  }

  /// 停止当前播放；之后的退出不再触发 [play] 的完成回调。
  Future<void> stop() async {
    final process = _process;
    if (process == null) return;
    _process = null;
    try {
      process.kill(ProcessSignal.sigterm);
    } catch (_) {
      try {
        process.kill();
      } catch (_) {}
    }
    final timer = Timer(const Duration(seconds: 1), () {
      try {
        process.kill(ProcessSignal.sigkill);
      } catch (_) {}
    });
    unawaited(
      process.exitCode.then(
        (_) => timer.cancel(),
        onError: (_) => timer.cancel(),
      ),
    );
  }

  List<_ResolvedCandidate> _resolveCandidates() {
    final cached = _resolved;
    if (cached != null) return cached;
    final rawPath = _environment['PATH'] ?? '';
    final dirs = rawPath.split(':').where((dir) => dir.isNotEmpty).toList();
    final result = <_ResolvedCandidate>[];
    for (final spec in _specs) {
      for (final dir in dirs) {
        final executable = p.join(dir, spec.name);
        if (_isExecutable(executable)) {
          result.add(_ResolvedCandidate(spec, executable));
          break;
        }
      }
    }
    return _resolved = result;
  }

  List<_ResolvedCandidate> _orderedCandidates() {
    final candidates = _resolveCandidates();
    final preferred = _preferred;
    if (preferred == null) return candidates;
    final first = candidates
        .where((candidate) => candidate.spec.name == preferred)
        .toList();
    final rest = candidates
        .where((candidate) => candidate.spec.name != preferred)
        .toList();
    return [...first, ...rest];
  }

  bool _isExecutable(String path) {
    try {
      final stat = FileStat.statSync(path);
      if (stat.type != FileSystemEntityType.file) return false;
      // POSIX 可执行位：0o111。
      return (stat.mode & 0x49) != 0;
    } catch (_) {
      return false;
    }
  }

  Future<void> _cancelStreams(
    StreamSubscription<List<int>> stdoutSub,
    StreamSubscription<String> stderrSub,
  ) async {
    await stdoutSub.cancel();
    await stderrSub.cancel();
  }
}

class _CommandSpec {
  const _CommandSpec(this.name, this.args);

  final String name;
  final List<String> Function(String path) args;
}

class _ResolvedCandidate {
  const _ResolvedCandidate(this.spec, this.executable);

  final _CommandSpec spec;
  final String executable;
}

class _TailBuffer {
  static const _limit = 2000;
  String _value = '';

  void add(String chunk) {
    _value += chunk;
    if (_value.length > _limit) {
      _value = _value.substring(_value.length - _limit);
    }
  }

  String get text => _value;
}
