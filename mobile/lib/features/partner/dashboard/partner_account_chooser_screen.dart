import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import '../../../shared/providers/auth_provider.dart';
import '../../../core/theme/app_theme.dart';
import '../onboarding/partner_onboarding_helpers.dart';

/// Shown when the user signs into the Partner app and owns more than one
/// Partner category account (e.g. Delivery Partner + Home Service Partner)
/// under the same Aadhaar / PAN / phone identity.
class PartnerAccountChooserScreen extends StatefulWidget {
  const PartnerAccountChooserScreen({super.key});

  @override
  State<PartnerAccountChooserScreen> createState() =>
      _PartnerAccountChooserScreenState();
}

class _PartnerAccountChooserScreenState
    extends State<PartnerAccountChooserScreen> {
  String? _selectingId;

  IconData _iconForCategory(String cat) {
    switch (cat.toLowerCase()) {
      case 'delivery':
        return Icons.delivery_dining_rounded;
      case 'home':
        return Icons.home_repair_service_rounded;
      case 'repair':
        return Icons.build_circle_outlined;
      case 'store':
        return Icons.storefront_rounded;
      case 'freelancer':
        return Icons.work_outline_rounded;
      default:
        return Icons.badge_outlined;
    }
  }

  String _titleForCategory(String cat) {
    switch (cat.toLowerCase()) {
      case 'delivery':
        return 'Delivery Partner';
      case 'home':
        return 'Home Service Partner';
      case 'repair':
        return 'Repair & Maintenance';
      case 'store':
        return 'Store Partner';
      case 'freelancer':
        return 'Freelancer Partner';
      default:
        return 'Partner Account';
    }
  }

  Color _accentForCategory(String cat) {
    switch (cat.toLowerCase()) {
      case 'delivery':
        return const Color(0xFF1E40AF);
      case 'home':
        return const Color(0xFF047857);
      case 'repair':
        return const Color(0xFFB45309);
      case 'store':
        return const Color(0xFF6D28D9);
      case 'freelancer':
        return const Color(0xFF0F766E);
      default:
        return OnboardingPalette.black;
    }
  }

  Future<void> _selectAccount(String targetId) async {
    if (_selectingId != null) return;
    setState(() => _selectingId = targetId);
    final auth = context.read<AuthProvider>();
    final ok = await auth.selectPartnerAccount(targetId);
    if (!mounted) return;
    setState(() => _selectingId = null);
    if (!ok) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(auth.error ?? 'Could not open selected account'),
          backgroundColor: AppColors.danger,
        ),
      );
      return;
    }
    final u = auth.user;
    if (u != null && u.isPartnerOnboardingVerified) {
      context.go('/home');
    } else if (u != null &&
        (u.isPartnerOnboardingPending || u.isPartnerOnboardingRejected)) {
      context.go('/partner-verification-pending',
          extra: u.partnerCategory ?? 'Partner');
    } else {
      context.go('/partner-onboarding');
    }
  }

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthProvider>();
    final accounts = auth.pendingPartnerAccounts;

    return Theme(
      data: OnboardingPalette.themeOverlay(context),
      child: PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, _) async {
          if (didPop) return;
          await context.read<AuthProvider>().logout();
          if (context.mounted) context.go('/login');
        },
        child: Scaffold(
          backgroundColor: OnboardingPalette.bg,
          appBar: AppBar(
            backgroundColor: OnboardingPalette.bg,
            leading: IconButton(
              icon: const Icon(Icons.arrow_back_rounded),
              onPressed: () async {
                await context.read<AuthProvider>().logout();
                if (context.mounted) context.go('/login');
              },
            ),
            title: const Text(
              'Choose Partner Account',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          body: SafeArea(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(18, 12, 18, 28),
              children: [
                const Text(
                  'Multiple Partner accounts found',
                  style: TextStyle(
                    fontSize: 21,
                    fontWeight: FontWeight.w800,
                    color: OnboardingPalette.black,
                    letterSpacing: -0.3,
                  ),
                ),
                const SizedBox(height: 6),
                const Text(
                  'Select which Partner category account you want to open right now.',
                  style: TextStyle(
                    fontSize: 13.5,
                    color: OnboardingPalette.subInk,
                    height: 1.4,
                  ),
                ),
                const SizedBox(height: 18),
                for (final acc in accounts) ...[
                  Builder(
                    builder: (context) {
                      final id = acc['id']?.toString() ?? '';
                      final cat =
                          (acc['partnerCategory']?.toString() ?? '').toLowerCase();
                      final sub = (acc['partnerSubcategory']?.toString() ?? '').trim();
                      final storeName = (acc['storeName']?.toString() ?? '').trim();
                      final email = acc['email']?.toString() ?? '';
                      final status =
                          (acc['onboardingStatus']?.toString() ?? 'pending')
                              .toLowerCase();
                      final isVerified = status == 'verified';
                      final isRejected = status == 'rejected';
                      final accent = _accentForCategory(cat);
                      final isBusy = _selectingId == id;

                      return Padding(
                        padding: const EdgeInsets.only(bottom: 12),
                        child: InkWell(
                          onTap: _selectingId == null
                              ? () => _selectAccount(id)
                              : null,
                          borderRadius: BorderRadius.circular(18),
                          child: Container(
                            padding: const EdgeInsets.all(16),
                            decoration: BoxDecoration(
                              color: OnboardingPalette.card,
                              borderRadius: BorderRadius.circular(18),
                              border: Border.all(
                                color: isVerified
                                    ? OnboardingPalette.black
                                    : OnboardingPalette.border,
                                width: isVerified ? 1.8 : 1.2,
                              ),
                            ),
                            child: Row(
                              children: [
                                Container(
                                  width: 54,
                                  height: 54,
                                  decoration: BoxDecoration(
                                    color: accent.withValues(alpha: 0.12),
                                    borderRadius: BorderRadius.circular(14),
                                  ),
                                  child: Icon(
                                    _iconForCategory(cat),
                                    color: accent,
                                    size: 28,
                                  ),
                                ),
                                const SizedBox(width: 14),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        _titleForCategory(cat),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          fontSize: 16,
                                          fontWeight: FontWeight.w800,
                                          color: OnboardingPalette.black,
                                        ),
                                      ),
                                      if (storeName.isNotEmpty || sub.isNotEmpty) ...[
                                        const SizedBox(height: 2),
                                        Text(
                                          storeName.isNotEmpty
                                              ? storeName
                                              : formatPartnerSubcategoryLabel(sub),
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                            fontSize: 13,
                                            fontWeight: FontWeight.w700,
                                            color: OnboardingPalette.ink,
                                          ),
                                        ),
                                      ],
                                      if (email.isNotEmpty) ...[
                                        const SizedBox(height: 2),
                                        Text(
                                          email,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                            fontSize: 12,
                                            color: OnboardingPalette.subInk,
                                          ),
                                        ),
                                      ],
                                      const SizedBox(height: 6),
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                            horizontal: 8, vertical: 3),
                                        decoration: BoxDecoration(
                                          color: (isVerified
                                                  ? AppColors.success
                                                  : isRejected
                                                      ? AppColors.danger
                                                      : AppColors.warning)
                                              .withValues(alpha: 0.14),
                                          borderRadius: BorderRadius.circular(6),
                                        ),
                                        child: Text(
                                          isVerified
                                              ? 'Verified Partner'
                                              : isRejected
                                                  ? 'Rejected — Action Needed'
                                                  : 'Verification Pending',
                                          style: TextStyle(
                                            fontSize: 11,
                                            fontWeight: FontWeight.w700,
                                            color: isVerified
                                                ? AppColors.success
                                                : isRejected
                                                    ? AppColors.danger
                                                    : AppColors.warning,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(width: 8),
                                if (isBusy)
                                  const SizedBox(
                                    width: 22,
                                    height: 22,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2.2,
                                      color: OnboardingPalette.black,
                                    ),
                                  )
                                else
                                  const Icon(
                                    Icons.arrow_forward_ios_rounded,
                                    size: 16,
                                    color: OnboardingPalette.black,
                                  ),
                              ],
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
