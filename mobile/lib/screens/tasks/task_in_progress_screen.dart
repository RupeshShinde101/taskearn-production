import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import 'package:socket_io_client/socket_io_client.dart' as io;
import 'package:url_launcher/url_launcher.dart';
import 'proof_camera_screen.dart';
import '../../core/services/app_socket_helper.dart';
import '../../core/services/partner_api_service.dart';
import '../../providers/task_provider.dart';
import '../../models/task.dart';
import '../../models/grocery_item.dart';
import '../../services/api_service.dart';
import '../../services/location_service.dart';
import '../../services/notification_service.dart';
import '../../theme/app_theme.dart';
import '../../widgets/gradient_button.dart';
import '../../widgets/task_released_dialog.dart';
import '../../widgets/task_structured_info_card.dart';

class TaskInProgressScreen extends StatefulWidget {
  final String taskId;
  const TaskInProgressScreen({super.key, required this.taskId});

  @override
  State<TaskInProgressScreen> createState() => _TaskInProgressScreenState();
}

class _TaskInProgressScreenState extends State<TaskInProgressScreen>
    with WidgetsBindingObserver {
  Task? _task;
  bool _loading = true;
  bool _initialLoad = true; // show spinner only on first load; polls are silent
  bool _proofSubmitted = false; // lock Phase 1 after successful proof upload
  bool _submitting = false;  // for submit-for-verification
  bool _completing = false;  // for final mark-as-completed
  bool _abandoning = false;
  String? _proofPath;
  String? _submittedProofPath; // local path kept after submit for proof preview fallback
  Timer? _pollTimer;
  Timer? _gpsHeartbeatTimer;
  io.Socket? _orderSocket;
  StreamSubscription<Position>? _locationSub;
  StreamSubscription<Map<String, dynamic>>? _cancelSub;
  bool _cancelledDialogShown = false;
  String? _prevStatus;          // tracks last-known status to detect transitions
  bool _paymentPopupShown = false; // ensure payment popup shown only once
  String? _cachedProofValue;
  Uint8List? _cachedProofBytes;
  final Set<int> _pickedItemIndices = {}; // tracks checked-off grocery items

  // ── statuses treated as "cancelled" — helper should be redirected away
  static const _cancelledStatuses = {
    'cancelled', 'poster_cancelled', 'rejected', 'expired', 'deleted', 'removed',
  };
  // ── statuses treated as "verification pending" (proof submitted, waiting poster)
  static const _verifyPendingStatuses = {
    'completed', 'verify_pending',
  };
  // ── status after poster paid (both flows: new = payment_released, legacy = paid)
  static const _paymentReleasedStatuses = {
    'payment_released', 'paid',
  };
  // ── truly finished (helper already clicked Mark as Completed)
  static const _doneStatuses = {
    'verified', 'done', 'finished',
  };

  bool get _isVerifyPending =>
      _task != null && _verifyPendingStatuses.contains(_task!.status);
  bool get _isPaymentReleased =>
      _task != null && _paymentReleasedStatuses.contains(_task!.status);
  bool get _isDone =>
      _task != null && _doneStatuses.contains(_task!.status);

  bool _locationUpdatesStarted = false;
  bool _localReachedStore = false;
  bool _localPickedUp = false;
  bool _localReachedDelivery = false;
  bool _verifyingDeliveryOtp = false;
  final TextEditingController _deliveryOtpCtrl = TextEditingController();
  bool _verifyingStage1Otp = false;
  final TextEditingController _stage1OtpCtrl = TextEditingController();
  final TextEditingController _galleryLinkCtrl = TextEditingController();

  bool _isStoreOrder(Task t) => t.isStoreDeliveryOrder && t.storeOrderId != null;
  bool _isDeliveryFlow(Task t) => _isStoreOrder(t) || t.isDeliveryCategory;
  bool _hasReachedStore(Task t) =>
      _isStoreOrder(t) ? (t.isDeliveryReachedStore || _localReachedStore) : _localReachedStore;
  bool _hasPickedUp(Task t) =>
      _isStoreOrder(t) ? (t.isStoreOrderPickedUp || _localPickedUp) : _localPickedUp;
  bool _hasReachedDelivery(Task t) =>
      t.isDeliveryReachedLocation || _localReachedDelivery;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // Listen for real-time task cancellation notification
    _cancelSub = NotificationService.onTaskCancelled.stream.listen((data) {
      final cancelTaskId = data['task_id']?.toString() ?? '';
      if (cancelTaskId.isEmpty || cancelTaskId == widget.taskId) {
        final body = data['body']?.toString();
        _showCancelledDialog(body);
      }
    });
    _load();
    _connectOrderSocket();
    // Poll for status changes every 4 s so the helper is redirected
    // automatically if the poster cancels or payment is released.
    _pollTimer = Timer.periodic(
      const Duration(seconds: 4),
      (_) { if (mounted) _load(); },
    );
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
        if (mounted) _load();
      });
      socket.connect();
      _orderSocket = socket;
    } catch (_) {}
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Push an immediate fresh GPS fix whenever helper returns from Google Maps / background.
    if (state == AppLifecycleState.resumed &&
        _task != null &&
        !Task.isFreelancerCategory(_task!.category)) {
      _sendFreshGpsFix();
    }
  }

  Future<void> _load() async {
    if (!mounted || _cancelledDialogShown) return;
    if (_initialLoad) setState(() { _loading = true; });
    final provider = context.read<TaskProvider>();
    var task = await provider.getTaskDetail(widget.taskId, forceRefresh: true);

    // If first open and phone is still null, refresh accepted list and retry once.
    if (_initialLoad &&
        task != null &&
        (task.posterPhone == null || task.posterPhone!.trim().isEmpty)) {
      await provider.fetchMyTasks().catchError((_) {});
      if (mounted) {
        task = await provider.getTaskDetail(widget.taskId, forceRefresh: true) ??
            task;
      }
    }

    if (!mounted || _cancelledDialogShown) return;

    // If the poster cancelled (or task expired/rejected/not found), redirect immediately.
    final currentTask = task;
    if (currentTask == null || _cancelledStatuses.contains(currentTask.status)) {
      _pollTimer?.cancel();
      _showCancelledDialog();
      return;
    }

    _syncProofCache(currentTask.completionProof);

    final oldStatus = _prevStatus;
    setState(() {
      _task = currentTask;
      _prevStatus = currentTask.status;
      _loading = false;
      _initialLoad = false;
    });

    final status = currentTask.status;

    // Start live GPS sharing once task is loaded (non-Professional categories only).
    if (!_locationUpdatesStarted &&
        _task != null &&
        !Task.isFreelancerCategory(_task!.category)) {
      _locationUpdatesStarted = true;
      _startLocationUpdates();
    }

    // When status first transitions to payment_released, show earnings popup.
    if (_paymentReleasedStatuses.contains(status) &&
        !_paymentReleasedStatuses.contains(oldStatus) &&
        !_paymentPopupShown) {
      _paymentPopupShown = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _showPaymentReceivedDialog();
      });
    }
  }

  void _syncProofCache(String? rawProof) {
    final proof = rawProof?.trim();
    if (proof == _cachedProofValue) return;
    _cachedProofValue = proof;
    _cachedProofBytes = null;

    if (proof != null && proof.startsWith('data:')) {
      final comma = proof.indexOf(',');
      if (comma != -1) {
        try {
          _cachedProofBytes = base64Decode(proof.substring(comma + 1));
        } catch (_) {
          _cachedProofBytes = null;
        }
      }
    }
  }

  // ── Payment received popup with earnings breakdown ────────────────────────
  Future<void> _showPaymentReceivedDialog() async {
    if (!mounted || _task == null) return;
    final task = _task!;
    final isGroceryOrEscrow = task.isPrepaid ||
        task.orderType == 'store_delivery' ||
        Task.isGroceryOrShoppingCategory(task.category);
    final taskTotal = isGroceryOrEscrow ? task.budget : task.totalTaskValue;
    final commissionAmt = Task.commissionAmountFor(task.category, taskTotal);
    final helperEarning = taskTotal - commissionAmt;
    final commissionLabel = Task.commissionTierLabel(task.category, taskTotal);

    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        shape:
            RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        contentPadding:
            const EdgeInsets.fromLTRB(20, 16, 20, 0),
        titlePadding:
            const EdgeInsets.fromLTRB(20, 20, 20, 8),
        title: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: AppColors.success.withValues(alpha: 0.12),
                shape: BoxShape.circle,
              ),
              child: const Icon(Icons.payments_outlined,
                  color: AppColors.success, size: 26),
            ),
            const SizedBox(width: 12),
            const Expanded(
              child: Text('Payment Received!',
                  style:
                      TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
            ),
          ],
        ),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                isGroceryOrEscrow
                    ? 'Delivery OTP verified! Your delivery payout has been released from Workmate4u escrow. Here\'s the breakdown:'
                    : 'The task poster verified your work and released your payment. Here\'s the breakdown:',
                style: const TextStyle(
                    color: AppColors.gray, fontSize: 13, height: 1.5),
              ),
              const SizedBox(height: 16),
              // ── Earnings breakdown card ───────────────────────────────
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: const Color(0xFFF4F6F9),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Column(
                  children: [
                    _BreakdownRow(
                      label: 'Task Total',
                      value: '₹${taskTotal.toStringAsFixed(0)}',
                    ),
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 8),
                      child: Divider(height: 1),
                    ),
                    _BreakdownRow(
                      label: 'Platform Fee ($commissionLabel)',
                      value: '− ₹${commissionAmt.toStringAsFixed(0)}',
                      valueColor: AppColors.danger,
                    ),
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 8),
                      child: Divider(height: 1),
                    ),
                    _BreakdownRow(
                      label: 'You Receive',
                      value: '₹${helperEarning.toStringAsFixed(0)}',
                      bold: true,
                      valueColor: AppColors.success,
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              Text(
                isGroceryOrEscrow
                    ? '₹${helperEarning.toStringAsFixed(0)} has been credited after deducting the $commissionLabel platform fee. Tap "Mark as Completed" to finish.'
                    : (task.isPhotographyTwoStageEscrow
                        ? 'Both stages settled! Total net earned: ₹${helperEarning.toStringAsFixed(0)} ($commissionLabel platform fee). Tap "Mark as Completed" to finish.'
                        : '₹${helperEarning.toStringAsFixed(0)} will be credited to your wallet after you mark the task as completed.'),
                style: const TextStyle(
                    color: AppColors.gray, fontSize: 11, height: 1.4),
              ),
              const SizedBox(height: 16),
            ],
          ),
        ),
        actions: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
            child: SizedBox(
              width: double.infinity,
              child: ElevatedButton.icon(
                icon: const Icon(Icons.check_circle_outline, size: 18),
                label: const Text('Mark as Completed'),
                onPressed: () {
                  Navigator.of(ctx).pop();
                  _finalMarkComplete();
                },
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.success,
                  foregroundColor: Colors.white,
                  minimumSize: const Size(double.infinity, 46),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10)),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _showCancelledDialog([String? customMessage]) async {
    if (!mounted || _cancelledDialogShown) return;
    _cancelledDialogShown = true;
    _pollTimer?.cancel();
    _gpsHeartbeatTimer?.cancel();
    _locationSub?.cancel();

    try {
      context.read<TaskProvider>().clearTaskFromCache(widget.taskId);
    } catch (_) {}

    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        titlePadding: const EdgeInsets.fromLTRB(20, 20, 20, 8),
        contentPadding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
        title: const Row(
          children: [
            Icon(Icons.cancel_outlined, color: AppColors.danger, size: 26),
            SizedBox(width: 10),
            Expanded(
              child: Text(
                'Poster Cancelled Task',
                style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
              ),
            ),
          ],
        ),
        content: Text(
          customMessage ??
              'The task poster has cancelled this task. You have been released and can accept new tasks.',
          style: const TextStyle(fontSize: 14, color: AppColors.dark, height: 1.4),
        ),
        actions: [
          ElevatedButton(
            onPressed: () => Navigator.of(ctx).pop(),
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.primary,
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
            ),
            child: const Text('OK', style: TextStyle(fontWeight: FontWeight.w600)),
          ),
        ],
      ),
    );
    if (mounted) context.go('/home');
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _cancelSub?.cancel();
    _pollTimer?.cancel();
    _deliveryOtpCtrl.dispose();
    _stage1OtpCtrl.dispose();
    _galleryLinkCtrl.dispose();
    _gpsHeartbeatTimer?.cancel();
    _orderSocket?.dispose();
    _locationSub?.cancel();
    super.dispose();
  }

  Future<void> _pushHelperLatLng(
    double lat,
    double lng, {
    double? accuracy,
    double? heading,
    double? speed,
  }) async {
    if (!mounted) return;
    // Professional / Freelancer tasks are remote work-from-home tasks and
    // are strictly exempt from live GPS tracking.
    if (_task == null || Task.isFreelancerCategory(_task!.category)) {
      return;
    }
    if (_verifyPendingStatuses.contains(_task!.status) ||
        _paymentReleasedStatuses.contains(_task!.status) ||
        _doneStatuses.contains(_task!.status)) {
      return;
    }
    try {
      await ApiService.post('/tracking/update-location', body: {
        'taskId': int.tryParse(widget.taskId) ?? widget.taskId,
        'location': {
          'lat': lat,
          'lng': lng,
          if (accuracy != null) 'accuracy': accuracy,
          if (heading != null) 'heading': heading,
          if (speed != null) 'speed': speed,
        },
      });
    } catch (_) {}
  }

  Future<void> _sendFreshGpsFix() async {
    final pos = await LocationService.getAccuratePosition();
    if (pos != null) {
      await _pushHelperLatLng(
        pos.latitude,
        pos.longitude,
        accuracy: pos.accuracy,
        heading: pos.heading,
        speed: pos.speed,
      );
    }
  }

  void _startLocationUpdates() {
    // Immediate fresh GPS fix + 10-second heartbeat so poster always gets accurate GPS
    // even when helper is stationary at store/doorstep.
    _sendFreshGpsFix();
    _gpsHeartbeatTimer?.cancel();
    _gpsHeartbeatTimer = Timer.periodic(
      const Duration(seconds: 10),
      (_) {
        if (mounted) _sendFreshGpsFix();
      },
    );

    _locationSub = LocationService.getLocationStream().listen((position) async {
      await _pushHelperLatLng(
        position.latitude,
        position.longitude,
        accuracy: position.accuracy,
        heading: position.heading,
        speed: position.speed,
      );
    });
  }

  Future<void> _openNavigationTo(double? lat, double? lng, String? query, {bool isStorePickup = false}) async {
    Uri uri;
    final cleanQuery = query?.trim() ?? '';
    final hasValidQuery = cleanQuery.isNotEmpty &&
        cleanQuery != 'Store location' &&
        cleanQuery != 'Pickup location' &&
        cleanQuery != 'Delivery Location' &&
        cleanQuery != 'Local Area' &&
        cleanQuery != 'Selected Store';

    // If pickup coordinates mistakenly match drop coordinates (e.g. poster's home),
    // they are invalid for the store -> must use store address query!
    final bool coordsMatchDrop = _task != null &&
        _task!.dropLatitude != null &&
        _task!.dropLongitude != null &&
        lat != null &&
        lng != null &&
        (lat - _task!.dropLatitude!).abs() < 0.001 &&
        (lng - _task!.dropLongitude!).abs() < 0.001;

    if (coordsMatchDrop && hasValidQuery) {
      // Coords corrupted/identical to drop location -> navigate strictly to store address!
      uri = Uri.parse(
          'https://www.google.com/maps/dir/?api=1'
          '&destination=${Uri.encodeComponent(cleanQuery)}'
          '&travelmode=driving');
    } else if (isStorePickup && hasValidQuery) {
      // For grocery/store pickup: navigating by store name & address directs helper
      // directly to the named shop/supermarket on Google Maps instead of a residential house.
      uri = Uri.parse(
          'https://www.google.com/maps/dir/?api=1'
          '&destination=${Uri.encodeComponent(cleanQuery)}'
          '&travelmode=driving');
    } else if (lat != null && lng != null && lat != 0 && lng != 0 && !coordsMatchDrop) {
      uri = Uri.parse(
          'https://www.google.com/maps/dir/?api=1'
          '&destination=$lat,$lng'
          '&travelmode=driving');
    } else if (hasValidQuery) {
      uri = Uri.parse(
          'https://www.google.com/maps/dir/?api=1'
          '&destination=${Uri.encodeComponent(cleanQuery)}'
          '&travelmode=driving');
    } else {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Location coordinates/address not available yet')),
        );
      }
      return;
    }
    if (await canLaunchUrl(uri)) {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    } else if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not open maps')),
      );
    }
  }

  Future<void> _openNavigation() async {
    if (_task == null) return;
    final cleanAddr = _task!.address?.trim() ?? '';
    final hasValidAddr = cleanAddr.isNotEmpty &&
        cleanAddr != 'Local Area' &&
        cleanAddr != 'Task Location';

    final uri = (hasValidAddr)
        ? Uri.parse(
            'https://www.google.com/maps/dir/?api=1'
            '&destination=${Uri.encodeComponent(cleanAddr)}'
            '&travelmode=driving')
        : Uri.parse(
            'https://www.google.com/maps/dir/?api=1'
            '&destination=${_task!.latitude},${_task!.longitude}'
            '&travelmode=driving');
    if (await canLaunchUrl(uri)) {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    } else if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not open maps')),
      );
    }
  }

  Future<void> _callPoster() async {
    final phone = _task?.posterPhone;
    if (phone == null || phone.trim().isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Phone number not available for this poster.')),
        );
      }
      return;
    }
    final uri = Uri.parse('tel:${phone.trim()}');
    if (await canLaunchUrl(uri)) {
      await launchUrl(uri);
    } else if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not open dialler.')),
      );
    }
  }

  Future<void> _pickProof() async {
    final capturedPath =
        await Navigator.of(context, rootNavigator: true).push<String>(
      MaterialPageRoute(builder: (_) => const ProofCameraScreen()),
    );
    if (mounted && capturedPath != null && capturedPath.isNotEmpty) {
      setState(() => _proofPath = capturedPath);
    }
  }

  // ── Step 1: Helper submits proof for verification ─────────────────────────
  Future<void> _submitForVerification() async {
    if (_proofPath == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Please add a proof photo before submitting.'),
          backgroundColor: AppColors.warning,
        ),
      );
      return;
    }
    setState(() => _submitting = true);
    final ok = await context
        .read<TaskProvider>()
        .markCompleted(widget.taskId, proofPath: _proofPath);
    if (!mounted) return;
    setState(() => _submitting = false);
    if (ok) {
      setState(() {
        _proofSubmitted = true; // lock Phase 1 immediately, before network refresh
        _submittedProofPath = _proofPath; // keep local path for proof preview fallback
        _proofPath = null;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
              'Proof submitted! Poster will verify and release payment.'),
          backgroundColor: AppColors.success,
          duration: Duration(seconds: 4),
        ),
      );
      // Reload to reflect new status (completed / verify_pending)
      await _load();
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
              context.read<TaskProvider>().error ?? 'Failed to submit proof'),
          backgroundColor: AppColors.danger,
        ),
      );
    }
  }

  // ── Step 3: Helper confirms task after receiving payment ───────────────────
  Future<void> _finalMarkComplete() async {
    setState(() => _completing = true);
    final ok = await context
        .read<TaskProvider>()
        .finalMarkComplete(widget.taskId);
    if (!mounted) return;
    setState(() => _completing = false);
    if (ok) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Task completed! You can now accept a new task.'),
          backgroundColor: AppColors.success,
          duration: Duration(seconds: 4),
        ),
      );
      // Navigate to Browse so the helper can immediately find a new task.
      context.go('/browse');
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
              context.read<TaskProvider>().error ?? 'Failed to complete task'),
          backgroundColor: AppColors.danger,
        ),
      );
    }
  }

  Future<void> _verifyPhotographyStage1Otp(Task task) async {
    final otp = _stage1OtpCtrl.text.trim();
    if (otp.length != 4) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Please enter the 4-digit Stage-1 Shoot OTP from Poster.'),
          backgroundColor: AppColors.warning,
        ),
      );
      return;
    }
    setState(() => _verifyingStage1Otp = true);
    final res = await context
        .read<TaskProvider>()
        .verifyPhotographyStage1Otp(task.id, otp);
    if (!mounted) return;
    setState(() => _verifyingStage1Otp = false);
    if (res != null && res['success'] == true) {
      final net = res['stage1PartnerNet'];
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            net != null
                ? 'Stage-1 Shoot OTP verified! ₹$net (50% net) credited to your wallet.'
                : 'Stage-1 Shoot OTP verified! 50% payout credited.',
          ),
          backgroundColor: AppColors.success,
          duration: const Duration(seconds: 4),
        ),
      );
      await _load();
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            context.read<TaskProvider>().error ?? 'Invalid Stage-1 OTP',
          ),
          backgroundColor: AppColors.danger,
        ),
      );
    }
  }

  Future<void> _submitPhotographyGallery(Task task) async {
    if (!task.isStage1Released) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Verify Stage-1 Shoot OTP with the Poster first before submitting the gallery.'),
          backgroundColor: AppColors.warning,
        ),
      );
      return;
    }
    final link = _galleryLinkCtrl.text.trim();
    if (link.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Please paste the edited cloud gallery link (Google Drive / Dropbox / Photos).'),
          backgroundColor: AppColors.warning,
        ),
      );
      return;
    }
    setState(() => _submitting = true);
    final ok = await context.read<TaskProvider>().submitPhotographyGallery(
          task.id,
          galleryLink: link,
          proofPath: _proofPath,
        );
    if (!mounted) return;
    setState(() => _submitting = false);
    if (ok) {
      setState(() {
        _proofSubmitted = true;
        _submittedProofPath = _proofPath;
        _proofPath = null;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Edited gallery submitted! Waiting for Poster to release final 50%.'),
          backgroundColor: AppColors.success,
          duration: Duration(seconds: 4),
        ),
      );
      await _load();
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            context.read<TaskProvider>().error ?? 'Failed to submit gallery link',
          ),
          backgroundColor: AppColors.danger,
        ),
      );
    }
  }

  Future<void> _releaseTask() async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: const Row(
          children: [
            Icon(Icons.warning_amber_rounded, color: AppColors.warning, size: 24),
            SizedBox(width: 8),
            Text('Release Task?', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 18)),
          ],
        ),
        content: const Text(
          'Releasing a task without completing it may result in a 10% penalty deducted from your wallet.\n\n'
          'Releasing more than 3 tasks today will trigger an automatic 48-hour account suspension.',
          style: TextStyle(height: 1.45, color: AppColors.darkLight, fontSize: 13.5),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel', style: TextStyle(color: AppColors.gray, fontWeight: FontWeight.w600)),
          ),
          ElevatedButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.danger,
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
            ),
            child: const Text('Release Task', style: TextStyle(fontWeight: FontWeight.w700)),
          ),
        ],
      ),
    );
    if (confirm != true || !mounted) return;

    // Immediately stop polling timer and location stream to prevent background conflict
    _pollTimer?.cancel();
    _pollTimer = null;
    _locationSub?.cancel();
    _locationSub = null;

    setState(() => _abandoning = true);
    final provider = context.read<TaskProvider>();
    final taskTitle = _task?.title ?? 'Task #${widget.taskId}';
    final ok = await provider.abandonTask(widget.taskId);
    if (!mounted) return;
    setState(() => _abandoning = false);

    if (ok) {
      final res = provider.lastAbandonResult;
      final penalty = (res?['releasePenalty'] as num?)?.toDouble() ?? 0.0;
      final dailyCount = (res?['dailyReleaseCount'] as num?)?.toInt() ?? 0;
      final isSuspended = res?['suspended'] == true;
      final message = res?['message']?.toString();

      await TaskReleasedDialog.show(
        context: context,
        taskTitle: taskTitle,
        releasePenalty: penalty,
        dailyReleasesUsed: dailyCount,
        isSuspended: isSuspended,
        message: message,
        onHome: () {
          if (mounted) context.go('/home');
        },
      );

      if (mounted) {
        context.go('/home');
      }
    } else {
      // Re-enable polling timer and location if release failed
      _pollTimer = Timer.periodic(
        const Duration(seconds: 15),
        (_) { if (mounted) _load(); },
      );
      _startLocationUpdates();

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
              provider.error ?? 'Failed to release task'),
          backgroundColor: AppColors.danger,
        ),
      );
    }
  }

  Future<void> _markReachedStore(int storeOrderId) async {
    try {
      await PartnerApiService.markDeliveryReachedStore(storeOrderId);
      if (!mounted) return;
      setState(() => _localReachedStore = true);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Marked Reached Store! Pickup OTP & Delivery Address unlocked.'),
          backgroundColor: Color(0xFF2563EB),
        ),
      );
      _load();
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

  Future<void> _markOrderPickedUp(int storeOrderId) async {
    try {
      await PartnerApiService.markOrderPickedUp(storeOrderId);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Order Picked Up! Proceed to delivery address & upload proof.'),
          backgroundColor: Color(0xFF16A34A),
        ),
      );
      _load();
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

  Future<void> _markReachedDelivery(int taskId) async {
    try {
      await PartnerApiService.markReachedDeliveryLocation(taskId);
      if (!mounted) return;
      setState(() => _localReachedDelivery = true);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Marked Reached at Delivery Location! Upload proof photo & submit.'),
          backgroundColor: Color(0xFF2563EB),
        ),
      );
      _load();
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

  Future<void> _verifyDeliveryOtp(int taskId) async {
    final otp = _deliveryOtpCtrl.text.trim();
    if (otp.length != 4) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Please enter the 4-digit Delivery OTP from Poster.'),
          backgroundColor: AppColors.warning,
        ),
      );
      return;
    }
    setState(() => _verifyingDeliveryOtp = true);
    try {
      final res = await PartnerApiService.verifyDeliveryCompletionOtp(taskId, otp);
      if (!mounted) return;
      setState(() => _verifyingDeliveryOtp = false);
      final net = res['partnerNet'];
      final feePct = ((_task?.commissionRate ?? Task.groceryPlatformCommission) * 100).round();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(net != null
              ? 'Delivery Completed! ₹$net credited to your wallet ($feePct% fee deducted).'
              : 'Delivery Completed & Payout Settled!'),
          backgroundColor: const Color(0xFF16A34A),
        ),
      );
      _load();
    } catch (e) {
      if (!mounted) return;
      setState(() => _verifyingDeliveryOtp = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(e.toString().replaceFirst('Exception: ', '')),
          backgroundColor: AppColors.danger,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Scaffold(
        body: Center(child: CircularProgressIndicator()),
      );
    }

    if (_task == null) {
      return Scaffold(
        appBar: AppBar(title: const Text('Task In Progress')),
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.error_outline,
                  size: 56, color: AppColors.grayLight),
              const SizedBox(height: 12),
              const Text('Task not found',
                  style: TextStyle(color: AppColors.gray, fontSize: 15)),
              const SizedBox(height: 16),
              ElevatedButton.icon(
                onPressed: _load,
                icon: const Icon(Icons.refresh),
                label: const Text('Retry'),
              ),
            ],
          ),
        ),
      );
    }

    final task = _task!;
    final hasPhone = task.posterPhone != null && task.posterPhone!.trim().isNotEmpty;
    final busy = _submitting || _completing || _abandoning;

    final isActivePhase =
        !_isPaymentReleased && !_isVerifyPending && !_proofSubmitted && !_isDone;

    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      bottomNavigationBar: _isPaymentReleased
          ? Container(
              decoration: BoxDecoration(
                color: Colors.white,
                border: const Border(
                  top: BorderSide(color: Color(0xFFE2E8F0)),
                ),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.05),
                    blurRadius: 12,
                    offset: const Offset(0, -3),
                  ),
                ],
              ),
              child: SafeArea(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
                  child: GradientButton(
                    label: 'Mark as Completed',
                    loading: _completing,
                    icon: Icons.check_circle_outline,
                    onPressed: _completing ? () {} : _finalMarkComplete,
                  ),
                ),
              ),
            )
          : isActivePhase
              ? Container(
                  decoration: BoxDecoration(
                    color: Colors.white,
                    border: const Border(
                      top: BorderSide(color: Color(0xFFE2E8F0)),
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.05),
                        blurRadius: 12,
                        offset: const Offset(0, -3),
                      ),
                    ],
                  ),
                  child: SafeArea(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (_isDeliveryFlow(task)) ...[
                            if (!_hasReachedStore(task)) ...[
                              SizedBox(
                                width: double.infinity,
                                height: 48,
                                child: ElevatedButton.icon(
                                  onPressed: busy
                                      ? null
                                      : () {
                                          if (task.storeOrderId != null) {
                                            _markReachedStore(task.storeOrderId!);
                                          } else {
                                            setState(() => _localReachedStore = true);
                                          }
                                        },
                                  icon: const Icon(Icons.store_mall_directory_rounded, size: 19),
                                  label: const Text(
                                    'Reached to Store',
                                    style: TextStyle(
                                      fontSize: 15,
                                      fontWeight: FontWeight.w700,
                                      letterSpacing: 0.1,
                                    ),
                                  ),
                                  style: ElevatedButton.styleFrom(
                                    backgroundColor: const Color(0xFF2563EB),
                                    foregroundColor: Colors.white,
                                    elevation: 0,
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(24),
                                    ),
                                  ),
                                ),
                              ),
                            ] else if (_isStoreOrder(task) && !task.isStoreOtpVerified) ...[
                              Container(
                                width: double.infinity,
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 14, vertical: 10),
                                decoration: BoxDecoration(
                                  color: const Color(0xFFEFF6FF),
                                  borderRadius: BorderRadius.circular(14),
                                  border: Border.all(
                                    color: const Color(0xFF93C5FD),
                                    width: 1.2,
                                  ),
                                ),
                                child: Column(
                                  children: [
                                    Text(
                                      (task.storePickupOtp ?? '').isNotEmpty
                                          ? 'Pickup OTP: ${task.storePickupOtp}'
                                          : 'Pickup OTP Pending',
                                      style: const TextStyle(
                                        fontSize: 18,
                                        fontWeight: FontWeight.w900,
                                        letterSpacing: 2.0,
                                        color: Color(0xFF1D4ED8),
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    const Text(
                                      'Share this OTP with Store Partner for verification',
                                      textAlign: TextAlign.center,
                                      style: TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w600,
                                        color: Color(0xFF1E40AF),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ] else if (!_hasPickedUp(task)) ...[
                              SizedBox(
                                width: double.infinity,
                                height: 48,
                                child: ElevatedButton.icon(
                                  onPressed: busy
                                      ? null
                                      : () {
                                          if (task.storeOrderId != null) {
                                            _markOrderPickedUp(task.storeOrderId!);
                                          } else {
                                            setState(() => _localPickedUp = true);
                                          }
                                        },
                                  icon: const Icon(Icons.inventory_2_rounded, size: 19),
                                  label: const Text(
                                    'Order Picked Up',
                                    style: TextStyle(
                                      fontSize: 15,
                                      fontWeight: FontWeight.w700,
                                      letterSpacing: 0.1,
                                    ),
                                  ),
                                  style: ElevatedButton.styleFrom(
                                    backgroundColor: const Color(0xFF16A34A),
                                    foregroundColor: Colors.white,
                                    elevation: 0,
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(24),
                                    ),
                                  ),
                                ),
                              ),
                            ] else if (!_hasReachedDelivery(task)) ...[
                              SizedBox(
                                width: double.infinity,
                                height: 48,
                                child: ElevatedButton.icon(
                                  onPressed: busy
                                      ? null
                                      : () {
                                          final tid = int.tryParse(task.id);
                                          if (tid != null) {
                                            _markReachedDelivery(tid);
                                          } else {
                                            setState(() => _localReachedDelivery = true);
                                          }
                                        },
                                  icon: const Icon(Icons.location_on_rounded, size: 19),
                                  label: const Text(
                                    'Reached at Delivery Location',
                                    style: TextStyle(
                                      fontSize: 15,
                                      fontWeight: FontWeight.w700,
                                      letterSpacing: 0.1,
                                    ),
                                  ),
                                  style: ElevatedButton.styleFrom(
                                    backgroundColor: const Color(0xFF2563EB),
                                    foregroundColor: Colors.white,
                                    elevation: 0,
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(24),
                                    ),
                                  ),
                                ),
                              ),
                            ] else if (_proofPath == null) ...[
                              SizedBox(
                                width: double.infinity,
                                height: 48,
                                child: ElevatedButton.icon(
                                  onPressed: busy ? null : _pickProof,
                                  icon: const Icon(Icons.camera_alt_rounded,
                                      size: 19),
                                  label: const Text(
                                    'Capture Delivery Proof',
                                    style: TextStyle(
                                      fontSize: 15,
                                      fontWeight: FontWeight.w700,
                                      letterSpacing: 0.1,
                                    ),
                                  ),
                                  style: ElevatedButton.styleFrom(
                                    backgroundColor: const Color(0xFF0F766E),
                                    foregroundColor: Colors.white,
                                    elevation: 0,
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(24),
                                    ),
                                  ),
                                ),
                              ),
                            ] else ...[
                              SizedBox(
                                width: double.infinity,
                                height: 48,
                                child: ElevatedButton.icon(
                                  onPressed: busy ? null : _submitForVerification,
                                  icon: _submitting
                                      ? const SizedBox(
                                          width: 18,
                                          height: 18,
                                          child: CircularProgressIndicator(
                                            strokeWidth: 2.2,
                                            color: Colors.white,
                                          ),
                                        )
                                      : const Icon(Icons.check_circle_outline,
                                          size: 19),
                                  label: const Text(
                                    'Delivered',
                                    style: TextStyle(
                                      fontSize: 15,
                                      fontWeight: FontWeight.w700,
                                      letterSpacing: 0.1,
                                    ),
                                  ),
                                  style: ElevatedButton.styleFrom(
                                    backgroundColor: const Color(0xFF16A34A),
                                    foregroundColor: Colors.white,
                                    elevation: 0,
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(24),
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ] else ...[
                            SizedBox(
                              width: double.infinity,
                              height: 48,
                              child: ElevatedButton.icon(
                                onPressed: busy
                                    ? null
                                    : () {
                                        if (task.isPhotographyTwoStageEscrow) {
                                          _submitPhotographyGallery(task);
                                        } else {
                                          _submitForVerification();
                                        }
                                      },
                                icon: _submitting
                                    ? const SizedBox(
                                        width: 18,
                                        height: 18,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2.2,
                                          color: Colors.white,
                                        ),
                                      )
                                    : const Icon(Icons.verified_outlined,
                                        size: 19),
                                label: Text(
                                  task.isPhotographyTwoStageEscrow
                                      ? 'Submit Gallery for Stage-2 Release'
                                      : 'Submit for Verification',
                                  style: const TextStyle(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w700,
                                    letterSpacing: 0.1,
                                  ),
                                ),
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: const Color(0xFF3B43E6),
                                  foregroundColor: Colors.white,
                                  elevation: 0,
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(24),
                                  ),
                                ),
                              ),
                            ),
                          ],
                          const SizedBox(height: 8),
                          SizedBox(
                            width: double.infinity,
                            height: 44,
                            child: OutlinedButton.icon(
                              onPressed: busy ? null : _releaseTask,
                              icon: _abandoning
                                  ? const SizedBox(
                                      width: 16,
                                      height: 16,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                        color: Color(0xFFDC2626),
                                      ),
                                    )
                                  : const Icon(Icons.exit_to_app_outlined,
                                      size: 18),
                              label: const Text(
                                'Release Task',
                                style: TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              style: OutlinedButton.styleFrom(
                                foregroundColor: const Color(0xFFDC2626),
                                side: const BorderSide(
                                    color: Color(0xFFFCA5A5), width: 1.3),
                                backgroundColor: const Color(0xFFFEF2F2),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(24),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                )
              : null,
      appBar: AppBar(
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.white,
        elevation: 0,
        bottom: const PreferredSize(
          preferredSize: Size.fromHeight(1),
          child: Divider(height: 1, color: Color(0xFFE2E8F0)),
        ),
        title: const Text(
          'Task In Progress',
          style: TextStyle(
            fontWeight: FontWeight.w800,
            fontSize: 18,
            color: Color(0xFF0F172A),
          ),
        ),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_ios_new_rounded,
              color: Color(0xFF0F172A), size: 20),
          onPressed: () {
            if (GoRouter.of(context).canPop()) {
              context.pop();
            } else {
              context.go('/my-tasks');
            }
          },
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh_rounded, color: Color(0xFF0F172A)),
            tooltip: 'Refresh',
            onPressed: _load,
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: _load,
        child: SingleChildScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 28),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // ── Completed status banner (only shown when truly done) ──
              if (_isDone) ...[
                Container(
                  width: double.infinity,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                  decoration: BoxDecoration(
                    color: const Color(0xFFECFDF5),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: const Color(0xFFA7F3D0)),
                  ),
                  child: const Row(
                    children: [
                      Icon(Icons.check_circle_rounded,
                          color: Color(0xFF15803D), size: 22),
                      SizedBox(width: 10),
                      Text(
                        'Task Completed',
                        style: TextStyle(
                          color: Color(0xFF166534),
                          fontWeight: FontWeight.w800,
                          fontSize: 15,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
              ],

              // ── Enlarged Single-Row Task Poster Card (Top) ───────────
              Container(
                width: double.infinity,
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(color: const Color(0xFFE2E8F0), width: 1.2),
                  boxShadow: [
                    BoxShadow(
                      color: const Color(0xFF0F172A).withValues(alpha: 0.05),
                      blurRadius: 12,
                      offset: const Offset(0, 3),
                    ),
                  ],
                ),
                child: Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(2.5),
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: const Color(0xFFC7D2FE),
                          width: 2,
                        ),
                      ),
                      child: CircleAvatar(
                        radius: 26,
                        backgroundColor: const Color(0xFF5B4BDB),
                        backgroundImage: (task.posterAvatar != null &&
                                task.posterAvatar!.isNotEmpty)
                            ? NetworkImage(task.posterAvatar!)
                            : null,
                        onBackgroundImageError: (task.posterAvatar != null &&
                                task.posterAvatar!.isNotEmpty)
                            ? (_, __) {}
                            : null,
                        child: (task.posterAvatar == null ||
                                task.posterAvatar!.isEmpty)
                            ? Text(
                                (task.posterName.isNotEmpty &&
                                        task.posterName != 'Anonymous')
                                    ? task.posterName[0].toUpperCase()
                                    : '?',
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontWeight: FontWeight.w800,
                                  fontSize: 20,
                                ),
                              )
                            : null,
                      ),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            (task.posterName.isNotEmpty &&
                                    task.posterName != 'Anonymous')
                                ? task.posterName
                                : 'Task Poster',
                            style: const TextStyle(
                              fontWeight: FontWeight.w800,
                              fontSize: 17.5,
                              color: Color(0xFF0F172A),
                              letterSpacing: -0.2,
                            ),
                            overflow: TextOverflow.ellipsis,
                            maxLines: 1,
                          ),
                          const SizedBox(height: 4),
                          Row(
                            children: [
                              const Text(
                                'Task Poster',
                                style: TextStyle(
                                  color: Color(0xFF64748B),
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              if (task.posterRating > 0) ...[
                                const Text(
                                  '  •  ',
                                  style: TextStyle(
                                    color: Color(0xFF94A3B8),
                                    fontSize: 13,
                                  ),
                                ),
                                const Icon(Icons.star_rounded,
                                    size: 16, color: AppColors.warning),
                                const SizedBox(width: 2),
                                Text(
                                  task.posterRating.toStringAsFixed(1),
                                  style: const TextStyle(
                                    color: Color(0xFF334155),
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 10),
                    // Improved Call icon button
                    Tooltip(
                      message: hasPhone ? 'Call Poster' : 'Phone not available',
                      child: Material(
                        color: hasPhone
                            ? const Color(0xFF16A34A)
                            : const Color(0xFFE2E8F0),
                        borderRadius: BorderRadius.circular(14),
                        elevation: hasPhone ? 2 : 0,
                        shadowColor:
                            const Color(0xFF16A34A).withValues(alpha: 0.35),
                        child: InkWell(
                          onTap: _callPoster,
                          borderRadius: BorderRadius.circular(14),
                          child: SizedBox(
                            width: 48,
                            height: 48,
                            child: Icon(
                              Icons.phone_in_talk_rounded,
                              size: 23,
                              color: hasPhone
                                  ? Colors.white
                                  : const Color(0xFF94A3B8),
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    // Improved Message icon button
                    Tooltip(
                      message: 'Message Poster',
                      child: Material(
                        color: const Color(0xFF4F46E5),
                        borderRadius: BorderRadius.circular(14),
                        elevation: 2,
                        shadowColor:
                            const Color(0xFF4F46E5).withValues(alpha: 0.35),
                        child: InkWell(
                          onTap: () {
                            if (_task == null) return;
                            context.push(
                              '/chat/${_task!.id}',
                              extra: {
                                'taskId': _task!.id,
                                'taskTitle': _task!.title,
                                'otherName': _task!.posterName,
                                'otherRole': 'Task Poster',
                                'otherPhone': _task!.posterPhone,
                                'category': _task!.category,
                                'budget': _task!.budget,
                                'status': _task!.status,
                                'isPoster': false,
                              },
                            );
                          },
                          borderRadius: BorderRadius.circular(14),
                          child: const SizedBox(
                            width: 48,
                            height: 48,
                            child: Icon(
                              Icons.forum_rounded,
                              size: 22,
                              color: Colors.white,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),

              const SizedBox(height: 12),

              // ── Partner Order Type & Payout Strip (Store / Grocery / Shopping / Delivery)
              if (task.isDeliveryCategory || task.isStoreDeliveryOrder) ...[
                _buildDeliveryOrderSummaryStrip(task),
                const SizedBox(height: 10),
              ],

              // ── Concept A Connected Route Timeline Card ──────────────
              if (!_isVerifyPending && !_isDone)
                Builder(builder: (context) {
                  final isGrocery = Task.isGroceryOrShoppingCategory(task.category);
                  final pickupAddr = GroceryCatalog.unescapeHtml(
                    task.effectivePickupAddress.isNotEmpty
                        ? task.effectivePickupAddress
                        : (task.address ??
                            (isGrocery ? 'Store location' : 'Pickup location')),
                  );
                  final dropAddr = GroceryCatalog.unescapeHtml(
                    task.effectiveDropAddress ??
                        (isGrocery
                            ? 'Delivery location specified by poster'
                            : 'Drop location specified by poster'),
                  );

                  return Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: const Color(0xFFE2E8F0)),
                      boxShadow: [
                        BoxShadow(
                          color: const Color(0xFF0F172A).withValues(alpha: 0.03),
                          blurRadius: 8,
                          offset: const Offset(0, 2),
                        ),
                      ],
                    ),
                    child: task.isDeliveryCategory
                        ? Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              // STEP 1 • STORE / PICKUP
                              Row(
                                crossAxisAlignment: CrossAxisAlignment.center,
                                children: [
                                  Container(
                                    width: 34,
                                    height: 34,
                                    decoration: BoxDecoration(
                                      color: isGrocery
                                          ? const Color(0xFFDCFCE7)
                                          : const Color(0xFFE0E7FF),
                                      shape: BoxShape.circle,
                                    ),
                                    child: Icon(
                                      isGrocery
                                          ? Icons.storefront_rounded
                                          : Icons.my_location_rounded,
                                      size: 18,
                                      color: isGrocery
                                          ? const Color(0xFF15803D)
                                          : AppColors.primary,
                                    ),
                                  ),
                                  const SizedBox(width: 11),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          isGrocery
                                              ? 'STEP 1 • STORE'
                                              : 'STEP 1 • PICKUP',
                                          style: const TextStyle(
                                            fontSize: 10.5,
                                            fontWeight: FontWeight.w800,
                                            letterSpacing: 0.6,
                                            color: Color(0xFF64748B),
                                          ),
                                        ),
                                        const SizedBox(height: 2),
                                        Text(
                                          pickupAddr,
                                          style: const TextStyle(
                                            fontSize: 13.5,
                                            fontWeight: FontWeight.w700,
                                            color: Color(0xFF0F172A),
                                            height: 1.3,
                                          ),
                                          maxLines: 3,
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ],
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  _NavigatePillButton(
                                    bgColor: isGrocery
                                        ? const Color(0xFFDCFCE7)
                                        : const Color(0xFFE0E7FF),
                                    fgColor: isGrocery
                                        ? const Color(0xFF15803D)
                                        : AppColors.primary,
                                    onTap: () => _openNavigationTo(
                                      task.latitude,
                                      task.longitude,
                                      pickupAddr,
                                      isStorePickup: isGrocery,
                                    ),
                                  ),
                                ],
                              ),

                              if (!(_isDeliveryFlow(task) &&
                                  !_hasReachedStore(task))) ...[
                                // Vertical dotted connector + divider
                                Padding(
                                  padding:
                                      const EdgeInsets.symmetric(vertical: 6),
                                  child: Row(
                                    children: [
                                      const SizedBox(
                                        width: 34,
                                        child: Center(
                                          child: _DottedVerticalConnector(),
                                        ),
                                      ),
                                      const SizedBox(width: 11),
                                      const Expanded(
                                        child: Divider(
                                          height: 1,
                                          color: Color(0xFFF1F5F9),
                                          thickness: 1.2,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),

                                // STEP 2 • DELIVERY / DROP
                                Row(
                                  crossAxisAlignment: CrossAxisAlignment.center,
                                  children: [
                                    Container(
                                      width: 34,
                                      height: 34,
                                      decoration: const BoxDecoration(
                                        color: Color(0xFFFEE2E2),
                                        shape: BoxShape.circle,
                                      ),
                                      child: Icon(
                                        isGrocery
                                            ? Icons.location_on_rounded
                                            : Icons.flag_rounded,
                                        size: 18,
                                        color: const Color(0xFFDC2626),
                                      ),
                                    ),
                                    const SizedBox(width: 11),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            isGrocery
                                                ? 'STEP 2 • DELIVERY'
                                                : 'STEP 2 • DROP',
                                            style: const TextStyle(
                                              fontSize: 10.5,
                                              fontWeight: FontWeight.w800,
                                              letterSpacing: 0.6,
                                              color: Color(0xFF64748B),
                                            ),
                                          ),
                                          const SizedBox(height: 2),
                                          Text(
                                            dropAddr,
                                            style: const TextStyle(
                                              fontSize: 13.5,
                                              fontWeight: FontWeight.w700,
                                              color: Color(0xFF0F172A),
                                              height: 1.3,
                                            ),
                                            maxLines: 3,
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                        ],
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    _NavigatePillButton(
                                      bgColor: const Color(0xFFFEE2E2),
                                      fgColor: const Color(0xFFDC2626),
                                      onTap: () => _openNavigationTo(
                                        task.dropLatitude,
                                        task.dropLongitude,
                                        task.effectiveDropAddress != null
                                            ? GroceryCatalog.unescapeHtml(
                                                task.effectiveDropAddress!)
                                            : null,
                                      ),
                                    ),
                                  ],
                                ),
                              ] else ...[
                                const SizedBox(height: 10),
                                Container(
                                  width: double.infinity,
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 12, vertical: 8),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFFF8FAFC),
                                    borderRadius: BorderRadius.circular(10),
                                    border: Border.all(
                                        color: const Color(0xFFE2E8F0)),
                                  ),
                                  child: const Text(
                                    'Delivery address unlocks after you tap "Reached to Store"',
                                    style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w600,
                                      color: Color(0xFF64748B),
                                    ),
                                  ),
                                ),
                              ],
                            ],
                          )
                        : (Task.isFreelancerCategory(task.category) ||
                                (task.latitude == 0 && task.longitude == 0))
                            ? const Row(
                                children: [
                                  Icon(Icons.public_rounded,
                                      color: AppColors.primary, size: 19),
                                  SizedBox(width: 10),
                                  Expanded(
                                    child: Text(
                                      'Remote / Online Service — No physical location needed',
                                      style: TextStyle(
                                        color: Color(0xFF475569),
                                        fontSize: 13.5,
                                        fontWeight: FontWeight.w600,
                                        height: 1.35,
                                      ),
                                    ),
                                  ),
                                ],
                              )
                            : Row(
                                children: [
                                  Container(
                                    width: 34,
                                    height: 34,
                                    decoration: const BoxDecoration(
                                      color: Color(0xFFE0E7FF),
                                      shape: BoxShape.circle,
                                    ),
                                    child: const Icon(
                                      Icons.location_on_rounded,
                                      size: 18,
                                      color: AppColors.primary,
                                    ),
                                  ),
                                  const SizedBox(width: 11),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        const Text(
                                          'TASK LOCATION',
                                          style: TextStyle(
                                            fontSize: 10.5,
                                            fontWeight: FontWeight.w800,
                                            letterSpacing: 0.6,
                                            color: Color(0xFF64748B),
                                          ),
                                        ),
                                        const SizedBox(height: 2),
                                        Text(
                                          (task.address != null &&
                                                  task.address!.isNotEmpty)
                                              ? GroceryCatalog.unescapeHtml(
                                                  task.address!)
                                              : 'Pinned task location',
                                          style: const TextStyle(
                                            fontSize: 13.5,
                                            fontWeight: FontWeight.w700,
                                            color: Color(0xFF0F172A),
                                            height: 1.3,
                                          ),
                                          maxLines: 3,
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ],
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  _NavigatePillButton(
                                    bgColor: const Color(0xFFE0E7FF),
                                    fgColor: AppColors.primary,
                                    onTap: _openNavigation,
                                  ),
                                ],
                              ),
                  );
                }),

              if (!_isVerifyPending && !_isDone) const SizedBox(height: 12),

              if (task.isStoreDeliveryOrder && task.storeOrderId != null)
                ...[
                  _buildStoreOrderDeliveryCard(task),
                  const SizedBox(height: 12),
                ],

              // ── Concept A Interactive Grocery / Shopping Items Card ─────────
              if (Task.isGroceryOrShoppingCategory(task.category) &&
                  !(task.isStoreDeliveryOrder && task.storeOrderId != null))
                Builder(builder: (context) {
                  final groceryItems = (task.groceryItems != null &&
                          task.groceryItems!.isNotEmpty)
                      ? task.groceryItems!
                      : GroceryCatalog.parseGroceryItems(
                          null, task.description);
                  if (groceryItems.isEmpty) return const SizedBox.shrink();
                  final isShoppingOnly =
                      Task.normalizeCategoryKey(task.category) == 'shopping';
                  final pickedCount = _pickedItemIndices
                      .where((i) => i >= 0 && i < groceryItems.length)
                      .length;
                  final allPicked = pickedCount == groceryItems.length;

                  return Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: const Color(0xFFE2E8F0)),
                      boxShadow: [
                        BoxShadow(
                          color: const Color(0xFF0F172A).withValues(alpha: 0.03),
                          blurRadius: 8,
                          offset: const Offset(0, 2),
                        ),
                      ],
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            const Icon(Icons.shopping_bag_outlined,
                                size: 20, color: Color(0xFF0F172A)),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                isShoppingOnly ? 'Shopping Items' : 'Grocery Items',
                                style: const TextStyle(
                                  fontWeight: FontWeight.w800,
                                  fontSize: 16,
                                  color: Color(0xFF0F172A),
                                  letterSpacing: -0.2,
                                ),
                              ),
                            ),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 10, vertical: 4),
                              decoration: BoxDecoration(
                                color: allPicked
                                    ? const Color(0xFFDCFCE7)
                                    : const Color(0xFFF1F5F9),
                                borderRadius: BorderRadius.circular(12),
                              ),
                              child: Text(
                                '$pickedCount/${groceryItems.length} Picked',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                  color: allPicked
                                      ? const Color(0xFF15803D)
                                      : const Color(0xFF475569),
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        _InProgressGroceryItemsList(
                          items: groceryItems,
                          pickedIndices: _pickedItemIndices,
                          onTogglePicked: (idx) {
                            setState(() {
                              if (_pickedItemIndices.contains(idx)) {
                                _pickedItemIndices.remove(idx);
                              } else {
                                _pickedItemIndices.add(idx);
                              }
                            });
                          },
                        ),
                      ],
                    ),
                  );
                })
              else
                // ── Task Overview (non-grocery tasks) ────────────────────
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _SectionCard(
                      title: 'Task Summary',
                      icon: Icons.fact_check_outlined,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          _DetailRow('Category', TaskCategory.labelFor(task.category)),
                          const Divider(height: 14),
                          _DetailRow(
                              'Earning', '₹${task.partnerNetPayout.toStringAsFixed(0)}'),
                          if (Task.isPhotographyCategory(task.category)) ...[
                            const Divider(height: 14),
                            _DetailRow(
                              'Platform Commission',
                              Task.commissionTierLabel(task.category, task.totalTaskValue),
                            ),
                          ],
                          const Divider(height: 14),
                          _DetailRow('Status', task.statusLabel),
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),
                    TaskStructuredInfoCard(task: task),
                  ],
                ),

              const SizedBox(height: 14),

              // ═══════════════════════════════════════════════════════════
              // PHASE-BASED ACTION / PROOF AREA
              // ═══════════════════════════════════════════════════════════

              // ── Phase 3: Payment released → Helper clicks Mark Completed
              if (_isPaymentReleased) ...[
                _buildPaymentReleasedBanner(),
              ]

              // ── Phase 2: Waiting for poster to verify ─────────────────
              else if (_isVerifyPending || _proofSubmitted) ...[
                _buildWaitingBanner(task),
              ]

              // ── Phase 1: Actively working → Photography 2-Stage or Proof Dropzone ─
              else if (!_isDone &&
                  !_proofSubmitted &&
                  !(_isDeliveryFlow(task) && !_hasReachedDelivery(task))) ...[
                if (task.isPhotographyTwoStageEscrow) ...[
                  _buildPhotographyTwoStageMilestonesCard(task, busy),
                  const SizedBox(height: 10),
                ],
                if (_proofPath != null) ...[
                  _buildProofFrame(
                    child: _proofPath!.startsWith('http')
                        ? Image.network(
                            _proofPath!,
                            width: double.infinity,
                            height: double.infinity,
                            fit: BoxFit.contain,
                            gaplessPlayback: true,
                            errorBuilder: (_, __, ___) => _proofErrorWidget(),
                          )
                        : Image.file(
                            File(_proofPath!),
                            width: double.infinity,
                            height: double.infinity,
                            fit: BoxFit.contain,
                            gaplessPlayback: true,
                            errorBuilder: (_, __, ___) => _proofErrorWidget(),
                          ),
                  ),
                  const SizedBox(height: 8),
                  SizedBox(
                    width: double.infinity,
                    child: OutlinedButton.icon(
                      onPressed: busy ? null : _pickProof,
                      icon: const Icon(Icons.photo_camera_outlined, size: 18),
                      label: const Text('Retake Proof Photo'),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: const Color(0xFF3B43E6),
                        side: const BorderSide(color: Color(0xFFC7D2FE)),
                        minimumSize: const Size(double.infinity, 42),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                    ),
                  ),
                ] else ...[
                  InkWell(
                    onTap: busy ? null : _pickProof,
                    borderRadius: BorderRadius.circular(14),
                    child: _DashedBorderBox(
                      borderRadius: 14,
                      color: const Color(0xFF94A3B8),
                      child: Container(
                        width: double.infinity,
                        padding: const EdgeInsets.symmetric(
                            horizontal: 14, vertical: 16),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: Row(
                          children: [
                            Container(
                              width: 42,
                              height: 42,
                              decoration: BoxDecoration(
                                color: const Color(0xFFEEF2FF),
                                borderRadius: BorderRadius.circular(11),
                              ),
                              child: const Icon(
                                Icons.photo_camera_outlined,
                                size: 22,
                                color: Color(0xFF3B43E6),
                              ),
                            ),
                            const SizedBox(width: 12),
                            const Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'Capture Proof Photo',
                                    style: TextStyle(
                                      fontWeight: FontWeight.w700,
                                      fontSize: 14,
                                      color: Color(0xFF0F172A),
                                    ),
                                  ),
                                  SizedBox(height: 2),
                                  Text(
                                    'Tap to open camera and take a photo',
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: Color(0xFF64748B),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ],
            ],
          ),
        ),
      ),
    );
  }

  // ── Banner shown while waiting for poster to verify ───────────────────────
  List<Map<String, dynamic>> _parseStoreOrderItems(dynamic raw) {
    if (raw == null) return [];
    dynamic data = raw;
    if (raw is String && raw.trim().isNotEmpty) {
      try {
        data = jsonDecode(raw);
      } catch (_) {
        return [];
      }
    }
    if (data is List) {
      return data
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
    }
    return [];
  }

  String _effectiveDeliveryOtp(Task task) {
    return (task.storePickupOtp ?? '').trim();
  }

  Widget _buildDeliveryOrderSummaryStrip(Task task) {
    final bool isStore = task.isStoreDeliveryOrder && task.storeOrderId != null;
    final String catKey = Task.normalizeCategoryKey(task.category);
    final String badgeLabel = isStore
        ? 'Store Partner Order'
        : catKey == 'grocery'
            ? 'Grocery Delivery'
            : catKey == 'shopping'
                ? 'Shopping Delivery'
                : 'Express Delivery';
    final IconData badgeIcon = isStore
        ? Icons.storefront_rounded
        : catKey == 'grocery'
            ? Icons.local_grocery_store_rounded
            : catKey == 'shopping'
                ? Icons.shopping_bag_rounded
                : Icons.local_shipping_rounded;
    final Color accent = isStore
        ? const Color(0xFF15803D)
        : catKey == 'grocery' || catKey == 'shopping'
            ? const Color(0xFF0F766E)
            : const Color(0xFF2563EB);
    final Color bgTint = isStore
        ? const Color(0xFFDCFCE7)
        : catKey == 'grocery' || catKey == 'shopping'
            ? const Color(0xFFCCFBF1)
            : const Color(0xFFDBEAFE);

    final bool reached = _hasReachedStore(task);
    final bool pickedUp = _hasPickedUp(task);
    final bool otpVerified = isStore ? task.isStoreOtpVerified : pickedUp;
    final bool delivered = _isVerifyPending || _isDone;
    final String otp = _effectiveDeliveryOtp(task);

    Widget stepPill(String numLabel, String title,
        {required bool done, required bool active}) {
      return Expanded(
        child: Column(
          children: [
            Container(
              width: 26,
              height: 26,
              decoration: BoxDecoration(
                color: done
                    ? const Color(0xFF16A34A)
                    : active
                        ? const Color(0xFF3B43E6)
                        : const Color(0xFFE2E8F0),
                shape: BoxShape.circle,
              ),
              child: Center(
                child: done
                    ? const Icon(Icons.check_rounded,
                        size: 15, color: Colors.white)
                    : Text(
                        numLabel,
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w800,
                          color:
                              active ? Colors.white : const Color(0xFF64748B),
                        ),
                      ),
              ),
            ),
            const SizedBox(height: 4),
            Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 10.5,
                fontWeight: active || done ? FontWeight.w800 : FontWeight.w600,
                color: done
                    ? const Color(0xFF15803D)
                    : active
                        ? const Color(0xFF3B43E6)
                        : const Color(0xFF64748B),
              ),
            ),
          ],
        ),
      );
    }

    return Column(
      children: [
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: const Color(0xFFE2E8F0)),
            boxShadow: [
              BoxShadow(
                color: const Color(0xFF0F172A).withValues(alpha: 0.03),
                blurRadius: 8,
                offset: const Offset(0, 2),
              ),
            ],
          ),
          child: Column(
            children: [
              Row(
                children: [
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                    decoration: BoxDecoration(
                      color: bgTint,
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(badgeIcon, size: 14, color: accent),
                        const SizedBox(width: 5),
                        Text(
                          badgeLabel,
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w800,
                            color: accent,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    decoration: BoxDecoration(
                      color: const Color(0xFFF1F5F9),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      isStore ? 'Order #${task.storeOrderId}' : 'Task #${task.id}',
                      style: const TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: Color(0xFF475569),
                      ),
                    ),
                  ),
                  const Spacer(),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Text(
                        '₹${task.partnerNetPayout.toStringAsFixed(0)}',
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w900,
                          color: Color(0xFF15803D),
                        ),
                      ),
                      const Text(
                        'Your Payout',
                        style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w600,
                          color: Color(0xFF64748B),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 12),
              const Divider(height: 1, color: Color(0xFFF1F5F9)),
              const SizedBox(height: 12),
              Row(
                children: [
                  stepPill('1', 'At Store',
                      done: reached, active: !reached),
                  stepPill('2', 'OTP',
                      done: otpVerified && reached,
                      active: reached && !otpVerified),
                  stepPill('3', 'Picked Up',
                      done: pickedUp, active: reached && otpVerified && !pickedUp),
                  stepPill('4', 'Delivered',
                      done: delivered, active: pickedUp && !delivered),
                ],
              ),
            ],
          ),
        ),
        if (!delivered) ...[
          const SizedBox(height: 10),
          if (!reached)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
              decoration: BoxDecoration(
                color: const Color(0xFFFFFBEB),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: const Color(0xFFFDE68A)),
              ),
              child: const Row(
                children: [
                  Icon(Icons.lock_outline_rounded,
                      size: 18, color: Color(0xFFB45309)),
                  SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'Pickup OTP & Delivery Address unlock after you reach the store and tap "Reached to Store"',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: Color(0xFF92400E),
                      ),
                    ),
                  ),
                ],
              ),
            )
          else
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  colors: pickedUp || (isStore && otpVerified)
                      ? [const Color(0xFFDCFCE7), const Color(0xFFF0FDF4)]
                      : [const Color(0xFFEFF6FF), const Color(0xFFEEF2FF)],
                ),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(
                  color: pickedUp || (isStore && otpVerified)
                      ? const Color(0xFF16A34A)
                      : const Color(0xFF3B43E6),
                  width: 1.4,
                ),
              ),
              child: Row(
                children: [
                  Container(
                    width: 42,
                    height: 42,
                    decoration: BoxDecoration(
                      color: pickedUp || (isStore && otpVerified)
                          ? const Color(0xFF16A34A)
                          : const Color(0xFF3B43E6),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Icon(
                      pickedUp || (isStore && otpVerified)
                          ? Icons.verified_rounded
                          : Icons.pin_rounded,
                      color: Colors.white,
                      size: 22,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          otp.isEmpty
                              ? 'Pickup OTP: Loading...'
                              : pickedUp
                                  ? 'Order Picked Up • OTP $otp ✓'
                                  : (isStore && otpVerified)
                                      ? 'OTP $otp Verified ✓'
                                      : 'Pickup OTP: ${otp.split('').join(' ')}',
                          style: TextStyle(
                            fontSize: pickedUp ? 14.5 : 18,
                            fontWeight: FontWeight.w900,
                            letterSpacing: pickedUp ? 0.2 : 1.0,
                            color: pickedUp || (isStore && otpVerified)
                                ? const Color(0xFF15803D)
                                : const Color(0xFF1E3A8A),
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          otp.isEmpty
                              ? 'Tap refresh icon at top-right if OTP does not appear'
                              : pickedUp
                                  ? 'Navigate to delivery address & upload proof photo'
                                  : (isStore && otpVerified)
                                      ? 'Tap "Order Picked Up" below to start delivery'
                                      : 'Share this 4-digit OTP with Store Partner',
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                            color: pickedUp || (isStore && otpVerified)
                                ? const Color(0xFF166534)
                                : const Color(0xFF3730A3),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
        ],
      ],
    );
  }

  Widget _buildStoreOrderDeliveryCard(Task task) {
    final storeName = task.storeOrderName ?? 'Partner Store';
    final storeAddr = (task.storeOrderAddress ?? '').trim().isNotEmpty
        ? task.storeOrderAddress!.trim()
        : (task.pickupAddress ?? '');
    final storePhone = (task.storeOrderPhone ?? '').trim();
    final otp = (task.storePickupOtp ?? '').trim();
    final isPacked = task.isStoreOrderPacked;
    final isReachedStore = task.isDeliveryReachedStore;
    final isOtpVerified = task.isStoreOtpVerified;
    final isPickedUp = task.isStoreOrderPickedUp;
    final isDone = _isDone;
    final items = _parseStoreOrderItems(task.storeItemsJson);
    final itemsTotal = task.storeItemsTotal ?? 0.0;

    final statusLabel = isDone
        ? 'Delivered'
        : isPickedUp
            ? 'Order Picked Up • Out for Delivery'
            : isOtpVerified
                ? 'OTP Verified • Tap Order Picked Up'
                : isReachedStore
                    ? 'At Store • Share Pickup OTP'
                    : isPacked
                        ? 'Packed • Head to Store'
                        : 'Accepted • Packing';

    final statusColor = (isPickedUp || isOtpVerified || isDone)
        ? const Color(0xFF15803D)
        : const Color(0xFF1D4ED8);
    final statusBg = (isPickedUp || isOtpVerified || isDone)
        ? const Color(0xFFDCFCE7)
        : const Color(0xFFDBEAFE);

    Widget stepRow(String title, String sub, {required bool done, bool active = false}) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Row(
          children: [
            Container(
              width: 22,
              height: 22,
              decoration: BoxDecoration(
                color: done
                    ? const Color(0xFF16A34A)
                    : active
                        ? const Color(0xFF2563EB)
                        : const Color(0xFFE2E8F0),
                shape: BoxShape.circle,
              ),
              child: Icon(
                done ? Icons.check_rounded : Icons.circle,
                size: done ? 14 : 8,
                color: done || active ? Colors.white : const Color(0xFF94A3B8),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w800,
                      color: done || active
                          ? const Color(0xFF0F172A)
                          : const Color(0xFF64748B),
                    ),
                  ),
                  Text(
                    sub,
                    style: const TextStyle(
                      fontSize: 11.5,
                      color: Color(0xFF64748B),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      );
    }

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: const Color(0xFFE2E8F0), width: 1.2),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFF0F172A).withValues(alpha: 0.04),
            blurRadius: 10,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      storeName,
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w900,
                        color: Color(0xFF0F172A),
                      ),
                    ),
                    if (storeAddr.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(
                        storeAddr,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 12,
                          color: Color(0xFF64748B),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              if (storePhone.isNotEmpty)
                IconButton(
                  tooltip: 'Call Store',
                  onPressed: () async {
                    final uri = Uri.parse('tel:$storePhone');
                    if (await canLaunchUrl(uri)) await launchUrl(uri);
                  },
                  icon: const Icon(Icons.call_rounded, color: Color(0xFF16A34A)),
                ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                decoration: BoxDecoration(
                  color: statusBg,
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Text(
                  statusLabel,
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w800,
                    color: statusColor,
                  ),
                ),
              ),
              const Spacer(),
              Text(
                'Order #${task.storeOrderId}',
                style: const TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  color: Color(0xFF64748B),
                ),
              ),
            ],
          ),
          if (!isPickedUp && isReachedStore && otp.isNotEmpty) ...[
            const SizedBox(height: 12),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 16),
              decoration: BoxDecoration(
                color: isOtpVerified
                    ? const Color(0xFFDCFCE7)
                    : const Color(0xFFEFF6FF),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: isOtpVerified
                      ? const Color(0xFF16A34A)
                      : const Color(0xFF3B82F6),
                  width: 1.4,
                ),
              ),
              child: Column(
                children: [
                  Text(
                    isOtpVerified ? 'OTP Verified ✓' : 'Pickup OTP: $otp',
                    style: TextStyle(
                      fontWeight: FontWeight.w900,
                      fontSize: 22,
                      color: isOtpVerified
                          ? const Color(0xFF15803D)
                          : const Color(0xFF0F172A),
                      letterSpacing: 1.2,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    isOtpVerified
                        ? 'Store Partner verified OTP • Tap "Order Picked Up" below'
                        : 'Share this 4-digit OTP with Store Partner to verify order',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: isOtpVerified
                          ? const Color(0xFF15803D)
                          : const Color(0xFF475569),
                    ),
                  ),
                ],
              ),
            ),
          ] else if (!isPickedUp && !isReachedStore) ...[
            const SizedBox(height: 10),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 12),
              decoration: BoxDecoration(
                color: const Color(0xFFF8FAFC),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: const Color(0xFFE2E8F0)),
              ),
              child: const Text(
                'Tap "Reached to Store" at the shop to reveal Pickup OTP & Delivery Address',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: Color(0xFF475569),
                ),
              ),
            ),
          ],
          const SizedBox(height: 14),
          stepRow(
            '1. Reached to Store',
            isReachedStore
                ? 'Arrived at $storeName'
                : 'Navigate to $storeName & tap Reached to Store',
            done: isReachedStore || isPickedUp || isDone,
            active: !isReachedStore && !isPickedUp && !isDone,
          ),
          stepRow(
            '2. Share Pickup OTP',
            isOtpVerified
                ? 'OTP verified by Store Partner ✓'
                : isReachedStore
                    ? 'Show Pickup OTP $otp to Store Partner'
                    : 'Unlocks after Reached to Store',
            done: isOtpVerified || isPickedUp || isDone,
            active: isReachedStore && !isOtpVerified,
          ),
          stepRow(
            '3. Order Picked Up',
            isPickedUp
                ? 'Collected from store — head to delivery address'
                : isOtpVerified
                    ? 'Tap "Order Picked Up" below'
                    : 'Waiting for OTP verification',
            done: isPickedUp || isDone,
            active: isOtpVerified && !isPickedUp,
          ),
          stepRow(
            '4. Delivered to Customer',
            'Upload delivery proof photo & tap Delivered',
            done: isDone,
            active: isPickedUp && !isDone,
          ),
          if (items.isNotEmpty) ...[
            const Divider(height: 18, color: Color(0xFFE2E8F0)),
            const Text(
              'Order Items',
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w800,
                color: Color(0xFF0F172A),
              ),
            ),
            const SizedBox(height: 6),
            ...items.map((it) {
              final qty = it['quantity'] ?? it['qty'] ?? 1;
              final name = (it['name'] ?? 'Item').toString();
              final unit = (it['unit'] ?? '').toString();
              final price = (it['lineTotal'] ?? it['price'] ?? 0).toString();
              return Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        '${qty}x $name${unit.isNotEmpty ? " ($unit)" : ""}',
                        style: const TextStyle(
                          fontSize: 12.5,
                          color: Color(0xFF334155),
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    Text(
                      '₹$price',
                      style: const TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                        color: Color(0xFF0F172A),
                      ),
                    ),
                  ],
                ),
              );
            }),
            if (itemsTotal > 0) ...[
              const SizedBox(height: 4),
              Row(
                children: [
                  const Text(
                    'Items Subtotal (Prepaid)',
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                      color: Color(0xFF64748B),
                    ),
                  ),
                  const Spacer(),
                  Text(
                    '₹${itemsTotal.toStringAsFixed(0)}',
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w900,
                      color: Color(0xFF0F172A),
                    ),
                  ),
                ],
              ),
            ],
          ],
        ],
      ),
    );
  }

  Widget _buildPhotographyTwoStageMilestonesCard(Task task, bool busy) {
    final totalNet = task.partnerNetPayout;
    final stage1Net = task.stage1PartnerNet ?? (totalNet * 0.5);
    final stage2Net = (totalNet - stage1Net).clamp(0.0, totalNet);
    final s1Done = task.isStage1Released;
    final commTier = Task.commissionTierLabel(task.category, task.totalTaskValue);

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: s1Done ? const Color(0xFF86EFAC) : const Color(0xFFC7D2FE),
          width: 1.3,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(7),
                decoration: BoxDecoration(
                  color: const Color(0xFFEEF2FF),
                  borderRadius: BorderRadius.circular(9),
                ),
                child: const Icon(Icons.camera_alt_rounded,
                    size: 17, color: Color(0xFF4F46E5)),
              ),
              const SizedBox(width: 8),
              const Expanded(
                child: Text(
                  '2-Stage Photography Escrow',
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w800,
                    color: Color(0xFF0F172A),
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: const Color(0xFFF1F5F9),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Text(
                  'Fee: $commTier',
                  style: const TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w700,
                    color: Color(0xFF334155),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),

          // Milestone 1: On-Site Shoot OTP (50%)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: s1Done
                  ? const Color(0xFFF0FDF4)
                  : const Color(0xFFF8FAFC),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: s1Done
                    ? const Color(0xFF4ADE80)
                    : const Color(0xFFE2E8F0),
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      s1Done
                          ? Icons.check_circle_rounded
                          : Icons.looks_one_rounded,
                      size: 17,
                      color: s1Done
                          ? const Color(0xFF16A34A)
                          : const Color(0xFF4F46E5),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        'Stage 1: On-Site Shoot (₹${stage1Net.toStringAsFixed(0)} net)',
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w800,
                          color: Color(0xFF0F172A),
                        ),
                      ),
                    ),
                    if (s1Done)
                      const Text(
                        'PAID ✓',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w900,
                          color: Color(0xFF16A34A),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 5),
                if (s1Done)
                  Text(
                    '₹${stage1Net.toStringAsFixed(0)} credited to your wallet. Now edit and deliver the cloud gallery link below for Stage 2.',
                    style: const TextStyle(
                      fontSize: 11.5,
                      color: Color(0xFF166534),
                      height: 1.35,
                    ),
                  )
                else ...[
                  const Text(
                    'After wrapping the on-site shoot, ask Poster for the 4-digit Shoot OTP to unlock your first 50% payout.',
                    style: TextStyle(
                      fontSize: 11.5,
                      color: Color(0xFF475569),
                      height: 1.35,
                    ),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _stage1OtpCtrl,
                          keyboardType: TextInputType.number,
                          maxLength: 4,
                          decoration: InputDecoration(
                            counterText: '',
                            hintText: '4-digit Shoot OTP',
                            isDense: true,
                            contentPadding: const EdgeInsets.symmetric(
                                horizontal: 12, vertical: 10),
                            filled: true,
                            fillColor: Colors.white,
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(10),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      ElevatedButton(
                        onPressed: (_verifyingStage1Otp || busy)
                            ? null
                            : () => _verifyPhotographyStage1Otp(task),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFF4F46E5),
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(
                              horizontal: 14, vertical: 11),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10),
                          ),
                        ),
                        child: _verifyingStage1Otp
                            ? const SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: Colors.white,
                                ),
                              )
                            : const Text(
                                'Claim 50%',
                                style: TextStyle(
                                    fontWeight: FontWeight.w700, fontSize: 13),
                              ),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),

          const SizedBox(height: 10),

          // Milestone 2: Edited Gallery Delivery (Remaining 50%)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: s1Done
                  ? const Color(0xFFF0F9FF)
                  : const Color(0xFFF8FAFC),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: s1Done
                    ? const Color(0xFFBAE6FD)
                    : const Color(0xFFE2E8F0),
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      Icons.looks_two_rounded,
                      size: 17,
                      color: s1Done
                          ? const Color(0xFF0284C7)
                          : const Color(0xFF94A3B8),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        'Stage 2: Edited Gallery Link (₹${stage2Net.toStringAsFixed(0)} net)',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w800,
                          color: s1Done
                              ? const Color(0xFF0C4A6E)
                              : const Color(0xFF64748B),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  s1Done
                      ? 'Paste your Google Drive / Dropbox / Cloud Gallery link below (+ optional preview photo) to claim remaining 50%.'
                      : 'Complete Stage 1 OTP above to unlock gallery delivery & Stage 2 payout.',
                  style: TextStyle(
                    fontSize: 11.5,
                    color: s1Done
                        ? const Color(0xFF075985)
                        : const Color(0xFF94A3B8),
                    height: 1.35,
                  ),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: _galleryLinkCtrl,
                  enabled: s1Done && !busy,
                  keyboardType: TextInputType.url,
                  decoration: InputDecoration(
                    hintText: 'https://drive.google.com/... (Edited Photos Link)',
                    isDense: true,
                    contentPadding: const EdgeInsets.symmetric(
                        horizontal: 12, vertical: 10),
                    filled: true,
                    fillColor: Colors.white,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildWaitingBanner(Task task) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.warning.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(14),
        border:
            Border.all(color: AppColors.warning.withValues(alpha: 0.3)),
      ),
      child: Column(
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: AppColors.warning.withValues(alpha: 0.15),
                  shape: BoxShape.circle,
                ),
                child: const Icon(Icons.hourglass_empty_rounded,
                    color: AppColors.warning, size: 24),
              ),
              const SizedBox(width: 12),
              const Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Waiting for Verification',
                      style: TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 14,
                          color: AppColors.dark),
                    ),
                    SizedBox(height: 2),
                    Text(
                      'Your proof has been submitted. The poster will verify it and your payout will be released automatically.',
                      style: TextStyle(
                          color: AppColors.gray,
                          fontSize: 12,
                          height: 1.4),
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (_isDeliveryFlow(task) &&
              _hasReachedDelivery(task) &&
              !task.isDeliveryOtpVerified) ...[
            const SizedBox(height: 14),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: const Color(0xFF3B43E6), width: 1.2),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    task.hasDeliveryOtp
                        ? 'Poster Verified Proof ✓ — Enter Delivery OTP'
                        : 'Enter 4-Digit Delivery OTP from Poster',
                    style: const TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w800,
                      color: Color(0xFF0F172A),
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    task.hasDeliveryOtp
                        ? 'Ask the Poster for the 4-digit Delivery OTP shown on their screen to complete & release your payout.'
                        : 'Once the Poster taps Verified on your proof photo, enter their 4-digit Delivery OTP below to auto-release payout.',
                    style: const TextStyle(
                      fontSize: 11.5,
                      color: Color(0xFF475569),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _deliveryOtpCtrl,
                          keyboardType: TextInputType.number,
                          maxLength: 4,
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w900,
                            letterSpacing: 6,
                          ),
                          decoration: InputDecoration(
                            counterText: '',
                            hintText: '4-digit OTP',
                            hintStyle: const TextStyle(
                              fontSize: 13,
                              letterSpacing: 0,
                              fontWeight: FontWeight.w500,
                            ),
                            contentPadding: const EdgeInsets.symmetric(
                                horizontal: 12, vertical: 10),
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(10),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      ElevatedButton(
                        onPressed: _verifyingDeliveryOtp
                            ? null
                            : () {
                                final tid = int.tryParse(task.id);
                                if (tid != null) _verifyDeliveryOtp(tid);
                              },
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFF16A34A),
                          foregroundColor: Colors.white,
                          minimumSize: const Size(0, 48),
                          padding: const EdgeInsets.symmetric(
                              horizontal: 18, vertical: 12),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10),
                          ),
                        ),
                        child: _verifyingDeliveryOtp
                            ? const SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: Colors.white,
                                ),
                              )
                            : const Text(
                                'Verify OTP',
                                style: TextStyle(fontWeight: FontWeight.w800),
                              ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
          if (task.completionProof != null &&
              task.completionProof!.isNotEmpty) ...[  // proof stored as base64 data URI or URL
            const SizedBox(height: 12),
            _buildProofFrame(
              child: _buildProofImage(task.completionProof!),
            ),
            const SizedBox(height: 6),
            const Text('Submitted proof photo',
                style:
                    TextStyle(color: AppColors.gray, fontSize: 11)),
          ] else if (_submittedProofPath != null) ...[
            const SizedBox(height: 12),
            _buildProofFrame(
              child: Image.file(
                File(_submittedProofPath!),
                width: double.infinity,
                height: double.infinity,
                fit: BoxFit.contain,
                gaplessPlayback: true,
                errorBuilder: (_, __, ___) => _proofErrorWidget(),
              ),
            ),
            const SizedBox(height: 6),
            const Text('Submitted proof photo',
                style:
                    TextStyle(color: AppColors.gray, fontSize: 11)),
          ],
        ],
      ),
    );
  }

  // ── Banner shown when payment has been released ───────────────────────────
  Widget _buildPaymentReleasedBanner() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.success.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(14),
        border:
            Border.all(color: AppColors.success.withValues(alpha: 0.3)),
      ),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: AppColors.success.withValues(alpha: 0.15),
              shape: BoxShape.circle,
            ),
            child: const Icon(Icons.payments_outlined,
                color: AppColors.success, size: 24),
          ),
          const SizedBox(width: 12),
          const Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Payment Released!',
                  style: TextStyle(
                      fontWeight: FontWeight.w700,
                      fontSize: 14,
                      color: AppColors.success),
                ),
                SizedBox(height: 2),
                Text(
                  'Your payment has been released. Click "Mark as Completed" to finish the task.',
                  style: TextStyle(
                      color: AppColors.gray, fontSize: 12, height: 1.4),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// Wraps proof photos in a fixed 4:3 frame without cropping the image.
  Widget _buildProofFrame({required Widget child}) {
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
        child: child,
      ),
    );
  }

  /// Renders a proof image from either an HTTPS URL or a base64 data URI.
  Widget _buildProofImage(String proof) {
    final trimmed = proof.trim();
    if (trimmed.startsWith('data:')) {
      if (_cachedProofValue != trimmed) {
        _syncProofCache(trimmed);
      }
      if (_cachedProofBytes != null) {
        return Image.memory(_cachedProofBytes!,
            width: double.infinity,
            height: double.infinity,
            fit: BoxFit.contain,
            gaplessPlayback: true,
            errorBuilder: (_, __, ___) => _proofErrorWidget());
      }
      return _proofErrorWidget();
    }
    return Image.network(trimmed,
        width: double.infinity,
        height: double.infinity,
        fit: BoxFit.contain,
        gaplessPlayback: true,
        errorBuilder: (_, __, ___) => _proofErrorWidget());
  }

  Widget _proofErrorWidget() => Container(
        color: AppColors.light,
        child: const Center(
          child: Icon(Icons.image_not_supported_outlined,
              size: 40, color: AppColors.grayLight),
        ),
      );
}

