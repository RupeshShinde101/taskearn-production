import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import '../../core/theme/stitch_theme.dart';

/// Returns the bundled hero illustration asset matching the user's [gender].
String heroAvatarAssetForGender(String? gender) {
  final normalized = (gender ?? '').trim().toLowerCase();
  if (normalized == 'female' ||
      normalized == 'f' ||
      normalized == 'girl' ||
      normalized == 'woman') {
    return 'assets/images/header_avatar_girl.png';
  }
  return 'assets/images/header_avatar.png';
}

/// Animated isometric Stitch hero backdrop wrapping [HeroMapBackgroundPainter]
/// with `@keyframes routeDash` (1.8s linear) and `@keyframes pulseRing` (2.2s).
class StitchAnimatedHeroMap extends StatefulWidget {
  final bool fadeBottom;
  final bool showRadarBeacon;
  final bool showDashedRoute;
  final double beaconTop;
  final double beaconRightOffset;
  final double beaconLeftMinFactor;
  final double mapCenterYFactor;

  const StitchAnimatedHeroMap({
    super.key,
    this.fadeBottom = true,
    this.showRadarBeacon = true,
    this.showDashedRoute = true,
    this.beaconTop = 58.0,
    this.beaconRightOffset = 172.0,
    this.beaconLeftMinFactor = 0.46,
    this.mapCenterYFactor = 0.46,
  });

  @override
  State<StitchAnimatedHeroMap> createState() => _StitchAnimatedHeroMapState();
}

class _StitchAnimatedHeroMapState extends State<StitchAnimatedHeroMap>
    with TickerProviderStateMixin {
  late final AnimationController _pulseCtrl;
  late final AnimationController _routeCtrl;

  @override
  void initState() {
    super.initState();
    _pulseCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2200),
    );
    _routeCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1800),
    );
    if (!stitchIsTestBinding) {
      _pulseCtrl.repeat();
      _routeCtrl.repeat();
    }
  }

  @override
  void dispose() {
    _pulseCtrl.dispose();
    _routeCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final disableAnim =
        stitchIsTestBinding || (MediaQuery.maybeDisableAnimationsOf(context) ?? false);
    if (disableAnim) {
      return CustomPaint(
        painter: HeroMapBackgroundPainter(
          fadeBottom: widget.fadeBottom,
          showRadarBeacon: widget.showRadarBeacon,
          showDashedRoute: widget.showDashedRoute,
          beaconTop: widget.beaconTop,
          beaconRightOffset: widget.beaconRightOffset,
          beaconLeftMinFactor: widget.beaconLeftMinFactor,
          mapCenterYFactor: widget.mapCenterYFactor,
        ),
      );
    }

    return AnimatedBuilder(
      animation: Listenable.merge([_pulseCtrl, _routeCtrl]),
      builder: (_, __) => CustomPaint(
        painter: HeroMapBackgroundPainter(
          fadeBottom: widget.fadeBottom,
          showRadarBeacon: widget.showRadarBeacon,
          showDashedRoute: widget.showDashedRoute,
          beaconTop: widget.beaconTop,
          beaconRightOffset: widget.beaconRightOffset,
          beaconLeftMinFactor: widget.beaconLeftMinFactor,
          mapCenterYFactor: widget.mapCenterYFactor,
          pulseProgress: _pulseCtrl.value,
          routeDashProgress: _routeCtrl.value,
        ),
      ),
    );
  }
}

/// Crisp vector isometric city map + animated route & GPS beacon matching
/// Stitch `workmate4u_home_refined_cobalt` & `workmate4u_post_a_task`.
class HeroMapBackgroundPainter extends CustomPainter {
  final bool fadeBottom;
  final bool showRadarBeacon;
  final bool showDashedRoute;
  final double beaconTop;
  final double beaconRightOffset;
  final double beaconLeftMinFactor;
  final double mapCenterYFactor;
  final double pulseProgress;
  final double routeDashProgress;

