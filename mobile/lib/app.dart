import 'dart:async';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import 'core/app_config.dart';
import 'apps/partner/partner_account_chooser_screen.dart';
import 'apps/partner/partner_dashboard_screen.dart';
import 'apps/partner/partner_verification_hub_screen.dart';
import 'apps/partner/store_partner_hub_screen.dart';
import 'apps/partner/onboarding/partner_category_screen.dart';
import 'apps/partner/onboarding/partner_verification_pending_screen.dart';
import 'apps/partner/store_order_alarm_dialog.dart';
import 'apps/poster/partner_store_order_screen.dart';
import 'apps/poster/partner_store_price_breakdown_screen.dart';
import 'core/services/partner_api_service.dart';
import 'models/task.dart';
import 'widgets/payment_completed_dialog.dart';
import 'theme/app_theme.dart';
import 'providers/auth_provider.dart';
import 'providers/notification_provider.dart';
import 'providers/task_provider.dart';
import 'services/delivery_acceptance_monitor.dart';
import 'services/notification_service.dart';
import 'services/storage_service.dart';
import 'services/task_offer_queue_service.dart';
import 'services/time_slot_reminder_service.dart';
import 'widgets/task_offer_overlay.dart';
import 'screens/splash/splash_screen.dart';
import 'screens/auth/login_screen.dart';
import 'screens/auth/register_screen.dart';
import 'screens/auth/otp_screen.dart';
import 'screens/auth/forgot_password_screen.dart';
import 'screens/home/home_screen.dart';
import 'screens/browse/browse_screen.dart';
import 'screens/browse/task_detail_screen.dart';
import 'screens/tasks/post_task_screen.dart';
import 'screens/tasks/my_tasks_screen.dart';
import 'screens/tasks/task_in_progress_screen.dart';
import 'screens/tasks/poster_task_in_progress_screen.dart';
import 'screens/chat/chat_screen.dart';
import 'screens/wallet/wallet_screen.dart';
import 'screens/profile/profile_screen.dart';
import 'screens/profile/kyc_screen.dart';
import 'screens/profile/physical_onboarding_screen.dart';
import 'screens/profile/vehicle_verification_screen.dart';
import 'screens/notifications/notifications_screen.dart';
import 'screens/referral/referral_screen.dart';
import 'screens/shell/main_shell.dart';
import 'screens/tutorial/tutorial_screen.dart';
import 'screens/help/faq_screen.dart';
import 'screens/help/support_chat_screen.dart';
import 'screens/legal/terms_screen.dart';
import 'screens/legal/privacy_screen.dart';
import 'screens/auth/auth_success_screen.dart';
import 'screens/auth/google_age_consent_screen.dart';
import 'navigation/app_back_button_dispatcher.dart';

class Workmate4uApp extends StatefulWidget {
  const Workmate4uApp({super.key});

  @override
  State<Workmate4uApp> createState() => _Workmate4uAppState();
}

