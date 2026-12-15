import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:go_router/go_router.dart';
import 'package:latlong2/latlong.dart';
import 'package:provider/provider.dart';
import 'package:razorpay_flutter/razorpay_flutter.dart';
import 'package:socket_io_client/socket_io_client.dart' as io;
import 'package:url_launcher/url_launcher.dart';
import '../../core/services/app_socket_helper.dart';
import '../../core/services/partner_api_service.dart';
import '../../models/grocery_item.dart';
import '../../models/task.dart';
import '../../providers/auth_provider.dart';
import '../../providers/task_provider.dart';
import '../../providers/wallet_provider.dart';
import '../../services/api_service.dart';
import '../../theme/app_theme.dart';
import '../../widgets/payment_completed_dialog.dart';

/// Task Poster's Live Tracking / Task In Progress screen (Design 4).
/// Displays live emerald status hero with ETA, docked interactive mini-map
/// polling helper GPS, helper contact card (Call & Message), segmented tabs
/// ("Items & Route" | "Proof & Pay" with 4:3 proof verification), and cancel.
class PosterTaskInProgressScreen extends StatefulWidget {
  final String taskId;
  const PosterTaskInProgressScreen({super.key, required this.taskId});

  @override
  State<PosterTaskInProgressScreen> createState() =>
      _PosterTaskInProgressScreenState();
}

