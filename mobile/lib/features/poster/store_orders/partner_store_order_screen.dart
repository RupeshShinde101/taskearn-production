import 'dart:async';
import 'package:flutter/material.dart';
import 'package:geocoding/geocoding.dart';
import 'package:geolocator/geolocator.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import 'package:socket_io_client/socket_io_client.dart' as io;
import '../../../core/network/app_socket_helper.dart';
import '../../partner/services/partner_api_service.dart';
import '../../../shared/providers/auth_provider.dart';
import '../../../shared/providers/notification_provider.dart';
import '../../../shared/providers/wallet_provider.dart';
import '../../../core/theme/stitch_theme.dart';
import '../../../core/utils/image_utils.dart';
import '../../partner/onboarding/partner_onboarding_helpers.dart';
import 'partner_store_cart_screen.dart';

/// Poster flow for browsing verified Partner Stores within 5 km and ordering
/// directly from their live store catalog (synced in real time with Store Owner edits).
class PartnerStoreOrderScreen extends StatefulWidget {
  static bool Function()? onBackOverride;
  final String category;
  final Map<String, dynamic>? initialStore;
  final bool unifiedMode;
  final String? initialDropAddress;
  final double? initialDropLat;
  final double? initialDropLng;

  const PartnerStoreOrderScreen({
    super.key,
    this.category = 'grocery',
    this.initialStore,
    this.unifiedMode = false,
    this.initialDropAddress,
    this.initialDropLat,
    this.initialDropLng,
  });

