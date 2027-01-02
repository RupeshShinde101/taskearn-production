import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:workmate4u/features/poster/store_orders/partner_store_order_screen.dart';
import 'package:workmate4u/shared/models/task.dart';
import 'package:workmate4u/shared/providers/auth_provider.dart';
import 'package:workmate4u/shared/providers/notification_provider.dart';
import 'package:workmate4u/shared/providers/task_provider.dart';
import 'package:workmate4u/shared/providers/wallet_provider.dart';
import 'package:workmate4u/shared/features/home/home_screen.dart';
import 'package:workmate4u/shared/features/profile/profile_screen.dart';
import 'package:workmate4u/features/poster/task_flows/category_location_sheet.dart';
import 'package:workmate4u/features/poster/task_flows/delivery_location_sheet.dart';
import 'package:workmate4u/features/poster/tracking/my_tasks_screen.dart';
import 'package:workmate4u/features/poster/post_task/post_task_screen.dart';
import 'package:workmate4u/shared/features/wallet/wallet_screen.dart';
import 'package:workmate4u/core/storage/storage_service.dart';
import 'package:workmate4u/core/theme/stitch_theme.dart';

Finder _findW4ULogoImage() {
  return find.byWidgetPredicate(
    (w) =>
        w is Image &&
        w.image is AssetImage &&
        (w.image as AssetImage).assetName == 'assets/images/stitch/w4u_logo.png',
  );
}

Widget _wrapWithProviders(Widget child) {
  return MultiProvider(
    providers: [
      ChangeNotifierProvider(create: (_) => AuthProvider()),
      ChangeNotifierProvider(create: (_) => NotificationProvider()),
      ChangeNotifierProvider(create: (_) => WalletProvider()),
      ChangeNotifierProvider(create: (_) => TaskProvider()),
    ],
    child: MaterialApp(home: child),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({
      'profile_mode': 'poster',
      'user_gender': 'male',
    });
    await StorageService.init();
  });

  testWidgets('HomeScreen Stitch layout renders cleanly at 360dp', (tester) async {
    await tester.binding.setSurfaceSize(const Size(360, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(_wrapWithProviders(const HomeScreen()));
    await tester.pumpAndSettle();

    expect(find.byType(StitchBrandTopBar), findsOneWidget);
    expect(_findW4ULogoImage(), findsOneWidget);
    expect(find.text("India's Task App"), findsOneWidget);
    expect(find.text('Popular Task Categories'), findsOneWidget);
    expect(find.text('Post a Task'), findsOneWidget);
    expect(find.text('Find Tasks'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('PostTaskScreen & Professional sub-category popup render active items only',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(360, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(_wrapWithProviders(const PostTaskScreen()));
    await tester.pumpAndSettle();

    expect(find.text('Post a Task'), findsOneWidget);
    expect(find.text('Delivery and Transport'), findsOneWidget);

    await tester.tap(find.text('Professional'));
    await tester.pumpAndSettle();

    expect(find.text('Freelancer'), findsOneWidget);
    expect(find.text('Photography'), findsOneWidget);
    expect(find.text('Data Entry'), findsNothing);
    expect(find.text('Tech Support'), findsNothing);
    expect(find.text('Tutoring'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('MyTasksScreen Stitch empty states & segmented tabs render cleanly',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(360, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(_wrapWithProviders(const MyTasksScreen()));
    await tester.pumpAndSettle();

    expect(find.byType(StitchBrandTopBar), findsOneWidget);
    expect(_findW4ULogoImage(), findsOneWidget);
    expect(find.text('My Tasks'), findsOneWidget);
    expect(find.text('No posted tasks'), findsOneWidget);
    expect(find.text('Post a Task'), findsOneWidget);

    await tester.tap(find.text('Completed'));
    await tester.pumpAndSettle();

    expect(find.text('No completed tasks'), findsOneWidget);
    expect(find.text('48-hour retention policy'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('ProfileScreen Stitch header, stats, KYC & danger cards render cleanly',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(360, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(_wrapWithProviders(const ProfileScreen()));
    await tester.pumpAndSettle();

    expect(find.byType(StitchBrandTopBar), findsOneWidget);
    expect(_findW4ULogoImage(), findsOneWidget);
    expect(find.text('Profile'), findsOneWidget);
    expect(find.text('Manage your account, tasks and settings.'), findsOneWidget);
    expect(find.text('Tasks Completed'), findsOneWidget);
    expect(find.text('Tasks Posted'), findsOneWidget);
    expect(find.text('Verify KYC'), findsOneWidget);
    expect(find.text('Sign Out'), findsOneWidget);
    expect(find.text('Delete My Account'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('WalletScreen Stitch layout renders cleanly', (tester) async {
    await tester.binding.setSurfaceSize(const Size(360, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(_wrapWithProviders(const WalletScreen()));
    await tester.pumpAndSettle();

    expect(_findW4ULogoImage(), findsOneWidget);
    expect(find.text('Secure Wallet'), findsOneWidget);
    expect(find.text('Available Balance'), findsOneWidget);
    expect(find.text('Protected Pay'), findsOneWidget);
    expect(find.text('Quick Actions'), findsOneWidget);
    expect(find.text('Wallet Activity'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('CategoryLocationSheet & DeliveryLocationSheet popups render without overflow',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(360, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final proGroup = TaskCategoryGroup.all
        .firstWhere((g) => g.label == 'Professional');

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CategoryLocationSheet(
            parentGroup: proGroup,
            subCategory: proGroup.subCategories.first,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Professional'), findsWidgets);
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: DeliveryLocationSheet(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Delivery & Transport'), findsOneWidget);
    expect(find.text('Confirm Locations'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('PartnerStoreOrderScreen renders cleanly without overflow',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(360, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      const MaterialApp(
        home: PartnerStoreOrderScreen(
          initialDropAddress: 'Kothrud, Pune',
          initialDropLat: 18.5074,
          initialDropLng: 73.8077,
        ),
      ),
    );
    await tester.pump();
    expect(find.byType(StitchBrandTopBar), findsOneWidget);
    expect(_findW4ULogoImage(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Repair & Care Services popups show Stitch subtitles & trust pills',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(360, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(_wrapWithProviders(const PostTaskScreen()));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Repair'));
    await tester.pumpAndSettle();

    expect(find.text('Wiring, switches, fans & appliances'), findsOneWidget);
    expect(find.text('Skilled technicians nearby • Pay only after completion'),
        findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.tap(find.byIcon(Icons.close_rounded));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Care Services'));
    await tester.pumpAndSettle();

    expect(find.text('Trusted babysitting & after-school care'), findsOneWidget);
    expect(find.text('KYC-verified & background-checked caregivers'),
        findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
