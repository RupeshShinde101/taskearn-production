import 'package:flutter/material.dart';
import 'wallet_balance_guard.dart';

/// Represents a single itemized row inside the task price breakdown.
class PriceBreakdownItem {
  final String label;
  final String value;
  final bool isSubtotal;
  final bool isMuted;

  const PriceBreakdownItem({
    required this.label,
    required this.value,
    this.isSubtotal = false,
    this.isMuted = false,
  });
}

/// An elevated, modern price breakdown card for task creation and editing screens.
/// Features clean financial summary rows, escrow protection reassurance badge,
/// zero horizontal overflows, and clear "Due on Verification" messaging.
class TaskPriceBreakdownCard extends StatelessWidget {
  final double budget;
  final double serviceCharge;
  final double posterFee;
  final double totalCost;
  final bool isRepair;
  final bool isGrocery;
  final double? distanceKm;
  final String? category;
  final String? vehicle;
  final bool isUrgent;
  final double? itemBudget;
  final String? customNote;
  final List<PriceBreakdownItem>? customItems;
  final bool locationsPending;

  const TaskPriceBreakdownCard({
    super.key,
    required this.budget,
    this.serviceCharge = 0,
    required this.posterFee,
    required this.totalCost,
    this.isRepair = false,
    this.isGrocery = false,
    this.distanceKm,
    this.category,
    this.vehicle,
    this.isUrgent = false,
    this.itemBudget,
    this.customNote,
    this.customItems,
    this.locationsPending = false,
  });

