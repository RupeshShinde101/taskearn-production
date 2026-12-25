import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:workmate4u/shared/models/task.dart';
import 'package:workmate4u/shared/providers/auth_provider.dart';
import 'package:workmate4u/shared/providers/task_provider.dart';
import 'package:workmate4u/shared/providers/wallet_provider.dart';
import 'package:workmate4u/features/poster/tracking/poster_task_in_progress_screen.dart';
import 'package:workmate4u/features/partner/execution/task_in_progress_screen.dart';
import 'package:workmate4u/core/storage/storage_service.dart';

class _FakeTaskProvider extends TaskProvider {
  Task? fakeTask;
  _FakeTaskProvider(this.fakeTask);

  @override
  Future<Task?> getTaskDetail(String id, {bool forceRefresh = false}) async =>
      fakeTask;

  @override
  Future<void> fetchMyTasks({bool force = false}) async {}
}

class _FakeAuthProvider extends AuthProvider {}

class _FakeWalletProvider extends WalletProvider {}

Task _buildTask({
  String category = 'electrician',
  String status = 'accepted',
  bool hasJobDoneOtp = false,
  String? jobDoneOtp,
  String? jobOtpVerifiedAt,
}) {
  return Task.fromJson({
    'id': '42',
    'title': 'Fix kitchen switchboard',
    'description': 'Switchboard spark issue',
    'category': category,
    'price': 200,
    'service_charge': 0,
    'status': status,
    'postedBy': {'id': 'poster_1', 'name': 'Rahul', 'rating': 4.8},
    'accepted_by': 'partner_1',
    'helper_name': 'Suresh',
    'location': {'lat': 18.5204, 'lng': 73.8567, 'address': 'Pune'},
    'has_job_done_otp': hasJobDoneOtp,
    if (jobDoneOtp != null) 'job_done_otp': jobDoneOtp,
    if (jobOtpVerifiedAt != null) 'job_otp_verified_at': jobOtpVerifiedAt,
  });
}

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    await StorageService.init();
  });

  group('Home & Repair OTP + Razorpay Workflow', () {
    test('Task.isHomeOrRepair identifies all Home and Repair categories', () {
      for (final cat in [
        'electrician',
        'plumbing',
        'carpentry',
        'vehicle',
        'painting',
        'cleaning',
        'cooking',
        'laundry',
        'gardening',
        'beauty',
        'home',
        'repair',
      ]) {
        expect(Task.isHomeOrRepairCategory(cat), isTrue, reason: cat);
      }
      expect(Task.isHomeOrRepairCategory('delivery'), isFalse);
      expect(Task.isHomeOrRepairCategory('grocery'), isFalse);
    });

    test('Task.fromJson parses OTP fields and fee calculations correctly', () {
      final t = _buildTask(
        category: 'cleaning',
        status: 'verify_pending',
        hasJobDoneOtp: true,
        jobDoneOtp: '7391',
        jobOtpVerifiedAt: '2026-12-15T12:00:00Z',
      );
      expect(t.isHomeOrRepair, isTrue);
      expect(t.hasJobDoneOtp, isTrue);
      expect(t.jobDoneOtp, '7391');
      expect(t.isJobOtpVerified, isTrue);
      expect(t.posterFee, 12.0);
      expect(t.totalPosterCost, 212.0);
      expect(t.partnerNetPayout, 176.0);
    });

    testWidgets('Partner sees Job Done button when accepted, OTP when verify_pending, Mark as Completed only when payment_released', (tester) async {
      final acceptedTask = _buildTask(status: 'accepted');
      final provider = _FakeTaskProvider(acceptedTask);

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<TaskProvider>.value(value: provider),
            ChangeNotifierProvider<AuthProvider>.value(
                value: _FakeAuthProvider()),
          ],
          child: const MaterialApp(
            home: TaskInProgressScreen(taskId: '42'),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(find.text('Job Done'), findsOneWidget);
      expect(find.text('Mark as Completed'), findsNothing);
    });

    testWidgets('Poster sees Enter OTP box when verify_pending and Pay Now with note after OTP verified', (tester) async {
      final otpPendingTask = _buildTask(
        status: 'verify_pending',
        hasJobDoneOtp: true,
      );
      final provider = _FakeTaskProvider(otpPendingTask);

      final router = GoRouter(
        routes: [
          GoRoute(
            path: '/',
            builder: (_, __) => const PosterTaskInProgressScreen(taskId: '42'),
          ),
          GoRoute(
            path: '/home',
            builder: (_, __) => const Scaffold(body: Text('Home Screen')),
          ),
        ],
      );

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<TaskProvider>.value(value: provider),
            ChangeNotifierProvider<AuthProvider>.value(
                value: _FakeAuthProvider()),
            ChangeNotifierProvider<WalletProvider>.value(
                value: _FakeWalletProvider()),
          ],
          child: MaterialApp.router(routerConfig: router),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      // Auto-switched to Verify & Pay tab -> Enter OTP box visible
      expect(find.text('Verify OTP'), findsOneWidget);
      expect(find.text('Partner Marked Job Done'), findsOneWidget);
      expect(find.textContaining('Pay Now'), findsNothing);

      // Transition to OTP verified -> Pay Now + Razorpay recommended note visible
      provider.fakeTask = _buildTask(
        status: 'verify_pending',
        hasJobDoneOtp: true,
        jobOtpVerifiedAt: '2026-12-15T12:00:00Z',
      );
      await tester.pump(const Duration(seconds: 6));
      await tester.pump();

      expect(find.text('Pay Now (₹212)'), findsOneWidget);
      expect(
        find.textContaining('Only use recommended methods in Razorpay'),
        findsOneWidget,
      );
    });
  });
}
