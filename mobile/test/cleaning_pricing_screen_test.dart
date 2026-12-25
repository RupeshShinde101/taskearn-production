import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:provider/provider.dart';
import 'package:workmate4u/shared/models/home_service_option.dart';
import 'package:workmate4u/shared/models/task.dart';
import 'package:workmate4u/shared/providers/auth_provider.dart';
import 'package:workmate4u/shared/providers/task_provider.dart';
import 'package:workmate4u/features/poster/task_flows/repair_price_breakdown_screen.dart';

void main() {
  testWidgets(
      'Cleaning Pricing screen renders visibly with pre-selected 2BHK, 1RK–4BHK dropdown, and dynamic slot',
      (tester) async {
    const cleaningCategory = TaskCategory(
      id: 'cleaning',
      label: 'Cleaning',
      icon: '🧹',
    );

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider(create: (_) => AuthProvider()),
          ChangeNotifierProvider(create: (_) => TaskProvider()),
        ],
        child: const MaterialApp(
          home: RepairPriceBreakdownScreen(
            category: cleaningCategory,
            fullAddress: 'Flat 302, Baner Road, Pune',
            rawAddress: 'Baner Road',
            flat: 'Flat 302',
            area: 'Baner',
            location: LatLng(18.559, 73.786),
          ),
        ),
      ),
    );

    await tester.pumpAndSettle();

    expect(find.text('Home Cleaning Service'), findsOneWidget);
    expect(find.text('Kitchen Cleaning'), findsOneWidget);
    expect(find.text('Home Size'), findsOneWidget);
    expect(find.text('Deep Cleaning'), findsOneWidget);
    expect(find.text('2BHK'), findsWidgets);
    expect(find.text('₹169/hr'), findsOneWidget);
    expect(find.text('2 hrs'), findsOneWidget);
    expect(find.text('9-11 AM'), findsWidgets);
    expect(find.text('Post Task'), findsOneWidget);
    expect(find.textContaining('×'), findsNothing);

    await tester.tap(find.byIcon(Icons.add_rounded));
    await tester.pumpAndSettle();
    expect(find.text('3 hrs'), findsOneWidget);
    expect(find.text('9-12 PM'), findsWidgets);
    expect(find.textContaining('×'), findsNothing);
  });

  testWidgets(
      'Laundry Pricing screen uses KG (max 20kg) without Hours or Time Slot',
      (tester) async {
    const laundryCategory = TaskCategory(
      id: 'laundry',
      label: 'Laundry',
      icon: '👕',
    );

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider(create: (_) => AuthProvider()),
          ChangeNotifierProvider(create: (_) => TaskProvider()),
        ],
        child: const MaterialApp(
          home: RepairPriceBreakdownScreen(
            category: laundryCategory,
            fullAddress: 'Flat 302, Baner Road, Pune',
            rawAddress: 'Baner Road',
            flat: 'Flat 302',
            area: 'Baner',
            location: LatLng(18.559, 73.786),
          ),
        ),
      ),
    );

    await tester.pumpAndSettle();

    expect(find.text('Weight (Max 20 kg)'), findsOneWidget);
    expect(find.text('2 kg'), findsOneWidget);
    expect(find.text('₹40/kg'), findsOneWidget);
    expect(find.text('Hours'), findsNothing);
    expect(find.text('Selected Time Slot'), findsNothing);
    expect(find.textContaining('×'), findsNothing);
  });

  test('Delivery, Cooking, and Beauty pricing match requested models', () {
    // Delivery & Transport match grocery calculation model for 2W & Rikshaw
    expect(Task.calculateDistancePrice(0.8, 'delivery', vehicle: 'bike'), 40.0);
    expect(Task.calculateDistancePrice(2.0, 'delivery', vehicle: 'bike'), 54.0);
    expect(
        Task.calculateDistancePrice(0.8, 'delivery', vehicle: 'rikshaw'), 60.0);
    expect(
        Task.calculateDistancePrice(2.0, 'delivery', vehicle: 'rikshaw'), 81.0);
    expect(Task.calculateDistancePrice(2.0, 'transport'), 81.0);

    // Cooking shows "Family Meal (4 People)"
    final cookingPkgs = HomeServiceCatalog.packagesForCategory('cooking');
    expect(
      cookingPkgs.any((p) => p.label == 'Family Meal (4 People)'),
      isTrue,
    );

    // Beauty market hourly rates
    final beautyPkgs = HomeServiceCatalog.packagesForCategory('beauty');
    expect(beautyPkgs.first.hourlyRate, 350.0);
    expect(beautyPkgs.last.hourlyRate, 1250.0);
  });
}
