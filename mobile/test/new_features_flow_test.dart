import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:workmate4u/models/task.dart';
import 'package:workmate4u/models/user.dart';
import 'package:workmate4u/providers/auth_provider.dart';
import 'package:workmate4u/providers/task_provider.dart';
import 'package:workmate4u/providers/wallet_provider.dart';
import 'package:workmate4u/screens/auth/register_screen.dart';
import 'package:workmate4u/screens/tasks/edit_task_screen.dart';
import 'package:workmate4u/screens/tasks/post_task_screen.dart';
import 'package:workmate4u/services/delivery_acceptance_monitor.dart';
import 'package:workmate4u/services/storage_service.dart';
import 'package:workmate4u/services/task_offer_queue_service.dart';
import 'package:workmate4u/services/time_slot_reminder_service.dart';
import 'package:workmate4u/widgets/document_camera_screen.dart';
import 'package:workmate4u/widgets/task_card.dart';
import 'package:workmate4u/widgets/task_offer_overlay.dart';
import 'package:workmate4u/widgets/task_price_breakdown_card.dart';
import 'package:workmate4u/widgets/wallet_balance_guard.dart';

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
  });
}
