import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:workmate4u/shared/models/grocery_item.dart';
import 'package:workmate4u/shared/models/task.dart';
import 'package:workmate4u/shared/models/user.dart';
import 'package:workmate4u/shared/providers/auth_provider.dart';
import 'package:workmate4u/shared/providers/task_provider.dart';
import 'package:workmate4u/shared/providers/wallet_provider.dart';
import 'package:workmate4u/shared/features/auth/register_screen.dart';
import 'package:workmate4u/features/partner/browse_jobs/task_detail_screen.dart';
import 'package:workmate4u/features/poster/tracking/edit_task_screen.dart';
import 'package:workmate4u/features/poster/post_task/post_task_screen.dart';
import 'package:workmate4u/features/partner/services/delivery_acceptance_monitor.dart';
import 'package:workmate4u/core/notifications/notification_service.dart';
import 'package:workmate4u/core/storage/storage_service.dart';
import 'package:workmate4u/features/partner/services/task_offer_queue_service.dart';
import 'package:workmate4u/features/partner/services/time_slot_reminder_service.dart';
import 'package:workmate4u/features/partner/verification/document_camera_screen.dart';
import 'package:workmate4u/shared/widgets/profile_mode_switch_dialog.dart';
import 'package:workmate4u/shared/widgets/task_card.dart';
import 'package:workmate4u/features/partner/execution/task_offer_overlay.dart';
import 'package:workmate4u/shared/widgets/task_price_breakdown_card.dart';
import 'package:workmate4u/shared/widgets/wallet_balance_guard.dart';

