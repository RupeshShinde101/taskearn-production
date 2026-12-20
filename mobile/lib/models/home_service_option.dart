import 'dart:convert';
import 'task.dart';

/// A selectable service option/tier inside a Home child category
/// (`cleaning`, `cooking`, `laundry`, `gardening`, `beauty`) priced per hour.
class HomeServicePackage {
  final String id;
  final String label;
  final String subtitle;
  final double hourlyRate;
  final bool isPerSession;
  final List<String> includedItems;

  const HomeServicePackage({
    required this.id,
    required this.label,
    required this.subtitle,
    required this.hourlyRate,
    this.isPerSession = false,
    this.includedItems = const [],
  });
}

/// Structured booking configuration stored in `[HOME_BOOKING]...[/HOME_BOOKING]`
/// inside `description` so details persist reliably across Create / Detail / Edit.
class HomeBookingDetails {
  final String categoryId;
  final String packageId;
  final String packageLabel;
  final double hourlyRate;
  final int hours;
  final String startTime;
  final String timeRange;
  final double boostAmount;

  const HomeBookingDetails({
    required this.categoryId,
    required this.packageId,
    required this.packageLabel,
    required this.hourlyRate,
    required this.hours,
    required this.startTime,
    required this.timeRange,
    this.boostAmount = 0.0,
  });

  bool get isWeightBased => categoryId == 'laundry';
  bool get isPerSession => const {
        'kitchen_cleaning',
        'prep_chopping',
        'breakfast_snacks',
        'single_meal_basic',
        'single_meal_family',
        'single_meal_1_2',
        'single_meal_3_4',
        'single_meal_5_6',
        'single_meal_7_plus',
        'two_meal_combo',
      }.contains(packageId);
  bool get isHalfHour => packageId == '1rk' && hours == 0;
  double get baseTotal =>
      isPerSession ? hourlyRate : (isHalfHour ? 60.0 : hourlyRate * hours);
  double get totalServiceBudget => baseTotal + boostAmount;

  String encodeDescription({required String address}) {
    final payload = jsonEncode({
      'category': categoryId,
      'packageId': packageId,
      'packageLabel': packageLabel,
      'hourlyRate': hourlyRate,
      'hours': hours,
      if (isWeightBased) 'kg': hours,
      'startTime': startTime,
      'timeRange': timeRange,
      'boost': boostAmount,
    });
    if (isWeightBased) {
      return '• Service Option: $packageLabel\n'
          '• Weight: $hours kg\n'
          '• Location: $address\n'
          '[HOME_BOOKING]$payload[/HOME_BOOKING]';
    }
    if (isPerSession) {
      return '• Service Option: $packageLabel\n'
          '• Visit: 1 clean-up visit (incl. dish washing)\n'
          '• Time Slot: $timeRange\n'
          '• Location: $address\n'
          '[HOME_BOOKING]$payload[/HOME_BOOKING]';
    }
    final durLabel = isHalfHour
        ? '30 mins'
        : '$hours ${hours == 1 ? 'hr' : 'hrs'}';
    return '• Service Option: $packageLabel\n'
        '• Duration: $durLabel\n'
        '• Time Slot: $timeRange\n'
        '• Location: $address\n'
        '[HOME_BOOKING]$payload[/HOME_BOOKING]';
  }

  static String stripTag(String text) {
    return text
        .replaceAll(
            RegExp(r'\[HOME_BOOKING\].*?\[/HOME_BOOKING\]', dotAll: true), '')
        .trim();
  }

