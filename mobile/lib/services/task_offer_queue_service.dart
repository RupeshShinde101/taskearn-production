import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/foundation.dart';
import 'package:socket_io_client/socket_io_client.dart' as io;
import '../core/services/app_socket_helper.dart';
import '../models/home_service_option.dart';
import '../models/task.dart';
import '../models/user.dart';
import 'alarm_sound_service.dart';
import 'location_service.dart';
import 'notification_service.dart';
import 'storage_service.dart';

class TaskOfferItem {
  final String taskId;
  final String postedBy;
  final String title;
  final String category;
  final String description;
  final double price;
  final double? lat;
  final double? lng;
  final String address;
  final String timeSlot;
  final double? distanceKm;
  final int secondsRemaining;
  final bool timerEnded;
  final bool isMissed;
  final bool isAccepting;

  const TaskOfferItem({
    required this.taskId,
    required this.postedBy,
    required this.title,
    required this.category,
    required this.description,
    required this.price,
    this.lat,
    this.lng,
    this.address = '',
    this.timeSlot = '',
    this.distanceKm,
    this.secondsRemaining = 30,
    this.timerEnded = false,
    this.isMissed = false,
    this.isAccepting = false,
  });

  TaskOfferItem copyWith({
    double? price,
    double? distanceKm,
    int? secondsRemaining,
    bool? timerEnded,
    bool? isMissed,
    bool? isAccepting,
    String? timeSlot,
  }) {
    return TaskOfferItem(
      taskId: taskId,
      postedBy: postedBy,
      title: title,
      category: category,
      description: description,
      price: price ?? this.price,
      lat: lat,
      lng: lng,
      address: address,
      timeSlot: timeSlot ?? this.timeSlot,
      distanceKm: distanceKm ?? this.distanceKm,
      secondsRemaining: secondsRemaining ?? this.secondsRemaining,
      timerEnded: timerEnded ?? this.timerEnded,
      isMissed: isMissed ?? this.isMissed,
      isAccepting: isAccepting ?? this.isAccepting,
    );
  }
}

/// Manages 10-second top-drop helper task offer popups with alarm ringtone,
/// stacked old->new card queue (swipe-to-dismiss without undo, X to ignore),
/// adaptive ignore-rate throttling, "You missed task" real-time updates, and
/// strict 10 km / 30 km helper-location radius matching.
class TaskOfferQueueService extends ChangeNotifier {
  TaskOfferQueueService._();
  static final TaskOfferQueueService instance = TaskOfferQueueService._();

  @visibleForTesting
  TaskOfferQueueService.testable();

  static const int offerCountdownSeconds = 30;
  static const int maxVisibleStackSize = 4;
  static const int ignoreThresholdForThrottle = 3;

  static const String _kConsecutiveIgnoresKey = 'offer_consecutive_ignores';
  static const String _kThrottledSkipCounterKey = 'offer_throttle_skip_counter';

  static const Set<String> repairOfferCategories = {
    'electrician',
    'plumbing',
    'carpentry',
    'painting',
    'vehicle',
    'repair',
  };

  static const Set<String> groceryOfferCategories = {
    'groceries',
    'grocery',
    'shopping',
    'errands',
  };

  static const Set<String> homeOfferCategories = {
    'cleaning',
    'cooking',
    'laundry',
    'gardening',
    'beauty',
    'household',
    'pet_care',
    'child_care',
    'elder_care',
    'home',
  };

  static const Set<String> deliveryOfferCategories = {
    'delivery',
    'moving',
    'transport',
    'pickup',
  };

  static const Set<String> freelancerOfferCategories = {
    'freelancer',
    'graphic_design',
    'web_app_tech',
    'video_audio_editing',
    'photography',
    'drawing',
    'event_help',
  };

