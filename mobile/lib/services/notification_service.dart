import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/material.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../core/app_config.dart';
import 'storage_service.dart';

bool _isHelperTaskNotification(String type) {
  return const {
    'task_matched',
    'matched_task',
    'skill_matched',
    'nearby_task',
    'task_available',
    'new_task',
    'task_broadcast',
  }.contains(type);
}

/// Top-level handler for background/terminated messages (must be outside class).
///
/// The backend sends DATA-ONLY FCM messages (no notification key) so that this
/// handler is always called — Android routes data-only messages here regardless
/// of whether the app is in the foreground, background, or terminated.
/// Background notification tap handler (must be top-level, vm:entry-point).
@pragma('vm:entry-point')
void _onBackgroundNotificationResponse(NotificationResponse response) {
  // Intentionally minimal — navigation is handled when the app resumes.
}

final Map<String, int> _bgRecentNotifications = {};
bool _shouldSuppressBgDuplicate(String type, String? taskId) {
  if (type != 'skill_matched' && type != 'nearby_task') return false;
  final key = '${type}_${taskId ?? ''}';
  final now = DateTime.now().millisecondsSinceEpoch;
  final last = _bgRecentNotifications[key];
  if (last != null && (now - last) < 15000) {
    debugPrint('[FCM bg] Suppressed duplicate notification for key=$key');
    return true;
  }
  _bgRecentNotifications[key] = now;
  if (_bgRecentNotifications.length > 500) {
    _bgRecentNotifications.clear();
  }
  return false;
}

