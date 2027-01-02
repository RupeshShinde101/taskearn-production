import 'core/config/app_config.dart';
import 'main.dart' as entry;

Future<void> main() async {
  AppConfig.currentFlavor = AppFlavor.partner;
  await entry.bootstrapApp(AppFlavor.partner);
}
