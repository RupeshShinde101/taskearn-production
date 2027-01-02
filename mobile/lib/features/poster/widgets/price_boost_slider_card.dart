import 'package:flutter/material.dart';

/// Interactive slider card allowing posters to boost task value in ₹10 steps
/// (+₹10 to ₹50) on price breakdown, edit task, and 59s unaccepted prompt sheets.
class PriceBoostSliderCard extends StatelessWidget {
  final double baseBudget;
  final double boostAmount;
  final ValueChanged<double> onBoostChanged;
  final double minBoost;
  final double maxBoost;
  final String title;
  final String subtitle;

  const PriceBoostSliderCard({
    super.key,
    required this.baseBudget,
    required this.boostAmount,
    required this.onBoostChanged,
    this.minBoost = 0.0,
    this.maxBoost = 50.0,
    this.title = 'Increase Task Value',
    this.subtitle = 'Boost by ₹10 to ₹50 to attract nearby helpers faster',
  });

  @override
  Widget build(BuildContext context) {
    final clampedBoost = boostAmount.clamp(minBoost, maxBoost);
    final divisions = ((maxBoost - minBoost) / 10).round().clamp(1, 10);
    final steps = <double>[
      for (double v = minBoost; v <= maxBoost + 0.01; v += 10.0) v,
    ];
    final updatedValue = baseBudget + clampedBoost;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: clampedBoost > 0
              ? const Color(0xFF93C5FD)
              : const Color(0xFFE2E8F0),
          width: 1.3,
        ),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFF0F172A).withValues(alpha: 0.04),
            blurRadius: 10,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: const Color(0xFFEEF2FF),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: const Icon(
                  Icons.trending_up_rounded,
                  color: Color(0xFF2563EB),
                  size: 20,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                        color: Color(0xFF0F172A),
                      ),
                    ),
                    if (subtitle.trim().isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(
                        subtitle,
                        style: const TextStyle(
                          fontSize: 11.5,
                          color: Color(0xFF64748B),
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                decoration: BoxDecoration(
                  color: clampedBoost > 0
                      ? const Color(0xFF2563EB)
                      : const Color(0xFFF1F5F9),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Text(
                  clampedBoost > 0
                      ? '+₹${clampedBoost.toInt()}'
                      : 'Base',
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w800,
                    color: clampedBoost > 0
                        ? Colors.white
                        : const Color(0xFF475569),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          SliderTheme(
            data: SliderTheme.of(context).copyWith(
              activeTrackColor: const Color(0xFF2563EB),
              inactiveTrackColor: const Color(0xFFE2E8F0),
              thumbColor: const Color(0xFF2563EB),
              overlayColor: const Color(0xFF2563EB).withValues(alpha: 0.14),
              trackHeight: 6,
              thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 10),
              tickMarkShape: const RoundSliderTickMarkShape(tickMarkRadius: 3),
              activeTickMarkColor: Colors.white,
              inactiveTickMarkColor: const Color(0xFF94A3B8),
            ),
            child: Slider(
              value: clampedBoost,
              min: minBoost,
              max: maxBoost,
              divisions: divisions,
              onChanged: (val) {
                final snapped = ((val / 10).round() * 10)
                    .toDouble()
                    .clamp(minBoost, maxBoost);
                onBoostChanged(snapped);
              },
            ),
          ),
          const SizedBox(height: 2),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: steps.map((step) {
              final selected = (clampedBoost - step).abs() < 0.1;
              return GestureDetector(
                onTap: () => onBoostChanged(step),
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
                  decoration: BoxDecoration(
                    color: selected
                        ? const Color(0xFFEFF6FF)
                        : Colors.transparent,
                    borderRadius: BorderRadius.circular(8),
                    border: selected
                        ? Border.all(color: const Color(0xFF93C5FD))
                        : null,
                  ),
                  child: Text(
                    step == 0 ? '₹0' : '+₹${step.toInt()}',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
                      color: selected
                          ? const Color(0xFF1D4ED8)
                          : const Color(0xFF64748B),
                    ),
                  ),
                ),
              );
            }).toList(),
          ),
          const SizedBox(height: 12),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
            decoration: BoxDecoration(
              color: const Color(0xFFFEF7EE),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: const Color(0xFFFED7AA)),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Text(
                  'Updated Task Offer',
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: Color(0xFF9A3412),
                  ),
                ),
                Text(
                  '₹${updatedValue.toInt()}',
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w900,
                    color: Color(0xFF0F172A),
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
