import 'dart:async';
import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import 'package:razorpay_flutter/razorpay_flutter.dart';
import 'package:socket_io_client/socket_io_client.dart' as io;
import '../../core/services/partner_api_service.dart';
import '../../providers/auth_provider.dart';
import '../../services/api_service.dart';
import '../../theme/app_theme.dart';
import '../partner/onboarding/partner_onboarding_helpers.dart';

/// Poster flow for ordering from verified Partner Stores:
/// 1. Enter delivery address & detect GPS
/// 2. Browse Partner-only stores (sorted by reliability rank)
/// 3. Pick items from live store catalog (synced in real time with Store Owner edits)
class PartnerStoreOrderScreen extends StatefulWidget {
  final String category;
  final Map<String, dynamic>? initialStore;
  final String? initialDropAddress;
  final double? initialDropLat;
  final double? initialDropLng;

  const PartnerStoreOrderScreen({
    super.key,
    this.category = 'grocery',
    this.initialStore,
    this.initialDropAddress,
    this.initialDropLat,
    this.initialDropLng,
  });

  /// Open live catalog directly for a selected verified Partner Store.
  static Future<void> openForStore(
    BuildContext context, {
    required Map<String, dynamic> store,
    String? dropAddress,
    double? dropLat,
    double? dropLng,
    String? category,
  }) {
    return Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => PartnerStoreOrderScreen(
          category: category ?? store['category']?.toString() ?? 'grocery',
          initialStore: store,
          initialDropAddress: dropAddress,
          initialDropLat: dropLat,
          initialDropLng: dropLng,
        ),
      ),
    );
  }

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
  String _catalogSearch = '';
  String _selectedCatalogCategory = 'All';
  final Map<int, int> _cartQty = {};
  Map<String, dynamic>? _quote;
  bool _quoting = false;
  bool _checkingOut = false;
  io.Socket? _catalogSocket;
  Timer? _catalogPollTimer;

  @override
  void initState() {
    super.initState();
    _razorpay = Razorpay();
    _razorpay.on(Razorpay.EVENT_PAYMENT_SUCCESS, _onRazorpaySuccess);
    _razorpay.on(Razorpay.EVENT_PAYMENT_ERROR, _onRazorpayError);

    if (widget.initialDropAddress != null &&
        widget.initialDropAddress!.trim().isNotEmpty) {
      _addressCtrl.text = widget.initialDropAddress!.trim();
    }
    _dropLat = widget.initialDropLat;
    _dropLng = widget.initialDropLng;

    if (widget.initialStore != null) {
      _selectStore(widget.initialStore!);
      if (_dropLat == null || _dropLng == null) {
        _detectGpsOnly();
      }
    } else {
      _detectGpsAndLoadStores();
    }

    _catalogPollTimer = Timer.periodic(const Duration(seconds: 6), (_) {
      if (mounted && _selectedStore != null) {
        _refreshCatalogSilently();
      }
    });
  }

  @override
  void dispose() {
    _catalogPollTimer?.cancel();
    _catalogSocket?.dispose();
    _razorpay.clear();
    _addressCtrl.dispose();
    super.dispose();
  }

  Future<void> _detectGpsOnly() async {
    try {
      final pos = await Geolocator.getCurrentPosition();
      if (!mounted) return;
      setState(() {
        _dropLat ??= pos.latitude;
        _dropLng ??= pos.longitude;
        if (_addressCtrl.text.trim().isEmpty) {
          _addressCtrl.text =
              'Current GPS (${pos.latitude.toStringAsFixed(4)}, ${pos.longitude.toStringAsFixed(4)})';
        }
      });
    } catch (_) {
      _dropLat ??= 18.5204;
      _dropLng ??= 73.8567;
    }
  }

  void _connectStoreCatalogSocket(int storeId) {
    _catalogSocket?.dispose();
    try {
      final baseOrigin = ApiService.baseUrl.replaceAll(RegExp(r'/api$'), '');
      final socket = io.io(
        baseOrigin,
        io.OptionBuilder()
            .setTransports(['websocket', 'polling'])
            .disableAutoConnect()
            .build(),
      );
      socket.onConnect((_) {
        socket.emit('join_store', {'storeId': storeId});
      });
      socket.on('store_catalog_updated', (data) {
        if (!mounted || _selectedStore == null) return;
        _refreshCatalogSilently();
      });
      socket.connect();
      _catalogSocket = socket;
    } catch (_) {}
  }

  Future<void> _refreshCatalogSilently() async {
    final st = _selectedStore;
    if (st == null) return;
    final storeId = parseSafeInt(st['id']) ?? 0;
    if (storeId <= 0) return;
    try {
      final res = await PartnerApiService.getPosterStoreCatalog(storeId);
      if (!mounted || _selectedStore == null) return;
      final products = ((res['products'] as List?) ?? const [])
          .map((e) => Map<String, dynamic>.from(e as Map))
          .toList();
      final updatedStore = res['store'] is Map
          ? Map<String, dynamic>.from(res['store'] as Map)
          : st;
      // Remove out-of-stock items from active cart if owner disabled stock
      for (final p in products) {
        if (p['in_stock'] == false) {
          final pid = parseSafeInt(p['id']);
          if (pid != null) _cartQty.remove(pid);
        }
      }
      setState(() {
        _selectedStore = {...st, ...updatedStore};
        _catalog = products;
      });
      if (_cartPayload.isNotEmpty) {
        _refreshQuote();
      }
    } catch (_) {}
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
    final storeId = parseSafeInt(store['id']) ?? 0;
    setState(() {
      _selectedStore = store;
      _loadingCatalog = true;
      _cartQty.clear();
      _quote = null;
      _catalogSearch = '';
      _selectedCatalogCategory = 'All';
    });
    _connectStoreCatalogSocket(storeId);
    try {
      final res = await PartnerApiService.getPosterStoreCatalog(storeId);
      if (!mounted) return;
      final updatedStore = res['store'] is Map
          ? Map<String, dynamic>.from(res['store'] as Map)
          : store;
      setState(() {
        _selectedStore = {...store, ...updatedStore};
        _catalog = ((res['products'] as List?) ?? const [])
            .map((e) => Map<String, dynamic>.from(e as Map))
            .toList();
        _loadingCatalog = false;
      });
    } catch (e) {
      if (mounted) setState(() => _loadingCatalog = false);
    }
  }

  void _setQty(int pid, int nextQty) {
    setState(() {
      if (nextQty <= 0) {
        _cartQty.remove(pid);
      } else {
        _cartQty[pid] = nextQty;
      }
    });
    _refreshQuote();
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
        storeId: parseSafeInt(_selectedStore!['id']) ?? 0,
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
        storeId: parseSafeInt(_selectedStore!['id']) ?? 0,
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
        storeId: parseSafeInt(_selectedStore!['id']) ?? 0,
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
        storeId: parseSafeInt(_selectedStore!['id']) ?? 0,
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
    final openedDirectly = widget.initialStore != null;
    return Scaffold(
      appBar: AppBar(
        title: Text(
          _selectedStore == null
              ? 'Partner Stores'
              : _selectedStore!['store_name'].toString(),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        leading: _selectedStore != null && !openedDirectly
            ? IconButton(
                icon: const Icon(Icons.arrow_back),
                onPressed: () {
                  _catalogSocket?.dispose();
                  _catalogSocket = null;
                  setState(() {
                    _selectedStore = null;
                    _quote = null;
                    _cartQty.clear();
                  });
                },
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
                labelText: 'Delivery Address',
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
        final isTopRanked = i == 0;
        final catLabel =
            formatPartnerSubcategoryLabel(s['category']?.toString());
        final rel = (parseSafeDouble(s['reliability_score']) ?? 90.0).round();
        final rat = parseSafeDouble(s['rating']) ?? 4.8;
        final distKm = parseSafeDouble(s['distanceKm']) ?? 1.2;
        return Card(
          margin: const EdgeInsets.only(bottom: 12),
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          child: InkWell(
            borderRadius: BorderRadius.circular(16),
            onTap: () => _selectStore(s),
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Row(
                children: [
                  Container(
                    width: 48,
                    height: 48,
                    decoration: BoxDecoration(
                      color: const Color(0xFFDBEAFE),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: const Icon(Icons.storefront_rounded,
                        color: AppColors.primary, size: 26),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Flexible(
                              child: Text(
                                s['store_name'].toString(),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                    fontWeight: FontWeight.w800, fontSize: 15),
                              ),
                            ),
                            if (isTopRanked) ...[
                              const SizedBox(width: 6),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 6, vertical: 2),
                                decoration: BoxDecoration(
                                  color: const Color(0xFFFEF3C7),
                                  borderRadius: BorderRadius.circular(6),
                                ),
                                child: const Text(
                                  '#1 Top Ranked',
                                  style: TextStyle(
                                      fontSize: 10,
                                      fontWeight: FontWeight.w800,
                                      color: Color(0xFF92400E)),
                                ),
                              ),
                            ],
                          ],
                        ),
                        const SizedBox(height: 3),
                        Text(
                          '$catLabel • ${distKm.toStringAsFixed(1)} km away',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              fontSize: 12,
                              color: Color(0xFF475569),
                              fontWeight: FontWeight.w600),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '★ ${rat.toStringAsFixed(1)} • Reliability $rel/100 • Tap to view catalog',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              fontSize: 11.5, color: Color(0xFF2563EB)),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 6),
                  const Icon(Icons.chevron_right_rounded,
                      color: Color(0xFF64748B)),
                ],
              ),
            ),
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

    final storeCategory =
        _selectedStore?['category']?.toString() ?? widget.category;
    final storeName =
        _selectedStore?['store_name']?.toString() ?? 'Partner Store';

    final categories = <String>{'All'};
    for (final p in _catalog) {
      categories.add(storeProductCategoryLabel(p, storeCategory));
    }
    final activeCat = categories.contains(_selectedCatalogCategory)
        ? _selectedCatalogCategory
        : 'All';

    final query = _catalogSearch.trim().toLowerCase();
    final filtered = _catalog.where((p) {
      final matchesCat = activeCat == 'All' ||
          storeProductCategoryLabel(p, storeCategory) == activeCat;
      final matchesQuery = query.isEmpty ||
          p['name'].toString().toLowerCase().contains(query) ||
          (p['unit'] ?? '').toString().toLowerCase().contains(query);
      return matchesCat && matchesQuery;
    }).toList();

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 6),
          child: TextField(
            onChanged: (v) => setState(() => _catalogSearch = v),
            decoration: InputDecoration(
              hintText: 'Search items in $storeName...',
              prefixIcon: const Icon(Icons.search_rounded, size: 20),
              filled: true,
              fillColor: Colors.white,
              isDense: true,
              contentPadding: const EdgeInsets.symmetric(vertical: 11),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
              ),
            ),
          ),
        ),
        if (categories.length > 2)
          SizedBox(
            height: 40,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              children: categories.map((cat) {
                final selected = cat == activeCat;
                return Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: ChoiceChip(
                    label: Text(
                      cat,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color:
                            selected ? Colors.white : const Color(0xFF1E293B),
                      ),
                    ),
                    selected: selected,
                    selectedColor: AppColors.primary,
                    backgroundColor: Colors.white,
                    onSelected: (_) =>
                        setState(() => _selectedCatalogCategory = cat),
                  ),
                );
              }).toList(),
            ),
          ),
        Expanded(
          child: filtered.isEmpty
              ? const Center(
                  child: Text(
                    'No matching items found in this store.',
                    style: TextStyle(color: Color(0xFF64748B)),
                  ),
                )
              : RefreshIndicator(
                  onRefresh: _refreshCatalogSilently,
                  child: GridView.builder(
                    padding: const EdgeInsets.fromLTRB(16, 10, 16, 18),
                    gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: 2,
                      mainAxisSpacing: 10,
                      crossAxisSpacing: 10,
                      childAspectRatio: 0.76,
                    ),
                    itemCount: filtered.length,
                    itemBuilder: (_, i) {
                      final p = filtered[i];
                      final pid = parseSafeInt(p['id']) ?? i;
                      final qty = _cartQty[pid] ?? 0;
                      final inStock = p['in_stock'] != false;
                    return Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(
                          color: qty > 0
                              ? AppColors.primary
                              : const Color(0xFFE2E8F0),
                          width: qty > 0 ? 1.6 : 1.0,
                        ),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Center(
                            child: StoreProductThumbnail(
                              storeCategory: storeCategory,
                              item: p,
                              size: 74,
                              borderRadius: 12,
                            ),
                          ),
                          const SizedBox(height: 8),
                          Text(
                            p['name'].toString(),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w800,
                              color: Color(0xFF0F172A),
                              height: 1.2,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '${p['unit'] ?? '1 pc'}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 11,
                              color: Color(0xFF64748B),
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const Spacer(),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text(
                                '₹${p['price']}',
                                style: const TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w900,
                                  color: Color(0xFF0F172A),
                                ),
                              ),
                              if (!inStock)
                                const Text(
                                  'Out',
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w700,
                                    color: Color(0xFFB91C1C),
                                  ),
                                )
                              else if (qty == 0)
                                InkWell(
                                  onTap: () => _setQty(pid, 1),
                                  borderRadius: BorderRadius.circular(8),
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 10, vertical: 5),
                                    decoration: BoxDecoration(
                                      color: AppColors.primary,
                                      borderRadius: BorderRadius.circular(8),
                                    ),
                                    child: const Text(
                                      '+ ADD',
                                      style: TextStyle(
                                        color: Colors.white,
                                        fontSize: 11,
                                        fontWeight: FontWeight.w800,
                                      ),
                                    ),
                                  ),
                                )
                              else
                                Container(
                                  decoration: BoxDecoration(
                                    color: const Color(0xFFEFF6FF),
                                    borderRadius: BorderRadius.circular(8),
                                    border:
                                        Border.all(color: AppColors.primary),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      InkWell(
                                        onTap: () => _setQty(pid, qty - 1),
                                        child: const Padding(
                                          padding: EdgeInsets.symmetric(
                                              horizontal: 6, vertical: 4),
                                          child: Icon(Icons.remove,
                                              size: 14,
                                              color: AppColors.primary),
                                        ),
                                      ),
                                      Text(
                                        '$qty',
                                        style: const TextStyle(
                                          fontSize: 12,
                                          fontWeight: FontWeight.w800,
                                          color: AppColors.primary,
                                        ),
                                      ),
                                      InkWell(
                                        onTap: () => _setQty(pid, qty + 1),
                                        child: const Padding(
                                          padding: EdgeInsets.symmetric(
                                              horizontal: 6, vertical: 4),
                                          child: Icon(Icons.add,
                                              size: 14,
                                              color: AppColors.primary),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                            ],
                          ),
                        ],
                      ),
                    );
                  },
                ),
              ),
        ),
      ],
    );
  }

  Widget _buildCheckoutBar() {
    final q = _quote!;
    return SafeArea(
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: const BoxDecoration(
          color: Colors.white,
          boxShadow: [BoxShadow(color: Colors.black12, blurRadius: 10)],
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Items: ₹${q['itemsAmount']} • Delivery: ₹${q['deliveryFee']} • Fee: ₹${q['posterPlatformFee']}',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontSize: 12, fontWeight: FontWeight.w600),
                  ),
                ),
                if (_quoting)
                  const Padding(
                    padding: EdgeInsets.only(left: 8),
                    child: SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(strokeWidth: 2)),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: _checkingOut ? null : _payWithWallet,
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text('Wallet (₹${q['totalPaid']})', maxLines: 1),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  flex: 2,
                  child: ElevatedButton(
                    onPressed: _checkingOut ? null : _payWithRazorpay,
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text('Pay ₹${q['totalPaid']} (Razorpay)',
                          maxLines: 1),
                    ),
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
