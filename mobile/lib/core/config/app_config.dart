/// Global flavor configuration distinguishing the Poster app (`Workmate4u`)
/// from the Partner app (`Workmate4u Partner`) within a single repository.
enum AppFlavor {
  poster,
  partner,
}

class AppConfig {
  AppConfig._();

  static AppFlavor currentFlavor = AppFlavor.poster;

  static bool get isPosterApp => currentFlavor == AppFlavor.poster;
  static bool get isPartnerApp => currentFlavor == AppFlavor.partner;

  static String get appType => isPartnerApp ? 'partner' : 'poster';

  static String get appDisplayName =>
      isPartnerApp ? 'Workmate4u Partner' : 'Workmate4u';

  static String get appTagline => isPartnerApp
      ? 'Earn with Verified Skills, Deliveries & Partner Stores'
      : 'Post Tasks & Order from Verified Partner Stores';
}
