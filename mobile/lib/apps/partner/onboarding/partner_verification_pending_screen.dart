import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import '../../../core/services/partner_api_service.dart';
import '../../../providers/auth_provider.dart';
import 'partner_onboarding_helpers.dart';

/// Verification status screen shown after submitting Store, Delivery, or Home/Repair onboarding.
/// - While pending: locks the partner on this screen waiting for admin approval or rejection
///   (or automatic rejection if admin takes no action within 24 hours).
/// - If approved: automatically unlocks `/home` so the partner can accept tasks.
/// - If rejected: shows "Admin rejected verification for <Category>" and a Resubmit button
///   that cleans up the unapproved/rejected state and redirects straight to `/login`.
/// - No Switch Account options are provided.
class PartnerVerificationPendingScreen extends StatefulWidget {
  final String categoryLabel;

  const PartnerVerificationPendingScreen({
    super.key,
    required this.categoryLabel,
  });

  @override
  State<PartnerVerificationPendingScreen> createState() =>
      _PartnerVerificationPendingScreenState();
}

class _PartnerVerificationPendingScreenState
    extends State<PartnerVerificationPendingScreen>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  late final AnimationController _pulseCtrl;
  Timer? _pollTimer;
  Timer? _countdownTimer;
  bool _checking = false;
  bool _resubmitting = false;
  Map<String, dynamic>? _visitInfo;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _pulseCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1400),
    )..repeat(reverse: true);
    _pollTimer = Timer.periodic(const Duration(seconds: 6), (_) {
      _checkStatus(silent: true);
    });
    _countdownTimer = Timer.periodic(const Duration(seconds: 30), (_) {
      if (!mounted) return;
      final user = context.read<AuthProvider>().user;
      if (user?.isPendingTimedOut24h == true) {
        _checkStatus(silent: true);
      } else {
        setState(() {});
      }
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _checkStatus(silent: true);
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && mounted) {
      _checkStatus(silent: true);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _pollTimer?.cancel();
    _countdownTimer?.cancel();
    _pulseCtrl.dispose();
    super.dispose();
  }

  Future<void> _checkStatus({bool silent = false}) async {
    if (_checking || !mounted) return;
    if (!silent) setState(() => _checking = true);
    try {
      final auth = context.read<AuthProvider>();
      await auth.refreshUser();
      final visitData = await PartnerApiService.getPartnerVerificationVisit();
      if (!mounted) return;
      if (visitData['hasCase'] == true) {
        setState(() => _visitInfo = visitData);
      }
      final user = auth.user;
      if (user != null && user.isPartnerOnboardingVerified) {
        context.go('/home');
        return;
      }
      if (!silent) {
        final isRej = user?.isPartnerOnboardingRejected == true ||
            user?.isPendingTimedOut24h == true;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor:
                isRej ? OnboardingPalette.danger : OnboardingPalette.black,
            content: Text(
              isRej
                  ? 'Admin rejected verification for ${_resolveCategoryTitle(user)}. Please tap Resubmit.'
                  : 'Verification is still under process. Please wait for Admin approval or rejection (within 24 hours).',
            ),
          ),
        );
      }
    } finally {
      if (mounted && !silent) setState(() => _checking = false);
    }
  }

  String _resolveCategoryTitle(dynamic user) {
    final baseCat = widget.categoryLabel.isNotEmpty &&
            widget.categoryLabel != 'Partner'
        ? widget.categoryLabel
        : formatPartnerCategoryTitle(user?.partnerCategory);
    final sub = user?.partnerSubcategory?.toString() ?? '';
    if (sub.isNotEmpty &&
        !baseCat.toLowerCase().contains(sub.replaceAll('_', ' ').toLowerCase())) {
      return '$baseCat (${formatPartnerSubcategoryLabel(sub)})';
    }
    return baseCat;
  }

  Future<void> _onResubmit() async {
    if (_resubmitting) return;
    setState(() => _resubmitting = true);
    try {
      await context.read<AuthProvider>().resubmitPartnerAndReturnToLogin();
      if (!mounted) return;
      context.go('/login');
    } finally {
      if (mounted) setState(() => _resubmitting = false);
    }
  }

  Future<void> _onBackPressed() async {
    final exit = await showLeaveOnboardingDialog(context);
    if (exit && mounted) {
      SystemNavigator.pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final user = context.watch<AuthProvider>().user;
    final timedOut24h = user?.isPendingTimedOut24h == true;
    final rejected = user?.isPartnerOnboardingRejected == true || timedOut24h;
    final resolvedCategory = _resolveCategoryTitle(user);
    final pendingRem = user?.pendingReviewRemaining;
    final pendingRemLabel = (pendingRem != null && pendingRem > Duration.zero)
        ? '${pendingRem.inHours}h ${(pendingRem.inMinutes % 60)}m left for admin review'
        : null;

    final rejectReason = user?.effectiveOnboardingRejectionReason ??
        (timedOut24h
            ? 'Request automatically rejected because admin did not take action within 24 hours.'
            : 'Your verification request did not meet verification requirements.');

    return Theme(
      data: OnboardingPalette.themeOverlay(context),
      child: PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) _onBackPressed();
        },
        child: Scaffold(
          backgroundColor: OnboardingPalette.bg,
          appBar: AppBar(
            backgroundColor: OnboardingPalette.bg,
            elevation: 0,
            automaticallyImplyLeading: false,
            title: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text(
                rejected ? 'Admin Rejected Verification' : 'Verification Under Process',
                maxLines: 1,
                softWrap: false,
              ),
            ),
          ),
          body: SafeArea(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 28),
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  minHeight: MediaQuery.of(context).size.height -
                      MediaQuery.of(context).padding.top -
                      MediaQuery.of(context).padding.bottom -
                      96,
                ),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Column(
                      children: [
                        const SizedBox(height: 12),
                        if (rejected)
                          Container(
                            width: 88,
                            height: 88,
                            decoration: const BoxDecoration(
                              color: OnboardingPalette.danger,
                              shape: BoxShape.circle,
                            ),
                            child: const Icon(
                              Icons.cancel_outlined,
                              size: 44,
                              color: Colors.white,
                            ),
                          )
                        else
                          ScaleTransition(
                            scale: Tween<double>(begin: 0.95, end: 1.05).animate(
                              CurvedAnimation(
                                  parent: _pulseCtrl, curve: Curves.easeInOut),
                            ),
                            child: Container(
                              width: 88,
                              height: 88,
                              decoration: const BoxDecoration(
                                color: OnboardingPalette.black,
                                shape: BoxShape.circle,
                              ),
                              child: const Icon(
                                Icons.hourglass_top_rounded,
                                size: 42,
                                color: Colors.white,
                              ),
                            ),
                          ),
                        const SizedBox(height: 20),
                        Text(
                          rejected
                              ? 'Admin Rejected Verification'
                              : 'Verification Under Process',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 22.5,
                            fontWeight: FontWeight.w900,
                            color: rejected
                                ? OnboardingPalette.danger
                                : OnboardingPalette.ink,
                            letterSpacing: -0.5,
                          ),
                        ),
                        const SizedBox(height: 10),
                        if (rejected)
                          Container(
                            width: double.infinity,
                            padding: const EdgeInsets.symmetric(
                                horizontal: 14, vertical: 10),
                            margin: const EdgeInsets.only(bottom: 10),
                            decoration: BoxDecoration(
                              color: OnboardingPalette.danger
                                  .withValues(alpha: 0.1),
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(
                                color: OnboardingPalette.danger
                                    .withValues(alpha: 0.45),
                              ),
                            ),
                            child: Text(
                              'Admin rejected verification for $resolvedCategory',
                              textAlign: TextAlign.center,
                              style: const TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w800,
                                color: OnboardingPalette.danger,
                              ),
                            ),
                          ),
                        Text(
                          rejected
                              ? 'Your $resolvedCategory request was not approved. Tap Resubmit below to return to Login and submit a fresh verification request.'
                              : 'Your $resolvedCategory verification request is under review by Workmate4u Admin.\n\nPlease wait on this screen for Admin approval or rejection. If no action is taken within 24 hours, the request will be automatically rejected.',
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            fontSize: 13.5,
                            color: OnboardingPalette.subInk,
                            height: 1.5,
                          ),
                        ),
                        const SizedBox(height: 18),
                        if (!rejected &&
                            _visitInfo != null &&
                            _visitInfo!['hasCase'] == true) ...[
                          Container(
                            width: double.infinity,
                            padding: const EdgeInsets.all(14),
                            margin: const EdgeInsets.only(bottom: 14),
                            decoration: BoxDecoration(
                              color: const Color(0xFFEFF6FF),
                              borderRadius: BorderRadius.circular(16),
                              border: Border.all(
                                  color: const Color(0xFF93C5FD), width: 1.2),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    const Icon(
                                        Icons.verified_user_outlined,
                                        color: Color(0xFF1D4ED8),
                                        size: 18),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: Text(
                                        'Case ${_visitInfo!['caseCode'] ?? ''} • ${(_visitInfo!['status'] ?? 'ASSIGNED').toString().replaceAll('_', ' ')}',
                                        style: const TextStyle(
                                          fontSize: 13,
                                          fontWeight: FontWeight.w800,
                                          color: Color(0xFF1E3A8A),
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                                if ((_visitInfo!['selectedTimeSlot'] ?? '')
                                    .toString()
                                    .isNotEmpty) ...[
                                  const SizedBox(height: 6),
                                  Text(
                                    'Scheduled Visit Slot: ${_visitInfo!['selectedTimeSlot']}',
                                    style: const TextStyle(
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.w700,
                                      color: Color(0xFF1D4ED8),
                                    ),
                                  ),
                                ],
                                if ((_visitInfo!['assignedAgentName'] ?? '')
                                    .toString()
                                    .isNotEmpty) ...[
                                  const SizedBox(height: 4),
                                  Text(
                                    'Verification Officer: ${_visitInfo!['assignedAgentName']}',
                                    style: const TextStyle(
                                      fontSize: 12.5,
                                      color: Color(0xFF334155),
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ],
                        if (rejected)
                          Container(
                            width: double.infinity,
                            padding: const EdgeInsets.all(15),
                            decoration: BoxDecoration(
                              color: const Color(0xFFFEF2F2),
                              borderRadius: BorderRadius.circular(18),
                              border: Border.all(
                                  color: OnboardingPalette.danger, width: 1.4),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Row(
                                  children: [
                                    Icon(Icons.info_outline_rounded,
                                        color: OnboardingPalette.danger,
                                        size: 20),
                                    SizedBox(width: 8),
                                    Expanded(
                                      child: Text(
                                        'Rejection Reason',
                                        style: TextStyle(
                                          fontSize: 13.5,
                                          fontWeight: FontWeight.w800,
                                          color: OnboardingPalette.danger,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 8),
                                Text(
                                  rejectReason,
                                  style: const TextStyle(
                                    fontSize: 13.5,
                                    color: OnboardingPalette.ink,
                                    fontWeight: FontWeight.w600,
                                    height: 1.45,
                                  ),
                                ),
                              ],
                            ),
                          )
                        else
                          Container(
                            padding: const EdgeInsets.all(16),
                            decoration: BoxDecoration(
                              color: OnboardingPalette.card,
                              borderRadius: BorderRadius.circular(18),
                              border: Border.all(
                                  color: OnboardingPalette.black, width: 1.3),
                            ),
                            child: Column(
                              children: [
                                _StepStatusRow(
                                  icon: Icons.check_circle_rounded,
                                  text: 'Request Submitted ($resolvedCategory)',
                                ),
                                const SizedBox(height: 12),
                                _StepStatusRow(
                                  icon: Icons.schedule_rounded,
                                  text: pendingRemLabel != null
                                      ? 'Admin Review in Progress ($pendingRemLabel)'
                                      : 'Waiting for Admin Approval (24h auto-reject limit)',
                                ),
                                const SizedBox(height: 12),
                                const _StepStatusRow(
                                  icon: Icons.lock_outline_rounded,
                                  text:
                                      'Tasks Unlock Automatically After Admin Approval',
                                ),
                              ],
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 22),
                    Column(
                      children: [
                        if (rejected) ...[
                          SizedBox(
                            width: double.infinity,
                            height: 52,
                            child: ElevatedButton.icon(
                              onPressed: _resubmitting ? null : _onResubmit,
                              icon: _resubmitting
                                  ? const SizedBox(
                                      width: 18,
                                      height: 18,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                        color: Colors.white,
                                      ),
                                    )
                                  : const Icon(Icons.login_rounded),
                              label: const Flexible(
                                child: Text(
                                  'Resubmit',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(height: 10),
                          SizedBox(
                            width: double.infinity,
                            height: 48,
                            child: OutlinedButton.icon(
                              onPressed:
                                  _checking ? null : () => _checkStatus(),
                              icon: const Icon(Icons.refresh_rounded, size: 18),
                              label: const Flexible(
                                child: Text(
                                  'Refresh Status',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ),
                          ),
                        ] else
                          SizedBox(
                            width: double.infinity,
                            height: 52,
                            child: ElevatedButton.icon(
                              onPressed:
                                  _checking ? null : () => _checkStatus(),
                              icon: _checking
                                  ? const SizedBox(
                                      width: 18,
                                      height: 18,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                        color: Colors.white,
                                      ),
                                    )
                                  : const Icon(Icons.refresh_rounded),
                              label: const Text('Check Verification Status'),
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _StepStatusRow extends StatelessWidget {
  final IconData icon;
  final String text;

  const _StepStatusRow({required this.icon, required this.text});

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Icon(icon, color: OnboardingPalette.black, size: 22),
        const SizedBox(width: 12),
        Expanded(
          child: Text(
            text,
            style: const TextStyle(
              fontSize: 13.5,
              fontWeight: FontWeight.w700,
              color: OnboardingPalette.ink,
            ),
          ),
        ),
      ],
    );
  }
}
