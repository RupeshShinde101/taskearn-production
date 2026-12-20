import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:latlong2/latlong.dart';
import 'package:provider/provider.dart';
import '../../providers/auth_provider.dart';
import '../../providers/task_provider.dart';
import '../../services/delivery_acceptance_monitor.dart';
import '../../widgets/price_boost_slider_card.dart';
import '../../widgets/profile_mode_switch_dialog.dart';
import '../../widgets/task_price_breakdown_card.dart';
import '../../widgets/vehicle_task_posting_dialog.dart';
import 'vehicle_selection_screen.dart';

/// Screen 3: Price Breakdown and Final Task Confirmation.
///
/// Designed to match the sketch in Image 3:
/// - Route details (Pickup to Drop with distance and ETA).
/// - Selected vehicle card featuring Vehicle SVG, Vehicle Name, Weight carry capacity, and Rate.
/// - Task Title & Instructions/Notes inputs.
/// - Transparent itemized price breakdown (Distance fare, ₹0 service charge, Total).
/// - "Post Task" button triggering the cartoon vector [VehicleTaskPostingDialog].
class DeliveryPriceBreakdownScreen extends StatefulWidget {
  final String pickupAddress;
  final LatLng pickupLocation;
  final String dropAddress;
  final LatLng dropLocation;
  final double distanceKm;
  final DeliveryVehicleOption selectedVehicle;
  final String? initialTitle;

  const DeliveryPriceBreakdownScreen({
    super.key,
    required this.pickupAddress,
    required this.pickupLocation,
    required this.dropAddress,
    required this.dropLocation,
    required this.distanceKm,
    required this.selectedVehicle,
    this.initialTitle,
  });

  @override
  State<DeliveryPriceBreakdownScreen> createState() => _DeliveryPriceBreakdownScreenState();
}

class _DeliveryPriceBreakdownScreenState extends State<DeliveryPriceBreakdownScreen> {
  double _priceBoost = 0.0;
  bool _submitting = false;

  String _autoTitle() {
    final typed = widget.initialTitle?.trim() ?? '';
    if (typed.isNotEmpty) return typed;
    final kind = widget.selectedVehicle.category == 'moving' ? 'Moving' : 'Delivery';
    return '${widget.selectedVehicle.name} $kind (${widget.distanceKm.toStringAsFixed(1)} km)';
  }

  String _autoDescription() {
    final v = widget.selectedVehicle;
    return '${v.name} (${v.subtitle}, max ${v.maxWeight}) from ${widget.pickupAddress} to ${widget.dropAddress}';
  }

