import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import '../services/partner_api_service.dart';
import '../../../shared/models/user.dart';
import '../../../shared/providers/auth_provider.dart';
import '../onboarding/partner_home_repair_onboarding_screen.dart';
import '../onboarding/partner_onboarding_helpers.dart';

/// Category-specific Partner Verification & Skills Hub.
/// - Strictly renders ONLY sections relevant to the Partner's fixed service category.
/// - Service category cannot be changed once created.
/// - Delivery Partners see Vehicle Verification / Update Vehicle.
/// - Home Service Partners ONLY can add extra Home Service skills via Physical Onboarding.
/// - Blocks starting a new verification request while one is already pending review.
class PartnerVerificationHubScreen extends StatefulWidget {
  const PartnerVerificationHubScreen({super.key});

  @override
  State<PartnerVerificationHubScreen> createState() =>
      _PartnerVerificationHubScreenState();
}

class _PartnerVerificationHubScreenState
    extends State<PartnerVerificationHubScreen> {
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
      final auth = context.read<AuthProvider>();
      await auth.refreshUser();
      if (!mounted) return;
      final user = auth.user;
      if (user?.isDeliveryPartner == true) {
        final vehData = await PartnerApiService.getVehicleStatus();
        _vehicles = ((vehData['vehicles'] as List?) ?? const [])
            .map((e) => Map<String, dynamic>.from(e as Map))
            .toList();
        _unlockedCategories =
            ((vehData['unlockedCategories'] as List?) ?? const [])
                .map((e) => e.toString())
                .toList();
      }
      if (user?.isHomePartner == true ||
          user?.isRepairPartner == true ||
          user?.isFreelancerPartner == true ||
          user?.isCarePartner == true) {
        _partnerSkills = await PartnerApiService.getPartnerSkills();
      }
      if (!mounted) return;
      setState(() => _loading = false);
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  bool _hasPendingVerification(User? user) {
    if (user == null) return false;
    if (user.isPartnerOnboardingPending) return true;
    if ((user.kycStatus ?? '').toLowerCase() == 'pending') return true;
    if (user.isDeliveryPartner &&
        (user.vehicleVerificationStatus ?? '').toLowerCase() == 'pending') {
      return true;
    }
    if ((user.isHomePartner ||
            user.isRepairPartner ||
            user.isFreelancerPartner ||
            user.isCarePartner) &&
        (user.physicalVerificationStatus ?? '').toLowerCase() == 'pending') {
      return true;
    }
    if (_vehicles
        .any((v) => (v['status'] ?? '').toString().toLowerCase() == 'pending')) {
      return true;
    }
    if (_partnerSkills
        .any((s) => (s['status'] ?? '').toString().toLowerCase() == 'pending')) {
      return true;
    }
    return false;
  }

  void _showPendingBlockedSnackBar() {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text(
          'A verification request is already under review. Wait until it completes before submitting another.',
        ),
        backgroundColor: OnboardingPalette.black,
      ),
    );
  }

  /// Strictly available ONLY to Home Service Partners, offering ONLY kHomeServiceTypes.
  Future<void> _addHomeServiceSkill(User user) async {
    if (_hasPendingVerification(user)) {
      _showPendingBlockedSnackBar();
      return;
    }

    final existingSlugs = <String>{
      if ((user.partnerSubcategory ?? '').isNotEmpty)
        user.partnerSubcategory!.toLowerCase(),
      ..._partnerSkills.map(
        (s) => (s['skill_slug'] ?? s['skill_label'] ?? '')
            .toString()
            .toLowerCase(),
      ),
      ...user.skills.map((s) => s.toLowerCase()),
    };

    final available = kHomeServiceTypes
        .where((opt) => !existingSlugs.contains(opt.id.toLowerCase()) &&
            !existingSlugs.contains(opt.label.toLowerCase()))
        .toList();

    if (available.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('All Home Service skills are already added or pending.'),
        ),
      );
      return;
    }

    final selected = await showModalBottomSheet<PartnerSubOption>(
      context: context,
      backgroundColor: OnboardingPalette.card,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Add Another Home Service Skill',
                style: TextStyle(
                  fontSize: 16.5,
                  fontWeight: FontWeight.w900,
                  color: OnboardingPalette.ink,
                ),
              ),
              const SizedBox(height: 4),
              const Text(
                'Requires fresh Physical Onboarding & document review before you can accept tasks in that skill.',
                style: TextStyle(
                  fontSize: 12.5,
                  color: OnboardingPalette.subInk,
                ),
              ),
              const SizedBox(height: 10),
              Flexible(
                child: ListView.builder(
                  shrinkWrap: true,
                  itemCount: available.length,
                  itemBuilder: (_, i) {
                    final opt = available[i];
                    return ListTile(
                      leading: Container(
                        width: 40,
                        height: 40,
                        decoration: BoxDecoration(
                          color: OnboardingPalette.bg,
                          borderRadius: BorderRadius.circular(11),
                        ),
                        child: Icon(opt.icon, color: OnboardingPalette.black),
                      ),
                      title: Text(
                        opt.label,
                        style: const TextStyle(fontWeight: FontWeight.w800),
                      ),
                      subtitle: Text(
                        opt.subtitle,
                        style: const TextStyle(
                          fontSize: 12,
                          color: OnboardingPalette.subInk,
                        ),
                      ),
                      trailing: const Icon(Icons.arrow_forward_ios_rounded,
                          size: 14, color: OnboardingPalette.black),
                      onTap: () => Navigator.pop(ctx, opt),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );

    if (selected == null || !mounted) return;

    final isAlreadyVerified =
        (user.partnerOnboardingStatus ?? 'none').toLowerCase() == 'verified' ||
        (user.physicalVerificationStatus ?? 'none').toLowerCase() == 'verified';

    if (isAlreadyVerified) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
          title: Row(
            children: [
              Icon(selected.icon, color: OnboardingPalette.black, size: 22),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Add ${selected.label}',
                  style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 17),
                ),
              ),
            ],
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Your Home Service Partner profile is already verified. No need to refill your details — we will attach your existing profile & documents as reference.',
                style: TextStyle(fontSize: 13, color: OnboardingPalette.subInk, height: 1.4),
              ),
              const SizedBox(height: 12),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: OnboardingPalette.bg,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: OnboardingPalette.border),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Name: ${user.name}',
                      style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
                    ),
                    if ((user.phone ?? '').trim().isNotEmpty) ...[
                      const SizedBox(height: 3),
                      Text(
                        'Mobile: ${user.phone}',
                        style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
                      ),
                    ],
                    if ((user.partnerAddress ?? '').trim().isNotEmpty) ...[
                      const SizedBox(height: 3),
                      Text(
                        'Address: ${user.partnerAddress}',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 12, color: OnboardingPalette.subInk),
                      ),
                    ],
                    const SizedBox(height: 4),
                    const Text(
                      'KYC & Profile: Verified (Reused)',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: Color(0xFF166534),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel'),
            ),
            ElevatedButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Submit for Physical Onboarding'),
            ),
          ],
        ),
      );

      if (confirmed != true || !mounted) return;
      try {
        await PartnerApiService.requestSkillVerification(
          [
            {'skill': selected.label, 'category': 'home'},
          ],
          notes:
              'Skill addition request using existing verified Home Partner profile '
              '(Name: ${user.name}, Phone: ${user.phone ?? "N/A"}, '
              'Address: ${user.partnerAddress ?? "N/A"})',
        );
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              '${selected.label} submitted for Physical Onboarding! Your existing verified skills remain active.',
            ),
            backgroundColor: const Color(0xFF16A34A),
          ),
        );
        await _loadAll();
      } catch (e) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(e.toString().replaceFirst('Exception: ', '')),
            backgroundColor: OnboardingPalette.danger,
          ),
        );
      }
      return;
    }

    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => PartnerHomeRepairOnboardingScreen(
          partnerCategory: 'home',
          serviceOption: selected,
        ),
      ),
    );
    if (mounted) await _loadAll();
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
        return OnboardingPalette.bg;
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
        return OnboardingPalette.subInk;
    }
  }

  @override
  Widget build(BuildContext context) {
    final user = context.watch<AuthProvider>().user;
    final kycStatus = (user?.kycStatus ?? 'none').toLowerCase();
    final physStatus = (user?.physicalVerificationStatus ?? 'none').toLowerCase();
    final vehStatus = (user?.vehicleVerificationStatus ?? 'none').toLowerCase();
    final isPending = _hasPendingVerification(user);
    final catTitle = formatPartnerCategoryTitle(user?.partnerCategory);
    final subTitle = formatPartnerSubcategoryLabel(user?.partnerSubcategory);

    return Theme(
      data: OnboardingPalette.themeOverlay(context),
      child: Scaffold(
        backgroundColor: OnboardingPalette.bg,
        appBar: AppBar(
          backgroundColor: OnboardingPalette.bg,
          title: const FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text('Account & Verification', maxLines: 1, softWrap: false),
          ),
        ),
        body: RefreshIndicator(
          color: OnboardingPalette.black,
          onRefresh: _loadAll,
          child: _loading
              ? const Center(
                  child: CircularProgressIndicator(
                      color: OnboardingPalette.black),
                )
              : ListView(
                  padding: const EdgeInsets.all(16),
                  children: [
                    // Locked Service Category Card (Read-only once created)
                    Container(
                      padding: const EdgeInsets.all(15),
                      decoration: BoxDecoration(
                        color: OnboardingPalette.card,
                        borderRadius: BorderRadius.circular(18),
                        border: Border.all(
                            color: OnboardingPalette.black, width: 1.4),
                      ),
                      child: Row(
                        children: [
                          Container(
                            width: 44,
                            height: 44,
                            decoration: BoxDecoration(
                              color: OnboardingPalette.black,
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: const Icon(Icons.lock_outline_rounded,
                                color: Colors.white, size: 22),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  catTitle,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 15.5,
                                    fontWeight: FontWeight.w900,
                                    color: OnboardingPalette.ink,
                                  ),
                                ),
                                Text(
                                  subTitle.isNotEmpty
                                      ? '$subTitle • Main category is locked after signup'
                                      : 'Main category cannot be changed after account creation',
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 12,
                                    color: OnboardingPalette.subInk,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (isPending) ...[
                      const SizedBox(height: 12),
                      Container(
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: const Color(0xFFFEF3C7),
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(color: const Color(0xFFF59E0B)),
                        ),
                        child: const Row(
                          children: [
                            Icon(Icons.hourglass_top_rounded,
                                color: Color(0xFF92400E), size: 20),
                            SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                'Verification in progress. New verification or update requests are paused until the current review finishes.',
                                style: TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w700,
                                  color: Color(0xFF92400E),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                    const SizedBox(height: 14),
                    _VerificationCard(
                      icon: Icons.verified_user_outlined,
                      title: 'Digital KYC',
                      subtitle:
                          'Aadhaar / PAN identity verification for your Partner profile.',
                      statusLabel: kycStatus.toUpperCase(),
                      statusBg: _statusBg(kycStatus),
                      statusFg: _statusFg(kycStatus),
                      actionLabel: user?.isKycVerified == true
                          ? 'Verified'
                          : (isPending ? 'Under Review' : 'Complete KYC'),
                      onAction: user?.isKycVerified == true || isPending
                          ? null
                          : () => context.push('/kyc').then((_) => _loadAll()),
                    ),
                    if (user?.isDeliveryPartner == true) ...[
                      const SizedBox(height: 14),
                      _VerificationCard(
                        icon: Icons.two_wheeler_rounded,
                        title: 'Delivery Vehicle Verification',
                        subtitle: _unlockedCategories.isNotEmpty
                            ? 'Vehicle: ${subTitle.isNotEmpty ? subTitle : "Verified"} • Unlocked: ${_unlockedCategories.join(", ")}'
                            : 'Verify DL, RC, Insurance & PUC per Motor Vehicles Act 1988. Changing vehicle requires fresh verification.',
                        statusLabel: vehStatus.toUpperCase(),
                        statusBg: _statusBg(vehStatus),
                        statusFg: _statusFg(vehStatus),
                        actionLabel: isPending
                            ? 'Verification Pending'
                            : (_vehicles.isEmpty && vehStatus != 'verified'
                                ? 'Verify Vehicle'
                                : 'Change / Update Vehicle'),
                        onAction: isPending
                            ? null
                            : () => context
                                .push('/vehicle-verification')
                                .then((_) => _loadAll()),
                      ),
                    ],
                    if (user?.isStorePartner == true) ...[
                      const SizedBox(height: 14),
                      _VerificationCard(
                        icon: Icons.storefront_outlined,
                        title: 'Store & Business Verification',
                        subtitle:
                            'Store Type: ${subTitle.isNotEmpty ? subTitle : "Store"}. Business proof, owner identity, and catalog approved by WorkmateAdmin.',
                        statusLabel: (user?.partnerOnboardingStatus ?? 'none')
                            .toUpperCase(),
                        statusBg: _statusBg(
                            user?.partnerOnboardingStatus ?? 'none'),
                        statusFg: _statusFg(
                            user?.partnerOnboardingStatus ?? 'none'),
                        actionLabel: 'Manage Store & Catalog',
                        onAction: isPending
                            ? null
                            : () => context.push('/store-hub'),
                      ),
                    ],
                    if (user?.isHomePartner == true ||
                        user?.isRepairPartner == true ||
                        user?.isFreelancerPartner == true ||
                        user?.isCarePartner == true) ...[
                      const SizedBox(height: 14),
                      Container(
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(
                          color: OnboardingPalette.card,
                          borderRadius: BorderRadius.circular(18),
                          border: Border.all(color: OnboardingPalette.border),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Icon(
                                  user?.isHomePartner == true
                                      ? Icons.home_work_outlined
                                      : user?.isFreelancerPartner == true
                                          ? Icons.work_outline_rounded
                                          : user?.isCarePartner == true
                                              ? Icons.volunteer_activism_outlined
                                              : Icons.handyman_outlined,
                                  color: OnboardingPalette.black,
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Text(
                                    user?.isHomePartner == true
                                        ? 'Verified Home Service Skills'
                                        : user?.isFreelancerPartner == true
                                            ? 'Verified Freelancer Skills'
                                            : user?.isCarePartner == true
                                                ? 'Verified Care Service'
                                                : 'Verified Repair Trade Skill',
                                    style: const TextStyle(
                                      fontSize: 15,
                                      fontWeight: FontWeight.w800,
                                      color: OnboardingPalette.ink,
                                    ),
                                  ),
                                ),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 8, vertical: 4),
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
                            Text(
                              user?.isHomePartner == true
                                  ? 'Only verified skills unlock tasks. To accept additional Home Service categories, complete Physical Onboarding again for each new skill.'
                                  : user?.isFreelancerPartner == true
                                      ? 'Your verified freelancer category (${subTitle.isNotEmpty ? subTitle : "Freelancer"}) unlocks matching projects and tasks.'
                                      : user?.isCarePartner == true
                                          ? 'Your verified care service (${subTitle.isNotEmpty ? subTitle : "Care Services"}) unlocks matching care requests.'
                                          : 'Your verified repair trade (${subTitle.isNotEmpty ? subTitle : "Repair"}) unlocks matching repair requests.',
                              style: const TextStyle(
                                fontSize: 12.5,
                                color: OnboardingPalette.subInk,
                              ),
                            ),
                            if (_partnerSkills.isNotEmpty) ...[
                              const SizedBox(height: 10),
                              Wrap(
                                spacing: 8,
                                runSpacing: 8,
                                children: _partnerSkills.map((s) {
                                  final label = (s['skill_label'] ??
                                          s['skill_slug'] ??
                                          '')
                                      .toString();
                                  final st =
                                      (s['status'] ?? 'pending').toString();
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
                            if (user?.isHomePartner == true) ...[
                              const SizedBox(height: 12),
                              SizedBox(
                                width: double.infinity,
                                child: ElevatedButton.icon(
                                  icon: const Icon(Icons.add_circle_outline),
                                  label: Text(
                                    isPending
                                        ? 'Verification Pending'
                                        : 'Add Home Skill (Physical Onboarding)',
                                  ),
                                  onPressed: isPending || user == null
                                      ? null
                                      : () => _addHomeServiceSkill(user),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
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
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: OnboardingPalette.card,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: OnboardingPalette.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, color: OnboardingPalette.black),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w800,
                    color: OnboardingPalette.ink,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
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
            style: const TextStyle(
              fontSize: 12.5,
              color: OnboardingPalette.subInk,
            ),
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
    );
  }
}
