import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import '../../../features/partner/onboarding/partner_onboarding_helpers.dart';
import '../../../core/config/app_config.dart';
import '../../providers/auth_provider.dart';
import '../../../core/storage/storage_service.dart';
import '../../../core/theme/stitch_theme.dart';
import '../../../core/utils/legal_constants.dart';
import '../legal/privacy_screen.dart';
import '../legal/terms_screen.dart';

/// Mandatory full-screen verification gate shown right after creating an
/// account (Google Sign-In or incomplete Poster profile).
/// Styled with the Stitch Refined Cobalt Partner design system.
/// On Poster app (`!AppConfig.isPartnerApp`), also enforces mandatory:
///  1. Full Name
///  2. Mobile Number (10+ digits)
///  3. Gender (Male / Female / Other)
///  4. Date of Birth (strictly 18+ years old in India)
///  5. Mandatory legal & GPS consents
class GoogleAgeConsentScreen extends StatefulWidget {
  const GoogleAgeConsentScreen({super.key});

  @override
  State<GoogleAgeConsentScreen> createState() => _GoogleAgeConsentScreenState();
}

class _GoogleAgeConsentScreenState extends State<GoogleAgeConsentScreen> {
  final _nameCtrl = TextEditingController();
  final _phoneCtrl = TextEditingController();
  String? _gender;
  DateTime? _dob;
  bool _agreeTerms = false;
  bool _agreePrivacy = false;
  bool _agreeLocationConsent = false;
  bool _submitting = false;

