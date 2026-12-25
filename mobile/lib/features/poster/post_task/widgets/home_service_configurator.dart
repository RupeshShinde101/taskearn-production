import 'package:flutter/material.dart';
import '../../../../shared/models/home_service_option.dart';
import '../../../../shared/models/task.dart';

/// Option 3 Unified Combo-D Step Sheet configurator:
/// - Radio list rows with hourly market rates
/// - Cleaning category includes a unified Home Size row with `1RK / 1BHK–4BHK` dropdown
/// - Distinct color-coded Warm Sand Hours stepper card & Pale Sky Slot dropdown card (`9-11 AM` format)
class HomeServiceConfigurator extends StatefulWidget {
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

  @override
  State<HomeServiceConfigurator> createState() =>
      _HomeServiceConfiguratorState();
}

class _HomeServiceConfiguratorState extends State<HomeServiceConfigurator> {
  String? _expandedCookingId;

  bool get _isCleaning =>
      Task.normalizeCategoryKey(widget.categoryId) == 'cleaning';
  bool get _isCooking =>
      Task.normalizeCategoryKey(widget.categoryId) == 'cooking';
  bool get _isLaundry =>
      Task.normalizeCategoryKey(widget.categoryId) == 'laundry';

  @override
  void initState() {
    super.initState();
    if (_isCooking) {
      _expandedCookingId = widget.selectedPackage?.id;
    }
  }

