import 'package:flutter/material.dart';
import '../models/care_service_option.dart';

/// Responsive Care Services configurator showing only the selected Care
/// category's information card, structured fields, and duration-defined time slots
/// using a soft, light professional color palette.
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
        // 1. Single Unified Care Configurator Card (no repeated header card)
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: const Color(0xFFE2E8F0)),
            boxShadow: [
              BoxShadow(
                color: accent.withValues(alpha: 0.06),
                blurRadius: 10,
                offset: const Offset(0, 3),
              ),
            ],
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(12),
                    child: Image.asset(
                      info.imageAsset,
                      width: 48,
                      height: 48,
                      fit: BoxFit.cover,
                      errorBuilder: (_, __, ___) => Container(
                        width: 48,
                        height: 48,
                        color: accent.withValues(alpha: 0.10),
                        child: Icon(info.icon, color: accent, size: 24),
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
                                  fontSize: 15,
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
                          style: const TextStyle(
                            fontSize: 11.5,
                            color: Color(0xFF64748B),
                            height: 1.3,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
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

        // 2. Soft Legal & Safety Notice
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
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: accent.withValues(alpha: 0.25)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 12, color: accent),
          const SizedBox(width: 4),
          Text(
            label,
            style: TextStyle(
              fontSize: 10.5,
              fontWeight: FontWeight.w600,
              color: accent,
            ),
          ),
        ],
      ),
    );
  }

  // ── 1) CHILD CARE (8 FIELDS) ────────────────────────────────────────────────
  Widget _buildChildCareFields(BuildContext context, Color accent) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _sectionLabel('1. Care Type'),
        _choiceWrap(
          options: CareServiceCatalog.childCareTypes,
          selected: childConfig.careType,
          accent: accent,
          onSelect: (v) =>
              onChildConfigChanged(childConfig.copyWith(careType: v)),
        ),
        const SizedBox(height: 12),

        _sectionLabel('2. Child Age Group'),
        _choiceWrap(
          options: CareServiceCatalog.childAgeGroups,
          selected: childConfig.childAgeGroup,
          accent: accent,
          onSelect: (v) =>
              onChildConfigChanged(childConfig.copyWith(childAgeGroup: v)),
        ),
        const SizedBox(height: 12),

        _stepperRow(
          label: '3. Number of Children',
          subtitle: '+40% per extra child',
          value: childConfig.numberOfChildren,
          min: 1,
          max: 4,
          accent: accent,
          onChanged: (v) =>
              onChildConfigChanged(childConfig.copyWith(numberOfChildren: v)),
        ),
        const SizedBox(height: 12),

        _sectionLabel('4. Service Duration'),
        _choiceWrap(
          options: CareServiceCatalog.childDurations,
          selected: childConfig.serviceDuration,
          accent: accent,
          onSelect: (dur) {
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
        const SizedBox(height: 12),

        _scheduleRow(
          context: context,
          dateLabel: '5. Start Date',
          timeLabel: '6. Time Slot (${childConfig.serviceDuration})',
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

        _toggleTile(
          icon: Icons.restaurant_rounded,
          title: '7. Food Assistance',
          subtitle: 'Meal prep & supervised feeding (+₹100)',
          value: childConfig.foodAssistance,
          accent: accent,
          onChanged: (v) =>
              onChildConfigChanged(childConfig.copyWith(foodAssistance: v)),
        ),
        _toggleTile(
          icon: Icons.nightlight_round,
          title: '8. Overnight Care',
          subtitle: 'Nighttime supervision & sleep support (+₹500)',
          value: childConfig.overnightCare,
          accent: accent,
          onChanged: (v) =>
              onChildConfigChanged(childConfig.copyWith(overnightCare: v)),
        ),
      ],
    );
  }

  // ── 2) ELDER CARE (10 FIELDS) ───────────────────────────────────────────────
  Widget _buildElderCareFields(BuildContext context, Color accent) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _sectionLabel('1. Elder Age Group'),
        _choiceWrap(
          options: CareServiceCatalog.elderAgeGroups,
          selected: elderConfig.elderAgeGroup,
          accent: accent,
          onSelect: (v) =>
              onElderConfigChanged(elderConfig.copyWith(elderAgeGroup: v)),
        ),
        const SizedBox(height: 12),

        _sectionLabel('2. Assistance Level'),
        _choiceWrap(
          options: CareServiceCatalog.elderAssistanceLevels,
          selected: elderConfig.assistanceLevel,
          accent: accent,
          onSelect: (v) =>
              onElderConfigChanged(elderConfig.copyWith(assistanceLevel: v)),
        ),
        const Padding(
          padding: EdgeInsets.symmetric(vertical: 10),
          child: Divider(height: 1, color: Color(0xFFF1F5F9)),
        ),

        _toggleTile(
          icon: Icons.accessible_forward_rounded,
          title: '3. Mobility Support',
          subtitle: 'Walking, wheelchair & transfer assistance (+₹150)',
          value: elderConfig.mobilitySupport,
          accent: accent,
          onChanged: (v) =>
              onElderConfigChanged(elderConfig.copyWith(mobilitySupport: v)),
        ),
        _toggleTile(
          icon: Icons.forum_rounded,
          title: '4. Companionship',
          subtitle: 'Conversation, reading & emotional support',
          value: elderConfig.companionship,
          accent: accent,
          onChanged: (v) =>
              onElderConfigChanged(elderConfig.copyWith(companionship: v)),
        ),
        _toggleTile(
          icon: Icons.accessibility_new_rounded,
          title: '5. Daily Activity Assistance',
          subtitle: 'Bathing, dressing & personal hygiene help (+₹150)',
          value: elderConfig.dailyActivityAssistance,
          accent: accent,
          onChanged: (v) => onElderConfigChanged(
              elderConfig.copyWith(dailyActivityAssistance: v)),
        ),
        _toggleTile(
          icon: Icons.soup_kitchen_rounded,
          title: '6. Meal Assistance',
          subtitle: 'Light meal prep & feeding support (+₹100)',
          value: elderConfig.mealAssistance,
          accent: accent,
          onChanged: (v) =>
              onElderConfigChanged(elderConfig.copyWith(mealAssistance: v)),
        ),
        _toggleTile(
          icon: Icons.medication_rounded,
          title: '7. Medication Reminders',
          subtitle: 'Timely oral medicine reminders (non-medical)',
          value: elderConfig.medicationReminders,
          accent: accent,
          onChanged: (v) =>
              onElderConfigChanged(elderConfig.copyWith(medicationReminders: v)),
        ),
        const Padding(
          padding: EdgeInsets.symmetric(vertical: 10),
          child: Divider(height: 1, color: Color(0xFFF1F5F9)),
        ),

        _sectionLabel('8. Service Duration'),
        _choiceWrap(
          options: CareServiceCatalog.elderDurations,
          selected: elderConfig.serviceDuration,
          accent: accent,
          onSelect: (dur) {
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
        const SizedBox(height: 12),

        _scheduleRow(
          context: context,
          dateLabel: '9. Start Date',
          timeLabel: '10. Time Slot (${elderConfig.serviceDuration})',
          duration: elderConfig.serviceDuration,
          date: elderConfig.startDate,
          time: elderConfig.preferredTime,
          accent: accent,
          onDateChanged: (d) =>
              onElderConfigChanged(elderConfig.copyWith(startDate: d)),
          onTimeChanged: (t) =>
              onElderConfigChanged(elderConfig.copyWith(preferredTime: t)),
        ),
      ],
    );
  }

  // ── 3) PET CARE (8 FIELDS) ──────────────────────────────────────────────────
  Widget _buildPetCareFields(BuildContext context, Color accent) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _sectionLabel('1. Pet Type'),
        _choiceWrap(
          options: CareServiceCatalog.petTypes,
          selected: petConfig.petType,
          accent: accent,
          onSelect: (v) => onPetConfigChanged(petConfig.copyWith(petType: v)),
        ),
        const SizedBox(height: 12),

        _stepperRow(
          label: '2. Number of Pets',
          subtitle: '+50% per extra pet',
          value: petConfig.numberOfPets,
          min: 1,
          max: 4,
          accent: accent,
          onChanged: (v) =>
              onPetConfigChanged(petConfig.copyWith(numberOfPets: v)),
        ),
        const SizedBox(height: 12),

        _sectionLabel('3. Pet Age'),
        _choiceWrap(
          options: CareServiceCatalog.petAges,
          selected: petConfig.petAge,
          accent: accent,
          onSelect: (v) => onPetConfigChanged(petConfig.copyWith(petAge: v)),
        ),
        const SizedBox(height: 12),

        _sectionLabel('4. Pet Size'),
        _choiceWrap(
          options: CareServiceCatalog.petSizes,
          selected: petConfig.petSize,
          accent: accent,
          onSelect: (v) => onPetConfigChanged(petConfig.copyWith(petSize: v)),
        ),
        const Padding(
          padding: EdgeInsets.symmetric(vertical: 10),
          child: Divider(height: 1, color: Color(0xFFF1F5F9)),
        ),

        _sectionLabel('5. Service Type'),
        _choiceWrap(
          options: CareServiceCatalog.petServiceTypes,
          selected: petConfig.serviceType,
          accent: accent,
          onSelect: (v) =>
              onPetConfigChanged(petConfig.copyWith(serviceType: v)),
        ),
        const SizedBox(height: 12),

        _sectionLabel('6. Service Duration'),
        _choiceWrap(
          options: CareServiceCatalog.petDurations,
          selected: petConfig.serviceDuration,
          accent: accent,
          onSelect: (dur) {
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
        const Padding(
          padding: EdgeInsets.symmetric(vertical: 10),
          child: Divider(height: 1, color: Color(0xFFF1F5F9)),
        ),

        _scheduleRow(
          context: context,
          dateLabel: '7. Start Date',
          timeLabel: '8. Time Slot (${petConfig.serviceDuration})',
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

  // ── SHARED UI HELPERS (LIGHT PROFESSIONAL PALETTE) ──────────────────────────
  Widget _sectionLabel(String text) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Text(
        text,
        style: const TextStyle(
          fontSize: 12.5,
          fontWeight: FontWeight.w700,
          color: Color(0xFF334155),
        ),
      ),
    );
  }

  Widget _choiceWrap({
    required List<String> options,
    required String selected,
    required Color accent,
    required ValueChanged<String> onSelect,
  }) {
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: options.map((opt) {
        final active = opt == selected;
        return ChoiceChip(
          label: Text(
            opt,
            style: TextStyle(
              fontSize: 12,
              fontWeight: active ? FontWeight.w700 : FontWeight.w500,
              color: active ? accent : const Color(0xFF475569),
            ),
          ),
          selected: active,
          selectedColor: accent.withValues(alpha: 0.13),
          backgroundColor: const Color(0xFFF8FAFC),
          surfaceTintColor: Colors.transparent,
          elevation: 0,
          pressElevation: 0,
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          labelPadding: EdgeInsets.zero,
          materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
          ),
          side: BorderSide(
            color: active ? accent : const Color(0xFFE2E8F0),
            width: active ? 1.4 : 1,
          ),
          showCheckmark: false,
          onSelected: (_) => onSelect(opt),
        );
      }).toList(),
    );
  }

  Widget _stepperRow({
    required String label,
    required String subtitle,
    required int value,
    required int min,
    required int max,
    required Color accent,
    required ValueChanged<int> onChanged,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: Color(0xFF334155),
                  ),
                ),
                Text(
                  subtitle,
                  style: const TextStyle(fontSize: 11, color: Color(0xFF64748B)),
                ),
              ],
            ),
          ),
          _stepBtn(
            icon: Icons.remove,
            enabled: value > min,
            accent: accent,
            onTap: () => onChanged(value - 1),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Text(
              '$value',
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w800,
                color: accent,
              ),
            ),
          ),
          _stepBtn(
            icon: Icons.add,
            enabled: value < max,
            accent: accent,
            onTap: () => onChanged(value + 1),
          ),
        ],
      ),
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
        width: 30,
        height: 30,
        decoration: BoxDecoration(
          color: enabled ? Colors.white : const Color(0xFFF1F5F9),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: enabled
                ? accent.withValues(alpha: 0.4)
                : const Color(0xFFE2E8F0),
          ),
        ),
        child: Icon(
          icon,
          size: 16,
          color: enabled ? accent : const Color(0xFF94A3B8),
        ),
      ),
    );
  }

  Widget _toggleTile({
    required IconData icon,
    required String title,
    required String subtitle,
    required bool value,
    required Color accent,
    required ValueChanged<bool> onChanged,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Material(
        color: value ? accent.withValues(alpha: 0.06) : const Color(0xFFF8FAFC),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(
            color: value
                ? accent.withValues(alpha: 0.35)
                : const Color(0xFFE2E8F0),
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: SwitchListTile.adaptive(
          dense: true,
          contentPadding:
              const EdgeInsets.symmetric(horizontal: 10, vertical: 0),
          secondary: Icon(
            icon,
            size: 20,
            color: value ? accent : const Color(0xFF64748B),
          ),
          title: Text(
            title,
            style: const TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w700,
              color: Color(0xFF334155),
            ),
          ),
          subtitle: Text(
            subtitle,
            style: const TextStyle(fontSize: 11, color: Color(0xFF64748B)),
          ),
          value: value,
          activeThumbColor: accent,
          activeTrackColor: accent.withValues(alpha: 0.35),
          onChanged: onChanged,
        ),
      ),
    );
  }

  Widget _scheduleRow({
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
        _sectionLabel(dateLabel),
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
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
            decoration: BoxDecoration(
              color: const Color(0xFFF8FAFC),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: const Color(0xFFE2E8F0)),
            ),
            child: Row(
              children: [
                Icon(Icons.calendar_today_rounded, size: 16, color: accent),
                const SizedBox(width: 8),
                Text(
                  CareServiceCatalog.formatDate(date),
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: Color(0xFF334155),
                  ),
                ),
                const Spacer(),
                Text(
                  'Change Date',
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    color: accent,
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 10),
        _sectionLabel(timeLabel),
        _choiceWrap(
          options: slots,
          selected: activeSlot,
          accent: accent,
          onSelect: onTimeChanged,
        ),
        const SizedBox(height: 8),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          decoration: BoxDecoration(
            color: accent.withValues(alpha: 0.08),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: accent.withValues(alpha: 0.25)),
          ),
          child: Row(
            children: [
              Icon(Icons.event_available_rounded, size: 16, color: accent),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Scheduled: ${CareServiceCatalog.formatDate(date)} • $activeSlot',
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
        ? 'Non-medical care only: Caregivers assist with mobility, meals & reminders (no injections/IVs). PCC & Aadhaar verified.'
        : activeCategoryId == 'child_care'
            ? 'Safety first: Parent/guardian handover required. All Child Care partners are Aadhaar + Police Verified (PCC).'
            : 'Pet safety: Please ensure pets are vaccinated. Caregivers are verified for pet handling & home visits.';

    return Container(
      padding: const EdgeInsets.all(11),
      decoration: BoxDecoration(
        color: accent.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: accent.withValues(alpha: 0.22)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.shield_outlined, size: 17, color: accent),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              msg,
              style: const TextStyle(
                fontSize: 11,
                color: Color(0xFF475569),
                height: 1.35,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
