import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:workmate4u/shared/models/drawing_booking_option.dart';
import 'package:workmate4u/shared/models/task.dart';
import 'package:workmate4u/shared/providers/auth_provider.dart';
import 'package:workmate4u/shared/providers/task_provider.dart';
import 'package:workmate4u/features/poster/task_flows/category_price_breakdown_screen.dart';
import 'package:workmate4u/core/storage/storage_service.dart';

void main() {
  group('Pune Artist Drawing & Sketching Pricing Model', () {
    setUp(() async {
      SharedPreferences.setMockInitialValues({'profile_mode': 'poster'});
      await StorageService.init();
    });

    test('Table 1 & 2: Paper media base prices and proportional Graphite A4 detailing', () {
      final baseGraphiteA4 = DrawingArtworkConfig(
        eventDate: DateTime(2026, 12, 30),
        mediaId: 'graphite_pencil',
        paperSizeId: 'a4',
        detailLevelId: 'detailed',
        deliveryMethodId: 'studio_pickup',
      );
      final qDetailed = DrawingCommissionCatalog.calculateQuote(baseGraphiteA4);
      expect(qDetailed.artworkOrEventBase, 1800.0);
      expect(qDetailed.totalPayable, 1800.0);
      expect(qDetailed.advance50Amount, 900.0);
      expect(qDetailed.balance50Amount, 900.0);
      expect(qDetailed.completionEstimateWorkingDays, '5–7 working days');

      // Basic: -300 -> ₹1,500
      final qBasic = DrawingCommissionCatalog.calculateQuote(
        baseGraphiteA4.copyWith(detailLevelId: 'basic'),
      );
      expect(qBasic.totalPayable, 1500.0);

      // Realistic: +500 -> ₹2,300
      final qRealistic = DrawingCommissionCatalog.calculateQuote(
        baseGraphiteA4.copyWith(detailLevelId: 'realistic'),
      );
      expect(qRealistic.totalPayable, 2300.0);

      // Hyper-realistic: +1000 -> ₹2,800 (+ manual review flag)
      final qHyper = DrawingCommissionCatalog.calculateQuote(
        baseGraphiteA4.copyWith(detailLevelId: 'hyper_realistic'),
      );
      expect(qHyper.totalPayable, 2800.0);
      expect(qHyper.requiresManualQuote, isTrue);

      // Watercolour A3 base = ₹4,500
      final qWaterA3 = DrawingCommissionCatalog.calculateQuote(
        baseGraphiteA4.copyWith(mediaId: 'watercolour', paperSizeId: 'a3'),
      );
      expect(qWaterA3.artworkOrEventBase, 4500.0);
    });

    test('Table 3, 4, 5, 6, 7, 8, 9 & Section 11 Admin Pricing Rules', () {
      // Canvas Oil 12x16 = ₹6,000 + Artist-grade (+25% = 1500) + 1 coat (+5% = 300)
      // + 2nd subject (+40% = 2400) + Simple bg (+10% = 600)
      // + Floating frame (₹2,200) + Canvas corner pack (₹350) + Priority (+20% ONLY on eligible artwork subtotal)
      final cfg = DrawingArtworkConfig(
        eventDate: DateTime(2026, 12, 30),
        mediaId: 'oil_canvas',
        canvasSizeId: '12x16',
        canvasQualityId: 'artist_grade',
        gessoPrepId: 'one_coat',
        subjectCount: 2,
        detailLevelId: 'detailed',
        backgroundId: 'simple',
        frameId: 'floating_frame',
        packagingId: 'canvas_corner',
        deliveryMethodId: 'studio_pickup',
        speedId: 'priority',
      );
      final q = DrawingCommissionCatalog.calculateQuote(cfg);
      expect(q.artworkOrEventBase, 6000.0);
      expect(q.detailSubjectsBgTotal, 3000.0); // 2400 + 600
      expect(q.materialUpgradeTotal, 1800.0); // 1500 + 300
      expect(q.frameAmount, 2200.0);
      expect(q.packagingAmount, 350.0);
      // Eligible artwork subtotal = 6000 + 3000 + 1800 = 10,800; 20% = 2,160 (NOT applied to frame/pack!)
      expect(q.urgencyAmount, 2160.0);
      expect(q.totalPayable, 15510.0);
      expect(q.completionEstimateWorkingDays, 'Case-by-case (oil drying needed)');

      // Section 11 Package no-double-charge rule on Graphite A4:
      // Signature = ₹2,800+; Premium = ₹3,800+ (when upgrades already within allowance)
      final sigA4 = DrawingCommissionCatalog.calculateQuote(
        DrawingArtworkConfig(
          eventDate: DateTime(2026, 12, 30),
          mediaId: 'graphite_pencil',
          paperSizeId: 'a4',
          paperQualityId: 'premium', // covered by Signature
          frameId: 'basic_black', // ₹850 covered by Signature
          packagingId: 'rigid_mailer', // ₹200 covered by Signature
          packageId: 'signature',
          deliveryMethodId: 'studio_pickup',
        ),
      );
      expect(sigA4.packageAddonAmount, 1000.0);
      expect(sigA4.materialUpgradeTotal, 0.0);
      expect(sigA4.frameAmount, 0.0);
      expect(sigA4.totalPayable, 2800.0);

      final premA4 = DrawingCommissionCatalog.calculateQuote(
        DrawingArtworkConfig(
          eventDate: DateTime(2026, 12, 30),
          mediaId: 'graphite_pencil',
          paperSizeId: 'a4',
          detailLevelId: 'realistic', // covered
          paperQualityId: 'archival', // covered
          frameId: 'premium_wooden', // ₹1,200 covered
          packagingId: 'rigid_mailer', // covered
          packageId: 'premium',
          deliveryMethodId: 'studio_pickup',
        ),
      );
      expect(premA4.packageAddonAmount, 2000.0);
      expect(premA4.totalPayable, 3800.0);
    });

    test('Table 10: Live Event Artist packages & add-ons', () {
      final cfg = DrawingArtworkConfig(
        serviceCategory: DrawingServiceCategory.liveEvent,
        eventTypeId: 'guest_sketch_corner',
        eventPackageId: 'guest_standard', // 3 hrs = ₹9,000
        additionalHours: 1, // +₹3,000
        colourGuestPortraits: true, // +25% of 9,000 = ₹2,250
        customEventBranding: true, // +₹1,000
        eventDate: DateTime(2026, 12, 30),
      );
      final q = DrawingCommissionCatalog.calculateQuote(cfg);
      expect(q.isLiveEvent, isTrue);
      expect(q.artworkOrEventBase, 9000.0);
      expect(q.detailSubjectsBgTotal, 6250.0);
      expect(q.totalPayable, 15250.0);
      expect(q.advance50Amount, 7625.0);
      expect(q.balance50Amount, 7625.0);
    });

    testWidgets(
        'DrawingArtworkConfigurator switches conditional fields dynamically across Paper, Canvas & Live Event',
        (tester) async {
      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final proGroup =
          TaskCategoryGroup.all.firstWhere((g) => g.label == 'Professional');
      final drawingCat =
          TaskCategory.all.firstWhere((c) => c.id == 'drawing');

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider(create: (_) => AuthProvider()),
            ChangeNotifierProvider(create: (_) => TaskProvider()),
          ],
          child: MaterialApp(
            home: CategoryPriceBreakdownScreen(
              parentGroup: proGroup,
              subCategory: drawingCat,
              address: 'Kothrud, Pune',
              location: const LatLng(18.5074, 73.8077),
              isStepTwo: true,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Default: Commissioned Artwork -> Paper media (Graphite Pencil, Paper Size A4, Paper Quality)
      expect(find.text('Commissioned Artwork'), findsOneWidget);
      expect(find.text('Live Event Artist'), findsOneWidget);
      expect(find.text('Paper Size (Graphite Pencil)'), findsOneWidget);
      expect(find.text('Paper Quality Upgrade'), findsOneWidget);
      expect(find.text('Canvas Quality Tier'), findsNothing);
      expect(find.text('Live Event Booking'), findsNothing);
      expect(find.text('Post Task • ₹2082'), findsOneWidget); // ₹1800 base + ₹120 sleeve + ₹150 Pune local + ₹12 fee
      expect(tester.takeException(), isNull);

      // Switch to Canvas Media (Oil Canvas) -> hides Paper Size & Paper Quality, reveals Canvas Size & Gesso
      await tester.ensureVisible(find.text('Oil Canvas'));
      await tester.tap(find.text('Oil Canvas'));
      await tester.pumpAndSettle();

      expect(find.text('Canvas Size (Oil Canvas)'), findsOneWidget);
      expect(find.text('Canvas Quality Tier'), findsOneWidget);
      expect(find.text('Gesso Preparation'), findsOneWidget);
      expect(find.text('Paper Quality Upgrade'), findsNothing);
      expect(tester.takeException(), isNull);

      // Switch to Live Event Artist -> hides Paper/Canvas/Frame/Delivery, shows Live Event Booking
      await tester.ensureVisible(find.byKey(const Key('drawing_mode_event')));
      await tester.tap(find.byKey(const Key('drawing_mode_event')));
      await tester.pumpAndSettle();

      expect(find.text('Live Event Booking'), findsOneWidget);
      expect(find.text('Guest Sketch Corner'), findsOneWidget);
      expect(find.text('Canvas Quality Tier'), findsNothing);
      expect(find.text('Frame Requirement (Auto-matched Size)'), findsNothing);
      expect(find.text('50% Advance Reserves Event Date'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
