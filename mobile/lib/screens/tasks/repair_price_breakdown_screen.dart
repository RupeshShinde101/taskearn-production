import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:latlong2/latlong.dart';
import 'package:provider/provider.dart';
import '../../models/home_service_option.dart';
import '../../models/task.dart';
import '../../providers/auth_provider.dart';
import '../../providers/task_provider.dart';
import '../../theme/app_theme.dart';
import '../../utils/task_validation.dart';
import '../../widgets/home_service_configurator.dart';
import '../../widgets/profile_mode_switch_dialog.dart';
import '../../widgets/task_posted_success_dialog.dart';
import '../../widgets/wallet_balance_guard.dart';

/// Step 2 of 2 for all Repair child categories:
/// Simple Pricing screen showing service pricing, short included points,
/// Price Breakdown, and Post Task button (which opens an Edit / Confirm popup).
class RepairPriceBreakdownScreen extends StatefulWidget {
  final TaskCategory category;
  final String fullAddress;
  final String rawAddress;
  final String flat;
  final String area;
  final LatLng location;
  final String? initialTitle;

  const RepairPriceBreakdownScreen({
    super.key,
    required this.category,
    required this.fullAddress,
    required this.rawAddress,
    required this.flat,
    required this.area,
    required this.location,
    this.initialTitle,
  });

  @override
  State<RepairPriceBreakdownScreen> createState() =>
      _RepairPriceBreakdownScreenState();
}

