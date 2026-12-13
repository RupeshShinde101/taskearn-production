import 'package:flutter/material.dart';
import '../../theme/app_theme.dart';
import '../partner/onboarding/partner_onboarding_helpers.dart';
import 'partner_store_price_breakdown_screen.dart';

/// Cart Screen for Store, Grocery & Shopping orders:
/// Review selected items, increment/reduce quantity, remove items, or go back to add more,
/// then confirm to open Price Breakdown & Payment.
class PartnerStoreCartScreen extends StatefulWidget {
  final Map<String, dynamic> store;
  final List<Map<String, dynamic>> catalog;
  final Map<int, int> initialCartQty;
  final String dropAddress;
  final double dropLat;
  final double dropLng;

  const PartnerStoreCartScreen({
    super.key,
    required this.store,
    required this.catalog,
    required this.initialCartQty,
    required this.dropAddress,
    required this.dropLat,
    required this.dropLng,
  });

  @override
  State<PartnerStoreCartScreen> createState() => _PartnerStoreCartScreenState();
}

class _PartnerStoreCartScreenState extends State<PartnerStoreCartScreen> {
  late Map<int, int> _cartQty;

  @override
  void initState() {
    super.initState();
    _cartQty = Map<int, int>.from(widget.initialCartQty);
  }

  Map<int, Map<String, dynamic>> get _productById {
    final map = <int, Map<String, dynamic>>{};
    for (final p in widget.catalog) {
      final pid = parseSafeInt(p['id']);
      if (pid != null) map[pid] = p;
    }
    return map;
  }

  List<Map<String, dynamic>> get _cartEntries {
    final byId = _productById;
    final list = <Map<String, dynamic>>[];
    for (final entry in _cartQty.entries) {
      if (entry.value <= 0) continue;
      final prod = byId[entry.key];
      if (prod == null) continue;
      final price = double.tryParse(prod['price']?.toString() ?? '0') ?? 0.0;
      list.add({
        'productId': entry.key,
        'product': prod,
        'quantity': entry.value,
        'lineTotal': price * entry.value,
      });
    }
    return list;
  }

  double get _itemsSubtotal => _cartEntries.fold<double>(
        0.0,
        (sum, e) => sum + ((e['lineTotal'] as double?) ?? 0.0),
      );

  int get _totalUnits => _cartQty.values.fold<int>(0, (s, q) => s + q);

  void _updateQty(int pid, int nextQty) {
    setState(() {
      if (nextQty <= 0) {
        _cartQty.remove(pid);
      } else {
        _cartQty[pid] = nextQty;
      }
    });
  }

  void _popWithUpdatedCart() {
    Navigator.of(context).pop(_cartQty);
  }

  Future<void> _goToPriceBreakdown() async {
    final payload = _cartQty.entries
        .where((e) => e.value > 0)
        .map((e) => {'productId': e.key, 'quantity': e.value})
        .toList();
    if (payload.isEmpty) return;

    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => PartnerStorePriceBreakdownScreen(
          store: widget.store,
          itemsPayload: payload,
          dropAddress: widget.dropAddress,
          dropLat: widget.dropLat,
          dropLng: widget.dropLng,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final storeName =
        widget.store['store_name']?.toString() ?? 'Partner Store';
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
                                      onTap: () => _updateQty(pid, qty - 1),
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
                                      onTap: () => _updateQty(pid, qty + 1),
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
                                onTap: () => _updateQty(pid, 0),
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
