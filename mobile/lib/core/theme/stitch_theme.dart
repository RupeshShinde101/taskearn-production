import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/material.dart';

bool get _stitchRunningInTestBinding {
  final bindingName = WidgetsBinding.instance.runtimeType.toString();
  return bindingName.contains('TestWidgetsFlutterBinding');
}

/// Public helper so animated Stitch painters/widgets never hang widget tests.
bool get stitchIsTestBinding => _stitchRunningInTestBinding;

/// Refined Cobalt design tokens extracted from Stitch reference designs.
class StitchColors {
  StitchColors._();

  // Brand Cobalt & Sky
  static const Color primary = Color(0xFF0046B8);
  static const Color primaryContainer = Color(0xFF1A73E8);
  static const Color brandCobalt = Color(0xFF0864F5);
  static const Color brandSky = Color(0xFF3B82F6);
  static const Color brandCyan = Color(0xFF79B8FF);
  static const Color secondary = Color(0xFF005AB4);
  static const Color secondaryContainer = Color(0xFFDBEAFE);

  // Surfaces & Backgrounds
  static const Color canvas = Color(0xFFF4F7FB);
  static const Color surfaceLowest = Color(0xFFFFFFFF);
  static const Color surfaceLow = Color(0xFFEDF3FC);
  static const Color surfaceContainer = Color(0xFFE3ECFA);
  static const Color surfaceHigh = Color(0xFFDBEAFE);
  static const Color surfaceHighest = Color(0xFFBFDBFE);

  // Text & Borders
  static const Color onSurface = Color(0xFF0F172A);
  static const Color onSurfaceVariant = Color(0xFF475569);
  static const Color onSurfaceMuted = Color(0xFF94A3B8);
  static const Color outline = Color(0xFF64748B);
  static const Color outlineVariant = Color(0xFFDDE6F3);

  // Semantic & Pastel Accents
  static const Color accentMint = Color(0xFFDDF7ED);
  static const Color accentMintInk = Color(0xFF00633C);
  static const Color accentPeach = Color(0xFFFFF0DF);
  static const Color accentPeachInk = Color(0xFF855300);
  static const Color accentPink = Color(0xFFFCE7F3);
  static const Color accentPinkInk = Color(0xFF9D174D);
  static const Color accentLavender = Color(0xFFEDE9FE);
  static const Color accentLavenderInk = Color(0xFF5B21B6);
  static const Color accentCyan = Color(0xFFDFF5FF);
  static const Color accentCyanInk = Color(0xFF005AB4);

  static const Color error = Color(0xFFDC2626);
  static const Color errorContainer = Color(0xFFFFDAD6);
  static const Color onErrorContainer = Color(0xFF93000B);

  static const LinearGradient cobaltGradient = LinearGradient(
    colors: [primary, primaryContainer],
    begin: Alignment.centerLeft,
    end: Alignment.centerRight,
  );

  static const LinearGradient cobaltHeaderGradient = LinearGradient(
    colors: [primary, secondary],
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
  );

  static List<BoxShadow> get softCardShadow => [
        BoxShadow(
          color: brandCobalt.withValues(alpha: 0.08),
          blurRadius: 22,
          offset: const Offset(0, 6),
        ),
        BoxShadow(
          color: const Color(0xFF101B3C).withValues(alpha: 0.05),
          blurRadius: 3,
          offset: const Offset(0, 1),
        ),
      ];

  static List<BoxShadow> get sheetShadow => [
        BoxShadow(
          color: onSurface.withValues(alpha: 0.26),
          blurRadius: 48,
          offset: const Offset(0, 20),
        ),
        BoxShadow(
          color: brandCobalt.withValues(alpha: 0.12),
          blurRadius: 16,
          offset: const Offset(0, 4),
        ),
      ];
}

/// Refined Cobalt city-map radial canvas backdrop used across primary screens.
class StitchMapCanvasBackground extends StatelessWidget {
  final Widget child;
  final bool showMapLines;

  const StitchMapCanvasBackground({
    super.key,
    required this.child,
    this.showMapLines = true,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: const BoxDecoration(
        color: StitchColors.canvas,
      ),
      child: Stack(
        children: [
          Positioned.fill(
            child: IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: RadialGradient(
                    center: const Alignment(0.7, -0.84),
                    radius: 0.96,
                    colors: [
                      StitchColors.primary.withValues(alpha: 0.11),
                      Colors.transparent,
                    ],
                  ),
                ),
              ),
            ),
          ),
          Positioned.fill(
            child: IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: RadialGradient(
                    center: const Alignment(-0.76, -0.10),
                    radius: 0.90,
                    colors: [
                      StitchColors.primaryContainer.withValues(alpha: 0.07),
                      Colors.transparent,
                    ],
                  ),
                ),
              ),
            ),
          ),
          if (showMapLines)
            const Positioned.fill(
              child: IgnorePointer(
                child: RepaintBoundary(
                  child: CustomPaint(
                    painter: _StitchContourLinesPainter(),
                  ),
                ),
              ),
            ),
          child,
        ],
      ),
    );
  }
}

class _StitchContourLinesPainter extends CustomPainter {
  const _StitchContourLinesPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = StitchColors.brandCobalt.withValues(alpha: 0.055)
      ..strokeWidth = 1.4
      ..style = PaintingStyle.stroke;

    final w = size.width;
    final h = size.height;

    void curve(List<Offset> pts) {
      if (pts.length < 3) return;
      final path = Path()..moveTo(pts[0].dx, pts[0].dy);
      for (int i = 1; i + 1 < pts.length; i += 2) {
        path.quadraticBezierTo(pts[i].dx, pts[i].dy, pts[i + 1].dx, pts[i + 1].dy);
      }
      canvas.drawPath(path, paint);
    }

    curve([
      Offset(-20, h * 0.12),
      Offset(w * 0.28, h * 0.08),
      Offset(w * 0.56, h * 0.14),
      Offset(w * 0.85, h * 0.17),
      Offset(w + 20, h * 0.11),
    ]);
    curve([
      Offset(-20, h * 0.32),
      Offset(w * 0.33, h * 0.36),
      Offset(w * 0.64, h * 0.29),
      Offset(w * 0.88, h * 0.26),
      Offset(w + 20, h * 0.33),
    ]);
    curve([
      Offset(-20, h * 0.53),
      Offset(w * 0.24, h * 0.49),
      Offset(w * 0.54, h * 0.55),
      Offset(w * 0.84, h * 0.58),
      Offset(w + 20, h * 0.51),
    ]);
    curve([
      Offset(-20, h * 0.76),
      Offset(w * 0.36, h * 0.80),
      Offset(w * 0.67, h * 0.73),
      Offset(w * 0.90, h * 0.71),
      Offset(w + 20, h * 0.77),
    ]);

    curve([
      Offset(w * 0.21, -20),
      Offset(w * 0.14, h * 0.20),
      Offset(w * 0.24, h * 0.41),
      Offset(w * 0.28, h * 0.68),
      Offset(w * 0.18, h + 10),
    ]);
    curve([
      Offset(w * 0.55, -20),
      Offset(w * 0.63, h * 0.18),
      Offset(w * 0.51, h * 0.43),
      Offset(w * 0.48, h * 0.71),
      Offset(w * 0.59, h + 10),
    ]);
    curve([
      Offset(w * 0.85, -20),
      Offset(w * 0.78, h * 0.24),
      Offset(w * 0.88, h * 0.48),
      Offset(w * 0.92, h * 0.74),
      Offset(w * 0.82, h + 10),
    ]);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

/// Gentle vertical bobbing (+ optional subtle zoom & tilt) matching Stitch CSS `heroBob`.
class StitchHeroBob extends StatefulWidget {
  final Widget child;
  final double offset;
  final double scaleEnd;
  final double rotateDegEnd;
  final Duration duration;
  final Duration delay;

  const StitchHeroBob({
    super.key,
    required this.child,
    this.offset = 4.5,
    this.scaleEnd = 1.0,
    this.rotateDegEnd = 0.0,
    this.duration = const Duration(milliseconds: 4500),
    this.delay = Duration.zero,
  });

