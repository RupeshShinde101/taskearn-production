import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import 'package:razorpay_flutter/razorpay_flutter.dart';
import '../../../core/config/app_config.dart';
import '../../providers/wallet_provider.dart';
import '../../providers/auth_provider.dart';
import '../../models/wallet.dart';
import '../../../core/storage/storage_service.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/stitch_theme.dart';
import '../../widgets/payment_completed_dialog.dart';

class WalletScreen extends StatefulWidget {
  final String? initialRole;
  const WalletScreen({super.key, this.initialRole});

  @override
  State<WalletScreen> createState() => _WalletScreenState();
}

class _WalletScreenState extends State<WalletScreen> with WidgetsBindingObserver {
  static const String _savedPaymentDetailsKey = 'taskearn_payment_details';
  late Razorpay _razorpay;
  bool _initialLoadComplete = false;
  late String _selectedRole;
  String? _activeTopUpOrderId;
  bool _topUpCallbackHandled = false;
  bool _recoveringTopUp = false;

  void _openWalletPage(Widget page) {
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => page),
    );
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final user = context.read<AuthProvider>().user;
    if (AppConfig.isPartnerApp) {
      _selectedRole = (user?.isStorePartner == true) ? 'store' : 'partner';
    } else {
      _selectedRole = 'poster';
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final w = context.read<WalletProvider>();
      Future.wait([
        w.fetchWallet(role: _selectedRole),
        w.fetchTransactions(role: _selectedRole),
        w.fetchWithdrawals(),
      ]).whenComplete(() {
        if (!mounted) return;
        setState(() => _initialLoadComplete = true);
      });
    });

    _razorpay = Razorpay();
    _razorpay.on(Razorpay.EVENT_PAYMENT_SUCCESS, _onPaymentSuccess);
    _razorpay.on(Razorpay.EVENT_PAYMENT_ERROR, _onPaymentError);
    _razorpay.on(Razorpay.EVENT_EXTERNAL_WALLET, _onExternalWallet);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _razorpay.clear();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed &&
        _activeTopUpOrderId != null &&
        !_topUpCallbackHandled) {
      Future.delayed(const Duration(milliseconds: 1200), () {
        if (mounted && _activeTopUpOrderId != null && !_topUpCallbackHandled) {
          unawaited(_recoverWalletTopUpIfPaid());
        }
      });
    }
  }

  Future<void> _recoverWalletTopUpIfPaid() async {
    final oid = _activeTopUpOrderId;
    if (oid == null || _recoveringTopUp || _topUpCallbackHandled || !mounted) return;
    _recoveringTopUp = true;
    try {
      final ok = await context.read<WalletProvider>().recoverTopUp(oid);
      if (ok && mounted) {
        _topUpCallbackHandled = true;
        _activeTopUpOrderId = null;
        await PaymentCompletedDialog.show(
          context,
          title: 'Payment Completed!',
          subtitle: 'Your wallet top-up was verified and credited successfully.',
          primaryLabel: Navigator.canPop(context) ? 'Continue' : 'Done',
        );
        if (mounted && Navigator.canPop(context)) {
          Navigator.of(context).pop(true);
        }
      }
    } finally {
      _recoveringTopUp = false;
    }
  }

  void _onPaymentSuccess(PaymentSuccessResponse response) async {
    _topUpCallbackHandled = true;
    _activeTopUpOrderId = null;
    // Show a non-dismissible loading dialog while we verify with the backend.
    // This prevents the user from navigating away and losing the context.
    if (mounted) {
      showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (_) => const AlertDialog(
          content: Row(
            children: [
              CircularProgressIndicator(),
              SizedBox(width: 16),
              Text('Verifying payment…'),
            ],
          ),
        ),
      );
    }

    final wallet = context.read<WalletProvider>();
    final ok = await wallet.verifyTopUp(
      paymentId: response.paymentId ?? '',
      orderId: response.orderId ?? '',
      signature: response.signature ?? '',
    );

    if (!mounted) return;
    Navigator.of(context, rootNavigator: true).pop(); // dismiss loading dialog

    if (ok) {
      await PaymentCompletedDialog.show(
        context,
        title: 'Payment Completed!',
        subtitle: 'Your wallet top-up was verified and credited successfully.',
        primaryLabel: Navigator.canPop(context) ? 'Continue' : 'Done',
      );
      if (mounted && Navigator.canPop(context)) {
        Navigator.of(context).pop(true);
      }
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(wallet.error ?? 'Payment verification failed.'),
          backgroundColor: AppColors.danger,
          duration: const Duration(seconds: 4),
        ),
      );
    }
  }

  void _onPaymentError(PaymentFailureResponse response) {
    _topUpCallbackHandled = true;
    _activeTopUpOrderId = null;
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('Payment failed: ${response.message ?? "Try again"}'),
        backgroundColor: AppColors.danger,
      ),
    );
  }

  void _onExternalWallet(ExternalWalletResponse response) {
    unawaited(_recoverWalletTopUpIfPaid());
  }

  void _showAddMoney() {
    final amtCtrl = TextEditingController();
    String? inlineError;
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) => SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(
              24, 24, 24, MediaQuery.of(ctx).viewInsets.bottom + 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Add Money to Wallet',
                  style:
                      TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
              const SizedBox(height: 16),
              // Quick amounts
              Wrap(
                spacing: 8,
                children: [100, 200, 500, 1000].map((amt) {
                  return GestureDetector(
                    onTap: () {
                      amtCtrl.text = '$amt';
                      if (inlineError != null) {
                        setModalState(() => inlineError = null);
                      }
                    },
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 16, vertical: 8),
                      decoration: BoxDecoration(
                        color: AppColors.light,
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(color: AppColors.border),
                      ),
                      child: Text('₹$amt',
                          style: const TextStyle(
                              fontWeight: FontWeight.w600)),
                    ),
                  );
                }).toList(),
              ),
              const SizedBox(height: 16),
              TextField(
                controller: amtCtrl,
                keyboardType: TextInputType.number,
                onChanged: (_) {
                  if (inlineError != null) {
                    setModalState(() => inlineError = null);
                  }
                },
                decoration: InputDecoration(
                  labelText: 'Amount (₹)',
                  prefixIcon: const Icon(Icons.currency_rupee),
                  errorText: inlineError,
                ),
              ),
              const SizedBox(height: 20),
              SizedBox(
                width: double.infinity,
                child: ElevatedButton(
                  onPressed: () async {
                    final amt = double.tryParse(amtCtrl.text);
                    if (amt == null || amt < 1) {
                      setModalState(() => inlineError = 'Enter a valid amount (min ₹1)');
                      return;
                    }
                    Navigator.pop(ctx);

                    final wallet = context.read<WalletProvider>();
                    final auth = context.read<AuthProvider>();
                    final order = await wallet.createTopUpOrder(amt);
                  if (order == null) {
                    if (!mounted) return;
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(wallet.error ?? 'Failed to create order'),
                        backgroundColor: AppColors.danger,
                      ),
                    );
                    return;
                  }

                  final user = auth.user;
                  // Backend returns dynamic key + 'orderId' (camelCase) and 'amount' in paise.
                  final rzpKey = (order['key'] ??
                          order['razorpayKeyId'] ??
                          order['razorpay_key_id'] ??
                          order['razorpay_key'] ??
                          '')
                      .toString()
                      .trim();
                  if (rzpKey.isEmpty) {
                    if (!mounted) return;
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text('Payment gateway key unavailable from server. Please retry.'),
                        backgroundColor: AppColors.danger,
                      ),
                    );
                    return;
                  }
                  final topUpOrderId =
                      (order['orderId'] ?? order['order_id'] ?? order['id'] ?? '').toString().trim();
                  _activeTopUpOrderId = topUpOrderId.isNotEmpty ? topUpOrderId : null;
                  _topUpCallbackHandled = false;
                  final options = <String, dynamic>{
                    'key': rzpKey,
                    'order_id': topUpOrderId,
                    'amount': order['amount'], // already in paise from backend
                    'currency': order['currency'] ?? 'INR',
                    'name': 'WorkMate4U',
                    'description': 'Wallet Top-up',
                    'prefill': {
                      'contact': user?.phone ?? '',
                      'email': user?.email ?? '',
                    },
                    'theme': {'color': '#6366F1'},
                  };
                  try {
                    _razorpay.open(options);
                  } catch (e) {
                    if (!mounted) return;
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text('Could not open payment: $e')),
                    );
                  }
                },
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.primary,
                  foregroundColor: Colors.white,
                  minimumSize: const Size(double.infinity, 48),
                ),
                child: const Text('Proceed to Pay'),
              ),
            ),
            ],
          ),
        ),
      ),
    ).whenComplete(amtCtrl.dispose);
  }

  void _showWithdraw() async {
    final auth = context.read<AuthProvider>();
    final wallet = context.read<WalletProvider>();
    final user = auth.user;
    final suspendedUntil = user?.suspendedUntil;
    if ((user?.isSuspended ?? false) &&
        suspendedUntil != null &&
        suspendedUntil.isAfter(DateTime.now())) {
      final endTime =
          '${suspendedUntil.day}/${suspendedUntil.month}/${suspendedUntil.year} ${TimeOfDay.fromDateTime(suspendedUntil).format(context)}';
      _showWalletAlert(
        title: 'Withdrawals Blocked',
        message:
            'Your account is suspended until $endTime. You cannot withdraw during suspension.',
      );
      return;
    }

    final kycStatus = (user?.kycStatus ?? 'none').toLowerCase();
    if (!(user?.isKycVerified ?? false)) {
      final message = kycStatus == 'pending'
          ? 'Your KYC is under review. You can withdraw once it is approved.'
          : kycStatus == 'rejected'
              ? 'Your previous KYC was rejected. Please re-submit valid documents.'
              : 'Complete KYC verification before withdrawing.';
      final goToKyc = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('KYC Verification Required'),
          content: Text(message),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel'),
            ),
            ElevatedButton(
              onPressed: () => Navigator.pop(ctx, true),
              style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.primary,
                foregroundColor: Colors.white,
              ),
              child: const Text('Go to KYC'),
            ),
          ],
        ),
      );
      if (goToKyc == true && mounted) {
        context.push('/kyc');
      }
      return;
    }

    final savedDetails = _loadSavedPaymentDetails();
    final amtCtrl = TextEditingController();
    final bankNameCtrl = TextEditingController(text: savedDetails?.bankName ?? '');
    final bankCtrl = TextEditingController(text: savedDetails?.accountNumber ?? '');
    final confirmBankCtrl = TextEditingController(text: savedDetails?.accountNumber ?? '');
    final ifscCtrl = TextEditingController(text: savedDetails?.ifscCode ?? '');
    final holderCtrl = TextEditingController(text: savedDetails?.accountHolder ?? '');
    bool useSavedDetails = savedDetails != null;
    String? errorText;
    bool submitting = false;

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) {
          final availableBalance = wallet.balance.balance;

          Future<void> submit() async {
            await auth.refreshUser();
            await wallet.fetchWallet();
            if (!mounted) return;

            final latestUser = auth.user;
            final latestSuspendedUntil = latestUser?.suspendedUntil;
            if ((latestUser?.isSuspended ?? false) &&
                latestSuspendedUntil != null &&
                latestSuspendedUntil.isAfter(DateTime.now())) {
              final endTime =
                  '${latestSuspendedUntil.day}/${latestSuspendedUntil.month}/${latestSuspendedUntil.year} ${TimeOfDay.fromDateTime(latestSuspendedUntil).format(context)}';
              setSheetState(() {
                errorText =
                    'Your account is suspended until $endTime. You cannot withdraw during suspension.';
              });
              return;
            }

            final latestKycStatus = (latestUser?.kycStatus ?? 'none').toLowerCase();
            if (!(latestUser?.isKycVerified ?? false)) {
              setSheetState(() {
                errorText = latestKycStatus == 'pending'
                    ? 'Your KYC is under review. You can withdraw once it is approved.'
                    : latestKycStatus == 'rejected'
                        ? 'Your previous KYC was rejected. Please re-submit valid documents.'
                        : 'Complete KYC verification before withdrawing.';
              });
              return;
            }

            final amt = double.tryParse(amtCtrl.text.trim());
            if (amt == null || amt < 100) {
              setSheetState(() => errorText = 'Minimum withdrawal amount is ₹100');
              return;
            }
            if (wallet.balance.balance < amt) {
              setSheetState(() => errorText =
                  'Insufficient balance. Available: ₹${wallet.balance.balance.toStringAsFixed(2)}');
              return;
            }

            final bankName = bankNameCtrl.text.trim();
            final accountHolder = holderCtrl.text.trim();
            final accountNumber = bankCtrl.text.trim();
            final confirmAccountNumber = confirmBankCtrl.text.trim();
            final ifscCode = ifscCtrl.text.trim().toUpperCase();

            if (!bankName.isNotEmpty) {
              setSheetState(() => errorText = 'Please enter your bank name');
              return;
            }
            if (accountHolder.length < 3) {
              setSheetState(() => errorText =
                  'Please enter account holder name (min 3 characters)');
              return;
            }
            if (!RegExp(r'^\d{9,18}$').hasMatch(accountNumber)) {
              setSheetState(() => errorText = 'Account number must be 9-18 digits');
              return;
            }
            if (accountNumber != confirmAccountNumber) {
              setSheetState(() => errorText = 'Account numbers do not match');
              return;
            }
            if (!RegExp(r'^[A-Z]{4}0[A-Z0-9]{6}$').hasMatch(ifscCode)) {
              setSheetState(() => errorText =
                  'Invalid IFSC code format (e.g. HDFC0001234)');
              return;
            }

            setSheetState(() {
              errorText = null;
              submitting = true;
            });

            final ok = await wallet.requestWithdrawal(
                  amount: amt,
                  bankName: bankName,
                  bankAccount: accountNumber,
                  ifscCode: ifscCode,
                  accountHolder: accountHolder,
                  refreshAfter: false,
                );
            if (!mounted) return;

            setSheetState(() => submitting = false);
            if (!ok) {
              setSheetState(() => errorText =
                  wallet.error ?? 'Withdrawal failed. Please try again.');
              return;
            }

            await _savePaymentDetails(_SavedPaymentDetails(
              bankName: bankName,
              accountHolder: accountHolder,
              accountNumber: accountNumber,
              ifscCode: ifscCode,
            ));
            if (!mounted || !ctx.mounted) return;
            Navigator.of(ctx).pop();
            unawaited(Future.wait([
              wallet.fetchWallet(),
              wallet.fetchWithdrawals(),
            ]));
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text(
                  '₹${amt.toStringAsFixed(2)} withdrawal request submitted! Amount will be transferred to your bank account within 24 hours.',
                ),
                backgroundColor: AppColors.success,
              ),
            );
          }

          return SingleChildScrollView(
            padding: EdgeInsets.fromLTRB(
                24, 24, 24, MediaQuery.of(ctx).viewInsets.bottom + 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('Withdraw Funds',
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
                const SizedBox(height: 8),
                Text(
                  'Available balance: ₹${availableBalance.toStringAsFixed(2)}',
                  style: const TextStyle(color: AppColors.gray, fontSize: 13),
                ),
                const SizedBox(height: 16),
                TextField(
                  controller: amtCtrl,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  decoration: const InputDecoration(
                    labelText: 'Amount (₹)',
                    helperText: 'Minimum withdrawal amount is ₹100',
                  ),
                ),
                const SizedBox(height: 12),
                if (savedDetails != null) ...[
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: const Color(0xFFF8FAFC),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: const Color(0xFFE2E8F0)),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            const Icon(Icons.account_balance_rounded,
                                size: 18, color: AppColors.primary),
                            const SizedBox(width: 8),
                            const Text('Saved bank details',
                                style: TextStyle(fontWeight: FontWeight.w700)),
                            const Spacer(),
                            Switch.adaptive(
                              value: useSavedDetails,
                              onChanged: (value) =>
                                  setSheetState(() => useSavedDetails = value),
                            ),
                          ],
                        ),
                        Text(
                          '${savedDetails.bankName} • **** ${savedDetails.accountNumber.substring(savedDetails.accountNumber.length - 4)}',
                          style: const TextStyle(fontSize: 13, color: AppColors.gray),
                        ),
                        Text(
                          savedDetails.ifscCode,
                          style: const TextStyle(fontSize: 12, color: AppColors.gray),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                ],
                if (!useSavedDetails) ...[
                  TextField(
                    controller: bankNameCtrl,
                    decoration: const InputDecoration(
                        labelText: 'Bank Name (e.g. SBI, HDFC)'),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: holderCtrl,
                    decoration:
                        const InputDecoration(labelText: 'Account Holder Name'),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: bankCtrl,
                    keyboardType: TextInputType.number,
                    decoration:
                        const InputDecoration(labelText: 'Bank Account Number'),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: confirmBankCtrl,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                        labelText: 'Confirm Account Number'),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: ifscCtrl,
                    textCapitalization: TextCapitalization.characters,
                    decoration: const InputDecoration(labelText: 'IFSC Code'),
                  ),
                  const SizedBox(height: 12),
                ],
                if (useSavedDetails && savedDetails != null) ...[
                  TextField(
                    controller: bankNameCtrl,
                    enabled: false,
                    decoration: const InputDecoration(labelText: 'Bank Name'),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: holderCtrl,
                    enabled: false,
                    decoration:
                        const InputDecoration(labelText: 'Account Holder Name'),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: bankCtrl,
                    enabled: false,
                    decoration:
                        const InputDecoration(labelText: 'Bank Account Number'),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: ifscCtrl,
                    enabled: false,
                    decoration: const InputDecoration(labelText: 'IFSC Code'),
                  ),
                  const SizedBox(height: 12),
                ],
                if (errorText != null) ...[
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: const Color(0xFFFEF2F2),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: const Color(0xFFFECACA)),
                    ),
                    child: Text(
                      errorText!,
                      style: const TextStyle(color: AppColors.danger, fontSize: 12),
                    ),
                  ),
                  const SizedBox(height: 12),
                ],
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton(
                    onPressed: submitting ? null : submit,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppColors.primary,
                      foregroundColor: Colors.white,
                      minimumSize: const Size(double.infinity, 48),
                    ),
                    child: submitting
                        ? const SizedBox(
                            width: 20,
                            height: 20,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : const Text('Request Withdrawal'),
                  ),
                ),
                const SizedBox(height: 8),
                const Text(
                  'Withdrawal requests are reviewed by admin and processed within 24–48 hours via NEFT/IMPS.',
                  style: TextStyle(fontSize: 11, color: AppColors.gray),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  Future<void> _savePaymentDetails(_SavedPaymentDetails details) {
    return StorageService.setString(
      _savedPaymentDetailsKey,
      jsonEncode(details.toJson()),
    );
  }

  _SavedPaymentDetails? _loadSavedPaymentDetails() {
    final raw = StorageService.getString(_savedPaymentDetailsKey);
    if (raw == null || raw.isEmpty) return null;
    try {
      return _SavedPaymentDetails.fromJson(
        Map<String, dynamic>.from(jsonDecode(raw) as Map),
      );
    } catch (_) {
      return null;
    }
  }

  void _showWalletAlert({required String title, required String message}) {
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('OK'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final sw = MediaQuery.of(context).size.width;
    return Scaffold(
      backgroundColor: StitchColors.canvas,
      body: StitchMapCanvasBackground(
        child: Consumer<WalletProvider>(
          builder: (_, wallet, __) {
            if (!_initialLoadComplete) {
              return const Center(child: CircularProgressIndicator());
            }
            final b = wallet.balance;
            final totalEarned = b.totalEarned > 0
                ? b.totalEarned
                : wallet.transactions
                    .where((t) => t.isCredit)
                    .fold<double>(0, (sum, t) => sum + t.amount);
            final totalSpent = b.totalSpent > 0
                ? b.totalSpent
                : wallet.transactions
                    .where((t) => t.isDebit)
                    .fold<double>(0, (sum, t) => sum + t.amount);
            final balFS = (sw * 0.088).clamp(28.0, 38.0);
            final illW = (sw * 0.34).clamp(110.0, 148.0);
            final illH = (sw * 0.28).clamp(96.0, 126.0);

            return SafeArea(
              child: CustomScrollView(
                slivers: [
                  // ── Clean Refined Cobalt Top App Bar ──────────────────
                  SliverToBoxAdapter(
                    child: Container(
                      padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
                      decoration: BoxDecoration(
                        color: StitchColors.surfaceLowest.withValues(alpha: 0.94),
                        border: const Border(
                          bottom: BorderSide(color: StitchColors.outlineVariant),
                        ),
                      ),
                      child: Row(
                        children: [
                          InkWell(
                            onTap: () {
                              if (Navigator.of(context).canPop()) {
                                Navigator.of(context).pop();
                              } else {
                                context.go('/home');
                              }
                            },
                            borderRadius: BorderRadius.circular(20),
                            child: Container(
                              width: 38,
                              height: 38,
                              decoration: BoxDecoration(
                                color: StitchColors.surfaceLowest,
                                shape: BoxShape.circle,
                                border: Border.all(
                                    color: StitchColors.outlineVariant),
                                boxShadow: StitchColors.softCardShadow,
                              ),
                              child: const Icon(
                                Icons.arrow_back_rounded,
                                color: StitchColors.primary,
                                size: 20,
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),
                          SizedBox(
                            height: 30,
                            child: Image.asset(
                              'assets/images/stitch/w4u_logo.png',
                              fit: BoxFit.contain,
                              errorBuilder: (_, __, ___) => const Text(
                                'W4U',
                                style: TextStyle(
                                  color: StitchColors.brandCobalt,
                                  fontWeight: FontWeight.w900,
                                  fontSize: 20,
                                ),
                              ),
                            ),
                          ),
                          const Spacer(),
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 11, vertical: 6),
                            decoration: BoxDecoration(
                              color: StitchColors.accentMint,
                              borderRadius: BorderRadius.circular(999),
                              border: Border.all(
                                color: StitchColors.accentMintInk
                                    .withValues(alpha: 0.25),
                              ),
                            ),
                            child: const Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.verified_outlined,
                                  color: StitchColors.accentMintInk,
                                  size: 14,
                                ),
                                SizedBox(width: 5),
                                Text(
                                  'Secure Wallet',
                                  style: TextStyle(
                                    color: StitchColors.accentMintInk,
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),

                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(16, 16, 16, 28),
                      child: Center(
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 440),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              // ── Floating Available Balance Hero Card ──
                              StitchFadeSlideIn(
                                child: Container(
                                  width: double.infinity,
                                  decoration: BoxDecoration(
                                    gradient: const LinearGradient(
                                      colors: [
                                        StitchColors.surfaceLowest,
                                        StitchColors.surfaceLow,
                                        StitchColors.surfaceContainer,
                                      ],
                                      begin: Alignment.topLeft,
                                      end: Alignment.bottomRight,
                                    ),
                                    borderRadius: BorderRadius.circular(22),
                                    border: Border.all(
                                        color: StitchColors.primaryContainer
                                            .withValues(alpha: 0.30)),
                                    boxShadow: StitchColors.softCardShadow,
                                  ),
                                  child: ClipRRect(
                                    borderRadius: BorderRadius.circular(21),
                                    child: Stack(
                                      children: [
                                        Positioned.fill(
                                          child: IgnorePointer(
                                            child: CustomPaint(
                                              painter:
                                                  _WalletHeroMapLinePainter(),
                                            ),
                                          ),
                                        ),
                                        Padding(
                                          padding: const EdgeInsets.fromLTRB(
                                              18, 18, 12, 18),
                                          child: Row(
                                            children: [
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              _selectedRole == 'store'
                                                  ? 'Store Wallet Balance'
                                                  : AppConfig.isPartnerApp
                                                      ? 'Partner Wallet Balance'
                                                      : 'Available Balance',
                                              style: const TextStyle(
                                                color: StitchColors
                                                    .onSurfaceVariant,
                                                fontSize: 13,
                                                fontWeight: FontWeight.w600,
                                              ),
                                            ),
                                            const SizedBox(height: 6),
                                            FittedBox(
                                              fit: BoxFit.scaleDown,
                                              alignment: Alignment.centerLeft,
                                              child: Text(
                                                '₹${b.balance.toStringAsFixed(2)}',
                                                style: TextStyle(
                                                  color: StitchColors.onSurface,
                                                  fontSize: balFS,
                                                  fontWeight: FontWeight.w800,
                                                  letterSpacing: -0.8,
                                                ),
                                              ),
                                            ),
                                            const SizedBox(height: 8),
                                            Container(
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                      horizontal: 10,
                                                      vertical: 4),
                                              decoration: BoxDecoration(
                                                color: StitchColors.surfaceLowest,
                                                borderRadius:
                                                    BorderRadius.circular(999),
                                                border: Border.all(
                                                  color: StitchColors
                                                      .outlineVariant,
                                                ),
                                              ),
                                              child: const Row(
                                                mainAxisSize: MainAxisSize.min,
                                                children: [
                                                  Icon(
                                                    Icons.shield_outlined,
                                                    size: 13,
                                                    color: StitchColors.primary,
                                                  ),
                                                  SizedBox(width: 4),
                                                  Flexible(
                                                    child: Text(
                                                      'Protected Pay',
                                                      maxLines: 1,
                                                      overflow:
                                                          TextOverflow.ellipsis,
                                                      style: TextStyle(
                                                        fontSize: 11,
                                                        fontWeight:
                                                            FontWeight.w700,
                                                        color: StitchColors
                                                            .primary,
                                                      ),
                                                    ),
                                                  ),
                                                ],
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      StitchHeroBob(
                                        offset: 4,
                                        duration:
                                            const Duration(milliseconds: 4800),
                                        child: Image.asset(
                                          'assets/images/stitch/cobalt_wallet.png',
                                          width: illW,
                                          height: illH,
                                          fit: BoxFit.contain,
                                          errorBuilder: (_, __, ___) =>
                                              Image.asset(
                                            'assets/images/wallet_illustration.png',
                                            width: illW,
                                            height: illH,
                                            fit: BoxFit.contain,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),

                              const SizedBox(height: 14),

                              if (wallet.error != null &&
                                  wallet.error!.isNotEmpty)
                                Container(
                                  width: double.infinity,
                                  margin: const EdgeInsets.only(bottom: 14),
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 14, vertical: 10),
                                  decoration: BoxDecoration(
                                    color: StitchColors.errorContainer,
                                    borderRadius: BorderRadius.circular(16),
                                    border: Border.all(
                                      color: StitchColors.error
                                          .withValues(alpha: 0.35),
                                    ),
                                  ),
                                  child: Row(
                                    children: [
                                      const Icon(Icons.error_outline_rounded,
                                          color: StitchColors.error, size: 20),
                                      const SizedBox(width: 10),
                                      Expanded(
                                        child: Text(
                                          wallet.error!,
                                          style: const TextStyle(
                                            fontSize: 12.5,
                                            color:
                                                StitchColors.onErrorContainer,
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                      ),
                                      TextButton(
                                        onPressed: () {
                                          wallet.clearError();
                                          wallet.fetchWallet(
                                              role: _selectedRole);
                                          wallet.fetchTransactions(
                                              role: _selectedRole);
                                        },
                                        child: const Text('Retry'),
                                      ),
                                    ],
                                  ),
                                ),

                              // ── Quick Actions Card (3-up pill tiles) ──
                              StitchFadeSlideIn(
                                delay: const Duration(milliseconds: 60),
                                child: Container(
                                  width: double.infinity,
                                  decoration: BoxDecoration(
                                    color: StitchColors.surfaceLowest,
                                    borderRadius: BorderRadius.circular(20),
                                    border: Border.all(
                                        color: StitchColors.outlineVariant),
                                    boxShadow: StitchColors.softCardShadow,
                                  ),
                                  padding: const EdgeInsets.all(16),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      const Row(
                                        children: [
                                          Expanded(
                                            child: Text(
                                              'Quick Actions',
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: TextStyle(
                                                fontSize: 16,
                                                fontWeight: FontWeight.w700,
                                                color: StitchColors.onSurface,
                                              ),
                                            ),
                                          ),
                                          SizedBox(width: 8),
                                          Flexible(
                                            child: Text(
                                              'Instant UPI & Bank',
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: TextStyle(
                                                fontSize: 12,
                                                color: StitchColors
                                                    .onSurfaceVariant,
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                      const SizedBox(height: 14),
                                      Row(
                                        children: [
                                          Expanded(
                                            child: _ActionBtn(
                                              icon: Icons.add_rounded,
                                              label: 'Add Money',
                                              color: Colors.white,
                                              circleBg:
                                                  StitchColors.brandCobalt,
                                              onTap: _showAddMoney,
                                            ),
                                          ),
                                          const SizedBox(width: 8),
                                          Expanded(
                                            child: _ActionBtn(
                                              icon: Icons.arrow_upward_rounded,
                                              label: 'Withdraw',
                                              color:
                                                  StitchColors.accentLavenderInk,
                                              circleBg:
                                                  StitchColors.accentLavender,
                                              onTap: _showWithdraw,
                                            ),
                                          ),
                                          const SizedBox(width: 8),
                                          Expanded(
                                            child: _ActionBtn(
                                              icon: Icons.receipt_long_rounded,
                                              label: 'History',
                                              color: StitchColors.accentCyanInk,
                                              circleBg: StitchColors.accentCyan,
                                              onTap: () => _openWalletPage(
                                                  const _HistoryPage()),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ],
                                  ),
                                ),
                              ),

                              const SizedBox(height: 14),

                              // ── Wallet Activity Card (2x2 Balanced Grid) ──
                              StitchFadeSlideIn(
                                delay: const Duration(milliseconds: 110),
                                child: Container(
                                  width: double.infinity,
                                  decoration: BoxDecoration(
                                    color: StitchColors.surfaceLowest,
                                    borderRadius: BorderRadius.circular(20),
                                    border: Border.all(
                                        color: StitchColors.outlineVariant),
                                    boxShadow: StitchColors.softCardShadow,
                                  ),
                                  padding: const EdgeInsets.all(16),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      const Row(
                                        children: [
                                          Expanded(
                                            child: Text(
                                              'Wallet Activity',
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: TextStyle(
                                                fontSize: 16,
                                                fontWeight: FontWeight.w700,
                                                color: StitchColors.onSurface,
                                              ),
                                            ),
                                          ),
                                          SizedBox(width: 8),
                                          Flexible(
                                            child: Text(
                                              'Statements',
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: TextStyle(
                                                fontSize: 12,
                                                fontWeight: FontWeight.w600,
                                                color: StitchColors.primary,
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                      const SizedBox(height: 14),
                                      Row(
                                        children: [
                                          Expanded(
                                            child: _WalletActivityTile(
                                              icon: Icons.swap_horiz_rounded,
                                              title: 'Transactions',
                                              subtitle: 'All activity',
                                              iconColor:
                                                  StitchColors.accentMintInk,
                                              iconBg: StitchColors.accentMint,
                                              onTap: () => _openWalletPage(
                                                  const _TransactionsPage()),
                                            ),
                                          ),
                                          const SizedBox(width: 10),
                                          Expanded(
                                            child: _WalletActivityTile(
                                              icon: Icons
                                                  .account_balance_wallet_rounded,
                                              title: 'Withdrawals',
                                              subtitle: 'Payouts',
                                              iconColor:
                                                  StitchColors.accentPeachInk,
                                              iconBg: StitchColors.accentPeach,
                                              onTap: () => _openWalletPage(
                                                  const _WithdrawalsPage()),
                                            ),
                                          ),
                                        ],
                                      ),
                                      const SizedBox(height: 10),
                                      Row(
                                        children: [
                                          Expanded(
                                            child: _WalletActivityTile(
                                              icon: Icons.trending_up_rounded,
                                              title: 'Earnings',
                                              subtitle: 'Tasks done',
                                              iconColor:
                                                  StitchColors.accentMintInk,
                                              iconBg: StitchColors.accentMint,
                                              onTap: () => _openWalletPage(
                                                  const _EarningsPage()),
                                            ),
                                          ),
                                          const SizedBox(width: 10),
                                          Expanded(
                                            child: _WalletActivityTile(
                                              icon: Icons.trending_down_rounded,
                                              title: 'Spent',
                                              subtitle: 'Posted',
                                              iconColor:
                                                  StitchColors.accentPinkInk,
                                              iconBg: StitchColors.accentPink,
                                              onTap: () => _openWalletPage(
                                                  const _SpentPage()),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ],
                                  ),
                                ),
                              ),

                              const SizedBox(height: 14),

                              // ── Earned vs Spent Cobalt Summary Banner ──
                              StitchFadeSlideIn(
                                delay: const Duration(milliseconds: 160),
                                child: Container(
                                  width: double.infinity,
                                  decoration: BoxDecoration(
                                    gradient: StitchColors.cobaltGradient,
                                    borderRadius: BorderRadius.circular(20),
                                    boxShadow: StitchColors.softCardShadow,
                                  ),
                                  padding: const EdgeInsets.symmetric(
                                      vertical: 20, horizontal: 12),
                                  child: Row(
                                    children: [
                                      _StatItem(
                                        icon: Icons
                                            .account_balance_wallet_outlined,
                                        label: 'Earned',
                                        value:
                                            '₹${totalEarned.toStringAsFixed(0)}',
                                      ),
                                      Container(
                                        width: 1,
                                        height: 44,
                                        color:
                                            Colors.white.withValues(alpha: 0.22),
                                      ),
                                      _StatItem(
                                        icon: Icons.trending_up_rounded,
                                        label: 'Spent',
                                        value:
                                            '₹${totalSpent.toStringAsFixed(0)}',
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}

class _ActionBtn extends StatelessWidget {
  final IconData icon;
  final String label;
  final Color color;
  final Color circleBg;
  final VoidCallback onTap;

  const _ActionBtn({
    required this.icon,
    required this.label,
    required this.color,
    required this.circleBg,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(16),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 6),
        decoration: BoxDecoration(
          color: StitchColors.surfaceLow,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: StitchColors.outlineVariant),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                color: circleBg,
                shape: BoxShape.circle,
              ),
              child: Icon(icon, color: color, size: 22),
            ),
            const SizedBox(height: 8),
            Text(
              label,
              textAlign: TextAlign.center,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: StitchColors.onSurface,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _WalletActivityTile extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final Color iconColor;
  final Color iconBg;
  final VoidCallback onTap;

  const _WalletActivityTile({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.iconColor,
    required this.iconBg,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(16),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
        decoration: BoxDecoration(
          color: StitchColors.surfaceLowest,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: StitchColors.outlineVariant),
        ),
        child: Row(
          children: [
            Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(
                color: iconBg,
                shape: BoxShape.circle,
              ),
              child: Icon(icon, color: iconColor, size: 18),
            ),
            const SizedBox(width: 9),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600,
                      color: StitchColors.onSurface,
                    ),
                  ),
                  Text(
                    subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 11.5,
                      color: StitchColors.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SavedPaymentDetails {
  final String bankName;
  final String accountHolder;
  final String accountNumber;
  final String ifscCode;

  const _SavedPaymentDetails({
    required this.bankName,
    required this.accountHolder,
    required this.accountNumber,
    required this.ifscCode,
  });

  factory _SavedPaymentDetails.fromJson(Map<String, dynamic> json) {
    return _SavedPaymentDetails(
      bankName: json['bankName']?.toString() ?? '',
      accountHolder: json['accountHolder']?.toString() ?? '',
      accountNumber: json['accountNumber']?.toString() ?? '',
      ifscCode: json['ifscCode']?.toString() ?? '',
    );
  }

  Map<String, dynamic> toJson() => {
        'bankName': bankName,
        'accountHolder': accountHolder,
        'accountNumber': accountNumber,
        'ifscCode': ifscCode,
      };
}

// ── Stats item widget ─────────────────────────────────────────────────────────
class _StatItem extends StatelessWidget {
  final IconData icon;
  final String label;
  final String value;

  const _StatItem({
    required this.icon,
    required this.label,
    required this.value,
  });

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, color: Colors.white70, size: 22),
          const SizedBox(height: 4),
          Text(value,
              style: const TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.w800,
                  fontSize: 15)),
          Text(label,
              style: const TextStyle(
                  color: Colors.white70, fontSize: 11)),
        ],
      ),
    );
  }
}

class _TransactionList extends StatefulWidget {
  final List<Transaction> transactions;
  const _TransactionList({required this.transactions});

  @override
  State<_TransactionList> createState() => _TransactionListState();
}

class _TransactionListState extends State<_TransactionList> {
  static const int _pageSize = 10;
  int _page = 0;

  int get _pageCount =>
      widget.transactions.isEmpty ? 1 : ((widget.transactions.length - 1) ~/ _pageSize) + 1;

  List<Transaction> get _visibleTransactions {
    final start = _page * _pageSize;
    final end = (start + _pageSize).clamp(0, widget.transactions.length);
    return widget.transactions.sublist(start, end);
  }

  @override
  void didUpdateWidget(covariant _TransactionList oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_page >= _pageCount) {
      _page = _pageCount - 1;
    }
  }

  @override
  Widget build(BuildContext context) {
    if (widget.transactions.isEmpty) {
      return const Center(
        child: Text('No transactions yet',
            style: TextStyle(color: AppColors.gray)),
      );
    }

    final visibleTransactions = _visibleTransactions;
    final start = (_page * _pageSize) + 1;
    final end = (_page * _pageSize) + visibleTransactions.length;

    return Column(
      children: [
        Expanded(
          child: AnimatedSwitcher(
            duration: const Duration(milliseconds: 220),
            switchInCurve: Curves.easeOut,
            switchOutCurve: Curves.easeIn,
            child: ListView.separated(
              key: ValueKey(_page),
              itemCount: visibleTransactions.length,
              separatorBuilder: (_, __) => const Divider(height: 1),
              itemBuilder: (_, i) {
                final t = visibleTransactions[i];
                return ListTile(
                  leading: CircleAvatar(
                    backgroundColor:
                        (t.isCredit ? AppColors.success : AppColors.danger)
                            .withValues(alpha: 0.1),
                    child: Icon(
                      t.isCredit ? Icons.arrow_downward : Icons.arrow_upward,
                      color: t.isCredit ? AppColors.success : AppColors.danger,
                      size: 18,
                    ),
                  ),
                  title: Text(t.description,
                      style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14)),
                  subtitle: Text(
                      '${t.typeLabel} · ${_fmt(t.createdAt)}',
                      style: const TextStyle(fontSize: 12, color: AppColors.gray)),
                  trailing: Text(
                    '${t.isCredit ? '+' : '-'}₹${t.amount.toStringAsFixed(0)}',
                    style: TextStyle(
                      color: t.isCredit ? AppColors.success : AppColors.danger,
                      fontWeight: FontWeight.w700,
                      fontSize: 15,
                    ),
                  ),
                );
              },
            ),
          ),
        ),
        _PaginationBar(
          page: _page,
          pageCount: _pageCount,
          rangeLabel: '$start-$end of ${widget.transactions.length}',
          onPrevious: _page == 0 ? null : () => setState(() => _page--),
          onNext: _page >= _pageCount - 1 ? null : () => setState(() => _page++),
        ),
      ],
    );
  }

  String _fmt(DateTime dt) =>
      '${dt.day}/${dt.month}/${dt.year}';
}

class _WithdrawalList extends StatefulWidget {
  final List<WithdrawalRequest> withdrawals;
  const _WithdrawalList({required this.withdrawals});

  @override
  State<_WithdrawalList> createState() => _WithdrawalListState();
}

class _WithdrawalListState extends State<_WithdrawalList> {
  static const int _pageSize = 10;
  int _page = 0;

  int get _pageCount =>
      widget.withdrawals.isEmpty ? 1 : ((widget.withdrawals.length - 1) ~/ _pageSize) + 1;

  List<WithdrawalRequest> get _visibleWithdrawals {
    final start = _page * _pageSize;
    final end = (start + _pageSize).clamp(0, widget.withdrawals.length);
    return widget.withdrawals.sublist(start, end);
  }

  @override
  void didUpdateWidget(covariant _WithdrawalList oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_page >= _pageCount) {
      _page = _pageCount - 1;
    }
  }

  @override
  Widget build(BuildContext context) {
    if (widget.withdrawals.isEmpty) {
      return const Center(
        child: Text('No withdrawal requests yet',
            style: TextStyle(color: AppColors.gray)),
      );
    }

    final visibleWithdrawals = _visibleWithdrawals;
    final start = (_page * _pageSize) + 1;
    final end = (_page * _pageSize) + visibleWithdrawals.length;

    return Column(
      children: [
        Expanded(
          child: AnimatedSwitcher(
            duration: const Duration(milliseconds: 220),
            switchInCurve: Curves.easeOut,
            switchOutCurve: Curves.easeIn,
            child: ListView.separated(
              key: ValueKey(_page),
              itemCount: visibleWithdrawals.length,
              separatorBuilder: (_, __) => const Divider(height: 1),
              itemBuilder: (_, i) {
                final w = visibleWithdrawals[i];
                final isPending = w.status == 'pending';
                return ListTile(
                  leading: CircleAvatar(
                    backgroundColor: (isPending ? AppColors.warning : AppColors.success)
                        .withValues(alpha: 0.1),
                    child: Icon(
                      isPending ? Icons.hourglass_empty : Icons.check_circle_outline,
                      color: isPending ? AppColors.warning : AppColors.success,
                      size: 18,
                    ),
                  ),
                  title: Text('₹${w.amount.toStringAsFixed(0)} withdrawal',
                      style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14)),
                  subtitle: Text(
                      '${w.bankAccount} · ${_fmt(w.requestedAt)}',
                      style: const TextStyle(fontSize: 12, color: AppColors.gray)),
                  trailing: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    decoration: BoxDecoration(
                      color: (isPending ? AppColors.warning : AppColors.success)
                          .withValues(alpha: 0.1),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      w.status.toUpperCase(),
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: isPending ? AppColors.warning : AppColors.success,
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ),
        _PaginationBar(
          page: _page,
          pageCount: _pageCount,
          rangeLabel: '$start-$end of ${widget.withdrawals.length}',
          onPrevious: _page == 0 ? null : () => setState(() => _page--),
          onNext: _page >= _pageCount - 1 ? null : () => setState(() => _page++),
        ),
      ],
    );
  }

  String _fmt(DateTime dt) => '${dt.day}/${dt.month}/${dt.year}';
}

class _PaginationBar extends StatelessWidget {
  final int page;
  final int pageCount;
  final String rangeLabel;
  final VoidCallback? onPrevious;
  final VoidCallback? onNext;

  const _PaginationBar({
    required this.page,
    required this.pageCount,
    required this.rangeLabel,
    required this.onPrevious,
    required this.onNext,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(top: BorderSide(color: Color(0xFFE2E8F0))),
      ),
      child: Row(
        children: [
          _PagerIconButton(
            icon: Icons.chevron_left_rounded,
            onTap: onPrevious,
          ),
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  rangeLabel,
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: Color(0xFF0F172A),
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  'Page ${page + 1} of $pageCount',
                  style: const TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w500,
                    color: Color(0xFF64748B),
                  ),
                ),
              ],
            ),
          ),
          _PagerIconButton(
            icon: Icons.chevron_right_rounded,
            onTap: onNext,
          ),
        ],
      ),
    );
  }
}

class _PagerIconButton extends StatelessWidget {
  final IconData icon;
  final VoidCallback? onTap;

  const _PagerIconButton({
    required this.icon,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final enabled = onTap != null;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      child: Ink(
        width: 44,
        height: 44,
        decoration: BoxDecoration(
          color: enabled ? const Color(0xFFEEF2FF) : const Color(0xFFF8FAFC),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: enabled ? const Color(0xFFC7D2FE) : const Color(0xFFE2E8F0),
          ),
        ),
        child: Icon(
          icon,
          color: enabled ? AppColors.primary : const Color(0xFFCBD5E1),
        ),
      ),
    );
  }
}

// ── Transactions page ─────────────────────────────────────────────────────────
class _TransactionsPage extends StatelessWidget {
  const _TransactionsPage();

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      appBar: AppBar(
        title: const Text('Transaction History'),
        backgroundColor: Colors.white,
        foregroundColor: AppColors.dark,
        elevation: 0,
      ),
      body: Consumer<WalletProvider>(
        builder: (_, wallet, __) {
          if (wallet.isLoading) {
            return const Center(child: CircularProgressIndicator());
          }
          return _TransactionList(transactions: wallet.transactions);
        },
      ),
    );
  }
}

// ── Withdrawals page ──────────────────────────────────────────────────────────
class _WithdrawalsPage extends StatelessWidget {
  const _WithdrawalsPage();

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      appBar: AppBar(
        title: const Text('Withdrawal Requests'),
        backgroundColor: Colors.white,
        foregroundColor: AppColors.dark,
        elevation: 0,
      ),
      body: Consumer<WalletProvider>(
        builder: (_, wallet, __) {
          if (wallet.isLoading) {
            return const Center(child: CircularProgressIndicator());
          }
          return _WithdrawalList(withdrawals: wallet.withdrawals);
        },
      ),
    );
  }
}

// ── My Earnings page ──────────────────────────────────────────────────────────
class _EarningsPage extends StatelessWidget {
  const _EarningsPage();

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      appBar: AppBar(
        title: const Text('My Earnings'),
        backgroundColor: Colors.white,
        foregroundColor: AppColors.dark,
        elevation: 0,
      ),
      body: Consumer<WalletProvider>(
        builder: (_, wallet, __) {
          if (wallet.isLoading) {
            return const Center(child: CircularProgressIndicator());
          }
          final credits = wallet.transactions.where((t) => t.isCredit).toList();
          return _TransactionList(transactions: credits);
        },
      ),
    );
  }
}

// ── Spent page ────────────────────────────────────────────────────────────────
class _SpentPage extends StatelessWidget {
  const _SpentPage();

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      appBar: AppBar(
        title: const Text('Spent'),
        backgroundColor: Colors.white,
        foregroundColor: AppColors.dark,
        elevation: 0,
      ),
      body: Consumer<WalletProvider>(
        builder: (_, wallet, __) {
          if (wallet.isLoading) {
            return const Center(child: CircularProgressIndicator());
          }
          final debits = wallet.transactions.where((t) => !t.isCredit).toList();
          return _TransactionList(transactions: debits);
        },
      ),
    );
  }
}

class _HistoryPage extends StatelessWidget {
  const _HistoryPage();

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      appBar: AppBar(
        title: const Text('Wallet History'),
        backgroundColor: Colors.white,
        foregroundColor: AppColors.dark,
        elevation: 0,
      ),
      body: Consumer<WalletProvider>(
        builder: (_, wallet, __) {
          if (wallet.isLoading) {
            return const Center(child: CircularProgressIndicator());
          }

          final entries = <_HistoryEntry>[
            ...wallet.transactions.map(
              (t) => _HistoryEntry(
                title: t.description,
                subtitle: '${t.typeLabel} · ${_fmtDate(t.createdAt)}',
                amountLabel: '${t.isCredit ? '+' : '-'}₹${t.amount.toStringAsFixed(0)}',
                date: t.createdAt,
                color: t.isCredit ? AppColors.success : AppColors.danger,
                icon: t.isCredit ? Icons.arrow_downward_rounded : Icons.arrow_upward_rounded,
              ),
            ),
            ...wallet.withdrawals.map(
              (w) => _HistoryEntry(
                title: 'Withdrawal Request',
                subtitle: '${w.status.toUpperCase()} · ${_fmtDate(w.requestedAt)}',
                amountLabel: '-₹${w.amount.toStringAsFixed(0)}',
                date: w.requestedAt,
                color: w.status == 'pending' ? AppColors.warning : AppColors.primary,
                icon: w.status == 'pending'
                    ? Icons.hourglass_bottom_rounded
                    : Icons.account_balance_wallet_rounded,
              ),
            ),
          ]..sort((a, b) => b.date.compareTo(a.date));

          return _HistoryList(entries: entries);
        },
      ),
    );
  }
}

class _HistoryEntry {
  final String title;
  final String subtitle;
  final String amountLabel;
  final DateTime date;
  final Color color;
  final IconData icon;

  const _HistoryEntry({
    required this.title,
    required this.subtitle,
    required this.amountLabel,
    required this.date,
    required this.color,
    required this.icon,
  });
}

class _HistoryList extends StatefulWidget {
  final List<_HistoryEntry> entries;

  const _HistoryList({required this.entries});

  @override
  State<_HistoryList> createState() => _HistoryListState();
}

class _HistoryListState extends State<_HistoryList> {
  static const int _pageSize = 10;
  int _page = 0;

  int get _pageCount =>
      widget.entries.isEmpty ? 1 : ((widget.entries.length - 1) ~/ _pageSize) + 1;

  List<_HistoryEntry> get _visibleEntries {
    final start = _page * _pageSize;
    final end = (start + _pageSize).clamp(0, widget.entries.length);
    return widget.entries.sublist(start, end);
  }

  @override
  void didUpdateWidget(covariant _HistoryList oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_page >= _pageCount) {
      _page = _pageCount - 1;
    }
  }

  @override
  Widget build(BuildContext context) {
    if (widget.entries.isEmpty) {
      return const Center(
        child: Text('No wallet history yet',
            style: TextStyle(color: AppColors.gray)),
      );
    }

    final visibleEntries = _visibleEntries;
    final start = (_page * _pageSize) + 1;
    final end = (_page * _pageSize) + visibleEntries.length;

    return Column(
      children: [
        Expanded(
          child: AnimatedSwitcher(
            duration: const Duration(milliseconds: 220),
            switchInCurve: Curves.easeOut,
            switchOutCurve: Curves.easeIn,
            child: ListView.separated(
              key: ValueKey(_page),
              itemCount: visibleEntries.length,
              separatorBuilder: (_, __) => const Divider(height: 1),
              itemBuilder: (_, i) {
                final entry = visibleEntries[i];
                return ListTile(
                  leading: CircleAvatar(
                    backgroundColor: entry.color.withValues(alpha: 0.1),
                    child: Icon(entry.icon, color: entry.color, size: 18),
                  ),
                  title: Text(entry.title,
                      style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14)),
                  subtitle: Text(
                    entry.subtitle,
                    style: const TextStyle(fontSize: 12, color: AppColors.gray),
                  ),
                  trailing: Text(
                    entry.amountLabel,
                    style: TextStyle(
                      color: entry.color,
                      fontWeight: FontWeight.w700,
                      fontSize: 15,
                    ),
                  ),
                );
              },
            ),
          ),
        ),
        _PaginationBar(
          page: _page,
          pageCount: _pageCount,
          rangeLabel: '$start-$end of ${widget.entries.length}',
          onPrevious: _page == 0 ? null : () => setState(() => _page--),
          onNext: _page >= _pageCount - 1 ? null : () => setState(() => _page++),
        ),
      ],
    );
  }
}

String _fmtDate(DateTime dt) => '${dt.day}/${dt.month}/${dt.year}';

class _WalletHeroMapLinePainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final sx = size.width / 360.0;
    final sy = size.height / 170.0;
    final road = Paint()
      ..color = Colors.white.withValues(alpha: 0.42)
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(
        Offset(-10 * sx, 40 * sy),
        Offset(370 * sx, -10 * sy),
        road..strokeWidth = 8 * sx);
    canvas.drawLine(
        Offset(-10 * sx, 130 * sy),
        Offset(370 * sx, 70 * sy),
        road..strokeWidth = 10 * sx);
    canvas.drawLine(
        Offset(210 * sx, -10 * sy),
        Offset(290 * sx, 180 * sy),
        road..strokeWidth = 8 * sx);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
