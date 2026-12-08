import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../theme.dart';

/// 启动首帧的品牌画面：图标和字标直接画出来，停留片刻后整层淡出。
/// 图标不依赖动画计时出现——桌面端窗口在显示前也会出帧，若用淡入，
/// 动画可能在不可见的窗口里播完，等窗口出现时只剩主界面。
class LaunchIntro extends StatefulWidget {
  final Widget child;

  /// 桌面端传入窗口显示信号：窗口隐藏期间只渲染不推进停留计时。
  /// 为 null 时（移动端）首帧直接开始停留。
  final ValueListenable<bool>? windowShown;

  const LaunchIntro({super.key, required this.child, this.windowShown});

  @override
  State<LaunchIntro> createState() => _LaunchIntroState();
}

class _LaunchIntroState extends State<LaunchIntro>
    with TickerProviderStateMixin {
  // 大型 App 的启动品牌页一般覆盖冷启动初始化耗时，约 1~1.5s；
  // 超过 2s 会被感知为「启动慢」，这里取 1.2s 停留 + 0.32s 淡出。
  static const _holdAnimated = Duration(milliseconds: 1200);
  static const _holdStatic = Duration(milliseconds: 800);
  static const _fadeDuration = Duration(milliseconds: 320);

  late final AnimationController _settle = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 360),
  );
  late final AnimationController _fade = AnimationController(
    vsync: this,
    duration: _fadeDuration,
  );

  late final Animation<double> _scale = Tween<double>(begin: 0.96, end: 1)
      .animate(CurvedAnimation(parent: _settle, curve: Curves.easeOutCubic));

  bool _armed = false;
  bool _revealed = false;
  bool _reducedMotion = false;
  bool _done = false;
  Timer? _fallback;
  Timer? _hold;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_armed) return;
    _armed = true;
    _reducedMotion = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final signal = widget.windowShown;
    if (signal == null || signal.value) {
      _reveal();
    } else {
      signal.addListener(_onWindowShown);
      // 桌面端显示窗口失败也要放出主界面，避免遮罩一直盖着。
      _fallback = Timer(const Duration(milliseconds: 1500), _reveal);
    }
  }

  void _onWindowShown() => _reveal();

  /// 窗口第一次真正可见：开始停留计时，到时淡出。
  void _reveal() {
    if (_revealed) return;
    _revealed = true;
    _fallback?.cancel();
    _fallback = null;
    widget.windowShown?.removeListener(_onWindowShown);
    if (!_reducedMotion) _settle.forward();
    _hold = Timer(
      _reducedMotion ? _holdStatic : _holdAnimated,
      _startFade,
    );
  }

  void _startFade() {
    if (!mounted) return;
    if (_reducedMotion) {
      setState(() => _done = true);
      return;
    }
    _fade.forward().whenComplete(() {
      if (mounted) setState(() => _done = true);
    });
  }

  @override
  void dispose() {
    _fallback?.cancel();
    _hold?.cancel();
    widget.windowShown?.removeListener(_onWindowShown);
    _settle.dispose();
    _fade.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_done) return widget.child;
    final c = appColors(context);
    return Stack(
      fit: StackFit.expand,
      children: [
        widget.child,
        AbsorbPointer(
          child: AnimatedBuilder(
            animation: Listenable.merge([_settle, _fade]),
            builder: (context, _) => Opacity(
              opacity: 1 - _fade.value,
              child: ColoredBox(
                color: c.background,
                child: Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Transform.scale(
                        scale: _reducedMotion ? 1 : _scale.value,
                        child: Stack(
                          alignment: Alignment.center,
                          children: [
                            Container(
                              width: 148,
                              height: 148,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                gradient: RadialGradient(
                                  colors: [
                                    c.accent.withValues(alpha: 0.12),
                                    c.accent.withValues(alpha: 0),
                                  ],
                                ),
                              ),
                            ),
                            ClipRRect(
                              borderRadius: BorderRadius.circular(18),
                              child: Image.asset(
                                'assets/icon.png',
                                width: 72,
                                height: 72,
                                fit: BoxFit.cover,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 18),
                      Text(
                        'deer',
                        style: TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 2.4,
                          color: c.text.withValues(alpha: 0.82),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