class _BreakdownRow extends StatelessWidget {
  final String label;
  final String value;
  final bool bold;
  final Color? valueColor;

  const _BreakdownRow({
    required this.label,
    required this.value,
    this.bold = false,
    this.valueColor,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(
          label,
          style: TextStyle(
            color: bold ? AppColors.dark : AppColors.gray,
            fontSize: 13,
            fontWeight: bold ? FontWeight.w700 : FontWeight.w400,
          ),
        ),
        Text(
          value,
          style: TextStyle(
            color: valueColor ?? (bold ? AppColors.dark : AppColors.gray),
            fontSize: 13,
            fontWeight: bold ? FontWeight.w800 : FontWeight.w600,
          ),
        ),
      ],
    );
  }
}

class _SectionCard extends StatelessWidget {
  final String title;
  final IconData icon;
  final Widget child;

  const _SectionCard(
      {required this.title, required this.icon, required this.child});

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(icon, size: 19, color: AppColors.primary),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    title,
                    style: const TextStyle(
                      fontWeight: FontWeight.w800,
                      fontSize: 17.5,
                      color: Color(0xFF102A56),
                      letterSpacing: -0.2,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            child,
          ],
        ),
      ),
    );
  }
}

class _InProgressGroceryItemsList extends StatelessWidget {
  final List<SelectedGroceryItem> items;
  final Set<int> pickedIndices;
  final ValueChanged<int> onTogglePicked;