class _Workmate4uAppState extends State<Workmate4uApp>
    with WidgetsBindingObserver {
  late final GoRouter _router;
  late final AppBackButtonDispatcher _backButtonDispatcher;
  final GlobalKey<ScaffoldMessengerState> _scaffoldMessengerKey =
      GlobalKey<ScaffoldMessengerState>();
  bool _recoveringGlobalStoreCheckout = false;
  AuthProvider? _authProvider;
  TaskProvider? _taskProvider;
  StreamSubscription<Map<String, dynamic>>? _notifSub;
  StreamSubscription<Map<String, dynamic>>? _taskCompletedSub;
  StreamSubscription<Map<String, dynamic>>? _taskAcceptedSub;
  StreamSubscription<Map<String, dynamic>>? _taskCancelledSub;
  StreamSubscription<Map<String, dynamic>>? _taskUpdatedSub;
  StreamSubscription<Map<String, dynamic>>? _verificationSub;
  StreamSubscription<Map<String, dynamic>>? _newStoreOrderSub;
  /// Navigation path deferred until the user is authenticated.
  /// Set when a notification tap arrives before auth is established.
  String? _pendingNavPath;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _router = GoRouter(
      initialLocation: '/splash',
      refreshListenable: context.read<AuthProvider>(),
      redirect: (context, state) {
        final auth = context.read<AuthProvider>();
        final status = auth.status;
        final loc = state.matchedLocation;

        if (loc.startsWith('/grocery-picker')) return null;

        if (status == AuthStatus.unknown) {
          return loc == '/splash' ? null : '/splash';
        }

        // Show bridge screen immediately after account selection while API runs.
        if (auth.googleAuthPending) {
          return loc == '/auth-success' ? null : '/auth-success';
        }

        // Auth-success is a post-login bridge screen.
        if (loc == '/auth-success') {
          return (status == AuthStatus.unauthenticated &&
                  !auth.requiresGoogleAgeConsent)
              ? '/login'
              : null;
        }

        final isAuthFlowRoute = loc.startsWith('/login') ||
            loc.startsWith('/register') ||
            loc.startsWith('/otp') ||
            loc.startsWith('/forgot-password');

        // Public routes: no login required, but authenticated users can also view them
        final isPublicRoute = loc.startsWith('/terms') ||
            loc.startsWith('/privacy') ||
            loc.startsWith('/grocery-picker');

        if (status == AuthStatus.unauthenticated) {
          if (auth.requiresGoogleAgeConsent) {
            final allowedConsentRoutes = loc == '/google-consent' ||
                loc.startsWith('/terms') ||
                loc.startsWith('/privacy');
            return allowedConsentRoutes ? null : '/google-consent';
          }
          if (!isAuthFlowRoute && !isPublicRoute) return '/login';
        }

        if (status == AuthStatus.authenticated) {
          if (auth.requiresPartnerAccountSelection) {
            return loc == '/partner-choose-account'
                ? null
                : '/partner-choose-account';
          }
          if (auth.requiresGoogleAgeConsent) {
            final allowedConsentRoutes = loc == '/google-consent' ||
                loc.startsWith('/terms') ||
                loc.startsWith('/privacy');
            return allowedConsentRoutes ? null : '/google-consent';
          }
          if (isAuthFlowRoute || loc == '/splash') {
            return auth.pendingSuccessScreen ? '/auth-success' : '/home';
          }
          // Strict Partner Verification Lock:
          // Until Admin approves verification, Partner cannot enter /home or any app tab.
          if (AppConfig.isPartnerApp && auth.user != null) {
            final u = auth.user!;
            if (!u.isPartnerOnboardingVerified) {
              final allowedPending = loc == '/partner-verification-pending' ||
                  loc.startsWith('/terms') ||
                  loc.startsWith('/privacy');
              final allowedSetup = loc == '/partner-onboarding' ||
                  loc == '/kyc' ||
                  loc.startsWith('/terms') ||
                  loc.startsWith('/privacy');

              if (u.isPartnerOnboardingPending || u.isPartnerOnboardingRejected) {
                return allowedPending ? null : '/partner-verification-pending';
              }
              return allowedSetup ? null : '/partner-onboarding';
            }
          }
        }

        return null;
      },
      routes: [
        GoRoute(
          path: '/splash',
          builder: (_, __) => const SplashScreen(),
        ),
        GoRoute(
          path: '/auth-success',
          builder: (_, __) => const AuthSuccessScreen(),
        ),
        GoRoute(
          path: '/google-consent',
          builder: (_, __) => const GoogleAgeConsentScreen(),
        ),

        // Auth routes (no shell)
        GoRoute(
          path: '/login',

          builder: (_, __) => const LoginScreen(),
        ),
        GoRoute(
          path: '/register',
          builder: (_, __) => const RegisterScreen(),
        ),
        GoRoute(
          path: '/otp',
          builder: (_, state) =>
              OtpScreen(extra: state.extra as Map<String, dynamic>?),
        ),
        GoRoute(
          path: '/forgot-password',
          builder: (_, __) => const ForgotPasswordScreen(),
        ),

        // Main shell with bottom nav
        ShellRoute(
          builder: (_, __, child) => MainShell(child: child),
          routes: [
            GoRoute(
              path: '/home',
              builder: (_, __) => AppConfig.isPartnerApp
                  ? const PartnerDashboardScreen()
                  : const HomeScreen(),
            ),
            GoRoute(
              path: '/browse',
              builder: (_, __) => const BrowseScreen(),
            ),
            GoRoute(
              path: '/partner-stores',
              builder: (_, state) => PartnerStoreOrderScreen(
                category: state.uri.queryParameters['category'] ?? 'grocery',
              ),
            ),
            GoRoute(
              path: '/my-tasks',
              builder: (_, __) => const MyTasksScreen(),
            ),
            GoRoute(
              path: '/store-hub',
              builder: (_, __) => Scaffold(
                appBar: AppBar(title: const Text('Store Orders')),
                body: const StorePartnerHubScreen(ordersOnly: true),
              ),
            ),
            GoRoute(
              path: '/store-catalog',
              builder: (_, __) => Scaffold(
                appBar: AppBar(title: const Text('Store Catalog')),
                body: const StorePartnerHubScreen(catalogOnly: true),
              ),
            ),
            GoRoute(
              path: '/profile',
              builder: (_, __) => const ProfileScreen(),
            ),
          ],
        ),
        GoRoute(
          path: '/partner-choose-account',
          builder: (_, __) => const PartnerAccountChooserScreen(),
        ),
        GoRoute(
          path: '/partner-onboarding',
          builder: (_, __) => const PartnerCategoryScreen(),
        ),
        GoRoute(
          path: '/partner-verification-pending',
          builder: (_, state) {
            final label = (state.extra as String?) ?? 'Partner';
            return PartnerVerificationPendingScreen(categoryLabel: label);
          },
        ),
        GoRoute(
          path: '/partner-verifications',
          builder: (_, __) => const PartnerVerificationHubScreen(),
        ),

        // Full-screen routes
        GoRoute(
          path: '/task/:id',
          builder: (_, state) =>
              TaskDetailScreen(taskId: state.pathParameters['id']!),
        ),
        GoRoute(
          path: '/post-task',
          builder: (_, state) {
            final cat = state.uri.queryParameters['category'] ??
                PostTaskScreen.jumpToCategory;
            final isParent = state.uri.queryParameters['is_parent'] == 'true' ||
                PostTaskScreen.isParentCategorySignal;
            final openPopup =
                state.uri.queryParameters['open_popup'] == 'true' ||
                    PostTaskScreen.autoOpenCategoryPopupSignal;
            return PostTaskScreen(
              initialCategory: cat,
              isParentCategory: isParent,
              autoOpenCategoryPopup: openPopup,
            );
          },
        ),
        GoRoute(
          path: '/grocery-picker',
          builder: (_, __) => const PartnerStoreOrderScreen(),
        ),
        GoRoute(
          path: '/task-in-progress/:id',
          builder: (_, state) =>
              TaskInProgressScreen(taskId: state.pathParameters['id']!),
        ),
        GoRoute(
          path: '/poster-task-in-progress/:id',
          builder: (_, state) =>
              PosterTaskInProgressScreen(taskId: state.pathParameters['id']!),
        ),
        GoRoute(
          path: '/chat/:taskId',
          builder: (_, state) => ChatScreen(
            taskId: state.pathParameters['taskId']!,
            extra: state.extra as Map<String, dynamic>?,
          ),
        ),
        GoRoute(
          path: '/wallet',
          builder: (_, state) => WalletScreen(
            initialRole: state.uri.queryParameters['role'],
          ),
        ),
        GoRoute(
          path: '/notifications',
          builder: (_, __) => const NotificationsScreen(),
        ),
        GoRoute(
          path: '/referral',
          builder: (_, __) => const ReferralScreen(),
        ),
        GoRoute(
          path: '/kyc',
          builder: (_, __) => const KycScreen(),
        ),
        GoRoute(
          path: '/tutorial',
          builder: (_, __) => const TutorialScreen(),
        ),
        GoRoute(
          path: '/help-support',
          builder: (_, __) => const FaqScreen(),
        ),
        GoRoute(
          path: '/support-chat',
          builder: (_, __) => const SupportChatScreen(),
        ),
        GoRoute(
          path: '/faq',
          builder: (_, __) => const FaqScreen(),
        ),
        GoRoute(
          path: '/terms',
          builder: (_, __) => const TermsScreen(),
        ),
        GoRoute(
          path: '/privacy',
          builder: (_, __) => const PrivacyScreen(),
        ),
        GoRoute(
          path: '/physical-onboarding',
          builder: (_, state) {
            final extra = state.extra as Map<String, dynamic>?;
            return PhysicalOnboardingScreen(
              initialSkills: (extra?['skills'] as List?)?.map((e) => e.toString()).toList(),
            );
          },
        ),
        GoRoute(
          path: '/vehicle-verification',
          builder: (_, state) {
            final extra = state.extra as Map<String, dynamic>?;
            return VehicleVerificationScreen(
              initialSkills: (extra?['skills'] as List?)?.map((e) => e.toString()).toList(),
            );
          },
        ),
        GoRoute(
          path: '/vehicle-registration',
          builder: (_, state) {
            final extra = state.extra as Map<String, dynamic>?;
            return VehicleVerificationScreen(
              initialSkills: (extra?['skills'] as List?)?.map((e) => e.toString()).toList(),
            );
          },
        ),
      ],
    );
    _backButtonDispatcher = AppBackButtonDispatcher(_router);
    DeliveryAcceptanceMonitor.instance.attachRouter(_router);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final auth = context.read<AuthProvider>();
    if (_authProvider != auth) {
      _authProvider?.removeListener(_onAuthChanged);
      _authProvider = auth;
      _authProvider!.addListener(_onAuthChanged);
    }
    // Listen to notification taps and route to the correct screen.
    _notifSub ??= NotificationService.onNotificationTap.stream
        .listen(_handleNotifTap);

    // Consume any notification that launched the app from a terminated state.
    // Must be done AFTER subscribing so we can immediately process it.
    final pendingTap = NotificationService.consumePendingInitialTap();
    if (pendingTap != null) {
      _handleNotifTap(pendingTap);
    }

    // Consume any notification tap that arrived during a background→foreground
    // transition before the stream listener above was registered.
    final pendingBgTap = NotificationService.consumePendingBackgroundTap();
    if (pendingBgTap != null && pendingTap == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _handleNotifTap(pendingBgTap);
      });
    }

    // Listen to task cancellation events so task cache is immediately purged.
    final taskProvider = context.read<TaskProvider>();
    if (_taskProvider != taskProvider) {
      _taskProvider?.removeListener(_onTasksChanged);
      _taskProvider = taskProvider;
      _taskProvider!.addListener(_onTasksChanged);
    }

    _syncServicesWithAuth();

    TimeSlotReminderService.instance.attach(
      router: _router,
      acceptedTasks: taskProvider.myAcceptedTasks,
    );

    _taskUpdatedSub ??= NotificationService.onTaskUpdated.stream.listen((data) {
      final tid = data['task_id']?.toString() ?? '';
      if (tid.isNotEmpty) {
        unawaited(taskProvider.getTaskDetail(tid));
      }
      unawaited(taskProvider.fetchBrowseTasks(refresh: true));
      unawaited(taskProvider.fetchMyTasks());
    });

    _verificationSub ??=
        NotificationService.onVerificationUpdated.stream.listen((data) {
      if (_authProvider?.status == AuthStatus.authenticated) {
        unawaited(_authProvider!.refreshUser());
        final type = (data['type'] ?? '').toString().toLowerCase();
        final status = (data['status'] ?? '').toString().toLowerCase();
        final isRej = status == 'rejected' || type.contains('rejected');
        final title = (data['title'] ?? '').toString().trim();
        final body = (data['body'] ?? '').toString().trim();
        final msg = body.isNotEmpty
            ? (title.isNotEmpty ? '$title — $body' : body)
            : (isRej
                ? 'Verification rejected. Check reason and resubmit valid documents.'
                : 'Verification status updated!');
        _scaffoldMessengerKey.currentState
          ?..clearSnackBars()
          ..showSnackBar(
            SnackBar(
              content: Text(msg),
              backgroundColor:
                  isRej ? const Color(0xFFB91C1C) : const Color(0xFF15803D),
              duration: const Duration(seconds: 5),
              behavior: SnackBarBehavior.floating,
            ),
          );
      }
    });

    if (AppConfig.isPartnerApp) {
      _newStoreOrderSub ??=
          NotificationService.onNewStoreOrder.stream.listen((data) async {
        final ctx = _router.routerDelegate.navigatorKey.currentContext;
        if (ctx == null || !ctx.mounted) return;
        final res = await StoreOrderAlarmDialog.showOnceIfUnseen(ctx, data);
        if (res != null && mounted) {
          unawaited(taskProvider.fetchMyTasks());
        }
      });
    }

    _taskCancelledSub ??= NotificationService.onTaskCancelled.stream.listen((data) {
      final taskId = data['task_id']?.toString() ?? '';
      if (taskId.isNotEmpty) {
        DeliveryAcceptanceMonitor.instance.cancelTask(taskId);
        try {
          taskProvider.clearTaskFromCache(taskId);
        } catch (_) {}
      }
    });

    // Auto-redirect task poster to live tracking screen when a helper accepts their task.
    _taskAcceptedSub ??= NotificationService.onTaskAccepted.stream.listen((data) {
      final taskId = data['task_id']?.toString() ?? '';
      if (taskId.isEmpty) return;
      DeliveryAcceptanceMonitor.instance.cancelTask(taskId);
      if (_authProvider?.status == AuthStatus.authenticated) {
        _router.push('/poster-task-in-progress/$taskId');
      }
    });

    // Show in-app popup when a task_completed / verify_and_pay event arrives
    // while the poster is actively using the app (never if already paid/done).
    _taskCompletedSub ??= NotificationService.onTaskCompleted.stream.listen((data) async {
      final taskId = data['task_id']?.toString() ?? '';
      if (taskId.isEmpty) return;
      Task? fetchedTask;
      try {
        fetchedTask = await taskProvider.getTaskDetail(taskId);
        const alreadySettled = {
          'payment_released',
          'paid',
          'verified',
          'done',
          'finished',
          'cancelled',
          'poster_cancelled',
        };
        if (fetchedTask != null && alreadySettled.contains(fetchedTask.status)) {
          return;
        }
      } catch (_) {}

      final isPrepaidEscrow = fetchedTask != null &&
          (fetchedTask.isPrepaid ||
              fetchedTask.orderType == 'store_delivery' ||
              Task.isGroceryOrShoppingCategory(fetchedTask.category));

      final navKey = _router.routerDelegate.navigatorKey;
      final ctx = navKey.currentContext;
      if (ctx == null || !ctx.mounted) return;
      showDialog<void>(
        context: ctx,
        builder: (dialogCtx) => AlertDialog(
          title: Row(
            children: [
              const Icon(Icons.check_circle_rounded, color: Color(0xFF4CAF50)),
              const SizedBox(width: 8),
              Text(isPrepaidEscrow ? 'Order Delivered!' : 'Task Completed!'),
            ],
          ),
          content: Text(
            isPrepaidEscrow
                ? 'Your order has been delivered by the Partner.\n'
                    'Please check the delivery proof image and tap Verify to release payout.'
                : 'Your task has been completed by the Partner.\n'
                    'Please verify the work and complete confirmation/payment.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogCtx).pop(),
              child: const Text('Later'),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF4CAF50),
                foregroundColor: Colors.white,
              ),
              onPressed: () {
                Navigator.of(dialogCtx).pop();
                _router.push('/poster-task-in-progress/$taskId');
              },
              child: Text(isPrepaidEscrow ? 'Verify Proof' : 'Verify & Pay Now'),
            ),
          ],
        ),
      );
    });
  }

  Future<void> _handleNotifTap(Map<String, dynamic> data) async {
    // Resolve task ID — check all common key names the backend may send.
    final taskId = data['task_id']?.toString()
        ?? data['taskId']?.toString()
        ?? data['id']?.toString();
    final type = data['type']?.toString() ?? '';

    // Poster live-tracking notification types → Poster's Task In Progress screen.
    const posterTrackingTypes = {
      'task_accepted',
      'task_completed',
      'verify_and_pay',
      'store_order_accepted',
      'store_order_packed',
      'order_picked_up',
    };
    // Helper in-progress notification types → Helper's Task In Progress screen.
    const inProgressTypes = {
      'task_assigned',       // helper just accepted
      'task_started',
      'task_completed_helper',
      'task_verify_sent',
      'order_picked_up_partner',
      'time_slot_reminder',
    };
    // Notification types that map to the browse / detail view.
    const matchedTypes = {
      'task_matched',
      'matched_task',
      'skill_matched',
      'nearby_task',
      'task_updated',
    };
    // Wallet-specific notification types that should open the wallet screen.
    const walletTypes = {
      'wallet_topup', 'wallet_credited',
      'payment_released', 'payment_received', 'payment_done',
      'withdrawal_requested', 'withdrawal_approved', 'withdrawal_rejected',
      'penalty_deducted', 'release_penalty', 'task_abandoned_penalty',
    };
    // Admin notification types — navigate to the notifications screen.
    const adminTypes = {
      'account_suspended', 'admin_suspended',
      'account_banned', 'admin_banned',
      'account_restored',
      'admin_warning', 'admin_message',
      'admin_balance_adjusted',
    };

    // task_expired: only mark as read — no navigation (task no longer exists).
    if (type == 'task_expired') {
      if (_authProvider?.status == AuthStatus.authenticated &&
          taskId != null && taskId.isNotEmpty) {
        try {
          final ctx = _router.routerDelegate.navigatorKey.currentContext;
          if (ctx != null) {
            ctx.read<NotificationProvider>().markReadByTaskId(taskId);
          }
        } catch (_) {}
      }
      return;
    }

    // Notification types whose task has been deleted — navigate to Home
    // instead of trying to open a non-existent task detail.
    // Use go() for shell tab routes to avoid the navigator key assertion.
    const deletedTaskTypes = {
      'task_cancelled_confirmation',
      'task_cancelled_by_poster',
      'task_cancelled',
      'poster_cancelled',
      'task_final_completed_poster',
    };
    // Shell tab routes must use go() not push() — push() on an already-mounted
    // ShellRoute child throws '!keyReservation.contains(key)'.
    const shellTabRoutes = {'/my-tasks', '/home', '/browse', '/partner-stores', '/profile'};

    if ((type == 'new_store_order' || type == 'store_otp_verified') &&
        AppConfig.isPartnerApp) {
      if (_authProvider?.status == AuthStatus.authenticated) {
        _router.push('/store-hub');
      } else {
        _pendingNavPath = '/store-hub';
      }
      return;
    }

    if (walletTypes.contains(type)) {
      if (_authProvider?.status == AuthStatus.authenticated) {
        _router.push('/wallet');
      } else {
        _pendingNavPath = '/wallet';
      }
      return;
    }

    if (type == 'delivery_reached_store') {
      if (_authProvider?.status == AuthStatus.authenticated) {
        _router.push(
          AppConfig.isPartnerApp
              ? '/store-hub'
              : (taskId != null && taskId.isNotEmpty
                  ? '/poster-task-in-progress/$taskId'
                  : '/my-tasks'),
        );
      }
      return;
    }

    var verificationRoute = NotificationService.resolveVerificationRoute(
      type,
      status: data['status']?.toString(),
    );
    if (verificationRoute != null &&
        _authProvider?.status == AuthStatus.authenticated) {
      await _authProvider!.refreshUser();
      if (!mounted) return;
      if (AppConfig.isPartnerApp &&
          _authProvider?.user?.isPartnerOnboardingVerified == true) {
        verificationRoute = '/home';
      }
    }

    const chatTypes = {'chat', 'chat_message'};
    String destination;
    if (verificationRoute != null) {
      destination = verificationRoute;
    } else if (deletedTaskTypes.contains(type)) {
      destination = '/home';
    } else if (chatTypes.contains(type) && taskId != null && taskId.isNotEmpty) {
      destination = '/chat/$taskId';
    } else if (taskId != null && taskId.isNotEmpty) {
      destination = posterTrackingTypes.contains(type)
          ? '/poster-task-in-progress/$taskId'
          : inProgressTypes.contains(type)
              ? '/task-in-progress/$taskId'
              : '/task/$taskId';
    } else {
      // No task ID in the FCM payload — pick the most appropriate screen.
      if (adminTypes.contains(type)) {
        destination = '/notifications';
      } else if (matchedTypes.contains(type)) {
        destination = '/browse'; // Matched-task alerts → browse for the task
      } else if (walletTypes.contains(type) || type.contains('payment')) {
        destination = '/wallet';
      } else if (type.isNotEmpty) {
        destination = '/my-tasks';
      } else {
        destination = '/notifications';
      }
    }

    // If the user is already authenticated, navigate immediately.
    // Otherwise, store the path and navigate once auth resolves.
    if (_authProvider?.status == AuthStatus.authenticated) {
      // Shell tab routes must use go() to avoid the navigator key assertion.
      if (shellTabRoutes.contains(destination)) {
        _router.go(destination);
      } else {
        _router.push(destination);
      }
      // Mark the corresponding in-app notification as read so the bell badge
      // and notification list stay in sync when the user opened via FCM tap.
      if (taskId != null && taskId.isNotEmpty) {
        try {
          final ctx = _router.routerDelegate.navigatorKey.currentContext;
          if (ctx != null && ctx.mounted) {
            ctx.read<NotificationProvider>().markReadByTaskId(taskId);
          }
        } catch (_) {}
      }
    } else {
      _pendingNavPath = destination;
    }
  }

  void _syncServicesWithAuth() {
    final auth = _authProvider;
    final tp = _taskProvider;
    if (auth == null || tp == null) return;
    TaskOfferQueueService.instance.attach(
      user: auth.status == AuthStatus.authenticated ? auth.user : null,
      isHelperMode: AppConfig.isPartnerApp,
      authToken: StorageService.getToken(),
      fetchTaskDetail: tp.getTaskDetail,
      acceptTask: tp.acceptTask,
      syncLocation: auth.updateUserLocation,
      hasActiveAcceptedTask: () => tp.hasActiveAcceptedTask,
      getAcceptError: () => tp.error,
      isAcceptTakenByAnother: () => tp.lastAcceptTakenByAnother,
      onBlockedMessage: (msg) {
        _scaffoldMessengerKey.currentState
          ?..clearSnackBars()
          ..showSnackBar(
            SnackBar(
              content: Text(msg),
              backgroundColor: const Color(0xFFDC2626),
              behavior: SnackBarBehavior.floating,
            ),
          );
      },
      onAcceptedNavigate: (taskId) {
        if (mounted) _router.push('/task-in-progress/$taskId');
      },
    );
    if (AppConfig.isPartnerApp &&
        auth.status == AuthStatus.authenticated &&
        auth.user?.isStorePartner == true) {
      unawaited(_checkPendingStoreOrders());
    }
    if (!AppConfig.isPartnerApp && auth.status == AuthStatus.authenticated) {
      Future.delayed(const Duration(milliseconds: 1500), () {
        if (mounted) unawaited(_checkPendingStoreCheckoutRecovery());
      });
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed &&
        !AppConfig.isPartnerApp &&
        _authProvider?.status == AuthStatus.authenticated) {
      Future.delayed(const Duration(milliseconds: 1600), () {
        if (mounted) unawaited(_checkPendingStoreCheckoutRecovery());
      });
    }
  }

  Future<void> _checkPendingStoreCheckoutRecovery() async {
    if (_recoveringGlobalStoreCheckout ||
        PartnerStorePriceBreakdownScreen.isActiveScreen) {
      return;
    }
    final pending = StorageService.getPendingStoreCheckout();
    if (pending == null) return;
    final orderId = (pending['razorpayOrderId'] ?? '').toString().trim();
    final storeId = int.tryParse((pending['storeId'] ?? '').toString()) ?? 0;
    final dropLat = double.tryParse((pending['dropLat'] ?? '').toString());
    final dropLng = double.tryParse((pending['dropLng'] ?? '').toString());
    final dropAddress = (pending['dropAddress'] ?? '').toString();
    final itemsRaw = pending['items'];
    if (orderId.isEmpty ||
        storeId <= 0 ||
        dropLat == null ||
        dropLng == null ||
        itemsRaw is! List) {
      await StorageService.clearPendingStoreCheckout();
      return;
    }

    _recoveringGlobalStoreCheckout = true;
    try {
      final items = itemsRaw
          .map((e) => Map<String, dynamic>.from(e as Map))
          .toList();
      final res = await PartnerApiService.verifyOrRecoverStoreOrder(
        storeId: storeId,
        items: items,
        dropLat: dropLat,
        dropLng: dropLng,
        dropAddress: dropAddress,
        razorpayOrderId: orderId,
      );
      if (res['success'] == true) {
        await StorageService.clearPendingStoreCheckout();
        if (!mounted) return;
        unawaited(_taskProvider?.fetchMyTasks());
        final taskId = int.tryParse((res['taskId'] ?? '').toString()) ?? 0;
        final amountPaid =
            double.tryParse((pending['amountPaid'] ?? res['escrowHeld'] ?? 0).toString()) ??
                0;
        final storeName =
            (pending['storeName'] ?? res['storeName'] ?? 'Partner Store').toString();
        final ctx = _router.routerDelegate.navigatorKey.currentContext;
        if (ctx != null && ctx.mounted) {
          await PaymentCompletedDialog.show(
            ctx,
            amount: amountPaid,
            subtitle:
                'Order sent to $storeName. Tap Continue to view live order progress.',
            primaryLabel: 'Continue to Task Progress',
          );
        }
        if (mounted && taskId > 0) {
          _router.go('/poster-task-in-progress/$taskId');
        }
      } else if (res['status'] == 'pending') {
        await StorageService.clearPendingStoreCheckout();
      }
    } catch (_) {
    } finally {
      _recoveringGlobalStoreCheckout = false;
    }
  }

  Future<void> _checkPendingStoreOrders() async {
    try {
      final stores = await PartnerApiService.getMyStores();
      for (final st in stores) {
        final sid = int.tryParse((st['id'] ?? '').toString()) ?? 0;
        if (sid <= 0) continue;
        final orders = await PartnerApiService.getStoreOrders(sid);
        for (final ord in orders) {
          if (ord['status'] == 'pending_store_acceptance') {
            NotificationService.onNewStoreOrder.add(Map<String, dynamic>.from(ord));
            return;
          }
        }
      }
    } catch (_) {}
  }

  void _onTasksChanged() {
    final tp = _taskProvider;
    if (tp == null) return;
    TimeSlotReminderService.instance.updateAcceptedTasks(tp.myAcceptedTasks);
  }

  void _onAuthChanged() {
    _router.refresh();
    _syncServicesWithAuth();
    // Navigate to a deferred notification destination now that auth is ready.
    if (_authProvider?.status == AuthStatus.authenticated &&
        _pendingNavPath != null) {
      final path = _pendingNavPath!;
      _pendingNavPath = null;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _router.push(path);
      });
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _authProvider?.removeListener(_onAuthChanged);
    _taskProvider?.removeListener(_onTasksChanged);
    _notifSub?.cancel();
    _taskCompletedSub?.cancel();
    _taskAcceptedSub?.cancel();
    _taskCancelledSub?.cancel();
    _taskUpdatedSub?.cancel();
    _verificationSub?.cancel();
    _newStoreOrderSub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp.router(
      title: AppConfig.appDisplayName,
      scaffoldMessengerKey: _scaffoldMessengerKey,
      debugShowCheckedModeBanner: false,
      theme: AppTheme.lightTheme,
      themeMode: ThemeMode.light,
      routeInformationProvider: _router.routeInformationProvider,
      routeInformationParser: _router.routeInformationParser,
      routerDelegate: _router.routerDelegate,
      backButtonDispatcher: _backButtonDispatcher,
      builder: (context, child) {
        return PopScope(
          canPop: false,
          onPopInvokedWithResult: (bool didPop, dynamic result) async {
            if (didPop) return;
            await AppNavigationHandler.handleBackPress();
          },
          child: Stack(
            children: [
              if (child != null) child,
              ListenableBuilder(
                listenable: TaskOfferQueueService.instance,
                builder: (context, _) {
                  if (TaskOfferQueueService.instance.visibleStack.isEmpty) {
                    return const SizedBox.shrink();
                  }
                  return Overlay(
                    initialEntries: [
                      OverlayEntry(
                        builder: (_) => const TaskOfferOverlay(),
                      ),
                    ],
                  );
                },
              ),
            ],
          ),
        );
      },
    );
  }
}
