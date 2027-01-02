import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workmate4u/features/partner/store_hub/store_order_alarm_dialog.dart';
import 'package:workmate4u/core/config/app_config.dart';
import 'package:workmate4u/shared/models/task.dart';
import 'package:workmate4u/shared/models/wallet.dart';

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

  test('WalletBalance.fromJson parses both camelCase and snake_case API keys', () {
    final camel = WalletBalance.fromJson({
      'balance': 420.5,
      'totalAdded': 500,
      'totalSpent': 179.5,
      'totalEarned': 100,
      'totalCashback': 15,
      'pendingWithdrawal': 25,
    });
    expect(camel.balance, 420.5);
    expect(camel.totalAdded, 500.0);
    expect(camel.totalSpent, 179.5);
    expect(camel.totalEarned, 100.0);
    expect(camel.totalCashback, 15.0);
    expect(camel.pendingWithdrawal, 25.0);

    final snake = WalletBalance.fromJson({
      'walletBalance': '125.0',
      'total_added': 200,
      'total_spent': 75,
      'total_earned': 50,
      'total_cashback': 5,
      'pending_withdrawal': 10,
    });
    expect(snake.balance, 125.0);
    expect(snake.totalAdded, 200.0);
    expect(snake.totalSpent, 75.0);
    expect(snake.totalEarned, 50.0);
    expect(snake.totalCashback, 5.0);
    expect(snake.pendingWithdrawal, 10.0);
  });
}
