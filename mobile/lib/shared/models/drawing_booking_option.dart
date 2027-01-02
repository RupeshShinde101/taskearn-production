import 'dart:convert';

import 'package:flutter/material.dart';

/// Commission main category: Commissioned Artwork vs Live Event Artist booking.
enum DrawingServiceCategory { commission, liveEvent }

class DrawingMediaOption {
  final String id;
  final String label;
  final bool isCanvas;
  final IconData icon;
  final Map<String, double> pricesBySize;

  const DrawingMediaOption({
    required this.id,
    required this.label,
    required this.isCanvas,
    required this.icon,
    required this.pricesBySize,
  });
}

class DrawingSizeOption {
  final String id;
  final String label;
  final String dimensionsNote;
  final bool isCustomManual;

  const DrawingSizeOption({
    required this.id,
    required this.label,
    required this.dimensionsNote,
    this.isCustomManual = false,
  });
}

class DrawingDetailOption {
  final String id;
  final String label;
  final String description;
  final double a4Uplift;

  const DrawingDetailOption({
    required this.id,
    required this.label,
    required this.description,
    required this.a4Uplift,
  });
}

class DrawingMaterialTier {
  final String id;
  final String label;
  final String spec;
  final double pctAdd;
  final String badge;

  const DrawingMaterialTier({
    required this.id,
    required this.label,
    required this.spec,
    required this.pctAdd,
    required this.badge,
  });
}

class DrawingEventPackageOption {
  final String id;
  final String eventTypeId;
  final String label;
  final String durationLabel;
  final double startingPrice;
  final String note;

  const DrawingEventPackageOption({
    required this.id,
    required this.eventTypeId,
    required this.label,
    required this.durationLabel,
    required this.startingPrice,
    required this.note,
  });
}

class DrawingReferencePhoto {
  final String path;
  final String name;
  final bool isPrimary;

  const DrawingReferencePhoto({
    required this.path,
    required this.name,
    this.isPrimary = false,
  });

  DrawingReferencePhoto copyWith({String? path, String? name, bool? isPrimary}) {
    return DrawingReferencePhoto(
      path: path ?? this.path,
      name: name ?? this.name,
      isPrimary: isPrimary ?? this.isPrimary,
    );
  }

  Map<String, dynamic> toJson() => {
        'path': path,
        'name': name,
        'isPrimary': isPrimary,
      };
}

class DrawingArtworkConfig {
  final DrawingServiceCategory serviceCategory;

  // Screen 1 — Commission Artwork Type
  final String mediaId;

  // Screen 2 — Artwork Specifications
  final String paperSizeId;
  final String canvasSizeId;
  final int subjectCount; // 1..5 (5 represents 5+)
  final String detailLevelId;
  final String backgroundId;
  final String paperQualityId;
  final String canvasQualityId;
  final String gessoPrepId;
  final bool petAdded;
  final bool customLettering;

  // Screen 3 — Reference, Framing & Package
  final String customDescription;
  final bool noReferenceNeeded;
  final List<DrawingReferencePhoto> referencePhotos;
  final String frameId;
  final String paperGlazing; // 'acrylic' | 'glass'
  final String packageId; // 'classic' | 'signature' | 'premium'

  // Screen 4 — Completion & Delivery
  final String speedId;
  final String packagingId;
  final String deliveryMethodId;
  final String deliveryPin;
  final String recipientName;
  final String deliveryAddress;
  final String contactPhone;

  // Screen 5 — Live Event Booking
  final String eventTypeId;
  final String eventPackageId;
  final DateTime eventDate;
  final String setupTime;
  final String startTime;
  final String endTime;
  final String venueAddress;
  final bool isOutdoorVenue;
  final int expectedGuests;
  final int additionalHours;
  final bool colourGuestPortraits;
  final bool customEventBranding;
  final bool outsidePuneTravel;

  const DrawingArtworkConfig({
    this.serviceCategory = DrawingServiceCategory.commission,
    this.mediaId = 'graphite_pencil',
    this.paperSizeId = 'a4',
    this.canvasSizeId = '12x16',
    this.subjectCount = 1,
    this.detailLevelId = 'detailed',
    this.backgroundId = 'plain',
    this.paperQualityId = 'studio',
    this.canvasQualityId = 'standard',
    this.gessoPrepId = 'factory',
    this.petAdded = false,
    this.customLettering = false,
    this.customDescription = '',
    this.noReferenceNeeded = false,
    this.referencePhotos = const [],
    this.frameId = 'none',
    this.paperGlazing = 'acrylic',
    this.packageId = 'classic',
    this.speedId = 'standard',
    this.packagingId = 'protective_sleeve',
    this.deliveryMethodId = 'pune_local',
    this.deliveryPin = '',
    this.recipientName = '',
    this.deliveryAddress = '',
    this.contactPhone = '',
    this.eventTypeId = 'guest_sketch_corner',
    this.eventPackageId = 'guest_standard',
    required this.eventDate,
    this.setupTime = '05:00 PM',
    this.startTime = '06:00 PM',
    this.endTime = '09:00 PM',
    this.venueAddress = '',
    this.isOutdoorVenue = false,
    this.expectedGuests = 80,
    this.additionalHours = 0,
    this.colourGuestPortraits = false,
    this.customEventBranding = false,
    this.outsidePuneTravel = false,
  });

  bool get isLiveEvent => serviceCategory == DrawingServiceCategory.liveEvent;

  DrawingMediaOption get selectedMedia =>
      DrawingCommissionCatalog.mediaById(mediaId);

  bool get isCanvasMedia => selectedMedia.isCanvas;

  String get activeSizeId => isCanvasMedia ? canvasSizeId : paperSizeId;