  @override
  State<StitchHeroBob> createState() => _StitchHeroBobState();
}

class _StitchHeroBobState extends State<StitchHeroBob>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;
  late final Animation<double> _anim;
  Timer? _delayTimer;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(vsync: this, duration: widget.duration);
    if (!_stitchRunningInTestBinding) {
      if (widget.delay == Duration.zero) {
        _ctrl.repeat(reverse: true);
      } else {
        _delayTimer = Timer(widget.delay, () {
          if (mounted) _ctrl.repeat(reverse: true);
        });
      }
    }
    _anim = CurvedAnimation(parent: _ctrl, curve: Curves.easeInOut);
  }

  @override
  void dispose() {
    _delayTimer?.cancel();
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_stitchRunningInTestBinding ||
        (MediaQuery.maybeDisableAnimationsOf(context) ?? false)) {
      return widget.child;
    }
    return AnimatedBuilder(
      animation: _anim,
      builder: (_, child) {
        final t = _anim.value;
        final scale = 1.0 + (widget.scaleEnd - 1.0) * t;
        final angleRad = (widget.rotateDegEnd * t) * math.pi / 180.0;
        return Transform(
          alignment: Alignment.center,
          transform: Matrix4.identity()
            ..translateByDouble(0.0, -widget.offset * t, 0.0, 1.0)
            ..rotateZ(angleRad)
            ..scaleByDouble(scale, scale, 1.0, 1.0),
          child: child,
        );
      },
      child: widget.child,
    );
  }
}

/// Diagonal translucent light sweep matching Stitch CSS `cardSheen` keyframes.
class StitchCardSheen extends StatefulWidget {
  final Duration duration;

  const StitchCardSheen({
    super.key,
    this.duration = const Duration(milliseconds: 2800),
  });

  @override
  State<StitchCardSheen> createState() => _StitchCardSheenState();
}

class _StitchCardSheenState extends State<StitchCardSheen>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(vsync: this, duration: widget.duration);
    if (!_stitchRunningInTestBinding) {
      _ctrl.repeat();
    }
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_stitchRunningInTestBinding ||
        (MediaQuery.maybeDisableAnimationsOf(context) ?? false)) {
      return const SizedBox.shrink();
    }
    return IgnorePointer(
      child: LayoutBuilder(
        builder: (_, constraints) {
          final w = constraints.maxWidth > 0 ? constraints.maxWidth : 340.0;
          return AnimatedBuilder(
            animation: _ctrl,
            builder: (_, __) {
              final t = _ctrl.value;
              if (t > 0.45) return const SizedBox.shrink();
              final p = Curves.easeInOut.transform(t / 0.45);
              final x = -115.0 + (w + 220.0) * p;
              final opacity = t < 0.15
                  ? (t / 0.15) * 0.55
                  : (1.0 - (t - 0.15) / 0.30).clamp(0.0, 1.0) * 0.55;
              return Stack(
                children: [
                  Positioned(
                    top: -20,
                    bottom: -20,
                    left: x,
                    width: 96,
                    child: Transform(
                      alignment: Alignment.center,
                      transform: Matrix4.skewX(-0.32),
                      child: Opacity(
                        opacity: opacity,
                        child: const DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              colors: [
                                Colors.transparent,
                                Color(0xB3FFFFFF),
                                Colors.transparent,
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              );
            },
          );
        },
      ),
    );
  }
}

/// Pulsing live status dot matching Stitch CSS `statusDotPulse`.
class StitchPulsingDot extends StatefulWidget {
  final Color color;
  final double size;

  const StitchPulsingDot({
    super.key,
    this.color = const Color(0xFF059669),
    this.size = 6.0,
  });

  @override
  State<StitchPulsingDot> createState() => _StitchPulsingDotState();
}

class _StitchPulsingDotState extends State<StitchPulsingDot>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;
  late final Animation<double> _anim;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 750),
    );
    if (!_stitchRunningInTestBinding) {
      _ctrl.repeat(reverse: true);
    }
    _anim = CurvedAnimation(parent: _ctrl, curve: Curves.easeInOut);
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final dot = Container(
      width: widget.size,
      height: widget.size,
      decoration: BoxDecoration(
        color: widget.color,
        shape: BoxShape.circle,
      ),
    );
    if (_stitchRunningInTestBinding ||
        (MediaQuery.maybeDisableAnimationsOf(context) ?? false)) {
      return dot;
    }
    return AnimatedBuilder(
      animation: _anim,
      builder: (_, child) {
        final t = _anim.value;
        return Opacity(
          opacity: 1.0 - (0.4 * t),
          child: Transform.scale(
            scale: 1.0 + (0.4 * t),
            child: child,
          ),
        );
      },
      child: dot,
    );
  }
}

/// Soft pulsing radial aura matching Stitch CSS `glowPulse`.
class StitchGlowPulse extends StatefulWidget {
  final Color color;
  final double size;

  const StitchGlowPulse({
    super.key,
    this.color = StitchColors.brandCyan,
    this.size = 86,
  });

  @override
  State<StitchGlowPulse> createState() => _StitchGlowPulseState();
}

class _StitchGlowPulseState extends State<StitchGlowPulse>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;
  late final Animation<double> _anim;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 900),
    );
    if (!_stitchRunningInTestBinding) {
      _ctrl.repeat(reverse: true);
    }
    _anim = CurvedAnimation(parent: _ctrl, curve: Curves.easeInOut);
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    Widget circle(double opacity, double scale) {
      return Transform.scale(
        scale: scale,
        child: Container(
          width: widget.size,
          height: widget.size,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            gradient: RadialGradient(
              colors: [
                widget.color.withValues(alpha: 0.42 * opacity),
                widget.color.withValues(alpha: 0.0),
              ],
            ),
          ),
        ),
      );
    }

    if (_stitchRunningInTestBinding ||
        (MediaQuery.maybeDisableAnimationsOf(context) ?? false)) {
      return circle(0.65, 1.0);
    }
    return AnimatedBuilder(
      animation: _anim,
      builder: (_, __) {
        final t = _anim.value;
        return circle(0.45 + 0.45 * t, 0.90 + 0.28 * t);
      },
    );
  }
}

/// Expanding concentric sonar ring matching Stitch CSS `walletRing`.
class StitchExpandingRing extends StatefulWidget {
  final Color color;
  final double size;

  const StitchExpandingRing({
    super.key,
    this.color = StitchColors.primaryContainer,
    this.size = 80,
  });

  @override
  State<StitchExpandingRing> createState() => _StitchExpandingRingState();
}

