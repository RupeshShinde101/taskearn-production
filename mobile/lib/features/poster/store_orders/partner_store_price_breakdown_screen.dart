import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:go_router/go_router.dart';
import 'package:latlong2/latlong.dart';
import 'package:provider/provider.dart';
import 'package:razorpay_flutter/razorpay_flutter.dart';
import 'package:socket_io_client/socket_io_client.dart' as io;
import '../../../core/network/app_socket_helper.dart';
import '../../partner/services/partner_api_service.dart';
import '../../../shared/providers/auth_provider.dart';
import '../../../shared/providers/task_provider.dart';
import '../../../core/location/location_service.dart';
import '../../../core/network/api_service.dart';
import '../../../core/storage/storage_service.dart';
import '../../../core/theme/app_theme.dart';
import '../../../shared/widgets/payment_completed_dialog.dart';
import '../../partner/onboarding/partner_onboarding_helpers.dart';

/// Dedicated Price Breakdown & Razorpay Payment screen for Store, Grocery & Shopping orders.
/// Displays item totals, GST (if applicable), delivery charges, platform fee, and Pay button.
/// After successful Razorpay payment -> posts task -> waits for Store Partner acceptance
/// and automatically redirects Poster to PosterTaskInProgressScreen.
class PartnerStorePriceBreakdownScreen extends StatefulWidget {
  /// True while this screen is mounted so app-level resume recovery defers to it.
  static bool isActiveScreen = false;

  final Map<String, dynamic> store;
  final List<Map<String, dynamic>> itemsPayload;
  final List<Map<String, dynamic>>? multiStoreRequests;
  final List<Map<String, dynamic>>? multiStoreBundles;
  final String dropAddress;
  final double dropLat;
  final double dropLng;

  const PartnerStorePriceBreakdownScreen({
    super.key,
    required this.store,
    required this.itemsPayload,
    this.multiStoreRequests,
    this.multiStoreBundles,
    required this.dropAddress,
    required this.dropLat,
    required this.dropLng,
  });

  @override
  State<PartnerStorePriceBreakdownScreen> createState() =>
      _PartnerStorePriceBreakdownScreenState();
}

