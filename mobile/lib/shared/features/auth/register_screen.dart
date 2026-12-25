import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import '../../../core/config/app_config.dart';
import '../../providers/auth_provider.dart';
import '../../../core/storage/storage_service.dart';
import '../../../core/utils/legal_constants.dart';
import '../../widgets/gradient_button.dart';

class RegisterScreen extends StatefulWidget {
  const RegisterScreen({super.key});

  @override
  State<RegisterScreen> createState() => _RegisterScreenState();
}

class _RegisterScreenState extends State<RegisterScreen> {
  final _formKey = GlobalKey<FormState>();
  final _nameCtrl = TextEditingController();
  final _emailCtrl = TextEditingController();
  final _phoneCtrl = TextEditingController();
  final _passwordCtrl = TextEditingController();
  final _referralCtrl = TextEditingController();
  bool _obscure = true;
  bool _agreeTerms = false;
  bool _agreePrivacy = false;
  bool _agreeLocationConsent = false;
  DateTime? _dob;
  String? _gender;
  bool _showEmailForm = false; // email form hidden until user taps "Register with email"

  @override
  void dispose() {
    _nameCtrl.dispose();
    _emailCtrl.dispose();
    _phoneCtrl.dispose();
    _passwordCtrl.dispose();
    _referralCtrl.dispose();
    super.dispose();
  }