class _StitchExpandingRingState extends State<StitchExpandingRing>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;
  late final Animation<double> _anim;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1800),
    );
    if (!_stitchRunningInTestBinding) {
      _ctrl.repeat();
    }
    _anim = CurvedAnimation(
      parent: _ctrl,
      curve: const Cubic(0.22, 1.0, 0.36, 1.0),
    );
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_stitchRunningInTestBinding ||
        (MediaQuery.maybeDisableAnimationsOf(context) ?? false)) {
      return Container(
        width: widget.size,
        height: widget.size,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          border: Border.all(
            color: widget.color.withValues(alpha: 0.28),
            width: 2,
          ),
        ),
      );
    }
    return AnimatedBuilder(
      animation: _anim,
      builder: (_, __) {
        final t = _anim.value;
        final fade = t < 0.8 ? 0.65 * (1.0 - (t / 0.8)) : 0.0;
        final scale = 0.75 + (0.67 * t);
        return Transform.scale(
          scale: scale,
          child: Opacity(
            opacity: fade.clamp(0.0, 1.0),
            child: Container(
              width: widget.size,
              height: widget.size,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(
                  color: widget.color.withValues(alpha: 0.45),
                  width: 2,
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// Twinkling 4-point star matching Stitch CSS `sparklePop` keyframes.
class StitchTwinkleSparkle extends StatefulWidget {
  final Color color;
  final double size;
  final Duration delay;

  const StitchTwinkleSparkle({
    super.key,
    required this.color,
    this.size = 16,
    this.delay = Duration.zero,
  });

  @override
  State<StitchTwinkleSparkle> createState() => _StitchTwinkleSparkleState();
}

class _StitchTwinkleSparkleState extends State<StitchTwinkleSparkle>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;
  late final Animation<double> _anim;
  Timer? _delayTimer;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 700),
    );
    if (!_stitchRunningInTestBinding) {
      if (widget.delay == Duration.zero) {
        _ctrl.repeat(reverse: true);
      } else {
        _delayTimer = Timer(widget.delay, () {
          if (mounted) _ctrl.repeat(reverse: true);
        });
      }
    }
    _anim = CurvedAnimation(parent: _ctrl, curve: Curves.easeInOut);
  }

  @override
  void dispose() {
    _delayTimer?.cancel();
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final star = CustomPaint(
      size: Size.square(widget.size),
      painter: _StitchSparklePainter(widget.color),
    );
    if (_stitchRunningInTestBinding ||
        (MediaQuery.maybeDisableAnimationsOf(context) ?? false)) {
      return Opacity(opacity: 0.85, child: star);
    }
    return AnimatedBuilder(
      animation: _anim,
      builder: (_, child) {
        final t = _anim.value;
        return Opacity(
          opacity: 0.4 + 0.6 * t,
          child: Transform(
            alignment: Alignment.center,
            transform: Matrix4.identity()
              ..rotateZ((18.0 * t) * math.pi / 180.0)
              ..scaleByDouble(0.7 + 0.5 * t, 0.7 + 0.5 * t, 1.0, 1.0),
            child: child,
          ),
        );
      },
      child: star,
    );
  }
}

class _StitchSparklePainter extends CustomPainter {
  final Color color;

  const _StitchSparklePainter(this.color);

  @override
  void paint(Canvas canvas, Size size) {
    final sx = size.width / 16.0;
    final sy = size.height / 16.0;
    final path = Path()
      ..moveTo(8 * sx, 0)
      ..lineTo(9.8 * sx, 6.2 * sy)
      ..lineTo(16 * sx, 8 * sy)
      ..lineTo(9.8 * sx, 9.8 * sy)
      ..lineTo(8 * sx, 16 * sy)
      ..lineTo(6.2 * sx, 9.8 * sy)
      ..lineTo(0, 8 * sy)
      ..lineTo(6.2 * sx, 6.2 * sy)
      ..close();
    canvas.drawPath(path, Paint()..color = color);
  }

  @override
  bool shouldRepaint(covariant _StitchSparklePainter oldDelegate) =>
      oldDelegate.color != color;
}


/// Periodic friendly waving hand animation matching Stitch `waveHand` keyframes.
class StitchWaveEmoji extends StatefulWidget {
  final String emoji;
  final double fontSize;
  final bool useStitchAsset;

  const StitchWaveEmoji({
    super.key,
    this.emoji = '👋',
    this.fontSize = 24,
    this.useStitchAsset = false,
  });

  @override
  State<StitchWaveEmoji> createState() => _StitchWaveEmojiState();
}

class _StitchWaveEmojiState extends State<StitchWaveEmoji>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2800),
    );
    if (!_stitchRunningInTestBinding) {
      _ctrl.repeat();
    }
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  Widget _buildHand() {
    if (!widget.useStitchAsset) {
      return Text(widget.emoji, style: TextStyle(fontSize: widget.fontSize));
    }
    return Image.asset(
      'assets/images/stitch/wave_hand.png',
      width: widget.fontSize + 8,
      height: widget.fontSize + 8,
      fit: BoxFit.contain,
      errorBuilder: (_, __, ___) =>
          Text(widget.emoji, style: TextStyle(fontSize: widget.fontSize)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final hand = _buildHand();
    if (_stitchRunningInTestBinding ||
        (MediaQuery.maybeDisableAnimationsOf(context) ?? false)) {
      return hand;
    }
    return AnimatedBuilder(
      animation: _ctrl,
      builder: (_, child) {
        final t = _ctrl.value;
        double deg = 0;
        if (t < 0.12) {
          deg = 16 * (t / 0.12);
        } else if (t < 0.24) {
          deg = 16 - 26 * ((t - 0.12) / 0.12);
        } else if (t < 0.36) {
          deg = -10 + 24 * ((t - 0.24) / 0.12);
        } else if (t < 0.48) {
          deg = 14 - 20 * ((t - 0.36) / 0.12);
        } else if (t < 0.60) {
          deg = -6 + 6 * ((t - 0.48) / 0.12);
        }
        return Transform.rotate(
          angle: deg * math.pi / 180,
          alignment: const Alignment(0.45, 0.55),
          child: child,
        );
      },
      child: hand,
    );
  }
}

/// Smooth entrance transition matching Stitch `fadeSlideUp` (240ms cubic-bezier(0.16,1,0.3,1)).
class StitchFadeSlideIn extends StatefulWidget {
  final Widget child;
  final Duration delay;
  final double dy;

  const StitchFadeSlideIn({
    super.key,
    required this.child,
    this.delay = Duration.zero,
    this.dy = 8,
  });

  @override
  State<StitchFadeSlideIn> createState() => _StitchFadeSlideInState();
}

class _StitchFadeSlideInState extends State<StitchFadeSlideIn>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;
  late final Animation<double> _opacity;
  late final Animation<Offset> _slide;
  Timer? _delayTimer;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 240),
    );
    final curved = CurvedAnimation(
      parent: _ctrl,
      curve: const Cubic(0.16, 1.0, 0.3, 1.0),
    );
    _opacity = curved;
    _slide = Tween<Offset>(
      begin: Offset(0, widget.dy),
      end: Offset.zero,
    ).animate(curved);

    if (_stitchRunningInTestBinding) {
      _ctrl.value = 1.0;
    } else if (widget.delay == Duration.zero) {
      _ctrl.forward();
    } else {
      _delayTimer = Timer(widget.delay, () {
        if (mounted) _ctrl.forward();
      });
    }
  }

  @override
  void dispose() {
    _delayTimer?.cancel();
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_stitchRunningInTestBinding ||
        (MediaQuery.maybeDisableAnimationsOf(context) ?? false)) {
      return widget.child;
    }
    return AnimatedBuilder(
      animation: _ctrl,
      builder: (_, child) => Opacity(
        opacity: _opacity.value,
        child: Transform.translate(
          offset: _slide.value,
          child: child,
        ),
      ),
      child: widget.child,
    );
  }
}

/// Interactive active-press scale wrapper matching Tailwind `active:scale-[0.97]`.
class StitchPressScale extends StatefulWidget {
  final Widget child;
  final VoidCallback? onTap;
  final double pressedScale;
  final BorderRadius? borderRadius;

  const StitchPressScale({
    super.key,
    required this.child,
    this.onTap,
    this.pressedScale = 0.97,
    this.borderRadius,
  });

  @override
  State<StitchPressScale> createState() => _StitchPressScaleState();
}

class _StitchPressScaleState extends State<StitchPressScale> {
  bool _down = false;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: (_) => setState(() => _down = true),
      onTapUp: (_) => setState(() => _down = false),
      onTapCancel: () => setState(() => _down = false),
      onTap: widget.onTap,
      child: AnimatedScale(
        scale: _down ? widget.pressedScale : 1.0,
        duration: const Duration(milliseconds: 120),
        curve: const Cubic(0.2, 0.0, 0.0, 1.0),
        child: widget.child,
      ),
    );
  }
}

/// Crisp gold star vector matching Stitch SVGs in Home, Partner Stores & Profile.
class StitchStarIcon extends StatelessWidget {
  final double size;

  const StitchStarIcon({super.key, this.size = 16});

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      size: Size.square(size),
      painter: const _StitchStarPainter(),
    );
  }
}

class _StitchStarPainter extends CustomPainter {
  const _StitchStarPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final sx = size.width / 20.0;
    final sy = size.height / 20.0;
    final path = Path()
      ..moveTo(10 * sx, 1.8 * sy)
      ..lineTo(12.45 * sx, 6.76 * sy)
      ..lineTo(17.92 * sx, 7.56 * sy)
      ..lineTo(13.96 * sx, 11.42 * sy)
      ..lineTo(14.9 * sx, 16.87 * sy)
      ..lineTo(10 * sx, 14.3 * sy)
      ..lineTo(5.1 * sx, 16.87 * sy)
      ..lineTo(6.04 * sx, 11.42 * sy)
      ..lineTo(2.08 * sx, 7.56 * sy)
      ..lineTo(7.55 * sx, 6.76 * sy)
      ..close();

    canvas.drawPath(path, Paint()..color = const Color(0xFFFBBF24));
    canvas.drawPath(
      path,
      Paint()
        ..color = const Color(0xFFD97706)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.0 * sx
        ..strokeJoin = StrokeJoin.round,
    );
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

/// Crisp Stitch 4-point lightning bolt icon matching `workmate4u_home_refined_cobalt`.
class StitchBoltIcon extends StatelessWidget {
  final double size;

