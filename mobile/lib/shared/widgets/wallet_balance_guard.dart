import 'package:flutter/material.dart';

/// Shared lower-font note displayed inside all category Price Breakdown cards.
const String kPlatformFeeExclusionNote =
    'Note: Platform fee (including GST) is not calculated in the task value; it is paid directly to the platform.';

/// Always returns true; minimum wallet balance is no longer required to post tasks.
bool hasSufficientBalanceForTask(double walletBalance, double taskValue) {
  return true;
}

/// Minimum wallet balance is no longer required to post tasks.
/// Always returns true immediately without blocking task submission.
Future<bool> ensureSufficientWalletBalance(
  BuildContext context, {
  required double taskValue,
}) async {
  return true;
}
