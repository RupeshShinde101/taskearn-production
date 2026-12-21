import 'dart:convert';

import 'package:flutter/material.dart';

class PhotographyPackageOption {
  final String id;
  final String name;
  final String shortLabel;
  final String unitType; // 'hour_tiered' | 'item' | 'hour_flat' | 'flat'
  final String unitSingular;
  final String unitPlural;
  final double basePrice;
  final double extraUnitPrice;
  final int minUnits;
  final int maxUnits;
  final int defaultUnits;
  final String priceBadge;
  final String deliverables;
  final String turnaround;
  final String revisions;
  final IconData icon;

  const PhotographyPackageOption({
    required this.id,
    required this.name,
    required this.shortLabel,
    required this.unitType,
    required this.unitSingular,
    required this.unitPlural,
    required this.basePrice,
    required this.extraUnitPrice,
    required this.minUnits,
    required this.maxUnits,
    required this.defaultUnits,
    required this.priceBadge,
    required this.deliverables,
    required this.turnaround,
    required this.revisions,
    required this.icon,
  });

  bool get hasStepper => maxUnits > minUnits;

  double computePrice(int units) {
    final clamped = units.clamp(minUnits, maxUnits);
    switch (unitType) {
      case 'hour_tiered':
        // ₹999 for 1st hour + ₹700 per extra hour
        return basePrice + ((clamped - minUnits) * extraUnitPrice);
      case 'item':
        // ₹300/item (min 5 items = ₹1,500)
        return clamped * extraUnitPrice;
      case 'hour_flat':
        // ₹1,300/hr (min 2 hrs = ₹2,600)
        return clamped * extraUnitPrice;
      case 'flat':
      default:
        return basePrice;
    }
  }

  String unitSummary(int units) {
    final clamped = units.clamp(minUnits, maxUnits);
    if (!hasStepper) return shortLabel;
    final label = clamped == 1 ? unitSingular : unitPlural;
    return '$clamped $label';
  }
}

class PhotographyAddonOption {
  final String id;
  final String title;
  final String subtitle;
  final double price;
  final IconData icon;

  const PhotographyAddonOption({
    required this.id,
    required this.title,
    required this.subtitle,
    required this.price,
    required this.icon,
  });
}

class PhotographyBookingDetails {
  final String packageId;
  final String packageName;
  final int units;
  final String unitSummary;
  final double packagePrice;
  final List<String> addonIds;
  final double addonsPrice;
  final String deliverables;
  final String turnaround;
  final String revisions;
  final bool twoStageEscrow;
  final bool passThroughDirect;

  const PhotographyBookingDetails({
    required this.packageId,
    required this.packageName,
    required this.units,
    required this.unitSummary,
    required this.packagePrice,
    required this.addonIds,
    required this.addonsPrice,
    required this.deliverables,
    required this.turnaround,
    required this.revisions,
    required this.twoStageEscrow,
    this.passThroughDirect = true,
  });

  double get totalBudget => packagePrice + addonsPrice;

  List<String> get addonNames => addonIds
      .map((id) => PhotographyCatalog.addonById(id)?.title)
      .whereType<String>()
      .toList();

  static const _openTag = '[PHOTO_BOOKING]';
  static const _closeTag = '[/PHOTO_BOOKING]';

  String encodeTag() {
    final payload = jsonEncode({
      'packageId': packageId,
      'packageName': packageName,
      'units': units,
      'unitSummary': unitSummary,
      'packagePrice': packagePrice,
      'addonIds': addonIds,
      'addonsPrice': addonsPrice,
      'deliverables': deliverables,
      'turnaround': turnaround,
      'revisions': revisions,
      'twoStageEscrow': twoStageEscrow,
      'passThroughDirect': passThroughDirect,
    });
    return '$_openTag$payload$_closeTag';
  }

  static String stripTag(String text) {
    return text
        .replaceAll(RegExp(r'\[PHOTO_BOOKING\].*?\[/PHOTO_BOOKING\]', dotAll: true), '')
        .trim();
  }

  static PhotographyBookingDetails? tryParse(String? rawDescription) {
    if (rawDescription == null || rawDescription.isEmpty) return null;
    final start = rawDescription.indexOf(_openTag);
    final end = rawDescription.indexOf(_closeTag);
    if (start != -1 && end > start) {
      final rawJson =
          rawDescription.substring(start + _openTag.length, end).trim();
      try {
        final map = jsonDecode(rawJson);
        if (map is Map<String, dynamic>) {
          final pkgId = map['packageId']?.toString() ?? 'portrait';
          final pkg = PhotographyCatalog.packageById(pkgId);
          return PhotographyBookingDetails(
            packageId: pkgId,
            packageName: map['packageName']?.toString() ?? pkg.name,
            units: (map['units'] as num?)?.toInt() ?? pkg.defaultUnits,
            unitSummary: map['unitSummary']?.toString() ??
                pkg.unitSummary((map['units'] as num?)?.toInt() ?? pkg.defaultUnits),
            packagePrice: (map['packagePrice'] as num?)?.toDouble() ??
                pkg.computePrice((map['units'] as num?)?.toInt() ?? pkg.defaultUnits),
            addonIds: (map['addonIds'] as List?)
                    ?.map((e) => e.toString())
                    .toList() ??
                const <String>[],
            addonsPrice: (map['addonsPrice'] as num?)?.toDouble() ?? 0.0,
            deliverables: map['deliverables']?.toString() ?? pkg.deliverables,
            turnaround: map['turnaround']?.toString() ?? pkg.turnaround,
            revisions: map['revisions']?.toString() ?? pkg.revisions,
            twoStageEscrow: map['twoStageEscrow'] == true,
            passThroughDirect: map['passThroughDirect'] != false,
          );
        }
      } catch (_) {}
    }
    return null;
  }
}