  const _InProgressGroceryItemsList({
    required this.items,
    required this.pickedIndices,
    required this.onTogglePicked,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: List.generate(items.length, (idx) {
        final item = items[idx];
        final isPicked = pickedIndices.contains(idx);
        final pkg = item.package.trim();
        final qty = item.qty.trim();
        final kg = item.kg.trim();
        final gram = item.gram.trim();
        final litr = item.litr.trim();
        final brand = item.brand.trim();
        final rupee = item.rupee.trim();

        final tags = <Widget>[
          if (pkg.isNotEmpty)
            _tag(pkg, const Color(0xFFF1F5F9), const Color(0xFF334155)),
          if (qty.isNotEmpty)
            _tag('Qty: $qty', const Color(0xFFEFF6FF), const Color(0xFF1D4ED8)),
          if (kg.isNotEmpty)
            _tag('$kg kg', const Color(0xFFF0FDF4), const Color(0xFF15803D)),
          if (gram.isNotEmpty)
            _tag('$gram g', const Color(0xFFF0FDF4), const Color(0xFF15803D)),
          if (litr.isNotEmpty)
            _tag('$litr L', const Color(0xFFE0F2FE), const Color(0xFF0284C7)),
          if (brand.isNotEmpty)
            _tag(brand, const Color(0xFFFAF5FF), const Color(0xFF7E22CE)),
          if (rupee.isNotEmpty)
            _tag('Est. ₹$rupee', const Color(0xFFFFFBEB),
                const Color(0xFFB45309)),
        ];

        return GestureDetector(
          onTap: () => onTogglePicked(idx),
          child: Container(
            width: double.infinity,
            margin: EdgeInsets.only(bottom: idx == items.length - 1 ? 0 : 8),
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: isPicked ? const Color(0xFFF0FDF4) : Colors.white,
              borderRadius: BorderRadius.circular(13),
              border: Border.all(
                color: isPicked
                    ? const Color(0xFF86EFAC)
                    : const Color(0xFFE2E8F0),
                width: 1.1,
              ),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Container(
                  width: 50,
                  height: 50,
                  decoration: BoxDecoration(
                    color: const Color(0xFFF8FAFC),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: const Color(0xFFE2E8F0)),
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(9),
                    child: item.imageUrl.isNotEmpty
                        ? Image.network(
                            item.imageUrl,
                            width: 50,
                            height: 50,
                            fit: BoxFit.cover,
                            errorBuilder: (_, __, ___) => Center(
                              child: Text(item.emoji,
                                  style: const TextStyle(fontSize: 24)),
                            ),
                          )
                        : Center(
                            child: Text(item.emoji,
                                style: const TextStyle(fontSize: 24)),
                          ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        item.name,
                        style: TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 14,
                          color: isPicked
                              ? const Color(0xFF64748B)
                              : const Color(0xFF0F172A),
                          decoration: isPicked
                              ? TextDecoration.lineThrough
                              : TextDecoration.none,
                          height: 1.25,
                        ),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      if (tags.isNotEmpty) ...[
                        const SizedBox(height: 5),
                        Wrap(spacing: 5, runSpacing: 4, children: tags),
                      ],
                    ],
                  ),
                ),
                const SizedBox(width: 10),
                Container(
                  width: 24,
                  height: 24,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: isPicked
                        ? const Color(0xFF16A34A)
                        : Colors.transparent,
                    border: Border.all(
                      color: isPicked
                          ? const Color(0xFF16A34A)
                          : const Color(0xFF94A3B8),
                      width: 1.8,
                    ),
                  ),
                  child: isPicked
                      ? const Icon(Icons.check_rounded,
                          size: 15, color: Colors.white)
                      : null,
                ),
              ],
            ),
          ),
        );
      }),
    );
  }

  static Widget _tag(String text, Color bg, Color textCol) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Text(
        text,
        style: TextStyle(
            fontSize: 11.5, fontWeight: FontWeight.w700, color: textCol),
      ),
    );
  }
}