void main() {
  group('1.59:1 Document Camera & 59s Boost Payload', () {
    test('kIdCardAspectRatio follows ISO ID-1 (85.60 / 53.98 ≈ 1.586)', () {
      expect(kIdCardAspectRatio, closeTo(1.5858, 0.002));
    });

    test('buildBoostUpdatePayload includes full required task fields', () {
      final payload = DeliveryAcceptanceMonitor.buildBoostUpdatePayload(
        newBudget: 180,
        taskTitle: 'Delivery to Andheri',
        taskDescription: 'Pickup parcel and drop safely',
        taskCategory: 'delivery',
        taskAddress: 'Bandra West',
        taskLat: 19.06,
        taskLng: 72.83,
        serviceCharge: 12,
      );
      expect(payload['title'], 'Delivery to Andheri');
      expect(payload['description'], 'Pickup parcel and drop safely');
      expect(payload['category'], 'delivery');
      expect(payload['price'], 180);
      expect(payload['budget'], 180);
      expect((payload['location'] as Map)['lat'], 19.06);
    });
  });

  group('PostTaskScreen removes manual Task Title', () {
    testWidgets('does not render Task Title input field', (tester) async {
      SharedPreferences.setMockInitialValues({});
      await StorageService.init();

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider(create: (_) => AuthProvider()),
            ChangeNotifierProvider(create: (_) => TaskProvider()),
          ],
          child: const MaterialApp(home: PostTaskScreen()),
        ),
      );
      await tester.pump();
      expect(find.text('Task Title'), findsNothing);
      expect(find.widgetWithText(TextFormField, 'Task Title'), findsNothing);
    });
  });

  group('TaskOfferQueueService 10s Offer, Radius, Stack, Swipe & Ignore Throttle', () {
    User verifiedHelper({List<String> skills = const ['Cleaning', 'Electrician', 'Groceries', 'Delivery']}) {
      return User(
        id: 'helper_1',
        name: 'Ramesh',
        email: 'r@example.com',
        skills: skills,
        isKycVerified: true,
        kycStatus: 'approved',
        profileMode: 'helper',
        createdAt: DateTime(2026, 1, 1),
      );
    }

    test('enforces 10 km for Repair/Home/Grocery and 30 km for Delivery', () async {
      final queue = TaskOfferQueueService.testable()..disablePersistenceForTest();
      queue.attach(
        user: verifiedHelper(),
        isHelperMode: true,
        authToken: 'tok',
      );

      // 19.0760, 72.8777 (Mumbai) -> ~12 km away for electrician (> 10 km -> rejected)
      final farRepair = await queue.handleIncomingOfferMap(
        {
          'task_id': 't_far_rep',
          'posted_by': 'poster_9',
          'title': 'Electrician Visit',
          'category': 'electrician',
          'price': 120,
          'lat': 19.185,
          'lng': 72.8777,
        },
        helperLatOverride: 19.0760,
        helperLngOverride: 72.8777,
      );
      expect(farRepair, isFalse);

      // ~22 km away for delivery (<= 30 km -> accepted!)
      final deliveryIn30Km = await queue.handleIncomingOfferMap(
        {
          'task_id': 't_deliv_22',
          'posted_by': 'poster_9',
          'title': 'Delivery Parcel',
          'category': 'delivery',
          'price': 210,
          'lat': 19.274,
          'lng': 72.8777,
        },
        helperLatOverride: 19.0760,
        helperLngOverride: 72.8777,
      );
      expect(deliveryIn30Km, isTrue);
      expect(queue.topOffer?.taskId, 't_deliv_22');
      queue.dispose();
    });

    test('blocks unverified skill helpers and tracks ignore throttling + fast-accept reset', () async {
      final queue = TaskOfferQueueService.testable()..disablePersistenceForTest();
      queue.attach(
        user: verifiedHelper(skills: ['Cooking']), // does NOT have Plumbing skill
        isHelperMode: true,
        authToken: 'tok',
      );

      final mismatched = await queue.handleIncomingOfferMap({
        'task_id': 't_plumb',
        'posted_by': 'p1',
        'title': 'Plumbing Visit',
        'category': 'plumbing',
        'price': 120,
      });
      expect(mismatched, isFalse);

      // Re-attach with Cleaning skill
      queue.attach(
        user: verifiedHelper(skills: ['Cleaning']),
        isHelperMode: true,
        authToken: 'tok',
      );
      await queue.recordIgnore();
      await queue.recordIgnore();
      await queue.recordIgnore();
      expect(queue.isThrottledForLowAcceptance, isTrue);

      await queue.recordFastAccept();
      expect(queue.isThrottledForLowAcceptance, isFalse);
      queue.dispose();
    });

    test('task_taken marks active visible card as missed', () async {
      final queue = TaskOfferQueueService.testable()..disablePersistenceForTest();
      queue.attach(
        user: verifiedHelper(),
        isHelperMode: true,
        authToken: 'tok',
      );

      await queue.handleIncomingOfferMap({
        'task_id': 't_race',
        'posted_by': 'p2',
        'title': 'Home Cleaning',
        'category': 'cleaning',
        'price': 258,
      });
      expect(queue.topOffer?.taskId, 't_race');
      expect(queue.topOffer?.isMissed, isFalse);

      queue.handleTaskTaken('t_race');
      expect(queue.topOffer?.isMissed, isTrue);
      queue.dispose();
    });
  });

  group('Time Slot Badges & Reminders', () {
    test('extractTimeSlot and parseSlotStartForDate parse Home slots accurately', () {
      final ref = DateTime(2026, 12, 3, 8, 45);
      final parsedStart = TimeSlotReminderService.parseSlotStartForDate('9-11 AM', ref);
      expect(parsedStart, DateTime(2026, 12, 3, 9, 0));
      expect(TimeSlotReminderService.isWithinReminderWindow(ref, parsedStart!), isTrue);
      expect(
        TimeSlotReminderService.isWithinReminderWindow(
          DateTime(2026, 12, 3, 7, 0),
          parsedStart,
        ),
        isFalse,
      );
    });

    testWidgets('TaskCard renders Time Slot chip for scheduled Home task', (tester) async {
      final task = Task(
        id: 't1',
        title: 'Home Cleaning Service',
        description:
            '• Service Option: 1BHK Cleaning\n• Time Slot: 9-11 AM\n• Hours: 2 hrs\n[HOME_BOOKING]{"category":"cleaning","packageId":"1bhk","packageLabel":"1BHK Cleaning","hourlyRate":129,"hours":2,"startTime":"9:00 AM","timeRange":"9-11 AM","boost":0}[/HOME_BOOKING]',
        category: 'cleaning',
        budget: 258,
        status: 'active',
        posterId: 'p1',
        posterName: 'Poster',
        latitude: 19.07,
        longitude: 72.87,
        createdAt: DateTime(2026, 12, 3),
        expiresAt: DateTime(2026, 12, 4),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: TaskCard(task: task, onTap: () {}),
          ),
        ),
      );

      expect(find.text('9-11 AM'), findsOneWidget);
    });

    testWidgets('TaskOfferOverlay renders 10s offer, Accept Now, swipe stack, and missed banner',
        (tester) async {
      final queue = TaskOfferQueueService.testable()..disablePersistenceForTest();
      queue.attach(
        user: User(
          id: 'h1',
          name: 'Helper',
          email: 'h@example.com',
          skills: ['Electrician', 'Cleaning'],
          isKycVerified: true,
          kycStatus: 'approved',
          profileMode: 'helper',
          createdAt: DateTime(2026, 1, 1),
        ),
        isHelperMode: true,
        authToken: 'tok',
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Stack(
              children: [
                const SizedBox.expand(),
                Positioned(
                  top: 0,
                  left: 0,
                  right: 0,
                  child: TaskOfferOverlay(service: queue),
                ),
              ],
            ),
          ),
        ),
      );

      await queue.handleIncomingOfferMap({
        'task_id': 't_overlay_1',
        'posted_by': 'p1',
        'title': 'Electrician Visit',
        'category': 'electrician',
        'price': 120,
      });
      await tester.pump();
      expect(find.textContaining('TASK AVAILABLE • 10s'), findsOneWidget);
      expect(find.text('Accept Now'), findsOneWidget);

      queue.handleTaskTaken('t_overlay_1');
      await tester.pump();
      expect(find.text('You missed this task'), findsOneWidget);

      // Flush pending 2.4s missed timer cleanly before widget dispose.
      await tester.pump(const Duration(seconds: 3));
      queue.dispose();
    });

    testWidgets('RegisterScreen shows GPS location tracing consent checkbox',
        (tester) async {
      SharedPreferences.setMockInitialValues({});
      await StorageService.init();

      await tester.pumpWidget(
        ChangeNotifierProvider(
          create: (_) => AuthProvider(),
          child: const MaterialApp(home: RegisterScreen()),
        ),
      );
      await tester.tap(find.text('Register with email instead'));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('consent to GPS location tracing'),
        findsOneWidget,
      );
    });

    testWidgets('EditTaskScreen hides Task Title, PriceBreakdown shows GST note & Wallet Guard validates balance',
        (tester) async {
      final sampleTask = Task(
        id: 't_edit_1',
        title: 'Home Cleaning Service',
        description: 'Cleaning in Andheri',
        category: 'cleaning',
        budget: 258,
        status: 'active',
        posterId: 'p1',
        posterName: 'Poster',
        latitude: 19.1,
        longitude: 72.85,
        createdAt: DateTime(2026, 12, 3),
        expiresAt: DateTime(2026, 12, 4),
      );

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider(create: (_) => AuthProvider()),
            ChangeNotifierProvider(create: (_) => TaskProvider()),
            ChangeNotifierProvider(create: (_) => WalletProvider()),
          ],
          child: MaterialApp(home: EditTaskScreen(task: sampleTask)),
        ),
      );
      await tester.pump();
      expect(find.text('Task Title'), findsNothing);

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: TaskPriceBreakdownCard(
                budget: 200,
                posterFee: 12,
                totalCost: 212,
              ),
            ),
          ),
        ),
      );
      expect(find.text(kPlatformFeeExclusionNote), findsOneWidget);

      expect(hasSufficientBalanceForTask(199, 200), isFalse);
      expect(hasSufficientBalanceForTask(200, 200), isTrue);
      expect(hasSufficientBalanceForTask(500, 200), isTrue);

      final legacyElec = Task.fromJson({
        'id': 'rep_1',
        'title': 'Electrician Visiting Fee',
        'description': 'Inspection',
        'category': 'electrician',
        'price': 199,
        'status': 'active',
        'created_at': '2026-12-03T00:00:00Z',
      });
      final legacyCarp = Task.fromJson({
        'id': 'rep_2',
        'title': 'Carpenter Visiting Fee',
        'description': 'Inspection',
        'category': 'carpentry',
        'price': 249,
        'status': 'active',
        'created_at': '2026-12-03T00:00:00Z',
      });
      final legacyVeh = Task.fromJson({
        'id': 'rep_3',
        'title': 'Mechanic Visiting Fee',
        'description': 'Inspection',
        'category': 'vehicle',
        'price': 299,
        'status': 'active',
        'created_at': '2026-12-03T00:00:00Z',
      });
      expect(legacyElec.budget, 120.0);
      expect(legacyCarp.budget, 149.0);
      expect(legacyVeh.budget, 179.0);
    });

    test('Shopping category pricing matches Grocery category suggestions', () {
      expect(Task.minBudgetForCategory('shopping'), 50.0);
      expect(Task.minBudgetForCategory('groceries'), 50.0);
      final shopSug = Task.getBudgetSuggestion('shopping', distanceKm: 3.0);
      final groSug = Task.getBudgetSuggestion('groceries', distanceKm: 3.0);
      expect(shopSug.suggestedBudget, groSug.suggestedBudget);
      expect(shopSug.maxBudget, groSug.maxBudget);
    });
  });

  group('Grocery TaskDetailScreen & Active Task Switch Guard', () {
    testWidgets('Grocery TaskDetailScreen renders cleanly without white screen', (tester) async {
      SharedPreferences.setMockInitialValues({});
      await StorageService.init();

      final groceryTask = Task(
        id: 'gro_1',
        title: 'Fresh Vegetables & Milk',
        description: 'Deliver fresh groceries safely.',
        category: 'groceries',
        budget: 140,
        status: 'active',
        posterId: 'poster_99',
        posterName: 'Anita',
        latitude: 12.9716,
        longitude: 77.5946,
        pickupAddress: 'Reliance Fresh, Indiranagar',
        dropAddress: '100 Feet Road, Indiranagar',
        address: '100 Feet Road, Indiranagar',
        groceryItems: [
          SelectedGroceryItem(
            id: 'milk_1',
            name: 'Milk',
            category: 'Dairy',
            imageUrl: '',
            emoji: '🥛',
            qty: '2',
            litr: '1',
            rupee: '60',
          ),
        ],
        createdAt: DateTime(2026, 12, 3),
      );

      final fakeTasks = _TestTaskProvider(detailResult: groceryTask, activeTask: null);
      final fakeAuth = _TestAuthProvider(helperMode: true);

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<AuthProvider>.value(value: fakeAuth),
            ChangeNotifierProvider<TaskProvider>.value(value: fakeTasks),
            ChangeNotifierProvider<WalletProvider>(create: (_) => WalletProvider()),
          ],
          child: const MaterialApp(home: TaskDetailScreen(taskId: 'gro_1')),
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.textContaining('Reliance Fresh, Indiranagar'), findsOneWidget);
      expect(find.textContaining('100 Feet Road, Indiranagar'), findsWidgets);
      expect(find.textContaining('1 Item'), findsOneWidget);
      expect(find.textContaining('Milk'), findsWidgets);
    });

    testWidgets('Grocery TaskDetailScreen with empty items falls back gracefully', (tester) async {
      SharedPreferences.setMockInitialValues({});
      await StorageService.init();

      final emptyGrocery = Task(
        id: 'gro_empty',
        title: 'Quick Grocery Run',
        description: 'Please pick up household essentials from the store.',
        category: 'groceries',
        budget: 90,
        status: 'active',
        posterId: 'poster_99',
        posterName: 'Anita',
        latitude: 12.9141,
        longitude: 77.6380,
        address: 'HSR Layout Sector 2',
        createdAt: DateTime(2026, 12, 3),
      );

      final fakeTasks = _TestTaskProvider(detailResult: emptyGrocery, activeTask: null);
      final fakeAuth = _TestAuthProvider(helperMode: true);

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<AuthProvider>.value(value: fakeAuth),
            ChangeNotifierProvider<TaskProvider>.value(value: fakeTasks),
            ChangeNotifierProvider<WalletProvider>(create: (_) => WalletProvider()),
          ],
          child: const MaterialApp(home: TaskDetailScreen(taskId: 'gro_empty')),
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.textContaining('Please pick up household essentials'), findsOneWidget);
    });

    testWidgets('TaskOfferOverlay inside Overlay triggers zero No Overlay errors on close', (tester) async {
      SharedPreferences.setMockInitialValues({});
      await StorageService.init();

      final q = TaskOfferQueueService.testable()..disablePersistenceForTest();
      q.attach(
        user: User(
          id: 'helper_overlay',
          name: 'Vikram',
          email: 'v@example.com',
          skills: const ['Groceries', 'Shopping'],
          isKycVerified: true,
          kycStatus: 'approved',
          profileMode: 'helper',
          createdAt: DateTime(2026, 1, 1),
        ),
        isHelperMode: true,
        authToken: 'tok',
      );
      await q.handleIncomingOfferMap(
        {
          'task_id': 'offer_overlay_1',
          'posted_by': 'poster_1',
          'category': 'groceries',
          'title': 'Grocery Basket',
          'description': 'Deliver milk and bread',
          'price': 90,
          'lat': 19.08,
          'lng': 72.88,
          'address': 'Andheri',
        },
        helperLatOverride: 19.0760,
        helperLngOverride: 72.8777,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Stack(
              children: [
                const Center(child: Text('Home')),
                Overlay(
                  initialEntries: [
                    OverlayEntry(
                      builder: (_) => Align(
                        alignment: Alignment.topCenter,
                        child: TaskOfferOverlay(service: q),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 50));

      expect(find.byIcon(Icons.close_rounded), findsOneWidget);
      await tester.tap(find.byIcon(Icons.close_rounded));
      await tester.pump();
      expect(tester.takeException(), isNull);
      q.dispose();
    });

    testWidgets('Helper with active accepted task cannot switch to Poster mode', (tester) async {
      final activeTask = Task(
        id: 'active_1',
        title: 'Running Repair',
        description: 'Fixing pipe',
        category: 'plumbing',
        budget: 250,
        status: 'accepted',
        posterId: 'poster_2',
        posterName: 'Raj',
        latitude: 19.0760,
        longitude: 72.8777,
        createdAt: DateTime(2026, 12, 3),
      );
      final fakeAuth = _TestAuthProvider(helperMode: true);
      final fakeTasks = _TestTaskProvider(detailResult: activeTask, activeTask: activeTask);
      bool? dialogResult;

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<AuthProvider>.value(value: fakeAuth),
            ChangeNotifierProvider<TaskProvider>.value(value: fakeTasks),
          ],
          child: MaterialApp(
            home: Builder(
              builder: (ctx) => Scaffold(
                body: ElevatedButton(
                  onPressed: () async {
                    dialogResult = await showProfileModeSwitchDialog(
                      ctx,
                      targetMode: 'poster',
                    );
                  },
                  child: const Text('Switch'),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Switch'));
      await tester.pumpAndSettle();

      expect(find.text('Active Task in Progress'), findsOneWidget);
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      expect(dialogResult, isFalse);
    });

    test('Shopping category enables Store Pickup & Delivery Address navigation route', () {
      final shoppingTask = Task(
        id: 'shop_nav_1',
        title: 'Mall Shopping',
        description: 'Pick up items',
        category: 'shopping',
        budget: 140,
        status: 'accepted',
        posterId: 'p1',
        posterName: 'Neha',
        latitude: 19.0760,
        longitude: 72.8777,
        pickupAddress: 'Phoenix Marketcity Store',
        dropAddress: 'Powai Lake Apartment 402',
        address: 'Powai Lake Apartment 402',
        createdAt: DateTime(2026, 12, 3),
      );
      expect(shoppingTask.isDeliveryCategory, isTrue);
      expect(Task.isGroceryOrShoppingCategory(shoppingTask.category), isTrue);
      expect(shoppingTask.effectivePickupAddress, 'Phoenix Marketcity Store');
      expect(shoppingTask.effectiveDropAddress, 'Powai Lake Apartment 402');
    });

    testWidgets('Offer popup Option C disappears automatically when 10s timer ends', (tester) async {
      SharedPreferences.setMockInitialValues({});
      await StorageService.init();

      final q = TaskOfferQueueService.testable()..disablePersistenceForTest();
      q.attach(
        user: User(
          id: 'helper_timer',
          name: 'Vikram',
          email: 'v@example.com',
          skills: const ['Groceries', 'Shopping'],
          isKycVerified: true,
          kycStatus: 'approved',
          profileMode: 'helper',
          createdAt: DateTime(2026, 1, 1),
        ),
        isHelperMode: true,
        authToken: 'tok',
      );
      await q.handleIncomingOfferMap(
        {
          'task_id': 'offer_expire_1',
          'posted_by': 'poster_1',
          'category': 'shopping',
          'title': 'Express Mall Pickup',
          'description': 'Pick up order',
          'price': 120,
          'lat': 19.08,
          'lng': 72.88,
        },
        helperLatOverride: 19.0760,
        helperLngOverride: 72.8777,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Stack(
              children: [
                const Center(child: Text('Home')),
                Overlay(
                  initialEntries: [
                    OverlayEntry(
                      builder: (_) => Align(
                        alignment: Alignment.topCenter,
                        child: TaskOfferOverlay(service: q),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.byType(BackdropFilter), findsOneWidget);
      expect(find.textContaining('TASK AVAILABLE'), findsOneWidget);
      expect(find.text('Accept Now'), findsOneWidget);

      // Advance full 10 seconds so timer expires -> card disappears cleanly.
      for (int i = 0; i < 10; i++) {
        await tester.pump(const Duration(seconds: 1));
      }
      expect(q.visibleStack, isEmpty);
      expect(find.text('Accept Now'), findsNothing);
      q.dispose();
    });

    group('Verification FCM Notification Routing', () {
      test('vehicle verification notifications resolve to /vehicle-verification', () {
        expect(
          NotificationService.isVerificationNotification('vehicle_verification_approved'),
          isTrue,
        );
        expect(
          NotificationService.isVerificationNotification('vehicle_verification_rejected'),
          isTrue,
        );
        expect(
          NotificationService.resolveVerificationRoute('vehicle_verification_approved'),
          '/vehicle-verification',
        );
        expect(
          NotificationService.resolveVerificationRoute('vehicle_verification_rejected'),
          '/vehicle-verification',
        );
      });

      test('physical onboarding notifications resolve to /physical-onboarding and non-verification return null', () {
        expect(
          NotificationService.isVerificationNotification('physical_onboarding_approved'),
          isTrue,
        );
        expect(
          NotificationService.resolveVerificationRoute('physical_onboarding_approved'),
          '/physical-onboarding',
        );
        expect(
          NotificationService.resolveVerificationRoute('physical_onboarding_rejected'),
          '/physical-onboarding',
        );
        expect(NotificationService.isVerificationNotification('task_posted'), isFalse);
        expect(NotificationService.resolveVerificationRoute('task_posted'), isNull);
      });
    });
  });
}

class _TestAuthProvider extends AuthProvider {
  final bool helperMode;
  _TestAuthProvider({required this.helperMode});

  @override
  bool get isHelperMode => helperMode;

  @override
  bool get isPosterMode => !helperMode;

  @override
  User? get user => User(
        id: 'test_user_1',
        name: 'Test Helper',
        email: 'helper@example.com',
        profileMode: helperMode ? 'helper' : 'poster',
        createdAt: DateTime(2026, 1, 1),
      );
}

class _TestTaskProvider extends TaskProvider {
  final Task? detailResult;
  final Task? activeTask;
  _TestTaskProvider({this.detailResult, this.activeTask});

  @override
  Future<Task?> getTaskDetail(String id, {bool forceRefresh = false}) async =>
      detailResult;

  @override
  bool get hasActiveAcceptedTask => activeTask != null;

  @override
  Task? get activeAcceptedTask => activeTask;
}