  static HomeBookingDetails? tryParse(String description, String categoryId) {
    final normCat = Task.normalizeCategoryKey(categoryId);
    final match = RegExp(
      r'\[HOME_BOOKING\](.*?)\[/HOME_BOOKING\]',
      dotAll: true,
    ).firstMatch(description);

    if (match != null) {
      try {
        final raw = jsonDecode(match.group(1)!) as Map<String, dynamic>;
        final pkgId = (raw['packageId'] ?? '').toString();
        final pkg = HomeServiceCatalog.findById(normCat, pkgId) ??
            HomeServiceCatalog.packagesForCategory(normCat).first;
        final rate = (raw['hourlyRate'] as num?)?.toDouble() ?? pkg.hourlyRate;
        final maxUnits = normCat == 'laundry' ? 20 : 12;
        final minUnits = pkg.id == '1rk' ? 0 : 1;
        final hrs =
            ((raw['kg'] ?? raw['hours']) as num?)?.toInt().clamp(minUnits, maxUnits) ??
                1;
        final start = (raw['startTime'] ?? '9:00 AM').toString();
        final range = (raw['timeRange'] ?? '').toString().isNotEmpty
            ? raw['timeRange'].toString()
            : HomeServiceCatalog.computeTimeRange(start, hrs);
        return HomeBookingDetails(
          categoryId: normCat,
          packageId: pkg.id,
          packageLabel: (raw['packageLabel'] ?? pkg.label).toString(),
          hourlyRate: rate,
          hours: hrs,
          startTime: start,
          timeRange: range,
          boostAmount: (raw['boost'] as num?)?.toDouble() ?? 0.0,
        );
      } catch (_) {}
    }

    if (!Task.isHomeServiceCategory(normCat)) return null;

    // Fallback: attempt to match legacy description text to a known package
    final packages = HomeServiceCatalog.packagesForCategory(normCat);
    if (packages.isEmpty) return null;
    final lower = description.toLowerCase();
    final matchedPkg = packages.firstWhere(
      (p) => lower.contains(p.label.toLowerCase()),
      orElse: () => packages.first,
    );
    final hrMatch = RegExp(r'(\d+)\s*(?:hr|hrs|hour|hours)', caseSensitive: false)
        .firstMatch(description);
    final hrs = (int.tryParse(hrMatch?.group(1) ?? '') ?? 1).clamp(1, 12);
    final slotMatch = RegExp(
      r'Time Slot:\s*([^\n]+)',
      caseSensitive: false,
    ).firstMatch(description);
    final start = HomeServiceCatalog.startTimes.firstWhere(
      (t) => lower.contains(t.toLowerCase()),
      orElse: () => '9:00 AM',
    );
    final range = slotMatch?.group(1)?.trim().isNotEmpty == true
        ? slotMatch!.group(1)!.trim()
        : HomeServiceCatalog.computeTimeRange(start, hrs);

    return HomeBookingDetails(
      categoryId: normCat,
      packageId: matchedPkg.id,
      packageLabel: matchedPkg.label,
      hourlyRate: matchedPkg.hourlyRate,
      hours: hrs,
      startTime: start,
      timeRange: range,
    );
  }
}

class HomeServiceCatalog {
  static const List<int> _candidateStartHours = [8, 9, 10, 11, 12, 14, 15, 16, 17, 18];

  static const List<String> startTimes = [
    '8:00 AM',
    '9:00 AM',
    '10:00 AM',
    '11:00 AM',
    '12:00 PM',
    '2:00 PM',
    '4:00 PM',
    '6:00 PM',
  ];

  /// Formats a duration-based time slot in crisp `9-12 PM` / `9-11 AM` format.
  static String formatCompactSlot(int startHour24, int hours) {
    final s12 = startHour24 > 12 ? startHour24 - 12 : startHour24;
    final sPeriod = startHour24 >= 12 ? 'PM' : 'AM';
    if (hours <= 0) {
      return '$s12:00-$s12:30 $sPeriod';
    }
    final endHour24 = startHour24 + hours;
    final e12 = endHour24 > 12 ? endHour24 - 12 : endHour24;
    final ePeriod = endHour24 >= 12 ? 'PM' : 'AM';
    if (sPeriod == ePeriod) {
      return '$s12-$e12 $ePeriod';
    }
    if (endHour24 == 12) {
      return '$s12-12 PM';
    }
    return '$s12 $sPeriod-$e12 $ePeriod';
  }