@pragma('vm:entry-point')
Future<void> _bgMessageHandler(RemoteMessage message) async {
  // Guard against [core/duplicate-app] if the isolate already has Firebase.
  if (Firebase.apps.isEmpty) {
    await Firebase.initializeApp();
  }

  // Skip if it somehow has a notification payload (OS would have shown it).
  if (message.notification != null) return;

  final data = message.data;
  final type = data['type']?.toString() ?? '';
  if (type.isEmpty) return;

  // Strictly suppress pushes when logged out on this device.
  try {
    final prefs = await SharedPreferences.getInstance();
    final token = prefs.getString('auth_token') ?? '';
    if (token.isEmpty) {
      debugPrint('[FCM bg] Suppressed ($type) because user is logged out');
      return;
    }
  } catch (_) {}

  final String? bgTaskId = data['task_id']?.toString() ?? data['taskId']?.toString();
  if (_shouldSuppressBgDuplicate(type, bgTaskId)) {
    return;
  }

  if (_isHelperTaskNotification(type)) {
    try {
      final prefs = await SharedPreferences.getInstance();
      final mode = prefs.getString('profile_mode') ?? 'poster';
      if (mode != 'helper') {
        debugPrint('[FCM bg] Suppressed helper task notification ($type) because mode is $mode');
        return;
      }
    } catch (e) {
      debugPrint('[FCM bg] Error checking profile mode: $e');
    }
  }

  // Re-initialise local notifications plugin inside this background isolate
  // and pre-create all three channels so notifications are never silently dropped.
  final local = FlutterLocalNotificationsPlugin();
  const androidInit = AndroidInitializationSettings('@mipmap/ic_launcher');
  await local.initialize(
    settings: const InitializationSettings(android: androidInit),
  );

  // Pre-create channels (idempotent — safe to call every time).
  final androidPlugin = local
      .resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();
  if (androidPlugin != null) {
    await androidPlugin.createNotificationChannel(const AndroidNotificationChannel(
      'workmate4u_main', 'Task Updates',
      description: 'Task updates and alerts',
      importance: Importance.high,
    ));
    await androidPlugin.createNotificationChannel(const AndroidNotificationChannel(
      'workmate4u_matched', 'Matched Tasks',
      description: 'Tasks near you that match your skills profile',
      importance: Importance.max,
    ));
    await androidPlugin.createNotificationChannel(const AndroidNotificationChannel(
      'workmate4u_payment', 'Payments',
      description: 'Payment alerts and confirmations',
      importance: Importance.max,
    ));
    await androidPlugin.createNotificationChannel(const AndroidNotificationChannel(
      'workmate4u_store_alarm', 'Store Order Alerts',
      description: 'Urgent incoming store order popups',
      importance: Importance.max,
    ));
    await androidPlugin.createNotificationChannel(const AndroidNotificationChannel(
      'workmate4u_admin', 'Admin Alerts',
      description: 'Account status and admin messages',
      importance: Importance.max,
    ));
    await androidPlugin.createNotificationChannel(const AndroidNotificationChannel(
      'workmate4u_chat', 'Chat Messages',
      description: 'Direct messages from task poster or helper',
      importance: Importance.max,
    ));
  }

  // Choose channel, title, body and importance based on notification type.
  String title = data['title'] ?? 'Workmate4u';
  String body = data['body'] ?? '';
  String channelId = 'workmate4u_main';
  String channelName = 'Task Updates';
  String channelDesc = 'Task updates and alerts';
  Importance importance = Importance.high;

  switch (type) {
    // ── Chat messages ──────────────────────────────────────────────────────
    case 'chat':
    case 'chat_message':
      title = data['title'] ?? '💬 New Message';
      body = data['body'] ?? 'You received a new message';
      channelId = 'workmate4u_chat';
      channelName = 'Chat Messages';
      channelDesc = 'Direct messages from task poster or helper';
      importance = Importance.max;
      break;

    // ── Nearby task match (combined — legacy) ─────────────────────────────
    case 'task_matched':
    case 'matched_task':
      title = data['title'] ?? '🎯 New task near you!';
      body = data['body'] ?? 'A task within 2 km matches your profile. Tap to view.';
      channelId = 'workmate4u_matched';
      channelName = 'Matched Tasks';
      channelDesc = 'Tasks near you (within 2 km) that match your skills profile';
      importance = Importance.max;
      break;

    // ── Skill-matched notification (all users with matching skills, no radius) ──
    case 'skill_matched':
      title = data['title'] ?? '💼 Task Matching Your Skills!';
      body = data['body'] ?? 'A new task matches your skills. Tap to view.';
      channelId = 'workmate4u_matched';
      channelName = 'Matched Tasks';
      channelDesc = 'Tasks that match your skills profile';
      importance = Importance.max;
      break;

    // ── Nearby task (all users within 2 km, any task category) ────────────
    case 'nearby_task':
      title = data['title'] ?? '📍 New Task Near You!';
      body = data['body'] ?? 'A new task is available within 2 km of you. Tap to view.';
      channelId = 'workmate4u_matched';
      channelName = 'Matched Tasks';
      channelDesc = 'Tasks near you (within 2 km) that match your skills profile';
      importance = Importance.max;
      break;

    // ── Task accepted (poster gets this) ───────────────────────────────────
    case 'task_accepted':
      title = data['title'] ?? 'Task Accepted! 🎉';
      body = data['body'] ?? 'A helper accepted your task.';
      channelId = 'workmate4u_main';
      importance = Importance.max;
      break;

    // ── Task assigned (helper gets this) ───────────────────────────────────
    case 'task_assigned':
      title = data['title'] ?? 'Task Assigned! 📌';
      body = data['body'] ?? 'You accepted a task. Complete it to earn.';
      channelId = 'workmate4u_main';
      importance = Importance.high;
      break;

    // ── Helper marked task complete — poster must pay ──────────────────────
    case 'task_completed':
      title = data['title'] ?? 'Task Completed! 💰 Pay Now';
      body = data['body'] ?? 'Your helper completed the task. Please pay now.';
      channelId = 'workmate4u_payment';
      channelName = 'Payments';
      channelDesc = 'Payment alerts and confirmations';
      importance = Importance.max;
      break;

    // ── Helper awaiting payment ────────────────────────────────────────────
    case 'task_completed_helper':
      title = data['title'] ?? 'Task Done! ✅';
      body = data['body'] ?? 'Waiting for poster to release payment.';
      channelId = 'workmate4u_main';
      importance = Importance.high;
      break;

    // ── Helper verified task — poster must verify & pay (new flow) ─────────
    case 'verify_and_pay':
      title = data['title'] ?? 'Verify & Pay Now ✅';
      body = data['body'] ?? 'Your helper verified the task is done. Please pay to release funds.';
      channelId = 'workmate4u_payment';
      channelName = 'Payments';
      channelDesc = 'Payment alerts and confirmations';
      importance = Importance.max;
      break;

    // ── Helper sent verification — waiting for poster ──────────────────────
    case 'task_verify_sent':
      title = data['title'] ?? 'Verification Sent! ⏳';
      body = data['body'] ?? 'Waiting for the poster to confirm and pay.';
      channelId = 'workmate4u_main';
      importance = Importance.high;
      break;

    case 'new_store_order':
      title = data['title'] ?? 'New Store Order! 🔔';
      body = data['body'] ?? 'New prepaid store order waiting. Accept within 120s.';
      channelId = 'workmate4u_store_alarm';
      channelName = 'Store Order Alerts';
      channelDesc = 'Urgent incoming store order popups';
      importance = Importance.max;
      break;

    case 'store_order_accepted':
    case 'store_order_packed':
    case 'delivery_reached_store':
    case 'store_otp_verified':
    case 'order_picked_up':
    case 'order_picked_up_partner':
      title = data['title'] ?? 'Store Order Update 📦';
      body = data['body'] ?? 'Your store delivery order status has updated.';
      channelId = 'workmate4u_main';
      importance = Importance.max;
      break;

    // ── Payment released to helper ─────────────────────────────────────────
    case 'payment_released':
      title = data['title'] ?? 'Payment Released! 🎉';
      body = data['body'] ?? 'Your payment has been released. Mark the task as completed.';
      channelId = 'workmate4u_payment';
      channelName = 'Payments';
      channelDesc = 'Payment alerts and confirmations';
      importance = Importance.max;
      break;

    // ── Legacy: direct payment received ───────────────────────────────────
    case 'payment_received':
      title = data['title'] ?? 'Payment Received! 💰';
      body = data['body'] ?? 'Your earnings have been credited to your wallet.';
      channelId = 'workmate4u_payment';
      channelName = 'Payments';
      channelDesc = 'Payment alerts and confirmations';
      importance = Importance.max;
      break;

    // ── Poster confirmation that payment went through ──────────────────────
    case 'payment_done':
      title = data['title'] ?? 'Payment Done! ✅';
      body = data['body'] ?? 'Your payment was successful.';
      channelId = 'workmate4u_payment';
      channelName = 'Payments';
      channelDesc = 'Payment alerts and confirmations';
      importance = Importance.high;
      break;

    // ── Poster cancelled the accepted task (helper receives this) ───────────
    case 'task_cancelled_by_poster':
      title = data['title'] ?? 'Task Cancelled ⚠️';
      body = data['body'] ?? 'The poster has cancelled the task.';
      channelId = 'workmate4u_main';
      importance = Importance.max;
      break;

    // ── Poster receives confirmation after they cancel their own task ────────
    case 'task_cancelled_confirmation':
      title = data['title'] ?? 'Task Cancelled ✅';
      body = data['body'] ?? 'Your task has been cancelled and removed.';
      channelId = 'workmate4u_main';
      importance = Importance.max;
      break;

    // ── Poster receives confirmation when their task was posted ──────────────
    case 'task_posted':
      title = data['title'] ?? 'Task Posted! 📋';
      body = data['body'] ?? 'Your task has been posted successfully.';
      channelId = 'workmate4u_main';
      importance = Importance.max;
      break;

    // ── Vehicle & sensitive skill verification updates ───────────────────────
    case 'vehicle_verification_approved':
      title = data['title'] ?? 'Vehicle Verification Approved! 🚗';
      body = data['body'] ??
          'Your vehicle verification has been approved! Vehicle skills are now active on your profile.';
      channelId = 'workmate4u_main';
      importance = Importance.max;
      break;

    case 'vehicle_verification_rejected':
      title = data['title'] ?? 'Vehicle Verification Rejected 🚗';
      body = data['body'] ??
          'Your vehicle verification request was not approved.';
      channelId = 'workmate4u_main';
      importance = Importance.max;
      break;

    case 'physical_onboarding_approved':
      title = data['title'] ?? 'Skills Verification Approved! 🛡️';
      body = data['body'] ??
          'Your onboarding verification has been approved! Your sensitive skills are now active.';
      channelId = 'workmate4u_main';
      importance = Importance.max;
      break;

    case 'physical_onboarding_rejected':
      title = data['title'] ?? 'Onboarding Verification Rejected 🛡️';
      body = data['body'] ??
          'Your onboarding verification request was not approved.';
      channelId = 'workmate4u_main';
      importance = Importance.max;
      break;

    // ── Wallet / withdrawal ────────────────────────────────────────────────
    case 'wallet_topup':
    case 'wallet_credited':
      title = data['title'] ?? '💰 Wallet Topped Up!';
      body = data['body'] ?? 'Your wallet has been credited.';
      channelId = 'workmate4u_payment';
      channelName = 'Payments';
      channelDesc = 'Payment alerts and confirmations';
      importance = Importance.max;
      break;

    case 'withdrawal_requested':
    case 'withdrawal_approved':
    case 'withdrawal_rejected':
      title = data['title'] ?? '🏦 Withdrawal Update';
      body = data['body'] ?? 'Your withdrawal status has changed.';
      channelId = 'workmate4u_payment';
      channelName = 'Payments';
      channelDesc = 'Payment alerts and confirmations';
      importance = Importance.high;
      break;

    // ── Penalty deducted for task release ──────────────────────────────────
    case 'penalty_deducted':
    case 'release_penalty':
    case 'task_abandoned_penalty':
      title = data['title'] ?? '⚠️ Release Penalty';
      body = data['body'] ?? 'A penalty has been deducted from your wallet for releasing the task.';
      channelId = 'workmate4u_payment';
      channelName = 'Payments';
      channelDesc = 'Payment alerts and confirmations';
      importance = Importance.max;
      break;

    // ── Helper final mark-complete (helper gets this after /mark-completed) ─
    case 'task_final_completed':
      title = data['title'] ?? 'Task Complete! 🏆';
      body = data['body'] ?? 'You\'ve fully completed the task. Great work!';
      channelId = 'workmate4u_payment';
      channelName = 'Payments';
      channelDesc = 'Payment alerts and confirmations';
      importance = Importance.max;
      break;

    // ── Poster notified after helper's final mark-complete ─────────────────
    case 'task_final_completed_poster':
      title = data['title'] ?? 'All Done! ✅';
      body = data['body'] ?? 'Your task has been fully completed by the helper.';
      channelId = 'workmate4u_main';
      importance = Importance.high;
      break;

    // ── Admin / account actions ────────────────────────────────────────────
    case 'account_suspended':
    case 'admin_suspended':
      title = data['title'] ?? 'Account Suspended ⛔';
      body = data['body'] ?? 'Your account has been suspended by admin.';
      channelId = 'workmate4u_admin';
      channelName = 'Admin Alerts';
      channelDesc = 'Account status and admin messages';
      importance = Importance.max;
      break;

    case 'account_banned':
    case 'admin_banned':
      title = data['title'] ?? 'Account Banned 🚫';
      body = data['body'] ?? 'Your account has been permanently banned.';
      channelId = 'workmate4u_admin';
      channelName = 'Admin Alerts';
      channelDesc = 'Account status and admin messages';
      importance = Importance.max;
      break;

    case 'account_restored':
      title = data['title'] ?? 'Account Restored ✅';
      body = data['body'] ?? 'Your account restriction has been lifted.';
      channelId = 'workmate4u_admin';
      channelName = 'Admin Alerts';
      channelDesc = 'Account status and admin messages';
      importance = Importance.max;
      break;

    case 'admin_warning':
      title = data['title'] ?? 'Warning from Workmate4u ⚠️';
      body = data['body'] ?? 'Your account has received a warning from admin.';
      channelId = 'workmate4u_admin';
      channelName = 'Admin Alerts';
      channelDesc = 'Account status and admin messages';
      importance = Importance.max;
      break;

    case 'admin_message':
      title = data['title'] ?? 'Message from Workmate4u 📢';
      body = data['body'] ?? '';
      channelId = 'workmate4u_admin';
      channelName = 'Admin Alerts';
      channelDesc = 'Account status and admin messages';
      importance = Importance.high;
      break;

    case 'admin_balance_adjusted':
      title = data['title'] ?? 'Wallet Balance Updated 💰';
      body = data['body'] ?? 'Your wallet balance has been adjusted by admin.';
      channelId = 'workmate4u_payment';
      channelName = 'Payments';
      channelDesc = 'Payment alerts and confirmations';
      importance = Importance.high;
      break;

    case 'kyc_approved':
      title = data['title'] ?? 'Verification Approved ✅';
      body = data['body'] ?? 'Your KYC identity verification has been approved!';
      channelId = 'workmate4u_main';
      channelName = 'Task Updates';
      channelDesc = 'Task updates and alerts';
      importance = Importance.max;
      break;

    case 'kyc_rejected':
    case 'vehicle_verification':
    case 'store_verification':
      final isRejected = type.contains('rejected') ||
          (data['status']?.toString().toLowerCase() == 'rejected');
      title = data['title'] ??
          (isRejected
              ? 'Verification Rejected ❌'
              : 'Partner Verification Update');
      body = data['body'] ??
          (isRejected
              ? 'Your verification needs attention. Tap to view the reason and re-submit.'
              : 'Your Partner verification status has been updated.');
      channelId = isRejected ? 'workmate4u_admin' : 'workmate4u_main';
      channelName = isRejected ? 'Admin Alerts' : 'Task Updates';
      channelDesc = isRejected
          ? 'Account status and admin messages'
          : 'Task updates and alerts';
      importance = Importance.max;
      break;

    // ── Generic fallback ───────────────────────────────────────────────────
    default:
      if (title.isEmpty || body.isEmpty) return; // nothing to show
      break;
  }

  final androidDetails = AndroidNotificationDetails(
    channelId,
    channelName,
    channelDescription: channelDesc,
    importance: importance,
    priority: importance == Importance.max ? Priority.max : Priority.high,
    icon: '@mipmap/ic_launcher',
    color: channelId == 'workmate4u_payment'
        ? const Color(0xFF10B981)  // green for money
        : channelId == 'workmate4u_matched' || channelId == 'workmate4u_chat'
            ? const Color(0xFF6366F1)  // indigo for matches & chat
            : channelId == 'workmate4u_admin'
                ? const Color(0xFFEF4444)  // red for admin alerts
                : const Color(0xFF0EA5E9), // sky-blue for tasks
    enableVibration: true,
    playSound: true,
  );

  // Use unique ID for chat messages so Android never silently merges/mutes
  // subsequent messages from the same task chat.
  final notifId = (type == 'chat' || type == 'new_message')
      ? DateTime.now().millisecondsSinceEpoch & 0x7fffffff
      : (type + (data['task_id'] ?? data['taskId'] ?? '')).hashCode.abs() % 2147483647;
  await local.show(
    id: notifId,
    title: title,
    body: body,
    notificationDetails: NotificationDetails(android: androidDetails),
    payload: jsonEncode({
      'task_id': data['task_id'] ?? data['taskId'] ?? '',
      'type': type,
    }),
  );
}