class _NavigatePillButton extends StatelessWidget {
  final Color bgColor;
  final Color fgColor;
  final VoidCallback onTap;

  const _NavigatePillButton({
    required this.bgColor,
    required this.fgColor,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: bgColor,
      borderRadius: BorderRadius.circular(20),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(20),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'Navigate',
                style: TextStyle(
                  color: fgColor,
                  fontSize: 12.5,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(width: 3),
              Icon(Icons.north_east_rounded, size: 14, color: fgColor),
            ],
          ),
        ),
      ),
    );
  }
}

class _DottedVerticalConnector extends StatelessWidget {
  const _DottedVerticalConnector();

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: List.generate(
        4,
        (i) => Container(
          width: 3,
          height: 3,
          margin: EdgeInsets.only(bottom: i == 3 ? 0 : 3.5),
          decoration: const BoxDecoration(
            color: Color(0xFF94A3B8),
            shape: BoxShape.circle,
          ),
        ),
      ),
    );
  }
}

class _DashedBorderBox extends StatelessWidget {
  final Widget child;
  final double borderRadius;
  final Color color;

  const _DashedBorderBox({
    required this.child,
    this.borderRadius = 14,
    this.color = const Color(0xFF94A3B8),
  });

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      painter: _DashedRRectPainter(
        borderRadius: borderRadius,
        color: color,
      ),
      child: child,
    );
  }
}

