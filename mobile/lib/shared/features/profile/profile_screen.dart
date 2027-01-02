import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../../core/config/app_config.dart';
import '../../../features/partner/services/partner_api_service.dart';
import '../../../features/partner/store_hub/store_subscription_dialog.dart';
import '../../../features/partner/dashboard/partner_account_settings_screen.dart';
import '../../models/task.dart';
import '../../models/user.dart';
import '../../providers/auth_provider.dart';
import '../../providers/task_provider.dart';
import '../../providers/notification_provider.dart';
import '../../providers/wallet_provider.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/stitch_theme.dart';
import '../../../core/utils/image_utils.dart';
import '../../../features/partner/verification/freelancer_portfolio_screen.dart';
import '../../../features/partner/execution/proof_camera_screen.dart';
import '../../../features/partner/verification/physical_onboarding_screen.dart';
import '../../../features/partner/verification/vehicle_verification_screen.dart';
part 'profile_sheets_and_widgets.dart';

class ProfileScreen extends StatefulWidget {
  const ProfileScreen({super.key});

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> {
  bool _showSkills = false;
  Map<String, dynamic>? _storeProfile;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final auth = context.read<AuthProvider>();
      await auth.refreshUser();
      if (!mounted) return;
      await _loadStoreProfile();
      if (AppConfig.isPartnerApp && mounted) {
        final role = auth.user?.isStorePartner == true ? 'store' : 'partner';
        context.read<WalletProvider>().fetchWallet(role: role);
      }
    });
  }

  Future<void> _loadStoreProfile() async {
    if (!AppConfig.isPartnerApp) return;
    try {
      final stores = await PartnerApiService.getMyStores();
      if (mounted && stores.isNotEmpty) {
        setState(() => _storeProfile = stores.first);
      }
    } catch (_) {}
  }

  Future<void> _refresh() async {
    final auth = context.read<AuthProvider>();
    await auth.refreshUser();
    await _loadStoreProfile();
    if (AppConfig.isPartnerApp && mounted) {
      final role = auth.user?.isStorePartner == true ? 'store' : 'partner';
      await context.read<WalletProvider>().fetchWallet(role: role);
    }
  }

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthProvider>();
    final wallet = context.watch<WalletProvider>();
    final notifications = context.watch<NotificationProvider>();
    final user = auth.user;
    final firstName = user?.name.split(' ').first ?? 'V';
    final userSkills = user?.skills ?? const <String>[];
    final phyStatus = user?.physicalVerificationStatus;
    final vehStatus = user?.vehicleVerificationStatus;
    final phyRemaining = user?.physicalVerificationReapplyRemaining ?? Duration.zero;
    final vehRemaining = user?.vehicleVerificationReapplyRemaining ?? Duration.zero;

    final isGaragePartner = AppConfig.isPartnerApp &&
        user != null &&
        ((user.partnerSubcategory ?? '').toLowerCase() == 'garage' ||
            (user.partnerSubcategory ?? '').toLowerCase() == 'vehicle' ||
            (_storeProfile?['category']?.toString().toLowerCase() == 'garage'));
    if (isGaragePartner) {
      return _buildGarageCobaltProfile(context, auth, user);
    }

    return Scaffold(
      backgroundColor: StitchColors.canvas,
      body: StitchMapCanvasBackground(
        child: SafeArea(
          top: false,
          bottom: false,
          child: Column(
            children: [
              StitchBrandTopBar(
                includeStatusBarPadding: true,
                backgroundColor: Colors.transparent,
                showBottomBorder: false,
                userInitial: firstName,
                avatarImage: avatarImage(user?.avatar),
                onAvatarTap: () => _showEditDialog(context, auth),
                walletBalanceText:
                    '₹${wallet.balance.balance.toStringAsFixed(0)}',
                onWalletTap: () => context.push(
                  AppConfig.isPartnerApp
                      ? '/wallet?role=${user?.isStorePartner == true ? "store" : "partner"}'
                      : '/wallet',
                ),
                unreadCount: notifications.unreadCount,
                onNotificationTap: () => context.push('/notifications'),
              ),
              Expanded(
                child: RefreshIndicator(
                  color: StitchColors.primary,
                  onRefresh: _refresh,
                  child: SingleChildScrollView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: const EdgeInsets.fromLTRB(16, 14, 16, 20),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: [
                            const Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'Profile',
                                    style: TextStyle(
                                      color: StitchColors.onSurface,
                                      fontSize: 26,
                                      fontWeight: FontWeight.w800,
                                      letterSpacing: -0.4,
                                    ),
                                  ),
                                  SizedBox(height: 2),
                                  Text(
                                    'Manage your account, tasks and settings.',
                                    style: TextStyle(
                                      color: StitchColors.onSurfaceVariant,
                                      fontSize: 13,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            if (!AppConfig.isPartnerApp)
                              InkWell(
                                onTap: () => _showEditDialog(context, auth),
                                borderRadius: BorderRadius.circular(999),
                                child: Container(
                                  width: 40,
                                  height: 40,
                                  decoration: BoxDecoration(
                                    color: StitchColors.surfaceLowest,
                                    shape: BoxShape.circle,
                                    border: Border.all(
                                        color: StitchColors.outlineVariant),
                                    boxShadow: StitchColors.softCardShadow,
                                  ),
                                  alignment: Alignment.center,
                                  child: const Icon(
                                    Icons.edit_outlined,
                                    color: StitchColors.primary,
                                    size: 19,
                                  ),
                                ),
                              ),
                          ],
                        ),
                        const SizedBox(height: 14),
                        if (AppConfig.isPartnerApp)
                          _buildPartnerProfileContent(context, auth, user)
                        else
                          Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
            // ── Avatar, name, email, rating ──────────────────────────────────
            StitchFadeSlideIn(
              child: Container(
                width: double.infinity,
                decoration: BoxDecoration(
                  gradient: const LinearGradient(
                    colors: [
                      StitchColors.surfaceLowest,
                      StitchColors.surfaceLow,
                      StitchColors.surfaceContainer,
                    ],
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                  ),
                  borderRadius: BorderRadius.circular(24),
                  border: Border.all(color: StitchColors.outlineVariant),
                  boxShadow: StitchColors.softCardShadow,
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(23),
                  child: Stack(
                    children: [
                      Positioned.fill(
                        child: IgnorePointer(
                          child: CustomPaint(
                            painter: _ProfileHeroCornerPainter(),
                          ),
                        ),
                      ),
                      SizedBox(
                        width: double.infinity,
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(20, 24, 20, 22),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.center,
                            children: [
                    GestureDetector(
                      onTap: () => _showEditDialog(context, auth),
                      child: Stack(
                        children: [
                          Selector<AuthProvider, String?>(
                            selector: (_, a) => a.user?.avatar,
                            builder: (_, avatar, __) {
                              final avatarImg = avatarImage(avatar);
                              return Container(
                                padding: const EdgeInsets.all(3),
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  gradient: StitchColors.cobaltGradient,
                                  boxShadow: [
                                    BoxShadow(
                                      color: StitchColors.primary
                                          .withValues(alpha: 0.22),
                                      blurRadius: 14,
                                      offset: const Offset(0, 6),
                                    ),
                                  ],
                                ),
                                child: Container(
                                  width: 82,
                                  height: 82,
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    color: StitchColors.surfaceLow,
                                    border: Border.all(
                                      color: Colors.white,
                                      width: 3,
                                    ),
                                  ),
                                  child: ClipOval(
                                    child: avatarImg != null
                                        ? Image(
                                            image: avatarImg,
                                            fit: BoxFit.cover,
                                            width: 82,
                                            height: 82,
                                          )
                                        : Center(
                                            child: Text(
                                              user?.name.isNotEmpty == true
                                                  ? user!.name[0].toUpperCase()
                                                  : 'V',
                                              style: const TextStyle(
                                                fontSize: 32,
                                                fontWeight: FontWeight.w700,
                                                color: StitchColors.primary,
                                              ),
                                            ),
                                          ),
                                  ),
                                ),
                              );
                            },
                          ),
                          Positioned(
                            bottom: 0,
                            right: 0,
                            child: Container(
                              width: 30,
                              height: 30,
                              decoration: BoxDecoration(
                                color: StitchColors.surfaceLowest,
                                shape: BoxShape.circle,
                                border: Border.all(
                                    color: StitchColors.outlineVariant),
                                boxShadow: StitchColors.softCardShadow,
                              ),
                              child: const Icon(
                                Icons.camera_alt_rounded,
                                color: StitchColors.primary,
                                size: 15,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 14),
                    Text(
                      user?.name ?? '',
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        fontSize: 21,
                        fontWeight: FontWeight.w700,
                        color: StitchColors.onSurface,
                        letterSpacing: -0.3,
                      ),
                    ),
                    if ((user?.email ?? '').isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(
                        user!.email,
                        textAlign: TextAlign.center,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: StitchColors.onSurfaceVariant,
                          fontSize: 13,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ],
                    if (user?.phone != null && user!.phone!.isNotEmpty) ...[
                      const SizedBox(height: 3),
                      Text(
                        user.phone!,
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          color: StitchColors.onSurfaceVariant,
                          fontSize: 13,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ],
                    const SizedBox(height: 8),
                    Builder(
                      builder: (context) {
                        final userRating = user?.rating;
                        final rating = (userRating != null && userRating > 0)
                            ? userRating
                            : 5.0;
                        return Row(
                          mainAxisSize: MainAxisSize.min,
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            ...List.generate(5, (i) {
                              final filled = i < rating.floor();
                              if (filled) {
                                return const Padding(
                                  padding: EdgeInsets.only(right: 2),
                                  child: StitchStarIcon(size: 16),
                                );
                              }
                              final half = i < rating;
                              return Icon(
                                half
                                    ? Icons.star_half_rounded
                                    : Icons.star_outline_rounded,
                                color: const Color(0xFFF59E0B),
                                size: 17,
                              );
                            }),
                            const SizedBox(width: 5),
                            Text(
                              rating.toStringAsFixed(1),
                              style: const TextStyle(
                                color: StitchColors.onSurface,
                                fontWeight: FontWeight.w700,
                                fontSize: 13.5,
                              ),
                            ),
                          ],
                        );
                      },
                    ),
                    const SizedBox(height: 10),
                    _ProfileVerifiedLabelBadge(
                      user: user,
                      onTap: () => context.push('/kyc'),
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

            const SizedBox(height: 18),

            // ── Partner Account & Verification Hub (Single entry, category-locked) ──
            if (AppConfig.isPartnerApp) ...[
              Builder(builder: (_) {
                final cat = (user?.partnerCategory ?? '').toLowerCase();
                final sub = (user?.partnerSubcategory ?? '').replaceAll('_', ' ');
                final status = (user?.partnerOnboardingStatus ?? 'none').toUpperCase();
                String subtitle = 'Manage verification & info • Status: $status';
                if (cat == 'delivery') {
                  subtitle = 'Vehicle (${sub.isNotEmpty ? sub : "Delivery"}) • Update vehicle or view status';
                } else if (cat == 'home') {
                  subtitle = 'Home Service (${sub.isNotEmpty ? sub : "Skills"}) • Add Home skill or update info';
                } else if (cat == 'store') {
                  subtitle = 'Store (${sub.isNotEmpty ? sub : "Merchant"}) • Store info, catalog & KYC';
                } else if (cat == 'repair') {
                  subtitle = 'Repair (${sub.isNotEmpty ? sub : "Trade"}) • Verification & trade details';
                }
                return Card(
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: ListTile(
                    leading: const Icon(
                      Icons.verified_user_outlined,
                      color: Color(0xFF6395EE),
                    ),
                    title: const Text(
                      'Partner Verification & Skills',
                      style: TextStyle(fontWeight: FontWeight.w800),
                    ),
                    subtitle: Text(
                      subtitle,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => context.push('/partner-verifications'),
                  ),
                );
              }),
              const SizedBox(height: 16),
            ],

            // ── Stats card (Tasks Completed | Tasks Posted) ──────────────────
            Container(
              width: double.infinity,
              decoration: BoxDecoration(
                color: StitchColors.surfaceLowest,
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: StitchColors.outlineVariant),
                boxShadow: StitchColors.softCardShadow,
              ),
              padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 10),
              child: IntrinsicHeight(
                child: Row(
                  children: [
                    _StatCell(
                      icon: Icons.task_alt_rounded,
                      label: 'Tasks Completed',
                      value: '${user?.tasksCompleted ?? 0}',
                    ),
                    const VerticalDivider(
                      width: 1,
                      thickness: 1,
                      color: StitchColors.outlineVariant,
                    ),
                    _StatCell(
                      icon: Icons.schedule_rounded,
                      label: 'Tasks Posted',
                      value: '${user?.tasksPosted ?? 0}',
                    ),
                  ],
                ),
              ),
            ),

            const SizedBox(height: 16),

            // â”€â”€ Bio section â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€
            if (user?.bio != null && user!.bio!.isNotEmpty) ...[
              Container(
                width: double.infinity,
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: const Color(0xFFE2E8F0)),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.03),
                      blurRadius: 10,
                      offset: const Offset(0, 2),
                    ),
                  ],
                ),
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const _SectionHeader('About Me'),
                    const SizedBox(height: 8),
                    Text(
                      user.bio!,
                      style: const TextStyle(
                        color: Color(0xFF475569),
                        fontSize: 13.5,
                        height: 1.5,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
            ],

            if (AppConfig.isPartnerApp &&
                (user?.isStorePartner == true || _storeProfile != null)) ...[
              if (_storeProfile != null) ...[
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: const Color(0xFFE2E8F0)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          const Icon(Icons.storefront_rounded,
                              color: Color(0xFF6395EE), size: 22),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              _storeProfile!['store_name']?.toString() ?? 'My Store',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w800,
                                color: Color(0xFF0F172A),
                              ),
                            ),
                          ),
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 8, vertical: 3),
                            decoration: BoxDecoration(
                              color: _storeProfile!['is_open'] == true
                                  ? const Color(0xFFDCFCE7)
                                  : const Color(0xFFFEE2E2),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Text(
                              _storeProfile!['is_open'] == true ? 'OPEN' : 'CLOSED',
                              style: TextStyle(
                                fontSize: 10.5,
                                fontWeight: FontWeight.w800,
                                color: _storeProfile!['is_open'] == true
                                    ? const Color(0xFF166534)
                                    : const Color(0xFF991B1B),
                              ),
                            ),
                          ),
                        ],
                      ),
                      const Divider(height: 18),
                      if ((_storeProfile!['owner_name'] ?? '').toString().isNotEmpty)
                        _StoreProfileRow(
                          label: 'Business Owner',
                          value: _storeProfile!['owner_name'].toString(),
                        ),
                      _StoreProfileRow(
                        label: 'Category',
                        value: (_storeProfile!['category'] ?? '')
                            .toString()
                            .replaceAll('_', ' ')
                            .toUpperCase(),
                      ),
                      _StoreProfileRow(
                        label: 'Address',
                        value: (_storeProfile!['address'] ?? '').toString(),
                      ),
                      _StoreProfileRow(
                        label: 'Store Hours',
                        value:
                            '${_storeProfile!['open_time'] ?? '08:00'} - ${_storeProfile!['close_time'] ?? '22:00'}',
                      ),
                      _StoreProfileRow(
                        label: 'GST Status',
                        value: _storeProfile!['gst_enabled'] == true
                            ? 'Enabled • ${_storeProfile!['gst_number'] ?? ''} (${_storeProfile!['gst_rate'] ?? 5}%)'
                            : 'Not Registered',
                      ),
                      _StoreProfileRow(
                        label: 'Order Performance',
                        value:
                            'Accepted: ${_storeProfile!['accepted_count'] ?? 0} • Rejected: ${_storeProfile!['rejected_count'] ?? 0} • Timed Out: ${_storeProfile!['timeout_count'] ?? 0}',
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
              ],

              // ── Store Partner Active Plan / Garage Vehicle Types Card ──────────
              Builder(builder: (_) {
                final storeMap = _storeProfile ?? const <String, dynamic>{};
                final storeCat =
                    (storeMap['category'] ?? user?.partnerSubcategory ?? '')
                        .toString()
                        .toLowerCase();
                if (storeCat == 'garage') {
                  final rawTypes = storeMap['garageVehicleTypes'] ??
                      storeMap['garage_vehicle_types'];
                  final typesList = rawTypes is List && rawTypes.isNotEmpty
                      ? rawTypes.map((e) {
                          final s = e.toString().trim();
                          return s.isEmpty
                              ? ''
                              : '${s[0].toUpperCase()}${s.substring(1)}';
                        }).where((s) => s.isNotEmpty).toList()
                      : <String>['Bike', 'Scooty', 'Car'];
                  return Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: const Color(0xFFE2E8F0)),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            const Icon(Icons.car_repair_rounded,
                                color: Color(0xFF2563EB), size: 21),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                (storeMap['store_name'] ?? 'Garage & Vehicle Services')
                                    .toString(),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 15.5,
                                  fontWeight: FontWeight.w800,
                                  color: Color(0xFF0F172A),
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        const Text(
                          'Selected Vehicle Services',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: Color(0xFF64748B),
                          ),
                        ),
                        const SizedBox(height: 6),
                        Wrap(
                          spacing: 8,
                          runSpacing: 6,
                          children: typesList
                              .map((vt) => Container(
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 10, vertical: 5),
                                    decoration: BoxDecoration(
                                      color: const Color(0xFFEFF6FF),
                                      borderRadius: BorderRadius.circular(10),
                                      border: Border.all(
                                          color: const Color(0xFFBFDBFE)),
                                    ),
                                    child: Text(
                                      vt,
                                      style: const TextStyle(
                                        fontSize: 12.5,
                                        fontWeight: FontWeight.w700,
                                        color: Color(0xFF1D4ED8),
                                      ),
                                    ),
                                  ))
                              .toList(),
                        ),
                      ],
                    ),
                  );
                }
                final sub = storeMap['subscription'] is Map
                    ? Map<String, dynamic>.from(storeMap['subscription'] as Map)
                    : <String, dynamic>{
                        'status': (storeMap['subscription_status'] ?? 'trial').toString(),
                        'plan': (storeMap['subscription_plan'] ?? 'trial').toString(),
                        'daysLeftInTrial': 90,
                        'daysLeftInGrace': 0,
                        'daysLeftInPlan': 0,
                      };
                final status = (sub['status'] ?? 'trial').toString().toLowerCase();
                final plan = (sub['plan'] ?? 'trial').toString().toLowerCase();
                final isLocked = sub['isLocked'] == true || status == 'locked';
                final isGrace = status == 'grace_period';
                final isActive = status == 'active';

                final String planTitle = isLocked
                    ? 'Plan Expired (Locked)'
                    : isGrace
                        ? '7-Day Grace Period'
                        : isActive
                            ? (plan == 'yearly'
                                ? 'Yearly Plan (₹49/mo + GST)'
                                : 'Monthly Plan (₹99 + GST)')
                            : '90-Day Free Trial';

                final int remainingDays = isLocked
                    ? 0
                    : isGrace
                        ? (int.tryParse('${sub['daysLeftInGrace'] ?? 0}') ?? 0)
                        : isActive
                            ? (int.tryParse('${sub['daysLeftInPlan'] ?? 0}') ?? 0)
                            : (int.tryParse('${sub['daysLeftInTrial'] ?? 0}') ?? 0);

                final String remainingText = isLocked
                    ? '0 days left • Subscribe to unlock store'
                    : '$remainingDays ${remainingDays == 1 ? 'day' : 'days'} remaining';

                final Color badgeBg = isLocked
                    ? const Color(0xFFFEE2E2)
                    : isGrace
                        ? const Color(0xFFFEF3C7)
                        : isActive
                            ? const Color(0xFFDCFCE7)
                            : const Color(0xFFDBEAFE);
                final Color badgeFg = isLocked
                    ? const Color(0xFFDC2626)
                    : isGrace
                        ? const Color(0xFFB45309)
                        : isActive
                            ? const Color(0xFF15803D)
                            : const Color(0xFF1D4ED8);
                final String badgeLabel = isLocked
                    ? 'LOCKED'
                    : isGrace
                        ? 'GRACE'
                        : isActive
                            ? 'ACTIVE'
                            : 'FREE TRIAL';

                return Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(
                      color: isLocked
                          ? const Color(0xFFFCA5A5)
                          : const Color(0xFFE2E8F0),
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Icon(
                            isLocked
                                ? Icons.lock_rounded
                                : Icons.workspace_premium_rounded,
                            color: badgeFg,
                            size: 22,
                          ),
                          const SizedBox(width: 8),
                          const Expanded(
                            child: Text(
                              'Active Plan',
                              style: TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w800,
                                color: Color(0xFF0F172A),
                              ),
                            ),
                          ),
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 9, vertical: 3),
                            decoration: BoxDecoration(
                              color: badgeBg,
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Text(
                              badgeLabel,
                              style: TextStyle(
                                fontSize: 10.5,
                                fontWeight: FontWeight.w800,
                                color: badgeFg,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      _StoreProfileRow(label: 'Current Plan', value: planTitle),
                      _StoreProfileRow(label: 'Remaining Days', value: remainingText),
                      const SizedBox(height: 10),
                      SizedBox(
                        width: double.infinity,
                        height: 46,
                        child: ElevatedButton.icon(
                          icon: const Icon(Icons.upgrade_rounded, size: 19),
                          label: Text(
                            isActive ? 'Upgrade / Renew Plan' : 'Upgrade Plan',
                            style: const TextStyle(fontWeight: FontWeight.w800),
                          ),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: const Color(0xFF0F172A),
                            foregroundColor: Colors.white,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                          ),
                          onPressed: () async {
                            if (_storeProfile == null) {
                              await _loadStoreProfile();
                            }
                            if (!context.mounted) return;
                            final curStore = _storeProfile;
                            final storeId =
                                int.tryParse('${curStore?['id'] ?? 0}') ?? 0;
                            if (storeId <= 0) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(
                                  content: Text('Store profile is still loading or not found.'),
                                ),
                              );
                              return;
                            }
                            final storeName =
                                (curStore?['store_name'] ?? 'Your Store')
                                    .toString();
                            final paid = await StoreSubscriptionDialog.show(
                              context,
                              storeId: storeId,
                              storeName: storeName,
                              subscription: sub,
                            );
                            if (paid == true && mounted) {
                              await _loadStoreProfile();
                            }
                          },
                        ),
                      ),
                    ],
                  ),
                );
              }),
              const SizedBox(height: 16),
            ],

            // ── Skills section (Home / Repair in Partner app; Helper mode in Poster app) ──
            if ((!AppConfig.isPartnerApp && auth.isHelperMode) ||
                (AppConfig.isPartnerApp &&
                    (user?.isHomePartner == true ||
                        user?.isRepairPartner == true ||
                        user?.isFreelancerPartner == true))) ...[
              Row(
                children: [
                  Expanded(
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () => setState(() => _showSkills = !_showSkills),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        child: Row(
                          children: [
                            const Text('My Skills',
                                style: TextStyle(
                                    fontSize: 16,
                                    fontWeight: FontWeight.w600)),
                            if (userSkills.isNotEmpty)
                              Padding(
                                padding: const EdgeInsets.only(left: 6),
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 7, vertical: 2),
                                  decoration: BoxDecoration(
                                    color: AppColors.primary,
                                    borderRadius:
                                        BorderRadius.circular(10),
                                  ),
                                  child: Text(
                                    '${userSkills.length}',
                                    style: const TextStyle(
                                        color: Colors.white,
                                        fontSize: 12,
                                        fontWeight: FontWeight.bold),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  if (userSkills.isNotEmpty &&
                      (!AppConfig.isPartnerApp || user?.isHomePartner == true))
                    GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () => AppConfig.isPartnerApp
                          ? context.push('/partner-verifications')
                          : _showSkillsDialog(context, auth),
                      child: const Padding(
                        padding: EdgeInsets.symmetric(
                            horizontal: 8, vertical: 8),
                        child: Icon(Icons.edit_outlined,
                            size: 20, color: AppColors.gray),
                      ),
                    ),
                  GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () =>
                        setState(() => _showSkills = !_showSkills),
                    child: Padding(
                      padding: const EdgeInsets.only(
                          left: 4, top: 8, bottom: 8),
                      child: Icon(
                        _showSkills
                            ? Icons.keyboard_arrow_up
                            : Icons.keyboard_arrow_down,
                        color: AppColors.gray,
                      ),
                    ),
                  ),
                ],
              ),
              if (_showSkills) ...[
                const SizedBox(height: 8),
                if (userSkills.isEmpty)
                  _EmptySkillsHint(
                      onAdd: () => AppConfig.isPartnerApp
                          ? context.push('/partner-verifications')
                          : _showSkillsDialog(context, auth))
                else
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: AppColors.light,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: AppColors.border),
                    ),
                    child: Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: userSkills
                          .map((s) {
                            final isSensitive = kSensitiveSkills.contains(s);
                            final isVehicle = isVehicleSkill(s);
                            return Chip(
                              label: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(s),
                                  if (isSensitive) ...[
                                    const SizedBox(width: 4),
                                    const Icon(Icons.shield_outlined,
                                        size: 13, color: Color(0xFFD97706)),
                                  ] else if (isVehicle) ...[
                                    const SizedBox(width: 4),
                                    const Icon(Icons.directions_car_outlined,
                                        size: 13, color: Color(0xFF1D4ED8)),
                                  ],
                                ],
                              ),
                              backgroundColor: isSensitive
                                  ? const Color(0xFFFEF3C7)
                                  : isVehicle
                                      ? const Color(0xFFEFF6FF)
                                      : AppColors.primary
                                          .withValues(alpha: 0.1),
                              labelStyle: TextStyle(
                                  color: isSensitive
                                      ? const Color(0xFF92400E)
                                      : isVehicle
                                          ? const Color(0xFF1E40AF)
                                          : AppColors.primary,
                                  fontWeight: FontWeight.w500,
                                  fontFamilyFallback: const ['Roboto', 'Arial', 'sans-serif']),
                              side: BorderSide(
                                  color: isSensitive
                                      ? const Color(0xFFF59E0B)
                                      : isVehicle
                                          ? const Color(0xFF3B82F6)
                                          : AppColors.primary
                                              .withValues(alpha: 0.3)),
                            );
                          })
                          .toList(),
                    ),
                  ),
                if (hasSensitiveSkill(userSkills)) ...[
                  const SizedBox(height: 8),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                    decoration: BoxDecoration(
                      color: phyStatus == 'verified'
                          ? const Color(0xFFD1FAE5)
                          : (phyStatus == 'pending'
                              ? const Color(0xFFFEF3C7)
                              : const Color(0xFFFEE2E2)),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: phyStatus == 'verified'
                            ? const Color(0xFFA7F3D0)
                            : (phyStatus == 'pending'
                                ? const Color(0xFFFDE68A)
                                : const Color(0xFFFECACA)),
                      ),
                    ),
                    child: Row(
                      children: [
                        Icon(
                          phyStatus == 'verified'
                              ? Icons.verified_user_rounded
                              : (phyStatus == 'pending'
                                  ? Icons.hourglass_top_rounded
                                  : Icons.warning_amber_rounded),
                          size: 16,
                          color: phyStatus == 'verified'
                              ? const Color(0xFF059669)
                              : (phyStatus == 'pending'
                                  ? const Color(0xFFD97706)
                                  : const Color(0xFFDC2626)),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            phyStatus == 'verified'
                                ? 'Sensitive skills physically verified'
                                : (phyStatus == 'pending'
                                    ? 'Physical onboarding under review (completes in 24 hrs)'
                                    : (phyStatus == 'rejected'
                                        ? (!(user?.canReapplyPhysicalVerification ?? true)
                                            ? 'Onboarding rejected. Reapply in ${phyRemaining.inHours}h ${phyRemaining.inMinutes % 60}m'
                                            : 'Onboarding rejected. 24h cooldown passed — reapply now')
                                        : 'Sensitive skills require physical verification by Admin')),
                            style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w600,
                              color: phyStatus == 'verified'
                                  ? const Color(0xFF065F46)
                                  : (phyStatus == 'pending'
                                      ? const Color(0xFF92400E)
                                      : const Color(0xFF991B1B)),
                            ),
                          ),
                        ),
                        if (phyStatus != 'verified' && phyStatus != 'pending')
                          GestureDetector(
                            onTap: () => context.push('/physical-onboarding', extra: {'skills': userSkills}),
                            child: Text(
                              phyStatus == 'rejected'
                                  ? (!(user?.canReapplyPhysicalVerification ?? true) ? 'View Status' : 'Reapply')
                                  : 'Verify Now',
                              style: const TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w700,
                                color: Color(0xFFDC2626),
                                decoration: TextDecoration.underline,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
                if (!AppConfig.isPartnerApp && hasVehicleSkill(userSkills)) ...[
                  const SizedBox(height: 8),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                    decoration: BoxDecoration(
                      color: vehStatus == 'verified'
                          ? const Color(0xFFD1FAE5)
                          : (vehStatus == 'pending'
                              ? const Color(0xFFFEF3C7)
                              : const Color(0xFFEFF6FF)),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: vehStatus == 'verified'
                            ? const Color(0xFFA7F3D0)
                            : (vehStatus == 'pending'
                                ? const Color(0xFFFDE68A)
                                : const Color(0xFFBFDBFE)),
                      ),
                    ),
                    child: Row(
                      children: [
                        Icon(
                          vehStatus == 'verified'
                              ? Icons.verified_user_rounded
                              : (vehStatus == 'pending'
                                  ? Icons.hourglass_top_rounded
                                  : Icons.directions_car_rounded),
                          size: 16,
                          color: vehStatus == 'verified'
                              ? const Color(0xFF059669)
                              : (vehStatus == 'pending'
                                  ? const Color(0xFFD97706)
                                  : const Color(0xFF1D4ED8)),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            vehStatus == 'verified'
                                ? 'Vehicle skills verified'
                                : (vehStatus == 'pending'
                                    ? 'Vehical verification under review (completes in 24 hrs)'
                                    : (vehStatus == 'rejected'
                                        ? (!(user?.canReapplyVehicleVerification ?? true)
                                            ? 'Vehical verification rejected. Reapply in ${vehRemaining.inHours}h ${vehRemaining.inMinutes % 60}m'
                                            : 'Vehical verification rejected. 24h cooldown passed — reapply now')
                                        : 'Vehicle skills require Driving License & RC verification')),
                            style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w600,
                              color: vehStatus == 'verified'
                                  ? const Color(0xFF065F46)
                                  : (vehStatus == 'pending'
                                      ? const Color(0xFF92400E)
                                      : const Color(0xFF1E40AF)),
                            ),
                          ),
                        ),
                        if (vehStatus != 'verified' && vehStatus != 'pending')
                          GestureDetector(
                            onTap: () => context.push('/vehicle-verification', extra: {'skills': userSkills}),
                            child: Text(
                              vehStatus == 'rejected'
                                  ? (!(user?.canReapplyVehicleVerification ?? true) ? 'View Status' : 'Reapply')
                                  : 'Verify Now',
                              style: const TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w700,
                                color: Color(0xFF1D4ED8),
                                decoration: TextDecoration.underline,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ],
              const SizedBox(height: 20),
            ],

            // â”€â”€ Menu items â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€
            Container(
              decoration: BoxDecoration(
                color: StitchColors.surfaceLowest,
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: StitchColors.outlineVariant),
                boxShadow: StitchColors.softCardShadow,
              ),
              clipBehavior: Clip.antiAlias,
              child: Column(
                children: [
                  _MenuItem(
                    icon: Icons.account_balance_wallet_outlined,
                    title: AppConfig.isPartnerApp && user?.isStorePartner == true
                        ? 'Store Wallet'
                        : 'My Wallet',
                    subtitle: 'Manage your balance and transactions',
                    onTap: () => context.push(
                      AppConfig.isPartnerApp
                          ? '/wallet?role=${user?.isStorePartner == true ? "store" : "partner"}'
                          : '/wallet',
                    ),
                  ),
                  const Divider(height: 1, thickness: 1, color: StitchColors.outlineVariant),
                  _MenuItem(
                    icon: Icons.card_giftcard_outlined,
                    title: 'Referral & Rewards',
                    subtitle: 'Refer friends and earn rewards',
                    badge: 'Coming Soon',
                    onTap: () => context.push('/referral'),
                  ),
                  const Divider(height: 1, thickness: 1, color: StitchColors.outlineVariant),
                  _MenuItem(
                    icon: Icons.notifications_none_rounded,
                    title: 'Notifications',
                    subtitle: 'Task updates, offers and alerts',
                    onTap: () => context.push('/notifications'),
                  ),
                  const Divider(height: 1, thickness: 1, color: StitchColors.outlineVariant),
                  if ((!AppConfig.isPartnerApp && auth.isHelperMode) ||
                      (AppConfig.isPartnerApp && user?.isHomePartner == true)) ...[
                    _MenuItem(
                      icon: Icons.shield_outlined,
                      title: AppConfig.isPartnerApp
                          ? 'Add Home Service Skill'
                          : 'Physical Onboarding Request',
                      badge: phyStatus == 'verified'
                          ? 'Verified'
                          : (phyStatus == 'pending'
                              ? 'In 24h Review'
                              : (phyStatus == 'rejected'
                                  ? (!(user?.canReapplyPhysicalVerification ?? true)
                                      ? '24h Cooldown'
                                      : 'Reapply Ready')
                                  : (hasSensitiveSkill(userSkills) ? 'Action Required' : null))),
                      badgeColor: phyStatus == 'verified'
                          ? AppColors.success
                          : (phyStatus == 'pending'
                              ? AppColors.warning
                              : AppColors.danger),
                      onTap: () {
                        if (AppConfig.isPartnerApp) {
                          context.push('/partner-verifications');
                        } else {
                          context.push('/physical-onboarding');
                        }
                      },
                    ),
                    const Divider(height: 1, thickness: 1, color: StitchColors.outlineVariant),
                  ],
                  if ((!AppConfig.isPartnerApp && auth.isHelperMode) ||
                      (AppConfig.isPartnerApp && user?.isDeliveryPartner == true)) ...[
                    _MenuItem(
                      icon: Icons.directions_car_outlined,
                      title: AppConfig.isPartnerApp && vehStatus == 'verified'
                          ? 'Vehicle Verified / Change Vehicle'
                          : 'Vehicle Verification',
                      badge: vehStatus == 'verified'
                          ? 'Verified'
                          : (vehStatus == 'pending'
                              ? 'In 24h Review'
                              : (vehStatus == 'rejected'
                                  ? (!(user?.canReapplyVehicleVerification ?? true)
                                      ? '24h Cooldown'
                                      : 'Reapply Ready')
                                  : (hasVehicleSkill(userSkills) ? 'Action Required' : null))),
                      badgeColor: vehStatus == 'verified'
                          ? AppColors.success
                          : (vehStatus == 'pending'
                              ? AppColors.warning
                              : AppColors.danger),
                      onTap: () {
                        if (AppConfig.isPartnerApp &&
                            (vehStatus == 'pending' ||
                                (user?.isPartnerOnboardingPending == true))) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              content: Text(
                                  'A verification request is currently under review. Please wait for completion.'),
                            ),
                          );
                          return;
                        }
                        context.push('/vehicle-verification');
                      },
                    ),
                    const Divider(height: 1, thickness: 1, color: StitchColors.outlineVariant),
                  ],
                  _MenuItem(
                    icon: Icons.shield_outlined,
                    title: 'Security',
                    subtitle: 'Manage password and login security',
                    onTap: () => _launch('https://workmate4u.com/safety'),
                  ),
                  if (auth.user?.isGoogleUser != true) ...[
                    const Divider(height: 1, thickness: 1, color: StitchColors.outlineVariant),
                    _MenuItem(
                      icon: Icons.sync_lock_rounded,
                      title: 'Change Password',
                      subtitle: 'Update your account password',
                      onTap: () => _showChangePasswordDialog(context, auth),
                    ),
                  ],
                  const Divider(height: 1, thickness: 1, color: StitchColors.outlineVariant),
                  _MenuItem(
                    icon: Icons.help_outline_rounded,
                    title: 'Help & Support',
                    subtitle: 'Get assistance and raise a request',
                    onTap: () => context.push('/help-support'),
                  ),
                  const Divider(height: 1, thickness: 1, color: StitchColors.outlineVariant),
                  _MenuItem(
                    icon: Icons.play_circle_outline_rounded,
                    title: 'How to Use (Tutorials)',
                    subtitle: 'Learn how to use Workmate4U',
                    onTap: () => context.push('/tutorial'),
                  ),
                  const Divider(height: 1, thickness: 1, color: StitchColors.outlineVariant),
                  _MenuItem(
                    icon: Icons.policy_outlined,
                    title: 'Privacy Policy',
                    subtitle: 'Read our privacy policy',
                    onTap: () => context.push('/privacy'),
                  ),
                  const Divider(height: 1, thickness: 1, color: StitchColors.outlineVariant),
                  _MenuItem(
                    icon: Icons.description_outlined,
                    title: 'Terms of Service',
                    subtitle: 'Read our terms and conditions',
                    onTap: () => context.push('/terms'),
                  ),
                ],
              ),
            ),

            const SizedBox(height: 16),

            // ── Sign out ─────────────────────────────────────────────────────
            Container(
              decoration: BoxDecoration(
                color: StitchColors.surfaceLowest,
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: StitchColors.outlineVariant),
                boxShadow: StitchColors.softCardShadow,
              ),
              child: Material(
                color: Colors.transparent,
                child: InkWell(
                  borderRadius: BorderRadius.circular(20),
                  onTap: () async {
                    final confirm = await showDialog<bool>(
                      context: context,
                      barrierColor: Colors.black.withValues(alpha: 0.55),
                      builder: (dialogContext) => Dialog(
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(24)),
                        insetPadding: const EdgeInsets.symmetric(
                            horizontal: 24, vertical: 40),
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(24, 28, 24, 24),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              // Icon + title
                              Row(
                                children: [
                                  Container(
                                    width: 44, height: 44,
                                    decoration: BoxDecoration(
                                      color: const Color(0xFFFEE2E2),
                                      borderRadius: BorderRadius.circular(12),
                                    ),
                                    child: const Icon(Icons.logout_rounded,
                                        color: Color(0xFFEF4444), size: 22),
                                  ),
                                  const SizedBox(width: 14),
                                  const Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text('Sign Out',
                                          style: TextStyle(
                                              fontSize: 18,
                                              fontWeight: FontWeight.w800,
                                              color: Color(0xFF1E293B),
                                              letterSpacing: -0.4)),
                                      Text('You can sign back in anytime',
                                          style: TextStyle(
                                              fontSize: 12,
                                              color: Color(0xFF94A3B8))),
                                    ],
                                  ),
                                ],
                              ),
                              const SizedBox(height: 20),
                              // Info banner
                              Container(
                                width: double.infinity,
                                padding: const EdgeInsets.all(14),
                                decoration: BoxDecoration(
                                  color: const Color(0xFFF8FAFC),
                                  borderRadius: BorderRadius.circular(12),
                                  border: Border.all(
                                      color: const Color(0xFFE2E8F0)),
                                ),
                                child: Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    const Icon(Icons.info_outline_rounded,
                                        size: 16, color: Color(0xFF64748B)),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: Text(
                                        'Your data and tasks will remain safe. Notifications will be disabled until you sign back in.',
                                        style: TextStyle(
                                            fontSize: 12.5,
                                            color: const Color(0xFF64748B)
                                                .withValues(alpha: 0.9),
                                            height: 1.45),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(height: 24),
                              // Buttons
                              Row(
                                children: [
                                  Expanded(
                                    child: TextButton(
                                      onPressed: () =>
                                          Navigator.of(dialogContext).pop(false),
                                      style: TextButton.styleFrom(
                                        foregroundColor:
                                            const Color(0xFF64748B),
                                        padding: const EdgeInsets.symmetric(
                                            vertical: 14),
                                        shape: RoundedRectangleBorder(
                                          borderRadius:
                                              BorderRadius.circular(14),
                                          side: const BorderSide(
                                              color: Color(0xFFE2E8F0)),
                                        ),
                                      ),
                                      child: const Text('Stay',
                                          style: TextStyle(
                                              fontWeight: FontWeight.w600,
                                              fontSize: 14)),
                                    ),
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: ElevatedButton.icon(
                                      onPressed: () =>
                                          Navigator.of(dialogContext).pop(true),
                                      icon: const Icon(Icons.logout_rounded,
                                          size: 16),
                                      label: const Text('Sign Out',
                                          style: TextStyle(
                                              fontWeight: FontWeight.w700,
                                              fontSize: 14)),
                                      style: ElevatedButton.styleFrom(
                                        backgroundColor: const Color(0xFFEF4444),
                                        foregroundColor: Colors.white,
                                        padding: const EdgeInsets.symmetric(
                                            vertical: 14),
                                        elevation: 0,
                                        shape: RoundedRectangleBorder(
                                            borderRadius:
                                                BorderRadius.circular(14)),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ),
                    );
                    if (confirm == true && context.mounted) {
                      await auth.logout();
                    }
                  },
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                    child: Row(
                      children: [
                        Container(
                          width: 38,
                          height: 38,
                          decoration: BoxDecoration(
                            color: StitchColors.errorContainer,
                            borderRadius: BorderRadius.circular(12),
                          ),
                          alignment: Alignment.center,
                          child: const Icon(
                            Icons.logout_rounded,
                            color: StitchColors.onErrorContainer,
                            size: 20,
                          ),
                        ),
                        const SizedBox(width: 14),
                        const Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Sign Out',
                                style: TextStyle(
                                  fontSize: 14.5,
                                  fontWeight: FontWeight.w700,
                                  color: StitchColors.onErrorContainer,
                                ),
                              ),
                              SizedBox(height: 1),
                              Text(
                                'Log out from your account',
                                style: TextStyle(
                                  fontSize: 12.5,
                                  color: StitchColors.onSurfaceVariant,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const Icon(
                          Icons.chevron_right_rounded,
                          color: StitchColors.onSurfaceMuted,
                          size: 20,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),

            const SizedBox(height: 12),

            // ── Delete account ───────────────────────────────────────────────
            Container(
              decoration: BoxDecoration(
                color: StitchColors.surfaceLowest,
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: StitchColors.outlineVariant),
                boxShadow: StitchColors.softCardShadow,
              ),
              child: Material(
                color: Colors.transparent,
                child: InkWell(
                  borderRadius: BorderRadius.circular(20),
                  onTap: () => _showDeleteAccountDialog(context, auth),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                    child: Row(
                      children: [
                        Container(
                          width: 38,
                          height: 38,
                          decoration: BoxDecoration(
                            color: StitchColors.errorContainer,
                            borderRadius: BorderRadius.circular(12),
                          ),
                          alignment: Alignment.center,
                          child: const Icon(
                            Icons.delete_outline_rounded,
                            color: StitchColors.onErrorContainer,
                            size: 20,
                          ),
                        ),
                        const SizedBox(width: 14),
                        const Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Delete My Account',
                                style: TextStyle(
                                  fontSize: 14.5,
                                  fontWeight: FontWeight.w700,
                                  color: StitchColors.onErrorContainer,
                                ),
                              ),
                              SizedBox(height: 1),
                              Text(
                                'Permanently remove your account and data',
                                style: TextStyle(
                                  fontSize: 12.5,
                                  color: StitchColors.onSurfaceVariant,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const Icon(
                          Icons.chevron_right_rounded,
                          color: StitchColors.onSurfaceMuted,
                          size: 20,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),

            SizedBox(height: MediaQuery.of(context).viewPadding.bottom + 95),
          ],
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
    );
  }

  Widget _buildGarageCobaltProfile(
    BuildContext context,
    AuthProvider auth,
    User user,
  ) {
    final storeMap = _storeProfile ?? const <String, dynamic>{};
    final garageName = (storeMap['store_name'] ??
            (user.name.isNotEmpty ? user.name : 'Garage Partner'))
        .toString()
        .trim();
    final ownerName = user.name.isNotEmpty ? user.name : 'Partner';
    final email = user.email.isNotEmpty ? user.email : '—';
    final rawTypes =
        storeMap['garageVehicleTypes'] ?? storeMap['garage_vehicle_types'];
    final typesList = rawTypes is List && rawTypes.isNotEmpty
        ? rawTypes
            .map((e) {
              final s = e.toString().trim();
              return s.isEmpty
                  ? ''
                  : '${s[0].toUpperCase()}${s.substring(1)}';
            })
            .where((s) => s.isNotEmpty)
            .toList()
        : <String>['Bike', 'Scooty', 'Car'];

    final wb = context.watch<WalletProvider>().balance;
    final completedNet = context
        .watch<TaskProvider>()
        .myCompletedTasks
        .where((t) => t.posterId != user.id)
        .fold<double>(0, (sum, t) => sum + t.netEarning);
    final walletNet =
        wb.totalEarned * (1 - Task.commissionRateForCategory('vehicle'));
    final netEarnings = completedNet > 0 ? completedNet : walletNet;

    final isVerified = user.physicalVerificationStatus == 'verified' ||
        user.kycStatus == 'verified';
    final isPending = user.isPartnerOnboardingPending ||
        user.physicalVerificationStatus == 'pending' ||
        user.kycStatus == 'pending';

    final initials = garageName
        .split(RegExp(r'\s+'))
        .where((w) => w.isNotEmpty)
        .take(2)
        .map((w) => w[0].toUpperCase())
        .join();

    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      body: RefreshIndicator(
        onRefresh: () async {
          final walletProvider = context.read<WalletProvider>();
          final taskProvider = context.read<TaskProvider>();
          await auth.refreshUser();
          await Future.wait([
            _loadStoreProfile(),
            walletProvider.fetchWallet(role: 'partner'),
            taskProvider.fetchMyTasks(),
          ]);
        },
        child: SingleChildScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          child: Column(
            children: [
              // ── Curved Cobalt Header ──────────────────────────────────
              Container(
                width: double.infinity,
                padding: EdgeInsets.fromLTRB(
                  18,
                  MediaQuery.of(context).padding.top + 12,
                  18,
                  58,
                ),
                decoration: const BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [Color(0xFF2563EB), Color(0xFF1D4ED8)],
                  ),
                  borderRadius:
                      BorderRadius.vertical(bottom: Radius.circular(28)),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Garage & Vehicle Services',
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                            color: Color(0xFFDBEAFE),
                          ),
                        ),
                        SizedBox(height: 2),
                        Text(
                          'Partner Profile',
                          style: TextStyle(
                            fontSize: 21,
                            fontWeight: FontWeight.w800,
                            color: Colors.white,
                            letterSpacing: -0.3,
                          ),
                        ),
                      ],
                    ),
                    InkWell(
                      onTap: () => context.push('/partner-verifications'),
                      borderRadius: BorderRadius.circular(20),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 12, vertical: 6),
                        decoration: BoxDecoration(
                          color: isVerified
                              ? const Color(0xFF10B981)
                              : (isPending
                                  ? const Color(0xFFF59E0B)
                                  : Colors.white.withValues(alpha: 0.2)),
                          borderRadius: BorderRadius.circular(20),
                          border: Border.all(
                            color: Colors.white.withValues(alpha: 0.55),
                            width: 1.2,
                          ),
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black.withValues(alpha: 0.14),
                              blurRadius: 8,
                              offset: const Offset(0, 2),
                            ),
                          ],
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              isVerified
                                  ? Icons.verified_rounded
                                  : (isPending
                                      ? Icons.hourglass_top_rounded
                                      : Icons.verified_user_outlined),
                              color: Colors.white,
                              size: 14,
                            ),
                            const SizedBox(width: 5),
                            Text(
                              isVerified
                                  ? 'KYC Verified'
                                  : (isPending ? 'KYC Pending' : 'Verify KYC'),
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 11.5,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),

              // ── Overlapping Body ──────────────────────────────────────
              Transform.translate(
                offset: const Offset(0, -40),
                child: Padding(
                  padding: EdgeInsets.fromLTRB(
                      16, 0, 16, MediaQuery.of(context).viewPadding.bottom + 80),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // ── Identity Card ─────────────────────────────────
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(22),
                          border: Border.all(
                              color: const Color(0xFFBFDBFE), width: 1.5),
                          boxShadow: [
                            BoxShadow(
                              color: const Color(0xFF0F172A)
                                  .withValues(alpha: 0.07),
                              blurRadius: 22,
                              offset: const Offset(0, 8),
                            ),
                          ],
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                GestureDetector(
                                  onTap: () => _showEditDialog(context, auth),
                                  child: Builder(builder: (_) {
                                    final imgProvider =
                                        avatarImage(user.avatar);
                                    return Container(
                                      width: 56,
                                      height: 56,
                                      decoration: BoxDecoration(
                                        color: const Color(0xFF0F172A),
                                        borderRadius: BorderRadius.circular(18),
                                        image: imgProvider != null
                                            ? DecorationImage(
                                                image: imgProvider,
                                                fit: BoxFit.cover,
                                              )
                                            : null,
                                      ),
                                      alignment: Alignment.center,
                                      child: imgProvider == null
                                          ? Text(
                                              initials.isEmpty
                                                  ? 'BK'
                                                  : initials,
                                              style: const TextStyle(
                                                color: Colors.white,
                                                fontSize: 20,
                                                fontWeight: FontWeight.w800,
                                              ),
                                            )
                                          : null,
                                    );
                                  }),
                                ),
                                const SizedBox(width: 14),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        garageName,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          fontSize: 17.5,
                                          fontWeight: FontWeight.w800,
                                          color: Color(0xFF0F172A),
                                          letterSpacing: -0.2,
                                        ),
                                      ),
                                      const SizedBox(height: 2),
                                      Text(
                                        '$ownerName • ${user.rating.toStringAsFixed(1)} ★',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          fontSize: 13,
                                          fontWeight: FontWeight.w600,
                                          color: Color(0xFF475569),
                                        ),
                                      ),
                                      const SizedBox(height: 2),
                                      Text(
                                        email,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          fontSize: 12,
                                          color: Color(0xFF64748B),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 12),
                            const Divider(height: 1, color: Color(0xFFF1F5F9)),
                            const SizedBox(height: 10),
                            Wrap(
                              spacing: 6,
                              runSpacing: 6,
                              children: typesList
                                  .map((vt) => Container(
                                        padding: const EdgeInsets.symmetric(
                                            horizontal: 10, vertical: 5),
                                        decoration: BoxDecoration(
                                          color: const Color(0xFFEFF6FF),
                                          borderRadius:
                                              BorderRadius.circular(20),
                                          border: Border.all(
                                              color: const Color(0xFFDBEAFE)),
                                        ),
                                        child: Text(
                                          vt,
                                          style: const TextStyle(
                                            fontSize: 11.5,
                                            fontWeight: FontWeight.w700,
                                            color: Color(0xFF1D4ED8),
                                          ),
                                        ),
                                      ))
                                  .toList(),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 12),

                      // ── 2-Column Bento (Net Payouts & My Jobs) ────────
                      Row(
                        children: [
                          Expanded(
                            child: _GarageBentoCard(
                              icon: Icons.account_balance_wallet_outlined,
                              value: '₹${netEarnings.toStringAsFixed(0)}',
                              label: 'Net Payouts & Wallet',
                              onTap: () => context.push('/wallet?role=partner'),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: _GarageBentoCard(
                              icon: Icons.work_history_outlined,
                              value: 'My Jobs',
                              label: 'Active & Completed',
                              onTap: () => context.go('/my-tasks'),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 14),

                      // ── Parent Card 1: Garage & Account ───────────────
                      const Padding(
                        padding: EdgeInsets.only(left: 4, bottom: 6),
                        child: Text(
                          'GARAGE & ACCOUNT',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 0.6,
                            color: Color(0xFF64748B),
                          ),
                        ),
                      ),
                      _GarageMenuGroup(
                        items: [
                          _MenuItem(
                            icon: Icons.tune_rounded,
                            title: 'Garage & Account Settings',
                            onTap: () => Navigator.of(context).push(
                              MaterialPageRoute(
                                builder: (_) =>
                                    const PartnerAccountSettingsScreen(),
                              ),
                            ),
                          ),
                          _MenuItem(
                            icon: Icons.notifications_none_rounded,
                            title: 'Notifications',
                            onTap: () => context.push('/notifications'),
                          ),
                          _MenuItem(
                            icon: Icons.card_giftcard_outlined,
                            title: 'Referral & Rewards',
                            badge: 'Coming Soon',
                            onTap: () => context.push('/referral'),
                          ),
                        ],
                      ),
                      const SizedBox(height: 14),

                      // ── Parent Card 2: Security, Rules & Support ──────
                      const Padding(
                        padding: EdgeInsets.only(left: 4, bottom: 6),
                        child: Text(
                          'SECURITY, RULES & SUPPORT',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 0.6,
                            color: Color(0xFF64748B),
                          ),
                        ),
                      ),
                      _GarageMenuGroup(
                        items: [
                          if (user.isGoogleUser != true)
                            _MenuItem(
                              icon: Icons.sync_lock_rounded,
                              title: 'Change Password',
                              onTap: () =>
                                  _showChangePasswordDialog(context, auth),
                            ),
                          _MenuItem(
                            icon: Icons.shield_outlined,
                            title: 'Security',
                            onTap: () => _launch('https://workmate4u.com/safety'),
                          ),
                          _MenuItem(
                            icon: Icons.play_circle_outline_rounded,
                            title: 'How to Use (Tutorial)',
                            onTap: () => context.push('/tutorial'),
                          ),
                          _MenuItem(
                            icon: Icons.help_outline_rounded,
                            title: 'Help & Support',
                            onTap: () => context.push('/help-support'),
                          ),
                          _MenuItem(
                            icon: Icons.policy_outlined,
                            title: 'Privacy Policy',
                            onTap: () => context.push('/privacy'),
                          ),
                          _MenuItem(
                            icon: Icons.description_outlined,
                            title: 'Terms of Service',
                            onTap: () => context.push('/terms'),
                          ),
                        ],
                      ),
                      const SizedBox(height: 14),

                      // ── Sign Out & Delete Account ─────────────────────
                      SizedBox(
                        width: double.infinity,
                        height: 48,
                        child: OutlinedButton.icon(
                          onPressed: () => _confirmSignOut(context, auth),
                          icon: const Icon(Icons.logout_rounded, size: 19),
                          label: const Text(
                            'Sign Out',
                            style: TextStyle(
                                fontSize: 14.5, fontWeight: FontWeight.w700),
                          ),
                          style: OutlinedButton.styleFrom(
                            foregroundColor: const Color(0xFFDC2626),
                            backgroundColor: Colors.white,
                            side: const BorderSide(
                                color: Color(0xFFFECACA), width: 1.5),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(16),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 10),
                      Center(
                        child: TextButton.icon(
                          onPressed: () =>
                              _showDeleteAccountDialog(context, auth),
                          icon: const Icon(Icons.delete_outline_rounded,
                              size: 17, color: Color(0xFF94A3B8)),
                          label: const Text(
                            'Delete Account',
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                              color: Color(0xFF64748B),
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

  Widget _buildPartnerProfileContent(
    BuildContext context,
    AuthProvider auth,
    User? user,
  ) {
    final wallet = context.watch<WalletProvider>();
    final isStore = user?.isStorePartner == true;
    final isDelivery = user?.isDeliveryPartner == true;
    final isHomeOrRepair = user?.isHomePartner == true ||
        user?.isRepairPartner == true ||
        user?.isFreelancerPartner == true;
    final earnings = isStore
        ? (wallet.storeBalance.totalEarned > 0
            ? wallet.storeBalance.totalEarned
            : wallet.balance.totalEarned)
        : wallet.balance.totalEarned;
    final rating = (user?.rating != null && user!.rating > 0) ? user.rating : 5.0;
    final verified = user?.isPartnerOnboardingVerified == true ||
        (isDelivery && (user?.vehicleVerificationStatus ?? '') == 'verified') ||
        (isHomeOrRepair && (user?.physicalVerificationStatus ?? '') == 'verified');
    final badgeLabel = verified
        ? (isStore
            ? 'Verified Store Partner'
            : isDelivery
                ? 'Verified Delivery Partner'
                : 'Verified Partner')
        : 'Verification ${(user?.partnerOnboardingStatus ?? 'pending').toUpperCase()}';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // 1. Partner Hero Card (Avatar left + Name, Verified Badge, Phone & Rating right)
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: const Color(0xFFE2E8F0)),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.03),
                blurRadius: 10,
                offset: const Offset(0, 2),
              ),
            ],
          ),
          child: Row(
            children: [
              GestureDetector(
                onTap: () => _showEditDialog(context, auth),
                child: Stack(
                  children: [
                    Selector<AuthProvider, String?>(
                      selector: (_, a) => a.user?.avatar,
                      builder: (_, avatar, __) {
                        final avatarImg = avatarImage(avatar);
                        return Container(
                          width: 76,
                          height: 76,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: const Color(0xFFDBEAFE),
                            border: Border.all(color: const Color(0xFFE2E8F0), width: 2),
                          ),
                          child: ClipOval(
                            child: avatarImg != null
                                ? Image(
                                    image: avatarImg,
                                    fit: BoxFit.cover,
                                    width: 76,
                                    height: 76,
                                  )
                                : Center(
                                    child: Text(
                                      user?.name.isNotEmpty == true
                                          ? user!.name[0].toUpperCase()
                                          : 'P',
                                      style: const TextStyle(
                                        fontSize: 30,
                                        fontWeight: FontWeight.w800,
                                        color: Color(0xFF2563EB),
                                      ),
                                    ),
                                  ),
                          ),
                        );
                      },
                    ),
                    Positioned(
                      bottom: 0,
                      right: 0,
                      child: Container(
                        width: 24,
                        height: 24,
                        decoration: BoxDecoration(
                          color: const Color(0xFF2563EB),
                          shape: BoxShape.circle,
                          border: Border.all(color: Colors.white, width: 2),
                        ),
                        child: const Icon(
                          Icons.camera_alt_rounded,
                          color: Colors.white,
                          size: 12,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      user?.name ?? 'Partner',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 18.5,
                        fontWeight: FontWeight.w800,
                        color: Color(0xFF0F172A),
                      ),
                    ),
                    const SizedBox(height: 5),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                      decoration: BoxDecoration(
                        color: verified
                            ? const Color(0xFFDCFCE7)
                            : const Color(0xFFFEF3C7),
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            verified ? Icons.verified_rounded : Icons.schedule_rounded,
                            size: 14,
                            color: verified
                                ? const Color(0xFF15803D)
                                : const Color(0xFFB45309),
                          ),
                          const SizedBox(width: 5),
                          Flexible(
                            child: Text(
                              badgeLabel,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w700,
                                color: verified
                                    ? const Color(0xFF166534)
                                    : const Color(0xFF92400E),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        if (user?.phone != null && user!.phone!.isNotEmpty) ...[
                          const Icon(Icons.phone_outlined,
                              size: 13.5, color: Color(0xFF64748B)),
                          const SizedBox(width: 4),
                          Flexible(
                            child: Text(
                              user.phone!,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 12.5,
                                color: Color(0xFF475569),
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),
                        ],
                        const Icon(Icons.star_rounded,
                            size: 16, color: Color(0xFFF59E0B)),
                        const SizedBox(width: 2),
                        Text(
                          rating.toStringAsFixed(1),
                          style: const TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w800,
                            color: Color(0xFF0F172A),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),

        // 2. 2-Column Stats Card (Tasks Completed | Earnings)
        Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 12),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: const Color(0xFFE2E8F0)),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.03),
                blurRadius: 10,
                offset: const Offset(0, 2),
              ),
            ],
          ),
          child: IntrinsicHeight(
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    children: [
                      const Text(
                        'Tasks Completed',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: Color(0xFF64748B),
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        '${user?.tasksCompleted ?? 0}',
                        style: const TextStyle(
                          fontSize: 21,
                          fontWeight: FontWeight.w900,
                          color: Color(0xFF2563EB),
                        ),
                      ),
                    ],
                  ),
                ),
                const VerticalDivider(
                  width: 1,
                  thickness: 1,
                  color: Color(0xFFE2E8F0),
                ),
                Expanded(
                  child: Column(
                    children: [
                      const Text(
                        'Earnings',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: Color(0xFF64748B),
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        '₹${earnings.toStringAsFixed(0)}',
                        style: const TextStyle(
                          fontSize: 21,
                          fontWeight: FontWeight.w900,
                          color: Color(0xFF15803D),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 14),

        // 4. Primary Menu List Card (Verification Hub, Wallet & Payouts, Account Settings)
        Container(
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: const Color(0xFFE2E8F0)),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.03),
                blurRadius: 10,
                offset: const Offset(0, 2),
              ),
            ],
          ),
          clipBehavior: Clip.antiAlias,
          child: Column(
            children: [
              _MenuItem(
                icon: Icons.verified_user_outlined,
                title: 'Partner Verification Hub',
                badge: verified ? 'Verified' : 'Status',
                badgeColor: verified ? const Color(0xFF15803D) : AppColors.warning,
                onTap: () => context.push('/partner-verifications'),
              ),
              const Divider(height: 1, thickness: 1, color: Color(0xFFF1F5F9)),
              _MenuItem(
                icon: Icons.account_balance_wallet_outlined,
                title: isStore ? 'Store Wallet & Payouts' : 'Wallet & Payouts',
                onTap: () => context.push(
                  '/wallet?role=${isStore ? "store" : "partner"}',
                ),
              ),
              if (user?.isFreelancerPartner == true) ...[
                const Divider(height: 1, thickness: 1, color: Color(0xFFF1F5F9)),
                _MenuItem(
                  icon: Icons.collections_bookmark_outlined,
                  title: 'Portfolio',
                  badge: 'Edit',
                  badgeColor: const Color(0xFF1D4ED8),
                  onTap: () => Navigator.of(context, rootNavigator: true).push(
                    MaterialPageRoute(
                      builder: (_) => const FreelancerPortfolioScreen(),
                    ),
                  ),
                ),
              ],
              if (isDelivery) ...[
                const Divider(height: 1, thickness: 1, color: Color(0xFFF1F5F9)),
                _MenuItem(
                  icon: Icons.directions_car_outlined,
                  title: (user?.vehicleVerificationStatus ?? '') == 'verified'
                      ? 'Vehicle Verified / Change Vehicle'
                      : 'Vehicle Verification',
                  badge: (user?.vehicleVerificationStatus ?? '') == 'verified'
                      ? 'Verified'
                      : null,
                  badgeColor: const Color(0xFF15803D),
                  onTap: () => context.push('/vehicle-verification'),
                ),
              ],
              const Divider(height: 1, thickness: 1, color: Color(0xFFF1F5F9)),
              _MenuItem(
                icon: Icons.notifications_none_rounded,
                title: 'Notifications',
                onTap: () => context.push('/notifications'),
              ),
              const Divider(height: 1, thickness: 1, color: Color(0xFFF1F5F9)),
              _MenuItem(
                icon: Icons.settings_outlined,
                title: 'Account Settings',
                onTap: () async {
                  await Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => PartnerAccountSettingsScreen(
                        initialStoreProfile: _storeProfile,
                        onChangePassword: () =>
                            _showChangePasswordDialog(context, auth),
                      ),
                    ),
                  );
                  if (mounted) await _refresh();
                },
              ),
              const Divider(height: 1, thickness: 1, color: Color(0xFFF1F5F9)),
              _MenuItem(
                icon: Icons.help_outline_rounded,
                title: 'Help & Support',
                onTap: () => context.push('/help-support'),
              ),
              const Divider(height: 1, thickness: 1, color: Color(0xFFF1F5F9)),
              _MenuItem(
                icon: Icons.play_circle_outline_rounded,
                title: 'How to Use (Tutorial)',
                onTap: () => context.push('/tutorial'),
              ),
              const Divider(height: 1, thickness: 1, color: Color(0xFFF1F5F9)),
              _MenuItem(
                icon: Icons.policy_outlined,
                title: 'Privacy Policy',
                onTap: () => context.push('/privacy'),
              ),
              const Divider(height: 1, thickness: 1, color: Color(0xFFF1F5F9)),
              _MenuItem(
                icon: Icons.description_outlined,
                title: 'Terms of Service',
                onTap: () => context.push('/terms'),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),

        // 5. Side-by-Side Red-Outlined Log Out & Delete Account Buttons
        Row(
          children: [
            Expanded(
              child: OutlinedButton(
                onPressed: () => _confirmSignOut(context, auth),
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(0, 48),
                  foregroundColor: const Color(0xFFDC2626),
                  backgroundColor: Colors.white,
                  side: const BorderSide(color: Color(0xFFFCA5A5), width: 1.4),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(24),
                  ),
                ),
                child: const Text(
                  'Log Out',
                  style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700),
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: OutlinedButton(
                onPressed: () => _showDeleteAccountDialog(context, auth),
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(0, 48),
                  foregroundColor: const Color(0xFFDC2626),
                  backgroundColor: Colors.white,
                  side: const BorderSide(color: Color(0xFFFCA5A5), width: 1.4),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(24),
                  ),
                ),
                child: const Text(
                  'Delete Account',
                  style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700),
                ),
              ),
            ),
          ],
        ),

        SizedBox(height: MediaQuery.of(context).viewPadding.bottom + 95),
      ],
    );
  }

  Future<void> _confirmSignOut(BuildContext context, AuthProvider auth) async {
    final confirm = await showDialog<bool>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.55),
      builder: (dialogContext) => Dialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
        insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 40),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 28, 24, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      color: const Color(0xFFFEE2E2),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: const Icon(Icons.logout_rounded,
                        color: Color(0xFFEF4444), size: 22),
                  ),
                  const SizedBox(width: 14),
                  const Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Sign Out',
                          style: TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.w800,
                              color: Color(0xFF1E293B),
                              letterSpacing: -0.4)),
                      Text('You can sign back in anytime',
                          style: TextStyle(fontSize: 12, color: Color(0xFF94A3B8))),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 20),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: const Color(0xFFF8FAFC),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: const Color(0xFFE2E8F0)),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Icon(Icons.info_outline_rounded,
                        size: 16, color: Color(0xFF64748B)),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Your data and tasks will remain safe. Notifications will be disabled until you sign back in.',
                        style: TextStyle(
                            fontSize: 12.5,
                            color: const Color(0xFF64748B).withValues(alpha: 0.9),
                            height: 1.45),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 24),
              Row(
                children: [
                  Expanded(
                    child: TextButton(
                      onPressed: () => Navigator.of(dialogContext).pop(false),
                      style: TextButton.styleFrom(
                        foregroundColor: const Color(0xFF64748B),
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                          side: const BorderSide(color: Color(0xFFE2E8F0)),
                        ),
                      ),
                      child: const Text('Stay',
                          style: TextStyle(fontWeight: FontWeight.w600, fontSize: 14)),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: ElevatedButton.icon(
                      onPressed: () => Navigator.of(dialogContext).pop(true),
                      icon: const Icon(Icons.logout_rounded, size: 16),
                      label: const Text('Sign Out',
                          style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
                      style: ElevatedButton.styleFrom(
                        minimumSize: const Size(0, 46),
                        backgroundColor: const Color(0xFFEF4444),
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        elevation: 0,
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14)),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
    if (confirm == true && context.mounted) {
      await auth.logout();
    }
  }

  // â”€â”€ Launch URL in external browser â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€
  static Future<void> _launch(String url) async {
    final uri = Uri.parse(url);
    try {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (_) {}
  }

  // â”€â”€ Edit personal details bottom sheet (pencil icon / avatar) â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€
  void _showEditDialog(BuildContext context, AuthProvider auth) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      useRootNavigator: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (sheetCtx) => _EditProfileSheet(auth: auth),
    );
  }

  // â”€â”€ Edit skills bottom sheet â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€
  void _showSkillsDialog(BuildContext context, AuthProvider auth) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      useRootNavigator: true,
      backgroundColor: Colors.transparent,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (sheetCtx) => _EditSkillsSheet(auth: auth),
    );
  }

  // â”€â”€ Delete Account dialog â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€
  void _showDeleteAccountDialog(BuildContext context, AuthProvider auth) {
    final isGoogleUser = auth.user?.isGoogleUser == true;
    final passwordCtrl = TextEditingController();
    final confirmCtrl = TextEditingController();
    bool obscure = true;
    bool deleting = false;
    bool useGoogleFallback = false;
    String? errorMsg;

    showGeneralDialog<void>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Dismiss',
      barrierColor: Colors.black.withValues(alpha: 0.55),
      transitionDuration: const Duration(milliseconds: 260),
      transitionBuilder: (ctx, anim, _, child) {
        final curved = CurvedAnimation(parent: anim, curve: Curves.easeOutCubic);
        return FadeTransition(
          opacity: curved,
          child: ScaleTransition(
            scale: Tween<double>(begin: 0.88, end: 1.0).animate(curved),
            child: child,
          ),
        );
      },
      pageBuilder: (dialogCtx, _, __) => StatefulBuilder(
        builder: (ctx, setDialogState) => Center(
          child: SingleChildScrollView(
            padding: EdgeInsets.fromLTRB(
              24,
              24,
              24,
              MediaQuery.of(ctx).viewInsets.bottom + 24,
            ),
            child: Material(
              color: Colors.transparent,
              child: Container(
                constraints: const BoxConstraints(maxWidth: 400),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(24),
                  boxShadow: [
                    BoxShadow(
                      color: const Color(0xFF0F172A).withValues(alpha: 0.20),
                      blurRadius: 28,
                      offset: const Offset(0, 12),
                    ),
                  ],
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    // Red header
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(
                          horizontal: 20, vertical: 20),
                      decoration: const BoxDecoration(
                        gradient: LinearGradient(
                          colors: [Color(0xFFDC2626), Color(0xFFEF4444)],
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                        ),
                        borderRadius:
                            BorderRadius.vertical(top: Radius.circular(24)),
                      ),
                      child: Column(
                        children: [
                          Container(
                            width: 56,
                            height: 56,
                            decoration: BoxDecoration(
                              color: Colors.white.withValues(alpha: 0.2),
                              shape: BoxShape.circle,
                            ),
                            child: const Icon(Icons.delete_forever_rounded,
                                color: Colors.white, size: 28),
                          ),
                          const SizedBox(height: 10),
                          const Text('Delete Your Account?',
                              style: TextStyle(
                                  color: Colors.white,
                                  fontSize: 18,
                                  fontWeight: FontWeight.w800)),
                          const SizedBox(height: 4),
                          const Text(
                              'This action is permanent and cannot be undone.',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                  color: Colors.white70, fontSize: 12.5)),
                        ],
                      ),
                    ),
                    // Body
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 18, 20, 20),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                        const Text('What happens when you delete your account:',

                            style: TextStyle(

                                fontSize: 13.5, fontWeight: FontWeight.w700,

                                color: Color(0xFF0F172A))),

                        const SizedBox(height: 12),

                        const _DeleteAccountInfoRow(

                          icon: Icons.person_off_outlined,

                          text: 'Your profile, KYC documents, saved addresses, and ratings are permanently erased.',

                        ),

                        const _DeleteAccountInfoRow(

                          icon: Icons.account_balance_wallet_outlined,

                          text: 'Any remaining wallet balance and transaction history are closed permanently.',

                        ),

                        const _DeleteAccountInfoRow(

                          icon: Icons.assignment_turned_in_outlined,

                          text: 'Complete or cancel active tasks and clear pending withdrawals first.',

                        ),

                        if (isGoogleUser || useGoogleFallback) ...[
                          const SizedBox(height: 8),
                          Container(
                            width: double.infinity,
                            padding: const EdgeInsets.symmetric(
                                horizontal: 12, vertical: 10),
                            decoration: BoxDecoration(
                              color: const Color(0xFFF8FAFC),
                              borderRadius: BorderRadius.circular(12),
                              border:
                                  Border.all(color: const Color(0xFFE2E8F0)),
                            ),
                            child: const Row(
                              children: [
                                Icon(Icons.verified_user_outlined,
                                    size: 16, color: Color(0xFF475569)),
                                SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    'Signed in via Google — no password required. Type DELETE below to confirm.',
                                    style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w600,
                                      color: Color(0xFF475569),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 10),
                          TextField(
                            controller: confirmCtrl,
                            textCapitalization: TextCapitalization.characters,
                            decoration: InputDecoration(
                              hintText: 'Type DELETE to confirm',
                              prefixIcon: const Icon(Icons.warning_amber_rounded,
                                  color: AppColors.danger),
                              enabledBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(12),
                                borderSide: const BorderSide(color: Color(0xFFFCA5A5)),
                              ),
                              focusedBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(12),
                                borderSide: const BorderSide(
                                    color: AppColors.danger, width: 1.5),
                              ),
                              filled: true,
                              fillColor: const Color(0xFFFFF5F5),
                              contentPadding: const EdgeInsets.symmetric(
                                  horizontal: 16, vertical: 14),
                            ),
                          ),
                        ] else ...[
                          const SizedBox(height: 12),
                          const Divider(height: 1),
                          const SizedBox(height: 12),
                          const Text('Confirm with your password:',
                              style: TextStyle(
                                  fontSize: 13, fontWeight: FontWeight.w700,
                                  color: Color(0xFF1E293B))),
                          const SizedBox(height: 8),
                          TextField(
                            controller: passwordCtrl,
                            obscureText: obscure,
                            decoration: InputDecoration(
                              hintText: 'Enter account password',
                              prefixIcon: const Icon(Icons.lock_outline,
                                  color: AppColors.danger),
                              suffixIcon: IconButton(
                                icon: Icon(obscure
                                    ? Icons.visibility_off_outlined
                                    : Icons.visibility_outlined,
                                    color: AppColors.gray),
                                onPressed: () =>
                                    setDialogState(() => obscure = !obscure),
                              ),
                              enabledBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(12),
                                borderSide: const BorderSide(color: Color(0xFFFCA5A5)),
                              ),
                              focusedBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(12),
                                borderSide: const BorderSide(
                                    color: AppColors.danger, width: 1.5),
                              ),
                              filled: true,
                              fillColor: const Color(0xFFFFF5F5),
                              contentPadding: const EdgeInsets.symmetric(
                                  horizontal: 16, vertical: 14),
                            ),
                          ),
                          const SizedBox(height: 6),
                          Align(
                            alignment: Alignment.centerRight,
                            child: TextButton(
                              onPressed: deleting
                                  ? null
                                  : () => setDialogState(() {
                                        useGoogleFallback = true;
                                        errorMsg = null;
                                      }),
                              style: TextButton.styleFrom(
                                padding: EdgeInsets.zero,
                                minimumSize: Size.zero,
                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              ),
                              child: const Text(
                                'Signed in with Google / No password?',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                  color: AppColors.primary,
                                ),
                              ),
                            ),
                          ),
                        ],
                        const SizedBox(height: 20),
                        // Inline error message
                        if (errorMsg != null) ...[  
                          Container(
                            width: double.infinity,
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                              color: const Color(0xFFFEE2E2),
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(color: const Color(0xFFFCA5A5)),
                            ),
                            child: Row(
                              children: [
                                const Icon(Icons.error_outline,
                                    color: AppColors.danger, size: 16),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(errorMsg!,
                                      style: const TextStyle(
                                          color: AppColors.danger,
                                          fontSize: 12)),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 12),
                        ],
                        Row(
                          children: [
                            Expanded(
                              child: OutlinedButton(
                                onPressed: () => Navigator.of(dialogCtx).pop(),
                                style: OutlinedButton.styleFrom(
                                  foregroundColor: const Color(0xFF475569),
                                  side: const BorderSide(color: Color(0xFFCBD5E1)),
                                  padding: const EdgeInsets.symmetric(vertical: 13),
                                  shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(12)),
                                ),
                                child: const Text('Keep Account',
                                    style: TextStyle(
                                        fontWeight: FontWeight.w600, fontSize: 13)),
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: DecoratedBox(
                                decoration: BoxDecoration(
                                  gradient: deleting ? null
                                      : const LinearGradient(colors: [
                                          Color(0xFFDC2626), Color(0xFFEF4444)]),
                                  color: deleting ? const Color(0xFFD1D5DB) : null,
                                  borderRadius: BorderRadius.circular(12),
                                  boxShadow: deleting ? [] : [
                                    BoxShadow(
                                      color: AppColors.danger.withValues(alpha: 0.35),
                                      blurRadius: 10,
                                      offset: const Offset(0, 4),
                                    )
                                  ],
                                ),
                                child: ElevatedButton(
                                  onPressed: deleting ? null : () async {
                                    if (isGoogleUser || useGoogleFallback) {
                                      if (confirmCtrl.text.trim().toUpperCase() != 'DELETE') {
                                        setDialogState(() {
                                          errorMsg = 'Please type DELETE to confirm permanent deletion.';
                                        });
                                        return;
                                      }
                                    } else if (passwordCtrl.text.trim().isEmpty) {
                                      setDialogState(() {
                                        errorMsg =
                                            'Please enter your password or tap "Signed in with Google / No password?".';
                                      });
                                      return;
                                    }
                                    setDialogState(() {
                                      deleting = true;
                                      errorMsg = null;
                                    });
                                    final result = await auth.deleteAccount(
                                        password: (isGoogleUser || useGoogleFallback)
                                            ? null
                                            : passwordCtrl.text,
                                        confirmText: (isGoogleUser || useGoogleFallback)
                                            ? 'DELETE'
                                            : null,
                                        verifyWithGoogle: useGoogleFallback && !isGoogleUser);
                                    if (result['success'] == true) {
                                      if (dialogCtx.mounted) {
                                        Navigator.of(dialogCtx).pop();
                                      }
                                      // GoRouter auto-redirects to /login
                                    } else {
                                      setDialogState(() {
                                        deleting = false;
                                        errorMsg = result['message'] ??
                                            'Failed to delete account. Please try again.';
                                      });
                                    }
                                  },
                                  style: ElevatedButton.styleFrom(
                                    backgroundColor: Colors.transparent,
                                    shadowColor: Colors.transparent,
                                    padding: const EdgeInsets.symmetric(vertical: 13),
                                    shape: RoundedRectangleBorder(
                                        borderRadius: BorderRadius.circular(12)),
                                  ),
                                  child: deleting
                                      ? const SizedBox(
                                          width: 18, height: 18,
                                          child: CircularProgressIndicator(
                                              strokeWidth: 2, color: Colors.white))
                                      : const Text('Delete Forever',
                                          style: TextStyle(
                                              color: Colors.white,
                                              fontWeight: FontWeight.w700,
                                              fontSize: 13)),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        ),
      ),
    );
  }

  // â”€â”€ Change Password dialog â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€
  void _showChangePasswordDialog(BuildContext context, AuthProvider auth) {
    final currentCtrl = TextEditingController();
    final newCtrl = TextEditingController();
    final confirmCtrl = TextEditingController();
    final formKey = GlobalKey<FormState>();
    bool obscureCurrent = true;
    bool obscureNew = true;
    bool obscureConfirm = true;

    showDialog(
      context: context,
      builder: (dialogCtx) => StatefulBuilder(
        builder: (ctx, setDialogState) => Dialog(
          backgroundColor: Colors.transparent,
          child: Container(
            padding: const EdgeInsets.all(22),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(24),
              border: Border.all(color: const Color(0xFFE2E8F0)),
            ),
            child: SingleChildScrollView(
              child: Form(
                key: formKey,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 50,
                      height: 50,
                      decoration: BoxDecoration(
                        color: const Color(0xFFEEF2FF),
                        borderRadius: BorderRadius.circular(15),
                      ),
                      child: const Icon(Icons.lock_reset_rounded,
                          color: Color(0xFF2563EB), size: 26),
                    ),
                    const SizedBox(height: 12),
                    const Text(
                      'Change Password',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w800,
                        color: Color(0xFF0F172A),
                      ),
                    ),
                    const SizedBox(height: 4),
                    const Text(
                      'Choose a strong password (min 6 characters)',
                      style: TextStyle(fontSize: 12, color: Color(0xFF64748B)),
                    ),
                    const SizedBox(height: 16),
                    TextFormField(
                      controller: currentCtrl,
                      obscureText: obscureCurrent,
                      decoration: InputDecoration(
                        labelText: 'Current Password',
                        filled: true,
                        fillColor: const Color(0xFFF8FAFC),
                        border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(12)),
                        prefixIcon: const Icon(Icons.lock_outline),
                        suffixIcon: IconButton(
                          icon: Icon(obscureCurrent
                              ? Icons.visibility_off_outlined
                              : Icons.visibility_outlined),
                          onPressed: () => setDialogState(
                              () => obscureCurrent = !obscureCurrent),
                        ),
                      ),
                      validator: (v) => (v == null || v.isEmpty)
                          ? 'Enter current password'
                          : null,
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      controller: newCtrl,
                      obscureText: obscureNew,
                      decoration: InputDecoration(
                        labelText: 'New Password',
                        filled: true,
                        fillColor: const Color(0xFFF8FAFC),
                        border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(12)),
                        prefixIcon: const Icon(Icons.lock_reset_outlined),
                        suffixIcon: IconButton(
                          icon: Icon(obscureNew
                              ? Icons.visibility_off_outlined
                              : Icons.visibility_outlined),
                          onPressed: () =>
                              setDialogState(() => obscureNew = !obscureNew),
                        ),
                      ),
                      validator: (v) {
                        if (v == null || v.length < 6) {
                          return 'Min 6 characters';
                        }
                        return null;
                      },
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      controller: confirmCtrl,
                      obscureText: obscureConfirm,
                      decoration: InputDecoration(
                        labelText: 'Confirm New Password',
                        filled: true,
                        fillColor: const Color(0xFFF8FAFC),
                        border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(12)),
                        prefixIcon: const Icon(Icons.lock_outline),
                        suffixIcon: IconButton(
                          icon: Icon(obscureConfirm
                              ? Icons.visibility_off_outlined
                              : Icons.visibility_outlined),
                          onPressed: () => setDialogState(
                              () => obscureConfirm = !obscureConfirm),
                        ),
                      ),
                      validator: (v) =>
                          v != newCtrl.text ? 'Passwords do not match' : null,
                    ),
                    const SizedBox(height: 20),
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton(
                            onPressed: () => Navigator.pop(dialogCtx),
                            style: OutlinedButton.styleFrom(
                              padding: const EdgeInsets.symmetric(vertical: 13),
                              side: const BorderSide(color: Color(0xFFCBD5E1)),
                              shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(14)),
                            ),
                            child: const Text('Cancel'),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: ElevatedButton(
                            onPressed: () async {
                              if (!formKey.currentState!.validate()) return;
                              Navigator.pop(dialogCtx);
                              final ok = await auth.changePassword(
                                currentPassword: currentCtrl.text,
                                newPassword: newCtrl.text,
                              );
                              if (!context.mounted) return;
                              ScaffoldMessenger.of(context)
                                  .showSnackBar(SnackBar(
                                content: Text(ok
                                    ? 'Password changed successfully!'
                                    : (auth.error ??
                                        'Failed to change password')),
                                backgroundColor:
                                    ok ? AppColors.success : AppColors.danger,
                              ));
                            },
                            style: ElevatedButton.styleFrom(
                              backgroundColor: AppColors.primary,
                              foregroundColor: Colors.white,
                              elevation: 0,
                              padding: const EdgeInsets.symmetric(vertical: 13),
                              shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(14)),
                            ),
                            child: const Text('Update',
                                style: TextStyle(fontWeight: FontWeight.w700)),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// â”€â”€ Edit profile sheet (stateful so it manages skill selection + feedback) â”€â”€â”€
