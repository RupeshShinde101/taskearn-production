import 'core/config/app_config.dart';
import 'main.dart' as entry;

Future<void> main() async {
  AppConfig.currentFlavor = AppFlavor.poster;
  await entry.bootstrapApp(AppFlavor.poster);
}