  DrawingArtworkConfig copyWith({
    DrawingServiceCategory? serviceCategory,
    String? mediaId,
    String? paperSizeId,
    String? canvasSizeId,
    int? subjectCount,
    String? detailLevelId,
    String? backgroundId,
    String? paperQualityId,
    String? canvasQualityId,
    String? gessoPrepId,
    bool? petAdded,
    bool? customLettering,
    String? customDescription,
    bool? noReferenceNeeded,
    List<DrawingReferencePhoto>? referencePhotos,
    String? frameId,
    String? paperGlazing,
    String? packageId,
    String? speedId,
    String? packagingId,
    String? deliveryMethodId,
    String? deliveryPin,
    String? recipientName,
    String? deliveryAddress,
    String? contactPhone,
    String? eventTypeId,
    String? eventPackageId,
    DateTime? eventDate,
    String? setupTime,
    String? startTime,
    String? endTime,
    String? venueAddress,
    bool? isOutdoorVenue,
    int? expectedGuests,
    int? additionalHours,
    bool? colourGuestPortraits,
    bool? customEventBranding,
    bool? outsidePuneTravel,
  }) {
    return DrawingArtworkConfig(
      serviceCategory: serviceCategory ?? this.serviceCategory,
      mediaId: mediaId ?? this.mediaId,
      paperSizeId: paperSizeId ?? this.paperSizeId,
      canvasSizeId: canvasSizeId ?? this.canvasSizeId,
      subjectCount: subjectCount ?? this.subjectCount,
      detailLevelId: detailLevelId ?? this.detailLevelId,
      backgroundId: backgroundId ?? this.backgroundId,
      paperQualityId: paperQualityId ?? this.paperQualityId,
      canvasQualityId: canvasQualityId ?? this.canvasQualityId,
      gessoPrepId: gessoPrepId ?? this.gessoPrepId,
      petAdded: petAdded ?? this.petAdded,
      customLettering: customLettering ?? this.customLettering,
      customDescription: customDescription ?? this.customDescription,
      noReferenceNeeded: noReferenceNeeded ?? this.noReferenceNeeded,
      referencePhotos: referencePhotos ?? this.referencePhotos,
      frameId: frameId ?? this.frameId,
      paperGlazing: paperGlazing ?? this.paperGlazing,
      packageId: packageId ?? this.packageId,
      speedId: speedId ?? this.speedId,
      packagingId: packagingId ?? this.packagingId,
      deliveryMethodId: deliveryMethodId ?? this.deliveryMethodId,
      deliveryPin: deliveryPin ?? this.deliveryPin,
      recipientName: recipientName ?? this.recipientName,
      deliveryAddress: deliveryAddress ?? this.deliveryAddress,
      contactPhone: contactPhone ?? this.contactPhone,
      eventTypeId: eventTypeId ?? this.eventTypeId,
      eventPackageId: eventPackageId ?? this.eventPackageId,
      eventDate: eventDate ?? this.eventDate,
      setupTime: setupTime ?? this.setupTime,
      startTime: startTime ?? this.startTime,
      endTime: endTime ?? this.endTime,
      venueAddress: venueAddress ?? this.venueAddress,
      isOutdoorVenue: isOutdoorVenue ?? this.isOutdoorVenue,
      expectedGuests: expectedGuests ?? this.expectedGuests,
      additionalHours: additionalHours ?? this.additionalHours,
      colourGuestPortraits: colourGuestPortraits ?? this.colourGuestPortraits,
      customEventBranding: customEventBranding ?? this.customEventBranding,
      outsidePuneTravel: outsidePuneTravel ?? this.outsidePuneTravel,
    );
  }
}

class DrawingQuoteBreakdown {
  final bool isLiveEvent;
  final String serviceSummary;
  final double artworkOrEventBase;
  final double detailSubjectsBgTotal;
  final double materialUpgradeTotal;
  final double frameAmount;
  final double packagingAmount;
  final double urgencyAmount;
  final double deliveryAmount;
  final double packageAddonAmount;
  final double packageCreditSaved;
  final double totalPayable;
  final double advance50Amount;
  final double balance50Amount;
  final String completionEstimateWorkingDays;
  final String deliveryEstimateTime;
  final bool requiresManualQuote;
  final List<String> manualQuoteReasons;
  final String? detailBreakdownNote;
  final String? packageNote;

  const DrawingQuoteBreakdown({
    required this.isLiveEvent,
    required this.serviceSummary,
    required this.artworkOrEventBase,
    required this.detailSubjectsBgTotal,
    required this.materialUpgradeTotal,
    required this.frameAmount,
    required this.packagingAmount,
    required this.urgencyAmount,
    required this.deliveryAmount,
    required this.packageAddonAmount,
    required this.packageCreditSaved,
    required this.totalPayable,
    required this.advance50Amount,
    required this.balance50Amount,
    required this.completionEstimateWorkingDays,
    required this.deliveryEstimateTime,
    required this.requiresManualQuote,
    required this.manualQuoteReasons,
    this.detailBreakdownNote,
    this.packageNote,
  });

  static const _openTag = '[DRAWING_BOOKING]';
  static const _closeTag = '[/DRAWING_BOOKING]';

  String encodeTag(DrawingArtworkConfig cfg) {
    final payload = jsonEncode({
      'serviceCategory': cfg.serviceCategory.name,
      'mediaId': cfg.mediaId,
      'sizeId': cfg.activeSizeId,
      'subjectCount': cfg.subjectCount,
      'detailLevelId': cfg.detailLevelId,
      'backgroundId': cfg.backgroundId,
      'materialTier':
          cfg.isCanvasMedia ? cfg.canvasQualityId : cfg.paperQualityId,
      if (cfg.isCanvasMedia) 'gessoPrepId': cfg.gessoPrepId,
      'frameId': cfg.frameId,
      'packageId': cfg.packageId,
      'speedId': cfg.speedId,
      'packagingId': cfg.packagingId,
      'deliveryMethodId': cfg.deliveryMethodId,
      if (cfg.deliveryPin.trim().isNotEmpty) 'deliveryPin': cfg.deliveryPin,
      if (cfg.isLiveEvent) ...{
        'eventTypeId': cfg.eventTypeId,
        'eventPackageId': cfg.eventPackageId,
        'eventDate': cfg.eventDate.toIso8601String().split('T').first,
        'startTime': cfg.startTime,
        'endTime': cfg.endTime,
        'expectedGuests': cfg.expectedGuests,
      },
      'referenceCount': cfg.referencePhotos.length,
      'totalPayable': totalPayable,
      'advance50Amount': advance50Amount,
      'balance50Amount': balance50Amount,
      'completionWorkingDays': completionEstimateWorkingDays,
      'requiresManualQuote': requiresManualQuote,
    });
    return '$_openTag$payload$_closeTag';
  }

  static String stripTag(String text) {
    return text
        .replaceAll(
            RegExp(r'\[DRAWING_BOOKING\].*?\[/DRAWING_BOOKING\]', dotAll: true),
            '')
        .trim();
  }
}

