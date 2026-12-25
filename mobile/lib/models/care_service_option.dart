import 'package:flutter/material.dart';

/// Metadata for a Care Services subcategory card (Child Care, Elder Care, Pet Care).
class CareSubcategoryInfo {
  final String id;
  final String title;
  final String subtitle;
  final String description;
  final String imageAsset;
  final IconData icon;
  final Color accentColor;
  final String startingRateLabel;

  const CareSubcategoryInfo({
    required this.id,
    required this.title,
    required this.subtitle,
    required this.description,
    required this.imageAsset,
    required this.icon,
    required this.accentColor,
    required this.startingRateLabel,
  });
}

/// Booking configuration for Child Care (8 structured fields).
class ChildCareConfig {
  final String careType;
  final String childAgeGroup;
  final int numberOfChildren;
  final String serviceDuration;
  final DateTime startDate;
  final String preferredTime;
  final bool foodAssistance;
  final bool overnightCare;

  const ChildCareConfig({
    this.careType = 'Babysitting',
    this.childAgeGroup = 'Toddler (1–3 yrs)',
    this.numberOfChildren = 1,
    this.serviceDuration = 'Visit (3 hrs)',
    required this.startDate,
    this.preferredTime = '08:00 AM – 11:00 AM',
    this.foodAssistance = false,
    this.overnightCare = false,
  });

  ChildCareConfig copyWith({
    String? careType,
    String? childAgeGroup,
    int? numberOfChildren,
    String? serviceDuration,
    DateTime? startDate,
    String? preferredTime,
    bool? foodAssistance,
    bool? overnightCare,
  }) {
    return ChildCareConfig(
      careType: careType ?? this.careType,
      childAgeGroup: childAgeGroup ?? this.childAgeGroup,
      numberOfChildren: numberOfChildren ?? this.numberOfChildren,
      serviceDuration: serviceDuration ?? this.serviceDuration,
      startDate: startDate ?? this.startDate,
      preferredTime: preferredTime ?? this.preferredTime,
      foodAssistance: foodAssistance ?? this.foodAssistance,
      overnightCare: overnightCare ?? this.overnightCare,
    );
  }

  Map<String, dynamic> toJson() => {
        'care_type': careType,
        'child_age_group': childAgeGroup,
        'number_of_children': numberOfChildren,
        'service_duration': serviceDuration,
        'start_date': startDate.toIso8601String().split('T').first,
        'preferred_time': preferredTime,
        'food_assistance': foodAssistance,
        'overnight_care': overnightCare,
      };
}

/// Booking configuration for Elder Care (10 structured fields).
class ElderCareConfig {
  final String elderAgeGroup;
  final String assistanceLevel;
  final bool mobilitySupport;
  final bool companionship;
  final bool dailyActivityAssistance;
  final bool mealAssistance;
  final bool medicationReminders;
  final String serviceDuration;
  final DateTime startDate;
  final String preferredTime;

  const ElderCareConfig({
    this.elderAgeGroup = '60–70 yrs',
    this.assistanceLevel = 'Light Companion',
    this.mobilitySupport = true,
    this.companionship = true,
    this.dailyActivityAssistance = false,
    this.mealAssistance = true,
    this.medicationReminders = true,
    this.serviceDuration = 'Short Visit (3 hrs)',
    required this.startDate,
    this.preferredTime = '08:00 AM – 11:00 AM',
  });

  ElderCareConfig copyWith({
    String? elderAgeGroup,
    String? assistanceLevel,
    bool? mobilitySupport,
    bool? companionship,
    bool? dailyActivityAssistance,
    bool? mealAssistance,
    bool? medicationReminders,
    String? serviceDuration,
    DateTime? startDate,
    String? preferredTime,
  }) {
    return ElderCareConfig(
      elderAgeGroup: elderAgeGroup ?? this.elderAgeGroup,
      assistanceLevel: assistanceLevel ?? this.assistanceLevel,
      mobilitySupport: mobilitySupport ?? this.mobilitySupport,
      companionship: companionship ?? this.companionship,
      dailyActivityAssistance:
          dailyActivityAssistance ?? this.dailyActivityAssistance,
      mealAssistance: mealAssistance ?? this.mealAssistance,
      medicationReminders: medicationReminders ?? this.medicationReminders,
      serviceDuration: serviceDuration ?? this.serviceDuration,
      startDate: startDate ?? this.startDate,
      preferredTime: preferredTime ?? this.preferredTime,
    );
  }

