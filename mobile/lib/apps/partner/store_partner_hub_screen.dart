import 'dart:async';
import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:socket_io_client/socket_io_client.dart' as io;
import '../../core/services/app_socket_helper.dart';
import '../../core/services/partner_api_service.dart';
import '../../theme/app_theme.dart';
import 'onboarding/partner_onboarding_helpers.dart';
import 'store_order_alarm_dialog.dart';
import 'store_subscription_dialog.dart';

/// Store Partner management screen inside Workmate4u Partner:
/// - Register store (Grocery, Supermarket, Clothing, Pharmacy, Bakery)
/// - Open/Close store toggle + Reliability Score & Consecutive Accept streak
/// - Add products from Master Catalog template or custom SKU
/// - Live Orders tab with Socket.IO + FCM 120s alarm popup and 4-digit Pickup OTP
class StorePartnerHubScreen extends StatefulWidget {
  final bool catalogOnly;
  final bool ordersOnly;
  const StorePartnerHubScreen({
    super.key,
    this.catalogOnly = false,
    this.ordersOnly = false,
  });

  @override
  State<StorePartnerHubScreen> createState() => _StorePartnerHubScreenState();
}

class _StorePartnerHubScreenState extends State<StorePartnerHubScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabCtrl;
  bool _loading = true;
  List<Map<String, dynamic>> _stores = [];
  Map<String, dynamic>? _activeStore;
  List<Map<String, dynamic>> _products = [];
  String _catalogSearch = '';
  String _selectedCatalogCategory = 'All';
  List<Map<String, dynamic>> _orders = [];
  Timer? _pollTimer;
  io.Socket? _socket;
  final Set<int> _shownAlarmOrderIds = {};
  bool _subPopupShownForSession = false;

  Future<void> _maybeShowSubscriptionDialog({bool force = false}) async {
    final store = _activeStore;
    if (store == null || !mounted) return;
    final subRaw = store['subscription'];
    if (subRaw is! Map) return;
    final sub = Map<String, dynamic>.from(subRaw);
    final isLocked = sub['isLocked'] == true;
    final showPopup = sub['showPopup'] == true;
    if (!force && !showPopup) return;
    if (!force && !isLocked && _subPopupShownForSession) return;
    _subPopupShownForSession = true;
    final sid = parseSafeInt(store['id']) ?? 0;
    if (sid <= 0) return;
    final paid = await StoreSubscriptionDialog.show(
      context,
      storeId: sid,
      storeName: store['store_name']?.toString() ?? 'Partner Store',
      subscription: sub,
    );
    if (paid == true && mounted) {
      _subPopupShownForSession = false;
      await _loadAll();
    }
  }

  @override
  void initState() {
    super.initState();
    _tabCtrl = TabController(length: 2, vsync: this);
    _loadAll();
    _pollTimer = Timer.periodic(const Duration(seconds: 8), (_) {
      if (mounted && _activeStore != null) {
        _loadOrders(silent: true);
      }
    });
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    _socket?.dispose();
    _tabCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadAll() async {
    setState(() => _loading = true);
    try {
      final stores = await PartnerApiService.getMyStores();
      if (!mounted) return;
      setState(() {
        _stores = stores;
        _activeStore = stores.isNotEmpty ? stores.first : null;
        _loading = false;
      });
      if (_activeStore != null) {
        final sid = parseSafeInt(_activeStore!['id']) ?? 0;
        if (sid > 0) {
          _connectStoreSocket(sid);
          await Future.wait([_loadProducts(), _loadOrders()]);
          if (mounted) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted) _maybeShowSubscriptionDialog();
            });
          }
        }
      }
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _connectStoreSocket(int storeId) {
    _socket?.dispose();
    try {
      final socket = createAuthenticatedSocket();
      socket.onConnect((_) {
        socket.emit('join_store', socketJoinPayload({'storeId': storeId}));
      });
      socket.on('new_store_order', (data) {
        if (!mounted || data is! Map) return;
        _triggerAlarmForOrderMap(Map<String, dynamic>.from(data));
      });
      socket.on('store_catalog_updated', (_) {
        if (!mounted) return;
        _loadProducts();
      });
      socket.on('store_order_updated', (_) {
        if (!mounted) return;
        _loadOrders(silent: true);
      });
      socket.connect();
      _socket = socket;
    } catch (_) {}
  }

  Future<void> _loadProducts() async {
    if (_activeStore == null) return;
    final storeId = parseSafeInt(_activeStore!['id']) ?? 0;
    if (storeId <= 0) return;
    try {
      final prods = await PartnerApiService.getStoreProducts(storeId);
      if (mounted) setState(() => _products = prods);
    } catch (_) {}
  }

  Future<void> _toggleProductStock(Map<String, dynamic> p, bool nextStock) async {
    final storeId = parseSafeInt(_activeStore?['id']) ?? 0;
    final prodId = parseSafeInt(p['id']) ?? 0;
    if (storeId <= 0 || prodId <= 0) return;
    final idx = _products.indexWhere((e) => parseSafeInt(e['id']) == prodId);
    final prev = idx >= 0 ? Map<String, dynamic>.from(_products[idx]) : null;
    if (idx >= 0) {
      setState(() => _products[idx] = {..._products[idx], 'in_stock': nextStock});
    }
    try {
      await PartnerApiService.updateStoreProduct(storeId, prodId, inStock: nextStock);
    } catch (e) {
      if (idx >= 0 && prev != null && mounted) {
        setState(() => _products[idx] = prev);
      }
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Failed to update stock: $e'), backgroundColor: AppColors.danger),
        );
      }
    }
  }

  Future<void> _showEditProductSheet(Map<String, dynamic> p) async {
    final storeId = parseSafeInt(_activeStore?['id']) ?? 0;
    final prodId = parseSafeInt(p['id']) ?? 0;
    if (storeId <= 0 || prodId <= 0) return;
    final nameCtrl = TextEditingController(text: p['name']?.toString() ?? '');
    final unitCtrl = TextEditingController(text: p['unit']?.toString() ?? '1 pc');
    final priceCtrl = TextEditingController(text: '${parseSafeDouble(p['price']) ?? 0}');
    bool inStock = p['in_stock'] != false;
    bool saving = false;

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) => Padding(
          padding: EdgeInsets.fromLTRB(
            20,
            20,
            20,
            MediaQuery.of(ctx).viewInsets.bottom + 24,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'Edit Catalog Item',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: nameCtrl,
                decoration: const InputDecoration(labelText: 'Item Name *'),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: unitCtrl,
                      decoration: const InputDecoration(labelText: 'Unit (e.g. 1 kg)'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: TextField(
                      controller: priceCtrl,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      decoration: const InputDecoration(
                        labelText: 'Price *',
                        prefixText: '₹',
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('In Stock', style: TextStyle(fontWeight: FontWeight.w700)),
                subtitle: Text(inStock ? 'Visible & orderable by customers' : 'Marked Out of Stock'),
                value: inStock,
                onChanged: (v) => setModalState(() => inStock = v),
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: saving
                          ? null
                          : () async {
                              setModalState(() => saving = true);
                              try {
                                await PartnerApiService.deleteStoreProduct(storeId, prodId);
                                if (ctx.mounted) Navigator.pop(ctx);
                                await _loadProducts();
                              } catch (_) {
                                setModalState(() => saving = false);
                              }
                            },
                      style: OutlinedButton.styleFrom(
                        foregroundColor: OnboardingPalette.danger,
                        side: const BorderSide(color: OnboardingPalette.danger),
                      ),
                      icon: const Icon(Icons.delete_outline_rounded, size: 18),
                      label: const Text('Remove'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    flex: 2,
                    child: ElevatedButton(
                      onPressed: saving
                          ? null
                          : () async {
                              final pr = double.tryParse(priceCtrl.text.trim()) ?? 0;
                              if (nameCtrl.text.trim().isEmpty || pr <= 0) return;
                              setModalState(() => saving = true);
                              try {
                                await PartnerApiService.updateStoreProduct(
                                  storeId,
                                  prodId,
                                  name: nameCtrl.text.trim(),
                                  unit: unitCtrl.text.trim().isNotEmpty ? unitCtrl.text.trim() : '1 pc',
                                  price: pr,
                                  inStock: inStock,
                                );
                                if (ctx.mounted) Navigator.pop(ctx);
                                await _loadProducts();
                              } catch (_) {
                                setModalState(() => saving = false);
                              }
                            },
                      child: saving
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                            )
                          : const Text('Save Changes'),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _showAddCustomProductDialog(String storeCategory) async {
    final storeId = parseSafeInt(_activeStore?['id']) ?? 0;
    if (storeId <= 0) return;
    final nameCtrl = TextEditingController();
    final unitCtrl = TextEditingController(text: '1 pc');
    final priceCtrl = TextEditingController();
    bool saving = false;

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) => Padding(
          padding: EdgeInsets.fromLTRB(
            20,
            20,
            20,
            MediaQuery.of(ctx).viewInsets.bottom + 24,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'Add Custom Store Item',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: nameCtrl,
                decoration: const InputDecoration(labelText: 'Product Name *'),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: unitCtrl,
                      decoration: const InputDecoration(labelText: 'Unit (e.g. 500 g)'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: TextField(
                      controller: priceCtrl,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      decoration: const InputDecoration(
                        labelText: 'Price *',
                        prefixText: '₹',
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              ElevatedButton(
                onPressed: saving
                    ? null
                    : () async {
                        final pr = double.tryParse(priceCtrl.text.trim()) ?? 0;
                        if (nameCtrl.text.trim().isEmpty || pr <= 0) return;
                        setModalState(() => saving = true);
                        try {
                          await PartnerApiService.addStoreProducts(storeId, [
                            {
                              'name': nameCtrl.text.trim(),
                              'unit': unitCtrl.text.trim().isNotEmpty ? unitCtrl.text.trim() : '1 pc',
                              'price': pr,
                              'category': storeCategory,
                              'inStock': true,
                            }
                          ]);
                          if (ctx.mounted) Navigator.pop(ctx);
                          await _loadProducts();
                        } catch (_) {
                          setModalState(() => saving = false);
                        }
                      },
                child: const Text('Add to Store Catalog'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _loadOrders({bool silent = false}) async {
    if (_activeStore == null) return;
    final storeId = parseSafeInt(_activeStore!['id']) ?? 0;
    if (storeId <= 0) return;
    try {
      final orders = await PartnerApiService.getStoreOrders(storeId);
      if (!mounted) return;
      setState(() => _orders = orders);
      for (final ord in orders) {
        if (ord['status'] == 'pending_store_acceptance') {
          final oid = parseSafeInt(ord['id']) ?? 0;
          if (oid > 0 && !_shownAlarmOrderIds.contains(oid)) {
            _triggerAlarmForOrderMap({
              'storeOrderId': oid,
              'taskId': ord['task_id'],
              'itemsTotal': ord['items_total'],
              'itemsJson': ord['items_json'],
              'offerExpiresAt': ord['offer_expires_at'],
            });
            break;
          }
        }
      }
    } catch (_) {}
  }

  Future<void> _triggerAlarmForOrderMap(Map<String, dynamic> data) async {
    final oid = int.tryParse(data['storeOrderId']?.toString() ?? '') ?? 0;
    if (oid <= 0 || _shownAlarmOrderIds.contains(oid)) return;
    _shownAlarmOrderIds.add(oid);

    if (!mounted) return;
    await StoreOrderAlarmDialog.showOnceIfUnseen(context, data);
    if (mounted) {
      await _loadAll();
    }
  }

  Future<void> _showRegisterStoreSheet() async {
    final nameCtrl = TextEditingController();
    final addrCtrl = TextEditingController();
    final docCtrl = TextEditingController();
    String category = 'grocery';
    double? lat;
    double? lng;

    try {
      final pos = await Geolocator.getCurrentPosition();
      lat = pos.latitude;
      lng = pos.longitude;
    } catch (_) {
      lat = 18.5204;
      lng = 73.8567;
    }

    if (!mounted) return;
    final created = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) => Padding(
          padding: EdgeInsets.fromLTRB(
            20,
            20,
            20,
            MediaQuery.of(ctx).viewInsets.bottom + 24,
          ),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text(
                  'Register Partner Store',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: nameCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Store Name *',
                    hintText: 'e.g., FreshMart Kirana',
                  ),
                ),
                const SizedBox(height: 10),
                DropdownButtonFormField<String>(
                  initialValue: category,
                  decoration: const InputDecoration(labelText: 'Store Category'),
                  items: const [
                    DropdownMenuItem(value: 'grocery', child: Text('Grocery / Kirana')),
                    DropdownMenuItem(value: 'vegetable_shop', child: Text('Vegetable & Fruit Shop')),
                    DropdownMenuItem(value: 'dairy', child: Text('Dairy & Milk Parlour')),
                    DropdownMenuItem(value: 'clothing', child: Text('Clothing & Apparel')),
                    DropdownMenuItem(value: 'garage', child: Text('Garage & Vehicle Services')),
                  ],
                  onChanged: (v) => setModalState(() => category = v ?? 'grocery'),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: addrCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Full Shop Address *',
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: docCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Shop Act / GST / FSSAI Reference (Optional)',
                  ),
                ),
                const SizedBox(height: 10),
                Text(
                  'Pinned GPS: ${lat?.toStringAsFixed(4)}, ${lng?.toStringAsFixed(4)}',
                  style: const TextStyle(fontSize: 12, color: Color(0xFF64748B)),
                ),
                const SizedBox(height: 16),
                ElevatedButton(
                  onPressed: () async {
                    if (nameCtrl.text.trim().isEmpty || addrCtrl.text.trim().isEmpty) {
                      return;
                    }
                    await PartnerApiService.createStore(
                      storeName: nameCtrl.text.trim(),
                      category: category,
                      address: addrCtrl.text.trim(),
                      lat: lat ?? 18.5204,
                      lng: lng ?? 73.8567,
                      kycDocUrl: docCtrl.text.trim().isNotEmpty ? docCtrl.text.trim() : null,
                    );
                    if (ctx.mounted) Navigator.pop(ctx, true);
                  },
                  child: const Text('Submit Store for Verification'),
                ),
              ],
            ),
          ),
        ),
      ),
    );

    if (created == true && mounted) {
      await _loadAll();
    }
  }

  Future<void> _showAddFromMasterCatalog() async {
    if (_activeStore == null) return;
    final storeId = _activeStore!['id'] as int;
    final cat = _activeStore!['category']?.toString() ?? 'grocery';
    final master = await PartnerApiService.getMasterProducts(category: cat);
    if (!mounted) return;

    final selected = <int, double>{};
    String searchQuery = '';
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) {
          final filtered = searchQuery.trim().isEmpty
              ? master
              : master.where((m) {
                  final name = m['name']?.toString().toLowerCase() ?? '';
                  final unit = m['unit']?.toString().toLowerCase() ?? '';
                  final q = searchQuery.trim().toLowerCase();
                  return name.contains(q) || unit.contains(q);
                }).toList();
          return SafeArea(
            child: SizedBox(
              height: MediaQuery.of(ctx).size.height * 0.78,
              child: Column(
                children: [
                  const Padding(
                    padding: EdgeInsets.fromLTRB(16, 16, 16, 8),
                    child: Text(
                      'Add Products from Master Catalog',
                      style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                    child: TextField(
                      decoration: InputDecoration(
                        hintText: 'Search products (e.g. Atta, Dal, Oil, Soap...)',
                        prefixIcon: const Icon(Icons.search_rounded, size: 20),
                        isDense: true,
                        contentPadding: const EdgeInsets.symmetric(
                            horizontal: 12, vertical: 10),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      onChanged: (v) => setModalState(() => searchQuery = v),
                    ),
                  ),
                  Expanded(
                    child: filtered.isEmpty
                        ? const Center(
                            child: Text(
                              'No matching products found.',
                              style: TextStyle(color: Color(0xFF64748B)),
                            ),
                          )
                        : ListView.builder(
                            itemCount: filtered.length,
                            itemBuilder: (_, i) {
                              final m = filtered[i];
                              final id = m['id'] as int;
                              final defPrice = double.tryParse(
                                      m['default_price'].toString()) ??
                                  50;
                              final isChecked = selected.containsKey(id);
                              final assetPath =
                                  productAssetForStoreCategory(cat, m);
                              return CheckboxListTile(
                                value: isChecked,
                                secondary: assetPath != null
                                    ? ClipRRect(
                                        borderRadius: BorderRadius.circular(8),
                                        child: Image.asset(
                                          assetPath,
                                          width: 40,
                                          height: 40,
                                          fit: BoxFit.cover,
                                          errorBuilder: (_, __, ___) =>
                                              const Icon(
                                            Icons.inventory_2_outlined,
                                            size: 24,
                                          ),
                                        ),
                                      )
                                    : null,
                                title: Text(
                                  m['name'].toString(),
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                subtitle: Text(
                                    '${m['unit']} • ₹${defPrice.toStringAsFixed(0)}'),
                                onChanged: (v) {
                                  setModalState(() {
                                    if (v == true) {
                                      selected[id] = defPrice;
                                    } else {
                                      selected.remove(id);
                                    }
                                  });
                                },
                              );
                            },
                          ),
                  ),
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: SizedBox(
                    width: double.infinity,
                    child: ElevatedButton(
                      onPressed: selected.isEmpty
                          ? null
                          : () async {
                              final payload = master
                                  .where((m) => selected.containsKey(m['id']))
                                  .map((m) => {
                                        'masterProductId': m['id'],
                                        'name': m['name'],
                                        'unit': m['unit'],
                                        'category': m['category'],
                                        'price': selected[m['id']],
                                        'inStock': true,
                                      })
                                  .toList();
                              await PartnerApiService.addStoreProducts(storeId, payload);
                              if (ctx.mounted) Navigator.pop(ctx);
                            },
                      child: Text('Add ${selected.length} Item(s) to Store'),
                    ),
                  ),
                ),
              ],
            ),
          ),
          );
        },
      ),
    );
    await _loadProducts();
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_stores.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.storefront_rounded, size: 64, color: AppColors.primary),
              const SizedBox(height: 14),
              const Text(
                'Partner Your Store on Workmate4u',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 8),
              const Text(
                'Add your Grocery, Supermarket, Clothing, or Pharmacy store. Posters within 5 km will see your store & catalog, and you receive 100% of item prices with 0% store margin.',
                textAlign: TextAlign.center,
                style: TextStyle(color: Color(0xFF64748B)),
              ),
              const SizedBox(height: 18),
              ElevatedButton.icon(
                icon: const Icon(Icons.add_business_rounded),
                label: const Text('Register Your Store'),
                onPressed: _showRegisterStoreSheet,
              ),
            ],
          ),
        ),
      );
    }

    final store = _activeStore!;
    if (widget.catalogOnly) {
      return _buildCatalogTab(store['category']?.toString() ?? 'grocery');
    }
    if (widget.ordersOnly) {
      return _buildOrdersTab();
    }
    final isOpen = store['is_open'] == true;
    final isVerified = store['is_verified'] == true;
    final relScore = double.tryParse(store['reliability_score']?.toString() ?? '90') ?? 90;
    final pendingCount = _orders.where((o) {
      final st = (o['status'] ?? '').toString().toLowerCase();
      return st == 'pending_store_accept' || st == 'pending' || st == 'new';
    }).length;
    final acceptedCount = _orders.where((o) {
      final st = (o['status'] ?? '').toString().toLowerCase();
      return st == 'accepted' || st == 'packing' || st == 'packed' || st == 'out_for_delivery' || st == 'picked_up';
    }).length;

    return NestedScrollView(
      headerSliverBuilder: (context, _) => [
        SliverToBoxAdapter(
          child: Column(
            children: [
              Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Store Name + Emerald OPEN/CLOSED Toggle Pill (Mockup 1 Header)
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Text(
                              isVerified ? 'Verified Partner Store' : 'Pending Verification',
                              style: TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w700,
                                color: isVerified
                                    ? const Color(0xFF15803D)
                                    : const Color(0xFFB45309),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 2),
                        Text(
                          store['store_name'].toString(),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 20,
                            fontWeight: FontWeight.w900,
                            color: Color(0xFF0F172A),
                            letterSpacing: -0.3,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 10),
                  Container(
                    padding: const EdgeInsets.only(left: 12, right: 4, top: 2, bottom: 2),
                    decoration: BoxDecoration(
                      color: isOpen ? const Color(0xFF0F7B43) : const Color(0xFF64748B),
                      borderRadius: BorderRadius.circular(28),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          isOpen ? 'OPEN' : 'CLOSED',
                          style: const TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.w800,
                            fontSize: 12,
                            letterSpacing: 0.4,
                          ),
                        ),
                        const SizedBox(width: 4),
                        Transform.scale(
                          scale: 0.82,
                          child: Switch(
                            value: isOpen,
                            activeThumbColor: Colors.white,
                            activeTrackColor: Colors.white.withValues(alpha: 0.42),
                            inactiveThumbColor: Colors.white,
                            inactiveTrackColor: Colors.black26,
                            materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            onChanged: (v) async {
                              final sid = parseSafeInt(store['id']) ?? 0;
                              if (sid <= 0) return;
                              await PartnerApiService.toggleStoreOpen(sid, v);
                              await _loadAll();
                            },
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              // Royal-Blue Hero Status Card (Mockup 1)
              Container(
                padding: const EdgeInsets.fromLTRB(16, 15, 16, 14),
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    colors: isOpen
                        ? const [Color(0xFF4C8DF6), Color(0xFF2563EB)]
                        : const [Color(0xFF475569), Color(0xFF334155)],
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                  ),
                  borderRadius: BorderRadius.circular(18),
                  boxShadow: [
                    BoxShadow(
                      color: (isOpen ? const Color(0xFF2563EB) : const Color(0xFF334155))
                          .withValues(alpha: 0.22),
                      blurRadius: 12,
                      offset: const Offset(0, 4),
                    ),
                  ],
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            alignment: Alignment.centerLeft,
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  isOpen ? 'Store Open' : 'Store Closed',
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 18,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Container(
                                  width: 10,
                                  height: 10,
                                  decoration: BoxDecoration(
                                    color: isOpen
                                        ? const Color(0xFF22C55E)
                                        : const Color(0xFFF87171),
                                    shape: BoxShape.circle,
                                    border: Border.all(color: Colors.white, width: 1.4),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Text(
                                  isOpen ? 'Taking Orders' : 'Paused for Customers',
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 17,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        _HeroMetricPill(label: 'Pending:', value: '$pendingCount'),
                        const SizedBox(width: 8),
                        _HeroMetricPill(label: 'Accepted:', value: '$acceptedCount'),
                        const SizedBox(width: 8),
                        _HeroMetricPill(label: 'Score:', value: '${relScore.toStringAsFixed(0)}%'),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        if (store['subscription'] is Map) ...[
          Builder(builder: (_) {
            final sub = Map<String, dynamic>.from(store['subscription'] as Map);
            final status = (sub['status'] ?? 'trial').toString();
            final isLocked = sub['isLocked'] == true;
            final isGrace = status == 'grace_period';
            final isActive = status == 'active';
            final showPopup = sub['showPopup'] == true;
            // Keep trial duration hidden until 7 days before ending, during 7-day grace, or when locked.
            if (!isLocked && !isGrace && !showPopup) {
              return const SizedBox.shrink();
            }
            final bg = isLocked
                ? const Color(0xFFFEE2E2)
                : isGrace
                    ? const Color(0xFFFEF3C7)
                    : isActive
                        ? const Color(0xFFECFDF5)
                        : const Color(0xFFEFF6FF);
            final fg = isLocked
                ? const Color(0xFFDC2626)
                : isGrace
                    ? const Color(0xFFB45309)
                    : isActive
                        ? const Color(0xFF047857)
                        : const Color(0xFF1D4ED8);
            final label = isLocked
                ? 'Store Locked • Tap to purchase plan'
                : isGrace
                    ? 'Subscription ended • ${sub['daysLeftInGrace'] ?? 0}d grace left • Upgrade'
                    : isActive
                        ? '${(sub['plan'] ?? '').toString().toUpperCase()} Plan ending in ${sub['daysLeftInPlan'] ?? 0}d • Renew'
                        : 'Free Trial ending in ${sub['daysLeftInTrial'] ?? 0}d • View Plans';
            return InkWell(
              onTap: () => _maybeShowSubscriptionDialog(force: true),
              child: Container(
                width: double.infinity,
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                color: bg,
                child: Row(
                  children: [
                    Icon(
                      isLocked
                          ? Icons.lock_rounded
                          : Icons.workspace_premium_rounded,
                      size: 17,
                      color: fg,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w800,
                          color: fg,
                        ),
                      ),
                    ),
                    Icon(Icons.chevron_right_rounded, size: 18, color: fg),
                  ],
                ),
              ),
            );
          }),
        ],
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
          child: Row(
            children: [
              const Icon(Icons.receipt_long_rounded, size: 18, color: Color(0xFF2563EB)),
              const SizedBox(width: 6),
              Text(
                'Store Orders (${_orders.length})',
                style: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w800,
                  color: Color(0xFF0F172A),
                ),
              ),
            ],
          ),
        ),
            ],
          ),
        ),
      ],
      body: _buildOrdersTab(),
    );
  }

  Future<void> _respondOrderQuick(int orderId, String action) async {
    try {
      await PartnerApiService.respondStoreOrder(orderId, action);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(action == 'accept'
              ? 'Order accepted! Generating Pickup OTP & dispatching rider.'
              : 'Order rejected.'),
          backgroundColor:
              action == 'accept' ? const Color(0xFF059669) : const Color(0xFF64748B),
        ),
      );
      await _loadAll();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(e.toString().replaceFirst('Exception: ', '')),
          backgroundColor: AppColors.danger,
        ),
      );
    }
  }

  Future<void> _markOrderPacked(int orderId) async {
    try {
      await PartnerApiService.markStoreOrderPacked(orderId);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Order marked as Packed! Poster notified.'),
          backgroundColor: Color(0xFF059669),
        ),
      );
      await _loadOrders(silent: true);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(e.toString().replaceFirst('Exception: ', '')),
          backgroundColor: AppColors.danger,
        ),
      );
    }
  }

  Widget _buildOrdersTab() {
    if (_orders.isEmpty) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(24),
          child: Text(
            'No store orders yet.\nNew prepaid orders ring an alarm popup for 120 seconds.',
            textAlign: TextAlign.center,
            style: TextStyle(color: Color(0xFF64748B)),
          ),
        ),
      );
    }
    final pendingOrders = _orders.where((o) {
      final st = (o['status'] ?? '').toString().toLowerCase();
      return st == 'pending_store_acceptance' ||
          st == 'accepted_packing' ||
          st == 'packed';
    }).toList();
    final completedOrders = _orders.where((o) {
      final st = (o['status'] ?? '').toString().toLowerCase();
      return st != 'pending_store_acceptance' &&
          st != 'accepted_packing' &&
          st != 'packed';
    }).toList();

    final storeCategory =
        _activeStore?['category']?.toString() ?? 'grocery';

    ({
      Color bg,
      Color border,
      Color badgeBg,
      Color badgeText,
      String badgeLabel,
    }) orderThemeFor(Map<String, dynamic> ord) {
      final status = (ord['status'] ?? '').toString();
      final stLower = status.toLowerCase();
      final isPending = stLower == 'pending_store_acceptance';
      final isPacked = ord['packed_at'] != null || stLower == 'packed';
      final hasDp = (ord['delivery_partner_id'] ?? '').toString().isNotEmpty;
      final reachedStore = ord['reached_store_at'] != null;
      final isPendingHandover = isPacked && (reachedStore || hasDp);

      if (isPending) {
        return (
          bg: const Color(0xFFFFFBEB),
          border: const Color(0xFFF59E0B),
          badgeBg: const Color(0xFFFEF3C7),
          badgeText: const Color(0xFF92400E),
          badgeLabel: 'INCOMING • 120s',
        );
      }
      if (stLower == 'accepted_packing' && !isPacked) {
        return (
          bg: const Color(0xFFEFF6FF),
          border: const Color(0xFF2563EB),
          badgeBg: const Color(0xFFDBEAFE),
          badgeText: const Color(0xFF1D4ED8),
          badgeLabel: 'ACCEPTED',
        );
      }
      if (isPendingHandover) {
        return (
          bg: const Color(0xFFECFEFF),
          border: const Color(0xFF0891B2),
          badgeBg: const Color(0xFFCFFAFE),
          badgeText: const Color(0xFF0E7490),
          badgeLabel: 'PENDING HANDOVER',
        );
      }
      if (isPacked) {
        return (
          bg: const Color(0xFFF5F3FF),
          border: const Color(0xFF7C3AED),
          badgeBg: const Color(0xFFEDE9FE),
          badgeText: const Color(0xFF6D28D9),
          badgeLabel: 'PACKED • READY',
        );
      }
      if (stLower == 'handed_over' ||
          stLower == 'picked_up' ||
          stLower == 'delivered') {
        return (
          bg: const Color(0xFFECFDF5),
          border: const Color(0xFF059669),
          badgeBg: const Color(0xFFD1FAE5),
          badgeText: const Color(0xFF065F46),
          badgeLabel: 'HANDED OVER / DELIVERED',
        );
      }
      return (
        bg: const Color(0xFFFEF2F2),
        border: const Color(0xFFDC2626),
        badgeBg: const Color(0xFFFEE2E2),
        badgeText: const Color(0xFF991B1B),
        badgeLabel: stLower.isEmpty
            ? 'CANCELLED'
            : stLower.replaceAll('_', ' ').toUpperCase(),
      );
    }

    Future<void> openOrderDetail(Map<String, dynamic> ord) async {
      final orderId = parseSafeInt(ord['id']) ?? 0;
      await Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => _StoreOrderDetailScreen(
            initialOrder: ord,
            storeCategory: storeCategory,
            onRefreshOrder: () async {
              await _loadOrders(silent: true);
              if (orderId <= 0) return ord;
              return _orders.firstWhere(
                (o) => parseSafeInt(o['id']) == orderId,
                orElse: () => ord,
              );
            },
            onReloadHub: () => _loadAll(),
          ),
        ),
      );
      if (mounted) {
        await _loadOrders(silent: true);
      }
    }

    Widget buildOrderCard(Map<String, dynamic> ord) {
      final orderId = parseSafeInt(ord['id']) ?? 0;
      final status = ord['status']?.toString() ?? '';
      final stLower = status.toLowerCase();
      final items = StoreOrderAlarmDialog.parseItemsJson(ord['items_json']);
      final isPending = stLower == 'pending_store_acceptance';
      final isPacked = ord['packed_at'] != null || stLower == 'packed';
      final hasDp = (ord['delivery_partner_id'] ?? '').toString().isNotEmpty;
      final reachedStore = ord['reached_store_at'] != null;
      final otpVerified = ord['otp_verified_at'] != null;
      final isPendingHandover = isPacked && (reachedStore || hasDp);
      final isCompletedSuccess = stLower == 'handed_over' ||
          stLower == 'picked_up' ||
          stLower == 'delivered';
      final theme = orderThemeFor(ord);

      final itemsSummary = items.isEmpty
          ? 'Order items'
          : '${items.length} ${items.length == 1 ? 'item' : 'items'} • ${items.take(3).map((it) => '${it['name'] ?? ''} ${(it['unit'] ?? '').toString()}'.trim()).where((s) => s.isNotEmpty).join(', ')}${items.length > 3 ? '...' : ''}';

      return Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: () => openOrderDetail(ord),
          borderRadius: BorderRadius.circular(18),
          child: Container(
            margin: const EdgeInsets.only(bottom: 12),
            padding: const EdgeInsets.all(15),
            decoration: BoxDecoration(
              color: theme.bg,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: theme.border, width: 1.4),
              boxShadow: [
                BoxShadow(
                  color: theme.border.withValues(alpha: 0.10),
                  blurRadius: 10,
                  offset: const Offset(0, 3),
                ),
              ],
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      '#ORD-${ord['id']}',
                      style: const TextStyle(
                        fontSize: 16.5,
                        fontWeight: FontWeight.w900,
                        color: Color(0xFF0F172A),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 10, vertical: 4),
                        decoration: BoxDecoration(
                          color: theme.badgeBg,
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: Text(
                          theme.badgeLabel,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w800,
                            color: theme.badgeText,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  itemsSummary,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                    color: Color(0xFF1E293B),
                  ),
                ),
                if (isPending) ...[
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton(
                          onPressed: () =>
                              _respondOrderQuick(orderId, 'reject'),
                          style: OutlinedButton.styleFrom(
                            minimumSize: const Size(0, 42),
                            foregroundColor: const Color(0xFFDC2626),
                            side: const BorderSide(color: Color(0xFFDC2626)),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                          ),
                          child: const Text(
                            'Reject',
                            style: TextStyle(
                                fontWeight: FontWeight.w800, fontSize: 13.5),
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: ElevatedButton(
                          onPressed: () =>
                              _respondOrderQuick(orderId, 'accept'),
                          style: ElevatedButton.styleFrom(
                            minimumSize: const Size(0, 42),
                            backgroundColor: const Color(0xFF0F7B43),
                            foregroundColor: Colors.white,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                          ),
                          child: const Text(
                            'Accept & Pack',
                            style: TextStyle(
                                fontWeight: FontWeight.w800, fontSize: 13.5),
                          ),
                        ),
                      ),
                    ],
                  ),
                ] else if (stLower == 'accepted_packing' && !isPacked) ...[
                  const SizedBox(height: 12),
                  SizedBox(
                    width: double.infinity,
                    child: ElevatedButton(
                      onPressed: () => _markOrderPacked(orderId),
                      style: ElevatedButton.styleFrom(
                        minimumSize: const Size(0, 42),
                        backgroundColor: const Color(0xFF2563EB),
                        foregroundColor: Colors.white,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      child: const Text(
                        'Mark as Packed',
                        style: TextStyle(
                            fontWeight: FontWeight.w800, fontSize: 14),
                      ),
                    ),
                  ),
                ] else if (isPendingHandover) ...[
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          otpVerified
                              ? 'OTP Verified • Tap to Handover'
                              : 'Tap to enter 4-digit Pickup OTP',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                            color: Color(0xFF0E7490),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 12, vertical: 7),
                        decoration: BoxDecoration(
                          color: const Color(0xFF0891B2),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Text(
                          otpVerified ? 'Handover' : 'Verify & Handover',
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w800,
                            color: Colors.white,
                          ),
                        ),
                      ),
                    ],
                  ),
                ] else if (isPacked) ...[
                  const SizedBox(height: 8),
                  const Row(
                    children: [
                      Icon(Icons.schedule_rounded,
                          size: 15, color: Color(0xFF6D28D9)),
                      SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          'Waiting for delivery partner assignment',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                            color: Color(0xFF475569),
                          ),
                        ),
                      ),
                    ],
                  ),
                ] else if (isCompletedSuccess) ...[
                  const SizedBox(height: 10),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        'Completed • ${items.length} items',
                        style: const TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                          color: Color(0xFF475569),
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 10, vertical: 5),
                        decoration: BoxDecoration(
                          color: const Color(0xFF059669),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          'Payout ₹${ord['items_total']}',
                          style: const TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w800,
                            color: Colors.white,
                          ),
                        ),
                      ),
                    ],
                  ),
                ] else ...[
                  const SizedBox(height: 10),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text(
                        'Tap to view order details',
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                          color: Color(0xFF64748B),
                        ),
                      ),
                      Text(
                        '₹${ord['items_total']}',
                        style: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w800,
                          color: Color(0xFF991B1B),
                        ),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ),
      );
    }

    return RefreshIndicator(
      onRefresh: _loadOrders,
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Row(
            children: [
              const Flexible(
                child: Text(
                  'Incoming & Active Orders',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w900,
                    color: Color(0xFF0F172A),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: const BoxDecoration(
                  color: Color(0xFF2563EB),
                  shape: BoxShape.circle,
                ),
                child: Text(
                  '${pendingOrders.length}',
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 12,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          if (pendingOrders.isEmpty)
            const Padding(
              padding: EdgeInsets.only(bottom: 16),
              child: Text('No pending orders right now.', style: TextStyle(color: Color(0xFF64748B))),
            )
          else
            ...pendingOrders.map(buildOrderCard),
          const SizedBox(height: 10),
          Text(
            'Completed & Past Orders (${completedOrders.length})',
            style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 8),
          if (completedOrders.isEmpty)
            const Text('No completed orders yet.', style: TextStyle(color: Color(0xFF64748B)))
          else
            ...completedOrders.map(buildOrderCard),
        ],
      ),
    );
  }

  Widget _buildCatalogTab(String storeCategory) {
    final categories = <String>{'All'};
    for (final p in _products) {
      categories.add(storeProductCategoryLabel(p, storeCategory));
    }
    final activeCat = categories.contains(_selectedCatalogCategory)
        ? _selectedCatalogCategory
        : 'All';
    final query = _catalogSearch.trim().toLowerCase();
    final filtered = _products.where((p) {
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
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 6),
          child: Row(
            children: [
              Expanded(
                child: ElevatedButton.icon(
                  icon: const Icon(Icons.playlist_add_rounded, size: 18),
                  label: const FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text('Add Master Catalog', maxLines: 1),
                  ),
                  style: ElevatedButton.styleFrom(
                    minimumSize: const Size(0, 44),
                    backgroundColor: const Color(0xFF2563EB),
                    foregroundColor: Colors.white,
                  ),
                  onPressed: _showAddFromMasterCatalog,
                ),
              ),
              const SizedBox(width: 8),
              OutlinedButton.icon(
                icon: const Icon(Icons.add_rounded, size: 18),
                label: const Text('Custom'),
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(0, 44),
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                ),
                onPressed: () => _showAddCustomProductDialog(storeCategory),
              ),
            ],
          ),
        ),
        if (_products.isNotEmpty) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 6),
            child: TextField(
              onChanged: (v) => setState(() => _catalogSearch = v),
              decoration: InputDecoration(
                hintText: 'Search your store catalog...',
                prefixIcon: const Icon(Icons.search_rounded, size: 20),
                filled: true,
                fillColor: Colors.white,
                isDense: true,
                contentPadding: const EdgeInsets.symmetric(vertical: 10),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: const BorderSide(color: OnboardingPalette.border),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: const BorderSide(color: OnboardingPalette.border),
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
                          color: selected ? Colors.white : OnboardingPalette.ink,
                        ),
                      ),
                      selected: selected,
                      selectedColor: const Color(0xFF2563EB),
                      backgroundColor: Colors.white,
                      onSelected: (_) =>
                          setState(() => _selectedCatalogCategory = cat),
                    ),
                  );
                }).toList(),
              ),
            ),
        ],
        Expanded(
          child: filtered.isEmpty
              ? Center(
                  child: Text(
                    _products.isEmpty
                        ? 'No products added yet.'
                        : 'No matching catalog items.',
                    style: const TextStyle(color: OnboardingPalette.subInk),
                  ),
                )
              : GridView.builder(
                  padding: const EdgeInsets.fromLTRB(16, 10, 16, 20),
                  gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: 2,
                    mainAxisSpacing: 10,
                    crossAxisSpacing: 10,
                    childAspectRatio: 0.64,
                  ),
                  itemCount: filtered.length,
                  itemBuilder: (_, i) {
                    final p = filtered[i];
                    final inStock = p['in_stock'] != false;
                    return InkWell(
                      borderRadius: BorderRadius.circular(16),
                      onTap: () => _showEditProductSheet(p),
                      child: Container(
                        padding: const EdgeInsets.all(11),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(
                            color: inStock
                                ? const Color(0xFFE2E8F0)
                                : const Color(0xFFFCA5A5),
                          ),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Center(
                              child: StoreProductThumbnail(
                                storeCategory: storeCategory,
                                item: p,
                                size: 60,
                                borderRadius: 12,
                              ),
                            ),
                            const SizedBox(height: 8),
                            Text(
                              '${p['name']} (${p['unit'] ?? '1 pc'})',
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontWeight: FontWeight.w800,
                                fontSize: 13,
                                color: Color(0xFF0F172A),
                                height: 1.2,
                              ),
                            ),
                            const SizedBox(height: 4),
                            // Price + "Edit Price" Row (Mockup 1)
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Expanded(
                                  child: Text(
                                    '₹${p['price']}',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 15,
                                      fontWeight: FontWeight.w900,
                                      color: Color(0xFF0F172A),
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 4),
                                InkWell(
                                  onTap: () => _showEditProductSheet(p),
                                  child: const Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(Icons.edit_outlined,
                                          size: 13, color: Color(0xFF475569)),
                                      SizedBox(width: 2),
                                      Text(
                                        'Edit Price',
                                        style: TextStyle(
                                          fontSize: 11,
                                          fontWeight: FontWeight.w600,
                                          color: Color(0xFF475569),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                            const Divider(height: 12, color: Color(0xFFE2E8F0)),
                            const Spacer(),
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Flexible(
                                  child: Text(
                                    inStock ? 'In Stock' : 'Out of Stock',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w800,
                                      color: inStock
                                          ? const Color(0xFF166534)
                                          : const Color(0xFF991B1B),
                                    ),
                                  ),
                                ),
                                SizedBox(
                                  height: 26,
                                  child: Transform.scale(
                                    scale: 0.72,
                                    alignment: Alignment.centerRight,
                                    child: Switch(
                                      value: inStock,
                                      activeThumbColor: const Color(0xFF15803D),
                                      onChanged: (v) => _toggleProductStock(p, v),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }
}

class _HeroMetricPill extends StatelessWidget {
  final String label;
  final String value;
  const _HeroMetricPill({required this.label, required this.value});

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.88),
          borderRadius: BorderRadius.circular(20),
        ),
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                '$label ',
                style: const TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: Color(0xFF1E293B),
                ),
              ),
              Text(
                value,
                style: const TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w900,
                  color: Color(0xFF0F172A),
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
    final isActivePrep = stLower == 'accepted_packing' || stLower == 'packed';
    final isPendingHandover = isPacked && (reachedStore || hasDp);

    final Color bg;
    final Color border;
    final Color badgeBg;
    final Color badgeText;
    final String badgeLabel;
    if (isPending) {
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
