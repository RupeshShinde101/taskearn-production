import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import '../../core/services/partner_api_service.dart';
import '../../providers/auth_provider.dart';
import '../../theme/app_theme.dart';

/// Partner Verification Hub:
/// 1. Digital KYC (required for all Partners)
/// 2. Vehicle Verification (Bike unlocks Delivery, Grocery & Shopping)
/// 3. Physical Onboarding & Per-Skill Physical Verification for Home & Repair
class PartnerVerificationHubScreen extends StatefulWidget {
  const PartnerVerificationHubScreen({super.key});

  @override
  State<PartnerVerificationHubScreen> createState() =>
      _PartnerVerificationHubScreenState();
}

class _PartnerVerificationHubScreenState
    extends State<PartnerVerificationHubScreen> {
  static const List<Map<String, String>> _repairAndHomeSkills = [
    {'label': 'Electrician', 'slug': 'electrician', 'category': 'repair'},
    {'label': 'Plumbing', 'slug': 'plumbing', 'category': 'repair'},
    {'label': 'Carpentry', 'slug': 'carpentry', 'category': 'repair'},
    {'label': 'AC & Appliance Repair', 'slug': 'ac_repair', 'category': 'repair'},
    {'label': 'Cleaning', 'slug': 'cleaning', 'category': 'home'},
    {'label': 'Painting', 'slug': 'painting', 'category': 'home'},
    {'label': 'Cooking', 'slug': 'cooking', 'category': 'home'},
    {'label': 'Gardening', 'slug': 'gardening', 'category': 'home'},
    {'label': 'Pet Care', 'slug': 'pet_care', 'category': 'care'},
    {'label': 'Babysitting', 'slug': 'babysitting', 'category': 'care'},
    {'label': 'Elder Care', 'slug': 'elder_care', 'category': 'care'},
  ];

  bool _loading = true;
  List<Map<String, dynamic>> _vehicles = [];
  List<String> _unlockedCategories = [];
  List<Map<String, dynamic>> _partnerSkills = [];

  @override
  void initState() {
    super.initState();
    _loadAll();
  }

  Future<void> _loadAll() async {
    setState(() => _loading = true);
    try {
      await context.read<AuthProvider>().refreshUser();
      final vehData = await PartnerApiService.getVehicleStatus();
      final skillRows = await PartnerApiService.getPartnerSkills();
      if (!mounted) return;
      setState(() {
        _vehicles = ((vehData['vehicles'] as List?) ?? const [])
            .map((e) => Map<String, dynamic>.from(e as Map))
            .toList();
        _unlockedCategories = ((vehData['unlockedCategories'] as List?) ?? const [])
            .map((e) => e.toString())
            .toList();
        _partnerSkills = skillRows;
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _requestNewSkill() async {
    final existingSlugs = _partnerSkills
        .map((s) => s['skill_slug']?.toString() ?? '')
        .toSet();
    final available = _repairAndHomeSkills
        .where((s) => !existingSlugs.contains(s['slug']))
        .toList();
    if (available.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('All Home & Repair skills are already requested or verified.')),
      );
      return;
    }

    final selected = await showModalBottomSheet<Map<String, String>>(
      context: context,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Padding(
              padding: EdgeInsets.all(16),
              child: Text(
                'Add Skill for Physical Verification',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
              ),
            ),
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 16),
              child: Text(
                'Each Home & Repair skill requires separate physical verification before you can accept tasks in that skill.',
                style: TextStyle(fontSize: 12.5, color: Color(0xFF64748B)),
              ),
            ),
            const SizedBox(height: 8),
            Flexible(
              child: ListView.builder(
                shrinkWrap: true,
                itemCount: available.length,
                itemBuilder: (_, i) {
                  final sk = available[i];
                  return ListTile(
                    leading: const Icon(Icons.build_circle_outlined, color: AppColors.primary),
                    title: Text(sk['label']!),
                    subtitle: Text('Category: ${sk['category']!.toUpperCase()}'),
                    onTap: () => Navigator.pop(ctx, sk),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );

    if (selected == null || !mounted) return;
    try {
      await PartnerApiService.requestSkillVerification([
        {'skill': selected['label']!, 'category': selected['category']!},
      ]);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('${selected['label']} queued for physical verification!'),
          backgroundColor: const Color(0xFF16A34A),
        ),
      );
      await _loadAll();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.toString()), backgroundColor: AppColors.danger),
      );
    }
  }

  Color _statusBg(String status) {
    switch (status.toLowerCase()) {
      case 'verified':
      case 'approved':
        return const Color(0xFFDCFCE7);
      case 'pending':
        return const Color(0xFFFEF3C7);
      case 'rejected':
        return const Color(0xFFFEE2E2);
      default:
        return const Color(0xFFF1F5F9);
    }
  }

  Color _statusFg(String status) {
    switch (status.toLowerCase()) {
      case 'verified':
      case 'approved':
        return const Color(0xFF166534);
      case 'pending':
        return const Color(0xFF92400E);
      case 'rejected':
        return const Color(0xFF991B1B);
      default:
        return const Color(0xFF475569);
    }
  }

  @override
  Widget build(BuildContext context) {
    final user = context.watch<AuthProvider>().user;
    final kycStatus = (user?.kycStatus ?? 'none').toLowerCase();
    final physStatus = (user?.physicalVerificationStatus ?? 'none').toLowerCase();
    final vehStatus = (user?.vehicleVerificationStatus ?? 'none').toLowerCase();

    return Scaffold(
      appBar: AppBar(title: const Text('Partner Verification Hub')),
      body: RefreshIndicator(
        onRefresh: _loadAll,
        child: _loading
            ? const Center(child: CircularProgressIndicator())
            : ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  _VerificationCard(
                    icon: Icons.verified_user_outlined,
                    title: '1. Digital KYC (Mandatory)',
                    subtitle: 'Verify Aadhaar / PAN identity to activate your Partner account.',
                    statusLabel: kycStatus.toUpperCase(),
                    statusBg: _statusBg(kycStatus),
                    statusFg: _statusFg(kycStatus),
                    actionLabel: user?.isKycVerified == true ? 'Verified' : 'Complete KYC',
                    onAction: user?.isKycVerified == true
                        ? null
                        : () => context.push('/kyc').then((_) => _loadAll()),
                  ),
                  const SizedBox(height: 14),
                  _VerificationCard(
                    icon: Icons.two_wheeler_rounded,
                    title: '2. Vehicle Verification (Delivery / Grocery / Shopping)',
                    subtitle: _unlockedCategories.isNotEmpty
                        ? 'Unlocked: ${_unlockedCategories.join(", ")}'
                        : 'Verify your Bike to unlock Delivery, Grocery & Shopping tasks (Auto/Car/Tempo unlocks Moving & Driving).',
                    statusLabel: vehStatus.toUpperCase(),
                    statusBg: _statusBg(vehStatus),
                    statusFg: _statusFg(vehStatus),
                    actionLabel: _vehicles.isEmpty ? 'Verify Vehicle' : 'Update / Add Vehicle',
                    onAction: () => context.push('/vehicle-verification').then((_) => _loadAll()),
                  ),
                  const SizedBox(height: 14),
                  Card(
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              const Icon(Icons.handyman_rounded, color: AppColors.primary),
                              const SizedBox(width: 10),
                              const Expanded(
                                child: Text(
                                  '3. Home & Repair Skills (Per-Skill Physical Verification)',
                                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
                                ),
                              ),
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                decoration: BoxDecoration(
                                  color: _statusBg(physStatus),
                                  borderRadius: BorderRadius.circular(12),
                                ),
                                child: Text(
                                  physStatus.toUpperCase(),
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w700,
                                    color: _statusFg(physStatus),
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          const Text(
                            'Complete general physical onboarding and physically verify each skill (e.g., Electrician, Plumbing) individually. Adding a new skill requires fresh physical verification for that skill.',
                            style: TextStyle(fontSize: 12.5, color: Color(0xFF64748B)),
                          ),
                          const SizedBox(height: 12),
                          if (physStatus != 'verified')
                            SizedBox(
                              width: double.infinity,
                              child: OutlinedButton.icon(
                                icon: const Icon(Icons.assignment_ind_outlined),
                                label: const Text('Complete General Physical Onboarding'),
                                onPressed: () =>
                                    context.push('/physical-onboarding').then((_) => _loadAll()),
                              ),
                            ),
                          if (_partnerSkills.isNotEmpty) ...[
                            const SizedBox(height: 10),
                            Wrap(
                              spacing: 8,
                              runSpacing: 8,
                              children: _partnerSkills.map((s) {
                                final label = (s['skill_label'] ?? s['skill_slug'] ?? '').toString();
                                final st = (s['status'] ?? 'pending').toString();
                                return Chip(
                                  backgroundColor: _statusBg(st),
                                  label: Text(
                                    '$label • ${st.toUpperCase()}',
                                    style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w700,
                                      color: _statusFg(st),
                                    ),
                                  ),
                                );
                              }).toList(),
                            ),
                          ],
                          const SizedBox(height: 12),
                          SizedBox(
                            width: double.infinity,
                            child: ElevatedButton.icon(
                              icon: const Icon(Icons.add_circle_outline),
                              label: const Text('Add / Request Skill Physical Verification'),
                              onPressed: _requestNewSkill,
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

class _VerificationCard extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final String statusLabel;
  final Color statusBg;
  final Color statusFg;
  final String actionLabel;
  final VoidCallback? onAction;

  const _VerificationCard({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.statusLabel,
    required this.statusBg,
    required this.statusFg,
    required this.actionLabel,
    this.onAction,
  });

  @override
  Widget build(BuildContext context) {
    return Card(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(icon, color: AppColors.primary),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    title,
                    style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  decoration: BoxDecoration(
                    color: statusBg,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    statusLabel,
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: statusFg,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              subtitle,
              style: const TextStyle(fontSize: 12.5, color: Color(0xFF64748B)),
            ),
            if (onAction != null) ...[
              const SizedBox(height: 12),
              SizedBox(
                width: double.infinity,
                child: ElevatedButton(
                  onPressed: onAction,
                  child: Text(actionLabel),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