class NotificationService {
  static final FlutterLocalNotificationsPlugin _local =
      FlutterLocalNotificationsPlugin();

  static final Map<String, int> _recentNotifications = {};

  static bool _shouldSuppressDuplicate(String type, String? taskId) {
    if (type != 'skill_matched' && type != 'nearby_task') return false;
    final key = '${type}_${taskId ?? ''}';
    final now = DateTime.now().millisecondsSinceEpoch;
    final last = _recentNotifications[key];
    if (last != null && (now - last) < 15000) {
      debugPrint('[FCM fg] Suppressed duplicate notification for key=$key');
      return true;
    }
    _recentNotifications[key] = now;
    if (_recentNotifications.length > 500) {
      _recentNotifications.clear();
    }
    return false;
  }

  /// When user is currently inside a ChatScreen, this holds the active taskId.
  /// Foreground notifications for this taskId are suppressed to prevent spamming
  /// the user with banner popups while they are actively typing and reading.
  static String? activeChatTaskId;

  static FirebaseMessaging get _fcm => FirebaseMessaging.instance;

  // Called after every foreground FCM message so the notification section
  // can refresh its list without requiring a manual pull-to-refresh.
  static VoidCallback? onNewNotification;

  // Broadcast stream so any widget can listen for tapped notifications.
  static final StreamController<Map<String, dynamic>> onNotificationTap =
      StreamController.broadcast();

