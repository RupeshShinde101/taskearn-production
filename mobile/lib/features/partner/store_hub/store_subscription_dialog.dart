import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:razorpay_flutter/razorpay_flutter.dart';
import '../services/partner_api_service.dart';
import '../../../shared/providers/auth_provider.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/stitch_theme.dart';
import '../onboarding/partner_onboarding_helpers.dart';

/// Store Partner Subscription Popup:
/// - 30-day free trial starts immediately on store registration.
/// - Days 31–37: 7-day grace period (store remains ACTIVE; popup is dismissible).
/// - After day 37: store is LOCKED until a plan is purchased (non-dismissible).
/// - ONLY TWO plans:
///   1. Monthly: ₹99/month + 18% GST = ₹116.82
///   2. Yearly:  ₹49/month + 18% GST (billed yearly) = ₹693.84
class StoreSubscriptionDialog extends StatefulWidget {
  final int storeId;
  final String storeName;
  final Map<String, dynamic> subscription;

  const StoreSubscriptionDialog({
    super.key,
    required this.storeId,
    required this.storeName,
    required this.subscription,
  });

  static Future<bool?> show(
    BuildContext context, {
    required int storeId,
    required String storeName,
    required Map<String, dynamic> subscription,
  }) {
    final bool isLocked = subscription['isLocked'] == true;
    final bool canDismiss = subscription['canDismissPopup'] != false && !isLocked;
    return showDialog<bool>(
      context: context,
      barrierDismissible: canDismiss,
      barrierColor: Colors.black.withValues(alpha: 0.60),
      builder: (_) => PopScope(
        canPop: canDismiss,
        child: StoreSubscriptionDialog(
          storeId: storeId,
          storeName: storeName,
          subscription: subscription,
        ),
      ),
    );
  }

  @override
  State<StoreSubscriptionDialog> createState() =>
      _StoreSubscriptionDialogState();
}

class _StoreSubscriptionDialogState extends State<StoreSubscriptionDialog> {
  late final Razorpay _razorpay;
  String _selectedPlan = 'yearly';
  bool _paying = false;

  bool get _isLocked => widget.subscription['isLocked'] == true;
  bool get _canDismiss =>
      widget.subscription['canDismissPopup'] != false && !_isLocked;
  String get _status => (widget.subscription['status'] ?? 'trial').toString();
  int get _daysLeftGrace =>
      int.tryParse('${widget.subscription['daysLeftInGrace'] ?? 0}') ?? 0;
  int get _daysLeftTrial =>
      int.tryParse('${widget.subscription['daysLeftInTrial'] ?? 0}') ?? 0;
  int get _daysLeftPlan =>
      int.tryParse('${widget.subscription['daysLeftInPlan'] ?? 0}') ?? 0;

  double get _selectedTotal => _selectedPlan == 'yearly' ? 693.84 : 116.82;

  @override
  void initState() {
    super.initState();
    _razorpay = Razorpay();
    _razorpay.on(Razorpay.EVENT_PAYMENT_SUCCESS, _onPaymentSuccess);
    _razorpay.on(Razorpay.EVENT_PAYMENT_ERROR, _onPaymentError);
  }

  @override
  void dispose() {
    _razorpay.clear();
    super.dispose();
  }

