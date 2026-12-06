import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import '../../core/services/partner_api_service.dart';
import '../../providers/auth_provider.dart';
import '../../providers/task_provider.dart';
import '../../providers/wallet_provider.dart';
import '../../theme/app_theme.dart';
import 'partner_verification_hub_screen.dart';
import 'store_partner_hub_screen.dart';

/// Main Home Screen for the dedicated `Workmate4u Partner` app.
/// Supports switching between Individual Partner (Delivery / Home & Repair)
/// and Store Partner (Merchants) with zero Poster-app clutter.
class PartnerDashboardScreen extends StatefulWidget {
  const PartnerDashboardScreen({super.key});

  @override
  State<PartnerDashboardScreen> createState() => _PartnerDashboardScreenState();
}

class _PartnerDashboardScreenState extends State<PartnerDashboardScreen> {
  int _partnerSegment = 0; // 0 = Task/Delivery Partner, 1 = Store Partner
  bool _loadingTasks = true;
  List<Map<String, dynamic>> _eligibleTasks = [];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      context.read<WalletProvider>().fetchWallet();
      _loadEligibleTasks();
    });
  }

  Future<void> _loadEligibleTasks() async {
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

  Future<void> _acceptEligibleTask(int taskId) async {
    final tp = context.read<TaskProvider>();
    final ok = await tp.acceptTask(taskId.toString());
    if (!mounted) return;
    if (ok) {
      context.push('/task-in-progress/$taskId');
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(tp.error ?? 'Verification required to accept this task.'),
          backgroundColor: AppColors.danger,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthProvider>();
    final wallet = context.watch<WalletProvider>();
    final user = auth.user;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Workmate4u Partner'),
        actions: [
          IconButton(
            tooltip: 'Verifications',
            icon: const Icon(Icons.verified_user_outlined),
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => const PartnerVerificationHubScreen()),
            ),
          ),
          IconButton(
            tooltip: 'Notifications',
            icon: const Icon(Icons.notifications_none_rounded),
            onPressed: () => context.push('/notifications'),
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 6),
            child: SegmentedButton<int>(
              segments: const [
                ButtonSegment(
                  value: 0,
                  icon: Icon(Icons.delivery_dining_rounded),
                  label: Text('Task & Delivery Partner'),
                ),
                ButtonSegment(
                  value: 1,
                  icon: Icon(Icons.storefront_rounded),
                  label: Text('Store Partner'),
                ),
              ],
              selected: {_partnerSegment},
              onSelectionChanged: (s) => setState(() => _partnerSegment = s.first),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
            child: Row(
              children: [
                Expanded(
                  child: _WalletMiniChip(
                    label: 'Partner Wallet',
                    amount: wallet.balance.balance,
                    onTap: () => context.push('/wallet?role=partner'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: _WalletMiniChip(
                    label: 'Store Wallet',
                    amount: wallet.storeBalance.balance,
                    onTap: () => context.push('/wallet?role=store'),
                  ),
                ),
              ],
            ),
          ),
          if ((wallet.linkedWallets['poster'] ?? 0) > 0)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 2),
              child: InkWell(
                borderRadius: BorderRadius.circular(10),
                onTap: () => context.push('/wallet?role=poster'),
                child: Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  decoration: BoxDecoration(
                    color: const Color(0xFFEFF6FF),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: const Color(0xFFBFDBFE)),
                  ),
                  child: Row(
                    children: [
                      const Icon(Icons.account_balance_wallet_outlined,
                          size: 16, color: Color(0xFF1D4ED8)),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Existing Main (Poster) Balance: ₹${(wallet.linkedWallets['poster'] ?? 0).toStringAsFixed(2)}',
                          style: const TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                            color: Color(0xFF1E3A8A),
                          ),
                        ),
                      ),
                      const Text(
                        'View / Move →',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: Color(0xFF2563EB),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          Expanded(
            child: _partnerSegment == 1
                ? const StorePartnerHubScreen()
                : RefreshIndicator(
                    onRefresh: _loadEligibleTasks,
                    child: ListView(
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 100),
                      children: [
                        Card(
                          color: const Color(0xFFEFF6FF),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(16),
                          ),
                          child: ListTile(
                            leading: const Icon(Icons.shield_outlined, color: AppColors.primary),
                            title: const Text(
                              'Partner Verification Status',
                              style: TextStyle(fontWeight: FontWeight.w700),
                            ),
                            subtitle: Text(
                              'KYC: ${(user?.kycStatus ?? "none").toUpperCase()} • Vehicle: ${(user?.vehicleVerificationStatus ?? "none").toUpperCase()} • Physical: ${(user?.physicalVerificationStatus ?? "none").toUpperCase()}',
                              style: const TextStyle(fontSize: 12),
                            ),
                            trailing: const Icon(Icons.chevron_right),
                            onTap: () => Navigator.of(context).push(
                              MaterialPageRoute(
                                builder: (_) => const PartnerVerificationHubScreen(),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(height: 12),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            const Text(
                              'Verified Eligible Tasks',
                              style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
                            ),
                            TextButton(
                              onPressed: _loadEligibleTasks,
                              child: const Text('Refresh'),
                            ),
                          ],
                        ),
                        if (_loadingTasks)
                          const Padding(
                            padding: EdgeInsets.all(24),
                            child: Center(child: CircularProgressIndicator()),
                          )
                        else if (_eligibleTasks.isEmpty)
                          const Card(
                            child: Padding(
                              padding: EdgeInsets.all(20),
                              child: Text(
                                'No matching verified tasks right now. Complete Vehicle Verification (for Delivery/Grocery/Shopping) or Physical Skill Verification (for Home & Repair) in the Verification Hub.',
                                textAlign: TextAlign.center,
                                style: TextStyle(color: Color(0xFF64748B)),
                              ),
                            ),
                          )
                        else
                          ..._eligibleTasks.map((t) {
                            final tid = int.tryParse(t['id'].toString()) ?? 0;
                            final isStore = t['order_type'] == 'store_delivery';
                            return Card(
                              margin: const EdgeInsets.only(bottom: 10),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(16),
                              ),
                              child: Padding(
                                padding: const EdgeInsets.all(14),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      children: [
                                        Expanded(
                                          child: Text(
                                            t['title']?.toString() ?? 'Task',
                                            style: const TextStyle(
                                              fontSize: 15,
                                              fontWeight: FontWeight.w800,
                                            ),
                                          ),
                                        ),
                                        Text(
                                          '₹${t['price']}',
                                          style: const TextStyle(
                                            fontSize: 16,
                                            fontWeight: FontWeight.w800,
                                            color: Color(0xFF16A34A),
                                          ),
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 4),
                                    Text(
                                      'Category: ${t['category']} ${isStore ? "• Prepaid Store Order" : ""}',
                                      style: const TextStyle(fontSize: 12.5, color: AppColors.primary),
                                    ),
                                    if (t['location_address'] != null)
                                      Text(
                                        'Pickup: ${t['location_address']}',
                                        style: const TextStyle(fontSize: 12.5, color: Color(0xFF475569)),
                                      ),
                                    if (t['drop_location_address'] != null)
                                      Text(
                                        'Drop: ${t['drop_location_address']}',
                                        style: const TextStyle(fontSize: 12.5, color: Color(0xFF475569)),
                                      ),
                                    const SizedBox(height: 10),
                                    SizedBox(
                                      width: double.infinity,
                                      child: ElevatedButton(
                                        onPressed: () => _acceptEligibleTask(tid),
                                        child: const Text('Accept Task'),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            );
                          }),
                      ],
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}

class _WalletMiniChip extends StatelessWidget {
  final String label;
  final double amount;
  final VoidCallback onTap;
  const _WalletMiniChip({
    required this.label,
    required this.amount,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: const Color(0xFFE2E8F0)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(label, style: const TextStyle(fontSize: 11.5, color: Color(0xFF64748B))),
            Text(
              '₹${amount.toStringAsFixed(2)}',
              style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
            ),
          ],
        ),
      ),
    );
  }
}