  // Broadcast stream for foreground task_completed events (poster's in-app popup).
  static final StreamController<Map<String, dynamic>> onTaskCompleted =
      StreamController.broadcast();

  // Broadcast stream for foreground task_accepted events (auto-redirect poster to live tracking).
  static final StreamController<Map<String, dynamic>> onTaskAccepted =
      StreamController.broadcast();

  // Broadcast stream for foreground task cancelled events (helper redirection).
  static final StreamController<Map<String, dynamic>> onTaskCancelled =
      StreamController.broadcast();

  // Broadcast stream for foreground matched task offer popups (10s timer + alarm).
  static final StreamController<Map<String, dynamic>> onTaskOffer =
      StreamController.broadcast();

  // Broadcast stream when a broadcasted task is accepted by another helper.
  static final StreamController<Map<String, dynamic>> onTaskTaken =
      StreamController.broadcast();

  // Broadcast stream when task budget/details are updated via FCM.
  static final StreamController<Map<String, dynamic>> onTaskUpdated =
      StreamController.broadcast();

  // Broadcast stream when a time slot reminder FCM arrives.
  static final StreamController<Map<String, dynamic>> onTimeSlotReminder =
      StreamController.broadcast();

  // Broadcast stream when vehicle or physical verification status updates via FCM.
  static final StreamController<Map<String, dynamic>> onVerificationUpdated =
      StreamController.broadcast();

  /// Emits incoming `new_store_order` payloads so Store Partners see the
  /// 120-second alarm popup immediately from any screen in the Partner app.
  static final StreamController<Map<String, dynamic>> onNewStoreOrder =
      StreamController.broadcast();

  static const Set<String> _vehicleVerificationTypes = {
    'vehicle_verification_approved',
    'vehicle_verification_rejected',
    'vehicle_verification',
  };

  static const Set<String> _physicalVerificationTypes = {
    'physical_onboarding_approved',
    'physical_onboarding_rejected',
  };

  static const Set<String> _kycAndStoreVerificationTypes = {
    'kyc_approved',
    'kyc_rejected',
    'kyc_result',
    'store_verification',
    'partner_onboarding_approved',
    'partner_onboarding_rejected',
    'skill_verification',
    'onboarding_status',
  };

  static bool isVerificationNotification(String type) =>
      _vehicleVerificationTypes.contains(type) ||
      _physicalVerificationTypes.contains(type) ||
      _kycAndStoreVerificationTypes.contains(type);

  /// Resolves the GoRouter destination path for verification notifications,
  /// returning null if [type] is not a verification notification.
  static String? resolveVerificationRoute(String type, {String? status}) {
    if (!isVerificationNotification(type)) return null;
    final st = (status ?? '').trim().toLowerCase();
    final isApproved = st == 'verified' ||
        st == 'approved' ||
        type.contains('approved');
    if (AppConfig.isPartnerApp) {
      return isApproved ? '/home' : '/partner-verification-pending';
    }
    if (_vehicleVerificationTypes.contains(type)) {
      return '/vehicle-verification';
    }
    if (_physicalVerificationTypes.contains(type)) {
      return '/physical-onboarding';
    }
    if (type == 'kyc_approved' || type == 'kyc_rejected' || type == 'kyc_result') {
      return '/kyc';
    }
    return null;
  }

  /// Holds the data from getInitialMessage() / getNotificationAppLaunchDetails()
  /// so it can be consumed AFTER the app widget has subscribed to [onNotificationTap].
  /// Using a static store prevents the race-condition where the initial message is
  /// broadcast before any listener exists (broadcast streams don't buffer).
  static Map<String, dynamic>? _pendingInitialTap;

  // Stores a notification tap that arrived while the onNotificationTap stream
  // had no listeners (e.g. background→foreground timing race). Consumed by
  // didChangeDependencies() in app.dart alongside _pendingInitialTap.
  static Map<String, dynamic>? _pendingBackgroundTap;

