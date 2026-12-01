import 'package:flutter/material.dart';

/// Unified clean Off-White (#F8FAFC) background wrapper across app screens.
class TaskScreenWatermark extends StatelessWidget {
  final Widget child;

  const TaskScreenWatermark({super.key, required this.child});

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: const Color(0xFFF8FAFC),
      child: child,
    );
  }
}