class PhotographyCatalog {
  static const List<PhotographyPackageOption> packages = [
    PhotographyPackageOption(
      id: 'portrait',
      name: 'Portrait / Personal Shoot',
      shortLabel: '1–3 hrs · ₹999 first hr',
      unitType: 'hour_tiered',
      unitSingular: 'hr',
      unitPlural: 'hrs',
      basePrice: 999,
      extraUnitPrice: 700,
      minUnits: 1,
      maxUnits: 3,
      defaultUnits: 1,
      priceBadge: '₹999 + ₹700/hr',
      deliverables: '15 edited photos/hr · cloud link',
      turnaround: '24–48 hours',
      revisions: '1 revision round',
      icon: Icons.person_pin_rounded,
    ),
    PhotographyPackageOption(
      id: 'product_item',
      name: 'Product / Food (Per Item)',
      shortLabel: '₹300/item · min 5 items',
      unitType: 'item',
      unitSingular: 'item',
      unitPlural: 'items',
      basePrice: 1500,
      extraUnitPrice: 300,
      minUnits: 5,
      maxUnits: 30,
      defaultUnits: 5,
      priceBadge: '₹300/item',
      deliverables: 'Clean lighting & color-corrected shots',
      turnaround: '48 hours',
      revisions: '1 revision round',
      icon: Icons.restaurant_menu_rounded,
    ),
    PhotographyPackageOption(
      id: 'interior_flat',
      name: 'Real Estate / Interior Shoot',
      shortLabel: 'Flat package · up to 15 HDR shots',
      unitType: 'flat',
      unitSingular: 'shoot',
      unitPlural: 'shoots',
      basePrice: 2499,
      extraUnitPrice: 0,
      minUnits: 1,
      maxUnits: 1,
      defaultUnits: 1,
      priceBadge: '₹2,499 flat',
      deliverables: 'Up to 15 wide-angle HDR edited shots',
      turnaround: '48 hours',
      revisions: '1 revision round',
      icon: Icons.apartment_rounded,
    ),
    PhotographyPackageOption(
      id: 'event_hourly',
      name: 'Birthday / Family / Small Event',
      shortLabel: '₹1,300/hr · min 2 hrs',
      unitType: 'hour_flat',
      unitSingular: 'hr',
      unitPlural: 'hrs',
      basePrice: 2600,
      extraUnitPrice: 1300,
      minUnits: 2,
      maxUnits: 5,
      defaultUnits: 2,
      priceBadge: '₹1,300/hr',
      deliverables: '40–50 edited photos/hr · cloud gallery',
      turnaround: 'Within 3 days',
      revisions: '1 revision round',
      icon: Icons.celebration_rounded,
    ),
    PhotographyPackageOption(
      id: 'half_day',
      name: 'Corporate / Pre-Wedding (Half-Day)',
      shortLabel: '4 hrs · 150+ edited photos',
      unitType: 'flat',
      unitSingular: 'half-day',
      unitPlural: 'half-days',
      basePrice: 5500,
      extraUnitPrice: 0,
      minUnits: 4,
      maxUnits: 4,
      defaultUnits: 4,
      priceBadge: '₹5,500 (4h)',
      deliverables: '150+ color-graded photos + 15 sneak-peeks',
      turnaround: '15 previews in 24h · Full in 5 days',
      revisions: '1 revision round',
      icon: Icons.business_center_rounded,
    ),
    PhotographyPackageOption(
      id: 'full_day',
      name: 'Corporate / Pre-Wedding (Full-Day)',
      shortLabel: '8 hrs · 300+ edited photos',
      unitType: 'flat',
      unitSingular: 'full-day',
      unitPlural: 'full-days',
      basePrice: 10500,
      extraUnitPrice: 0,
      minUnits: 8,
      maxUnits: 8,
      defaultUnits: 8,
      priceBadge: '₹10,500 (8h)',
      deliverables: '300+ color-graded photos + 15 sneak-peeks',
      turnaround: '15 previews in 24h · Full in 5–7 days',
      revisions: '2 revision rounds',
      icon: Icons.photo_camera_front_rounded,
    ),
  ];

  static const List<PhotographyAddonOption> addons = [
    PhotographyAddonOption(
      id: 'express_24h',
      title: '24-Hour Express Delivery',
      subtitle: 'Priority color grading & next-day gallery link',
      price: 500,
      icon: Icons.bolt_rounded,
    ),
    PhotographyAddonOption(
      id: 'event_reel',
      title: '60-Sec Event Reel / Video Clips',
      subtitle: 'Edited vertical highlight reel ready for social sharing',
      price: 1200,
      icon: Icons.movie_creation_outlined,
    ),
    PhotographyAddonOption(
      id: 'raw_files',
      title: 'All Unedited Originals (RAW)',
      subtitle: 'Full original camera files included via cloud drive',
      price: 600,
      icon: Icons.folder_zip_outlined,
    ),
  ];

  static const List<String> passThroughCosts = [
    'Studio or location rental fees',
    'Entry permits or venue tickets',
    'Custom props & set styling',
    'Printed photo albums or frames',
    'Outstation travel & accommodation',
  ];

  static PhotographyPackageOption packageById(String id) {
    return packages.firstWhere(
      (p) => p.id == id,
      orElse: () => packages.first,
    );
  }

  static PhotographyAddonOption? addonById(String id) {
    for (final a in addons) {
      if (a.id == id) return a;
    }
    return null;
  }

  static double addonsTotal(Iterable<String> selectedIds) {
    double sum = 0;
    for (final id in selectedIds) {
      final a = addonById(id);
      if (a != null) sum += a.price;
    }
    return sum;
  }
}