  // Guard against init() being called more than once (e.g. during hot-restart
  // or if app.dart inadvertently calls it again), which would register duplicate
  // onMessage listeners and cause every FCM push to show twice.
  static bool _initialized = false;

  static Future<void> init() async {
    if (_initialized) return;
    _initialized = true;
    // ── Local notifications setup ──────────────────────────────────────────
    const android = AndroidInitializationSettings('@mipmap/ic_launcher');
    const ios = DarwinInitializationSettings(
      requestAlertPermission: true,
      requestBadgePermission: true,
      requestSoundPermission: true,
    );
    await _local.initialize(
      settings: const InitializationSettings(android: android, iOS: ios),
      onDidReceiveNotificationResponse: (response) {
        final payload = response.payload;
        if (payload != null && payload.isNotEmpty) {
          Map<String, dynamic> decoded;
          try {
            decoded = jsonDecode(payload) as Map<String, dynamic>;
          } catch (_) {
            decoded = {'task_id': payload, 'type': ''};
          }
          // Broadcast to any active listener. Also store as _pendingBackgroundTap
          // so app.dart's didChangeDependencies() can consume it if the event
          // fired before the stream listener was registered (background→foreground
          // timing race).
          _pendingBackgroundTap = decoded;
          onNotificationTap.add(decoded);
        }
      },
      onDidReceiveBackgroundNotificationResponse: _onBackgroundNotificationResponse,
    );

    // ── Pre-create Android notification channels ───────────────────────────
    // Must exist before FCM delivers any message; creating upfront prevents
    // silent drops when the background isolate shows the first notification.
    final androidPlugin = _local
        .resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();
    if (androidPlugin != null) {
      await androidPlugin.createNotificationChannel(const AndroidNotificationChannel(
        'workmate4u_main', 'Task Updates',
        description: 'Task updates and alerts',
        importance: Importance.high,
      ));
      await androidPlugin.createNotificationChannel(const AndroidNotificationChannel(
        'workmate4u_matched', 'Matched Tasks',
        description: 'Tasks near you that match your skills profile',
        importance: Importance.max,
      ));
      await androidPlugin.createNotificationChannel(const AndroidNotificationChannel(
        'workmate4u_payment', 'Payments',
        description: 'Payment alerts and confirmations',
        importance: Importance.max,
      ));
      await androidPlugin.createNotificationChannel(const AndroidNotificationChannel(
        'workmate4u_admin', 'Admin Alerts',
        description: 'Account status and admin messages',
        importance: Importance.max,
      ));
      await androidPlugin.createNotificationChannel(const AndroidNotificationChannel(
        'workmate4u_chat', 'Chat Messages',
        description: 'Direct messages from task poster or helper',
        importance: Importance.max,
      ));
    }

    // ── FCM permissions ────────────────────────────────────────────────────
    final settings = await _fcm.requestPermission(
      alert: true,
      badge: true,
      sound: true,
    );
    debugPrint('[FCM] Permission status: ${settings.authorizationStatus}');

    // ── Battery optimization exemption (Android only) ──────────────────────
    // Without this, Android 13+ aggressively kills the FCM background process.
    if (Platform.isAndroid) {
      final batteryStatus = await Permission.ignoreBatteryOptimizations.status;
      if (!batteryStatus.isGranted) {
        await Permission.ignoreBatteryOptimizations.request();
        debugPrint('[FCM] Battery optimization exemption requested');
      }
    }

    // ── Background handler ─────────────────────────────────────────────────
    FirebaseMessaging.onBackgroundMessage(_bgMessageHandler);

    // ── Foreground messages ────────────────────────────────────────────────
    FirebaseMessaging.onMessage.listen((message) {
      debugPrint('[FCM] Foreground message: type=${message.data['type']} hasNotif=${message.notification != null}');
      final token = StorageService.getToken() ?? '';
      if (token.isEmpty) {
        debugPrint('[FCM fg] Suppressed push because user is logged out');
        return;
      }
      final notification = message.notification;
      final type = message.data['type']?.toString() ?? '';

      final String? msgTaskIdEarly = message.data['task_id']?.toString()
          ?? message.data['taskId']?.toString();

      // Always relay task_taken so any open 10s popup shows "You missed task".
      if (type == 'task_taken') {
        if ((msgTaskIdEarly ?? '').isNotEmpty) {
          onTaskTaken.add({
            ...message.data,
            'task_id': msgTaskIdEarly,
          });
        }
        return;
      }

      if (_isHelperTaskNotification(type)) {
        final mode = StorageService.getString('profile_mode') ?? 'poster';
        if (mode != 'helper') {
          debugPrint('[FCM fg] Suppressed helper task notification ($type) because mode is $mode');
          return;
        }
      }


      final isChat = type == 'chat' || type == 'chat_message';
      final String? msgTaskId = message.data['task_id']?.toString()
          ?? message.data['taskId']?.toString();

      if (_shouldSuppressDuplicate(type, msgTaskId)) {
        return;
      }

      // If the user is currently on the chat screen for this task, suppress the popup banner
      if (isChat && activeChatTaskId != null && activeChatTaskId == msgTaskId) {
        debugPrint('[FCM fg] Chat message for task $msgTaskId suppressed because user is viewing chat screen');
        onNewNotification?.call();
        return;
      }

      final isMatch = type == 'task_matched' || type == 'matched_task' ||
          type == 'skill_matched' || type == 'nearby_task';
      final isPayment = type == 'task_completed' || type == 'verify_and_pay' ||
          type == 'payment_released' || type == 'payment_received' ||
          type == 'payment_done' || type == 'withdrawal_approved' ||
          type == 'withdrawal_rejected' || type == 'withdrawal_requested' ||
          type == 'task_final_completed' || type == 'wallet_topup' ||
          type == 'wallet_credited';
      final isAdmin = type == 'account_suspended' || type == 'admin_suspended' ||
          type == 'account_banned' || type == 'admin_banned' ||
          type == 'account_restored' || type == 'admin_warning' ||
          type == 'admin_message' || type == 'admin_balance_adjusted' ||
          type == 'kyc_rejected' || type == 'vehicle_verification_rejected' ||
          type == 'physical_onboarding_rejected' ||
          (isVerificationNotification(type) &&
              (message.data['status']?.toString().toLowerCase() == 'rejected'));
      final isTaskCompleted = type == 'task_completed' ||
          type == 'verify_pending' ||
          type == 'task_complete_verify' ||
          type == 'verify_and_pay';

      if (notification != null) {
        // FCM message carries a notification payload — show with appropriate channel
        _showLocalNotification(
          title: notification.title ?? 'Workmate4u',
          body: notification.body ?? '',
          taskId: msgTaskId,
          notificationType: type,
          isMatchedTask: isMatch,
          isPayment: isPayment,
          isAdmin: isAdmin,
          isChat: isChat,
        );
      } else {
        // Data-only FCM message — show for all known types
        String? msgTitle = message.data['title'];
        String? msgBody = message.data['body'];
        // Resolve taskId from either key name the backend may send
        final String? msgTaskId = message.data['task_id']?.toString()
            ?? message.data['taskId']?.toString();

        // Provide fallback title/body for critical notification types so they
        // are always displayed even if the data fields are unexpectedly absent.
        if (msgTitle == null || msgBody == null) {
          switch (type) {
            case 'chat':
            case 'chat_message':
              msgTitle ??= '💬 New Message';
              msgBody ??= 'You received a new message';
              break;
            case 'skill_matched':
              msgTitle ??= '💼 Task Matching Your Skills!';
              msgBody ??= 'A new task matches your skills. Tap to view.';
              break;
            case 'nearby_task':
              msgTitle ??= '📍 New Task Near You!';
              msgBody ??= 'A new task is available within 2 km of you. Tap to view.';
              break;
            case 'task_matched':
            case 'matched_task':
              msgTitle ??= '🎯 New task near you!';
              msgBody ??= 'A task within 2 km matches your profile. Tap to view.';
              break;
            case 'task_assigned':
              msgTitle ??= 'Task Assigned! 📌';
              msgBody ??= 'You accepted a new task. Complete it to earn.';
              break;
            case 'task_accepted':
              msgTitle ??= 'Task Accepted! 🎉';
              msgBody ??= 'A helper accepted your task.';
              break;
            case 'payment_done':
              msgTitle ??= 'Payment Done! ✅';
              msgBody ??= 'Your payment was processed successfully.';
              break;
            case 'payment_released':
              msgTitle ??= 'Payment Received! 💸';
              msgBody ??= 'Your payout has been credited to your wallet.';
              break;
            case 'payment_received':
              msgTitle ??= 'Payment Received! 💰';
              msgBody ??= 'Store payout credited to your Workmate4u wallet.';
              break;
            case 'new_store_order':
              msgTitle ??= 'New Store Order! 🔔';
              msgBody ??= 'New prepaid store order waiting. Accept within 120s.';
              break;
            case 'store_order_accepted':
              msgTitle ??= 'Store Accepted Order! 🛍️';
              msgBody ??= 'Store is packing your order. Delivery partner will be assigned shortly.';
              break;
            case 'store_order_packed':
              msgTitle ??= 'Order Packed! 📦';
              msgBody ??= 'Your order is packed and ready for pickup.';
              break;
            case 'delivery_reached_store':
              msgTitle ??= 'Delivery Partner Reached Store! 🛵';
              msgBody ??= 'Delivery partner arrived at the store.';
              break;
            case 'store_otp_verified':
              msgTitle ??= 'Pickup OTP Verified! ✅';
              msgBody ??= 'Delivery partner verified OTP. Tap Handover to release store payout.';
              break;
            case 'order_picked_up':
              msgTitle ??= 'Order Picked Up! 🛵';
              msgBody ??= 'Delivery partner picked your order and is heading to your location.';
              break;
            case 'order_picked_up_partner':
              msgTitle ??= 'Handover Confirmed! 📦';
              msgBody ??= 'Order handed over to you. Proceed to delivery location.';
              break;
            case 'task_completed':
              msgTitle ??= 'Task Completed! 💰 Pay Now';
              msgBody ??= 'Your helper has completed the task. Please pay now.';
              break;
            case 'task_completed_helper':
              msgTitle ??= 'Task Done! ✅';
              msgBody ??= 'Waiting for poster to release payment.';
              break;
            case 'verify_and_pay':
              msgTitle ??= 'Verify & Pay Now ✅';
              msgBody ??= 'Your helper verified the task is done. Please pay to release funds.';
              break;
            case 'task_verify_sent':
              msgTitle ??= 'Verification Sent! ⏳';
              msgBody ??= 'Waiting for the poster to confirm and pay.';
              break;
            case 'task_final_completed':
              msgTitle ??= 'Task Complete! 🏆';
              msgBody ??= 'You\'ve fully completed the task. Great work!';
              break;
            case 'task_final_completed_poster':
              msgTitle ??= 'All Done! ✅';
              msgBody ??= 'Your task has been fully completed by the helper.';
              break;            // ── Admin actions ───────────────────────────────────────────────
            case 'account_suspended':
            case 'admin_suspended':
              msgTitle ??= 'Account Suspended \u26d4';
              msgBody ??= 'Your account has been suspended by admin.';
              break;
            case 'account_banned':
            case 'admin_banned':
              msgTitle ??= 'Account Banned U0001f6ab';
              msgBody ??= 'Your account has been permanently banned.';
              break;
            case 'account_restored':
              msgTitle ??= 'Account Restored \u2705';
              msgBody ??= 'Your account restriction has been lifted.';
              break;
            case 'admin_warning':
              msgTitle ??= 'Warning from Workmate4u \u26a0\ufe0f';
              msgBody ??= 'Your account has received a warning from admin.';
              break;
            case 'admin_message':
              msgTitle ??= 'Message from Workmate4u U0001f4e2';
              msgBody ??= '';
              break;
            case 'admin_balance_adjusted':
              msgTitle ??= 'Wallet Balance Updated U0001f4b0';
              msgBody ??= 'Your wallet balance has been adjusted by admin.';
              break;
            case 'task_posted':
              msgTitle ??= 'Task Posted! 📋';
              msgBody ??= 'Your task has been posted successfully.';
              break;
            case 'task_cancelled_confirmation':
              msgTitle ??= 'Task Cancelled ✅';
              msgBody ??= 'Your task has been cancelled and removed.';
              break;
            case 'task_updated':
              msgTitle ??= 'Task Updated 🔔';
              msgBody ??= 'A task offer or detail has been updated.';
              break;
            case 'time_slot_reminder':
              msgTitle ??= 'Time Slot Reminder ⏰';
              msgBody ??= 'Your scheduled home service time slot is starting soon.';
              break;
            case 'wallet_topup':
            case 'wallet_credited':
              msgTitle ??= 'Wallet Topped Up! 💰';
              msgBody ??= 'Your wallet has been credited.';
              break;
            case 'vehicle_verification_approved':
              msgTitle ??= 'Vehicle Verification Approved! 🚗';
              msgBody ??=
                  'Your vehicle verification has been approved! Vehicle skills are now active on your profile.';
              break;
            case 'vehicle_verification_rejected':
              msgTitle ??= 'Vehicle Verification Rejected 🚗';
              msgBody ??= 'Your vehicle verification request was not approved.';
              break;
            case 'physical_onboarding_approved':
              msgTitle ??= 'Skills Verification Approved! 🛡️';
              msgBody ??=
                  'Your onboarding verification has been approved! Your sensitive skills are now active.';
              break;
            case 'physical_onboarding_rejected':
              msgTitle ??= 'Onboarding Verification Rejected 🛡️';
              msgBody ??=
                  'Your onboarding verification request was not approved.';
              break;
            case 'kyc_approved':
              msgTitle ??= '✅ KYC Approved';
              msgBody ??= 'Your identity verification has been approved!';
              break;
            case 'kyc_rejected':
              msgTitle ??= '❌ KYC Verification Rejected';
              msgBody ??=
                  'Your KYC was rejected. Tap to review the reason and resubmit.';
              break;
            case 'vehicle_verification':
            case 'store_verification':
              msgTitle ??= 'Partner Verification Update';
              msgBody ??= 'Your Partner verification status has been updated.';
              break;
            default:
              break;
          }
        }

        if (msgTitle != null && msgBody != null) {
          _showLocalNotification(
            title: msgTitle,
            body: msgBody,
            taskId: msgTaskId,
            notificationType: type,
            isMatchedTask: isMatch,
            isPayment: isPayment,
            isAdmin: isAdmin,
            isChat: isChat,
          );
        }
      }

      // Notify the app to auto-redirect the poster to live tracking when a helper accepts.
      if (type == 'task_accepted') {
        final taskId = message.data['task_id']?.toString() ??
            message.data['taskId']?.toString() ??
            '';
        if (taskId.isNotEmpty) {
          onTaskAccepted.add({
            'task_id': taskId,
            'title': notification?.title ?? message.data['title'] ?? 'Task Accepted',
            'body': notification?.body ?? message.data['body'] ?? '',
          });
        }
      }

      // Notify the app to show an in-app popup when the task poster is active.
      if (isTaskCompleted) {
        final taskId = message.data['task_id']?.toString() ?? '';
        if (taskId.isNotEmpty) {
          onTaskCompleted.add({
            'task_id': taskId,
            'title': notification?.title ?? message.data['title'] ?? 'Task Completed',
            'body': notification?.body ?? message.data['body'] ?? '',
          });
        }
      }
      // Notify the app when a task is cancelled by poster so helper is redirected immediately.
      if (type == 'task_cancelled_by_poster' ||
          type == 'task_cancelled' ||
          type == 'poster_cancelled') {
        final taskId = message.data['task_id']?.toString() ??
            message.data['taskId']?.toString() ??
            '';
        onTaskCancelled.add({
          'task_id': taskId,
          'title': notification?.title ?? message.data['title'] ?? 'Poster Cancelled Task',
          'body': notification?.body ?? message.data['body'] ?? 'The task poster has cancelled this task.',
        });
      }

      // Relay matched/nearby task alerts to the 10s top-drop offer popup queue.
      if (isMatch && (msgTaskId ?? '').isNotEmpty) {
        onTaskOffer.add({
          ...message.data,
          'type': type,
          'task_id': msgTaskId,
          'title': message.data['title'] ?? notification?.title ?? '',
          'body': message.data['body'] ?? notification?.body ?? '',
        });
      }

      if (type == 'task_updated' && (msgTaskId ?? '').isNotEmpty) {
        onTaskUpdated.add({
          ...message.data,
          'task_id': msgTaskId,
          'title': notification?.title ?? message.data['title'] ?? 'Task Updated',
          'body': notification?.body ?? message.data['body'] ?? '',
        });
      }

      if (type == 'time_slot_reminder') {
        onTimeSlotReminder.add({
          ...message.data,
          'task_id': msgTaskId ?? '',
          'title': notification?.title ?? message.data['title'] ?? 'Time Slot Reminder',
          'body': notification?.body ?? message.data['body'] ?? '',
        });
      }

      if (isVerificationNotification(type)) {
        onVerificationUpdated.add({
          ...message.data,
          'type': type,
          if (notification?.title != null) 'title': notification!.title,
          if (notification?.body != null) 'body': notification!.body,
        });
      }

      if (type == 'new_store_order') {
        onNewStoreOrder.add({
          ...message.data,
          'type': type,
        });
      }

      // Notify providers so the notification section auto-refreshes.
      onNewNotification?.call();
    });

    // ── App opened from a background-state FCM notification ─────────────────
    FirebaseMessaging.onMessageOpenedApp.listen((message) {
      onNotificationTap.add(message.data);
    });

    // ── Check for notification that LAUNCHED the app (terminated-state tap) ─
    // We intentionally store it rather than broadcast immediately, because the
    // broadcast stream has NO listeners yet at this point in main() — storing
    // lets app.dart consume it after didChangeDependencies() sets up its sub.
    final initial = await _fcm.getInitialMessage();
    if (initial != null) {
      _pendingInitialTap = initial.data;
    }

    // Also check for a tap via a local notification that launched the app.
    // flutter_local_notifications surfaces this through getNotificationAppLaunchDetails.
    final launchDetails = await _local.getNotificationAppLaunchDetails();
    if (launchDetails != null &&
        launchDetails.didNotificationLaunchApp &&
        launchDetails.notificationResponse?.payload != null) {
      final payload = launchDetails.notificationResponse!.payload!;
      try {
        final decoded = jsonDecode(payload) as Map<String, dynamic>;
        _pendingInitialTap ??= decoded; // FCM wins if both present
      } catch (_) {
        _pendingInitialTap ??= {'task_id': payload, 'type': ''};
      }
    }
  }