class _DashedRRectPainter extends CustomPainter {
  final double borderRadius;
  final Color color;

  _DashedRRectPainter({required this.borderRadius, required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 1.4
      ..style = PaintingStyle.stroke;

    final rrect = RRect.fromRectAndRadius(
      Offset.zero & size,
      Radius.circular(borderRadius),
    );
    final path = Path()..addRRect(rrect);
    const dashWidth = 6.0;
    const dashSpace = 4.0;
    for (final metric in path.computeMetrics()) {
      double distance = 0;
      while (distance < metric.length) {
        final end = (distance + dashWidth).clamp(0.0, metric.length);
        canvas.drawPath(metric.extractPath(distance, end), paint);
        distance += dashWidth + dashSpace;
      }
    }
  }

  @override
  bool shouldRepaint(covariant _DashedRRectPainter oldDelegate) =>
      oldDelegate.color != color || oldDelegate.borderRadius != borderRadius;
}

class _DetailRow extends StatelessWidget {
  final String label;
  final String value;
  const _DetailRow(this.label, this.value);

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label,
            style: const TextStyle(color: AppColors.gray, fontSize: 13)),
        const SizedBox(width: 12),
        Expanded(
          child: Text(
            value,
            style: const TextStyle(
                fontWeight: FontWeight.w600,
                color: AppColors.dark,
                fontSize: 13),
            textAlign: TextAlign.end,
            overflow: TextOverflow.ellipsis,
            maxLines: 2,
          ),
        ),
      ],
    );
  }
}
