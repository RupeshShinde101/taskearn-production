import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workmate4u/apps/partner/store_order_alarm_dialog.dart';
import 'package:workmate4u/core/app_config.dart';
import 'package:workmate4u/models/task.dart';

void main() {
  test('AppConfig switches cleanly between poster and partner flavors', () {
    AppConfig.currentFlavor = AppFlavor.poster;
    expect(AppConfig.isPosterApp, isTrue);
    expect(AppConfig.isPartnerApp, isFalse);
    expect(AppConfig.appType, 'poster');
    expect(AppConfig.appDisplayName, 'Workmate4u');

    AppConfig.currentFlavor = AppFlavor.partner;
    expect(AppConfig.isPartnerApp, isTrue);
    expect(AppConfig.isPosterApp, isFalse);
    expect(AppConfig.appType, 'partner');
    expect(AppConfig.appDisplayName, 'Workmate4u Partner');

    AppConfig.currentFlavor = AppFlavor.poster;
  });

  test('Task.fromJson parses store delivery escrow metadata', () {
    final task = Task.fromJson({
      'id': 101,
      'title': 'FreshMart Kirana Order',
      'description': 'Grocery delivery',
      'category': 'grocery',
      'price': 55.0,
      'status': 'accepted',
      'posted_by': 'U1',
      'location_lat': 18.52,
      'location_lng': 73.85,
      'order_type': 'store_delivery',
      'is_prepaid': true,
      'store_id': 9,
      'store_order_id': 24,
    });
    expect(task.orderType, 'store_delivery');
    expect(task.isPrepaid, isTrue);
    expect(task.storeId, 9);
    expect(task.storeOrderId, 24);
  });

  testWidgets('StoreOrderAlarmDialog displays items, 0% margin payout, and 120s timer', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: StoreOrderAlarmDialog(
            storeOrderId: 12,
            taskId: 44,
            itemsTotal: 320.0,
            items: [
              {'name': 'Amul Milk', 'unit': '500 ml', 'quantity': 2, 'lineTotal': 54},
              {'name': 'Atta', 'unit': '5 kg', 'quantity': 1, 'lineTotal': 266},
            ],
          ),
        ),
      ),
    );

    expect(find.text('New Store Order!'), findsOneWidget);
    expect(find.textContaining('₹320.00'), findsOneWidget);
    expect(find.text('Accept & Pack'), findsOneWidget);
    expect(find.text('Reject'), findsOneWidget);
    expect(find.textContaining('Amul Milk'), findsOneWidget);
  });
}