  /// Returns and clears any notification data that was stored during app launch
  /// (terminated-state tap). Call this once after subscribing to [onNotificationTap].
  static Map<String, dynamic>? consumePendingInitialTap() {
    final tap = _pendingInitialTap;
    _pendingInitialTap = null;
    return tap;
  }

  /// Returns and clears any notification tap that arrived during a
  /// background→foreground transition before the stream listener was ready.
  static Map<String, dynamic>? consumePendingBackgroundTap() {
    final tap = _pendingBackgroundTap;
    _pendingBackgroundTap = null;
    return tap;
  }

  static Future<String?> getToken() async {
    try {
      return await _fcm.getToken();
    } catch (e) {
      debugPrint('[FCM] getToken error: $e');
      return null;
    }
  }

  /// Delete the FCM token from Firebase so this device stops receiving push
  /// notifications immediately. Call this on logout and on force-logout (401).
  static Future<void> clearFcmToken() async {
    try {
      await _fcm.deleteToken();
      debugPrint('[FCM] Token deleted — device will no longer receive notifications');
    } catch (e) {
      debugPrint('[FCM] clearFcmToken error: $e');
    }
  }

  static void onTokenRefresh(void Function(String) callback) {
    _fcm.onTokenRefresh.listen(callback);
  }

  /// Shows a local notification when one of the user's posted tasks expires.
  /// Called from TaskProvider when it detects a status transition to 'expired'.
  static Future<void> showTaskExpiredNotification(String taskTitle) async {
    await _showLocalNotification(
      title: 'Task Expired ⏰',
      body: '"$taskTitle" has expired and been removed from the board.',
      notificationType: 'task_expired',
    );
  }

