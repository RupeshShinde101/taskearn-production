import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import '../../apps/partner/onboarding/partner_onboarding_helpers.dart';
import '../../providers/auth_provider.dart';
import '../../theme/app_theme.dart';
import '../../utils/legal_constants.dart';
import '../../widgets/verification_cooldown_banner.dart';

/// List of sensitive skills requiring admin physical verification
const List<String> kSensitiveSkills = [
  'Cleaning',
  'Delivery',
  'Driving',
  'Cooking',
  'Plumbing',
  'Electrical',
  'Carpentry',
  'Moving & Packing',
  'Pet Care',
  'Babysitting',
  'Elder Care',
];

/// Helper check to determine if any given skills are sensitive
bool hasSensitiveSkill(Iterable<String> skills) {
  final sensitiveSet = kSensitiveSkills.map((s) => s.toLowerCase()).toSet();
  return skills.any((s) => sensitiveSet.contains(s.trim().toLowerCase()));
}

/// Helper filter to extract sensitive skills from a list
List<String> getSensitiveSkillsFrom(Iterable<String> skills) {
  final sensitiveSet = kSensitiveSkills.map((s) => s.toLowerCase()).toSet();
  return skills.where((s) => sensitiveSet.contains(s.trim().toLowerCase())).toList();
}

class PhysicalOnboardingScreen extends StatefulWidget {
  final List<String>? initialSkills;
  const PhysicalOnboardingScreen({super.key, this.initialSkills});

  @override
  State<PhysicalOnboardingScreen> createState() => _PhysicalOnboardingScreenState();
}

class _PhysicalOnboardingScreenState extends State<PhysicalOnboardingScreen> {
  final _formKey = GlobalKey<FormState>();

  late final TextEditingController _nameCtrl;
  late final TextEditingController _addressCtrl;
  late final TextEditingController _primaryPhoneCtrl;
  late final TextEditingController _altPhoneCtrl;
  late final TextEditingController _notesCtrl;

  bool _declarationAccepted = false;
  bool _submitting = false;