  const HeroMapBackgroundPainter({
    this.fadeBottom = true,
    this.showRadarBeacon = true,
    this.showDashedRoute = true,
    this.beaconTop = 58.0,
    this.beaconRightOffset = 172.0,
    this.beaconLeftMinFactor = 0.46,
    this.mapCenterYFactor = 0.46,
    this.pulseProgress = 0.0,
    this.routeDashProgress = 0.0,
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 0 || size.height <= 0) return;

    final bounds = Offset.zero & size;
    canvas.saveLayer(bounds, Paint());

    // 1. Sky-ice map gradient (`mapSkyGrad`)
    canvas.drawRect(
      bounds,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Color(0xFFF3F8FE),
            Color(0xFFE7F2FE),
            Color(0xFFE2EFFD),
            Color(0xFFF3F8FE),
          ],
          stops: [0.0, 0.45, 0.85, 1.0],
        ).createShader(bounds),
    );

    final sx = size.width / 390.0;
    final sy = size.height / 340.0;
    Offset pt(double x, double y) => Offset(x * sx, y * sy);

    // 2. Mint Park Zones (`parkMintGrad`)
    final parkPaint1 = Paint()
      ..shader = ui.Gradient.linear(
        pt(150, 10),
        pt(295, 96),
        [
          const Color(0xFFC8F2DE).withValues(alpha: 0.85),
          const Color(0xFFB0E8CE).withValues(alpha: 0.85),
        ],
      );
    canvas.drawPath(
      Path()
        ..addPolygon([
          pt(150, 40),
          pt(245, 10),
          pt(295, 62),
          pt(200, 96),
        ], true),
      parkPaint1,
    );
    canvas.drawPath(
      Path()
        ..addPolygon([
          pt(270, 175),
          pt(375, 138),
          pt(395, 210),
          pt(295, 248),
        ], true),
      Paint()..color = const Color(0xFFB9ECDA).withValues(alpha: 0.72),
    );
    canvas.drawPath(
      Path()
        ..addPolygon([
          pt(40, 210),
          pt(135, 178),
          pt(168, 225),
          pt(72, 260),
        ], true),
      Paint()..color = const Color(0xFFC8F2DE).withValues(alpha: 0.48),
    );

    // 3. Crisp White Isometric Road Grid
    void drawRoad(double x1, double y1, double x2, double y2, double w) {
      canvas.drawLine(
        pt(x1, y1),
        pt(x2, y2),
        Paint()
          ..color = Colors.white.withValues(alpha: 0.92)
          ..strokeWidth = w * sx
          ..strokeCap = StrokeCap.round,
      );
    }

    drawRoad(-20, 120, 410, -15, 11);
    drawRoad(-20, 225, 410, 85, 14);
    drawRoad(10, 330, 410, 190, 10);
    drawRoad(95, -20, 255, 340, 12);
    drawRoad(225, -20, 385, 330, 10);
    drawRoad(-15, 65, 195, 335, 8);

    // 4. Subtle Isometric 3D Building Blocks
    void drawIsoBlock(
      List<Offset> top,
      List<Offset> left,
      List<Offset> right, {
      Color topColor = Colors.white,
      Color leftColor = const Color(0xFFC7DDFB),
      Color rightColor = const Color(0xFFA9CBFA),
      double opacity = 0.92,
    }) {
      canvas.drawPath(
        Path()..addPolygon(top, true),
        Paint()..color = topColor.withValues(alpha: opacity),
      );
      canvas.drawPath(
        Path()..addPolygon(left, true),
        Paint()..color = leftColor.withValues(alpha: opacity),
      );
      canvas.drawPath(
        Path()..addPolygon(right, true),
        Paint()..color = rightColor.withValues(alpha: opacity),
      );
    }

    // Block 1
    drawIsoBlock(
      [pt(245, 75), pt(280, 62), pt(308, 78), pt(273, 91)],
      [pt(245, 75), pt(273, 91), pt(273, 115), pt(245, 99)],
      [pt(273, 91), pt(308, 78), pt(308, 102), pt(273, 115)],
    );
    // Block 2
    drawIsoBlock(
      [pt(315, 42), pt(355, 27), pt(385, 44), pt(345, 59)],
      [pt(315, 42), pt(345, 59), pt(345, 88), pt(315, 71)],
      [pt(345, 59), pt(385, 44), pt(385, 73), pt(345, 88)],
    );
    // Block 3
    drawIsoBlock(
      [pt(182, 135), pt(215, 123), pt(240, 138), pt(207, 150)],
      [pt(182, 135), pt(207, 150), pt(207, 170), pt(182, 155)],
      [pt(207, 150), pt(240, 138), pt(240, 158), pt(207, 170)],
      leftColor: const Color(0xFFD5E6FC),
      rightColor: const Color(0xFFB5D3FA),
    );
    // Block 4
    drawIsoBlock(
      [pt(295, 212), pt(332, 198), pt(360, 214), pt(323, 228)],
      [pt(295, 212), pt(323, 228), pt(323, 252), pt(295, 236)],
      [pt(323, 228), pt(360, 214), pt(360, 238), pt(323, 252)],
    );

    // 5. Animated Cobalt Dashed Route Path
    if (showDashedRoute) {
      final routePath = Path()
        ..moveTo(170 * sx, 250 * sy)
        ..quadraticBezierTo(215 * sx, 190 * sy, 252 * sx, 156 * sy)
        ..quadraticBezierTo(278 * sx, 134 * sy, 306 * sx, 112 * sy);

      final dashPaint = Paint()
        ..color = StitchColors.brandCobalt.withValues(alpha: 0.72)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3.0 * sx
        ..strokeCap = StrokeCap.round;

      const dashLen = 6.5;
      const gapLen = 6.0;
      final shift = (routeDashProgress * 24.0) % (dashLen + gapLen);

      for (final metric in routePath.computeMetrics()) {
        double dist = -shift;
        while (dist < metric.length) {
          final start = math.max(0.0, dist);
          final end = math.min(metric.length, dist + dashLen);
          if (end > start) {
            canvas.drawPath(metric.extractPath(start, end), dashPaint);
          }
          dist += dashLen + gapLen;
        }
      }
    }

    // Horizontal & bottom fluent canvas blend masks
    final leftFade = Paint()
      ..blendMode = BlendMode.dstIn
      ..shader = LinearGradient(
        begin: Alignment.centerRight,
        end: Alignment.centerLeft,
        colors: [
          Colors.white,
          Colors.white.withValues(alpha: 0.96),
          Colors.white.withValues(alpha: 0.28),
          Colors.transparent,
        ],
        stops: const [0.0, 0.44, 0.70, 0.94],
      ).createShader(bounds);
    canvas.drawRect(bounds, leftFade);

    if (fadeBottom) {
      final bottomFade = Paint()
        ..blendMode = BlendMode.dstIn
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Colors.white, Colors.white, Colors.transparent],
          stops: [0.0, 0.74, 1.0],
        ).createShader(bounds);
      canvas.drawRect(bounds, bottomFade);
    }

    canvas.restore();

    // 6. Glowing Concentric GPS Pulse Dot (`animate-pulse-ring`)
    if (showRadarBeacon) {
      final dotCenter = Offset(
        (size.width - beaconRightOffset)
            .clamp(size.width * beaconLeftMinFactor, size.width - 116),
        beaconTop,
      );

      // Expanding outer pulse ring (scale 0.85 -> 1.75, opacity 0.75 -> 0)
      final t = (pulseProgress / 0.75).clamp(0.0, 1.0);
      final ringScale = 0.85 + 0.90 * t;
      final ringAlpha = (1.0 - t) * 0.26;
      if (ringAlpha > 0.01) {
        canvas.drawCircle(
          dotCenter,
          22 * ringScale,
          Paint()..color = const Color(0xFF318BFF).withValues(alpha: ringAlpha),
        );
      }

      canvas.drawCircle(
        dotCenter,
        14,
        Paint()..color = StitchColors.brandCobalt.withValues(alpha: 0.20),
      );
      canvas.drawCircle(
        dotCenter,
        8.5,
        Paint()..color = Colors.white,
      );
      canvas.drawCircle(
        dotCenter,
        6.0,
        Paint()..color = StitchColors.brandCobalt,
      );
    }
  }

  @override
  bool shouldRepaint(covariant HeroMapBackgroundPainter oldDelegate) =>
      oldDelegate.fadeBottom != fadeBottom ||
      oldDelegate.showRadarBeacon != showRadarBeacon ||
      oldDelegate.showDashedRoute != showDashedRoute ||
      oldDelegate.beaconTop != beaconTop ||
      oldDelegate.beaconRightOffset != beaconRightOffset ||
      oldDelegate.beaconLeftMinFactor != beaconLeftMinFactor ||
      oldDelegate.mapCenterYFactor != mapCenterYFactor ||
      oldDelegate.pulseProgress != pulseProgress ||
      oldDelegate.routeDashProgress != routeDashProgress;
}
