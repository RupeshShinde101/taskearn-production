import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:latlong2/latlong.dart';
import 'package:provider/provider.dart';
import '../../models/grocery_item.dart';
import '../../models/task.dart';
import '../../providers/auth_provider.dart';
import '../../providers/task_provider.dart';
import '../../theme/app_theme.dart';
import '../../utils/task_validation.dart';
import '../../widgets/profile_mode_switch_dialog.dart';
import '../../widgets/task_posted_success_dialog.dart';
import '../../widgets/wallet_balance_guard.dart';
import 'grocery_shopping_location_screen.dart';

/// Step 4 of 4 for Grocery & Shopping child categories:
/// Clean Two-Card Stack Pricing screen (no price on "Post Task" button)
/// with equal-size "Edit" (redirects to Step 1 Location) & "Confirm" popup.
class GroceryShoppingPriceBreakdownScreen extends StatefulWidget {
  final TaskCategory category;
  final String dropAddress;
  final LatLng dropLocation;
  final String storeName;
  final String pickupAddress;
  final LatLng pickupLocation;
  final double distanceKm;
  final List<SelectedGroceryItem> selectedItems;
  final String? initialTitle;

  const GroceryShoppingPriceBreakdownScreen({
    super.key,
    required this.category,
    required this.dropAddress,
    required this.dropLocation,
    required this.storeName,
    required this.pickupAddress,
    required this.pickupLocation,
    required this.distanceKm,
    required this.selectedItems,
    this.initialTitle,
  });

  @override
  State<GroceryShoppingPriceBreakdownScreen> createState() =>
      _GroceryShoppingPriceBreakdownScreenState();
}