  /// Open unified "All Nearby Products" catalog directly for a delivery location.
  static Future<void> openUnified(
    BuildContext context, {
    String? dropAddress,
    double? dropLat,
    double? dropLng,
    String category = 'all',
  }) {
    return Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => PartnerStoreOrderScreen(
          category: category,
          unifiedMode: true,
          initialDropAddress: dropAddress,
          initialDropLat: dropLat,
          initialDropLng: dropLng,
        ),
      ),
    );
  }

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
  bool _unifiedMode = false;
  bool _loadingUnified = false;
  List<Map<String, dynamic>> _unifiedProducts = [];
  List<Map<String, dynamic>> _stores = [];
  String _storeSearch = '';
  String _selectedStoreFilter = 'All';
  String _storeSortMode = 'recommended';
  Map<String, dynamic>? _selectedStore;

  bool _loadingCatalog = false;
  List<Map<String, dynamic>> _catalog = [];
  String _catalogSearch = '';
  String _selectedCatalogCategory = 'All';
  String _catalogSortMode = 'default';
  String _catalogFilterMode = 'all';
  final Set<int> _favoriteProductIds = {};
  final Map<int, int> _draftQty = {};
  final Map<int, int> _cartQty = {};
  final Map<int, Map<int, int>> _multiCart = {};
  final Map<int, Map<String, dynamic>> _storeCache = {};
  final Map<int, List<Map<String, dynamic>>> _catalogCache = {};
  io.Socket? _catalogSocket;
  Timer? _catalogPollTimer;

  @override
  void initState() {
    super.initState();

    PartnerStoreOrderScreen.onBackOverride = () {
      if (!mounted) return false;
      if (_selectedStore != null && widget.initialStore == null) {
        _catalogSocket?.dispose();
        _catalogSocket = null;
        setState(() {
          _selectedStore = null;
          _cartQty.clear();
        });
        return true;
      }
      return false;
    };

    if (widget.initialDropAddress != null &&
        widget.initialDropAddress!.trim().isNotEmpty) {
      _resolvedDropAddress = widget.initialDropAddress!.trim();
    }
    _dropLat = widget.initialDropLat;
    _dropLng = widget.initialDropLng;

    if (widget.unifiedMode) {
      _unifiedMode = true;
      if (_dropLat != null && _dropLng != null) {
        unawaited(_reverseGeocodeSilently(_dropLat!, _dropLng!));
        unawaited(_loadUnifiedAllProducts());
      } else {
        unawaited(_detectGpsSilently().then((_) => _loadUnifiedAllProducts()));
      }
    } else if (widget.initialStore != null) {
      _selectStore(widget.initialStore!);
      if (_dropLat == null || _dropLng == null) {
        _detectGpsSilently();
      } else {
        unawaited(_fetchNearbyStores(fetchAllCategories: true));
      }
    } else if (_dropLat != null && _dropLng != null) {
      unawaited(_reverseGeocodeSilently(_dropLat!, _dropLng!));
      _fetchNearbyStores();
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
    PartnerStoreOrderScreen.onBackOverride = null;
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
      if (_stores.isEmpty) {
        await _fetchNearbyStores(fetchAllCategories: true);
      }
    }
  }

  void _connectStoreCatalogSocket(int storeId) {
    _catalogSocket?.dispose();
    try {
      final socket = createAuthenticatedSocket();
      socket.onConnect((_) {
        socket.emit('join_store', socketJoinPayload({'storeId': storeId}));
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
      final last = await Geolocator.getLastKnownPosition();
      if (last != null) {
        _dropLat = last.latitude;
        _dropLng = last.longitude;
      } else {
        final pos = await Geolocator.getCurrentPosition(
          desiredAccuracy: LocationAccuracy.medium,
          timeLimit: const Duration(seconds: 3),
        );
        _dropLat = pos.latitude;
        _dropLng = pos.longitude;
      }
    } catch (_) {
      _dropLat ??= 18.5204;
      _dropLng ??= 73.8567;
    }
    unawaited(_reverseGeocodeSilently(_dropLat!, _dropLng!));
    await _fetchNearbyStores();
  }

  Future<void> _fetchNearbyStores({bool fetchAllCategories = false}) async {
    if (_dropLat == null || _dropLng == null) return;
    setState(() => _loadingStores = true);
    try {
      final raw = await PartnerApiService.getNearbyPartnerStores(
        lat: _dropLat!,
        lng: _dropLng!,
        category: fetchAllCategories ? 'all' : widget.category,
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
        SnackBar(content: Text(e.toString()), backgroundColor: StitchColors.error),
      );
    }
  }

  Future<void> _selectStore(Map<String, dynamic> store) async {
    final storeId = parseSafeInt(store['id']) ?? 0;
    _storeCache[storeId] = store;
    final savedQty = _multiCart[storeId];
    setState(() {
      _selectedStore = store;
      _loadingCatalog = true;
      _cartQty
        ..clear()
        ..addAll(savedQty ?? const <int, int>{});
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
      final mergedStore = {...store, ...updatedStore};
      final prods = ((res['products'] as List?) ?? const [])
          .map((e) => Map<String, dynamic>.from(e as Map))
          .toList();
      _storeCache[storeId] = mergedStore;
      _catalogCache[storeId] = prods;
      setState(() {
        _selectedStore = mergedStore;
        _catalog = prods;
        _loadingCatalog = false;
      });
    } catch (e) {
      if (mounted) setState(() => _loadingCatalog = false);
    }
  }

  Future<void> _loadUnifiedAllProducts() async {
    if (_dropLat == null || _dropLng == null) return;
    setState(() {
      _unifiedMode = true;
      _loadingUnified = true;
    });
    try {
      if (_stores.isEmpty) {
        await _fetchNearbyStores(fetchAllCategories: true);
      }
      final storesToLoad = List<Map<String, dynamic>>.from(_stores);
      final futures = storesToLoad.map((s) async {
        final sid = parseSafeInt(s['id']) ?? 0;
        if (sid <= 0) return <Map<String, dynamic>>[];
        _storeCache[sid] = s;
        try {
          final cached = _catalogCache[sid];
          final prods = cached ??
              ((await PartnerApiService.getPosterStoreCatalog(sid))['products']
                          as List? ??
                      const [])
                  .map((e) => Map<String, dynamic>.from(e as Map))
                  .toList();
          _catalogCache[sid] = prods;
          return prods
              .where((p) => p['in_stock'] != false)
              .map((p) => {'product': p, 'store': s})
              .toList();
        } catch (_) {
          return <Map<String, dynamic>>[];
        }
      });
      final results = await Future.wait(futures);
      final merged = <Map<String, dynamic>>[];
      for (final list in results) {
        merged.addAll(list);
      }
      if (!mounted) return;
      setState(() {
        _unifiedProducts = merged;
        _loadingUnified = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loadingUnified = false);
    }
  }

  void _setQty(int pid, int nextQty, {Map<String, dynamic>? storeOverride}) {
    final targetStore = storeOverride ?? _selectedStore;
    final sid = parseSafeInt(targetStore?['id']) ?? 0;
    if (nextQty > 0 && sid > 0 && _multiCart.isNotEmpty && !_multiCart.containsKey(sid)) {
      final firstSid = _multiCart.keys.first;
      final firstStore = _storeCache[firstSid];
      if (firstStore != null && targetStore != null) {
        final lat1 = parseSafeDouble(firstStore['lat']);
        final lng1 = parseSafeDouble(firstStore['lng']);
        final lat2 = parseSafeDouble(targetStore['lat']);
        final lng2 = parseSafeDouble(targetStore['lng']);
        if (lat1 != null && lng1 != null && lat2 != null && lng2 != null) {
          final gapKm = Geolocator.distanceBetween(lat1, lng1, lat2, lng2) / 1000.0;
          if (gapKm > 2.0) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text(
                  '${targetStore['store_name'] ?? targetStore['name'] ?? 'Store'} is ${gapKm.toStringAsFixed(1)} km from ${firstStore['store_name'] ?? firstStore['name'] ?? 'first store'}. Multi-store cart requires stores within 2 km.',
                ),
                backgroundColor: StitchColors.error,
              ),
            );
            return;
          }
        }
      }
    }
    if (sid > 0 && targetStore != null) {
      _storeCache[sid] = targetStore;
    }
    setState(() {
      if (nextQty <= 0) {
        if (storeOverride == null || sid == (parseSafeInt(_selectedStore?['id']) ?? 0)) {
          _cartQty.remove(pid);
        }
        if (sid > 0) {
          _multiCart[sid]?.remove(pid);
          if (_multiCart[sid]?.isEmpty == true) _multiCart.remove(sid);
        }
      } else {
        if (storeOverride == null || sid == (parseSafeInt(_selectedStore?['id']) ?? 0)) {
          _cartQty[pid] = nextQty;
        }
        if (sid > 0) {
          _multiCart.putIfAbsent(sid, () => {})[pid] = nextQty;
        }
      }
    });
  }

  int get _cartTotalUnits {
    if (_multiCart.isEmpty) return _cartQty.values.fold<int>(0, (s, q) => s + q);
    var total = 0;
    for (final m in _multiCart.values) {
      total += m.values.fold<int>(0, (s, q) => s + q);
    }
    return total;
  }

  int get _cartStoreCount => _multiCart.length;

  double get _cartSubtotal {
    if (_multiCart.isEmpty) {
      final priceMap = <int, double>{};
      for (final p in _catalog) {
        final pid = parseSafeInt(p['id']);
        if (pid != null) {
          priceMap[pid] = double.tryParse(p['price']?.toString() ?? '0') ?? 0.0;
        }
      }
      var sum = 0.0;
      for (final e in _cartQty.entries) {
        if (e.value > 0) sum += (priceMap[e.key] ?? 0.0) * e.value;
      }
      return sum;
    }
    var sum = 0.0;
    for (final entry in _multiCart.entries) {
      final prods = _catalogCache[entry.key] ?? _catalog;
      final priceMap = <int, double>{};
      for (final p in prods) {
        final pid = parseSafeInt(p['id']);
        if (pid != null) {
          priceMap[pid] = double.tryParse(p['price']?.toString() ?? '0') ?? 0.0;
        }
      }
      for (final item in entry.value.entries) {
        if (item.value > 0) sum += (priceMap[item.key] ?? 0.0) * item.value;
      }
    }
    return sum;
  }

  List<Map<String, dynamic>> get _nearbyClusterStores {
    if (_stores.isEmpty) return const [];
    final anchorStore = _multiCart.isNotEmpty
        ? (_storeCache[_multiCart.keys.first] ?? _selectedStore)
        : _selectedStore;
    if (anchorStore == null) return const [];
    final lat1 = parseSafeDouble(anchorStore['lat']);
    final lng1 = parseSafeDouble(anchorStore['lng']);
    final anchorId = parseSafeInt(anchorStore['id']) ?? 0;
    final eligible = <Map<String, dynamic>>[];
    for (final s in _stores) {
      final sid = parseSafeInt(s['id']) ?? 0;
      if (sid <= 0) continue;
      if (sid == anchorId) {
        eligible.add({...s, '_clusterKm': 0.0});
        continue;
      }
      final lat2 = parseSafeDouble(s['lat']);
      final lng2 = parseSafeDouble(s['lng']);
      if (lat1 != null && lng1 != null && lat2 != null && lng2 != null) {
        final km = Geolocator.distanceBetween(lat1, lng1, lat2, lng2) / 1000.0;
        if (km <= 2.0) {
          eligible.add({...s, '_clusterKm': km});
        }
      }
    }
    final selId = parseSafeInt(_selectedStore?['id']) ?? 0;
    if (selId > 0 &&
        !eligible.any((e) => (parseSafeInt(e['id']) ?? 0) == selId)) {
      eligible.insert(0, {..._selectedStore!, '_clusterKm': 0.0});
    }
    return eligible;
  }

  Future<void> _openCartScreen() async {
    if (_cartTotalUnits <= 0) return;
    final bundles = _multiCart.entries
        .where((e) => e.value.values.any((q) => q > 0) && _storeCache[e.key] != null)
        .map((e) => {
              'store': _storeCache[e.key]!,
              'catalog': _catalogCache[e.key] ?? _catalog,
              'cartQty': Map<int, int>.from(e.value),
            })
        .toList();
    final selectedSid = parseSafeInt(_selectedStore?['id']) ?? 0;
    final selectedHasItems = selectedSid > 0 &&
        (_multiCart[selectedSid]?.values.any((q) => q > 0) ?? false);
    final activeStore = selectedHasItems
        ? _selectedStore!
        : (bundles.isNotEmpty
            ? bundles.first['store'] as Map<String, dynamic>
            : _selectedStore);
    if (activeStore == null) return;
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
    final activeSid = parseSafeInt(activeStore['id']) ?? 0;
    final activeCatalog = _catalogCache[activeSid] ?? _catalog;
    final activeInitialCart = (_multiCart[activeSid]?.isNotEmpty == true)
        ? Map<int, int>.from(_multiCart[activeSid]!)
        : Map<int, int>.from(_cartQty);
    Map<String, dynamic>? switchToStore;
    final updated = await Navigator.of(context).push<Map<int, int>>(
      MaterialPageRoute(
        builder: (_) => PartnerStoreCartScreen(
          store: activeStore,
          catalog: activeCatalog,
          initialCartQty: activeInitialCart,
          multiStoreBundles: bundles.length > 1 ? bundles : null,
          nearbyClusterStores: _nearbyClusterStores,
          onSelectNearbyStore: (store) {
            switchToStore = store;
          },
          dropAddress: addr,
          dropLat: _dropLat!,
          dropLng: _dropLng!,
        ),
      ),
    );
    if (!mounted) return;
    if (updated != null) {
      setState(() {
        if (_selectedStore == null || activeSid == selectedSid) {
          _cartQty
            ..clear()
            ..addAll(updated);
        }
        if (activeSid > 0) {
          if (updated.isEmpty || updated.values.every((q) => q <= 0)) {
            _multiCart.remove(activeSid);
          } else {
            _multiCart[activeSid] = Map<int, int>.from(updated);
          }
        }
      });
    }
    if (switchToStore != null) {
      await _selectStore(switchToStore!);
    }
  }

  T? _maybeWatch<T>(BuildContext context) {
    try {
      return context.watch<T>();
    } catch (_) {
      return null;
    }
  }

  void _safePush(BuildContext context, String route) {
    try {
      context.push(route);
    } catch (_) {}
  }

  void _safeGo(BuildContext context, String route) {
    try {
      context.go(route);
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final openedDirectly = widget.initialStore != null || widget.unifiedMode;
    final canPopRoute = Navigator.of(context).canPop();
    final auth = _maybeWatch<AuthProvider>(context);
    final wallet = _maybeWatch<WalletProvider>(context);
    final notifications = _maybeWatch<NotificationProvider>(context);
    final firstName = auth?.user?.name.split(' ').first ?? 'V';
    final balanceText =
        '₹${(wallet?.balance.balance ?? 0).toStringAsFixed(0)}';
    final unread = notifications?.unreadCount ?? 0;

    return PopScope(
      canPop: (_selectedStore == null && !_unifiedMode) || openedDirectly,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && !openedDirectly && (_selectedStore != null || _unifiedMode)) {
          _catalogSocket?.dispose();
          _catalogSocket = null;
          setState(() {
            _selectedStore = null;
            _unifiedMode = false;
          });
        }
      },
      child: Scaffold(
      backgroundColor: StitchColors.canvas,
      body: StitchMapCanvasBackground(
        child: SafeArea(
          bottom: false,
          child: Column(
            children: [
              StitchBrandTopBar(
                userInitial: firstName,
                avatarImage: avatarImage(auth?.user?.avatar),
                onAvatarTap: () => _safeGo(context, '/profile'),
                showBack: _selectedStore != null || _unifiedMode || canPopRoute,
                onBackTap: () {
                  if ((_selectedStore != null || _unifiedMode) && !openedDirectly) {
                    _catalogSocket?.dispose();
                    _catalogSocket = null;
                    setState(() {
                      _selectedStore = null;
                      _unifiedMode = false;
                    });
                  } else if (canPopRoute) {
                    Navigator.of(context).pop();
                  }
                },
                walletBalanceText: balanceText,
                onWalletTap: () => _safePush(context, '/wallet'),
                unreadCount: unread,
                onNotificationTap: () => _safePush(context, '/notifications'),
                cartCount: _cartTotalUnits > 0 ? _cartTotalUnits : null,
                onCartTap: _cartTotalUnits > 0 ? _openCartScreen : null,
              ),
              Expanded(
                child: _unifiedMode
                    ? _buildUnifiedCatalog()
                    : _selectedStore == null
                        ? _buildStoreList()
                        : _buildCatalog(),
              ),
              if (_cartTotalUnits > 0)
                _buildCheckoutBar(),
            ],
          ),
        ),
      ),
    ),
    );
  }

  Widget _buildStoreList() {
    if (_loadingStores) {
      return const Center(
        child: CircularProgressIndicator(color: StitchColors.primary),
      );
    }
    if (_stores.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Container(
            padding: const EdgeInsets.all(24),
            decoration: BoxDecoration(
              color: StitchColors.surfaceLowest,
              borderRadius: BorderRadius.circular(24),
              border: Border.all(color: StitchColors.outlineVariant),
              boxShadow: StitchColors.softCardShadow,
            ),
            child: const Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.storefront_rounded,
                    size: 44, color: StitchColors.primary),
                SizedBox(height: 12),
                Text(
                  'No verified Partner Stores found within 5 km of your delivery location yet.',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: StitchColors.onSurfaceVariant,
                    fontSize: 14,
                    height: 1.4,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    final storeCategories = <String>{'All'};
    final categoryCounts = <String, int>{'All': _stores.length};
    for (final s in _stores) {
      final label = formatPartnerSubcategoryLabel(s['category']?.toString());
      storeCategories.add(label);
      categoryCounts[label] = (categoryCounts[label] ?? 0) + 1;
    }
    final activeFilter = storeCategories.contains(_selectedStoreFilter)
        ? _selectedStoreFilter
        : 'All';
    final query = _storeSearch.trim().toLowerCase();
    final filteredStores = _stores.where((s) {
      final catLabel =
          formatPartnerSubcategoryLabel(s['category']?.toString());
      final matchesFilter = activeFilter == 'All' || catLabel == activeFilter;
      final matchesQuery = query.isEmpty ||
          s['store_name'].toString().toLowerCase().contains(query) ||
          catLabel.toLowerCase().contains(query);
      return matchesFilter && matchesQuery;
    }).toList();

    if (_storeSortMode == 'rating') {
      filteredStores.sort((a, b) =>
          (parseSafeDouble(b['rating']) ?? 4.8)
              .compareTo(parseSafeDouble(a['rating']) ?? 4.8));
    } else if (_storeSortMode == 'distance') {
      filteredStores.sort((a, b) =>
          (parseSafeDouble(a['distanceKm']) ?? 99.0)
              .compareTo(parseSafeDouble(b['distanceKm']) ?? 99.0));
    } else if (_storeSortMode == 'name') {
      filteredStores.sort((a, b) => a['store_name']
          .toString()
          .toLowerCase()
          .compareTo(b['store_name'].toString().toLowerCase()));
    }

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 20),
      children: [
        StitchFadeSlideIn(
          child: Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              gradient: const LinearGradient(
                colors: [
                  StitchColors.surfaceLowest,
                  StitchColors.surfaceLow,
                  StitchColors.surfaceContainer,
                ],
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              ),
              borderRadius: BorderRadius.circular(22),
              border: Border.all(color: StitchColors.outlineVariant),
              boxShadow: StitchColors.softCardShadow,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Expanded(
                      flex: 7,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 10, vertical: 4),
                            decoration: BoxDecoration(
                              color: StitchColors.surfaceLowest,
                              borderRadius: BorderRadius.circular(999),
                              border: Border.all(
                                color: StitchColors.primaryContainer
                                    .withValues(alpha: 0.30),
                              ),
                              boxShadow: StitchColors.softCardShadow,
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Container(
                                  width: 6,
                                  height: 6,
                                  decoration: const BoxDecoration(
                                    color: StitchColors.primary,
                                    shape: BoxShape.circle,
                                  ),
                                ),
                                const SizedBox(width: 6),
                                const Flexible(
                                  child: Text(
                                    'Verified Partners',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w700,
                                      color: StitchColors.primary,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 8),
                          const Text(
                            'Partner Stores',
                            style: TextStyle(
                              fontSize: 24,
                              fontWeight: FontWeight.w800,
                              color: StitchColors.onSurface,
                              letterSpacing: -0.4,
                              height: 1.15,
                            ),
                          ),
                          const SizedBox(height: 4),
                          const Text(
                            'Explore and manage your partnered stores',
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w500,
                              color: StitchColors.onSurfaceVariant,
                              height: 1.3,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    const StitchHeroBob(
                      offset: 4,
                      duration: Duration(milliseconds: 4200),
                      child: StitchStorefrontIllustration(
                        width: 106,
                        height: 92,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                if (_stores.length > 1)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: InkWell(
                      onTap: _loadUnifiedAllProducts,
                      borderRadius: BorderRadius.circular(14),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 14, vertical: 11),
                        decoration: BoxDecoration(
                          gradient: const LinearGradient(
                            colors: [Color(0xFF1D4ED8), Color(0xFF2563EB)],
                          ),
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: Row(
                          children: [
                            const Icon(Icons.grid_view_rounded,
                                color: Colors.white, size: 20),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                'Browse All Products Together (${_stores.length} Stores)',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w800,
                                  color: Colors.white,
                                ),
                              ),
                            ),
                            const Icon(Icons.arrow_forward_ios_rounded,
                                color: Colors.white, size: 14),
                          ],
                        ),
                      ),
                    ),
                  ),
                TextField(
                  onChanged: (v) => setState(() => _storeSearch = v),
                  style: const TextStyle(
                    fontSize: 14,
                    color: StitchColors.onSurface,
                  ),
                  decoration: InputDecoration(
                    hintText: 'Search stores by name or category...',
                    hintStyle:
                        const TextStyle(color: StitchColors.onSurfaceMuted),
                    prefixIcon: const Icon(Icons.search_rounded,
                        size: 20, color: StitchColors.onSurfaceVariant),
                    filled: true,
                    fillColor: StitchColors.surfaceLowest,
                    isDense: true,
                    contentPadding: const EdgeInsets.symmetric(vertical: 11),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(999),
                      borderSide:
                          const BorderSide(color: StitchColors.outlineVariant),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(999),
                      borderSide:
                          const BorderSide(color: StitchColors.outlineVariant),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(999),
                      borderSide: const BorderSide(
                          color: StitchColors.primary, width: 1.5),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        SizedBox(
          height: 40,
          child: ListView(
            scrollDirection: Axis.horizontal,
            children: storeCategories.map((cat) {
              final selected = cat == activeFilter;
              final count = categoryCounts[cat] ?? 0;
              final lowerCat = cat.toLowerCase();
              final icon = cat == 'All'
                  ? Icons.grid_view_rounded
                  : lowerCat.contains('vegetable')
                      ? Icons.eco_rounded
                      : (lowerCat.contains('dairy') || lowerCat.contains('milk'))
                          ? Icons.local_drink_rounded
                          : lowerCat.contains('clothing')
                              ? Icons.checkroom_rounded
                              : lowerCat.contains('grocery')
                                  ? Icons.shopping_cart_rounded
                                  : Icons.shopping_bag_rounded;
              return Padding(
                padding: const EdgeInsets.only(right: 8),
                child: StitchPressScale(
                  onTap: () => setState(() => _selectedStoreFilter = cat),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 180),
                    padding: const EdgeInsets.symmetric(
                        horizontal: 14, vertical: 8),
                    decoration: BoxDecoration(
                      gradient: selected ? StitchColors.cobaltGradient : null,
                      color: selected ? null : StitchColors.surfaceLowest,
                      borderRadius: BorderRadius.circular(999),
                      border: selected
                          ? null
                          : Border.all(color: StitchColors.outlineVariant),
                      boxShadow: StitchColors.softCardShadow,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          icon,
                          size: 16,
                          color: selected ? Colors.white : StitchColors.primary,
                        ),
                        const SizedBox(width: 6),
                        Text(
                          cat == 'All' ? 'All Stores ($count)' : '$cat ($count)',
                          maxLines: 1,
                          softWrap: false,
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: selected
                                ? Colors.white
                                : StitchColors.onSurface,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              );
            }).toList(),
          ),
        ),
        const SizedBox(height: 14),
        Row(
          children: [
            Expanded(
              child: Text(
                'Nearby Partnered Stores (${filteredStores.length})',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 15.5,
                  fontWeight: FontWeight.w700,
                  color: StitchColors.onSurface,
                ),
              ),
            ),
            const SizedBox(width: 8),
            StitchPressScale(
              onTap: _showStoreSortSheet,
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                decoration: BoxDecoration(
                  color: _storeSortMode != 'recommended'
                      ? StitchColors.secondaryContainer
                      : StitchColors.surfaceLowest,
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(
                    color: _storeSortMode != 'recommended'
                        ? StitchColors.primary
                        : StitchColors.outlineVariant,
                  ),
                  boxShadow: StitchColors.softCardShadow,
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.tune_rounded,
                      size: 15,
                      color: _storeSortMode != 'recommended'
                          ? StitchColors.primary
                          : StitchColors.onSurfaceVariant,
                    ),
                    const SizedBox(width: 5),
                    Text(
                      'Sort & Filter',
                      maxLines: 1,
                      softWrap: false,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: _storeSortMode != 'recommended'
                            ? StitchColors.primary
                            : StitchColors.onSurface,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        if (filteredStores.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 32),
            child: Center(
              child: Text(
                'No matching Partner Stores found.',
                style: TextStyle(color: StitchColors.onSurfaceVariant),
              ),
            ),
          )
        else
          ...List.generate(filteredStores.length, (i) {
            final s = filteredStores[i];
            final isTopRanked = _stores.indexOf(s) == 0;
            final catLabel =
                formatPartnerSubcategoryLabel(s['category']?.toString());
            final rel =
                (parseSafeDouble(s['reliability_score']) ?? 90.0).round();
            final rat = parseSafeDouble(s['rating']) ?? 4.8;
            final distKm = parseSafeDouble(s['distanceKm']) ?? 1.2;
            return StitchFadeSlideIn(
              delay: Duration(milliseconds: (i.clamp(0, 6)) * 35),
              child: Container(
                margin: const EdgeInsets.only(bottom: 12),
                decoration: BoxDecoration(
                  gradient: isTopRanked
                      ? const LinearGradient(
                          begin: Alignment.topRight,
                          end: Alignment.bottomLeft,
                          colors: [
                            Color(0xFFFFF4E6),
                            StitchColors.surfaceLowest,
                            StitchColors.surfaceLowest,
                          ],
                        )
                      : null,
                  color: isTopRanked ? null : StitchColors.surfaceLowest,
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(
                    color: isTopRanked
                        ? const Color(0xFFFCD39D)
                        : StitchColors.outlineVariant,
                  ),
                  boxShadow: StitchColors.softCardShadow,
                ),
                child: Material(
                  color: Colors.transparent,
                  child: InkWell(
                    borderRadius: BorderRadius.circular(20),
                    onTap: () => _selectStore(s),
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Row(
                        children: [
                          Container(
                            width: 52,
                            height: 52,
                            decoration: BoxDecoration(
                              color: StitchColors.surfaceLow,
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(
                                  color: StitchColors.outlineVariant),
                            ),
                            child: const Icon(Icons.storefront_rounded,
                                color: StitchColors.primary, size: 26),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Expanded(
                                      child: Text(
                                        s['store_name'].toString(),
                                        maxLines: 2,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          fontWeight: FontWeight.w700,
                                          fontSize: 15,
                                          color: StitchColors.onSurface,
                                        ),
                                      ),
                                    ),
                                    if (isTopRanked) ...[
                                      const SizedBox(width: 6),
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                            horizontal: 8, vertical: 2.5),
                                        decoration: BoxDecoration(
                                          color: StitchColors.accentPeach,
                                          borderRadius:
                                              BorderRadius.circular(999),
                                        ),
                                        child: const Text(
                                          '#1 Top Ranked',
                                          maxLines: 1,
                                          softWrap: false,
                                          style: TextStyle(
                                            fontSize: 10,
                                            fontWeight: FontWeight.w700,
                                            color: StitchColors.accentPeachInk,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  '$catLabel • ${distKm.toStringAsFixed(1)} km away',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 12,
                                    color: StitchColors.onSurfaceVariant,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                const SizedBox(height: 4),
                                Row(
                                  children: [
                                    const StitchStarIcon(size: 15),
                                    const SizedBox(width: 4),
                                    Text(
                                      rat.toStringAsFixed(1),
                                      style: const TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w700,
                                        color: StitchColors.primary,
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    Flexible(
                                      child: Text(
                                        'Reliability $rel/100 • View catalog',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          fontSize: 12,
                                          fontWeight: FontWeight.w500,
                                          color: StitchColors.onSurfaceVariant,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 8),
                          Container(
                            width: 34,
                            height: 34,
                            decoration: const BoxDecoration(
                              color: StitchColors.surfaceLow,
                              shape: BoxShape.circle,
                            ),
                            child: const Icon(Icons.chevron_right_rounded,
                                color: StitchColors.primary, size: 20),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            );
          }),
      ],
    );
  }

  Widget _buildUnifiedCatalog() {
    if (_loadingUnified) {
      return const Center(
        child: CircularProgressIndicator(color: StitchColors.primary),
      );
    }
    if (_unifiedProducts.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.inventory_2_outlined,
                  size: 44, color: StitchColors.onSurfaceMuted),
              const SizedBox(height: 10),
              const Text(
                'No nearby store products found within 5 km.',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  color: StitchColors.onSurface,
                ),
              ),
              const SizedBox(height: 12),
              ElevatedButton(
                onPressed: _loadUnifiedAllProducts,
                child: const Text('Retry'),
              ),
            ],
          ),
        ),
      );
    }

    final categories = <String>{'All'};
    for (final entry in _unifiedProducts) {
      final st = entry['store'] as Map<String, dynamic>;
      categories.add(formatPartnerSubcategoryLabel(
          st['category']?.toString() ?? 'grocery'));
    }
    final activeCat = categories.contains(_selectedCatalogCategory)
        ? _selectedCatalogCategory
        : 'All';
    final query = _catalogSearch.trim().toLowerCase();

    final filtered = _unifiedProducts.where((entry) {
      final p = entry['product'] as Map<String, dynamic>;
      final st = entry['store'] as Map<String, dynamic>;
      final stCat = formatPartnerSubcategoryLabel(
          st['category']?.toString() ?? 'grocery');
      final stName =
          (st['store_name'] ?? st['name'] ?? '').toString().toLowerCase();
      final matchesCat = activeCat == 'All' || stCat == activeCat;
      final matchesQuery = query.isEmpty ||
          p['name'].toString().toLowerCase().contains(query) ||
          (p['unit'] ?? '').toString().toLowerCase().contains(query) ||
          stName.contains(query);
      return matchesCat && matchesQuery;
    }).toList();

    return RefreshIndicator(
      color: StitchColors.primary,
      onRefresh: _loadUnifiedAllProducts,
      child: CustomScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      gradient: const LinearGradient(
                        colors: [
                          StitchColors.surfaceLowest,
                          StitchColors.surfaceLow,
                        ],
                      ),
                      borderRadius: BorderRadius.circular(18),
                      border: Border.all(color: StitchColors.outlineVariant),
                    ),
                    child: Row(
                      children: [
                        Container(
                          width: 42,
                          height: 42,
                          decoration: BoxDecoration(
                            color: StitchColors.primary.withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: const Icon(Icons.storefront_rounded,
                              color: StitchColors.primary),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text(
                                'All Nearby Products',
                                style: TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w800,
                                  color: StitchColors.onSurface,
                                ),
                              ),
                              Text(
                                '${_stores.length} stores within 5 km • Route auto-planned',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  color: StitchColors.onSurfaceVariant,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    onChanged: (v) => setState(() => _catalogSearch = v),
                    style: const TextStyle(
                        fontSize: 14, color: StitchColors.onSurface),
                    decoration: InputDecoration(
                      hintText: 'Search milk, onions, rice, stores...',
                      hintStyle:
                          const TextStyle(color: StitchColors.onSurfaceMuted),
                      prefixIcon: const Icon(Icons.search_rounded,
                          size: 20, color: StitchColors.onSurfaceVariant),
                      filled: true,
                      fillColor: StitchColors.surfaceLowest,
                      isDense: true,
                      contentPadding: const EdgeInsets.symmetric(vertical: 11),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(999),
                        borderSide: const BorderSide(
                            color: StitchColors.outlineVariant),
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(999),
                        borderSide: const BorderSide(
                            color: StitchColors.outlineVariant),
                      ),
                    ),
                  ),
                  if (categories.length > 2) ...[
                    const SizedBox(height: 10),
                    SizedBox(
                      height: 36,
                      child: ListView(
                        scrollDirection: Axis.horizontal,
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
                                  color: selected
                                      ? Colors.white
                                      : StitchColors.onSurface,
                                ),
                              ),
                              selected: selected,
                              showCheckmark: false,
                              selectedColor: StitchColors.primary,
                              backgroundColor: StitchColors.surfaceLowest,
                              onSelected: (_) => setState(
                                  () => _selectedCatalogCategory = cat),
                            ),
                          );
                        }).toList(),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 96),
            sliver: SliverGrid(
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 2,
                mainAxisSpacing: 12,
                crossAxisSpacing: 12,
                childAspectRatio: 0.64,
              ),
              delegate: SliverChildBuilderDelegate(
                (context, i) {
                  final entry = filtered[i];
                  final p = entry['product'] as Map<String, dynamic>;
                  final st = entry['store'] as Map<String, dynamic>;
                  final sid = parseSafeInt(st['id']) ?? 0;
                  final pid = parseSafeInt(p['id']) ?? 0;
                  final qty = _multiCart[sid]?[pid] ?? 0;
                  final stName =
                      (st['store_name'] ?? st['name'] ?? 'Store').toString();
                  final stCat = st['category']?.toString() ?? 'grocery';
                  final distKm = parseSafeDouble(st['distanceKm']);
                  final price = parseSafeDouble(p['price']) ?? 0;
                  final unit = (p['unit'] ?? '').toString();

                  return Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: StitchColors.surfaceLowest,
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(
                        color: qty > 0
                            ? StitchColors.primary
                            : StitchColors.outlineVariant,
                        width: qty > 0 ? 1.4 : 1.0,
                      ),
                      boxShadow: StitchColors.softCardShadow,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 7, vertical: 3),
                          decoration: BoxDecoration(
                            color: const Color(0xFFEFF6FF),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Text(
                            distKm != null
                                ? '$stName • ${distKm.toStringAsFixed(1)} km'
                                : stName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.w800,
                              color: Color(0xFF1D4ED8),
                            ),
                          ),
                        ),
                        const SizedBox(height: 6),
                        Expanded(
                          child: Center(
                            child: StoreProductThumbnail(
                              storeCategory: stCat,
                              item: p,
                              size: 72,
                              borderRadius: 12,
                            ),
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          (p['name'] ?? 'Item').toString(),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w800,
                            color: StitchColors.onSurface,
                          ),
                        ),
                        if (unit.isNotEmpty)
                          Text(
                            unit,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 10.5,
                              color: StitchColors.onSurfaceVariant,
                            ),
                          ),
                        const SizedBox(height: 4),
                        Text(
                          '₹${price.toStringAsFixed(0)}',
                          style: const TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w900,
                            color: StitchColors.onSurface,
                          ),
                        ),
                        const SizedBox(height: 6),
                        if (qty == 0)
                          SizedBox(
                            width: double.infinity,
                            height: 30,
                            child: ElevatedButton(
                              onPressed: () =>
                                  _setQty(pid, 1, storeOverride: st),
                              style: ElevatedButton.styleFrom(
                                backgroundColor: StitchColors.primary,
                                foregroundColor: Colors.white,
                                padding: EdgeInsets.zero,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(999),
                                ),
                              ),
                              child: const Text(
                                '+ Add',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            ),
                          )
                        else
                          Container(
                            height: 30,
                            decoration: BoxDecoration(
                              color: StitchColors.surfaceLow,
                              borderRadius: BorderRadius.circular(999),
                              border:
                                  Border.all(color: StitchColors.primary),
                            ),
                            child: Row(
                              mainAxisAlignment:
                                  MainAxisAlignment.spaceEvenly,
                              children: [
                                InkWell(
                                  onTap: () =>
                                      _setQty(pid, qty - 1, storeOverride: st),
                                  child: const Padding(
                                    padding: EdgeInsets.symmetric(
                                        horizontal: 8, vertical: 5),
                                    child: Icon(Icons.remove,
                                        size: 14, color: StitchColors.primary),
                                  ),
                                ),
                                Text(
                                  '$qty',
                                  style: const TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w800,
                                    color: StitchColors.primary,
                                  ),
                                ),
                                InkWell(
                                  onTap: () =>
                                      _setQty(pid, qty + 1, storeOverride: st),
                                  child: const Padding(
                                    padding: EdgeInsets.symmetric(
                                        horizontal: 8, vertical: 5),
                                    child: Icon(Icons.add,
                                        size: 14, color: StitchColors.primary),
                                  ),
                                ),
                              ],
                            ),
                          ),
                      ],
                    ),
                  );
                },
                childCount: filtered.length,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCatalog() {
    if (_loadingCatalog) {
      return const Center(
        child: CircularProgressIndicator(color: StitchColors.primary),
      );
    }
    if (_catalog.isEmpty) {
      return const Center(
        child: Text(
          'This store has not listed items yet.',
          style: TextStyle(color: StitchColors.onSurfaceVariant),
        ),
      );
    }

    final storeCategory =
        _selectedStore?['category']?.toString() ?? widget.category;
    final storeName =
        _selectedStore?['store_name']?.toString() ?? 'Partner Store';
    final storeCatLabel = formatPartnerSubcategoryLabel(storeCategory);
    final storeDist = parseSafeDouble(_selectedStore?['distanceKm']);
    final storeRating = parseSafeDouble(_selectedStore?['rating']);

    final categories = <String>{'All'};
    for (final p in _catalog) {
      categories.add(storeProductCategoryLabel(p, storeCategory));
    }
    final activeCat = categories.contains(_selectedCatalogCategory)
        ? _selectedCatalogCategory
        : 'All';

    final query = _catalogSearch.trim().toLowerCase();
    final filtered = _catalog.where((p) {
      final pid = parseSafeInt(p['id']) ?? -1;
      final matchesCat = activeCat == 'All' ||
          storeProductCategoryLabel(p, storeCategory) == activeCat;
      final matchesQuery = query.isEmpty ||
          p['name'].toString().toLowerCase().contains(query) ||
          (p['unit'] ?? '').toString().toLowerCase().contains(query);
      final isBestseller =
          p['is_bestseller'] == true || p['bestseller'] == true;
      final inStock = p['in_stock'] != false;
      final isFav = _favoriteProductIds.contains(pid);
      final matchesFilter = switch (_catalogFilterMode) {
        'bestsellers' => isBestseller,
        'instock' => inStock,
        'favorites' => isFav,
        _ => true,
      };
      return matchesCat && matchesQuery && matchesFilter;
    }).toList();

    if (_catalogSortMode == 'price_low') {
      filtered.sort((a, b) =>
          (parseSafeDouble(a['price']) ?? 0)
              .compareTo(parseSafeDouble(b['price']) ?? 0));
    } else if (_catalogSortMode == 'price_high') {
      filtered.sort((a, b) =>
          (parseSafeDouble(b['price']) ?? 0)
              .compareTo(parseSafeDouble(a['price']) ?? 0));
    } else if (_catalogSortMode == 'name') {
      filtered.sort((a, b) => a['name']
          .toString()
          .toLowerCase()
          .compareTo(b['name'].toString().toLowerCase()));
    }

    return RefreshIndicator(
      color: StitchColors.primary,
      onRefresh: _refreshCatalogSilently,
      child: CustomScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          SliverToBoxAdapter(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                  child: Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              gradient: const LinearGradient(
                colors: [
                  StitchColors.surfaceLowest,
                  StitchColors.surfaceLow,
                  StitchColors.surfaceContainer,
                ],
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              ),
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: StitchColors.outlineVariant),
              boxShadow: StitchColors.softCardShadow,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      width: 46,
                      height: 46,
                      decoration: BoxDecoration(
                        color: StitchColors.surfaceLowest,
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: StitchColors.outlineVariant),
                        boxShadow: StitchColors.softCardShadow,
                      ),
                      child: const Icon(Icons.storefront_rounded,
                          color: StitchColors.primary, size: 24),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            storeName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.w800,
                              color: StitchColors.onSurface,
                              letterSpacing: -0.3,
                            ),
                          ),
                          const SizedBox(height: 3),
                          Row(
                            children: [
                              const Icon(Icons.verified_rounded,
                                  size: 14, color: StitchColors.primary),
                              const SizedBox(width: 4),
                              Expanded(
                                child: Text(
                                  'Partner Store • $storeCatLabel',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                    color: StitchColors.onSurfaceVariant,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 10, vertical: 6),
                      decoration: BoxDecoration(
                        color: StitchColors.surfaceLowest,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: StitchColors.outlineVariant),
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const StitchStarIcon(size: 13),
                              const SizedBox(width: 3),
                              Text(
                                (storeRating ?? 4.8).toStringAsFixed(1),
                                style: const TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                  color: StitchColors.onSurface,
                                ),
                              ),
                            ],
                          ),
                          if (storeDist != null)
                            Text(
                              '${storeDist.toStringAsFixed(1)} km',
                              style: const TextStyle(
                                fontSize: 10.5,
                                fontWeight: FontWeight.w600,
                                color: StitchColors.onSurfaceVariant,
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                if (_nearbyClusterStores.length > 1) ...[
                  const Row(
                    children: [
                      Icon(Icons.swap_horiz_rounded,
                          size: 15, color: StitchColors.primary),
                      SizedBox(width: 5),
                      Text(
                        'Nearby Stores (≤ 2 km) • Switch & Add',
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w800,
                          color: StitchColors.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  SizedBox(
                    height: 36,
                    child: ListView.separated(
                      scrollDirection: Axis.horizontal,
                      itemCount: _nearbyClusterStores.length,
                      separatorBuilder: (_, __) => const SizedBox(width: 8),
                      itemBuilder: (_, idx) {
                        final s = _nearbyClusterStores[idx];
                        final sid = parseSafeInt(s['id']) ?? 0;
                        final selId = parseSafeInt(_selectedStore?['id']) ?? 0;
                        final isCurrent = sid == selId;
                        final sName =
                            (s['store_name'] ?? s['name'] ?? 'Store')
                                .toString();
                        final km = parseSafeDouble(s['_clusterKm']) ?? 0.0;
                        final inCartCount = _multiCart[sid]
                                ?.values
                                .fold<int>(0, (a, b) => a + b) ??
                            0;
                        return ChoiceChip(
                          selected: isCurrent,
                          showCheckmark: false,
                          onSelected: (_) {
                            if (!isCurrent) _selectStore(s);
                          },
                          selectedColor: StitchColors.primary,
                          backgroundColor: StitchColors.surfaceLowest,
                          materialTapTargetSize:
                              MaterialTapTargetSize.shrinkWrap,
                          visualDensity: VisualDensity.compact,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(999),
                            side: BorderSide(
                              color: isCurrent
                                  ? StitchColors.primary
                                  : StitchColors.outlineVariant,
                            ),
                          ),
                          label: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                isCurrent
                                    ? sName
                                    : '$sName • ${km.toStringAsFixed(1)} km',
                                style: TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w700,
                                  color: isCurrent
                                      ? Colors.white
                                      : StitchColors.onSurface,
                                ),
                              ),
                              if (inCartCount > 0) ...[
                                const SizedBox(width: 5),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 5, vertical: 1),
                                  decoration: BoxDecoration(
                                    color: isCurrent
                                        ? Colors.white.withValues(alpha: 0.25)
                                        : StitchColors.primary
                                            .withValues(alpha: 0.12),
                                    borderRadius: BorderRadius.circular(999),
                                  ),
                                  child: Text(
                                    '$inCartCount',
                                    style: TextStyle(
                                      fontSize: 10.5,
                                      fontWeight: FontWeight.w800,
                                      color: isCurrent
                                          ? Colors.white
                                          : StitchColors.primary,
                                    ),
                                  ),
                                ),
                              ],
                            ],
                          ),
                        );
                      },
                    ),
                  ),
                  const SizedBox(height: 10),
                ],
                TextField(
                  onChanged: (v) => setState(() => _catalogSearch = v),
                  style: const TextStyle(
                    fontSize: 14,
                    color: StitchColors.onSurface,
                  ),
                  decoration: InputDecoration(
                    hintText: 'Search items in $storeName...',
                    hintStyle:
                        const TextStyle(color: StitchColors.onSurfaceMuted),
                    prefixIcon: const Icon(Icons.search_rounded,
                        size: 20, color: StitchColors.onSurfaceVariant),
                    suffixIcon: IconButton(
                      tooltip: 'Voice search',
                      icon: const Icon(Icons.mic_none_rounded,
                          size: 20, color: StitchColors.primary),
                      onPressed: () {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text('Type item name in search bar'),
                            duration: Duration(seconds: 2),
                          ),
                        );
                      },
                    ),
                    filled: true,
                    fillColor: StitchColors.surfaceLowest,
                    isDense: true,
                    contentPadding: const EdgeInsets.symmetric(vertical: 11),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(999),
                      borderSide:
                          const BorderSide(color: StitchColors.outlineVariant),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(999),
                      borderSide:
                          const BorderSide(color: StitchColors.outlineVariant),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(999),
                      borderSide: const BorderSide(
                          color: StitchColors.primary, width: 1.5),
                    ),
                  ),
                ),
              ],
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
                    avatar: Icon(
                      selected
                          ? Icons.check_rounded
                          : (cat == 'All'
                              ? Icons.apps_rounded
                              : Icons.grid_view_rounded),
                      size: 15,
                      color: selected ? Colors.white : StitchColors.primary,
                    ),
                    label: Text(
                      cat,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: selected
                            ? Colors.white
                            : StitchColors.onSurface,
                      ),
                    ),
                    selected: selected,
                    showCheckmark: false,
                    selectedColor: StitchColors.primary,
                    backgroundColor: StitchColors.surfaceLowest,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(999),
                      side: BorderSide(
                        color: selected
                            ? StitchColors.primary
                            : StitchColors.outlineVariant,
                      ),
                    ),
                    onSelected: (_) =>
                        setState(() => _selectedCatalogCategory = cat),
                  ),
                );
              }).toList(),
            ),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 4),
          child: Row(
            children: [
              Text(
                '${filtered.length} ${filtered.length == 1 ? 'Item' : 'Items'}',
                style: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                  color: StitchColors.onSurface,
                ),
              ),
              const Spacer(),
              StitchPressScale(
                onTap: _showCatalogSortSheet,
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
                  decoration: BoxDecoration(
                    color: _catalogSortMode != 'default'
                        ? StitchColors.secondaryContainer
                        : StitchColors.surfaceLowest,
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(
                      color: _catalogSortMode != 'default'
                          ? StitchColors.primary
                          : StitchColors.outlineVariant,
                    ),
                    boxShadow: StitchColors.softCardShadow,
                  ),
                  child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.swap_vert_rounded,
                          size: 15, color: StitchColors.onSurfaceVariant),
                      SizedBox(width: 4),
                      Text(
                        'Sort By',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: StitchColors.onSurface,
                        ),
                      ),
                      SizedBox(width: 2),
                      Icon(Icons.expand_more_rounded,
                          size: 15, color: StitchColors.onSurfaceVariant),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 8),
              StitchPressScale(
                onTap: _showCatalogFilterSheet,
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
                  decoration: BoxDecoration(
                    color: _catalogFilterMode != 'all'
                        ? StitchColors.secondaryContainer
                        : StitchColors.surfaceLowest,
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(
                      color: _catalogFilterMode != 'all'
                          ? StitchColors.primary
                          : StitchColors.outlineVariant,
                    ),
                    boxShadow: StitchColors.softCardShadow,
                  ),
                  child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.filter_alt_outlined,
                          size: 15, color: StitchColors.onSurfaceVariant),
                      SizedBox(width: 4),
                      Text(
                        'Filter',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: StitchColors.onSurface,
                        ),
                      ),
                      SizedBox(width: 2),
                      Icon(Icons.expand_more_rounded,
                          size: 15, color: StitchColors.onSurfaceVariant),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
              ],
            ),
          ),
          if (filtered.isEmpty)
            const SliverFillRemaining(
              hasScrollBody: false,
              child: Center(
                child: Text(
                  'No matching items found in this store.',
                  style: TextStyle(color: StitchColors.onSurfaceVariant),
                ),
              ),
            )
          else
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 20),
              sliver: SliverGrid(
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 2,
                  mainAxisSpacing: 12,
                  crossAxisSpacing: 12,
                  childAspectRatio: 0.60,
                ),
                delegate: SliverChildBuilderDelegate(
                  (_, i) {
                      final p = filtered[i];
                      final pid = parseSafeInt(p['id']) ?? i;
                      final qty = _cartQty[pid] ?? 0;
                      final draft = _draftQty[pid] ?? 1;
                      final inStock = p['in_stock'] != false;
                      final isFav = _favoriteProductIds.contains(pid);
                      final isBestseller = p['is_bestseller'] == true ||
                          p['bestseller'] == true;
                      final mrpVal = parseSafeDouble(p['mrp']);
                      final priceVal = parseSafeDouble(p['price']) ?? 0;
                      final hasDiscount =
                          mrpVal != null && mrpVal > priceVal && priceVal > 0;
                      final offPct = hasDiscount
                          ? (((mrpVal - priceVal) / mrpVal) * 100).round()
                          : 0;
                      return StitchFadeSlideIn(
                        delay: Duration(milliseconds: (i.clamp(0, 6)) * 24),
                        child: Container(
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: StitchColors.surfaceLowest,
                            borderRadius: BorderRadius.circular(20),
                            border: Border.all(
                              color: qty > 0
                                  ? StitchColors.primary
                                  : StitchColors.outlineVariant,
                              width: qty > 0 ? 1.6 : 1.0,
                            ),
                            boxShadow: StitchColors.softCardShadow,
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Stack(
                                children: [
                                  Container(
                                    width: double.infinity,
                                    padding: const EdgeInsets.symmetric(
                                        vertical: 12),
                                    decoration: BoxDecoration(
                                      color: StitchColors.surfaceLow,
                                      borderRadius: BorderRadius.circular(14),
                                    ),
                                    alignment: Alignment.center,
                                    child: StoreProductThumbnail(
                                      storeCategory: storeCategory,
                                      item: p,
                                      size: 64,
                                      borderRadius: 12,
                                    ),
                                  ),
                                  if (isBestseller || inStock)
                                    Positioned(
                                      top: 6,
                                      left: 6,
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(
                                            horizontal: 6, vertical: 2.5),
                                        decoration: BoxDecoration(
                                          color: isBestseller
                                              ? StitchColors.accentLavender
                                              : StitchColors.accentMint,
                                          borderRadius:
                                              BorderRadius.circular(999),
                                        ),
                                        child: Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            Icon(
                                              isBestseller
                                                  ? Icons
                                                      .workspace_premium_rounded
                                                  : Icons.check_circle_rounded,
                                              size: 11,
                                              color: isBestseller
                                                  ? StitchColors
                                                      .accentLavenderInk
                                                  : StitchColors.accentMintInk,
                                            ),
                                            const SizedBox(width: 3),
                                            Text(
                                              isBestseller
                                                  ? 'Bestseller'
                                                  : 'In Stock',
                                              style: TextStyle(
                                                fontSize: 9.5,
                                                fontWeight: FontWeight.w700,
                                                color: isBestseller
                                                    ? StitchColors
                                                        .accentLavenderInk
                                                    : StitchColors
                                                        .accentMintInk,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  Positioned(
                                    top: 6,
                                    right: 6,
                                    child: InkWell(
                                      onTap: () {
                                        setState(() {
                                          if (isFav) {
                                            _favoriteProductIds.remove(pid);
                                          } else {
                                            _favoriteProductIds.add(pid);
                                          }
                                        });
                                      },
                                      borderRadius: BorderRadius.circular(999),
                                      child: Container(
                                        width: 26,
                                        height: 26,
                                        decoration: BoxDecoration(
                                          color: StitchColors.surfaceLowest
                                              .withValues(alpha: 0.94),
                                          shape: BoxShape.circle,
                                          border: Border.all(
                                              color:
                                                  StitchColors.outlineVariant),
                                        ),
                                        child: Icon(
                                          isFav
                                              ? Icons.favorite_rounded
                                              : Icons.favorite_border_rounded,
                                          size: 14,
                                          color: isFav
                                              ? StitchColors.error
                                              : StitchColors.onSurfaceVariant,
                                        ),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 8),
                              Text(
                                p['name'].toString(),
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w700,
                                  color: StitchColors.onSurface,
                                  height: 1.2,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                '${p['unit'] ?? '1 pc'}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 11.5,
                                  color: StitchColors.onSurfaceVariant,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                              const Spacer(),
                              Wrap(
                                spacing: 5,
                                runSpacing: 2,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: [
                                  Text(
                                    '₹${p['price']}',
                                    style: const TextStyle(
                                      fontSize: 14,
                                      fontWeight: FontWeight.w800,
                                      color: StitchColors.onSurface,
                                    ),
                                  ),
                                  if (hasDiscount) ...[
                                    Text(
                                      '₹${mrpVal.toStringAsFixed(0)}',
                                      style: const TextStyle(
                                        fontSize: 11,
                                        color: StitchColors.onSurfaceMuted,
                                        decoration: TextDecoration.lineThrough,
                                      ),
                                    ),
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 5, vertical: 1.5),
                                      decoration: BoxDecoration(
                                        color: StitchColors.accentMint,
                                        borderRadius: BorderRadius.circular(5),
                                      ),
                                      child: Text(
                                        '$offPct% OFF',
                                        style: const TextStyle(
                                          fontSize: 9.5,
                                          fontWeight: FontWeight.w700,
                                          color: StitchColors.accentMintInk,
                                        ),
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                              const SizedBox(height: 7),
                              if (!inStock)
                                Container(
                                  width: double.infinity,
                                  alignment: Alignment.center,
                                  padding:
                                      const EdgeInsets.symmetric(vertical: 6),
                                  decoration: BoxDecoration(
                                    color: StitchColors.errorContainer,
                                    borderRadius: BorderRadius.circular(999),
                                  ),
                                  child: const Text(
                                    'Out of stock',
                                    style: TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w700,
                                      color: StitchColors.onErrorContainer,
                                    ),
                                  ),
                                )
                              else if (qty == 0)
                                Row(
                                  children: [
                                    Container(
                                      height: 30,
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 4),
                                      decoration: BoxDecoration(
                                        color: StitchColors.surfaceLow,
                                        borderRadius:
                                            BorderRadius.circular(999),
                                        border: Border.all(
                                            color: StitchColors.outlineVariant),
                                      ),
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          InkWell(
                                            onTap: () {
                                              if (draft > 1) {
                                                setState(() =>
                                                    _draftQty[pid] = draft - 1);
                                              }
                                            },
                                            borderRadius:
                                                BorderRadius.circular(999),
                                            child: const Padding(
                                              padding: EdgeInsets.all(3),
                                              child: Icon(Icons.remove,
                                                  size: 13,
                                                  color: StitchColors
                                                      .onSurfaceVariant),
                                            ),
                                          ),
                                          Padding(
                                            padding: const EdgeInsets.symmetric(
                                                horizontal: 3),
                                            child: Text(
                                              '$draft',
                                              style: const TextStyle(
                                                fontSize: 11.5,
                                                fontWeight: FontWeight.w700,
                                                color: StitchColors.onSurface,
                                              ),
                                            ),
                                          ),
                                          InkWell(
                                            onTap: () => setState(() =>
                                                _draftQty[pid] = draft + 1),
                                            borderRadius:
                                                BorderRadius.circular(999),
                                            child: const Padding(
                                              padding: EdgeInsets.all(3),
                                              child: Icon(Icons.add,
                                                  size: 13,
                                                  color: StitchColors.primary),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                    const SizedBox(width: 6),
                                    Expanded(
                                      child: InkWell(
                                        onTap: () => _setQty(pid, draft),
                                        borderRadius:
                                            BorderRadius.circular(999),
                                        child: Container(
                                          height: 30,
                                          decoration: BoxDecoration(
                                            gradient:
                                                StitchColors.cobaltGradient,
                                            borderRadius:
                                                BorderRadius.circular(999),
                                          ),
                                          child: const Row(
                                            mainAxisAlignment:
                                                MainAxisAlignment.center,
                                            children: [
                                              Icon(
                                                  Icons
                                                      .shopping_basket_outlined,
                                                  size: 13,
                                                  color: Colors.white),
                                              SizedBox(width: 4),
                                              Text(
                                                'Add',
                                                style: TextStyle(
                                                  color: Colors.white,
                                                  fontSize: 11.5,
                                                  fontWeight: FontWeight.w700,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ),
                                    ),
                                  ],
                                )
                              else
                                Container(
                                  height: 30,
                                  width: double.infinity,
                                  decoration: BoxDecoration(
                                    color: StitchColors.surfaceLow,
                                    borderRadius: BorderRadius.circular(999),
                                    border: Border.all(
                                        color: StitchColors.primary),
                                  ),
                                  child: Row(
                                    mainAxisAlignment:
                                        MainAxisAlignment.spaceEvenly,
                                    children: [
                                      InkWell(
                                        onTap: () => _setQty(pid, qty - 1),
                                        borderRadius:
                                            BorderRadius.circular(999),
                                        child: const Padding(
                                          padding: EdgeInsets.symmetric(
                                              horizontal: 8, vertical: 5),
                                          child: Icon(Icons.remove,
                                              size: 14,
                                              color: StitchColors.primary),
                                        ),
                                      ),
                                      Text(
                                        '$qty in cart',
                                        style: const TextStyle(
                                          fontSize: 11.5,
                                          fontWeight: FontWeight.w800,
                                          color: StitchColors.primary,
                                        ),
                                      ),
                                      InkWell(
                                        onTap: () => _setQty(pid, qty + 1),
                                        borderRadius:
                                            BorderRadius.circular(999),
                                        child: const Padding(
                                          padding: EdgeInsets.symmetric(
                                              horizontal: 8, vertical: 5),
                                          child: Icon(Icons.add,
                                              size: 14,
                                              color: StitchColors.primary),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                            ],
                          ),
                        ),
                      );
                    },
                    childCount: filtered.length,
                  ),
                ),
              ),
        ],
      ),
    );
  }

  Widget _buildCheckoutBar() {
    final units = _cartTotalUnits;
    final sub = _cartSubtotal;
    final subStr = sub % 1 == 0 ? sub.toInt().toString() : sub.toStringAsFixed(2);
    return SafeArea(
      child: Container(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
        decoration: BoxDecoration(
          color: StitchColors.surfaceLowest,
          border: const Border(
            top: BorderSide(color: StitchColors.outlineVariant),
          ),
          boxShadow: StitchColors.softCardShadow,
        ),
        child: Row(
          children: [
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    _cartStoreCount > 1
                        ? '$units ${units == 1 ? 'item' : 'items'} • $_cartStoreCount stores'
                        : '$units ${units == 1 ? 'item' : 'items'} in Cart',
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: StitchColors.onSurfaceVariant,
                    ),
                  ),
                  Text(
                    '₹$subStr',
                    style: const TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w800,
                      color: StitchColors.onSurface,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 12),
            Container(
              decoration: BoxDecoration(
                gradient: StitchColors.cobaltGradient,
                borderRadius: BorderRadius.circular(999),
                boxShadow: StitchColors.softCardShadow,
              ),
              child: Material(
                color: Colors.transparent,
                child: InkWell(
                  onTap: _openCartScreen,
                  borderRadius: BorderRadius.circular(999),
                  child: const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 20, vertical: 12),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.shopping_cart_checkout_rounded,
                            size: 19, color: Colors.white),
                        SizedBox(width: 8),
                        Text(
                          'View Cart',
                          style: TextStyle(
                            fontSize: 14.5,
                            fontWeight: FontWeight.w700,
                            color: Colors.white,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _showOptionPickerSheet({
    required String title,
    required List<(String id, String label, IconData icon)> options,
    required String current,
    required ValueChanged<String> onSelected,
  }) async {
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: StitchColors.surfaceLowest,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 36,
                  height: 4,
                  decoration: BoxDecoration(
                    color: StitchColors.outlineVariant,
                    borderRadius: BorderRadius.circular(999),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Text(
                title,
                style: const TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w800,
                  color: StitchColors.onSurface,
                ),
              ),
              const SizedBox(height: 10),
              ...options.map((opt) {
                final selected = opt.$1 == current;
                return ListTile(
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                  tileColor: selected ? StitchColors.surfaceLow : null,
                  leading: Icon(
                    opt.$3,
                    color: selected
                        ? StitchColors.primary
                        : StitchColors.onSurfaceVariant,
                  ),
                  title: Text(
                    opt.$2,
                    style: TextStyle(
                      fontWeight:
                          selected ? FontWeight.w700 : FontWeight.w600,
                      color: StitchColors.onSurface,
                    ),
                  ),
                  trailing: selected
                      ? const Icon(Icons.check_circle_rounded,
                          color: StitchColors.primary)
                      : null,
                  onTap: () {
                    onSelected(opt.$1);
                    Navigator.pop(ctx);
                  },
                );
              }),
            ],
          ),
        ),
      ),
    );
  }

  void _showStoreSortSheet() {
    _showOptionPickerSheet(
      title: 'Sort Partner Stores',
      current: _storeSortMode,
      options: const [
        ('recommended', 'Recommended (#1 Top Ranked)', Icons.auto_awesome_rounded),
        ('rating', 'Highest Rated', Icons.star_rounded),
        ('distance', 'Nearest First', Icons.location_on_rounded),
        ('name', 'Name (A to Z)', Icons.sort_by_alpha_rounded),
      ],
      onSelected: (v) => setState(() => _storeSortMode = v),
    );
  }

  void _showCatalogSortSheet() {
    _showOptionPickerSheet(
      title: 'Sort Items By',
      current: _catalogSortMode,
      options: const [
        ('default', 'Default Order', Icons.sort_rounded),
        ('price_low', 'Price: Low to High', Icons.arrow_upward_rounded),
        ('price_high', 'Price: High to Low', Icons.arrow_downward_rounded),
        ('name', 'Name (A to Z)', Icons.sort_by_alpha_rounded),
      ],
      onSelected: (v) => setState(() => _catalogSortMode = v),
    );
  }

  void _showCatalogFilterSheet() {
    _showOptionPickerSheet(
      title: 'Filter Store Items',
      current: _catalogFilterMode,
      options: const [
        ('all', 'All Items', Icons.grid_view_rounded),
        ('bestsellers', 'Bestsellers Only', Icons.workspace_premium_rounded),
        ('instock', 'In Stock Only', Icons.check_circle_outline_rounded),
        ('favorites', 'Saved Favorites', Icons.favorite_rounded),
      ],
      onSelected: (v) => setState(() => _catalogFilterMode = v),
    );
  }
}
