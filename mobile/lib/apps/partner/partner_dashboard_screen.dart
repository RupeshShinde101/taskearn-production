import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import '../../core/services/partner_api_service.dart';
import '../../models/user.dart';
import '../../providers/auth_provider.dart';
import '../../providers/task_provider.dart';
import '../../services/storage_service.dart';
import 'onboarding/partner_delivery_flow_screens.dart';
import 'onboarding/partner_home_repair_onboarding_screen.dart';
import 'onboarding/partner_onboarding_helpers.dart';
import 'onboarding/partner_store_onboarding_screens.dart';
import 'store_partner_hub_screen.dart';

/// Main Home Screen for `Workmate4u Partner`.
/// Displays role-specific UI tailored strictly to the Partner's selected category:
/// - Store Partner -> Store Greeting + Orders / Catalog / Store Profile Hub
/// - Delivery Partner -> 3D Vehicle Hero + Unlocked Delivery/Shopping/Grocery Tasks
/// - Home Service Partner -> Home Skills Hero + Eligible Home Service Tasks
/// - Repair Partner -> Trade Technician Hero + Eligible Repair Tasks
/// No wallet balances or Poster-side controls are shown on this screen.
class PartnerDashboardScreen extends StatefulWidget {
  const PartnerDashboardScreen({super.key});

  @override
  State<PartnerDashboardScreen> createState() => _PartnerDashboardScreenState();
}

