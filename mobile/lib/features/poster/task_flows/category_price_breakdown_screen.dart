import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:latlong2/latlong.dart';
import 'package:provider/provider.dart';
import '../store_orders/partner_store_order_screen.dart';
import '../../../shared/models/care_service_option.dart';
import '../../../shared/models/drawing_booking_option.dart';
import '../../../shared/models/photography_pricing_option.dart';
import '../../../shared/models/task.dart';
import '../../../shared/providers/auth_provider.dart';
import '../../../shared/providers/task_provider.dart';
import '../../../core/theme/stitch_theme.dart';
import '../../../core/utils/task_validation.dart';
import '../post_task/widgets/care_service_configurator.dart';
import '../widgets/category_task_posting_dialog.dart';
import '../../../shared/widgets/drawing_artwork_configurator.dart';
import '../post_task/widgets/photography_configurator.dart';
import '../../../shared/widgets/app_dialogs.dart';
import '../../../shared/widgets/profile_mode_switch_dialog.dart';
import '../../../shared/widgets/wallet_balance_guard.dart';

/// Price Breakdown & Pricing screen for parent categories:
/// - Care Services
/// - Professional (including direct remote Freelancer subcategories)
/// - Other (and Shopping)
class CategoryPriceBreakdownScreen extends StatefulWidget {
  final TaskCategoryGroup parentGroup;
  final TaskCategory? subCategory;
  final String address;
  final LatLng? location;
  final String? landmark;
  final String? flat;
  final String? area;
  final String? initialTitle;
  final bool isStepTwo;

  const CategoryPriceBreakdownScreen({
    super.key,
    required this.parentGroup,
    this.subCategory,
    this.address = '',
    this.location,
    this.landmark,
    this.flat,
    this.area,
    this.initialTitle,
    this.isStepTwo = false,
  });

  @override
  State<CategoryPriceBreakdownScreen> createState() => _CategoryPriceBreakdownScreenState();
}

