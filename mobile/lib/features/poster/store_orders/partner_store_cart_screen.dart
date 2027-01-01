import 'package:flutter/material.dart';
import '../../../core/theme/app_theme.dart';
import '../../partner/onboarding/partner_onboarding_helpers.dart';
import 'partner_store_price_breakdown_screen.dart';

/// Cart Screen for Store, Grocery & Shopping orders:
/// Review selected items, increment/reduce quantity, remove items, or go back to add more,
/// then confirm to open Price Breakdown & Payment.
class PartnerStoreCartScreen extends StatefulWidget {
  final Map<String, dynamic> store;
  final List<Map<String, dynamic>> catalog;
  final Map<int, int> initialCartQty;
  final List<Map<String, dynamic>>? multiStoreBundles;
  final List<Map<String, dynamic>>? nearbyClusterStores;
  final void Function(Map<String, dynamic> store)? onSelectNearbyStore;
  final String dropAddress;
  final double dropLat;
  final double dropLng;

  const PartnerStoreCartScreen({
    super.key,
    required this.store,
    required this.catalog,
    required this.initialCartQty,
    this.multiStoreBundles,
    this.nearbyClusterStores,
    this.onSelectNearbyStore,
    required this.dropAddress,
    required this.dropLat,
    required this.dropLng,
  });

  @override
  State<PartnerStoreCartScreen> createState() => _PartnerStoreCartScreenState();
}

class _PartnerStoreCartScreenState extends State<PartnerStoreCartScreen> {
  late Map<int, int> _cartQty;
  late List<Map<String, dynamic>> _bundles;

  bool get _isMultiStore => _bundles.length > 1;

  @override
  void initState() {
    super.initState();
    _cartQty = Map<int, int>.from(widget.initialCartQty);
    if (widget.multiStoreBundles != null &&
        widget.multiStoreBundles!.isNotEmpty) {
      _bundles = widget.multiStoreBundles!
          .map((b) => {
                'store': b['store'] is Map
                    ? Map<String, dynamic>.from(b['store'] as Map)
                    : <String, dynamic>{},
                'catalog': (b['catalog'] is List)
                    ? (b['catalog'] as List)
                        .whereType<Map>()
                        .map((e) => Map<String, dynamic>.from(e))
                        .toList()
                    : <Map<String, dynamic>>[],
                'cartQty': b['cartQty'] is Map
                    ? Map<int, int>.from(b['cartQty'] as Map)
                    : <int, int>{},
              })
          .toList();
    } else {
      _bundles = [
        {
          'store': widget.store,
          'catalog': widget.catalog,
          'cartQty': _cartQty,
        }
      ];
    }
  }

  List<Map<String, dynamic>> get _cartEntries {
    final list = <Map<String, dynamic>>[];
    for (final b in _bundles) {
      final bStore = b['store'] as Map<String, dynamic>;
      final bCatalog = b['catalog'] as List<Map<String, dynamic>>;
      final bCart = b['cartQty'] as Map<int, int>;
      final byId = <int, Map<String, dynamic>>{};
      for (final p in bCatalog) {
        final pid = parseSafeInt(p['id']);
        if (pid != null) byId[pid] = p;
      }
      for (final entry in bCart.entries) {
        if (entry.value <= 0) continue;
        final prod = byId[entry.key];
        if (prod == null) continue;
        final price = double.tryParse(prod['price']?.toString() ?? '0') ?? 0.0;
        list.add({
          'storeId': parseSafeInt(bStore['id']) ?? 0,
          'storeName': bStore['store_name']?.toString() ?? 'Partner Store',
          'productId': entry.key,
          'product': prod,
          'quantity': entry.value,
          'lineTotal': price * entry.value,
        });
      }
    }
    return list;
  }

  double get _itemsSubtotal => _cartEntries.fold<double>(
        0.0,
        (sum, e) => sum + ((e['lineTotal'] as double?) ?? 0.0),
      );