class _PartnerDashboardScreenState extends State<PartnerDashboardScreen> {
  bool _loadingTasks = true;
  List<Map<String, dynamic>> _eligibleTasks = [];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      context.read<AuthProvider>().refreshUser();
      _loadEligibleTasks();
    });
  }

  Future<void> _loadEligibleTasks() async {
    final user = context.read<AuthProvider>().user;
    if (user?.isStorePartner == true) {
      if (mounted) setState(() => _loadingTasks = false);
      return;
    }
    setState(() => _loadingTasks = true);
    try {
      final tasks = await PartnerApiService.getPartnerEligibleTasks();
      if (mounted) {
        setState(() {
          _eligibleTasks = tasks;
          _loadingTasks = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _loadingTasks = false);
    }
  }

  bool _canPartnerAccept(User? user) {
    if (user == null) return false;
    if (!user.hasSelectedPartnerCategory) return false;
    if (user.isPartnerOnboardingPending || user.isPartnerOnboardingRejected) {
      return false;
    }
    if (!user.isKycVerified) return false;
    if (user.isDeliveryPartner &&
        (user.vehicleVerificationStatus ?? '').toLowerCase() != 'verified') {
      return false;
    }
    if ((user.isHomePartner || user.isRepairPartner) &&
        (user.physicalVerificationStatus ?? '').toLowerCase() != 'verified') {
      return false;
    }
    return true;
  }

  Future<void> _acceptEligibleTask(int taskId) async {
    final user = context.read<AuthProvider>().user;
    if (!_canPartnerAccept(user)) {
      await showPartnerGatingPopup(
        context,
        title: 'Verification Required',
        message: user?.isPartnerOnboardingPending == true
            ? 'Your verification is under review (up to 24 hours). Task acceptance unlocks once admin verifies your account.'
            : 'Please complete your category onboarding & verification before accepting tasks.',
        primaryLabel: user?.isPartnerOnboardingPending == true
            ? 'Check Status'
            : 'Complete Onboarding',
        onPrimary: () {
          if (user?.isPartnerOnboardingPending == true) {
            context.go('/partner-verification-pending',
                extra: formatPartnerCategoryTitle(user?.partnerCategory));
          } else {
            context.go('/partner-onboarding');
          }
        },
      );
      return;
    }

    final tp = context.read<TaskProvider>();
    final ok = await tp.acceptTask(taskId.toString());
    if (!mounted) return;
    if (ok) {
      context.push('/task-in-progress/$taskId');
    } else {
      await showPartnerGatingPopup(
        context,
        title: 'Task Restricted',
        message: tp.error ??
            'Only tasks matching your verified service category can be accepted.',
        primaryLabel: 'Verification Hub',
        onPrimary: () => context.push('/partner-verifications'),
      );
    }
  }

  void _resumeVerification(User? user) {
    final step = StorageService.getString('partner_setup_step') ?? '';
    final cat = (user?.partnerCategory ??
            StorageService.getString('partner_setup_category') ??
            '')
        .toLowerCase();
    final sub = (user?.partnerSubcategory ??
            StorageService.getString('partner_setup_subcategory') ??
            '')
        .toLowerCase();

    if (user?.isPartnerOnboardingPending == true) {
      context.go('/partner-verification-pending',
          extra: formatPartnerCategoryTitle(cat));
      return;
    }

    if (cat == 'delivery' && step == 'delivery_info' && sub.isNotEmpty) {
      final veh = PartnerVehicleChoice.all.firstWhere(
        (v) => v.id == sub,
        orElse: () => PartnerVehicleChoice.all.first,
      );
      Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => PartnerDeliveryInfoScreen(selectedVehicle: veh),
        ),
      );
      return;
    }
    if (cat == 'delivery' && step == 'vehicle') {
      Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => const PartnerVehicleSelectScreen(),
        ),
      );
      return;
    }
    if (cat == 'store' && step == 'store_details' && sub.isNotEmpty) {
      Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => PartnerStoreDetailsScreen(storeCategory: sub),
        ),
      );
      return;
    }
    if ((cat == 'home' || cat == 'repair') &&
        step == 'home_repair_info' &&
        sub.isNotEmpty) {
      final list = cat == 'repair' ? kRepairServiceTypes : kHomeServiceTypes;
      final opt = list.firstWhere((o) => o.id == sub, orElse: () => list.first);
      Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => PartnerHomeRepairOnboardingScreen(
            partnerCategory: cat,
            serviceOption: opt,
          ),
        ),
      );
      return;
    }
    context.go('/partner-onboarding');
  }

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthProvider>();
    final user = auth.user;
    final isStore = user?.isStorePartner == true;
    final catTitle = user?.hasSelectedPartnerCategory == true
        ? formatPartnerCategoryTitle(user!.partnerCategory)
        : 'Workmate4u Partner';
    final subTitle = user?.hasSelectedPartnerCategory == true
        ? formatPartnerSubcategoryLabel(user!.partnerSubcategory)
        : '';

    return Theme(
      data: OnboardingPalette.themeOverlay(context),
      child: Scaffold(
        backgroundColor: OnboardingPalette.bg,
        appBar: AppBar(
          backgroundColor: OnboardingPalette.card,
          elevation: 0,
          scrolledUnderElevation: 0,
          title: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      catTitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w900,
                        color: OnboardingPalette.ink,
                      ),
                    ),
                    if (subTitle.isNotEmpty)
                      Text(
                        subTitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                          color: OnboardingPalette.subInk,
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
          actions: [
            _HeaderStatusBadge(
              verified: isStore
                  ? (user?.isPartnerOnboardingVerified == true)
                  : _canPartnerAccept(user),
              pending: user?.isPartnerOnboardingPending == true,
              onTap: () {
                if (user?.isPartnerOnboardingPending == true) {
                  context.go('/partner-verification-pending', extra: catTitle);
                } else {
                  context.push('/partner-verifications');
                }
              },
            ),
            IconButton(
              tooltip: 'Notifications',
              icon: const Icon(
                Icons.notifications_none_rounded,
                color: OnboardingPalette.ink,
              ),
              onPressed: () => context.push('/notifications'),
            ),
          ],
        ),
        body: isStore
            ? const StorePartnerHubScreen()
            : RefreshIndicator(
                color: OnboardingPalette.black,
                onRefresh: () async {
                  await auth.refreshUser();
                  await _loadEligibleTasks();
                },
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 100),
                  children: [
                    if (user != null)
                      _CategoryHeroBanner(
                        user: user,
                        canAccept: _canPartnerAccept(user),
                        onBrowseTasks: () => context.go('/browse'),
                        onVerificationTap: () {
                          if (!_canPartnerAccept(user)) {
                            _resumeVerification(user);
                          } else {
                            context.push('/partner-verifications');
                          }
                        },
                      ),
                    const SizedBox(height: 16),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            user?.isDeliveryPartner == true
                                ? 'Live Delivery, Grocery & Shopping Tasks'
                                : user?.isHomePartner == true
                                    ? 'Live ${subTitle.isNotEmpty ? subTitle : "Home Service"} Tasks'
                                    : 'Live ${subTitle.isNotEmpty ? subTitle : "Repair"} Requests',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 15.5,
                              fontWeight: FontWeight.w800,
                              color: OnboardingPalette.ink,
                            ),
                          ),
                        ),
                        TextButton.icon(
                          onPressed: _loadEligibleTasks,
                          icon: const Icon(Icons.refresh_rounded,
                              size: 17, color: OnboardingPalette.black),
                          label: const Text(
                            'Refresh',
                            style: TextStyle(
                              color: OnboardingPalette.black,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    if (_loadingTasks)
                      const Padding(
                        padding: EdgeInsets.all(28),
                        child: Center(
                          child: CircularProgressIndicator(
                              color: OnboardingPalette.black),
                        ),
                      )
                    else if (_eligibleTasks.isEmpty)
                      Container(
                        padding: const EdgeInsets.all(22),
                        decoration: BoxDecoration(
                          color: OnboardingPalette.card,
                          borderRadius: BorderRadius.circular(18),
                          border: Border.all(color: OnboardingPalette.border),
                        ),
                        child: Column(
                          children: [
                            Container(
                              width: 52,
                              height: 52,
                              decoration: BoxDecoration(
                                color: OnboardingPalette.bg,
                                borderRadius: BorderRadius.circular(14),
                              ),
                              child: const Icon(
                                Icons.assignment_turned_in_outlined,
                                size: 28,
                                color: OnboardingPalette.black,
                              ),
                            ),
                            const SizedBox(height: 12),
                            Text(
                              _canPartnerAccept(user)
                                  ? 'No nearby ${subTitle.isNotEmpty ? subTitle.toLowerCase() : "matching"} tasks right now.'
                                  : 'Matching tasks unlock once your verification is approved.',
                              textAlign: TextAlign.center,
                              style: const TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w700,
                                color: OnboardingPalette.ink,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              _canPartnerAccept(user)
                                  ? 'Pull down to refresh or tap Tasks below to check all live requests.'
                                  : 'Only tasks matching your selected category can be accepted.',
                              textAlign: TextAlign.center,
                              style: const TextStyle(
                                fontSize: 12.5,
                                color: OnboardingPalette.subInk,
                                height: 1.4,
                              ),
                            ),
                          ],
                        ),
                      )
                    else
                      ..._eligibleTasks.map((t) {
                        final tid = int.tryParse(t['id'].toString()) ?? 0;
                        final isStoreOrder =
                            t['order_type'] == 'store_delivery';
                        return Container(
                          margin: const EdgeInsets.only(bottom: 10),
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                            color: OnboardingPalette.card,
                            borderRadius: BorderRadius.circular(16),
                            border: Border.all(color: OnboardingPalette.border),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      t['title']?.toString() ?? 'Task',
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
                                  Text(
                                    '₹${t['price']}',
                                    style: const TextStyle(
                                      fontSize: 16,
                                      fontWeight: FontWeight.w900,
                                      color: OnboardingPalette.success,
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 4),
                              Text(
                                '${t['category']}${isStoreOrder ? " • Prepaid Store Order" : ""}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 12,
                                  color: OnboardingPalette.subInk,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              if (t['location_address'] != null)
                                Padding(
                                  padding: const EdgeInsets.only(top: 6),
                                  child: Text(
                                    'Pickup: ${t['location_address']}',
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 12.5,
                                      color: OnboardingPalette.subInk,
                                    ),
                                  ),
                                ),
                              if (t['drop_location_address'] != null)
                                Padding(
                                  padding: const EdgeInsets.only(top: 2),
                                  child: Text(
                                    'Drop: ${t['drop_location_address']}',
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 12.5,
                                      color: OnboardingPalette.subInk,
                                    ),
                                  ),
                                ),
                              const SizedBox(height: 10),
                              SizedBox(
                                width: double.infinity,
                                child: ElevatedButton(
                                  onPressed: () => _acceptEligibleTask(tid),
                                  style: ElevatedButton.styleFrom(
                                    backgroundColor: _canPartnerAccept(user)
                                        ? OnboardingPalette.black
                                        : const Color(0xFFB5B0AC),
                                    foregroundColor: Colors.white,
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(12),
                                    ),
                                  ),
                                  child: Text(
                                    _canPartnerAccept(user)
                                        ? 'Accept Task'
                                        : 'Verification Pending',
                                  ),
                                ),
                              ),
                            ],
                          ),
                        );
                      }),
                  ],
                ),
              ),
      ),
    );
  }
}

