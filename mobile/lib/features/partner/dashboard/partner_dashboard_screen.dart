import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import '../services/partner_api_service.dart';
import '../../../shared/models/task.dart';
import '../../../shared/models/user.dart';
import '../../../shared/providers/auth_provider.dart';
import '../../../shared/providers/notification_provider.dart';
import '../../../shared/providers/task_provider.dart';
import '../../../shared/providers/wallet_provider.dart';
import '../../../core/storage/storage_service.dart';
import '../onboarding/partner_delivery_flow_screens.dart';
import '../onboarding/partner_home_repair_onboarding_screen.dart';
import '../onboarding/partner_onboarding_helpers.dart';
import '../onboarding/partner_store_onboarding_screens.dart';
import 'partner_account_settings_screen.dart';
import '../store_hub/store_partner_hub_screen.dart';
import '../garage/garage_home_dashboard.dart';
import '../verification/freelancer_portfolio_screen.dart';
import '../browse_jobs/freelancer_apply_sheet.dart';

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
  bool _garageShopOpen = true;
  List<Map<String, dynamic>> _eligibleTasks = [];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      try {
        await context.read<AuthProvider>().refreshUser();
      } catch (_) {}
      if (mounted) {
        await Future.wait([
          _loadEligibleTasks(),
          context.read<WalletProvider>().fetchWallet(role: 'partner'),
          context.read<TaskProvider>().fetchMyTasks(),
          context.read<NotificationProvider>().fetchNotifications(),
        ]);
      }
    });
  }

  Future<void> _loadEligibleTasks() async {
    final user = context.read<AuthProvider>().user;
    if (user?.isStorePartner == true) {
      if (mounted) setState(() => _loadingTasks = false);
      return;
    }
    setState(() => _loadingTasks = true);
    double? lat;
    double? lng;
    try {
      final pos = await Geolocator.getLastKnownPosition();
      if (pos != null) {
        lat = pos.latitude;
        lng = pos.longitude;
      } else {
        final perm = await Geolocator.checkPermission();
        if (perm == LocationPermission.always ||
            perm == LocationPermission.whileInUse) {
          final cur = await Geolocator.getCurrentPosition(
            desiredAccuracy: LocationAccuracy.medium,
          ).timeout(const Duration(seconds: 4));
          lat = cur.latitude;
          lng = cur.longitude;
        }
      }
    } catch (_) {}

    List<Map<String, dynamic>> tasks = [];
    try {
      tasks = await PartnerApiService.getPartnerEligibleTasks(
        lat: lat,
        lng: lng,
        radiusKm: 30.0,
      );
    } catch (_) {}

    if (tasks.isEmpty && mounted) {
      try {
        final tp = context.read<TaskProvider>();
        await tp.fetchBrowseTasks(refresh: true);
        final myId = user?.id ?? '';
        tasks = tp.browseTasks
            .where((t) {
              final st = t.status.toLowerCase();
              if (st != 'active' && st != 'open' && st != 'posted') return false;
              if (t.posterId == myId) return false;
              if (t.isStoreDeliveryOrder) {
                final sst = (t.storeOrderStatus ?? '').toLowerCase();
                if (sst.isNotEmpty &&
                    sst != 'accepted_packing' &&
                    sst != 'packed') {
                  return false;
                }
              }
              return _matchesPartnerCategory(user, t.category);
            })
            .take(30)
            .map((t) {
              double? distKm;
              if (lat != null &&
                  lng != null &&
                  t.latitude != 0 &&
                  t.longitude != 0) {
                distKm = Geolocator.distanceBetween(
                        lat, lng, t.latitude, t.longitude) /
                    1000.0;
              }
              return <String, dynamic>{
                'id': t.id,
                'title': t.title,
                'category': t.category,
                'price': t.budget % 1 == 0
                    ? t.budget.toInt()
                    : t.budget.toStringAsFixed(0),
                'location_address': t.pickupAddress ?? t.address,
                'drop_location_address': t.dropAddress,
                'order_type': t.orderType,
                if (distKm != null)
                  'distanceKm': double.parse(distKm.toStringAsFixed(2)),
              };
            })
            .toList();
      } catch (_) {}
    }

    if (mounted) {
      setState(() {
        _eligibleTasks = tasks;
        _loadingTasks = false;
      });
    }
  }

  bool _matchesPartnerCategory(User? user, String rawCat) {
    if (user == null) return true;
    final norm = Task.normalizeCategoryKey(rawCat);
    final rawLower = rawCat.trim().toLowerCase();
    final isVehPartner = user.isDeliveryPartner ||
        (user.vehicleVerificationStatus ?? '').toLowerCase() == 'verified';
    if (isVehPartner) {
      if (const {
        'delivery',
        'grocery',
        'groceries',
        'shopping',
        'moving',
        'moving_packing',
        'driving',
        'errands',
        'other',
      }.contains(norm)) {
        return true;
      }
      return rawLower.contains('deliver') ||
          rawLower.contains('grocer') ||
          rawLower.contains('shop') ||
          rawLower.contains('pickup') ||
          rawLower.contains('courier') ||
          rawLower.contains('mov') ||
          rawLower.contains('pack') ||
          rawLower.contains('driv') ||
          rawLower.contains('errand');
    }
    if (user.isHomePartner ||
        user.isRepairPartner ||
        user.isFreelancerPartner ||
        user.isCarePartner) {
      final sub = (user.partnerSubcategory ?? '').trim().toLowerCase();
      if (sub.isEmpty) return true;
      if (sub == 'garage' || sub == 'vehicle') {
        return norm == 'vehicle' ||
            rawLower.contains('vehicle') ||
            rawLower.contains('garage');
      }
      return norm == sub ||
          norm.contains(sub) ||
          user.skills.any((s) => s.toLowerCase().contains(norm));
    }
    return true;
  }

  bool _canPartnerAccept(User? user) {
    if (user == null) return false;
    final vehVerified =
        (user.vehicleVerificationStatus ?? '').toLowerCase() == 'verified' ||
            (user.isDeliveryPartner && user.isPartnerOnboardingVerified);
    final phyVerified =
        (user.physicalVerificationStatus ?? '').toLowerCase() == 'verified';
    if (!user.hasSelectedPartnerCategory && !vehVerified && !phyVerified) {
      return false;
    }
    if (user.isPartnerOnboardingPending || user.isPartnerOnboardingRejected) {
      if (!vehVerified) return false;
    }
    if (!user.isKycVerified && !vehVerified) return false;
    if (user.isDeliveryPartner && !vehVerified) {
      return false;
    }
    if ((user.isHomePartner ||
            user.isRepairPartner ||
            user.isFreelancerPartner ||
            user.isCarePartner) &&
        !phyVerified &&
        !(user.isGaragePartner && user.isPartnerOnboardingVerified)) {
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
    if ((cat == 'home' || cat == 'repair' || cat == 'freelancer' || cat == 'care') &&
        step == 'home_repair_info' &&
        sub.isNotEmpty) {
      final list = cat == 'repair'
          ? kRepairServiceTypes
          : (cat == 'freelancer'
              ? kFreelancerServiceTypes
              : (cat == 'care' ? kCareServiceTypes : kHomeServiceTypes));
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
    final isGarageHome = !isStore && user?.isGaragePartner == true;
    final catTitle = user?.hasSelectedPartnerCategory == true
        ? formatPartnerCategoryTitle(
            user!.partnerCategory, user.partnerSubcategory)
        : 'Workmate4u Partner';
    final subTitle = user?.hasSelectedPartnerCategory == true
        ? (user!.name.isNotEmpty
            ? user.name
            : formatPartnerSubcategoryLabel(user.partnerSubcategory))
        : '';

    return Theme(
      data: OnboardingPalette.themeOverlay(context),
      child: Scaffold(
        backgroundColor: OnboardingPalette.bg,
        appBar: isGarageHome
            ? null
            : AppBar(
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
                      maxLines: 2,
                      softWrap: true,
                      style: const TextStyle(
                        fontSize: 16.5,
                        fontWeight: FontWeight.w900,
                        color: OnboardingPalette.ink,
                      ),
                    ),
                    if (subTitle.isNotEmpty)
                      Text(
                        subTitle,
                        maxLines: 2,
                        softWrap: true,
                        style: const TextStyle(
                          fontSize: 12,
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
                  final walletProvider = context.read<WalletProvider>();
                  final taskProvider = context.read<TaskProvider>();
                  final notifProvider = context.read<NotificationProvider>();
                  await auth.refreshUser();
                  await Future.wait([
                    _loadEligibleTasks(),
                    walletProvider.fetchWallet(role: 'partner'),
                    taskProvider.fetchMyTasks(),
                    notifProvider.fetchNotifications(),
                  ]);
                },
                child: ListView(
                  padding: isGarageHome
                      ? const EdgeInsets.only(bottom: 100)
                      : const EdgeInsets.fromLTRB(16, 12, 16, 100),
                  children: [
                    if (user != null && isGarageHome)
                      Builder(builder: (context) {
                        final wb = context.watch<WalletProvider>().balance;
                        final taskProvider = context.watch<TaskProvider>();
                        final unreadNotifs =
                            context.watch<NotificationProvider>().unreadCount;
                        final completedPartner = taskProvider.myCompletedTasks
                            .where((t) => t.posterId != user.id)
                            .toList();
                        final activePartnerCount = taskProvider.myAcceptedTasks
                            .where((t) => t.posterId != user.id)
                            .length;
                        final completedNet = completedPartner.fold<double>(
                            0, (sum, t) => sum + t.netEarning);
                        final walletNet = wb.totalEarned *
                            (1 - Task.commissionRateForCategory('vehicle'));
                        final garageEarnings =
                            completedNet > 0 ? completedNet : walletNet;
                        final doneOrActiveCount =
                            completedPartner.length + activePartnerCount;
                        final tasksCount = doneOrActiveCount > 0
                            ? doneOrActiveCount
                            : _eligibleTasks.length;
                        return GarageHomeDashboard(
                          garageName: user.name.isNotEmpty
                              ? user.name
                              : 'Garage Partner',
                          ownerName: user.name.isNotEmpty
                              ? user.name
                              : 'Partner',
                          vehicleTypesLabel: 'Bike, Scooty and Car',
                          isVerified: _canPartnerAccept(user),
                          isOpen: _garageShopOpen,
                          earnings: garageEarnings,
                          tasksCount: tasksCount,
                          rating: user.rating,
                          unreadNotifications: unreadNotifs,
                          onToggleOpen: (v) =>
                              setState(() => _garageShopOpen = v),
                          onNotificationsTap: () =>
                              context.push('/notifications'),
                          onVehicleTasksTap: () => context.go('/browse'),
                          onMyJobsTap: () => context.go('/my-tasks'),
                          onPayoutsTap: () => context.push('/wallet'),
                          onSettingsTap: () => Navigator.of(context).push(
                            MaterialPageRoute(
                              builder: (_) =>
                                  const PartnerAccountSettingsScreen(),
                            ),
                          ),
                        );
                      })
                    else if (user != null)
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
                    if (!isGarageHome) ...[
                    const SizedBox(height: 16),
                    Row(
                        children: [
                        Expanded(
                          child: Text(
                            user?.isDeliveryPartner == true
                                ? 'Live Delivery & Grocery Tasks'
                                : user?.isGaragePartner == true
                                    ? 'Live Garage & Vehicle Requests'
                                    : user?.isCarePartner == true
                                        ? 'Live ${subTitle.isNotEmpty ? subTitle : "Care"} Requests'
                                        : user?.isHomePartner == true
                                            ? 'Live ${subTitle.isNotEmpty ? subTitle : "Home Service"} Tasks'
                                            : user?.isFreelancerPartner == true
                                                ? 'Live ${subTitle.isNotEmpty ? subTitle : "Freelancer"} Tasks'
                                                : 'Live ${subTitle.isNotEmpty ? subTitle : "Repair"} Requests',
                            maxLines: 3,
                            softWrap: true,
                            style: const TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w800,
                              color: OnboardingPalette.ink,
                              height: 1.25,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        TextButton.icon(
                          onPressed: _loadEligibleTasks,
                          style: TextButton.styleFrom(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 8, vertical: 6),
                            minimumSize: Size.zero,
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          ),
                          icon: const Icon(Icons.refresh_rounded,
                              size: 16, color: OnboardingPalette.black),
                          label: const Text(
                            'Refresh',
                            style: TextStyle(
                              fontSize: 12.5,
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
                                      maxLines: 3,
                                      softWrap: true,
                                      style: const TextStyle(
                                        fontSize: 15,
                                        fontWeight: FontWeight.w800,
                                        color: OnboardingPalette.ink,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Text(
                                    '₹${((double.tryParse(t['price']?.toString() ?? '0') ?? 0) * ((isStoreOrder || Task.isGroceryOrShoppingCategory(t['category']?.toString() ?? '')) ? 0.90 : 0.88)).toStringAsFixed(0)}',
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
                                '${formatPartnerSubcategoryLabel(t['category']?.toString()).isNotEmpty ? formatPartnerSubcategoryLabel(t['category']?.toString()) : (t['category'] ?? '')}${isStoreOrder ? " • Prepaid Store Order" : ""}',
                                maxLines: 2,
                                softWrap: true,
                                style: const TextStyle(
                                  fontSize: 12,
                                  color: OnboardingPalette.subInk,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              if ((t['location_address'] ?? t['locationAddress'] ?? t['location']) != null)
                                Padding(
                                  padding: const EdgeInsets.only(top: 6),
                                  child: Text(
                                    '${(user?.isCarePartner == true || user?.isHomePartner == true || user?.isRepairPartner == true || user?.isFreelancerPartner == true) ? "Location" : "Pickup"}: ${t['location_address'] ?? t['locationAddress'] ?? t['location']}',
                                    maxLines: 3,
                                    softWrap: true,
                                    style: const TextStyle(
                                      fontSize: 12.5,
                                      color: OnboardingPalette.subInk,
                                    ),
                                  ),
                                ),
                              if ((t['drop_location_address'] ?? t['dropLocationAddress']) != null)
                                Padding(
                                  padding: const EdgeInsets.only(top: 2),
                                  child: Text(
                                    'Drop: ${t['drop_location_address'] ?? t['dropLocationAddress']}',
                                    maxLines: 3,
                                    softWrap: true,
                                    style: const TextStyle(
                                      fontSize: 12.5,
                                      color: OnboardingPalette.subInk,
                                    ),
                                  ),
                                ),
                              const SizedBox(height: 10),
                              Builder(builder: (context) {
                                final isFreelancerTask =
                                    Task.isProfessionalCategory(
                                        t['category']?.toString() ?? '');
                                final appCount = int.tryParse(
                                        (t['applicants_count'] ?? 0)
                                            .toString()) ??
                                    0;
                                final hasApplied = t['has_applied'] == true;
                                final isFull =
                                    isFreelancerTask && appCount >= 20;
                                final canAct = _canPartnerAccept(user) &&
                                    !hasApplied &&
                                    !isFull;
                                final btnLabel = !_canPartnerAccept(user)
                                    ? 'Verification Pending'
                                    : isFreelancerTask
                                        ? (hasApplied
                                            ? 'Applied ✓'
                                            : (isFull
                                                ? 'Applications Full'
                                                : 'Apply Now'))
                                        : 'Accept Task';
                                return SizedBox(
                                  width: double.infinity,
                                  child: ElevatedButton(
                                    onPressed: canAct
                                        ? () async {
                                            if (isFreelancerTask) {
                                              final applied =
                                                  await FreelancerApplySheet.show(
                                                context,
                                                taskId: tid.toString(),
                                                taskTitle:
                                                    t['title']?.toString() ??
                                                        'Project',
                                                applicantsCount: appCount,
                                              );
                                              if (applied == true && mounted) {
                                                setState(() {
                                                  t['has_applied'] = true;
                                                  t['applicants_count'] =
                                                      appCount + 1;
                                                });
                                                _loadEligibleTasks();
                                              }
                                            } else {
                                              _acceptEligibleTask(tid);
                                            }
                                          }
                                        : null,
                                    style: ElevatedButton.styleFrom(
                                      backgroundColor: canAct
                                          ? (isFreelancerTask
                                              ? const Color(0xFF0F766E)
                                              : OnboardingPalette.black)
                                          : const Color(0xFFB5B0AC),
                                      foregroundColor: Colors.white,
                                      shape: RoundedRectangleBorder(
                                        borderRadius:
                                            BorderRadius.circular(12),
                                      ),
                                    ),
                                    child: Text(btnLabel),
                                  ),
                                );
                              }),
                            ],
                          ),
                        );
                      }),
                    ],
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

  static Widget _heroLabel(String text, {required FontWeight weight}) {
    return FittedBox(
      fit: BoxFit.scaleDown,
      child: Text(
        text,
        maxLines: 1,
        softWrap: false,
        style: TextStyle(fontSize: 13.5, fontWeight: weight),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final firstName = user.name.trim().isEmpty
        ? 'Partner'
        : user.name.trim().split(RegExp(r'\s+')).first;

    if (!user.hasSelectedPartnerCategory) {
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
                  child: const Icon(Icons.grid_view_rounded,
                      color: Colors.white, size: 24),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Hi $firstName • Partner Home',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 16.5,
                          fontWeight: FontWeight.w900,
                          color: OnboardingPalette.ink,
                        ),
                      ),
                      const SizedBox(height: 2),
                      const Text(
                        'Choose a service category to verify & start earning',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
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
            SizedBox(
              width: double.infinity,
              child: ElevatedButton.icon(
                onPressed: () => context.push('/partner-onboarding'),
                style: ElevatedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(
                      horizontal: 12, vertical: 12),
                ),
                icon: const Icon(Icons.category_outlined, size: 18),
                label: _heroLabel('Choose Service Category',
                    weight: FontWeight.w800),
              ),
            ),
          ],
        ),
      );
    }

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
                        maxLines: 2,
                        softWrap: true,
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
                        maxLines: 3,
                        softWrap: true,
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
                      padding: const EdgeInsets.symmetric(
                          horizontal: 10, vertical: 11),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    icon: const Icon(Icons.explore_outlined, size: 17),
                    label: _heroLabel('Explore Tasks', weight: FontWeight.w800),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: onVerificationTap,
                    style: OutlinedButton.styleFrom(
                      foregroundColor: Colors.white,
                      side: const BorderSide(color: Colors.white54),
                      padding: const EdgeInsets.symmetric(
                          horizontal: 10, vertical: 11),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    icon: const Icon(Icons.two_wheeler_outlined, size: 17),
                    label: _heroLabel('Vehicle Info', weight: FontWeight.w700),
                  ),
                ),
              ],
            ),
          ],
        ),
      );
    }

    if (user.isHomePartner || user.isFreelancerPartner) {
      final isFreelancer = user.isFreelancerPartner;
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
                  child: Icon(
                      isFreelancer
                          ? Icons.work_outline_rounded
                          : Icons.home_work_outlined,
                      color: Colors.white,
                      size: 26),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Hi $firstName • ${isFreelancer ? "Freelancer" : "Home Services"}',
                        maxLines: 2,
                        softWrap: true,
                        style: const TextStyle(
                          fontSize: 16.5,
                          fontWeight: FontWeight.w900,
                          color: OnboardingPalette.ink,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        'Primary ${isFreelancer ? "Category" : "Service"}: ${subLabel.isNotEmpty ? subLabel : (isFreelancer ? "Freelancer" : "Home Service")}',
                        maxLines: 3,
                        softWrap: true,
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
                    style: ElevatedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 10, vertical: 11),
                    ),
                    icon: const Icon(Icons.work_outline_rounded, size: 17),
                    label: _heroLabel(
                        isFreelancer ? 'Projects' : 'Home Tasks',
                        weight: FontWeight.w800),
                  ),
                ),
                if (isFreelancer) ...[
                  const SizedBox(width: 10),
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: () => Navigator.of(context, rootNavigator: true)
                          .push(
                        MaterialPageRoute(
                          builder: (_) => const FreelancerPortfolioScreen(),
                        ),
                      ),
                      style: OutlinedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 10, vertical: 11),
                      ),
                      icon: const Icon(Icons.collections_bookmark_outlined,
                          size: 17),
                      label: _heroLabel('My Portfolio', weight: FontWeight.w700),
                    ),
                  ),
                ] else ...[
                  const SizedBox(width: 10),
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: onVerificationTap,
                      style: OutlinedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 10, vertical: 11),
                      ),
                      icon: const Icon(Icons.add_task_rounded, size: 17),
                      label: _heroLabel('Add Skill', weight: FontWeight.w700),
                    ),
                  ),
                ],
              ],
            ),
          ],
        ),
      );
    }

    if (user.isCarePartner) {
      final careLabel = formatPartnerSubcategoryLabel(user.partnerSubcategory);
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
                  child: const Icon(Icons.volunteer_activism_outlined,
                      color: Colors.white, size: 25),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Hi $firstName • Care Specialist',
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
                        'Verified Care Service: ${careLabel.isNotEmpty ? careLabel : "Care Services"}',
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
                    style: ElevatedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 10, vertical: 11),
                    ),
                    icon: const Icon(Icons.volunteer_activism_outlined,
                        size: 17),
                    label: _heroLabel('Care Requests', weight: FontWeight.w800),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: onVerificationTap,
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 10, vertical: 11),
                    ),
                    icon: const Icon(Icons.verified_user_outlined, size: 17),
                    label: _heroLabel('Verification', weight: FontWeight.w700),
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
                      tradeLabel.toLowerCase().contains('garage')
                          ? 'Hi $firstName • Garage & Vehicle Partner'
                          : 'Hi $firstName • Repair Specialist',
                      maxLines: 2,
                      softWrap: true,
                      style: const TextStyle(
                        fontSize: 16.5,
                        fontWeight: FontWeight.w900,
                        color: OnboardingPalette.ink,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Verified Trade: ${tradeLabel.isNotEmpty ? tradeLabel : "Repair"}',
                      maxLines: 3,
                      softWrap: true,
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
                  style: ElevatedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 10, vertical: 11),
                  ),
                  icon: const Icon(Icons.build_outlined, size: 17),
                  label: _heroLabel('Repair Jobs', weight: FontWeight.w800),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: onVerificationTap,
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 10, vertical: 11),
                  ),
                  icon: const Icon(Icons.verified_user_outlined, size: 17),
                  label: _heroLabel('Verification', weight: FontWeight.w700),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