  /// Shows an immediate local notification for an upcoming time-slot reminder
  /// or task update triggered locally in-app.
  static Future<void> showReminderNotification({
    required String title,
    required String body,
    required String taskId,
    String type = 'time_slot_reminder',
  }) async {
    await _showLocalNotification(
      title: title,
      body: body,
      taskId: taskId,
      notificationType: type,
    );
  }

  /// Shows an immediate local notification when the poster cancels an accepted task.
  /// Uses workmate4u_payment (Importance.max) so it always shows as a heads-up popup
  /// regardless of the workmate4u_main channel's importance level on the device.
  static Future<void> showCancellationNotification(String taskTitle) async {
    const androidDetails = AndroidNotificationDetails(
      'workmate4u_payment',
      'Payments',
      channelDescription: 'Payment alerts and confirmations',
      importance: Importance.max,
      priority: Priority.max,
      icon: '@mipmap/ic_launcher',
      color: Color(0xFF10B981),
      enableVibration: true,
      playSound: true,
    );
    await _local.show(
      id: DateTime.now().millisecondsSinceEpoch ~/ 1000,
      title: 'Task Cancelled \u2705',
      body: 'Your task "$taskTitle" has been cancelled and removed.',
      notificationDetails: const NotificationDetails(android: androidDetails),
      payload: '{"type":"task_cancelled_confirmation"}',
    );
  }