class _HeaderStatusBadge extends StatelessWidget {
  final bool verified;
  final bool pending;
  final VoidCallback onTap;

  const _HeaderStatusBadge({
    required this.verified,
    required this.pending,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final bg = verified
        ? const Color(0xFFDCFCE7)
        : (pending ? const Color(0xFFFEF3C7) : OnboardingPalette.bg);
    final fg = verified
        ? const Color(0xFF166534)
        : (pending ? const Color(0xFF92400E) : OnboardingPalette.black);
    final label = verified ? 'Verified' : (pending ? 'Pending' : 'Setup');
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 11),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(20),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: fg.withValues(alpha: 0.28)),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                verified
                    ? Icons.verified_rounded
                    : (pending
                        ? Icons.schedule_rounded
                        : Icons.verified_user_outlined),
                size: 14,
                color: fg,
              ),
              const SizedBox(width: 4),
              Text(
                label,
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w800,
                  color: fg,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Unique category-tailored hero card rendered at the top of Partner Home.
class _CategoryHeroBanner extends StatelessWidget {
  final User user;
  final bool canAccept;
  final VoidCallback onBrowseTasks;
  final VoidCallback onVerificationTap;

  const _CategoryHeroBanner({
    required this.user,
    required this.canAccept,
    required this.onBrowseTasks,
    required this.onVerificationTap,
  });

  @override
  Widget build(BuildContext context) {
    final firstName = user.name.trim().isEmpty
        ? 'Partner'
        : user.name.trim().split(RegExp(r'\s+')).first;

    if (user.isDeliveryPartner) {
      final sub = (user.partnerSubcategory ?? '').toLowerCase();
      final veh = PartnerVehicleChoice.all.firstWhere(
        (v) => v.id == sub,
        orElse: () => PartnerVehicleChoice.all.first,
      );
      final isTwoWheeler = sub == 'bike' || sub == 'scooty';
      return Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: OnboardingPalette.black,
          borderRadius: BorderRadius.circular(20),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Hi $firstName, Ready to Ride',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 17,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        isTwoWheeler
                            ? '${veh.name} • Shopping, Grocery & Delivery'
                            : '${veh.name} • Moving, Commercial & Parcel',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white70,
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 10),
                Container(
                  width: 68,
                  height: 68,
                  padding: const EdgeInsets.all(6),
                  decoration: BoxDecoration(
                    color: OnboardingPalette.bg,
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: Image.asset(
                    veh.imageAsset,
                    fit: BoxFit.contain,
                    errorBuilder: (_, __, ___) => const Icon(
                      Icons.two_wheeler_rounded,
                      color: OnboardingPalette.black,
                      size: 34,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            Row(
              children: [
                Expanded(
                  child: ElevatedButton.icon(
                    onPressed: onBrowseTasks,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Colors.white,
                      foregroundColor: OnboardingPalette.ink,
                      padding: const EdgeInsets.symmetric(vertical: 11),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    icon: const Icon(Icons.explore_outlined, size: 18),
                    label: const Text('Explore Tasks',
                        style: TextStyle(fontWeight: FontWeight.w800)),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: onVerificationTap,
                    style: OutlinedButton.styleFrom(
                      foregroundColor: Colors.white,
                      side: const BorderSide(color: Colors.white54),
                      padding: const EdgeInsets.symmetric(vertical: 11),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    icon: const Icon(Icons.two_wheeler_outlined, size: 18),
                    label: const Text('Vehicle Info',
                        style: TextStyle(fontWeight: FontWeight.w700)),
                  ),
                ),
              ],
            ),
          ],
        ),
      );
    }

    if (user.isHomePartner) {
      final subLabel = formatPartnerSubcategoryLabel(user.partnerSubcategory);
      final verifiedSkills = user.skills
          .where((s) => s.trim().isNotEmpty)
          .toSet()
          .toList();
      return Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: OnboardingPalette.card,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: OnboardingPalette.black, width: 1.4),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 48,
                  height: 48,
                  decoration: BoxDecoration(
                    color: OnboardingPalette.black,
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: const Icon(Icons.home_work_outlined,
                      color: Colors.white, size: 26),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Hi $firstName • Home Services',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 16.5,
                          fontWeight: FontWeight.w900,
                          color: OnboardingPalette.ink,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        'Primary Service: ${subLabel.isNotEmpty ? subLabel : "Home Service"}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                          color: OnboardingPalette.subInk,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            if (verifiedSkills.isNotEmpty) ...[
              const SizedBox(height: 12),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: verifiedSkills
                    .map(
                      (sk) => Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 10, vertical: 5),
                        decoration: BoxDecoration(
                          color: OnboardingPalette.bg,
                          borderRadius: BorderRadius.circular(20),
                          border: Border.all(color: OnboardingPalette.border),
                        ),
                        child: Text(
                          sk,
                          style: const TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                            color: OnboardingPalette.ink,
                          ),
                        ),
                      ),
                    )
                    .toList(),
              ),
            ],
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: ElevatedButton.icon(
                    onPressed: onBrowseTasks,
                    icon: const Icon(Icons.work_outline_rounded, size: 17),
                    label: const Text('Home Tasks'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: onVerificationTap,
                    icon: const Icon(Icons.add_task_rounded, size: 17),
                    label: const Text('Add Home Skill'),
                  ),
                ),
              ],
            ),
          ],
        ),
      );
    }

    // Repair Partner Hero Card
    final tradeLabel = formatPartnerSubcategoryLabel(user.partnerSubcategory);
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: OnboardingPalette.card,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: OnboardingPalette.black, width: 1.4),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 48,
                height: 48,
                decoration: BoxDecoration(
                  color: OnboardingPalette.black,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: const Icon(Icons.handyman_outlined,
                    color: Colors.white, size: 25),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Hi $firstName • Repair Specialist',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 16.5,
                        fontWeight: FontWeight.w900,
                        color: OnboardingPalette.ink,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Verified Trade: ${tradeLabel.isNotEmpty ? tradeLabel : "Repair"}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: OnboardingPalette.subInk,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: ElevatedButton.icon(
                  onPressed: onBrowseTasks,
                  icon: const Icon(Icons.build_outlined, size: 17),
                  label: const Text('Repair Jobs'),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: onVerificationTap,
                  icon: const Icon(Icons.verified_user_outlined, size: 17),
                  label: const Text('Verification'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