  const StitchBoltIcon({super.key, this.size = 16});

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      size: Size.square(size),
      painter: const _StitchBoltPainter(),
    );
  }
}

class _StitchBoltPainter extends CustomPainter {
  const _StitchBoltPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final sx = size.width / 20.0;
    final sy = size.height / 20.0;
    final path = Path()
      ..moveTo(11.5 * sx, 2 * sy)
      ..lineTo(4.5 * sx, 11 * sy)
      ..lineTo(10 * sx, 11 * sy)
      ..lineTo(8.5 * sx, 18 * sy)
      ..lineTo(15.5 * sx, 9 * sy)
      ..lineTo(10 * sx, 9 * sy)
      ..close();
    canvas.drawPath(path, Paint()..color = const Color(0xFFFBBF24));
    canvas.drawPath(
      path,
      Paint()
        ..color = const Color(0xFFD97706)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.0 * sx
        ..strokeJoin = StrokeJoin.round,
    );
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

/// Exact 9 multi-color SVG vector icons from Stitch `workmate4u_home_refined_cobalt`.
class StitchPopularCategoryVector extends StatelessWidget {
  final String categoryId;
  final Color badgeBg;
  final double badgeSize;

  const StitchPopularCategoryVector({
    super.key,
    required this.categoryId,
    required this.badgeBg,
    this.badgeSize = 48,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: badgeSize,
      height: badgeSize,
      decoration: BoxDecoration(
        color: badgeBg,
        shape: BoxShape.circle,
      ),
      alignment: Alignment.center,
      child: CustomPaint(
        size: Size.square(badgeSize * 0.68),
        painter: _PopularCategoryVectorPainter(categoryId),
      ),
    );
  }
}

class _PopularCategoryVectorPainter extends CustomPainter {
  final String categoryId;

  const _PopularCategoryVectorPainter(this.categoryId);

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width / 40.0;
    canvas.save();
    canvas.scale(s, s);