  /// Generates dynamic time slots whose duration matches [hours] cleanly.
  static List<String> slotsForHours(int hours) {
    final h = hours.clamp(0, 8);
    // Keep non-overlapping or clean daytime start times ending by 9 PM (21:00).
    final List<int> starts;
    if (h <= 1) {
      starts = const [9, 10, 11, 12, 14, 16, 18];
    } else if (h == 2) {
      starts = const [8, 9, 10, 12, 14, 16, 18];
    } else if (h == 3) {
      starts = const [8, 9, 12, 15, 17, 18];
    } else if (h == 4) {
      starts = const [8, 9, 12, 14, 16];
    } else {
      starts = _candidateStartHours.where((s) => s + h <= 21).take(5).toList();
    }
    final span = h <= 0 ? 1 : h;
    return starts
        .where((s) => s + span <= 21)
        .map((s) => formatCompactSlot(s, h))
        .toList();
  }

  /// Extracts starting 24-hour value from either `'9-12 PM'` or `'9:00 AM'` so
  /// changing hours keeps the poster's chosen start time aligned.
  static String matchSlotForStart(String currentSlotOrTime, int newHours) {
    final slots = slotsForHours(newHours);
    if (slots.isEmpty) return formatCompactSlot(9, newHours);
    if (slots.contains(currentSlotOrTime)) return currentSlotOrTime;
    final m = RegExp(r'(\d{1,2})(?::\d{2})?\s*(AM|PM)?', caseSensitive: false)
        .firstMatch(currentSlotOrTime);
    if (m != null) {
      var h = int.parse(m.group(1)!);
      final p = (m.group(2) ?? '').toUpperCase();
      if (p == 'PM' && h < 12) h += 12;
      if (p == 'AM' && h == 12) h = 0;
      if (p.isEmpty && h >= 1 && h <= 7) h += 12;
      for (final candidate in slots) {
        final cm = RegExp(r'^(\d{1,2})').firstMatch(candidate);
        if (cm != null && int.parse(cm.group(1)!) == (h > 12 ? h - 12 : h)) {
          return candidate;
        }
      }
    }
    return slots.length > 1 ? slots[1] : slots.first;
  }