  static Future<void> _showLocalNotification({
    required String title,
    required String body,
    String? taskId,
    String? notificationType,
    bool isMatchedTask = false,
    bool isPayment = false,
    bool isAdmin = false,
    bool isChat = false,
  }) async {
    final AndroidNotificationDetails androidDetails;
    if (isAdmin) {
      androidDetails = const AndroidNotificationDetails(
        'workmate4u_admin',
        'Admin Alerts',
        channelDescription: 'Account status and admin messages',
        importance: Importance.max,
        priority: Priority.max,
        icon: '@mipmap/ic_launcher',
        color: Color(0xFFEF4444),
        enableVibration: true,
        playSound: true,
      );
    } else if (isChat) {
      androidDetails = const AndroidNotificationDetails(
        'workmate4u_chat',
        'Chat Messages',
        channelDescription: 'Direct messages from task poster or helper',
        importance: Importance.max,
        priority: Priority.max,
        icon: '@mipmap/ic_launcher',
        color: Color(0xFF6366F1),
        enableVibration: true,
        playSound: true,
      );
    } else if (isMatchedTask) {
      androidDetails = const AndroidNotificationDetails(
        'workmate4u_matched',
        'Matched Tasks',
        channelDescription: 'Tasks near you that match your skills profile',
        importance: Importance.max,
        priority: Priority.max,
        icon: '@mipmap/ic_launcher',
        color: Color(0xFF6366F1),
        enableVibration: true,
        playSound: true,
      );
    } else if (isPayment) {
      androidDetails = const AndroidNotificationDetails(
        'workmate4u_payment',
        'Payments',
        channelDescription: 'Payment alerts and confirmations',
        importance: Importance.max,
        priority: Priority.max,
        icon: '@mipmap/ic_launcher',
        color: Color(0xFF10B981),
        enableVibration: true,
        playSound: true,
      );
    } else {
      androidDetails = const AndroidNotificationDetails(
        'workmate4u_main',
        'Task Updates',
        channelDescription: 'Task updates and alerts',
        importance: Importance.high,
        priority: Priority.high,
        icon: '@mipmap/ic_launcher',
        color: Color(0xFF0EA5E9),
        enableVibration: true,
        playSound: true,
      );
    }
    const iosDetails = DarwinNotificationDetails();
    final details =
        NotificationDetails(android: androidDetails, iOS: iosDetails);

    final notifId = isChat
        ? (DateTime.now().millisecondsSinceEpoch & 0x7fffffff)
        : (((notificationType ?? '') + (taskId ?? '')).hashCode.abs() % 2147483647);
    await _local.show(
      id: notifId,
      title: title,
      body: body,
      notificationDetails: details,
      // Always include a payload so tapping the notification always triggers
      // onDidReceiveNotificationResponse and the app can route appropriately
      // even when task_id is absent (e.g. server omits it for some events).
      payload: jsonEncode({
        if (taskId != null && taskId.isNotEmpty) 'task_id': taskId,
        'type': notificationType ?? '',
      }),
    );
  }
}
