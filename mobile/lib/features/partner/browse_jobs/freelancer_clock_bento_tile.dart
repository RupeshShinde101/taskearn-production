import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../../../shared/models/task.dart';

/// Dark Midnight Watch-Dial Bento tile shared by Poster & Partner Task In Progress
/// screens for Freelancer/Professional tasks.
///
/// Counts down from the partner's committed [deliveryTimeline] duration once
/// hired ([startTime]). If the deadline passes, switches to an overdue state
/// (`OVERDUE -5%` with a coral-red second hand) and invokes [onOverdueChanged]
/// so parent screens can reflect the 5% payout reduction immediately.
class FreelancerClockBentoTile extends StatefulWidget {
  final DateTime startTime;
  final DateTime? endTime;
  final bool isPaused;
  final String? deliveryTimeline;
  final ValueChanged<bool>? onOverdueChanged;

  const FreelancerClockBentoTile({
    super.key,
    required this.startTime,
    this.endTime,
    this.isPaused = false,
    this.deliveryTimeline,
    this.onOverdueChanged,
  });

  @override
  State<FreelancerClockBentoTile> createState() =>
      _FreelancerClockBentoTileState();
}

class _FreelancerClockBentoTileState extends State<FreelancerClockBentoTile> {
  Timer? _ticker;
  Duration _displayDuration = Duration.zero;
  bool _isOverdue = false;
  late final DateTime _mountedAt;