  static const Map<String, Set<String>> _skillAliases = {
    'electrician': {'electrician', 'electrical', 'repair'},
    'plumbing': {'plumbing', 'plumber', 'repair'},
    'carpentry': {'carpentry', 'carpenter', 'repair'},
    'painting': {'painting', 'painter', 'repair'},
    'vehicle': {'vehicle', 'driving', 'repair'},
    'repair': {'repair', 'electrician', 'plumbing', 'carpentry', 'painting', 'vehicle'},
    'groceries': {'groceries', 'grocery', 'shopping', 'errands'},
    'grocery': {'groceries', 'grocery', 'shopping', 'errands'},
    'shopping': {'shopping', 'groceries', 'grocery', 'errands'},
    'errands': {'errands', 'shopping', 'groceries'},
    'cleaning': {'cleaning', 'clean', 'home'},
    'cooking': {'cooking', 'cook', 'home'},
    'laundry': {'laundry', 'home'},
    'gardening': {'gardening', 'home'},
    'beauty': {'beauty', 'home'},
    'household': {'household', 'home', 'cleaning', 'errands'},
    'pet_care': {'pet care', 'home'},
    'child_care': {'child care', 'babysitting', 'home'},
    'elder_care': {'elder care', 'home'},
    'delivery': {'delivery', 'deliver', 'driving'},
    'moving': {'moving', 'moving packing', 'moving and packing', 'packing', 'delivery'},
    'transport': {'transport', 'delivery', 'driving'},
    'pickup': {'pickup', 'delivery'},
    'freelancer': {
      'freelancer',
      'graphic design',
      'graphic design and branding',
      'web app and tech projects',
      'video and audio editing',
      'photography',
      'drawing',
      'drawing and sketching',
      'event help',
    },
    'graphic_design': {'graphic design', 'graphic design and branding', 'branding', 'freelancer'},
    'web_app_tech': {'web app and tech projects', 'web, app, and tech projects', 'web development', 'freelancer'},
    'video_audio_editing': {'video and audio editing', 'video editing', 'audio editing', 'freelancer'},
    'photography': {'photography', 'photographer', 'freelancer'},
    'drawing': {'drawing', 'drawing and sketching', 'sketching', 'freelancer'},
    'event_help': {'event help', 'events', 'freelancer'},
  };

  static bool isDeliveryCategory(String category) {
    final c = category.toLowerCase().trim();
    return deliveryOfferCategories.contains(c) ||
        c.contains('delivery') ||
        c.contains('transport') ||
        c.contains('moving');
  }

  /// 30 km for Delivery/Moving/Transport; 10 km for Repair, Home, Grocery & Shopping.
  static double maxRadiusKmForCategory(String category) {
    if (isDeliveryCategory(category)) return 30.0;
    return 10.0;
  }

  static bool isOfferPopupCategory(String category) {
    final c = category.toLowerCase().trim();
    return repairOfferCategories.contains(c) ||
        groceryOfferCategories.contains(c) ||
        homeOfferCategories.contains(c) ||
        freelancerOfferCategories.contains(c) ||
        isDeliveryCategory(c);
  }

  /// Computes Haversine distance in km (pure Dart so tests require no plugins).
  static double haversineKm(double lat1, double lng1, double lat2, double lng2) {
    const earthRadiusKm = 6371.0;
    final dLat = _deg2rad(lat2 - lat1);
    final dLng = _deg2rad(lng2 - lng1);
    final a = math.sin(dLat / 2) * math.sin(dLat / 2) +
        math.cos(_deg2rad(lat1)) *
            math.cos(_deg2rad(lat2)) *
            math.sin(dLng / 2) *
            math.sin(dLng / 2);
    final c = 2 * math.atan2(math.sqrt(a), math.sqrt(1 - a));
    return earthRadiusKm * c;
  }

  static double _deg2rad(double deg) => deg * (math.pi / 180.0);