  Map<String, dynamic> toJson() => {
        'elder_age_group': elderAgeGroup,
        'assistance_level': assistanceLevel,
        'mobility_support': mobilitySupport,
        'companionship': companionship,
        'daily_activity_assistance': dailyActivityAssistance,
        'meal_assistance': mealAssistance,
        'medication_reminders': medicationReminders,
        'service_duration': serviceDuration,
        'start_date': startDate.toIso8601String().split('T').first,
        'preferred_time': preferredTime,
      };
}

/// Booking configuration for Pet Care (8 structured fields).
class PetCareConfig {
  final String petType;
  final int numberOfPets;
  final String petAge;
  final String petSize;
  final String serviceType;
  final String serviceDuration;
  final DateTime startDate;
  final String preferredTime;

  const PetCareConfig({
    this.petType = 'Dog',
    this.numberOfPets = 1,
    this.petAge = 'Puppy / Kitten (<1 yr)',
    this.petSize = 'Medium (10–25 kg)',
    this.serviceType = 'Dog Walking',
    this.serviceDuration = 'Quick Visit (1 hr)',
    required this.startDate,
    this.preferredTime = '07:00 AM – 08:00 AM',
  });

  PetCareConfig copyWith({
    String? petType,
    int? numberOfPets,
    String? petAge,
    String? petSize,
    String? serviceType,
    String? serviceDuration,
    DateTime? startDate,
    String? preferredTime,
  }) {
    return PetCareConfig(
      petType: petType ?? this.petType,
      numberOfPets: numberOfPets ?? this.numberOfPets,
      petAge: petAge ?? this.petAge,
      petSize: petSize ?? this.petSize,
      serviceType: serviceType ?? this.serviceType,
      serviceDuration: serviceDuration ?? this.serviceDuration,
      startDate: startDate ?? this.startDate,
      preferredTime: preferredTime ?? this.preferredTime,
    );
  }

  Map<String, dynamic> toJson() => {
        'pet_type': petType,
        'number_of_pets': numberOfPets,
        'pet_age': petAge,
        'pet_size': petSize,
        'service_type': serviceType,
        'service_duration': serviceDuration,
        'start_date': startDate.toIso8601String().split('T').first,
        'preferred_time': preferredTime,
      };
}

/// Calculated price breakdown and structured summary for a Care booking.
class CareServiceQuote {
  final double baseAmount;
  final double addonsAmount;
  final double areaMultiplier;
  final double totalOffer;
  final String basisLabel;
  final List<String> addonLabels;
  final List<String> summaryLines;

  const CareServiceQuote({
    required this.baseAmount,
    required this.addonsAmount,
    required this.areaMultiplier,
    required this.totalOffer,
    required this.basisLabel,
    this.addonLabels = const [],
    required this.summaryLines,
  });
}

/// Catalog of Care Services subcategories, options, and Indian market-rate pricing.
class CareServiceCatalog {
  static const List<CareSubcategoryInfo> subcategories = [
    CareSubcategoryInfo(
      id: 'child_care',
      title: 'Child Care',
      subtitle: 'Babysitting & Nanny',
      description:
          'Police-verified babysitters for safe play, feeding, homework & overnight supervision.',
      imageAsset: 'assets/images/subcats/child_care.png',
      icon: Icons.child_care_rounded,
      accentColor: Color(0xFF0284C7),
      startingRateLabel: 'From ₹650/visit',
    ),
    CareSubcategoryInfo(
      id: 'elder_care',
      title: 'Elder Care',
      subtitle: 'Attendant & Companion',
      description:
          'Compassionate non-medical attendants for mobility, meals, daily routines & companionship.',
      imageAsset: 'assets/images/subcats/elder_care.png',
      icon: Icons.elderly_rounded,
      accentColor: Color(0xFF6366F1),
      startingRateLabel: 'From ₹650/visit',
    ),
    CareSubcategoryInfo(
      id: 'pet_care',
      title: 'Pet Care',
      subtitle: 'Walking & Sitting',
      description:
          'Trusted pet sitters & walkers for daily walks, drop-in feeding, grooming & day care.',
      imageAsset: 'assets/images/subcats/pet_care.png',
      icon: Icons.pets_rounded,
      accentColor: Color(0xFF10B981),
      startingRateLabel: 'From ₹250/visit',
    ),
  ];