    switch (categoryId) {
      case 'delivery':
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            const Rect.fromLTWH(4, 13, 21, 14),
            const Radius.circular(2.5),
          ),
          Paint()..color = const Color(0xFF16A34A),
        );
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            const Rect.fromLTWH(4, 13, 21, 5),
            const Radius.circular(2.0),
          ),
          Paint()..color = const Color(0xFF22C55E),
        );
        final cab = Path()
          ..moveTo(25, 17)
          ..lineTo(32.5, 17)
          ..lineTo(36, 22)
          ..lineTo(36, 27)
          ..lineTo(25, 27)
          ..close();
        canvas.drawPath(cab, Paint()..color = const Color(0xFFEF4444));
        final glass = Path()
          ..moveTo(26.5, 18.5)
          ..lineTo(31.8, 18.5)
          ..lineTo(34.2, 22)
          ..lineTo(26.5, 22)
          ..close();
        canvas.drawPath(glass, Paint()..color = const Color(0xFFBAE6FD));
        for (final cx in [11.5, 30.0]) {
          canvas.drawCircle(
            Offset(cx, 28.5),
            3.5,
            Paint()..color = const Color(0xFF1E293B),
          );
          canvas.drawCircle(
            Offset(cx, 28.5),
            1.5,
            Paint()..color = const Color(0xFFCBD5E1),
          );
        }
        break;

      case 'cleaning':
        canvas.drawLine(
          const Offset(30.5, 7.5),
          const Offset(19.5, 18.5),
          Paint()
            ..color = const Color(0xFF92400E)
            ..strokeWidth = 2.6
            ..strokeCap = StrokeCap.round,
        );
        canvas.drawLine(
          const Offset(30.5, 7.5),
          const Offset(20.0, 18.0),
          Paint()
            ..color = const Color(0xFFB45309)
            ..strokeWidth = 1.2
            ..strokeCap = StrokeCap.round,
        );
        final bristles = Path()
          ..moveTo(16.5, 17.5)
          ..lineTo(22.5, 23.5)
          ..lineTo(13.5, 33.5)
          ..lineTo(6.5, 26.5)
          ..close();
        canvas.drawPath(bristles, Paint()..color = const Color(0xFFFBBF24));
        final shine = Path()
          ..moveTo(16.5, 17.5)
          ..lineTo(19.5, 20.5)
          ..lineTo(10, 30)
          ..lineTo(6.5, 26.5)
          ..close();
        canvas.drawPath(
          shine,
          Paint()..color = const Color(0xFFFDE68A).withValues(alpha: 0.65),
        );
        canvas.drawLine(
          const Offset(16, 17),
          const Offset(23, 24),
          Paint()
            ..color = const Color(0xFFDC2626)
            ..strokeWidth = 2.8
            ..strokeCap = StrokeCap.round,
        );
        final grain = Paint()
          ..color = const Color(0xFFD97706)
          ..strokeWidth = 1.2
          ..strokeCap = StrokeCap.round;
        canvas.drawLine(const Offset(14.5, 21.5), const Offset(9.5, 27.5), grain);
        canvas.drawLine(const Offset(17, 24), const Offset(11.5, 30), grain);
        canvas.drawLine(const Offset(19.5, 25.5), const Offset(13.5, 32), grain);
        break;

      case 'repair':
        final wrench = Path()
          ..moveTo(27.8, 9.2)
          ..cubicTo(25.1, 7.6, 21.6, 8.0, 19.4, 10.2)
          ..cubicTo(17.6, 12.0, 17.1, 14.6, 17.9, 16.9)
          ..lineTo(9.4, 25.4)
          ..cubicTo(8.2, 26.6, 8.2, 28.6, 9.4, 29.8)
          ..lineTo(10.2, 30.6)
          ..cubicTo(11.4, 31.8, 13.4, 31.8, 14.6, 30.6)
          ..lineTo(23.1, 22.1)
          ..cubicTo(25.4, 22.9, 28.0, 22.4, 29.8, 20.6)
          ..cubicTo(32.0, 18.4, 32.4, 14.9, 30.8, 12.2)
          ..lineTo(26.9, 16.1)
          ..lineTo(23.9, 13.1)
          ..close();
        canvas.drawPath(wrench, Paint()..color = StitchColors.brandCobalt);
        canvas.drawLine(
          const Offset(11.2, 27.6),
          const Offset(19.5, 19.3),
          Paint()
            ..color = const Color(0xFF93C5FD)
            ..strokeWidth = 1.8
            ..strokeCap = StrokeCap.round,
        );
        canvas.drawCircle(
          const Offset(12, 28),
          1.4,
          Paint()..color = Colors.white,
        );
        break;

      case 'groceries':
        canvas.drawCircle(
            const Offset(17, 14), 3.5, Paint()..color = const Color(0xFF16A34A));
        canvas.drawCircle(
            const Offset(23, 13.5), 3.5, Paint()..color = const Color(0xFFF97316));
        canvas.drawCircle(
            const Offset(27, 15.5), 2.8, Paint()..color = const Color(0xFFEF4444));
        final basketFill = Path()
          ..moveTo(12.5, 15)
          ..lineTo(32, 15)
          ..lineTo(29.5, 24.5)
          ..lineTo(13.8, 24.5)
          ..close();
        canvas.drawPath(
          basketFill,
          Paint()..color = const Color(0xFF318BFF).withValues(alpha: 0.22),
        );
        final cartWire = Path()
          ..moveTo(6, 10)
          ..lineTo(10, 10)
          ..lineTo(13.5, 24.5)
          ..lineTo(29.5, 24.5)
          ..lineTo(32.5, 15)
          ..lineTo(11.5, 15);
        canvas.drawPath(
          cartWire,
          Paint()
            ..color = const Color(0xFF334155)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2.2
            ..strokeCap = StrokeCap.round
            ..strokeJoin = StrokeJoin.round,
        );
        canvas.drawCircle(
            const Offset(15, 29.5), 2.5, Paint()..color = const Color(0xFF1E293B));
        canvas.drawCircle(
            const Offset(28, 29.5), 2.5, Paint()..color = const Color(0xFF1E293B));
        break;

      case 'cooking':
        canvas.save();
        canvas.translate(24, 24.5);
        canvas.rotate(28 * math.pi / 180);
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            const Rect.fromLTWH(0, 0, 11, 3.5),
            const Radius.circular(1.75),
          ),
          Paint()..color = const Color(0xFF475569),
        );
        canvas.restore();
        canvas.drawCircle(
            const Offset(17.5, 19.5), 10.5, Paint()..color = const Color(0xFF1E293B));
        canvas.drawCircle(
            const Offset(17.5, 19.5), 8.2, Paint()..color = const Color(0xFF334155));
        final eggWhite = Path()
          ..moveTo(13, 18.5)
          ..cubicTo(13, 15.8, 15.4, 14, 18, 14.5)
          ..cubicTo(20.8, 15, 22.5, 17.5, 22, 20.2)
          ..cubicTo(21.5, 22.8, 18.8, 24.2, 16, 23.5)
          ..cubicTo(13.6, 22.9, 13, 20.8, 13, 18.5)
          ..close();
        canvas.drawPath(eggWhite, Paint()..color = Colors.white);
        canvas.drawCircle(
            const Offset(17.8, 19.2), 3.2, Paint()..color = const Color(0xFFF59E0B));
        canvas.drawCircle(
            const Offset(16.8, 18.2), 1.0, Paint()..color = const Color(0xFFFDE68A));
        break;

      case 'laundry':
        final shirt = Path()
          ..moveTo(14, 9)
          ..lineTo(8, 13)
          ..lineTo(10.5, 18.5)
          ..lineTo(13.5, 17)
          ..lineTo(13.5, 30)
          ..lineTo(26.5, 30)
          ..lineTo(26.5, 17)
          ..lineTo(29.5, 18.5)
          ..lineTo(32, 13)
          ..lineTo(26, 9)
          ..cubicTo(24.5, 11.2, 22.4, 12.2, 20, 12.2)
          ..cubicTo(17.6, 12.2, 15.5, 11.2, 14, 9)
          ..close();
        canvas.drawPath(shirt, Paint()..color = const Color(0xFF318BFF));
        final collar = Path()
          ..moveTo(15, 9.8)
          ..cubicTo(16.4, 11.6, 18.1, 12.4, 20, 12.4)
          ..cubicTo(21.9, 12.4, 23.6, 11.6, 25, 9.8);
        canvas.drawPath(
          collar,
          Paint()
            ..color = Colors.white
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.6
            ..strokeCap = StrokeCap.round,
        );
        canvas.drawCircle(
            const Offset(29.5, 9.5), 2.2, Paint()..color = const Color(0xFFBAE6FD));
        canvas.drawCircle(
          const Offset(29.5, 9.5),
          2.2,
          Paint()
            ..color = StitchColors.brandCobalt
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.0,
        );
        canvas.drawCircle(const Offset(33, 13), 1.4, Paint()..color = Colors.white);
        canvas.drawCircle(
          const Offset(33, 13),
          1.4,
          Paint()
            ..color = StitchColors.brandCobalt
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.0,
        );
        break;

      case 'gardening':
        final pot = Path()
          ..moveTo(11, 26)
          ..lineTo(29, 26)
          ..lineTo(27, 33)
          ..lineTo(13, 33)
          ..close();
        canvas.drawPath(pot, Paint()..color = const Color(0xFFD97706));
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            const Rect.fromLTWH(9.5, 23.5, 21, 3.5),
            const Radius.circular(1.5),
          ),
          Paint()..color = const Color(0xFFF59E0B),
        );
        canvas.drawLine(
          const Offset(20, 23.5),
          const Offset(20, 14),
          Paint()
            ..color = const Color(0xFF15803D)
            ..strokeWidth = 2.4
            ..strokeCap = StrokeCap.round,
        );
        final leftLeaf = Path()
          ..moveTo(20, 17)
          ..cubicTo(14, 17, 11.5, 13, 12, 9.5)
          ..cubicTo(15.8, 9.2, 19.5, 11.8, 20, 17)
          ..close();
        canvas.drawPath(leftLeaf, Paint()..color = const Color(0xFF22C55E));
        final rightLeaf = Path()
          ..moveTo(20, 15.5)
          ..cubicTo(26, 15.5, 28.5, 11.5, 28, 8)
          ..cubicTo(24.2, 7.7, 20.5, 10.3, 20, 15.5)
          ..close();
        canvas.drawPath(rightLeaf, Paint()..color = const Color(0xFF16A34A));
        break;

      case 'shopping':
        final h1 = Path()
          ..moveTo(12, 13)
          ..lineTo(12, 11)
          ..cubicTo(12, 9, 13.8, 7.5, 16, 7.5)
          ..cubicTo(18.2, 7.5, 20, 9, 20, 11)
          ..lineTo(20, 13);
        canvas.drawPath(
          h1,
          Paint()
            ..color = const Color(0xFF0D9488)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2.0
            ..strokeCap = StrokeCap.round,
        );
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            const Rect.fromLTWH(8.5, 13, 15, 17),
            const Radius.circular(2.5),
          ),
          Paint()..color = const Color(0xFF14B8A6),
        );
        final h2 = Path()
          ..moveTo(20, 16)
          ..lineTo(20, 14)
          ..cubicTo(20, 12.2, 21.6, 10.8, 23.5, 10.8)
          ..cubicTo(25.4, 10.8, 27, 12.2, 27, 14)
          ..lineTo(27, 16);
        canvas.drawPath(
          h2,
          Paint()
            ..color = const Color(0xFFDB2777)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2.0
            ..strokeCap = StrokeCap.round,
        );
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            const Rect.fromLTWH(16.5, 16, 15, 16),
            const Radius.circular(2.5),
          ),
          Paint()..color = const Color(0xFFEC4899),
        );
        canvas.drawCircle(const Offset(21, 20), 1.2, Paint()..color = Colors.white);
        canvas.drawCircle(const Offset(27, 20), 1.2, Paint()..color = Colors.white);
        break;

      case 'electrician':
      default:
        final bolt = Path()
          ..moveTo(22.5, 6)
          ..lineTo(11, 21.5)
          ..lineTo(19.5, 21.5)
          ..lineTo(17.5, 34)
          ..lineTo(29, 18.5)
          ..lineTo(20.5, 18.5)
          ..close();
        canvas.drawPath(bolt, Paint()..color = const Color(0xFFF59E0B));
        canvas.drawPath(
          bolt,
          Paint()
            ..color = const Color(0xFFD97706)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.4
            ..strokeJoin = StrokeJoin.round,
        );
        final inner = Path()
          ..moveTo(21, 9.5)
          ..lineTo(14, 19.5)
          ..lineTo(19.5, 19.5)
          ..close();
        canvas.drawPath(inner, Paint()..color = const Color(0xFFFDE68A));
        break;
    }

    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _PopularCategoryVectorPainter oldDelegate) =>
      oldDelegate.categoryId != categoryId;
}

/// Striped Cobalt & white storefront with bushes & gold location pin matching `workmate4u_partner_stores`.
class StitchStorefrontIllustration extends StatelessWidget {
  final double width;
  final double height;

  const StitchStorefrontIllustration({
    super.key,
    this.width = 112,
    this.height = 96,
  });

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      size: Size(width, height),
      painter: const _StitchStorefrontPainter(),
    );
  }
}

