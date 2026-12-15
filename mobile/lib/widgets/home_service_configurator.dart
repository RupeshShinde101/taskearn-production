import 'package:flutter/material.dart';
import '../models/home_service_option.dart';
import '../models/task.dart';

/// Option 3 Unified Combo-D Step Sheet configurator:
/// - Radio list rows with hourly market rates
/// - Cleaning category includes a unified Home Size row with `1RK / 1BHK–4BHK` dropdown
/// - Distinct color-coded Warm Sand Hours stepper card & Pale Sky Slot dropdown card (`9-11 AM` format)
class HomeServiceConfigurator extends StatelessWidget {
  final String categoryId;
  final HomeServicePackage? selectedPackage;
  final int hours;
  final String startTime;
  final ValueChanged<HomeServicePackage> onPackageSelected;
  final ValueChanged<int> onHoursChanged;
  final ValueChanged<String> onStartTimeChanged;

  const HomeServiceConfigurator({
    super.key,
    required this.categoryId,
    required this.selectedPackage,
    required this.hours,
    required this.startTime,
    required this.onPackageSelected,
    required this.onHoursChanged,
    required this.onStartTimeChanged,
  });

  bool get _isCleaning =>
      Task.normalizeCategoryKey(categoryId) == 'cleaning';
  bool get _isLaundry =>
      Task.normalizeCategoryKey(categoryId) == 'laundry';

  @override
  Widget build(BuildContext context) {
    final packages = HomeServiceCatalog.packagesForCategory(categoryId);
    final slots = HomeServiceCatalog.slotsForHours(hours);
    final activeSlot = slots.contains(startTime)
        ? startTime
        : HomeServiceCatalog.matchSlotForStart(startTime, hours);

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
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
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: const Color(0xFFEEF2FF),
                  borderRadius: BorderRadius.circular(7),
                ),
                child: const Text(
                  'STEP 1',
                  style: TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w800,
                    color: Color(0xFF4338CA),
                    letterSpacing: 0.4,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  _isCleaning
                      ? 'Choose Cleaning Type'
                      : 'Choose ${TaskCategory.labelFor(categoryId)} Option',
                  style: const TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w800,
                    color: Color(0xFF0F172A),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),

          if (_isCleaning)
            _buildCleaningRadioOptions()
          else
            ...packages.map((pkg) {
              final selected = selectedPackage?.id == pkg.id;
              return Padding(
                padding: const EdgeInsets.only(bottom: 7),
                child: _RadioOptionRow(
                  label: pkg.label,
                  rateText: _isLaundry
                      ? '₹${pkg.hourlyRate.toInt()}/kg'
                      : '₹${pkg.hourlyRate.toInt()}/hr',
                  selected: selected,
                  onTap: () => onPackageSelected(pkg),
                ),
              );
            }),

