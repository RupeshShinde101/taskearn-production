import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import '../providers/wallet_provider.dart';

/// Shared lower-font note displayed inside all category Price Breakdown cards.
const String kPlatformFeeExclusionNote =
    'Note: Platform fee (including GST) is not calculated in the task value; it is paid directly to the platform.';

/// Pure check returning true iff [walletBalance] covers at least [taskValue].
bool hasSufficientBalanceForTask(double walletBalance, double taskValue) {
  if (taskValue <= 0) return walletBalance >= 0;
  return walletBalance + 0.0001 >= taskValue;
}

/// Refreshes the user's wallet balance and verifies it is at least [taskValue]
/// before allowing task submission. If short, shows a prompt with a Wallet CTA.
Future<bool> ensureSufficientWalletBalance(
  BuildContext context, {
  required double taskValue,
}) async {
  if (taskValue <= 0) return true;
  final wallet = context.read<WalletProvider>();
  await wallet.fetchWallet();
  if (!context.mounted) return false;

  final available = wallet.balance.balance;
  if (hasSufficientBalanceForTask(available, taskValue)) {
    return true;
  }

  final shortfall = (taskValue - available).clamp(1.0, double.infinity);
  await showDialog<void>(
    context: context,
    builder: (dialogCtx) => AlertDialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      title: const Row(
        children: [
          Icon(Icons.account_balance_wallet_outlined,
              color: Color(0xFFEA580C)),
          SizedBox(width: 10),
          Expanded(
            child: Text(
              'Insufficient Wallet Balance',
              style: TextStyle(fontSize: 16.5, fontWeight: FontWeight.w800),
            ),
          ),
        ],
      ),
      content: Text(
        'You need at least your task value (₹${taskValue.toStringAsFixed(0)}) in your wallet to post this task.\n\n'
        'Current balance: ₹${available.toStringAsFixed(0)}\n'
        'Minimum top-up needed: ₹${shortfall.ceil()}',
        style: const TextStyle(fontSize: 13.5, height: 1.45),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(dialogCtx).pop(),
          child: const Text('Cancel'),
        ),
        ElevatedButton.icon(
          onPressed: () {
            Navigator.of(dialogCtx).pop();
            if (context.mounted) context.push('/wallet');
          },
          style: ElevatedButton.styleFrom(
            backgroundColor: const Color(0xFF2563EB),
            foregroundColor: Colors.white,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(10),
            ),
          ),
          icon: const Icon(Icons.add_rounded, size: 18),
          label: const Text('Add Money to Wallet'),
        ),
      ],
    ),
  );
  return false;
}