/// Complete Pune Artist Final Pricing Model & Conditional Form Catalog.
class DrawingCommissionCatalog {
  DrawingCommissionCatalog._();

  // ── Table 1 & Table 4: Paper & Canvas Medium × Size ─────────
  static const List<DrawingMediaOption> mediaOptions = [
    DrawingMediaOption(
      id: 'graphite_pencil',
      label: 'Graphite Pencil',
      isCanvas: false,
      icon: Icons.edit_rounded,
      pricesBySize: {'a5': 1200, 'a4': 1800, 'a3': 3200, 'a2': 5800},
    ),
    DrawingMediaOption(
      id: 'charcoal',
      label: 'Charcoal',
      isCanvas: false,
      icon: Icons.brush_rounded,
      pricesBySize: {'a5': 1400, 'a4': 2100, 'a3': 3700, 'a2': 6500},
    ),
    DrawingMediaOption(
      id: 'black_ink',
      label: 'Black Ink',
      isCanvas: false,
      icon: Icons.draw_rounded,
      pricesBySize: {'a5': 1300, 'a4': 1900, 'a3': 3400, 'a2': 6000},
    ),
    DrawingMediaOption(
      id: 'colour_pencil',
      label: 'Colour Pencil',
      isCanvas: false,
      icon: Icons.palette_outlined,
      pricesBySize: {'a5': 1800, 'a4': 2800, 'a3': 4800, 'a2': 8500},
    ),
    DrawingMediaOption(
      id: 'soft_pastel',
      label: 'Soft Pastel',
      isCanvas: false,
      icon: Icons.color_lens_outlined,
      pricesBySize: {'a5': 1800, 'a4': 2700, 'a3': 4700, 'a2': 8200},
    ),
    DrawingMediaOption(
      id: 'watercolour',
      label: 'Watercolour',
      isCanvas: false,
      icon: Icons.water_drop_outlined,
      pricesBySize: {'a5': 1600, 'a4': 2500, 'a3': 4500, 'a2': 8000},
    ),
    DrawingMediaOption(
      id: 'mixed_media',
      label: 'Mixed Media',
      isCanvas: false,
      icon: Icons.auto_awesome_rounded,
      pricesBySize: {'a5': 1800, 'a4': 2800, 'a3': 4900, 'a2': 8700},
    ),
    DrawingMediaOption(
      id: 'acrylic_canvas',
      label: 'Acrylic Canvas',
      isCanvas: true,
      icon: Icons.crop_landscape_rounded,
      pricesBySize: {
        '8x10': 2500,
        '10x12': 3200,
        '12x16': 4500,
        '16x20': 6500,
        '18x24': 8500,
        '24x30': 13000,
        '30x40': 18000,
      },
    ),
    DrawingMediaOption(
      id: 'oil_canvas',
      label: 'Oil Canvas',
      isCanvas: true,
      icon: Icons.photo_size_select_actual_outlined,
      pricesBySize: {
        '8x10': 3500,
        '10x12': 4200,
        '12x16': 6000,
        '16x20': 8500,
        '18x24': 11000,
        '24x30': 17000,
        '30x40': 24000,
      },
    ),
  ];

  static DrawingMediaOption mediaById(String id) {
    return mediaOptions.firstWhere(
      (m) => m.id == id,
      orElse: () => mediaOptions.first,
    );
  }

  static const List<DrawingSizeOption> paperSizes = [
    DrawingSizeOption(id: 'a5', label: 'A5', dimensionsNote: '5.8 × 8.3 in'),
    DrawingSizeOption(id: 'a4', label: 'A4', dimensionsNote: '8.3 × 11.7 in'),
    DrawingSizeOption(id: 'a3', label: 'A3', dimensionsNote: '11.7 × 16.5 in'),
    DrawingSizeOption(id: 'a2', label: 'A2', dimensionsNote: '16.5 × 23.4 in'),
    DrawingSizeOption(
      id: 'custom_a1',
      label: 'Custom / A1',
      dimensionsNote: 'Manual quote',
      isCustomManual: true,
    ),
  ];

  static const List<DrawingSizeOption> canvasSizes = [
    DrawingSizeOption(id: '8x10', label: '8×10', dimensionsNote: '8 × 10 in'),
    DrawingSizeOption(id: '10x12', label: '10×12', dimensionsNote: '10 × 12 in'),
    DrawingSizeOption(id: '12x16', label: '12×16', dimensionsNote: '12 × 16 in'),
    DrawingSizeOption(id: '16x20', label: '16×20', dimensionsNote: '16 × 20 in'),
    DrawingSizeOption(id: '18x24', label: '18×24', dimensionsNote: '18 × 24 in'),
    DrawingSizeOption(id: '24x30', label: '24×30', dimensionsNote: '24 × 30 in'),
    DrawingSizeOption(id: '30x40', label: '30×40', dimensionsNote: '30 × 40 in'),
    DrawingSizeOption(
      id: 'custom_canvas',
      label: 'Custom',
      dimensionsNote: 'Manual quote',
      isCustomManual: true,
    ),
  ];

  static DrawingSizeOption sizeById(String sizeId, {required bool isCanvas}) {
    final list = isCanvas ? canvasSizes : paperSizes;
    return list.firstWhere((s) => s.id == sizeId, orElse: () => list[1]);
  }

  // ── Table 2: Detailing Level ────────────────────────────────
  static const List<DrawingDetailOption> detailLevels = [
    DrawingDetailOption(
      id: 'basic',
      label: 'Basic',
      description: 'Outline, light shading, limited texture.',
      a4Uplift: -300,
    ),
    DrawingDetailOption(
      id: 'detailed',
      label: 'Detailed',
      description: 'Facial features, tonal shading, hair and clothing.',
      a4Uplift: 0,
    ),
    DrawingDetailOption(
      id: 'realistic',
      label: 'Realistic',
      description: 'Refined likeness, skin texture and tonal depth.',
      a4Uplift: 500,
    ),
    DrawingDetailOption(
      id: 'hyper_realistic',
      label: 'Hyper-realistic',
      description: 'High-precision detail and extensive finishing.',
      a4Uplift: 1000,
    ),
  ];

  static DrawingDetailOption detailById(String id) => detailLevels.firstWhere(
        (d) => d.id == id,
        orElse: () => detailLevels[1],
      );