  static const Map<String, List<HomeServicePackage>> _byCategory = {
    'cleaning': [
      HomeServicePackage(
        id: 'kitchen_cleaning',
        label: 'Kitchen Cleaning',
        subtitle: 'Counters, stove, sink, tiles & dish washing',
        hourlyRate: 149,
        isPerSession: true,
      ),
      HomeServicePackage(
        id: '1rk',
        label: '1RK',
        subtitle: '30 mins ₹60 • 1 hr ₹99',
        hourlyRate: 99,
      ),
      HomeServicePackage(
        id: '1bhk',
        label: '1BHK',
        subtitle: '1 bedroom, hall & kitchen',
        hourlyRate: 129,
      ),
      HomeServicePackage(
        id: '2bhk',
        label: '2BHK',
        subtitle: '2 bedrooms, hall & kitchen',
        hourlyRate: 169,
      ),
      HomeServicePackage(
        id: '3bhk',
        label: '3BHK',
        subtitle: '3 bedrooms, hall & kitchen',
        hourlyRate: 219,
      ),
      HomeServicePackage(
        id: '4bhk',
        label: '4BHK',
        subtitle: '4 bedrooms, hall & kitchen',
        hourlyRate: 269,
      ),
      HomeServicePackage(
        id: 'deep_cleaning',
        label: 'Deep Cleaning',
        subtitle: 'Full intensive scrub & sanitizing',
        hourlyRate: 299,
      ),
    ],
    'cooking': [
      HomeServicePackage(
        id: 'prep_chopping',
        label: 'Prep & Chopping Only',
        subtitle: 'Vegetable cutting, kneading & prep',
        hourlyRate: 79,
        isPerSession: true,
        includedItems: [
          'Washing, peeling & chopping vegetables',
          'Dough kneading (atta) & basic masala prep',
          'Kitchen countertop tidy-up after prep',
        ],
      ),
      HomeServicePackage(
        id: 'breakfast_snacks',
        label: 'Breakfast / Snacks',
        subtitle: 'Poha, upma, paratha or evening snacks',
        hourlyRate: 99,
        isPerSession: true,
        includedItems: [
          'Fresh breakfast (Poha, Upma, Paratha, Sandwich, Chilla)',
          'Tea / Coffee preparation',
          'Serving & kitchen slab cleanup',
        ],
      ),
      HomeServicePackage(
        id: 'single_meal_1_2',
        label: 'Single Meal (1–2 People)',
        subtitle: 'Single meal for 1–2 people',
        hourlyRate: 149,
        isPerSession: true,
        includedItems: [
          '1 Dal or Curry + 1 Dry Sabzi',
          'Steamed Rice & 4–6 Rotis / Phulkas',
          'Fresh Salad & kitchen counter cleanup',
        ],
      ),
      HomeServicePackage(
        id: 'single_meal_3_4',
        label: 'Single Meal (3–4 People)',
        subtitle: 'Single meal for 3–4 people',
        hourlyRate: 199,
        isPerSession: true,
        includedItems: [
          '1 Dal or Curry + 1 Dry Sabzi',
          'Steamed Rice & 10–14 Rotis / Phulkas',
          'Raita / Salad & kitchen counter cleanup',
        ],
      ),
      HomeServicePackage(
        id: 'single_meal_5_6',
        label: 'Single Meal (5–6 People)',
        subtitle: 'Single meal for 5–6 people',
        hourlyRate: 249,
        isPerSession: true,
        includedItems: [
          '1 Dal + 2 Sabzis / Curries',
          'Steamed Rice & 16–20 Rotis / Phulkas',
          'Raita / Salad & stove cleanup',
        ],
      ),
      HomeServicePackage(
        id: 'single_meal_7_plus',
        label: 'Single Meal (7+ People)',
        subtitle: 'Single meal for 7+ people',
        hourlyRate: 329,
        isPerSession: true,
        includedItems: [
          '2 Curries + 1 Dal + 1 Dry Sabzi',
          'Steamed Rice & 22+ Rotis / Phulkas',
          'Raita, Salad & post-cooking cleanup',
        ],
      ),
      HomeServicePackage(
        id: 'two_meal_combo',
        label: '2-Meal Same-Day Combo',
        subtitle: 'Lunch + Dinner prepared in one visit',
        hourlyRate: 279,
        isPerSession: true,
        includedItems: [
          'Complete Lunch + Dinner cooked in a single visit',
          'Dal, 2 Sabzis, Rice & Rotis for both meals',
          'Stove & kitchen counter wipe-down',
        ],
      ),
      HomeServicePackage(
        id: 'special_guest_cooking',
        label: 'Special Dish / Guest Cooking',
        subtitle: 'Multi-dish or party prep (hourly)',
        hourlyRate: 199,
        includedItems: [
          'Multi-dish party / guest menu (Biryani, Paneer, Starters)',
          'Customised spice & oil preferences',
          'Post-cooking stove & counter cleanup',
        ],
      ),
    ],
    'laundry': [
      HomeServicePackage(
        id: 'ironing_only',
        label: 'Steam Ironing',
        subtitle: 'Crisp steam/dry pressing',
        hourlyRate: 40,
      ),
      HomeServicePackage(
        id: 'wash_fold',
        label: 'Wash & Fold',
        subtitle: 'Washing, drying & neat fold',
        hourlyRate: 60,
      ),
      HomeServicePackage(
        id: 'wash_iron',
        label: 'Wash & Iron',
        subtitle: 'Complete wash + press',
        hourlyRate: 80,
      ),
      HomeServicePackage(
        id: 'delicates_heavy',
        label: 'Curtains & Heavy Wash',
        subtitle: 'Blankets, bedsheets, drapes',
        hourlyRate: 110,
      ),
    ],
    'gardening': [
      HomeServicePackage(
        id: 'balcony_pots',
        label: 'Balcony & Pots Care',
        subtitle: 'Potted plants watering & care',
        hourlyRate: 160,
      ),
      HomeServicePackage(
        id: 'weeding_soil',
        label: 'Weeding & Soil Care',
        subtitle: 'Repotting, manure & weeding',
        hourlyRate: 200,
      ),
      HomeServicePackage(
        id: 'small_lawn',
        label: 'Small Lawn / Garden',
        subtitle: 'Mowing & plant maintenance',
        hourlyRate: 220,
      ),
      HomeServicePackage(
        id: 'large_garden',
        label: 'Large Garden & Pruning',
        subtitle: 'Hedge trim & full cleanup',
        hourlyRate: 300,
      ),
    ],
    'beauty': [
      HomeServicePackage(
        id: 'waxing_threading',
        label: 'Waxing & Threading',
        subtitle: 'Full salon grooming care',
        hourlyRate: 350,
      ),
      HomeServicePackage(
        id: 'haircut_styling',
        label: 'Haircut & Styling',
        subtitle: 'Trim, layer & blow-dry',
        hourlyRate: 450,
      ),
      HomeServicePackage(
        id: 'manicure_pedicure',
        label: 'Manicure & Pedicure',
        subtitle: 'Classic hand & foot spa',
        hourlyRate: 550,
      ),
      HomeServicePackage(
        id: 'facial_cleanup',
        label: 'Facial & Cleanup',
        subtitle: 'Glow cleanup & facial massage',
        hourlyRate: 650,
      ),
      HomeServicePackage(
        id: 'party_makeup',
        label: 'Party / Bridal Makeup',
        subtitle: 'Occasion makeup & styling',
        hourlyRate: 1250,
      ),
    ],
  };

