import 'package:flutter/material.dart';
import '../../core/theme/app_theme.dart';

/// Shared fintech-grade confirmation popup shown immediately after any
/// Razorpay or Wallet payment completes cleanly, with an explicit CTA to
/// continue to Task In Progress.
class PaymentCompletedDialog extends StatelessWidget {
  final String title;
  final String subtitle;
  final double? amount;
  final String primaryLabel;
  final String? secondaryLabel;
  final VoidCallback? onPrimary;
  final VoidCallback? onSecondary;

  const PaymentCompletedDialog({
    super.key,
    this.title = 'Payment Completed!',
    required this.subtitle,
    this.amount,
    this.primaryLabel = 'Continue to Task Progress',
    this.secondaryLabel,
    this.onPrimary,
    this.onSecondary,
  });

  static Future<bool?> show(
    BuildContext context, {
    String title = 'Payment Completed!',
    required String subtitle,
    double? amount,
    String primaryLabel = 'Continue to Task Progress',
    String? secondaryLabel,
  }) {
    return showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => PaymentCompletedDialog(
        title: title,
        subtitle: subtitle,
        amount: amount,
        primaryLabel: primaryLabel,
        secondaryLabel: secondaryLabel,
        onPrimary: () => Navigator.of(ctx).pop(true),
        onSecondary: secondaryLabel != null
            ? () => Navigator.of(ctx).pop(false)
            : null,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final amt = amount;
    final amtText = amt != null && amt > 0
        ? '₹${amt.toStringAsFixed(amt % 1 == 0 ? 0 : 2)}'
        : null;

    return Dialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      backgroundColor: Colors.white,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(22, 26, 22, 22),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 68,
              height: 68,
              decoration: BoxDecoration(
                color: const Color(0xFFDCFCE7),
                shape: BoxShape.circle,
                border: Border.all(
                  color: const Color(0xFF86EFAC),
                  width: 2,
                ),
              ),
              child: const Icon(
                Icons.check_rounded,
                color: Color(0xFF15803D),
                size: 38,
              ),
            ),
            const SizedBox(height: 16),
            Text(
              title,
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 20,
                fontWeight: FontWeight.w900,
                color: Color(0xFF0F172A),
              ),
            ),
            if (amtText != null) ...[
              const SizedBox(height: 8),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                decoration: BoxDecoration(
                  color: const Color(0xFFF0FDF4),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: const Color(0xFFBBF7D0)),
                ),
                child: Text(
                  '$amtText Paid Successfully',
                  style: const TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w800,
                    color: Color(0xFF15803D),
                  ),
                ),
              ),
            ],
            const SizedBox(height: 10),
            Text(
              subtitle,
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 13.5,
                color: Color(0xFF475569),
                height: 1.45,
              ),
            ),
            const SizedBox(height: 22),
            SizedBox(
              width: double.infinity,
              height: 48,
              child: ElevatedButton.icon(
                onPressed: onPrimary ?? () => Navigator.of(context).pop(true),
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.primary,
                  foregroundColor: Colors.white,
                  elevation: 0,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
                icon: const Icon(Icons.arrow_forward_rounded, size: 18),
                label: Text(
                  primaryLabel,
                  style: const TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ),
            if (secondaryLabel != null) ...[
              const SizedBox(height: 8),
              SizedBox(
                width: double.infinity,
                child: TextButton(
                  onPressed:
                      onSecondary ?? () => Navigator.of(context).pop(false),
                  child: Text(
                    secondaryLabel!,
                    style: const TextStyle(
                      fontSize: 13.5,
                      color: Color(0xFF64748B),
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