  // ── Table 3: Paper Quality ──────────────────────────────────
  static List<DrawingMaterialTier> paperQualitiesForMedia(String mediaId) {
    final isWatercolour = mediaId == 'watercolour';
    return [
      DrawingMaterialTier(
        id: 'studio',
        label: 'Studio (Included)',
        spec: isWatercolour
            ? 'Suitable watercolour paper (standard default)'
            : '160–180 GSM cartridge paper for graphite / ink',
        pctAdd: 0.0,
        badge: 'Included',
      ),
      DrawingMaterialTier(
        id: 'premium',
        label: 'Premium (+15%)',
        spec: isWatercolour
            ? '300 GSM cold-press watercolour paper'
            : '200–250 GSM suitable surface & better support',
        pctAdd: 0.15,
        badge: '+15%',
      ),
      const DrawingMaterialTier(
        id: 'archival',
        label: 'Artist-grade (+30%)',
        spec: 'Suitable archival-grade medium-appropriate paper',
        pctAdd: 0.30,
        badge: '+30%',
      ),
    ];
  }

  // ── Table 5: Canvas Quality & Gesso Preparation ─────────────
  static const List<DrawingMaterialTier> canvasQualities = [
    DrawingMaterialTier(
      id: 'standard',
      label: 'Standard',
      spec: 'Student-grade cotton canvas, factory primed',
      pctAdd: 0.0,
      badge: 'Included',
    ),
    DrawingMaterialTier(
      id: 'premium',
      label: 'Premium',
      spec: 'Better-weight cotton, stable stretcher',
      pctAdd: 0.15,
      badge: '+15%',
    ),
    DrawingMaterialTier(
      id: 'artist_grade',
      label: 'Artist-grade',
      spec: 'Heavy cotton, inspected, additional prep',
      pctAdd: 0.25,
      badge: '+25%',
    ),
    DrawingMaterialTier(
      id: 'professional',
      label: 'Professional',
      spec: 'Linen or premium cotton & pro stretcher',
      pctAdd: 0.40,
      badge: '+40%',
    ),
  ];

  static const List<DrawingMaterialTier> gessoPreps = [
    DrawingMaterialTier(
      id: 'factory',
      label: 'Factory primed',
      spec: 'Factory primed / inspected',
      pctAdd: 0.0,
      badge: 'Included',
    ),
    DrawingMaterialTier(
      id: 'one_coat',
      label: '1 extra coat',
      spec: 'One extra coat, lightly sanded',
      pctAdd: 0.05,
      badge: '+5%',
    ),
    DrawingMaterialTier(
      id: 'two_coats',
      label: '2 extra coats',
      spec: 'Two extra coats, smoother surface',
      pctAdd: 0.10,
      badge: '+10%',
    ),
    DrawingMaterialTier(
      id: 'three_coats',
      label: '3 coats / custom',
      spec: 'Three coats / custom texture prep',
      pctAdd: 0.15,
      badge: '+15–20%',
    ),
  ];

  // ── Table 6: Backgrounds ────────────────────────────────────
  static const List<DrawingMaterialTier> backgrounds = [
    DrawingMaterialTier(
      id: 'plain',
      label: 'Plain',
      spec: 'Clean studio / simple tone',
      pctAdd: 0.0,
      badge: 'Included',
    ),
    DrawingMaterialTier(
      id: 'simple',
      label: 'Simple',
      spec: 'Soft vignette or subtle shading',
      pctAdd: 0.10,
      badge: '+10%',
    ),
    DrawingMaterialTier(
      id: 'detailed',
      label: 'Detailed',
      spec: 'Natural setting / bokeh / elements',
      pctAdd: 0.25,
      badge: '+20–30%',
    ),
    DrawingMaterialTier(
      id: 'complex',
      label: 'Complex',
      spec: 'Detailed architecture / scenery',
      pctAdd: 0.40,
      badge: '+35–50%',
    ),
  ];

  // ── Table 7: Framing ────────────────────────────────────────
  static List<({String id, String label, String badge, bool customOnly})>
      frameOptionsFor({required bool isCanvas, required String sizeId}) {
    final basicAmt = framePriceFor(
        frameId: 'basic_black', isCanvas: isCanvas, sizeId: sizeId);
    final premAmt = framePriceFor(
        frameId: 'premium_wooden', isCanvas: isCanvas, sizeId: sizeId);
    final basicBadge =
        basicAmt == null ? 'Custom' : '₹${basicAmt.toInt()}';
    final premBadge = premAmt == null ? 'Custom' : '₹${premAmt.toInt()}';

    return [
      (id: 'none', label: 'No frame', badge: '₹0', customOnly: false),
      (
        id: 'basic_black',
        label: 'Basic black',
        badge: basicBadge,
        customOnly: basicAmt == null
      ),
      (
        id: 'basic_brown',
        label: 'Basic brown',
        badge: basicBadge,
        customOnly: basicAmt == null
      ),
      (
        id: 'premium_wooden',
        label: 'Premium wooden',
        badge: premBadge,
        customOnly: premAmt == null
      ),
      if (isCanvas)
        (
          id: 'floating_frame',
          label: 'Canvas floating frame',
          badge: premBadge,
          customOnly: premAmt == null
        ),
      (
        id: 'custom_quote',
        label: 'Custom quote',
        badge: 'Manual',
        customOnly: true
      ),
    ];
  }

  static double? framePriceFor({
    required String frameId,
    required bool isCanvas,
    required String sizeId,
  }) {
    if (frameId == 'none') return 0.0;
    if (frameId == 'custom_quote') return null;
    final isPremium =
        frameId == 'premium_wooden' || frameId == 'floating_frame';

    if (!isCanvas) {
      switch (sizeId) {
        case 'a5':
          return isPremium ? 800 : 500;
        case 'a4':
          return isPremium ? 1200 : 850;
        case 'a3':
          return isPremium ? 2200 : 1600;
        case 'a2':
          return isPremium ? 3800 : 2800;
        default:
          return null;
      }
    } else {
      switch (sizeId) {
        case '8x10':
          return isPremium ? 1400 : 900;
        case '10x12':
          return isPremium ? 1800 : 1200;
        case '12x16':
          return isPremium ? 2200 : 1500;
        case '16x20':
          return isPremium ? 3200 : 2200;
        case '18x24':
          return isPremium ? 4200 : 3000;
        default:
          return null; // 24×30 / 30×40 / Custom require supplier quote
      }
    }
  }

