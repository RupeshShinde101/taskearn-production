import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import '../../core/services/partner_api_service.dart';
import '../../providers/auth_provider.dart';
import '../../theme/app_theme.dart';
import 'store_subscription_dialog.dart';

/// Dedicated Account Settings screen for Partner App:
/// - Active Plan (Current Plan, Remaining Days, Upgrade Plan popup) for Store Partners
/// - Edit Profile (Name, Phone, Bio) + Change Password
/// - Store Profile (Read-Only / Not Editable, with Day-wise Store Timings)
/// - Support & Legal links
class PartnerAccountSettingsScreen extends StatefulWidget {
  final Map<String, dynamic>? initialStoreProfile;
  final VoidCallback? onChangePassword;

  const PartnerAccountSettingsScreen({
    super.key,
    this.initialStoreProfile,
    this.onChangePassword,
  });

  @override
  State<PartnerAccountSettingsScreen> createState() =>
      _PartnerAccountSettingsScreenState();
}

class _PartnerAccountSettingsScreenState
    extends State<PartnerAccountSettingsScreen> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _nameCtrl;
  late final TextEditingController _phoneCtrl;
  late final TextEditingController _bioCtrl;

  Map<String, dynamic>? _storeProfile;
  bool _savingProfile = false;

  @override
  void initState() {
    super.initState();
    final user = context.read<AuthProvider>().user;
    _nameCtrl = TextEditingController(text: user?.name ?? '');
    _phoneCtrl = TextEditingController(text: user?.phone ?? '');
    _bioCtrl = TextEditingController(text: user?.bio ?? '');
    _storeProfile = widget.initialStoreProfile;
    _refreshStore();
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _phoneCtrl.dispose();
    _bioCtrl.dispose();
    super.dispose();
  }

  Future<void> _refreshStore() async {
    final user = context.read<AuthProvider>().user;
    if (user?.isStorePartner != true && _storeProfile == null) return;
    try {
      final stores = await PartnerApiService.getMyStores();
      if (mounted && stores.isNotEmpty) {
        setState(() => _storeProfile = stores.first);
      }
    } catch (_) {}
  }

  Future<void> _saveProfile() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() => _savingProfile = true);
    try {
      final auth = context.read<AuthProvider>();
      final ok = await auth.updateProfile(
        name: _nameCtrl.text.trim(),
        phone: _phoneCtrl.text.trim(),
        bio: _bioCtrl.text.trim(),
      );
      if (!mounted) return;
      setState(() => _savingProfile = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            ok
                ? 'Profile updated successfully.'
                : (auth.error ?? 'Could not update profile.'),
          ),
          backgroundColor: ok ? AppColors.success : AppColors.danger,
        ),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _savingProfile = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(e.toString().replaceFirst('Exception: ', '')),
          backgroundColor: AppColors.danger,
        ),
      );
    }
  }

  String _format12h(String raw) {
    final parts = raw.trim().split(':');
    if (parts.length < 2) return raw;
    final h = int.tryParse(parts[0]) ?? 0;
    final m = int.tryParse(parts[1]) ?? 0;
    final suffix = h >= 12 ? 'PM' : 'AM';
    final h12 = h % 12 == 0 ? 12 : h % 12;
    return '$h12:${m.toString().padLeft(2, '0')} $suffix';
  }

  Widget _buildActivePlanCard(BuildContext context) {
    final storeMap = _storeProfile ?? const <String, dynamic>{};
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

    return _sectionCard(
      borderColor: isLocked ? const Color(0xFFFCA5A5) : const Color(0xFFE2E8F0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                isLocked ? Icons.lock_rounded : Icons.workspace_premium_rounded,
                color: badgeFg,
                size: 21,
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
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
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
          _infoRow('Current Plan', planTitle),
          _infoRow('Remaining Days', remainingText),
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
                  await _refreshStore();
                }
                if (!context.mounted) return;
                final curStore = _storeProfile;
                final storeId = int.tryParse('${curStore?['id'] ?? 0}') ?? 0;
                if (storeId <= 0) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text('Store profile is still loading or not found.'),
                    ),
                  );
                  return;
                }
                final storeName =
                    (curStore?['store_name'] ?? 'Your Store').toString();
                final paid = await StoreSubscriptionDialog.show(
                  context,
                  storeId: storeId,
                  storeName: storeName,
                  subscription: sub,
                );
                if (paid == true && mounted) {
                  await _refreshStore();
                }
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildStoreProfileReadOnlyCard() {
    final st = _storeProfile!;
    final openTime = (st['open_time'] ?? '08:00').toString();
    final closeTime = (st['close_time'] ?? '22:00').toString();
    final hoursStr = '${_format12h(openTime)} - ${_format12h(closeTime)}';
    const days = [
      'Monday',
      'Tuesday',
      'Wednesday',
      'Thursday',
      'Friday',
      'Saturday',
      'Sunday',
    ];

    return _sectionCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.storefront_rounded,
                  color: Color(0xFF2563EB), size: 21),
              const SizedBox(width: 8),
              const Expanded(
                child: Text(
                  'Store Profile',
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                    color: Color(0xFF0F172A),
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: const Color(0xFFF1F5F9),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.lock_outline_rounded,
                        size: 12, color: Color(0xFF64748B)),
                    SizedBox(width: 4),
                    Text(
                      'Read Only',
                      style: TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w700,
                        color: Color(0xFF64748B),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          _infoRow('Store Name', (st['store_name'] ?? 'My Store').toString()),
          if ((st['owner_name'] ?? '').toString().isNotEmpty)
            _infoRow('Business Owner', st['owner_name'].toString()),
          _infoRow(
            'Category',
            (st['category'] ?? '').toString().replaceAll('_', ' ').toUpperCase(),
          ),
          _infoRow('Address', (st['address'] ?? '').toString()),
          _infoRow(
            'GST Status',
            st['gst_enabled'] == true
                ? 'Enabled • ${st['gst_number'] ?? ''} (${st['gst_rate'] ?? 5}%)'
                : 'Not Registered',
          ),
          _infoRow(
            'Order Performance',
            'Accepted: ${st['accepted_count'] ?? 0} • Rejected: ${st['rejected_count'] ?? 0}',
          ),
          const Divider(height: 18),
          const Text(
            'Day-wise Store Timings',
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w800,
              color: Color(0xFF0F172A),
            ),
          ),
          const SizedBox(height: 8),
          ...days.map((d) => _infoRow(d, hoursStr)),
        ],
      ),
    );
  }

  Widget _sectionCard({required Widget child, Color? borderColor}) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: borderColor ?? const Color(0xFFE2E8F0)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.03),
            blurRadius: 10,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: child,
    );
  }

  Widget _infoRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 118,
            child: Text(
              label,
              style: const TextStyle(
                fontSize: 12.5,
                color: Color(0xFF64748B),
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
          Expanded(
            child: Text(
              value.isEmpty ? '—' : value,
              textAlign: TextAlign.right,
              style: const TextStyle(
                fontSize: 12.5,
                color: Color(0xFF0F172A),
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final user = context.watch<AuthProvider>().user;
    final isStore = user?.isStorePartner == true || _storeProfile != null;

    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      appBar: AppBar(
        backgroundColor: Colors.white,
        foregroundColor: const Color(0xFF0F172A),
        elevation: 0,
        title: const Text(
          'Account Settings',
          style: TextStyle(fontWeight: FontWeight.w800),
        ),
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 28),
        child: Column(
          children: [
            if (isStore) ...[
              _buildActivePlanCard(context),
              const SizedBox(height: 14),
            ],
            _sectionCard(
              child: Form(
                key: _formKey,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Row(
                      children: [
                        Icon(Icons.person_outline_rounded,
                            color: Color(0xFF2563EB), size: 21),
                        SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            'Edit Profile',
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w800,
                              color: Color(0xFF0F172A),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    TextFormField(
                      controller: _nameCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Full Name *',
                        prefixIcon: Icon(Icons.badge_outlined),
                      ),
                      validator: (v) => (v == null || v.trim().length < 2)
                          ? 'Enter your name'
                          : null,
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      controller: _phoneCtrl,
                      keyboardType: TextInputType.phone,
                      decoration: const InputDecoration(
                        labelText: 'Mobile Number',
                        prefixIcon: Icon(Icons.phone_outlined),
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      controller: _bioCtrl,
                      maxLines: 2,
                      decoration: const InputDecoration(
                        labelText: 'About / Bio',
                        prefixIcon: Icon(Icons.notes_rounded),
                      ),
                    ),
                    const SizedBox(height: 14),
                    SizedBox(
                      width: double.infinity,
                      height: 46,
                      child: ElevatedButton(
                        onPressed: _savingProfile ? null : _saveProfile,
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFF2563EB),
                          foregroundColor: Colors.white,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                        child: _savingProfile
                            ? const SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: Colors.white,
                                ),
                              )
                            : const Text(
                                'Save Profile',
                                style: TextStyle(fontWeight: FontWeight.w800),
                              ),
                      ),
                    ),
                    if (user?.isGoogleUser != true &&
                        widget.onChangePassword != null) ...[
                      const SizedBox(height: 8),
                      SizedBox(
                        width: double.infinity,
                        child: TextButton.icon(
                          onPressed: widget.onChangePassword,
                          icon: const Icon(Icons.sync_lock_rounded, size: 18),
                          label: const Text('Change Password'),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            if (_storeProfile != null) ...[
              const SizedBox(height: 14),
              _buildStoreProfileReadOnlyCard(),
            ],
            const SizedBox(height: 14),
            _sectionCard(
              child: Column(
                children: [
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.help_outline_rounded),
                    title: const Text('Help & Support',
                        style: TextStyle(fontWeight: FontWeight.w600)),
                    trailing: const Icon(Icons.chevron_right_rounded),
                    onTap: () => context.push('/help-support'),
                  ),
                  const Divider(height: 1),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.play_circle_outline_rounded),
                    title: const Text('How to Use (Tutorial)',
                        style: TextStyle(fontWeight: FontWeight.w600)),
                    trailing: const Icon(Icons.chevron_right_rounded),
                    onTap: () => context.push('/tutorial'),
                  ),
                  const Divider(height: 1),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.policy_outlined),
                    title: const Text('Privacy Policy',
                        style: TextStyle(fontWeight: FontWeight.w600)),
                    trailing: const Icon(Icons.chevron_right_rounded),
                    onTap: () => context.push('/privacy'),
                  ),
                  const Divider(height: 1),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.description_outlined),
                    title: const Text('Terms of Service',
                        style: TextStyle(fontWeight: FontWeight.w600)),
                    trailing: const Icon(Icons.chevron_right_rounded),
                    onTap: () => context.push('/terms'),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
