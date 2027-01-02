import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import '../services/partner_api_service.dart';
import '../../../shared/providers/auth_provider.dart';
import '../../../core/theme/stitch_theme.dart';
import 'partner_onboarding_helpers.dart';

/// Verification status screen (Stitch Refined Cobalt design):
/// - Floating hourglass hero animation matching CSS `floatSoft` (4s cycle, -4px).
/// - 3-step verification status card with mint check, cobalt schedule, and lock_open rows.
/// - Interactive inline cobalt status banner shown on "Check Verification Status" tap.
/// - Preserves 24h auto-reject polling, visit info card, and rejected Resubmit flow.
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
    with WidgetsBindingObserver {
  Timer? _pollTimer;
  Timer? _countdownTimer;
  bool _checking = false;
  bool _resubmitting = false;
  bool _showStatusBanner = false;
  Map<String, dynamic>? _visitInfo;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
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
        if (isRej) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              backgroundColor: StitchColors.error,
              content: Text(
                'Admin rejected verification for ${_resolveCategoryTitle(user)}. Please tap Resubmit.',
              ),
            ),
          );
        } else {
          setState(() => _showStatusBanner = true);
        }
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
        !baseCat
            .toLowerCase()
            .contains(sub.replaceAll('_', ' ').toLowerCase())) {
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
        ? '${pendingRem.inHours}h ${(pendingRem.inMinutes % 60)}m left'
        : null;

    final rejectReason = user?.effectiveOnboardingRejectionReason ??
        (timedOut24h
            ? 'Request automatically rejected because admin did not take action within 24 hours.'
            : 'Your verification request did not meet verification requirements.');

    final topPad = MediaQuery.of(context).padding.top;
    final bottomPad = MediaQuery.of(context).padding.bottom;

    return Theme(
      data: partnerStitchThemeOverlay(context),
      child: PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) _onBackPressed();
        },
        child: Scaffold(
          backgroundColor: StitchColors.canvas,
          body: StitchMapCanvasBackground(
            child: Column(
              children: [
                PartnerStitchHeader(
                  title: rejected
                      ? 'Admin Rejected Verification'
                      : 'Verification Under Process',
                  titleColor:
                      rejected ? StitchColors.error : StitchColors.primary,
                  showBack: false,
                  showLogo: true,
                ),
                Expanded(
                  child: SingleChildScrollView(
                    padding: EdgeInsets.fromLTRB(16, 32, 16, bottomPad + 28),
                    child: ConstrainedBox(
                      constraints: BoxConstraints(
                        minHeight: MediaQuery.of(context).size.height -
                            topPad -
                            bottomPad -
                            120,
                      ),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Column(
                            children: [
                              // Floating Hero Icon
                              if (rejected)
                                Container(
                                  width: 80,
                                  height: 80,
                                  decoration: BoxDecoration(
                                    color: StitchColors.error,
                                    shape: BoxShape.circle,
                                    boxShadow: [
                                      BoxShadow(
                                        color: StitchColors.error
                                            .withValues(alpha: 0.28),
                                        blurRadius: 18,
                                        offset: const Offset(0, 8),
                                      ),
                                    ],
                                    border: Border.all(
                                      color: StitchColors.errorContainer,
                                      width: 8,
                                    ),
                                  ),
                                  child: const Icon(
                                    Icons.cancel_outlined,
                                    size: 38,
                                    color: Colors.white,
                                  ),
                                )
                              else
                                StitchHeroBob(
                                  offset: 4,
                                  duration: const Duration(milliseconds: 2000),
                                  child: Container(
                                    width: 96,
                                    height: 96,
                                    decoration: const BoxDecoration(
                                      color: StitchColors.surfaceLow,
                                      shape: BoxShape.circle,
                                    ),
                                    alignment: Alignment.center,
                                    child: Container(
                                      width: 80,
                                      height: 80,
                                      decoration: BoxDecoration(
                                        gradient: const LinearGradient(
                                          colors: [
                                            StitchColors.primary,
                                            StitchColors.primaryContainer,
                                          ],
                                          begin: Alignment.topLeft,
                                          end: Alignment.bottomRight,
                                        ),
                                        shape: BoxShape.circle,
                                        boxShadow: [
                                          BoxShadow(
                                            color: StitchColors.primary
                                                .withValues(alpha: 0.30),
                                            blurRadius: 20,
                                            offset: const Offset(0, 8),
                                          ),
                                        ],
                                      ),
                                      child: const Icon(
                                        Icons.hourglass_empty_rounded,
                                        size: 36,
                                        color: Colors.white,
                                      ),
                                    ),
                                  ),
                                ),
                              const SizedBox(height: 18),

                              // Headline + Body Copy
                              Text(
                                rejected
                                    ? 'Admin Rejected Verification'
                                    : 'Verification Under Process',
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  fontSize: 22,
                                  fontWeight: FontWeight.w600,
                                  color: rejected
                                      ? StitchColors.error
                                      : StitchColors.onSurface,
                                  letterSpacing: -0.18,
                                  height: 1.27,
                                ),
                              ),
                              const SizedBox(height: 8),
                              if (rejected)
                                Container(
                                  width: double.infinity,
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 14,
                                    vertical: 10,
                                  ),
                                  margin: const EdgeInsets.only(bottom: 10),
                                  decoration: BoxDecoration(
                                    color: StitchColors.errorContainer,
                                    borderRadius: BorderRadius.circular(14),
                                    border: Border.all(
                                      color: StitchColors.error
                                          .withValues(alpha: 0.45),
                                    ),
                                  ),
                                  child: Text(
                                    'Admin rejected verification for $resolvedCategory',
                                    textAlign: TextAlign.center,
                                    style: const TextStyle(
                                      fontSize: 13.5,
                                      fontWeight: FontWeight.w600,
                                      color: StitchColors.onErrorContainer,
                                    ),
                                  ),
                                ),
                              ConstrainedBox(
                                constraints:
                                    const BoxConstraints(maxWidth: 320),
                                child: Text(
                                  rejected
                                      ? 'Your $resolvedCategory request was not approved. Tap Resubmit below to return to Login and submit a fresh verification request.'
                                      : 'Your $resolvedCategory verification request is under review by WorkMate4U Admin.',
                                  textAlign: TextAlign.center,
                                  style: const TextStyle(
                                    fontSize: 14,
                                    color: StitchColors.onSurfaceVariant,
                                    height: 1.43,
                                  ),
                                ),
                              ),
                              if (!rejected) ...[
                                const SizedBox(height: 8),
                                ConstrainedBox(
                                  constraints:
                                      const BoxConstraints(maxWidth: 320),
                                  child: const Text(
                                    'Please wait on this screen for Admin approval or rejection. If no action is taken within 24 hours, the request will be automatically rejected.',
                                    textAlign: TextAlign.center,
                                    style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w600,
                                      color: StitchColors.onSurfaceVariant,
                                      height: 1.38,
                                    ),
                                  ),
                                ),
                              ],
                              const SizedBox(height: 20),

                              // Visit Info Card (if assigned)
                              if (!rejected &&
                                  _visitInfo != null &&
                                  _visitInfo!['hasCase'] == true) ...[
                                StitchFadeSlideIn(
                                  child: PartnerStitchCard(
                                    padding: const EdgeInsets.all(14),
                                    borderColor: StitchColors.primaryContainer
                                        .withValues(alpha: 0.4),
                                    color: StitchColors.surfaceLow,
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Row(
                                          children: [
                                            const Icon(
                                              Icons.verified_user_outlined,
                                              color: StitchColors.primary,
                                              size: 18,
                                            ),
                                            const SizedBox(width: 8),
                                            Expanded(
                                              child: Text(
                                                'Case ${_visitInfo!['caseCode'] ?? ''} • ${(_visitInfo!['status'] ?? 'ASSIGNED').toString().replaceAll('_', ' ')}',
                                                style: const TextStyle(
                                                  fontSize: 13,
                                                  fontWeight: FontWeight.w600,
                                                  color: StitchColors.primary,
                                                ),
                                              ),
                                            ),
                                          ],
                                        ),
                                        if ((_visitInfo!['selectedTimeSlot'] ??
                                                '')
                                            .toString()
                                            .isNotEmpty) ...[
                                          const SizedBox(height: 6),
                                          Text(
                                            'Scheduled Visit Slot: ${_visitInfo!['selectedTimeSlot']}',
                                            style: const TextStyle(
                                              fontSize: 12.5,
                                              fontWeight: FontWeight.w600,
                                              color: StitchColors.onSurface,
                                            ),
                                          ),
                                        ],
                                        if ((_visitInfo!['assignedAgentName'] ??
                                                '')
                                            .toString()
                                            .isNotEmpty) ...[
                                          const SizedBox(height: 4),
                                          Text(
                                            'Verification Officer: ${_visitInfo!['assignedAgentName']}',
                                            style: const TextStyle(
                                              fontSize: 12.5,
                                              color:
                                                  StitchColors.onSurfaceVariant,
                                            ),
                                          ),
                                        ],
                                      ],
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 14),
                              ],

                              // Rejection Reason Card or 3-Step Verification Status Card
                              if (rejected)
                                StitchFadeSlideIn(
                                  child: PartnerStitchCard(
                                    borderColor: StitchColors.error,
                                    borderWidth: 1.4,
                                    color: const Color(0xFFFEF2F2),
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        const Row(
                                          children: [
                                            Icon(
                                              Icons.info_outline_rounded,
                                              color: StitchColors.error,
                                              size: 20,
                                            ),
                                            SizedBox(width: 8),
                                            Expanded(
                                              child: Text(
                                                'Rejection Reason',
                                                style: TextStyle(
                                                  fontSize: 14,
                                                  fontWeight: FontWeight.w600,
                                                  color: StitchColors.error,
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
                                            color: StitchColors.onSurface,
                                            fontWeight: FontWeight.w500,
                                            height: 1.45,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                )
                              else
                                StitchFadeSlideIn(
                                  child: PartnerStitchCard(
                                    borderColor: StitchColors.primary
                                        .withValues(alpha: 0.5),
                                    child: Column(
                                      children: [
                                        _StepStatusRow(
                                          icon: Icons.check_rounded,
                                          iconBg: StitchColors.accentMint,
                                          iconColor: StitchColors.accentMintInk,
                                          text:
                                              'Request Submitted ($resolvedCategory)',
                                          textColor: StitchColors.onSurface,
                                        ),
                                        const SizedBox(height: 12),
                                        _StepStatusRow(
                                          icon: Icons.schedule_rounded,
                                          iconBg: StitchColors.surfaceLow,
                                          iconColor: StitchColors.primary,
                                          text: pendingRemLabel != null
                                              ? 'Admin Review in Progress ($pendingRemLabel)'
                                              : 'Admin Review in Progress (24h auto-reject limit)',
                                          textColor: StitchColors.onSurface,
                                        ),
                                        const SizedBox(height: 12),
                                        const _StepStatusRow(
                                          icon: Icons.lock_open_rounded,
                                          iconBg: StitchColors.surfaceLow,
                                          iconColor:
                                              StitchColors.onSurfaceVariant,
                                          text:
                                              'Tasks Unlock Automatically After Admin Approval',
                                          textColor:
                                              StitchColors.onSurfaceVariant,
                                        ),
                                      ],
                                    ),
                                  ),
                                ),

                              // Interactive Status Toast Banner (shown when tapping Check Status while pending)
                              if (!rejected && _showStatusBanner) ...[
                                const SizedBox(height: 14),
                                StitchFadeSlideIn(
                                  child: Container(
                                    width: double.infinity,
                                    padding: const EdgeInsets.all(14),
                                    decoration: BoxDecoration(
                                      gradient: StitchColors.cobaltGradient,
                                      borderRadius: BorderRadius.circular(20),
                                      boxShadow: [
                                        BoxShadow(
                                          color: StitchColors.primary
                                              .withValues(alpha: 0.25),
                                          blurRadius: 14,
                                          offset: const Offset(0, 5),
                                        ),
                                      ],
                                    ),
                                    child: const Text(
                                      'Verification is still under process. Please wait for Admin approval or rejection (within 24 hours).',
                                      style: TextStyle(
                                        fontSize: 12.5,
                                        fontWeight: FontWeight.w600,
                                        color: Colors.white,
                                        height: 1.4,
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ],
                          ),

                          // Bottom Action Buttons
                          Padding(
                            padding: const EdgeInsets.only(top: 24),
                            child: Column(
                              children: [
                                if (rejected) ...[
                                  PartnerStitchPrimaryButton(
                                    label: 'Resubmit',
                                    loading: _resubmitting,
                                    leadingIcon: Icons.login_rounded,
                                    onPressed: _onResubmit,
                                  ),
                                  const SizedBox(height: 10),
                                  SizedBox(
                                    width: double.infinity,
                                    height: 48,
                                    child: OutlinedButton.icon(
                                      onPressed: _checking
                                          ? null
                                          : () => _checkStatus(),
                                      style: OutlinedButton.styleFrom(
                                        foregroundColor: StitchColors.primary,
                                        side: const BorderSide(
                                          color: StitchColors.outlineVariant,
                                        ),
                                        shape: RoundedRectangleBorder(
                                          borderRadius:
                                              BorderRadius.circular(999),
                                        ),
                                        backgroundColor:
                                            StitchColors.surfaceLowest,
                                      ),
                                      icon: const Icon(
                                        Icons.refresh_rounded,
                                        size: 18,
                                      ),
                                      label: const Text(
                                        'Refresh Status',
                                        style: TextStyle(
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                    ),
                                  ),
                                ] else
                                  PartnerStitchPrimaryButton(
                                    label: 'Check Verification Status',
                                    loading: _checking,
                                    leadingIcon: Icons.refresh_rounded,
                                    onPressed: () => _checkStatus(),
                                  ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _StepStatusRow extends StatelessWidget {
  final IconData icon;
  final Color iconBg;
  final Color iconColor;
  final String text;
  final Color textColor;

  const _StepStatusRow({
    required this.icon,
    required this.iconBg,
    required this.iconColor,
    required this.text,
    required this.textColor,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Container(
          width: 28,
          height: 28,
          decoration: BoxDecoration(
            color: iconBg,
            shape: BoxShape.circle,
          ),
          alignment: Alignment.center,
          child: Icon(icon, color: iconColor, size: 16),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Text(
            text,
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w600,
              color: textColor,
              height: 1.35,
            ),
          ),
        ),
      ],
    );
  }
}