  // ── Table 8: Packaging & Delivery ───────────────────────────
  static List<({String id, String label, double price, bool customCost})>
      packagingOptionsFor({required bool isCanvas, required String sizeId}) {
    if (!isCanvas) {
      return [
        (
          id: 'protective_sleeve',
          label: 'Protective sleeve / flat pack',
          price: 120,
          customCost: false
        ),
        (
          id: 'rigid_mailer',
          label: 'Rigid A4 / A3 mailer',
          price: 200,
          customCost: false
        ),
        (
          id: 'a2_flat',
          label: 'A2 protective flat packaging',
          price: 300,
          customCost: false
        ),
      ];
    }
    final isLarge =
        sizeId == '24x30' || sizeId == '30x40' || sizeId == 'custom_canvas';
    return [
      (
        id: 'canvas_corner',
        label: 'Canvas corner protection / box',
        price: 350,
        customCost: false
      ),
      if (isLarge)
        (
          id: 'large_canvas_box',
          label: 'Large canvas custom box',
          price: 650,
          customCost: true
        ),
    ];
  }

  static String defaultPackagingFor({required bool isCanvas, required String sizeId}) {
    if (isCanvas) {
      if (sizeId == '24x30' || sizeId == '30x40' || sizeId == 'custom_canvas') {
        return 'large_canvas_box';
      }
      return 'canvas_corner';
    }
    if (sizeId == 'a2' || sizeId == 'custom_a1') return 'a2_flat';
    if (sizeId == 'a4' || sizeId == 'a3') return 'rigid_mailer';
    return 'protective_sleeve';
  }

  static List<({String id, String label, String subtitle, double estPrice, String deliveryDays})>
      deliveryMethodsFor({required bool isCanvas, required String sizeId}) {
    final isLarge = sizeId == 'a2' ||
        sizeId == 'custom_a1' ||
        sizeId == '18x24' ||
        sizeId == '24x30' ||
        sizeId == '30x40' ||
        sizeId == 'custom_canvas';
    final isMedium = sizeId == 'a3' || sizeId == '12x16' || sizeId == '16x20';
    final postRate = isLarge ? 350.0 : (isMedium ? 250.0 : 180.0);
    final courierRate = isLarge ? 450.0 : (isMedium ? 320.0 : 240.0);

    return [
      (
        id: 'studio_pickup',
        label: 'Studio / agreed pickup',
        subtitle: 'Free handover at Pune studio',
        estPrice: 0.0,
        deliveryDays: 'Ready at studio on completion date',
      ),
      (
        id: 'pune_local',
        label: 'Pune local delivery',
        subtitle: 'Same/next-day city dispatch (₹100–₹250)',
        estPrice: 150.0,
        deliveryDays: '1–2 working days after dispatch',
      ),
      (
        id: 'india_post',
        label: 'India Post / Speed Post',
        subtitle: 'PIN & weight tracked parcel',
        estPrice: postRate,
        deliveryDays: '3–6 working days after dispatch',
      ),
      (
        id: 'private_courier',
        label: 'Private courier',
        subtitle: 'Insured door-to-door courier',
        estPrice: courierRate,
        deliveryDays: '2–4 working days after dispatch',
      ),
    ];
  }

  // ── Table 9: Speed & Working Days ───────────────────────────
  static const List<({String id, String label, double pct, String note})> speeds = [
    (id: 'standard', label: 'Standard', pct: 0.0, note: 'Included'),
    (id: 'priority', label: 'Priority', pct: 0.20, note: '+20%'),
    (id: 'express', label: 'Express', pct: 0.40, note: '+40%'),
    (id: 'emergency', label: 'Emergency', pct: 0.65, note: '+60–75% (Approval)'),
  ];

  static String workingDaysFor({
    required String mediaId,
    required String sizeId,
    required String speedId,
  }) {
    if (mediaId == 'oil_canvas') {
      if (speedId == 'standard') return '20–30 working days (+ oil drying)';
      if (speedId == 'priority') return 'Case-by-case (oil drying needed)';
      return 'Not guaranteed (oil drying required)';
    }
    if (mediaId == 'acrylic_canvas') {
      if (speedId == 'standard') return '10–15 working days';
      if (speedId == 'priority') return '7–10 working days';
      return 'Case-by-case after review';
    }
    if (mediaId == 'watercolour') {
      if (speedId == 'standard') return '5–7 working days';
      if (speedId == 'priority') return '3–4 working days';
      return speedId == 'emergency' ? '1–2 working days (approval)' : '2–3 working days';
    }
    if (mediaId == 'colour_pencil') {
      if (sizeId == 'a3' || sizeId == 'a2' || sizeId == 'custom_a1') {
        if (speedId == 'standard') return '10–14 working days';
        if (speedId == 'priority') return '7–9 working days';
        return speedId == 'emergency' ? '2–3 working days (approval)' : '5–6 working days';
      }
      if (speedId == 'standard') return '7–10 working days';
      if (speedId == 'priority') return '5–6 working days';
      return speedId == 'emergency' ? '1–2 working days (approval)' : '3–4 working days';
    }
    // Graphite / Charcoal / Ink / Pastel / Mixed media
    if (sizeId == 'a2' || sizeId == 'custom_a1') {
      if (speedId == 'standard') return '10–14 working days';
      if (speedId == 'priority') return '7–9 working days';
      return speedId == 'emergency' ? '3–4 working days (approval)' : '5–6 working days';
    }
    if (sizeId == 'a3') {
      if (speedId == 'standard') return '7–10 working days';
      if (speedId == 'priority') return '5–6 working days';
      return speedId == 'emergency' ? '2–3 working days (approval)' : '3–4 working days';
    }
    // A5 / A4
    if (speedId == 'standard') return '5–7 working days';
    if (speedId == 'priority') return '3–4 working days';
    return speedId == 'emergency' ? 'Next-day (approval req.)' : '1–2 working days';
  }