  int get _totalUnits => _bundles.fold<int>(
        0,
        (sum, b) =>
            sum +
            (b['cartQty'] as Map<int, int>)
                .values
                .fold<int>(0, (s, q) => s + q),
      );

  void _updateQty(int pid, int nextQty, {int? storeId}) {
    setState(() {
      final targetStoreId = storeId ?? (parseSafeInt(widget.store['id']) ?? 0);
      for (final b in _bundles) {
        final sid = parseSafeInt((b['store'] as Map)['id']) ?? 0;
        if (sid == targetStoreId || !_isMultiStore) {
          final map = b['cartQty'] as Map<int, int>;
          if (nextQty <= 0) {
            map.remove(pid);
          } else {
            map[pid] = nextQty;
          }
          break;
        }
      }
      if (targetStoreId == (parseSafeInt(widget.store['id']) ?? 0)) {
        if (nextQty <= 0) {
          _cartQty.remove(pid);
        } else {
          _cartQty[pid] = nextQty;
        }
      }
    });
  }

  void _popWithUpdatedCart() {
    Navigator.of(context).pop(_cartQty);
  }

  Future<void> _goToPriceBreakdown() async {
    final activeBundles = _bundles.where((b) {
      final map = b['cartQty'] as Map<int, int>;
      return map.values.any((q) => q > 0);
    }).toList();
    if (activeBundles.isEmpty) return;

    final multiReqs = activeBundles.map((b) {
      final sid = parseSafeInt((b['store'] as Map)['id']) ?? 0;
      final map = b['cartQty'] as Map<int, int>;
      return {
        'storeId': sid,
        'items': map.entries
            .where((e) => e.value > 0)
            .map((e) => {'productId': e.key, 'quantity': e.value})
            .toList(),
      };
    }).toList();

    final firstStore = activeBundles.first['store'] as Map<String, dynamic>;
    final firstItems = (multiReqs.first['items'] is List)
        ? (multiReqs.first['items'] as List)
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList()
        : <Map<String, dynamic>>[];

    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => PartnerStorePriceBreakdownScreen(
          store: firstStore,
          itemsPayload: firstItems,
          multiStoreRequests: multiReqs.length > 1 ? multiReqs : null,
          multiStoreBundles: activeBundles,
          dropAddress: widget.dropAddress,
          dropLat: widget.dropLat,
          dropLng: widget.dropLng,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final storeName = _isMultiStore
        ? '${_bundles.length} Stores • Multi-Stop Delivery'
        : (widget.store['store_name']?.toString() ?? 'Partner Store');
    final storeCategory =
        widget.store['category']?.toString() ?? 'grocery';
    final entries = _cartEntries;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _popWithUpdatedCart();
      },
      child: Scaffold(
        backgroundColor: const Color(0xFFF8FAFC),
        appBar: AppBar(
          leading: IconButton(
            icon: const Icon(Icons.arrow_back_rounded),
            onPressed: _popWithUpdatedCart,
          ),
          title: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Your Cart',
                style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
              ),
              Text(
                storeName,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                  color: Color(0xFF64748B),
                ),
              ),
            ],
          ),
          actions: [
            TextButton.icon(
              onPressed: _popWithUpdatedCart,
              icon: const Icon(Icons.add_circle_outline_rounded, size: 18),
              label: const Text('Add Items'),
            ),
          ],
        ),
        body: entries.isEmpty
            ? Center(
                child: Padding(
                  padding: const EdgeInsets.all(28),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(
                        Icons.shopping_cart_outlined,
                        size: 58,
                        color: Color(0xFF94A3B8),
                      ),
                      const SizedBox(height: 12),
                      const Text(
                        'Your cart is empty',
                        style: TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w800,
                          color: Color(0xFF0F172A),
                        ),
                      ),
                      const SizedBox(height: 6),
                      const Text(
                        'Add items from the store catalog to continue.',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: Color(0xFF64748B)),
                      ),
                      const SizedBox(height: 18),
                      ElevatedButton.icon(
                        onPressed: _popWithUpdatedCart,
                        icon: const Icon(Icons.storefront_rounded),
                        label: const Text('Browse Store Catalog'),
                      ),
                    ],
                  ),
                ),
              )
            : ListView(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 24),
                children: [
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: const Color(0xFFE2E8F0)),
                    ),
                    child: Row(
                      children: [
                        Container(
                          width: 38,
                          height: 38,
                          decoration: BoxDecoration(
                            color: const Color(0xFFEFF6FF),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: const Icon(
                            Icons.location_on_rounded,
                            color: AppColors.primary,
                            size: 20,
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text(
                                'Delivering To',
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                  color: Color(0xFF64748B),
                                ),
                              ),
                              Text(
                                widget.dropAddress,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w700,
                                  color: Color(0xFF0F172A),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 14),
                  Text(
                    'Selected Items ($_totalUnits)',
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w800,
                      color: Color(0xFF0F172A),
                    ),
                  ),
                  const SizedBox(height: 10),
                  ...entries.map((entry) {
                    final pid = entry['productId'] as int;
                    final prod = entry['product'] as Map<String, dynamic>;
                    final qty = entry['quantity'] as int;
                    final lineTotal = entry['lineTotal'] as double;
                    return Container(
                      margin: const EdgeInsets.only(bottom: 10),
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: const Color(0xFFE2E8F0)),
                      ),
                      child: Row(
                        children: [
                          StoreProductThumbnail(
                            storeCategory: storeCategory,
                            item: prod,
                            size: 54,
                            borderRadius: 10,
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  prod['name']?.toString() ?? 'Item',
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 14,
                                    fontWeight: FontWeight.w800,
                                    color: Color(0xFF0F172A),
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  '${prod['unit'] ?? '1 pc'} • ₹${prod['price']} each',
                                  style: const TextStyle(
                                    fontSize: 12,
                                    color: Color(0xFF64748B),
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  '₹${lineTotal.toStringAsFixed(lineTotal % 1 == 0 ? 0 : 2)}',
                                  style: const TextStyle(
                                    fontSize: 14.5,
                                    fontWeight: FontWeight.w900,
                                    color: AppColors.primary,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.end,
                            children: [
                              Container(
                                decoration: BoxDecoration(
                                  color: const Color(0xFFEFF6FF),
                                  borderRadius: BorderRadius.circular(10),
                                  border: Border.all(color: AppColors.primary),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    InkWell(
                                      onTap: () => _updateQty(pid, qty - 1,
                                          storeId: entry['storeId'] as int?),
                                      child: const Padding(
                                        padding: EdgeInsets.symmetric(
                                            horizontal: 8, vertical: 6),
                                        child: Icon(Icons.remove,
                                            size: 16,
                                            color: AppColors.primary),
                                      ),
                                    ),
                                    Padding(
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 4),
                                      child: Text(
                                        '$qty',
                                        style: const TextStyle(
                                          fontSize: 13.5,
                                          fontWeight: FontWeight.w800,
                                          color: AppColors.primary,
                                        ),
                                      ),
                                    ),
                                    InkWell(
                                      onTap: () => _updateQty(pid, qty + 1,
                                          storeId: entry['storeId'] as int?),
                                      child: const Padding(
                                        padding: EdgeInsets.symmetric(
                                            horizontal: 8, vertical: 6),
                                        child: Icon(Icons.add,
                                            size: 16,
                                            color: AppColors.primary),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(height: 6),
                              InkWell(
                                onTap: () => _updateQty(pid, 0,
                                    storeId: entry['storeId'] as int?),
                                borderRadius: BorderRadius.circular(6),
                                child: const Padding(
                                  padding: EdgeInsets.symmetric(
                                      horizontal: 4, vertical: 2),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(Icons.delete_outline_rounded,
                                          size: 15, color: Color(0xFFDC2626)),
                                      SizedBox(width: 3),
                                      Text(
                                        'Remove',
                                        style: TextStyle(
                                          fontSize: 11.5,
                                          fontWeight: FontWeight.w700,
                                          color: Color(0xFFDC2626),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    );
                  }),
                  if ((widget.nearbyClusterStores ?? const []).isNotEmpty &&
                      widget.onSelectNearbyStore != null) ...[
                    Builder(
                      builder: (context) {
                        final inCartStoreIds = _bundles
                            .where((b) =>
                                (b['cartQty'] as Map<int, int>)
                                    .values
                                    .any((q) => q > 0))
                            .map((b) =>
                                parseSafeInt((b['store'] as Map)['id']) ?? 0)
                            .toSet();
                        final suggestions = widget.nearbyClusterStores!
                            .where((s) {
                              final sid = parseSafeInt(s['id']) ?? 0;
                              return sid > 0 && !inCartStoreIds.contains(sid);
                            })
                            .toList();
                        if (suggestions.isEmpty) {
                          return const SizedBox.shrink();
                        }
                        return Container(
                          margin: const EdgeInsets.only(top: 8),
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: const Color(0xFFF8FAFC),
                            borderRadius: BorderRadius.circular(14),
                            border:
                                Border.all(color: const Color(0xFFE2E8F0)),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Row(
                                children: [
                                  Icon(Icons.add_business_rounded,
                                      size: 16, color: AppColors.primary),
                                  SizedBox(width: 6),
                                  Text(
                                    'Add from another nearby store (≤ 1 km)',
                                    style: TextStyle(
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.w800,
                                      color: Color(0xFF0F172A),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 8),
                              SizedBox(
                                height: 34,
                                child: ListView.separated(
                                  scrollDirection: Axis.horizontal,
                                  itemCount: suggestions.length,
                                  separatorBuilder: (_, __) =>
                                      const SizedBox(width: 8),
                                  itemBuilder: (_, idx) {
                                    final s = suggestions[idx];
                                    final sName = (s['store_name'] ??
                                            s['name'] ??
                                            'Store')
                                        .toString();
                                    final km =
                                        parseSafeDouble(s['_clusterKm']) ??
                                            0.0;
                                    return ActionChip(
                                      avatar: const Icon(Icons.add_rounded,
                                          size: 15, color: AppColors.primary),
                                      label: Text(
                                        '$sName (${km.toStringAsFixed(1)} km)',
                                        style: const TextStyle(
                                          fontSize: 11.5,
                                          fontWeight: FontWeight.w700,
                                          color: Color(0xFF0F172A),
                                        ),
                                      ),
                                      backgroundColor: Colors.white,
                                      shape: RoundedRectangleBorder(
                                        borderRadius:
                                            BorderRadius.circular(999),
                                        side: const BorderSide(
                                            color: Color(0xFFCBD5E1)),
                                      ),
                                      onPressed: () {
                                        widget.onSelectNearbyStore?.call(s);
                                        Navigator.of(context).pop(
                                            _isMultiStore ? null : _cartQty);
                                      },
                                    );
                                  },
                                ),
                              ),
                            ],
                          ),
                        );
                      },
                    ),
                  ],
                ],
              ),
        bottomNavigationBar: entries.isEmpty
            ? null
            : SafeArea(
                child: Container(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
                  decoration: const BoxDecoration(
                    color: Colors.white,
                    boxShadow: [
                      BoxShadow(color: Colors.black12, blurRadius: 10),
                    ],
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Expanded(
                            child: Text(
                              'Items Subtotal ($_totalUnits items)',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                                color: Color(0xFF475569),
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            '₹${_itemsSubtotal.toStringAsFixed(_itemsSubtotal % 1 == 0 ? 0 : 2)}',
                            style: const TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w900,
                              color: Color(0xFF0F172A),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      SizedBox(
                        width: double.infinity,
                        height: 48,
                        child: ElevatedButton.icon(
                          onPressed: _goToPriceBreakdown,
                          icon: const Icon(Icons.receipt_long_rounded, size: 19),
                          label: const Text(
                            'Confirm & Price Breakdown',
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
      ),
    );
  }
}