class _PosterTaskInProgressScreenState
    extends State<PosterTaskInProgressScreen>
    with SingleTickerProviderStateMixin {
  Task? _task;
  bool _loading = true;
  bool _initialLoad = true;
  int _selectedTab = 0; // 0 = Items & Route, 1 = Proof & Pay

  // Live helper tracking & authoritative helper profile state
  LatLng? _helperLatLng;
  String? _helperName;
  String? _helperPhone;
  double? _helperRating;
  String? _etaText;
  String? _distanceText;
  String? _proofUrl;
  Uint8List? _cachedProofBytes;
  String? _cachedProofSource;
  bool _cancelling = false;
  bool _paying = false;
  bool _mapReady = false;
  bool _hasCenteredOnHelper = false;
  late final Razorpay _razorpay;
  final TextEditingController _jobOtpCtrl = TextEditingController();
  bool _verifyingJobOtp = false;
  String? _jobOtpError;

  // Zomato/Blinkit-style smooth marker glide (updates ONLY map + ETA, never whole screen)
  late final AnimationController _markerAnimCtrl;
  LatLng? _animFromLatLng;
  LatLng? _animToLatLng;
  final ValueNotifier<LatLng?> _animatedHelperNotifier =
      ValueNotifier<LatLng?>(null);
  final ValueNotifier<({String? eta, String? distance})> _liveMetaNotifier =
      ValueNotifier((eta: null, distance: null));

  Timer? _gpsPollTimer;
  Timer? _statusPollTimer;
  io.Socket? _orderSocket;
  final MapController _mapController = MapController();

  static bool _isPlaceholderName(String? name) {
    final s = (name ?? '').trim().toLowerCase();
    return s.isEmpty ||
        s == 'helper' ||
        s == 'assigned helper' ||
        s == 'waiting for helper' ||
        s == 'anonymous' ||
        s == 'user';
  }

  String get _resolvedHelperName {
    if (!_isPlaceholderName(_helperName)) return _helperName!.trim();
    if (!_isPlaceholderName(_task?.helperName)) return _task!.helperName!.trim();
    return 'Assigned Partner';
  }

  String? get _resolvedHelperPhone {
    final p1 = _helperPhone?.trim();
    if (p1 != null && p1.isNotEmpty) return p1;
    final p2 = _task?.helperPhone?.trim();
    if (p2 != null && p2.isNotEmpty) return p2;
    return null;
  }

  double? get _resolvedHelperRating {
    if (_helperRating != null && _helperRating! > 0) return _helperRating;
    if (_task?.helperRating != null && _task!.helperRating! > 0) {
      return _task!.helperRating;
    }
    return null;
  }

  static const _verifyPendingStatuses = {'completed', 'verify_pending'};
  static const _paidStatuses = {
    'payment_released',
    'paid',
    'verified',
    'done',
    'finished',
  };
  static const _cancelledStatuses = {
    'cancelled',
    'poster_cancelled',
    'rejected',
    'expired',
  };

  bool get _needsVerify =>
      _task != null && _verifyPendingStatuses.contains(_task!.status);
  bool get _isPaidOrDone =>
      _task != null && _paidStatuses.contains(_task!.status);
  bool get _isCancelled =>
      _task != null && _cancelledStatuses.contains(_task!.status);
  bool get _canCancel =>
      _task != null &&
      !_needsVerify &&
      !_isPaidOrDone &&
      !_isCancelled;

  @override
  void initState() {
    super.initState();
    _markerAnimCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1600),
    )..addListener(_onMarkerAnimTick);

    _razorpay = Razorpay();
    _razorpay.on(Razorpay.EVENT_PAYMENT_SUCCESS, _onRazorpaySuccess);
    _razorpay.on(Razorpay.EVENT_PAYMENT_ERROR, _onRazorpayError);
    _razorpay.on(Razorpay.EVENT_EXTERNAL_WALLET, _onExternalWallet);

    _loadAll();
    _connectOrderSocket();

    // Poll ONLY helper live GPS every 10 seconds — updates mini-map & ETA smoothly
    // with ZERO full-screen setState / refresh.
    _gpsPollTimer = Timer.periodic(
      const Duration(seconds: 10),
      (_) {
        if (mounted) _fetchLiveLocation();
      },
    );

    // Lightweight background status poll every 5 seconds (rebuilds only on status/milestone changes).
    _statusPollTimer = Timer.periodic(
      const Duration(seconds: 5),
      (_) {
        if (mounted) _pollTaskStatusOnly();
      },
    );
  }

  @override
  void dispose() {
    _gpsPollTimer?.cancel();
    _statusPollTimer?.cancel();
    _orderSocket?.dispose();
    _razorpay.clear();
    _jobOtpCtrl.dispose();
    _markerAnimCtrl.dispose();
    _animatedHelperNotifier.dispose();
    _liveMetaNotifier.dispose();
    super.dispose();
  }

  void _connectOrderSocket() {
    try {
      final tid = int.tryParse(widget.taskId);
      if (tid == null) return;
      final socket = createAuthenticatedSocket();
      socket.onConnect((_) {
        socket.emit('join_task', socketJoinPayload({'taskId': tid}));
      });
      socket.on('store_order_updated', (_) {
        if (mounted) _pollTaskStatusOnly();
      });
      socket.on('task_updated', (_) {
        if (mounted) _pollTaskStatusOnly();
      });
      socket.on('task_accepted', (_) {
        if (mounted) _pollTaskStatusOnly();
      });
      socket.on('task_completed', (_) {
        if (mounted) _pollTaskStatusOnly();
      });
      socket.on('payment_released', (_) {
        if (mounted) _pollTaskStatusOnly();
      });
      socket.connect();
      _orderSocket = socket;
    } catch (_) {}
  }

  void _onMarkerAnimTick() {
    final from = _animFromLatLng;
    final to = _animToLatLng;
    if (from == null || to == null) return;
    final t = Curves.easeInOutCubic.transform(_markerAnimCtrl.value);
    final lat = from.latitude + (to.latitude - from.latitude) * t;
    final lng = from.longitude + (to.longitude - from.longitude) * t;
    _animatedHelperNotifier.value = LatLng(lat, lng);
  }

  void _animateHelperTo(LatLng target) {
    final current = _animatedHelperNotifier.value ?? _helperLatLng;
    _helperLatLng = target;
    if (current == null ||
        (_haversineKm(current, target) < 0.0005)) {
      _animFromLatLng = target;
      _animToLatLng = target;
      _animatedHelperNotifier.value = target;
      return;
    }
    _animFromLatLng = current;
    _animToLatLng = target;
    _markerAnimCtrl
      ..reset()
      ..forward();
  }

  Future<void> _loadAll() async {
    if (!mounted) return;
    if (_initialLoad) setState(() => _loading = true);

    final provider = context.read<TaskProvider>();
    final task = await provider.getTaskDetail(widget.taskId, forceRefresh: true);
    if (!mounted) return;

    if (task != null) {
      // Seed helper name/phone from task or myPostedTasks cache immediately
      String? seedName = task.helperName;
      String? seedPhone = task.helperPhone;
      double? seedRating = task.helperRating;
      for (final posted in provider.myPostedTasks) {
        if (posted.id == task.id) {
          if (_isPlaceholderName(seedName) &&
              !_isPlaceholderName(posted.helperName)) {
            seedName = posted.helperName;
          }
          if ((seedPhone == null || seedPhone.trim().isEmpty) &&
              posted.helperPhone != null &&
              posted.helperPhone!.trim().isNotEmpty) {
            seedPhone = posted.helperPhone;
          }
          if ((seedRating == null || seedRating <= 0) &&
              posted.helperRating != null &&
              posted.helperRating! > 0) {
            seedRating = posted.helperRating;
          }
          break;
        }
      }

      final wasNeedsVerify = _needsVerify;
      setState(() {
        _task = task;
        if (!_isPlaceholderName(seedName)) _helperName = seedName;
        if (seedPhone != null && seedPhone.trim().isNotEmpty) {
          _helperPhone = seedPhone.trim();
        }
        if (seedRating != null && seedRating > 0) _helperRating = seedRating;
        _loading = false;
        _initialLoad = false;
        if (!wasNeedsVerify && _verifyPendingStatuses.contains(task.status)) {
          _selectedTab = 1; // Auto-switch to Proof & Pay when proof arrives
        }
      });
      _syncProof(task);
      await _fetchTrackingInfo();
      await _fetchLiveLocation();
    } else {
      setState(() {
        _loading = false;
        _initialLoad = false;
      });
    }
  }

  /// Lightweight task-status poll (only calls setState if status or helper details changed).
  Future<void> _pollTaskStatusOnly() async {
    if (!mounted) return;
    if (_isPlaceholderName(_helperName) || _resolvedHelperPhone == null) {
      await _fetchTrackingInfo();
      if (!mounted) return;
    }
    final provider = context.read<TaskProvider>();
    final fresh = await provider.getTaskDetail(widget.taskId, forceRefresh: true);
    if (!mounted || fresh == null) return;

    final statusChanged = _task?.status != fresh.status;
    final proofChanged = _task?.completionProof != fresh.completionProof;
    final storeOrderChanged =
        _task?.storeOrderStatus != fresh.storeOrderStatus ||
        _task?.isStoreOrderPacked != fresh.isStoreOrderPacked ||
        _task?.isDeliveryReachedStore != fresh.isDeliveryReachedStore ||
        _task?.isStoreOtpVerified != fresh.isStoreOtpVerified ||
        _task?.isStoreOrderPickedUp != fresh.isStoreOrderPickedUp ||
        _task?.storePickupOtp != fresh.storePickupOtp ||
        _task?.reachedDeliveryAt != fresh.reachedDeliveryAt ||
        _task?.deliveryOtp != fresh.deliveryOtp ||
        _task?.deliveryOtpVerifiedAt != fresh.deliveryOtpVerifiedAt ||
        _task?.helperId != fresh.helperId;
    final jobOtpChanged =
        _task?.hasJobDoneOtp != fresh.hasJobDoneOtp ||
        _task?.jobOtpVerifiedAt != fresh.jobOtpVerifiedAt;
    final nameChanged = _isPlaceholderName(_helperName) &&
        !_isPlaceholderName(fresh.helperName);
    final phoneChanged = (_helperPhone == null || _helperPhone!.isEmpty) &&
        fresh.helperPhone != null &&
        fresh.helperPhone!.trim().isNotEmpty;

    if (statusChanged || proofChanged || storeOrderChanged || jobOtpChanged || nameChanged || phoneChanged) {
      final wasNeedsVerify = _needsVerify;
      final wasPaidOrDone = _isPaidOrDone;
      final prevStatus = _task?.status;
      setState(() {
        _task = fresh;
        if (nameChanged) _helperName = fresh.helperName;
        if (phoneChanged) _helperPhone = fresh.helperPhone!.trim();
        if (!wasNeedsVerify && _verifyPendingStatuses.contains(fresh.status)) {
          _selectedTab = 1;
        }
      });
      _syncProof(fresh);
      const completedRedirectStatuses = {'done', 'finished', 'verified'};
      final becameCompleted =
          !completedRedirectStatuses.contains(prevStatus) &&
          completedRedirectStatuses.contains(fresh.status);
      final nonHomeBecamePaid =
          !fresh.isHomeOrRepair && !wasPaidOrDone && _paidStatuses.contains(fresh.status);
      if (becameCompleted || nonHomeBecamePaid) {
        context.read<TaskProvider>().fetchMyTasks();
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Task completed!'),
              backgroundColor: Color(0xFF059669),
            ),
          );
          context.go('/home');
        }
      }
    }
  }

  /// Fetches authoritative helper name, phone, rating, and latest GPS from
  /// GET /api/tracking/<task_id> (joined directly with users table).
  Future<void> _fetchTrackingInfo() async {
    try {
      final res = await ApiService.get('/tracking/${widget.taskId}');
      if (!mounted) return;
      final tracking =
          res['tracking'] is Map ? res['tracking'] as Map : (res is Map ? res : null);
      if (tracking == null) return;

      final helper = tracking['helper'] is Map ? tracking['helper'] as Map : null;
      final hLoc = tracking['helperLocation'] is Map
          ? tracking['helperLocation'] as Map
          : null;

      LatLng? parsedLoc;
      if (hLoc != null) {
        final lat = (hLoc['lat'] as num?)?.toDouble();
        final lng = (hLoc['lng'] as num?)?.toDouble();
        if (lat != null && lng != null && (lat != 0 || lng != 0)) {
          parsedLoc = LatLng(lat, lng);
        }
      }

      String? newName;
      String? newPhone;
      double? newRating;
      if (helper != null) {
        final name = helper['name']?.toString().trim();
        if (!_isPlaceholderName(name) && name != _helperName) newName = name;
        final phone = helper['phone']?.toString().trim();
        if (phone != null && phone.isNotEmpty && phone != _helperPhone) {
          newPhone = phone;
        }
        final rating = (helper['rating'] as num?)?.toDouble();
        if (rating != null && rating > 0 && rating != _helperRating) {
          newRating = rating;
        }
      }

      if (newName != null || newPhone != null || newRating != null) {
        setState(() {
          if (newName != null) _helperName = newName;
          if (newPhone != null) _helperPhone = newPhone;
          if (newRating != null) _helperRating = newRating;
        });
      }

      final eta = tracking['eta']?.toString();
      final dist = tracking['distance']?.toString();
      if (eta != null && eta.isNotEmpty) _etaText = eta;
      if (dist != null && dist.isNotEmpty) _distanceText = dist;
      _liveMetaNotifier.value = (eta: _etaText, distance: _distanceText);

      if (parsedLoc != null) {
        _animateHelperTo(parsedLoc);
        _centerMapOnHelper(force: !_hasCenteredOnHelper);
      }
    } catch (_) {}
  }

  Future<void> _syncProof(Task task) async {
    String? url = (task.completionProof != null &&
            task.completionProof!.trim().isNotEmpty)
        ? task.completionProof!.trim()
        : null;

    if (url == null &&
        (_verifyPendingStatuses.contains(task.status) ||
            _paidStatuses.contains(task.status))) {
      try {
        final urls =
            await context.read<TaskProvider>().fetchTaskProofs(task.id);
        if (urls.isNotEmpty) url = urls.first;
      } catch (_) {}
    }

    if (!mounted || url == null) return;
    if (_cachedProofSource != url) {
      Uint8List? bytes;
      if (url.startsWith('data:')) {
        final comma = url.indexOf(',');
        if (comma != -1) {
          try {
            bytes = base64Decode(url.substring(comma + 1));
          } catch (_) {}
        }
      }
      setState(() {
        _proofUrl = url;
        _cachedProofSource = url;
        _cachedProofBytes = bytes;
      });
    }
  }

  /// Polls ONLY helper's live GPS coordinates and smoothly animates the rider
  /// marker on the mini-map (ZERO full-screen setState!).
  Future<void> _fetchLiveLocation() async {
    if (_task == null ||
        _isPaidOrDone ||
        _isCancelled ||
        Task.isFreelancerCategory(_task!.category)) {
      return;
    }
    try {
      final res = await ApiService.get('/tracking/${widget.taskId}/location');
      if (!mounted) return;
      final loc = res['location'];
      if (loc is Map) {
        final lat = (loc['lat'] as num?)?.toDouble();
        final lng = (loc['lng'] as num?)?.toDouble();
        if (lat != null && lng != null && (lat != 0 || lng != 0)) {
          final updated = LatLng(lat, lng);
          final prev = _helperLatLng;
          final moved = prev == null || _haversineKm(prev, updated) > 0.005;

          _etaText = res['eta']?.toString() ?? _etaText;
          _distanceText = res['distance']?.toString() ?? _distanceText;
          _liveMetaNotifier.value = (eta: _etaText, distance: _distanceText);

          // Smoothly glide helper marker across the map without rebuilding screen
          _animateHelperTo(updated);

          if (!_hasCenteredOnHelper || moved) {
            _centerMapOnHelper(force: !_hasCenteredOnHelper);
          }
          return;
        }
      }
    } catch (_) {}
  }

  void _centerMapOnHelper({bool force = false}) {
    if (!_mapReady || _helperLatLng == null) return;
    try {
      final pts = <LatLng>[
        _helperLatLng!,
        if (_pickupLatLng != null) _pickupLatLng!,
        if (_dropLatLng != null) _dropLatLng!,
      ];
      // If helper is close enough to route points (< 15 km), fit all pins cleanly;
      // otherwise center directly on the helper's exact live GPS pin.
      if (!force && pts.length >= 2) {
        final maxKm = pts
            .map((p) => _haversineKm(_helperLatLng!, p))
            .reduce(math.max);
        if (maxKm > 0.05 && maxKm < 15.0) {
          _mapController.fitCamera(
            CameraFit.bounds(
              bounds: LatLngBounds.fromPoints(pts),
              padding: const EdgeInsets.all(36),
            ),
          );
          _hasCenteredOnHelper = true;
          return;
        }
      }
      _mapController.move(_helperLatLng!, 15.8);
      _hasCenteredOnHelper = true;
    } catch (_) {}
  }

  LatLng? get _pickupLatLng {
    final t = _task;
    if (t == null || (t.latitude == 0 && t.longitude == 0)) return null;
    return LatLng(t.latitude, t.longitude);
  }

  LatLng? get _dropLatLng {
    final t = _task;
    if (t == null ||
        t.dropLatitude == null ||
        t.dropLongitude == null ||
        (t.dropLatitude == 0 && t.dropLongitude == 0)) {
      return null;
    }
    return LatLng(t.dropLatitude!, t.dropLongitude!);
  }

  bool get _hasPhysicalMap {
    final t = _task;
    if (t == null) return false;
    if (Task.isFreelancerCategory(t.category)) return false;
    return _pickupLatLng != null || _dropLatLng != null || _helperLatLng != null;
  }

  LatLng get _mapCenter {
    if (_helperLatLng != null) return _helperLatLng!;
    if (_pickupLatLng != null && _dropLatLng != null) {
      return LatLng(
        (_pickupLatLng!.latitude + _dropLatLng!.latitude) / 2,
        (_pickupLatLng!.longitude + _dropLatLng!.longitude) / 2,
      );
    }
    return _pickupLatLng ?? _dropLatLng ?? const LatLng(18.5204, 73.8567);
  }

  /// Computes a clean numeric ETA badge ("8" / "mins") or fallback status badge.
  ({String top, String bottom}) get _etaBox {
    if (_isPaidOrDone) return (top: '✓', bottom: 'Done');
    if (_needsVerify) return (top: '✓', bottom: 'Verify');
    if (_isCancelled) return (top: '—', bottom: 'Closed');

    if (_etaText != null && _etaText!.isNotEmpty) {
      final match = RegExp(r'(\d+)').firstMatch(_etaText!);
      if (match != null) {
        return (top: match.group(1)!, bottom: 'mins');
      }
      if (_etaText!.toLowerCase().contains('arriv')) {
        return (top: '1', bottom: 'min');
      }
    }

    // Fallback: estimate from helper → pickup if coords available
    if (_helperLatLng != null && _pickupLatLng != null) {
      final km = _haversineKm(_helperLatLng!, _pickupLatLng!);
      final mins = math.max(1, (km / 20.0 * 60).round());
      return (top: '$mins', bottom: mins == 1 ? 'min' : 'mins');
    }

    return (top: 'LIVE', bottom: 'GPS');
  }

  String get _liveDistanceLabel {
    if (_distanceText != null &&
        _distanceText!.isNotEmpty &&
        !_distanceText!.toLowerCase().contains('calc')) {
      return 'Live GPS • $_distanceText';
    }
    if (_helperLatLng != null && _pickupLatLng != null) {
      final km = _haversineKm(_helperLatLng!, _pickupLatLng!);
      return 'Live GPS • ${km.toStringAsFixed(1)} km';
    }
    return 'Live GPS • Tracking active';
  }

  static double _haversineKm(LatLng a, LatLng b) {
    const r = 6371.0;
    final dLat = (b.latitude - a.latitude) * math.pi / 180;
    final dLng = (b.longitude - a.longitude) * math.pi / 180;
    final h = math.sin(dLat / 2) * math.sin(dLat / 2) +
        math.cos(a.latitude * math.pi / 180) *
            math.cos(b.latitude * math.pi / 180) *
            math.sin(dLng / 2) *
            math.sin(dLng / 2);
    return 2 * r * math.asin(math.sqrt(h.clamp(0.0, 1.0)));
  }

  bool get _isStoreOrder {
    final t = _task;
    return t != null &&
        (t.orderType == 'store_delivery' || t.isPrepaid || t.storeOrder != null);
  }

  bool get _hasAssignedDeliveryPartner {
    final t = _task;
    return t != null && t.helperId != null && t.helperId!.trim().isNotEmpty;
  }

  String get _headerTitle {
    final t = _task;
    if (_isCancelled) return 'Task Cancelled';
    if (_isPaidOrDone) return 'Order Delivered & Completed';
    if (_needsVerify) {
      return _isStoreOrder ? 'Order Delivered!' : 'Proof Submitted!';
    }
    if (t != null && _isStoreOrder) {
      if (t.status == 'pending_store_acceptance' ||
          t.storeOrderStatus == 'pending_store_acceptance') {
        return 'Waiting for Store Confirmation';
      }
      if (t.isStoreOrderPickedUp) {
        return 'Order Picked Up!';
      }
      return t.isStoreOrderPacked ? 'Order is packed' : 'Order is being packed';
    }
    return 'Helper on the way';
  }

  String get _headerSubtitle {
    final t = _task;
    if (t == null) return '';
    if (_isCancelled) return 'This task has been cancelled';
    if (_isPaidOrDone) return 'Payment released — thank you!';
    if (_needsVerify) {
      return _isStoreOrder
          ? 'Confirm delivery received to release payout'
          : 'Review proof photo & release payment';
    }
    if (_isStoreOrder) {
      if (t.status == 'pending_store_acceptance' ||
          t.storeOrderStatus == 'pending_store_acceptance') {
        return 'Waiting for ${t.storeOrderName ?? 'Partner Store'} to accept (120s)';
      }
      if (t.reachedDeliveryAt != null && t.reachedDeliveryAt!.isNotEmpty) {
        return 'Delivery partner has reached your delivery location';
      }
      if (t.isStoreOrderPickedUp) {
        return 'Delivery partner picked your order and will be at delivery location soon';
      }
      if (t.isDeliveryReachedStore) {
        return 'Delivery partner has reached the store • Preparing handover';
      }
      if (_hasAssignedDeliveryPartner) {
        return 'Delivery partner assigned ($_resolvedHelperName) • On the way to store';
      }
      return 'Delivery partner will be assigned shortly';
    }
    final dest = GroceryCatalog.unescapeHtml(
      t.effectivePickupAddress.isNotEmpty
          ? t.effectivePickupAddress
          : (t.address ?? t.title),
    );
    return 'Heading to $dest';
  }

  Future<void> _callHelper() async {
    var phone = _resolvedHelperPhone;
    if (phone == null || phone.isEmpty) {
      await _fetchTrackingInfo();
      phone = _resolvedHelperPhone;
    }
    if (phone == null || phone.isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Helper phone number is not available.'),
          ),
        );
      }
      return;
    }
    final clean = phone.replaceAll(RegExp(r'[^\d+]'), '');
    final uri = Uri.parse('tel:$clean');
    if (await canLaunchUrl(uri)) {
      await launchUrl(uri);
    } else {
      try {
        await launchUrl(uri, mode: LaunchMode.externalApplication);
      } catch (_) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Could not open dialer.')),
          );
        }
      }
    }
  }

  void _openChat() {
    final t = _task;
    if (t == null) return;
    context.push(
      '/chat/${t.id}',
      extra: {
        'taskId': t.id,
        'taskTitle': t.title,
        'otherName': _resolvedHelperName,
        'otherRole': 'Helper',
        'otherPhone': _resolvedHelperPhone,
        'category': t.category,
        'budget': t.budget,
        'status': t.status,
        'isPoster': true,
      },
    );
  }

  void _openFullscreenMap() {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Container(
        height: MediaQuery.of(ctx).size.height * 0.88,
        decoration: const BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
        ),
        clipBehavior: Clip.antiAlias,
        child: Stack(
          children: [
            _buildFlutterMap(interactive: true),
            Positioned(
              top: 14,
              left: 14,
              right: 14,
              child: Row(
                children: [
                  Material(
                    color: Colors.white,
                    shape: const CircleBorder(),
                    elevation: 3,
                    child: IconButton(
                      icon: const Icon(Icons.close_rounded,
                          color: Color(0xFF0F172A)),
                      onPressed: () => Navigator.of(ctx).pop(),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 14, vertical: 8),
                    decoration: BoxDecoration(
                      color: const Color(0xFF0F172A).withValues(alpha: 0.85),
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: ValueListenableBuilder<
                        ({String? eta, String? distance})>(
                      valueListenable: _liveMetaNotifier,
                      builder: (_, __, ___) => Text(
                        _liveDistanceLabel,
                        style: const TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.w700,
                          fontSize: 13,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _confirmCancel() async {
    final t = _task;
    if (t == null || _cancelling) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Cancel Task?'),
        content: const Text(
          'A helper is already assigned to this task. Are you sure you want to cancel it?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Keep Task'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.danger,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Cancel Task'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _cancelling = true);
    final ok = await context.read<TaskProvider>().cancelTask(t.id, hasHelper: true);
    if (!mounted) return;
    setState(() => _cancelling = false);
    if (ok) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Task cancelled.'),
          backgroundColor: AppColors.success,
        ),
      );
      if (GoRouter.of(context).canPop()) {
        context.pop();
      } else {
        context.go('/my-tasks');
      }
    } else {
      final err = context.read<TaskProvider>().error ?? 'Failed to cancel task';
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(err), backgroundColor: AppColors.danger),
      );
    }
  }

  Future<void> _verifyHomeRepairOtp(Task task) async {
    final otp = _jobOtpCtrl.text.trim();
    if (otp.length != 4) {
      setState(() => _jobOtpError = 'Please enter the 4-digit OTP.');
      return;
    }
    setState(() {
      _verifyingJobOtp = true;
      _jobOtpError = null;
    });
    final ok = await context.read<TaskProvider>().verifyJobOtp(task.id, otp);
    if (!mounted) return;
    setState(() => _verifyingJobOtp = false);
    if (ok) {
      _jobOtpCtrl.clear();
      await _pollTaskStatusOnly();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('OTP verified! Please complete payment via Razorpay.'),
          backgroundColor: Color(0xFF059669),
        ),
      );
    } else {
      final err = context.read<TaskProvider>().error ?? 'Invalid OTP. Try again.';
      setState(() => _jobOtpError = err);
    }
  }

  Future<void> _verifyAndPay() async {
    final t = _task;
    if (t == null || _paying) return;

    if (t.isPrepaid ||
        t.orderType == 'store_delivery' ||
        Task.isGroceryOrShoppingCategory(t.category)) {
      return;
    }

    setState(() => _paying = true);
    final total = t.totalPosterCost;
    final taskProvider = context.read<TaskProvider>();
    final orderRes = await taskProvider.createTaskPaymentOrder(t.id, total);
    if (!mounted) return;

    if (orderRes == null) {
      setState(() => _paying = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(taskProvider.error ?? 'Failed to initialize Razorpay.'),
          backgroundColor: AppColors.danger,
        ),
      );
      return;
    }

    final rzpKey = (orderRes['razorpayKeyId'] ??
            orderRes['razorpay_key_id'] ??
            orderRes['key'] ??
            '')
        .toString()
        .trim();
    final rzpOrderId = (orderRes['razorpayOrderId'] ??
            orderRes['razorpay_order_id'] ??
            orderRes['id'] ??
            '')
        .toString()
        .trim();

    if (rzpKey.isEmpty || rzpOrderId.isEmpty) {
      setState(() => _paying = false);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Razorpay gateway unavailable. Please try again.'),
          backgroundColor: AppColors.danger,
        ),
      );
      return;
    }

    final user = context.read<AuthProvider>().user;
    final amountPaise =
        int.tryParse((orderRes['amountPaise'] ?? '').toString()) ??
            (total * 100).round();

    try {
      _razorpay.open({
        'key': rzpKey,
        'amount': amountPaise,
        'order_id': rzpOrderId,
        'currency': 'INR',
        'name': 'WorkMate4U',
        'description': 'Task Payment - ${t.title}',
        'prefill': {
          'email': user?.email ?? '',
          'contact': user?.phone ?? '',
        },
        'theme': {'color': '#059669'},
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _paying = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Could not open Razorpay: $e'),
          backgroundColor: AppColors.danger,
        ),
      );
    }
  }

  Future<void> _onRazorpaySuccess(PaymentSuccessResponse resp) async {
    final t = _task;
    if (t == null) {
      if (mounted) setState(() => _paying = false);
      return;
    }
    final taskProvider = context.read<TaskProvider>();
    final wallet = context.read<WalletProvider>();
    final ok = await taskProvider.payHelper(
      t.id,
      paymentMethod: 'razorpay',
      razorpayOrderId: resp.orderId,
      razorpayPaymentId: resp.paymentId,
      razorpaySignature: resp.signature,
    );
    if (!mounted) return;
    setState(() => _paying = false);

    if (ok) {
      unawaited(wallet.fetchWallet());
      unawaited(taskProvider.fetchMyTasks());
      await _pollTaskStatusOnly();
      if (!mounted) return;
      final total = t.totalPosterCost;
      final goHome = await PaymentCompletedDialog.show(
        context,
        title: 'Payment Successful!',
        amount: total,
        subtitle:
            'Your payment of ₹${total.toStringAsFixed(total % 1 == 0 ? 0 : 2)} via Razorpay has been released to your partner.',
        primaryLabel: 'Stay on Task Screen',
        secondaryLabel: 'Back to Home',
      );
      if (!mounted) return;
      if (goHome == false) {
        context.go('/home');
      }
    } else {
      final err = taskProvider.error ?? 'Payment verification failed. Try again.';
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(err), backgroundColor: AppColors.danger),
      );
    }
  }

  void _onRazorpayError(PaymentFailureResponse resp) {
    if (!mounted) return;
    setState(() => _paying = false);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(resp.message?.isNotEmpty == true
            ? resp.message!
            : 'Payment cancelled or failed.'),
        backgroundColor: AppColors.danger,
      ),
    );
  }

  void _onExternalWallet(ExternalWalletResponse resp) {
    if (!mounted) return;
    setState(() => _paying = false);
  }

  Widget _buildFlutterMap({bool interactive = false}) {
    final pickup = _pickupLatLng;
    final drop = _dropLatLng;

    final staticMarkers = <Marker>[
      if (pickup != null)
        Marker(
          point: pickup,
          width: 44,
          height: 44,
          child: Container(
            decoration: BoxDecoration(
              color: const Color(0xFF1E3A8A),
              shape: BoxShape.circle,
              border: Border.all(color: Colors.white, width: 2.5),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.2),
                  blurRadius: 6,
                ),
              ],
            ),
            child: Icon(
              Task.isGroceryCategory(_task?.category ?? '')
                  ? Icons.storefront_rounded
                  : Icons.location_on_rounded,
              color: Colors.white,
              size: 20,
            ),
          ),
        ),
      if (drop != null)
        Marker(
          point: drop,
          width: 44,
          height: 44,
          child: Container(
            decoration: BoxDecoration(
              color: const Color(0xFFDC2626),
              shape: BoxShape.circle,
              border: Border.all(color: Colors.white, width: 2.5),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.2),
                  blurRadius: 6,
                ),
              ],
            ),
            child: const Icon(
              Icons.home_rounded,
              color: Colors.white,
              size: 20,
            ),
          ),
        ),
    ];

    return FlutterMap(
      mapController: interactive ? null : _mapController,
      options: MapOptions(
        initialCenter: _mapCenter,
        initialZoom: 15.2,
        onMapReady: interactive
            ? null
            : () {
                _mapReady = true;
                _centerMapOnHelper(force: true);
              },
        interactionOptions: InteractionOptions(
          flags: interactive
              ? InteractiveFlag.all
              : InteractiveFlag.pinchZoom | InteractiveFlag.drag,
        ),
      ),
      children: [
        TileLayer(
          urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
          userAgentPackageName: 'com.workmate4u.workmate4u',
        ),
        // Only polyline + helper marker animate/rebuild on 10s GPS updates (60 FPS smooth glide)
        ValueListenableBuilder<LatLng?>(
          valueListenable: _animatedHelperNotifier,
          builder: (_, liveHelper, __) {
            final routePoints = <LatLng>[
              if (liveHelper != null) liveHelper,
              if (pickup != null) pickup,
              if (drop != null) drop,
            ];
            if (routePoints.length < 2) return const SizedBox.shrink();
            return PolylineLayer(
              polylines: [
                Polyline(
                  points: routePoints,
                  color: const Color(0xFF334155),
                  strokeWidth: 3.5,
                ),
              ],
            );
          },
        ),
        MarkerLayer(markers: staticMarkers),
        ValueListenableBuilder<LatLng?>(
          valueListenable: _animatedHelperNotifier,
          builder: (_, liveHelper, __) {
            if (liveHelper == null) return const SizedBox.shrink();
            return MarkerLayer(
              markers: [
                Marker(
                  point: liveHelper,
                  width: 96,
                  height: 82,
                  alignment: Alignment.center,
                  child: _LiveHelperMapMarker(
                    label: _resolvedHelperName.split(' ').first,
                  ),
                ),
              ],
            );
          },
        ),
      ],
    );
  }

  Widget _payRow(String label, String value, {bool bold = false}) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(
          label,
          style: TextStyle(
            fontSize: bold ? 14 : 13,
            fontWeight: bold ? FontWeight.w800 : FontWeight.w500,
            color: bold ? const Color(0xFF0F172A) : const Color(0xFF475569),
          ),
        ),
        Text(
          value,
          style: TextStyle(
            fontSize: bold ? 15 : 13.5,
            fontWeight: bold ? FontWeight.w800 : FontWeight.w700,
            color: bold ? const Color(0xFF059669) : const Color(0xFF0F172A),
          ),
        ),
      ],
    );
  }

  Widget _buildProofContent(Task task) {
    if (_isPaidOrDone) {
      final isWaitingPartnerFinish =
          task.isHomeOrRepair && task.status == 'payment_released';
      return Container(
        width: double.infinity,
        padding: const EdgeInsets.all(18),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: const Color(0xFFA7F3D0)),
        ),
        child: Column(
          children: [
            const Icon(Icons.verified_rounded,
                color: Color(0xFF059669), size: 44),
            const SizedBox(height: 10),
            Text(
              isWaitingPartnerFinish
                  ? 'Payment Successful via Razorpay!'
                  : 'Payment Released & Verified',
              style: const TextStyle(
                fontWeight: FontWeight.w800,
                fontSize: 16,
                color: Color(0xFF065F46),
              ),
            ),
            const SizedBox(height: 4),
            Text(
              isWaitingPartnerFinish
                  ? 'Waiting for Partner to tap "Mark as Completed". You will be redirected to Home automatically.'
                  : 'Thank you for using WorkMate4U!',
              textAlign: TextAlign.center,
              style: const TextStyle(color: Color(0xFF64748B), fontSize: 13),
            ),
            if (isWaitingPartnerFinish) ...[
              const SizedBox(height: 14),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton(
                  onPressed: () => context.go('/home'),
                  child: const Text('Back to Home'),
                ),
              ),
            ],
            if (_proofUrl != null) ...[
              const SizedBox(height: 14),
              _buildProofPhotoFrame(),
            ],
          ],
        ),
      );
    }

    if (_needsVerify && task.isHomeOrRepair) {
      if (!task.isJobOtpVerified) {
        return Container(
          width: double.infinity,
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: const Color(0xFFBFDBFE)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Row(
                children: [
                  Icon(Icons.lock_outline_rounded,
                      color: Color(0xFF1D4ED8), size: 22),
                  SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Partner Marked Job Done',
                      style: TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 15.5,
                        color: Color(0xFF0F172A),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              const Text(
                'Enter the 4-digit unique OTP shown on your Partner\'s screen to verify completion and proceed to Razorpay payment.',
                style: TextStyle(
                  fontSize: 12.5,
                  color: Color(0xFF475569),
                  height: 1.4,
                ),
              ),
              const SizedBox(height: 14),
              TextField(
                controller: _jobOtpCtrl,
                keyboardType: TextInputType.number,
                maxLength: 4,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 8,
                ),
                decoration: InputDecoration(
                  hintText: '• • • •',
                  counterText: '',
                  errorText: _jobOtpError,
                  filled: true,
                  fillColor: const Color(0xFFF8FAFC),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              SizedBox(
                width: double.infinity,
                height: 48,
                child: ElevatedButton.icon(
                  onPressed:
                      _verifyingJobOtp ? null : () => _verifyHomeRepairOtp(task),
                  icon: _verifyingJobOtp
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : const Icon(Icons.verified_user_rounded, size: 19),
                  label: const Text(
                    'Verify OTP',
                    style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15),
                  ),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF2563EB),
                    foregroundColor: Colors.white,
                    elevation: 0,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      }

      final budget = task.budget;
      final charge = task.serviceCharge ?? 0;
      final posterFee = task.posterFee;
      final total = task.totalPosterCost;
      return Container(
        width: double.infinity,
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: const Color(0xFFBBF7D0)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Row(
              children: [
                Icon(Icons.verified_rounded,
                    color: Color(0xFF16A34A), size: 22),
                SizedBox(width: 8),
                Text(
                  'OTP Verified • Complete Payment',
                  style: TextStyle(
                    fontWeight: FontWeight.w800,
                    fontSize: 15.5,
                    color: Color(0xFF065F46),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: const Color(0xFFF8FAFC),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: const Color(0xFFE2E8F0)),
              ),
              child: Column(
                children: [
                  _payRow('Service / Task Amount',
                      '₹${budget.toStringAsFixed(budget % 1 == 0 ? 0 : 2)}'),
                  if (charge > 0) ...[
                    const SizedBox(height: 6),
                    _payRow('Service Charge',
                        '₹${charge.toStringAsFixed(charge % 1 == 0 ? 0 : 2)}'),
                  ],
                  const SizedBox(height: 6),
                  _payRow('Platform Fee (incl. GST)',
                      '₹${posterFee.toStringAsFixed(posterFee % 1 == 0 ? 0 : 2)}'),
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 8),
                    child: Divider(height: 1),
                  ),
                  _payRow(
                    'Total Payable',
                    '₹${total.toStringAsFixed(total % 1 == 0 ? 0 : 2)}',
                    bold: true,
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: const Color(0xFFFEF3C7),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: const Color(0xFFFDE68A)),
              ),
              child: const Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(Icons.info_outline_rounded,
                      color: Color(0xFFB45309), size: 18),
                  SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Note: Please do not use other payment methods. Only use recommended methods in Razorpay.',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: Color(0xFF92400E),
                        height: 1.35,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),
            SizedBox(
              width: double.infinity,
              height: 48,
              child: ElevatedButton.icon(
                onPressed: _paying ? null : _verifyAndPay,
                icon: _paying
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : const Icon(Icons.payment_rounded, size: 19),
                label: Text(
                  'Pay Now (₹${total.toStringAsFixed(total % 1 == 0 ? 0 : 2)})',
                  style: const TextStyle(
                    fontWeight: FontWeight.w800,
                    fontSize: 15,
                  ),
                ),
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF059669),
                  foregroundColor: Colors.white,
                  elevation: 0,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
              ),
            ),
          ],
        ),
      );
    }

    if (_needsVerify) {
      return Container(
        width: double.infinity,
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
              'Completion Proof Photo',
              style: TextStyle(
                fontWeight: FontWeight.w800,
                fontSize: 15.5,
                color: Color(0xFF0F172A),
              ),
            ),
            const SizedBox(height: 10),
            if (_proofUrl != null)
              _buildProofPhotoFrame()
            else
              Container(
                width: double.infinity,
                height: 140,
                decoration: BoxDecoration(
                  color: const Color(0xFFF1F5F9),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: const Center(
                  child: Text(
                    'Loading proof photo...',
                    style: TextStyle(color: Color(0xFF64748B), fontSize: 13),
                  ),
                ),
              ),
            const SizedBox(height: 14),
            if ((task.isPrepaid ||
                    task.orderType == 'store_delivery' ||
                    Task.isGroceryOrShoppingCategory(task.category)) &&
                (task.deliveryOtp ?? '').isNotEmpty) ...[
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: const Color(0xFFDCFCE7),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: const Color(0xFF16A34A), width: 1.4),
                ),
                child: Column(
                  children: [
                    const Text(
                      'Delivery Verification OTP',
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w800,
                        color: Color(0xFF166534),
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      task.deliveryOtp!.split('').join(' '),
                      style: const TextStyle(
                        fontSize: 28,
                        fontWeight: FontWeight.w900,
                        letterSpacing: 3,
                        color: Color(0xFF0F172A),
                      ),
                    ),
                    const SizedBox(height: 4),
                    const Text(
                      'Share this 4-digit OTP with your Delivery Partner. Payout releases automatically once verified.',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: Color(0xFF15803D),
                      ),
                    ),
                  ],
                ),
              ),
            ] else ...[
              SizedBox(
                width: double.infinity,
                height: 48,
                child: ElevatedButton.icon(
                  onPressed: _paying
                      ? null
                      : () async {
                          if (task.isPrepaid ||
                              task.orderType == 'store_delivery' ||
                              Task.isGroceryOrShoppingCategory(task.category)) {
                            setState(() => _paying = true);
                            try {
                              await PartnerApiService.posterVerifyProofGenerateOtp(
                                  int.parse(task.id));
                              await _loadAll();
                            } catch (e) {
                              if (!mounted) return;
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: Text(e
                                      .toString()
                                      .replaceFirst('Exception: ', '')),
                                  backgroundColor: AppColors.danger,
                                ),
                              );
                            } finally {
                              if (mounted) setState(() => _paying = false);
                            }
                          } else {
                            await _verifyAndPay();
                          }
                        },
                  icon: _paying
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : const Icon(Icons.verified_user_rounded, size: 19),
                  label: Text(
                    (task.isPrepaid ||
                            task.orderType == 'store_delivery' ||
                            Task.isGroceryOrShoppingCategory(task.category))
                        ? 'Verified'
                        : 'Verify & Release Payment',
                    style: const TextStyle(
                      fontWeight: FontWeight.w700,
                      fontSize: 14.5,
                    ),
                  ),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF059669),
                    foregroundColor: Colors.white,
                    elevation: 0,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                ),
              ),
            ],
            if (task.isPrepaid || task.orderType == 'store_delivery') ...[
              const SizedBox(height: 8),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  icon: const Icon(Icons.report_problem_outlined, size: 18),
                  label: const Text('Report Issue (Pause 24h Auto-Release)'),
                  onPressed: () async {
                    try {
                      await PartnerApiService.disputeOrderEscrow(
                        int.parse(task.id),
                        'Poster reported delivery issue',
                      );
                      if (!mounted) return;
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                          content: Text('24h auto-release paused. Support will review.'),
                        ),
                      );
                    } catch (e) {
                      if (!mounted) return;
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(content: Text(e.toString()), backgroundColor: AppColors.danger),
                      );
                    }
                  },
                ),
              ),
            ],
          ],
        ),
      );
    }

    // Active — waiting for helper to finish and upload proof
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: Column(
        children: [
          const Icon(Icons.hourglass_top_rounded,
              color: Color(0xFF0D9488), size: 36),
          const SizedBox(height: 10),
          Text(
            task.isHomeOrRepair
                ? 'Waiting for Partner to Mark Job Done'
                : 'Waiting for Completion Proof',
            style: const TextStyle(
              fontWeight: FontWeight.w800,
              fontSize: 15,
              color: Color(0xFF0F172A),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            task.isHomeOrRepair
                ? 'Once your partner finishes the job and taps Job Done, enter the 4-digit OTP here to verify and pay via Razorpay.'
                : 'Once your helper finishes and captures a proof photo, it will appear right here so you can verify and release payment.',
            textAlign: TextAlign.center,
            style: const TextStyle(
              color: Color(0xFF64748B),
              fontSize: 12.5,
              height: 1.45,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildProofPhotoFrame() {
    final url = _proofUrl!;
    Widget img;
    if (url.startsWith('data:') && _cachedProofBytes != null) {
      img = Image.memory(
        _cachedProofBytes!,
        width: double.infinity,
        height: double.infinity,
        fit: BoxFit.contain,
        gaplessPlayback: true,
      );
    } else {
      img = Image.network(
        url,
        width: double.infinity,
        height: double.infinity,
        fit: BoxFit.contain,
        gaplessPlayback: true,
        errorBuilder: (_, __, ___) => const Center(
          child: Icon(Icons.broken_image_outlined,
              size: 36, color: Color(0xFF94A3B8)),
        ),
      );
    }
    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: const Color(0xFFF1F5F9),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      clipBehavior: Clip.antiAlias,
      child: AspectRatio(
        aspectRatio: 4 / 3,
        child: img,
      ),
    );
  }

  Widget _buildItemsAndRouteTab(Task task) {
    final isGrocery = Task.isGroceryCategory(task.category);
    final groceryItems = isGrocery
        ? ((task.groceryItems != null && task.groceryItems!.isNotEmpty)
            ? task.groceryItems!
            : GroceryCatalog.parseGroceryItems(null, task.description))
        : const <SelectedGroceryItem>[];

    final pickupAddr = GroceryCatalog.unescapeHtml(
      task.effectivePickupAddress.isNotEmpty
          ? task.effectivePickupAddress
          : (task.address ?? 'Location'),
    );
    final dropAddr = task.effectiveDropAddress != null
        ? GroceryCatalog.unescapeHtml(task.effectiveDropAddress!)
        : null;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFE2E8F0)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.03),
            blurRadius: 8,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (isGrocery && groceryItems.isNotEmpty) ...[
            Text(
              'Grocery Items (${groceryItems.length})',
              style: const TextStyle(
                fontWeight: FontWeight.w800,
                fontSize: 15.5,
                color: Color(0xFF0F172A),
              ),
            ),
            const SizedBox(height: 10),
            ...groceryItems.map((item) {
              final detailParts = <String>[
                if (item.package.trim().isNotEmpty) item.package.trim(),
                if (item.qty.trim().isNotEmpty) 'Qty ${item.qty.trim()}',
                if (item.kg.trim().isNotEmpty) '${item.kg.trim()} kg',
                if (item.gram.trim().isNotEmpty) '${item.gram.trim()} g',
                if (item.litr.trim().isNotEmpty) '${item.litr.trim()} L',
              ];
              final line = detailParts.isEmpty
                  ? item.name
                  : '${item.name} • ${detailParts.join(' · ')}';
              return Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Row(
                  children: [
                    Container(
                      width: 44,
                      height: 44,
                      decoration: BoxDecoration(
                        color: const Color(0xFFF1F5F9),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: item.imageUrl.isNotEmpty
                          ? Image.network(
                              item.imageUrl,
                              fit: BoxFit.cover,
                              errorBuilder: (_, __, ___) => Center(
                                child: Text(item.emoji,
                                    style: const TextStyle(fontSize: 22)),
                              ),
                            )
                          : Center(
                              child: Text(item.emoji,
                                  style: const TextStyle(fontSize: 22)),
                            ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        line,
                        style: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: Color(0xFF0F172A),
                        ),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
              );
            }),
            const Divider(height: 18, color: Color(0xFFF1F5F9)),
          ] else ...[
            Text(
              task.title,
              style: const TextStyle(
                fontWeight: FontWeight.w800,
                fontSize: 15.5,
                color: Color(0xFF0F172A),
              ),
            ),
            const SizedBox(height: 4),
            Text(
              task.category,
              style: const TextStyle(
                color: Color(0xFF64748B),
                fontSize: 13,
                fontWeight: FontWeight.w600,
              ),
            ),
            const Divider(height: 18, color: Color(0xFFF1F5F9)),
          ],

          // Route strip (Store -> Delivery OR single Task Location)
          if (task.isDeliveryCategory && dropAddr != null)
            Row(
              children: [
                Expanded(
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 10, vertical: 7),
                    decoration: BoxDecoration(
                      color: const Color(0xFFF1F5F9),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(
                      pickupAddr,
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: Color(0xFF1E293B),
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
                const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 6),
                  child: Icon(Icons.arrow_forward_rounded,
                      size: 15, color: Color(0xFF64748B)),
                ),
                Expanded(
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 10, vertical: 7),
                    decoration: BoxDecoration(
                      color: const Color(0xFFF1F5F9),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(
                      dropAddr,
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: Color(0xFF1E293B),
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
              ],
            )
          else
            Row(
              children: [
                const Icon(Icons.location_on_outlined,
                    size: 16, color: Color(0xFF0D9488)),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    pickupAddr,
                    style: const TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: Color(0xFF334155),
                    ),
                  ),
                ),
              ],
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Scaffold(
        backgroundColor: Color(0xFFF8FAFC),
        body: Center(child: CircularProgressIndicator()),
      );
    }

    final task = _task;
    if (task == null) {
      return PopScope(
        canPop: GoRouter.of(context).canPop(),
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) context.go('/my-tasks');
        },
        child: Scaffold(
          appBar: AppBar(
            title: const Text('Task Tracking'),
            leading: IconButton(
              icon: const Icon(Icons.arrow_back_rounded),
              onPressed: () {
                if (GoRouter.of(context).canPop()) {
                  context.pop();
                } else {
                  context.go('/my-tasks');
                }
              },
            ),
          ),
          body: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text('Could not load task details.'),
                const SizedBox(height: 12),
                ElevatedButton(onPressed: _loadAll, child: const Text('Retry')),
              ],
            ),
          ),
        ),
      );
    }

    final helperName = _resolvedHelperName;
    final hasPhone = _resolvedHelperPhone != null;
    final helperRating = _resolvedHelperRating;

    return PopScope(
      canPop: GoRouter.of(context).canPop(),
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) context.go('/my-tasks');
      },
      child: Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      body: RefreshIndicator(
        onRefresh: _loadAll,
        child: SingleChildScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // ── Top Emerald-to-Teal Status Header (Original Design 4) ──
              Container(
                decoration: const BoxDecoration(
                  gradient: LinearGradient(
                    colors: [Color(0xFF059669), Color(0xFF0D9488)],
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                  ),
                ),
                child: SafeArea(
                  bottom: false,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(8, 6, 16, 20),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            IconButton(
                              onPressed: () {
                                if (GoRouter.of(context).canPop()) {
                                  context.pop();
                                } else {
                                  context.go('/my-tasks');
                                }
                              },
                              icon: const Icon(Icons.arrow_back_rounded,
                                  color: Colors.white, size: 24),
                            ),
                            IconButton(
                              onPressed: _loadAll,
                              icon: const Icon(Icons.refresh_rounded,
                                  color: Colors.white, size: 22),
                              tooltip: 'Refresh',
                            ),
                          ],
                        ),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.center,
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      _headerTitle,
                                      style: const TextStyle(
                                        color: Colors.white,
                                        fontWeight: FontWeight.w800,
                                        fontSize: 20,
                                        letterSpacing: -0.3,
                                      ),
                                    ),
                                    const SizedBox(height: 4),
                                    Text(
                                      _headerSubtitle,
                                      style: TextStyle(
                                        color: Colors.white
                                            .withValues(alpha: 0.92),
                                        fontSize: 12.5,
                                        fontWeight: FontWeight.w500,
                                        height: 1.3,
                                      ),
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 10),
                              // Compact white boxed ETA / LIVE GPS badge (updates independently)
                              ValueListenableBuilder<
                                  ({String? eta, String? distance})>(
                                valueListenable: _liveMetaNotifier,
                                builder: (_, __, ___) {
                                  final liveEta = _etaBox;
                                  return Container(
                                    constraints:
                                        const BoxConstraints(minWidth: 50),
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 9, vertical: 6),
                                    decoration: BoxDecoration(
                                      color: Colors.white,
                                      borderRadius: BorderRadius.circular(11),
                                      boxShadow: [
                                        BoxShadow(
                                          color: Colors.black
                                              .withValues(alpha: 0.1),
                                          blurRadius: 6,
                                          offset: const Offset(0, 2),
                                        ),
                                      ],
                                    ),
                                    child: Column(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Text(
                                          liveEta.top,
                                          style: TextStyle(
                                            color: const Color(0xFF0F172A),
                                            fontWeight: FontWeight.w900,
                                            fontSize: liveEta.top.length > 2
                                                ? 11.5
                                                : 16,
                                            height: 1.1,
                                          ),
                                        ),
                                        const SizedBox(height: 1),
                                        Text(
                                          liveEta.bottom,
                                          style: const TextStyle(
                                            color: Color(0xFF475569),
                                            fontWeight: FontWeight.w700,
                                            fontSize: 9.5,
                                          ),
                                        ),
                                      ],
                                    ),
                                  );
                                },
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),

              // ── Docked Rounded Mini-Map ──────────────────────────────
              if (_hasPhysicalMap)
                Padding(
                  padding: const EdgeInsets.fromLTRB(14, 14, 14, 0),
                  child: Container(
                    height: 205,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: const Color(0xFFE2E8F0)),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.06),
                          blurRadius: 10,
                          offset: const Offset(0, 3),
                        ),
                      ],
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: Stack(
                      children: [
                        _buildFlutterMap(interactive: false),
                        // Compact Recenter + Small Live GPS & Expand overlay (updates independently)
                        Positioned(
                          right: 8,
                          bottom: 8,
                          child: ValueListenableBuilder<
                              ({String? eta, String? distance})>(
                            valueListenable: _liveMetaNotifier,
                            builder: (_, __, ___) => Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                ValueListenableBuilder<LatLng?>(
                                  valueListenable: _animatedHelperNotifier,
                                  builder: (_, liveHelper, __) {
                                    if (liveHelper == null) {
                                      return const SizedBox.shrink();
                                    }
                                    return Padding(
                                      padding: const EdgeInsets.only(right: 6),
                                      child: Material(
                                        color:
                                            Colors.white.withValues(alpha: 0.92),
                                        shape: const CircleBorder(),
                                        elevation: 2,
                                        child: InkWell(
                                          onTap: () =>
                                              _centerMapOnHelper(force: true),
                                          customBorder: const CircleBorder(),
                                          child: const SizedBox(
                                            width: 26,
                                            height: 26,
                                            child: Icon(
                                                Icons.my_location_rounded,
                                                size: 14,
                                                color: Color(0xFF059669)),
                                          ),
                                        ),
                                      ),
                                    );
                                  },
                                ),
                                InkWell(
                                  onTap: _openFullscreenMap,
                                  borderRadius: BorderRadius.circular(7),
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 7, vertical: 4),
                                    decoration: BoxDecoration(
                                      color: const Color(0xFF0F172A)
                                          .withValues(alpha: 0.78),
                                      borderRadius: BorderRadius.circular(7),
                                    ),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Text(
                                          _liveDistanceLabel,
                                          style: const TextStyle(
                                            color: Colors.white,
                                            fontSize: 9.5,
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                        const SizedBox(width: 4),
                                        const Icon(Icons.open_in_full_rounded,
                                            color: Colors.white, size: 11),
                                      ],
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),

              if (_isStoreOrder && _task != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(14, 14, 14, 0),
                  child: _StoreOrderTimelineCard(
                    task: _task!,
                    helperName: _resolvedHelperName,
                    hasAssignedPartner: _hasAssignedDeliveryPartner,
                  ),
                ),

              // ── Helper Contact Card ──────────────────────────────────
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 14, 14, 0),
                child: (_isStoreOrder && !_hasAssignedDeliveryPartner)
                    ? Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 14, vertical: 14),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(color: const Color(0xFFE2E8F0)),
                        ),
                        child: const Row(
                          children: [
                            CircleAvatar(
                              radius: 21,
                              backgroundColor: Color(0xFFDBEAFE),
                              child: Icon(Icons.two_wheeler_rounded,
                                  color: Color(0xFF1D4ED8), size: 22),
                            ),
                            SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'Assigning Delivery Partner',
                                    style: TextStyle(
                                      fontWeight: FontWeight.w800,
                                      fontSize: 14.5,
                                      color: Color(0xFF0F172A),
                                    ),
                                  ),
                                  SizedBox(height: 2),
                                  Text(
                                    'Delivery partner will be assigned shortly to pick up your order.',
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: Color(0xFF64748B),
                                      fontWeight: FontWeight.w500,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      )
                    : Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: const Color(0xFFE2E8F0)),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.04),
                        blurRadius: 8,
                        offset: const Offset(0, 2),
                      ),
                    ],
                  ),
                  child: Row(
                    children: [
                      CircleAvatar(
                        radius: 23,
                        backgroundColor: const Color(0xFF059669)
                            .withValues(alpha: 0.14),
                        child: Text(
                          helperName[0].toUpperCase(),
                          style: const TextStyle(
                            color: Color(0xFF047857),
                            fontWeight: FontWeight.w800,
                            fontSize: 18,
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              helperName,
                              style: const TextStyle(
                                fontWeight: FontWeight.w800,
                                fontSize: 15.5,
                                color: Color(0xFF0F172A),
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            const SizedBox(height: 2),
                            Row(
                              children: [
                                const Icon(Icons.star_rounded,
                                    size: 14, color: Color(0xFF0F172A)),
                                const SizedBox(width: 2),
                                Text(
                                  (helperRating != null && helperRating > 0)
                                      ? '${helperRating.toStringAsFixed(1)} • Verified'
                                      : 'Verified Helper',
                                  style: const TextStyle(
                                    color: Color(0xFF64748B),
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      // Call button
                      Material(
                        color: hasPhone
                            ? const Color(0xFF16A34A)
                            : const Color(0xFFE2E8F0),
                        shape: const CircleBorder(),
                        elevation: hasPhone ? 2 : 0,
                        child: InkWell(
                          onTap: _callHelper,
                          customBorder: const CircleBorder(),
                          child: SizedBox(
                            width: 44,
                            height: 44,
                            child: Icon(
                              Icons.phone_in_talk_rounded,
                              color: hasPhone
                                  ? Colors.white
                                  : const Color(0xFF94A3B8),
                              size: 21,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      // Chat button
                      Material(
                        color: const Color(0xFF3730A3),
                        shape: const CircleBorder(),
                        elevation: 2,
                        child: InkWell(
                          onTap: _openChat,
                          customBorder: const CircleBorder(),
                          child: const SizedBox(
                            width: 44,
                            height: 44,
                            child: Icon(
                              Icons.forum_rounded,
                              color: Colors.white,
                              size: 20,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),

              // ── Segmented Control Pill Tabs ("Items & Route" | "Proof & Pay")
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 14, 14, 12),
                child: Container(
                  padding: const EdgeInsets.all(4),
                  decoration: BoxDecoration(
                    color: const Color(0xFFE2E8F0),
                    borderRadius: BorderRadius.circular(24),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: GestureDetector(
                          onTap: () => setState(() => _selectedTab = 0),
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 180),
                            padding: const EdgeInsets.symmetric(vertical: 10),
                            decoration: BoxDecoration(
                              color: _selectedTab == 0
                                  ? const Color(0xFF3730A3)
                                  : Colors.transparent,
                              borderRadius: BorderRadius.circular(20),
                            ),
                            child: Text(
                              'Items & Route',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                color: _selectedTab == 0
                                    ? Colors.white
                                    : const Color(0xFF475569),
                                fontWeight: FontWeight.w700,
                                fontSize: 13.5,
                              ),
                            ),
                          ),
                        ),
                      ),
                      Expanded(
                        child: GestureDetector(
                          onTap: () => setState(() => _selectedTab = 1),
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 180),
                            padding: const EdgeInsets.symmetric(vertical: 10),
                            decoration: BoxDecoration(
                              color: _selectedTab == 1
                                  ? const Color(0xFF3730A3)
                                  : Colors.transparent,
                              borderRadius: BorderRadius.circular(20),
                            ),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Text(
                                  'Proof & Pay',
                                  style: TextStyle(
                                    color: _selectedTab == 1
                                        ? Colors.white
                                        : const Color(0xFF475569),
                                    fontWeight: FontWeight.w700,
                                    fontSize: 13.5,
                                  ),
                                ),
                                if (_needsVerify) ...[
                                  const SizedBox(width: 6),
                                  Container(
                                    width: 8,
                                    height: 8,
                                    decoration: const BoxDecoration(
                                      color: Color(0xFF22C55E),
                                      shape: BoxShape.circle,
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),

              // ── Active Tab Body ──────────────────────────────────────
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14),
                child: _selectedTab == 0
                    ? _buildItemsAndRouteTab(task)
                    : _buildProofContent(task),
              ),

              // ── Subtle Footer Cancel Action (Original Design 4) ──────
              if (_canCancel)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 18, 16, 28),
                  child: Center(
                    child: GestureDetector(
                      onTap: _cancelling ? null : _confirmCancel,
                      child: RichText(
                        text: TextSpan(
                          style: const TextStyle(
                            color: Color(0xFF64748B),
                            fontSize: 13.5,
                          ),
                          children: [
                            const TextSpan(text: 'Need help? '),
                            TextSpan(
                              text: _cancelling
                                  ? 'Cancelling...'
                                  : 'Cancel Task',
                              style: const TextStyle(
                                color: Color(0xFF475569),
                                fontWeight: FontWeight.w700,
                                decoration: TextDecoration.underline,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                )
              else
                const SizedBox(height: 28),
            ],
          ),
        ),
      ),
    ),
    );
  }
}

/// Animated live rider map marker (pulsing radar ring + crisp white/emerald
/// badge + floating helper first-name pill).
class _LiveHelperMapMarker extends StatefulWidget {
  final String label;
  const _LiveHelperMapMarker({required this.label});

  @override
  State<_LiveHelperMapMarker> createState() => _LiveHelperMapMarkerState();
}

class _LiveHelperMapMarkerState extends State<_LiveHelperMapMarker>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulseCtrl;

  @override
  void initState() {
    super.initState();
    _pulseCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1600),
    )..repeat();
  }

  @override
  void dispose() {
    _pulseCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tag = widget.label.trim().isNotEmpty ? widget.label.trim() : 'Helper';
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        // Floating name pill above marker
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
          decoration: BoxDecoration(
            color: const Color(0xFF0F172A),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: Colors.white, width: 1.2),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.22),
                blurRadius: 4,
                offset: const Offset(0, 1),
              ),
            ],
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 5.5,
                height: 5.5,
                decoration: const BoxDecoration(
                  color: Color(0xFF22C55E),
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: 4),
              Flexible(
                child: Text(
                  tag,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 9.5,
                    fontWeight: FontWeight.w800,
                    height: 1.1,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 2),
        // Animated pulsing radar halo + crisp white/emerald rider icon
        SizedBox(
          width: 54,
          height: 54,
          child: Stack(
            alignment: Alignment.center,
            children: [
              AnimatedBuilder(
                animation: _pulseCtrl,
                builder: (_, __) {
                  final t = _pulseCtrl.value;
                  final size = 34.0 + (20.0 * t);
                  return Container(
                    width: size,
                    height: size,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: const Color(0xFF10B981)
                          .withValues(alpha: (1.0 - t) * 0.42),
                    ),
                  );
                },
              ),
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: Colors.white,
                  shape: BoxShape.circle,
                  border:
                      Border.all(color: const Color(0xFF059669), width: 2.8),
                  boxShadow: [
                    BoxShadow(
                      color: const Color(0xFF059669).withValues(alpha: 0.35),
                      blurRadius: 8,
                      offset: const Offset(0, 2),
                    ),
                  ],
                ),
                child: const Icon(
                  Icons.moped_rounded,
                  color: Color(0xFF059669),
                  size: 21,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _StoreOrderTimelineCard extends StatefulWidget {
  final Task task;
  final String helperName;
  final bool hasAssignedPartner;

  const _StoreOrderTimelineCard({
    required this.task,
    required this.helperName,
    required this.hasAssignedPartner,
  });

  @override
  State<_StoreOrderTimelineCard> createState() =>
      _StoreOrderTimelineCardState();
}

class _StoreOrderTimelineCardState extends State<_StoreOrderTimelineCard>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulseCtrl;
  bool _expanded = false;

  @override
  void initState() {
    super.initState();
    _pulseCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1100),
    )..repeat(reverse: true);
  }

  @override
  void dispose() {
    _pulseCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final task = widget.task;
    final helperName = widget.helperName;
    final hasAssignedPartner = widget.hasAssignedPartner;
    final storeName = task.storeOrderName ?? 'Partner Store';
    final isPacked = task.isStoreOrderPacked;
    final reachedStore = task.isDeliveryReachedStore;
    final pickedUp = task.isStoreOrderPickedUp;
    final delivered = task.status == 'completed' ||
        task.status == 'verify_pending' ||
        task.status == 'paid' ||
        task.status == 'payment_released' ||
        task.status == 'done';

    final steps = <({
      String shortLabel,
      String title,
      String subtitle,
      bool done,
      bool active,
      IconData icon,
    })>[
      (
        shortLabel: 'Packed',
        title: isPacked ? 'Order is packed' : 'Packing order',
        subtitle: isPacked
            ? '$storeName packed your items'
            : '$storeName is packing your items',
        done: isPacked,
        active: !isPacked && task.storeOrderStatus != 'pending_store_acceptance',
        icon: Icons.inventory_2_rounded,
      ),
      (
        shortLabel: 'Assigned',
        title: hasAssignedPartner ? 'Partner assigned' : 'Finding partner',
        subtitle: hasAssignedPartner
            ? '$helperName is on the way to $storeName'
            : 'Notifying nearby delivery partners',
        done: hasAssignedPartner,
        active: !hasAssignedPartner &&
            task.storeOrderStatus != 'pending_store_acceptance',
        icon: Icons.person_pin_circle_rounded,
      ),
      (
        shortLabel: 'At Store',
        title: 'Reached store',
        subtitle: reachedStore
            ? '$helperName arrived at $storeName'
            : 'Partner heading to $storeName',
        done: reachedStore,
        active: hasAssignedPartner && !reachedStore,
        icon: Icons.storefront_rounded,
      ),
      (
        shortLabel: 'Picked Up',
        title: pickedUp ? 'Order picked up' : 'Store handover',
        subtitle: pickedUp
            ? 'On the way to your delivery location'
            : 'Verifying pickup OTP at store',
        done: pickedUp,
        active: reachedStore && !pickedUp,
        icon: Icons.local_shipping_rounded,
      ),
      (
        shortLabel: 'Delivered',
        title: 'Delivered & Verify',
        subtitle: delivered
            ? 'Order arrived — verify proof & share OTP'
            : 'Proof & OTP verification on arrival',
        done: delivered,
        active: pickedUp && !delivered,
        icon: Icons.verified_rounded,
      ),
    ];

    int activeIdx = steps.indexWhere((s) => s.active);
    if (activeIdx == -1) {
      activeIdx = delivered ? steps.length - 1 : 0;
    }
    final current = steps[activeIdx];
    final doneCount = steps.where((s) => s.done).length;
    final progress = (doneCount / steps.length).clamp(0.15, 1.0);

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          InkWell(
            onTap: () => setState(() => _expanded = !_expanded),
            borderRadius: BorderRadius.circular(10),
            child: Row(
              children: [
                AnimatedBuilder(
                  animation: _pulseCtrl,
                  builder: (_, __) => Container(
                    width: 32,
                    height: 32,
                    decoration: BoxDecoration(
                      color: const Color(0xFF059669)
                          .withValues(alpha: 0.10 + (_pulseCtrl.value * 0.14)),
                      shape: BoxShape.circle,
                    ),
                    child: Icon(current.icon,
                        color: const Color(0xFF059669), size: 17),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: AnimatedSwitcher(
                    duration: const Duration(milliseconds: 300),
                    child: Column(
                      key: ValueKey('${current.title}-$doneCount'),
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          current.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w800,
                            color: Color(0xFF0F172A),
                          ),
                        ),
                        Text(
                          current.subtitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 11.5,
                            color: Color(0xFF64748B),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: const Color(0xFFECFDF5),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        '$doneCount/${steps.length}',
                        style: const TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w800,
                          color: Color(0xFF059669),
                        ),
                      ),
                      const SizedBox(width: 2),
                      Icon(
                        _expanded
                            ? Icons.keyboard_arrow_up_rounded
                            : Icons.keyboard_arrow_down_rounded,
                        size: 16,
                        color: const Color(0xFF059669),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: TweenAnimationBuilder<double>(
              tween: Tween(begin: 0, end: progress),
              duration: const Duration(milliseconds: 500),
              curve: Curves.easeOutCubic,
              builder: (_, val, __) => LinearProgressIndicator(
                value: val,
                minHeight: 5,
                backgroundColor: const Color(0xFFE2E8F0),
                valueColor:
                    const AlwaysStoppedAnimation<Color>(Color(0xFF059669)),
              ),
            ),
          ),
          const SizedBox(height: 6),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: steps.map((s) {
              final c = s.done
                  ? const Color(0xFF059669)
                  : s.active
                      ? const Color(0xFF2563EB)
                      : const Color(0xFF94A3B8);
              return Expanded(
                child: Text(
                  s.shortLabel,
                  textAlign: TextAlign.center,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 10,
                    fontWeight:
                        s.done || s.active ? FontWeight.w800 : FontWeight.w500,
                    color: c,
                  ),
                ),
              );
            }).toList(),
          ),
          AnimatedCrossFade(
            duration: const Duration(milliseconds: 250),
            crossFadeState: _expanded
                ? CrossFadeState.showSecond
                : CrossFadeState.showFirst,
            firstChild: const SizedBox.shrink(),
            secondChild: Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Column(
                children: steps.map((s) {
                  final color = s.done
                      ? const Color(0xFF059669)
                      : s.active
                          ? const Color(0xFF2563EB)
                          : const Color(0xFF94A3B8);
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: Row(
                      children: [
                        Icon(
                          s.done
                              ? Icons.check_circle_rounded
                              : Icons.radio_button_checked_rounded,
                          size: 16,
                          color: color,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            '${s.title} — ${s.subtitle}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: s.done || s.active
                                  ? FontWeight.w700
                                  : FontWeight.w500,
                              color: s.done || s.active
                                  ? const Color(0xFF0F172A)
                                  : const Color(0xFF64748B),
                            ),
                          ),
                        ),
                      ],
                    ),
                  );
                }).toList(),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
