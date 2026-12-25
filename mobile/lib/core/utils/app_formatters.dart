/// Shared currency and distance formatting helpers.
class AppFormatters {
  AppFormatters._();

  static String inr(num amount, {int decimals = 0}) {
    return '₹${amount.toStringAsFixed(decimals)}';
  }

  static String distanceKm(double km) {
    return '${km.toStringAsFixed(1)} km';
  }
}
