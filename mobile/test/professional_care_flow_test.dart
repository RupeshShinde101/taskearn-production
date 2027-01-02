import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:workmate4u/shared/models/task.dart';
import 'package:workmate4u/shared/providers/auth_provider.dart';
import 'package:workmate4u/shared/providers/task_provider.dart';
import 'package:workmate4u/features/poster/task_flows/category_price_breakdown_screen.dart';
import 'package:workmate4u/features/poster/post_task/post_task_screen.dart';
import 'package:workmate4u/features/poster/task_flows/repair_location_screen.dart';
import 'package:workmate4u/core/storage/storage_service.dart';
import 'package:workmate4u/shared/widgets/wallet_balance_guard.dart';

void main() {
  group('Professional & Care Services updated flows', () {
    setUp(() async {
      SharedPreferences.setMockInitialValues({'profile_mode': 'poster'});
      await StorageService.init();
    });

    test('Data Entry, Tech Support, Tutoring, Digital Marketing, and Business Admin are removed', () {
      final proGroup =
          TaskCategoryGroup.all.firstWhere((g) => g.label == 'Professional');
      expect(
        proGroup.categoryIds,
        equals(['freelancer', 'photography', 'drawing', 'event_help']),
      );
      expect(proGroup.categoryIds, isNot(contains('data_entry')));
      expect(proGroup.categoryIds, isNot(contains('tech_support')));
      expect(proGroup.categoryIds, isNot(contains('tutoring')));

      expect(
        TaskCategoryGroup.freelancerChildIds,
        equals(['graphic_design', 'web_app_tech', 'video_audio_editing']),
      );
      expect(
        TaskCategoryGroup.freelancerChildIds,
        isNot(contains('digital_marketing')),
      );
      expect(
        TaskCategoryGroup.freelancerChildIds,
        isNot(contains('business_admin')),
      );

      final allIds = TaskCategory.all.map((c) => c.id).toSet();
      expect(allIds, isNot(contains('data_entry')));
      expect(allIds, isNot(contains('tech_support')));
      expect(allIds, isNot(contains('tutoring')));
      expect(allIds, isNot(contains('digital_marketing')));
      expect(allIds, isNot(contains('business_admin')));
      expect(Task.isProfessionalOnSiteCategory('tutoring'), isFalse);
      expect(Task.isProfessionalCategory('tutoring'), isFalse);
      expect(Task.usesLocationScreenFlow('tutoring'), isFalse);

      // Remaining Professional children & Care Services use Home-style location screen
      expect(Task.isFreelancerCategory('web_app_tech'), isTrue);
      expect(Task.isFreelancerCategory('graphic_design'), isTrue);
      expect(Task.isFreelancerCategory('video_audio_editing'), isTrue);
      expect(Task.isFreelancerCategory('drawing'), isFalse);

      for (final id in [
        'photography',
        'drawing',
        'event_help',
        'child_care',
        'elder_care',
        'pet_care',
      ]) {
        expect(Task.usesLocationScreenFlow(id), isTrue);
      }
    });

    testWidgets(
        'Professional -> Freelancer skips location popup, hides inline data on PostTaskScreen, and opens Pricing directly',
        (tester) async {
      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider(create: (_) => AuthProvider()),
            ChangeNotifierProvider(create: (_) => TaskProvider()),
          ],
          child: const MaterialApp(home: PostTaskScreen()),
        ),
      );
      await tester.pumpAndSettle();

      // Open Professional popup and verify Data Entry, Tech Support & Tutoring are absent
      await tester.ensureVisible(find.text('Professional'));
      await tester.tap(find.text('Professional'));
      await tester.pumpAndSettle();

      expect(find.text('Freelancer'), findsOneWidget);
      expect(find.text('Photography'), findsOneWidget);
      expect(find.text('Drawing & Sketching'), findsOneWidget);
      expect(find.text('Event Help'), findsOneWidget);
      expect(find.text('Tutoring'), findsNothing);
      expect(find.text('Data Entry'), findsNothing);
      expect(find.text('Tech Support'), findsNothing);

      // Open Freelancer popup and verify Digital Marketing & Business Admin are absent
      await tester.tap(find.text('Freelancer'));
      await tester.pumpAndSettle();

      expect(find.text('Graphic Design & Branding'), findsOneWidget);
      expect(find.text('Web, App & Tech Projects'), findsOneWidget);
      expect(find.text('Video & Audio Editing'), findsOneWidget);
      expect(find.text('Digital Marketing'), findsNothing);
      expect(find.text('Business, Office & Admin'), findsNothing);

      // Tap Web, App & Tech Projects -> skips CategoryLocationSheet and goes directly to CategoryPriceBreakdownScreen
      await tester.tap(find.text('Web, App & Tech Projects'));
      await tester.pumpAndSettle();

      expect(find.text('Add the service location for this task'), findsNothing);
      expect(find.byType(CategoryPriceBreakdownScreen), findsOneWidget);
      expect(find.text('Pricing Model'), findsOneWidget);
      expect(find.text('Project Brief & Requirements'), findsOneWidget);
      expect(find.text('Remote'), findsOneWidget);
      expect(find.text('Platform Fee & GST'), findsOneWidget);
      expect(find.text('Flat ₹12'), findsOneWidget);
      expect(find.text(kPlatformFeeExclusionNote), findsNothing);

      // Navigate back to PostTaskScreen and confirm inline pricing/budget/breakdown data is NOT shown below Other
      await tester.tap(find.byIcon(Icons.arrow_back_rounded).first);
      await tester.pumpAndSettle();

      expect(find.byType(PostTaskScreen), findsOneWidget);
      expect(find.text('Pricing Model'), findsNothing);
      expect(find.text('Project Brief & Requirements'), findsNothing);
      expect(find.text('Price Breakdown'), findsNothing);
      expect(find.text('Budget (₹)'), findsNothing);
    });

    testWidgets(
        'Remaining Professional child category (Photography) uses Home-style RepairLocationScreen and latest Pricing screen',
        (tester) async {
      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider(create: (_) => AuthProvider()),
            ChangeNotifierProvider(create: (_) => TaskProvider()),
          ],
          child: const MaterialApp(home: PostTaskScreen()),
        ),
      );
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.text('Professional'));
      await tester.tap(find.text('Professional'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Photography'));
      await tester.pumpAndSettle();

      expect(find.byType(RepairLocationScreen), findsOneWidget);
      expect(find.text('Enter Location'), findsOneWidget);
      expect(find.text('Step 1 of 2'), findsOneWidget);
    });

    testWidgets(
        'Care Services child category (Child Care) uses Home-style RepairLocationScreen and hides inline data on PostTaskScreen',
        (tester) async {
      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider(create: (_) => AuthProvider()),
            ChangeNotifierProvider(create: (_) => TaskProvider()),
          ],
          child: const MaterialApp(home: PostTaskScreen()),
        ),
      );
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.text('Care Services'));
      await tester.tap(find.text('Care Services'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Child Care'));
      await tester.pumpAndSettle();

      expect(find.byType(RepairLocationScreen), findsOneWidget);
      expect(find.text('Enter Location'), findsOneWidget);
      expect(find.text('Step 1 of 2'), findsOneWidget);

      await tester.tap(find.byIcon(Icons.arrow_back_rounded).first);
      await tester.pumpAndSettle();

      expect(find.byType(PostTaskScreen), findsOneWidget);
      expect(find.text('Price Breakdown'), findsNothing);
      expect(find.text('Budget (₹)'), findsNothing);
    });

    test('Freelancer subcategories match recommended benchmarks', () {
      final gfx = Task.freelancerPricingConfigFor('graphic_design')!;
      expect(gfx.minHourlyRate, 350.0);
      expect(gfx.maxHourlyRate, 800.0);
      expect(gfx.tierById('per_design').benchmarkRange, '₹400–₹700');
      expect(gfx.tierById('logo_pack').benchmarkRange, '₹1,500–₹2,500');
      expect(gfx.tierById('brand_kit').benchmarkRange, '₹4,500–₹8,000');

      final web = Task.freelancerPricingConfigFor('web_app_tech')!;
      expect(web.minHourlyRate, 450.0);
      expect(web.maxHourlyRate, 1200.0);
      expect(web.tierById('bug_fix').benchmarkRange, '₹800–₹1,500');
      expect(web.tierById('landing_page').benchmarkRange, '₹2,500–₹4,000');
      expect(web.tierById('website_pages').benchmarkRange, '₹1,200–₹1,500/pg');
      expect(web.tierById('app_mvp').benchmarkRange, '₹10,000–₹25,000+');

      final vid = Task.freelancerPricingConfigFor('video_audio_editing')!;
      expect(vid.minHourlyRate, 400.0);
      expect(vid.maxHourlyRate, 1000.0);
      expect(vid.tierById('short_reel').benchmarkRange, '₹500–₹800');
      expect(vid.tierById('three_reel_pack').benchmarkRange, '₹1,800');
      expect(
        Task.calculateFreelancerQuote('video_audio_editing',
                mode: 'package', tierId: 'three_reel_pack')
            .suggestedBudget,
        1800.0,
      );
      expect(vid.tierById('audio_episode').benchmarkRange, '₹600–₹1,000');
      expect(
        Task.calculateFreelancerQuote('video_audio_editing',
                mode: 'package', tierId: 'long_video_mins', units: 5)
            .suggestedBudget,
        3350.0, // 600 + 5*550
      );
    });

    testWidgets(
        'Freelancer Pricing screen shows benchmark tiers, removes Task Budget card, and updates total with Flat ₹12 fee',
        (tester) async {
      final proGroup =
          TaskCategoryGroup.all.firstWhere((g) => g.label == 'Professional');
      const webCat = TaskCategory(
        id: 'web_app_tech',
        label: 'Web, App & Tech Projects',
        icon: '🌐',
      );

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider(create: (_) => AuthProvider()),
            ChangeNotifierProvider(create: (_) => TaskProvider()),
          ],
          child: MaterialApp(
            home: CategoryPriceBreakdownScreen(
              parentGroup: proGroup,
              subCategory: webCat,
              address: 'Remote / Online',
              isStepTwo: false,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Task Budget card must be completely removed
      expect(find.text('Task Budget'), findsNothing);
      expect(find.text('Your Offer to Helper (₹) '), findsNothing);

      // Default Web tier: Bug Fix / Script = ₹1100 + ₹12 = ₹1112
      expect(find.text('Bug Fix / Script'), findsWidgets);
      expect(find.text('Landing Page'), findsOneWidget);
      expect(find.text('Website (/page)'), findsOneWidget);
      expect(find.text('App / E-comm'), findsOneWidget);
      expect(find.text('₹1100'), findsWidgets);
      expect(find.text('₹1112'), findsOneWidget);

      // Switch to Website (/page) and increase 1 -> 3 pages (₹1400 * 3 = ₹4200 + ₹12 = ₹4212)
      await tester.tap(find.text('Website (/page)'));
      await tester.pumpAndSettle();
      final unitInc = find.byKey(const Key('freelancer_unit_inc'));
      await tester.ensureVisible(unitInc);
      await tester.tap(unitInc);
      await tester.pumpAndSettle();
      await tester.tap(unitInc);
      await tester.pumpAndSettle();

      expect(find.text('₹4200'), findsWidgets);
      expect(find.text('₹4212'), findsOneWidget);

      // Switch to Hourly Rate: defaults ₹650/hr * 3 hrs = ₹1950, +₹50 & +1 hr = 700 * 4 = ₹2800 (+₹12 = ₹2812)
      final hourlyTab = find.byKey(const Key('freelancer_mode_hourly'));
      await tester.ensureVisible(hourlyTab);
      await tester.tap(hourlyTab);
      await tester.pumpAndSettle();

      expect(find.text('Range ₹450–₹1200/hr'), findsOneWidget);
      await tester.tap(find.byKey(const Key('freelancer_rate_inc')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('freelancer_hours_inc')));
      await tester.pumpAndSettle();

      expect(find.text('₹2800'), findsWidgets);
      expect(find.text('₹2812'), findsOneWidget);
    });

    testWidgets(
        'CategoryPriceBreakdownScreen for Care Services / Professional removes Task Budget card and uses latest pricing model',
        (tester) async {
      final careGroup =
          TaskCategoryGroup.all.firstWhere((g) => g.label == 'Care Services');
      const childCareCat =
          TaskCategory(id: 'child_care', label: 'Child Care', icon: '👶');

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider(create: (_) => AuthProvider()),
            ChangeNotifierProvider(create: (_) => TaskProvider()),
          ],
          child: MaterialApp(
            home: CategoryPriceBreakdownScreen(
              parentGroup: careGroup,
              subCategory: childCareCat,
              address: 'Baner Road, Pune',
              area: 'Baner',
              location: const LatLng(18.559, 73.786),
              isStepTwo: true,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Pricing'), findsOneWidget);
      expect(find.text('Step 2 of 2'), findsOneWidget);
      expect(find.text('Task Budget'), findsNothing);
      expect(find.textContaining('₹12/km'), findsNothing);
      expect(find.text('Platform Fee & GST'), findsOneWidget);
      expect(find.text('Flat ₹12'), findsOneWidget);
      expect(find.text(kPlatformFeeExclusionNote), findsOneWidget);

      // Area suggestion for Child Care Visit (650 * 1.25 = 813) + 12 = 825
      expect(find.text('Service Estimate (Baner)'), findsOneWidget);
      expect(find.text('₹813'), findsOneWidget);
      expect(find.text('₹825'), findsOneWidget);

      // Verify ONLY Child Care card & details are shown (no repeated Elder/Pet cards or Task Details)
      expect(find.text('Task Details'), findsNothing);
      expect(find.text('Child Care Details'), findsOneWidget);
      expect(find.text('Elder Care Details'), findsNothing);
      expect(find.text('Pet Care Details'), findsNothing);
      expect(find.text('1. Care Type'), findsOneWidget);
      expect(find.text('8. Overnight Care'), findsOneWidget);

      // Verify duration-based time slot updates when switching dropdown to Half-Day (5 hrs)
      expect(find.text('08:00 AM – 11:00 AM'), findsOneWidget);
      await tester.ensureVisible(find.text('Visit (3 hrs)'));
      await tester.tap(find.text('Visit (3 hrs)'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Half-Day (5 hrs)').last);
      await tester.pumpAndSettle();
      expect(find.text('08:00 AM – 01:00 PM'), findsOneWidget);
    });
  });
}
