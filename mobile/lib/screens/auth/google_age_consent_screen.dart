import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import '../../core/app_config.dart';
import '../../providers/auth_provider.dart';
import '../../services/storage_service.dart';
import '../../utils/legal_constants.dart';
import '../legal/privacy_screen.dart';
import '../legal/terms_screen.dart';

/// Mandatory full-screen verification gate shown right after creating an
/// account via Google Sign-In. Collects ONLY:
///  1. Date of Birth (strictly 18+ years old in India)
///  2. Mandatory acceptance of Terms & Conditions (18+ confirmation)
///  3. Mandatory acceptance of Privacy Policy
///  4. Mandatory GPS location tracking consent
class GoogleAgeConsentScreen extends StatefulWidget {
  const GoogleAgeConsentScreen({super.key});

  @override
  State<GoogleAgeConsentScreen> createState() => _GoogleAgeConsentScreenState();
}

class _GoogleAgeConsentScreenState extends State<GoogleAgeConsentScreen> {
  DateTime? _dob;
  bool _agreeTerms = false;
  bool _agreePrivacy = false;
  bool _agreeLocationConsent = false;
  bool _submitting = false;

  void _showError(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(msg),
        backgroundColor: const Color(0xFFB91C1C),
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
      (a) => a.user?.email,
    );
    final ageYears = _dob != null ? calculateAgeInYears(_dob!) : null;
    final ageValid = _dob != null && isEligibleAdultDob(_dob!);

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        _showError(
          'Date of Birth (18+) and mandatory consents are required to continue.',
        );
      },
      child: Scaffold(
        backgroundColor: const Color(0xFFF2F0EF),
        body: SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 24, 20, 28),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                  decoration: BoxDecoration(
                    color: Colors.black,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: const Text(
                    '18+ ELIGIBILITY & MANDATORY CONSENT',
                    style: TextStyle(
                      color: Color(0xFFF2F0EF),
                      fontSize: 10.5,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 0.6,
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                const Text(
                  'Confirm Age & Legal Consent',
                  style: TextStyle(
                    fontSize: 24,
                    fontWeight: FontWeight.w800,
                    color: Colors.black,
                    letterSpacing: -0.4,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  email != null && email.isNotEmpty
                      ? 'Before continuing with $email, confirm your Date of Birth (18+ years old) and accept all mandatory terms.'
                      : 'Confirm your Date of Birth (18+ years old) and accept all mandatory terms to continue.',
                  style: const TextStyle(
                    fontSize: 13.5,
                    color: Color(0xFF3F3D3B),
                    height: 1.45,
                  ),
                ),
                const SizedBox(height: 22),

                // ── Date of Birth (18+ Mandatory) Card ───────────────────
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: _dob == null
                          ? Colors.black26
                          : (ageValid
                              ? const Color(0xFF15803D)
                              : const Color(0xFFB91C1C)),
                      width: 1.4,
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Date of Birth (Must be 18+) *',
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w800,
                          color: Colors.black,
                        ),
                      ),
                      const SizedBox(height: 10),
                      InkWell(
                        onTap: _submitting ? null : _pickDob,
                        borderRadius: BorderRadius.circular(10),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 14, vertical: 14),
                          decoration: BoxDecoration(
                            color: const Color(0xFFF2F0EF),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: Colors.black26),
                          ),
                          child: Row(
                            children: [
                              const Icon(Icons.calendar_today_rounded,
                                  size: 18, color: Colors.black),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Text(
                                  _dob != null
                                      ? DateFormat('dd MMM yyyy').format(_dob!)
                                      : 'Tap to select Date of Birth (Must be 18+)',
                                  style: TextStyle(
                                    fontSize: 14.5,
                                    fontWeight: _dob != null
                                        ? FontWeight.w700
                                        : FontWeight.w500,
                                    color: _dob != null
                                        ? Colors.black
                                        : const Color(0xFF57534E),
                                  ),
                                ),
                              ),
                              const Icon(Icons.keyboard_arrow_down_rounded,
                                  color: Colors.black),
                            ],
                          ),
                        ),
                      ),
                      if (ageYears != null) ...[
                        const SizedBox(height: 8),
                        Text(
                          ageValid
                              ? 'Age verified: $ageYears years (18+ eligible)'
                              : kMinAgeErrorMessage,
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: ageValid
                                ? const Color(0xFF15803D)
                                : const Color(0xFFB91C1C),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),

                const SizedBox(height: 16),

                // ── Mandatory Legal Consents Card ────────────────────────
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: Colors.black26),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Padding(
                        padding: EdgeInsets.only(bottom: 6),
                        child: Text(
                          'Mandatory Agreements (All Required) *',
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w800,
                            color: Colors.black,
                          ),
                        ),
                      ),
                      _ConsentRow(
                        value: _agreeTerms,
                        onChanged: _submitting
                            ? null
                            : (v) => setState(() => _agreeTerms = v ?? false),
                        child: Wrap(
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            const Text(
                              'I confirm I am 18+ years old and agree to the ',
                              style: TextStyle(
                                fontSize: 12.5,
                                color: Colors.black87,
                                height: 1.4,
                              ),
                            ),
                            GestureDetector(
                              onTap: _openTerms,
                              child: const Text(
                                'Terms & Conditions',
                                style: TextStyle(
                                  fontSize: 12.5,
                                  color: Colors.black,
                                  fontWeight: FontWeight.w800,
                                  decoration: TextDecoration.underline,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const Divider(height: 14, color: Color(0xFFE7E5E4)),
                      _ConsentRow(
                        value: _agreePrivacy,
                        onChanged: _submitting
                            ? null
                            : (v) => setState(() => _agreePrivacy = v ?? false),
                        child: Wrap(
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            const Text(
                              'I have read and agree to the ',
                              style: TextStyle(
                                fontSize: 12.5,
                                color: Colors.black87,
                                height: 1.4,
                              ),
                            ),
                            GestureDetector(
                              onTap: _openPrivacy,
                              child: const Text(
                                'Privacy Policy',
                                style: TextStyle(
                                  fontSize: 12.5,
                                  color: Colors.black,
                                  fontWeight: FontWeight.w800,
                                  decoration: TextDecoration.underline,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const Divider(height: 14, color: Color(0xFFE7E5E4)),
                      _ConsentRow(
                        value: _agreeLocationConsent,
                        onChanged: _submitting
                            ? null
                            : (v) => setState(
                                () => _agreeLocationConsent = v ?? false),
                        child: const Text(
                          'I consent to GPS location tracking (10 km general / 30 km delivery radius matching & active-task tracking while using the app).',
                          style: TextStyle(
                            fontSize: 12.5,
                            color: Colors.black87,
                            height: 1.4,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),

                const SizedBox(height: 24),
                SizedBox(
                  width: double.infinity,
                  height: 54,
                  child: ElevatedButton(
                    onPressed: _submitting ? null : _submit,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Colors.black,
                      foregroundColor: const Color(0xFFF2F0EF),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                      elevation: 0,
                    ),
                    child: _submitting
                        ? const SizedBox(
                            width: 22,
                            height: 22,
                            child: CircularProgressIndicator(
                              strokeWidth: 2.2,
                              color: Color(0xFFF2F0EF),
                            ),
                          )
                        : const Text(
                            'Verify Age & Continue',
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w800,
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
      borderRadius: BorderRadius.circular(8),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Checkbox(
              value: value,
              onChanged: onChanged,
              activeColor: Colors.black,
              checkColor: const Color(0xFFF2F0EF),
              side: const BorderSide(color: Colors.black54, width: 1.4),
              visualDensity: VisualDensity.compact,
            ),
            const SizedBox(width: 4),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.only(top: 6),
                child: child,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