  @override
  Widget build(BuildContext context) {
    final double groceryTaskValue = (distanceKm != null && distanceKm! > 1.0)
        ? (30.0 + (distanceKm! * 12.0).roundToDouble())
        : 40.0;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFE2E8F0), width: 1.2),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFF102A56).withValues(alpha: 0.04),
            blurRadius: 12,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Header row with title and verified badge
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Expanded(
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 32,
                      height: 32,
                      decoration: BoxDecoration(
                        color: const Color(0xFFEEF2FF),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: const Icon(
                        Icons.receipt_long_rounded,
                        size: 17,
                        color: Color(0xFF4F46E5),
                      ),
                    ),
                    const SizedBox(width: 8),
                    const Flexible(
                      child: Text(
                        'Price Breakdown',
                        style: TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: 16,
                          color: Color(0xFF0F172A),
                          letterSpacing: -0.2,
                        ),
                        softWrap: true,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: const Color(0xFFECFDF5),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: const Color(0xFFA7F3D0)),
                ),
                child: const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.verified_user_rounded, size: 12, color: Color(0xFF059669)),
                    SizedBox(width: 4),
                    Text(
                      'Pay on Verification',
                      style: TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w700,
                        color: Color(0xFF065F46),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),

          // Itemized rows
          if (isGrocery && locationsPending) ...[
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: const Color(0xFFF8FAFC),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: const Color(0xFFE2E8F0)),
              ),
              child: const Row(
                children: [
                  Icon(Icons.info_outline_rounded, size: 16, color: Color(0xFF64748B)),
                  SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Set delivery address and select a store to calculate prices.',
                      style: TextStyle(
                        fontSize: 12,
                        color: Color(0xFF475569),
                        fontWeight: FontWeight.w600,
                      ),
                      softWrap: true,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            const _PriceRow('Task Value', '--'),
            const SizedBox(height: 10),
            const _PriceRow('Handling Charges', '--'),
            const SizedBox(height: 10),
            const _PriceRowWithBadge(
              label: 'Platform Fee (GST included)',
              badgeText: 'Flat ₹8',
              value: '--',
            ),
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 14),
              child: Divider(height: 1, color: Color(0xFFE2E8F0)),
            ),
          ] else if (isGrocery) ...[
            _PriceRow(
              'Task Value',
              '₹${groceryTaskValue.toStringAsFixed(0)}',
            ),
            const SizedBox(height: 10),
            const _PriceRow('Handling Charges', '₹40'),
            const SizedBox(height: 10),
            const _PriceRowWithBadge(
              label: 'Platform Fee (GST included)',
              badgeText: 'Flat ₹8',
              value: '₹8',
            ),
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 14),
              child: Divider(height: 1, color: Color(0xFFE2E8F0)),
            ),
          ] else if (isRepair) ...[
            _PriceRow('Technician Visiting Fee', '₹${budget.toStringAsFixed(0)}'),
            const SizedBox(height: 10),
            const _PriceRowWithBadge(
              label: 'Platform Fee & GST',
              badgeText: 'Flat ₹12',
              value: '₹12',
            ),
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 14),
              child: Divider(height: 1, color: Color(0xFFE2E8F0)),
            ),
          ] else if (customItems != null && customItems!.isNotEmpty) ...[
            ...customItems!.map((item) => Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: _PriceRow(
                    item.label,
                    item.value,
                    isSubtotal: item.isSubtotal,
                    isMuted: item.isMuted,
                  ),
                )),
            if (serviceCharge > 0) ...[
              _PriceRow('Service Charge', '₹${serviceCharge.toStringAsFixed(0)}'),
              const SizedBox(height: 8),
            ],
            if (posterFee > 0) ...[
              _PriceRowWithBadge(
                label: 'Platform Fee & GST',
                badgeText: 'Flat ₹${posterFee.toStringAsFixed(0)}',
                value: '₹${posterFee.toStringAsFixed(0)}',
              ),
            ],
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 14),
              child: Divider(height: 1, color: Color(0xFFE2E8F0)),
            ),
          ] else ...[
            _PriceRow('Task Budget', '₹${budget.toStringAsFixed(0)}'),
            if (serviceCharge > 0) ...[
              const SizedBox(height: 10),
              _PriceRow('Service Charge', '₹${serviceCharge.toStringAsFixed(0)}'),
            ],
            if (posterFee > 0) ...[
              const SizedBox(height: 10),
              _PriceRowWithBadge(
                label: 'Platform Fee & GST',
                badgeText: 'Flat ₹${posterFee.toStringAsFixed(0)}',
                value: '₹${posterFee.toStringAsFixed(0)}',
              ),
            ],
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 14),
              child: Divider(height: 1, color: Color(0xFFE2E8F0)),
            ),
          ],

          // Total row with elevated styling
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: BoxDecoration(
              color: const Color(0xFFF8FAFC),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: const Color(0xFFE2E8F0)),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        isGrocery ? 'Total Pay' : 'Total Amount to Pay',
                        style: const TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: 13.5,
                          color: Color(0xFF0F172A),
                        ),
                      ),
                      const SizedBox(height: 2),
                      const Text(
                        'Pay only after work completion',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w500,
                          color: Color(0xFF64748B),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  (isGrocery && locationsPending) ? '--' : '₹${totalCost.toStringAsFixed(0)}',
                  style: TextStyle(
                    fontWeight: FontWeight.w900,
                    fontSize: 21,
                    color: (isGrocery && locationsPending) ? const Color(0xFF94A3B8) : const Color(0xFF4338CA),
                    letterSpacing: -0.5,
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
          const SizedBox(height: 10),

          // Custom note if provided
          if (customNote != null && customNote!.isNotEmpty) ...[
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: BoxDecoration(
                color: const Color(0xFFF1F5F9),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(
                customNote!,
                style: const TextStyle(
                  fontSize: 11.5,
                  color: Color(0xFF475569),
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
            const SizedBox(height: 8),
          ],

          // Repair policy banner
          if (isRepair) ...[
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
              decoration: BoxDecoration(
                color: const Color(0xFFFFFBEB),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: const Color(0xFFFDE68A), width: 1.1),
              ),
              child: const Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    Icons.info_outline_rounded,
                    size: 15,
                    color: Color(0xFFD97706),
                  ),
                  SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Spare parts & extra materials (if required) are quoted on-site and paid directly to the technician.',
                      style: TextStyle(
                        fontSize: 11.5,
                        color: Color(0xFF92400E),
                        fontWeight: FontWeight.w600,
                        height: 1.35,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 8),
          ],

          // Escrow protection guarantee note
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
            decoration: BoxDecoration(
              color: const Color(0xFFEEF2FF),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: const Color(0xFFE0E7FF)),
            ),
            child: const Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  Icons.lock_outline_rounded,
                  size: 14,
                  color: Color(0xFF4F46E5),
                ),
                SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'No payment needed upfront. Funds are released only after you verify the completed task.',
                    style: TextStyle(
                      fontSize: 11.5,
                      color: Color(0xFF4338CA),
                      height: 1.35,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _PriceRow extends StatelessWidget {
  final String label;
  final String value;
  final bool isSubtotal;
  final bool isMuted;

  const _PriceRow(
    this.label,
    this.value, {
    this.isSubtotal = false,
    this.isMuted = false,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Text(
            label,
            style: TextStyle(
              fontSize: isSubtotal ? 13 : 12.5,
              color: isSubtotal
                  ? const Color(0xFF1E293B)
                  : (isMuted ? const Color(0xFF94A3B8) : const Color(0xFF64748B)),
              fontWeight: isSubtotal ? FontWeight.w700 : FontWeight.w500,
            ),
            softWrap: true,
          ),
        ),
        const SizedBox(width: 10),
        Text(
          value,
          style: TextStyle(
            fontSize: isSubtotal ? 13.5 : 13,
            fontWeight: FontWeight.w700,
            color: isSubtotal ? const Color(0xFF0F172A) : const Color(0xFF1E293B),
          ),
        ),
      ],
    );
  }
}

class _PriceRowWithBadge extends StatelessWidget {
  final String label;
  final String badgeText;
  final String value;

  const _PriceRowWithBadge({
    required this.label,
    required this.badgeText,
    required this.value,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 6,
            runSpacing: 4,
            children: [
              Text(
                label,
                style: const TextStyle(
                  fontSize: 13,
                  color: Color(0xFF64748B),
                  fontWeight: FontWeight.w500,
                ),
                softWrap: true,
              ),
              if (badgeText.isNotEmpty)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  decoration: BoxDecoration(
                    color: const Color(0xFFEEF2FF),
                    borderRadius: BorderRadius.circular(4),
                    border: Border.all(color: const Color(0xFFC7D2FE)),
                  ),
                  child: Text(
                    badgeText,
                    style: const TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w700,
                      color: Color(0xFF4338CA),
                    ),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(width: 10),
        Text(
          value,
          style: const TextStyle(
            fontSize: 13.5,
            fontWeight: FontWeight.w700,
            color: Color(0xFF1E293B),
          ),
        ),
      ],
    );
  }
}