  static CareSubcategoryInfo infoFor(String id) {
    return subcategories.firstWhere(
      (s) => s.id == id,
      orElse: () => subcategories.first,
    );
  }

  // Child Care options
  static const List<String> childCareTypes = [
    'Babysitting',
    'Nanny Care',
    'Homework & Play',
    'Infant Care',
  ];
  static const List<String> childAgeGroups = [
    'Toddler (1–3 yrs)',
    'Infant (0–1 yr)',
    'Preschool (3–6 yrs)',
    'School Age (6–12 yrs)',
  ];
  static const List<String> childDurations = [
    'Visit (3 hrs)',
    'Half-Day (5 hrs)',
    'Full-Day (9 hrs)',
  ];

  // Elder Care options
  static const List<String> elderAgeGroups = [
    '60–70 yrs',
    '70–80 yrs',
    '80+ yrs',
  ];
  static const List<String> elderAssistanceLevels = [
    'Light Companion',
    'Moderate Support',
    'Full Assistance',
  ];
  static const List<String> elderDurations = [
    'Short Visit (3 hrs)',
    'Half-Day (6 hrs)',
    'Full-Day (10 hrs)',
    '24-Hr Shift',
  ];

  // Pet Care options
  static const List<String> petTypes = [
    'Dog',
    'Cat',
    'Bird / Small Pet',
  ];
  static const List<String> petAges = [
    'Puppy / Kitten (<1 yr)',
    'Young (1–3 yrs)',
    'Adult (3–7 yrs)',
    'Senior (7+ yrs)',
  ];
  static const List<String> petSizes = [
    'Small (<10 kg)',
    'Medium (10–25 kg)',
    'Large (25+ kg)',
  ];
  static const List<String> petServiceTypes = [
    'Dog Walking',
    'Drop-in Feeding',
    'Home Pet Sitting',
    'Basic Grooming',
  ];
  static const List<String> petDurations = [
    'Quick Visit (1 hr)',
    'Half-Day (5 hrs)',
    'Full-Day (10 hrs)',
  ];

  /// Returns defined time-range slots matching the selected [duration].
  static List<String> slotsForDuration(String duration) {
    if (duration.contains('1 hr')) {
      return const [
        '07:00 AM – 08:00 AM',
        '08:00 AM – 09:00 AM',
        '10:00 AM – 11:00 AM',
        '04:00 PM – 05:00 PM',
        '06:00 PM – 07:00 PM',
        '08:00 PM – 09:00 PM',
      ];
    }
    if (duration.contains('3 hrs')) {
      return const [
        '08:00 AM – 11:00 AM',
        '11:00 AM – 02:00 PM',
        '02:00 PM – 05:00 PM',
        '05:00 PM – 08:00 PM',
      ];
    }
    if (duration.contains('5 hrs')) {
      return const [
        '08:00 AM – 01:00 PM',
        '01:00 PM – 06:00 PM',
        '04:00 PM – 09:00 PM',
      ];
    }
    if (duration.contains('6 hrs')) {
      return const [
        '07:00 AM – 01:00 PM',
        '01:00 PM – 07:00 PM',
        '03:00 PM – 09:00 PM',
      ];
    }
    if (duration.contains('9 hrs')) {
      return const [
        '08:00 AM – 05:00 PM',
        '09:00 AM – 06:00 PM',
        '10:00 AM – 07:00 PM',
      ];
    }
    if (duration.contains('10 hrs')) {
      return const [
        '08:00 AM – 06:00 PM',
        '09:00 AM – 07:00 PM',
        '10:00 AM – 08:00 PM',
      ];
    }
    if (duration.contains('24-Hr')) {
      return const [
        '08:00 AM – 08:00 AM (+1d)',
        '09:00 AM – 09:00 AM (+1d)',
        '08:00 PM – 08:00 PM (+1d)',
      ];
    }
    return const [
      '08:00 AM – 11:00 AM',
      '11:00 AM – 02:00 PM',
      '02:00 PM – 05:00 PM',
      '05:00 PM – 08:00 PM',
    ];
  }