          // Color-coded Weight (KG, max 20kg) for Laundry OR Hours + Slot for other Home categories
          if (selectedPackage != null && _isLaundry) ...[
            const SizedBox(height: 6),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: const Color(0xFFFEF7EE),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: const Color(0xFFFDE2C4)),
              ),
              child: Row(
                children: [
                  const Text(
                    'Weight (Max 20 kg)',
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w800,
                      color: Color(0xFF9A3412),
                    ),
                  ),
                  const Spacer(),
                  _CompactStepBtn(
                    icon: Icons.remove_rounded,
                    enabled: hours > 1,
                    onTap: () => onHoursChanged(hours - 1),
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    child: Text(
                      '$hours kg',
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w900,
                        color: Color(0xFF0F172A),
                      ),
                    ),
                  ),
                  _CompactStepBtn(
                    icon: Icons.add_rounded,
                    enabled: hours < 20,
                    onTap: () => onHoursChanged(hours + 1),
                  ),
                ],
              ),
            ),
          ] else if (selectedPackage != null) ...[
            const SizedBox(height: 6),
            IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // Hours / Visit Box — Warm Sand tint (#FEF7EE)
                  Expanded(
                    flex: 11,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 10, vertical: 10),
                      decoration: BoxDecoration(
                        color: const Color(0xFFFEF7EE),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: const Color(0xFFFDE2C4)),
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(
                            selectedPackage!.isPerSession
                                ? 'Visit'
                                : 'Duration',
                            style: const TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w800,
                              color: Color(0xFF9A3412),
                            ),
                          ),
                          const SizedBox(height: 6),
                          if (selectedPackage!.isPerSession)
                            const Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  '1 Visit',
                                  style: TextStyle(
                                    fontSize: 14,
                                    fontWeight: FontWeight.w900,
                                    color: Color(0xFF0F172A),
                                  ),
                                ),
                                Text(
                                  'Incl. dish washing',
                                  style: TextStyle(
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.w600,
                                    color: Color(0xFF9A3412),
                                  ),
                                ),
                              ],
                            )
                          else
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                _CompactStepBtn(
                                  icon: Icons.remove_rounded,
                                  enabled: hours >
                                      HomeServiceCatalog.minHoursFor(
                                          selectedPackage),
                                  onTap: () {
                                    final nextH = hours - 1;
                                    onHoursChanged(nextH);
                                    onStartTimeChanged(
                                      HomeServiceCatalog.matchSlotForStart(
                                          activeSlot, nextH),
                                    );
                                  },
                                ),
                                Expanded(
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 4),
                                    child: FittedBox(
                                      fit: BoxFit.scaleDown,
                                      child: Text(
                                        HomeServiceCatalog.formatDuration(hours,
                                            package: selectedPackage),
                                        maxLines: 1,
                                        style: const TextStyle(
                                          fontSize: 13.5,
                                          fontWeight: FontWeight.w900,
                                          color: Color(0xFF0F172A),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                                _CompactStepBtn(
                                  icon: Icons.add_rounded,
                                  enabled: hours < 8,
                                  onTap: () {
                                    final nextH = hours + 1;
                                    onHoursChanged(nextH);
                                    onStartTimeChanged(
                                      HomeServiceCatalog.matchSlotForStart(
                                          activeSlot, nextH),
                                    );
                                  },
                                ),
                              ],
                            ),
                        ],
                      ),
                    ),
                  ),

                  const SizedBox(width: 10),

                  // Dynamic Time Slot Dropdown — Pale Sky tint (#EEF2FF)
                  Expanded(
                    flex: 12,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 10),
                      decoration: BoxDecoration(
                        color: const Color(0xFFEEF2FF),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: const Color(0xFFC7D2FE)),
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(
                            selectedPackage!.isPerSession
                                ? 'Slot (1 visit)'
                                : 'Slot (${HomeServiceCatalog.formatDuration(hours, package: selectedPackage)})',
                            style: const TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w800,
                              color: Color(0xFF1E3A8A),
                            ),
                          ),
                          const SizedBox(height: 4),
                          DropdownButtonHideUnderline(
                            child: DropdownButton<String>(
                              value: activeSlot,
                              isDense: true,
                              isExpanded: true,
                              icon: const Icon(
                                Icons.arrow_drop_down_rounded,
                                color: Color(0xFF1D4ED8),
                                size: 22,
                              ),
                              dropdownColor: Colors.white,
                              borderRadius: BorderRadius.circular(12),
                              style: const TextStyle(
                                fontSize: 13.5,
                                fontWeight: FontWeight.w800,
                                color: Color(0xFF1D4ED8),
                              ),
                              items: slots.map((slot) {
                                return DropdownMenuItem<String>(
                                  value: slot,
                                  child: Text(
                                    slot,
                                    style: const TextStyle(
                                      fontSize: 13.5,
                                      fontWeight: FontWeight.w700,
                                      color: Color(0xFF0F172A),
                                    ),
                                  ),
                                );
                              }).toList(),
                              onChanged: (val) {
                                if (val != null) onStartTimeChanged(val);
                              },
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildCleaningRadioOptions() {
    final kitchenPkg =
        HomeServiceCatalog.findById('cleaning', 'kitchen_cleaning')!;
    final deepPkg = HomeServiceCatalog.findById('cleaning', 'deep_cleaning')!;
    final bhkOptions = HomeServiceCatalog.cleaningBhkPackages();

    final isKitchenSel = selectedPackage?.id == kitchenPkg.id;
    final isDeepSel = selectedPackage?.id == deepPkg.id;
    final isBhkSel = selectedPackage != null &&
        HomeServiceCatalog.isBhkCleaningOption(selectedPackage!.id);

    final activeBhkPkg = isBhkSel
        ? selectedPackage!
        : (HomeServiceCatalog.findById('cleaning', '2bhk') ??
            bhkOptions.first);

    return Column(
      children: [
        // 1. Kitchen Cleaning
        _RadioOptionRow(
          label: '${kitchenPkg.label} (incl. dish washing)',
          rateText: '₹${kitchenPkg.hourlyRate.toInt()}/visit',
          selected: isKitchenSel,
          onTap: () => onPackageSelected(kitchenPkg),
        ),
        const SizedBox(height: 8),

        // 2. Home Size with 1RK, 1BHK – 4BHK Dropdown
        Material(
          color: isBhkSel ? const Color(0xFFEEF2FF) : const Color(0xFFF8FAFC),
          borderRadius: BorderRadius.circular(12),
          child: InkWell(
            onTap: () => onPackageSelected(activeBhkPkg),
            borderRadius: BorderRadius.circular(12),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 9),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: isBhkSel
                      ? const Color(0xFF2563EB)
                      : const Color(0xFFE2E8F0),
                  width: isBhkSel ? 1.6 : 1.0,
                ),
              ),
              child: Row(
                children: [
                  _RadioCircle(selected: isBhkSel),
                  const SizedBox(width: 9),
                  const Text(
                    'Home Size',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: Color(0xFF0F172A),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(
                        color: isBhkSel
                            ? const Color(0xFF93C5FD)
                            : const Color(0xFFCBD5E1),
                      ),
                    ),
                    child: DropdownButtonHideUnderline(
                      child: DropdownButton<String>(
                        value: activeBhkPkg.id,
                        isDense: true,
                        dropdownColor: Colors.white,
                        borderRadius: BorderRadius.circular(12),
                        icon: const Icon(
                          Icons.keyboard_arrow_down_rounded,
                          size: 18,
                          color: Color(0xFF1D4ED8),
                        ),
                        style: const TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w800,
                          color: Color(0xFF1D4ED8),
                        ),
                        items: bhkOptions.map((pkg) {
                          return DropdownMenuItem<String>(
                            value: pkg.id,
                            child: Text(
                              pkg.label,
                              style: const TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w700,
                                color: Color(0xFF0F172A),
                              ),
                            ),
                          );
                        }).toList(),
                        selectedItemBuilder: (context) => bhkOptions.map((pkg) {
                          return Text(
                            pkg.label,
                            style: const TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w800,
                              color: Color(0xFF1D4ED8),
                            ),
                          );
                        }).toList(),
                        onChanged: (id) {
                          if (id == null) return;
                          final picked =
                              HomeServiceCatalog.findById('cleaning', id);
                          if (picked != null) onPackageSelected(picked);
                        },
                      ),
                    ),
                  ),
                  const Spacer(),
                  _RatePill(
                    text: activeBhkPkg.id == '1rk'
                        ? (hours <= 0 ? '₹60/30m' : '₹99/hr')
                        : '₹${activeBhkPkg.hourlyRate.toInt()}/hr',
                    selected: isBhkSel,
                  ),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(height: 8),

        // 3. Deep Cleaning
        _RadioOptionRow(
          label: deepPkg.label,
          rateText: '₹${deepPkg.hourlyRate.toInt()}/hr',
          selected: isDeepSel,
          onTap: () => onPackageSelected(deepPkg),
        ),
      ],
    );
  }
}