  Future<void> _signUpWithGoogle() async {
    final auth = context.read<AuthProvider>();
    final ok = await auth.loginWithGoogle();
    if (!mounted) return;
    if (!ok && auth.error != null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(auth.error!)),
      );
    }
    // On success: redirect guard navigates to /auth-success
  }

  Future<void> _register() async {
    if (!_formKey.currentState!.validate()) return;
    if (!AppConfig.isPartnerApp && (_gender == null || _gender!.isEmpty)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please select your gender')),
      );
      return;
    }
    if (_dob == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
            content: Text('Please select your date of birth')),
      );
      return;
    }
    if (!isEligibleAdultDob(_dob!)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
            content: Text(kMinAgeErrorMessage)),
      );
      return;
    }
    if (!_agreeTerms) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please accept the terms & conditions')),
      );
      return;
    }
    if (!_agreePrivacy) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please accept the Privacy Policy')),
      );
      return;
    }
    if (!_agreeLocationConsent) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
              'Please consent to location tracking for nearby task matching (10 km / 30 km) & active tasks'),
        ),
      );
      return;
    }

    await StorageService.setBool('location_tracking_consent', true);
    if (!mounted) return;

    final auth = context.read<AuthProvider>();
    final ok = await auth.register(
      name: _nameCtrl.text,
      email: _emailCtrl.text,
      password: _passwordCtrl.text,
      phone: _phoneCtrl.text.trim(),
      dob: _dob != null ? DateFormat('yyyy-MM-dd').format(_dob!) : null,
      gender: _gender,
      referralCode: _referralCtrl.text.isNotEmpty ? _referralCtrl.text : null,
      termsAcceptedAt: DateTime.now().toUtc().toIso8601String(),
    );

    if (!mounted) return;

    if (!ok) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(auth.error ?? 'Registration failed')),
      );
    }
    // On success: redirect guard navigates to /auth-success
  }

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthProvider>();

    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // ── Top bar ──────────────────────────────────────────────────
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 8, 24, 0),
              child: IconButton(
                icon: const Icon(Icons.arrow_back_ios_new_rounded,
                    size: 20, color: Color(0xFF1E293B)),
                onPressed: () => context.pop(),
              ),
            ),

            // ── Scrollable form ───────────────────────────────────────────
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(24, 12, 24, 32),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // ── Heading ──────────────────────────────────────────
                    const Text(
                      'Create your account',
                      style: TextStyle(
                        fontSize: 24,
                        fontWeight: FontWeight.w800,
                        color: Color(0xFF1E293B),
                        letterSpacing: -0.4,
                      ),
                    ),
                    const SizedBox(height: 4),
                    RichText(
                      text: const TextSpan(
                        style: TextStyle(
                            fontSize: 14, color: Color(0xFF64748B)),
                        children: [
                          TextSpan(text: 'Join '),
                          TextSpan(
                            text: 'W4u',
                            style: TextStyle(
                              color: Color(0xFF6366F1),
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          TextSpan(
                              text:
                                  ' and start your journey today!'),
                        ],
                      ),
                    ),
                    const SizedBox(height: 20),

                    // ── Google button (primary CTA) ───────────────────────
                    SizedBox(
                      width: double.infinity,
                      child: _SocialBtn(
                        label: 'Continue with Google',
                        icon: const _GoogleLogo(),
                        loading: auth.isLoading,
                        onTap: auth.isLoading ? null : _signUpWithGoogle,
                      ),
                    ),
                    const SizedBox(height: 12),

                    // ── 18+ Eligibility & Terms Banner (visible on entry) ───
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(
                          horizontal: 14, vertical: 12),
                      decoration: BoxDecoration(
                        color: const Color(0xFFEEF2FF),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                            color: const Color(0xFF6366F1)
                                .withValues(alpha: 0.25)),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            '18+ ADULTS ONLY • WORKMATE4U PRIVATE LIMITED',
                            style: TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w800,
                              color: Color(0xFF4F46E5),
                              letterSpacing: 0.5,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Wrap(
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              const Text(
                                'By continuing, you confirm you are 18+ and agree to the ',
                                style: TextStyle(
                                  fontSize: 11.5,
                                  color: Color(0xFF475569),
                                  height: 1.45,
                                ),
                              ),
                              GestureDetector(
                                onTap: () => context.push('/terms'),
                                child: const Text(
                                  'Terms & Conditions',
                                  style: TextStyle(
                                    color: Color(0xFF4F46E5),
                                    fontWeight: FontWeight.w700,
                                    fontSize: 11.5,
                                    decoration: TextDecoration.underline,
                                  ),
                                ),
                              ),
                              const Text(
                                ' and ',
                                style: TextStyle(
                                  fontSize: 11.5,
                                  color: Color(0xFF475569),
                                  height: 1.45,
                                ),
                              ),
                              GestureDetector(
                                onTap: () => context.push('/privacy'),
                                child: const Text(
                                  'Privacy Policy',
                                  style: TextStyle(
                                    color: Color(0xFF4F46E5),
                                    fontWeight: FontWeight.w700,
                                    fontSize: 11.5,
                                    decoration: TextDecoration.underline,
                                  ),
                                ),
                              ),
                              const Text(
                                '. WORKMATE4U PRIVATE LIMITED operates strictly as an intermediary platform (IT Act s.79); rule violations result in permanent ban and legal prosecution.',
                                style: TextStyle(
                                  fontSize: 11.5,
                                  color: Color(0xFF475569),
                                  height: 1.45,
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 16),

                    // ── OR divider ──────────────────────────────────────
                    const Row(
                      children: [
                        Expanded(child: Divider(color: Color(0xFFE2E8F0))),
                        Padding(
                          padding: EdgeInsets.symmetric(horizontal: 12),
                          child: Text(
                            'or',
                            style: TextStyle(
                                color: Color(0xFF94A3B8),
                                fontSize: 12,
                                fontWeight: FontWeight.w500),
                          ),
                        ),
                        Expanded(child: Divider(color: Color(0xFFE2E8F0))),
                      ],
                    ),
                    const SizedBox(height: 12),

                    // ── Toggle email form ────────────────────────────────
                    GestureDetector(
                      onTap: () =>
                          setState(() => _showEmailForm = !_showEmailForm),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Text(
                            _showEmailForm
                                ? 'Hide email sign-up'
                                : 'Register with email instead',
                            style: const TextStyle(
                              color: Color(0xFF6366F1),
                              fontWeight: FontWeight.w600,
                              fontSize: 14,
                            ),
                          ),
                          const SizedBox(width: 4),
                          Icon(
                            _showEmailForm
                                ? Icons.keyboard_arrow_up_rounded
                                : Icons.keyboard_arrow_down_rounded,
                            color: const Color(0xFF6366F1),
                            size: 18,
                          ),
                        ],
                      ),
                    ),

                    // ── Email / password form (collapsed by default) ───────
                    if (_showEmailForm) ...[
                      const SizedBox(height: 20),
                      Form(
                      key: _formKey,
                      child: Column(
                        children: [
                          _InputField(
                            controller: _nameCtrl,
                            hint: 'Full Name',
                            icon: Icons.person_outline_rounded,
                            textInputAction: TextInputAction.next,
                            validator: (v) =>
                                (v == null || v.trim().length < 2)
                                    ? 'Enter your full name'
                                    : null,
                          ),
                          const SizedBox(height: 12),
                          _InputField(
                            controller: _emailCtrl,
                            hint: 'Email address',
                            icon: Icons.mail_outline_rounded,
                            keyboardType: TextInputType.emailAddress,
                            textInputAction: TextInputAction.next,
                            validator: (v) {
                              if (v == null || !v.contains('@')) {
                                return 'Enter valid email';
                              }
                              return null;
                            },
                          ),
                          const SizedBox(height: 12),
                          _InputField(
                            controller: _phoneCtrl,
                            hint: 'Phone number',
                            icon: Icons.phone_outlined,
                            keyboardType: TextInputType.phone,
                            textInputAction: TextInputAction.next,
                            validator: (v) {
                              final d =
                                  v?.replaceAll(RegExp(r'\D'), '') ??
                                      '';
                              if (d.isEmpty) return 'Required';
                              if (d.length < 10) return 'Invalid number';
                              return null;
                            },
                          ),
                          const SizedBox(height: 12),

                          if (!AppConfig.isPartnerApp) ...[
                            Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 14, vertical: 10),
                              decoration: BoxDecoration(
                                color: Colors.white,
                                borderRadius: BorderRadius.circular(12),
                                border:
                                    Border.all(color: const Color(0xFFE2E8F0)),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  const Text(
                                    'Gender *',
                                    style: TextStyle(
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.w600,
                                      color: Color(0xFF475569),
                                    ),
                                  ),
                                  const SizedBox(height: 8),
                                  Row(
                                    children: [
                                      for (final g in const [
                                        ('male', 'Male'),
                                        ('female', 'Female'),
                                        ('other', 'Other'),
                                      ])
                                        Expanded(
                                          child: Padding(
                                            padding: EdgeInsets.only(
                                                right:
                                                    g.$1 == 'other' ? 0 : 8),
                                            child: InkWell(
                                              onTap: () =>
                                                  setState(() => _gender = g.$1),
                                              borderRadius:
                                                  BorderRadius.circular(9),
                                              child: Container(
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                        vertical: 9),
                                                decoration: BoxDecoration(
                                                  color: _gender == g.$1
                                                      ? const Color(0xFF6366F1)
                                                      : const Color(0xFFF8FAFC),
                                                  borderRadius:
                                                      BorderRadius.circular(9),
                                                  border: Border.all(
                                                    color: _gender == g.$1
                                                        ? const Color(0xFF6366F1)
                                                        : const Color(0xFFCBD5E1),
                                                  ),
                                                ),
                                                alignment: Alignment.center,
                                                child: Text(
                                                  g.$2,
                                                  maxLines: 1,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                  style: TextStyle(
                                                    fontSize: 12.5,
                                                    fontWeight: FontWeight.w700,
                                                    color: _gender == g.$1
                                                        ? Colors.white
                                                        : const Color(0xFF1E293B),
                                                  ),
                                                ),
                                              ),
                                            ),
                                          ),
                                        ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(height: 12),
                          ],

                          // ── DOB picker ──────────────────────────────
                          FormField<DateTime>(
                            initialValue: _dob,
                            validator: (v) {
                              if (v == null) {
                                return 'Date of birth is required';
                              }
                              if (!isEligibleAdultDob(v)) {
                                return kMinAgeErrorMessage;
                              }
                              return null;
                            },
                            builder: (state) => Column(
                              crossAxisAlignment:
                                  CrossAxisAlignment.start,
                              children: [
                                GestureDetector(
                                  onTap: () async {
                                    final maxDob = maxEligibleDob();
                                    final picked =
                                        await showDatePicker(
                                      context: context,
                                      initialDate: defaultInitialDob(
                                          currentDob: _dob),
                                      firstDate: DateTime(1920),
                                      lastDate: maxDob,
                                      helpText: 'Date of Birth (Must be 18+)',
                                    );
                                    if (picked != null) {
                                      setState(() => _dob = picked);
                                      state.didChange(picked);
                                    }
                                  },
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 16, vertical: 14),
                                    decoration: BoxDecoration(
                                      color: Colors.white,
                                      borderRadius:
                                          BorderRadius.circular(12),
                                      border: Border.all(
                                        color: state.hasError
                                            ? const Color(0xFFEF4444)
                                            : const Color(0xFFE2E8F0),
                                      ),
                                    ),
                                    child: Row(
                                      children: [
                                        const Icon(
                                            Icons
                                                .calendar_today_outlined,
                                            size: 20,
                                            color: Color(0xFF94A3B8)),
                                        const SizedBox(width: 12),
                                        const Expanded(
                                          child: Text(
                                            'Date of birth (18+)',
                                            style: TextStyle(
                                              color: Color(0xFF1E293B),
                                              fontSize: 15,
                                              fontWeight: FontWeight.w400,
                                            ),
                                          ),
                                        ),
                                        Text(
                                          state.value != null
                                              ? DateFormat('dd / MM / yyyy')
                                                  .format(state.value!)
                                              : 'DD / MM / YYYY',
                                          style: TextStyle(
                                            color: state.value != null
                                                ? const Color(0xFF1E293B)
                                                : const Color(0xFFADB5BD),
                                            fontSize: 14,
                                            fontWeight: FontWeight.w400,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                                if (state.hasError)
                                  Padding(
                                    padding: const EdgeInsets.only(
                                        top: 4, left: 12),
                                    child: Text(state.errorText!,
                                        style: const TextStyle(
                                            color: Color(0xFFEF4444),
                                            fontSize: 12)),
                                  ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 12),

                          // ── Password ────────────────────────────────
                          _InputField(
                            controller: _passwordCtrl,
                            hint: 'Password',
                            icon: Icons.lock_outline_rounded,
                            obscureText: _obscure,
                            textInputAction: TextInputAction.next,
                            suffix: IconButton(
                              icon: Icon(
                                _obscure
                                    ? Icons.visibility_off_outlined
                                    : Icons.visibility_outlined,
                                size: 20,
                                color: const Color(0xFF94A3B8),
                              ),
                              onPressed: () => setState(
                                  () => _obscure = !_obscure),
                            ),
                            validator: (v) => (v == null || v.length < 6)
                                ? 'Min 6 characters'
                                : null,
                          ),
                          const SizedBox(height: 12),

                          // ── Referral code ────────────────────────────
                          _TwoLineField(
                            controller: _referralCtrl,
                            icon: Icons.card_giftcard_outlined,
                            title: 'Referral code (optional)',
                            hint: 'Enter referral code',
                          ),
                          const SizedBox(height: 16),

                          // ── Terms ────────────────────────────────────
                          GestureDetector(
                            onTap: () => setState(
                                () => _agreeTerms = !_agreeTerms),
                            child: Row(
                              children: [
                                Container(
                                  width: 20,
                                  height: 20,
                                  decoration: BoxDecoration(
                                    color: _agreeTerms
                                        ? const Color(0xFF6366F1)
                                        : Colors.transparent,
                                    borderRadius:
                                        BorderRadius.circular(4),
                                    border: Border.all(
                                      color: _agreeTerms
                                          ? const Color(0xFF6366F1)
                                          : const Color(0xFFCBD5E1),
                                      width: 1.5,
                                    ),
                                  ),
                                  child: _agreeTerms
                                      ? const Icon(
                                          Icons.check_rounded,
                                          color: Colors.white,
                                          size: 13)
                                      : null,
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Wrap(
                                    children: [
                                      const Text(
                                        'I confirm I am 18+ years old and agree to the ',
                                        style: TextStyle(
                                            fontSize: 12.5,
                                            color: Color(0xFF475569)),
                                      ),
                                      GestureDetector(
                                        onTap: () => context.push('/terms'),
                                        child: const Text(
                                          'Terms & Conditions',
                                          style: TextStyle(
                                            color: Color(0xFF6366F1),
                                            fontWeight: FontWeight.w700,
                                            fontSize: 12.5,
                                            decoration: TextDecoration.underline,
                                          ),
                                        ),
                                      ),
                                      const Text(
                                        ' of WORKMATE4U PRIVATE LIMITED. I understand that WORKMATE4U is strictly an intermediary platform, is not liable for helper conduct, fraud, or damage, and rule violations cause an immediate permanent ban and legal action.',
                                        style: TextStyle(
                                            fontSize: 12.5,
                                            color: Color(0xFF475569)),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 12),
                          // ── Privacy Policy ───────────────────────────
                          GestureDetector(
                            onTap: () => setState(
                                () => _agreePrivacy = !_agreePrivacy),
                            child: Row(
                              children: [
                                Container(
                                  width: 20,
                                  height: 20,
                                  decoration: BoxDecoration(
                                    color: _agreePrivacy
                                        ? const Color(0xFF6366F1)
                                        : Colors.transparent,
                                    borderRadius:
                                        BorderRadius.circular(4),
                                    border: Border.all(
                                      color: _agreePrivacy
                                          ? const Color(0xFF6366F1)
                                          : const Color(0xFFCBD5E1),
                                      width: 1.5,
                                    ),
                                  ),
                                  child: _agreePrivacy
                                      ? const Icon(
                                          Icons.check_rounded,
                                          color: Colors.white,
                                          size: 13)
                                      : null,
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Wrap(
                                    children: [
                                      const Text(
                                        'I agree to the ',
                                        style: TextStyle(
                                            fontSize: 12.5,
                                            color: Color(0xFF475569)),
                                      ),
                                      GestureDetector(
                                        onTap: () => context.push('/privacy'),
                                        child: const Text(
                                          'Privacy Policy',
                                          style: TextStyle(
                                            color: Color(0xFF6366F1),
                                            fontWeight: FontWeight.w700,
                                            fontSize: 12.5,
                                            decoration: TextDecoration.underline,
                                          ),
                                        ),
                                      ),
                                      const Text(
                                        ' of WORKMATE4U PRIVATE LIMITED and consent to lawful data processing under India\'s DPDP Act, 2023.',
                                        style: TextStyle(
                                            fontSize: 12.5,
                                            color: Color(0xFF475569)),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 12),
                          // ── Location Tracking Consent ─────────────────
                          GestureDetector(
                            onTap: () => setState(() =>
                                _agreeLocationConsent = !_agreeLocationConsent),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Container(
                                  width: 20,
                                  height: 20,
                                  decoration: BoxDecoration(
                                    color: _agreeLocationConsent
                                        ? const Color(0xFF6366F1)
                                        : Colors.transparent,
                                    borderRadius: BorderRadius.circular(4),
                                    border: Border.all(
                                      color: _agreeLocationConsent
                                          ? const Color(0xFF6366F1)
                                          : const Color(0xFFCBD5E1),
                                      width: 1.5,
                                    ),
                                  ),
                                  child: _agreeLocationConsent
                                      ? const Icon(
                                          Icons.check_rounded,
                                          color: Colors.white,
                                          size: 13)
                                      : null,
                                ),
                                const SizedBox(width: 10),
                                const Expanded(
                                  child: Text(
                                    'I consent to GPS location tracing to match Helpers within 10 km (30 km for Delivery) of posted tasks and enable live active-task tracking.',
                                    style: TextStyle(
                                        fontSize: 12.5,
                                        color: Color(0xFF475569)),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 20),

                          // ── Create account button ────────────────────
                          GradientButton(
                            label: 'Create Account',
                            icon: Icons.arrow_forward_rounded,
                            loading: auth.isLoading,
                            onPressed: _register,
                          ),
                        ],
                      ),
                    ),
                    ], // end if (_showEmailForm)
                    const SizedBox(height: 24),

                    // ── Sign in link ────────────────────────────────────
                    Center(
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Text(
                            'Already have an account? ',
                            style: TextStyle(
                                color: Color(0xFF64748B), fontSize: 14),
                          ),
                          GestureDetector(
                            onTap: () => context.go('/login'),
                            child: const Text(
                              'Sign in',
                              style: TextStyle(
                                color: Color(0xFF6366F1),
                                fontWeight: FontWeight.w700,
                                fontSize: 14,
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
          ],
        ),
      ),
    );
  }
}

// ── Two-line field (title + text input) ─────────────────────────────────────

class _TwoLineField extends StatelessWidget {
  final TextEditingController controller;
  final IconData icon;
  final String title;
  final String hint;

  const _TwoLineField({
    required this.controller,
    required this.icon,
    required this.title,
    required this.hint,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 4),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Icon(icon, size: 18, color: const Color(0xFF94A3B8)),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: Color(0xFF1E293B),
                  ),
                ),
                TextFormField(
                  controller: controller,
                  style: const TextStyle(
                      fontSize: 13, color: Color(0xFF1E293B)),
                  decoration: InputDecoration(
                    hintText: hint,
                    hintStyle: const TextStyle(
                        color: Color(0xFFADB5BD), fontSize: 13),
                    border: InputBorder.none,
                    enabledBorder: InputBorder.none,
                    focusedBorder: InputBorder.none,
                    errorBorder: InputBorder.none,
                    isDense: true,
                    contentPadding:
                        const EdgeInsets.symmetric(vertical: 4),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// ── Input field ──────────────────────────────────────────────────────────────

class _InputField extends StatelessWidget {
  final TextEditingController controller;
  final String hint;
  final IconData icon;
  final TextInputType? keyboardType;
  final TextInputAction? textInputAction;
  final bool obscureText;
  final Widget? suffix;
  final String? Function(String?)? validator;

  const _InputField({
    required this.controller,
    required this.hint,
    required this.icon,
    this.keyboardType,
    this.textInputAction,
    this.obscureText = false,
    this.suffix,
    this.validator,
  });

  @override
  Widget build(BuildContext context) {
    return TextFormField(
      controller: controller,
      keyboardType: keyboardType,
      textInputAction: textInputAction,
      obscureText: obscureText,
      onFieldSubmitted: null,
      validator: validator,
      style: const TextStyle(
        fontSize: 15,
        color: Color(0xFF1E293B),
        fontWeight: FontWeight.w400,
      ),
      decoration: InputDecoration(
        hintText: hint,
        hintStyle: const TextStyle(
          color: Color(0xFFADB5BD),
          fontSize: 14,
          fontWeight: FontWeight.w400,
        ),
        prefixIcon:
            Icon(icon, color: const Color(0xFF94A3B8), size: 20),
        suffixIcon: suffix,
        filled: true,
        fillColor: Colors.white,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide:
              const BorderSide(color: Color(0xFF6366F1), width: 1.5),
        ),
        errorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: Color(0xFFEF4444)),
        ),
        focusedErrorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide:
              const BorderSide(color: Color(0xFFEF4444), width: 1.5),
        ),
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      ),
    );
  }
}

// ── Social button ─────────────────────────────────────────────────────────────

class _SocialBtn extends StatelessWidget {
  final String label;
  final Widget icon;
  final VoidCallback? onTap;
  final bool loading;

  const _SocialBtn(
      {required this.label, required this.icon, this.onTap, this.loading = false});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        height: 48,
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: const Color(0xFFE2E8F0), width: 1.5),
        ),
        child: loading
            ? const Center(
                child: SizedBox(
                  width: 22,
                  height: 22,
                  child: CircularProgressIndicator(
                    strokeWidth: 2.5,
                    valueColor:
                        AlwaysStoppedAnimation<Color>(Color(0xFF6366F1)),
                  ),
                ),
              )
            : Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  icon,
                  const SizedBox(width: 7),
                  Flexible(
                    child: Text(
                      label,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: Color(0xFF1E293B),
                      ),
                    ),
                  ),
                ],
              ),
      ),
    );
  }
}

/// Google "G" logo
class _GoogleLogo extends StatelessWidget {
  const _GoogleLogo();

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 24,
      height: 24,
      child: CustomPaint(painter: _GoogleLogoPainter()),
    );
  }
}


class _GoogleLogoPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final rect = Rect.fromLTWH(0, 0, size.width, size.height);
    final center = rect.center;
    final radius = size.width / 2;

    canvas.clipPath(Path()..addOval(rect));
    canvas.drawRect(rect, Paint()..color = Colors.white);

    final strokeW = size.width * 0.09;

    void drawArc(double start, double sweep, Color color) {
      canvas.drawArc(
        rect.deflate(strokeW / 2),
        start,
        sweep,
        false,
        Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeWidth = strokeW,
      );
    }

    drawArc(-0.52, 1.57, const Color(0xFF4285F4));
    drawArc(1.05, 1.57, const Color(0xFF34A853));
    drawArc(2.62, 1.57, const Color(0xFFFBBC05));
    drawArc(4.19, 1.57, const Color(0xFFEA4335));

    final paint = Paint()
      ..color = Colors.white
      ..strokeWidth = strokeW * 1.1;
    canvas.drawLine(
      Offset(center.dx, center.dy),
      Offset(center.dx + radius * 0.9, center.dy),
      paint,
    );
    canvas.drawCircle(
      center,
      radius - strokeW * 1.1,
      Paint()..color = Colors.white,
    );
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