  @override
  void initState() {
    super.initState();
    final user = context.read<AuthProvider>().user;
    _nameCtrl = TextEditingController(text: user?.name ?? '');
    _addressCtrl = TextEditingController();
    _primaryPhoneCtrl = TextEditingController(text: user?.phone ?? '');
    _altPhoneCtrl = TextEditingController();
    _notesCtrl = TextEditingController();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        context.read<AuthProvider>().refreshUser();
      }
    });
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _addressCtrl.dispose();
    _primaryPhoneCtrl.dispose();
    _altPhoneCtrl.dispose();
    _notesCtrl.dispose();
    super.dispose();
  }

  Widget _buildFieldLabel(String label, {bool isRequired = true}) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Text.rich(
        TextSpan(
          text: label,
          style: const TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w600,
            color: Color(0xFF1E293B),
          ),
          children: [
            if (isRequired)
              const TextSpan(
                text: ' *',
                style: TextStyle(
                  color: Colors.red,
                  fontWeight: FontWeight.bold,
                  fontSize: 15,
                ),
              ),
          ],
        ),
      ),
    );
  }

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) {
      return;
    }

    if (!_declarationAccepted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Please accept the physical verification declaration to proceed.'),
          backgroundColor: AppColors.danger,
        ),
      );
      return;
    }

    final auth = context.read<AuthProvider>();
    final user = auth.user;

    if (user?.isConfirmedUnderage == true) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(kMinAgeErrorMessage),
          backgroundColor: AppColors.danger,
        ),
      );
      return;
    }

    // Use initialSkills, or user's active sensitive skills, or default full sensitive skills list
    List<String> targetSkills = widget.initialSkills != null && widget.initialSkills!.isNotEmpty
        ? getSensitiveSkillsFrom(widget.initialSkills!)
        : getSensitiveSkillsFrom(user?.skills ?? []);

    if (targetSkills.isEmpty) {
      targetSkills = user?.skills.isNotEmpty == true
          ? user!.skills
          : const ['Cleaning', 'Plumbing', 'Electrical'];
    }

    setState(() => _submitting = true);

    final ok = await auth.submitPhysicalOnboardingRequest(
      name: _nameCtrl.text.trim(),
      address: _addressCtrl.text.trim(),
      primaryPhone: _primaryPhoneCtrl.text.trim(),
      alternativePhone: _altPhoneCtrl.text.trim(),
      skills: targetSkills,
      notes: _notesCtrl.text.trim().isNotEmpty ? _notesCtrl.text.trim() : null,
    );

    if (!mounted) return;
    setState(() => _submitting = false);

    if (ok) {
      _showSuccessDialog();
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(auth.error ?? 'Failed to submit request. Please try again.'),
          backgroundColor: AppColors.danger,
        ),
      );
    }
  }

  void _showSuccessDialog() {
    showModalBottomSheet<void>(
      context: context,
      isDismissible: false,
      enableDrag: false,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (sheetCtx) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 68,
                height: 68,
                decoration: BoxDecoration(
                  color: const Color(0xFF6395EE).withValues(alpha: 0.14),
                  shape: BoxShape.circle,
                ),
                child: const Icon(Icons.verified_user_rounded,
                    color: Color(0xFF6395EE), size: 38),
              ),
              const SizedBox(height: 16),
              const Text(
                'Verification Request Sent! 🛡️',
                style: TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w800,
                  color: Color(0xFF2B2826),
                ),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 10),
              const Text(
                'Your physical onboarding request for sensitive skills has been successfully dispatched to the Workmate4u Admin team.\n\nOur verification team will review and reach out within 24 hours.',
                style: TextStyle(
                  fontSize: 13,
                  color: Color(0xFF475569),
                  height: 1.55,
                ),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 24),
              SizedBox(
                width: double.infinity,
                child: ElevatedButton(
                  onPressed: () {
                    Navigator.pop(sheetCtx);
                    context.pop(true);
                  },
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF6395EE),
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                  child: const Text(
                    'Done',
                    style: TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.w700,
                      fontSize: 15,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthProvider>();
    final user = auth.user;

    final sensitiveSkillsToDisplay = widget.initialSkills != null && widget.initialSkills!.isNotEmpty
        ? getSensitiveSkillsFrom(widget.initialSkills!)
        : getSensitiveSkillsFrom(user?.skills ?? []);

    final skillsList = sensitiveSkillsToDisplay.isNotEmpty
        ? sensitiveSkillsToDisplay
        : kSensitiveSkills.take(6).toList();

    return Scaffold(
      backgroundColor: const Color(0xFFF2F0EF),
      appBar: AppBar(
        backgroundColor: const Color(0xFFF2F0EF),
        foregroundColor: const Color(0xFF2B2826),
        title: const Text(
          'Sensitive Skill Onboarding',
          style: TextStyle(fontWeight: FontWeight.w800),
        ),
        centerTitle: true,
        elevation: 0,
      ),
      body: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(
            16, 12, 16, MediaQuery.of(context).padding.bottom + 24),
        child: Form(
          key: _formKey,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // ── Top Header Notice Card (matches Vehicle Verification styling) ──
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: const Color(0xFF6395EE),
                  borderRadius: BorderRadius.circular(18),
                  boxShadow: [
                    BoxShadow(
                      color: const Color(0xFF6395EE).withValues(alpha: 0.22),
                      blurRadius: 10,
                      offset: const Offset(0, 4),
                    ),
                  ],
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.all(9),
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.22),
                            shape: BoxShape.circle,
                          ),
                          child: const Icon(Icons.verified_user_rounded,
                              color: Colors.white, size: 22),
                        ),
                        const SizedBox(width: 12),
                        const Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Sensitive Skill & Physical Onboarding',
                                style: TextStyle(
                                  color: Colors.white,
                                  fontSize: 16.5,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                              SizedBox(height: 2),
                              Text(
                                '24h Admin Verification Required',
                                style: TextStyle(
                                  color: Colors.white70,
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    const Text(
                      'In-home services, transit, caregiving, and technical trades require identity & physical onboarding verification by our administrative team before tasks unlock.',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 12.5,
                        height: 1.45,
                      ),
                    ),
                  ],
                ),
              ),

              const SizedBox(height: 14),

              // ── Cooldown & Review Status Banner ───────────────────────────
              VerificationCooldownBanner(
                verificationTitle: 'Physical Onboarding Verification',
                status: user?.physicalVerificationStatus ?? 'none',
                rejectionReason: user?.physicalVerificationRejectReason,
                rejectedAt: user?.physicalVerificationRejectedAt,
              ),

              const SizedBox(height: 14),

              // ── Selected Sensitive Skills Chip Banner (Vehicle style) ─────
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(15),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(
                    color: const Color(0xFF6395EE).withValues(alpha: 0.45),
                    width: 1.3,
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Container(
                          width: 30,
                          height: 30,
                          decoration: BoxDecoration(
                            color: const Color(0xFF6395EE).withValues(alpha: 0.14),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: const Icon(Icons.handyman_outlined,
                              color: Color(0xFF6395EE), size: 17),
                        ),
                        const SizedBox(width: 8),
                        const Expanded(
                          child: Text(
                            'Sensitive Skills Queued for Onboarding',
                            style: TextStyle(
                              color: Color(0xFF2B2826),
                              fontWeight: FontWeight.w800,
                              fontSize: 13.5,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: skillsList.map((skill) {
                        return Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 11, vertical: 6),
                          decoration: BoxDecoration(
                            color: const Color(0xFFF2F0EF),
                            borderRadius: BorderRadius.circular(20),
                            border: Border.all(
                              color: const Color(0xFF6395EE)
                                  .withValues(alpha: 0.4),
                            ),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(Icons.check_circle_rounded,
                                  color: Color(0xFF6395EE), size: 14),
                              const SizedBox(width: 5),
                              Text(
                                skill,
                                style: const TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                  color: Color(0xFF2B2826),
                                ),
                              ),
                            ],
                          ),
                        );
                      }).toList(),
                    ),
                  ],
                ),
              ),

              const SizedBox(height: 16),

              // ── Form Card ──────────────────────────────────────────────────
              Card(
                elevation: 0,
                color: Colors.white,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(18),
                  side: const BorderSide(color: Color(0xFFE2E8F0)),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(18),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Helper Onboarding Form',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                          color: Color(0xFF1E293B),
                        ),
                      ),
                      const SizedBox(height: 4),
                      const Text(
                        'All marked fields are mandatory for physical inspection and background validation.',
                        style: TextStyle(fontSize: 12, color: Color(0xFF64748B)),
                      ),
                      const SizedBox(height: 16),

                      OnboardingCollapsibleCard(
                        title: '1. Identity & Contact Details',
                        subtitle: 'Full legal name, primary & alternate mobile numbers',
                        icon: Icons.person_outline_rounded,
                        badgeText: _nameCtrl.text.trim().isNotEmpty &&
                                _primaryPhoneCtrl.text.trim().length >= 10
                            ? 'Filled'
                            : 'Required',
                        badgeOk: _nameCtrl.text.trim().isNotEmpty &&
                            _primaryPhoneCtrl.text.trim().length >= 10,
                        initiallyExpanded: true,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            // 1. Full Legal Name *
                            _buildFieldLabel('Full Legal Name'),
                            TextFormField(
                              controller: _nameCtrl,
                              decoration: InputDecoration(
                                hintText: 'Enter your legal name as on ID proof',
                                prefixIcon: const Icon(Icons.person_outline, color: AppColors.primary),
                                border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                                contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                              ),
                              validator: (v) {
                                if (v == null || v.trim().isEmpty) return 'Full legal name is required';
                                if (v.trim().length < 3) return 'Name must be at least 3 characters';
                                return null;
                              },
                            ),

                            const SizedBox(height: 14),

                            // 3. Primary Mobile Number *
                            _buildFieldLabel('Primary Mobile Number'),
                            TextFormField(
                              controller: _primaryPhoneCtrl,
                              keyboardType: TextInputType.phone,
                              maxLength: 10,
                              decoration: InputDecoration(
                                hintText: '10-digit primary contact number',
                                prefixIcon: const Icon(Icons.phone_outlined, color: AppColors.primary),
                                prefixText: '+91 ',
                                counterText: '',
                                border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                                contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                              ),
                              validator: (v) {
                                final clean = (v ?? '').replaceAll(RegExp(r'\D'), '');
                                if (clean.isEmpty) return 'Primary mobile number is required';
                                if (clean.length != 10) return 'Enter a valid 10-digit mobile number';
                                return null;
                              },
                            ),

                            const SizedBox(height: 14),

                            // 4. Alternative Mobile Number *
                            _buildFieldLabel('Alternative Mobile Number'),
                            TextFormField(
                              controller: _altPhoneCtrl,
                              keyboardType: TextInputType.phone,
                              maxLength: 10,
                              decoration: InputDecoration(
                                hintText: 'Secondary or family contact number',
                                prefixIcon: const Icon(Icons.phone_android_outlined, color: AppColors.primary),
                                prefixText: '+91 ',
                                counterText: '',
                                border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                                contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                              ),
                              validator: (v) {
                                if ((v ?? '').trim().isEmpty) {
                                  return 'Alternative mobile number is required';
                                }
                                return validateAlternateMobile(
                                  v,
                                  primaryPhone: _primaryPhoneCtrl.text,
                                );
                              },
                            ),
                          ],
                        ),
                      ),

                      const SizedBox(height: 14),

                      OnboardingCollapsibleCard(
                        title: '2. Residential Address & Trade Notes',
                        subtitle: 'Full physical address & skill experience remarks',
                        icon: Icons.home_outlined,
                        badgeText: _addressCtrl.text.trim().length >= 10 ? 'Filled' : 'Required',
                        badgeOk: _addressCtrl.text.trim().length >= 10,
                        initiallyExpanded: true,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            // 2. Complete Residential Address *
                            _buildFieldLabel('Complete Residential Address'),
                            TextFormField(
                              controller: _addressCtrl,
                              maxLines: 3,
                              decoration: InputDecoration(
                                hintText: 'Flat/House No., Society/Street, Landmark, City & PIN code',
                                prefixIcon: const Padding(
                                  padding: EdgeInsets.only(bottom: 40),
                                  child: Icon(Icons.home_outlined, color: AppColors.primary),
                                ),
                                border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                                contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                              ),
                              validator: (v) {
                                if (v == null || v.trim().isEmpty) return 'Complete residential address is required';
                                if (v.trim().length < 10) return 'Please provide full address with city and PIN';
                                return null;
                              },
                            ),

                            const SizedBox(height: 14),

                            // 5. Additional Experience / Notes (Optional)
                            _buildFieldLabel('Experience / Additional Remarks', isRequired: false),
                            TextFormField(
                              controller: _notesCtrl,
                              maxLines: 2,
                              decoration: InputDecoration(
                                hintText: 'e.g., 3 years of electrical experience, valid driving license, etc.',
                                border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                                contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                              ),
                            ),
                          ],
                        ),
                      ),

                      const SizedBox(height: 18),

                      // 8. Mandatory Declaration Checkbox *
                      Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: const Color(0xFFF1F5F9),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: _declarationAccepted ? AppColors.primary : const Color(0xFFCBD5E1),
                          ),
                        ),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Checkbox(
                              value: _declarationAccepted,
                              activeColor: AppColors.primary,
                              materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              onChanged: (val) {
                                setState(() => _declarationAccepted = val ?? false);
                              },
                            ),
                            Expanded(
                              child: GestureDetector(
                                onTap: () {
                                  setState(() => _declarationAccepted = !_declarationAccepted);
                                },
                                child: const Padding(
                                  padding: EdgeInsets.only(top: 8),
                                  child: Text.rich(
                                    TextSpan(
                                      text: 'I confirm that I am at least 18 years old with full legal capacity in India, and will perform tasks personally without engaging any minor or adolescent under 18. I declare that the address and contact details provided are authentic and consent to an in-person background and skill verification by an authorized Workmate4u admin or agent.',
                                      style: TextStyle(fontSize: 11.5, color: Color(0xFF334155), height: 1.4),
                                      children: [
                                        TextSpan(
                                          text: ' *',
                                          style: TextStyle(color: Colors.red, fontWeight: FontWeight.bold),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),

                      const SizedBox(height: 24),

                      // ── Request Onboarding Button ──────────────────────────
                      SizedBox(
                        width: double.infinity,
                        height: 52,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            color: const Color(0xFF6395EE),
                            borderRadius: BorderRadius.circular(14),
                            boxShadow: [
                              BoxShadow(
                                color: const Color(0xFF6395EE)
                                    .withValues(alpha: 0.28),
                                blurRadius: 8,
                                offset: const Offset(0, 3),
                              ),
                            ],
                          ),
                          child: ElevatedButton(
                            onPressed: _submitting ? null : _submit,
                            style: ElevatedButton.styleFrom(
                              backgroundColor: Colors.transparent,
                              shadowColor: Colors.transparent,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(12),
                              ),
                            ),
                            child: _submitting
                                ? const SizedBox(
                                    height: 22,
                                    width: 22,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2.5,
                                      color: Colors.white,
                                    ),
                                  )
                                : const Row(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                      Icon(Icons.send_rounded, color: Colors.white, size: 20),
                                      SizedBox(width: 8),
                                      Text(
                                        'Request Onboarding',
                                        style: TextStyle(
                                          color: Colors.white,
                                          fontWeight: FontWeight.w700,
                                          fontSize: 16,
                                          letterSpacing: 0.3,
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
            ],
          ),
        ),
      ),
    );
  }
}