  // ── Table 10: Live Event Artist Services & Packages ─────────
  static const List<({String id, String label, IconData icon})> eventTypes = [
    (id: 'guest_sketch_corner', label: 'Guest Sketch Corner', icon: Icons.face_retouching_natural_rounded),
    (id: 'wedding_live_canvas', label: 'Wedding Live Canvas', icon: Icons.favorite_border_rounded),
    (id: 'birthday_anniversary', label: 'Birthday / Anniversary', icon: Icons.cake_outlined),
    (id: 'engagement', label: 'Engagement', icon: Icons.volunteer_activism_outlined),
    (id: 'corporate', label: 'Corporate Event', icon: Icons.business_center_outlined),
    (id: 'college_exhibition', label: 'College / Exhibition', icon: Icons.school_outlined),
    (id: 'live_venue_illustration', label: 'Live Venue Illustration', icon: Icons.location_city_rounded),
    (id: 'welcome_board', label: 'Welcome Board', icon: Icons.signpost_outlined),
  ];

  static const List<DrawingEventPackageOption> eventPackages = [
    // Guest sketch corner (5 tiers)
    DrawingEventPackageOption(
      id: 'guest_mini',
      eventTypeId: 'guest_sketch_corner',
      label: 'Mini event',
      durationLabel: '2 hours',
      startingPrice: 6000,
      note: '~6–10 B&W sketches/hr (~12–20 total)',
    ),
    DrawingEventPackageOption(
      id: 'guest_standard',
      eventTypeId: 'guest_sketch_corner',
      label: 'Standard event',
      durationLabel: '3 hours',
      startingPrice: 9000,
      note: '~6–10 B&W sketches/hr (~18–30 total)',
    ),
    DrawingEventPackageOption(
      id: 'guest_extended',
      eventTypeId: 'guest_sketch_corner',
      label: 'Extended event',
      durationLabel: '4 hours',
      startingPrice: 12000,
      note: '~6–10 B&W sketches/hr (~24–40 total)',
    ),
    DrawingEventPackageOption(
      id: 'guest_halfday',
      eventTypeId: 'guest_sketch_corner',
      label: 'Half-day',
      durationLabel: '5 hours',
      startingPrice: 14000,
      note: '~6–10 B&W sketches/hr (~30–50 total)',
    ),
    DrawingEventPackageOption(
      id: 'guest_fullday',
      eventTypeId: 'guest_sketch_corner',
      label: 'Full-day',
      durationLabel: '8 hours',
      startingPrice: 20000,
      note: '~6–10 B&W sketches/hr (~48–80 total)',
    ),
    // Wedding live canvas (4 tiers)
    DrawingEventPackageOption(
      id: 'wedding_intimate',
      eventTypeId: 'wedding_live_canvas',
      label: 'Intimate wedding canvas',
      durationLabel: '3–4 hours',
      startingPrice: 18000,
      note: 'Couple portrait live on venue canvas',
    ),
    DrawingEventPackageOption(
      id: 'wedding_signature',
      eventTypeId: 'wedding_live_canvas',
      label: 'Signature wedding canvas',
      durationLabel: '4–6 hours',
      startingPrice: 25000,
      note: 'Detailed couple + venue atmosphere',
    ),
    DrawingEventPackageOption(
      id: 'wedding_premium',
      eventTypeId: 'wedding_live_canvas',
      label: 'Premium wedding canvas',
      durationLabel: '6–8 hours',
      startingPrice: 35000,
      note: 'Large premium canvas + guest backdrop',
    ),
    DrawingEventPackageOption(
      id: 'wedding_large_scene',
      eventTypeId: 'wedding_live_canvas',
      label: 'Large detailed wedding scene',
      durationLabel: 'Custom',
      startingPrice: 40000,
      note: '₹40,000+ custom multi-figure canvas',
    ),
    // Single/range packages for other event services
    DrawingEventPackageOption(
      id: 'birthday_corner',
      eventTypeId: 'birthday_anniversary',
      label: 'Birthday / Anniversary Corner',
      durationLabel: '2–3 hours',
      startingPrice: 6000,
      note: '₹6,000–₹9,000 starting (2–3 hrs live sketching)',
    ),
    DrawingEventPackageOption(
      id: 'engagement_corner',
      eventTypeId: 'engagement',
      label: 'Engagement Sketch Corner',
      durationLabel: '3–4 hours',
      startingPrice: 9000,
      note: '₹9,000–₹12,000 starting (3–4 hrs)',
    ),
    DrawingEventPackageOption(
      id: 'corporate_live',
      eventTypeId: 'corporate',
      label: 'Corporate Live Sketching',
      durationLabel: '3 hours',
      startingPrice: 12000,
      note: 'Branded live guest sketches at corporate event',
    ),
    DrawingEventPackageOption(
      id: 'college_stall',
      eventTypeId: 'college_exhibition',
      label: 'College / Exhibition Stall',
      durationLabel: '3 hours',
      startingPrice: 9000,
      note: '3 hrs rapid portrait / caricature stall',
    ),
    DrawingEventPackageOption(
      id: 'live_venue_pkg',
      eventTypeId: 'live_venue_illustration',
      label: 'Live Venue Illustration',
      durationLabel: '3–4 hours',
      startingPrice: 12000,
      note: '₹12,000–₹16,000 live architectural / scene painting',
    ),
    DrawingEventPackageOption(
      id: 'welcome_board_pkg',
      eventTypeId: 'welcome_board',
      label: 'Hand-painted Welcome Board',
      durationLabel: 'Per board',
      startingPrice: 5000,
      note: '₹5,000–₹8,000 bespoke hand-painted board',
    ),
  ];

  static List<DrawingEventPackageOption> packagesForEventType(String eventTypeId) {
    final matches =
        eventPackages.where((p) => p.eventTypeId == eventTypeId).toList();
    return matches.isNotEmpty ? matches : [eventPackages.first];
  }

  static DrawingEventPackageOption packageForEvent(
      String eventTypeId, String packageId) {
    final list = packagesForEventType(eventTypeId);
    return list.firstWhere((p) => p.id == packageId, orElse: () => list.first);
  }

