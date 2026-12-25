import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:razorpay_flutter/razorpay_flutter.dart';
import '../services/partner_api_service.dart';
import '../../../shared/providers/auth_provider.dart';
import '../../../core/theme/app_theme.dart';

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

/// Shown immediately after creating a new Store Partner account.
/// Informative welcome popup with Skip, top-right Close (X), and Upgrade Plan CTA.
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
      barrierColor: Colors.black.withValues(alpha: 0.55),
      builder: (_) => StoreTrialActivatedDialog(storeName: storeName),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
      backgroundColor: Colors.white,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 14, 20, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Align(
              alignment: Alignment.topRight,
              child: IconButton(
                onPressed: () => Navigator.of(context).pop(false),
                icon: const Icon(Icons.close_rounded,
                    color: Color(0xFF64748B), size: 22),
                tooltip: 'Close',
                visualDensity: VisualDensity.compact,
              ),
            ),
            Container(
              width: 68,
              height: 68,
              decoration: BoxDecoration(
                gradient: const LinearGradient(
                  colors: [Color(0xFF059669), Color(0xFF10B981)],
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                ),
                borderRadius: BorderRadius.circular(20),
                boxShadow: [
                  BoxShadow(
                    color: const Color(0xFF10B981).withValues(alpha: 0.28),
                    blurRadius: 14,
                    offset: const Offset(0, 6),
                  ),
                ],
              ),
              child: const Icon(
                Icons.verified_rounded,
                color: Colors.white,
                size: 36,
              ),
            ),
            const SizedBox(height: 14),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
              decoration: BoxDecoration(
                color: const Color(0xFFECFDF5),
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: const Color(0xFFA7F3D0)),
              ),
              child: const Text(
                '90 DAYS FREE TRIAL',
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 0.7,
                  color: Color(0xFF047857),
                ),
              ),
            ),
            const SizedBox(height: 12),
            const Text(
              '90-Day Trial Activated!',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 20,
                fontWeight: FontWeight.w900,
                color: Color(0xFF0F172A),
              ),
            ),
            const SizedBox(height: 8),
            Text(
              'Congratulations! Your store "$storeName" is now active with a 90-day free trial. You can upgrade your plan anytime in Account Settings.',
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 13.5,
                color: Color(0xFF475569),
                height: 1.45,
              ),
            ),
            const SizedBox(height: 20),
            SizedBox(
              width: double.infinity,
              height: 48,
              child: ElevatedButton.icon(
                onPressed: () => Navigator.of(context).pop(true),
                icon: const Icon(Icons.upgrade_rounded, size: 19),
                label: const Text(
                  'Upgrade Plan',
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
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
            const SizedBox(height: 8),
            SizedBox(
              width: double.infinity,
              height: 44,
              child: TextButton(
                onPressed: () => Navigator.of(context).pop(false),
                child: const Text(
                  'Skip',
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    color: Color(0xFF64748B),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
