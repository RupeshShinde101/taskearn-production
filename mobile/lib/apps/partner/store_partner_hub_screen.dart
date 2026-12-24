import 'dart:async';
import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:go_router/go_router.dart';
import 'package:socket_io_client/socket_io_client.dart' as io;
import '../../core/services/app_socket_helper.dart';
import '../../core/services/partner_api_service.dart';
import '../../theme/app_theme.dart';
import 'onboarding/partner_onboarding_helpers.dart';
import 'store_order_alarm_dialog.dart';
import 'store_subscription_dialog.dart';
import 'widgets/garage_home_dashboard.dart';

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
  List<Map<String, dynamic>> _garageMasterServices = [];
  String _catalogSearch = '';
  String _selectedCatalogCategory = 'All';
  List<Map<String, dynamic>> _orders = [];
  List<Map<String, dynamic>> _availableVehicleTasks = [];
  String _garageTasksTab = 'all'; // 'all' | 'available' | 'bookings'
  bool _loadingOrders = false;
  bool _initialOrdersLoaded = false;
  Timer? _pollTimer;
  io.Socket? _socket;
  final Set<int> _shownAlarmOrderIds = {};
  final Set<int> _shownAvailableTaskIds = {};
  bool _subPopupShownForSession = false;

  Future<void> _maybeShowSubscriptionDialog({bool force = false}) async {
    final store = _activeStore;
    if (store == null || !mounted) return;
    if ((store['category'] ?? '').toString().toLowerCase() == 'garage') return;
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
          if (widget.catalogOnly) {
            await _loadProducts();
          } else if (widget.ordersOnly) {
            await _loadOrders();
          } else {
            await Future.wait([_loadProducts(), _loadOrders()]);
          }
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
      final isGarage =
          (_activeStore!['category'] ?? '').toString().toLowerCase() == 'garage';
      if (isGarage) {
        var list = await PartnerApiService.getMasterProducts(category: 'garage');
        final rawTypes = _activeStore!['garageVehicleTypes'] ??
            _activeStore!['garage_vehicle_types'];
        if (rawTypes is List && rawTypes.isNotEmpty) {
          final allowed =
              rawTypes.map((e) => e.toString().toLowerCase()).toSet();
          list = list.where((it) {
            final nm = (it['name'] ?? '').toString().toLowerCase();
            if (nm.startsWith('bike ') && !allowed.contains('bike')) return false;
            if (nm.startsWith('scooty ') && !allowed.contains('scooty')) {
              return false;
            }
            if (nm.startsWith('car ') && !allowed.contains('car')) return false;
            return true;
          }).toList();
        }
        if (mounted) setState(() => _garageMasterServices = list);
      } else {
        final prods = await PartnerApiService.getStoreProducts(storeId);
        if (mounted) setState(() => _products = prods);
      }
    } catch (_) {
    } finally {
      _loadingOrders = false;
    }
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
    if (_activeStore == null || _loadingOrders) return;
    final storeId = parseSafeInt(_activeStore!['id']) ?? 0;
    if (storeId <= 0) return;
    _loadingOrders = true;
    try {
      final isGarage =
          (_activeStore!['category'] ?? '').toString().toLowerCase() == 'garage';
      final rawTypes = _activeStore!['garageVehicleTypes'] ??
          _activeStore!['garage_vehicle_types'];
      final gTypes = rawTypes is List
          ? rawTypes.map((e) => e.toString().toLowerCase().trim()).toList()
          : null;
      final ownerId = _activeStore!['owner_partner_id']?.toString();
      final res = await PartnerApiService.getStoreOrdersWithAvailable(
        storeId,
        isGarage: isGarage,
        garageVehicleTypes: gTypes,
        ownerId: ownerId,
      );
      final orders = res.orders;
      if (!mounted) return;
      setState(() {
        _orders = orders;
        _availableVehicleTasks = res.availableTasks;
      });
      bool alarmTriggered = false;
      for (final ord in orders) {
        if (ord['status'] == 'pending_store_acceptance') {
          final oid = parseSafeInt(ord['id']) ?? 0;
          if (oid > 0 && !_shownAlarmOrderIds.contains(oid)) {
            alarmTriggered = true;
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
      if (!alarmTriggered &&
          (_activeStore?['category'] ?? '').toString().toLowerCase() ==
              'garage') {
        if (!_initialOrdersLoaded) {
          // Record existing tasks on initial load so popups only trigger for NEW tasks.
          for (final t in res.availableTasks) {
            final tid = parseSafeInt(t['id']) ?? 0;
            if (tid > 0) _shownAvailableTaskIds.add(tid);
          }
        } else {
          for (final t in res.availableTasks) {
            final tid = parseSafeInt(t['id']) ?? 0;
            if (tid > 0 && !_shownAvailableTaskIds.contains(tid)) {
              _showAvailableGarageTaskPopup(t);
              break;
            }
          }
        }
      }
      _initialOrdersLoaded = true;
    } catch (_) {
    } finally {
      _loadingOrders = false;
    }
  }

  Future<void> _showAvailableGarageTaskPopup(Map<String, dynamic> task) async {
    final tid = parseSafeInt(task['id']) ?? 0;
    if (tid <= 0 || _shownAvailableTaskIds.contains(tid) || !mounted) return;
    _shownAvailableTaskIds.add(tid);

    final vt = (task['vehicleType'] ?? '').toString().trim().toLowerCase();
    final itemsJson = task['items_json'] ??
        [
          {
            'isGarageService': true,
            'vehicleType': vt,
            'name': (task['title'] ?? 'Vehicle Service').toString(),
            'unit': '1 service',
            'quantity': 1,
            'lineTotal': task['price'] ?? 0,
          }
        ];

    final res = await StoreOrderAlarmDialog.showOnceIfUnseen(context, {
      'storeOrderId': 0,
      'taskId': tid,
      'itemsTotal': task['price'] ?? 0,
      'itemsJson': itemsJson,
    });
    if (mounted) {
      await _loadOrders(silent: true);
      if (res != null && res['action'] == 'accept' && mounted) {
        context.push('/task-in-progress/$tid');
      }
    }
  }

  Future<void> _triggerAlarmForOrderMap(Map<String, dynamic> data) async {
    final oid = int.tryParse(data['storeOrderId']?.toString() ?? '') ?? 0;
    if (oid <= 0 || _shownAlarmOrderIds.contains(oid)) return;
    _shownAlarmOrderIds.add(oid);

    if (!mounted) return;
    await StoreOrderAlarmDialog.showOnceIfUnseen(context, data);
    if (mounted) {
      await _loadOrders(silent: true);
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
    final created = await showModalBottomSheet<Map<String, dynamic>>(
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
                    final res = await PartnerApiService.createStore(
                      storeName: nameCtrl.text.trim(),
                      category: category,
                      address: addrCtrl.text.trim(),
                      lat: lat ?? 18.5204,
                      lng: lng ?? 73.8567,
                      kycDocUrl: docCtrl.text.trim().isNotEmpty ? docCtrl.text.trim() : null,
                    );
                    if (ctx.mounted) Navigator.pop(ctx, res);
                  },
                  child: const Text('Submit Store for Verification'),
                ),
              ],
            ),
          ),
        ),
      ),
    );

    if (created is Map<String, dynamic> && mounted) {
      final createdMap = created;
      await _loadAll();
      if (!mounted) return;
      if (category.toLowerCase() != 'garage') {
        final storeName = nameCtrl.text.trim();
        final wantUpgrade = await StoreTrialActivatedDialog.show(
          context,
          storeName: storeName,
        );
        if (wantUpgrade == true && mounted) {
          final storeMap = createdMap['store'] is Map
              ? Map<String, dynamic>.from(createdMap['store'] as Map)
              : (_activeStore ?? <String, dynamic>{});
          final sid = parseSafeInt(createdMap['storeId'] ?? storeMap['id']) ?? 0;
          if (sid > 0) {
            final sub = storeMap['subscription'] is Map
                ? Map<String, dynamic>.from(storeMap['subscription'] as Map)
                : <String, dynamic>{
                    'status': 'trial',
                    'plan': 'trial',
                    'daysLeftInTrial': 90,
                    'canDismissPopup': true,
                  };
            await StoreSubscriptionDialog.show(
              context,
              storeId: sid,
              storeName: storeName,
              subscription: sub,
            );
          }
        }
      }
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
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
                    child: Text(
                      cat.toLowerCase() == 'garage'
                          ? 'Add Services from Master Catalog'
                          : 'Add Products from Master Catalog',
                      style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                    child: TextField(
                      decoration: InputDecoration(
                        hintText: cat.toLowerCase() == 'garage'
                            ? 'Search Bike, Scooty, Car services...'
                            : 'Search catalog items...',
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
                              return CheckboxListTile(
                                value: isChecked,
                                secondary: StoreProductThumbnail(
                                  storeCategory: cat,
                                  item: m,
                                  size: 44,
                                  borderRadius: 8,
                                ),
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
    final catStr = store['category']?.toString() ?? 'grocery';
    if (widget.catalogOnly) {
      if (catStr.toLowerCase() == 'garage') {
        return _buildGarageServiceCardsTab(store);
      }
      return _buildCatalogTab(catStr);
    }
    if (widget.ordersOnly) {
      return _buildOrdersTab();
    }
    final isOpen = store['is_open'] == true;
    final isVerified = store['is_verified'] == true;
    final storeCat = (store['category'] ?? 'grocery').toString().toLowerCase();
    final isGarageCat = storeCat == 'garage';
    final isGroceryCat = storeCat == 'grocery' || storeCat == 'groceries';
    final isShoppingCat = storeCat == 'shopping' || storeCat == 'clothing';
    final rawGarageTypes =
        store['garageVehicleTypes'] ?? store['garage_vehicle_types'];
    final garageTypesLabel = rawGarageTypes is List && rawGarageTypes.isNotEmpty
        ? rawGarageTypes
            .map((e) {
              final s = e.toString().trim();
              return s.isEmpty
                  ? ''
                  : '${s[0].toUpperCase()}${s.substring(1)}';
            })
            .where((s) => s.isNotEmpty)
            .join(' • ')
        : 'Bike • Scooty • Car';
    final storeCatLabel = isGroceryCat
        ? 'Grocery & Kirana'
        : isShoppingCat
            ? 'Shopping & Retail'
            : formatPartnerSubcategoryLabel(storeCat);
    final ratingVal = double.tryParse(store['rating']?.toString() ?? '5.0') ?? 5.0;
    final storeEarnings = _orders.fold<double>(0.0, (sum, o) {
      final st = (o['status'] ?? '').toString().toLowerCase();
      if (st == 'rejected' || st == 'cancelled') return sum;
      final val = double.tryParse((o['items_total'] ?? o['itemsTotal'] ?? 0).toString()) ?? 0.0;
      return sum + val;
    });
    final subMap = store['subscription'] is Map
        ? Map<String, dynamic>.from(store['subscription'] as Map)
        : null;
    final isTrialActive = (subMap?['status'] ?? 'trial').toString() == 'trial';

    return NestedScrollView(
      headerSliverBuilder: (context, _) => [
        SliverToBoxAdapter(
          child: Column(
            children: [
              if (isGarageCat)
                GarageHomeDashboard(
                  garageName: (store['store_name'] ?? 'Garage').toString(),
                  ownerName: (store['owner_name'] ?? 'Partner').toString(),
                  vehicleTypesLabel: garageTypesLabel,
                  isVerified: isVerified,
                  isOpen: isOpen,
                  earnings: storeEarnings,
                  tasksCount: _orders.length + _availableVehicleTasks.length,
                  rating: ratingVal,
                  onToggleOpen: (v) async {
                    final sid = parseSafeInt(store['id']) ?? 0;
                    if (sid <= 0) return;
                    await PartnerApiService.toggleStoreOpen(sid, v);
                    await _loadAll();
                  },
                  onNotificationsTap: () => context.push('/notifications'),
                  onVehicleTasksTap: () => context.go('/store-hub'),
                  onMyJobsTap: () => context.go('/my-tasks'),
                  onPayoutsTap: () => context.push('/wallet'),
                  onSettingsTap: () =>
                      context.push('/partner-account-settings'),
                )
              else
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
                            Flexible(
                              child: Text(
                                store['store_name'].toString(),
                                maxLines: 2,
                                softWrap: true,
                                style: const TextStyle(
                                  fontSize: 19,
                                  fontWeight: FontWeight.w900,
                                  color: Color(0xFF0F172A),
                                  letterSpacing: -0.3,
                                ),
                              ),
                            ),
                            if (isVerified) ...[
                              const SizedBox(width: 5),
                              const Icon(Icons.verified_rounded,
                                  color: Color(0xFF059669), size: 18),
                            ],
                          ],
                        ),
                        const SizedBox(height: 5),
                        Wrap(
                          spacing: 6,
                          runSpacing: 4,
                          children: [
                            if (isTrialActive && !isGarageCat)
                              Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 8, vertical: 3),
                                decoration: BoxDecoration(
                                  color: const Color(0xFFECFDF5),
                                  borderRadius: BorderRadius.circular(12),
                                ),
                                child: const Text(
                                  '90-Day Trial Active',
                                  style: TextStyle(
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.w700,
                                    color: Color(0xFF047857),
                                  ),
                                ),
                              ),
                            if (isGarageCat)
                              Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 8, vertical: 3),
                                decoration: BoxDecoration(
                                  color: const Color(0xFFEFF6FF),
                                  borderRadius: BorderRadius.circular(12),
                                ),
                                child: Text(
                                  garageTypesLabel,
                                  style: const TextStyle(
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.w700,
                                    color: Color(0xFF1D4ED8),
                                  ),
                                ),
                              ),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 8, vertical: 3),
                              decoration: BoxDecoration(
                                color: isGroceryCat
                                    ? const Color(0xFFEFF6FF)
                                    : isShoppingCat
                                        ? const Color(0xFFEEF2FF)
                                        : const Color(0xFFF1F5F9),
                                borderRadius: BorderRadius.circular(12),
                              ),
                              child: Text(
                                storeCatLabel,
                                style: TextStyle(
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w700,
                                  color: isGroceryCat
                                      ? const Color(0xFF1D4ED8)
                                      : isShoppingCat
                                          ? const Color(0xFF4338CA)
                                          : const Color(0xFF475569),
                                ),
                              ),
                            ),
                          ],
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
              const SizedBox(height: 14),
              // 3-Column Stats Row
              Row(
                children: [
                  Expanded(
                    child: _StoreStatCard(
                      icon: isGarageCat
                          ? Icons.car_repair_rounded
                          : Icons.shopping_bag_rounded,
                      iconColor: const Color(0xFF2563EB),
                      iconBg: const Color(0xFFEFF6FF),
                      value: isGarageCat
                          ? '${_orders.length + _availableVehicleTasks.length}'
                          : '${_orders.length}',
                      label: isGarageCat ? 'Tasks' : 'Orders',
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: _StoreStatCard(
                      icon: Icons.account_balance_wallet_rounded,
                      iconColor: const Color(0xFF059669),
                      iconBg: const Color(0xFFECFDF5),
                      value: '₹${storeEarnings.toStringAsFixed(0)}',
                      label: 'Earnings',
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: _StoreStatCard(
                      icon: Icons.star_rounded,
                      iconColor: const Color(0xFFF59E0B),
                      iconBg: const Color(0xFFFEF3C7),
                      value: '${ratingVal.toStringAsFixed(1)} ★',
                      label: 'Rating',
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              // 2x2 Quick Actions Grid
              if (isGarageCat)
                Row(
                  children: [
                    Expanded(
                      child: _StoreQuickActionTile(
                        icon: Icons.car_repair_rounded,
                        iconColor: const Color(0xFF2563EB),
                        iconBg: const Color(0xFFEFF6FF),
                        label: 'Service Cards',
                        onTap: () => context.go('/store-catalog'),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: _StoreQuickActionTile(
                        icon: Icons.assignment_rounded,
                        iconColor: const Color(0xFF059669),
                        iconBg: const Color(0xFFECFDF5),
                        label: 'Vehicle Tasks',
                        onTap: () => context.go('/store-hub'),
                      ),
                    ),
                  ],
                )
              else
                Row(
                  children: [
                    Expanded(
                      child: _StoreQuickActionTile(
                        icon: Icons.playlist_add_rounded,
                        iconColor: const Color(0xFF059669),
                        iconBg: const Color(0xFFECFDF5),
                        label: 'Add from Master Catalog',
                        onTap: _showAddFromMasterCatalog,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: _StoreQuickActionTile(
                        icon: Icons.inventory_2_rounded,
                        iconColor: const Color(0xFF2563EB),
                        iconBg: const Color(0xFFEFF6FF),
                        label: 'Manage Stock',
                        onTap: () => context.go('/store-catalog'),
                      ),
                    ),
                  ],
                ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: _StoreQuickActionTile(
                      icon: Icons.account_balance_rounded,
                      iconColor: const Color(0xFF4F46E5),
                      iconBg: const Color(0xFFEEF2FF),
                      label: isGarageCat ? 'Service Payouts' : 'Store Payouts',
                      onTap: () => context.push('/wallet'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: _StoreQuickActionTile(
                      icon: Icons.store_mall_directory_rounded,
                      iconColor: const Color(0xFF059669),
                      iconBg: const Color(0xFFECFDF5),
                      label: 'Account Settings',
                      onTap: () => context.push('/partner-account-settings'),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        if (!isGarageCat && store['subscription'] is Map) ...[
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
                        maxLines: 2,
                        softWrap: true,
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
              Icon(
                isGarageCat ? Icons.car_repair_rounded : Icons.receipt_long_rounded,
                size: 18,
                color: const Color(0xFF2563EB),
              ),
              const SizedBox(width: 6),
              Text(
                isGarageCat
                    ? 'Vehicle Tasks (${_orders.length + _availableVehicleTasks.length})'
                    : 'Store Orders (${_orders.length})',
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

  Future<void> _acceptAvailableVehicleTask(int taskId) async {
    try {
      await PartnerApiService.acceptGarageServiceTask(taskId);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Vehicle service accepted! Opening task workflow...'),
          backgroundColor: Color(0xFF059669),
        ),
      );
      await _loadOrders(silent: true);
      if (mounted) {
        context.push('/task-in-progress/$taskId');
      }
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
    final isGarage =
        (_activeStore?['category'] ?? '').toString().toLowerCase() == 'garage';
    if (!isGarage && _orders.isEmpty) {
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
      final taskId = parseSafeInt(ord['task_id']) ?? 0;
      final status = ord['status']?.toString() ?? '';
      final stLower = status.toLowerCase();
      final taskStLower = (ord['task_status'] ?? '').toString().toLowerCase();
      final items = StoreOrderAlarmDialog.parseItemsJson(ord['items_json']);
      final isPending = stLower == 'pending_store_acceptance';
      final isPacked = ord['packed_at'] != null || stLower == 'packed';
      final hasDp = (ord['delivery_partner_id'] ?? '').toString().isNotEmpty;
      final reachedStore = ord['reached_store_at'] != null;
      final otpVerified = ord['otp_verified_at'] != null;
      final isPendingHandover = isPacked && (reachedStore || hasDp);
      final isCompletedSuccess = stLower == 'handed_over' ||
          stLower == 'picked_up' ||
          stLower == 'delivered' ||
          taskStLower == 'completed';
      final theme = isGarage
          ? (isPending
              ? (
                  bg: const Color(0xFFFFFBEB),
                  border: const Color(0xFFF59E0B),
                  badgeBg: const Color(0xFFFEF3C7),
                  badgeText: const Color(0xFF92400E),
                  badgeLabel: 'NEW OFFER • 120s',
                )
              : isCompletedSuccess
                  ? (
                      bg: const Color(0xFFECFDF5),
                      border: const Color(0xFF059669),
                      badgeBg: const Color(0xFFD1FAE5),
                      badgeText: const Color(0xFF065F46),
                      badgeLabel: 'COMPLETED • PAID',
                    )
                  : (stLower == 'rejected' ||
                          stLower == 'cancelled' ||
                          stLower == 'expired' ||
                          stLower == 'taken_by_other')
                      ? (
                          bg: const Color(0xFFFEF2F2),
                          border: const Color(0xFFDC2626),
                          badgeBg: const Color(0xFFFEE2E2),
                          badgeText: const Color(0xFF991B1B),
                          badgeLabel: stLower.replaceAll('_', ' ').toUpperCase(),
                        )
                      : (
                          bg: const Color(0xFFEFF6FF),
                          border: const Color(0xFF2563EB),
                          badgeBg: const Color(0xFFDBEAFE),
                          badgeText: const Color(0xFF1D4ED8),
                          badgeLabel: 'BOOKED • IN PROGRESS',
                        ))
          : orderThemeFor(ord);

      final itemsSummary = isGarage
          ? (ord['title']?.toString().isNotEmpty == true
              ? ord['title'].toString()
              : (items.isNotEmpty ? items.first['name'].toString() : 'Vehicle Service'))
          : items.isEmpty
              ? 'Order items'
              : '${items.length} ${items.length == 1 ? 'item' : 'items'} • ${items.take(3).map((it) => '${it['name'] ?? ''} ${(it['unit'] ?? '').toString()}'.trim()).where((s) => s.isNotEmpty).join(', ')}${items.length > 3 ? '...' : ''}';

      return Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: () {
            if (isGarage && taskId > 0 && !isPending) {
              context.push('/task-in-progress/$taskId');
            } else {
              openOrderDetail(ord);
            }
          },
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
                      isGarage && taskId > 0
                          ? 'Task #$taskId'
                          : '#ORD-${ord['id']}',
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
                          child: Text(
                            isGarage ? 'Accept Service' : 'Accept & Pack',
                            style: const TextStyle(
                                fontWeight: FontWeight.w800, fontSize: 13.5),
                          ),
                        ),
                      ),
                    ],
                  ),
                ] else if (isGarage && !isCompletedSuccess && taskId > 0) ...[
                  const SizedBox(height: 12),
                  SizedBox(
                    width: double.infinity,
                    child: ElevatedButton.icon(
                      icon: const Icon(Icons.build_circle_outlined, size: 18),
                      onPressed: () => context.push('/task-in-progress/$taskId'),
                      style: ElevatedButton.styleFrom(
                        minimumSize: const Size(0, 42),
                        backgroundColor: const Color(0xFF2563EB),
                        foregroundColor: Colors.white,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      label: const Text(
                        'Open Task & Complete',
                        style: TextStyle(
                            fontWeight: FontWeight.w800, fontSize: 14),
                      ),
                    ),
                  ),
                ] else if (!isGarage && stLower == 'accepted_packing' && !isPacked) ...[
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
                ] else if (!isGarage && isPendingHandover) ...[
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
        padding: EdgeInsets.fromLTRB(
            16, 16, 16, MediaQuery.of(context).padding.bottom + 24),
        children: [
          if (isGarage) ...[
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Row(
                children: [
                  for (final tab in [
                    ('all', 'All'),
                    ('available', 'Available (${_availableVehicleTasks.length})'),
                    ('bookings', 'Bookings (${_orders.length})'),
                  ])
                    Expanded(
                      child: Padding(
                        padding: EdgeInsets.only(right: tab.$1 == 'bookings' ? 0 : 8),
                        child: ChoiceChip(
                          label: SizedBox(
                            width: double.infinity,
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text(
                                tab.$2,
                                maxLines: 1,
                                softWrap: false,
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w800,
                                  color: _garageTasksTab == tab.$1
                                      ? Colors.white
                                      : const Color(0xFF0F172A),
                                ),
                              ),
                            ),
                          ),
                          selected: _garageTasksTab == tab.$1,
                          selectedColor: const Color(0xFF2563EB),
                          backgroundColor: Colors.white,
                          onSelected: (_) =>
                              setState(() => _garageTasksTab = tab.$1),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ],
          if (isGarage &&
              (_garageTasksTab == 'all' || _garageTasksTab == 'available')) ...[
            Row(
              children: [
                const Icon(Icons.car_repair_rounded,
                    size: 19, color: Color(0xFF2563EB)),
                const SizedBox(width: 6),
                const Flexible(
                  child: Text(
                    'Available Vehicle Tasks',
                    softWrap: true,
                    style: TextStyle(
                      fontSize: 16.5,
                      fontWeight: FontWeight.w900,
                      color: Color(0xFF0F172A),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                  decoration: const BoxDecoration(
                    color: Color(0xFF059669),
                    shape: BoxShape.circle,
                  ),
                  child: Text(
                    '${_availableVehicleTasks.length}',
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
            if (_availableVehicleTasks.isEmpty)
              Container(
                margin: const EdgeInsets.only(bottom: 14),
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: const Color(0xFFE2E8F0)),
                ),
                child: const Text(
                  'No available vehicle service tasks matching your garage right now.',
                  style: TextStyle(fontSize: 12.5, color: Color(0xFF64748B)),
                ),
              )
            else
              ..._availableVehicleTasks.map((t) {
              final tid = parseSafeInt(t['id']) ?? 0;
              final vt = (t['vehicleType'] ?? '').toString().trim();
              final vtLabel = vt.isEmpty
                  ? 'Vehicle'
                  : '${vt[0].toUpperCase()}${vt.substring(1)}';
              final price = t['price'] ?? 0;
              final dist = t['distanceKm'];
              return Container(
                margin: const EdgeInsets.only(bottom: 12),
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: const Color(0xFFEFF6FF),
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(
                      color: const Color(0xFF2563EB), width: 1.4),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 8, vertical: 3),
                          decoration: BoxDecoration(
                            color: const Color(0xFF2563EB),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Text(
                            vtLabel,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 11,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        if (dist != null)
                          Text(
                            '$dist km away',
                            style: const TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w700,
                              color: Color(0xFF1D4ED8),
                            ),
                          ),
                        const Spacer(),
                        Text(
                          '₹$price',
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w900,
                            color: Color(0xFF0F172A),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Text(
                      (t['title'] ?? 'Vehicle Service').toString(),
                      maxLines: 4,
                      softWrap: true,
                      style: const TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w800,
                        color: Color(0xFF0F172A),
                      ),
                    ),
                    if ((t['location_address'] ?? '')
                        .toString()
                        .isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(
                        t['location_address'].toString(),
                        maxLines: 4,
                        softWrap: true,
                        style: const TextStyle(
                          fontSize: 12,
                          color: Color(0xFF475569),
                        ),
                      ),
                    ],
                    const SizedBox(height: 10),
                    SizedBox(
                      width: double.infinity,
                      child: ElevatedButton.icon(
                        icon: const Icon(Icons.check_circle_outline_rounded,
                            size: 18),
                        label: const Text('Accept Service'),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFF059669),
                          foregroundColor: Colors.white,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                        onPressed: tid > 0
                            ? () => _acceptAvailableVehicleTask(tid)
                            : null,
                      ),
                    ),
                  ],
                ),
              );
            }),
            const SizedBox(height: 8),
          ],
          if (!isGarage ||
              _garageTasksTab == 'all' ||
              _garageTasksTab == 'bookings') ...[
          Row(
            children: [
              Flexible(
                child: Text(
                  isGarage
                      ? 'Bookings (Accepted & Booked)'
                      : 'Incoming & Active Orders',
                  maxLines: 2,
                  softWrap: true,
                  style: const TextStyle(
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
            Padding(
              padding: const EdgeInsets.only(bottom: 16),
              child: Text(
                isGarage
                    ? 'No accepted or booked tasks yet.'
                    : 'No pending orders right now.',
                style: const TextStyle(color: Color(0xFF64748B)),
              ),
            )
          else
            ...pendingOrders.map(buildOrderCard),
          const SizedBox(height: 10),
          Text(
            isGarage
                ? 'Completed & Past Bookings (${completedOrders.length})'
                : 'Completed & Past Orders (${completedOrders.length})',
            style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 8),
          if (completedOrders.isEmpty)
            Text(
              isGarage
                  ? 'No completed bookings yet.'
                  : 'No completed orders yet.',
              style: const TextStyle(color: Color(0xFF64748B)),
            )
          else
            ...completedOrders.map(buildOrderCard),
          ],
        ],
      ),
    );
  }

  Widget _buildGarageServiceCardsTab(Map<String, dynamic> store) {
    final rawTypes =
        store['garageVehicleTypes'] ?? store['garage_vehicle_types'];
    final typesLabel = rawTypes is List && rawTypes.isNotEmpty
        ? rawTypes
            .map((e) {
              final s = e.toString().trim();
              return s.isEmpty
                  ? ''
                  : '${s[0].toUpperCase()}${s.substring(1)}';
            })
            .where((s) => s.isNotEmpty)
            .join(' • ')
        : 'Bike • Scooty • Car';

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 6),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: OnboardingPalette.border),
            ),
            child: Row(
              children: [
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: const Color(0xFFEFF6FF),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: const Icon(
                    Icons.car_repair_rounded,
                    color: Color(0xFF2563EB),
                    size: 22,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Garage Service Cards',
                        style: TextStyle(
                          fontSize: 15.5,
                          fontWeight: FontWeight.w800,
                          color: Color(0xFF0F172A),
                        ),
                      ),
                      Text(
                        '$typesLabel • Fixed Poster App Rates',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: Color(0xFF475569),
                        ),
                      ),
                    ],
                  ),
                ),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                  decoration: BoxDecoration(
                    color: const Color(0xFFEFF6FF),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Text(
                    '${_garageMasterServices.length} Services',
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w800,
                      color: Color(0xFF1D4ED8),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        Expanded(
          child: _garageMasterServices.isEmpty
              ? const Center(
                  child: Text(
                    'Loading service cards...',
                    style: TextStyle(color: OnboardingPalette.subInk),
                  ),
                )
              : GridView.builder(
                  padding: EdgeInsets.fromLTRB(
                    16,
                    8,
                    16,
                    MediaQuery.of(context).padding.bottom + 88,
                  ),
                  gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: 2,
                    mainAxisSpacing: 10,
                    crossAxisSpacing: 10,
                    childAspectRatio: 0.88,
                  ),
                  itemCount: _garageMasterServices.length,
                  itemBuilder: (_, i) {
                    final s = _garageMasterServices[i];
                    final nm = (s['name'] ?? '').toString();
                    final price = double.tryParse(
                            (s['default_price'] ?? s['price'] ?? 0)
                                .toString()) ??
                        0;
                    final nmLow = nm.toLowerCase();
                    final vBadge = nmLow.startsWith('bike ')
                        ? 'Bike'
                        : nmLow.startsWith('scooty ')
                            ? 'Scooty'
                            : nmLow.startsWith('car ')
                                ? 'Car'
                                : 'All';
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
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              StoreProductThumbnail(
                                storeCategory: 'garage',
                                item: s,
                                size: 48,
                                borderRadius: 10,
                              ),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 7, vertical: 3),
                                decoration: BoxDecoration(
                                  color: const Color(0xFFEFF6FF),
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: Text(
                                  vBadge,
                                  style: const TextStyle(
                                    fontSize: 10,
                                    fontWeight: FontWeight.w800,
                                    color: Color(0xFF1D4ED8),
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const Spacer(),
                          Text(
                            nm,
                            maxLines: 3,
                            softWrap: true,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 12.5,
                              height: 1.25,
                              fontWeight: FontWeight.w700,
                              color: Color(0xFF0F172A),
                            ),
                          ),
                          const SizedBox(height: 5),
                          Text(
                            '₹${price.toStringAsFixed(0)}',
                            style: const TextStyle(
                              fontSize: 15.5,
                              fontWeight: FontWeight.w900,
                              color: Color(0xFF0F172A),
                            ),
                          ),
                        ],
                      ),
                    );
                  },
                ),
        ),
      ],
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

    final scLower = storeCategory.toLowerCase().trim();
    final isGrocery = scLower == 'grocery' || scLower == 'groceries';
    final isShopping = scLower == 'shopping' || scLower == 'clothing';
    final catalogHeaderTitle = isGrocery
        ? 'Grocery & Kirana Catalog'
        : isShopping
            ? 'Shopping Store Catalog'
            : '${formatPartnerSubcategoryLabel(scLower)} Catalog';
    final inStockCount =
        _products.where((p) => p['in_stock'] != false).length;

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: OnboardingPalette.border),
            ),
            child: Row(
              children: [
                Container(
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(
                    color: isGrocery
                        ? const Color(0xFFECFDF5)
                        : const Color(0xFFEEF2FF),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Icon(
                    isGrocery
                        ? Icons.local_grocery_store_rounded
                        : isShopping
                            ? Icons.shopping_bag_rounded
                            : Icons.storefront_rounded,
                    color: isGrocery
                        ? const Color(0xFF059669)
                        : const Color(0xFF4F46E5),
                    size: 20,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        catalogHeaderTitle,
                        style: const TextStyle(
                          fontSize: 15.5,
                          fontWeight: FontWeight.w800,
                          color: Color(0xFF0F172A),
                        ),
                      ),
                      Text(
                        '$inStockCount In Stock',
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: Color(0xFF059669),
                        ),
                      ),
                    ],
                  ),
                ),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                  decoration: BoxDecoration(
                    color: isGrocery
                        ? const Color(0xFFECFDF5)
                        : const Color(0xFFEEF2FF),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Text(
                    '${_products.length} Items',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w800,
                      color: isGrocery
                          ? const Color(0xFF047857)
                          : const Color(0xFF4338CA),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        if (_products.isNotEmpty) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 6, 16, 6),
            child: TextField(
              onChanged: (v) => setState(() => _catalogSearch = v),
              decoration: InputDecoration(
                hintText: isGrocery
                    ? 'Search Atta, Dal, Oil, Soap...'
                    : isShopping
                        ? 'Search Kurtis, Shirts, Accessories...'
                        : scLower == 'garage'
                            ? 'Search Bike, Scooty, Car services...'
                            : 'Search your catalog...',
                prefixIcon: const Icon(Icons.search_rounded, size: 20),
                filled: true,
                fillColor: Colors.white,
                isDense: true,
                contentPadding: const EdgeInsets.symmetric(vertical: 11),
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
              height: 42,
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
                      selectedColor: isGrocery
                          ? const Color(0xFF059669)
                          : const Color(0xFF2563EB),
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
                        ? 'No products added yet. Tap below to add from Master Catalog.'
                        : 'No matching catalog items.',
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: OnboardingPalette.subInk),
                  ),
                )
              : ListView.separated(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                  itemCount: filtered.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 10),
                  itemBuilder: (_, i) {
                    final p = filtered[i];
                    final inStock = p['in_stock'] != false;
                    return InkWell(
                      borderRadius: BorderRadius.circular(16),
                      onTap: () => _showEditProductSheet(p),
                      child: Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(
                            color: inStock
                                ? const Color(0xFFE2E8F0)
                                : const Color(0xFFFCA5A5),
                          ),
                        ),
                        child: Row(
                          children: [
                            StoreProductThumbnail(
                              storeCategory: storeCategory,
                              item: p,
                              size: 58,
                              borderRadius: 12,
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    p['name'].toString(),
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w800,
                                      fontSize: 13.5,
                                      color: Color(0xFF0F172A),
                                      height: 1.25,
                                    ),
                                  ),
                                  const SizedBox(height: 4),
                                  Row(
                                    children: [
                                      Text(
                                        '${p['unit'] ?? '1 pc'} • ',
                                        style: const TextStyle(
                                          fontSize: 12,
                                          fontWeight: FontWeight.w600,
                                          color: Color(0xFF64748B),
                                        ),
                                      ),
                                      Text(
                                        '₹${p['price']}',
                                        style: const TextStyle(
                                          fontSize: 14,
                                          fontWeight: FontWeight.w900,
                                          color: Color(0xFF0F172A),
                                        ),
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 8),
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.end,
                              children: [
                                InkWell(
                                  onTap: () => _showEditProductSheet(p),
                                  borderRadius: BorderRadius.circular(8),
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 8, vertical: 4),
                                    decoration: BoxDecoration(
                                      color: const Color(0xFFF1F5F9),
                                      borderRadius: BorderRadius.circular(8),
                                    ),
                                    child: const Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Icon(Icons.edit_outlined,
                                            size: 12, color: Color(0xFF334155)),
                                        SizedBox(width: 3),
                                        Text(
                                          'Edit Price',
                                          style: TextStyle(
                                            fontSize: 11,
                                            fontWeight: FontWeight.w700,
                                            color: Color(0xFF334155),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 6),
                                Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text(
                                      inStock ? 'In Stock' : 'Out',
                                      style: TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.w800,
                                        color: inStock
                                            ? const Color(0xFF059669)
                                            : const Color(0xFFDC2626),
                                      ),
                                    ),
                                    const SizedBox(width: 2),
                                    SizedBox(
                                      height: 26,
                                      child: Transform.scale(
                                        scale: 0.74,
                                        alignment: Alignment.centerRight,
                                        child: Switch(
                                          value: inStock,
                                          activeThumbColor:
                                              const Color(0xFF059669),
                                          onChanged: (v) =>
                                              _toggleProductStock(p, v),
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
                    );
                  },
                ),
        ),
        Container(
          padding: EdgeInsets.fromLTRB(
            16,
            10,
            16,
            MediaQuery.of(context).padding.bottom > 20
                ? MediaQuery.of(context).padding.bottom + 8
                : 14,
          ),
          decoration: BoxDecoration(
            color: Colors.white,
            border: const Border(
              top: BorderSide(color: Color(0xFFE2E8F0)),
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.04),
                blurRadius: 10,
                offset: const Offset(0, -2),
              ),
            ],
          ),
          child: Row(
            children: [
              Expanded(
                child: ElevatedButton.icon(
                  icon: const Icon(Icons.playlist_add_rounded, size: 19),
                  label: const FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text('Add item', maxLines: 1),
                  ),
                  style: ElevatedButton.styleFrom(
                    minimumSize: const Size(0, 46),
                    backgroundColor: isGrocery
                        ? const Color(0xFF059669)
                        : const Color(0xFF2563EB),
                    foregroundColor: Colors.white,
                    elevation: 0,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  onPressed: _showAddFromMasterCatalog,
                ),
              ),
              const SizedBox(width: 8),
              OutlinedButton.icon(
                icon: const Icon(Icons.add_rounded, size: 18),
                label: const Text('Custom'),
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(0, 46),
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                onPressed: () => _showAddCustomProductDialog(storeCategory),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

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
