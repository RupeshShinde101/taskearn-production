part of 'store_partner_hub_screen.dart';

class _StoreStatCard extends StatelessWidget {
  final IconData icon;
  final Color iconColor;
  final Color iconBg;
  final String value;
  final String label;
  const _StoreStatCard({
    required this.icon,
    required this.iconColor,
    required this.iconBg,
    required this.value,
    required this.label,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 30,
            height: 30,
            decoration: BoxDecoration(
              color: iconBg,
              borderRadius: BorderRadius.circular(9),
            ),
            child: Icon(icon, color: iconColor, size: 17),
          ),
          const SizedBox(height: 8),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              value,
              maxLines: 1,
              style: const TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w900,
                color: Color(0xFF0F172A),
              ),
            ),
          ),
          Text(
            label,
            maxLines: 2,
            softWrap: true,
            style: const TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w600,
              color: Color(0xFF64748B),
            ),
          ),
        ],
      ),
    );
  }
}

class _StoreQuickActionTile extends StatelessWidget {
  final IconData icon;
  final Color iconColor;
  final Color iconBg;
  final String label;
  final VoidCallback onTap;
  const _StoreQuickActionTile({
    required this.icon,
    required this.iconColor,
    required this.iconBg,
    required this.label,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.white,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 11),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: const Color(0xFFE2E8F0)),
          ),
          child: Row(
            children: [
              Container(
                width: 32,
                height: 32,
                decoration: BoxDecoration(
                  color: iconBg,
                  borderRadius: BorderRadius.circular(9),
                ),
                child: Icon(icon, color: iconColor, size: 17),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  label,
                  maxLines: 3,
                  softWrap: true,
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: Color(0xFF0F172A),
                    height: 1.2,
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

class _StoreOrderDetailScreen extends StatefulWidget {
  final Map<String, dynamic> initialOrder;
  final String storeCategory;
  final Future<Map<String, dynamic>> Function() onRefreshOrder;
  final Future<void> Function() onReloadHub;

  const _StoreOrderDetailScreen({
    required this.initialOrder,
    required this.storeCategory,
    required this.onRefreshOrder,
    required this.onReloadHub,
  });

  @override
  State<_StoreOrderDetailScreen> createState() =>
      _StoreOrderDetailScreenState();
}

class _StoreOrderDetailScreenState extends State<_StoreOrderDetailScreen> {
  late Map<String, dynamic> _ord;
  final TextEditingController _otpCtrl = TextEditingController();
  bool _busyAction = false;
  bool _verifyingOtp = false;

  @override
  void initState() {
    super.initState();
    _ord = Map<String, dynamic>.from(widget.initialOrder);
  }

  @override
  void dispose() {
    _otpCtrl.dispose();
    super.dispose();
  }

  Future<void> _refresh() async {
    final latest = await widget.onRefreshOrder();
    if (!mounted) return;
    setState(() => _ord = Map<String, dynamic>.from(latest));
  }

  Future<void> _respond(String action) async {
    final orderId = parseSafeInt(_ord['id']) ?? 0;
    if (orderId <= 0) return;
    setState(() => _busyAction = true);
    try {
      await PartnerApiService.respondStoreOrder(orderId, action);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(action == 'accept'
              ? 'Order accepted! Generating Pickup OTP & dispatching rider.'
              : 'Order rejected.'),
          backgroundColor: action == 'accept'
              ? const Color(0xFF059669)
              : const Color(0xFF64748B),
        ),
      );
      await widget.onReloadHub();
      await _refresh();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(e.toString().replaceFirst('Exception: ', '')),
          backgroundColor: AppColors.danger,
        ),
      );
    } finally {
      if (mounted) setState(() => _busyAction = false);
    }
  }

  Future<void> _markPacked() async {
    final orderId = parseSafeInt(_ord['id']) ?? 0;
    if (orderId <= 0) return;
    setState(() => _busyAction = true);
    try {
      await PartnerApiService.markStoreOrderPacked(orderId);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Order marked as Packed! Poster notified.'),
          backgroundColor: Color(0xFF059669),
        ),
      );
      await _refresh();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(e.toString().replaceFirst('Exception: ', '')),
          backgroundColor: AppColors.danger,
        ),
      );
    } finally {
      if (mounted) setState(() => _busyAction = false);
    }
  }

  Future<void> _verifyOtp() async {
    final orderId = parseSafeInt(_ord['id']) ?? 0;
    if (orderId <= 0) return;
    final otp = _otpCtrl.text.trim();
    if (otp.length != 4) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content:
              Text('Please enter the 4-digit OTP from Delivery Partner.'),
          backgroundColor: AppColors.warning,
        ),
      );
      return;
    }
    setState(() => _verifyingOtp = true);
    try {
      await PartnerApiService.verifyStorePickupOtp(orderId, otp);
      if (!mounted) return;
      _otpCtrl.clear();
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
              'OTP Verified! Tap Handover to complete and release payment.'),
          backgroundColor: Color(0xFF059669),
        ),
      );
      await _refresh();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(e.toString().replaceFirst('Exception: ', '')),
          backgroundColor: AppColors.danger,
        ),
      );
    } finally {
      if (mounted) setState(() => _verifyingOtp = false);
    }
  }

  Future<void> _handover() async {
    final orderId = parseSafeInt(_ord['id']) ?? 0;
    if (orderId <= 0) return;
    if (_ord['otp_verified_at'] == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content:
              Text('Please verify the Delivery Partner\'s 4-digit OTP first.'),
          backgroundColor: AppColors.warning,
        ),
      );
      return;
    }
    setState(() => _busyAction = true);
    try {
      final res = await PartnerApiService.handoverStoreOrder(orderId);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
              'Payment Received! ₹${res['storeCredited']} credited to your Store wallet.'),
          backgroundColor: const Color(0xFF059669),
        ),
      );
      await widget.onReloadHub();
      await _refresh();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(e.toString().replaceFirst('Exception: ', '')),
          backgroundColor: AppColors.danger,
        ),
      );
    } finally {
      if (mounted) setState(() => _busyAction = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final orderId = parseSafeInt(_ord['id']) ?? 0;
    final status = (_ord['status'] ?? '').toString();
    final stLower = status.toLowerCase();
    final items = StoreOrderAlarmDialog.parseItemsJson(_ord['items_json']);
    final isPending = stLower == 'pending_store_acceptance';
    final isPacked = _ord['packed_at'] != null || stLower == 'packed';
    final dpName = _ord['delivery_partner_name']?.toString().trim() ?? '';
    final dpPhone = _ord['delivery_partner_phone']?.toString().trim() ?? '';
    final hasDp = (_ord['delivery_partner_id'] ?? '').toString().isNotEmpty;
    final reachedStore = _ord['reached_store_at'] != null;
    final otpVerified = _ord['otp_verified_at'] != null;
    final isCompletedSuccess = stLower == 'handed_over' ||
        stLower == 'picked_up' ||
        stLower == 'delivered';
    final isActivePrep = !isCompletedSuccess &&
        (stLower == 'accepted_packing' ||
            stLower == 'packed' ||
            stLower == 'delivery_reached_store' ||
            stLower == 'otp_verified');
    final isPendingHandover =
        !isCompletedSuccess && isPacked && (reachedStore || hasDp);

    final Color bg;
    final Color border;
    final Color badgeBg;
    final Color badgeText;
    final String badgeLabel;
    if (isCompletedSuccess) {
      bg = const Color(0xFFECFDF5);
      border = const Color(0xFF059669);
      badgeBg = const Color(0xFFD1FAE5);
      badgeText = const Color(0xFF065F46);
      badgeLabel = 'HANDED OVER / DELIVERED';
    } else if (isPending) {
      bg = const Color(0xFFFFFBEB);
      border = const Color(0xFFF59E0B);
      badgeBg = const Color(0xFFFEF3C7);
      badgeText = const Color(0xFF92400E);
      badgeLabel = 'INCOMING • 120s';
    } else if (stLower == 'accepted_packing' && !isPacked) {
      bg = const Color(0xFFEFF6FF);
      border = const Color(0xFF2563EB);
      badgeBg = const Color(0xFFDBEAFE);
      badgeText = const Color(0xFF1D4ED8);
      badgeLabel = 'ACCEPTED • PACKING';
    } else if (isPendingHandover) {
      bg = const Color(0xFFECFEFF);
      border = const Color(0xFF0891B2);
      badgeBg = const Color(0xFFCFFAFE);
      badgeText = const Color(0xFF0E7490);
      badgeLabel = 'PENDING HANDOVER';
    } else if (isPacked) {
      bg = const Color(0xFFF5F3FF);
      border = const Color(0xFF7C3AED);
      badgeBg = const Color(0xFFEDE9FE);
      badgeText = const Color(0xFF6D28D9);
      badgeLabel = 'PACKED • READY';
    } else if (stLower == 'handed_over' ||
        stLower == 'picked_up' ||
        stLower == 'delivered') {
      bg = const Color(0xFFECFDF5);
      border = const Color(0xFF059669);
      badgeBg = const Color(0xFFD1FAE5);
      badgeText = const Color(0xFF065F46);
      badgeLabel = 'HANDED OVER / DELIVERED';
    } else {
      bg = const Color(0xFFFEF2F2);
      border = const Color(0xFFDC2626);
      badgeBg = const Color(0xFFFEE2E2);
      badgeText = const Color(0xFF991B1B);
      badgeLabel = stLower.isEmpty
          ? 'CANCELLED'
          : stLower.replaceAll('_', ' ').toUpperCase();
    }

    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      appBar: AppBar(
        title: Text('Order #$orderId'),
        backgroundColor: Colors.white,
        foregroundColor: const Color(0xFF0F172A),
        elevation: 0,
      ),
      body: RefreshIndicator(
        onRefresh: _refresh,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: bg,
                borderRadius: BorderRadius.circular(18),
                border: Border.all(color: border, width: 1.5),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        '#ORD-$orderId',
                        style: const TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w900,
                          color: Color(0xFF0F172A),
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 10, vertical: 5),
                        decoration: BoxDecoration(
                          color: badgeBg,
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: Text(
                          badgeLabel,
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w800,
                            color: badgeText,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text(
                        'Store Payout',
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w600,
                          color: Color(0xFF475569),
                        ),
                      ),
                      Row(
                        children: [
                          Text(
                            '₹${_ord['items_total']}',
                            style: const TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.w900,
                              color: Color(0xFF0F172A),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 9, vertical: 3),
                            decoration: BoxDecoration(
                              color: const Color(0xFFD1FAE5),
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: const Text(
                              'Prepaid',
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w800,
                                color: Color(0xFF065F46),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),
            if (isActivePrep) ...[
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: hasDp
                      ? const Color(0xFFF0FDF4)
                      : const Color(0xFFFEFCE8),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(
                    color: hasDp
                        ? const Color(0xFFBBF7D0)
                        : const Color(0xFFFDE68A),
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      hasDp
                          ? 'Delivery Partner: ${dpName.isNotEmpty ? dpName : "Assigned"}${dpPhone.isNotEmpty ? " ($dpPhone)" : ""}'
                          : 'Assigning a Delivery Partner nearby...',
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w800,
                        color: hasDp
                            ? const Color(0xFF166534)
                            : const Color(0xFF92400E),
                      ),
                    ),
                    if (reachedStore)
                      const Padding(
                        padding: EdgeInsets.only(top: 4),
                        child: Text(
                          '• Delivery Partner reached your store',
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                            color: Color(0xFF1D4ED8),
                          ),
                        ),
                      ),
                    if (otpVerified)
                      const Padding(
                        padding: EdgeInsets.only(top: 4),
                        child: Text(
                          '✓ Pickup OTP Verified — Ready for Handover!',
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w800,
                            color: Color(0xFF15803D),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 14),
              if (!otpVerified)
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: const Color(0xFFEFF6FF),
                    borderRadius: BorderRadius.circular(16),
                    border:
                        Border.all(color: const Color(0xFF3B82F6), width: 1.3),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Verify Delivery Partner OTP',
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w800,
                          color: Color(0xFF1E3A8A),
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        hasDp
                            ? 'Ask the Delivery Partner for their 4-digit Pickup OTP to unlock Handover.'
                            : 'Waiting for a Delivery Partner to accept this order.',
                        style: const TextStyle(
                          fontSize: 12,
                          color: Color(0xFF475569),
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                      if (hasDp) ...[
                        const SizedBox(height: 10),
                        Row(
                          children: [
                            Expanded(
                              child: TextField(
                                controller: _otpCtrl,
                                keyboardType: TextInputType.number,
                                maxLength: 4,
                                decoration: InputDecoration(
                                  hintText: 'Enter 4-digit OTP',
                                  counterText: '',
                                  isDense: true,
                                  filled: true,
                                  fillColor: Colors.white,
                                  contentPadding: const EdgeInsets.symmetric(
                                      horizontal: 12, vertical: 12),
                                  border: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(10),
                                    borderSide: const BorderSide(
                                        color: Color(0xFF93C5FD)),
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            ElevatedButton(
                              onPressed: _verifyingOtp ? null : _verifyOtp,
                              style: ElevatedButton.styleFrom(
                                minimumSize: const Size(0, 44),
                                backgroundColor: const Color(0xFF2563EB),
                                foregroundColor: Colors.white,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(10),
                                ),
                              ),
                              child: _verifyingOtp
                                  ? const SizedBox(
                                      width: 16,
                                      height: 16,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                        color: Colors.white,
                                      ),
                                    )
                                  : const Text(
                                      'Verify OTP',
                                      style: TextStyle(
                                          fontWeight: FontWeight.w800),
                                    ),
                            ),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
              const SizedBox(height: 14),
            ],
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: const Color(0xFFE2E8F0)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Order Items (${items.length})',
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w900,
                      color: Color(0xFF0F172A),
                    ),
                  ),
                  const SizedBox(height: 10),
                  if (items.isEmpty)
                    const Text(
                      'No item details available.',
                      style: TextStyle(color: Color(0xFF64748B)),
                    )
                  else
                    ...items.map((it) => Padding(
                          padding: const EdgeInsets.only(bottom: 10),
                          child: Row(
                            children: [
                              StoreProductThumbnail(
                                storeCategory: widget.storeCategory,
                                item: it,
                                size: 38,
                                borderRadius: 10,
                              ),
                              const SizedBox(width: 10),
                              Text(
                                '${it['quantity'] ?? 1}x',
                                style: const TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w900,
                                  color: Color(0xFF0F172A),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  '${it['name'] ?? ''} ${(it['unit'] ?? '').toString()}'
                                      .trim(),
                                  style: const TextStyle(
                                    fontSize: 14,
                                    fontWeight: FontWeight.w600,
                                    color: Color(0xFF1E293B),
                                  ),
                                ),
                              ),
                              if (it['price'] != null)
                                Text(
                                  '₹${it['price']}',
                                  style: const TextStyle(
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.w800,
                                    color: Color(0xFF0F172A),
                                  ),
                                ),
                            ],
                          ),
                        )),
                ],
              ),
            ),
            if ((_ord['drop_location_address'] ?? '').toString().isNotEmpty) ...[
              const SizedBox(height: 14),
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: const Color(0xFFE2E8F0)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Drop Location',
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w900,
                        color: Color(0xFF0F172A),
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      '${_ord['drop_location_address']}',
                      style: const TextStyle(
                        fontSize: 13,
                        color: Color(0xFF475569),
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ],
                ),
              ),
            ],
            if (isPending) ...[
              const SizedBox(height: 18),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: _busyAction ? null : () => _respond('reject'),
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size(0, 46),
                        foregroundColor: const Color(0xFFDC2626),
                        side: const BorderSide(color: Color(0xFFDC2626)),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                      ),
                      child: const Text(
                        'Reject',
                        style: TextStyle(
                            fontWeight: FontWeight.w800, fontSize: 14.5),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: ElevatedButton(
                      onPressed: _busyAction ? null : () => _respond('accept'),
                      style: ElevatedButton.styleFrom(
                        minimumSize: const Size(0, 46),
                        backgroundColor: const Color(0xFF0F7B43),
                        foregroundColor: Colors.white,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                      ),
                      child: const Text(
                        'Accept & Pack',
                        style: TextStyle(
                            fontWeight: FontWeight.w800, fontSize: 14.5),
                      ),
                    ),
                  ),
                ],
              ),
            ] else if (isActivePrep) ...[
              const SizedBox(height: 18),
              Row(
                children: [
                  Expanded(
                    child: isPacked
                        ? OutlinedButton.icon(
                            onPressed: null,
                            style: OutlinedButton.styleFrom(
                              minimumSize: const Size(0, 46),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(14),
                              ),
                            ),
                            icon: const Icon(Icons.inventory_2_rounded,
                                size: 18, color: Color(0xFF15803D)),
                            label: const Text(
                              'Packed ✓',
                              style: TextStyle(color: Color(0xFF15803D)),
                            ),
                          )
                        : ElevatedButton.icon(
                            onPressed: _busyAction ? null : _markPacked,
                            icon: const Icon(Icons.inventory_2_outlined,
                                size: 18),
                            label: const Text('Mark as Packed'),
                            style: ElevatedButton.styleFrom(
                              minimumSize: const Size(0, 46),
                              backgroundColor: const Color(0xFF2563EB),
                              foregroundColor: Colors.white,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(14),
                              ),
                            ),
                          ),
                  ),
                  if (otpVerified) ...[
                    const SizedBox(width: 10),
                    Expanded(
                      child: ElevatedButton.icon(
                        onPressed:
                            (!_busyAction && hasDp) ? _handover : null,
                        icon: const Icon(Icons.handshake_rounded, size: 18),
                        label: const Text('Handover'),
                        style: ElevatedButton.styleFrom(
                          minimumSize: const Size(0, 46),
                          backgroundColor: const Color(0xFF059669),
                          foregroundColor: Colors.white,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                          ),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}