  @override
  void initState() {
    super.initState();
    _mountedAt = DateTime.now();
    _syncClock();
    if (!widget.isPaused) {
      _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
        if (mounted) {
          setState(_syncClock);
        }
      });
    }
  }

  @override
  void didUpdateWidget(covariant FreelancerClockBentoTile oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncClock();
    if (widget.isPaused && _ticker != null) {
      _ticker?.cancel();
      _ticker = null;
    } else if (!widget.isPaused && _ticker == null) {
      _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
        if (mounted) {
          setState(_syncClock);
        }
      });
    }
  }

  void _syncClock() {
    final now = DateTime.now();
    final end = (widget.isPaused && widget.endTime != null)
        ? Task.resolveLocalTimestamp(widget.endTime!, reference: now)
        : now;

    var resolvedStart =
        Task.resolveLocalTimestamp(widget.startTime, reference: now);
    if (end.difference(resolvedStart).isNegative) {
      resolvedStart = _mountedAt;
    }

    final committed = Task.parseDeliveryDuration(widget.deliveryTimeline);
    bool nextOverdue = false;

    if (committed != null) {
      final deadline = resolvedStart.add(committed);
      final remaining = deadline.difference(end);
      if (remaining.isNegative) {
        nextOverdue = true;
        _displayDuration = remaining.abs();
      } else {
        nextOverdue = false;
        _displayDuration = remaining;
      }
    } else {
      final elapsed = end.difference(resolvedStart);
      _displayDuration = elapsed.isNegative ? Duration.zero : elapsed;
    }

    if (nextOverdue != _isOverdue) {
      _isOverdue = nextOverdue;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) widget.onOverdueChanged?.call(nextOverdue);
      });
    }
  }

  @override
  void dispose() {
    _ticker?.cancel();
    super.dispose();
  }

  String _formatDuration(Duration d) {
    final hours = d.inHours.toString().padLeft(2, '0');
    final minutes = (d.inMinutes % 60).toString().padLeft(2, '0');
    final seconds = (d.inSeconds % 60).toString().padLeft(2, '0');
    return '$hours:$minutes:$seconds';
  }

  @override
  Widget build(BuildContext context) {
    final hasDeadline =
        Task.parseDeliveryDuration(widget.deliveryTimeline) != null;
    final label = _isOverdue
        ? 'OVERDUE (-5%)'
        : (hasDeadline ? 'TIME LEFT' : 'WORK TIME');
    final accentColor =
        _isOverdue ? const Color(0xFFEF4444) : const Color(0xFF10B981);

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 11),
      decoration: BoxDecoration(
        color: const Color(0xFF0F172A),
        borderRadius: BorderRadius.circular(20),
        border: _isOverdue
            ? Border.all(
                color: const Color(0xFFEF4444).withValues(alpha: 0.45),
                width: 1.2,
              )
            : null,
        boxShadow: [
          BoxShadow(
            color: const Color(0xFF0F172A).withValues(alpha: 0.16),
            blurRadius: 14,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          SizedBox(
            width: 54,
            height: 54,
            child: CustomPaint(
              painter: _MidnightAnalogClockPainter(
                duration: _displayDuration,
                accentColor: accentColor,
                reverseSweep: hasDeadline && !_isOverdue,
              ),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 9.2,
              fontWeight: FontWeight.w800,
              letterSpacing: 0.6,
              color: _isOverdue
                  ? const Color(0xFFFCA5A5)
                  : const Color(0xFF94A3B8),
            ),
          ),
          Text(
            _isOverdue
                ? '-${_formatDuration(_displayDuration)}'
                : _formatDuration(_displayDuration),
            maxLines: 1,
            softWrap: false,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 14.5,
              fontWeight: FontWeight.w800,
              letterSpacing: 0.3,
              color: _isOverdue ? const Color(0xFFFCA5A5) : Colors.white,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }
}

class _MidnightAnalogClockPainter extends CustomPainter {
  final Duration duration;
  final Color accentColor;
  final bool reverseSweep;

  const _MidnightAnalogClockPainter({
    required this.duration,
    required this.accentColor,
    this.reverseSweep = false,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = math.min(size.width, size.height) / 2;

    canvas.drawCircle(center, radius, Paint()..color = const Color(0xFF1E293B));
    canvas.drawCircle(
      center,
      radius - 0.7,
      Paint()
        ..color = const Color(0xFF334155)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.4,
    );

    for (int i = 0; i < 12; i++) {
      final angle = (i * 30 - 90) * math.pi / 180;
      final isMajor = i % 3 == 0;
      final outerR = radius - 3.5;
      final innerR = isMajor ? radius - 7.5 : radius - 6.0;
      canvas.drawLine(
        Offset(center.dx + math.cos(angle) * innerR,
            center.dy + math.sin(angle) * innerR),
        Offset(center.dx + math.cos(angle) * outerR,
            center.dy + math.sin(angle) * outerR),
        Paint()
          ..color = isMajor ? const Color(0xFFCBD5E1) : const Color(0xFF64748B)
          ..strokeWidth = isMajor ? 1.5 : 1.0
          ..strokeCap = StrokeCap.round,
      );
    }

    final totalSeconds = duration.inSeconds;
    final sec = (totalSeconds % 60).toDouble();
    final min = ((totalSeconds / 60) % 60);
    final hr = ((totalSeconds / 3600) % 12);

    final hrAngle = (hr * 30 - 90) * math.pi / 180;
    canvas.drawLine(
      center,
      Offset(center.dx + math.cos(hrAngle) * (radius * 0.48),
          center.dy + math.sin(hrAngle) * (radius * 0.48)),
      Paint()
        ..color = Colors.white
        ..strokeWidth = 2.4
        ..strokeCap = StrokeCap.round,
    );

    final minAngle = (min * 6 - 90) * math.pi / 180;
    canvas.drawLine(
      center,
      Offset(center.dx + math.cos(minAngle) * (radius * 0.68),
          center.dy + math.sin(minAngle) * (radius * 0.68)),
      Paint()
        ..color = const Color(0xFFE2E8F0)
        ..strokeWidth = 1.7
        ..strokeCap = StrokeCap.round,
    );

    final secAngle = (sec * 6 - 90) * math.pi / 180;
    canvas.drawLine(
      center,
      Offset(center.dx + math.cos(secAngle) * (radius * 0.76),
          center.dy + math.sin(secAngle) * (radius * 0.76)),
      Paint()
        ..color = accentColor
        ..strokeWidth = 1.2
        ..strokeCap = StrokeCap.round,
    );

    canvas.drawCircle(center, 2.5, Paint()..color = accentColor);
  }

  @override
  bool shouldRepaint(covariant _MidnightAnalogClockPainter oldDelegate) =>
      oldDelegate.duration.inSeconds != duration.inSeconds ||
      oldDelegate.accentColor != accentColor;
}