  Future<void> _onPostTask() async {
    final auth = context.read<AuthProvider>();
    if (!auth.isPosterMode) {
      final switched = await showProfileModeSwitchDialog(
        context,
        targetMode: 'poster',
        title: 'Switch to Poster Profile',
        message: 'Posting tasks requires a Poster profile. Would you like to switch to Poster mode to post this delivery task?',
        actionLabel: 'Switch to Poster & Continue',
      );
      if (!switched || !mounted) return;
    }

    final estimatedFare = widget.selectedVehicle.calculatePrice(widget.distanceKm);
    final totalBudget = estimatedFare + _priceBoost;
    const posterFee = 12.0;
    final totalCost = totalBudget + posterFee;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => Dialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
        insetPadding: const EdgeInsets.symmetric(horizontal: 20),
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: const Color(0xFFEEF2FF),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: const Icon(
                      Icons.local_shipping_rounded,
                      color: Color(0xFF4338CA),
                      size: 22,
                    ),
                  ),
                  const SizedBox(width: 12),
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Confirm Delivery Task',
                          style: TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w800,
                            color: Color(0xFF0F172A),
                          ),
                        ),
                        SizedBox(height: 2),
                        Text(
                          'Review total price before posting',
                          style: TextStyle(
                            fontSize: 12,
                            color: Color(0xFF64748B),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: const Color(0xFFF8FAFC),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: const Color(0xFFE2E8F0)),
                ),
                child: Column(
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          '${widget.selectedVehicle.name} (${widget.distanceKm.toStringAsFixed(1)} km)',
                          style: const TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: Color(0xFF475569),
                          ),
                        ),
                        Text(
                          '₹${totalBudget.toStringAsFixed(0)}',
                          style: const TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w700,
                            color: Color(0xFF0F172A),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Text(
                          'Platform Fee & GST',
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: Color(0xFF475569),
                          ),
                        ),
                        Text(
                          '₹${posterFee.toStringAsFixed(0)}',
                          style: const TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w700,
                            color: Color(0xFF0F172A),
                          ),
                        ),
                      ],
                    ),
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 10),
                      child: Divider(height: 1, color: Color(0xFFE2E8F0)),
                    ),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Text(
                          'Total Price',
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w800,
                            color: Color(0xFF0F172A),
                          ),
                        ),
                        Text(
                          '₹${totalCost.toStringAsFixed(0)}',
                          style: const TextStyle(
                            fontSize: 20,
                            fontWeight: FontWeight.w900,
                            color: Color(0xFF059669),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              const Text(
                'You will pay via Razorpay only after delivery proof verification.',
                style: TextStyle(
                  fontSize: 11.5,
                  color: Color(0xFF64748B),
                ),
              ),
              const SizedBox(height: 18),
              Row(
                children: [
                  Expanded(
                    flex: 2,
                    child: OutlinedButton(
                      onPressed: () => Navigator.of(ctx).pop(false),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: const Color(0xFF64748B),
                        padding: const EdgeInsets.symmetric(vertical: 13),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                        side: const BorderSide(color: Color(0xFFE2E8F0)),
                      ),
                      child: const Text(
                        'Cancel',
                        style: TextStyle(fontWeight: FontWeight.w700),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    flex: 3,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: const LinearGradient(
                          colors: [Color(0xFF059669), Color(0xFF047857)],
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                        ),
                        borderRadius: BorderRadius.circular(14),
                        boxShadow: [
                          BoxShadow(
                            color:
                                const Color(0xFF059669).withValues(alpha: 0.4),
                            blurRadius: 12,
                            offset: const Offset(0, 4),
                          ),
                        ],
                      ),
                      child: ElevatedButton.icon(
                        onPressed: () => Navigator.of(ctx).pop(true),
                        icon: const Icon(Icons.check_circle_rounded, size: 18),
                        label: const FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            'Confirm & Post',
                            maxLines: 1,
                            style: TextStyle(
                              fontWeight: FontWeight.w800,
                              fontSize: 14.5,
                            ),
                          ),
                        ),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: Colors.transparent,
                          foregroundColor: Colors.white,
                          shadowColor: Colors.transparent,
                          padding: const EdgeInsets.symmetric(vertical: 13),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                          ),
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
    if (confirmed != true || !mounted) return;

    final title = _autoTitle();
    final description = _autoDescription();

    final taskData = <String, dynamic>{
      'title': title,
      'description': description,
      'category': widget.selectedVehicle.category,
      'price': totalBudget,
      'budget': totalBudget,
      'service_charge': 0,
      'serviceCharge': 0,
      'location': {
        'lat': widget.pickupLocation.latitude,
        'lng': widget.pickupLocation.longitude,
        'address': widget.pickupAddress,
      },
      'vehicle': widget.selectedVehicle.id,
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
    };

    setState(() => _submitting = true);

    final taskProvider = context.read<TaskProvider>();
    final postedOk = await VehicleTaskPostingDialog.show(
      context: context,
      category: widget.selectedVehicle.category,
      vehicleType: widget.selectedVehicle.id,
      budget: totalBudget,
      distanceKm: widget.distanceKm,
      customTitle: title,
      onPostTask: () async {
        final ok = await taskProvider.postTask(taskData);
        if (ok) {
          DeliveryAcceptanceMonitor.instance.trackPostedTask(
            taskId: taskProvider.lastCreatedTaskId,
            category: widget.selectedVehicle.category,
            currentBudget: totalBudget,
          );
        }
        return ok;
      },
      onTrackInMyTasks: () {
        if (mounted) context.go('/my-tasks');
      },
      onBackToHome: () {
        if (mounted) context.go('/home');
      },
    );

    if (!mounted) return;
    setState(() => _submitting = false);

    if (postedOk == true) {
      if (mounted) {
        context.go('/my-tasks');
      }
    } else {
      final err = taskProvider.error;
      if (err != null && err.isNotEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(err)),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final vehicle = widget.selectedVehicle;
    final estimatedFare = vehicle.calculatePrice(widget.distanceKm);
    final currentBudget = estimatedFare + _priceBoost;
    const posterFee = 12.0;
    final totalCost = currentBudget + posterFee;

    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      appBar: AppBar(
        backgroundColor: Colors.white,
        elevation: 0.5,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_rounded, color: Color(0xFF0F172A)),
          onPressed: () => Navigator.of(context).pop(),
        ),
        title: const Text(
          'Price Breakdown',
          style: TextStyle(
            fontSize: 18,
            fontWeight: FontWeight.w800,
            color: Color(0xFF0F172A),
            letterSpacing: -0.2,
          ),
        ),
        centerTitle: false,
      ),
      body: Column(
        children: [
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // 1. Route summary card
                  _buildRouteCard(),

                  const SizedBox(height: 16),

                  // 2. Selected Vehicle Card
                  _buildVehicleSummaryCard(vehicle, estimatedFare),

                  const SizedBox(height: 16),

                  // 3. Increase Task Value Slider Card (+₹10 to ₹50)
                  PriceBoostSliderCard(
                    baseBudget: estimatedFare,
                    boostAmount: _priceBoost,
                    minBoost: 0.0,
                    maxBoost: 50.0,
                    onBoostChanged: (val) => setState(() => _priceBoost = val),
                  ),

                  const SizedBox(height: 16),

                  // 4. Itemized Price Breakdown Card
                  TaskPriceBreakdownCard(
                    budget: currentBudget,
                    posterFee: posterFee,
                    totalCost: totalCost,
                    serviceCharge: 0,
                  ),

                  const SizedBox(height: 16),

                  // 5. Trust Guarantee Banner
                  _buildTrustBanner(),
                ],
              ),
            ),
          ),

          // Fixed bottom bar with "Post Task" button
          Container(
            padding: EdgeInsets.fromLTRB(16, 12, 16, MediaQuery.of(context).padding.bottom + 12),
            decoration: const BoxDecoration(
              color: Colors.white,
              boxShadow: [
                BoxShadow(
                  color: Color(0x14000000),
                  blurRadius: 12,
                  offset: Offset(0, -3),
                ),
              ],
            ),
            child: SizedBox(
              width: double.infinity,
              height: 52,
              child: ElevatedButton(
                onPressed: _submitting ? null : _onPostTask,
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF2563EB),
                  foregroundColor: Colors.white,
                  elevation: 0,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16),
                  ),
                  disabledBackgroundColor: const Color(0xFF94A3B8),
                ),
                child: _submitting
                    ? const SizedBox(
                        width: 22,
                        height: 22,
                        child: CircularProgressIndicator(strokeWidth: 2.2, color: Colors.white),
                      )
                    : const Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(Icons.rocket_launch_rounded, size: 20),
                          SizedBox(width: 8),
                          Text(
                            'Post Task',
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w800,
                              letterSpacing: 0.2,
                            ),
                          ),
                        ],
                      ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildRouteCard() {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFE2E8F0)),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFF0F172A).withValues(alpha: 0.03),
            blurRadius: 8,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Column(
        children: [
          // Header: Distance and Time Pills
          Row(
            children: [
              const Icon(Icons.navigation_rounded, size: 16, color: Color(0xFF2563EB)),
              const SizedBox(width: 6),
              const Text(
                'Trip Overview',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w800,
                  color: Color(0xFF0F172A),
                ),
              ),
              const Spacer(),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: const Color(0xFFEFF6FF),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  '${widget.distanceKm.toStringAsFixed(1)} km',
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: Color(0xFF1D4ED8),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),

          // Pickup Row
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Column(
                children: [
                  Container(
                    width: 12,
                    height: 12,
                    decoration: const BoxDecoration(
                      color: Color(0xFF10B981),
                      shape: BoxShape.circle,
                    ),
                  ),
                  Container(
                    width: 2,
                    height: 26,
                    color: const Color(0xFFCBD5E1),
                  ),
                ],
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Pickup',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: Color(0xFF10B981),
                      ),
                    ),
                    Text(
                      widget.pickupAddress,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: Color(0xFF1E293B),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),

          // Drop Row
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 12,
                height: 12,
                decoration: const BoxDecoration(
                  color: Color(0xFFEF4444),
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Drop',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: Color(0xFFEF4444),
                      ),
                    ),
                    Text(
                      widget.dropAddress,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: Color(0xFF1E293B),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  /// Vehicle summary card laid out exactly matching the sketch in Image 3:
  /// Left: Vehicle SVG/image
  /// Middle: Vehicle Name & Weight carry capacity
  /// Right: Rate
  Widget _buildVehicleSummaryCard(DeliveryVehicleOption vehicle, double totalFare) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFF0B63F6), width: 1.6),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFF0B63F6).withValues(alpha: 0.08),
            blurRadius: 10,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Row(
        children: [
          // Left: Vehicle SVG / Image
          Container(
            width: 64,
            height: 56,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: const Color(0xFFEFF6FF),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Image.asset(
              vehicle.imageAsset,
              width: 52,
              height: 46,
              fit: BoxFit.contain,
              errorBuilder: (_, __, ___) => Image.asset(
                vehicle.fallbackAsset,
                width: 52,
                height: 46,
                fit: BoxFit.contain,
                errorBuilder: (_, __, ___) => const Icon(
                  Icons.local_shipping_rounded,
                  size: 32,
                  color: Color(0xFF2563EB),
                ),
              ),
            ),
          ),
          const SizedBox(width: 14),

          // Middle: Vehicle Name & Weight carry capacity
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  vehicle.name,
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                    color: Color(0xFF0F172A),
                    letterSpacing: -0.2,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  vehicle.maxWeight,
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: Color(0xFF2563EB),
                  ),
                ),
              ],
            ),
          ),

          // Right: Fare Amount
          Text(
            '₹${totalFare.toInt()}',
            style: const TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.w900,
              color: Color(0xFF0B63F6),
              letterSpacing: -0.3,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTrustBanner() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: const Color(0xFFEFF6FF),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFFBFDBFE)),
      ),
      child: const Row(
        children: [
          Icon(Icons.security_rounded, size: 18, color: Color(0xFF2563EB)),
          SizedBox(width: 10),
          Expanded(
            child: Text(
              'Verified delivery partners • Transparent distance rates • No advance payment',
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
                color: Color(0xFF1D4ED8),
                height: 1.35,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
