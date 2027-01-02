import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:workmate4u/features/partner/onboarding/partner_category_screen.dart';
import 'package:workmate4u/features/partner/onboarding/partner_delivery_flow_screens.dart';
import 'package:workmate4u/features/partner/onboarding/partner_store_onboarding_screens.dart';
import 'package:workmate4u/features/partner/onboarding/partner_verification_pending_screen.dart';
import 'package:workmate4u/features/partner/store_hub/store_subscription_dialog.dart';
import 'package:workmate4u/core/config/app_config.dart';
import 'package:workmate4u/shared/providers/auth_provider.dart';
import 'package:workmate4u/shared/features/auth/google_age_consent_screen.dart';
import 'package:workmate4u/features/partner/verification/kyc_screen.dart';
import 'package:workmate4u/core/storage/storage_service.dart';

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await StorageService.init();
    AppConfig.currentFlavor = AppFlavor.partner;
  });

  tearDown(() {
    AppConfig.currentFlavor = AppFlavor.poster;
  });

  Widget wrap(Widget child, AuthProvider auth) {
    return ChangeNotifierProvider.value(
      value: auth,
      child: MaterialApp(home: child),
    );
  }

  void setPhoneSize(WidgetTester tester) {
    tester.view.physicalSize = const Size(390, 884);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
  }

  testWidgets('Partner Stitch onboarding screens render cleanly at 390x884',
      (tester) async {
    setPhoneSize(tester);
    final auth = AuthProvider();

    // 1. Choose Role
    await tester.pumpWidget(wrap(const PartnerCategoryScreen(), auth));
    await tester.pump();
    expect(find.text('Choose Your Role'), findsOneWidget);
    expect(find.text('Store Partner'), findsOneWidget);
    expect(find.text('Freelancer'), findsOneWidget);
    expect(find.text('Step 1 of Onboarding'), findsOneWidget);

    // 2. Select Vehicle
    await tester.pumpWidget(wrap(const PartnerVehicleSelectScreen(), auth));
    await tester.pump();
    expect(find.text('Select Vehicle'), findsOneWidget);
    expect(find.text('Choose your vehicle'), findsOneWidget);
    expect(find.text('Continue with Bike'), findsOneWidget);

    // 3. Partner Info
    await tester.pumpWidget(
      wrap(
        PartnerDeliveryInfoScreen(selectedVehicle: PartnerVehicleChoice.all.first),
        auth,
      ),
    );
    await tester.pump();
    expect(find.text('Partner Information'), findsOneWidget);
    expect(find.text('Live Selfie Verification *'), findsOneWidget);
    expect(find.text('0/6'), findsOneWidget);

    // 4. Vehicle & KYC
    await tester.pumpWidget(
      wrap(
        PartnerVehicleDocsScreen(
          selectedVehicle: PartnerVehicleChoice.all.first,
          name: 'Vishal',
          phone: '9876543210',
          email: 'vishal@example.com',
          address: 'Pune, PIN 411068',
          livePhotoDataUri: '',
        ),
        auth,
      ),
    );
    await tester.pump();
    expect(find.text('Vehicle Registration & KYC'), findsOneWidget);
    expect(find.text('Submit & Continue'), findsOneWidget);

    // 5. Store Setup
    await tester.pumpWidget(
      wrap(
        const PartnerStoreDetailsScreen(storeCategory: 'grocery'),
        auth,
      ),
    );
    await tester.pump();
    expect(find.text('Grocery / Kirana Setup'), findsOneWidget);
    expect(find.text('GST Registered Business'), findsOneWidget);

    // 6. Store Catalog
    await tester.pumpWidget(
      wrap(
        const PartnerStoreCatalogScreen(
          storeCategory: 'grocery',
          ownerName: 'Vishal',
          storeName: 'Nanded Fresh Kirana Store',
          gstEnabled: false,
          gstRate: 0,
          address: 'Pune',
          pincode: '411068',
          lat: 18.52,
          lng: 73.85,
          storeOwnerPhotoDataUri: '',
        ),
        auth,
      ),
    );
    await tester.pump();
    expect(find.text('Grocery / Kirana Catalog'), findsOneWidget);
    expect(find.text('Custom'), findsOneWidget);

    // 7. 90-Day Trial Popup
    await tester.pumpWidget(
      wrap(
        const Scaffold(
          body: StoreTrialActivatedDialog(
            storeName: 'Nanded Fresh Kirana Store',
          ),
        ),
        auth,
      ),
    );
    await tester.pump();
    expect(find.text('90-Day Trial Activated!'), findsOneWidget);
    expect(find.text('Upgrade Plan'), findsOneWidget);
    expect(find.text('Skip for now'), findsOneWidget);

    // 8. Age & Consent (Partner mode)
    await tester.pumpWidget(wrap(const GoogleAgeConsentScreen(), auth));
    await tester.pump();
    expect(find.text('Confirm Age & Legal Consent'), findsOneWidget);
    expect(find.text('Verify Age & Continue'), findsOneWidget);

    // 9. KYC Verification (Partner mode)
    await tester.pumpWidget(wrap(const KycScreen(), auth));
    await tester.pump();
    expect(find.text('KYC Verification'), findsOneWidget);
    expect(find.text('Document Photos'), findsOneWidget);
    expect(find.text('Submit for Verification'), findsOneWidget);

    // 10. Verification Pending
    await tester.pumpWidget(
      wrap(
        const PartnerVerificationPendingScreen(
          categoryLabel: 'Store Partner',
        ),
        auth,
      ),
    );
    await tester.pump();
    expect(find.text('Verification Under Process'), findsWidgets);
    expect(find.text('Check Verification Status'), findsOneWidget);
  });
}
