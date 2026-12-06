import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import 'package:razorpay_flutter/razorpay_flutter.dart';
import '../../core/services/partner_api_service.dart';
import '../../providers/auth_provider.dart';
import '../../theme/app_theme.dart';

/// Poster flow for ordering from verified Partner Stores strictly within 5 km:
/// 1. Enter delivery address & detect GPS
/// 2. Browse Partner-only stores within 5 km (sorted by reliability rank)
/// 3. Pick items from store catalog -> Server Quote -> Prepaid Razorpay / Wallet Checkout
class PartnerStoreOrderScreen extends StatefulWidget {
  final String category;
  const PartnerStoreOrderScreen({super.key, this.category = 'grocery'});

  @override
  State<PartnerStoreOrderScreen> createState() =>
      _PartnerStoreOrderScreenState();
}

class _PartnerStoreOrderScreenState extends State<PartnerStoreOrderScreen> {
  final _addressCtrl = TextEditingController();
  late final Razorpay _razorpay;

  double? _dropLat;
  double? _dropLng;
  bool _loadingStores = false;
  List<Map<String, dynamic>> _stores = [];
  Map<String, dynamic>? _selectedStore;

  bool _loadingCatalog = false;
  List<Map<String, dynamic>> _catalog = [];
  final Map<int, int> _cartQty = {};
  Map<String, dynamic>? _quote;
  bool _quoting = false;
  bool _checkingOut = false;

  @override
  void initState() {
    super.initState();
    _razorpay = Razorpay();
    _razorpay.on(Razorpay.EVENT_PAYMENT_SUCCESS, _onRazorpaySuccess);
    _razorpay.on(Razorpay.EVENT_PAYMENT_ERROR, _onRazorpayError);
    _detectGpsAndLoadStores();
  }

  @override
  void dispose() {
    _razorpay.clear();
    _addressCtrl.dispose();
    super.dispose();
  }

  Future<void> _detectGpsAndLoadStores() async {
    setState(() => _loadingStores = true);
    try {
      final pos = await Geolocator.getCurrentPosition();
      _dropLat = pos.latitude;
      _dropLng = pos.longitude;
      if (_addressCtrl.text.trim().isEmpty) {
        _addressCtrl.text =
            'Current GPS (${pos.latitude.toStringAsFixed(4)}, ${pos.longitude.toStringAsFixed(4)})';
      }
      await _fetchNearbyStores();
    } catch (_) {
      _dropLat = 18.5204;
      _dropLng = 73.8567;
      if (_addressCtrl.text.trim().isEmpty) {
        _addressCtrl.text = 'Delivery Location (18.5204, 73.8567)';
      }
      await _fetchNearbyStores();
    }
  }