  /// Ensures the selected time slot stays valid when duration changes.
  static String matchSlotForDuration(String currentSlot, String duration) {
    final slots = slotsForDuration(duration);
    if (slots.contains(currentSlot)) return currentSlot;
    return slots.first;
  }

  static String formatDate(DateTime date) {
    const months = [
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'May',
      'Jun',
      'Jul',
      'Aug',
      'Sep',
      'Oct',
      'Nov',
      'Dec',
    ];
    return '${date.day} ${months[date.month - 1]} ${date.year}';
  }

  /// Calculates Indian market-rate pricing for Child Care, Elder Care, or Pet Care.
  static CareServiceQuote calculateQuote({
    required String categoryId,
    required ChildCareConfig childConfig,
    required ElderCareConfig elderConfig,
    required PetCareConfig petConfig,
    double areaMultiplier = 1.0,
  }) {
    if (categoryId == 'child_care') {
      double base = switch (childConfig.serviceDuration) {
        'Half-Day (5 hrs)' => 1100.0,
        'Full-Day (9 hrs)' => 1800.0,
        _ => 650.0, // Visit (3 hrs)
      };
      if (childConfig.careType == 'Infant Care' ||
          childConfig.childAgeGroup == 'Infant (0–1 yr)') {
        base += 150.0;
      }
      double addons = 0.0;
      final addonLabels = <String>[];
      if (childConfig.numberOfChildren > 1) {
        addons += (base * 0.40 * (childConfig.numberOfChildren - 1)).roundToDouble();
        addonLabels.add('${childConfig.numberOfChildren} Children');
      }
      if (childConfig.foodAssistance) {
        addons += 100.0;
        addonLabels.add('Food Assistance');
      }
      if (childConfig.overnightCare) {
        addons += 500.0;
        addonLabels.add('Overnight Care');
      }

      final scaledBase = (base * areaMultiplier).roundToDouble();
      final total = ((base + addons) * areaMultiplier).roundToDouble();
      final scaledAddons = (total - scaledBase).clamp(0.0, total);
      return CareServiceQuote(
        baseAmount: scaledBase,
        addonsAmount: scaledAddons,
        areaMultiplier: areaMultiplier,
        totalOffer: total,
        basisLabel: childConfig.serviceDuration,
        addonLabels: addonLabels,
        summaryLines: [
          '• Care Type: ${childConfig.careType} (${childConfig.childAgeGroup})',
          '• Children: ${childConfig.numberOfChildren}',
          '• Duration: ${childConfig.serviceDuration}',
          '• Schedule: ${formatDate(childConfig.startDate)} at ${childConfig.preferredTime}',
          '• Food Assistance: ${childConfig.foodAssistance ? 'Yes' : 'No'}',
          '• Overnight Care: ${childConfig.overnightCare ? 'Yes' : 'No'}',
        ],
      );
    }

    if (categoryId == 'elder_care') {
      double base = switch (elderConfig.serviceDuration) {
        'Short Visit (3 hrs)' => 650.0,
        'Full-Day (10 hrs)' => 1800.0,
        '24-Hr Shift' => 2600.0,
        _ => 1150.0, // Half-Day (6 hrs)
      };
      if (elderConfig.assistanceLevel == 'Full Assistance') {
        base += 300.0;
      } else if (elderConfig.assistanceLevel == 'Moderate Support') {
        base += 100.0;
      }
      double addons = 0.0;
      final addonLabels = <String>[];
      if (elderConfig.mobilitySupport) {
        addons += 150.0;
        addonLabels.add('Mobility Support');
      }
      if (elderConfig.dailyActivityAssistance) {
        addons += 150.0;
        addonLabels.add('Daily Activity');
      }
      if (elderConfig.mealAssistance) {
        addons += 100.0;
        addonLabels.add('Meal Help');
      }

      final scaledBase = (base * areaMultiplier).roundToDouble();
      final total = ((base + addons) * areaMultiplier).roundToDouble();
      final scaledAddons = (total - scaledBase).clamp(0.0, total);
      final inclusions = <String>[
        if (elderConfig.mobilitySupport) 'Mobility Support',
        if (elderConfig.companionship) 'Companionship',
        if (elderConfig.dailyActivityAssistance) 'Daily Activities',
        if (elderConfig.mealAssistance) 'Meal Assistance',
        if (elderConfig.medicationReminders) 'Medication Reminders',
      ];
      return CareServiceQuote(
        baseAmount: scaledBase,
        addonsAmount: scaledAddons,
        areaMultiplier: areaMultiplier,
        totalOffer: total,
        basisLabel: elderConfig.serviceDuration,
        addonLabels: addonLabels,
        summaryLines: [
          '• Elder Age Group: ${elderConfig.elderAgeGroup}',
          '• Assistance Level: ${elderConfig.assistanceLevel}',
          '• Support Included: ${inclusions.isEmpty ? 'General Care' : inclusions.join(', ')}',
          '• Duration: ${elderConfig.serviceDuration}',
          '• Schedule: ${formatDate(elderConfig.startDate)} at ${elderConfig.preferredTime}',
        ],
      );
    }

    // pet_care
    double base = switch (petConfig.serviceDuration) {
      'Half-Day (5 hrs)' => 750.0,
      'Full-Day (10 hrs)' => 1300.0,
      _ => switch (petConfig.serviceType) {
          'Basic Grooming' => 500.0,
          'Home Pet Sitting' => 450.0,
          'Drop-in Feeding' => 350.0,
          _ => 250.0, // Dog Walking
        },
    };
    double addons = 0.0;
    final addonLabels = <String>[];
    if (petConfig.petSize == 'Large (25+ kg)') {
      addons += 100.0;
      addonLabels.add('Large Pet');
    }
    if (petConfig.numberOfPets > 1) {
      addons += (base * 0.50 * (petConfig.numberOfPets - 1)).roundToDouble();
      addonLabels.add('${petConfig.numberOfPets} Pets');
    }

    final scaledBase = (base * areaMultiplier).roundToDouble();
    final total = ((base + addons) * areaMultiplier).roundToDouble();
    final scaledAddons = (total - scaledBase).clamp(0.0, total);
    return CareServiceQuote(
      baseAmount: scaledBase,
      addonsAmount: scaledAddons,
      areaMultiplier: areaMultiplier,
      totalOffer: total,
      basisLabel: petConfig.serviceDuration,
      addonLabels: addonLabels,
      summaryLines: [
        '• Pet: ${petConfig.numberOfPets}x ${petConfig.petType} (${petConfig.petAge}, ${petConfig.petSize})',
        '• Service Type: ${petConfig.serviceType}',
        '• Duration: ${petConfig.serviceDuration}',
        '• Schedule: ${formatDate(petConfig.startDate)} at ${petConfig.preferredTime}',
      ],
    );
  }

  /// Builds a structured JSON payload for `POST /api/tasks` (`care_details`).
  static Map<String, dynamic> buildCareDetailsPayload({
    required String categoryId,
    required ChildCareConfig childConfig,
    required ElderCareConfig elderConfig,
    required PetCareConfig petConfig,
    required CareServiceQuote quote,
    String? emergencyContact,
    bool safetyConfirmed = true,
  }) {
    final fields = categoryId == 'child_care'
        ? childConfig.toJson()
        : categoryId == 'elder_care'
            ? elderConfig.toJson()
            : petConfig.toJson();
    return {
      'care_category': categoryId,
      ...fields,
      'preferred_time_slot': fields['preferred_time'],
      'base_amount': quote.baseAmount,
      'addons_amount': quote.addonsAmount,
      'area_multiplier': quote.areaMultiplier,
      'total_offer': quote.totalOffer,
      if (emergencyContact != null && emergencyContact.trim().isNotEmpty)
        'emergency_contact': emergencyContact.trim(),
      'safety_confirmed': safetyConfirmed,
    };
  }
}