  Future<void> _startCheckout() async {
    if (_paying) return;
    setState(() => _paying = true);
    try {
      final orderRes = await PartnerApiService.createStoreSubscriptionOrder(
        widget.storeId,
        _selectedPlan,
      );
      if (!mounted) return;
      final rzpKey = (orderRes['razorpayKeyId'] ?? '').toString().trim();
      final rzpOrderId = (orderRes['razorpayOrderId'] ?? '').toString().trim();
      if (rzpKey.isEmpty || rzpOrderId.isEmpty) {
        setState(() => _paying = false);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Payment gateway unavailable. Please try again.'),
            backgroundColor: AppColors.danger,
          ),
        );
        return;
      }
      final user = context.read<AuthProvider>().user;
      _razorpay.open({
        'key': rzpKey,
        'amount': orderRes['amountPaise'],
        'order_id': rzpOrderId,
        'name': 'Workmate4u Store Partner',
        'description': _selectedPlan == 'yearly'
            ? 'Yearly Plan (₹49/mo + 18% GST)'
            : 'Monthly Plan (₹99/mo + 18% GST)',
        'prefill': {
          'email': user?.email ?? '',
          'contact': user?.phone ?? '',
        },
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _paying = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(e.toString().replaceFirst('Exception: ', '')),
          backgroundColor: AppColors.danger,
        ),
      );
    }
  }

  Future<void> _onPaymentSuccess(PaymentSuccessResponse resp) async {
    try {
      await PartnerApiService.verifyStoreSubscriptionPayment(
        storeId: widget.storeId,
        planCode: _selectedPlan,
        razorpayOrderId: resp.orderId ?? '',
        razorpayPaymentId: resp.paymentId ?? '',
        razorpaySignature: resp.signature ?? '',
      );
      if (!mounted) return;
      setState(() => _paying = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            _selectedPlan == 'yearly'
                ? 'Yearly Plan Activated! Your store is unlocked for 1 year.'
                : 'Monthly Plan Activated! Your store is unlocked for 30 days.',
          ),
          backgroundColor: const Color(0xFF059669),
        ),
      );
      Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      setState(() => _paying = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(e.toString().replaceFirst('Exception: ', '')),
          backgroundColor: AppColors.danger,
        ),
      );
    }
  }

  void _onPaymentError(PaymentFailureResponse resp) {
    if (!mounted) return;
    setState(() => _paying = false);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(resp.message ?? 'Payment cancelled or failed.'),
        backgroundColor: AppColors.danger,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final badgeText = _status == 'locked'
        ? 'Account Locked • Subscribe to Continue'
        : _status == 'grace_period'
            ? 'Trial / Plan Ended • $_daysLeftGrace ${_daysLeftGrace == 1 ? 'Day' : 'Days'} Left in Grace Period'
            : _status == 'active'
                ? 'Plan Ending Soon • $_daysLeftPlan ${_daysLeftPlan == 1 ? 'Day' : 'Days'} Left'
                : 'Free Trial Ending Soon • $_daysLeftTrial ${_daysLeftTrial == 1 ? 'Day' : 'Days'} Left';

    final badgeBg = _status == 'locked'
        ? const Color(0xFFFEE2E2)
        : _status == 'grace_period'
            ? const Color(0xFFFEF3C7)
            : const Color(0xFFDCFCE7);
    final badgeFg = _status == 'locked'
        ? const Color(0xFFDC2626)
        : _status == 'grace_period'
            ? const Color(0xFFB45309)
            : const Color(0xFF15803D);

    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 24),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      backgroundColor: Colors.white,
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 22, 20, 18),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 56,
              height: 56,
              decoration: BoxDecoration(
                gradient: const LinearGradient(
                  colors: [Color(0xFFF59E0B), Color(0xFFD97706)],
                ),
                borderRadius: BorderRadius.circular(18),
                boxShadow: [
                  BoxShadow(
                    color: const Color(0xFFF59E0B).withValues(alpha: 0.3),
                    blurRadius: 12,
                    offset: const Offset(0, 5),
                  ),
                ],
              ),
              child: const Icon(Icons.workspace_premium_rounded,
                  color: Colors.white, size: 32),
            ),
            const SizedBox(height: 12),
            const Text(
              'Upgrade Your Store Plan',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 19,
                fontWeight: FontWeight.w900,
                color: Color(0xFF0F172A),
              ),
            ),
            const SizedBox(height: 4),
            Text(
              widget.storeName,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: Color(0xFF64748B),
              ),
            ),
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              decoration: BoxDecoration(
                color: badgeBg,
                borderRadius: BorderRadius.circular(20),
              ),
              child: Text(
                badgeText,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w800,
                  color: badgeFg,
                ),
              ),
            ),
            const SizedBox(height: 16),

            // Plan 1: Monthly (₹99/mo + 18% GST = ₹116.82)
            _PlanCard(
              title: 'Monthly Plan',
              price: '₹99',
              period: '/ month',
              subtext: '+ 18% GST (₹17.82) • Total ₹116.82',
              selected: _selectedPlan == 'monthly',
              onTap: () => setState(() => _selectedPlan = 'monthly'),
            ),
            const SizedBox(height: 10),

            // Plan 2: Yearly (₹49/mo + 18% GST = ₹693.84)
            _PlanCard(
              title: 'Yearly Plan',
              price: '₹49',
              period: '/ month',
              subtext: 'Billed yearly (₹588) + 18% GST (₹105.84) • Total ₹693.84',
              badge: 'BEST VALUE • SAVE 50%',
              selected: _selectedPlan == 'yearly',
              onTap: () => setState(() => _selectedPlan = 'yearly'),
            ),

            const SizedBox(height: 14),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
              decoration: BoxDecoration(
                color: const Color(0xFFF8FAFC),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: const Color(0xFFE2E8F0)),
              ),
              child: const Text(
                '0% order margin • Unlimited orders • Priority listing',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                  color: Color(0xFF334155),
                ),
              ),
            ),
            const SizedBox(height: 16),
            SizedBox(
              width: double.infinity,
              height: 50,
              child: ElevatedButton.icon(
                onPressed: _paying ? null : _startCheckout,
                icon: _paying
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2.2,
                          color: Colors.white,
                        ),
                      )
                    : const Icon(Icons.lock_rounded, size: 18),
                label: Text(
                  _paying
                      ? 'Opening Razorpay...'
                      : 'Pay ₹${_selectedTotal.toStringAsFixed(2)} via Razorpay',
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF059669),
                  foregroundColor: Colors.white,
                  elevation: 0,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
              ),
            ),
            if (_canDismiss) ...[
              const SizedBox(height: 6),
              TextButton(
                onPressed: _paying ? null : () => Navigator.of(context).pop(false),
                child: const Text(
                  'Remind me later',
                  style: TextStyle(
                    color: Color(0xFF64748B),
                    fontWeight: FontWeight.w600,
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

class _PlanCard extends StatelessWidget {
  final String title;
  final String price;
  final String period;
  final String subtext;
  final String? badge;
  final bool selected;
  final VoidCallback onTap;

  const _PlanCard({
    required this.title,
    required this.price,
    required this.period,
    required this.subtext,
    this.badge,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final borderColor =
        selected ? const Color(0xFF059669) : const Color(0xFFE2E8F0);
    final bg = selected ? const Color(0xFFECFDF5) : Colors.white;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(16),
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: borderColor, width: selected ? 2 : 1.2),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  selected
                      ? Icons.check_circle_rounded
                      : Icons.radio_button_unchecked_rounded,
                  color: selected
                      ? const Color(0xFF059669)
                      : const Color(0xFF94A3B8),
                  size: 20,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    title,
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w800,
                      color: Color(0xFF0F172A),
                    ),
                  ),
                ),
                if (badge != null)
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                    decoration: BoxDecoration(
                      color: const Color(0xFF059669),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      badge!,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 9.5,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 6),
            Padding(
              padding: const EdgeInsets.only(left: 28),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.baseline,
                    textBaseline: TextBaseline.alphabetic,
                    children: [
                      Text(
                        price,
                        style: const TextStyle(
                          fontSize: 22,
                          fontWeight: FontWeight.w900,
                          color: Color(0xFF0F172A),
                        ),
                      ),
                      const SizedBox(width: 4),
                      Text(
                        period,
                        style: const TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                          color: Color(0xFF64748B),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtext,
                    style: const TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                      color: Color(0xFF475569),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Shown immediately after creating a new Store Partner account (Stitch Cobalt design).
/// Informative welcome popup with Skip, top-right Close (X), Upgrade Plan CTA,
/// blurred scrim, and `modalPop` entrance animation.
class StoreTrialActivatedDialog extends StatelessWidget {
  final String storeName;

  const StoreTrialActivatedDialog({
    super.key,
    required this.storeName,
  });

  /// Returns `true` if user tapped "Upgrade Plan", `false` / `null` if skipped/closed.
  static Future<bool?> show(
    BuildContext context, {
    required String storeName,
  }) {
    return showDialog<bool>(
      context: context,
      barrierDismissible: true,
      barrierColor: Colors.transparent,
      builder: (_) => Stack(
        children: [
          Positioned.fill(
            child: GestureDetector(
              onTap: () => Navigator.of(context).pop(false),
              child: BackdropFilter(
                filter: ImageFilter.blur(sigmaX: 2.5, sigmaY: 2.5),
                child: Container(
                  color: StitchColors.onSurface.withValues(alpha: 0.35),
                ),
              ),
            ),
          ),
          Center(
            child: StoreTrialActivatedDialog(storeName: storeName),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      elevation: 0,
      backgroundColor: Colors.transparent,
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      child: PartnerStitchModalPop(
        child: Container(
          width: double.infinity,
          padding: const EdgeInsets.all(24),
          decoration: BoxDecoration(
            color: StitchColors.surfaceLowest,
            borderRadius: BorderRadius.circular(24),
            border: Border.all(color: StitchColors.outlineVariant),
            boxShadow: StitchColors.sheetShadow,
          ),
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              // Top-right close button
              Positioned(
                top: -10,
                right: -10,
                child: StitchPressScale(
                  pressedScale: 0.94,
                  onTap: () => Navigator.of(context).pop(false),
                  child: Container(
                    width: 32,
                    height: 32,
                    decoration: BoxDecoration(
                      color: StitchColors.surfaceLow,
                      shape: BoxShape.circle,
                      border: Border.all(color: StitchColors.outlineVariant),
                    ),
                    child: const Icon(
                      Icons.close_rounded,
                      color: StitchColors.onSurfaceVariant,
                      size: 18,
                    ),
                  ),
                ),
              ),
              Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const SizedBox(height: 8),
                  // Verified Trial Icon Badge
                  Container(
                    width: 64,
                    height: 64,
                    decoration: BoxDecoration(
                      color: StitchColors.accentMint,
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(
                        color:
                            StitchColors.accentMintInk.withValues(alpha: 0.2),
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.05),
                          blurRadius: 6,
                          offset: const Offset(0, 2),
                        ),
                      ],
                    ),
                    child: const Icon(
                      Icons.verified_rounded,
                      color: StitchColors.accentMintInk,
                      size: 34,
                    ),
                  ),
                  const SizedBox(height: 16),
                  // Pill Eyebrow
                  const PartnerStitchEyebrow.mint(
                    label: '90 Days Free Trial',
                  ),
                  const SizedBox(height: 16),
                  const Text(
                    '90-Day Trial Activated!',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.w600,
                      color: StitchColors.onSurface,
                      letterSpacing: -0.18,
                      height: 1.27,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text.rich(
                    TextSpan(
                      style: const TextStyle(
                        fontSize: 14,
                        color: StitchColors.onSurfaceVariant,
                        height: 1.43,
                      ),
                      children: [
                        const TextSpan(text: 'Congratulations! Your store '),
                        TextSpan(
                          text: '"$storeName"',
                          style: const TextStyle(
                            fontWeight: FontWeight.w600,
                            color: StitchColors.onSurface,
                          ),
                        ),
                        const TextSpan(
                          text:
                              ' is now active with a 90-day free trial. You can upgrade your plan anytime in Account Settings.',
                        ),
                      ],
                    ),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 20),
                  PartnerStitchPrimaryButton(
                    label: 'Upgrade Plan',
                    leadingIcon: Icons.upgrade_rounded,
                    onPressed: () => Navigator.of(context).pop(true),
                  ),
                  const SizedBox(height: 8),
                  SizedBox(
                    width: double.infinity,
                    height: 44,
                    child: TextButton(
                      onPressed: () => Navigator.of(context).pop(false),
                      style: TextButton.styleFrom(
                        foregroundColor: StitchColors.onSurfaceVariant,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(999),
                        ),
                      ),
                      child: const Text(
                        'Skip for now',
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