  // ── Full Pricing Calculation (Admin Pricing Rule, Section 11) ─
  static DrawingQuoteBreakdown calculateQuote(DrawingArtworkConfig cfg) {
    if (cfg.isLiveEvent) {
      return _calculateEventQuote(cfg);
    }

    final media = cfg.selectedMedia;
    final sizeOpt = sizeById(cfg.activeSizeId, isCanvas: media.isCanvas);
    final baseRate = media.pricesBySize[cfg.activeSizeId] ??
        (media.isCanvas ? 18000.0 : 5800.0);

    final manualReasons = <String>[];
    if (sizeOpt.isCustomManual) {
      manualReasons.add('${sizeOpt.label} custom dimensions require review');
    }

    // 1. Detail level uplift (scaled proportionally from Graphite A4 ₹1,800; no double-count!)
    final detailOpt = detailById(cfg.detailLevelId);
    final scaleFactor = baseRate / 1800.0;
    double rawDetailAdj =
        ((detailOpt.a4Uplift * scaleFactor) / 50.0).round() * 50.0;
    if (detailOpt.id == 'hyper_realistic') {
      manualReasons.add('Hyper-realistic commissions require artist capacity review');
    }

    // 2. Subjects percentage on artworkBase ONLY (1 included, 2nd +40%, 3rd +35%, 4th +30%, 5+ manual)
    double subjectPct = 0.0;
    if (cfg.subjectCount >= 2) subjectPct += 0.40;
    if (cfg.subjectCount >= 3) subjectPct += 0.35;
    if (cfg.subjectCount >= 4) subjectPct += 0.30;
    if (cfg.subjectCount >= 5) {
      manualReasons.add('5+ subjects require custom composition quote');
    }
    final subjectsAmt = (baseRate * subjectPct).roundToDouble();

    // 3. Background percentage on artworkBase
    final bgOpt = backgrounds.firstWhere(
      (b) => b.id == cfg.backgroundId,
      orElse: () => backgrounds.first,
    );
    final bgAmt = (baseRate * bgOpt.pctAdd).roundToDouble();

    // 4. Pet (+35% on base) & Custom lettering (+₹250)
    final petAmt = cfg.petAdded ? (baseRate * 0.35).roundToDouble() : 0.0;
    final letteringAmt = cfg.customLettering ? 250.0 : 0.0;

    // 5. Material upgrades (conditional on Paper vs Canvas)
    double rawMaterialUpgrade = 0.0;
    double gessoAmt = 0.0;
    if (!media.isCanvas) {
      final tiers = paperQualitiesForMedia(media.id);
      final tier = tiers.firstWhere(
        (t) => t.id == cfg.paperQualityId,
        orElse: () => tiers.first,
      );
      rawMaterialUpgrade = (baseRate * tier.pctAdd).roundToDouble();
    } else {
      final tier = canvasQualities.firstWhere(
        (t) => t.id == cfg.canvasQualityId,
        orElse: () => canvasQualities.first,
      );
      final gesso = gessoPreps.firstWhere(
        (g) => g.id == cfg.gessoPrepId,
        orElse: () => gessoPreps.first,
      );
      rawMaterialUpgrade = (baseRate * tier.pctAdd).roundToDouble();
      gessoAmt = (baseRate * gesso.pctAdd).roundToDouble();
    }

    // 6. Framing
    final rawFrame = framePriceFor(
      frameId: cfg.frameId,
      isCanvas: media.isCanvas,
      sizeId: cfg.activeSizeId,
    );
    if (cfg.frameId != 'none' && rawFrame == null) {
      manualReasons.add('Selected frame size requires supplier quotation');
    }
    final framePrice = rawFrame ?? 0.0;

    // 7. Packaging
    final packList =
        packagingOptionsFor(isCanvas: media.isCanvas, sizeId: cfg.activeSizeId);
    final packOpt = packList.firstWhere(
      (p) => p.id == cfg.packagingId,
      orElse: () => packList.first,
    );
    if (packOpt.customCost) {
      manualReasons.add('${packOpt.label} uses actual packing cost');
    }

    // 8. Package benefit allowance (Section 11: Signature ₹2,800+ / Premium ₹3,800+ on A4 Graphite,
    // comparing included benefits against actual upgrade/frame costs without double-charging!)
    double detailAdj = rawDetailAdj;
    double materialUpgradeCharged = rawMaterialUpgrade + gessoAmt;
    double frameCharged = framePrice;
    double packCharged = packOpt.price;
    double packageAddonAmount = 0.0;
    double packageCreditSaved = 0.0;
    String? packageNote;

    if (cfg.packageId == 'signature') {
      packageAddonAmount = 1000.0; // Covers Premium material (+₹270), Basic frame (₹850), Gift pack
      const matAllow = 270.0; // 15% of A4 Graphite ₹1,800 base allowance
      final matDiscount = rawMaterialUpgrade > 0
          ? (rawMaterialUpgrade <= matAllow ? rawMaterialUpgrade : matAllow)
          : 0.0;
      final frameDiscount =
          framePrice > 0 ? (framePrice <= 850 ? framePrice : 850.0) : 0.0;
      final packDiscount = packOpt.price <= 200 ? packOpt.price : 200.0;
      materialUpgradeCharged =
          (rawMaterialUpgrade - matDiscount) + gessoAmt;
      frameCharged = framePrice - frameDiscount;
      packCharged = packOpt.price - packDiscount;
      packageCreditSaved = matDiscount + frameDiscount + packDiscount;
      packageNote =
          'Signature (+₹1,000): includes Premium material, ₹850 frame & gift pack allowance (excess charged only if larger)';
    } else if (cfg.packageId == 'premium') {
      packageAddonAmount = 2000.0; // Covers Artist-grade (₹540), Realistic (+₹500), ₹1,200 frame & premium pack
      const realisticA4 = 500.0;
      double detailDiscount = 0.0;
      if (rawDetailAdj > 0) {
        if (detailOpt.id == 'realistic') {
          detailDiscount = rawDetailAdj <= realisticA4 ? rawDetailAdj : realisticA4;
        } else if (detailOpt.id == 'hyper_realistic') {
          detailDiscount = rawDetailAdj >= realisticA4 ? realisticA4 : rawDetailAdj;
        }
        detailAdj = (rawDetailAdj - detailDiscount).clamp(-99999.0, 99999.0);
      }
      const matAllow = 540.0; // 30% of A4 Graphite ₹1,800 base allowance
      final matDiscount = rawMaterialUpgrade > 0
          ? (rawMaterialUpgrade <= matAllow ? rawMaterialUpgrade : matAllow)
          : 0.0;
      final frameDiscount =
          framePrice > 0 ? (framePrice <= 1200 ? framePrice : 1200.0) : 0.0;
      final packDiscount = packOpt.price <= 250 ? packOpt.price : 250.0;
      materialUpgradeCharged =
          (rawMaterialUpgrade - matDiscount) + gessoAmt;
      frameCharged = framePrice - frameDiscount;
      packCharged = packOpt.price - packDiscount;
      packageCreditSaved =
          detailDiscount + matDiscount + frameDiscount + packDiscount;
      packageNote =
          'Premium (+₹2,000): includes Realistic finish, Artist-grade material, ₹1,200 frame & pack allowance';
    } else if (packOpt.id == 'protective_sleeve') {
      // Classic on studio pickup includes basic flat protection per Page 1 positioning when unframed.
      packCharged = cfg.deliveryMethodId == 'studio_pickup' ? 0.0 : packOpt.price;
    }

    final detailSubjectsBgTotal =
        detailAdj + subjectsAmt + bgAmt + petAmt + letteringAmt;

    // 9. Urgency percentage applied ONLY to eligible artwork subtotal (NOT frame, pack, postage!)
    final eligibleArtworkSubtotal = (baseRate +
            detailSubjectsBgTotal +
            materialUpgradeCharged +
            packageAddonAmount)
        .clamp(500.0, 999999.0);
    final speedOpt = speeds.firstWhere(
      (s) => s.id == cfg.speedId,
      orElse: () => speeds.first,
    );
    final urgencyFee = (eligibleArtworkSubtotal * speedOpt.pct).roundToDouble();
    if (speedOpt.id == 'emergency') {
      manualReasons.add('Emergency / next-day slot requires artist confirmation');
    } else if ((media.id == 'oil_canvas' || media.id == 'acrylic_canvas') &&
        speedOpt.id != 'standard' &&
        !(media.id == 'acrylic_canvas' && speedOpt.id == 'priority')) {
      manualReasons.add('${media.label} rush schedule is subject to drying time');
    }

    // 10. Delivery charge
    final delivList =
        deliveryMethodsFor(isCanvas: media.isCanvas, sizeId: cfg.activeSizeId);
    final delivOpt = delivList.firstWhere(
      (d) => d.id == cfg.deliveryMethodId,
      orElse: () => delivList.first,
    );

    final totalPayable = (baseRate +
            detailSubjectsBgTotal +
            materialUpgradeCharged +
            packageAddonAmount +
            frameCharged +
            packCharged +
            urgencyFee +
            delivOpt.estPrice)
        .clamp(500.0, 999999.0)
        .roundToDouble();
    final advance50 = (totalPayable * 0.5).roundToDouble();
    final balance50 = (totalPayable - advance50).roundToDouble();

    final completionDays = workingDaysFor(
      mediaId: media.id,
      sizeId: cfg.activeSizeId,
      speedId: cfg.speedId,
    );

    final detailParts = <String>[
      '${detailOpt.label} finish',
      '${cfg.subjectCount >= 5 ? "5+" : cfg.subjectCount} ${cfg.subjectCount == 1 ? "subject" : "subjects"}',
      '${bgOpt.label} bg',
      if (cfg.petAdded) '+Pet',
      if (cfg.customLettering) '+Lettering',
    ];

    return DrawingQuoteBreakdown(
      isLiveEvent: false,
      serviceSummary: '${media.label} (${sizeOpt.label})',
      artworkOrEventBase: baseRate,
      detailSubjectsBgTotal: detailSubjectsBgTotal,
      materialUpgradeTotal: materialUpgradeCharged,
      frameAmount: frameCharged,
      packagingAmount: packCharged,
      urgencyAmount: urgencyFee,
      deliveryAmount: delivOpt.estPrice,
      packageAddonAmount: packageAddonAmount,
      packageCreditSaved: packageCreditSaved,
      totalPayable: totalPayable,
      advance50Amount: advance50,
      balance50Amount: balance50,
      completionEstimateWorkingDays: completionDays,
      deliveryEstimateTime: delivOpt.deliveryDays,
      requiresManualQuote: manualReasons.isNotEmpty,
      manualQuoteReasons: manualReasons,
      detailBreakdownNote: detailParts.join(' · '),
      packageNote: packageNote,
    );
  }

