import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:workmate4u/shared/models/photography_pricing_option.dart';
import 'package:workmate4u/shared/models/task.dart';
import 'package:workmate4u/features/poster/task_flows/category_price_breakdown_screen.dart';
import 'package:workmate4u/shared/widgets/task_structured_info_card.dart';

void main() {
  group('Photography Pricing Model & Sliding Commission', () {
    test('packages and variable unit calculations match benchmarks', () {
      final portrait = PhotographyCatalog.packageById('portrait');
      expect(portrait.computePrice(1), 999);
      expect(portrait.computePrice(2), 1699); // 999 + 700
      expect(portrait.computePrice(3), 2399); // 999 + 1400

      final product = PhotographyCatalog.packageById('product_item');
      expect(product.computePrice(5), 1500);
      expect(product.computePrice(10), 3000);

      final interior = PhotographyCatalog.packageById('interior_flat');
      expect(interior.computePrice(1), 2499);

      final event = PhotographyCatalog.packageById('event_hourly');
      expect(event.computePrice(2), 2600);
      expect(event.computePrice(4), 5200);

      final halfDay = PhotographyCatalog.packageById('half_day');
      expect(halfDay.computePrice(4), 5500);

      final fullDay = PhotographyCatalog.packageById('full_day');
      expect(fullDay.computePrice(8), 10500);
    });

    test('addons total and [PHOTO_BOOKING] tag round-trip cleanly', () {
      final addonsTotal = PhotographyCatalog.addonsTotal(['express_24h', 'event_reel']);
      expect(addonsTotal, 1700);

      const booking = PhotographyBookingDetails(
        packageId: 'event_hourly',
        packageName: 'Birthday / Family / Small Event',
        units: 2,
        unitSummary: '2 hrs',
        packagePrice: 2600,
        addonIds: ['express_24h', 'raw_files'],
        addonsPrice: 1100,
        deliverables: '40–50 edited photos/hr · cloud gallery',
        turnaround: '24 hours (Express)',
        revisions: '1 revision round',
        twoStageEscrow: true,
      );
      expect(booking.totalBudget, 3700);

      final encoded = 'Need event coverage\n${booking.encodeTag()}';
      final parsed = PhotographyBookingDetails.tryParse(encoded);
      expect(parsed, isNotNull);
      expect(parsed!.packageId, 'event_hourly');
      expect(parsed.units, 2);
      expect(parsed.addonIds, ['express_24h', 'raw_files']);
      expect(parsed.addonsPrice, 1100);
      expect(parsed.totalBudget, 3700);
      expect(parsed.twoStageEscrow, isTrue);
      expect(PhotographyBookingDetails.stripTag(encoded), 'Need event coverage');
    });

    test('sliding & capped photography commission works across all tiers', () {
      // <= ₹3,000 -> 12%
      expect(Task.photographyCommissionAmount(999), 119.88);
      expect(Task.photographyCommissionAmount(3000), 360.0);
      expect(Task.commissionTierLabel('photography', 2600), '12%');

      // ₹3,001 - ₹10,000 -> 9%
      expect(Task.photographyCommissionAmount(5500), 495.0);
      expect(Task.commissionTierLabel('photography', 5500), '9%');

      // > ₹10,000 -> 7% capped at ₹1,200 max
      expect(Task.photographyCommissionAmount(10500), 735.0);
      expect(Task.commissionTierLabel('photography', 10500), '7%');
      expect(Task.photographyCommissionAmount(20000), 1200.0);
      expect(Task.commissionTierLabel('photography', 20000), '7% (max ₹1,200)');

      // Non-photography defaults unchanged
      expect(Task.commissionAmountFor('cleaning', 5500), 660.0);
      expect(Task.commissionAmountFor('grocery', 5500), 550.0);
    });

    test('Task.fromJson parses 2-stage photography escrow fields safely', () {
      final task = Task.fromJson({
        'id': 42,
        'title': 'Birthday Photography',
        'description': '2 hrs shoot',
        'category': 'photography',
        'price': 2600,
        'status': 'accepted',
        'posted_by': 10,
        'location_lat': 19.076,
        'location_lng': 72.877,
        'posted_at': '2026-12-18T10:00:00Z',
        'is_two_stage_escrow': true,
        'escrow_stage': 'stage1_released',
        'stage1_otp': '4829',
        'stage1_released_at': '2026-12-18T12:00:00Z',
        'stage1_released_amount': 1300.0,
        'stage1_partner_net': 1144.0,
        'gallery_link': 'https://drive.google.com/gallery',
      });

      expect(task.isPhotographyTwoStageEscrow, isTrue);
      expect(task.isStage1Released, isTrue);
      expect(task.isStage2Released, isFalse);
      expect(task.stage1Otp, '4829');
      expect(task.stage1ReleasedAmount, 1300.0);
      expect(task.stage1PartnerNet, 1144.0);
      expect(task.galleryLink, 'https://drive.google.com/gallery');
      // 2600 * (1 - 0.12) = 2288
      expect(task.partnerNetPayout, 2288.0);
    });
  });

  group('Photography Step-A UI & Structured Card Widgets', () {
    testWidgets('CategoryPriceBreakdownScreen shows Photography configurator and no Task Budget card',
        (tester) async {
      final proGroup = TaskCategoryGroup.all
          .firstWhere((g) => g.label == 'Professional');
      final photoSub = TaskCategory.all
          .firstWhere((c) => c.id == 'photography');

      await tester.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: const MediaQueryData(size: Size(412, 915)),
            child: CategoryPriceBreakdownScreen(
              parentGroup: proGroup,
              subCategory: photoSub,
              address: 'Bandra West, Mumbai',
              location: const LatLng(19.0596, 72.8295),
              isStepTwo: true,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Step 2 of 2'), findsOneWidget);
      expect(find.text('Select Shoot Type & Scope'), findsOneWidget);
      expect(find.text('Portrait / Personal Shoot'), findsOneWidget);
      expect(find.text('24-Hour Express Delivery'), findsOneWidget);
      expect(find.text('Pass-Through Costs (0% Platform Fee)'), findsOneWidget);
      expect(find.text('Task Budget'), findsNothing);
      // Portrait 1h = ₹999 + ₹12 = ₹1011
      expect(find.text('₹1011'), findsOneWidget);

      // Select Real Estate / Interior Shoot (₹2,499) -> activates 2-Stage Escrow Split!
      await tester.tap(find.text('Real Estate / Interior Shoot'));
      await tester.pumpAndSettle();
      expect(find.textContaining('2-Stage Escrow Split'), findsOneWidget);
      // Total ₹2,499 + ₹12 = ₹2511
      expect(find.text('₹2511'), findsOneWidget);
    });

    testWidgets('TaskStructuredInfoCard renders [PHOTO_BOOKING] metadata cleanly',
        (tester) async {
      const booking = PhotographyBookingDetails(
        packageId: 'half_day',
        packageName: 'Corporate / Pre-Wedding (Half-Day)',
        units: 4,
        unitSummary: '4 hrs',
        packagePrice: 5500,
        addonIds: ['express_24h'],
        addonsPrice: 500,
        deliverables: '150+ color-graded photos + 15 sneak-peeks',
        turnaround: '24 hours (Express)',
        revisions: '1 revision round',
        twoStageEscrow: true,
      );
      final task = Task.fromJson({
        'id': 99,
        'title': 'Corporate Event Shoot',
        'description': 'Annual meetup\n${booking.encodeTag()}',
        'category': 'photography',
        'price': 6000,
        'status': 'active',
        'posted_by': 1,
        'location_lat': 19.076,
        'location_lng': 72.877,
        'posted_at': '2026-12-18T10:00:00Z',
      });

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: TaskStructuredInfoCard(task: task),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Corporate / Pre-Wedding (Half-Day)'), findsOneWidget);
      expect(find.text('50/50 Escrow'), findsOneWidget);
      expect(find.textContaining('24-Hour Express Delivery'), findsOneWidget);
      expect(find.textContaining('[PHOTO_BOOKING]'), findsNothing);
    });
  });
}