class _StitchStorefrontPainter extends CustomPainter {
  const _StitchStorefrontPainter();

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 130.0, size.height / 115.0);

    canvas.drawOval(
      Rect.fromCenter(center: const Offset(66, 103), width: 92, height: 14),
      Paint()..color = StitchColors.brandCobalt.withValues(alpha: 0.12),
    );

    // Bushes
    canvas.drawCircle(
        const Offset(22, 91), 9, Paint()..color = const Color(0xFF16A34A));
    canvas.drawCircle(
        const Offset(15, 94), 6, Paint()..color = const Color(0xFF22C55E));
    canvas.drawCircle(
        const Offset(109, 90), 9, Paint()..color = const Color(0xFF16A34A));
    canvas.drawCircle(
        const Offset(115, 94), 6, Paint()..color = const Color(0xFF22C55E));

    // Body
    final body = RRect.fromRectAndRadius(
      const Rect.fromLTWH(26, 46, 78, 52),
      const Radius.circular(6),
    );
    canvas.drawRRect(body, Paint()..color = Colors.white);
    canvas.drawRRect(
      body,
      Paint()
        ..color = StitchColors.outlineVariant
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5,
    );

    // Left Window
    final win = RRect.fromRectAndRadius(
      const Rect.fromLTWH(34, 60, 28, 22),
      const Radius.circular(3),
    );
    canvas.drawRRect(win, Paint()..color = const Color(0xFFDBEAFE));
    canvas.drawRRect(
      win,
      Paint()
        ..color = const Color(0xFF79B8FF)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2,
    );
    final shine = Paint()
      ..color = Colors.white.withValues(alpha: 0.7)
      ..strokeWidth = 2.0
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(const Offset(38, 64), const Offset(48, 76), shine);
    canvas.drawLine(const Offset(44, 64), const Offset(52, 74), shine);

    // Right Door
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        const Rect.fromLTWH(70, 60, 24, 38),
        const Radius.circular(3),
      ),
      Paint()..color = StitchColors.primaryContainer,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        const Rect.fromLTWH(74, 64, 16, 16),
        const Radius.circular(2),
      ),
      Paint()..color = const Color(0xFFBAE6FD),
    );
    canvas.drawCircle(
        const Offset(90, 83), 1.5, Paint()..color = Colors.white);

    // Striped Awning
    final awning = Path()
      ..moveTo(18, 46)
      ..lineTo(26, 26)
      ..lineTo(104, 26)
      ..lineTo(112, 46)
      ..close();
    canvas.drawPath(awning, Paint()..color = StitchColors.primary);

    for (final poly in [
      const [Offset(33, 26), Offset(46, 26), Offset(41, 46), Offset(26, 46)],
      const [Offset(59, 26), Offset(71, 26), Offset(71, 46), Offset(59, 46)],
      const [Offset(84, 26), Offset(97, 26), Offset(104, 46), Offset(89, 46)],
    ]) {
      canvas.drawPath(
        Path()..addPolygon(poly, true),
        Paint()..color = Colors.white,
      );
    }

    // Scallops
    final scallops = [
      (25.0, StitchColors.primary),
      (38.0, Colors.white),
      (52.0, StitchColors.primaryContainer),
      (65.0, Colors.white),
      (78.0, StitchColors.primaryContainer),
      (91.0, Colors.white),
      (105.0, StitchColors.primary),
    ];
    for (final s in scallops) {
      canvas.drawCircle(Offset(s.$1, 46), 7, Paint()..color = s.$2);
    }

    // Signboard
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        const Rect.fromLTWH(42, 15, 46, 11),
        const Radius.circular(4),
      ),
      Paint()..color = StitchColors.primaryContainer,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        const Rect.fromLTWH(49, 19, 32, 3),
        const Radius.circular(1.5),
      ),
      Paint()..color = Colors.white.withValues(alpha: 0.9),
    );

    // Gold Location Pin (translated +26, +62)
    canvas.save();
    canvas.translate(26, 62);
    final pin = Path()
      ..moveTo(16, 0)
      ..cubicTo(8.82, 0, 3, 5.82, 3, 13)
      ..cubicTo(3, 22.75, 16, 36, 16, 36)
      ..cubicTo(16, 36, 29, 22.75, 29, 13)
      ..cubicTo(29, 5.82, 23.18, 0, 16, 0)
      ..close();
    canvas.drawPath(pin, Paint()..color = const Color(0xFFF59E0B));
    canvas.drawPath(
      pin,
      Paint()
        ..color = Colors.white
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.0,
    );
    canvas.drawCircle(const Offset(16, 13), 5, Paint()..color = Colors.white);
    canvas.restore();

    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

/// Crisp city skyline silhouette backdrop used in `workmate4u_my_tasks` Completed empty card.
class StitchCitySkylineSilhouette extends StatelessWidget {
  final double height;
  final Color color;

  const StitchCitySkylineSilhouette({
    super.key,
    this.height = 96,
    this.color = const Color(0x73E3ECFA),
  });

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      size: Size(double.infinity, height),
      painter: _StitchSkylineSilhouettePainter(color),
    );
  }
}

class _StitchSkylineSilhouettePainter extends CustomPainter {
  final Color color;

  const _StitchSkylineSilhouettePainter(this.color);

  @override
  void paint(Canvas canvas, Size size) {
    final sx = size.width / 320.0;
    final sy = size.height / 90.0;
    final paint = Paint()..color = color;
    for (final rect in const [
      Rect.fromLTWH(24, 56, 20, 34),
      Rect.fromLTWH(44, 38, 22, 52),
      Rect.fromLTWH(74, 48, 22, 42),
      Rect.fromLTWH(96, 64, 16, 26),
      Rect.fromLTWH(208, 60, 20, 30),
      Rect.fromLTWH(228, 40, 24, 50),
      Rect.fromLTWH(260, 52, 26, 38),
    ]) {
      canvas.drawRect(
        Rect.fromLTWH(
          rect.left * sx,
          rect.top * sy,
          rect.width * sx,
          rect.height * sy,
        ),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _StitchSkylineSilhouettePainter oldDelegate) =>
      oldDelegate.color != color;
}

/// Animated vector clipboard (+ radar ring, pulsing checklist, `+` badge, or
/// completed skyline/motion streaks/check-draw/spinning clock) matching `workmate4u_my_tasks`.
class StitchClipboardIllustration extends StatefulWidget {
  final bool completedVariant;
  final double size;

  const StitchClipboardIllustration({
    super.key,
    this.completedVariant = false,
    this.size = 128,
  });

  @override
  State<StitchClipboardIllustration> createState() =>
      _StitchClipboardIllustrationState();
}

class _StitchClipboardIllustrationState
    extends State<StitchClipboardIllustration> with TickerProviderStateMixin {
  late final AnimationController _loopCtrl; // 2400ms continuous clock
  late final AnimationController _bobCtrl; // 1800ms halo / radar / bob / badge

  @override
  void initState() {
    super.initState();
    _loopCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2400),
    );
    _bobCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1800),
    );
    if (!_stitchRunningInTestBinding) {
      _loopCtrl.repeat();
      _bobCtrl.repeat();
    }
  }

  @override
  void dispose() {
    _loopCtrl.dispose();
    _bobCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final disabled = _stitchRunningInTestBinding ||
        (MediaQuery.maybeDisableAnimationsOf(context) ?? false);
    final w = widget.completedVariant ? widget.size * (140 / 128) : widget.size;
    final h = widget.size * 0.92;

    if (disabled) {
      return SizedBox(
        width: w,
        height: h,
        child: CustomPaint(
          size: Size(w, h),
          painter: _StitchClipboardPainter(
            completedVariant: widget.completedVariant,
            bobPhase: 0.0,
            spinPhase: 0.0,
            animate: false,
          ),
        ),
      );
    }

    return SizedBox(
      width: w,
      height: h,
      child: AnimatedBuilder(
        animation: Listenable.merge([_bobCtrl, _loopCtrl]),
        builder: (_, __) {
          return CustomPaint(
            size: Size(w, h),
            painter: _StitchClipboardPainter(
              completedVariant: widget.completedVariant,
              bobPhase: _bobCtrl.value,
              spinPhase: _loopCtrl.value,
              animate: true,
            ),
          );
        },
      ),
    );
  }
}

class _StitchClipboardPainter extends CustomPainter {
  final bool completedVariant;
  final double bobPhase;
  final double spinPhase;
  final bool animate;

  const _StitchClipboardPainter({
    required this.completedVariant,
    required this.bobPhase,
    required this.spinPhase,
    required this.animate,
  });

  double _tri(double phase) =>
      phase <= 0.5 ? (phase * 2.0) : (2.0 - phase * 2.0);

  double _wave(double phase, double offset) =>
      0.5 - 0.5 * math.cos(2 * math.pi * ((phase + offset) % 1.0));

  @override
  void paint(Canvas canvas, Size size) {
    final bobT = animate ? Curves.easeInOut.transform(_tri(bobPhase)) : 0.0;
    final haloT = animate ? Curves.easeInOut.transform(_tri(bobPhase)) : 0.35;
    final badgeT =
        animate ? Curves.easeInOut.transform(_wave(bobPhase, 0.12)) : 0.0;

    // Soft pulsing halo behind the clipboard
    final haloCenter = Offset(size.width * 0.5, size.height * 0.52);
    final haloRadius = size.width * (0.34 + 0.07 * haloT);
    canvas.drawCircle(
      haloCenter,
      haloRadius,
      Paint()
        ..color = StitchColors.surfaceLow
            .withValues(alpha: animate ? (0.55 + 0.35 * haloT) : 0.65)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 10),
    );