  static const Set<String> bhkCleaningIds = {
    '1rk',
    '1bhk',
    '2bhk',
    '3bhk',
    '4bhk',
  };

  static bool isBhkCleaningOption(String id) =>
      bhkCleaningIds.contains(id.toLowerCase().trim());

  static List<HomeServicePackage> cleaningBhkPackages() =>
      _byCategory['cleaning']!
          .where((p) => bhkCleaningIds.contains(p.id))
          .toList();

  static const Set<String> cookingFamilyMealIds = {
    'single_meal_1_2',
    'single_meal_3_4',
    'single_meal_5_6',
    'single_meal_7_plus',
  };

  static bool isCookingFamilyOption(String id) =>
      cookingFamilyMealIds.contains(id.toLowerCase().trim());

  static List<HomeServicePackage> cookingFamilyPackages() =>
      _byCategory['cooking']!
          .where((p) => cookingFamilyMealIds.contains(p.id))
          .toList();

  static List<HomeServicePackage> packagesForCategory(String categoryId) {
    final norm = Task.normalizeCategoryKey(categoryId);
    return _byCategory[norm] ?? _byCategory['cleaning']!;
  }

  static HomeServicePackage? findById(String categoryId, String packageId) {
    for (final p in packagesForCategory(categoryId)) {
      if (p.id == packageId) return p;
    }
    return null;
  }

  static int minHoursFor(HomeServicePackage? pkg) =>
      pkg?.id == '1rk' ? 0 : 1;

  static double computePrice(HomeServicePackage pkg, int hours) {
    if (pkg.isPerSession) return pkg.hourlyRate;
    if (pkg.id == '1rk' && hours <= 0) return 60.0;
    return pkg.hourlyRate * (hours < 1 ? 1 : hours);
  }

  static String formatDuration(
    int hours, {
    HomeServicePackage? package,
    bool isWeightBased = false,
  }) {
    if (package?.isPerSession == true) return '1 visit';
    if (isWeightBased) return '$hours kg';
    if (hours <= 0) return '30 mins';
    return '$hours ${hours == 1 ? 'hr' : 'hrs'}';
  }

  static String computeTimeRange(String startTimeOrSlot, int hours) {
    // Already formatted as a compact range like `9-12 PM` or `9 AM-1 PM`
    if (startTimeOrSlot.contains('-') || startTimeOrSlot.contains('–')) {
      return startTimeOrSlot;
    }
    final parsed = _parseHourMinute(startTimeOrSlot);
    if (parsed == null) return '$startTimeOrSlot ($hours ${hours == 1 ? 'hr' : 'hrs'})';
    return formatCompactSlot(parsed ~/ 60, hours);
  }

  static int? _parseHourMinute(String s) {
    final m = RegExp(r'(\d{1,2}):(\d{2})\s*(AM|PM)', caseSensitive: false)
        .firstMatch(s.trim());
    if (m == null) return null;
    var h = int.parse(m.group(1)!);
    final min = int.parse(m.group(2)!);
    final period = m.group(3)!.toUpperCase();
    if (period == 'PM' && h != 12) h += 12;
    if (period == 'AM' && h == 12) h = 0;
    return h * 60 + min;
  }
}