  @override
  void didUpdateWidget(covariant HomeServiceConfigurator oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_isCooking &&
        widget.selectedPackage?.id != oldWidget.selectedPackage?.id &&
        widget.selectedPackage != null) {
      _expandedCookingId = widget.selectedPackage!.id;
    }
  }

  @override
  Widget build(BuildContext context) {
    final categoryId = widget.categoryId;
    final selectedPackage = widget.selectedPackage;
    final hours = widget.hours;
    final startTime = widget.startTime;
    final onPackageSelected = widget.onPackageSelected;
    final onHoursChanged = widget.onHoursChanged;
    final onStartTimeChanged = widget.onStartTimeChanged;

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
          else if (_isCooking)
            _buildCookingRadioOptions()
          else
            ...packages.map((pkg) {
              final selected = selectedPackage?.id == pkg.id;
              return Padding(
                padding: const EdgeInsets.only(bottom: 7),
                child: _RadioOptionRow(
                  label: pkg.label,
                  rateText: _isLaundry
                      ? '₹${pkg.hourlyRate.toInt()}/kg'
                      : pkg.isPerSession
                          ? '₹${pkg.hourlyRate.toInt()}/visit'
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
                            selectedPackage.isPerSession
                                ? 'Visit'
                                : 'Duration',
                            style: const TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w800,
                              color: Color(0xFF9A3412),
                            ),
                          ),
                          const SizedBox(height: 6),
                          if (selectedPackage.isPerSession)
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Text(
                                  '1 Visit',
                                  style: TextStyle(
                                    fontSize: 14,
                                    fontWeight: FontWeight.w900,
                                    color: Color(0xFF0F172A),
                                  ),
                                ),
                                Text(
                                  selectedPackage.id == 'kitchen_cleaning'
                                      ? 'Incl. dish washing'
                                      : 'Fixed visit',
                                  style: const TextStyle(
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
                            selectedPackage.isPerSession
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
    final selectedPackage = widget.selectedPackage;
    final onPackageSelected = widget.onPackageSelected;
    final hours = widget.hours;

    final kitchenPkg =
        HomeServiceCatalog.findById('cleaning', 'kitchen_cleaning')!;
    final deepPkg = HomeServiceCatalog.findById('cleaning', 'deep_cleaning')!;
    final bhkOptions = HomeServiceCatalog.cleaningBhkPackages();

    final isKitchenSel = selectedPackage?.id == kitchenPkg.id;
    final isDeepSel = selectedPackage?.id == deepPkg.id;
    final isBhkSel = selectedPackage != null &&
        HomeServiceCatalog.isBhkCleaningOption(selectedPackage.id);

    final activeBhkPkg = isBhkSel
        ? selectedPackage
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
          onTap: () => widget.onPackageSelected(deepPkg),
        ),
      ],
    );
  }

  static String _shortFamilySizeLabel(String fullLabel) {
    final start = fullLabel.indexOf('(');
    final end = fullLabel.indexOf(')');
    if (start != -1 && end > start) {
      return fullLabel.substring(start + 1, end);
    }
    return fullLabel;
  }

  void _selectCookingPackage(HomeServicePackage pkg) {
    final alreadySelected = widget.selectedPackage?.id == pkg.id;
    widget.onPackageSelected(pkg);
    setState(() {
      if (alreadySelected) {
        _expandedCookingId =
            _expandedCookingId == pkg.id ? null : pkg.id;
      } else {
        _expandedCookingId = pkg.id;
      }
    });
  }

  Widget _buildCookingIncludedBox(HomeServicePackage pkg) {
    if (pkg.includedItems.isEmpty) return const SizedBox.shrink();
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(top: 5, bottom: 2),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: const Color(0xFFF0FDF4),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: const Color(0xFFBBF7D0)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'What\'s included in ${pkg.label}:',
            style: const TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w800,
              color: Color(0xFF166534),
            ),
          ),
          const SizedBox(height: 6),
          ...pkg.includedItems.map(
            (item) => Padding(
              padding: const EdgeInsets.only(bottom: 3),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Padding(
                    padding: EdgeInsets.only(top: 2),
                    child: Icon(
                      Icons.check_circle_rounded,
                      size: 13,
                      color: Color(0xFF16A34A),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      item,
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: Color(0xFF1E293B),
                        height: 1.3,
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

  Widget _buildCookingPackageTile(HomeServicePackage pkg) {
    final selected = widget.selectedPackage?.id == pkg.id;
    final expanded = selected && _expandedCookingId == pkg.id;
    final rateText = pkg.isPerSession
        ? '₹${pkg.hourlyRate.toInt()}/visit'
        : '₹${pkg.hourlyRate.toInt()}/hr';

    return Column(
      children: [
        Material(
          color: selected ? const Color(0xFFEEF2FF) : const Color(0xFFF8FAFC),
          borderRadius: BorderRadius.circular(12),
          child: InkWell(
            onTap: () => _selectCookingPackage(pkg),
            borderRadius: BorderRadius.circular(12),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 10),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: selected
                      ? const Color(0xFF2563EB)
                      : const Color(0xFFE2E8F0),
                  width: selected ? 1.6 : 1.0,
                ),
              ),
              child: Row(
                children: [
                  _RadioCircle(selected: selected),
                  const SizedBox(width: 9),
                  Expanded(
                    child: Text(
                      pkg.label,
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700,
                        color: selected
                            ? const Color(0xFF1D4ED8)
                            : const Color(0xFF0F172A),
                      ),
                    ),
                  ),
                  Icon(
                    expanded
                        ? Icons.keyboard_arrow_up_rounded
                        : Icons.keyboard_arrow_down_rounded,
                    size: 18,
                    color: selected
                        ? const Color(0xFF1D4ED8)
                        : const Color(0xFF64748B),
                  ),
                  const SizedBox(width: 6),
                  _RatePill(text: rateText, selected: selected),
                ],
              ),
            ),
          ),
        ),
        if (expanded) _buildCookingIncludedBox(pkg),
      ],
    );
  }

  Widget _buildCookingRadioOptions() {
    final prepPkg =
        HomeServiceCatalog.findById('cooking', 'prep_chopping')!;
    final breakfastPkg =
        HomeServiceCatalog.findById('cooking', 'breakfast_snacks')!;
    final familyOptions = HomeServiceCatalog.cookingFamilyPackages();
    final twoMealPkg =
        HomeServiceCatalog.findById('cooking', 'two_meal_combo')!;
    final specialPkg =
        HomeServiceCatalog.findById('cooking', 'special_guest_cooking')!;

    final selected = widget.selectedPackage;
    final isFamilySel = selected != null &&
        HomeServiceCatalog.isCookingFamilyOption(selected.id);
    final activeFamilyPkg = isFamilySel ? selected : familyOptions.first;
    final familyExpanded =
        isFamilySel && _expandedCookingId == activeFamilyPkg.id;

    return Column(
      children: [
        _buildCookingPackageTile(prepPkg),
        const SizedBox(height: 8),
        _buildCookingPackageTile(breakfastPkg),
        const SizedBox(height: 8),

        // Single Meal with Family Size selector (1-2, 3-4, 5-6, 7+ People)
        Material(
          color:
              isFamilySel ? const Color(0xFFEEF2FF) : const Color(0xFFF8FAFC),
          borderRadius: BorderRadius.circular(12),
          child: InkWell(
            onTap: () => _selectCookingPackage(activeFamilyPkg),
            borderRadius: BorderRadius.circular(12),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 9),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: isFamilySel
                      ? const Color(0xFF2563EB)
                      : const Color(0xFFE2E8F0),
                  width: isFamilySel ? 1.6 : 1.0,
                ),
              ),
              child: Row(
                children: [
                  _RadioCircle(selected: isFamilySel),
                  const SizedBox(width: 9),
                  const Text(
                    'Single Meal',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: Color(0xFF0F172A),
                    ),
                  ),
                  const SizedBox(width: 7),
                  Expanded(
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 7, vertical: 2),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(
                          color: isFamilySel
                              ? const Color(0xFF93C5FD)
                              : const Color(0xFFCBD5E1),
                        ),
                      ),
                      child: DropdownButtonHideUnderline(
                        child: DropdownButton<String>(
                          value: activeFamilyPkg.id,
                          isDense: true,
                          isExpanded: true,
                          dropdownColor: Colors.white,
                          borderRadius: BorderRadius.circular(12),
                          icon: const Icon(
                            Icons.keyboard_arrow_down_rounded,
                            size: 17,
                            color: Color(0xFF1D4ED8),
                          ),
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w800,
                            color: Color(0xFF1D4ED8),
                          ),
                          items: familyOptions.map((pkg) {
                            final short = _shortFamilySizeLabel(pkg.label);
                            return DropdownMenuItem<String>(
                              value: pkg.id,
                              child: Text(
                                '$short • ₹${pkg.hourlyRate.toInt()}',
                                style: const TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w700,
                                  color: Color(0xFF0F172A),
                                ),
                              ),
                            );
                          }).toList(),
                          selectedItemBuilder: (context) =>
                              familyOptions.map((pkg) {
                            return Align(
                              alignment: Alignment.centerLeft,
                              child: Text(
                                _shortFamilySizeLabel(pkg.label),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w800,
                                  color: Color(0xFF1D4ED8),
                                ),
                              ),
                            );
                          }).toList(),
                          onChanged: (id) {
                            if (id == null) return;
                            final picked =
                                HomeServiceCatalog.findById('cooking', id);
                            if (picked != null) {
                              widget.onPackageSelected(picked);
                              setState(() => _expandedCookingId = picked.id);
                            }
                          },
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  _RatePill(
                    text: '₹${activeFamilyPkg.hourlyRate.toInt()}/visit',
                    selected: isFamilySel,
                  ),
                ],
              ),
            ),
          ),
        ),
        if (familyExpanded) _buildCookingIncludedBox(activeFamilyPkg),
        const SizedBox(height: 8),

        _buildCookingPackageTile(twoMealPkg),
        const SizedBox(height: 8),
        _buildCookingPackageTile(specialPkg),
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