    canvas.save();
    // Gentle floatBob (-8px, 1.02x scale) anchored around center
    if (animate) {
      final scale = 1.0 + 0.02 * bobT;
      canvas.translate(size.width / 2, size.height / 2 - (6.0 * bobT));
      canvas.scale(scale, scale);
      canvas.translate(-size.width / 2, -size.height / 2);
    }

    if (completedVariant) {
      canvas.scale(size.width / 140.0, size.height / 128.0);

      // Animated motion accent streaks (motionStreak)
      final streakT =
          animate ? Curves.easeInOut.transform(_wave(bobPhase, 0.0)) : 0.5;
      final motion = Paint()
        ..color = StitchColors.primaryContainer
            .withValues(alpha: animate ? (0.45 + 0.55 * streakT) : 0.85)
        ..strokeWidth = 2.6
        ..strokeCap = StrokeCap.round;
      canvas.save();
      canvas.translate(animate ? -5.0 * streakT : 0.0, 0.0);
      canvas.drawLine(const Offset(18, 48), const Offset(28, 53), motion);
      canvas.drawLine(const Offset(16, 60), const Offset(27, 60), motion);
      canvas.drawLine(const Offset(20, 71), const Offset(29, 66), motion);
      canvas.restore();

      // Clipboard Body
      final body = RRect.fromRectAndRadius(
        const Rect.fromLTWH(34, 20, 70, 86),
        const Radius.circular(14),
      );
      canvas.drawRRect(body, Paint()..color = Colors.white);
      canvas.drawRRect(
        body,
        Paint()
          ..color = StitchColors.primaryContainer
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3.2,
      );

      // Clip
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          const Rect.fromLTWH(52, 12, 34, 15),
          const Radius.circular(7.5),
        ),
        Paint()..color = StitchColors.primary,
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          const Rect.fromLTWH(62, 17.5, 14, 4),
          const Radius.circular(2),
        ),
        Paint()..color = Colors.white.withValues(alpha: 0.85),
      );

      // Animated checkmarks + breathing bars
      const rows = [
        (47.0, 30.0, Color(0xFF93C5FD), 0.0),
        (63.0, 24.0, StitchColors.surfaceHighest, 0.16),
        (79.0, 18.0, StitchColors.surfaceHigh, 0.32),
      ];
      for (final row in rows) {
        final y = row.$1;
        final wT = animate ? _wave(bobPhase, row.$4) : 1.0;
        final drawCycle = animate ? ((bobPhase + row.$4) % 1.0) : 0.6;
        final drawProgress = drawCycle < 0.35
            ? (drawCycle / 0.35)
            : drawCycle <= 0.80
                ? 1.0
                : (1.0 - (drawCycle - 0.80) / 0.20);
        final checkAlpha = 0.4 + 0.6 * drawProgress;
        final checkPath = Path()
          ..moveTo(47, y + 2)
          ..lineTo(50, y + 5)
          ..lineTo(56, y - 1);
        final metric = checkPath.computeMetrics().first;
        final partial = metric.extractPath(0, metric.length * drawProgress);
        canvas.drawPath(
          partial,
          Paint()
            ..color = StitchColors.primaryContainer.withValues(alpha: checkAlpha)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2.4
            ..strokeCap = StrokeCap.round
            ..strokeJoin = StrokeJoin.round,
        );
        final barWidth = row.$2 * (animate ? (1.0 + 0.08 * wT) : 1.0);
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(62, y, barWidth, 4.5),
            const Radius.circular(2.25),
          ),
          Paint()
            ..color = row.$3.withValues(alpha: animate ? (0.75 + 0.25 * wT) : 1.0),
        );
      }

      // Bouncing Cobalt Clock Badge + spinning minute hand
      canvas.save();
      if (animate) {
        final bScale = 1.0 + 0.08 * badgeT;
        canvas.translate(100, 94 - (5.0 * badgeT));
        canvas.scale(bScale, bScale);
        canvas.translate(-100, -94);
      }
      canvas.drawCircle(
          const Offset(100, 94), 19, Paint()..color = StitchColors.primary);
      canvas.drawCircle(
        const Offset(100, 94),
        19,
        Paint()
          ..color = Colors.white
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3.5,
      );
      canvas.drawLine(
        const Offset(100, 94),
        const Offset(107, 97.5),
        Paint()
          ..color = const Color(0xFF93C5FD)
          ..strokeWidth = 2.4
          ..strokeCap = StrokeCap.round,
      );
      final minuteAngle = (animate ? spinPhase : 0.0) * 2 * math.pi - math.pi / 2;
      canvas.drawLine(
        const Offset(100, 94),
        Offset(100 + 11 * math.cos(minuteAngle), 94 + 11 * math.sin(minuteAngle)),
        Paint()
          ..color = Colors.white
          ..strokeWidth = 2.6
          ..strokeCap = StrokeCap.round,
      );
      canvas.drawCircle(
          const Offset(100, 94), 2.0, Paint()..color = Colors.white);
      canvas.restore();
    } else {
      canvas.scale(size.width / 128.0, size.height / 128.0);

      // Pulsing Radar Ring (radarRing)
      if (animate) {
        final rT = Curves.easeOut.transform(bobPhase);
        final rAlpha = bobPhase < 0.80 ? (0.65 * (1.0 - bobPhase / 0.80)) : 0.0;
        final rRadius = 48.0 * (0.82 + 0.56 * rT);
        canvas.drawCircle(
          const Offset(64, 64),
          rRadius,
          Paint()
            ..color = StitchColors.brandSky
                .withValues(alpha: (0.35 * rAlpha).clamp(0.0, 1.0))
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2.0,
        );
      } else {
        canvas.drawCircle(
          const Offset(64, 64),
          48.0,
          Paint()
            ..color = StitchColors.brandSky.withValues(alpha: 0.25)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2.0,
        );
      }

      // Clipboard Body
      final body = RRect.fromRectAndRadius(
        const Rect.fromLTWH(26, 22, 76, 90),
        const Radius.circular(14),
      );
      canvas.drawRRect(body, Paint()..color = Colors.white);
      canvas.drawRRect(
        body,
        Paint()
          ..color = StitchColors.primaryContainer
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3.2,
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          const Rect.fromLTWH(30, 26, 68, 82),
          const Radius.circular(11),
        ),
        Paint()..color = StitchColors.canvas.withValues(alpha: 0.55),
      );

      // Clip
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          const Rect.fromLTWH(46, 14, 36, 16),
          const Radius.circular(8),
        ),
        Paint()..color = StitchColors.primary,
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          const Rect.fromLTWH(57, 19.5, 14, 4),
          const Radius.circular(2),
        ),
        Paint()..color = Colors.white.withValues(alpha: 0.85),
      );

      // Animated Checklist Lines
      const items = [
        (52.0, 34.0, StitchColors.primary, Color(0xFF93C5FD), 0.0),
        (69.0, 28.0, StitchColors.primaryContainer, StitchColors.surfaceHighest, 0.16),
        (86.0, 20.0, StitchColors.brandSky, StitchColors.surfaceHigh, 0.32),
      ];
      for (final item in items) {
        final wT = animate ? _wave(bobPhase, item.$5) : 0.0;
        final dotRadius = 3.2 * (animate ? (1.0 + 0.35 * wT) : 1.0);
        canvas.drawCircle(
          Offset(44, item.$1),
          dotRadius,
          Paint()
            ..color = item.$3
                .withValues(alpha: animate ? (0.85 + 0.15 * wT) : 1.0),
        );
        final barWidth = item.$2 * (animate ? (1.0 + 0.08 * wT) : 1.0);
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(54, item.$1 - 2.5, barWidth, 5),
            const Radius.circular(2.5),
          ),
          Paint()
            ..color = item.$4
                .withValues(alpha: animate ? (0.75 + 0.25 * wT) : 1.0),
        );
      }

      // Bouncing Cobalt + Action Badge (badgeBounce)
      canvas.save();
      if (animate) {
        final bScale = 1.0 + 0.08 * badgeT;
        canvas.translate(96, 96 - (5.0 * badgeT));
        canvas.scale(bScale, bScale);
        canvas.translate(-96, -96);
      }
      canvas.drawCircle(
          const Offset(96, 96), 16, Paint()..color = StitchColors.primary);
      canvas.drawCircle(
        const Offset(96, 96),
        16,
        Paint()
          ..color = Colors.white
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3.0,
      );
      final plusPaint = Paint()
        ..color = Colors.white
        ..strokeWidth = 2.6
        ..strokeCap = StrokeCap.round;
      canvas.drawLine(const Offset(96, 89), const Offset(96, 103), plusPaint);
      canvas.drawLine(const Offset(89, 96), const Offset(103, 96), plusPaint);
      canvas.restore();
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _StitchClipboardPainter oldDelegate) =>
      oldDelegate.completedVariant != completedVariant ||
      oldDelegate.bobPhase != bobPhase ||
      oldDelegate.spinPhase != spinPhase ||
      oldDelegate.animate != animate;
}

