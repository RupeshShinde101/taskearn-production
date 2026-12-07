import 'dart:async';
import 'package:flutter/material.dart';
import 'package:geocoding/geocoding.dart';
import 'package:geolocator/geolocator.dart';
import 'package:socket_io_client/socket_io_client.dart' as io;
import '../../core/services/partner_api_service.dart';
import '../../services/api_service.dart';
import '../../theme/app_theme.dart';
import '../partner/onboarding/partner_onboarding_helpers.dart';
import 'partner_store_cart_screen.dart';

/// Poster flow for browsing verified Partner Stores within 5 km and ordering
/// directly from their live store catalog (synced in real time with Store Owner edits).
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
  String _resolvedDropAddress = '';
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
  io.Socket? _catalogSocket;
  Timer? _catalogPollTimer;

  @override
  void initState() {
    super.initState();

    if (widget.initialDropAddress != null &&
        widget.initialDropAddress!.trim().isNotEmpty) {
      _resolvedDropAddress = widget.initialDropAddress!.trim();
    }
    _dropLat = widget.initialDropLat;
    _dropLng = widget.initialDropLng;

    if (widget.initialStore != null) {
      _selectStore(widget.initialStore!);
      if (_dropLat == null || _dropLng == null) {
        _detectGpsSilently();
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
    super.dispose();
  }

  Future<void> _reverseGeocodeSilently(double lat, double lng) async {
    if (_resolvedDropAddress.isNotEmpty) return;
    try {
      final places = await placemarkFromCoordinates(lat, lng)
          .timeout(const Duration(seconds: 4));
      if (places.isNotEmpty && _resolvedDropAddress.isEmpty) {
        final p = places.first;
        final parts = [p.name, p.subLocality, p.locality]
            .where((s) => s != null && s.trim().isNotEmpty)
            .map((s) => s!.trim())
            .toList();
        if (parts.isNotEmpty) {
          _resolvedDropAddress = parts.join(', ');
          return;
        }
      }
    } catch (_) {}
    if (_resolvedDropAddress.isEmpty) {
      _resolvedDropAddress = 'Selected Delivery Location';
    }
  }

  Future<void> _detectGpsSilently() async {
    try {
      final pos = await Geolocator.getCurrentPosition();
      _dropLat ??= pos.latitude;
      _dropLng ??= pos.longitude;
    } catch (_) {
      _dropLat ??= 18.5204;
      _dropLng ??= 73.8567;
    }
    if (_dropLat != null && _dropLng != null) {
      await _reverseGeocodeSilently(_dropLat!, _dropLng!);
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
    } catch (_) {}
  }

  Future<void> _detectGpsAndLoadStores() async {
    setState(() => _loadingStores = true);
    try {
      final pos = await Geolocator.getCurrentPosition();
      _dropLat = pos.latitude;
      _dropLng = pos.longitude;
    } catch (_) {
      _dropLat = 18.5204;
      _dropLng = 73.8567;
    }
    unawaited(_reverseGeocodeSilently(_dropLat!, _dropLng!));
    await _fetchNearbyStores();
  }

  Future<void> _fetchNearbyStores() async {
    if (_dropLat == null || _dropLng == null) return;
    setState(() => _loadingStores = true);
    try {
      final raw = await PartnerApiService.getNearbyPartnerStores(
        lat: _dropLat!,
        lng: _dropLng!,
        category: widget.category,
        radiusKm: 5.0,
      );
      final strict5Km = raw.where((s) {
        final d = parseSafeDouble(s['distanceKm']) ?? 0.0;
        return d <= 5.0;
      }).toList();
      if (!mounted) return;
      setState(() {
        _stores = strict5Km;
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
  }

  int get _cartTotalUnits => _cartQty.values.fold<int>(0, (s, q) => s + q);

  double get _cartSubtotal {
    final priceMap = <int, double>{};
    for (final p in _catalog) {
      final pid = parseSafeInt(p['id']);
      if (pid != null) {
        priceMap[pid] = double.tryParse(p['price']?.toString() ?? '0') ?? 0.0;
      }
    }
    var sum = 0.0;
    for (final e in _cartQty.entries) {
      if (e.value > 0) {
        sum += (priceMap[e.key] ?? 0.0) * e.value;
      }
    }
    return sum;
  }

  Future<void> _openCartScreen() async {
    if (_selectedStore == null || _cartTotalUnits <= 0) return;
    if (_dropLat == null || _dropLng == null) {
      await _detectGpsSilently();
    }
    if (_resolvedDropAddress.isEmpty && _dropLat != null && _dropLng != null) {
      await _reverseGeocodeSilently(_dropLat!, _dropLng!);
    }
    if (!mounted || _dropLat == null || _dropLng == null) return;
    final addr = _resolvedDropAddress.isNotEmpty
        ? _resolvedDropAddress
        : 'Selected Delivery Location';
    final updated = await Navigator.of(context).push<Map<int, int>>(
      MaterialPageRoute(
        builder: (_) => PartnerStoreCartScreen(
          store: _selectedStore!,
          catalog: _catalog,
          initialCartQty: _cartQty,
          dropAddress: addr,
          dropLat: _dropLat!,
          dropLng: _dropLng!,
        ),
      ),
    );
    if (!mounted || updated == null) return;
    setState(() {
      _cartQty
        ..clear()
        ..addAll(updated);
    });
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
                    _cartQty.clear();
                  });
                },
              )
            : null,
      ),
      body: Column(
        children: [
          Expanded(
            child: _selectedStore == null ? _buildStoreList() : _buildCatalog(),
          ),
          if (_selectedStore != null && _cartTotalUnits > 0) _buildCheckoutBar(),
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
                      childAspectRatio: 0.72,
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
                              size: 72,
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
                            children: [
                              Expanded(
                                child: Text(
                                  '₹${p['price']}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.w900,
                                    color: Color(0xFF0F172A),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 4),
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
                                              horizontal: 5, vertical: 4),
                                          child: Icon(Icons.remove,
                                              size: 13,
                                              color: AppColors.primary),
                                        ),
                                      ),
                                      Padding(
                                        padding: const EdgeInsets.symmetric(
                                            horizontal: 2),
                                        child: Text(
                                          '$qty',
                                          style: const TextStyle(
                                            fontSize: 12,
                                            fontWeight: FontWeight.w800,
                                            color: AppColors.primary,
                                          ),
                                        ),
                                      ),
                                      InkWell(
                                        onTap: () => _setQty(pid, qty + 1),
                                        child: const Padding(
                                          padding: EdgeInsets.symmetric(
                                              horizontal: 5, vertical: 4),
                                          child: Icon(Icons.add,
                                              size: 13,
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
    final units = _cartTotalUnits;
    final sub = _cartSubtotal;
    final subStr = sub % 1 == 0 ? sub.toInt().toString() : sub.toStringAsFixed(2);
    return SafeArea(
      child: Container(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
        decoration: const BoxDecoration(
          color: Colors.white,
          boxShadow: [BoxShadow(color: Colors.black12, blurRadius: 10)],
        ),
        child: Row(
          children: [
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '$units ${units == 1 ? 'item' : 'items'} in Cart',
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: Color(0xFF64748B),
                    ),
                  ),
                  Text(
                    '₹$subStr',
                    style: const TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w900,
                      color: Color(0xFF0F172A),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 12),
            ElevatedButton.icon(
              onPressed: _openCartScreen,
              icon: const Icon(Icons.shopping_cart_checkout_rounded, size: 19),
              label: const Text(
                'View Cart',
                style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w800),
              ),
              style: ElevatedButton.styleFrom(
                minimumSize: const Size(0, 46),
                padding:
                    const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
