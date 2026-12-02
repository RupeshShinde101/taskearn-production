import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:provider/provider.dart';
import 'package:workmate4u/models/task.dart';
import 'package:workmate4u/providers/auth_provider.dart';
import 'package:workmate4u/providers/task_provider.dart';
import 'package:workmate4u/screens/tasks/repair_price_breakdown_screen.dart';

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

    // Must render without layout errors or white blank screen
    expect(find.text('Home Cleaning Service'), findsOneWidget);
    expect(find.text('Kitchen Cleaning'), findsOneWidget);
    expect(find.text('Home Size'), findsOneWidget);
    expect(find.text('Deep Cleaning'), findsOneWidget);
    expect(find.text('2BHK'), findsWidgets);
    expect(find.text('₹800/hr'), findsOneWidget);
    expect(find.text('2 hrs'), findsOneWidget);
    expect(find.text('9-11 AM'), findsWidgets);
    expect(find.text('Post Task'), findsOneWidget);

    // Tap '+' hours to change 2 hrs -> 3 hrs and check slot switches to 9-12 PM
    await tester.tap(find.byIcon(Icons.add_rounded));
    await tester.pumpAndSettle();
    expect(find.text('3 hrs'), findsOneWidget);
    expect(find.text('9-12 PM'), findsWidgets);
  });
}