  Future<void> _fetchNearbyStores() async {
    if (_dropLat == null || _dropLng == null) return;
    setState(() => _loadingStores = true);
    try {
      final stores = await PartnerApiService.getNearbyPartnerStores(
        lat: _dropLat!,
        lng: _dropLng!,
        category: widget.category,
      );
      if (!mounted) return;
      setState(() {
        _stores = stores;
        _loadingStores = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _loadingStores = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.toString()), backgroundColor: AppColors.danger),
      );
    }
  }

  Future<void> _selectStore(Map<String, dynamic> store) async {
    setState(() {
      _selectedStore = store;
      _loadingCatalog = true;
      _cartQty.clear();
      _quote = null;
    });
    try {
      final res = await PartnerApiService.getPosterStoreCatalog(store['id'] as int);
      if (!mounted) return;
      setState(() {
        _catalog = ((res['products'] as List?) ?? const [])
            .map((e) => Map<String, dynamic>.from(e as Map))
            .toList();
        _loadingCatalog = false;
      });
    } catch (e) {
      if (mounted) setState(() => _loadingCatalog = false);
    }
  }

  List<Map<String, dynamic>> get _cartPayload => _cartQty.entries
      .where((e) => e.value > 0)
      .map((e) => {'productId': e.key, 'quantity': e.value})
      .toList();

  Future<void> _refreshQuote() async {
    if (_selectedStore == null || _cartPayload.isEmpty) {
      setState(() => _quote = null);
      return;
    }
    setState(() => _quoting = true);
    try {
      final res = await PartnerApiService.quoteStoreOrder(
        storeId: _selectedStore!['id'] as int,
        items: _cartPayload,
        dropLat: _dropLat!,
        dropLng: _dropLng!,
      );
      if (!mounted) return;
      setState(() {
        _quote = Map<String, dynamic>.from(res['quote'] as Map);
        _quoting = false;
      });
    } catch (e) {
      if (mounted) setState(() => _quoting = false);
    }
  }

  Future<void> _payWithWallet() async {
    if (_selectedStore == null || _quote == null || _checkingOut) return;
    setState(() => _checkingOut = true);
    try {
      final res = await PartnerApiService.checkoutStoreOrder(
        storeId: _selectedStore!['id'] as int,
        items: _cartPayload,
        dropLat: _dropLat!,
        dropLng: _dropLng!,
        dropAddress: _addressCtrl.text.trim(),
        paymentMethod: 'wallet',
      );
      if (!mounted) return;
      setState(() => _checkingOut = false);
      _showOrderPlacedDialog(res['taskId']);
    } catch (e) {
      if (!mounted) return;
      setState(() => _checkingOut = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.toString()), backgroundColor: AppColors.danger),
      );
    }
  }

  Future<void> _payWithRazorpay() async {
    if (_selectedStore == null || _quote == null || _checkingOut) return;
    setState(() => _checkingOut = true);
    try {
      final orderRes = await PartnerApiService.createStoreRazorpayOrder(
        storeId: _selectedStore!['id'] as int,
        items: _cartPayload,
        dropLat: _dropLat!,
        dropLng: _dropLng!,
      );
      if (!mounted) return;
      final user = context.read<AuthProvider>().user;
      _razorpay.open({
        'key': orderRes['razorpayKeyId'],
        'amount': orderRes['amountPaise'],
        'order_id': orderRes['razorpayOrderId'],
        'name': 'Workmate4u',
        'description': 'Prepaid Partner Store Order',
        'prefill': {
          'email': user?.email ?? '',
          'contact': user?.phone ?? '',
        },
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _checkingOut = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.toString()), backgroundColor: AppColors.danger),
      );
    }
  }

  Future<void> _onRazorpaySuccess(PaymentSuccessResponse resp) async {
    try {
      final res = await PartnerApiService.checkoutStoreOrder(
        storeId: _selectedStore!['id'] as int,
        items: _cartPayload,
        dropLat: _dropLat!,
        dropLng: _dropLng!,
        dropAddress: _addressCtrl.text.trim(),
        paymentMethod: 'razorpay',
        razorpayOrderId: resp.orderId,
        razorpayPaymentId: resp.paymentId,
        razorpaySignature: resp.signature,
      );
      if (!mounted) return;
      setState(() => _checkingOut = false);
      _showOrderPlacedDialog(res['taskId']);
    } catch (e) {
      if (!mounted) return;
      setState(() => _checkingOut = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.toString()), backgroundColor: AppColors.danger),
      );
    }
  }

  void _onRazorpayError(PaymentFailureResponse resp) {
    if (!mounted) return;
    setState(() => _checkingOut = false);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(resp.message ?? 'Payment cancelled'),
        backgroundColor: AppColors.danger,
      ),
    );
  }

  void _showOrderPlacedDialog(dynamic taskId) {
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        title: const Text('Prepaid Order Sent to Store!'),
        content: const Text(
          'Your payment is safely held in Workmate4u escrow. The Partner Store has 120 seconds to accept & start packing before a Bike Delivery Partner picks it up.',
        ),
        actions: [
          ElevatedButton(
            onPressed: () {
              Navigator.pop(ctx);
              if (taskId != null) {
                context.go('/poster-task-in-progress/$taskId');
              } else {
                context.go('/my-tasks');
              }
            },
            child: const Text('Track Order'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(
          _selectedStore == null
              ? 'Partner Stores (Within 5 km)'
              : _selectedStore!['store_name'].toString(),
        ),
        leading: _selectedStore != null
            ? IconButton(
                icon: const Icon(Icons.arrow_back),
                onPressed: () => setState(() {
                  _selectedStore = null;
                  _quote = null;
                  _cartQty.clear();
                }),
              )
            : null,
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
            child: TextField(
              controller: _addressCtrl,
              decoration: InputDecoration(
                labelText: 'Delivery Address (Strictly 5 km Partner Stores)',
                suffixIcon: IconButton(
                  icon: const Icon(Icons.my_location),
                  onPressed: _detectGpsAndLoadStores,
                ),
              ),
            ),
          ),
          Expanded(
            child: _selectedStore == null ? _buildStoreList() : _buildCatalog(),
          ),
          if (_selectedStore != null && _quote != null) _buildCheckoutBar(),
        ],
      ),
    );
  }

  Widget _buildStoreList() {
    if (_loadingStores) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_stores.isEmpty) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(24),
          child: Text(
            'No verified Partner Stores found within 5 km of your delivery location yet.',
            textAlign: TextAlign.center,
            style: TextStyle(color: Color(0xFF64748B)),
          ),
        ),
      );
    }
    return ListView.builder(
      padding: const EdgeInsets.all(16),
      itemCount: _stores.length,
      itemBuilder: (_, i) {
        final s = _stores[i];
        return Card(
          margin: const EdgeInsets.only(bottom: 12),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          child: ListTile(
            leading: const CircleAvatar(
              backgroundColor: Color(0xFFDBEAFE),
              child: Icon(Icons.storefront_rounded, color: AppColors.primary),
            ),
            title: Text(
              s['store_name'].toString(),
              style: const TextStyle(fontWeight: FontWeight.w800),
            ),
            subtitle: Text(
              '${s['distanceKm']} km away • Reliability ${s['reliability_score']}/100 • ★ ${s['rating']}',
            ),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => _selectStore(s),
          ),
        );
      },
    );
  }

  Widget _buildCatalog() {
    if (_loadingCatalog) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_catalog.isEmpty) {
      return const Center(child: Text('This store has not listed items yet.'));
    }
    return ListView.builder(
      padding: const EdgeInsets.all(16),
      itemCount: _catalog.length,
      itemBuilder: (_, i) {
        final p = _catalog[i];
        final pid = p['id'] as int;
        final qty = _cartQty[pid] ?? 0;
        return Card(
          margin: const EdgeInsets.only(bottom: 10),
          child: ListTile(
            title: Text(p['name'].toString(), style: const TextStyle(fontWeight: FontWeight.w700)),
            subtitle: Text('${p['unit']} • ₹${p['price']}'),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (qty > 0)
                  IconButton(
                    icon: const Icon(Icons.remove_circle_outline),
                    onPressed: () {
                      setState(() {
                        if (qty <= 1) {
                          _cartQty.remove(pid);
                        } else {
                          _cartQty[pid] = qty - 1;
                        }
                      });
                      _refreshQuote();
                    },
                  ),
                if (qty > 0) Text('$qty', style: const TextStyle(fontWeight: FontWeight.w800)),
                IconButton(
                  icon: const Icon(Icons.add_circle_outline, color: AppColors.primary),
                  onPressed: () {
                    setState(() => _cartQty[pid] = qty + 1);
                    _refreshQuote();
                  },
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildCheckoutBar() {
    final q = _quote!;
    return SafeArea(
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: const BoxDecoration(
          color: Colors.white,
          boxShadow: [BoxShadow(color: Colors.black12, blurRadius: 10)],
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text('Items: ₹${q['itemsAmount']}  •  Delivery: ₹${q['deliveryFee']}  •  Fee: ₹${q['posterPlatformFee']}'),
                if (_quoting) const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2)),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: _checkingOut ? null : _payWithWallet,
                    child: Text('Wallet (₹${q['totalPaid']})'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  flex: 2,
                  child: ElevatedButton(
                    onPressed: _checkingOut ? null : _payWithRazorpay,
                    child: Text('Pay ₹${q['totalPaid']} (Razorpay)'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
