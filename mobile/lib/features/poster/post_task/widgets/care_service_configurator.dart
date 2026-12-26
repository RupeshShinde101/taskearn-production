import 'package:flutter/material.dart';
import '../../../../shared/models/care_service_option.dart';

/// Compact, uniform Care Services configurator using clean 2-column dropdowns
/// with balanced spacing across Child Care, Elder Care, and Pet Care.
class CareServiceConfigurator extends StatelessWidget {
  final String activeCategoryId;
  final ChildCareConfig childConfig;
  final ElderCareConfig elderConfig;
  final PetCareConfig petConfig;
  final ValueChanged<String> onCategorySelected;
  final ValueChanged<ChildCareConfig> onChildConfigChanged;
  final ValueChanged<ElderCareConfig> onElderConfigChanged;
  final ValueChanged<PetCareConfig> onPetConfigChanged;

  const CareServiceConfigurator({
    super.key,
    required this.activeCategoryId,
    required this.childConfig,
    required this.elderConfig,
    required this.petConfig,
    required this.onCategorySelected,
    required this.onChildConfigChanged,
    required this.onElderConfigChanged,
    required this.onPetConfigChanged,
  });

  CareSubcategoryInfo get _activeInfo =>
      CareServiceCatalog.infoFor(activeCategoryId);