class _CategoryPriceBreakdownScreenState extends State<CategoryPriceBreakdownScreen> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _titleCtrl;
  final _instructionsCtrl = TextEditingController();

  bool _submitting = false;

  // Freelancer dual pricing state (for remote Freelancer subcategories)
  String _freelancerPricingMode = 'package'; // 'package' | 'hourly'
  String? _freelancerTierId;
  int _freelancerUnits = 1;
  int _freelancerHours = 2;
  double _freelancerHourlyRate = 500.0;
  bool _separateChargesClientPaid = true;
  bool _freelancerManualScope = false;
  String? _freelancerDetailsReason;
  final TextEditingController _referenceLinkCtrl = TextEditingController();
  final Set<String> _selectedDeliverableFormats = <String>{};
  String _freelancerTimeline = '2 Days';
  int _freelancerMaxRevisions = 5;

  // Photography structured pricing state
  String _photoPackageId = 'portrait';
  int _photoUnits = 1;
  final Set<String> _selectedPhotoAddons = <String>{};

  // Care Services structured booking state
  String? _careSubCategoryOverride;
  late ChildCareConfig _childCareConfig;
  late ElderCareConfig _elderCareConfig;
  late PetCareConfig _petCareConfig;

  // Drawing & Sketching Pune Artist order state
  late DrawingArtworkConfig _drawingConfig;
  final TextEditingController _drawingPinCtrl = TextEditingController();
  final TextEditingController _drawingRecipientCtrl = TextEditingController();
  final TextEditingController _drawingPhoneCtrl = TextEditingController();
  final TextEditingController _drawingDeliveryAddrCtrl = TextEditingController();
  final TextEditingController _drawingVenueCtrl = TextEditingController();

  String get _effectiveCategoryId =>
      _careSubCategoryOverride ??
      widget.subCategory?.id ??
      widget.parentGroup.categoryIds.first;

  String get _groupLabel => widget.parentGroup.label.toLowerCase();

  bool get _isRepair => _groupLabel.contains('repair');
  bool get _isHome => _groupLabel.contains('home');
  bool get _isCare =>
      _groupLabel.contains('care') || Task.isCareServiceCategory(_effectiveCategoryId);
  bool get _isFreelancer => Task.isFreelancerCategory(_effectiveCategoryId);
  bool get _isPhotography => Task.isPhotographyCategory(_effectiveCategoryId);
  bool get _isDrawing => Task.isDrawingCategory(_effectiveCategoryId);
  bool get _isProfessional =>
      _groupLabel.contains('professional') ||
      _isFreelancer ||
      Task.isProfessionalOnSiteCategory(_effectiveCategoryId);
  bool get _isShopping => _groupLabel.contains('shopping') || _groupLabel.contains('grocery');

  PhotographyBookingDetails get _photoBookingDetails {
    final pkg = PhotographyCatalog.packageById(_photoPackageId);
    final units = _photoUnits.clamp(pkg.minUnits, pkg.maxUnits);
    final pkgPrice = pkg.computePrice(units);
    final addonsPrice = PhotographyCatalog.addonsTotal(_selectedPhotoAddons);
    return PhotographyBookingDetails(
      packageId: pkg.id,
      packageName: pkg.name,
      units: units,
      unitSummary: pkg.unitSummary(units),
      packagePrice: pkgPrice,
      addonIds: _selectedPhotoAddons.toList(),
      addonsPrice: addonsPrice,
      deliverables: pkg.deliverables,
      turnaround: _selectedPhotoAddons.contains('express_24h')
          ? '24 hours (Express)'
          : pkg.turnaround,
      revisions: pkg.revisions,
      twoStageEscrow: (pkgPrice + addonsPrice) >= 2000,
    );
  }

  FreelancerPricingConfig? get _freelancerConfig =>
      _isFreelancer ? Task.freelancerPricingConfigFor(_effectiveCategoryId) : null;

  FreelancerPriceQuote? get _freelancerQuote => !_isFreelancer
      ? null
      : Task.calculateFreelancerQuote(
          _effectiveCategoryId,
          mode: _freelancerPricingMode,
          tierId: _freelancerTierId,
          units: _freelancerUnits,
          hourlyRate: _freelancerHourlyRate,
          hours: _freelancerHours,
        );

  CategoryBudgetSuggestion get _budgetSuggestion => Task.getBudgetSuggestion(
        _effectiveCategoryId,
        areaText: _isFreelancer ? null : (widget.area ?? widget.address),
        freelancerMode: _isFreelancer ? _freelancerPricingMode : null,
        tierId: _freelancerTierId,
        units: _freelancerUnits,
        hourlyRate: _freelancerHourlyRate,
        hours: _freelancerHours,
        title: _titleCtrl.text,
        description: _instructionsCtrl.text,
      );

  Color get _primaryColor {
    if (_isRepair) return const Color(0xFF0284C7);
    if (_isHome) return const Color(0xFF059669);
    if (_isCare) return CareServiceCatalog.infoFor(_effectiveCategoryId).accentColor;
    if (_isProfessional) return const Color(0xFF1D4ED8);
    if (_isShopping) return const Color(0xFF7C3AED);
    return const Color(0xFF4338CA); // Other
  }

  List<Color> get _heroGradient {
    if (_isRepair) {
      return const [Color(0xFF0284C7), Color(0xFF2563EB)];
    } else if (_isHome) {
      return const [Color(0xFF059669), Color(0xFF10B981)];
    } else if (_isCare) {
      final accent = CareServiceCatalog.infoFor(_effectiveCategoryId).accentColor;
      return [
        accent.withValues(alpha: 0.88),
        accent.withValues(alpha: 0.68),
      ];
    } else if (_isProfessional) {
      return const [Color(0xFF1D4ED8), Color(0xFF4F46E5)];
    } else if (_isShopping) {
      return const [Color(0xFF6D28D9), Color(0xFF8B5CF6)];
    } else {
      // Other
      return const [Color(0xFF4338CA), Color(0xFF6366F1)];
    }
  }

  String get _heroIllustration {
    if (_isRepair) return 'assets/images/cat_3d_repair.png';
    if (_isHome) return 'assets/images/cat_3d_home.png';
    if (_isCare) return 'assets/images/cat_3d_care.png';
    if (_isProfessional) return 'assets/images/cat_3d_professional.png';
    if (_isShopping) return 'assets/images/cat_3d_shopping.png';
    return 'assets/images/cat_3d_other_skyline.png';
  }

  IconData get _breadcrumbIcon {
    if (_isRepair) return Icons.build_rounded;
    if (_isHome) return Icons.home_rounded;
    if (_isCare) return Icons.favorite_rounded;
    if (_isProfessional) return Icons.work_rounded;
    if (_isShopping) return Icons.shopping_bag_rounded;
    return Icons.assignment_rounded;
  }

  String get _breadcrumbText {
    if (_isFreelancer) {
      return 'Workmate4u › Professional › Freelancer';
    }
    if (widget.subCategory != null) {
      return 'Workmate4u › ${widget.parentGroup.label} › ${widget.subCategory!.label}';
    }
    return 'Workmate4u › ${widget.parentGroup.label}';
  }

  String get _heroTitle {
    if (_isFreelancer) {
      return widget.subCategory?.label ?? 'Freelancer Task';
    }
    if (widget.subCategory != null) {
      return '${widget.subCategory!.label} Task';
    }
    if (widget.parentGroup.label == 'Other') {
      return 'Other Service Task';
    }
    return '${widget.parentGroup.label} Task';
  }

  String get _heroSubtitle {
    if (_isDrawing) {
      return _drawingConfig.isLiveEvent
          ? 'Live Event Booking • Solo Artist • Transparent Quotation'
          : 'Commissioned Artwork • Transparent Itemised Estimate';
    }
    if (_isFreelancer) {
      return 'Remote • Verified Freelancers • Pay After Approval';
    } else if (_isCare) {
      return 'Confirm your task details, set your budget and post it to get a caregiver.';
    } else if (widget.parentGroup.label == 'Other') {
      return 'Post a custom task or a service not listed in other categories.';
    } else if (_isShopping) {
      return 'Confirm your shopping details, set your budget and post it to get a helper.';
    }
    return 'Confirm your task details, set your budget and post it to get a helper.';
  }

  String get _titleHint {
    switch (Task.normalizeCategoryKey(_effectiveCategoryId)) {
      case 'graphic_design':
        return 'e.g., Logo design for cafe, Instagram poster pack';
      case 'web_app_tech':
        return 'e.g., Build 5 page website, Fix checkout bug';
      case 'video_audio_editing':
        return 'e.g., Edit 3 Instagram reels, Podcast audio cleanup';
      case 'photography':
        return 'e.g., Birthday event photography, Product shoot';
      case 'drawing':
        return 'e.g., Pencil portrait sketch, Wall doodle artwork';
      case 'event_help':
        return 'e.g., Birthday party setup & coordination';
      case 'child_care':
        return 'e.g., Evening babysitter for 4-year-old';
      case 'elder_care':
        return 'e.g., Daytime elder companion & care support';
      case 'pet_care':
        return 'e.g., Dog walking, Pet sitting for weekend';
    }
    if (_isRepair) {
      return 'e.g., Fix leaking tap, Repair door lock';
    } else if (_isHome) {
      return 'e.g., House cleaning, Home painting, Furniture assembly';
    } else if (_isCare) {
      return 'e.g., Elder care, Child care, Pet care support';
    } else if (_isProfessional) {
      return 'e.g., Event photography, Portrait sketch, Event coordination';
    } else if (_isShopping) {
      return 'e.g., Buy groceries, Electronics pickup, Shopping';
    }
    return 'e.g., Custom errand or local assistance';
  }

  String get _instructionsHint {
    if (_isFreelancer) {
      return 'Project scope, deliverables, style references, tools & deadline...';
    }
    switch (Task.normalizeCategoryKey(_effectiveCategoryId)) {
      case 'photography':
      case 'drawing':
      case 'event_help':
        return 'Task requirements, preferred timing, materials & special notes...';
      case 'child_care':
      case 'elder_care':
      case 'pet_care':
        return 'Care requirements, duration, preferences & special instructions...';
    }
    if (_isRepair) {
      return 'Items to repair, issue details, preferred time, etc...';
    } else if (_isHome) {
      return 'Items to complete, area/room details, preferred time, etc...';
    } else if (_isCare) {
      return 'Care requirements, duration, special instructions...';
    } else if (_isShopping) {
      return 'Items to buy, preferred store, special instructions...';
    }
    return 'Task details, preferred timing, and any special instructions...';
  }

  CareServiceQuote? get _careQuote {
    if (!_isCare) return null;
    final baseNoArea =
        Task.getBudgetSuggestion(_effectiveCategoryId).suggestedBudget;
    final mult = baseNoArea > 0
        ? (_budgetSuggestion.suggestedBudget / baseNoArea)
        : 1.0;
    return CareServiceCatalog.calculateQuote(
      categoryId: _effectiveCategoryId,
      childConfig: _childCareConfig,
      elderConfig: _elderCareConfig,
      petConfig: _petCareConfig,
      areaMultiplier: mult,
    );
  }

  double get _currentOffer {
    if (_isDrawing) {
      return _drawingQuote.totalPayable;
    }
    if (_isPhotography) {
      return _photoBookingDetails.totalBudget;
    }
    if (_isCare && _careQuote != null) {
      return _careQuote!.totalOffer;
    }
    if (_isFreelancer && _freelancerQuote != null) {
      return _freelancerQuote!.suggestedBudget;
    }
    return _budgetSuggestion.suggestedBudget;
  }

  DrawingQuoteBreakdown get _drawingQuote =>
      DrawingCommissionCatalog.calculateQuote(_drawingConfig);

  double get _platformFee =>
      Task.posterPlatformFeeForCategory(_effectiveCategoryId);

  double get _totalToPay => _currentOffer + _platformFee;

  void _onFreelancerDetailsChanged() {
    if (!mounted || !_isFreelancer) return;
    final det = Task.suggestFreelancerFromDetails(
      _effectiveCategoryId,
      title: _titleCtrl.text,
      description: _instructionsCtrl.text,
    );
    setState(() {
      _freelancerDetailsReason = det.reason;
      if (!_freelancerManualScope && det.hasDetailsMatch) {
        _freelancerPricingMode = det.mode;
        _freelancerTierId = det.tierId;
        if (det.units != null) _freelancerUnits = det.units!;
        _freelancerHours = det.hours;
        _freelancerHourlyRate = det.hourlyRate;
      }
    });
  }

  @override
  void initState() {
    super.initState();
    final today = DateTime.now();
    _childCareConfig = ChildCareConfig(startDate: today);
    _elderCareConfig = ElderCareConfig(startDate: today);
    _petCareConfig = PetCareConfig(startDate: today);
    _drawingConfig = DrawingArtworkConfig(
      eventDate: today.add(const Duration(days: 7)),
      deliveryAddress: widget.address,
      venueAddress: widget.address,
    );
    _drawingDeliveryAddrCtrl.text = widget.address;
    _drawingVenueCtrl.text = widget.address;

    _titleCtrl = TextEditingController(
      text: (widget.initialTitle != null && widget.initialTitle!.trim().isNotEmpty)
          ? widget.initialTitle!.trim()
          : '',
    );

    if (_isFreelancer) {
      final det = Task.suggestFreelancerFromDetails(
        _effectiveCategoryId,
        title: _titleCtrl.text,
        description: _instructionsCtrl.text,
      );
      _freelancerPricingMode = det.mode;
      _freelancerTierId = det.tierId;
      final cfg = _freelancerConfig;
      _freelancerUnits = det.units ?? (cfg?.tiers.first.defaultUnits ?? 1);
      _freelancerHours = det.hours;
      _freelancerHourlyRate = det.hourlyRate;
      _freelancerDetailsReason = det.reason;
      final defaultFormats = _freelancerDeliverableOptions;
      if (defaultFormats.isNotEmpty) {
        _selectedDeliverableFormats.add(defaultFormats.first);
      }
      _titleCtrl.addListener(_onFreelancerDetailsChanged);
      _instructionsCtrl.addListener(_onFreelancerDetailsChanged);
    }
  }

  List<String> get _freelancerDeliverableOptions {
    switch (Task.normalizeCategoryKey(_effectiveCategoryId)) {
      case 'video_audio_editing':
        return const ['MP4 / MOV', 'WAV / MP3', '4K Export', 'Project File'];
      case 'web_app_tech':
        return const ['GitHub Repo', 'Live URL', 'Figma / Docs', 'Source Zip'];
      case 'graphic_design':
      default:
        return const ['PNG / JPG', 'PDF', 'SVG / Vector', 'Source File'];
    }
  }

  @override
  void dispose() {
    if (_isFreelancer) {
      _titleCtrl.removeListener(_onFreelancerDetailsChanged);
      _instructionsCtrl.removeListener(_onFreelancerDetailsChanged);
    }
    _titleCtrl.dispose();
    _instructionsCtrl.dispose();
    _referenceLinkCtrl.dispose();
    _drawingPinCtrl.dispose();
    _drawingRecipientCtrl.dispose();
    _drawingPhoneCtrl.dispose();
    _drawingDeliveryAddrCtrl.dispose();
    _drawingVenueCtrl.dispose();
    super.dispose();
  }

  Future<void> _onPostTask() async {
    if (!(_formKey.currentState?.validate() ?? false)) return;

    if (_isDrawing) {
      if (!_drawingConfig.isLiveEvent) {
        if (_drawingConfig.referencePhotos.isEmpty &&
            !_drawingConfig.noReferenceNeeded) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text(
                'Please upload at least one reference photo for your portrait / artwork commission (or select conceptual art).',
              ),
              backgroundColor: Color(0xFFDC2626),
            ),
          );
          return;
        }
        if (_drawingConfig.deliveryMethodId != 'studio_pickup') {
          if (_drawingPinCtrl.text.trim().length != 6) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(
                content: Text('Please enter a valid 6-digit delivery PIN code.'),
                backgroundColor: Color(0xFFDC2626),
              ),
            );
            return;
          }
          if (_drawingDeliveryAddrCtrl.text.trim().isEmpty ||
              _drawingRecipientCtrl.text.trim().isEmpty ||
              _drawingPhoneCtrl.text.trim().length < 10) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(
                content: Text(
                  'Please enter recipient name, 10-digit contact number & delivery address.',
                ),
                backgroundColor: Color(0xFFDC2626),
              ),
            );
            return;
          }
        }
      } else {
        if (_drawingVenueCtrl.text.trim().isEmpty) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Please enter the live event venue address.'),
              backgroundColor: Color(0xFFDC2626),
            ),
          );
          return;
        }
      }
    }

    final catId = _effectiveCategoryId;
    final quote = _freelancerQuote;
    final careQuote = _careQuote;
    final drawingQuote = _isDrawing ? _drawingQuote : null;
    final rawTitle = _titleCtrl.text.trim();
    final title = rawTitle.isNotEmpty
        ? rawTitle
        : (_isDrawing && drawingQuote != null
            ? '${_drawingConfig.isLiveEvent ? "Live Event Art" : "Artwork"} — ${drawingQuote.serviceSummary}'
            : (_isFreelancer && quote != null
                ? '${widget.subCategory?.label ?? 'Freelancer'} — ${quote.scopeSummary}'
                : (_isCare && careQuote != null
                    ? '${widget.subCategory?.label ?? 'Care Service'} — ${careQuote.basisLabel}'
                    : (widget.subCategory?.label ?? widget.parentGroup.label))));
    final instructions = _instructionsCtrl.text.trim();
    final baseDesc = instructions.isNotEmpty
        ? instructions
        : (_isDrawing && drawingQuote != null
            ? drawingQuote.serviceSummary
            : '${widget.subCategory?.label ?? widget.parentGroup.label} task');
    final photoDetails = _isPhotography ? _photoBookingDetails : null;
    final refLink = _referenceLinkCtrl.text.trim();
    final fullDescription = (_isDrawing && drawingQuote != null)
        ? [
            baseDesc,
            '• Service: ${drawingQuote.serviceSummary}',
            if (drawingQuote.detailBreakdownNote != null)
              '• Scope: ${drawingQuote.detailBreakdownNote}',
            '• Completion: ${drawingQuote.completionEstimateWorkingDays}',
            '• Delivery: ${drawingQuote.deliveryEstimateTime}',
            if (!_drawingConfig.isLiveEvent &&
                _drawingConfig.deliveryMethodId != 'studio_pickup')
              '• Dispatch To: ${_drawingRecipientCtrl.text.trim()}, ${_drawingDeliveryAddrCtrl.text.trim()} (PIN: ${_drawingPinCtrl.text.trim()}, Ph: ${_drawingPhoneCtrl.text.trim()})',
            if (_drawingConfig.isLiveEvent)
              '• Venue: ${_drawingVenueCtrl.text.trim()} (${_drawingConfig.isOutdoorVenue ? "Outdoor" : "Indoor"}, ${_drawingConfig.expectedGuests} guests)',
            '• 50% Advance: ₹${drawingQuote.advance50Amount.toInt()} · 50% Balance: ₹${drawingQuote.balance50Amount.toInt()}',
            drawingQuote.encodeTag(_drawingConfig),
          ].join('\n')
        : (_isPhotography && photoDetails != null)
        ? [
            baseDesc,
            '• Shoot Package: ${photoDetails.packageName} (${photoDetails.unitSummary})',
            '• Deliverables: ${photoDetails.deliverables}',
            '• Turnaround: ${photoDetails.turnaround} · ${photoDetails.revisions}',
            if (photoDetails.addonNames.isNotEmpty)
              '• Add-Ons: ${photoDetails.addonNames.join(', ')} (+₹${photoDetails.addonsPrice.toInt()})',
            if (photoDetails.twoStageEscrow)
              '• Escrow Protection: 50% released on Shoot OTP · 50% on Gallery Delivery',
            photoDetails.encodeTag(),
          ].join('\n')
        : (_isCare && careQuote != null)
            ? [
                baseDesc,
                ...careQuote.summaryLines,
              ].join('\n')
            : (_isFreelancer && quote != null)
            ? [
                baseDesc,
                '• Pricing Scope: ${quote.scopeSummary}',
                if (_selectedDeliverableFormats.isNotEmpty)
                  '• Deliverable Format: ${_selectedDeliverableFormats.join(', ')}',
                '• Timeline: $_freelancerTimeline · Max Revisions: $_freelancerMaxRevisions',
                if (refLink.isNotEmpty) '• Reference Link: $refLink',
              ].join('\n')
            : baseDesc;

    final banned = TaskValidation.checkBannedContent(title, fullDescription);
    if (banned != null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(banned),
          backgroundColor: const Color(0xFFEF4444),
          duration: const Duration(seconds: 4),
        ),
      );
      return;
    }

    final auth = context.read<AuthProvider>();
    if (!auth.isPosterMode) {
      final switched = await showProfileModeSwitchDialog(
        context,
        targetMode: 'poster',
        title: 'Switch to Poster Profile',
        message: 'Posting tasks requires a Poster profile. Would you like to switch to Poster mode to post this task?',
        actionLabel: 'Switch to Poster & Continue',
      );
      if (!switched || !mounted) return;
    }

    if (!(auth.user?.isKycVerified ?? false)) {
      showKycRequiredDialog(context, primaryColor: _primaryColor);
      return;
    }

    if (_isShopping || Task.isGroceryOrShoppingCategory(catId)) {
      await Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => PartnerStoreOrderScreen(
            category: Task.normalizeCategoryKey(catId) == 'shopping'
                ? 'shopping'
                : 'grocery',
            initialDropAddress: widget.address,
            initialDropLat: widget.location?.latitude,
            initialDropLng: widget.location?.longitude,
          ),
        ),
      );
      return;
    }

    final budget = _currentOffer;
    if (!await ensureSufficientWalletBalance(context, taskValue: budget)) {
      return;
    }
    if (!mounted) return;

    final total = _totalToPay;
    final taskData = <String, dynamic>{
      'title': title,
      'description': fullDescription,
      'category': catId,
      'price': budget,
      'budget': budget,
      'service_charge': 0.0,
      'serviceCharge': 0.0,
      'location': _isFreelancer
          ? {
              'lat': null,
              'lng': null,
              'address': 'Remote / Online',
            }
          : {
              'lat': widget.location?.latitude,
              'lng': widget.location?.longitude,
              'address': widget.address,
            },
      if (_isFreelancer) ...{
        'is_remote': true,
        'pricing_model': _freelancerPricingMode,
        'pricing_scope': quote?.scopeSummary,
        'max_revisions': _freelancerMaxRevisions,
        'maxRevisions': _freelancerMaxRevisions,
        'timeline': _freelancerTimeline,
        if (_selectedDeliverableFormats.isNotEmpty)
          'deliverable_formats': _selectedDeliverableFormats.toList(),
        if (_referenceLinkCtrl.text.trim().isNotEmpty)
          'reference_link': _referenceLinkCtrl.text.trim(),
        if (_freelancerPricingMode == 'hourly') ...{
          'hourly_rate': _freelancerHourlyRate,
          'estimated_hours': _freelancerHours,
        } else ...{
          'pricing_tier': quote?.tier?.id,
          if (quote?.units != null) 'unit_count': quote!.units,
        },
        if (quote != null) 'separate_costs': quote.separateCostsTitle,
      },
      if (_isPhotography && photoDetails != null) ...{
        'is_two_stage_escrow': photoDetails.twoStageEscrow,
        'pricing_tier': photoDetails.packageId,
        'unit_count': photoDetails.units,
      },
      if (_isCare && careQuote != null) ...{
        'care_details': CareServiceCatalog.buildCareDetailsPayload(
          categoryId: _effectiveCategoryId,
          childConfig: _childCareConfig,
          elderConfig: _elderCareConfig,
          petConfig: _petCareConfig,
          quote: careQuote,
        ),
        'pricing_tier': careQuote.basisLabel,
        if ((_effectiveCategoryId == 'child_care' &&
                _childCareConfig.overnightCare) ||
            (_effectiveCategoryId == 'elder_care' &&
                _elderCareConfig.serviceDuration == '24-Hr Shift'))
          'is_two_stage_escrow': true,
      },
      if (_isDrawing && drawingQuote != null) ...{
        'commission_type': _drawingConfig.serviceCategory.name,
        'pricing_tier': _drawingConfig.packageId,
        'advance_amount': drawingQuote.advance50Amount,
        'balance_amount': drawingQuote.balance50Amount,
        'completion_working_days': drawingQuote.completionEstimateWorkingDays,
      },
      if (Task.isRepairCategory(catId)) ...{
        'separate_costs': 'Materials & spare parts required for service (paid separately by poster)',
      },
    };

    setState(() => _submitting = true);

    final postedOk = await CategoryTaskPostingDialog.show(
      context: context,
      parentGroup: widget.parentGroup,
      subCategory: widget.subCategory,
      category: catId,
      budget: total,
      address: _isFreelancer ? null : widget.address,
      customTitle: title,
      onPostTask: () => context.read<TaskProvider>().postTask(taskData),
      onTrackInMyTasks: () {
        if (mounted) context.go('/my-tasks');
      },
      onBackToHome: () {
        if (mounted) context.go('/home');
      },
    );

    if (!mounted) return;
    setState(() => _submitting = false);

    if (postedOk == true) {
      if (mounted) context.go('/my-tasks');
    } else {
      final err = context.read<TaskProvider>().error;
      if (err != null && err.isNotEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(err)),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final offer = _currentOffer;
    final fee = _platformFee;
    final total = _totalToPay;

    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      appBar: AppBar(
        backgroundColor: Colors.white,
        elevation: 0,
        scrolledUnderElevation: 0,
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(1),
          child: Container(height: 1, color: const Color(0xFFE2E8F0)),
        ),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_rounded, color: Color(0xFF0F172A)),
          onPressed: () => Navigator.of(context).pop(),
        ),
        title: Text(
          _isFreelancer
              ? (widget.subCategory?.label ?? _heroTitle)
              : (widget.isStepTwo ? 'Pricing' : 'Price Breakdown'),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(
            color: Color(0xFF0F172A),
            fontSize: 18,
            fontWeight: FontWeight.w700,
            letterSpacing: -0.2,
          ),
        ),
        actions: [
          if (_isFreelancer)
            Padding(
              padding: const EdgeInsets.only(right: 14),
              child: Center(
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: const Color(0xFF10B981),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: const Text(
                    'Remote',
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                      color: Colors.white,
                    ),
                  ),
                ),
              ),
            )
          else if (widget.isStepTwo)
            Padding(
              padding: const EdgeInsets.only(right: 14),
              child: Center(
                child: Text(
                  'Step 2 of 2',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: Colors.grey.shade600,
                  ),
                ),
              ),
            ),
        ],
        systemOverlayStyle: SystemUiOverlayStyle.dark,
      ),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: SingleChildScrollView(
                padding: _isFreelancer
                    ? const EdgeInsets.fromLTRB(12, 8, 12, 12)
                    : const EdgeInsets.fromLTRB(16, 12, 16, 24),
                child: Form(
                  key: _formKey,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      // 1. Hero Card with Gradient, 3D Graphic, Pill, and Title
                      _buildHeroCard(),
                      SizedBox(height: _isFreelancer ? 9 : 14),

                      if (_isFreelancer) ...[
                        _buildFreelancerPricingCard(),
                        const SizedBox(height: 9),
                      ],

                      if (_isPhotography) ...[
                        PhotographyConfigurator(
                          selectedPackageId: _photoPackageId,
                          units: _photoUnits,
                          selectedAddonIds: _selectedPhotoAddons,
                          onPackageChanged: (pkgId) {
                            final pkg = PhotographyCatalog.packageById(pkgId);
                            setState(() {
                              _photoPackageId = pkgId;
                              _photoUnits = pkg.defaultUnits;
                            });
                          },
                          onUnitsChanged: (u) => setState(() => _photoUnits = u),
                          onAddonToggled: (addonId) => setState(() {
                            if (!_selectedPhotoAddons.remove(addonId)) {
                              _selectedPhotoAddons.add(addonId);
                            }
                          }),
                        ),
                        const SizedBox(height: 14),
                      ],

                      if (_isDrawing) ...[
                        DrawingArtworkConfigurator(
                          config: _drawingConfig,
                          quote: _drawingQuote,
                          onChanged: (next) =>
                              setState(() => _drawingConfig = next),
                          descriptionController: _instructionsCtrl,
                          deliveryAddressController: _drawingDeliveryAddrCtrl,
                          pinController: _drawingPinCtrl,
                          recipientController: _drawingRecipientCtrl,
                          phoneController: _drawingPhoneCtrl,
                          venueController: _drawingVenueCtrl,
                        ),
                        const SizedBox(height: 14),
                      ],

                      if (_isCare) ...[
                        CareServiceConfigurator(
                          activeCategoryId: _effectiveCategoryId,
                          childConfig: _childCareConfig,
                          elderConfig: _elderCareConfig,
                          petConfig: _petCareConfig,
                          onCategorySelected: (id) =>
                              setState(() => _careSubCategoryOverride = id),
                          onChildConfigChanged: (cfg) =>
                              setState(() => _childCareConfig = cfg),
                          onElderConfigChanged: (cfg) =>
                              setState(() => _elderCareConfig = cfg),
                          onPetConfigChanged: (cfg) =>
                              setState(() => _petCareConfig = cfg),
                        ),
                        const SizedBox(height: 14),
                      ],

                      // 2. Task Details / Freelancer Project Brief Card
                      if (_isFreelancer)
                        _buildFreelancerBriefCard()
                      else if (!_isCare && !_isDrawing)
                        _buildTaskDetailsCard(),
                      if (!_isCare && !_isDrawing)
                        SizedBox(height: _isFreelancer ? 9 : 14),

                      // 3. Price Breakdown Card
                      _buildPriceBreakdownCard(offer, fee, total),
                      if (!_isFreelancer && !_isCare) ...[
                        const SizedBox(height: 14),

                        // 4. Trust / Safety Strip
                        _buildTrustStrip(),
                      ],
                      const SizedBox(height: 8),
                    ],
                  ),
                ),
              ),
            ),

            // 6. Bottom Sticky Post Task Button
            _buildBottomBar(total),
          ],
        ),
      ),
    );
  }

  Widget _buildStepperButton({
    Key? key,
    required IconData icon,
    required bool enabled,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      key: key,
      onTap: enabled ? onTap : null,
      child: Container(
        width: 28,
        height: 28,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: enabled ? Colors.white : const Color(0xFFF1F5F9),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: enabled ? const Color(0xFFCBD5E1) : const Color(0xFFE2E8F0),
          ),
        ),
        child: Icon(
          icon,
          size: 16,
          color: enabled ? const Color(0xFF102A56) : const Color(0xFFCBD5E1),
        ),
      ),
    );
  }

  Widget _buildFreelancerPricingCard() {
    final cfg = _freelancerConfig;
    final quote = _freelancerQuote;
    if (cfg == null || quote == null) return const SizedBox.shrink();

    final isHourly = _freelancerPricingMode == 'hourly';
    final tier = cfg.tierById(_freelancerTierId);

    void updateQuoteAndSync(VoidCallback mutate) {
      setState(() {
        _freelancerManualScope = true;
        mutate();
      });
    }

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(11),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFE5EDF7), width: 1.2),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFF102A56).withValues(alpha: 0.03),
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
                width: 28,
                height: 28,
                decoration: BoxDecoration(
                  color: const Color(0xFFEAF2FF),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: const Icon(
                  Icons.account_balance_wallet_outlined,
                  color: Color(0xFF2563EB),
                  size: 16,
                ),
              ),
              const SizedBox(width: 8),
              const Expanded(
                child: Text(
                  'Pricing Model',
                  style: TextStyle(
                    fontWeight: FontWeight.w800,
                    fontSize: 14,
                    color: Color(0xFF0F172A),
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: const Color(0xFFEAF2FF),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  isHourly
                      ? '₹${_freelancerHourlyRate.toInt()}/hr'
                      : 'Suggested ₹${quote.suggestedBudget.toInt()}',
                  style: const TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 10.5,
                    color: Color(0xFF2563EB),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),

          Container(
            padding: const EdgeInsets.all(4),
            decoration: BoxDecoration(
              color: const Color(0xFFF1F5F9),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(
              children: [
                Expanded(
                  child: GestureDetector(
                    key: const Key('freelancer_mode_package'),
                    onTap: () {
                      if (_freelancerPricingMode != 'package') {
                        updateQuoteAndSync(() => _freelancerPricingMode = 'package');
                      }
                    },
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 160),
                      padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 6),
                      decoration: BoxDecoration(
                        color: !isHourly ? Colors.white : Colors.transparent,
                        borderRadius: BorderRadius.circular(9),
                        boxShadow: !isHourly
                            ? [
                                BoxShadow(
                                  color: Colors.black.withValues(alpha: 0.06),
                                  blurRadius: 4,
                                  offset: const Offset(0, 1),
                                ),
                              ]
                            : null,
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(
                            Icons.layers_outlined,
                            size: 15,
                            color: !isHourly ? const Color(0xFF2563EB) : const Color(0xFF64748B),
                          ),
                          const SizedBox(width: 5),
                          Flexible(
                            child: Text(
                              'Per Project',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: !isHourly ? FontWeight.w700 : FontWeight.w600,
                                color: !isHourly ? const Color(0xFF102A56) : const Color(0xFF64748B),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                Expanded(
                  child: GestureDetector(
                    key: const Key('freelancer_mode_hourly'),
                    onTap: () {
                      if (_freelancerPricingMode != 'hourly') {
                        updateQuoteAndSync(() => _freelancerPricingMode = 'hourly');
                      }
                    },
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 160),
                      padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 6),
                      decoration: BoxDecoration(
                        color: isHourly ? Colors.white : Colors.transparent,
                        borderRadius: BorderRadius.circular(9),
                        boxShadow: isHourly
                            ? [
                                BoxShadow(
                                  color: Colors.black.withValues(alpha: 0.06),
                                  blurRadius: 4,
                                  offset: const Offset(0, 1),
                                ),
                              ]
                            : null,
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(
                            Icons.schedule_rounded,
                            size: 15,
                            color: isHourly ? const Color(0xFF2563EB) : const Color(0xFF64748B),
                          ),
                          const SizedBox(width: 5),
                          Flexible(
                            child: Text(
                              'Hourly Rate',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: isHourly ? FontWeight.w700 : FontWeight.w600,
                                color: isHourly ? const Color(0xFF102A56) : const Color(0xFF64748B),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),

          if (!isHourly) ...[
            LayoutBuilder(
              builder: (context, constraints) {
                final cardWidth = (constraints.maxWidth - 8) / 2;
                return Wrap(
                  spacing: 8,
                  runSpacing: 7,
                  children: cfg.tiers.map((t) {
                    final selectedTier = t.id == tier.id;
                    return GestureDetector(
                      onTap: () {
                        if (t.id != _freelancerTierId) {
                          updateQuoteAndSync(() {
                            _freelancerTierId = t.id;
                            _freelancerUnits = t.defaultUnits;
                          });
                        }
                      },
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 150),
                        width: cardWidth,
                        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 7),
                        decoration: BoxDecoration(
                          color: selectedTier ? const Color(0xFFEFF6FF) : Colors.white,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: selectedTier ? const Color(0xFF2563EB) : const Color(0xFFE2E8F0),
                            width: selectedTier ? 1.5 : 1.0,
                          ),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    t.label,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: selectedTier ? FontWeight.w800 : FontWeight.w700,
                                      color: const Color(0xFF0F172A),
                                    ),
                                  ),
                                ),
                                if (t.tierLevel.toLowerCase() == 'quick') ...[
                                  const SizedBox(width: 4),
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
                                    decoration: BoxDecoration(
                                      color: const Color(0xFF10B981),
                                      borderRadius: BorderRadius.circular(6),
                                    ),
                                    child: Text(
                                      t.tierLevel,
                                      style: const TextStyle(
                                        fontSize: 9,
                                        fontWeight: FontWeight.w700,
                                        color: Colors.white,
                                      ),
                                    ),
                                  ),
                                ],
                              ],
                            ),
                            const SizedBox(height: 3),
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    t.benchmarkRange.isNotEmpty
                                        ? t.benchmarkRange
                                        : '₹${t.baseSuggested.toInt()}',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w700,
                                      color: selectedTier
                                          ? const Color(0xFF1D4ED8)
                                          : const Color(0xFF334155),
                                    ),
                                  ),
                                ),
                                if (selectedTier)
                                  const Icon(
                                    Icons.check_circle_rounded,
                                    size: 14,
                                    color: Color(0xFF2563EB),
                                  ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    );
                  }).toList(),
                );
              },
            ),
            const SizedBox(height: 8),
            if (tier.usesUnits) ...[
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                decoration: BoxDecoration(
                  color: const Color(0xFFF8FAFC),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: const Color(0xFFE2E8F0)),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Number of ${tier.unitPlural}',
                        style: const TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                          color: Color(0xFF102A56),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        _buildStepperButton(
                          key: const Key('freelancer_unit_dec'),
                          icon: Icons.remove_rounded,
                          enabled: _freelancerUnits > tier.minUnits,
                          onTap: () => updateQuoteAndSync(() => _freelancerUnits--),
                        ),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                          child: Text(
                            '$_freelancerUnits',
                            style: const TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w800,
                              color: Color(0xFF102A56),
                            ),
                          ),
                        ),
                        _buildStepperButton(
                          key: const Key('freelancer_unit_inc'),
                          icon: Icons.add_rounded,
                          enabled: _freelancerUnits < tier.maxUnits,
                          onTap: () => updateQuoteAndSync(() => _freelancerUnits++),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ] else ...[
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                decoration: BoxDecoration(
                  color: const Color(0xFFF8FAFC),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: const Color(0xFFE2E8F0)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      tier.summaryHint,
                      style: const TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: Color(0xFF334155),
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      '${tier.revisionsIncluded} free revisions included · Source files delivered before payout',
                      style: const TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w500,
                        color: Color(0xFF64748B),
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      'Package price: ₹${quote.suggestedBudget.toInt()}${tier.benchmarkRange.isNotEmpty ? ' (Range ${tier.benchmarkRange})' : ''}',
                      style: const TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: Color(0xFF2563EB),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ] else ...[
            Row(
              children: [
                Expanded(
                  child: Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: const Color(0xFFF8FAFC),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: const Color(0xFFE2E8F0)),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Hourly Rate',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: Color(0xFF52627A),
                          ),
                        ),
                        const SizedBox(height: 6),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            _buildStepperButton(
                              key: const Key('freelancer_rate_dec'),
                              icon: Icons.remove_rounded,
                              enabled: _freelancerHourlyRate - 50 >= cfg.minHourlyRate,
                              onTap: () => updateQuoteAndSync(
                                () => _freelancerHourlyRate = (_freelancerHourlyRate - 50)
                                    .clamp(cfg.minHourlyRate, cfg.maxHourlyRate),
                              ),
                            ),
                            Flexible(
                              child: Text(
                                '₹${_freelancerHourlyRate.toInt()}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w800,
                                  color: Color(0xFF102A56),
                                ),
                              ),
                            ),
                            _buildStepperButton(
                              key: const Key('freelancer_rate_inc'),
                              icon: Icons.add_rounded,
                              enabled: _freelancerHourlyRate + 50 <= cfg.maxHourlyRate,
                              onTap: () => updateQuoteAndSync(
                                () => _freelancerHourlyRate = (_freelancerHourlyRate + 50)
                                    .clamp(cfg.minHourlyRate, cfg.maxHourlyRate),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        Text(
                          'Range ₹${cfg.minHourlyRate.toInt()}–₹${cfg.maxHourlyRate.toInt()}/hr',
                          style: const TextStyle(fontSize: 10, color: Color(0xFF64748B)),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: const Color(0xFFF8FAFC),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: const Color(0xFFE2E8F0)),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Estimated Hours',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: Color(0xFF52627A),
                          ),
                        ),
                        const SizedBox(height: 6),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            _buildStepperButton(
                              key: const Key('freelancer_hours_dec'),
                              icon: Icons.remove_rounded,
                              enabled: _freelancerHours > cfg.minHours,
                              onTap: () => updateQuoteAndSync(() => _freelancerHours--),
                            ),
                            Flexible(
                              child: Text(
                                '$_freelancerHours ${_freelancerHours == 1 ? 'hr' : 'hrs'}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w800,
                                  color: Color(0xFF102A56),
                                ),
                              ),
                            ),
                            _buildStepperButton(
                              key: const Key('freelancer_hours_inc'),
                              icon: Icons.add_rounded,
                              enabled: _freelancerHours < cfg.maxHours,
                              onTap: () => updateQuoteAndSync(() => _freelancerHours++),
                            ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        Text(
                          'Calc ₹${quote.suggestedBudget.toInt()}',
                          style: const TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.w700,
                            color: Color(0xFF2563EB),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ],
          if (!_freelancerManualScope &&
              (_freelancerDetailsReason ?? '').isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(
              'Auto-matched: $_freelancerDetailsReason',
              style: const TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: Color(0xFF2563EB),
              ),
            ),
          ],

          const SizedBox(height: 10),

          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: const Color(0xFFFFFBEB),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: const Color(0xFFFDE68A)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Icon(Icons.info_outline_rounded, size: 15, color: Color(0xFFB45309)),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        cfg.separateCostsTitle,
                        style: const TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w700,
                          color: Color(0xFF92400E),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 3),
                Text(
                  cfg.separateCostsDescription,
                  style: const TextStyle(
                    fontSize: 10.5,
                    color: Color(0xFF78350F),
                    height: 1.3,
                  ),
                ),
                if (_effectiveCategoryId == 'web_app_tech') ...[
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    children: [
                      GestureDetector(
                        onTap: () => setState(() => _separateChargesClientPaid = true),
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                          decoration: BoxDecoration(
                            color: _separateChargesClientPaid ? const Color(0xFFD97706) : Colors.white,
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: const Color(0xFFF59E0B)),
                          ),
                          child: Text(
                            'I pay Domain/Hosting directly',
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.w700,
                              color: _separateChargesClientPaid ? Colors.white : const Color(0xFF92400E),
                            ),
                          ),
                        ),
                      ),
                      GestureDetector(
                        onTap: () => setState(() => _separateChargesClientPaid = false),
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                          decoration: BoxDecoration(
                            color: !_separateChargesClientPaid ? const Color(0xFFD97706) : Colors.white,
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: const Color(0xFFF59E0B)),
                          ),
                          child: Text(
                            'Already own Domain & Hosting',
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.w700,
                              color: !_separateChargesClientPaid ? Colors.white : const Color(0xFF92400E),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  // ── 1. Hero Card ─────────────────────────────────────────────
  Widget _buildHeroCard() {
    return Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: _heroGradient,
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(22),
        boxShadow: [
          BoxShadow(
            color: _primaryColor.withValues(alpha: 0.28),
            blurRadius: 18,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      clipBehavior: Clip.antiAlias,
      child: Stack(
        children: [
          // Background decorative ambient circles
          Positioned(
            right: -24,
            top: -24,
            child: Container(
              width: 140,
              height: 140,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: Colors.white.withValues(alpha: 0.10),
              ),
            ),
          ),
          Padding(
            padding: _isFreelancer
                ? const EdgeInsets.fromLTRB(14, 11, 12, 11)
                : const EdgeInsets.fromLTRB(18, 18, 14, 18),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                // Left Column: Breadcrumb pill, Title, Subtitle
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (!_isFreelancer) ...[
                        // Breadcrumb Pill
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4.5),
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.22),
                            borderRadius: BorderRadius.circular(20),
                            border: Border.all(
                              color: Colors.white.withValues(alpha: 0.35),
                              width: 0.8,
                            ),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(_breadcrumbIcon, size: 14, color: Colors.white),
                              const SizedBox(width: 5),
                              Flexible(
                                child: Text(
                                  _breadcrumbText,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 10),
                      ],

                      // Title
                      Text(
                        _heroTitle,
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: _isFreelancer ? 17 : 20,
                          fontWeight: FontWeight.w800,
                          letterSpacing: -0.3,
                        ),
                      ),
                      SizedBox(height: _isFreelancer ? 3 : 6),

                      // Subtitle
                      Text(
                        _heroSubtitle,
                        style: TextStyle(
                          color: Colors.white.withValues(alpha: 0.92),
                          fontSize: _isFreelancer ? 11 : 12.5,
                          height: 1.3,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 10),

                // Right Column: 3D Illustration
                SizedBox(
                  width: _isFreelancer ? 56 : 95,
                  height: _isFreelancer ? 56 : 95,
                  child: Image.asset(
                    _heroIllustration,
                    fit: BoxFit.contain,
                    errorBuilder: (_, __, ___) => Icon(
                      _breadcrumbIcon,
                      size: 64,
                      color: Colors.white.withValues(alpha: 0.8),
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

  // ── 2A. Freelancer Project Brief & Requirements Card ─────────
  Widget _buildFreelancerBriefCard() {
    final formats = _freelancerDeliverableOptions;
    const timelines = ['24 Hours', '2 Days', '3–5 Days', '1 Week'];

    return Container(
      padding: const EdgeInsets.all(11),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFE5EDF7), width: 1.2),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFF102A56).withValues(alpha: 0.03),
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
                width: 28,
                height: 28,
                decoration: BoxDecoration(
                  color: const Color(0xFFEAF2FF),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: const Icon(
                  Icons.description_outlined,
                  size: 16,
                  color: Color(0xFF2563EB),
                ),
              ),
              const SizedBox(width: 8),
              const Expanded(
                child: Text(
                  'Project Brief & Requirements',
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w800,
                    color: Color(0xFF0F172A),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 9),

          const Text.rich(
            TextSpan(
              children: [
                TextSpan(text: 'Project Brief '),
                TextSpan(
                  text: '*',
                  style: TextStyle(color: Color(0xFFEF4444), fontWeight: FontWeight.w800),
                ),
              ],
            ),
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              color: Color(0xFF1E293B),
            ),
          ),
          const SizedBox(height: 4),
          TextFormField(
            controller: _instructionsCtrl,
            minLines: 1,
            maxLines: 2,
            style: const TextStyle(fontSize: 13, color: Color(0xFF0F172A)),
            decoration: InputDecoration(
              isDense: true,
              hintText: 'Describe brand name, style, colors & goal...',
              hintStyle: const TextStyle(fontSize: 12, color: Color(0xFF94A3B8)),
              filled: true,
              fillColor: const Color(0xFFF8FAFC),
              contentPadding: const EdgeInsets.symmetric(horizontal: 11, vertical: 9),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(10),
                borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(10),
                borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(10),
                borderSide: const BorderSide(color: Color(0xFF2563EB), width: 1.5),
              ),
            ),
            validator: (v) {
              if (v == null || v.trim().isEmpty) {
                return 'Please describe what you need designed';
              }
              return null;
            },
          ),
          const SizedBox(height: 9),

          const Text(
            'Deliverable Format',
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              color: Color(0xFF1E293B),
            ),
          ),
          const SizedBox(height: 5),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: formats.asMap().entries.map((entry) {
                final idx = entry.key;
                final fmt = entry.value;
                final selected = _selectedDeliverableFormats.contains(fmt);
                return Padding(
                  padding: EdgeInsets.only(right: idx == formats.length - 1 ? 0 : 6),
                  child: GestureDetector(
                    onTap: () {
                      setState(() {
                        if (selected && _selectedDeliverableFormats.length > 1) {
                          _selectedDeliverableFormats.remove(fmt);
                        } else {
                          _selectedDeliverableFormats.add(fmt);
                        }
                      });
                    },
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 140),
                      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4.5),
                      decoration: BoxDecoration(
                        color: selected ? const Color(0xFF2563EB) : const Color(0xFFF8FAFC),
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(
                          color: selected ? const Color(0xFF2563EB) : const Color(0xFFE2E8F0),
                        ),
                      ),
                      child: Text(
                        fmt,
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: selected ? Colors.white : const Color(0xFF334155),
                        ),
                      ),
                    ),
                  ),
                );
              }).toList(),
            ),
          ),
          const SizedBox(height: 9),

          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Timeline',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: Color(0xFF1E293B),
                      ),
                    ),
                    const SizedBox(height: 4),
                    Container(
                      height: 36,
                      padding: const EdgeInsets.symmetric(horizontal: 9),
                      decoration: BoxDecoration(
                        color: const Color(0xFFF8FAFC),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: const Color(0xFFE2E8F0)),
                      ),
                      child: DropdownButtonHideUnderline(
                        child: DropdownButton<String>(
                          value: _freelancerTimeline,
                          isExpanded: true,
                          icon: const Icon(Icons.keyboard_arrow_down_rounded, size: 17, color: Color(0xFF64748B)),
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: Color(0xFF0F172A),
                          ),
                          items: timelines
                              .map((t) => DropdownMenuItem(
                                    value: t,
                                    child: Row(
                                      children: [
                                        const Icon(Icons.calendar_today_outlined, size: 13, color: Color(0xFF64748B)),
                                        const SizedBox(width: 5),
                                        Flexible(child: Text(t, overflow: TextOverflow.ellipsis)),
                                      ],
                                    ),
                                  ))
                              .toList(),
                          onChanged: (v) {
                            if (v != null) setState(() => _freelancerTimeline = v);
                          },
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Max Revisions',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: Color(0xFF1E293B),
                      ),
                    ),
                    const SizedBox(height: 4),
                    Container(
                      height: 36,
                      padding: const EdgeInsets.symmetric(horizontal: 5),
                      decoration: BoxDecoration(
                        color: const Color(0xFFF8FAFC),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: const Color(0xFFE2E8F0)),
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          _buildStepperButton(
                            icon: Icons.remove_rounded,
                            enabled: _freelancerMaxRevisions > 1,
                            onTap: () => setState(() => _freelancerMaxRevisions--),
                          ),
                          Text(
                            '$_freelancerMaxRevisions Max',
                            style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: Color(0xFF0F172A),
                            ),
                          ),
                          _buildStepperButton(
                            icon: Icons.add_rounded,
                            enabled: _freelancerMaxRevisions < 5,
                            onTap: () => setState(() => _freelancerMaxRevisions++),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 9),

          const Text(
            'Reference Link (Drive / Moodboard)',
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              color: Color(0xFF1E293B),
            ),
          ),
          const SizedBox(height: 4),
          TextFormField(
            controller: _referenceLinkCtrl,
            keyboardType: TextInputType.url,
            style: const TextStyle(fontSize: 12.5, color: Color(0xFF0F172A)),
            decoration: InputDecoration(
              isDense: true,
              hintText: 'Add link to examples, references...',
              hintStyle: const TextStyle(fontSize: 12, color: Color(0xFF94A3B8)),
              filled: true,
              fillColor: const Color(0xFFF8FAFC),
              contentPadding: const EdgeInsets.symmetric(horizontal: 11, vertical: 9),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(10),
                borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(10),
                borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(10),
                borderSide: const BorderSide(color: Color(0xFF2563EB), width: 1.5),
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ── 2. Task Details Card ─────────────────────────────────────
  Widget _buildTaskDetailsCard() {
    return Container(
      padding: EdgeInsets.all(_isFreelancer ? 11 : 16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(_isFreelancer ? 16 : 18),
        border: Border.all(color: const Color(0xFFF1F5F9), width: 1.2),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.03),
            blurRadius: 10,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Header Row
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(6.5),
                decoration: BoxDecoration(
                  color: _primaryColor.withValues(alpha: 0.10),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Icon(Icons.edit_note_rounded, size: 20, color: _primaryColor),
              ),
              const SizedBox(width: 9),
              const Text(
                'Task Details',
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w800,
                  color: Color(0xFF0F172A),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),

          // Field 1: Task Title *
          const Text.rich(
            TextSpan(
              children: [
                TextSpan(text: 'Task Title '),
                TextSpan(text: '*', style: TextStyle(color: Color(0xFFEF4444), fontWeight: FontWeight.w800)),
              ],
            ),
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w700,
              color: Color(0xFF1E293B),
            ),
          ),
          const SizedBox(height: 6),
          TextFormField(
            controller: _titleCtrl,
            style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: Color(0xFF0F172A)),
            decoration: InputDecoration(
              hintText: _titleHint,
              hintStyle: const TextStyle(fontSize: 13, color: Color(0xFF94A3B8), fontWeight: FontWeight.normal),
              filled: true,
              fillColor: const Color(0xFFF8FAFC),
              contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: BorderSide(color: _primaryColor, width: 1.5),
              ),
            ),
            validator: (v) {
              if (v == null || v.trim().isEmpty) {
                return 'Please enter a task title';
              }
              return null;
            },
          ),
          const SizedBox(height: 14),

          // Field 2: Task Details / Instructions (Optional)
          Text(
            _isShopping
                ? 'Shopping Details / Instructions (Optional)'
                : 'Task Details / Instructions (Optional)',
            style: const TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w700,
              color: Color(0xFF1E293B),
            ),
          ),
          const SizedBox(height: 6),
          TextFormField(
            controller: _instructionsCtrl,
            minLines: 2,
            maxLines: 3,
            style: const TextStyle(fontSize: 13.5, color: Color(0xFF1E293B)),
            decoration: InputDecoration(
              hintText: _instructionsHint,
              hintStyle: const TextStyle(fontSize: 12.5, color: Color(0xFF94A3B8)),
              filled: true,
              fillColor: const Color(0xFFF8FAFC),
              contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: BorderSide(color: _primaryColor, width: 1.5),
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ── 3. Price Breakdown Card ──────────────────────────────────
  Widget _buildPriceBreakdownCard(double offer, double fee, double total) {
    final quote = _freelancerQuote;
    final photoDetails = _isPhotography ? _photoBookingDetails : null;
    final careQuote = _careQuote;
    final drawingQuote = _isDrawing ? _drawingQuote : null;
    final serviceLabel = drawingQuote != null
        ? (drawingQuote.isLiveEvent
            ? 'Event package (${drawingQuote.serviceSummary})'
            : 'Artwork base (${drawingQuote.serviceSummary})')
        : (_isPhotography && photoDetails != null)
            ? '${photoDetails.packageName} (${photoDetails.unitSummary})'
            : (_isFreelancer && quote != null)
                ? quote.scopeSummary
                : 'Service Estimate (${_budgetSuggestion.localityName})';
    final primaryLineAmount = drawingQuote != null
        ? drawingQuote.artworkOrEventBase
        : (_isPhotography && photoDetails != null)
            ? photoDetails.packagePrice
            : (careQuote != null)
                ? careQuote.baseAmount
                : offer;
    return Container(
      padding: EdgeInsets.all(_isFreelancer ? 11 : 16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(_isFreelancer ? 16 : 18),
        border: Border.all(color: const Color(0xFFF1F5F9), width: 1.2),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.03),
            blurRadius: 10,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Header Row
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(6.5),
                decoration: BoxDecoration(
                  color: _primaryColor.withValues(alpha: 0.10),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Icon(Icons.receipt_long_rounded, size: 20, color: _primaryColor),
              ),
              const SizedBox(width: 9),
              const Expanded(
                child: Text(
                  'Price Breakdown',
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w800,
                    color: Color(0xFF0F172A),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              // Green Badge: Pay on Verification
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                decoration: BoxDecoration(
                  color: const Color(0xFFDCFCE7),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.check_circle_rounded, size: 13, color: Color(0xFF15803D)),
                    SizedBox(width: 4),
                    Text(
                      'Pay on Verification',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: Color(0xFF15803D),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),

          // Line 1: Selected Service / Package Scope
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      serviceLabel,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: Color(0xFF475569)),
                    ),
                    if (careQuote != null) ...[
                      const SizedBox(height: 2),
                      Text(
                        '${CareServiceCatalog.infoFor(_effectiveCategoryId).title} · ${careQuote.basisLabel}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                          color: _primaryColor,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Text(
                '₹${primaryLineAmount.toInt()}',
                style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: Color(0xFF0F172A)),
              ),
            ],
          ),
          if (drawingQuote != null) ...[
            if (drawingQuote.detailSubjectsBgTotal != 0)
              _drawingBreakdownLine(
                drawingQuote.isLiveEvent
                    ? 'Event add-ons (hrs / colour / branding)'
                    : 'Detail / subjects / background',
                drawingQuote.detailSubjectsBgTotal,
              ),
            if (drawingQuote.materialUpgradeTotal > 0)
              _drawingBreakdownLine(
                'Paper / canvas / gesso upgrade',
                drawingQuote.materialUpgradeTotal,
              ),
            if (drawingQuote.packageAddonAmount > 0)
              _drawingBreakdownLine(
                '${_drawingConfig.packageId == "signature" ? "Signature" : "Premium"} package tier',
                drawingQuote.packageAddonAmount,
              ),
            if (drawingQuote.frameAmount > 0)
              _drawingBreakdownLine('Frame', drawingQuote.frameAmount),
            if (drawingQuote.packagingAmount > 0)
              _drawingBreakdownLine('Packaging', drawingQuote.packagingAmount),
            if (drawingQuote.urgencyAmount > 0)
              _drawingBreakdownLine('Urgency fee', drawingQuote.urgencyAmount),
            if (drawingQuote.deliveryAmount > 0)
              _drawingBreakdownLine(
                'Postage / delivery',
                drawingQuote.deliveryAmount,
              ),
            if (drawingQuote.packageNote != null)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  drawingQuote.packageNote!,
                  style: const TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: StitchColors.accentMintInk,
                  ),
                ),
              ),
          ],
          if (photoDetails != null && photoDetails.addonsPrice > 0) ...[
            const SizedBox(height: 9),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Expanded(
                  child: Text(
                    'Add-Ons (${photoDetails.addonNames.join(', ')})',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: Color(0xFF475569)),
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  '+₹${photoDetails.addonsPrice.toInt()}',
                  style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: Color(0xFF059669)),
                ),
              ],
            ),
          ],
          if (careQuote != null && careQuote.addonsAmount > 0) ...[
            const SizedBox(height: 9),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Expanded(
                  child: Text(
                    'Add-Ons (${careQuote.addonLabels.join(', ')})',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: Color(0xFF475569)),
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  '+₹${careQuote.addonsAmount.toInt()}',
                  style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: _primaryColor),
                ),
              ],
            ),
          ],
          SizedBox(height: _isFreelancer ? 6 : 9),

          // Line 2: Platform Fee & GST (Flat ₹8 for Grocery & Shopping, ₹12 otherwise)
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Flexible(
                      child: Text(
                        'Platform Fee & GST',
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: _isFreelancer ? 12.5 : 13.5,
                          fontWeight: FontWeight.w600,
                          color: const Color(0xFF475569),
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                      decoration: BoxDecoration(
                        color: const Color(0xFFEFF6FF),
                        borderRadius: BorderRadius.circular(5),
                        border: Border.all(color: const Color(0xFFBFDBFE)),
                      ),
                      child: Text(
                        'Flat ₹${fee.toInt()}',
                        style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: Color(0xFF2563EB)),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Text(
                '₹${fee.toInt()}',
                style: TextStyle(
                  fontSize: _isFreelancer ? 13 : 14,
                  fontWeight: FontWeight.w700,
                  color: const Color(0xFF0F172A),
                ),
              ),
            ],
          ),
          SizedBox(height: _isFreelancer ? 9 : 14),

          // Highlight Total Box
          Container(
            padding: _isFreelancer
                ? const EdgeInsets.symmetric(horizontal: 11, vertical: 8)
                : const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: BoxDecoration(
              color: careQuote != null
                  ? _primaryColor.withValues(alpha: 0.06)
                  : const Color(0xFFF8FAFC),
              borderRadius: BorderRadius.circular(_isFreelancer ? 11 : 14),
              border: Border.all(
                color: careQuote != null
                    ? _primaryColor.withValues(alpha: 0.25)
                    : const Color(0xFFE2E8F0),
              ),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _isFreelancer ? 'Total to Pay' : 'Total Amount to Pay',
                        style: TextStyle(
                          fontSize: _isFreelancer ? 13.5 : 14.5,
                          fontWeight: FontWeight.w800,
                          color: const Color(0xFF0F172A),
                        ),
                      ),
                      const SizedBox(height: 1),
                      Text(
                        (_isPhotography && offer >= 2000)
                            ? '50% on Shoot OTP · 50% on Gallery'
                            : (_isFreelancer
                                ? 'Pay only after work approval'
                                : 'Pay only after work completion'),
                        style: TextStyle(
                          fontSize: _isFreelancer ? 10.5 : 11.5,
                          fontWeight: FontWeight.w500,
                          color: const Color(0xFF64748B),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  '₹${total.toInt()}',
                  style: TextStyle(
                    fontSize: _isFreelancer ? 19 : 23,
                    fontWeight: FontWeight.w900,
                    color: _primaryColor,
                  ),
                ),
              ],
            ),
          ),
          if (_isDrawing && drawingQuote != null) ...[
            const SizedBox(height: 10),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(11),
              decoration: BoxDecoration(
                color: StitchColors.accentMint,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: StitchColors.accentMintInk.withValues(alpha: 0.25),
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.verified_outlined,
                          size: 15, color: StitchColors.accentMintInk),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          drawingQuote.isLiveEvent
                              ? '50% Advance Reserves Event Date'
                              : '50% Advance & Milestone Schedule',
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w800,
                            color: StitchColors.accentMintInk,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 5),
                  Text(
                    drawingQuote.isLiveEvent
                        ? '50% Advance to reserve date: ₹${drawingQuote.advance50Amount.toInt()} • 50% Balance before/on event date: ₹${drawingQuote.balance50Amount.toInt()}.'
                        : '50% Advance to confirm order: ₹${drawingQuote.advance50Amount.toInt()} • 50% Balance before dispatch: ₹${drawingQuote.balance50Amount.toInt()}.\n'
                            'Completion: ${drawingQuote.completionEstimateWorkingDays} • 1 minor revision at sketch-preview stage included.',
                    style: const TextStyle(
                      fontSize: 11.2,
                      color: StitchColors.accentMintInk,
                      height: 1.38,
                    ),
                  ),
                ],
              ),
            ),
            if (drawingQuote.requiresManualQuote) ...[
              const SizedBox(height: 8),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: StitchColors.accentPeach,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: StitchColors.accentPeachInk.withValues(alpha: 0.30),
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Manual Review / Artist Confirmation',
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w800,
                        color: StitchColors.accentPeachInk,
                      ),
                    ),
                    const SizedBox(height: 3),
                    ...drawingQuote.manualQuoteReasons.map(
                      (r) => Text(
                        '• $r',
                        style: const TextStyle(
                          fontSize: 11,
                          color: StitchColors.accentPeachInk,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ],
          if (_isPhotography && offer >= 2000) ...[
            const SizedBox(height: 10),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(11),
              decoration: BoxDecoration(
                color: const Color(0xFFF0FDF4),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: const Color(0xFFBBF7D0)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Row(
                    children: [
                      Icon(Icons.shield_outlined, size: 15, color: Color(0xFF15803D)),
                      SizedBox(width: 6),
                      Text(
                        '2-Stage Escrow Split (Protected)',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w800,
                          color: Color(0xFF166534),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'Stage 1 (50% = ₹${(offer * 0.5).toStringAsFixed(0)}): Released via OTP when shoot finishes.\n'
                    'Stage 2 (50% = ₹${(offer - (offer * 0.5)).toStringAsFixed(0)} + ₹${fee.toInt()} fee): Released after edited gallery delivery.',
                    style: const TextStyle(
                      fontSize: 11.2,
                      color: Color(0xFF166534),
                      height: 1.4,
                    ),
                  ),
                ],
              ),
            ),
          ],
          if (!_isFreelancer) ...[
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
            const SizedBox(height: 12),

            // Security Notice Box
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: const Color(0xFFF1F5F9).withValues(alpha: 0.65),
                borderRadius: BorderRadius.circular(12),
              ),
              child: const Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(Icons.lock_outline_rounded, size: 16, color: Color(0xFF475569)),
                  SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'No payment needed upfront. Funds are released only after you verify the completed task.',
                      style: TextStyle(
                        fontSize: 11.5,
                        height: 1.35,
                        fontWeight: FontWeight.w500,
                        color: Color(0xFF475569),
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

  Widget _drawingBreakdownLine(String label, double amount) {
    final prefix = amount < 0 ? '-₹' : '+₹';
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Expanded(
            child: Text(
              label,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: Color(0xFF475569),
              ),
            ),
          ),
          const SizedBox(width: 8),
          Text(
            '$prefix${amount.abs().toInt()}',
            style: TextStyle(
              fontSize: 13.5,
              fontWeight: FontWeight.w700,
              color: amount < 0 ? StitchColors.accentMintInk : const Color(0xFF0F172A),
            ),
          ),
        ],
      ),
    );
  }

  // ── 5. Trust / Safety Strip ──────────────────────────────────
  Widget _buildTrustStrip() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: _primaryColor.withValues(alpha: 0.05),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: _primaryColor.withValues(alpha: 0.12)),
      ),
      child: Row(
        children: [
          Icon(Icons.shield_outlined, size: 18, color: _primaryColor),
          const SizedBox(width: 9),
          Expanded(
            child: Text(
              _isFreelancer
                  ? 'Verified freelance pros • Remote delivery • Pay only after work completion'
                  : 'Verified service partners • Transparent market rates • No advance payment',
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
                color: _primaryColor,
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ── 6. Bottom Sticky Post Task Bar ───────────────────────────
  Widget _buildBottomBar(double total) {
    return Container(
      padding: _isFreelancer
          ? const EdgeInsets.fromLTRB(12, 8, 12, 10)
          : const EdgeInsets.fromLTRB(16, 12, 16, 14),
      decoration: BoxDecoration(
        color: Colors.white,
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.06),
            blurRadius: 10,
            offset: const Offset(0, -3),
          ),
        ],
      ),
      child: SizedBox(
        width: double.infinity,
        height: _isFreelancer ? 46 : 52,
        child: ElevatedButton(
          onPressed: _submitting ? null : _onPostTask,
          style: ElevatedButton.styleFrom(
            backgroundColor: _primaryColor,
            foregroundColor: Colors.white,
            elevation: 0,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
            ),
          ),
          child: _submitting
              ? const SizedBox(
                  width: 22,
                  height: 22,
                  child: CircularProgressIndicator(strokeWidth: 2.5, color: Colors.white),
                )
              : Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    const Icon(Icons.rocket_launch_rounded, size: 20),
                    const SizedBox(width: 8),
                    Text(
                      'Post Task • ₹${total.toInt()}',
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 0.2,
                      ),
                    ),
                  ],
                ),
        ),
      ),
    );
  }
}