  static DrawingQuoteBreakdown _calculateEventQuote(DrawingArtworkConfig cfg) {
    final pkg = packageForEvent(cfg.eventTypeId, cfg.eventPackageId);
    final manualReasons = <String>[];
    if (pkg.id == 'wedding_large_scene') {
      manualReasons.add('Large wedding scene (₹40,000+) reviewed with venue brief');
    }
    if (cfg.outsidePuneTravel) {
      manualReasons.add('Travel outside Pune billed at actual cost');
    }

    final extraHoursAmt = cfg.additionalHours * 3000.0; // ₹2,500–₹3,500/hr
    final colourAmt = cfg.colourGuestPortraits
        ? (pkg.startingPrice * 0.25).roundToDouble() // +20–30%
        : 0.0;
    final brandingAmt = cfg.customEventBranding ? 1000.0 : 0.0; // ₹500–₹1,500
    final addonsTotal = extraHoursAmt + colourAmt + brandingAmt;

    final totalPayable = (pkg.startingPrice + addonsTotal).roundToDouble();
    final advance50 = (totalPayable * 0.5).roundToDouble();
    final balance50 = (totalPayable - advance50).roundToDouble();

    final addonLabels = <String>[
      if (cfg.additionalHours > 0) '+${cfg.additionalHours} extra hr(s)',
      if (cfg.colourGuestPortraits) 'Colour portraits (+25%)',
      if (cfg.customEventBranding) 'Event branding (+₹1,000)',
    ];

    return DrawingQuoteBreakdown(
      isLiveEvent: true,
      serviceSummary: '${pkg.label} (${pkg.durationLabel})',
      artworkOrEventBase: pkg.startingPrice,
      detailSubjectsBgTotal: addonsTotal,
      materialUpgradeTotal: 0.0,
      frameAmount: 0.0,
      packagingAmount: 0.0,
      urgencyAmount: 0.0,
      deliveryAmount: 0.0,
      packageAddonAmount: 0.0,
      packageCreditSaved: 0.0,
      totalPayable: totalPayable,
      advance50Amount: advance50,
      balance50Amount: balance50,
      completionEstimateWorkingDays:
          'Confirmed for ${cfg.eventDate.day}/${cfg.eventDate.month}/${cfg.eventDate.year} (${cfg.startTime}–${cfg.endTime})',
      deliveryEstimateTime: 'Live performance at venue',
      requiresManualQuote: manualReasons.isNotEmpty,
      manualQuoteReasons: manualReasons,
      detailBreakdownNote:
          addonLabels.isEmpty ? pkg.note : addonLabels.join(' · '),
    );
  }
}