class _RadioOptionRow extends StatelessWidget {
  final String label;
  final String rateText;
  final bool selected;
  final VoidCallback onTap;

  const _RadioOptionRow({
    required this.label,
    required this.rateText,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: selected ? const Color(0xFFEEF2FF) : const Color(0xFFF8FAFC),
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 10),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color:
                  selected ? const Color(0xFF2563EB) : const Color(0xFFE2E8F0),
              width: selected ? 1.6 : 1.0,
            ),
          ),
          child: Row(
            children: [
              _RadioCircle(selected: selected),
              const SizedBox(width: 9),
              Expanded(
                child: Text(
                  label,
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                    color: selected
                        ? const Color(0xFF1D4ED8)
                        : const Color(0xFF0F172A),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              _RatePill(text: rateText, selected: selected),
            ],
          ),
        ),
      ),
    );
  }
}

class _RadioCircle extends StatelessWidget {
  final bool selected;
  const _RadioCircle({required this.selected});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 17,
      height: 17,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(
          color: selected ? const Color(0xFF2563EB) : const Color(0xFF94A3B8),
          width: selected ? 5.2 : 1.8,
        ),
        color: Colors.white,
      ),
    );
  }
}

class _RatePill extends StatelessWidget {
  final String text;
  final bool selected;
  const _RatePill({required this.text, required this.selected});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: selected ? const Color(0xFF2563EB) : const Color(0xFFEFF6FF),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w800,
          color: selected ? Colors.white : const Color(0xFF1D4ED8),
        ),
      ),
    );
  }
}

class _CompactStepBtn extends StatelessWidget {
  final IconData icon;
  final bool enabled;
  final VoidCallback onTap;

  const _CompactStepBtn({
    required this.icon,
    required this.enabled,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: enabled ? Colors.white : const Color(0xFFFDF2E9),
      borderRadius: BorderRadius.circular(8),
      child: InkWell(
        onTap: enabled ? onTap : null,
        borderRadius: BorderRadius.circular(8),
        child: Container(
          width: 28,
          height: 28,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
              color:
                  enabled ? const Color(0xFFFDBA74) : const Color(0xFFFDE2C4),
            ),
          ),
          child: Icon(
            icon,
            size: 16,
            color:
                enabled ? const Color(0xFF9A3412) : const Color(0xFFCBD5E1),
          ),
        ),
      ),
    );
  }
}