  bool get _requirePosterProfileFields => !AppConfig.isPartnerApp;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final auth = context.read<AuthProvider>();
      final user = auth.user;
      final initialName = (user?.name ?? auth.pendingGoogleName ?? '').trim();
      if (initialName.isNotEmpty && _nameCtrl.text.isEmpty) {
        _nameCtrl.text = initialName;
      }
      if (user == null) return;
      if ((user.phone ?? '').trim().isNotEmpty && _phoneCtrl.text.isEmpty) {
        _phoneCtrl.text = user.phone!.trim();
      }
      final g = (user.gender ?? '').trim().toLowerCase();
      if ((g == 'male' || g == 'female' || g == 'other') && _gender == null) {
        setState(() => _gender = g);
      }
      if (user.dob != null && _dob == null && isEligibleAdultDob(user.dob!)) {
        setState(() => _dob = user.dob);
      }
    });
  }

  void _handleBackToLogin() {
    if (_submitting) return;
    context.read<AuthProvider>().cancelPendingGoogleAuth();
    final router = GoRouter.maybeOf(context);
    if (router != null) {
      context.go('/login');
    } else {
      Navigator.of(context).pop();
    }
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _phoneCtrl.dispose();
    super.dispose();
  }

  void _showError(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(msg),
        backgroundColor: StitchColors.error,
      ),
    );
  }

  Future<void> _pickDob() async {
    final maxDob = maxEligibleDob();
    final picked = await showDatePicker(
      context: context,
      initialDate: defaultInitialDob(currentDob: _dob),
      firstDate: DateTime(1920),
      lastDate: maxDob,
      helpText: 'Select Date of Birth (Must be 18+)',
    );
    if (picked != null && mounted) {
      setState(() => _dob = picked);
    }
  }

  Future<void> _submit() async {
    if (_requirePosterProfileFields) {
      if (_nameCtrl.text.trim().length < 2) {
        _showError('Please enter your full name (at least 2 characters).');
        return;
      }
      final phoneDigits = _phoneCtrl.text.replaceAll(RegExp(r'\D'), '');
      if (phoneDigits.length < 10) {
        _showError('Please enter a valid 10-digit mobile number.');
        return;
      }
      if (_gender == null || _gender!.isEmpty) {
        _showError('Please select your gender to continue.');
        return;
      }
    }
    if (_dob == null) {
      _showError('Please select your Date of Birth (must be 18+ years old).');
      return;
    }
    if (!isEligibleAdultDob(_dob!)) {
      _showError(kMinAgeErrorMessage);
      return;
    }
    if (!_agreeTerms || !_agreePrivacy || !_agreeLocationConsent) {
      _showError(
        'All consents are mandatory: 18+ Terms & Conditions, Privacy Policy, and GPS Location Consent.',
      );
      return;
    }

    setState(() => _submitting = true);
    await StorageService.setBool('location_tracking_consent', true);
    if (!mounted) return;

    final auth = context.read<AuthProvider>();
    final ok = await auth.submitGoogleAgeAndConsent(
      dob: _dob!,
      termsAcceptedAt: DateTime.now().toUtc().toIso8601String(),
      name: _requirePosterProfileFields ? _nameCtrl.text.trim() : null,
      phone: _requirePosterProfileFields ? _phoneCtrl.text.trim() : null,
      gender: _requirePosterProfileFields ? _gender : null,
    );
    if (!mounted) return;
    setState(() => _submitting = false);

    if (!ok) {
      _showError(auth.error ?? 'Could not save verification. Please try again.');
      return;
    }

    if (AppConfig.isPartnerApp && auth.user != null) {
      if (auth.user!.isPartnerOnboardingPending ||
          auth.user!.isPartnerOnboardingRejected) {
        context.go('/partner-verification-pending',
            extra: auth.user!.partnerCategory ?? 'Partner');
        return;
      }
      if (!auth.user!.isPartnerOnboardingVerified) {
        context.go('/partner-onboarding');
        return;
      }
    }
    context.go('/home');
  }

  void _openTerms() {
    final router = GoRouter.maybeOf(context);
    if (router != null) {
      context.push('/terms');
    } else {
      Navigator.of(context).push(
        MaterialPageRoute(builder: (_) => const TermsScreen()),
      );
    }
  }

  void _openPrivacy() {
    final router = GoRouter.maybeOf(context);
    if (router != null) {
      context.push('/privacy');
    } else {
      Navigator.of(context).push(
        MaterialPageRoute(builder: (_) => const PrivacyScreen()),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final email = context.select<AuthProvider, String?>(
      (a) => a.user?.email ?? a.pendingGoogleEmail,
    );
    final ageYears = _dob != null ? calculateAgeInYears(_dob!) : null;
    final ageValid = _dob != null && isEligibleAdultDob(_dob!);
    final bottomPad = MediaQuery.of(context).padding.bottom;

    return Theme(
      data: partnerStitchThemeOverlay(context),
      child: PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, _) {
          if (didPop) return;
          _handleBackToLogin();
        },
        child: Scaffold(
          backgroundColor: StitchColors.canvas,
          body: StitchMapCanvasBackground(
            child: Column(
              children: [
                PartnerStitchHeader(
                  title: _requirePosterProfileFields
                      ? 'Complete Profile'
                      : 'Partner Onboarding',
                  onBack: _submitting ? null : _handleBackToLogin,
                  showLogo: true,
                ),
                Expanded(
                  child: SingleChildScrollView(
                    padding: EdgeInsets.fromLTRB(16, 16, 16, bottomPad + 32),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // Header Copy
                        StitchFadeSlideIn(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              PartnerStitchEyebrow(
                                label: _requirePosterProfileFields
                                    ? 'Mandatory Profile & 18+ Consent'
                                    : '18+ Eligibility & Mandatory Consent',
                              ),
                              const SizedBox(height: 8),
                              Text(
                                _requirePosterProfileFields
                                    ? 'Complete Your Profile & Consent'
                                    : 'Confirm Age & Legal Consent',
                                style: const TextStyle(
                                  fontSize: 28,
                                  fontWeight: FontWeight.w700,
                                  color: StitchColors.onSurface,
                                  letterSpacing: -0.32,
                                  height: 1.21,
                                ),
                              ),
                              const SizedBox(height: 6),
                              Text(
                                _requirePosterProfileFields
                                    ? (email != null && email.isNotEmpty
                                        ? 'Before continuing with $email, enter your name, mobile number, gender, 18+ Date of Birth, and accept all mandatory terms.'
                                        : 'Enter your name, mobile number, gender, 18+ Date of Birth, and accept all mandatory terms to continue.')
                                    : (email != null && email.isNotEmpty
                                        ? 'Before continuing with $email, confirm your Date of Birth (18+ years old) and accept all mandatory terms.'
                                        : 'Confirm your Date of Birth (18+ years old) and accept all mandatory terms to continue.'),
                                style: const TextStyle(
                                  fontSize: 14,
                                  color: StitchColors.onSurfaceVariant,
                                  height: 1.43,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 16),

                        // Poster-only mandatory profile card
                        if (_requirePosterProfileFields) ...[
                          StitchFadeSlideIn(
                            delay: const Duration(milliseconds: 40),
                            child: PartnerStitchCard(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  const Text(
                                    'Profile Details (All Mandatory) *',
                                    style: TextStyle(
                                      fontSize: 16,
                                      fontWeight: FontWeight.w600,
                                      color: StitchColors.onSurface,
                                    ),
                                  ),
                                  const SizedBox(height: 14),
                                  PartnerStitchLabeledField(
                                    label: 'Full Name *',
                                    field: TextField(
                                      controller: _nameCtrl,
                                      enabled: !_submitting,
                                      textCapitalization:
                                          TextCapitalization.words,
                                      decoration: const InputDecoration(
                                        hintText: 'Enter your full name',
                                        prefixIcon: Icon(
                                          Icons.person_outline_rounded,
                                          size: 20,
                                        ),
                                      ),
                                    ),
                                  ),
                                  const SizedBox(height: 14),
                                  PartnerStitchLabeledField(
                                    label: 'Mobile Number *',
                                    field: TextField(
                                      controller: _phoneCtrl,
                                      enabled: !_submitting,
                                      keyboardType: TextInputType.phone,
                                      decoration: const InputDecoration(
                                        hintText:
                                            'Enter 10-digit mobile number',
                                        prefixIcon: Icon(
                                          Icons.phone_outlined,
                                          size: 20,
                                        ),
                                      ),
                                    ),
                                  ),
                                  const SizedBox(height: 14),
                                  PartnerStitchLabeledField(
                                    label: 'Gender *',
                                    field: Row(
                                      children: [
                                        for (final opt in const [
                                          ('male', 'Male'),
                                          ('female', 'Female'),
                                          ('other', 'Other'),
                                        ])
                                          Expanded(
                                            child: Padding(
                                              padding: EdgeInsets.only(
                                                right: opt.$1 == 'other'
                                                    ? 0
                                                    : 8,
                                              ),
                                              child: StitchPressScale(
                                                pressedScale: 0.97,
                                                onTap: _submitting
                                                    ? null
                                                    : () => setState(() =>
                                                        _gender = opt.$1),
                                                child: AnimatedContainer(
                                                  duration: const Duration(
                                                      milliseconds: 120),
                                                  padding: const EdgeInsets
                                                      .symmetric(vertical: 11),
                                                  decoration: BoxDecoration(
                                                    gradient: _gender == opt.$1
                                                        ? StitchColors
                                                            .cobaltGradient
                                                        : null,
                                                    color: _gender == opt.$1
                                                        ? null
                                                        : StitchColors
                                                            .surfaceLow,
                                                    borderRadius:
                                                        BorderRadius.circular(
                                                            14),
                                                    border: Border.all(
                                                      color: _gender == opt.$1
                                                          ? StitchColors.primary
                                                          : StitchColors
                                                              .outlineVariant,
                                                    ),
                                                  ),
                                                  alignment: Alignment.center,
                                                  child: Text(
                                                    opt.$2,
                                                    maxLines: 1,
                                                    overflow:
                                                        TextOverflow.ellipsis,
                                                    style: TextStyle(
                                                      fontSize: 13,
                                                      fontWeight:
                                                          FontWeight.w600,
                                                      color: _gender == opt.$1
                                                          ? Colors.white
                                                          : StitchColors
                                                              .onSurface,
                                                    ),
                                                  ),
                                                ),
                                              ),
                                            ),
                                          ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                          const SizedBox(height: 16),
                        ],

                        // Date of Birth Card
                        StitchFadeSlideIn(
                          delay: const Duration(milliseconds: 70),
                          child: PartnerStitchCard(
                            borderColor: _dob == null
                                ? StitchColors.outlineVariant
                                : (ageValid
                                    ? StitchColors.accentMintInk
                                        .withValues(alpha: 0.6)
                                    : StitchColors.error),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  mainAxisAlignment:
                                      MainAxisAlignment.spaceBetween,
                                  children: [
                                    const Flexible(
                                      child: Text(
                                        'Date of Birth (Must be 18+) *',
                                        style: TextStyle(
                                          fontSize: 14,
                                          fontWeight: FontWeight.w600,
                                          color: StitchColors.onSurface,
                                        ),
                                      ),
                                    ),
                                    if (ageValid)
                                      const Icon(
                                        Icons.verified_rounded,
                                        size: 18,
                                        color: StitchColors.accentMintInk,
                                      ),
                                  ],
                                ),
                                const SizedBox(height: 12),
                                InkWell(
                                  onTap: _submitting ? null : _pickDob,
                                  borderRadius: BorderRadius.circular(14),
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 12,
                                      vertical: 12,
                                    ),
                                    decoration: BoxDecoration(
                                      color: StitchColors.surfaceLow,
                                      borderRadius: BorderRadius.circular(14),
                                      border: Border.all(
                                        color: StitchColors.outlineVariant,
                                      ),
                                    ),
                                    child: Row(
                                      children: [
                                        const Icon(
                                          Icons.calendar_today_outlined,
                                          size: 20,
                                          color: StitchColors.primary,
                                        ),
                                        const SizedBox(width: 10),
                                        Expanded(
                                          child: Text(
                                            _dob != null
                                                ? DateFormat('dd MMM yyyy')
                                                    .format(_dob!)
                                                : 'Tap to select Date of Birth (Must be 18+)',
                                            style: TextStyle(
                                              fontSize: 15,
                                              fontWeight: _dob != null
                                                  ? FontWeight.w500
                                                  : FontWeight.w400,
                                              color: _dob != null
                                                  ? StitchColors.onSurface
                                                  : StitchColors
                                                      .onSurfaceVariant,
                                            ),
                                          ),
                                        ),
                                        const Icon(
                                          Icons.keyboard_arrow_down_rounded,
                                          color: StitchColors.primary,
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                                if (ageYears != null) ...[
                                  const SizedBox(height: 10),
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 10,
                                      vertical: 5,
                                    ),
                                    decoration: BoxDecoration(
                                      color: ageValid
                                          ? StitchColors.accentMint
                                          : StitchColors.errorContainer,
                                      borderRadius: BorderRadius.circular(999),
                                      border: Border.all(
                                        color: ageValid
                                            ? StitchColors.accentMintInk
                                                .withValues(alpha: 0.2)
                                            : StitchColors.error
                                                .withValues(alpha: 0.25),
                                      ),
                                    ),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Icon(
                                          ageValid
                                              ? Icons.check_circle_rounded
                                              : Icons.error_outline_rounded,
                                          size: 14,
                                          color: ageValid
                                              ? StitchColors.accentMintInk
                                              : StitchColors.error,
                                        ),
                                        const SizedBox(width: 6),
                                        Flexible(
                                          child: Text(
                                            ageValid
                                                ? 'Age verified: $ageYears years (18+ eligible)'
                                                : kMinAgeErrorMessage,
                                            style: TextStyle(
                                              fontSize: 12,
                                              fontWeight: FontWeight.w600,
                                              color: ageValid
                                                  ? StitchColors.accentMintInk
                                                  : StitchColors.error,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(height: 16),

                        // Mandatory Agreements Card
                        StitchFadeSlideIn(
                          delay: const Duration(milliseconds: 110),
                          child: PartnerStitchCard(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Text(
                                  'Mandatory Agreements (All Required) *',
                                  style: TextStyle(
                                    fontSize: 16,
                                    fontWeight: FontWeight.w600,
                                    color: StitchColors.onSurface,
                                  ),
                                ),
                                const SizedBox(height: 14),
                                _ConsentRow(
                                  value: _agreeTerms,
                                  onChanged: _submitting
                                      ? null
                                      : (v) => setState(
                                          () => _agreeTerms = v ?? false),
                                  child: Wrap(
                                    crossAxisAlignment:
                                        WrapCrossAlignment.center,
                                    children: [
                                      const Text(
                                        'I confirm I am 18+ years old and agree to the ',
                                        style: TextStyle(
                                          fontSize: 14,
                                          color: StitchColors.onSurface,
                                          height: 1.43,
                                        ),
                                      ),
                                      GestureDetector(
                                        onTap: _openTerms,
                                        child: const Text(
                                          'Terms & Conditions',
                                          style: TextStyle(
                                            fontSize: 14,
                                            color: StitchColors.primary,
                                            fontWeight: FontWeight.w600,
                                            decoration:
                                                TextDecoration.underline,
                                            decorationColor: Color(0x660046B8),
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                const Padding(
                                  padding: EdgeInsets.symmetric(vertical: 12),
                                  child: Divider(
                                    height: 1,
                                    color: StitchColors.outlineVariant,
                                  ),
                                ),
                                _ConsentRow(
                                  value: _agreePrivacy,
                                  onChanged: _submitting
                                      ? null
                                      : (v) => setState(
                                          () => _agreePrivacy = v ?? false),
                                  child: Wrap(
                                    crossAxisAlignment:
                                        WrapCrossAlignment.center,
                                    children: [
                                      const Text(
                                        'I have read and agree to the ',
                                        style: TextStyle(
                                          fontSize: 14,
                                          color: StitchColors.onSurface,
                                          height: 1.43,
                                        ),
                                      ),
                                      GestureDetector(
                                        onTap: _openPrivacy,
                                        child: const Text(
                                          'Privacy Policy',
                                          style: TextStyle(
                                            fontSize: 14,
                                            color: StitchColors.primary,
                                            fontWeight: FontWeight.w600,
                                            decoration:
                                                TextDecoration.underline,
                                            decorationColor: Color(0x660046B8),
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                const Padding(
                                  padding: EdgeInsets.symmetric(vertical: 12),
                                  child: Divider(
                                    height: 1,
                                    color: StitchColors.outlineVariant,
                                  ),
                                ),
                                _ConsentRow(
                                  value: _agreeLocationConsent,
                                  onChanged: _submitting
                                      ? null
                                      : (v) => setState(() =>
                                          _agreeLocationConsent = v ?? false),
                                  child: const Text(
                                    'I consent to GPS location tracking for physical & delivery tasks (10 km general / 30 km delivery radius matching & active-task tracking; remote Professional/Freelancer tasks are exempt).',
                                    style: TextStyle(
                                      fontSize: 14,
                                      color: StitchColors.onSurface,
                                      height: 1.43,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(height: 20),

                        // Primary Action
                        StitchFadeSlideIn(
                          delay: const Duration(milliseconds: 150),
                          child: PartnerStitchPrimaryButton(
                            label: 'Verify Age & Continue',
                            loading: _submitting,
                            trailingIcon: Icons.arrow_forward_rounded,
                            onPressed: _submit,
                          ),
                        ),
                      ],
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

class _ConsentRow extends StatelessWidget {
  final bool value;
  final ValueChanged<bool?>? onChanged;
  final Widget child;

  const _ConsentRow({
    required this.value,
    required this.onChanged,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onChanged == null ? null : () => onChanged!(!value),
      borderRadius: BorderRadius.circular(10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 24,
            height: 24,
            child: Checkbox(
              value: value,
              onChanged: onChanged,
              materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
              visualDensity: VisualDensity.compact,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(child: child),
        ],
      ),
    );
  }
}
