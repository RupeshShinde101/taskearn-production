import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import '../../core/theme/app_theme.dart';

/// Shows a modal prompt when an unverified user attempts to post a task.
Future<void> showKycRequiredDialog(
  BuildContext context, {
  Color primaryColor = AppColors.primary,
}) {
  return showDialog<void>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('KYC Verification Required'),
      content: const Text(
        'You need to complete KYC verification before posting a task.',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx),
          child: const Text('Cancel'),
        ),
        ElevatedButton(
          onPressed: () {
            Navigator.pop(ctx);
            if (context.mounted) context.push('/kyc');
          },
          style: ElevatedButton.styleFrom(
            backgroundColor: primaryColor,
            foregroundColor: Colors.white,
          ),
          child: const Text('Verify KYC'),
        ),
      ],
    ),
  );
}

/// Shows a general dialog with the standard fade + slide + scale entrance.
Future<T?> showSmoothGeneralDialog<T>({
  required BuildContext context,
  required Widget Function(BuildContext ctx) pageBuilder,
}) {
  return showGeneralDialog<T>(
    context: context,
    barrierDismissible: true,
    barrierLabel: 'Dismiss',
    barrierColor: Colors.black.withValues(alpha: 0.45),
    transitionDuration: const Duration(milliseconds: 240),
    transitionBuilder: (ctx, anim, _, child) {
      final curved = CurvedAnimation(
        parent: anim,
        curve: const Cubic(0.16, 1.0, 0.3, 1.0),
      );
      return FadeTransition(
        opacity: curved,
        child: SlideTransition(
          position: Tween<Offset>(
            begin: const Offset(0, 0.04),
            end: Offset.zero,
          ).animate(curved),
          child: ScaleTransition(
            scale: Tween<double>(begin: 0.94, end: 1.0).animate(curved),
            child: child,
          ),
        ),
      );
    },
    pageBuilder: (ctx, _, __) => pageBuilder(ctx),
  );
}
