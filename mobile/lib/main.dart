import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:provider/provider.dart';
import 'app.dart';
import 'core/config/app_config.dart';
import 'shared/providers/auth_provider.dart';
import 'shared/providers/task_provider.dart';
import 'shared/providers/wallet_provider.dart';
import 'shared/providers/notification_provider.dart';
import 'core/storage/storage_service.dart';
import 'core/notifications/notification_service.dart';
import 'core/location/location_search_service.dart';

Future<void> main() async {
  await bootstrapApp(AppFlavor.poster);
}

Future<void> bootstrapApp(AppFlavor flavor) async {
  AppConfig.currentFlavor = flavor;
  WidgetsFlutterBinding.ensureInitialized();

  // Firebase (required for FCM on mobile)
  if (!kIsWeb) {
    try {
      await Firebase.initializeApp();
      await NotificationService.init();
    } catch (e) {
      debugPrint('[Firebase] Init failed: $e');
    }
  }

  // Lock orientation to portrait (mobile only)
  if (!kIsWeb) {
    await SystemChrome.setPreferredOrientations([
      DeviceOrientation.portraitUp,
      DeviceOrientation.portraitDown,
    ]);

    // Set system UI overlay style
    SystemChrome.setSystemUIOverlayStyle(
      const SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        statusBarIconBrightness: Brightness.dark,
      ),
    );
  }

  await StorageService.init();
  await LocationSearchService.getApiKey();

  runApp(
    MultiProvider(
      providers: [
        ChangeNotifierProvider(create: (_) => AuthProvider()),
        ChangeNotifierProvider(create: (_) => TaskProvider()),
        ChangeNotifierProvider(create: (_) => WalletProvider()),
        ChangeNotifierProvider(create: (_) => NotificationProvider()),
      ],
      child: const Workmate4uApp(),
    ),
  );
}