  @override
  Widget build(BuildContext context) {
    final info = _activeInfo;
    final accent = info.accentColor;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: const Color(0xFFE2E8F0)),
            boxShadow: [
              BoxShadow(
                color: accent.withValues(alpha: 0.05),
                blurRadius: 10,
                offset: const Offset(0, 3),
              ),
            ],
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Category Header
              Row(
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(11),
                    child: Image.asset(
                      info.imageAsset,
                      width: 44,
                      height: 44,
                      fit: BoxFit.cover,
                      errorBuilder: (_, __, ___) => Container(
                        width: 44,
                        height: 44,
                        color: accent.withValues(alpha: 0.10),
                        child: Icon(info.icon, color: accent, size: 22),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                '${info.title} Details',
                                style: const TextStyle(
                                  fontSize: 14.5,
                                  fontWeight: FontWeight.w800,
                                  color: Color(0xFF334155),
                                ),
                              ),
                            ),
                            _infoBadge(
                              icon: Icons.verified_user_outlined,
                              label: 'Verified',
                              accent: accent,
                            ),
                          ],
                        ),
                        const SizedBox(height: 3),
                        Text(
                          info.description,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 11,
                            color: Color(0xFF64748B),
                            height: 1.3,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 12),
                child: Divider(height: 1, color: Color(0xFFF1F5F9)),
              ),
              if (activeCategoryId == 'child_care')
                _buildChildCareFields(context, accent)
              else if (activeCategoryId == 'elder_care')
                _buildElderCareFields(context, accent)
              else
                _buildPetCareFields(context, accent),
            ],
          ),
        ),
        const SizedBox(height: 10),
        _buildSafetyNotice(accent),
      ],
    );
  }

  Widget _infoBadge({
    required IconData icon,
    required String label,
    required Color accent,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: accent.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: accent.withValues(alpha: 0.25)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 11, color: accent),
          const SizedBox(width: 4),
          Text(
            label,
            style: TextStyle(
              fontSize: 10,
              fontWeight: FontWeight.w700,
              color: accent,
            ),
          ),
        ],
      ),
    );
  }

  // ── 1) CHILD CARE (UNIFORM DROPDOWNS + STEPPER + DATE) ──────────────────────
  Widget _buildChildCareFields(BuildContext context, Color accent) {
    const yesNoOptions = ['No', 'Yes'];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: _dropdownField(
                label: '1. Care Type',
                value: childConfig.careType,
                options: CareServiceCatalog.childCareTypes,
                accent: accent,
                onChanged: (v) =>
                    onChildConfigChanged(childConfig.copyWith(careType: v)),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: _dropdownField(
                label: '2. Child Age Group',
                value: childConfig.childAgeGroup,
                options: CareServiceCatalog.childAgeGroups,
                accent: accent,
                onChanged: (v) => onChildConfigChanged(
                    childConfig.copyWith(childAgeGroup: v)),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: _compactStepper(
                label: '3. Number of Children',
                value: childConfig.numberOfChildren,
                min: 1,
                max: 4,
                accent: accent,
                onChanged: (v) => onChildConfigChanged(
                    childConfig.copyWith(numberOfChildren: v)),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: _dropdownField(
                label: '4. Service Duration',
                value: childConfig.serviceDuration,
                options: CareServiceCatalog.childDurations,
                accent: accent,
                onChanged: (dur) {
                  final nextSlot = CareServiceCatalog.matchSlotForDuration(
                    childConfig.preferredTime,
                    dur,
                  );
                  onChildConfigChanged(childConfig.copyWith(
                    serviceDuration: dur,
                    preferredTime: nextSlot,
                  ));
                },
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        _compactScheduleRow(
          context: context,
          dateLabel: '5. Start Date',
          timeLabel: '6. Time Slot',
          duration: childConfig.serviceDuration,
          date: childConfig.startDate,
          time: childConfig.preferredTime,
          accent: accent,
          onDateChanged: (d) =>
              onChildConfigChanged(childConfig.copyWith(startDate: d)),
          onTimeChanged: (t) =>
              onChildConfigChanged(childConfig.copyWith(preferredTime: t)),
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: _dropdownField(
                label: '7. Food Assistance',
                value: childConfig.foodAssistance
                    ? yesNoOptions[1]
                    : yesNoOptions[0],
                options: yesNoOptions,
                accent: accent,
                onChanged: (v) => onChildConfigChanged(
                  childConfig.copyWith(foodAssistance: v == yesNoOptions[1]),
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: _dropdownField(
                label: '8. Overnight Care',
                value: childConfig.overnightCare
                    ? yesNoOptions[1]
                    : yesNoOptions[0],
                options: yesNoOptions,
                accent: accent,
                onChanged: (v) => onChildConfigChanged(
                  childConfig.copyWith(overnightCare: v == yesNoOptions[1]),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }

  // ── 2) ELDER CARE (REQUIRED FIELDS + FIXED SUPPORT BUTTONS) ─────────────────
  Widget _buildElderCareFields(BuildContext context, Color accent) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: _dropdownField(
                label: '1. Elder Age Group',
                value: elderConfig.elderAgeGroup,
                options: CareServiceCatalog.elderAgeGroups,
                accent: accent,
                onChanged: (v) => onElderConfigChanged(
                    elderConfig.copyWith(elderAgeGroup: v)),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: _dropdownField(
                label: '2. Assistance Level',
                value: elderConfig.assistanceLevel,
                options: CareServiceCatalog.elderAssistanceLevels,
                accent: accent,
                onChanged: (v) => onElderConfigChanged(
                    elderConfig.copyWith(assistanceLevel: v)),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        _dropdownField(
          label: '3. Service Duration',
          value: elderConfig.serviceDuration,
          options: CareServiceCatalog.elderDurations,
          accent: accent,
          onChanged: (dur) {
            final nextSlot = CareServiceCatalog.matchSlotForDuration(
              elderConfig.preferredTime,
              dur,
            );
            onElderConfigChanged(elderConfig.copyWith(
              serviceDuration: dur,
              preferredTime: nextSlot,
            ));
          },
        ),
        const SizedBox(height: 10),
        _compactScheduleRow(
          context: context,
          dateLabel: '4. Start Date',
          timeLabel: '5. Time Slot',
          duration: elderConfig.serviceDuration,
          date: elderConfig.startDate,
          time: elderConfig.preferredTime,
          accent: accent,
          onDateChanged: (d) =>
              onElderConfigChanged(elderConfig.copyWith(startDate: d)),
          onTimeChanged: (t) =>
              onElderConfigChanged(elderConfig.copyWith(preferredTime: t)),
        ),
        const SizedBox(height: 10),
        const Text(
          'Support Required',
          style: TextStyle(
            fontSize: 11.5,
            fontWeight: FontWeight.w700,
            color: Color(0xFF475569),
          ),
        ),
        const SizedBox(height: 6),
        Row(
          children: [
            Expanded(
              child: _fixedToggleButton(
                icon: Icons.accessible_forward_rounded,
                label: 'Mobility Support',
                selected: elderConfig.mobilitySupport,
                accent: accent,
                onTap: () => onElderConfigChanged(
                  elderConfig.copyWith(
                      mobilitySupport: !elderConfig.mobilitySupport),
                ),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: _fixedToggleButton(
                icon: Icons.forum_rounded,
                label: 'Companionship',
                selected: elderConfig.companionship,
                accent: accent,
                onTap: () => onElderConfigChanged(
                  elderConfig.copyWith(
                      companionship: !elderConfig.companionship),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: _fixedToggleButton(
                icon: Icons.accessibility_new_rounded,
                label: 'Daily Activity',
                selected: elderConfig.dailyActivityAssistance,
                accent: accent,
                onTap: () => onElderConfigChanged(
                  elderConfig.copyWith(
                      dailyActivityAssistance:
                          !elderConfig.dailyActivityAssistance),
                ),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: _fixedToggleButton(
                icon: Icons.soup_kitchen_rounded,
                label: 'Meal Assistance',
                selected: elderConfig.mealAssistance,
                accent: accent,
                onTap: () => onElderConfigChanged(
                  elderConfig.copyWith(
                      mealAssistance: !elderConfig.mealAssistance),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        _fixedToggleButton(
          icon: Icons.medication_rounded,
          label: 'Medication Reminders',
          selected: elderConfig.medicationReminders,
          accent: accent,
          onTap: () => onElderConfigChanged(
            elderConfig.copyWith(
                medicationReminders: !elderConfig.medicationReminders),
          ),
        ),
      ],
    );
  }

  // ── 3) PET CARE (UNIFORM DROPDOWNS + STEPPER + DATE) ────────────────────────
  Widget _buildPetCareFields(BuildContext context, Color accent) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: _dropdownField(
                label: '1. Pet Type',
                value: petConfig.petType,
                options: CareServiceCatalog.petTypes,
                accent: accent,
                onChanged: (v) =>
                    onPetConfigChanged(petConfig.copyWith(petType: v)),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: _compactStepper(
                label: '2. Number of Pets',
                value: petConfig.numberOfPets,
                min: 1,
                max: 4,
                accent: accent,
                onChanged: (v) =>
                    onPetConfigChanged(petConfig.copyWith(numberOfPets: v)),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: _dropdownField(
                label: '3. Pet Age',
                value: petConfig.petAge,
                options: CareServiceCatalog.petAges,
                accent: accent,
                onChanged: (v) =>
                    onPetConfigChanged(petConfig.copyWith(petAge: v)),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: _dropdownField(
                label: '4. Pet Size',
                value: petConfig.petSize,
                options: CareServiceCatalog.petSizes,
                accent: accent,
                onChanged: (v) =>
                    onPetConfigChanged(petConfig.copyWith(petSize: v)),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: _dropdownField(
                label: '5. Service Type',
                value: petConfig.serviceType,
                options: CareServiceCatalog.petServiceTypes,
                accent: accent,
                onChanged: (v) =>
                    onPetConfigChanged(petConfig.copyWith(serviceType: v)),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: _dropdownField(
                label: '6. Service Duration',
                value: petConfig.serviceDuration,
                options: CareServiceCatalog.petDurations,
                accent: accent,
                onChanged: (dur) {
                  final nextSlot = CareServiceCatalog.matchSlotForDuration(
                    petConfig.preferredTime,
                    dur,
                  );
                  onPetConfigChanged(petConfig.copyWith(
                    serviceDuration: dur,
                    preferredTime: nextSlot,
                  ));
                },
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        _compactScheduleRow(
          context: context,
          dateLabel: '7. Start Date',
          timeLabel: '8. Time Slot',
          duration: petConfig.serviceDuration,
          date: petConfig.startDate,
          time: petConfig.preferredTime,
          accent: accent,
          onDateChanged: (d) =>
              onPetConfigChanged(petConfig.copyWith(startDate: d)),
          onTimeChanged: (t) =>
              onPetConfigChanged(petConfig.copyWith(preferredTime: t)),
        ),
      ],
    );
  }

  // ── UNIFORM DROPDOWN, STEPPER & SCHEDULE HELPERS ────────────────────────────
  Widget _compactStepper({
    required String label,
    required int value,
    required int min,
    required int max,
    required Color accent,
    required ValueChanged<int> onChanged,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(
            fontSize: 11.5,
            fontWeight: FontWeight.w700,
            color: Color(0xFF475569),
          ),
        ),
        const SizedBox(height: 5),
        Container(
          height: 42,
          padding: const EdgeInsets.symmetric(horizontal: 8),
          decoration: BoxDecoration(
            color: const Color(0xFFF8FAFC),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: const Color(0xFFE2E8F0)),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              _stepBtn(
                icon: Icons.remove_rounded,
                enabled: value > min,
                accent: accent,
                onTap: () => onChanged(value - 1),
              ),
              Text(
                '$value',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w800,
                  color: accent,
                ),
              ),
              _stepBtn(
                icon: Icons.add_rounded,
                enabled: value < max,
                accent: accent,
                onTap: () => onChanged(value + 1),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _stepBtn({
    required IconData icon,
    required bool enabled,
    required Color accent,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: enabled ? onTap : null,
      borderRadius: BorderRadius.circular(8),
      child: Container(
        width: 28,
        height: 28,
        decoration: BoxDecoration(
          color: enabled ? Colors.white : const Color(0xFFF1F5F9),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: enabled
                ? accent.withValues(alpha: 0.45)
                : const Color(0xFFE2E8F0),
          ),
        ),
        child: Icon(
          icon,
          size: 16,
          color: enabled ? accent : const Color(0xFFCBD5E1),
        ),
      ),
    );
  }

  Widget _fixedToggleButton({
    required IconData icon,
    required String label,
    required bool selected,
    required Color accent,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Container(
        height: 38,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        decoration: BoxDecoration(
          color: selected
              ? accent.withValues(alpha: 0.10)
              : const Color(0xFFF8FAFC),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: selected ? accent : const Color(0xFFE2E8F0),
            width: selected ? 1.3 : 1,
          ),
        ),
        child: Row(
          children: [
            Icon(
              selected ? Icons.check_circle_rounded : icon,
              size: 15,
              color: selected ? accent : const Color(0xFF64748B),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  color: selected ? accent : const Color(0xFF475569),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _dropdownField({
    required String label,
    required String value,
    required List<String> options,
    required Color accent,
    required ValueChanged<String> onChanged,
  }) {
    final activeValue = options.contains(value) ? value : options.first;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(
            fontSize: 11.5,
            fontWeight: FontWeight.w700,
            color: Color(0xFF475569),
          ),
        ),
        const SizedBox(height: 5),
        Container(
          height: 42,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: BoxDecoration(
            color: const Color(0xFFF8FAFC),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: const Color(0xFFE2E8F0)),
          ),
          child: DropdownButtonHideUnderline(
            child: DropdownButton<String>(
              value: activeValue,
              isExpanded: true,
              isDense: true,
              menuMaxHeight: 280,
              dropdownColor: Colors.white,
              borderRadius: BorderRadius.circular(12),
              icon: Icon(
                Icons.keyboard_arrow_down_rounded,
                size: 18,
                color: accent,
              ),
              style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: Color(0xFF334155),
              ),
              selectedItemBuilder: (context) => options
                  .map(
                    (opt) => Align(
                      alignment: Alignment.centerLeft,
                      child: Text(
                        opt,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: Color(0xFF334155),
                        ),
                      ),
                    ),
                  )
                  .toList(),
              items: options.map((opt) {
                final isSelected = opt == activeValue;
                return DropdownMenuItem<String>(
                  value: opt,
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          opt,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight:
                                isSelected ? FontWeight.w700 : FontWeight.w500,
                            color:
                                isSelected ? accent : const Color(0xFF334155),
                          ),
                        ),
                      ),
                      if (isSelected)
                        Icon(Icons.check_rounded, size: 15, color: accent),
                    ],
                  ),
                );
              }).toList(),
              onChanged: (v) {
                if (v != null) onChanged(v);
              },
            ),
          ),
        ),
      ],
    );
  }

  Widget _compactScheduleRow({
    required BuildContext context,
    required String dateLabel,
    required String timeLabel,
    required String duration,
    required DateTime date,
    required String time,
    required Color accent,
    required ValueChanged<DateTime> onDateChanged,
    required ValueChanged<String> onTimeChanged,
  }) {
    final slots = CareServiceCatalog.slotsForDuration(duration);
    final activeSlot = slots.contains(time) ? time : slots.first;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    dateLabel,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                      color: Color(0xFF475569),
                    ),
                  ),
                  const SizedBox(height: 5),
                  InkWell(
                    onTap: () async {
                      final now = DateTime.now();
                      final picked = await showDatePicker(
                        context: context,
                        initialDate: date.isBefore(now) ? now : date,
                        firstDate: now,
                        lastDate: now.add(const Duration(days: 60)),
                      );
                      if (picked != null) onDateChanged(picked);
                    },
                    borderRadius: BorderRadius.circular(10),
                    child: Container(
                      height: 42,
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      decoration: BoxDecoration(
                        color: const Color(0xFFF8FAFC),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: const Color(0xFFE2E8F0)),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            Icons.calendar_today_rounded,
                            size: 14,
                            color: accent,
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              CareServiceCatalog.formatDate(date),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: Color(0xFF334155),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: _dropdownField(
                label: timeLabel,
                value: activeSlot,
                options: slots,
                accent: accent,
                onChanged: onTimeChanged,
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
          decoration: BoxDecoration(
            color: accent.withValues(alpha: 0.07),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: accent.withValues(alpha: 0.22)),
          ),
          child: Row(
            children: [
              Icon(Icons.event_available_rounded, size: 15, color: accent),
              const SizedBox(width: 7),
              Expanded(
                child: Text(
                  'Scheduled: ${CareServiceCatalog.formatDate(date)} • $activeSlot',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: accent,
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildSafetyNotice(Color accent) {
    final msg = activeCategoryId == 'elder_care'
        ? 'Non-medical care only (no injections/IVs). All caregivers are Aadhaar & PCC verified.'
        : activeCategoryId == 'child_care'
            ? 'Parent/guardian handover required. All Child Care partners are Aadhaar + PCC verified.'
            : 'Please ensure pets are vaccinated. Caregivers are verified for pet handling & home visits.';

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
      decoration: BoxDecoration(
        color: accent.withValues(alpha: 0.05),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: accent.withValues(alpha: 0.20)),
      ),
      child: Row(
        children: [
          Icon(Icons.shield_outlined, size: 16, color: accent),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              msg,
              style: const TextStyle(
                fontSize: 11,
                color: Color(0xFF475569),
                height: 1.3,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