class _GroceryShoppingPriceBreakdownScreenState
    extends State<GroceryShoppingPriceBreakdownScreen> {
  bool _submitting = false;

  bool get _isShopping =>
      Task.normalizeCategoryKey(widget.category.id) == 'shopping';

  double get _deliveryFare {
    if (_isShopping) {
      final base = widget.distanceKm > 1.0
          ? (30.0 + (widget.distanceKm * 12.0).roundToDouble())
          : 40.0;
      return (base + 40.0) < 150.0 ? 150.0 : (base + 40.0);
    }
    return widget.distanceKm > 1.0
        ? (30.0 + (widget.distanceKm * 12.0).roundToDouble())
        : 40.0;
  }

  double get _handlingCharge => _isShopping ? 0.0 : 40.0;

  double get _taskBudget =>
      _isShopping ? _deliveryFare : (Task.calculateDistancePrice(widget.distanceKm, 'groceries') + 40.0);

  double get _displayTaskValue => widget.distanceKm > 1.0
      ? (30.0 + (widget.distanceKm * 12.0).roundToDouble())
      : 40.0;

  double get _totalPay => _isShopping
      ? (_deliveryFare + Task.posterPlatformFeeFlat)
      : (_displayTaskValue + _handlingCharge + Task.posterPlatformFeeFlat);

  String _effectiveTitle() {
    final typed = widget.initialTitle?.trim() ?? '';
    if (typed.isNotEmpty && TaskValidation.validateTaskTitle(typed) == null) {
      return typed;
    }
    final count = widget.selectedItems.length;
    if (_isShopping) {
      return 'Shopping ($count ${count == 1 ? 'item' : 'items'}) from ${widget.storeName}';
    }
    return 'Groceries ($count ${count == 1 ? 'item' : 'items'}) from ${widget.storeName}';
  }

  String _compileDescription() {
    final buf = StringBuffer();
    buf.writeln('• Store: ${widget.storeName}');
    buf.writeln('• Delivery: ${widget.dropAddress}');
    buf.writeln('• Items (${widget.selectedItems.length}):');
    for (final item in widget.selectedItems) {
      buf.writeln('  - ${item.descriptionLine}');
    }
    buf.writeln(
        '• Cost of items: Paid separately by task poster on actual store bill');
    final compactJson =
        jsonEncode(widget.selectedItems.map((e) => e.toCompactJson()).toList());
    buf.write('\n[GROCERY_ITEMS]$compactJson[/GROCERY_ITEMS]');
    return buf.toString();
  }

  Future<void> _onPostTaskPressed() async {
    final totalCost = _totalPay.toInt();
    final totalWeight =
        GroceryCatalog.calculateTotalWeightKg(widget.selectedItems);

    final choice = await showDialog<String>(
      context: context,
      barrierDismissible: true,
      barrierColor: Colors.black.withValues(alpha: 0.5),
      builder: (ctx) => Dialog(
        backgroundColor: Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Confirm Task',
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                  color: Color(0xFF0F172A),
                ),
              ),
              const SizedBox(height: 6),
              Text(
                'Review your ${widget.category.label} order before posting.',
                style: const TextStyle(
                  fontSize: 13,
                  color: Color(0xFF64748B),
                ),
              ),
              const SizedBox(height: 16),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: const Color(0xFFF8FAFC),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: const Color(0xFFE2E8F0)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Expanded(
                          child: Text(
                            '${widget.category.label} • ${widget.selectedItems.length} ${widget.selectedItems.length == 1 ? 'item' : 'items'} (${totalWeight.toStringAsFixed(1)} kg)',
                            style: const TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                              color: Color(0xFF0F172A),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          '₹$totalCost',
                          style: const TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w800,
                            color: Color(0xFF2563EB),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Padding(
                          padding: EdgeInsets.only(top: 1),
                          child: Icon(Icons.storefront_rounded,
                              size: 15, color: Color(0xFF16A34A)),
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            'From: ${widget.storeName}',
                            style: const TextStyle(
                              fontSize: 12,
                              color: Color(0xFF475569),
                              height: 1.35,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Padding(
                          padding: EdgeInsets.only(top: 1),
                          child: Icon(Icons.location_on_outlined,
                              size: 15, color: Color(0xFF64748B)),
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            'To: ${widget.dropAddress}',
                            style: const TextStyle(
                              fontSize: 12,
                              color: Color(0xFF475569),
                              height: 1.35,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 10),
              const Text(
                'No upfront payment required. You pay only after completion.',
                style: TextStyle(
                  fontSize: 11.5,
                  color: Color(0xFF64748B),
                ),
              ),
              const SizedBox(height: 18),
              // Equal-size Edit & Confirm buttons
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () => Navigator.of(ctx).pop('edit'),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: const Color(0xFF334155),
                        side: const BorderSide(color: Color(0xFFCBD5E1)),
                        minimumSize: const Size(0, 48),
                        padding: const EdgeInsets.symmetric(
                            horizontal: 10, vertical: 12),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                      ),
                      child: const Text(
                        'Edit',
                        style: TextStyle(
                          fontSize: 14.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: ElevatedButton(
                      onPressed: () => Navigator.of(ctx).pop('confirm'),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFF2563EB),
                        foregroundColor: Colors.white,
                        elevation: 0,
                        minimumSize: const Size(0, 48),
                        padding: const EdgeInsets.symmetric(
                            horizontal: 10, vertical: 12),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                      ),
                      child: const Text(
                        'Confirm',
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );

    if (!mounted) return;
    if (choice == 'edit') {
      // Redirect directly back to Step 1 Location screen
      Navigator.of(context).popUntil((route) =>
          route.settings.name == GroceryShoppingLocationScreen.routeName ||
          route.isFirst);
      return;
    }
    if (choice == 'confirm') {
      await _submitTask();
    }
  }

  Future<void> _submitTask() async {
    final title = _effectiveTitle();
    final description = _compileDescription();

    final banned = TaskValidation.checkBannedContent(title, description);
    if (banned != null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(banned),
          backgroundColor: AppColors.danger,
          duration: const Duration(seconds: 4),
        ),
      );
      return;
    }

    final auth = context.read<AuthProvider>();
    if (!auth.isPosterMode) {
      final switched = await showProfileModeSwitchDialog(
        context,
        targetMode: 'poster',
        title: 'Switch to Poster Profile',
        message:
            'Posting tasks requires a Poster profile. Would you like to switch to Poster mode to post this task?',
        actionLabel: 'Switch to Poster & Continue',
      );
      if (switched != true || !mounted) return;
    }

    if (!(auth.user?.isKycVerified ?? false)) {
      showDialog(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('KYC Verification Required'),
          content: const Text(
            'You need to complete KYC verification before posting a task.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel'),
            ),
            ElevatedButton(
              onPressed: () {
                Navigator.pop(ctx);
                if (mounted) context.push('/kyc');
              },
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF2563EB),
                foregroundColor: Colors.white,
              ),
              child: const Text('Verify KYC'),
            ),
          ],
        ),
      );
      return;
    }

    final budget = _taskBudget;
    if (!await ensureSufficientWalletBalance(context, taskValue: budget)) {
      return;
    }
    if (!mounted) return;
    final taskData = <String, dynamic>{
      'title': title,
      'description': description,
      'category': widget.category.id,
      'price': budget,
      'budget': budget,
      'service_charge': 0.0,
      'serviceCharge': 0.0,
      'vehicle': 'bike',
      'location': {
        'lat': widget.pickupLocation.latitude,
        'lng': widget.pickupLocation.longitude,
        'address': widget.pickupAddress,
      },
      'pickup_address': widget.pickupAddress,
      'pickupAddress': widget.pickupAddress,
      'delivery_address': widget.dropAddress,
      'drop_location_address': widget.dropAddress,
      'drop_address': widget.dropAddress,
      'dropAddress': widget.dropAddress,
      'drop_location': {
        'lat': widget.dropLocation.latitude,
        'lng': widget.dropLocation.longitude,
        'address': widget.dropAddress,
      },
      'dropLocation': {
        'lat': widget.dropLocation.latitude,
        'lng': widget.dropLocation.longitude,
        'address': widget.dropAddress,
      },
      'separate_costs':
          'Items cost (paid separately by poster directly to helper/store)',
      'grocery_items': widget.selectedItems.map((e) => e.toJson()).toList(),
      'groceryItems': widget.selectedItems.map((e) => e.toJson()).toList(),
    };

    setState(() => _submitting = true);
    final ok = await context.read<TaskProvider>().postTask(taskData);
    if (!mounted) return;
    setState(() => _submitting = false);

    if (ok) {
      final createdTaskId = context.read<TaskProvider>().lastCreatedTaskId;
      await TaskPostedSuccessDialog.show(
        context: context,
        title: title,
        category: widget.category.id,
        budget: budget,
        taskId: createdTaskId,
        onViewTasks: () {
          if (mounted) context.go('/my-tasks');
        },
        onGoHome: () {
          if (mounted) context.go('/home');
        },
      );
      if (mounted) {
        context.go('/my-tasks');
      }
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
              context.read<TaskProvider>().error ?? 'Failed to post task'),
          backgroundColor: AppColors.danger,
        ),
      );
    }
  }

  Widget _buildIncludedCard() {
    final totalWeight =
        GroceryCatalog.calculateTotalWeightKg(widget.selectedItems);
    final points = <String>[
      'Pickup from ${widget.storeName}',
      'Doorstep delivery (${widget.distanceKm.toStringAsFixed(1)} km)',
      '${widget.selectedItems.length} ${widget.selectedItems.length == 1 ? 'item' : 'items'} (${totalWeight.toStringAsFixed(1)} kg) via two-wheeler',
      'Items cost paid separately on actual store bill',
    ];

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  color: const Color(0xFFF1F5F9),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Center(
                  child: Text(widget.category.icon,
                      style: const TextStyle(fontSize: 20)),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _isShopping ? 'Shopping Delivery' : 'Grocery Delivery',
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                        color: Color(0xFF0F172A),
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '${widget.distanceKm.toStringAsFixed(1)} km route',
                      style: const TextStyle(
                        fontSize: 12,
                        color: Color(0xFF64748B),
                      ),
                    ),
                  ],
                ),
              ),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                decoration: BoxDecoration(
                  color: const Color(0xFFEFF6FF),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: const Color(0xFFBFDBFE)),
                ),
                child: Text(
                  '₹${(_isShopping ? _deliveryFare : _displayTaskValue).toInt()}',
                  style: const TextStyle(
                    fontSize: 16.5,
                    fontWeight: FontWeight.w800,
                    color: Color(0xFF1D4ED8),
                  ),
                ),
              ),
            ],
          ),
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 14),
            child: Divider(height: 1, color: Color(0xFFE2E8F0)),
          ),
          const Text(
            'What\'s Included',
            style: TextStyle(
              fontSize: 13.5,
              fontWeight: FontWeight.w700,
              color: Color(0xFF0F172A),
            ),
          ),
          const SizedBox(height: 10),
          ...points.map(
            (point) => Padding(
              padding: const EdgeInsets.only(bottom: 9),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    margin: const EdgeInsets.only(top: 1),
                    width: 18,
                    height: 18,
                    decoration: BoxDecoration(
                      color: const Color(0xFFECFDF5),
                      shape: BoxShape.circle,
                      border: Border.all(color: const Color(0xFF16A34A)),
                    ),
                    child: const Icon(
                      Icons.check_rounded,
                      size: 12,
                      color: Color(0xFF16A34A),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      point,
                      style: const TextStyle(
                        fontSize: 12.5,
                        color: Color(0xFF334155),
                        height: 1.35,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPriceBreakdownCard() {
    final posterFee = Task.posterPlatformFeeFlat.toInt();
    final totalCost = _totalPay.toInt();
    final taskVal =
        (_isShopping ? _deliveryFare : _displayTaskValue).toInt();

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 32,
                height: 32,
                decoration: BoxDecoration(
                  color: const Color(0xFFEFF6FF),
                  borderRadius: BorderRadius.circular(8),
                ),
                alignment: Alignment.center,
                child: const Text(
                  '₹',
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                    color: Color(0xFF2563EB),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              const Expanded(
                child: Text(
                  'Price Breakdown',
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: Color(0xFF0F172A),
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                decoration: BoxDecoration(
                  color: const Color(0xFFECFDF5),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: const Color(0xFFA7F3D0)),
                ),
                child: const Text(
                  'Pay on Verification',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: Color(0xFF065F46),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),

          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                _isShopping ? 'Shopping & Delivery Fare' : 'Task Value',
                style: const TextStyle(
                  fontSize: 13,
                  color: Color(0xFF64748B),
                  fontWeight: FontWeight.w500,
                ),
              ),
              Text(
                '₹$taskVal',
                style: const TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w700,
                  color: Color(0xFF0F172A),
                ),
              ),
            ],
          ),
          if (!_isShopping) ...[
            const SizedBox(height: 10),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Text(
                  'Handling Charges',
                  style: TextStyle(
                    fontSize: 13,
                    color: Color(0xFF64748B),
                    fontWeight: FontWeight.w500,
                  ),
                ),
                Text(
                  '₹${_handlingCharge.toInt()}',
                  style: const TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                    color: Color(0xFF0F172A),
                  ),
                ),
              ],
            ),
          ],
          const SizedBox(height: 10),

          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                children: [
                  const Text(
                    'Platform Fee & GST',
                    style: TextStyle(
                      fontSize: 13,
                      color: Color(0xFF64748B),
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    decoration: BoxDecoration(
                      color: const Color(0xFFEFF6FF),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      'Flat ₹$posterFee',
                      style: const TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w700,
                        color: Color(0xFF2563EB),
                      ),
                    ),
                  ),
                ],
              ),
              Text(
                '₹$posterFee',
                style: const TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w700,
                  color: Color(0xFF0F172A),
                ),
              ),
            ],
          ),

          const Padding(
            padding: EdgeInsets.symmetric(vertical: 14),
            child: Divider(height: 1, color: Color(0xFFE2E8F0)),
          ),

          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: BoxDecoration(
              color: const Color(0xFFF8FAFC),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: const Color(0xFFE2E8F0)),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Total Amount to Pay',
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700,
                        color: Color(0xFF0F172A),
                      ),
                    ),
                    SizedBox(height: 2),
                    Text(
                      'Pay only after work completion',
                      style: TextStyle(
                        fontSize: 11.5,
                        color: Color(0xFF64748B),
                      ),
                    ),
                  ],
                ),
                Text(
                  '₹$totalCost',
                  style: const TextStyle(
                    fontSize: 21,
                    fontWeight: FontWeight.w800,
                    color: Color(0xFF2563EB),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          const Text(
            kPlatformFeeExclusionNote,
            style: TextStyle(
              fontSize: 10.5,
              color: Color(0xFF64748B),
              fontWeight: FontWeight.w500,
              height: 1.35,
            ),
          ),
          const SizedBox(height: 12),

          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: const Color(0xFFFFFBEB),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: const Color(0xFFFDE68A)),
            ),
            child: const Text(
              'Cost of items is paid separately by poster on actual store bill.',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: Color(0xFF92400E),
              ),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      appBar: AppBar(
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.white,
        elevation: 0,
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(1),
          child: Container(height: 1, color: const Color(0xFFE2E8F0)),
        ),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_rounded, color: Color(0xFF0F172A)),
          onPressed: () => Navigator.of(context).pop(),
        ),
        title: const Text(
          'Pricing',
          style: TextStyle(
            fontSize: 17.5,
            fontWeight: FontWeight.w700,
            color: Color(0xFF0F172A),
          ),
        ),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 14),
            child: Center(
              child: Text(
                'Step 4 of 4',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: Colors.grey.shade600,
                ),
              ),
            ),
          ),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _buildIncludedCard(),
                  const SizedBox(height: 14),
                  _buildPriceBreakdownCard(),
                ],
              ),
            ),
          ),

          // Fixed Bottom Bar with "Post Task" Button (no price shown)
          Container(
            padding: EdgeInsets.fromLTRB(
                16, 12, 16, MediaQuery.of(context).padding.bottom + 12),
            decoration: const BoxDecoration(
              color: Colors.white,
              border: Border(top: BorderSide(color: Color(0xFFE2E8F0))),
            ),
            child: SizedBox(
              width: double.infinity,
              height: 50,
              child: ElevatedButton(
                onPressed: _submitting ? null : _onPostTaskPressed,
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF2563EB),
                  foregroundColor: Colors.white,
                  disabledBackgroundColor: const Color(0xFF94A3B8),
                  elevation: 0,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                child: _submitting
                    ? const SizedBox(
                        width: 22,
                        height: 22,
                        child: CircularProgressIndicator(
                          strokeWidth: 2.2,
                          color: Colors.white,
                        ),
                      )
                    : const Text(
                        'Post Task',
                        style: TextStyle(
                          fontSize: 15.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