/// Shared Stitch sticky top header matching `workmate4u_home_refined_cobalt`,
/// `workmate4u_my_tasks`, `workmate4u_profile`, `workmate4u_partner_stores`,
/// `workmate4u_storefront`, and `workmate4u_wallet`.
class StitchBrandTopBar extends StatelessWidget {
  final String userInitial;
  final ImageProvider? avatarImage;
  final VoidCallback? onAvatarTap;
  final bool showBack;
  final VoidCallback? onBackTap;
  final String? walletBalanceText;
  final VoidCallback? onWalletTap;
  final int unreadCount;
  final VoidCallback? onNotificationTap;
  final int? cartCount;
  final VoidCallback? onCartTap;
  final Widget? trailingOverride;
  final Color? backgroundColor;
  final Gradient? backgroundGradient;
  final bool showBottomBorder;
  final bool includeStatusBarPadding;

  const StitchBrandTopBar({
    super.key,
    this.userInitial = 'V',
    this.avatarImage,
    this.onAvatarTap,
    this.showBack = false,
    this.onBackTap,
    this.walletBalanceText,
    this.onWalletTap,
    this.unreadCount = 0,
    this.onNotificationTap,
    this.cartCount,
    this.onCartTap,
    this.trailingOverride,
    this.backgroundColor,
    this.backgroundGradient,
    this.showBottomBorder = false,
    this.includeStatusBarPadding = false,
  });

  @override
  Widget build(BuildContext context) {
    final topPad = includeStatusBarPadding
        ? MediaQuery.of(context).padding.top + 8.0
        : 10.0;
    return Container(
      padding: EdgeInsets.fromLTRB(16, topPad, 16, 10),
      decoration: BoxDecoration(
        color: backgroundGradient == null
            ? (backgroundColor ?? Colors.transparent)
            : null,
        gradient: backgroundGradient,
        border: showBottomBorder
            ? const Border(
                bottom: BorderSide(color: StitchColors.outlineVariant),
              )
            : null,
      ),
      child: Row(
        children: [
          if (showBack)
            StitchPressScale(
              pressedScale: 0.94,
              onTap: onBackTap ?? () => Navigator.of(context).maybePop(),
              child: Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: StitchColors.surfaceLowest,
                  shape: BoxShape.circle,
                  border: Border.all(color: StitchColors.outlineVariant),
                  boxShadow: StitchColors.softCardShadow,
                ),
                child: const Icon(
                  Icons.arrow_back_rounded,
                  color: StitchColors.primary,
                  size: 20,
                ),
              ),
            )
          else
            GestureDetector(
              onTap: onAvatarTap,
              child: Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: StitchColors.cobaltGradient,
                  border: Border.all(color: Colors.white, width: 1.5),
                  boxShadow: StitchColors.softCardShadow,
                ),
                child: avatarImage != null
                    ? CircleAvatar(
                        radius: 18,
                        backgroundImage: avatarImage,
                        backgroundColor: Colors.transparent,
                      )
                    : Center(
                        child: Text(
                          userInitial.isNotEmpty
                              ? userInitial[0].toUpperCase()
                              : 'V',
                          style: const TextStyle(
                            fontWeight: FontWeight.w700,
                            color: Colors.white,
                            fontSize: 14,
                          ),
                        ),
                      ),
              ),
            ),
          const SizedBox(width: 8),
          Image.asset(
            'assets/images/stitch/w4u_logo.png',
            height: 32,
            fit: BoxFit.contain,
            errorBuilder: (_, __, ___) => const Text(
              'W4U',
              style: TextStyle(
                color: StitchColors.brandCobalt,
                fontWeight: FontWeight.w900,
                fontSize: 20,
                letterSpacing: -0.5,
              ),
            ),
          ),
          const Spacer(),
          if (trailingOverride != null)
            trailingOverride!
          else ...[
            if (walletBalanceText != null)
              StitchPressScale(
                pressedScale: 0.96,
                onTap: onWalletTap,
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
                  decoration: BoxDecoration(
                    color: StitchColors.accentMint,
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(
                      color:
                          StitchColors.accentMintInk.withValues(alpha: 0.25),
                    ),
                    boxShadow: StitchColors.softCardShadow,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(
                        Icons.account_balance_wallet_rounded,
                        size: 15,
                        color: StitchColors.accentMintInk,
                      ),
                      const SizedBox(width: 5),
                      Text(
                        walletBalanceText!,
                        style: const TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                          color: StitchColors.accentMintInk,
                          fontFeatures: [FontFeature.tabularFigures()],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            if (cartCount != null) ...[
              const SizedBox(width: 8),
              Stack(
                clipBehavior: Clip.none,
                children: [
                  StitchPressScale(
                    pressedScale: 0.94,
                    onTap: onCartTap,
                    child: Container(
                      width: 36,
                      height: 36,
                      decoration: BoxDecoration(
                        color: StitchColors.surfaceLowest,
                        shape: BoxShape.circle,
                        border:
                            Border.all(color: StitchColors.outlineVariant),
                        boxShadow: StitchColors.softCardShadow,
                      ),
                      child: const Icon(
                        Icons.shopping_cart_outlined,
                        size: 20,
                        color: StitchColors.onSurface,
                      ),
                    ),
                  ),
                  if (cartCount! > 0)
                    Positioned(
                      right: -3,
                      top: -4,
                      child: AnimatedSwitcher(
                        duration: const Duration(milliseconds: 180),
                        transitionBuilder: (child, anim) =>
                            ScaleTransition(scale: anim, child: child),
                        child: Container(
                          key: ValueKey(cartCount),
                          constraints: const BoxConstraints(minWidth: 18),
                          height: 18,
                          padding: const EdgeInsets.symmetric(horizontal: 4),
                          decoration: BoxDecoration(
                            color: StitchColors.error,
                            borderRadius: BorderRadius.circular(9),
                          ),
                          alignment: Alignment.center,
                          child: Text(
                            '$cartCount',
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 10,
                              fontWeight: FontWeight.w700,
                              fontFeatures: [FontFeature.tabularFigures()],
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ] else if (onNotificationTap != null) ...[
              const SizedBox(width: 8),
              Stack(
                clipBehavior: Clip.none,
                children: [
                  GestureDetector(
                    onTap: onNotificationTap,
                    child: Container(
                      width: 36,
                      height: 36,
                      decoration: BoxDecoration(
                        color: StitchColors.surfaceLowest,
                        shape: BoxShape.circle,
                        border:
                            Border.all(color: StitchColors.outlineVariant),
                        boxShadow: StitchColors.softCardShadow,
                      ),
                      child: const Icon(
                        Icons.notifications_outlined,
                        size: 20,
                        color: StitchColors.onSurface,
                      ),
                    ),
                  ),
                  if (unreadCount > 0)
                    Positioned(
                      right: -3,
                      top: -4,
                      child: Container(
                        constraints: const BoxConstraints(minWidth: 18),
                        height: 18,
                        padding: const EdgeInsets.symmetric(horizontal: 4),
                        decoration: BoxDecoration(
                          color: StitchColors.error,
                          borderRadius: BorderRadius.circular(9),
                        ),
                        alignment: Alignment.center,
                        child: Text(
                          '$unreadCount',
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 10,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ],
          ],
        ],
      ),
    );
  }
}