  static String _norm(String raw) => raw
      .toLowerCase()
      .replaceAll('_', ' ')
      .replaceAll('&', ' and ')
      .replaceAll('/', ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();

  static bool helperHasVerifiedSkillForCategory(
    User user,
    String category,
  ) {
    final verifiedAccount = user.isKycVerified ||
        (user.kycStatus ?? '').toLowerCase() == 'approved' ||
        (user.kycStatus ?? '').toLowerCase() == 'verified';
    if (!verifiedAccount) return false;
    if (user.skills.isEmpty) return false;

    final catNorm = _norm(category);
    final isHomeOrRepairCat = repairOfferCategories.contains(category.toLowerCase().trim()) ||
        homeOfferCategories.contains(category.toLowerCase().trim());
    final acceptedTerms = <String>{
      catNorm,
      ...(_skillAliases[category.toLowerCase().trim()] ?? const <String>{}),
      if (isHomeOrRepairCat) ...{'home services', 'home and repair', 'repair services', 'home repair'},
    }.map(_norm).toSet();

    for (final s in user.skills) {
      final sk = _norm(s);
      if (sk.isEmpty) continue;
      if (acceptedTerms.contains(sk)) return true;
      for (final term in acceptedTerms) {
        if (sk.contains(term) || term.contains(sk)) return true;
      }
    }
    return false;
  }

  static String extractTimeSlot(String description, String category,
      [String? explicitTimeSlot]) {
    if (explicitTimeSlot != null &&
        explicitTimeSlot.trim().isNotEmpty &&
        !explicitTimeSlot.trim().startsWith('[')) {
      return explicitTimeSlot.trim();
    }
    final home = HomeBookingDetails.tryParse(description, category);
    if (home != null && !home.isWeightBased && home.timeRange.trim().isNotEmpty) {
      return home.timeRange.trim();
    }
    final match = RegExp(
      r'(?:•\s*)?Time Slot:\s*([^\n]+)',
      caseSensitive: false,
    ).firstMatch(description);
    return match?.group(1)?.trim() ?? '';
  }

  final List<TaskOfferItem> _visibleStack = [];
  final List<TaskOfferItem> _pendingQueue = [];
  final Set<String> _dismissedOfferIds = {};
  final Set<String> _takenOfferIds = {};

  Timer? _countdownTimer;
  Timer? _locationSyncTimer;
  io.Socket? _socket;
  String? _socketToken;

  User? _currentUser;
  bool _isHelperMode = false;
  Future<Task?> Function(String taskId)? _fetchTaskDetail;
  Future<bool> Function(String taskId)? _acceptTaskCallback;
  Future<void> Function(double lat, double lng)? _syncLocationCallback;
  void Function(String taskId)? _onAcceptedNavigate;
  bool Function()? _hasActiveAcceptedTask;
  String? Function()? _getAcceptError;
  bool Function()? _isAcceptTakenByAnother;
  void Function(String message)? _onBlockedMessage;

  int _memoryConsecutiveIgnores = 0;
  int _memoryThrottleCounter = 0;
  bool _usePersistence = true;

  @visibleForTesting
  void disablePersistenceForTest() {
    _usePersistence = false;
  }

  List<TaskOfferItem> get visibleStack => List.unmodifiable(_visibleStack);
  List<TaskOfferItem> get pendingQueue => List.unmodifiable(_pendingQueue);
  TaskOfferItem? get topOffer =>
      _visibleStack.isNotEmpty ? _visibleStack.last : null;
  int get stackCount => _visibleStack.length;

  int get consecutiveIgnores {
    if (!_usePersistence) return _memoryConsecutiveIgnores;
    try {
      return int.tryParse(
              StorageService.getString(_kConsecutiveIgnoresKey) ?? '0') ??
          _memoryConsecutiveIgnores;
    } catch (_) {
      return _memoryConsecutiveIgnores;
    }
  }

  bool get isThrottledForLowAcceptance =>
      consecutiveIgnores >= ignoreThresholdForThrottle;

  Future<void> _saveConsecutiveIgnores(int count) async {
    _memoryConsecutiveIgnores = count;
    if (!_usePersistence) return;
    try {
      await StorageService.setString(_kConsecutiveIgnoresKey, '$count');
    } catch (_) {}
  }

  Future<void> _saveThrottleCounter(int count) async {
    _memoryThrottleCounter = count;
    if (!_usePersistence) return;
    try {
      await StorageService.setString(_kThrottledSkipCounterKey, '$count');
    } catch (_) {}
  }

  int _readThrottleCounter() {
    if (!_usePersistence) return _memoryThrottleCounter;
    try {
      return int.tryParse(
              StorageService.getString(_kThrottledSkipCounterKey) ?? '0') ??
          _memoryThrottleCounter;
    } catch (_) {
      return _memoryThrottleCounter;
    }
  }

  /// Tracks user ignores cleanly; after repeated ignores (>= 3), throttles
  /// popup frequency to 1 in every 3 eligible offers until a fast accept resets it.
  Future<void> recordIgnore() async {
    await _saveConsecutiveIgnores(consecutiveIgnores + 1);
  }

  Future<void> recordFastAccept() async {
    await _saveConsecutiveIgnores(0);
    await _saveThrottleCounter(0);
  }

  bool _shouldThrottleOutThisOffer() {
    if (!isThrottledForLowAcceptance) return false;
    final next = _readThrottleCounter() + 1;
    unawaited(_saveThrottleCounter(next));
    // Show only 1 in every 3 popups while helper consistently ignores offers.
    return (next % 3) != 1;
  }

  StreamSubscription<Map<String, dynamic>>? _fcmOfferSub;
  StreamSubscription<Map<String, dynamic>>? _fcmTakenSub;
  StreamSubscription<Map<String, dynamic>>? _fcmUpdatedSub;
  bool _streamsAttached = false;

  void attach({
    required User? user,
    required bool isHelperMode,
    required String? authToken,
    Future<Task?> Function(String taskId)? fetchTaskDetail,
    Future<bool> Function(String taskId)? acceptTask,
    Future<void> Function(double lat, double lng)? syncLocation,
    void Function(String taskId)? onAcceptedNavigate,
    bool Function()? hasActiveAcceptedTask,
    String? Function()? getAcceptError,
    bool Function()? isAcceptTakenByAnother,
    void Function(String message)? onBlockedMessage,
  }) {
    _currentUser = user;
    _isHelperMode = isHelperMode;
    _fetchTaskDetail = fetchTaskDetail;
    _acceptTaskCallback = acceptTask;
    _syncLocationCallback = syncLocation;
    _onAcceptedNavigate = onAcceptedNavigate;
    _hasActiveAcceptedTask = hasActiveAcceptedTask;
    _getAcceptError = getAcceptError;
    _isAcceptTakenByAnother = isAcceptTakenByAnother;
    _onBlockedMessage = onBlockedMessage;

    if (!_streamsAttached) {
      _streamsAttached = true;
      _fcmOfferSub = NotificationService.onTaskOffer.stream
          .listen((payload) => unawaited(handleIncomingOfferMap(payload)));
      _fcmTakenSub = NotificationService.onTaskTaken.stream.listen((payload) {
        final tid = payload['task_id']?.toString() ??
            payload['taskId']?.toString() ??
            '';
        final acceptedById = payload['accepted_by']?.toString() ??
            payload['helper_id']?.toString() ??
            payload['taken_by']?.toString();
        if (tid.isNotEmpty) {
          unawaited(_guardAndHandleTaskTaken(tid, acceptedById: acceptedById));
        }
      });
      _fcmUpdatedSub = NotificationService.onTaskUpdated.stream
          .listen(handleTaskUpdated);
    }

    if (user != null && isHelperMode && authToken != null && authToken.isNotEmpty) {
      _ensureSocketConnected(authToken);
      _ensureLocationTracing();
    } else {
      _disconnectSocketAndClear();
    }
  }

  void _ensureLocationTracing() {
    if (_locationSyncTimer != null) return;
    unawaited(_pingLocationOnce());
    _locationSyncTimer = Timer.periodic(
      const Duration(seconds: 90),
      (_) => unawaited(_pingLocationOnce()),
    );
  }

  Future<void> _pingLocationOnce() async {
    if (_currentUser == null || !_isHelperMode) return;
    try {
      final pos = await LocationService.getCurrentLocation();
      if (pos != null) {
        await _syncLocationCallback?.call(pos.latitude, pos.longitude);
      }
    } catch (_) {}
  }

  void _ensureSocketConnected(String token) {
    if (_socket != null && _socketToken == token) return;
    _socket?.dispose();
    _socketToken = token;
    final sock = createAuthenticatedSocket();
    sock.onConnect((_) {
      sock.emit('join_user', socketJoinPayload({}));
    });
    sock.on('new_task_offer', (data) {
      if (data is Map) {
        unawaited(handleIncomingOfferMap(Map<String, dynamic>.from(data)));
      }
    });
    sock.on('new_store_order', (data) {
      if (data is Map) {
        NotificationService.onNewStoreOrder.add(Map<String, dynamic>.from(data));
      }
    });
    sock.on('task_taken', (data) {
      if (data is Map) {
        final tid =
            data['task_id']?.toString() ?? data['taskId']?.toString() ?? '';
        final acceptedById = data['accepted_by']?.toString() ??
            data['helper_id']?.toString() ??
            data['taken_by']?.toString();
        if (tid.isNotEmpty) {
          unawaited(_guardAndHandleTaskTaken(tid, acceptedById: acceptedById));
        }
      }
    });
    sock.on('task_updated', (data) {
      if (data is Map) {
        handleTaskUpdated(Map<String, dynamic>.from(data));
      }
    });
    sock.connect();
    _socket = sock;
  }

  void _disconnectSocketAndClear() {
    _socket?.dispose();
    _socket = null;
    _socketToken = null;
    _locationSyncTimer?.cancel();
    _locationSyncTimer = null;
    if (_visibleStack.isNotEmpty || _pendingQueue.isNotEmpty) {
      _visibleStack.clear();
      _pendingQueue.clear();
      _countdownTimer?.cancel();
      unawaited(AlarmSoundService.stopAlarm());
      notifyListeners();
    }
  }

  /// Evaluates incoming FCM/Socket task payload, validates helper skill,
  /// status, and 10km/30km radius, then either shows immediately or queues it.
  Future<bool> handleIncomingOfferMap(
    Map<String, dynamic> payload, {
    double? helperLatOverride,
    double? helperLngOverride,
  }) async {
    final user = _currentUser;
    if (user == null || !_isHelperMode) return false;
    if (_hasActiveAcceptedTask?.call() == true) return false;

    final taskId =
        payload['task_id']?.toString() ?? payload['taskId']?.toString() ?? '';
    if (taskId.isEmpty) return false;
    if (_dismissedOfferIds.contains(taskId) || _takenOfferIds.contains(taskId)) {
      return false;
    }

    // Backend target_user_ids optimization: skip if this socket broadcast excluded us.
    final rawTargets = payload['target_user_ids'];
    if (rawTargets is List &&
        rawTargets.isNotEmpty &&
        !rawTargets.map((e) => e.toString()).contains(user.id)) {
      return false;
    }

    String postedBy = payload['posted_by']?.toString() ??
        payload['postedBy']?.toString() ??
        '';
    String title = payload['title']?.toString() ?? '';
    String category = payload['category']?.toString() ?? '';
    String description = payload['description']?.toString() ?? '';
    String address = payload['address']?.toString() ?? '';
    double price = double.tryParse(payload['price']?.toString() ?? '') ?? 0.0;
    double? tLat = double.tryParse(payload['lat']?.toString() ?? '');
    double? tLng = double.tryParse(payload['lng']?.toString() ?? '');
    String? explicitSlot = payload['time_slot']?.toString();

    // Hydrate from API if push notification had lightweight keys only.
    if ((category.isEmpty || title.isEmpty || tLat == null || price <= 0) &&
        _fetchTaskDetail != null) {
      final fetched = await _fetchTaskDetail!(taskId);
      if (fetched == null) return false;
      final st = fetched.status.toLowerCase().trim();
      if ((fetched.helperId ?? '').isNotEmpty ||
          (st != 'active' && st != 'open' && st != 'posted')) {
        handleTaskTaken(taskId);
        return false;
      }
      postedBy = fetched.posterId;
      title = fetched.title;
      category = fetched.category;
      description = fetched.description;
      address = fetched.address ?? '';
      price = fetched.budget;
      tLat = fetched.latitude != 0.0 ? fetched.latitude : tLat;
      tLng = fetched.longitude != 0.0 ? fetched.longitude : tLng;
    }

    if (postedBy.isNotEmpty && postedBy == user.id) return false;
    if (!isOfferPopupCategory(category)) return false;

    // Require verified skills for Repair / Home / Grocery & Shopping categories
    // unless the backend explicitly broadcast this as a nearby offer (require_verified_skill == false).
    final isDelivery = isDeliveryCategory(category) ||
        payload['order_type']?.toString() == 'store_delivery';
    final requireSkill = payload['require_verified_skill'] != false;
    final isKycOk = user.isKycVerified ||
        (user.kycStatus ?? '').toLowerCase() == 'approved' ||
        (user.kycStatus ?? '').toLowerCase() == 'verified';
    if (!isDelivery && requireSkill && !helperHasVerifiedSkillForCategory(user, category)) {
      return false;
    }
    if (!isDelivery && !requireSkill && !isKycOk) {
      return false;
    }
    final isVehVerified =
        (user.vehicleVerificationStatus ?? '').toLowerCase() == 'verified' ||
            (user.isDeliveryPartner && user.isPartnerOnboardingVerified);
    if (isDelivery &&
        !(user.isKycVerified ||
            (user.kycStatus ?? '').toLowerCase() == 'approved' ||
            (user.kycStatus ?? '').toLowerCase() == 'verified' ||
            isVehVerified)) {
      return false;
    }

    // Distance tracing check (10 km general/repair/home/grocery; 30 km delivery).
    final maxRadius = maxRadiusKmForCategory(category);
    double? distKm = double.tryParse(payload['distance_km']?.toString() ?? '');
    if (tLat != null && tLng != null) {
      double? hLat = helperLatOverride ?? LocationService.lastKnownLatLng?.latitude;
      double? hLng = helperLngOverride ?? LocationService.lastKnownLatLng?.longitude;
      if ((hLat == null || hLng == null) && helperLatOverride == null) {
        final pos = await LocationService.getCurrentLocation();
        hLat = pos?.latitude;
        hLng = pos?.longitude;
      }
      if (hLat != null && hLng != null) {
        distKm = haversineKm(hLat, hLng, tLat, tLng);
        if (distKm > maxRadius) return false;
      } else if (distKm == null) {
        return false;
      }
    }

    // Adaptive ignore throttling.
    if (_shouldThrottleOutThisOffer()) {
      return false;
    }

    // Avoid duplicating an already stacked/queued offer.
    if (_visibleStack.any((o) => o.taskId == taskId) ||
        _pendingQueue.any((o) => o.taskId == taskId)) {
      return false;
    }

    final item = TaskOfferItem(
      taskId: taskId,
      postedBy: postedBy,
      title: title.isEmpty ? TaskCategory.labelFor(category) : Task.unescapeHtml(title),
      category: category,
      description: description,
      price: price,
      lat: tLat,
      lng: tLng,
      address: address,
      timeSlot: extractTimeSlot(description, category, explicitSlot),
      distanceKm: distKm,
      secondsRemaining: offerCountdownSeconds,
    );

    _enqueueOrPresent(item);
    return true;
  }

  void _enqueueOrPresent(TaskOfferItem item) {
    final activeTop = topOffer;
    if (activeTop != null &&
        !activeTop.timerEnded &&
        !activeTop.isMissed &&
        activeTop.secondsRemaining > 0) {
      // Wait for current active 10s timer to finish before dropping next popup.
      _pendingQueue.add(item);
      notifyListeners();
      return;
    }
    _pushOntoVisibleStack(item);
  }

  void _pushOntoVisibleStack(TaskOfferItem item) {
    _visibleStack.add(item);
    while (_visibleStack.length > maxVisibleStackSize) {
      final dropped = _visibleStack.removeAt(0);
      _dismissedOfferIds.add(dropped.taskId);
    }
    _startCountdownForTop();
    unawaited(AlarmSoundService.startAlarm());
    notifyListeners();
  }

  void _startCountdownForTop() {
    _countdownTimer?.cancel();
    _countdownTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (_visibleStack.isEmpty) {
        _countdownTimer?.cancel();
        unawaited(AlarmSoundService.stopAlarm());
        return;
      }
      final idx = _visibleStack.length - 1;
      final current = _visibleStack[idx];
      if (current.isMissed || current.isAccepting || current.timerEnded) {
        return;
      }
      final nextSec = current.secondsRemaining - 1;
      if (nextSec > 0) {
        _visibleStack[idx] = current.copyWith(secondsRemaining: nextSec);
        notifyListeners();
      } else {
        // Timer ended: remove expired offer popup automatically and advance queue.
        _visibleStack.removeAt(idx);
        _dismissedOfferIds.add(current.taskId);
        _countdownTimer?.cancel();
        unawaited(recordIgnore());
        if (_pendingQueue.isNotEmpty) {
          final nextOffer = _pendingQueue.removeAt(0);
          _pushOntoVisibleStack(nextOffer);
        } else {
          final newTop = topOffer;
          if (newTop != null && !newTop.timerEnded && !newTop.isMissed) {
            _startCountdownForTop();
            unawaited(AlarmSoundService.startAlarm());
          } else {
            unawaited(AlarmSoundService.stopAlarm());
          }
          notifyListeners();
        }
      }
    });
  }

  /// Swipe horizontally removes this popup permanently (no undo allowed) and
  /// reveals the older popup underneath in [_visibleStack].
  void dismissOfferBySwipe(String taskId) {
    final wasTop = topOffer?.taskId == taskId;
    final idx = _visibleStack.indexWhere((o) => o.taskId == taskId);
    if (idx < 0) return;
    final removed = _visibleStack.removeAt(idx);
    _dismissedOfferIds.add(removed.taskId);
    if (!removed.isMissed && !removed.timerEnded) {
      unawaited(recordIgnore());
    }
    _afterTopCardRemoved(wasTop: wasTop);
  }

  /// Tapping X ignores this offer permanently, records ignore telemetry,
  /// stops alarm, and promotes next queued offer if any.
  void ignoreOffer(String taskId) {
    final wasTop = topOffer?.taskId == taskId;
    final idx = _visibleStack.indexWhere((o) => o.taskId == taskId);
    if (idx >= 0) {
      final removed = _visibleStack.removeAt(idx);
      _dismissedOfferIds.add(removed.taskId);
      if (!removed.isMissed) {
        unawaited(recordIgnore());
      }
    }
    _pendingQueue.removeWhere((o) => o.taskId == taskId);
    _afterTopCardRemoved(wasTop: wasTop);
  }

  void _afterTopCardRemoved({required bool wasTop}) {
    if (wasTop) {
      _countdownTimer?.cancel();
      if (_pendingQueue.isNotEmpty) {
        final next = _pendingQueue.removeAt(0);
        _pushOntoVisibleStack(next);
        return;
      }
      final newTop = topOffer;
      if (newTop != null && !newTop.timerEnded && !newTop.isMissed) {
        _startCountdownForTop();
        unawaited(AlarmSoundService.startAlarm());
      } else {
        unawaited(AlarmSoundService.stopAlarm());
      }
    }
    notifyListeners();
  }

  Future<bool> acceptOffer(String taskId) async {
    final idx = _visibleStack.indexWhere((o) => o.taskId == taskId);
    if (idx < 0) return false;
    if (_visibleStack[idx].isMissed || _visibleStack[idx].isAccepting) {
      return false;
    }

    if (_hasActiveAcceptedTask?.call() == true) {
      _countdownTimer?.cancel();
      unawaited(AlarmSoundService.stopAlarm());
      _visibleStack.removeWhere((o) => o.taskId == taskId);
      _pendingQueue.clear();
      notifyListeners();
      _onBlockedMessage?.call(
        'You already have an active task. Complete it before accepting another.',
      );
      return false;
    }

    _countdownTimer?.cancel();
    unawaited(AlarmSoundService.stopAlarm());
    _visibleStack[idx] = _visibleStack[idx].copyWith(isAccepting: true);
    notifyListeners();

    final ok = await (_acceptTaskCallback?.call(taskId) ?? Future.value(false));
    if (ok) {
      await recordFastAccept();
      _visibleStack.removeWhere((o) => o.taskId == taskId);
      _pendingQueue.removeWhere((o) => o.taskId == taskId);
      _dismissedOfferIds.add(taskId);
      _takenOfferIds.add(taskId);
      if (_pendingQueue.isNotEmpty) {
        final next = _pendingQueue.removeAt(0);
        _pushOntoVisibleStack(next);
      } else {
        notifyListeners();
      }
      _onAcceptedNavigate?.call(taskId);
      return true;
    } else {
      final errMsg = (_getAcceptError?.call() ?? '').trim();
      final explicitlyTaken = _isAcceptTakenByAnother?.call() == true;
      if (explicitlyTaken) {
        handleTaskTaken(taskId);
        return false;
      }

      // Guard: verify live task status with server before claiming someone else took it.
      if (_fetchTaskDetail != null) {
        try {
          final latest = await _fetchTaskDetail!(taskId);
          if (latest != null) {
            final curUid = _currentUser?.id;
            final helperId = latest.helperId;
            if (latest.status == 'accepted' &&
                curUid != null &&
                helperId == curUid) {
              _visibleStack.removeWhere((o) => o.taskId == taskId);
              _pendingQueue.removeWhere((o) => o.taskId == taskId);
              _dismissedOfferIds.add(taskId);
              _takenOfferIds.add(taskId);
              notifyListeners();
              _onAcceptedNavigate?.call(taskId);
              return true;
            }
            if (latest.status != 'active' &&
                helperId != null &&
                helperId.isNotEmpty &&
                helperId != curUid) {
              handleTaskTaken(taskId);
              return false;
            }
          }
        } catch (_) {}
      }

      // Not accepted by anyone else — show the real error without false "missed task" popup.
      _visibleStack.removeWhere((o) => o.taskId == taskId);
      _dismissedOfferIds.add(taskId);
      _afterTopCardRemoved(wasTop: true);
      _onBlockedMessage?.call(
        errMsg.isNotEmpty
            ? errMsg
            : 'Could not accept this task right now. Please try again.',
      );
      return false;
    }
  }

  /// Verifies real server acceptance state before showing "You missed this task"
  /// from an async socket/FCM `task_taken` event.
  Future<void> _guardAndHandleTaskTaken(
    String taskId, {
    String? acceptedById,
  }) async {
    if (taskId.isEmpty) return;
    final curUid = _currentUser?.id;
    if (acceptedById != null &&
        acceptedById.isNotEmpty &&
        curUid != null &&
        acceptedById == curUid) {
      // Accepted by current user — ignore missed overlay.
      return;
    }
    if (_fetchTaskDetail != null) {
      try {
        final latest = await _fetchTaskDetail!(taskId);
        if (latest != null) {
          if (latest.status == 'active') {
            // Task is still open on server — do NOT show false missed popup!
            return;
          }
          if (curUid != null && latest.helperId == curUid) {
            return;
          }
        }
      } catch (_) {}
    }
    handleTaskTaken(taskId);
  }

  /// Called when `task_taken` arrives from Socket.IO or FCM.
  void handleTaskTaken(String taskId) {
    if (taskId.isEmpty) return;
    _takenOfferIds.add(taskId);
    // If another helper already accepted it before we showed it -> never show.
    _pendingQueue.removeWhere((o) => o.taskId == taskId);

    final idx = _visibleStack.indexWhere((o) => o.taskId == taskId);
    if (idx >= 0) {
      final wasTop = idx == _visibleStack.length - 1;
      _visibleStack[idx] = _visibleStack[idx].copyWith(
        isMissed: true,
        isAccepting: false,
        secondsRemaining: 0,
      );
      if (wasTop) {
        _countdownTimer?.cancel();
        unawaited(AlarmSoundService.stopAlarm());
      }
      notifyListeners();
      Timer(const Duration(milliseconds: 2400), () {
        final curIdx = _visibleStack.indexWhere((o) => o.taskId == taskId);
        if (curIdx >= 0) {
          final isStillTop = curIdx == _visibleStack.length - 1;
          _visibleStack.removeAt(curIdx);
          _dismissedOfferIds.add(taskId);
          _afterTopCardRemoved(wasTop: isStillTop);
        }
      });
    }
  }

  void handleTaskUpdated(Map<String, dynamic> payload) {
    final tid = payload['task_id']?.toString() ?? payload['taskId']?.toString() ?? '';
    if (tid.isEmpty) return;
    final newPrice = double.tryParse(payload['price']?.toString() ?? '');
    if (newPrice == null || newPrice <= 0) return;
    bool changed = false;
    for (var i = 0; i < _visibleStack.length; i++) {
      if (_visibleStack[i].taskId == tid) {
        _visibleStack[i] = _visibleStack[i].copyWith(price: newPrice);
        changed = true;
      }
    }
    for (var i = 0; i < _pendingQueue.length; i++) {
      if (_pendingQueue[i].taskId == tid) {
        _pendingQueue[i] = _pendingQueue[i].copyWith(price: newPrice);
        changed = true;
      }
    }
    if (changed) notifyListeners();
  }

  @visibleForTesting
  void resetForTest() {
    _countdownTimer?.cancel();
    _locationSyncTimer?.cancel();
    _visibleStack.clear();
    _pendingQueue.clear();
    _dismissedOfferIds.clear();
    _takenOfferIds.clear();
    _memoryConsecutiveIgnores = 0;
    _memoryThrottleCounter = 0;
  }

  @override
  void dispose() {
    _countdownTimer?.cancel();
    _locationSyncTimer?.cancel();
    _socket?.dispose();
    _fcmOfferSub?.cancel();
    _fcmTakenSub?.cancel();
    _fcmUpdatedSub?.cancel();
    super.dispose();
  }
}