class _PartnerStorePriceBreakdownScreenState
    extends State<PartnerStorePriceBreakdownScreen>
    with WidgetsBindingObserver {
  late final Razorpay _razorpay;
  bool _loading = true;
  bool _paying = false;
  String? _error;
  Map<String, dynamic>? _quote;
  double? _roadDistanceKm;
  late List<Map<String, dynamic>> _editableBundles;
  PaymentSuccessResponse? _pendingRazorpaySuccess;
  String? _activeRazorpayOrderId;
  bool _razorpayCallbackHandled = false;
  bool _recoveringOrder = false;

  @override
  void initState() {
    super.initState();
    PartnerStorePriceBreakdownScreen.isActiveScreen = true;
    WidgetsBinding.instance.addObserver(this);
    _editableBundles = _initEditableBundles();
    _razorpay = Razorpay();
    _razorpay.on(Razorpay.EVENT_PAYMENT_SUCCESS, _onRazorpaySuccess);
    _razorpay.on(Razorpay.EVENT_PAYMENT_ERROR, _onRazorpayError);
    _razorpay.on(Razorpay.EVENT_EXTERNAL_WALLET, _onExternalWallet);
    _loadQuote();
  }

  List<Map<String, dynamic>> _initEditableBundles() {
    if (widget.multiStoreBundles != null && widget.multiStoreBundles!.isNotEmpty) {
      return widget.multiStoreBundles!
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
    }
    final fallbackQty = <int, int>{};
    for (final it in widget.itemsPayload) {
      final pid = parseSafeInt(it['productId']);
      final qty = parseSafeInt(it['quantity']) ?? 0;
      if (pid != null && qty > 0) fallbackQty[pid] = qty;
    }
    return [
      {
        'store': Map<String, dynamic>.from(widget.store),
        'catalog': <Map<String, dynamic>>[],
        'cartQty': fallbackQty,
      },
    ];
  }

  List<Map<String, dynamic>> get _activeStoreRequests {
    final reqs = <Map<String, dynamic>>[];
    for (final b in _editableBundles) {
      final sid = parseSafeInt((b['store'] as Map)['id']) ?? 0;
      final qtyMap = b['cartQty'] as Map<int, int>;
      final items = qtyMap.entries
          .where((e) => e.value > 0)
          .map((e) => {'productId': e.key, 'quantity': e.value})
          .toList();
      if (sid > 0 && items.isNotEmpty) {
        reqs.add({'storeId': sid, 'items': items});
      }
    }
    return reqs;
  }

  @override
  void dispose() {
    PartnerStorePriceBreakdownScreen.isActiveScreen = false;
    WidgetsBinding.instance.removeObserver(this);
    _razorpay.clear();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed &&
        _activeRazorpayOrderId != null &&
        !_razorpayCallbackHandled) {
      // Allow 1.2s for Razorpay SDK onActivityResult; if UPI switch dropped it,
      // query the backend to verify & create the order from Razorpay servers.
      Future.delayed(const Duration(milliseconds: 1200), () {
        if (mounted &&
            _activeRazorpayOrderId != null &&
            !_razorpayCallbackHandled) {
          unawaited(_recoverPendingOrderIfPaid());
        }
      });
    }
  }

  bool get _isMultiStore => _activeStoreRequests.length > 1;

  Future<void> _loadQuote() async {
    final reqs = _activeStoreRequests;
    if (reqs.isEmpty) {
      if (mounted) Navigator.of(context).pop();
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      Map<String, dynamic> res;
      if (reqs.length > 1) {
        try {
          res = await PartnerApiService.quoteMultiStoreOrder(
            stores: reqs,
            dropLat: widget.dropLat,
            dropLng: widget.dropLng,
          );
        } catch (e) {
          final msg = e.toString().toLowerCase();
          if ((msg.contains('not found') || msg.contains('404')) &&
              _editableBundles.isNotEmpty) {
            res = {'quote': _buildLocalMultiStoreQuote()};
          } else {
            rethrow;
          }
        }
      } else {
        final single = reqs.first;
        res = await PartnerApiService.quoteStoreOrder(
          storeId: parseSafeInt(single['storeId']) ??
              (parseSafeInt(widget.store['id']) ?? 0),
          items: List<Map<String, dynamic>>.from(single['items'] as List),
          dropLat: widget.dropLat,
          dropLng: widget.dropLng,
        );
      }
      if (!mounted) return;
      final rawQuote = res['quote'];
      if (rawQuote is! Map) {
        throw Exception(res['error']?.toString() ?? 'Unable to calculate quote');
      }
      setState(() {
        _quote = Map<String, dynamic>.from(rawQuote);
        _loading = false;
      });
      unawaited(_computeRoadDistance());
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString().replaceFirst('Exception: ', '');
        _loading = false;
      });
    }
  }

  Future<void> _computeRoadDistance() async {
    final waypoints = <LatLng>[];
    final stops = _quote?['stops'];
    if (stops is List && stops.isNotEmpty) {
      for (final st in stops) {
        if (st is Map) {
          final sid = parseSafeInt(st['storeId'] ?? st['store_id']);
          final bundle = _editableBundles.cast<Map<String, dynamic>?>().firstWhere(
                (b) => parseSafeInt((b?['store'] as Map?)?['id']) == sid,
                orElse: () => null,
              );
          final storeMap = (bundle?['store'] as Map?) ?? st;
          final lat = _parseNum(storeMap['lat']);
          final lng = _parseNum(storeMap['lng'] ?? storeMap['lon']);
          if (lat != null && lng != null) waypoints.add(LatLng(lat, lng));
        }
      }
    }
    if (waypoints.isEmpty) {
      for (final b in _editableBundles) {
        final qtyMap = b['cartQty'] as Map<int, int>;
        if (!qtyMap.values.any((q) => q > 0)) continue;
        final st = b['store'] as Map<String, dynamic>;
        final lat = _parseNum(st['lat']);
        final lng = _parseNum(st['lng'] ?? st['lon']);
        if (lat != null && lng != null) waypoints.add(LatLng(lat, lng));
      }
    }
    if (waypoints.isEmpty) return;
    waypoints.add(LatLng(widget.dropLat, widget.dropLng));

    double totalKm = 0.0;
    for (int i = 0; i < waypoints.length - 1; i++) {
      totalKm += await LocationService.calculateRoadDistance(
        waypoints[i],
        waypoints[i + 1],
      );
    }
    if (mounted && totalKm > 0) {
      setState(() => _roadDistanceKm = double.parse(totalKm.toStringAsFixed(1)));
    }
  }

  void _updateItemQty(int storeId, int productId, int nextQty) {
    setState(() {
      for (final b in _editableBundles) {
        final sid = parseSafeInt((b['store'] as Map)['id']) ?? 0;
        if (storeId == 0 || sid == storeId) {
          final qtyMap = b['cartQty'] as Map<int, int>;
          if (nextQty <= 0) {
            qtyMap.remove(productId);
          } else {
            qtyMap[productId] = nextQty;
          }
          break;
        }
      }
    });
    _loadQuote();
  }

  Map<String, dynamic> _buildLocalMultiStoreQuote() {
    final bundles = _editableBundles
        .where((b) => (b['cartQty'] as Map<int, int>).values.any((q) => q > 0))
        .toList();
    final remaining = List<Map<String, dynamic>>.from(bundles);
    final ordered = <Map<String, dynamic>>[];
    double curLat = widget.dropLat;
    double curLng = widget.dropLng;

    // Nearest-first chained route from first store -> remaining stores -> drop
    if (remaining.isNotEmpty) {
      ordered.add(remaining.removeAt(0));
      final st0 = ordered.first['store'] as Map<String, dynamic>;
      curLat = parseSafeDouble(st0['lat']) ?? widget.dropLat;
      curLng = parseSafeDouble(st0['lng']) ?? widget.dropLng;
    }
    double totalKm = 0.0;
    while (remaining.isNotEmpty) {
      int bestIdx = 0;
      double bestDist = double.infinity;
      for (int i = 0; i < remaining.length; i++) {
        final st = remaining[i]['store'] as Map<String, dynamic>;
        final sLat = parseSafeDouble(st['lat']) ?? curLat;
        final sLng = parseSafeDouble(st['lng']) ?? curLng;
        final km = Geolocator.distanceBetween(curLat, curLng, sLat, sLng) / 1000.0;
        if (km < bestDist) {
          bestDist = km;
          bestIdx = i;
        }
      }
      totalKm += bestDist.isFinite ? bestDist : 0.5;
      final picked = remaining.removeAt(bestIdx);
      ordered.add(picked);
      final pStore = picked['store'] as Map<String, dynamic>;
      curLat = parseSafeDouble(pStore['lat']) ?? curLat;
      curLng = parseSafeDouble(pStore['lng']) ?? curLng;
    }
    // Final leg: last store -> drop
    totalKm += Geolocator.distanceBetween(
            curLat, curLng, widget.dropLat, widget.dropLng) /
        1000.0;
    totalKm = double.parse(totalKm.toStringAsFixed(2));

    double itemsSubtotal = 0.0;
    final allItems = <Map<String, dynamic>>[];
    final stops = <Map<String, dynamic>>[];
    for (int i = 0; i < ordered.length; i++) {
      final b = ordered[i];
      final st = b['store'] as Map<String, dynamic>;
      final cat = (b['catalog'] as List?)?.cast<Map<String, dynamic>>() ?? const [];
      final qtyMap = b['cartQty'] as Map<int, int>;
      final priceMap = <int, Map<String, dynamic>>{};
      for (final p in cat) {
        final pid = parseSafeInt(p['id']);
        if (pid != null) priceMap[pid] = p;
      }
      double stopItems = 0.0;
      for (final e in qtyMap.entries) {
        if (e.value <= 0) continue;
        final prod = priceMap[e.key];
        final unitPrice =
            double.tryParse('${prod?['price'] ?? 0}') ?? 0.0;
        final lineTotal = unitPrice * e.value;
        stopItems += lineTotal;
        allItems.add({
          'name':
              '${prod?['name'] ?? 'Item'} (${st['store_name'] ?? st['name'] ?? 'Store'})',
          'quantity': e.value,
          'lineTotal': lineTotal,
        });
      }
      itemsSubtotal += stopItems;
      stops.add({
        'stopSequence': i + 1,
        'storeId': parseSafeInt(st['id']) ?? 0,
        'storeName': (st['store_name'] ?? st['name'] ?? 'Store').toString(),
        'itemsTotal': stopItems,
      });
    }

    final routeFee = math.max(30, (30 + 10 * totalKm).round()).toDouble();
    final extraStopFee = (9 * math.max(0, ordered.length - 1)).toDouble();
    const posterPlatformFee = 5.0;
    final totalPaid = itemsSubtotal + routeFee + extraStopFee + posterPlatformFee;
    final deliveryEarning =
        double.parse(((routeFee * 0.90) + extraStopFee).toStringAsFixed(2));

    return {
      'itemsSubtotal': itemsSubtotal,
      'itemsAmount': itemsSubtotal,
      'items': allItems,
      'stops': stops,
      'storeCount': ordered.length,
      'totalRouteKm': totalKm,
      'distanceKm': totalKm,
      'routeFee': routeFee,
      'deliveryFee': routeFee,
      'extraStopFee': extraStopFee,
      'posterPlatformFee': posterPlatformFee,
      'totalPaid': totalPaid,
      'deliveryEarning': deliveryEarning,
      'isLocalFallback': true,
    };
  }

  Future<void> _startRazorpayPayment() async {
    if (_quote == null || _paying) return;
    if (_pendingRazorpaySuccess != null) {
      setState(() => _paying = true);
      await _onRazorpaySuccess(_pendingRazorpaySuccess!);
      return;
    }
    final reqs = _activeStoreRequests;
    if (reqs.isEmpty) return;
    setState(() => _paying = true);
    try {
      final firstReq = reqs.first;
      final firstSid = parseSafeInt(firstReq['storeId']) ??
          (parseSafeInt(widget.store['id']) ?? 0);
      final firstItems = List<Map<String, dynamic>>.from(firstReq['items'] as List);
      final orderRes = reqs.length > 1
          ? await PartnerApiService.createMultiStoreRazorpayOrder(
              stores: reqs,
              dropLat: widget.dropLat,
              dropLng: widget.dropLng,
            )
          : await PartnerApiService.createStoreRazorpayOrder(
              storeId: firstSid,
              items: firstItems,
              dropLat: widget.dropLat,
              dropLng: widget.dropLng,
            );
      if (!mounted) return;
      final rzpKey = (orderRes['razorpayKeyId'] ??
              orderRes['key'] ??
              orderRes['razorpay_key_id'] ??
              orderRes['razorpay_key'] ??
              '')
          .toString()
          .trim();
      if (rzpKey.isEmpty) {
        setState(() => _paying = false);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Razorpay key unavailable from server. Please try again.'),
            backgroundColor: AppColors.danger,
          ),
        );
        return;
      }
      final rzpOrderId = (orderRes['razorpayOrderId'] ?? '').toString().trim();
      _activeRazorpayOrderId = rzpOrderId.isNotEmpty ? rzpOrderId : null;
      _razorpayCallbackHandled = false;
      if (_activeRazorpayOrderId != null) {
        final activeReqs = _activeStoreRequests;
        final recStoreId = activeReqs.isNotEmpty
            ? (parseSafeInt(activeReqs.first['storeId']) ?? 0)
            : (parseSafeInt(widget.store['id']) ?? 0);
        final recItems = activeReqs.isNotEmpty
            ? List<Map<String, dynamic>>.from(activeReqs.first['items'] as List)
            : widget.itemsPayload;
        await StorageService.savePendingStoreCheckout({
          'storeId': recStoreId,
          'storeName': widget.store['store_name']?.toString() ?? 'Partner Store',
          'items': recItems,
          'dropLat': widget.dropLat,
          'dropLng': widget.dropLng,
          'dropAddress': widget.dropAddress,
          'razorpayOrderId': _activeRazorpayOrderId,
          'amountPaid': _quote?['totalPaid'] ?? 0,
        });
      }
      if (!mounted) return;
      final user = context.read<AuthProvider>().user;
      _razorpay.open({
        'key': rzpKey,
        'amount': orderRes['amountPaise'],
        'order_id': rzpOrderId,
        'name': 'Workmate4u',
        'description':
            'Prepaid Order - ${widget.store['store_name'] ?? 'Partner Store'}',
        'prefill': {
          'email': user?.email ?? '',
          'contact': user?.phone ?? '',
        },
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _paying = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(e.toString().replaceFirst('Exception: ', '')),
          backgroundColor: AppColors.danger,
        ),
      );
    }
  }

  Future<void> _onRazorpaySuccess(PaymentSuccessResponse resp) async {
    _razorpayCallbackHandled = true;
    _activeRazorpayOrderId = null;
    _pendingRazorpaySuccess = resp;
    try {
      final reqs = _activeStoreRequests;
      final firstReq = reqs.isNotEmpty ? reqs.first : null;
      final firstSid = parseSafeInt(firstReq?['storeId']) ??
          (parseSafeInt(widget.store['id']) ?? 0);
      final firstItems = firstReq != null
          ? List<Map<String, dynamic>>.from(firstReq['items'] as List)
          : widget.itemsPayload;
      final res = reqs.length > 1
          ? await PartnerApiService.checkoutMultiStoreOrder(
              stores: reqs,
              dropLat: widget.dropLat,
              dropLng: widget.dropLng,
              dropAddress: widget.dropAddress,
              razorpayOrderId: resp.orderId,
              razorpayPaymentId: resp.paymentId,
              razorpaySignature: resp.signature,
            )
          : await PartnerApiService.checkoutStoreOrder(
              storeId: firstSid,
              items: firstItems,
              dropLat: widget.dropLat,
              dropLng: widget.dropLng,
              dropAddress: widget.dropAddress,
              paymentMethod: 'razorpay',
              razorpayOrderId: resp.orderId,
              razorpayPaymentId: resp.paymentId,
              razorpaySignature: resp.signature,
            );
      await StorageService.clearPendingStoreCheckout();
      if (!mounted) return;
      setState(() {
        _paying = false;
        _pendingRazorpaySuccess = null;
      });
      await _finishSuccessfulStoreCheckout(res);
    } catch (e) {
      if (!mounted) return;
      setState(() => _paying = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(e.toString().replaceFirst('Exception: ', '')),
          backgroundColor: AppColors.danger,
        ),
      );
    }
  }

  Future<void> _payWithWallet() async {
    if (_quote == null || _paying || _isMultiStore) return;
    final reqs = _activeStoreRequests;
    if (reqs.isEmpty) return;
    final firstReq = reqs.first;
    final firstSid = parseSafeInt(firstReq['storeId']) ??
        (parseSafeInt(widget.store['id']) ?? 0);
    final firstItems = List<Map<String, dynamic>>.from(firstReq['items'] as List);
    setState(() => _paying = true);
    try {
      final res = await PartnerApiService.checkoutStoreOrder(
        storeId: firstSid,
        items: firstItems,
        dropLat: widget.dropLat,
        dropLng: widget.dropLng,
        dropAddress: widget.dropAddress,
        paymentMethod: 'wallet',
      );
      if (!mounted) return;
      setState(() => _paying = false);
      await _finishSuccessfulStoreCheckout(res);
    } catch (e) {
      if (!mounted) return;
      setState(() => _paying = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(e.toString().replaceFirst('Exception: ', '')),
          backgroundColor: AppColors.danger,
        ),
      );
    }
  }

  Future<void> _finishSuccessfulStoreCheckout(Map<String, dynamic> res) async {
    unawaited(context.read<TaskProvider>().fetchMyTasks());
    final taskId = parseSafeInt(res['taskId']);
    final amountPaid = double.tryParse(
          (_quote?['totalPaid'] ?? res['escrowHeld'] ?? 0).toString(),
        ) ??
        0;
    if (taskId != null && taskId > 0) {
      await _waitForStoreAcceptanceAndRedirect(taskId, amountPaid);
    } else {
      await PaymentCompletedDialog.show(
        context,
        amount: amountPaid,
        subtitle:
            'Your payment for ${widget.store['store_name'] ?? 'Partner Store'} is complete.',
        primaryLabel: 'Continue to My Tasks',
      );
      if (mounted) context.go('/my-tasks');
    }
  }

  Future<void> _recoverPendingOrderIfPaid() async {
    final orderId = _activeRazorpayOrderId;
    if (orderId == null || _recoveringOrder || _razorpayCallbackHandled) return;
    _recoveringOrder = true;
    try {
      final activeReqs = _activeStoreRequests;
      final recStoreId = activeReqs.isNotEmpty
          ? (parseSafeInt(activeReqs.first['storeId']) ?? 0)
          : (parseSafeInt(widget.store['id']) ?? 0);
      final recItems = activeReqs.isNotEmpty
          ? List<Map<String, dynamic>>.from(activeReqs.first['items'] as List)
          : widget.itemsPayload;
      final res = await PartnerApiService.verifyOrRecoverStoreOrder(
        storeId: recStoreId,
        items: recItems,
        dropLat: widget.dropLat,
        dropLng: widget.dropLng,
        dropAddress: widget.dropAddress,
        razorpayOrderId: orderId,
      );
      if (!mounted) return;
      if (res['success'] == true) {
        _razorpayCallbackHandled = true;
        _activeRazorpayOrderId = null;
        await StorageService.clearPendingStoreCheckout();
        if (!mounted) return;
        setState(() => _paying = false);
        await _finishSuccessfulStoreCheckout(res);
      } else {
        await StorageService.clearPendingStoreCheckout();
        if (!mounted) return;
        setState(() => _paying = false);
      }
    } catch (_) {
      if (mounted) setState(() => _paying = false);
    } finally {
      _recoveringOrder = false;
    }
  }

  void _onExternalWallet(ExternalWalletResponse resp) {
    unawaited(_recoverPendingOrderIfPaid());
  }

  void _onRazorpayError(PaymentFailureResponse resp) {
    _razorpayCallbackHandled = true;
    _activeRazorpayOrderId = null;
    unawaited(StorageService.clearPendingStoreCheckout());
    if (!mounted) return;
    setState(() => _paying = false);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(resp.message ?? 'Payment cancelled'),
        backgroundColor: AppColors.danger,
      ),
    );
  }

  Future<void> _waitForStoreAcceptanceAndRedirect(
    int taskId,
    double amountPaid,
  ) async {
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _StoreAcceptanceWaitingDialog(
        taskId: taskId,
        storeName: widget.store['store_name']?.toString() ?? 'Partner Store',
        amountPaid: amountPaid,
      ),
    );
    if (!mounted) return;
    context.go('/poster-task-in-progress/$taskId');
  }

  static String _fmtMoney(dynamic v) {
    final d = double.tryParse(v?.toString() ?? '0') ?? 0.0;
    return '₹${d.toStringAsFixed(d % 1 == 0 ? 0 : 2)}';
  }

  static double? _parseNum(dynamic v) =>
      v == null ? null : double.tryParse(v.toString());

  List<String> _resolveOrderedStoreNames() {
    final names = <String>[];
    void addName(dynamic raw) {
      final s = raw?.toString().trim() ?? '';
      if (s.isNotEmpty && !names.contains(s)) names.add(s);
    }

    final stops = _quote?['stops'];
    if (stops is List) {
      for (final st in stops) {
        if (st is Map) addName(st['storeName'] ?? st['store_name'] ?? st['name']);
      }
    }
    if (names.isEmpty) {
      for (final b in _editableBundles) {
        final qtyMap = b['cartQty'] as Map<int, int>;
        if (!qtyMap.values.any((q) => q > 0)) continue;
        final st = b['store'];
        if (st is Map) addName(st['store_name'] ?? st['storeName'] ?? st['name']);
      }
    }
    if (names.isEmpty) {
      addName(widget.store['store_name'] ?? widget.store['name']);
    }
    return names.isEmpty ? const ['Partner Store'] : names;
  }

  String _resolveDistanceLabel() {
    if (_roadDistanceKm != null && _roadDistanceKm! > 0) {
      return '${_roadDistanceKm!.toStringAsFixed(1)} km';
    }
    final q = _quote;
    double? km = _parseNum(q?['distanceKm']) ??
        _parseNum(q?['totalDistanceKm']) ??
        _parseNum(q?['routeDistanceKm']) ??
        _parseNum(q?['distance_km']);
    if (km == null && q?['stops'] is List) {
      double sum = 0;
      var any = false;
      for (final st in (q!['stops'] as List)) {
        if (st is Map) {
          final d = _parseNum(st['distanceKm'] ?? st['legDistanceKm']);
          if (d != null) {
            sum += d;
            any = true;
          }
        }
      }
      if (any) km = sum;
    }
    if (km == null) {
      final lat = _parseNum(widget.store['lat']);
      final lng = _parseNum(widget.store['lng']);
      if (lat != null && lng != null) {
        km = (Geolocator.distanceBetween(lat, lng, widget.dropLat, widget.dropLng) / 1000.0) * 1.26;
      }
    }
    if (km == null) return '-- km';
    return '${km.toStringAsFixed(1)} km';
  }

  List<Map<String, dynamic>> _buildSelectedItemsList() {
    final result = <Map<String, dynamic>>[];
    for (final b in _editableBundles) {
      final st = b['store'] as Map<String, dynamic>;
      final sid = parseSafeInt(st['id']) ?? 0;
      final sName = (st['store_name'] ?? st['storeName'] ?? st['name'] ?? 'Store').toString();
      final cat = (b['catalog'] as List).whereType<Map<String, dynamic>>().toList();
      final qtyMap = b['cartQty'] as Map<int, int>;
      final byId = <int, Map<String, dynamic>>{};
      for (final p in cat) {
        final pid = parseSafeInt(p['id']);
        if (pid != null) byId[pid] = p;
      }
      for (final e in qtyMap.entries) {
        if (e.value <= 0) continue;
        final prod = byId[e.key];
        final unitPrice = double.tryParse('${prod?['price'] ?? 0}') ?? 0.0;
        result.add({
          'storeId': sid,
          'storeName': sName,
          'productId': e.key,
          'name': prod?['name']?.toString() ?? 'Item #${e.key}',
          'unit': prod?['unit']?.toString() ?? '',
          'quantity': e.value,
          'lineTotal': unitPrice * e.value,
          'editable': true,
        });
      }
    }
    // Enrich names/totals from quote['items'] when catalog was empty
    final qItems = (_quote?['items'] is List)
        ? (_quote!['items'] as List).whereType<Map>().toList()
        : const <Map>[];
    if (qItems.isNotEmpty) {
      if (result.isEmpty) {
        return qItems
            .map((m) => {
                  'storeId': parseSafeInt(m['storeId'] ?? m['store_id']) ?? 0,
                  'storeName': (m['storeName'] ?? '').toString(),
                  'productId': parseSafeInt(m['productId'] ?? m['product_id']) ?? 0,
                  'name': (m['name'] ?? 'Item').toString(),
                  'unit': (m['unit'] ?? '').toString(),
                  'quantity': parseSafeInt(m['quantity']) ?? 1,
                  'lineTotal': _parseNum(m['lineTotal']) ?? 0.0,
                  'editable': parseSafeInt(m['productId'] ?? m['product_id']) != null,
                })
            .toList();
      }
      for (final r in result) {
        final pid = r['productId'];
        final match = qItems.cast<Map?>().firstWhere(
              (m) => parseSafeInt(m?['productId'] ?? m?['product_id']) == pid,
              orElse: () => null,
            );
        if (match != null) {
          if ((r['name'] as String).startsWith('Item #') && match['name'] != null) {
            r['name'] = match['name'].toString();
          }
          if ((r['unit'] as String).isEmpty && match['unit'] != null) {
            r['unit'] = match['unit'].toString();
          }
          if ((r['lineTotal'] as double) == 0.0 && match['lineTotal'] != null) {
            r['lineTotal'] = _parseNum(match['lineTotal']) ?? 0.0;
          }
        }
      }
    }
    return result;
  }

  @override
  Widget build(BuildContext context) {
    final storeNames = _resolveOrderedStoreNames();
    final distanceLabel = _resolveDistanceLabel();

    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      appBar: AppBar(
        title: const Text(
          'Price Breakdown',
          style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
        ),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null || _quote == null
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.error_outline,
                            size: 46, color: AppColors.danger),
                        const SizedBox(height: 10),
                        Text(
                          _error ?? 'Could not calculate price breakdown.',
                          textAlign: TextAlign.center,
                        ),
                        const SizedBox(height: 14),
                        ElevatedButton(
                          onPressed: _loadQuote,
                          child: const Text('Retry'),
                        ),
                      ],
                    ),
                  ),
                )
              : ListView(
                  padding: const EdgeInsets.fromLTRB(16, 14, 16, 24),
                  children: [
                    // Store + Delivery summary card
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
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Padding(
                                padding: EdgeInsets.only(top: 2),
                                child: Icon(Icons.storefront_rounded,
                                    color: AppColors.primary, size: 20),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: storeNames.length <= 1
                                    ? Text(
                                        storeNames.first,
                                        style: const TextStyle(
                                          fontSize: 15.5,
                                          fontWeight: FontWeight.w800,
                                          color: Color(0xFF0F172A),
                                        ),
                                      )
                                    : Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            'Ordering from ${storeNames.length} Stores',
                                            style: const TextStyle(
                                              fontSize: 12.5,
                                              fontWeight: FontWeight.w700,
                                              color: Color(0xFF64748B),
                                            ),
                                          ),
                                          const SizedBox(height: 4),
                                          for (int i = 0; i < storeNames.length; i++)
                                            Padding(
                                              padding: const EdgeInsets.only(bottom: 3),
                                              child: Text(
                                                '${i + 1}. ${storeNames[i]}',
                                                style: const TextStyle(
                                                  fontSize: 14.5,
                                                  fontWeight: FontWeight.w800,
                                                  color: Color(0xFF0F172A),
                                                ),
                                              ),
                                            ),
                                        ],
                                      ),
                              ),
                              const SizedBox(width: 8),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 8, vertical: 4),
                                decoration: BoxDecoration(
                                  color: const Color(0xFFECFDF5),
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: Text(
                                  distanceLabel,
                                  style: const TextStyle(
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w800,
                                    color: Color(0xFF047857),
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const Divider(height: 18),
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Icon(Icons.location_on_outlined,
                                  size: 17, color: Color(0xFF64748B)),
                              const SizedBox(width: 6),
                              Expanded(
                                child: Text(
                                  widget.dropAddress,
                                  style: const TextStyle(
                                    fontSize: 13,
                                    color: Color(0xFF334155),
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 14),

                    // Selected Items Card (editable)
                    Builder(builder: (_) {
                      final quoteItems = _buildSelectedItemsList();
                      final totalUnits = quoteItems.fold<int>(
                        0,
                        (sum, it) => sum + ((it['quantity'] as int?) ?? 1),
                      );
                      return Container(
                        padding: const EdgeInsets.all(14),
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
                              children: [
                                Text(
                                  'Selected Items ($totalUnits)',
                                  style: const TextStyle(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w800,
                                    color: Color(0xFF0F172A),
                                  ),
                                ),
                                TextButton.icon(
                                  onPressed: () => Navigator.of(context).pop(),
                                  icon: const Icon(Icons.add_rounded, size: 17),
                                  label: const Text('Add More'),
                                  style: TextButton.styleFrom(
                                    visualDensity: VisualDensity.compact,
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 8),
                            ...quoteItems.map((item) {
                              final sid = (item['storeId'] as int?) ?? 0;
                              final pid = (item['productId'] as int?) ?? 0;
                              final qty = (item['quantity'] as int?) ?? 1;
                              final unitStr = (item['unit'] as String?) ?? '';
                              final sName = (item['storeName'] as String?) ?? '';
                              final canEdit = (item['editable'] == true) && pid > 0;
                              return Padding(
                                padding: const EdgeInsets.only(bottom: 10),
                                child: Row(
                                  children: [
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            unitStr.isNotEmpty
                                                ? '${item['name']} ($unitStr)'
                                                : '${item['name']}',
                                            style: const TextStyle(
                                              fontSize: 13.5,
                                              fontWeight: FontWeight.w700,
                                              color: Color(0xFF1E293B),
                                            ),
                                          ),
                                          if (storeNames.length > 1 && sName.isNotEmpty)
                                            Text(
                                              sName,
                                              style: const TextStyle(
                                                fontSize: 11.5,
                                                color: Color(0xFF64748B),
                                              ),
                                            ),
                                        ],
                                      ),
                                    ),
                                    if (canEdit &&
                                        _pendingRazorpaySuccess == null &&
                                        !_paying) ...[
                                      IconButton(
                                        icon: Icon(
                                          qty <= 1
                                              ? Icons.delete_outline_rounded
                                              : Icons.remove_circle_outline_rounded,
                                          size: 20,
                                          color: qty <= 1
                                              ? AppColors.danger
                                              : AppColors.primary,
                                        ),
                                        visualDensity: VisualDensity.compact,
                                        onPressed: () => _updateItemQty(sid, pid, qty - 1),
                                      ),
                                      Text(
                                        '$qty',
                                        style: const TextStyle(
                                          fontSize: 13.5,
                                          fontWeight: FontWeight.w800,
                                        ),
                                      ),
                                      IconButton(
                                        icon: const Icon(
                                          Icons.add_circle_outline_rounded,
                                          size: 20,
                                          color: AppColors.primary,
                                        ),
                                        visualDensity: VisualDensity.compact,
                                        onPressed: () => _updateItemQty(sid, pid, qty + 1),
                                      ),
                                    ],
                                    const SizedBox(width: 4),
                                    Text(
                                      _fmtMoney(item['lineTotal']),
                                      style: const TextStyle(
                                        fontSize: 13.5,
                                        fontWeight: FontWeight.w800,
                                        color: Color(0xFF0F172A),
                                      ),
                                    ),
                                  ],
                                ),
                              );
                            }),
                          ],
                        ),
                      );
                    }),
                    const SizedBox(height: 14),

                    if (_isMultiStore &&
                        _quote!['stops'] is List &&
                        (_quote!['stops'] as List).isNotEmpty) ...[
                      Container(
                        padding: const EdgeInsets.all(14),
                        margin: const EdgeInsets.only(bottom: 14),
                        decoration: BoxDecoration(
                          color: const Color(0xFFEFF6FF),
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(color: const Color(0xFFBFDBFE)),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                const Icon(Icons.route_rounded,
                                    size: 17, color: Color(0xFF1D4ED8)),
                                const SizedBox(width: 6),
                                Text(
                                  'Auto-Planned Pickup Route (${(_quote!['stops'] as List).length} Stores)',
                                  style: const TextStyle(
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.w800,
                                    color: Color(0xFF1E3A8A),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 8),
                            ...(_quote!['stops'] as List).map((st) {
                              final m = st as Map;
                              final seq = m['stopSequence'] ?? 1;
                              final name =
                                  (m['storeName'] ?? 'Store #$seq').toString();
                              return Padding(
                                padding: const EdgeInsets.only(bottom: 4),
                                child: Row(
                                  children: [
                                    Container(
                                      width: 20,
                                      height: 20,
                                      alignment: Alignment.center,
                                      decoration: BoxDecoration(
                                        color: const Color(0xFF2563EB),
                                        borderRadius: BorderRadius.circular(6),
                                      ),
                                      child: Text(
                                        '$seq',
                                        style: const TextStyle(
                                          fontSize: 11,
                                          fontWeight: FontWeight.w800,
                                          color: Colors.white,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: Text(
                                        name,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          fontSize: 12.5,
                                          fontWeight: FontWeight.w700,
                                          color: Color(0xFF0F172A),
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              );
                            }),
                          ],
                        ),
                      ),
                    ],

                    // Price Breakdown Card
                    Container(
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(color: const Color(0xFFE2E8F0)),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'Bill & Charges Breakdown',
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w800,
                              color: Color(0xFF0F172A),
                            ),
                          ),
                          const SizedBox(height: 12),
                          _BreakdownRow(
                            label: 'Items Subtotal',
                            value: _fmtMoney(
                              _quote!['itemsSubtotal'] ??
                                  _quote!['itemsAmount'],
                            ),
                          ),
                          if (_quote!['gstEnabled'] == true &&
                              ((double.tryParse(
                                          '${_quote!['gstAmount'] ?? 0}') ??
                                      0) >
                                  0))
                            _BreakdownRow(
                              label:
                                  'Store GST (${_quote!['gstRate'] ?? 5}%)',
                              value: _fmtMoney(_quote!['gstAmount']),
                            ),
                          _BreakdownRow(
                            label: _isMultiStore
                                ? 'Route Delivery (${_quote!['totalRouteKm'] ?? _quote!['distanceKm'] ?? 0} km)'
                                : 'Delivery Charge (${_quote!['distanceKm']} km)',
                            value: _fmtMoney(
                              _isMultiStore
                                  ? (_quote!['routeFee'] ?? _quote!['deliveryFee'])
                                  : _quote!['deliveryFee'],
                            ),
                          ),
                          if (_isMultiStore &&
                              ((double.tryParse('${_quote!['extraStopFee'] ?? 0}') ?? 0) > 0))
                            _BreakdownRow(
                              label:
                                  'Extra Pickup Stops (${((_quote!['storeCount'] ?? 2) as num).toInt() - 1} × ₹9)',
                              value: _fmtMoney(_quote!['extraStopFee']),
                            ),
                          _BreakdownRow(
                            label: 'Platform Fee (incl. GST)',
                            value: _fmtMoney(_quote!['posterPlatformFee']),
                          ),
                          const Divider(height: 20),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              const Expanded(
                                child: Text(
                                  'Total Payable',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 16,
                                    fontWeight: FontWeight.w900,
                                    color: Color(0xFF0F172A),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Text(
                                _fmtMoney(_quote!['totalPaid']),
                                style: const TextStyle(
                                  fontSize: 18,
                                  fontWeight: FontWeight.w900,
                                  color: AppColors.primary,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 12),
                          Container(
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                              color: const Color(0xFFF0FDF4),
                              borderRadius: BorderRadius.circular(10),
                              border:
                                  Border.all(color: const Color(0xFFBBF7D0)),
                            ),
                            child: const Row(
                              children: [
                                Icon(Icons.verified_user_rounded,
                                    size: 18, color: Color(0xFF15803D)),
                                SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    'Held safely in Workmate4u Escrow. Store is paid on handover & Delivery Partner after your delivery confirmation.',
                                    style: TextStyle(
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w600,
                                      color: Color(0xFF166534),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
      bottomNavigationBar: _loading || _quote == null
          ? null
          : SafeArea(
              child: Container(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
                decoration: const BoxDecoration(
                  color: Colors.white,
                  boxShadow: [BoxShadow(color: Colors.black12, blurRadius: 10)],
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    SizedBox(
                      width: double.infinity,
                      height: 50,
                      child: ElevatedButton.icon(
                        onPressed: _paying ? null : _startRazorpayPayment,
                        icon: _paying
                            ? const SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: Colors.white,
                                ),
                              )
                            : const Icon(Icons.lock_rounded, size: 19),
                        label: Text(
                          _paying
                              ? 'Processing Payment...'
                              : _pendingRazorpaySuccess != null
                                  ? 'Confirm Paid Order'
                                  : 'Pay ${_fmtMoney(_quote!['totalPaid'])} with Razorpay',
                          style: const TextStyle(
                            fontSize: 15.5,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                    ),
                    if (!_isMultiStore && _pendingRazorpaySuccess == null) ...[
                      const SizedBox(height: 8),
                      SizedBox(
                        width: double.infinity,
                        height: 44,
                        child: OutlinedButton.icon(
                          onPressed: _paying ? null : _payWithWallet,
                          icon: const Icon(Icons.account_balance_wallet_rounded, size: 18),
                          label: Text(
                            'Pay ${_fmtMoney(_quote!['totalPaid'])} with Poster Wallet',
                            style: const TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
    );
  }
}

class _BreakdownRow extends StatelessWidget {
  final String label;
  final String value;
  const _BreakdownRow({required this.label, required this.value});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Expanded(
            child: Text(
              label,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 13.5,
                color: Color(0xFF475569),
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          const SizedBox(width: 8),
          Text(
            value,
            style: const TextStyle(
              fontSize: 13.5,
              color: Color(0xFF0F172A),
              fontWeight: FontWeight.w800,
            ),
          ),
        ],
      ),
    );
  }
}

class _StoreAcceptanceWaitingDialog extends StatefulWidget {
  final int taskId;
  final String storeName;
  final double amountPaid;

  const _StoreAcceptanceWaitingDialog({
    required this.taskId,
    required this.storeName,
    this.amountPaid = 0,
  });

  @override
  State<_StoreAcceptanceWaitingDialog> createState() =>
      _StoreAcceptanceWaitingDialogState();
}

class _StoreAcceptanceWaitingDialogState
    extends State<_StoreAcceptanceWaitingDialog> {
  io.Socket? _socket;
  Timer? _pollTimer;
  int _secondsLeft = 120;
  Timer? _countdownTimer;
  bool _navigated = false;

  @override
  void initState() {
    super.initState();
    _connectSocket();
    _pollTimer = Timer.periodic(
      const Duration(seconds: 2),
      (_) => _checkAccepted(),
    );
    _countdownTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      if (_secondsLeft > 0) {
        setState(() => _secondsLeft -= 1);
      }
    });
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    _countdownTimer?.cancel();
    _socket?.dispose();
    super.dispose();
  }

  void _completeAndClose() {
    if (_navigated || !mounted) return;
    _navigated = true;
    Navigator.of(context).pop();
  }

  void _connectSocket() {
    try {
      final socket = createAuthenticatedSocket();
      socket.onConnect((_) {
        socket.emit('join_task', socketJoinPayload({'taskId': widget.taskId}));
      });
      socket.on('store_order_updated', (data) {
        if (!mounted || data is! Map) return;
        final st = (data['status'] ?? '').toString();
        if (st == 'accepted_packing' ||
            st == 'packed' ||
            st == 'delivery_partner_assigned' ||
            st == 'picked_up') {
          _completeAndClose();
        }
      });
      socket.connect();
      _socket = socket;
    } catch (_) {}
  }

  Future<void> _checkAccepted() async {
    try {
      final res = await ApiService.get('/tasks/${widget.taskId}');
      if (!mounted) return;
      final t = res['task'] as Map?;
      final status = (t?['status'] ?? '').toString();
      final soStatus = (t?['store_order'] is Map
              ? t!['store_order']['status']
              : '')
          .toString();
      if (status == 'active' ||
          status == 'accepted' ||
          soStatus == 'accepted_packing' ||
          soStatus == 'packed') {
        _completeAndClose();
      } else if (status == 'cancelled' ||
          soStatus == 'cancelled' ||
          soStatus == 'rejected') {
        if (!_navigated && mounted) {
          _navigated = true;
          Navigator.of(context).pop();
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Store could not accept the order. Amount refunded to your Poster Wallet.'),
              backgroundColor: AppColors.danger,
            ),
          );
        }
      }
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final amt = widget.amountPaid;
    final amtStr =
        amt > 0 ? '₹${amt.toStringAsFixed(amt % 1 == 0 ? 0 : 2)} ' : '';
    return Dialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      backgroundColor: Colors.white,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(22, 24, 22, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 64,
              height: 64,
              decoration: BoxDecoration(
                color: const Color(0xFFDCFCE7),
                shape: BoxShape.circle,
                border: Border.all(color: const Color(0xFF86EFAC), width: 2),
              ),
              child: const Icon(
                Icons.check_rounded,
                color: Color(0xFF15803D),
                size: 36,
              ),
            ),
            const SizedBox(height: 14),
            const Text(
              'Payment Completed!',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 20,
                fontWeight: FontWeight.w900,
                color: Color(0xFF0F172A),
              ),
            ),
            const SizedBox(height: 6),
            Text(
              '${amtStr}paid securely. Order sent to ${widget.storeName}.',
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 13.5,
                color: Color(0xFF475569),
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 14),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: const Color(0xFFF8FAFC),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: const Color(0xFFE2E8F0)),
              ),
              child: Row(
                children: [
                  const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2.2),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'Waiting for store confirmation (${_secondsLeft}s)...',
                      style: const TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                        color: Color(0xFF334155),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 18),
            SizedBox(
              width: double.infinity,
              height: 46,
              child: ElevatedButton.icon(
                onPressed: _completeAndClose,
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.primary,
                  foregroundColor: Colors.white,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
                icon: const Icon(Icons.arrow_forward_rounded, size: 18),
                label: const Text(
                  'Continue to Task Progress',
                  style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w800),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