class _RepairPriceBreakdownScreenState
    extends State<RepairPriceBreakdownScreen> {
  bool _submitting = false;
  HomeServicePackage? _selectedHomePackage;
  int _homeHours = 2;
  String _homeStartTime = HomeServiceCatalog.slotsForHours(2)[1];

  @override
  void initState() {
    super.initState();
    if (Task.isHomeServiceCategory(widget.category.id)) {
      final packages = HomeServiceCatalog.packagesForCategory(widget.category.id);
      if (packages.isNotEmpty) {
        if (Task.normalizeCategoryKey(widget.category.id) == 'cleaning') {
          _selectedHomePackage =
              HomeServiceCatalog.findById('cleaning', '2bhk') ?? packages.first;
        } else {
          _selectedHomePackage = packages.first;
        }
        if (_selectedHomePackage!.isPerSession) {
          _homeHours = 1;
          _homeStartTime = HomeServiceCatalog.slotsForHours(1)[1];
        }
      }
    }
  }

  bool get _isHomeService => Task.isHomeServiceCategory(widget.category.id);
  bool get _isLaundry => Task.normalizeCategoryKey(widget.category.id) == 'laundry';

  double _servicePrice() {
    if (_isHomeService) {
      if (_selectedHomePackage != null) {
        return HomeServiceCatalog.computePrice(
            _selectedHomePackage!, _homeHours);
      }
      return Task.fixedPriceForHomeCategory(widget.category.id);
    }
    return Task.fixedVisitPriceForRepairCategory(widget.category.id);
  }

  String _serviceVisitTitle() {
    if (_isHomeService) {
      if (_selectedHomePackage != null) {
        return '${_selectedHomePackage!.label} • ${widget.category.label}';
      }
      return Task.homeServiceTitle(widget.category.id);
    }
    return Task.repairVisitTitle(widget.category.id);
  }

  static const Map<String, List<String>> _includedPointsByCategory = {
    'electrician': [
      'On-site inspection & electrical fault diagnosis',
      'Upfront estimate before repair or part replacement',
      'Minor adjustment & safety check included in visit',
      'Spare parts & major labor billed separately on actuals',
    ],
    'plumbing': [
      'On-site leak, pipe & blockage inspection',
      'Upfront repair quote before starting extra work',
      'Basic fitting tightness & flow check included',
      'Spare parts & major labor billed separately on actuals',
    ],
    'carpentry': [
      'On-site measurement & damage inspection',
      'Upfront quote for repair or custom work',
      'Minor hinge/latch tightening check included',
      'Wood, hardware & major labor billed separately',
    ],
    'painting': [
      'On-site wall surface & area inspection',
      'Upfront material & labor estimate for your space',
      'Color & finish guidance during the visit',
      'Paint, putty & full execution billed separately',
    ],
    'vehicle': [
      'On-site vehicle inspection & issue diagnosis',
      'Upfront estimate for servicing or parts',
      'Basic battery & starting check included in visit',
      'Spare parts & major repair billed separately',
    ],
    'cleaning': [
      'Thorough room, kitchen & floor cleaning service',
      'Verified home helper arriving at your doorstep',
      'Standard cleaning & sanitization support included',
      'Extra deep-clean chemicals billed separately if needed',
    ],
    'cooking': [
      'Home-style meal preparation in your kitchen',
      'Fresh hygienic cooking using your ingredients',
      'Kitchen counter cleanup after cooking included',
      'Groceries & extra utensils arranged by poster',
    ],
    'laundry': [
      'Washing, drying & neat folding of daily clothes',
      'Optional pressing/ironing support on site',
      'Careful sorting by fabric and color',
      'Special detergents/softeners billed separately',
    ],
    'gardening': [
      'Lawn trimming, plant pruning & bed weeding',
      'Watering & basic soil care for pots and garden',
      'Garden waste bagging and neat cleanup',
      'New soil, fertilizer & saplings billed separately',
    ],
    'beauty': [
      'Doorstep grooming & salon care by verified helper',
      'Hygienic single-use kits & comfort at home',
      'Consultation before starting the session',
      'Premium consumables billed separately if chosen',
    ],
  };

  List<String> get _includedPoints =>
      _includedPointsByCategory[widget.category.id] ??
      const [
        'On-site technician inspection & diagnosis',
        'Upfront quote before extra work begins',
        'Spare parts & major labor billed separately',
      ];

  String _effectiveTitle() {
    final typed = widget.initialTitle?.trim() ?? '';
    if (typed.isNotEmpty && TaskValidation.validateTaskTitle(typed) == null) {
      return typed;
    }
    if (_isHomeService) {
      if (_selectedHomePackage != null) {
        final unit = HomeServiceCatalog.formatDuration(
          _homeHours,
          package: _selectedHomePackage,
          isWeightBased: _isLaundry,
        );
        return '${_selectedHomePackage!.label} ${widget.category.label} ($unit)';
      }
      return _serviceVisitTitle();
    }
    return '${widget.category.label} Inspection & Repair';
  }

  Future<void> _onPostTaskPressed() async {
    if (_isHomeService && _selectedHomePackage == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Please choose a service type above to continue'),
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }

    final visitPrice = _servicePrice();
    const posterFee = Task.posterPlatformFeeFlat;
    final totalCost = visitPrice + posterFee;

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
                'Review your ${widget.category.label} booking before posting.',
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
                            _isHomeService
                                ? _serviceVisitTitle()
                                : '${widget.category.label} Visit',
                            style: const TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w700,
                              color: Color(0xFF0F172A),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          '₹${totalCost.toInt()}',
                          style: const TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w800,
                            color: Color(0xFF2563EB),
                          ),
                        ),
                      ],
                    ),
                    if (_isHomeService && _selectedHomePackage != null) ...[
                      const SizedBox(height: 6),
                      Row(
                        children: [
                          Icon(
                              _isLaundry
                                  ? Icons.scale_rounded
                                  : Icons.schedule_rounded,
                              size: 15,
                              color: const Color(0xFF2563EB)),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              _isLaundry
                                  ? 'Weight: $_homeHours kg'
                                  : '${HomeServiceCatalog.computeTimeRange(_homeStartTime, _homeHours)} • ${HomeServiceCatalog.formatDuration(_homeHours, package: _selectedHomePackage)}',
                              style: const TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: Color(0xFF1E3A8A),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                    const SizedBox(height: 8),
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
                            widget.fullAddress,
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
      // Redirect back to Location screen
      Navigator.of(context).pop();
      return;
    }
    if (choice == 'confirm') {
      await _submitTask();
    }
  }

  Future<void> _submitTask() async {
    final title = _effectiveTitle();
    final visitTitle = _serviceVisitTitle();
    final String description;
    if (_isHomeService && _selectedHomePackage != null) {
      final slotRange =
          HomeServiceCatalog.computeTimeRange(_homeStartTime, _homeHours);
      description = HomeBookingDetails(
        categoryId: Task.normalizeCategoryKey(widget.category.id),
        packageId: _selectedHomePackage!.id,
        packageLabel: _selectedHomePackage!.label,
        hourlyRate: _selectedHomePackage!.hourlyRate,
        hours: _homeHours,
        startTime: _homeStartTime,
        timeRange: slotRange,
      ).encodeDescription(address: widget.fullAddress);
    } else if (_isHomeService) {
      description =
          '• Service: $visitTitle\n• Location: ${widget.fullAddress}\n• Verified home helper booking';
    } else {
      description =
          '• Service: $visitTitle\n• Location: ${widget.fullAddress}\n• Materials/Parts: Paid separately by task poster on actual bill';
    }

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

    final visitPrice = _servicePrice();
    final taskData = <String, dynamic>{
      'title': title,
      'description': description,
      'category': widget.category.id,
      'price': visitPrice,
      'budget': visitPrice,
      'service_charge': 0.0,
      'serviceCharge': 0.0,
      'location': {
        'lat': widget.location.latitude,
        'lng': widget.location.longitude,
        'address': widget.fullAddress,
      },
      if (!_isHomeService)
        'separate_costs':
            'Materials & spare parts required for service (paid separately by poster)',
    };

    setState(() => _submitting = true);
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      barrierColor: Colors.black.withValues(alpha: 0.48),
      builder: (_) => PopScope(
        canPop: false,
        child: Dialog(
          backgroundColor: Colors.white,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
          insetPadding: const EdgeInsets.symmetric(horizontal: 40),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 52,
                  height: 52,
                  decoration: const BoxDecoration(
                    color: Color(0xFFEFF6FF),
                    shape: BoxShape.circle,
                  ),
                  child: const Padding(
                    padding: EdgeInsets.all(13),
                    child: CircularProgressIndicator(
                      strokeWidth: 3,
                      color: Color(0xFF2563EB),
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                const Text(
                  'Task is posting...',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 16.5,
                    fontWeight: FontWeight.w800,
                    color: Color(0xFF0F172A),
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  'Connecting with nearby ${widget.category.label.toLowerCase()} helpers',
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 12.5,
                    color: Color(0xFF64748B),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );

    bool ok = false;
    try {
      ok = await context.read<TaskProvider>().postTask(taskData);
    } finally {
      if (mounted) {
        Navigator.of(context, rootNavigator: true).pop();
      }
    }
    if (!mounted) return;
    setState(() => _submitting = false);

    if (ok) {
      final createdTaskId = context.read<TaskProvider>().lastCreatedTaskId;
      await TaskPostedSuccessDialog.show(
        context: context,
        title: title,
        category: widget.category.id,
        budget: visitPrice,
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

  Widget _buildPricingAndIncludedCard(int visitPrice, String visitTitle) {
    final iconAsset = TaskCategory.subcatAssetFor(widget.category.id);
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
                child: iconAsset != null
                    ? ClipRRect(
                        borderRadius: BorderRadius.circular(10),
                        child: Image.asset(
                          iconAsset,
                          fit: BoxFit.cover,
                          errorBuilder: (_, __, ___) => Center(
                            child: Text(
                              widget.category.icon,
                              style: const TextStyle(fontSize: 20),
                            ),
                          ),
                        ),
                      )
                    : Center(
                        child: Text(
                          widget.category.icon,
                          style: const TextStyle(fontSize: 20),
                        ),
                      ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      visitTitle,
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                        color: Color(0xFF0F172A),
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      _isHomeService
                          ? 'Doorstep home service'
                          : 'On-site inspection & diagnosis',
                      style: const TextStyle(
                        fontSize: 12,
                        color: Color(0xFF64748B),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                decoration: BoxDecoration(
                  color: const Color(0xFFEFF6FF),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: const Color(0xFFBFDBFE)),
                ),
                child: Text(
                  '₹$visitPrice',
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
          ..._includedPoints.map(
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

  Widget _buildPriceBreakdownCard({
    required int visitPrice,
    required int posterFee,
    required int totalCost,
  }) {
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
              Expanded(
                child: Text(
                  _isHomeService && _selectedHomePackage != null
                      ? '${_selectedHomePackage!.label} (${HomeServiceCatalog.formatDuration(_homeHours, package: _selectedHomePackage, isWeightBased: _isLaundry)})'
                      : (_isHomeService
                          ? 'Service Charge'
                          : 'Technician Visiting Fee'),
                  style: const TextStyle(
                    fontSize: 13,
                    color: Color(0xFF64748B),
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Text(
                '₹$visitPrice',
                style: const TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w700,
                  color: Color(0xFF0F172A),
                ),
              ),
            ],
          ),
          if (_isHomeService && _selectedHomePackage != null && !_isLaundry) ...[
            const SizedBox(height: 10),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Text(
                  'Selected Time Slot',
                  style: TextStyle(
                    fontSize: 13,
                    color: Color(0xFF64748B),
                    fontWeight: FontWeight.w500,
                  ),
                ),
                const SizedBox(width: 8),
                Flexible(
                  child: Text(
                    HomeServiceCatalog.computeTimeRange(
                        _homeStartTime, _homeHours),
                    textAlign: TextAlign.right,
                    style: const TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                      color: Color(0xFF1D4ED8),
                    ),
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
              color: const Color(0xFFECFDF5),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: const Color(0xFFA7F3D0)),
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
                        fontWeight: FontWeight.w800,
                        color: Color(0xFF065F46),
                      ),
                    ),
                    SizedBox(height: 2),
                    Text(
                      'Pay only after work completion',
                      style: TextStyle(
                        fontSize: 11.5,
                        color: Color(0xFF047857),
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
              'Spare parts are quoted on-site & paid directly.',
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
    final visitPrice = _servicePrice();
    final visitTitle = _serviceVisitTitle();
    const posterFee = Task.posterPlatformFeeFlat;
    final totalCost = visitPrice + posterFee;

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
                'Step 2 of 2',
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
              padding: const EdgeInsets.fromLTRB(14, 12, 14, 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (_isHomeService) ...[
                    // Top Hero Header Card (Soft Pale Sky #EEF2FF)
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(
                          horizontal: 14, vertical: 12),
                      decoration: BoxDecoration(
                        color: const Color(0xFFEEF2FF),
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(color: const Color(0xFFC7D2FE)),
                      ),
                      child: Row(
                        children: [
                          Container(
                            width: 40,
                            height: 40,
                            decoration: BoxDecoration(
                              color: Colors.white,
                              borderRadius: BorderRadius.circular(11),
                              border:
                                  Border.all(color: const Color(0xFFC7D2FE)),
                            ),
                            alignment: Alignment.center,
                            child: Text(
                              widget.category.icon,
                              style: const TextStyle(fontSize: 20),
                            ),
                          ),
                          const SizedBox(width: 11),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  Task.homeServiceTitle(widget.category.id),
                                  style: const TextStyle(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w800,
                                    color: Color(0xFF0F172A),
                                  ),
                                ),
                                const SizedBox(height: 2),
                                const Text(
                                  'Pay after task completion',
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w600,
                                    color: Color(0xFF4338CA),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 8),
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 11, vertical: 6),
                            decoration: BoxDecoration(
                              color: Colors.white,
                              borderRadius: BorderRadius.circular(10),
                              border:
                                  Border.all(color: const Color(0xFFBFDBFE)),
                            ),
                            child: Text(
                              '₹${totalCost.toInt()}',
                              style: const TextStyle(
                                fontSize: 17,
                                fontWeight: FontWeight.w900,
                                color: Color(0xFF2563EB),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 10),
                    HomeServiceConfigurator(
                      categoryId: widget.category.id,
                      selectedPackage: _selectedHomePackage,
                      hours: _homeHours,
                      startTime: _homeStartTime,
                      onPackageSelected: (pkg) => setState(() {
                        _selectedHomePackage = pkg;
                        if (pkg.id == '1rk') {
                          _homeHours = 0;
                        } else if (pkg.isPerSession || _homeHours < 1) {
                          _homeHours = 1;
                        }
                        _homeStartTime = HomeServiceCatalog.matchSlotForStart(
                            _homeStartTime, _homeHours);
                      }),
                      onHoursChanged: (h) => setState(() => _homeHours = h),
                      onStartTimeChanged: (slot) =>
                          setState(() => _homeStartTime = slot),
                    ),
                    if (_selectedHomePackage != null) ...[
                      const SizedBox(height: 10),
                      _buildPriceBreakdownCard(
                        visitPrice: visitPrice.toInt(),
                        posterFee: posterFee.toInt(),
                        totalCost: totalCost.toInt(),
                      ),
                    ],
                  ] else ...[
                    _buildPricingAndIncludedCard(visitPrice.toInt(), visitTitle),
                    const SizedBox(height: 14),
                    _buildPriceBreakdownCard(
                      visitPrice: visitPrice.toInt(),
                      posterFee: posterFee.toInt(),
                      totalCost: totalCost.toInt(),
                    ),
                  ],
                ],
              ),
            ),
          ),

          // Plain solid bottom bar with Post Task button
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
