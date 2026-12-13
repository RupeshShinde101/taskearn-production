// ignore_for_file: unused_element, unused_field, unnecessary_null_comparison

import 'dart:async';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import 'package:geocoding/geocoding.dart';
import 'package:latlong2/latlong.dart' hide Path;
import '../../providers/auth_provider.dart';
import '../../providers/task_provider.dart';
import '../../models/task.dart';
import '../../models/grocery_item.dart';
import 'grocery_item_picker_screen.dart';
import 'package:geolocator/geolocator.dart';
import '../../services/location_service.dart';
import '../../services/storage_service.dart';
import '../../theme/app_theme.dart';
import '../../services/location_search_service.dart';
import '../../widgets/hero_map_background.dart';
import '../../widgets/location_suggestions_dropdown.dart';
import '../../widgets/map_location_picker.dart';
import '../../widgets/profile_mode_switch_dialog.dart';
import '../../widgets/task_price_breakdown_card.dart';
import '../../widgets/task_posted_success_dialog.dart';
import '../../widgets/vehicle_task_posting_dialog.dart';
import 'delivery_location_sheet.dart';
import 'category_location_sheet.dart';
import 'category_price_breakdown_screen.dart';
import 'grocery_task_details_screen.dart';

class PostTaskScreen extends StatefulWidget {
  final String? initialCategory;
  final List<SelectedGroceryItem>? initialGroceryItems;
  final bool autoOpenCategoryPopup;

  /// Signal set by HomeScreen before navigating to auto-select and open the category popup
  static String? jumpToCategory;
  static bool autoOpenCategoryPopupSignal = false;
  static bool isParentCategorySignal = false;

  final bool isParentCategory;

  const PostTaskScreen({
    super.key,
    this.initialCategory,
    this.initialGroceryItems,
    this.autoOpenCategoryPopup = false,
    this.isParentCategory = false,
  });

  @override
  State<PostTaskScreen> createState() => _PostTaskScreenState();
}

class _PostTaskScreenState extends State<PostTaskScreen> {
  final _formKey = GlobalKey<FormState>();
  final _titleCtrl = TextEditingController();
  final _descCtrl = TextEditingController();
  final _budgetCtrl = TextEditingController();
  final _budgetFieldKey = GlobalKey<FormFieldState<String>>();

  // FocusNodes so we can jump cursor to the first invalid field
  final _titleFocus   = FocusNode();
  final _descFocus    = FocusNode();
  final _budgetFocus  = FocusNode();
  final _pickupFocus  = FocusNode();
  final _dropFocus    = FocusNode();
  final _addressFocus = FocusNode();
  final _addressCtrl = TextEditingController();

  // Search autocomplete state
  Timer? _pickupDebounce;
  Timer? _dropDebounce;
  Timer? _addressDebounce;
  List<LocationSearchResult> _pickupSuggestions = [];
  List<LocationSearchResult> _dropSuggestions = [];
  List<LocationSearchResult> _addressSuggestions = [];
  bool _searchingPickup = false;
  bool _searchingDrop = false;
  bool _searchingAddress = false;
  final _flatNameCtrl = TextEditingController();
  final _areaCtrl    = TextEditingController();
  // Delivery-specific: separate pickup & drop location fields
  final _pickupAddrCtrl = TextEditingController();
  final _pickupFlatCtrl = TextEditingController();
  final _pickupAreaCtrl = TextEditingController();
  final _dropAddrCtrl   = TextEditingController();
  final _dropFlatCtrl   = TextEditingController();
  final _dropAreaCtrl   = TextEditingController();

  String _selectedCategory = 'delivery';
  String _deliveryVehicle = 'bike'; // 'bike' (₹12/km) or 'rikshaw' (₹18/km)
  int _distCalcSeq = 0;
  String? _lastAutoBudgetText;
  LatLng? _location;
  String? _locationLabel; // reverse-geocoded address from map picker
  bool _loading = false;
  bool _gettingLocation = false;
  // _showAllCategories removed (unused)
  // Per-field lat/lng for delivery categories
  LatLng? _pickupLocation;
  LatLng? _dropLocation;
  bool _gettingPickupGps = false;
  bool _gettingDropGps = false;
  double? _calculatedDistanceKm;
  List<SelectedGroceryItem> _selectedGroceryItems = [];
  String? _selectedGroceryStoreName;
  final _customStoreCtrl = TextEditingController();
  final _storeSearchCtrl = TextEditingController();
  final _storeSearchFocus = FocusNode();
  Timer? _storeSearchDebounce;
  List<Map<String, dynamic>> _storeSearchResults = [];
  bool _searchingStoresByName = false;
  bool _hasFetchedNearbyStores = false;
  bool _showCustomStoreInput = false;
  bool _isStoreDropdownOpen = false;
  List<Map<String, dynamic>> _suggestedGroceryStoresList = [];

  // ─── Saved locations ────────────────────────────────────
  List<Map<String, dynamic>> _savedLocations = [];
  String? _selectedGrocerySavedLocId;
  String? _selectedTaskSavedLocId;
  bool _showSavePrompt       = false; // non-delivery
  bool _showPickupSavePrompt = false; // pickup
  bool _showDropSavePrompt   = false; // drop

  final _scrollCtrl = ScrollController();

  static const _deliveryCats = {'delivery', 'pickup', 'transport', 'moving', 'groceries', 'grocery'};
  bool get _isDelivery => _deliveryCats.contains(_selectedCategory);

  String _freelancerPricingMode = 'package'; // 'package' | 'hourly'
  String? _freelancerTierId;
  int _freelancerUnits = 1;
  int _freelancerHours = 2;
  double _freelancerHourlyRate = 500.0;
  bool _separateChargesClientPaid = true;
  bool _freelancerManualScope = false;
  String? _freelancerDetailsReason;

  bool get _isFreelancer => Task.isFreelancerCategory(_selectedCategory);
  FreelancerPricingConfig? get _freelancerConfig =>
      Task.freelancerPricingConfigFor(_selectedCategory);
  FreelancerPriceQuote? get _freelancerQuote => !_isFreelancer
      ? null
      : Task.calculateFreelancerQuote(
          _selectedCategory,
          mode: _freelancerPricingMode,
          tierId: _freelancerTierId,
          units: _freelancerUnits,
          hourlyRate: _freelancerHourlyRate,
          hours: _freelancerHours,
        );

  void _onFreelancerDetailsChanged() {
    if (!mounted || !_isFreelancer) return;
    final det = Task.suggestFreelancerFromDetails(
      _selectedCategory,
      title: _titleCtrl.text,
      description: _descCtrl.text,
    );
    final wasAutoOrEmpty = _budgetCtrl.text.trim().isEmpty ||
        (_lastAutoBudgetText != null && _budgetCtrl.text.trim() == _lastAutoBudgetText);
    setState(() {
      _freelancerDetailsReason = det.reason;
      if (!_freelancerManualScope && det.hasDetailsMatch) {
        _freelancerPricingMode = det.mode;
        _freelancerTierId = det.tierId;
        if (det.units != null) _freelancerUnits = det.units!;
        _freelancerHours = det.hours;
        _freelancerHourlyRate = det.hourlyRate;
        if (wasAutoOrEmpty) {
          _syncAutoBudget(det.quote.suggestedBudget);
        }
      } else if (!_freelancerManualScope && wasAutoOrEmpty) {
        _syncAutoBudget(det.quote.suggestedBudget);
      }
    });
  }

  double _currentMinBudget() {
    if (_isDelivery) {
      if (_calculatedDistanceKm != null) {
        return Task.calculateDistancePrice(
          _calculatedDistanceKm!,
          _selectedCategory,
          vehicle: _deliveryVehicle,
        );
      }
      return Task.minBudgetForCategory(_selectedCategory, vehicle: _deliveryVehicle);
    }
    if (_isFreelancer) {
      return _freelancerQuote!.minBudget;
    }
    return Task.minBudgetForCategory(_selectedCategory, vehicle: _deliveryVehicle);
  }

  String _currentMinBudgetMessage() {
    if (_isDelivery && _calculatedDistanceKm != null) {
      final distMin = Task.calculateDistancePrice(
        _calculatedDistanceKm!,
        _selectedCategory,
        vehicle: _deliveryVehicle,
      );
      return 'Minimum ₹${distMin.toInt()} for ${_calculatedDistanceKm!.toStringAsFixed(1)} km (${Task.distancePriceDescription(_calculatedDistanceKm!, _selectedCategory, vehicle: _deliveryVehicle)})';
    }
    if (_isFreelancer) {
      final q = _freelancerQuote!;
      return 'Minimum budget for ${_selectedCategory.replaceAll('_', ' ')} (${q.scopeSummary}) is ₹${q.minBudget.toInt()}';
    }
    final catMin = Task.minBudgetForCategory(_selectedCategory, vehicle: _deliveryVehicle);
    return 'Minimum budget for ${_selectedCategory.replaceAll('_', ' ')} is ₹${catMin.toInt()}';
  }

  String _currentAreaCandidate() {
    if (_isDelivery) {
      final parts = [
        _dropAreaCtrl.text.trim(),
        _dropAddrCtrl.text.trim(),
        _pickupAreaCtrl.text.trim(),
        _pickupAddrCtrl.text.trim(),
        (_locationLabel ?? '').trim(),
      ].where((s) => s.isNotEmpty).toList();
      return parts.join(', ');
    }
    final parts = [
      _areaCtrl.text.trim(),
      _addressCtrl.text.trim(),
      (_locationLabel ?? '').trim(),
    ].where((s) => s.isNotEmpty).toList();
    return parts.join(', ');
  }

  void _syncAreaBudgetIfAuto({bool wasAutoOverride = false}) {
    final wasAutoOrEmpty = wasAutoOverride ||
        _budgetCtrl.text.trim().isEmpty ||
        (_lastAutoBudgetText != null &&
            _budgetCtrl.text.trim() == _lastAutoBudgetText);
    if (!wasAutoOrEmpty) return;

    if (Task.isRepairCategory(_selectedCategory)) {
      final visitPrice = Task.fixedVisitPriceForRepairCategory(_selectedCategory);
      _syncAutoBudget(visitPrice);
      return;
    }

    if (Task.isFreelancerCategory(_selectedCategory)) {
      final q = _freelancerQuote;
      if (q != null) _syncAutoBudget(q.suggestedBudget);
      return;
    }
    if (_isDelivery) {
      if (_selectedCategory == 'moving' && _calculatedDistanceKm == null && _budgetCtrl.text.trim().isNotEmpty) {
        final s = Task.getBudgetSuggestion(
          _selectedCategory,
          areaText: _currentAreaCandidate(),
          vehicle: _deliveryVehicle,
        );
        _syncAutoBudget(s.suggestedBudget);
      }
      return;
    }
    final s = Task.getBudgetSuggestion(
      _selectedCategory,
      areaText: _currentAreaCandidate(),
      vehicle: _deliveryVehicle,
    );
    _syncAutoBudget(s.suggestedBudget);
  }

  void _initGroceryDefaults({bool wasAutoOrEmpty = true}) {
    if (_dropLocation == null && _location != null) {
      _dropLocation = _location;
      if (_dropAddrCtrl.text.isEmpty && _locationLabel != null && _locationLabel!.isNotEmpty) {
        _dropAddrCtrl.text = _locationLabel!;
      }
    }
    if (_dropLocation != null) {
      _updateSuggestedStoresForDrop(_dropAddrCtrl.text, _dropLocation);
    }
    if (_dropAddrCtrl.text.trim().isNotEmpty &&
        (_pickupAddrCtrl.text.trim().isNotEmpty || _selectedGroceryStoreName != null)) {
      final dist = _calculatedDistanceKm ?? 0.8;
      final travelFare = Task.calculateDistancePrice(dist, 'groceries', vehicle: 'bike');
      const handlingFee = 40.0;
      final totalBudget = travelFare + handlingFee;
      _syncAutoBudget(totalBudget);
    } else {
      _calculatedDistanceKm = null;
    }
  }

  void _applySelectedCategory(String categoryId) {
    final wasAutoOrEmpty = _budgetCtrl.text.trim().isEmpty ||
        (_lastAutoBudgetText != null && _budgetCtrl.text.trim() == _lastAutoBudgetText);
    _selectedCategory = categoryId;
    if (categoryId == 'moving') {
      if (_deliveryVehicle != 'tempo' && _deliveryVehicle != 'truck') {
        _deliveryVehicle = 'tempo';
      }
    } else if (categoryId == 'delivery') {
      if (_deliveryVehicle != 'bike' && _deliveryVehicle != 'rikshaw') {
        _deliveryVehicle = 'bike';
      }
    } else if (categoryId == 'groceries' || categoryId == 'grocery') {
      _deliveryVehicle = 'bike';
      _initGroceryDefaults(wasAutoOrEmpty: wasAutoOrEmpty);
    } else if (Task.isRepairCategory(categoryId)) {
      final visitPrice = Task.fixedVisitPriceForRepairCategory(categoryId);
      _syncAutoBudget(visitPrice);
    }
    if (Task.isFreelancerCategory(categoryId)) {
      _freelancerManualScope = false;
      final det = Task.suggestFreelancerFromDetails(
        categoryId,
        title: _titleCtrl.text,
        description: _descCtrl.text,
      );
      _freelancerPricingMode = det.mode;
      _freelancerTierId = det.tierId;
      final cfg = Task.freelancerPricingConfigFor(categoryId)!;
      _freelancerUnits = det.units ?? cfg.tiers.first.defaultUnits;
      _freelancerHours = det.hours;
      _freelancerHourlyRate = det.hourlyRate;
      _freelancerDetailsReason = det.reason;
      _separateChargesClientPaid = true;
      if (wasAutoOrEmpty) {
        _syncAutoBudget(det.quote.suggestedBudget);
      }
    } else if (!_isDelivery) {
      _freelancerManualScope = false;
      _freelancerDetailsReason = null;
      _syncAreaBudgetIfAuto(wasAutoOverride: wasAutoOrEmpty);
    } else if (wasAutoOrEmpty && _selectedCategory == 'moving' && _calculatedDistanceKm == null) {
      _freelancerManualScope = false;
      _freelancerDetailsReason = null;
      final s = Task.getBudgetSuggestion(
        categoryId,
        areaText: _currentAreaCandidate(),
        vehicle: _deliveryVehicle,
      );
      _syncAutoBudget(s.suggestedBudget);
    } else {
      _freelancerManualScope = false;
      _freelancerDetailsReason = null;
    }
    _autoFillDescription();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _budgetCtrl.text.trim().isNotEmpty) {
        _budgetFieldKey.currentState?.validate();
      }
    });
  }

  /// Per-category description prompt chips shown below the description field.
  static const Map<String, List<String>> _prompts = {
    'delivery':    [],
    'pickup':      ['What to pick up?', 'From where?', 'Fragile?', 'Time constraint?'],
    'transport':   ['How many people/items?', 'From → To?', 'Vehicle type needed?', 'Luggage?'],
    'moving':      [],
    'groceries':   [],
    'cleaning':    ['Type of cleaning?', 'Time slot?', 'Pets at home?'],
    'cooking':     ['How many people?', 'What cuisine/dishes?', 'Dietary restrictions?', 'Time needed?'],
    'laundry':     ['How many clothes?', 'Wash + fold or just fold?', 'Pick up from home?'],
    'household':   ['What chores needed?', 'Duration?', 'Supplies provided?'],
    'shopping':    ['What items to buy?', 'Which store/area?', 'Item budget?', 'Urgent?'],
    'electrician': ['What electrical work?', 'Specific fault/issue?', 'Urgent?'],
    'plumbing':    ['What plumbing issue?', 'Room affected?', 'Urgent?'],
    'repair':      ['What to repair?', 'Brand/model?', 'How long broken?'],
    'vehicle':     ['Vehicle type?', 'Service needed?', 'Make/model?', 'At-home or garage?'],
    'tutoring':    ['Which subject?', 'Grade/level?', 'Hours needed?', 'Online or in-person?'],
    'freelancer':  ['What service do you need?', 'Skill level required?', 'Expected hours or deliverables?', 'Tools/software needed?', 'Deadline?'],
    'graphic_design':      ['Type of design needed?', 'Number of designs / pages?', 'Brand style / colours?', 'Dimensions / format?', 'Deadline?'],
    'web_app_tech':        ['Project type (website/app/bug fix)?', 'Number of pages / features?', 'Tech stack / platform?', 'Timeline / deadline?'],
    'video_audio_editing': ['Type of video/audio edit?', 'How many reels / mins?', 'Raw footage length?', 'Subtitles / music / effects?', 'Deadline?'],
    'digital_marketing':   ['Service (SEO/Ads/Social Media)?', 'Target audience / niche?', 'Campaign duration?', 'Platforms involved?', 'Goal / KPI?'],
    'business_admin':      ['Type of work (deck/Excel/admin)?', 'Volume / slides or pages?', 'Software / format needed?', 'Confidentiality / NDA?', 'Deadline?'],
    'carpentry':   ['What carpentry work?', 'Materials needed?', 'Approximate dimensions?'],
    'painting':    ['What to paint?', 'Colour preference?', 'Area size?'],
    'drawing':     ['What type of drawing/sketch?', 'Medium (pencil/charcoal/digital/canvas)?', 'Reference photo available?', 'Dimensions/size?'],
    'beauty':      ['What treatment/service?', 'At-home or salon?', 'Duration?', 'Gender preference?'],
    'pet_care':    ['Type of pet?', 'Care needed?', 'Duration?', 'Vaccinated?'],
    'child_care':  ['Age of child?', 'Duration?', 'Special needs?'],
    'elder_care':  ['Type of care?', 'Duration?', 'Medical needs?'],
    'photography': ['Type of shoot?', 'Duration?', 'Location?', 'Deliverables?'],
    'data_entry':  ['Type of data?', 'Volume/pages?', 'Format needed?', 'Deadline?'],
    'gardening':   ['Type of work?', 'Garden size?', 'Tools needed?'],
    'event_help':  ['Event type?', 'No. of guests?', 'Duration?', 'What help needed?'],
    'tech_support':['Device type?', 'What issue?', 'OS/software?'],
    'other':       ['Describe the task clearly?', 'Skills needed?', 'Expected duration?'],
  };

  /// Quick-tap suggestion chips for common question patterns.
  static const Map<String, List<String>> _quickChips = {
    'urgent': ['Yes, urgent', 'Within 2 hours', 'Flexible today'],
    'time constraint': ['Urgent', 'Morning', 'Evening', 'Flexible'],
    'time slot': ['Morning (9am-12pm)', 'Afternoon (12pm-4pm)', 'Evening (4pm-8pm)', 'Flexible'],
    'time needed': ['Morning', 'Lunch time', 'Evening / Dinner', 'Flexible'],
    'fragile': ['Yes, fragile', 'No, not fragile'],
    'need packing help': ['Yes, need packing', 'No, already packed'],
    'pets at home': ['No pets', 'Dog', 'Cat', 'Other pet'],
    'dietary restrictions': ['Pure Veg', 'Non-Veg', 'Jain', 'No restrictions'],
    'wash + fold': ['Wash + Fold', 'Wash + Iron', 'Only Fold'],
    'pick up from home': ['Yes, pick up from home', 'I will drop off'],
    'at-home or garage': ['At my home', 'Take to garage / workshop'],
    'online or in-person': ['In-person', 'Online', 'Either'],
    'remote or in-person': ['Remote / Online', 'In-person'],
    'vaccinated': ['Yes, vaccinated', 'Not vaccinated'],
    'supplies provided': ['Supplies provided', 'Helper bring supplies'],
    'tools needed': ['Have own tools', 'Helper bring tools'],
    'gender preference': ['No preference', 'Female helper', 'Male helper'],
  };


  static const Map<String, LatLng> _knownLocalityCoords = {
    'hinjewadi': LatLng(18.5913, 73.7389),
    'baner': LatLng(18.5590, 73.7868),
    'wakad': LatLng(18.5987, 73.7660),
    'balewadi': LatLng(18.5750, 73.7712),
    'aundh': LatLng(18.5602, 73.8031),
    'bavdhan': LatLng(18.5143, 73.7684),
    'pashan': LatLng(18.5385, 73.7929),
    'kothrud': LatLng(18.5074, 73.8077),
    'shivajinagar': LatLng(18.5314, 73.8446),
    'shivaji nagar': LatLng(18.5314, 73.8446),
    'deccan': LatLng(18.5167, 73.8417),
    'swargate': LatLng(18.5018, 73.8636),
    'camp': LatLng(18.5140, 73.8780),
    'koregaon': LatLng(18.5362, 73.8940),
    'koregaon park': LatLng(18.5362, 73.8940),
    'kalyani': LatLng(18.5477, 73.9034),
    'kalyani nagar': LatLng(18.5477, 73.9034),
    'viman': LatLng(18.5679, 73.9143),
    'viman nagar': LatLng(18.5679, 73.9143),
    'kharadi': LatLng(18.5516, 73.9349),
    'magarpatta': LatLng(18.5089, 73.9260),
    'hadapsar': LatLng(18.5089, 73.9260),
    'pimpri': LatLng(18.6279, 73.8009),
    'chinchwad': LatLng(18.6298, 73.7997),
    'bhosari': LatLng(18.6247, 73.8468),
    'wagholi': LatLng(18.5808, 73.9804),
    'nigdi': LatLng(18.6548, 73.7684),
    'akurdi': LatLng(18.6493, 73.7707),
    'moshi': LatLng(18.6750, 73.8436),
    'ambegaon': LatLng(18.4575, 73.8508),
    'katraj': LatLng(18.4575, 73.8508),
    'warje': LatLng(18.4816, 73.7963),
    'ravet': LatLng(18.6310, 73.7350),
    'punawale': LatLng(18.6250, 73.7380),
    'tathawade': LatLng(18.6180, 73.7480),
    'kondhwa': LatLng(18.4746, 73.8860),
    'bibvewadi': LatLng(18.4770, 73.8640),
    'dhayari': LatLng(18.4480, 73.8180),
    'sinhagad': LatLng(18.4480, 73.8180),
  };

  // ── Location Autocomplete Handlers ──────────────────────────────────────
  void _onPickupAddrChanged(String text) {
    _pickupDebounce?.cancel();
    final q = text.trim();
    if (q.length < 2) {
      if (q.isEmpty && (_pickupLocation != null || _calculatedDistanceKm != null)) {
        setState(() {
          _pickupLocation = null;
          _calculatedDistanceKm = null;
          _pickupSuggestions = [];
          _searchingPickup = false;
        });
      }
      if (_pickupSuggestions.isNotEmpty || _searchingPickup) {
        setState(() {
          _pickupSuggestions = [];
          _searchingPickup = false;
        });
      }
      return;
    }
    setState(() => _searchingPickup = true);
    _pickupDebounce = Timer(const Duration(milliseconds: 280), () async {
      try {
        final results = await LocationSearchService.search(
          q,
          userLocation: _pickupLocation ?? _location,
        );
        if (!mounted) return;
        setState(() {
          _pickupSuggestions = results;
          _searchingPickup = false;
        });
      } catch (_) {
        if (mounted) setState(() => _searchingPickup = false);
      }
    });
  }

  void _selectPickupSuggestion(LocationSearchResult s) {
    _pickupAddrCtrl.text = s.fullAddress;
    _pickupLocation = s.toLatLng();
    _location ??= _pickupLocation;
    _pickupSuggestions = [];
    _searchingPickup = false;
    _pickupFocus.unfocus();
    _recalcDistance();
    setState(() {});
  }

  void _onDropAddrChanged(String text) {
    if (_selectedGrocerySavedLocId != null) {
      try {
        final current = _savedLocations.firstWhere((l) => l['id']?.toString() == _selectedGrocerySavedLocId);
        if ((current['address'] as String? ?? '').trim().toLowerCase() != text.trim().toLowerCase()) {
          _selectedGrocerySavedLocId = null;
        }
      } catch (_) {
        _selectedGrocerySavedLocId = null;
      }
    }
    _dropDebounce?.cancel();
    final q = text.trim();
    if (q.length < 2) {
      if (q.isEmpty && (_dropLocation != null || _calculatedDistanceKm != null)) {
        setState(() {
          _dropLocation = null;
          _calculatedDistanceKm = null;
          _dropSuggestions = [];
          _searchingDrop = false;
        });
      }
      if (_dropSuggestions.isNotEmpty || _searchingDrop) {
        setState(() {
          _dropSuggestions = [];
          _searchingDrop = false;
        });
      }
      return;
    }
    setState(() => _searchingDrop = true);
    _dropDebounce = Timer(const Duration(milliseconds: 280), () async {
      try {
        final results = await LocationSearchService.search(
          q,
          userLocation: _dropLocation ?? _location,
        );
        if (!mounted) return;
        setState(() {
          _dropSuggestions = results;
          _searchingDrop = false;
        });
      } catch (_) {
        if (mounted) setState(() => _searchingDrop = false);
      }
    });
  }

  void _selectDropSuggestion(LocationSearchResult s) {
    _dropAddrCtrl.text = s.fullAddress;
    _dropLocation = s.toLatLng();
    _dropSuggestions = [];
    _searchingDrop = false;
    _dropFocus.unfocus();
    _userPickedStoreManually = false;
    _updateSuggestedStoresForDrop(s.fullAddress, s.toLatLng());
    _recalcDistance();
    setState(() {});
  }

  void _onDropFocusChanged() async {
    if (!_dropFocus.hasFocus && _dropLocation == null && _dropAddrCtrl.text.trim().isNotEmpty) {
      try {
        final loc = await LocationSearchService.geocodeAddress(_dropAddrCtrl.text.trim());
        if (loc != null && mounted) {
          _dropLocation = loc;
          _userPickedStoreManually = false;
          _updateSuggestedStoresForDrop(_dropAddrCtrl.text, _dropLocation);
          _recalcDistance();
          setState(() {});
        }
      } catch (_) {}
    }
  }

  void _onAddressChanged(String text) {
    if (_selectedTaskSavedLocId != null) {
      try {
        final current = _savedLocations.firstWhere((l) => l['id']?.toString() == _selectedTaskSavedLocId);
        if ((current['address'] as String? ?? '').trim().toLowerCase() != text.trim().toLowerCase()) {
          _selectedTaskSavedLocId = null;
        }
      } catch (_) {
        _selectedTaskSavedLocId = null;
      }
    }
    _addressDebounce?.cancel();
    final q = text.trim();
    if (q.length < 2) {
      if (_addressSuggestions.isNotEmpty || _searchingAddress) {
        setState(() {
          _addressSuggestions = [];
          _searchingAddress = false;
        });
      }
      return;
    }
    setState(() => _searchingAddress = true);
    _addressDebounce = Timer(const Duration(milliseconds: 280), () async {
      try {
        final results = await LocationSearchService.search(
          q,
          userLocation: _location,
        );
        if (!mounted) return;
        setState(() {
          _addressSuggestions = results;
          _searchingAddress = false;
        });
      } catch (_) {
        if (mounted) setState(() => _searchingAddress = false);
      }
    });
  }

  void _selectAddressSuggestion(LocationSearchResult s) {
    _selectedTaskSavedLocId = null;
    _addressCtrl.text = s.fullAddress;
    _location = s.toLatLng();
    _locationLabel = s.fullAddress;
    _addressSuggestions = [];
    _searchingAddress = false;
    _addressFocus.unfocus();
    _syncAreaBudgetIfAuto();
    setState(() {});
  }

  LatLng? _lookupKnownLocality(String text) {
    final lower = text.toLowerCase().trim();
    if (lower.isEmpty) return null;
    for (final entry in _knownLocalityCoords.entries) {
      if (lower.contains(entry.key)) {
        return entry.value;
      }
    }
    return null;
  }

  void _checkAndEstimateDistance() {
    if (!_isDelivery) {
      if (_calculatedDistanceKm != null && mounted) {
        setState(() => _calculatedDistanceKm = null);
      }
      return;
    }
    if (Task.isGroceryCategory(_selectedCategory)) {
      if (_dropLocation == null && _dropAddrCtrl.text.trim().isNotEmpty) {
        final dLoc = _lookupKnownLocality(_dropAddrCtrl.text.trim());
        if (dLoc != null) {
          _dropLocation = dLoc;
        }
      }
      if (_pickupLocation != null && _dropLocation != null) {
        _recalcDistance();
      }
      return;
    }
    if (_pickupLocation == null) {
      final pText = '${_pickupAddrCtrl.text} ${_pickupAreaCtrl.text}'.trim();
      final pLoc = _lookupKnownLocality(pText);
      if (pLoc != null) {
        _pickupLocation = pLoc;
        _location ??= pLoc;
      }
    }
    if (_dropLocation == null) {
      final dText = '${_dropAddrCtrl.text} ${_dropAreaCtrl.text}'.trim();
      final dLoc = _lookupKnownLocality(dText);
      if (dLoc != null) {
        _dropLocation = dLoc;
      }
    }
    _recalcDistance();
  }

  /// Recalculates exact road distance (km) between pickup and drop matching Google Maps,
  /// then auto-fills budget with category- and vehicle-specific distance fare.
  void _syncAutoBudget(double fare) {
    final formatted = fare.toStringAsFixed(0);
    _budgetCtrl.text = formatted;
    _lastAutoBudgetText = formatted;
    _budgetFieldKey.currentState?.validate();
  }

  Future<void> _recalcDistance() async {
    if (!_isDelivery) {
      if (_calculatedDistanceKm != null && mounted) {
        setState(() => _calculatedDistanceKm = null);
      }
      return;
    }
    if (_pickupLocation != null && _dropLocation != null) {
      final seq = ++_distCalcSeq;
      // 1. Instant road estimate (aerial * 1.25 road factor) for zero UI lag
      final meters = const Distance().distance(
        _pickupLocation!,
        _dropLocation!,
      );
      final immediateKm = double.parse(((meters / 1000.0) * 1.25).toStringAsFixed(1));
      final isGrocery = Task.isGroceryCategory(_selectedCategory);
      final groceryHandling = isGrocery ? 40.0 : 0.0;
      final immediatePrice = Task.calculateDistancePrice(
        immediateKm,
        _selectedCategory,
        vehicle: _deliveryVehicle,
      ) + groceryHandling;
      final current = double.tryParse(_budgetCtrl.text) ?? 0;
      if (isGrocery || current < immediatePrice || (_lastAutoBudgetText != null && _budgetCtrl.text.trim() == _lastAutoBudgetText)) {
        _syncAutoBudget(immediatePrice);
      }
      if (mounted) setState(() => _calculatedDistanceKm = immediateKm);

      // 2. Fetch exact road driving route via OSRM (Google Maps parity)
      try {
        final roadKmRaw = await LocationService.calculateRoadDistance(
          _pickupLocation!,
          _dropLocation!,
        );
        final roadKm = double.parse(roadKmRaw.toStringAsFixed(1));
        if (seq == _distCalcSeq && mounted) {
          final exactPrice = Task.calculateDistancePrice(
            roadKm,
            _selectedCategory,
            vehicle: _deliveryVehicle,
          ) + groceryHandling;
          final currVal = double.tryParse(_budgetCtrl.text) ?? 0;
          if (isGrocery || currVal < exactPrice || (_lastAutoBudgetText != null && _budgetCtrl.text.trim() == _lastAutoBudgetText)) {
            _syncAutoBudget(exactPrice);
          }
          final cappedRoadKm = isGrocery ? roadKm.clamp(0.1, 10.0) : roadKm;
          setState(() {
            _calculatedDistanceKm = cappedRoadKm;
            if (isGrocery && _selectedGroceryStoreName != null) {
              for (final s in _suggestedGroceryStoresList) {
                if (s['name'] == _selectedGroceryStoreName) {
                  s['distanceKm'] = cappedRoadKm;
                  break;
                }
              }
            }
          });
        }
      } catch (_) {}
    } else {
      if (!Task.isGroceryCategory(_selectedCategory) && mounted) {
        setState(() => _calculatedDistanceKm = null);
      }
    }
  }

  ({String bgAsset, String badgeAsset, Color c1, Color c2, String footerNote})
      _categoryPopupTheme(TaskCategoryGroup group, {TaskCategoryGroup? parentGroup}) {
    if (parentGroup != null || group.label == 'Freelancer') {
      return (
        bgAsset: 'assets/images/cat_professional.jpg',
        badgeAsset: 'assets/images/cat_3d_professional.png',
        c1: const Color(0xFF1D4ED8),
        c2: const Color(0xFF2563EB),
        footerNote: 'Remote / Online • Price suggested from task details',
      );
    }
    switch (group.label) {
      case 'Delivery and Transport':
      case 'Delivery & Moving':
        return (
          bgAsset: 'assets/images/cat_delivery.jpg',
          badgeAsset: 'assets/images/cat_3d_delivery.png',
          c1: const Color(0xFF1E40AF),
          c2: const Color(0xFF2563EB),
          footerNote: 'Live distance-based fair pricing • Verified helpers',
        );
      case 'Repair':
        return (
          bgAsset: 'assets/images/cat_repair.jpg',
          badgeAsset: 'assets/images/cat_3d_repair.png',
          c1: const Color(0xFF1D4ED8),
          c2: const Color(0xFF3B82F6),
          footerNote: 'Skilled technicians nearby • Pay only after completion',
        );
      case 'Home':
      case 'Home & Lifestyle':
        return (
          bgAsset: 'assets/images/cat_home.jpg',
          badgeAsset: 'assets/images/cat_3d_home.png',
          c1: const Color(0xFF0F766E),
          c2: const Color(0xFF0EA5E9),
          footerNote: 'Trusted home helpers • Flexible time slots',
        );
      case 'Grocery & Shopping':
      case 'Shopping & Errands':
        return (
          bgAsset: 'assets/images/cat_shopping.jpg',
          badgeAsset: 'assets/images/cat_3d_shopping.png',
          c1: const Color(0xFF4338CA),
          c2: const Color(0xFF6366F1),
          footerNote: 'Fast local errands & deliveries around you',
        );
      case 'Professional':
        return (
          bgAsset: 'assets/images/cat_professional.jpg',
          badgeAsset: 'assets/images/cat_3d_professional.png',
          c1: const Color(0xFF1D4ED8),
          c2: const Color(0xFF4F46E5),
          footerNote: 'Verified pros & remote freelance specialists',
        );
      case 'Care Services':
        return (
          bgAsset: 'assets/images/cat_care.jpg',
          badgeAsset: 'assets/images/cat_3d_care.png',
          c1: const Color(0xFFBE185D),
          c2: const Color(0xFFEC4899),
          footerNote: 'KYC-verified & background-checked caregivers',
        );
      default:
        return (
          bgAsset: 'assets/images/cat_other.jpg',
          badgeAsset: 'assets/images/cat_3d_other_skyline.png',
          c1: const Color(0xFF1E3A8A),
          c2: const Color(0xFF2563EB),
          footerNote: 'Post custom tasks & receive offers quickly',
        );
    }
  }

  List<Color> _squircleGradientFor(String categoryId) {
    switch (categoryId) {
      case 'graphic_design':
      case 'drawing':
      case 'painting':
      case 'beauty':
        return const [Color(0xFFA855F7), Color(0xFFEC4899)];
      case 'web_app_tech':
      case 'tech_support':
      case 'electrician':
        return const [Color(0xFF2563EB), Color(0xFF06B6D4)];
      case 'video_audio_editing':
      case 'cooking':
      case 'photography':
        return const [Color(0xFFF97316), Color(0xFFEF4444)];
      case 'digital_marketing':
      case 'event_help':
      case 'shopping':
        return const [Color(0xFF6366F1), Color(0xFF8B5CF6)];
      case 'business_admin':
      case 'data_entry':
      case 'cleaning':
      case 'gardening':
        return const [Color(0xFF10B981), Color(0xFF06B6D4)];
      case 'delivery':
      case 'moving':
      case 'vehicle':
      case 'repair':
        return const [Color(0xFF0EA5E9), Color(0xFF2563EB)];
      case 'plumbing':
      case 'carpentry':
      case 'laundry':
      case 'household':
        return const [Color(0xFF14B8A6), Color(0xFF3B82F6)];
      case 'child_care':
      case 'elder_care':
      case 'pet_care':
        return const [Color(0xFFEC4899), Color(0xFFF43F5E)];
      default:
        return const [Color(0xFF3B82F6), Color(0xFF6366F1)];
    }
  }

  /// Show Option 5 centered dialog popup with category-specific illustrated
  /// banner background and crisp hairline-divided single-line rows.
  Future<void> _showSubCategorySheet(
    TaskCategoryGroup group, {
    TaskCategoryGroup? parentGroup,
    bool highlightSelected = true,
  }) async {
    // Intercept Delivery and Transport - remove old child category popup and show only Location sheet
    if (group.label == 'Delivery and Transport' ||
        group.label == 'Delivery & Moving' ||
        group.categoryIds.contains('delivery')) {
      setState(() {
        _applySelectedCategory('delivery');
      });
      await DeliveryLocationSheet.show(
        context,
        initialPickupAddress: _pickupAddrCtrl.text.isNotEmpty ? _pickupAddrCtrl.text : null,
        initialPickupLocation: _pickupLocation,
        initialDropAddress: _dropAddrCtrl.text.isNotEmpty ? _dropAddrCtrl.text : null,
        initialDropLocation: _dropLocation,
        initialTitle: _titleCtrl.text.isNotEmpty ? _titleCtrl.text : null,
      );
      return;
    }

    FocusScope.of(context).unfocus();
    final theme = _categoryPopupTheme(group, parentGroup: parentGroup);
    final breadcrumb = parentGroup != null
        ? '${parentGroup.label} › ${group.label}'
        : 'Workmate4u › ${group.label}';
    final subtitle = parentGroup != null
        ? 'Select a freelancer category'
        : 'Select a specific category';

    final selectedCat = await showGeneralDialog<TaskCategory?>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Dismiss',
      barrierColor: Colors.black.withValues(alpha: 0.55),
      transitionDuration: const Duration(milliseconds: 230),
      transitionBuilder: (ctx, anim, _, child) {
        final curved =
            CurvedAnimation(parent: anim, curve: Curves.easeOutCubic);
        return FadeTransition(
          opacity: curved,
          child: ScaleTransition(
            scale: Tween<double>(begin: 0.90, end: 1.0).animate(curved),
            child: child,
          ),
        );
      },
      pageBuilder: (ctx, _, __) {
        final maxH = MediaQuery.of(ctx).size.height - 48;
        return Center(
          child: Container(
            margin: const EdgeInsets.symmetric(horizontal: 14, vertical: 24),
            constraints: BoxConstraints(maxWidth: 440, maxHeight: maxH),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(26),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.22),
                  blurRadius: 36,
                  offset: const Offset(0, 14),
                ),
              ],
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(26),
              child: Material(
                color: Colors.white,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    // ── Illustrated Banner Header with Category Background ──
                    Stack(
                      children: [
                        Positioned.fill(
                          child: Image.asset(
                            theme.bgAsset,
                            fit: BoxFit.cover,
                            errorBuilder: (_, __, ___) => const SizedBox.shrink(),
                          ),
                        ),
                        Positioned.fill(
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              gradient: LinearGradient(
                                begin: Alignment.topLeft,
                                end: Alignment.bottomRight,
                                colors: [
                                  theme.c1.withValues(alpha: 0.88),
                                  theme.c2.withValues(alpha: 0.82),
                                ],
                              ),
                            ),
                          ),
                        ),
                        Positioned(
                          right: 14,
                          bottom: 6,
                          child: IgnorePointer(
                            child: Opacity(
                              opacity: 0.24,
                              child: Image.asset(
                                theme.badgeAsset,
                                width: 88,
                                height: 88,
                                fit: BoxFit.contain,
                                errorBuilder: (_, __, ___) => const SizedBox.shrink(),
                              ),
                            ),
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 14, 16, 26),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  if (parentGroup != null)
                                    GestureDetector(
                                      onTap: () {
                                        Navigator.pop(ctx, null);
                                        _showSubCategorySheet(parentGroup);
                                      },
                                      child: Container(
                                        padding: const EdgeInsets.all(7),
                                        decoration: BoxDecoration(
                                          color: Colors.white.withValues(alpha: 0.20),
                                          shape: BoxShape.circle,
                                        ),
                                        child: const Icon(
                                          Icons.arrow_back_rounded,
                                          color: Colors.white,
                                          size: 18,
                                        ),
                                      ),
                                    )
                                  else
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 10, vertical: 5),
                                      decoration: BoxDecoration(
                                        color: Colors.white.withValues(alpha: 0.20),
                                        borderRadius: BorderRadius.circular(20),
                                      ),
                                      child: Text(
                                        group.icon,
                                        style: const TextStyle(fontSize: 16),
                                      ),
                                    ),
                                  const Spacer(),
                                  GestureDetector(
                                    onTap: () => Navigator.pop(ctx, null),
                                    child: Container(
                                      padding: const EdgeInsets.all(7),
                                      decoration: BoxDecoration(
                                        color: Colors.white.withValues(alpha: 0.20),
                                        shape: BoxShape.circle,
                                      ),
                                      child: const Icon(
                                        Icons.close_rounded,
                                        color: Colors.white,
                                        size: 18,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 10),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 10, vertical: 4),
                                decoration: BoxDecoration(
                                  color: Colors.white.withValues(alpha: 0.18),
                                  borderRadius: BorderRadius.circular(20),
                                  border: Border.all(
                                    color: Colors.white.withValues(alpha: 0.24),
                                  ),
                                ),
                                child: Text(
                                  breadcrumb,
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 11,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                              const SizedBox(height: 8),
                              Text(
                                group.label,
                                style: const TextStyle(
                                  fontSize: 21,
                                  fontWeight: FontWeight.w800,
                                  color: Colors.white,
                                  letterSpacing: -0.3,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                subtitle,
                                style: TextStyle(
                                  fontSize: 12.5,
                                  color: Colors.white.withValues(alpha: 0.88),
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const Positioned(
                          left: 0,
                          right: 0,
                          bottom: 0,
                          child: SizedBox(
                            height: 14,
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                color: Colors.white,
                                borderRadius: BorderRadius.vertical(
                                    top: Radius.circular(22)),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),

                    // ── White Dialog Body ──
                    Flexible(
                      child: Container(
                        color: Colors.white,
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const SizedBox(height: 2),
                              Flexible(
                                child: ListView.separated(
                                  shrinkWrap: true,
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 12, vertical: 4),
                                  itemCount: group.subCategories.length,
                                  separatorBuilder: (_, __) => const Divider(
                                    height: 1,
                                    thickness: 1,
                                    color: Color(0xFFF1F5F9),
                                    indent: 62,
                                    endIndent: 12,
                                  ),
                                  itemBuilder: (_, i) {
                                    final c = group.subCategories[i];
                                    final isFreelancerEntry = c.id == 'freelancer';
                                    final isItemMatched = isFreelancerEntry
                                        ? (_selectedCategory == 'freelancer' ||
                                            TaskCategoryGroup.freelancerChildIds
                                                .contains(_selectedCategory))
                                        : _selectedCategory == c.id;
                                    final sel = highlightSelected && isItemMatched;
                                    final grad = _squircleGradientFor(c.id);
                                    final iconAsset =
                                        TaskCategory.subcatAssetFor(c.id);
                                    return InkWell(
                                      borderRadius: BorderRadius.circular(14),
                                      onTap: () {
                                        if (isFreelancerEntry) {
                                          Navigator.pop(ctx, null);
                                          _showSubCategorySheet(
                                            TaskCategoryGroup.freelancerGroup,
                                            parentGroup: group,
                                          );
                                          return;
                                        }
                                        Navigator.pop(ctx, c);
                                      },
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(
                                            horizontal: 8, vertical: 10),
                                        decoration: BoxDecoration(
                                          color: sel
                                              ? const Color(0xFFEEF2FF)
                                              : Colors.transparent,
                                          borderRadius:
                                              BorderRadius.circular(14),
                                        ),
                                        child: Row(
                                          children: [
                                            Container(
                                              width: 44,
                                              height: 44,
                                              decoration: BoxDecoration(
                                                borderRadius:
                                                    BorderRadius.circular(12),
                                                boxShadow: [
                                                  BoxShadow(
                                                    color: grad.first
                                                        .withValues(alpha: 0.24),
                                                    blurRadius: 8,
                                                    offset: const Offset(0, 3),
                                                  ),
                                                ],
                                              ),
                                              child: iconAsset != null
                                                  ? ClipRRect(
                                                      borderRadius:
                                                          BorderRadius.circular(
                                                              11),
                                                      child: Image.asset(
                                                        iconAsset,
                                                        width: 44,
                                                        height: 44,
                                                        fit: BoxFit.cover,
                                                        errorBuilder: (_, __,
                                                                ___) =>
                                                            Container(
                                                          alignment:
                                                              Alignment.center,
                                                          decoration:
                                                              BoxDecoration(
                                                            gradient:
                                                                LinearGradient(
                                                              begin: Alignment
                                                                  .topLeft,
                                                              end: Alignment
                                                                  .bottomRight,
                                                              colors: grad,
                                                            ),
                                                            borderRadius:
                                                                BorderRadius
                                                                    .circular(
                                                                        11),
                                                          ),
                                                          child: Text(
                                                            c.icon,
                                                            style:
                                                                const TextStyle(
                                                                    fontSize:
                                                                        20),
                                                          ),
                                                        ),
                                                      ),
                                                    )
                                                  : Container(
                                                      alignment:
                                                          Alignment.center,
                                                      decoration: BoxDecoration(
                                                        gradient:
                                                            LinearGradient(
                                                          begin:
                                                              Alignment.topLeft,
                                                          end: Alignment
                                                              .bottomRight,
                                                          colors: grad,
                                                        ),
                                                        borderRadius:
                                                            BorderRadius
                                                                .circular(11),
                                                      ),
                                                      child: Text(
                                                        c.icon,
                                                        style: const TextStyle(
                                                            fontSize: 20),
                                                      ),
                                                    ),
                                            ),
                                            const SizedBox(width: 14),
                                            Expanded(
                                              child: Align(
                                                alignment: Alignment.centerLeft,
                                                child: FittedBox(
                                                  fit: BoxFit.scaleDown,
                                                  alignment:
                                                      Alignment.centerLeft,
                                                  child: Text(
                                                    c.label,
                                                    style: TextStyle(
                                                      fontSize: 14.2,
                                                      fontWeight: sel
                                                          ? FontWeight.w700
                                                          : FontWeight.w600,
                                                      color: sel
                                                          ? AppColors.primaryDark
                                                          : const Color(
                                                              0xFF0F172A),
                                                      letterSpacing: -0.2,
                                                      height: 1.15,
                                                    ),
                                                    maxLines: 1,
                                                    softWrap: false,
                                                  ),
                                                ),
                                              ),
                                            ),
                                            const SizedBox(width: 8),
                                            if (sel && !isFreelancerEntry)
                                              const Icon(
                                                Icons.check_circle_rounded,
                                                size: 22,
                                                color: AppColors.primary,
                                              )
                                            else
                                              Container(
                                                width: 28,
                                                height: 28,
                                                decoration: BoxDecoration(
                                                  color: sel
                                                      ? AppColors.primary
                                                          .withValues(
                                                              alpha: 0.14)
                                                      : const Color(0xFFF1F5F9),
                                                  shape: BoxShape.circle,
                                                ),
                                                child: Icon(
                                                  Icons.chevron_right_rounded,
                                                  size: 18,
                                                  color: sel
                                                      ? AppColors.primary
                                                      : const Color(0xFF64748B),
                                                ),
                                              ),
                                          ],
                                        ),
                                      ),
                                    );
                                  },
                                ),
                              ),
                              Padding(
                                padding: const EdgeInsets.fromLTRB(16, 6, 16, 14),
                                child: Container(
                                  width: double.infinity,
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 12, vertical: 8),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFFF1F5F9),
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                  child: Row(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                      Icon(
                                        (parentGroup != null ||
                                                group.label == 'Freelancer')
                                            ? Icons.public_rounded
                                            : Icons.verified_user_outlined,
                                        size: 14,
                                        color: const Color(0xFF475569),
                                      ),
                                      const SizedBox(width: 6),
                                      Flexible(
                                        child: Text(
                                          theme.footerNote,
                                          style: const TextStyle(
                                            fontSize: 11.5,
                                            fontWeight: FontWeight.w500,
                                            color: Color(0xFF475569),
                                          ),
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ),
                                    ],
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
            ),
          ),
        );
      },
    );

    if (selectedCat != null && mounted) {
      setState(() {
        _applySelectedCategory(selectedCat.id);
      });
      _checkAndEstimateDistance();
      if (_budgetCtrl.text.trim().isNotEmpty) {
        _budgetFieldKey.currentState?.validate();
      }

      // Groceries: Revert CategoryLocationSheet, open Grocery flow directly
      if (Task.isGroceryCategory(selectedCat.id)) {
        await Future.delayed(const Duration(milliseconds: 250));
        if (mounted) {
          await _openGroceryItemPicker();
        }
        return;
      }

      await Future.delayed(const Duration(milliseconds: 250));
      if (mounted) {
        final locData = await CategoryLocationSheet.show(
          context,
          parentGroup: group,
          subCategory: selectedCat,
          initialAddress: _dropAddrCtrl.text.isNotEmpty ? _dropAddrCtrl.text : null,
          initialLocation: _dropLocation ?? _location,
          initialTitle: _titleCtrl.text.isNotEmpty ? _titleCtrl.text : null,
          onLocationConfirmed: (data) {
            setState(() {
              final addr = data['address'] as String? ?? '';
              final loc = data['location'] as LatLng?;
              if (addr.isNotEmpty) {
                _dropAddrCtrl.text = addr;
                _addressCtrl.text = addr;
              }
              if (loc != null) {
                _dropLocation = loc;
                _location = loc;
              }
            });
            _checkAndEstimateDistance();
          },
        );
        if (locData != null && mounted) {
          await _navigateToCategoryPriceBreakdown(
            parentGroup: group,
            subCategory: selectedCat,
            locationData: locData,
          );
        }
      }
    } else if (mounted && _selectedCategory.isEmpty && group.categoryIds.isNotEmpty) {
      setState(() {
        _applySelectedCategory(group.categoryIds.first);
      });
    }
  }

  Future<void> _navigateToCategoryPriceBreakdown({
    required TaskCategoryGroup parentGroup,
    TaskCategory? subCategory,
    required Map<String, dynamic> locationData,
  }) async {
    final addr = locationData['address'] as String? ?? '';
    final loc = locationData['location'] as LatLng?;
    final landmark = locationData['landmark'] as String?;
    final flat = locationData['flat'] as String?;
    final area = locationData['area'] as String?;

    if (addr.isNotEmpty) {
      _dropAddrCtrl.text = addr;
      _addressCtrl.text = addr;
    }
    if (loc != null) {
      _dropLocation = loc;
      _location = loc;
    }

    if (!mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => CategoryPriceBreakdownScreen(
          parentGroup: parentGroup,
          subCategory: subCategory,
          address: addr.isNotEmpty ? addr : (_locationLabel ?? 'Current Location'),
          location: loc ?? _location,
          landmark: landmark,
          flat: flat,
          area: area,
          initialTitle: _titleCtrl.text.isNotEmpty ? _titleCtrl.text : null,
        ),
      ),
    );
  }

  /// Auto-fill description with category-specific prompts/questions.
  /// Only fills if description is empty or still contains the previous template.
  void _autoFillDescription() {
    _compileDescriptionFromForm();
  }

  @override
  void initState() {
    super.initState();
    _savedLocations = StorageService.getSavedLocations();
    _titleCtrl.addListener(_onFreelancerDetailsChanged);
    _additionalNotesCtrl.addListener(_compileDescriptionFromForm);
    _additionalNotesCtrl.addListener(_onFreelancerDetailsChanged);
    _areaCtrl.addListener(_onLocationAreaChanged);
    _pickupAreaCtrl.addListener(_onLocationAreaChanged);
    _dropAreaCtrl.addListener(_onLocationAreaChanged);
    _addressCtrl.addListener(_onLocationAreaChanged);
    _pickupAddrCtrl.addListener(_onLocationAreaChanged);
    _dropAddrCtrl.addListener(_onLocationAreaChanged);
    _dropFocus.addListener(_onDropFocusChanged);
    if (widget.initialGroceryItems != null && widget.initialGroceryItems!.isNotEmpty) {
      _selectedGroceryItems = List.from(widget.initialGroceryItems!);
    }

    final initialCat = widget.initialCategory ?? PostTaskScreen.jumpToCategory;
    final shouldOpenPopup = widget.autoOpenCategoryPopup || PostTaskScreen.autoOpenCategoryPopupSignal;
    final isExplicitParent = widget.isParentCategory || PostTaskScreen.isParentCategorySignal;
    PostTaskScreen.jumpToCategory = null;
    PostTaskScreen.autoOpenCategoryPopupSignal = false;
    PostTaskScreen.isParentCategorySignal = false;

    TaskCategoryGroup? targetGroup;
    bool isParent = isExplicitParent;
    String? resolvedChildCat;

    if (initialCat != null && initialCat.trim().isNotEmpty) {
      final key = initialCat.trim();
      final keyLower = key.toLowerCase();
      final keyNorm = Task.normalizeCategoryKey(key);

      // Check if it's a parent group label (e.g. 'Repair', 'Delivery and Transport', etc.)
      for (final g in TaskCategoryGroup.all) {
        if (g.label.toLowerCase() == keyLower ||
            Task.normalizeCategoryKey(g.label) == keyNorm ||
            ((keyLower == 'repair' || keyNorm == 'repair') && g.label == 'Repair') ||
            ((keyLower == 'delivery' || keyLower == 'delivery and transport' || keyLower == 'delivery & transport') &&
                (g.label == 'Delivery and Transport' || g.label == 'Delivery & Moving'))) {
          targetGroup = g;
          isParent = true;
          break;
        }
      }

      // If not a parent group, find which group contains this child category
      if (targetGroup == null) {
        for (final g in TaskCategoryGroup.all) {
          if (g.containsCategory(keyNorm) || g.containsCategory(keyLower)) {
            targetGroup = g;
            isParent = isExplicitParent;
            resolvedChildCat = g.categoryIds.firstWhere(
              (id) => id.toLowerCase() == keyLower || id == keyNorm,
              orElse: () => keyNorm,
            );
            break;
          }
        }
      }

      // Check freelancer subcategories
      if (targetGroup == null && TaskCategoryGroup.freelancerChildIds.contains(keyNorm)) {
        targetGroup = TaskCategoryGroup.freelancerGroup;
        isParent = false;
        resolvedChildCat = keyNorm;
      }

      // Check repair subcategories
      if (targetGroup == null && Task.isRepairCategory(keyNorm)) {
        targetGroup = TaskCategoryGroup.all.firstWhere((g) => g.label == 'Repair');
        isParent = false;
        resolvedChildCat = keyNorm;
      }

      if (isParent) {
        final isDelivery = targetGroup != null &&
            (targetGroup.label == 'Delivery and Transport' ||
             targetGroup.label == 'Delivery & Moving' ||
             targetGroup.categoryIds.contains('delivery'));
        if (isDelivery) {
          _applySelectedCategory('delivery');
        } else {
          // Parent category (e.g. Repair): do NOT select any child category initially
          _selectedCategory = '';
        }
      } else if (resolvedChildCat != null) {
        _applySelectedCategory(resolvedChildCat);
      } else {
        _applySelectedCategory(keyNorm);
      }
    } else if (Task.isGroceryCategory(_selectedCategory)) {
      _initGroceryDefaults();
    }
    if (_selectedGroceryItems.isNotEmpty) {
      _compileDescriptionFromForm();
    }
    // Auto-fill description with prompts for the default category on first open
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      _autoFillDescription();
      if (!mounted) return;
      // auth reference
      final auth = context.read<AuthProvider>();
      if (!auth.isPosterMode) {
        final switched = await showProfileModeSwitchDialog(
          context,
          targetMode: 'poster',
          title: 'Switch to Poster Profile',
          message:
              'Posting tasks requires a Poster profile. Would you like to switch to Poster mode to post this task?',
          actionLabel: 'Switch to Poster & Continue',
        );
        if (switched != true && mounted) {
          Navigator.of(context).pop();
          return;
        }
      }
      if (shouldOpenPopup && targetGroup != null && mounted) {
        await Future.delayed(const Duration(milliseconds: 280));
        if (mounted) {
          final isDelivery = targetGroup.label == 'Delivery and Transport' ||
              targetGroup.label == 'Delivery & Moving' ||
              targetGroup.categoryIds.contains('delivery');
          if (isDelivery) {
            setState(() {
              _applySelectedCategory('delivery');
            });
            await DeliveryLocationSheet.show(
              context,
              initialPickupAddress: _pickupAddrCtrl.text.isNotEmpty ? _pickupAddrCtrl.text : null,
              initialPickupLocation: _pickupLocation,
              initialDropAddress: _dropAddrCtrl.text.isNotEmpty ? _dropAddrCtrl.text : null,
              initialDropLocation: _dropLocation,
              initialTitle: _titleCtrl.text.isNotEmpty ? _titleCtrl.text : null,
            );
          } else {
            final parentGroup = (targetGroup == TaskCategoryGroup.freelancerGroup)
                ? TaskCategoryGroup.all.firstWhere((g) => g.label == 'Professional')
                : null;
            await _showSubCategorySheet(
              targetGroup,
              parentGroup: parentGroup,
              highlightSelected: !isParent,
            );
          }
        }
      } else if (!shouldOpenPopup &&
          widget.initialCategory != null &&
          Task.isGroceryCategory(widget.initialCategory!) &&
          _selectedGroceryItems.isEmpty &&
          (widget.initialGroceryItems == null || widget.initialGroceryItems!.isEmpty) &&
          mounted) {
        await Future.delayed(const Duration(milliseconds: 350));
        if (mounted && _selectedGroceryItems.isEmpty) {
          await _openGroceryItemPicker();
        }
      } else if (_selectedGroceryItems.isNotEmpty) {
        _safeScrollTo(320.0);
      }
    });
  }

  @override
  void dispose() {
    _titleCtrl.removeListener(_onFreelancerDetailsChanged);
    _additionalNotesCtrl.removeListener(_compileDescriptionFromForm);
    _additionalNotesCtrl.removeListener(_onFreelancerDetailsChanged);
    _areaCtrl.removeListener(_onLocationAreaChanged);
    _pickupAreaCtrl.removeListener(_onLocationAreaChanged);
    _dropAreaCtrl.removeListener(_onLocationAreaChanged);
    _addressCtrl.removeListener(_onLocationAreaChanged);
    _pickupAddrCtrl.removeListener(_onLocationAreaChanged);
    _dropAddrCtrl.removeListener(_onLocationAreaChanged);
    for (final ctrl in _descFormControllers.values) {
      ctrl.dispose();
    }
    for (final fn in _descFormFocusNodes.values) {
      fn.dispose();
    }
    _additionalNotesCtrl.dispose();
    _additionalNotesFocus.dispose();
    _titleCtrl.dispose();
    _descCtrl.dispose();
    _budgetCtrl.dispose();
    _titleFocus.dispose();
    _descFocus.dispose();
    _budgetFocus.dispose();
    _pickupDebounce?.cancel();
    _dropDebounce?.cancel();
    _addressDebounce?.cancel();
    _storeSearchDebounce?.cancel();
    _customStoreCtrl.dispose();
    _storeSearchCtrl.dispose();
    _storeSearchFocus.dispose();
    _pickupFocus.dispose();
    _dropFocus.removeListener(_onDropFocusChanged);
    _dropFocus.dispose();
    _addressFocus.dispose();
    _addressCtrl.dispose();
    _flatNameCtrl.dispose();
    _areaCtrl.dispose();
    _pickupAddrCtrl.dispose();
    _pickupFlatCtrl.dispose();
    _pickupAreaCtrl.dispose();
    _dropAddrCtrl.dispose();
    _dropFlatCtrl.dispose();
    _dropAreaCtrl.dispose();
    _scrollCtrl.dispose();
    super.dispose();
  }

  // ─── Saved Locations helpers ──────────────────────────────────
  void _loadSavedLocations() {
    setState(() => _savedLocations = StorageService.getSavedLocations());
  }

  void _fillFromSaved(Map<String, dynamic> loc) {
    final lat = (loc['lat'] as num?)?.toDouble();
    final lng = (loc['lng'] as num?)?.toDouble();
    setState(() {
      _selectedTaskSavedLocId = loc['id']?.toString();
      _location = (lat != null && lng != null) ? LatLng(lat, lng) : null;
      _locationLabel = loc['address'] as String?;
      _addressCtrl.text = (loc['address'] as String?) ?? '';
      _flatNameCtrl.text = (loc['flat'] as String?) ?? '';
      _areaCtrl.text = (loc['area'] as String?) ?? '';
      _showSavePrompt = false;
    });
  }

  void _selectTaskSavedLocation(Map<String, dynamic> loc) {
    setState(() {
      _selectedTaskSavedLocId = loc['id']?.toString();
    });
    _fillFromSaved(loc);
  }

  IconData _iconForLabel(String label) {
    final l = label.toLowerCase();
    if (l.contains('home') || l.contains('house')) return Icons.home_rounded;
    if (l.contains('work') || l.contains('office')) return Icons.work_rounded;
    return Icons.location_on_rounded;
  }

  Future<void> _showSaveDialog() async {
    // Require at least one text field to have content
    final hasText = _addressCtrl.text.trim().isNotEmpty ||
        _flatNameCtrl.text.trim().isNotEmpty ||
        _areaCtrl.text.trim().isNotEmpty;
    if (!hasText) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text(
              'Please fill in at least the address or area before saving.'),
          duration: Duration(seconds: 2)));
      return;
    }
    final nameCtrl = TextEditingController(text: 'Home');
    String selectedType = 'Home';
    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) => AlertDialog(
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
          title: const Text('Save Address',
              style:
                  TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('Choose a label:',
                    style: TextStyle(fontSize: 12, color: AppColors.gray)),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: ['Home', 'Work', 'Other'].map((t) {
                    final sel = selectedType == t;
                    return GestureDetector(
                      onTap: () => setDlg(() {
                        selectedType = t;
                        if (t != 'Other') {
                          nameCtrl.text = t;
                        } else {
                          nameCtrl.text = '';
                        }
                      }),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 14, vertical: 7),
                        decoration: BoxDecoration(
                          color: sel
                              ? AppColors.primary
                              : AppColors.primary.withValues(alpha: 0.08),
                          borderRadius: BorderRadius.circular(20),
                          border: Border.all(
                              color: AppColors.primary.withValues(
                                  alpha: sel ? 1.0 : 0.3)),
                        ),
                        child: Text(t,
                            style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                                color: sel ? Colors.white : AppColors.primary)),
                      ),
                    );
                  }).toList(),
                ),
                const SizedBox(height: 14),
                TextField(
                  controller: nameCtrl,
                  decoration: InputDecoration(
                    labelText: 'Address name',
                    hintText: selectedType == 'Other' ? 'e.g. Mom\'s place, Gym' : 'e.g. $selectedType',
                    prefixIcon: const Icon(Icons.label_outline),
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('Cancel')),
            ElevatedButton(
                onPressed: () => Navigator.pop(ctx, true),
                style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.primary,
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10))),
                child: const Text('Save')),
          ],
        ),
      ),
    );
    if (saved != true || !mounted) return;
    final label =
        nameCtrl.text.trim().isEmpty ? selectedType : nameCtrl.text.trim();
    await StorageService.addSavedLocation({
      'id': DateTime.now().millisecondsSinceEpoch.toString(),
      'label': label,
      'address': _addressCtrl.text.trim(),
      'flat': _flatNameCtrl.text.trim(),
      'area': _areaCtrl.text.trim(),
      'lat': _location?.latitude,
      'lng': _location?.longitude,
    });
    _loadSavedLocations();
    setState(() => _showSavePrompt = false);
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('\u201c$label\u201d saved!'),
          duration: const Duration(seconds: 2)));
    }
  }

  // ─── Generic save helper used by pickup / drop ───────────────────────────

  // ─── Long-press options (Edit / Remove) for any saved address chip ────────
  Future<void> _addressOptions(Map<String, dynamic> loc) async {
    final action = await showModalBottomSheet<String>(
      context: context,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(height: 8),
            Container(
                width: 36,
                height: 4,
                decoration: BoxDecoration(
                    color: const Color(0xFFCBD5E1),
                    borderRadius: BorderRadius.circular(2))),
            const SizedBox(height: 12),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 4),
              child: Row(children: [
                const Icon(Icons.bookmark_rounded,
                    size: 18, color: AppColors.primary),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(loc['label'] as String? ?? 'Saved',
                      style: const TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 15,
                          color: Color(0xFF1E293B))),
                ),
              ]),
            ),
            if ((loc['address'] as String?)?.isNotEmpty == true)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: Text(loc['address'] as String,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontSize: 12, color: Color(0xFF64748B))),
              ),
            const Divider(height: 20),
            ListTile(
              leading: const Icon(Icons.edit_outlined,
                  color: AppColors.primary),
              title: const Text('Edit address',
                  style: TextStyle(fontWeight: FontWeight.w600)),
              onTap: () => Navigator.pop(ctx, 'edit'),
            ),
            ListTile(
              leading: const Icon(Icons.delete_outline_rounded,
                  color: AppColors.danger),
              title: const Text('Remove',
                  style: TextStyle(
                      fontWeight: FontWeight.w600,
                      color: AppColors.danger)),
              onTap: () => Navigator.pop(ctx, 'delete'),
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
    if (!mounted) return;
    if (action == 'edit') {
      await _editSavedLocation(loc);
    } else if (action == 'delete') {
      await StorageService.deleteSavedLocation(loc['id'] as String);
      _loadSavedLocations();
    }
  }

  Future<void> _editSavedLocation(Map<String, dynamic> loc) async {
    final labelCtrl =
        TextEditingController(text: loc['label'] as String? ?? '');
    final addrCtrl =
        TextEditingController(text: loc['address'] as String? ?? '');
    final flatCtrl =
        TextEditingController(text: loc['flat'] as String? ?? '');
    final areaCtrl =
        TextEditingController(text: loc['area'] as String? ?? '');

    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape:
            RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: const Text('Edit Address',
            style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: labelCtrl,
                decoration: const InputDecoration(
                  labelText: 'Label',
                  hintText: 'e.g. Home, Office',
                  prefixIcon: Icon(Icons.label_outline),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: addrCtrl,
                decoration: const InputDecoration(
                  labelText: 'Address / Landmark',
                  prefixIcon: Icon(Icons.location_on_outlined),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: flatCtrl,
                textCapitalization: TextCapitalization.words,
                decoration: const InputDecoration(
                  labelText: 'Flat / House / Building',
                  prefixIcon: Icon(Icons.home_outlined),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: areaCtrl,
                textCapitalization: TextCapitalization.words,
                decoration: const InputDecoration(
                  labelText: 'Area / Sector / Locality',
                  prefixIcon: Icon(Icons.map_outlined),
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel')),
          ElevatedButton(
              onPressed: () => Navigator.pop(ctx, true),
              style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.primary,
                  foregroundColor: Colors.white,
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10))),
              child: const Text('Save')),
        ],
      ),
    );
    if (saved != true || !mounted) return;
    await StorageService.addSavedLocation({
      'id': loc['id'],
      'label': labelCtrl.text.trim().isEmpty
          ? 'Saved'
          : labelCtrl.text.trim(),
      'address': addrCtrl.text.trim(),
      'flat': flatCtrl.text.trim(),
      'area': areaCtrl.text.trim(),
      'lat': loc['lat'],
      'lng': loc['lng'],
    });
    _loadSavedLocations();
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Address updated!'),
          duration: Duration(seconds: 2)));
    }
  }

  // ─── Generic save helper used by pickup / drop ────────────────────────
  Future<Map<String, dynamic>?> _saveAddressEntry({
    required String address,
    required String flat,
    required String area,
    required double? lat,
    required double? lng,
    required VoidCallback onSaved,
  }) async {
    // Require at least one text field to have content
    if (address.isEmpty && flat.isEmpty && area.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text(
              'Please fill in at least the address or area before saving.'),
          duration: Duration(seconds: 2)));
      return null;
    }
    final nameCtrl = TextEditingController(text: 'Home');
    String selectedType = 'Home';
    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) => AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
          title: const Text('Save Address',
              style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('Choose a label:',
                    style: TextStyle(fontSize: 12, color: AppColors.gray)),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: ['Home', 'Work', 'Other'].map((t) {
                    final sel = selectedType == t;
                    return GestureDetector(
                      onTap: () => setDlg(() {
                        selectedType = t;
                        if (t != 'Other') {
                          nameCtrl.text = t;
                        } else {
                          nameCtrl.text = '';
                        }
                      }),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
                        decoration: BoxDecoration(
                          color: sel ? AppColors.primary : AppColors.primary.withValues(alpha: 0.08),
                          borderRadius: BorderRadius.circular(20),
                          border: Border.all(color: AppColors.primary.withValues(alpha: sel ? 1.0 : 0.3)),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              t == 'Home'
                                  ? Icons.home_rounded
                                  : (t == 'Work' ? Icons.work_rounded : Icons.location_on_rounded),
                              size: 14,
                              color: sel ? Colors.white : AppColors.primary,
                            ),
                            const SizedBox(width: 4),
                            Text(t,
                                style: TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w600,
                                    color: sel ? Colors.white : AppColors.primary)),
                          ],
                        ),
                      ),
                    );
                  }).toList(),
                ),
                const SizedBox(height: 14),
                TextField(
                  controller: nameCtrl,
                  decoration: InputDecoration(
                    labelText: 'Address name',
                    hintText: selectedType == 'Other' ? 'e.g. Mom\'s place, Gym' : 'e.g. $selectedType',
                    prefixIcon: const Icon(Icons.label_outline),
                  ),
                ),
                if (address.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  Text(
                    address,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 11, color: Color(0xFF64748B)),
                  ),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('Cancel')),
            ElevatedButton(
                onPressed: () => Navigator.pop(ctx, true),
                style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.primary,
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10))),
                child: const Text('Save')),
          ],
        ),
      ),
    );
    if (saved != true || !mounted) return null;
    final label = nameCtrl.text.trim().isEmpty ? selectedType : nameCtrl.text.trim();
    final newLoc = {
      'id': DateTime.now().millisecondsSinceEpoch.toString(),
      'label': label,
      'address': address,
      'flat': flat,
      'area': area,
      'lat': lat,
      'lng': lng,
    };
    await StorageService.addSavedLocation(newLoc);
    _loadSavedLocations();
    onSaved();
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('\u201c$label\u201d saved!'),
          duration: const Duration(seconds: 2)));
    }
    return newLoc;
  }

  void _fillPickupFromSaved(Map<String, dynamic> loc) {
    final lat = (loc['lat'] as num?)?.toDouble();
    final lng = (loc['lng'] as num?)?.toDouble();
    setState(() {
      if (lat != null && lng != null) {
        _pickupLocation = LatLng(lat, lng);
        _location ??= _pickupLocation;
      }
      _pickupAddrCtrl.text = (loc['address'] as String?) ?? '';
      _pickupFlatCtrl.text = (loc['flat'] as String?) ?? '';
      _pickupAreaCtrl.text = (loc['area'] as String?) ?? '';
      _showPickupSavePrompt = false;
    });
    _recalcDistance();
  }

  void _fillDropFromSaved(Map<String, dynamic> loc) {
    final lat = (loc['lat'] as num?)?.toDouble();
    final lng = (loc['lng'] as num?)?.toDouble();
    setState(() {
      if (lat != null && lng != null) _dropLocation = LatLng(lat, lng);
      _dropAddrCtrl.text = (loc['address'] as String?) ?? '';
      _dropFlatCtrl.text = (loc['flat'] as String?) ?? '';
      _dropAreaCtrl.text = (loc['area'] as String?) ?? '';
      _showDropSavePrompt = false;
    });
    _recalcDistance();
  }

  Future<void> _saveGroceryDeliveryLocation() async {
    final addr = _dropAddrCtrl.text.trim();
    if (addr.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Please enter or pick a delivery address first to save.'),
          duration: Duration(seconds: 2),
        ),
      );
      return;
    }

    double? lat = _dropLocation?.latitude;
    double? lng = _dropLocation?.longitude;
    if (lat == null || lng == null) {
      try {
        final geocoded = await LocationSearchService.geocodeAddress(addr);
        if (geocoded != null) {
          lat = geocoded.latitude;
          lng = geocoded.longitude;
          if (mounted) {
            setState(() {
              _dropLocation = geocoded;
            });
          }
        }
      } catch (_) {}
    }

    final savedLoc = await _saveAddressEntry(
      address: addr,
      flat: _dropFlatCtrl.text.trim(),
      area: _dropAreaCtrl.text.trim(),
      lat: lat,
      lng: lng,
      onSaved: () {
        setState(() {});
      },
    );

    if (savedLoc != null && mounted) {
      setState(() {
        _selectedGrocerySavedLocId = savedLoc['id']?.toString();
      });
    }
  }

  void _selectGrocerySavedLocation(Map<String, dynamic> loc) {
    setState(() {
      _selectedGrocerySavedLocId = loc['id']?.toString();
    });
    _fillGroceryDropFromSaved(loc);
  }

  Future<void> _fillGroceryDropFromSaved(Map<String, dynamic> loc) async {
    _fillDropFromSaved(loc);
    _userPickedStoreManually = false;
    if (_dropLocation == null && _dropAddrCtrl.text.trim().isNotEmpty) {
      try {
        final geocoded = await LocationSearchService.geocodeAddress(_dropAddrCtrl.text.trim());
        if (geocoded != null && mounted) {
          setState(() {
            _dropLocation = geocoded;
          });
        }
      } catch (_) {}
    }
    _updateSuggestedStoresForDrop(_dropAddrCtrl.text, _dropLocation);
  }

  void _showManageSavedLocationsSheet() {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) => SafeArea(
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Center(
                  child: Container(
                    width: 36,
                    height: 4,
                    decoration: BoxDecoration(
                      color: const Color(0xFFCBD5E1),
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                const Text(
                  'Manage Saved Locations',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: Color(0xFF0F172A)),
                ),
                const SizedBox(height: 4),
                const Text(
                  'Select, edit, or remove your saved addresses',
                  style: TextStyle(fontSize: 12, color: Color(0xFF64748B)),
                ),
                const SizedBox(height: 16),
                if (_savedLocations.isEmpty)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 20),
                    child: Center(
                      child: Text('No saved locations yet.', style: TextStyle(color: Color(0xFF94A3B8))),
                    ),
                  )
                else
                  Flexible(
                    child: ListView.separated(
                      shrinkWrap: true,
                      itemCount: _savedLocations.length,
                      separatorBuilder: (_, __) => const Divider(height: 1),
                      itemBuilder: (_, i) {
                        final loc = _savedLocations[i];
                        return ListTile(
                          contentPadding: EdgeInsets.zero,
                          leading: Container(
                            padding: const EdgeInsets.all(8),
                            decoration: BoxDecoration(
                              color: const Color(0xFFEFF6FF),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Icon(_iconForLabel(loc['label'] as String? ?? ''), size: 18, color: const Color(0xFF2563EB)),
                          ),
                          title: Text(
                            loc['label'] as String? ?? 'Saved',
                            style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700),
                          ),
                          subtitle: Text(
                            loc['address'] as String? ?? '',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 11.5, color: Color(0xFF64748B)),
                          ),
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              IconButton(
                                icon: const Icon(Icons.edit_outlined, size: 18, color: Color(0xFF2563EB)),
                                onPressed: () async {
                                  await _editSavedLocation(loc);
                                  setSheetState(() {});
                                  setState(() {});
                                },
                              ),
                              IconButton(
                                icon: const Icon(Icons.delete_outline_rounded, size: 18, color: Color(0xFFDC2626)),
                                onPressed: () async {
                                  await StorageService.deleteSavedLocation(loc['id'] as String);
                                  _loadSavedLocations();
                                  if (_selectedGrocerySavedLocId == loc['id']?.toString()) {
                                    _selectedGrocerySavedLocId = null;
                                  }
                                  if (_selectedTaskSavedLocId == loc['id']?.toString()) {
                                    _selectedTaskSavedLocId = null;
                                  }
                                  setSheetState(() {});
                                  setState(() {});
                                },
                              ),
                            ],
                          ),
                          onTap: () {
                            Navigator.pop(ctx);
                            if (Task.isGroceryCategory(_selectedCategory)) {
                              _selectGrocerySavedLocation(loc);
                            } else {
                              _selectTaskSavedLocation(loc);
                            }
                          },
                        );
                      },
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildGrocerySavedLocationsDropdown() {
    Map<String, dynamic>? selectedLoc;
    if (_selectedGrocerySavedLocId != null) {
      try {
        selectedLoc = _savedLocations.firstWhere(
          (l) => l['id']?.toString() == _selectedGrocerySavedLocId,
        );
      } catch (_) {}
    }
    if (selectedLoc == null && _dropAddrCtrl.text.trim().isNotEmpty) {
      try {
        selectedLoc = _savedLocations.firstWhere(
          (l) =>
              (l['address'] as String? ?? '').trim().toLowerCase() ==
              _dropAddrCtrl.text.trim().toLowerCase(),
        );
        _selectedGrocerySavedLocId = selectedLoc['id']?.toString();
      } catch (_) {}
    }

    final hasSaved = _savedLocations.isNotEmpty;

    return Theme(
      data: Theme.of(context).copyWith(
        popupMenuTheme: PopupMenuThemeData(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
            side: const BorderSide(color: Color(0xFFCBD5E1), width: 1),
          ),
          color: Colors.white,
          elevation: 6,
        ),
      ),
      child: PopupMenuButton<String>(
        tooltip: 'Select Saved Location',
        offset: const Offset(0, 48),
        onSelected: (val) async {
          if (val == '__save_new__') {
            await _saveGroceryDeliveryLocation();
          } else if (val == '__manage__') {
            _showManageSavedLocationsSheet();
          } else {
            try {
              final loc = _savedLocations.firstWhere((l) => l['id']?.toString() == val);
              _selectGrocerySavedLocation(loc);
            } catch (_) {}
          }
        },
        itemBuilder: (context) {
          final List<PopupMenuEntry<String>> items = [];

          // Header
          items.add(
            const PopupMenuItem<String>(
              enabled: false,
              height: 36,
              child: Row(
                children: [
                  Icon(Icons.bookmark_rounded, size: 15, color: Color(0xFF2563EB)),
                  SizedBox(width: 8),
                  Text(
                    'SAVED LOCATIONS',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w800,
                      color: Color(0xFF475569),
                      letterSpacing: 0.5,
                    ),
                  ),
                ],
              ),
            ),
          );
          items.add(const PopupMenuDivider(height: 1));

          if (!hasSaved) {
            items.add(
              const PopupMenuItem<String>(
                enabled: false,
                height: 44,
                child: Padding(
                  padding: EdgeInsets.symmetric(vertical: 2),
                  child: Text(
                    'No saved locations yet.\nTap below to save current address.',
                    style: TextStyle(fontSize: 11.5, color: Color(0xFF94A3B8)),
                  ),
                ),
              ),
            );
          } else {
            for (final loc in _savedLocations) {
              final id = loc['id']?.toString() ?? '';
              final label = loc['label'] as String? ?? 'Saved';
              final addr = loc['address'] as String? ?? '';
              final isSelected = selectedLoc != null && selectedLoc['id']?.toString() == id;

              IconData icon = Icons.location_on_rounded;
              Color iconColor = const Color(0xFF64748B);
              final l = label.toLowerCase();
              if (l.contains('home')) {
                icon = Icons.home_rounded;
                iconColor = const Color(0xFF2563EB);
              } else if (l.contains('work') || l.contains('office')) {
                icon = Icons.work_rounded;
                iconColor = const Color(0xFF0D9488);
              } else {
                icon = Icons.pin_drop_rounded;
                iconColor = const Color(0xFFE11D48);
              }

              items.add(
                PopupMenuItem<String>(
                  value: id,
                  height: 48,
                  child: Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(6),
                        decoration: BoxDecoration(
                          color: iconColor.withValues(alpha: 0.1),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Icon(icon, size: 16, color: iconColor),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Text(
                              label,
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: isSelected ? FontWeight.w800 : FontWeight.w600,
                                color: isSelected ? const Color(0xFF0F172A) : const Color(0xFF334155),
                              ),
                            ),
                            if (addr.isNotEmpty)
                              Text(
                                addr,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontSize: 11, color: Color(0xFF64748B)),
                              ),
                          ],
                        ),
                      ),
                      if (isSelected)
                        const Icon(Icons.check_circle_rounded, size: 18, color: Color(0xFF16A34A)),
                    ],
                  ),
                ),
              );
            }
          }

          items.add(const PopupMenuDivider(height: 1));

          // Save current address action
          items.add(
            PopupMenuItem<String>(
              value: '__save_new__',
              height: 44,
              child: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(5),
                    decoration: BoxDecoration(
                      color: const Color(0xFFEFF6FF),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: const Icon(Icons.add_location_alt_rounded, size: 16, color: Color(0xFF2563EB)),
                  ),
                  const SizedBox(width: 10),
                  const Expanded(
                    child: Text(
                      '+ Save Address (Home, Work, Other)',
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                        color: Color(0xFF2563EB),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          );

          if (hasSaved) {
            items.add(
              PopupMenuItem<String>(
                value: '__manage__',
                height: 40,
                child: Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(5),
                      decoration: BoxDecoration(
                        color: const Color(0xFFF1F5F9),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: const Icon(Icons.settings_outlined, size: 15, color: Color(0xFF64748B)),
                    ),
                    const SizedBox(width: 10),
                    const Text(
                      'Manage Saved Locations...',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: Color(0xFF64748B),
                      ),
                    ),
                  ],
                ),
              ),
            );
          }

          return items;
        },
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: selectedLoc != null ? const Color(0xFF93C5FD) : const Color(0xFFCBD5E1),
              width: selectedLoc != null ? 1.4 : 1.0,
            ),
          ),
          child: Row(
            children: [
              Icon(
                selectedLoc != null
                    ? _iconForLabel(selectedLoc['label'] as String? ?? 'Other')
                    : Icons.bookmark_outline_rounded,
                size: 17,
                color: selectedLoc != null ? const Color(0xFF2563EB) : const Color(0xFF64748B),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            selectedLoc != null ? 'SAVED LOCATION' : 'SAVED LOCATIONS',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 9.5,
                              fontWeight: FontWeight.w800,
                              color: Color(0xFF64748B),
                              letterSpacing: 0.3,
                            ),
                          ),
                        ),
                        if (selectedLoc != null) ...[
                          const SizedBox(width: 6),
                          Flexible(
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                              decoration: BoxDecoration(
                                color: const Color(0xFFEFF6FF),
                                borderRadius: BorderRadius.circular(4),
                                border: Border.all(color: const Color(0xFFBFDBFE)),
                              ),
                              child: Text(
                                selectedLoc['label'] as String? ?? 'Saved',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 9.5,
                                  fontWeight: FontWeight.w800,
                                  color: Color(0xFF2563EB),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      selectedLoc != null
                          ? (selectedLoc['address'] as String? ?? selectedLoc['label'] as String? ?? '')
                          : (hasSaved
                              ? 'Choose from Home, Work, Other'
                              : 'Tap to save delivery location'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: selectedLoc != null ? FontWeight.w700 : FontWeight.w500,
                        color: selectedLoc != null ? const Color(0xFF0F172A) : const Color(0xFF64748B),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 6),
              if (selectedLoc != null)
                GestureDetector(
                  onTap: () {
                    setState(() {
                      _selectedGrocerySavedLocId = null;
                    });
                  },
                  child: Container(
                    padding: const EdgeInsets.all(2),
                    decoration: BoxDecoration(
                      color: const Color(0xFFF1F5F9),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: const Icon(Icons.close_rounded, size: 14, color: Color(0xFF64748B)),
                  ),
                ),
              const SizedBox(width: 4),
              const Icon(Icons.arrow_drop_down_rounded, size: 22, color: Color(0xFF475569)),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildTaskSavedLocationsDropdown() {
    Map<String, dynamic>? selectedLoc;
    if (_selectedTaskSavedLocId != null) {
      try {
        selectedLoc = _savedLocations.firstWhere(
          (l) => l['id']?.toString() == _selectedTaskSavedLocId,
        );
      } catch (_) {}
    }
    if (selectedLoc == null && _addressCtrl.text.trim().isNotEmpty) {
      try {
        selectedLoc = _savedLocations.firstWhere(
          (l) =>
              (l['address'] as String? ?? '').trim().toLowerCase() ==
              _addressCtrl.text.trim().toLowerCase(),
        );
        _selectedTaskSavedLocId = selectedLoc['id']?.toString();
      } catch (_) {}
    }

    final hasSaved = _savedLocations.isNotEmpty;

    return Theme(
      data: Theme.of(context).copyWith(
        popupMenuTheme: PopupMenuThemeData(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
            side: const BorderSide(color: Color(0xFFCBD5E1), width: 1),
          ),
          color: Colors.white,
          elevation: 6,
        ),
      ),
      child: PopupMenuButton<String>(
        tooltip: 'Select Saved Location',
        offset: const Offset(0, 48),
        onSelected: (val) async {
          if (val == '__save_new__') {
            await _showSaveDialog();
          } else if (val == '__manage__') {
            _showManageSavedLocationsSheet();
          } else {
            try {
              final loc = _savedLocations.firstWhere((l) => l['id']?.toString() == val);
              _selectTaskSavedLocation(loc);
            } catch (_) {}
          }
        },
        itemBuilder: (context) {
          final List<PopupMenuEntry<String>> items = [];

          items.add(
            const PopupMenuItem<String>(
              enabled: false,
              height: 36,
              child: Row(
                children: [
                  Icon(Icons.bookmark_rounded, size: 15, color: Color(0xFF2563EB)),
                  SizedBox(width: 8),
                  Text(
                    'SAVED LOCATIONS',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w800,
                      color: Color(0xFF475569),
                      letterSpacing: 0.5,
                    ),
                  ),
                ],
              ),
            ),
          );
          items.add(const PopupMenuDivider(height: 1));

          if (!hasSaved) {
            items.add(
              const PopupMenuItem<String>(
                enabled: false,
                height: 44,
                child: Padding(
                  padding: EdgeInsets.symmetric(vertical: 2),
                  child: Text(
                    'No saved locations yet.\nTap below to save current address.',
                    style: TextStyle(fontSize: 11.5, color: Color(0xFF94A3B8)),
                  ),
                ),
              ),
            );
          } else {
            for (final loc in _savedLocations) {
              final id = loc['id']?.toString() ?? '';
              final label = loc['label'] as String? ?? 'Saved';
              final addr = loc['address'] as String? ?? '';
              final isSelected = selectedLoc != null && selectedLoc['id']?.toString() == id;

              IconData icon = Icons.location_on_rounded;
              Color iconColor = const Color(0xFF64748B);
              final l = label.toLowerCase();
              if (l.contains('home')) {
                icon = Icons.home_rounded;
                iconColor = const Color(0xFF2563EB);
              } else if (l.contains('work') || l.contains('office')) {
                icon = Icons.work_rounded;
                iconColor = const Color(0xFF0D9488);
              } else {
                icon = Icons.pin_drop_rounded;
                iconColor = const Color(0xFFE11D48);
              }

              items.add(
                PopupMenuItem<String>(
                  value: id,
                  height: 48,
                  child: Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(6),
                        decoration: BoxDecoration(
                          color: iconColor.withValues(alpha: 0.1),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Icon(icon, size: 16, color: iconColor),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Text(
                              label,
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: isSelected ? FontWeight.w800 : FontWeight.w600,
                                color: isSelected ? const Color(0xFF0F172A) : const Color(0xFF334155),
                              ),
                            ),
                            if (addr.isNotEmpty)
                              Text(
                                addr,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontSize: 11, color: Color(0xFF64748B)),
                              ),
                          ],
                        ),
                      ),
                      if (isSelected)
                        const Icon(Icons.check_circle_rounded, size: 18, color: Color(0xFF16A34A)),
                    ],
                  ),
                ),
              );
            }
          }

          items.add(const PopupMenuDivider(height: 1));

          items.add(
            PopupMenuItem<String>(
              value: '__save_new__',
              height: 44,
              child: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(5),
                    decoration: BoxDecoration(
                      color: const Color(0xFFEFF6FF),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: const Icon(Icons.add_location_alt_rounded, size: 16, color: Color(0xFF2563EB)),
                  ),
                  const SizedBox(width: 10),
                  const Expanded(
                    child: Text(
                      '+ Save Address (Home, Work, Other)',
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                        color: Color(0xFF2563EB),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          );

          if (hasSaved) {
            items.add(
              PopupMenuItem<String>(
                value: '__manage__',
                height: 40,
                child: Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(5),
                      decoration: BoxDecoration(
                        color: const Color(0xFFF1F5F9),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: const Icon(Icons.settings_outlined, size: 15, color: Color(0xFF64748B)),
                    ),
                    const SizedBox(width: 10),
                    const Text(
                      'Manage Saved Locations...',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: Color(0xFF64748B),
                      ),
                    ),
                  ],
                ),
              ),
            );
          }

          return items;
        },
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: selectedLoc != null ? const Color(0xFF93C5FD) : const Color(0xFFCBD5E1),
              width: selectedLoc != null ? 1.4 : 1.0,
            ),
          ),
          child: Row(
            children: [
              Icon(
                selectedLoc != null
                    ? _iconForLabel(selectedLoc['label'] as String? ?? 'Other')
                    : Icons.bookmark_outline_rounded,
                size: 17,
                color: selectedLoc != null ? const Color(0xFF2563EB) : const Color(0xFF64748B),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            selectedLoc != null ? 'SAVED LOCATION' : 'SAVED LOCATIONS',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 9.5,
                              fontWeight: FontWeight.w800,
                              color: Color(0xFF64748B),
                              letterSpacing: 0.3,
                            ),
                          ),
                        ),
                        if (selectedLoc != null) ...[
                          const SizedBox(width: 6),
                          Flexible(
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                              decoration: BoxDecoration(
                                color: const Color(0xFFEFF6FF),
                                borderRadius: BorderRadius.circular(4),
                                border: Border.all(color: const Color(0xFFBFDBFE)),
                              ),
                              child: Text(
                                selectedLoc['label'] as String? ?? 'Saved',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 9.5,
                                  fontWeight: FontWeight.w800,
                                  color: Color(0xFF2563EB),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      selectedLoc != null
                          ? (selectedLoc['address'] as String? ?? selectedLoc['label'] as String? ?? '')
                          : (hasSaved
                              ? 'Choose from Home, Work, Other'
                              : 'Tap to save task location'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: selectedLoc != null ? FontWeight.w700 : FontWeight.w500,
                        color: selectedLoc != null ? const Color(0xFF0F172A) : const Color(0xFF64748B),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 6),
              if (selectedLoc != null)
                GestureDetector(
                  onTap: () {
                    setState(() {
                      _selectedTaskSavedLocId = null;
                    });
                  },
                  child: Container(
                    padding: const EdgeInsets.all(2),
                    decoration: BoxDecoration(
                      color: const Color(0xFFF1F5F9),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: const Icon(Icons.close_rounded, size: 14, color: Color(0xFF64748B)),
                  ),
                ),
              const SizedBox(width: 4),
              const Icon(Icons.arrow_drop_down_rounded, size: 22, color: Color(0xFF475569)),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _getLocation() async {
    setState(() => _gettingLocation = true);
    final loc = await LocationService.getCurrentLocation();
    if (!mounted) return;
    if (loc == null) {
      setState(() => _gettingLocation = false);
      if (!mounted) return;
      // Distinguish: permission denied vs GPS signal unavailable
      final perm = await Geolocator.checkPermission();
      if (!mounted) return;
      final msg = (perm == LocationPermission.denied || perm == LocationPermission.deniedForever)
          ? 'Location permission denied. Please allow in Settings.'
          : 'Unable to get GPS. Make sure location is ON and try again.';
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(msg),
          action: (perm == LocationPermission.deniedForever)
              ? const SnackBarAction(
                  label: 'Settings',
                  onPressed: Geolocator.openAppSettings,
                )
              : null,
        ),
      );
      return;
    }
    setState(() {
      _location = loc;
      _locationLabel = null;
      _gettingLocation = false;
      _showSavePrompt = true; // offer to save
    });
    try {
      final places = await placemarkFromCoordinates(loc.latitude, loc.longitude)
          .timeout(const Duration(seconds: 6));
      if (mounted && places.isNotEmpty) {
        final p = places.first;
        final parts = [p.name, p.subLocality, p.locality]
            .where((s) => s != null && s.isNotEmpty)
            .map((s) => s!)
            .toList();
        final addr = parts.isEmpty ? null : parts.join(', ');
        if (mounted) {
          setState(() => _locationLabel = addr);
          if (!_isDelivery && _addressCtrl.text.isEmpty && addr != null) {
            _addressCtrl.text = addr;
          }
          _syncAreaBudgetIfAuto();
        }
      }
    } catch (_) {}
  }

  Future<void> _pickLocationFromMap() async {
    final result = await Navigator.push<Map<String, dynamic>>(
      context,
      MaterialPageRoute(
        builder: (_) => MapLocationPicker(initialLocation: _location),
        fullscreenDialog: true,
      ),
    );
    if (result != null && mounted) {
      final addr = result['address'] as String?;
      setState(() {
        _location = result['location'] as LatLng;
        _locationLabel = addr;
        if (!_isDelivery && addr != null) _addressCtrl.text = addr;
        _showSavePrompt = true; // offer to save
      });
      _syncAreaBudgetIfAuto();
    }
  }

  Future<void> _pickMapForPickup() async {
    final result = await Navigator.push<Map<String, dynamic>>(
      context,
      MaterialPageRoute(
        builder: (_) =>
            MapLocationPicker(initialLocation: _pickupLocation ?? _location),
        fullscreenDialog: true,
      ),
    );
    if (result != null && mounted) {
      final addr = result['address'] as String?;
      setState(() {
        _pickupLocation = result['location'] as LatLng;
        _location ??= _pickupLocation;
        if (addr != null && addr.isNotEmpty) _pickupAddrCtrl.text = addr;
        _showPickupSavePrompt = true;
      });
      _recalcDistance();
    }
  }

  Future<void> _pickMapForDrop() async {
    final result = await Navigator.push<Map<String, dynamic>>(
      context,
      MaterialPageRoute(
        builder: (_) =>
            MapLocationPicker(initialLocation: _dropLocation ?? _location),
        fullscreenDialog: true,
      ),
    );
    if (result != null && mounted) {
      final addr = result['address'] as String?;
      setState(() {
        _dropLocation = result['location'] as LatLng;
        if (addr != null && addr.isNotEmpty) _dropAddrCtrl.text = addr;
        _showDropSavePrompt = true;
      });
      _recalcDistance();
    }
  }

  Future<void> _getGpsForPickup() async {
    setState(() => _gettingPickupGps = true);
    final loc = await LocationService.getCurrentLocation();
    if (!mounted) return;
    if (loc == null) {
      setState(() => _gettingPickupGps = false);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
            content: Text('Could not get GPS. Enable location permission.')),
      );
      return;
    }
    setState(() {
      _pickupLocation = loc;
      _location ??= loc;
    });
    _recalcDistance();
    try {
      final places = await placemarkFromCoordinates(loc.latitude, loc.longitude)
          .timeout(const Duration(seconds: 6));
      if (mounted && places.isNotEmpty) {
        final p = places.first;
        final parts = [p.name, p.subLocality, p.locality]
            .where((s) => s != null && s.isNotEmpty)
            .map((s) => s!)
            .toList();
        final addr = parts.isEmpty ? null : parts.join(', ');
        if (mounted) {
          setState(() { _gettingPickupGps = false; _showPickupSavePrompt = true; });
          if (addr != null) _pickupAddrCtrl.text = addr;
        }
      } else {
        if (mounted) setState(() => _gettingPickupGps = false);
      }
    } catch (_) {
      if (mounted) setState(() => _gettingPickupGps = false);
    }
  }

  Future<void> _getGpsForDrop() async {
    setState(() => _gettingDropGps = true);
    final loc = await LocationService.getCurrentLocation();
    if (!mounted) return;
    if (loc == null) {
      setState(() => _gettingDropGps = false);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
            content: Text('Could not get GPS. Enable location permission.')),
      );
      return;
    }
    setState(() => _dropLocation = loc);
    _recalcDistance();
    try {
      final places = await placemarkFromCoordinates(loc.latitude, loc.longitude)
          .timeout(const Duration(seconds: 6));
      if (mounted && places.isNotEmpty) {
        final p = places.first;
        final parts = [p.name, p.subLocality, p.locality]
            .where((s) => s != null && s.isNotEmpty)
            .map((s) => s!)
            .toList();
        final addr = parts.isEmpty ? null : parts.join(', ');
        if (mounted) {
          setState(() { _gettingDropGps = false; _showDropSavePrompt = true; });
          if (addr != null) _dropAddrCtrl.text = addr;
        }
      } else {
        if (mounted) setState(() => _gettingDropGps = false);
      }
    } catch (_) {
      if (mounted) setState(() => _gettingDropGps = false);
    }
  }

  /// Returns a rejection reason string if content is flagged, or null if OK.
  // ─── Task title validation: ban gibberish + bad/illegal words ──────────────
  static String? _validateTaskTitle(String? value) {
    if (value == null) return 'Min 5 characters';
    final v = value.trim();
    if (v.length < 5) return 'Min 5 characters';

    final lower = v.toLowerCase();

    // 1. Bad / illegal / offensive words
    const badWords = [
      'fuck', 'shit', 'bitch', 'bastard', 'asshole', 'dick', 'pussy',
      'cunt', 'whore', 'slut', 'nigger', 'faggot', 'retard', 'sex',
      'porn', 'nude', 'rape', 'kill', 'murder', 'bomb', 'drug',
      'cocaine', 'heroin', 'weed', 'ganja', 'terrorist', 'jihad',
      'chutiya', 'madarchod', 'bhenchod', 'bhosdike', 'randi',
      'gaandu', 'harami', 'saala', 'kamina', 'kutte',
    ];
    for (final word in badWords) {
      if (lower.contains(word)) {
        return 'Task name contains inappropriate words. Please use a proper title.';
      }
    }

    // 1b. Scam / fraud / crypto / loan keywords — not allowed as task titles
    const scamWords = [
      // Cryptocurrency & Bitcoin scams
      'crypto', 'bitcoin', 'btc', 'usdt', 'ethereum', 'eth',
      'litecoin', 'dogecoin', 'doge', 'nft', 'binance', 'tether',
      'xrp', 'bnb', 'shiba', 'solana', 'altcoin', 'defi', 'web3',
      'blockchain invest', 'coin invest', 'token invest',
      'rug pull', 'crypto doubler', 'recovery agent',
      'airdrop claim', 'airdrop', 'pump and dump', 'pump dump',
      'wallet validation', 'seed phrase', 'mining pool',
      'crypto recovery', 'bitcoin recovery', 'wallet recovery',
      // Loans & financial scams
      'loan', 'earn', 'earning', 'loans', 'instant loan', 'quick loan', 'easy loan',
      'personal loan', 'business loan', 'money lend', 'lending money',
      'no credit check', 'guaranteed approval', 'upfront deposit',
      'payday relief', 'debt erasure', 'pre-approved offer',
      'processing fee', 'pre approved',
      // Fraud / scam indicators
      'fraud', 'scam', 'phishing', 'phishing link', 'ponzi', 'pyramid scheme',
      'mlm', 'cheat', 'cheating', 'black money', 'money double',
      'double money', 'invest now', 'guaranteed return', 'guaranteed profit',
      'guaranteed returns', 'get rich quick', 'easy money', 'fast money',
      'make money fast', 'earn money fast', 'money mule', 'money transfer fraud',
      'advance fee', 'lottery win', 'prize money',
      'spoofed website', 'identity theft', 'impersonation',
      'social engineering', 'malware attachment', 'credential stuffing',
      'account takeover', 'unauthorized charge',
      // High-urgency & manipulation
      'act immediately', 'account suspended', 'legal action',
      'arrest warrant', 'irs penalty', 'compromised ssn', 'secure vault',
      // Cyber scams & hacking
      'hack', 'hacking', 'hacker', 'ddos', 'ransomware', 'spyware',
      'keylogger', 'trojan', 'botnet', 'dark web', 'darkweb',
      'deepweb', 'deep web', 'tor browser', 'exploit kit',
      'zero day', 'remote access tool', 'rat tool',
      'sim swap', 'sim swapping', 'vishing', 'smishing',
      'fake invoice', 'invoice scam', 'business email compromise',
      'tech support scam', 'remote desktop scam',
      // Network marketing & MLM
      'network marketing', 'direct selling', 'downline', 'upline',
      'referral income', 'passive income scheme', 'matrix plan',
      'binary plan', 'chain letter', 'referral chain',
      'join my team', 'work from home scheme', 'be your own boss scheme',
      'unlimited earning', 'residual income scheme',
      // Drugs & narcotics
      'marijuana', 'cannabis', 'hash', 'hashish', 'ganja', 'charas',
      'smack', 'brown sugar', 'opium', 'afeem', 'meth', 'methamphetamine',
      'amphetamine', 'ecstasy', 'mdma', 'lsd', 'acid trip',
      'coke', 'crack cocaine', 'crystal meth', 'ice drug',
      'tramadol', 'ketamine', 'fentanyl', 'xanax dealer',
      'weed dealer', 'drug dealer', 'narcotic', 'narcotics',
      'substance abuse', 'buy weed', 'sell weed', 'buy drugs', 'sell drugs',
    ];
    for (final word in scamWords) {
      if (lower.contains(word)) {
        return 'Task titles related to crypto, loans, fraud, or financial scams are not allowed.';
      }
    }

    // 2. Keyboard gibberish patterns
    const gibberishPatterns = [
      'qwerty', 'asdf', 'zxcv', 'qwer', 'asdfgh', 'zxcvbn',
      'qazwsx', 'aaaa', 'bbbb', 'cccc', 'dddd', 'eeee', 'ffff',
      'gggg', 'hhhh', 'iiii', 'jjjj', 'kkkk', 'llll', 'mmmm',
      'nnnn', 'oooo', 'pppp', 'rrrr', 'ssss', 'tttt', 'uuuu',
      'vvvv', 'wwww', 'xxxx', 'yyyy', 'zzzz', 'abcd', 'abcde',
      '1234', '12345', '123456',
    ];
    for (final p in gibberishPatterns) {
      if (lower.contains(p)) {
        return 'Task name looks like gibberish. Please enter a meaningful title.';
      }
    }

    // 3. Excessive repeated single character (≥4 in a row)
    if (RegExp(r'(.)\1{3,}').hasMatch(lower)) {
      return 'Task name contains repeated characters. Please enter a meaningful title.';
    }

    // 4. Must contain at least one vowel (real words have vowels)
    final lettersOnly = lower.replaceAll(RegExp(r'[^a-z]'), '');
    if (lettersOnly.length >= 5) {
      final vowelCount = lettersOnly.split('').where((c) => 'aeiou'.contains(c)).length;
      final vowelRatio = vowelCount / lettersOnly.length;
      if (vowelRatio < 0.10) {
        return 'Task name does not look like a valid title. Please use real words.';
      }
    }

    return null;
  }

  static String? _checkBannedContent(String title, String description) {
    final descClean = description.replaceAll(
      RegExp(r'\[GROCERY_ITEMS\].*?\[/GROCERY_ITEMS\]', dotAll: true, caseSensitive: false),
      ' ',
    );
    final text = '${title.toLowerCase()} ${descClean.toLowerCase()}';
    if (text.trim().isEmpty) return null;

    final patterns = <(RegExp, String)>[
      (RegExp(r'\b(create|make|open|register|sign[- ]?up|generate|bulk)\b.{0,40}\b(email|emails|gmail|yahoo|outlook|hotmail|account|accounts|id|ids|profile|profiles)\b', caseSensitive: false), 'Bulk account or email creation tasks are not allowed (anti-spam policy).'),
      (RegExp(r'\b(per|each|/)\s*(email|account|id|signup|sign[- ]?up|profile)\b', caseSensitive: false), 'Tasks paying per account/email creation are not allowed.'),
      (RegExp(r'\b(sell|buy|rent|hire)\b.{0,30}\b(account|accounts|gmail|whatsapp|instagram|facebook|telegram|otp|sim|number)\b', caseSensitive: false), 'Buying or selling accounts/credentials is prohibited.'),
      (RegExp(r'\b(receive|share|forward|read|provide|give|sell)\b.{0,30}\b(otp|otps|one[- ]time[- ]password|verification\s*code|sms\s*code)\b', caseSensitive: false), 'OTP/verification-code sharing tasks are prohibited.'),
      (RegExp(r'\botp\s*(work|task|job|earn)\b', caseSensitive: false), 'OTP-based earning tasks are prohibited.'),
      (RegExp(r'\b(use|share|rent|sell)\b.{0,30}\b(aadhaar|aadhar|pan\s*card|kyc|bank\s*account|upi\s*id)\b', caseSensitive: false), 'Sharing or renting personal KYC documents is prohibited.'),
      (RegExp(r'\b(fake|paid|bulk)\b.{0,20}\b(reviews?|ratings?|likes?|followers?|subscribers?|comments?|votes?)\b', caseSensitive: false), 'Fake review/engagement/follower tasks are prohibited.'),
      (RegExp(r'\b(click|watch)\s*(ads|advertisements|videos)\s*(bot|farm|loop)\b', caseSensitive: false), 'Click-fraud tasks are prohibited.'),
      (RegExp(r'\b(usdt|btc|bitcoin|crypto|forex)\b.{0,30}\b(investment|trade|trading|deposit|recharge|profit|earn)\b', caseSensitive: false), 'Crypto/forex investment tasks are not permitted on Workmate4u.'),
      (RegExp(r'\b(money\s*mule|transfer\s*money|launder|cash[- ]out)\b', caseSensitive: false), 'Money transfer/mule activity is strictly prohibited.'),
      (RegExp(r'\b(hack|crack|bypass|unlock)\b.{0,30}\b(password|account|server|whatsapp|instagram|facebook|gmail|wifi|otp)\b', caseSensitive: false), 'Hacking or unauthorized access tasks are prohibited.'),
      (RegExp(r'\b(escort|webcam\s*model|adult\s*content|nude|sex\s*chat|drugs?|weed|cocaine|heroin)\b', caseSensitive: false), 'Adult/illicit-content tasks are not allowed.'),
      (RegExp(r'\b(captcha\s*solving|typing\s*captcha)\b', caseSensitive: false), 'Captcha-solving/spam tasks are not allowed.'),
      (RegExp(r'\b(spam|spamming)\b.{0,20}\b(email|sms|whatsapp|message)\b', caseSensitive: false), 'Spam/bulk messaging tasks are not allowed.'),
      (RegExp(r'\b(registration|joining|training|security|refundable)\s*(fee|deposit|amount|charge)\b', caseSensitive: false), 'Charging registration/security/joining fees from helpers is prohibited.'),
      (RegExp(r'\b(pay|deposit|send|transfer)\b.{0,30}\b(first|upfront|in\s*advance|before\s*start)\b', caseSensitive: false), 'Tasks requiring upfront payment from the helper are not allowed.'),
      (RegExp(r'\b(gift\s*card|itunes\s*card|amazon\s*voucher|paytm\s*voucher|google\s*play\s*card)\b', caseSensitive: false), 'Gift-card/voucher purchase tasks are not allowed (common scam vector).'),
      (RegExp(r'\b(western\s*union|moneygram|wire\s*transfer)\b', caseSensitive: false), 'Wire-transfer/money-remittance tasks are not allowed.'),
      (RegExp(r'\b(double|2x|triple)\s*your\s*(money|investment|amount)\b', caseSensitive: false), 'Investment doubling/get-rich-quick tasks are prohibited.'),
      (RegExp(r'\b(guaranteed)\s*(returns?|profit|income|earning)\b', caseSensitive: false), 'Guaranteed-return investment tasks are prohibited.'),
      (RegExp(r'\b(mlm|multi[- ]level|pyramid|ponzi|chain\s*scheme|matrix\s*scheme)\b', caseSensitive: false), 'MLM/pyramid/chain schemes are prohibited.'),
      (RegExp(r'\b(recharge|deposit)\b.{0,20}\b(usdt|btc|trx|binance|crypto)\b', caseSensitive: false), 'Crypto recharge/deposit tasks are prohibited.'),
      (RegExp(r'\bshare\s*(your\s*)?(otp|cvv|pin|password|net[- ]?banking|atm\s*pin)\b', caseSensitive: false), 'Sharing of OTP/PIN/CVV/banking credentials is strictly prohibited.'),
      (RegExp(r'\b(give|tell|send)\s*(me\s*)?(your\s*)?(aadhaar|pan|bank|otp|cvv|pin)\b', caseSensitive: false), 'Asking helpers for Aadhaar/PAN/bank/OTP details is prohibited.'),
      (RegExp(r'\b(fake|duplicate|forged?)\s*(aadhaar|pan|certificate|degree|marksheet|id|licence|license|passport)\b', caseSensitive: false), 'Fake/forged document tasks are illegal and prohibited.'),
      (RegExp(r'\b(buy|sell)\s*(fake|stolen)\b', caseSensitive: false), 'Sale of fake/stolen goods is prohibited.'),
      (RegExp(r'\b(get\s*rich\s*quick|easy\s*money|no\s*work\s*required)\b', caseSensitive: false), 'Misleading earnings claims are not allowed.'),
      (RegExp(r'\b(pay|paid|payment)\b.{0,15}\b(outside|off)\b.{0,15}\b(app|platform|workmate)\b', caseSensitive: false), 'Tasks asking to pay outside the platform are not allowed.'),
      (RegExp(r'\b(skip|bypass|avoid)\b.{0,15}\b(commission|platform|service\s*charge)\b', caseSensitive: false), 'Bypassing platform commission is not allowed.'),
      (RegExp(r'\bcash\s*only\b.{0,30}\b(outside|hand|direct)\b', caseSensitive: false), 'Cash-only/off-platform payment tasks are not allowed.'),
      (RegExp(r'\b(gun|pistol|firearm|ammunition|country\s*made)\b', caseSensitive: false), 'Weapons-related tasks are prohibited.'),
      (RegExp(r'\b(mdma|lsd|ganja|hashish|opium|brown\s*sugar)\b', caseSensitive: false), 'Drug-related tasks are prohibited.'),
    ];

    for (final (rx, reason) in patterns) {
      if (rx.hasMatch(text)) return reason;
    }

    final scanText = text.replaceAll(RegExp(r'https?://\S+'), ' ');

    // Phone number in task content
    if (RegExp(r'(?<!\d)(?:\+?91[\s\-]?)?[6-9]\d{9}(?!\d)').hasMatch(scanText)) {
      return 'Sharing phone numbers in the task is not allowed. Helpers can contact you through in-app chat.';
    }
    // Email address in task content
    if (RegExp(r'\b[a-z0-9._%+\-]+@[a-z0-9.\-]+\.[a-z]{2,}\b', caseSensitive: false).hasMatch(scanText)) {
      return 'Sharing email addresses in the task is not allowed. Helpers can contact you through in-app chat.';
    }

    return null;
  }

  Future<void> _submit() async {
    if (Task.isGroceryCategory(_selectedCategory)) {
      final dist = _calculatedDistanceKm ?? 0.8;
      final autoGroceryBudget = Task.calculateDistancePrice(dist, 'groceries') + 40.0;
      _syncAutoBudget(autoGroceryBudget);
    }
    _compileDescriptionFromForm();
    if (Task.isRepairCategory(_selectedCategory)) {
      _syncAutoBudget(Task.fixedVisitPriceForRepairCategory(_selectedCategory));
      if (_descCtrl.text.trim().isEmpty || _descCtrl.text.trim().length < 10) {
        final visitTitle = Task.repairVisitTitle(_selectedCategory);
        final titleText = _titleCtrl.text.trim().isNotEmpty
            ? _titleCtrl.text.trim()
            : '$visitTitle service requested';
        _descCtrl.text = '• Service: $visitTitle\n• Details: $titleText\n• Materials/Parts: Paid separately by task poster on actual bill';
      }
    }

    // Always re-check title on every submit click (not relying on form cache)
    final titleErr = _validateTaskTitle(_titleCtrl.text);
    if (titleErr != null) {
      _safeScrollToTop();
      WidgetsBinding.instance
          .addPostFrameCallback((_) => _titleFocus.requestFocus());
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(titleErr),
        backgroundColor: AppColors.danger,
        duration: const Duration(seconds: 3),
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      ));
      return;
    }

    if (!_formKey.currentState!.validate()) {
      // Scroll to top and jump cursor to the first invalid field
      _safeScrollToTop();
      final missing = <String>[];
      FocusNode? firstInvalidFocus;
      if (_titleCtrl.text.trim().length < 5) {
        missing.add('Task Title');
        firstInvalidFocus ??= _titleFocus;
      }
      if (!Task.isRepairCategory(_selectedCategory) && _descCtrl.text.trim().length < 10) {
        missing.add('Task Details (min 10 characters)');
        final prompts = _prompts[_selectedCategory] ?? _prompts['other']!;
        for (final p in prompts) {
          final ctrl = _descFormControllers[p];
          if (ctrl == null || ctrl.text.trim().isEmpty) {
            firstInvalidFocus ??= _getDescQuestionFocus(p);
            break;
          }
        }
      }
      final budget = double.tryParse(_budgetCtrl.text);
      if (budget == null || budget <= 0) {
        missing.add('Budget');
        firstInvalidFocus ??= _budgetFocus;
      }
      if (_isDelivery) {
        if (_pickupAddrCtrl.text.trim().isEmpty) {
          missing.add('Pickup Address');
          firstInvalidFocus ??= _pickupFocus;
        }
        if (_dropAddrCtrl.text.trim().isEmpty) {
          missing.add('Drop Address');
          firstInvalidFocus ??= _dropFocus;
        }
        if (_pickupAddrCtrl.text.trim().isNotEmpty &&
            _dropAddrCtrl.text.trim().isNotEmpty &&
            _pickupAddrCtrl.text.trim().toLowerCase() == _dropAddrCtrl.text.trim().toLowerCase()) {
          _safeScrollToTop();
          WidgetsBinding.instance.addPostFrameCallback((_) => _dropFocus.requestFocus());
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: const Text('Drop address must be different from pickup address.'),
            backgroundColor: AppColors.danger,
            duration: const Duration(seconds: 3),
            behavior: SnackBarBehavior.floating,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
          ));
          return;
        }
      }
      // Request focus on the first invalid field after next frame
      if (firstInvalidFocus != null) {
        WidgetsBinding.instance.addPostFrameCallback(
            (_) => firstInvalidFocus!.requestFocus());
      }
      final msg = missing.isEmpty
          ? 'Please fix the highlighted fields before posting.'
          : 'Required: ${missing.join(', ')}';
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(msg),
        backgroundColor: AppColors.danger,
        duration: const Duration(seconds: 3),
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      ));
      return;
    }

    // ── Client-side banned keyword check ────────────────────────────────────
    final bannedResult = _checkBannedContent(_titleCtrl.text, _descCtrl.text);
    if (bannedResult != null) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(bannedResult),
            backgroundColor: AppColors.danger,
            duration: const Duration(seconds: 4),
          ),
        );
      }
      return;
    }
    // ────────────────────────────────────────────────────────────────────────

    // Grocery weight check: 20kg two-wheeler limit
    if (Task.isGroceryCategory(_selectedCategory)) {
      final totalW = GroceryCatalog.calculateTotalWeightKg(_selectedGroceryItems);
      if (totalW > GroceryCatalog.maxTwoWheelerWeightKg) {
        _showGroceryWeightLimitDialog(totalW);
        return;
      }
    }

    // For delivery / grocery tasks, ensure pickup location is genuinely resolved and distinct from drop
    if (_isDelivery) {
      if (_pickupLocation == null && _pickupAddrCtrl.text.trim().isNotEmpty) {
        final geocoded = await LocationSearchService.geocodeAddress(_pickupAddrCtrl.text.trim());
        if (geocoded != null) {
          _pickupLocation = geocoded;
        } else {
          final area = _extractAreaName(_dropAddrCtrl.text);
          final geocoded2 = await LocationSearchService.geocodeAddress('${_pickupAddrCtrl.text.trim()}, $area');
          if (geocoded2 != null) {
            _pickupLocation = geocoded2;
          }
        }
      }
      if (!mounted) return;
      if (_pickupLocation == null) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(Task.isGroceryCategory(_selectedCategory)
                ? 'Please select a valid store from the list or pick on map'
                : 'Please set a valid pickup location'),
            backgroundColor: AppColors.danger,
          ),
        );
        return;
      }
      if (_dropLocation != null && _pickupLocation != null) {
        final dMeters = const Distance().distance(_pickupLocation!, _dropLocation!);
        if (dMeters < 50) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(Task.isGroceryCategory(_selectedCategory)
                  ? 'Store address and delivery address cannot be the same location.'
                  : 'Pickup and drop addresses cannot be the same location.'),
              backgroundColor: AppColors.danger,
            ),
          );
          return;
        }
      }
    }

    final LatLng? taskLocation = _isFreelancer
        ? null
        : (_isDelivery ? _pickupLocation : _location);
    if (!_isFreelancer && taskLocation == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
              'Please set a location — tap the map icon next to the address field'),
        ),
      );
      return;
    }

    // auth reference
    final auth = context.read<AuthProvider>();
    if (!auth.isPosterMode) {
      final switched = await showProfileModeSwitchDialog(
        context,
        targetMode: 'poster',
        title: 'Switch to Poster Profile',
        message:
            'Posting tasks requires a Poster profile. Would you like to switch to Poster mode to post this task?',
        actionLabel: 'Switch to Poster & Continue',
      );
      if (switched != true) return;
      if (!mounted) return;
    }
    if (!mounted) return;

    // KYC must be verified to post a task
    // auth reference
    if (!(auth.user?.isKycVerified ?? false)) {
      showDialog(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('KYC Verification Required'),
          content: const Text(
            'You need to complete KYC verification before posting a task.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel'),
            ),
            ElevatedButton(
              onPressed: () {
                Navigator.pop(ctx);
                if (mounted) context.push('/kyc');
              },
              style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.primary,
                foregroundColor: Colors.white,
              ),
              child: const Text('Verify KYC'),
            ),
          ],
        ),
      );
      return;
    }

    final isRepair = Task.isRepairCategory(_selectedCategory);
    final double budget = isRepair
        ? Task.fixedVisitPriceForRepairCategory(_selectedCategory)
        : (double.tryParse(_budgetCtrl.text) ?? 0);
    final isGrocery = Task.isGroceryCategory(_selectedCategory);
    if (!isGrocery && !isRepair) {
      if (_isDelivery) {
        if (_calculatedDistanceKm != null) {
          final distMin = Task.calculateDistancePrice(_calculatedDistanceKm!, _selectedCategory, vehicle: _deliveryVehicle);
          if (budget < distMin) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(content: Text('Minimum budget for ${_calculatedDistanceKm!.toStringAsFixed(1)} km is ₹${distMin.toInt()}')),
            );
            return;
          }
        } else {
          final catMin = Task.minBudgetForCategory(_selectedCategory, vehicle: _deliveryVehicle);
          if (catMin > 0 && budget < catMin) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(content: Text('Minimum budget for ${_selectedCategory.replaceAll('_', ' ')} is ₹${catMin.toInt()}')),
            );
            return;
          }
        }
      } else {
        final minAllowed = _currentMinBudget();
        if (budget < minAllowed) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(_currentMinBudgetMessage())),
          );
          return;
        }
      }
    }
    final isDelivery = const {'delivery', 'pickup', 'transport', 'moving'}.contains(_selectedCategory);
    final charge = isDelivery ? Task.serviceChargeForCategory(_selectedCategory).toDouble() : 0.0;
    const posterFee = Task.posterPlatformFeeFlat;
    final total  = budget + charge + posterFee;

    // Confirm posting — payment is collected AFTER the helper completes the task
    final confirm = await showDialog<bool>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.55),
      builder: (ctx) => Dialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
        insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 40),
        child: SingleChildScrollView(
          child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 28, 24, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Icon + Title row
              Row(
                children: [
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      gradient: const LinearGradient(
                        colors: [Color(0xFF6366F1), Color(0xFF4338CA)],
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                      ),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: const Icon(Icons.rocket_launch_rounded,
                        color: Colors.white, size: 22),
                  ),
                  const SizedBox(width: 14),
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Post Your Task',
                            style: TextStyle(
                                fontSize: 18,
                                fontWeight: FontWeight.w800,
                                color: Color(0xFF1E293B),
                                letterSpacing: -0.4)),
                        Text('Review before posting',
                            style: TextStyle(
                                fontSize: 12,
                                color: Color(0xFF94A3B8))),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 20),
              // Info banner
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: const Color(0xFFF0F4FF),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: const Color(0xFFE0E7FF)),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Icon(Icons.info_outline_rounded,
                        size: 16, color: Color(0xFF6366F1)),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'You only pay after the helper finishes and you verify the work. No upfront charge.',
                        style: TextStyle(
                            fontSize: 12,
                            color: const Color(0xFF6366F1).withValues(alpha: 0.85),
                            height: 1.45),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 20),
              TaskPriceBreakdownCard(
                budget: budget,
                serviceCharge: charge,
                posterFee: posterFee,
                totalCost: total,
                isRepair: Task.isRepairCategory(_selectedCategory),
                isGrocery: Task.isGroceryCategory(_selectedCategory),
                distanceKm: _calculatedDistanceKm,
              ),
              const SizedBox(height: 24),
              // Action buttons
              Row(
                children: [
                  Expanded(
                    flex: 2,
                    child: TextButton(
                      onPressed: () => Navigator.of(ctx).pop(false),
                      style: TextButton.styleFrom(
                        foregroundColor: const Color(0xFF64748B),
                        padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 8),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                          side: const BorderSide(color: Color(0xFFE2E8F0)),
                        ),
                      ),
                      child: const FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text('Cancel',
                            maxLines: 1,
                            style: TextStyle(
                                fontWeight: FontWeight.w600, fontSize: 14)),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    flex: 3,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: const LinearGradient(
                          colors: [Color(0xFF6366F1), Color(0xFF4338CA)],
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                        ),
                        borderRadius: BorderRadius.circular(14),
                        boxShadow: [
                          BoxShadow(
                            color: const Color(0xFF6366F1).withValues(alpha: 0.35),
                            blurRadius: 12,
                            offset: const Offset(0, 4),
                          ),
                        ],
                      ),
                      child: ElevatedButton.icon(
                        onPressed: () => Navigator.of(ctx).pop(true),
                        icon: const Icon(Icons.rocket_launch_rounded, size: 16),
                        label: const FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text('Post Task',
                              maxLines: 1,
                              style: TextStyle(
                                  fontWeight: FontWeight.w700, fontSize: 14)),
                        ),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: Colors.transparent,
                          foregroundColor: Colors.white,
                          shadowColor: Colors.transparent,
                          padding: const EdgeInsets.symmetric(vertical: 14),
                          shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14)),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        ),
      ),
    );
    if (confirm != true || !mounted) return;

    setState(() => _loading = true);

    // Build the address field: for freelancer tasks remote/online; for delivery combine pickup + drop.
    final String? combinedAddress;
    if (_isFreelancer) {
      combinedAddress = 'Remote / Online';
    } else if (_isDelivery) {
      final pickup = _pickupAddrCtrl.text.trim();
      final drop   = _dropAddrCtrl.text.trim();
      combinedAddress = pickup.isNotEmpty ? pickup : (drop.isNotEmpty ? drop : _locationLabel);
    } else {
      final typed    = _addressCtrl.text.trim();
      final flatName  = _flatNameCtrl.text.trim();
      final area      = _areaCtrl.text.trim();
      final addrParts = <String>[
        if (flatName.isNotEmpty) flatName,
        if (area.isNotEmpty) area,
        if (typed.isNotEmpty) typed,
      ];
      combinedAddress = addrParts.isNotEmpty
          ? addrParts.join(', ')
          : _locationLabel;
    }

    final taskData = {
      'title': _titleCtrl.text.trim(),
      'description': _descCtrl.text.trim(),
      'category': _selectedCategory,
      'price': double.tryParse(_budgetCtrl.text) ?? 0,
      'budget': double.tryParse(_budgetCtrl.text) ?? 0,
      'service_charge': charge,
      'serviceCharge': charge,
      // Nested location object expected by the backend (null coords for remote freelancer services)
      'location': {
        'lat': taskLocation?.latitude,
        'lng': taskLocation?.longitude,
        'address': combinedAddress ?? '',
      },
      if (_isFreelancer) ...{
        'is_remote': true,
        'pricing_model': _freelancerPricingMode,
        'pricing_scope': _freelancerQuote?.scopeSummary,
        if (_freelancerPricingMode == 'hourly') ...{
          'hourly_rate': _freelancerHourlyRate,
          'estimated_hours': _freelancerHours,
        } else ...{
          'pricing_tier': _freelancerQuote?.tier?.id,
          if (_freelancerQuote?.units != null) 'unit_count': _freelancerQuote!.units,
        },
        'separate_costs': _freelancerQuote?.separateCostsTitle,
      },
      if (Task.isRepairCategory(_selectedCategory)) ...{
        'separate_costs': 'Materials & spare parts required for service (paid separately by poster)',
      },
      if (Task.isGroceryCategory(_selectedCategory)) ...{
        'separate_costs': 'Grocery items cost (paid separately by poster directly to helper/store)',
      },
      if (_isDelivery) ...{
        'vehicle': _selectedCategory == 'delivery'
            ? _deliveryVehicle
            : (_selectedCategory == 'moving'
                ? (_deliveryVehicle == 'truck' ? 'truck' : 'tempo')
                : (Task.isGroceryCategory(_selectedCategory) ? 'bike' : 'auto')),
        if (_pickupAddrCtrl.text.trim().isNotEmpty) ...{
          'pickup_address': _pickupAddrCtrl.text.trim(),
          'pickupAddress': _pickupAddrCtrl.text.trim(),
        },
        if (_dropAddrCtrl.text.trim().isNotEmpty) ...{
          'delivery_address': _dropAddrCtrl.text.trim(),
          'drop_location_address': _dropAddrCtrl.text.trim(),
          'drop_address': _dropAddrCtrl.text.trim(),
          'dropAddress': _dropAddrCtrl.text.trim(),
        },
        'drop_location': {
          'lat': _dropLocation?.latitude,
          'lng': _dropLocation?.longitude,
          'address': _dropAddrCtrl.text.trim(),
        },
        'dropLocation': {
          'lat': _dropLocation?.latitude,
          'lng': _dropLocation?.longitude,
          'address': _dropAddrCtrl.text.trim(),
        },
      },
      if (_selectedGroceryItems.isNotEmpty) ...{
        'grocery_items': _selectedGroceryItems.map((e) => e.toJson()).toList(),
        'groceryItems': _selectedGroceryItems.map((e) => e.toJson()).toList(),
      },
    };

    final isVehicleCategory = _isDelivery ||
        _selectedCategory == 'moving' ||
        _selectedCategory == 'transport' ||
        _selectedCategory == 'pickup';

    if (isVehicleCategory) {
      final postedBudget = double.tryParse(_budgetCtrl.text) ?? 0.0;
      final String vehicleType;
      if (_selectedCategory == 'moving') {
        vehicleType = _deliveryVehicle == 'truck' ? 'truck' : 'tempo';
      } else if (_selectedCategory == 'transport') {
        vehicleType = 'car';
      } else if (_selectedCategory == 'pickup') {
        vehicleType = _deliveryVehicle.isNotEmpty ? _deliveryVehicle : 'rikshaw';
      } else {
        vehicleType = _deliveryVehicle.isNotEmpty ? _deliveryVehicle : 'bike';
      }

      final postedOk = await VehicleTaskPostingDialog.show(
        context: context,
        category: _selectedCategory,
        vehicleType: vehicleType,
        budget: postedBudget,
        distanceKm: _calculatedDistanceKm,
        customTitle: _titleCtrl.text.trim(),
        onPostTask: () => context.read<TaskProvider>().postTask(taskData),
        onTrackInMyTasks: () {
          if (mounted) context.go('/my-tasks');
        },
        onBackToHome: () {
          if (mounted) context.go('/home');
        },
      );

      if (!mounted) return;
      setState(() => _loading = false);

      if (postedOk == true) {
        if (mounted) {
          context.go('/my-tasks');
        }
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              context.read<TaskProvider>().error ?? 'Failed to post task',
            ),
          ),
        );
      }
      return;
    }

    final ok = await context.read<TaskProvider>().postTask(taskData);

    if (!mounted) return;
    setState(() => _loading = false);

    if (ok) {
      final provider = context.read<TaskProvider>();
      final createdTaskId = provider.lastCreatedTaskId;
      final postedTitle = _titleCtrl.text.trim().isNotEmpty
          ? _titleCtrl.text.trim()
          : 'New Task';
      final postedBudget = double.tryParse(_budgetCtrl.text) ?? 0.0;

      await TaskPostedSuccessDialog.show(
        context: context,
        title: postedTitle,
        category: _selectedCategory,
        budget: postedBudget,
        taskId: createdTaskId,
        onViewTasks: () {
          if (mounted) context.go('/my-tasks');
        },
        onGoHome: () {
          if (mounted) context.go('/home');
        },
      );

      if (mounted) {
        context.go('/my-tasks');
      }
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
            content: Text(
                context.read<TaskProvider>().error ?? 'Failed to post task')),
      );
    }
  }

    /// Controllers for each question in the description form.
  final Map<String, TextEditingController> _descFormControllers = {};

  /// Focus nodes for each question in the description form.
  final Map<String, FocusNode> _descFormFocusNodes = {};

  /// Controller for optional special instructions / additional notes.
  final _additionalNotesCtrl = TextEditingController();
  final _additionalNotesFocus = FocusNode();

  TextEditingController _getDescQuestionCtrl(String question) {
    return _descFormControllers.putIfAbsent(
      question,
      () => TextEditingController()
        ..addListener(() {
          _compileDescriptionFromForm();
          _onFreelancerDetailsChanged();
        }),
    );
  }

  FocusNode _getDescQuestionFocus(String question) {
    return _descFormFocusNodes.putIfAbsent(question, () => FocusNode());
  }

  List<String> _getChipsForQuestion(String q) {
    final cleanQ = q.toLowerCase().replaceAll('?', '').trim();
    for (final entry in _quickChips.entries) {
      if (cleanQ.contains(entry.key)) {
        return entry.value;
      }
    }
    return const [];
  }

  String _getHintForQuestion(String q) {
    final lower = q.toLowerCase();
    if (lower.contains('what') && lower.contains('deliver')) return 'e.g. Documents, food tiffin, small parcel';
    if (lower.contains('pickup point')) return 'e.g. 3rd floor, Flat 301, near elevator';
    if (lower.contains('drop point')) return 'e.g. Office reception, security desk';
    if (lower.contains('item size') || lower.contains('weight')) return 'e.g. Fits in backpack, ~2 kg';
    if (lower.contains('urgent')) return 'e.g. Yes within 1 hour / flexible';
    if (lower.contains('electrical')) return 'e.g. Ceiling fan installation, switchboard sparking';
    if (lower.contains('plumbing')) return 'e.g. Kitchen tap leaking, bathroom drain blocked';
    if (lower.contains('repair')) return 'e.g. Washing machine not draining, AC cooling low';
    if (lower.contains('how many rooms')) return 'e.g. 2 BHK, 1 kitchen, 2 bathrooms';
    if (lower.contains('cuisine') || lower.contains('dishes')) return 'e.g. North Indian: 4 Rotis, Dal, Sabzi';
    if (lower.contains('how many people')) return 'e.g. 2 adults, 1 child';
    if (lower.contains('how many clothes')) return 'e.g. Around 15-20 clothes (daily wear)';
    if (lower.contains('subject')) return 'e.g. Mathematics, Class 10 CBSE';
    if (lower.contains('service do you need')) return 'e.g. WordPress website customization, logo design';
    if (lower.contains('design needed')) return 'e.g. Logo, Instagram post pack, brochure, menu';
    if (lower.contains('project type') || lower.contains('tech stack')) return 'e.g. WordPress site, React landing page, Flutter/bug fix';
    if (lower.contains('video/audio edit')) return 'e.g. Instagram Reel edit, YouTube video, podcast cleanup';
    if (lower.contains('seo/ads/social media')) return 'e.g. Meta/Google Ads setup, Google Business SEO, social posts';
    if (lower.contains('deck/excel/admin')) return 'e.g. Pitch deck, Excel dashboard, resume formatting';
    if (lower.contains('materials needed')) return 'e.g. Plywood provided / helper to bring screws';
    if (lower.contains('colour')) return 'e.g. Off-white emulsion, 1 bedroom wall';
    if (lower.contains('garden')) return 'e.g. Lawn mowing, trimming bushes, watering';
    return 'Type your answer here...';
  }

  void _compileDescriptionFromForm() {
    final prompts = _prompts[_selectedCategory] ?? _prompts['other']!;
    final lines = <String>[];
    if (_isFreelancer && _freelancerQuote != null) {
      final q = _freelancerQuote!;
      lines.add('• Pricing Scope: ${q.scopeSummary}');
      if (_selectedCategory == 'web_app_tech') {
        lines.add(_separateChargesClientPaid
            ? '• Domain & Hosting: Paid separately by client (excluded from budget)'
            : '• Domain & Hosting: Client already owns domain & hosting');
      } else {
        lines.add('• Excluded Costs: ${q.separateCostsTitle} (separate from fee)');
      }
    }
    if (Task.isRepairCategory(_selectedCategory)) {
      final visitTitle = Task.repairVisitTitle(_selectedCategory);
      lines.add('• Service: $visitTitle');
      if (_titleCtrl.text.trim().isNotEmpty) {
        lines.add('• Details: ${_titleCtrl.text.trim()}');
      }
      lines.add('• Materials/Parts: Paid separately by task poster on actual bill');
    }
    if (_selectedCategory == 'groceries' || _selectedCategory == 'grocery') {
      final totalWeight = GroceryCatalog.calculateTotalWeightKg(_selectedGroceryItems);
      lines.add('• Vehicle: Bike / Scooty (Max Weight: 20kg, Cart: ${totalWeight.toStringAsFixed(1)}kg)');
      if (_selectedGroceryStoreName != null) {
        lines.add('• Store / Supermarket: $_selectedGroceryStoreName');
      }
      lines.add('• Grocery Items Cost: Paid separately by task poster on actual bill (excluded from delivery budget)');
      if (_selectedGroceryItems.isNotEmpty) {
        lines.add('• Selected Grocery Items (${_selectedGroceryItems.length} items):');
        for (final item in _selectedGroceryItems) {
          lines.add('  - ${item.formattedDescription}');
        }
        lines.add(GroceryCatalog.encodeGroceryItemsJson(_selectedGroceryItems));
      }
    } else if (_selectedCategory == 'delivery' || _selectedCategory == 'moving') {
      final cap = _currentVehicleCapacity;
      if (cap.isNotEmpty) {
        lines.add('• Vehicle: ${cap['vehicle']} (Max Weight: ${cap['maxWeight']}, Size: ${cap['maxSize']})');
      }
    }
    for (final p in prompts) {
      final ctrl = _descFormControllers[p];
      final val = ctrl?.text.trim() ?? '';
      if (val.isNotEmpty) {
        lines.add('• $p $val');
      }
    }
    final notes = _additionalNotesCtrl.text.trim();
    if (notes.isNotEmpty) {
      lines.add('Special Instructions: $notes');
    }
    _descCtrl.text = lines.join('\n');
  }

  Map<String, String> get _currentVehicleCapacity {
    if (_selectedCategory == 'delivery') {
      if (_deliveryVehicle == 'bike') {
        return {
          'vehicle': '2 Wheeler',
          'maxWeight': '20kg',
          'maxSize': '40*40cm',
        };
      } else {
        return {
          'vehicle': 'Rikshaw',
          'maxWeight': '85kg',
          'maxSize': '4*3ft',
        };
      }
    } else if (_selectedCategory == 'moving') {
      if (_deliveryVehicle == 'truck') {
        return {
          'vehicle': 'Truck',
          'maxWeight': '4000kg',
          'maxSize': '7*6ft',
        };
      } else {
        return {
          'vehicle': 'Tempo',
          'maxWeight': '400kg',
          'maxSize': '6*5ft',
        };
      }
    } else if (_selectedCategory == 'groceries' || _selectedCategory == 'grocery') {
      return {
        'vehicle': 'Bike / Scooty',
        'maxWeight': '20kg',
        'maxSize': 'Standard Bags',
      };
    }
    return const {};
  }

  Widget _buildVehicleCapacityBanner() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: const Color(0xFFEFF6FF),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFBFDBFE), width: 1.2),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.scale_rounded, size: 20, color: Color(0xFF2563EB)),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '${_currentVehicleCapacity['vehicle']} Capacity Limits',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontWeight: FontWeight.w800,
                    fontSize: 16,
                    color: Color(0xFF1E3A8A),
                    letterSpacing: -0.2,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: const Color(0xFFDBEAFE)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Max Weight',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: Color(0xFF64748B)),
                      ),
                      const SizedBox(height: 2),
                      FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerLeft,
                        child: Text(
                          _currentVehicleCapacity['maxWeight'] ?? '',
                          maxLines: 1,
                          style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800, color: Color(0xFF1E293B)),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: const Color(0xFFDBEAFE)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Max Size',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: Color(0xFF64748B)),
                      ),
                      const SizedBox(height: 2),
                      FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerLeft,
                        child: Text(
                          _currentVehicleCapacity['maxSize'] ?? '',
                          maxLines: 1,
                          style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800, color: Color(0xFF1E293B)),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  void _safeScrollTo(double offset) {
    if (!mounted) return;
    Future.delayed(const Duration(milliseconds: 300), () {
      if (!mounted || !_scrollCtrl.hasClients) return;
      try {
        final pos = _scrollCtrl.position;
        if (!pos.hasContentDimensions) return;
        final minE = pos.minScrollExtent;
        final maxE = pos.maxScrollExtent;
        if (minE >= maxE) return;
        final target = offset.clamp(minE, maxE);
        if ((pos.pixels - target).abs() < 5) return;
        _scrollCtrl.animateTo(
          target,
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeOutCubic,
        );
      } catch (e) {
        debugPrint('[PostTask] Safe scroll ignored: $e');
      }
    });
  }

  void _safeScrollToTop() {
    if (!mounted) return;
    try {
      if (!_scrollCtrl.hasClients) return;
      final pos = _scrollCtrl.position;
      if (!pos.hasContentDimensions) return;
      _scrollCtrl.animateTo(
        0.0,
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeOut,
      );
    } catch (_) {}
  }

  bool _isOpeningGroceryPicker = false;
  Future<void> _openGroceryItemPicker() async {
    if (_isOpeningGroceryPicker || !mounted) return;
    _isOpeningGroceryPicker = true;
    try {
      final result = await Navigator.of(context).push<List<SelectedGroceryItem>>(
        MaterialPageRoute(
          builder: (_) => GroceryItemPickerScreen(
            initialSelected: _selectedGroceryItems,
          ),
        ),
      );
      if (result != null && mounted) {
        setState(() {
          _selectedGroceryItems = result;
        });
        _compileDescriptionFromForm();
        if (_dropLocation != null && _dropAddrCtrl.text.isNotEmpty) {
          _updateSuggestedStoresForDrop(_dropAddrCtrl.text, _dropLocation);
        } else {
          _initGroceryDefaults();
        }
        if (result.isNotEmpty) {
          await Navigator.of(context).push(
            MaterialPageRoute(
              builder: (_) => GroceryTaskDetailsScreen(
                initialItems: result,
                taskTitle: _titleCtrl.text.isNotEmpty ? _titleCtrl.text : 'Grocery Delivery',
                initialDropAddress: _dropAddrCtrl.text.isNotEmpty ? _dropAddrCtrl.text : null,
                initialDropLocation: _dropLocation ?? _location,
              ),
            ),
          );
        }
      }
    } catch (e) {
      debugPrint('[PostTask] _openGroceryItemPicker error: $e');
    } finally {
      _isOpeningGroceryPicker = false;
    }
  }

  Widget _buildGroceryItemsSelectionSection() {
    final hasItems = _selectedGroceryItems.isNotEmpty;
    final totalWeight = GroceryCatalog.calculateTotalWeightKg(_selectedGroceryItems);
    final isOverWeight = totalWeight > GroceryCatalog.maxTwoWheelerWeightKg;
    double totalEstCost = 0;
    for (final item in _selectedGroceryItems) {
      final r = double.tryParse(item.rupee.trim());
      if (r != null) {
        final q = double.tryParse(item.qty.trim()) ?? 1.0;
        totalEstCost += r * (q > 0 ? q : 1.0);
      }
    }

    return Container(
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
          // Header Bar
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: const BoxDecoration(
              color: Color(0xFFF6F9FF),
              borderRadius: BorderRadius.vertical(top: Radius.circular(15)),
              border: Border(bottom: BorderSide(color: Color(0xFFE5EDF7))),
            ),
            child: Row(
              children: [
                Container(
                  width: 36,
                  height: 36,
                  decoration: BoxDecoration(
                    color: const Color(0xFFDCFCE7),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: const Icon(Icons.shopping_basket_rounded,
                      size: 20, color: Color(0xFF15803D)),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          const Flexible(
                            child: Text(
                              'Grocery Items',
                              style: TextStyle(
                                fontWeight: FontWeight.w800,
                                fontSize: 18.5,
                                color: Color(0xFF102A56),
                                letterSpacing: -0.2,
                              ),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                            decoration: BoxDecoration(
                              color: hasItems ? const Color(0xFFDCFCE7) : const Color(0xFFEAF2FF),
                              borderRadius: BorderRadius.circular(20),
                            ),
                            child: Text(
                              hasItems ? '${_selectedGroceryItems.length} Added' : 'Required',
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                color: hasItems ? const Color(0xFF166534) : const Color(0xFF2563EB),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),

          Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (!hasItems) ...[
                  // Empty state banner
                  InkWell(
                    borderRadius: BorderRadius.circular(14),
                    onTap: _openGroceryItemPicker,
                    child: Container(
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(vertical: 20, horizontal: 16),
                      decoration: BoxDecoration(
                        color: const Color(0xFFF8FAFC),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: const Color(0xFFE2E8F0)),
                      ),
                      child: Column(
                        children: [
                          Container(
                            width: 52,
                            height: 52,
                            decoration: const BoxDecoration(
                              color: Color(0xFFEFF6FF),
                              shape: BoxShape.circle,
                            ),
                            child: const Icon(Icons.add_shopping_cart_rounded, size: 28, color: Color(0xFF2563EB)),
                          ),
                          const SizedBox(height: 12),
                          const Text(
                            'No grocery items selected',
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w700,
                              color: Color(0xFF1E293B),
                            ),
                          ),
                          const SizedBox(height: 4),
                          const Text(
                            'Browse complete market items with images and specify your quantity, weights, and brand preferences.',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 12,
                              color: Color(0xFF64748B),
                              height: 1.35,
                            ),
                          ),
                          const SizedBox(height: 16),
                          SizedBox(
                            width: double.infinity,
                            height: 46,
                            child: ElevatedButton.icon(
                              onPressed: _openGroceryItemPicker,
                              style: ElevatedButton.styleFrom(
                                backgroundColor: const Color(0xFF2563EB),
                                foregroundColor: Colors.white,
                                elevation: 0,
                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                              ),
                              icon: const Icon(Icons.playlist_add_rounded, size: 20),
                              label: const Text(
                                'Select Items from Catalog',
                                style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ] else ...[
                  // List of selected items
                  ..._selectedGroceryItems.asMap().entries.map((entry) {
                    final index = entry.key;
                    final item = entry.value;
                    return Container(
                      margin: const EdgeInsets.only(bottom: 10),
                      decoration: BoxDecoration(
                        color: const Color(0xFFF8FAFC),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: const Color(0xFFE2E8F0)),
                      ),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(12),
                        onTap: _openGroceryItemPicker,
                        child: Padding(
                          padding: const EdgeInsets.all(10),
                          child: Row(
                            children: [
                              Container(
                                width: 44,
                                height: 44,
                                decoration: BoxDecoration(
                                  color: Colors.white,
                                  borderRadius: BorderRadius.circular(10),
                                  border: Border.all(color: const Color(0xFFE2E8F0)),
                                ),
                                child: ClipRRect(
                                  borderRadius: BorderRadius.circular(9),
                                  child: item.imageUrl.isNotEmpty
                                      ? Image.network(
                                          item.imageUrl,
                                          fit: BoxFit.cover,
                                          errorBuilder: (_, __, ___) => Center(
                                            child: Text(item.emoji, style: const TextStyle(fontSize: 20)),
                                          ),
                                        )
                                      : Center(
                                          child: Text(item.emoji, style: const TextStyle(fontSize: 20)),
                                        ),
                                ),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      item.name,
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w700,
                                        fontSize: 14,
                                        color: Color(0xFF102A56),
                                      ),
                                      maxLines: 2,
                                      softWrap: true,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      item.requirementSummary,
                                      style: const TextStyle(
                                        fontSize: 11.5,
                                        fontWeight: FontWeight.w600,
                                        color: Color(0xFF2563EB),
                                      ),
                                      maxLines: 2,
                                      softWrap: true,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ],
                                ),
                              ),
                              Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  IconButton(
                                    icon: const Icon(Icons.edit_outlined, size: 18, color: Color(0xFF2563EB)),
                                    tooltip: 'Edit item',
                                    onPressed: _openGroceryItemPicker,
                                  ),
                                  IconButton(
                                    icon: const Icon(Icons.delete_outline_rounded, size: 18, color: Color(0xFFDC2626)),
                                    tooltip: 'Remove item',
                                    onPressed: () {
                                      setState(() {
                                        _selectedGroceryItems.removeAt(index);
                                      });
                                      _compileDescriptionFromForm();
                                    },
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ),
                    );
                  }),

                  const SizedBox(height: 6),

                  // Total estimated cost if any
                  if (totalEstCost > 0)
                    Container(
                      margin: const EdgeInsets.only(bottom: 12),
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                      decoration: BoxDecoration(
                        color: const Color(0xFFF0FDF4),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: const Color(0xFFBBF7D0)),
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          const Text(
                            'Estimated Items Total (Approx):',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: Color(0xFF166534),
                            ),
                          ),
                          Text(
                            '₹${totalEstCost.toStringAsFixed(0)}',
                            style: const TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w800,
                              color: Color(0xFF15803D),
                            ),
                          ),
                        ],
                      ),
                    ),

                  // Two-Wheeler Vehicle Weight Capacity Banner
                  Container(
                    margin: const EdgeInsets.only(bottom: 12),
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                    decoration: BoxDecoration(
                      color: isOverWeight ? const Color(0xFFFEF2F2) : const Color(0xFFF0FDF4),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: isOverWeight ? const Color(0xFFFCA5A5) : const Color(0xFFBBF7D0),
                      ),
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Expanded(
                          child: Row(
                            children: [
                              Text(isOverWeight ? '⚠️' : '🛵', style: const TextStyle(fontSize: 14)),
                              const SizedBox(width: 6),
                              Flexible(
                                child: Text(
                                  isOverWeight ? 'Weight Exceeds 20 kg Limit!' : 'Two-Wheeler Capacity:',
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w700,
                                    color: isOverWeight ? const Color(0xFF991B1B) : const Color(0xFF166534),
                                  ),
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          '${totalWeight.toStringAsFixed(1)} / 20.0 kg',
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w800,
                            color: isOverWeight ? const Color(0xFFDC2626) : const Color(0xFF15803D),
                          ),
                        ),
                      ],
                    ),
                  ),

                  // Add more / Edit items button
                  SizedBox(
                    width: double.infinity,
                    height: 44,
                    child: OutlinedButton.icon(
                      onPressed: _openGroceryItemPicker,
                      style: OutlinedButton.styleFrom(
                        foregroundColor: const Color(0xFF2563EB),
                        side: const BorderSide(color: Color(0xFFBFDBFE), width: 1.2),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                      ),
                      icon: const Icon(Icons.add_rounded, size: 18),
                      label: const Text(
                        'Add More / Edit Grocery Items',
                        style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildDescriptionFormSection() {
    if (_selectedCategory == 'delivery' ||
        _selectedCategory == 'moving' ||
        _selectedCategory == 'groceries' ||
        _selectedCategory == 'grocery' ||
        Task.isRepairCategory(_selectedCategory)) {
      return const SizedBox.shrink();
    }

    final prompts = _prompts[_selectedCategory] ?? _prompts['other']!;
    final categoryLabel = TaskCategory.all
        .firstWhere((c) => c.id == _selectedCategory,
            orElse: () => TaskCategory(id: _selectedCategory, label: _selectedCategory, icon: '📋'))
        .label;

    return Container(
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
          // Header bar
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: const BoxDecoration(
              color: Color(0xFFF6F9FF),
              borderRadius: BorderRadius.vertical(top: Radius.circular(15)),
              border: Border(bottom: BorderSide(color: Color(0xFFE5EDF7))),
            ),
            child: Row(
              children: [
                Container(
                  width: 36,
                  height: 36,
                  decoration: BoxDecoration(
                    color: const Color(0xFFEAF2FF),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: const Icon(Icons.assignment_outlined,
                      size: 19, color: Color(0xFF2563EB)),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              categoryLabel,
                              style: const TextStyle(
                                fontWeight: FontWeight.w800,
                                fontSize: 17,
                                color: Color(0xFF102A56),
                                letterSpacing: -0.2,
                              ),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Flexible(
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                              decoration: BoxDecoration(
                                color: const Color(0xFFDCEBFF),
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: const Text(
                                'Guided',
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                  color: Color(0xFF2563EB),
                                ),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 2),
                      const Text(
                        'Answer these questions so helpers understand your task',
                        style: TextStyle(fontSize: 12, color: Color(0xFF52627A), fontWeight: FontWeight.w500),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),

          // Form Body (Form only)
          Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Render each question field
                ...prompts.asMap().entries.map((entry) {
                  final idx = entry.key;
                  final q = entry.value;
                  final ctrl = _getDescQuestionCtrl(q);
                  final fn = _getDescQuestionFocus(q);
                  final chips = _getChipsForQuestion(q);

                  return Padding(
                    padding: const EdgeInsets.only(bottom: 14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // Question Label with index badge
                        Row(
                          children: [
                            Container(
                              width: 18,
                              height: 18,
                              alignment: Alignment.center,
                              decoration: const BoxDecoration(
                                color: Color(0xFFE2E8F0),
                                shape: BoxShape.circle,
                              ),
                              child: Text(
                                '${idx + 1}',
                                style: const TextStyle(
                                  fontSize: 10,
                                  fontWeight: FontWeight.w700,
                                  color: AppColors.dark,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                q,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w700,
                                  fontSize: 14.5,
                                  color: AppColors.dark,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        // Question Input
                        TextFormField(
                          controller: ctrl,
                          focusNode: fn,
                          decoration: InputDecoration(
                            hintText: _getHintForQuestion(q),
                            hintStyle: const TextStyle(fontSize: 12, color: AppColors.grayLight),
                            contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                            filled: true,
                            fillColor: const Color(0xFFF8FAFC),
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
                              borderSide: const BorderSide(color: AppColors.primary, width: 1.5),
                            ),
                          ),
                        ),
                        // Quick suggestion chips if available
                        if (chips.isNotEmpty) ...[
                          const SizedBox(height: 6),
                          Wrap(
                            spacing: 6,
                            runSpacing: 4,
                            children: chips.map((chipText) {
                              final isSelected = ctrl.text == chipText;
                              return InkWell(
                                onTap: () {
                                  setState(() {
                                    if (ctrl.text == chipText) {
                                      ctrl.clear();
                                    } else {
                                      ctrl.text = chipText;
                                    }
                                    _compileDescriptionFromForm();
                                  });
                                },
                                borderRadius: BorderRadius.circular(14),
                                child: Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                                  decoration: BoxDecoration(
                                    color: isSelected
                                        ? AppColors.primary
                                        : const Color(0xFFF1F5F9),
                                    borderRadius: BorderRadius.circular(14),
                                    border: Border.all(
                                      color: isSelected
                                          ? AppColors.primary
                                          : const Color(0xFFE2E8F0),
                                    ),
                                  ),
                                  child: Text(
                                    chipText,
                                    style: TextStyle(
                                      fontSize: 11,
                                      fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
                                      color: isSelected ? Colors.white : const Color(0xFF475569),
                                    ),
                                  ),
                                ),
                              );
                            }).toList(),
                          ),
                        ],
                      ],
                    ),
                  );
                }),
              ],
            ),
          ),
        ],
      ),
    );
  }

  void _onLocationAreaChanged() {
    if (_isDelivery) {
      _checkAndEstimateDistance();
    } else {
      _syncAreaBudgetIfAuto();
    }
    if (mounted) setState(() {});
  }

  Widget _buildDeliveryVehicleSelector() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 32,
              height: 32,
              decoration: BoxDecoration(
                color: const Color(0xFFEAF2FF),
                borderRadius: BorderRadius.circular(8),
              ),
              child: const Icon(Icons.two_wheeler_rounded, color: Color(0xFF2563EB), size: 18),
            ),
            const SizedBox(width: 10),
            const Flexible(
              child: Text(
                'Delivery Vehicle Option',
                style: TextStyle(
                  fontWeight: FontWeight.w800,
                  fontSize: 16.5,
                  color: Color(0xFF102A56),
                  letterSpacing: -0.2,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: _buildVehicleTile(
                title: 'Bike',
                imageAsset: 'assets/images/popup_delivery_scooter_3d.png',
                isSelected: _deliveryVehicle == 'bike',
                onTap: () {
                  if (_deliveryVehicle != 'bike') {
                    setState(() => _deliveryVehicle = 'bike');
                    _compileDescriptionFromForm();
                    _checkAndEstimateDistance();
                    WidgetsBinding.instance.addPostFrameCallback((_) {
                      if (_budgetCtrl.text.trim().isNotEmpty) _budgetFieldKey.currentState?.validate();
                    });
                  }
                },
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: _buildVehicleTile(
                title: 'Rikshaw',
                imageAsset: 'assets/images/popup_rikshaw_3d.png',
                isSelected: _deliveryVehicle == 'rikshaw',
                onTap: () {
                  if (_deliveryVehicle != 'rikshaw') {
                    setState(() => _deliveryVehicle = 'rikshaw');
                    _compileDescriptionFromForm();
                    _checkAndEstimateDistance();
                    WidgetsBinding.instance.addPostFrameCallback((_) {
                      if (_budgetCtrl.text.trim().isNotEmpty) _budgetFieldKey.currentState?.validate();
                    });
                  }
                },
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildMovingVehicleSelector() {
    final isTruck = _deliveryVehicle == 'truck';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 32,
              height: 32,
              decoration: BoxDecoration(
                color: const Color(0xFFEAF2FF),
                borderRadius: BorderRadius.circular(8),
              ),
              child: const Icon(Icons.local_shipping_rounded, color: Color(0xFF2563EB), size: 18),
            ),
            const SizedBox(width: 10),
            const Flexible(
              child: Text(
                'Moving Vehicle Option',
                style: TextStyle(
                  fontWeight: FontWeight.w800,
                  fontSize: 16.5,
                  color: Color(0xFF102A56),
                  letterSpacing: -0.2,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: _buildVehicleTile(
                title: 'Tempo',
                imageAsset: 'assets/images/popup_delivery_tempo_3d.png',
                isSelected: !isTruck,
                onTap: () {
                  if (_deliveryVehicle != 'tempo') {
                    setState(() => _deliveryVehicle = 'tempo');
                    _compileDescriptionFromForm();
                    _checkAndEstimateDistance();
                    WidgetsBinding.instance.addPostFrameCallback((_) {
                      if (_budgetCtrl.text.trim().isNotEmpty) _budgetFieldKey.currentState?.validate();
                    });
                  }
                },
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: _buildVehicleTile(
                title: 'Truck',
                imageAsset: 'assets/images/popup_moving_truck_3d.png',
                isSelected: isTruck,
                onTap: () {
                  if (_deliveryVehicle != 'truck') {
                    setState(() => _deliveryVehicle = 'truck');
                    _compileDescriptionFromForm();
                    _checkAndEstimateDistance();
                    WidgetsBinding.instance.addPostFrameCallback((_) {
                      if (_budgetCtrl.text.trim().isNotEmpty) _budgetFieldKey.currentState?.validate();
                    });
                  }
                },
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildVehicleTile({
    required String title,
    required String imageAsset,
    required bool isSelected,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
        decoration: BoxDecoration(
          color: isSelected ? const Color(0xFFEFF6FF) : Colors.white,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: isSelected ? const Color(0xFF2563EB) : const Color(0xFFE5EDF7),
            width: isSelected ? 1.8 : 1.2,
          ),
          boxShadow: [
            BoxShadow(
              color: isSelected
                  ? const Color(0xFF2563EB).withValues(alpha: 0.10)
                  : const Color(0xFF102A56).withValues(alpha: 0.03),
              blurRadius: 6,
              offset: const Offset(0, 2),
            ),
          ],
        ),
        child: Stack(
          children: [
            Positioned(
              top: 0,
              right: 0,
              child: isSelected
                  ? const Icon(Icons.check_circle_rounded, size: 18, color: Color(0xFF2563EB))
                  : Container(
                      width: 16,
                      height: 16,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        border: Border.all(color: const Color(0xFFCBD5E1), width: 1.4),
                      ),
                    ),
            ),
            Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Image.asset(
                    imageAsset,
                    width: 76,
                    height: 72,
                    fit: BoxFit.contain,
                    errorBuilder: (_, __, ___) => const Icon(Icons.directions_car_rounded, size: 48, color: Color(0xFF2563EB)),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontWeight: FontWeight.w800,
                      fontSize: 13.5,
                      color: isSelected ? const Color(0xFF1D4ED8) : const Color(0xFF102A56),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

    bool get _isLocationSet {
    if (_isDelivery) {
      if (_calculatedDistanceKm != null && _calculatedDistanceKm! > 0) {
        return true;
      }
      final hasPickup = _pickupLocation != null ||
          _pickupAddrCtrl.text.trim().isNotEmpty ||
          _pickupAreaCtrl.text.trim().isNotEmpty;
      final hasDrop = _dropLocation != null ||
          _dropAddrCtrl.text.trim().isNotEmpty ||
          _dropAreaCtrl.text.trim().isNotEmpty;
      return hasPickup && hasDrop;
    } else {
      return _location != null ||
          (_locationLabel != null && _locationLabel!.trim().isNotEmpty) ||
          _addressCtrl.text.trim().isNotEmpty ||
          _areaCtrl.text.trim().isNotEmpty;
    }
  }

  Widget _buildSuggestedBudgetCard() {
    if (Task.isGroceryCategory(_selectedCategory)) return const SizedBox.shrink();
    if (!_isLocationSet && !_isFreelancer) return const SizedBox.shrink();
    final areaCandidate = _currentAreaCandidate();

    final suggestion = Task.getBudgetSuggestion(
      _selectedCategory,
      areaText: _isFreelancer ? null : areaCandidate,
      distanceKm: _calculatedDistanceKm,
      vehicle: _deliveryVehicle,
      freelancerMode: _isFreelancer ? _freelancerPricingMode : null,
      tierId: _freelancerTierId,
      units: _freelancerUnits,
      hourlyRate: _freelancerHourlyRate,
      hours: _freelancerHours,
      title: _titleCtrl.text,
      description: _descCtrl.text,
    );
    final headerText = _isFreelancer
        ? (_freelancerManualScope
            ? 'Suggested for Selected Scope'
            : 'Suggested by Task Details')
        : 'Suggested in ${suggestion.localityName}';
    final badgeText = _isFreelancer && !_freelancerManualScope && (_freelancerDetailsReason ?? '').isNotEmpty
        ? _freelancerDetailsReason!
        : suggestion.localityTier;

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFFEEF2FF),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFC7D2FE)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(5),
                decoration: BoxDecoration(
                  color: const Color(0xFF6366F1),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: const Icon(Icons.auto_awesome, size: 14, color: Colors.white),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  headerText,
                  style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13, color: Color(0xFF1E293B)),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: 6),
              Flexible(
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2.5),
                  decoration: BoxDecoration(
                    color: const Color(0xFFE0E7FF),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(
                    badgeText,
                    style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: Color(0xFF4338CA)),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.baseline,
                      textBaseline: TextBaseline.alphabetic,
                      children: [
                        Text(
                          '₹${suggestion.suggestedBudget.toInt()}',
                          style: const TextStyle(
                            fontSize: 22,
                            fontWeight: FontWeight.w800,
                            color: Color(0xFF4338CA),
                          ),
                        ),
                        const SizedBox(width: 6),
                        Flexible(
                          child: Text(
                            '(Typical: ₹${suggestion.minBudget.toInt()}–₹${suggestion.maxBudget.toInt()})',
                            style: const TextStyle(fontSize: 11, color: Color(0xFF64748B), fontWeight: FontWeight.w600),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      _isFreelancer && _freelancerQuote != null
                          ? '${_freelancerQuote!.scopeSummary} · ${_freelancerQuote!.separateCostsTitle}'
                          : 'Average value users in this area pay for ${_selectedCategory.replaceAll('_', ' ')}',
                      style: const TextStyle(fontSize: 11, color: Color(0xFF64748B)),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              ElevatedButton(
                onPressed: () {
                  final suggestedText = suggestion.suggestedBudget.toInt().toString();
                  _budgetCtrl.text = suggestedText;
                  _lastAutoBudgetText = suggestedText;
                  _budgetFieldKey.currentState?.validate();
                },
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF6366F1),
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                  minimumSize: Size.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                  elevation: 0,
                ),
                child: const Text('Apply', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildTopHeader() {
    final userGender =
        context.watch<AuthProvider>().user?.gender ?? StorageService.getGender();
    final avatarAsset = heroAvatarAssetForGender(userGender);

    return Stack(
      clipBehavior: Clip.none,
      children: [
        const Positioned.fill(
          child: IgnorePointer(
            child: CustomPaint(
              painter: HeroMapBackgroundPainter(),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.only(bottom: 16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      GestureDetector(
                        onTap: () {
                          if (Navigator.of(context).canPop()) {
                            Navigator.of(context).pop();
                          } else {
                            context.go('/tasks');
                          }
                        },
                        child: Container(
                          width: 38,
                          height: 38,
                          decoration: const BoxDecoration(
                            color: Color(0xFFEAF2FF),
                            shape: BoxShape.circle,
                          ),
                          child: const Icon(
                            Icons.arrow_back,
                            color: Color(0xFF2563EB),
                            size: 20,
                          ),
                        ),
                      ),
                      const SizedBox(height: 14),
                      const FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerLeft,
                        child: Text(
                          'Post a Task',
                          style: TextStyle(
                            fontSize: 32,
                            fontWeight: FontWeight.w800,
                            color: Color(0xFF102A56),
                            letterSpacing: -0.6,
                          ),
                          maxLines: 1,
                        ),
                      ),
                      const SizedBox(height: 6),
                      const Text(
                        'Tell us what you need. We\'ll help you find the right person.',
                        style: TextStyle(
                          fontSize: 13.5,
                          color: Color(0xFF52627A),
                          height: 1.35,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 6),
              SizedBox(
                width: 146,
                height: 152,
                child: Image.asset(
                  avatarAsset,
                  fit: BoxFit.contain,
                  alignment: Alignment.bottomCenter,
                  errorBuilder: (_, __, ___) =>
                      const SizedBox(width: 146, height: 152),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildTaskTitleInput() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Container(
              width: 32,
              height: 32,
              decoration: BoxDecoration(
                color: const Color(0xFFEAF2FF),
                borderRadius: BorderRadius.circular(8),
              ),
              child: const Icon(Icons.edit_note_rounded, color: Color(0xFF2563EB), size: 19),
            ),
            const SizedBox(width: 8),
            const Expanded(
              child: Text(
                'Task Title',
                style: TextStyle(
                  fontSize: 18.5,
                  fontWeight: FontWeight.w800,
                  color: Color(0xFF102A56),
                  letterSpacing: -0.2,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        AnimatedBuilder(
          animation: _titleFocus,
          builder: (context, child) {
            final hasFocus = _titleFocus.hasFocus;
            return AnimatedContainer(
              duration: const Duration(milliseconds: 180),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(
                  color: hasFocus
                      ? const Color(0xFF2563EB)
                      : const Color(0xFFE5EDF7),
                  width: hasFocus ? 1.5 : 1.2,
                ),
                boxShadow: [
                  BoxShadow(
                    color: hasFocus
                        ? const Color(0xFF2563EB).withValues(alpha: 0.08)
                        : const Color(0xFF102A56).withValues(alpha: 0.04),
                    blurRadius: hasFocus ? 14 : 10,
                    offset: const Offset(0, 3),
                  ),
                ],
              ),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
              child: child,
            );
          },
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: const Color(0xFFDCEBFF),
                  borderRadius: BorderRadius.circular(10),
                ),
                alignment: Alignment.center,
                child: const Text(
                  'T',
                  style: TextStyle(
                    color: Color(0xFF2563EB),
                    fontWeight: FontWeight.w800,
                    fontSize: 17,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: TextFormField(
                  controller: _titleCtrl,
                  focusNode: _titleFocus,
                  textCapitalization: TextCapitalization.sentences,
                  textInputAction: TextInputAction.next,
                  style: const TextStyle(
                    color: Color(0xFF102A56),
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                  ),
                  decoration: const InputDecoration(
                    filled: false,
                    isDense: true,
                    border: InputBorder.none,
                    enabledBorder: InputBorder.none,
                    focusedBorder: InputBorder.none,
                    errorBorder: InputBorder.none,
                    focusedErrorBorder: InputBorder.none,
                    disabledBorder: InputBorder.none,
                    hintText: 'Task Title',
                    hintStyle: TextStyle(
                      color: Color(0xFF94A3B8),
                      fontSize: 15,
                      fontWeight: FontWeight.w500,
                    ),
                    errorStyle: TextStyle(
                      color: AppColors.danger,
                      fontSize: 12,
                      fontWeight: FontWeight.w500,
                    ),
                    contentPadding: EdgeInsets.symmetric(vertical: 12),
                  ),
                  validator: _validateTaskTitle,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildCategoryCard({
    required String label,
    required String groupName,
    required String defaultId,
    required String image,
  }) {
    final group = TaskCategoryGroup.all.firstWhere(
      (g) => g.label == groupName,
      orElse: () => TaskCategoryGroup(label: groupName, icon: '📋', categoryIds: [defaultId]),
    );
    final isSelected = group.containsCategory(_selectedCategory);

    return GestureDetector(
      onTap: () async {
        if (groupName == 'Delivery and Transport' || groupName == 'Delivery & Moving') {
          setState(() {
            _applySelectedCategory('delivery');
          });
          DeliveryLocationSheet.show(
            context,
            initialPickupAddress: _pickupAddrCtrl.text.isNotEmpty ? _pickupAddrCtrl.text : null,
            initialPickupLocation: _pickupLocation,
            initialDropAddress: _dropAddrCtrl.text.isNotEmpty ? _dropAddrCtrl.text : null,
            initialDropLocation: _dropLocation,
            initialTitle: _titleCtrl.text.isNotEmpty ? _titleCtrl.text : null,
          );
          return;
        }
        if (group.subCategories.length <= 1) {
          setState(() {
            _applySelectedCategory(defaultId);
          });
          _checkAndEstimateDistance();
          final locData = await CategoryLocationSheet.show(
            context,
            parentGroup: group,
            initialAddress: _dropAddrCtrl.text.isNotEmpty ? _dropAddrCtrl.text : null,
            initialLocation: _dropLocation ?? _location,
            initialTitle: _titleCtrl.text.isNotEmpty ? _titleCtrl.text : null,
            onLocationConfirmed: (data) {
              setState(() {
                final addr = data['address'] as String? ?? '';
                final loc = data['location'] as LatLng?;
                if (addr.isNotEmpty) {
                  _dropAddrCtrl.text = addr;
                  _addressCtrl.text = addr;
                }
                if (loc != null) {
                  _dropLocation = loc;
                  _location = loc;
                }
              });
              _checkAndEstimateDistance();
            },
          );
          if (locData != null && mounted) {
            await _navigateToCategoryPriceBreakdown(
              parentGroup: group,
              subCategory: group.subCategories.isNotEmpty ? group.subCategories.first : null,
              locationData: locData,
            );
          }
        } else {
          _showSubCategorySheet(group);
        }
      },
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        constraints: const BoxConstraints(minHeight: 82),
        padding: const EdgeInsets.fromLTRB(8, 8, 6, 8),
        decoration: BoxDecoration(
          gradient: isSelected
              ? const LinearGradient(
                  colors: [Color(0xFF347BFA), Color(0xFF0B63F6)],
                  begin: Alignment.centerLeft,
                  end: Alignment.centerRight,
                )
              : null,
          color: isSelected ? null : Colors.white,
          borderRadius: BorderRadius.circular(16),
          border: isSelected
              ? null
              : Border.all(color: const Color(0xFFE5EDF7), width: 1.2),
          boxShadow: [
            BoxShadow(
              color: isSelected
                  ? const Color(0xFF0B63F6).withValues(alpha: 0.28)
                  : const Color(0xFF102A56).withValues(alpha: 0.03),
              blurRadius: isSelected ? 10 : 6,
              offset: const Offset(0, 3),
            ),
          ],
        ),
        child: Row(
          children: [
            Image.asset(
              image,
              width: 40,
              height: 40,
              fit: BoxFit.contain,
              errorBuilder: (_, __, ___) => const Icon(Icons.category_rounded, size: 32, color: Color(0xFF2563EB)),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    label,
                    style: TextStyle(
                      fontSize: 12.0,
                      fontWeight: FontWeight.w700,
                      color: isSelected ? Colors.white : const Color(0xFF102A56),
                      letterSpacing: -0.2,
                      height: 1.15,
                    ),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  if (isSelected && _selectedCategory != defaultId) ...[
                    const SizedBox(height: 2),
                    Text(
                      TaskCategory.all.firstWhere(
                        (c) => c.id == _selectedCategory,
                        orElse: () => const TaskCategory(id: '', label: '', icon: ''),
                      ).label,
                      style: const TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w600,
                        color: Colors.white70,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 2),
            if (isSelected)
              Padding(
                padding: const EdgeInsets.only(left: 2),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Container(
                      width: 17,
                      height: 17,
                      decoration: const BoxDecoration(
                        color: Colors.white,
                        shape: BoxShape.circle,
                      ),
                      child: const Icon(Icons.check, size: 11, color: Color(0xFF0B63F6)),
                    ),
                    const SizedBox(height: 4),
                    const Icon(Icons.chevron_right_rounded, size: 15, color: Colors.white),
                  ],
                ),
              )
            else
              const Icon(Icons.chevron_right_rounded, size: 18, color: Color(0xFF94A3B8)),
          ],
        ),
      ),
    );
  }

  Widget _buildCategorySection() {
    final categories = [
      (
        label: 'Delivery and Transport',
        groupName: 'Delivery and Transport',
        defaultId: 'delivery',
        image: 'assets/images/cat_3d_delivery.png',
      ),
      (
        label: 'Repair',
        groupName: 'Repair',
        defaultId: 'repair',
        image: 'assets/images/cat_3d_repair.png',
      ),
      (
        label: 'Home',
        groupName: 'Home',
        defaultId: 'cleaning',
        image: 'assets/images/cat_3d_home.png',
      ),
      (
        label: 'Grocery & Shopping',
        groupName: 'Grocery & Shopping',
        defaultId: 'shopping',
        image: 'assets/images/cat_3d_shopping.png',
      ),
      (
        label: 'Professional',
        groupName: 'Professional',
        defaultId: 'freelancer',
        image: 'assets/images/cat_3d_professional.png',
      ),
      (
        label: 'Care Services',
        groupName: 'Care Services',
        defaultId: 'child_care',
        image: 'assets/images/cat_3d_care.png',
      ),
    ];

    final otherGroup = TaskCategoryGroup.all.firstWhere(
      (g) => g.label == 'Other',
      orElse: () => const TaskCategoryGroup(label: 'Other', icon: '📋', categoryIds: ['other']),
    );
    final isOtherSelected = otherGroup.categoryIds.contains(_selectedCategory);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(
                color: const Color(0xFFEAF2FF),
                borderRadius: BorderRadius.circular(10),
              ),
              child: const Icon(Icons.grid_view_rounded, color: Color(0xFF2563EB), size: 20),
            ),
            const SizedBox(width: 10),
            const Expanded(
              child: Text(
                'Select Category',
                style: TextStyle(
                  fontSize: 18.5,
                  fontWeight: FontWeight.w800,
                  color: Color(0xFF102A56),
                  letterSpacing: -0.2,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Column(
          children: [
            Row(
              children: [
                Expanded(
                  child: _buildCategoryCard(
                    label: categories[0].label,
                    groupName: categories[0].groupName,
                    defaultId: categories[0].defaultId,
                    image: categories[0].image,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: _buildCategoryCard(
                    label: categories[1].label,
                    groupName: categories[1].groupName,
                    defaultId: categories[1].defaultId,
                    image: categories[1].image,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: _buildCategoryCard(
                    label: categories[2].label,
                    groupName: categories[2].groupName,
                    defaultId: categories[2].defaultId,
                    image: categories[2].image,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: _buildCategoryCard(
                    label: categories[3].label,
                    groupName: categories[3].groupName,
                    defaultId: categories[3].defaultId,
                    image: categories[3].image,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: _buildCategoryCard(
                    label: categories[4].label,
                    groupName: categories[4].groupName,
                    defaultId: categories[4].defaultId,
                    image: categories[4].image,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: _buildCategoryCard(
                    label: categories[5].label,
                    groupName: categories[5].groupName,
                    defaultId: categories[5].defaultId,
                    image: categories[5].image,
                  ),
                ),
              ],
            ),
          ],
        ),
        const SizedBox(height: 10),
        GestureDetector(
          onTap: () async {
            setState(() {
              _applySelectedCategory('other');
            });
            _checkAndEstimateDistance();
            final locData = await CategoryLocationSheet.show(
              context,
              parentGroup: otherGroup,
              initialAddress: _dropAddrCtrl.text.isNotEmpty ? _dropAddrCtrl.text : null,
              initialLocation: _dropLocation ?? _location,
              initialTitle: _titleCtrl.text.isNotEmpty ? _titleCtrl.text : null,
              onLocationConfirmed: (data) {
                setState(() {
                  final addr = data['address'] as String? ?? '';
                  final loc = data['location'] as LatLng?;
                  if (addr.isNotEmpty) {
                    _dropAddrCtrl.text = addr;
                    _addressCtrl.text = addr;
                  }
                  if (loc != null) {
                    _dropLocation = loc;
                    _location = loc;
                  }
                });
                _checkAndEstimateDistance();
              },
            );
            if (locData != null && mounted) {
              await _navigateToCategoryPriceBreakdown(
                parentGroup: otherGroup,
                subCategory: otherGroup.subCategories.isNotEmpty ? otherGroup.subCategories.first : null,
                locationData: locData,
              );
            }
          },
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 200),
            constraints: const BoxConstraints(minHeight: 76),
            padding: const EdgeInsets.symmetric(horizontal: 14),
            decoration: BoxDecoration(
              gradient: isOtherSelected
                  ? const LinearGradient(
                      colors: [Color(0xFF347BFA), Color(0xFF0B63F6)],
                      begin: Alignment.centerLeft,
                      end: Alignment.centerRight,
                    )
                  : null,
              color: isOtherSelected ? null : Colors.white,
              borderRadius: BorderRadius.circular(16),
              border: isOtherSelected
                  ? null
                  : Border.all(color: const Color(0xFFE5EDF7), width: 1.2),
              boxShadow: [
                BoxShadow(
                  color: isOtherSelected
                      ? const Color(0xFF0B63F6).withValues(alpha: 0.28)
                      : const Color(0xFF102A56).withValues(alpha: 0.03),
                  blurRadius: isOtherSelected ? 10 : 6,
                  offset: const Offset(0, 3),
                ),
              ],
            ),
            child: Row(
              children: [
                Container(
                  width: 42,
                  height: 42,
                  decoration: BoxDecoration(
                    color: isOtherSelected
                        ? Colors.white.withValues(alpha: 0.2)
                        : const Color(0xFFEAF2FF),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Icon(
                    Icons.more_horiz_rounded,
                    color: isOtherSelected ? Colors.white : const Color(0xFF2563EB),
                    size: 24,
                  ),
                ),
                const SizedBox(width: 12),
                Text(
                  'Other',
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    color: isOtherSelected ? Colors.white : const Color(0xFF102A56),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Align(
                    alignment: Alignment.bottomRight,
                    child: Image.asset(
                      'assets/images/cat_3d_other_skyline.png',
                      height: 58,
                      fit: BoxFit.contain,
                      alignment: Alignment.bottomRight,
                      errorBuilder: (_, __, ___) => const SizedBox.shrink(),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Icon(
                  Icons.chevron_right_rounded,
                  size: 20,
                  color: isOtherSelected ? Colors.white : const Color(0xFF94A3B8),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildBudgetField() {
    if (Task.isGroceryCategory(_selectedCategory)) {
      return const SizedBox.shrink();
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Prominent Section Header for Budget & Price Breakdown
        Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: const Color(0xFFE5EDF7), width: 1.2),
            boxShadow: [
              BoxShadow(
                color: const Color(0xFF102A56).withValues(alpha: 0.03),
                blurRadius: 8,
                offset: const Offset(0, 2),
              ),
            ],
          ),
          child: Row(
            children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: const Color(0xFFEEF2FF),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: const Icon(
                  Icons.account_balance_wallet_rounded,
                  color: Color(0xFF4F46E5),
                  size: 20,
                ),
              ),
              const SizedBox(width: 12),
              const Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Budget & Price Breakdown',
                      style: TextStyle(
                        fontSize: 17.5,
                        fontWeight: FontWeight.w800,
                        color: Color(0xFF102A56),
                        letterSpacing: -0.2,
                      ),
                    ),
                    SizedBox(height: 2),
                    Text(
                      'Set your offer and view detailed price breakdown',
                      style: TextStyle(
                        fontSize: 12.5,
                        color: Color(0xFF52627A),
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        const Text(
          'Budget',
          style: TextStyle(
            fontWeight: FontWeight.w800,
            fontSize: 15,
            color: Color(0xFF102A56),
          ),
        ),
        const SizedBox(height: 6),
        TextFormField(
          key: _budgetFieldKey,
          controller: _budgetCtrl,
          autovalidateMode: AutovalidateMode.onUserInteraction,
          focusNode: _budgetFocus,
          keyboardType: TextInputType.number,
          decoration: InputDecoration(
            labelText: 'Budget (₹)',
            hintText: _isDelivery
                ? (_calculatedDistanceKm != null
                    ? 'Min ₹${Task.calculateDistancePrice(_calculatedDistanceKm!, _selectedCategory, vehicle: _deliveryVehicle).toInt()} (${_calculatedDistanceKm!.toStringAsFixed(1)} km · ${Task.distancePriceDescription(_calculatedDistanceKm!, _selectedCategory, vehicle: _deliveryVehicle)})'
                    : (_selectedCategory == 'delivery'
                        ? 'Minimum ₹${Task.minBudgetForCategory(_selectedCategory, vehicle: _deliveryVehicle).toInt()} (${_deliveryVehicle == 'bike' ? '₹12/km Bike' : '₹18/km Rikshaw'})'
                        : 'Set locations to calculate (Min ₹${Task.minBudgetForCategory(_selectedCategory, vehicle: _deliveryVehicle).toInt()})'))
                : (_isFreelancer && _freelancerQuote != null
                    ? 'Minimum ₹${_freelancerQuote!.minBudget.toInt()} (${_freelancerQuote!.scopeSummary})'
                    : 'Minimum ₹${Task.minBudgetForCategory(_selectedCategory, vehicle: _deliveryVehicle).toInt()}'),
            helperText: _isDelivery
                ? (_selectedCategory == 'delivery'
                    ? (_calculatedDistanceKm != null
                        ? 'Rate: ${_deliveryVehicle == 'bike' ? '₹12/km (Bike)' : '₹18/km (Rikshaw)'} · Fare: ₹${Task.calculateDistancePrice(_calculatedDistanceKm!, _selectedCategory, vehicle: _deliveryVehicle).toInt()} (${_calculatedDistanceKm!.toStringAsFixed(1)} km)'
                        : 'Rate: ${_deliveryVehicle == 'bike' ? '₹12/km (Bike · Min ₹24)' : '₹18/km (Rikshaw · Min ₹30)'}')
                    : (_calculatedDistanceKm != null
                        ? 'Rate: ${Task.distancePriceDescription(_calculatedDistanceKm!, _selectedCategory, vehicle: _deliveryVehicle)} · Fare: ₹${Task.calculateDistancePrice(_calculatedDistanceKm!, _selectedCategory, vehicle: _deliveryVehicle).toInt()} (${_calculatedDistanceKm!.toStringAsFixed(1)} km)'
                        : 'Rate: ${Task.distancePriceDescription(1.0, _selectedCategory, vehicle: _deliveryVehicle)}'))
                : (_isFreelancer && _freelancerQuote != null
                    ? 'Min ₹${_freelancerQuote!.minBudget.toInt()} · ${_freelancerQuote!.scopeSummary} (${_freelancerQuote!.separateCostsTitle})'
                    : 'Market minimum for ${_selectedCategory.replaceAll('_', ' ')} is ₹${Task.minBudgetForCategory(_selectedCategory, vehicle: _deliveryVehicle).toInt()}'),
            helperMaxLines: 2,
            prefixIcon: const Icon(Icons.currency_rupee, color: Color(0xFF2563EB)),
            filled: true,
            fillColor: Colors.white,
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(14),
              borderSide: const BorderSide(color: Color(0xFFE5EDF7)),
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(14),
              borderSide: const BorderSide(color: Color(0xFFE5EDF7)),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(14),
              borderSide: const BorderSide(color: Color(0xFF2563EB), width: 1.5),
            ),
          ),
          validator: (v) {
            final n = double.tryParse(v ?? '');
            if (n == null || n <= 0) return 'Please enter a budget';
            if (_isDelivery) {
              if (_calculatedDistanceKm != null) {
                final distMin = Task.calculateDistancePrice(_calculatedDistanceKm!, _selectedCategory, vehicle: _deliveryVehicle);
                if (n < distMin) {
                  return 'Minimum ₹${distMin.toInt()} for ${_calculatedDistanceKm!.toStringAsFixed(1)} km (${Task.distancePriceDescription(_calculatedDistanceKm!, _selectedCategory, vehicle: _deliveryVehicle)})';
                }
              } else {
                final catMin = Task.minBudgetForCategory(_selectedCategory, vehicle: _deliveryVehicle);
                if (catMin > 0 && n < catMin) {
                  return 'Minimum budget for ${_selectedCategory.replaceAll('_', ' ')} is ₹${catMin.toInt()}';
                }
              }
            } else {
              final minAllowed = _currentMinBudget();
              if (n < minAllowed) {
                return _currentMinBudgetMessage();
              }
            }
            return null;
          },
        ),
      ],
    );
  }

  int _storeFetchSeq = 0;
  bool _loadingNearbyStores = false;
  bool _userPickedStoreManually = false;

  String _extractAreaName(String dropAddr) {
    if (dropAddr.trim().isEmpty) return 'Nearby Area';
    final parts = dropAddr.split(',');
    var area = parts.first.trim();
    if (area.length > 25 && parts.length > 1) {
      area = parts[1].trim();
    }
    return area.isEmpty ? 'Nearby Area' : area;
  }

  void _updateSuggestedStoresForDrop(String dropAddr, LatLng? dropLoc) async {
    final area = _extractAreaName(dropAddr);
    if (dropLoc == null) {
      if (dropAddr.trim().length >= 3) {
        try {
          final geocoded = await LocationSearchService.geocodeAddress(dropAddr.trim());
          if (geocoded != null && mounted) {
            _dropLocation = geocoded;
            _updateSuggestedStoresForDrop(dropAddr, geocoded);
            return;
          }
        } catch (_) {}
      }
      if (mounted) {
        setState(() {
          _loadingNearbyStores = false;
          _hasFetchedNearbyStores = false;
          if (!_userPickedStoreManually) {
            _suggestedGroceryStoresList = [];
            _selectedGroceryStoreName = null;
          }
        });
      }
      return;
    }

    final seq = ++_storeFetchSeq;
    if (mounted) {
      setState(() {
        _loadingNearbyStores = true;
        _storeSearchResults = [];
        _storeSearchCtrl.clear();
        if (!_userPickedStoreManually) {
          _suggestedGroceryStoresList = [];
          _selectedGroceryStoreName = null;
        }
      });
    }

    // Fetch 100% REAL map-verified stores within 10 km (Photon + Nominatim + Overpass)
    LocationSearchService.searchNearbyGroceryStores(
      dropLoc,
      radiusKm: 10.0,
      areaFallback: area,
    ).then((realStores) {
      if (!mounted || seq != _storeFetchSeq) return;
      setState(() {
        _loadingNearbyStores = false;
        _hasFetchedNearbyStores = true;
        _suggestedGroceryStoresList = realStores.where((s) {
          final d = ((s['distanceKm'] ?? s['straightKm'] ?? 0.0) as num).toDouble();
          final st = ((s['straightKm'] ?? 0.0) as num).toDouble();
          if (d > 10.0 || st > 10.0) return false;
          return s['hasAllItems'] == true ||
            LocationSearchService.isAllItemsStore(
              s['name'] as String? ?? '',
              s['shopType'] as String? ?? '',
              s['amenity'] as String? ?? '',
            );
        }).toList();
        if (!_userPickedStoreManually && _selectedGroceryStoreName == null && _suggestedGroceryStoresList.isNotEmpty) {
          _selectGroceryStore(_suggestedGroceryStoresList.first, isManual: false);
        }
      });
    }).catchError((_) {
      if (mounted && seq == _storeFetchSeq) {
        setState(() {
          _loadingNearbyStores = false;
          _hasFetchedNearbyStores = true;
        });
      }
    });
  }

  void _onStoreSearchChanged(String raw) {
    _storeSearchDebounce?.cancel();
    final q = raw.trim();
    if (q.isEmpty) {
      if (_storeSearchResults.isNotEmpty || _searchingStoresByName) {
        setState(() {
          _storeSearchResults = [];
          _searchingStoresByName = false;
        });
      }
      return;
    }

    // Auto-detect and resolve Google Maps shared links (e.g. maps.app.goo.gl, google.com/maps)
    if (q.startsWith('http://') ||
        q.startsWith('https://') ||
        q.contains('maps.app.goo.gl') ||
        q.contains('google.com/maps') ||
        q.contains('goo.gl/maps')) {
      setState(() => _searchingStoresByName = true);
      LocationSearchService.resolveGoogleMapsUrl(q, userLocation: _dropLocation ?? _location).then((resolved) {
        if (!mounted) return;
        setState(() => _searchingStoresByName = false);
        if (resolved != null) {
          final resNorm = (resolved['name'] as String).toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');
          if (!_suggestedGroceryStoresList.any((s) => (s['name'] as String).toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '') == resNorm)) {
            _suggestedGroceryStoresList.insert(0, resolved);
          }
          _selectGroceryStore(resolved);
        }
      });
      return;
    }

    final inMem = _suggestedGroceryStoresList.where((s) {
      final name = (s['name'] as String? ?? '').toLowerCase();
      final addr = (s['address'] as String? ?? '').toLowerCase();
      final qLower = q.toLowerCase();
      return name.contains(qLower) || addr.contains(qLower);
    }).toList();

    setState(() {
      _storeSearchResults = inMem;
      _searchingStoresByName = true;
    });

    final center = _dropLocation ?? _location ?? LocationSearchService.defaultPuneCenter;

    _storeSearchDebounce = Timer(const Duration(milliseconds: 200), () async {
      final area = _extractAreaName(_dropAddrCtrl.text);
      final matches = await LocationSearchService.searchStoresByName(
        q,
        center,
        radiusKm: 10.0,
        areaFallback: area,
      );
      if (!mounted) return;
      if (_storeSearchCtrl.text.trim() != q) return;

      final merged = <Map<String, dynamic>>[...inMem];
      for (final m in matches) {
        final d = ((m['distanceKm'] ?? m['straightKm'] ?? 0.0) as num).toDouble();
        final st = ((m['straightKm'] ?? 0.0) as num).toDouble();
        if (d > 10.0 || st > 10.0) continue;
        if (!merged.any((ex) => (ex['name'] as String).toLowerCase() == (m['name'] as String).toLowerCase())) {
          merged.add(m);
        }
      }
      merged.sort((a, b) =>
          ((a['distanceKm'] ?? a['straightKm'] ?? 0.0) as num)
              .compareTo((b['distanceKm'] ?? b['straightKm'] ?? 0.0) as num));

      setState(() {
        _storeSearchResults = merged;
        _searchingStoresByName = false;
      });
    });
  }

  Future<void> _pickStoreFromGoogleMap() async {
    final result = await Navigator.push<Map<String, dynamic>>(
      context,
      MaterialPageRoute(
        builder: (_) => MapLocationPicker(
          initialLocation: _pickupLocation ?? _dropLocation ?? _location,
        ),
        fullscreenDialog: true,
      ),
    );
    if (result != null && mounted) {
      final picked = result['location'] as LatLng?;
      final addr = (result['address'] as String?)?.trim() ?? '';
      if (picked == null) return;

      String storeName = addr.split(',').first.trim();
      if (storeName.isEmpty) storeName = 'Selected Grocery Store';

      double distKm = 1.5;
      if (_dropLocation != null) {
        final m = Geolocator.distanceBetween(
          picked.latitude,
          picked.longitude,
          _dropLocation!.latitude,
          _dropLocation!.longitude,
        );
        distKm = double.parse(((m / 1000.0) * 1.25).clamp(0.2, 10.0).toStringAsFixed(1));
      }

      final customStore = {
        'name': storeName,
        'tag': 'Selected on Map',
        'distanceKm': distKm,
        'address': addr.isNotEmpty ? addr : 'Selected Map Location',
        'icon': Icons.pin_drop_rounded,
        'color': const Color(0xFF16A34A),
        'lat': picked.latitude,
        'lng': picked.longitude,
      };

      setState(() {
        _userPickedStoreManually = true;
        _pickupLocation = picked;
        final fullPickedAddr = addr.isNotEmpty && !addr.toLowerCase().startsWith(storeName.toLowerCase())
            ? '$storeName, $addr'
            : (addr.isNotEmpty ? addr : storeName);
        _pickupAddrCtrl.text = fullPickedAddr;
        _selectedGroceryStoreName = storeName;
        _calculatedDistanceKm = distKm;
        _suggestedGroceryStoresList.removeWhere((s) => s['name'] == storeName);
        _suggestedGroceryStoresList.insert(0, customStore);
        _isStoreDropdownOpen = false;
      });

      final travelFare = Task.calculateDistancePrice(distKm, 'groceries');
      const handlingFee = 40.0;
      final totalBudget = travelFare + handlingFee;
      _syncAutoBudget(totalBudget);
      _compileDescriptionFromForm();
      _recalcDistance();
    }
  }

  void _selectGroceryStore(Map<String, dynamic> store, {bool isManual = true}) {
    final dist = (store['distanceKm'] as num).toDouble().clamp(0.1, 10.0);
    final double? storeLat = (store['lat'] as num?)?.toDouble();
    final double? storeLng = (store['lng'] as num?)?.toDouble();
    final addr = (store['address'] as String?)?.trim() ?? '';
    final name = (store['name'] as String?)?.trim() ?? 'Grocery Store';
    final fullStoreAddr = addr.isNotEmpty && !addr.toLowerCase().startsWith(name.toLowerCase())
        ? '$name, $addr'
        : (addr.isNotEmpty ? addr : name);

    setState(() {
      _userPickedStoreManually = isManual;
      _selectedGroceryStoreName = name;
      _calculatedDistanceKm = dist;
      _pickupAddrCtrl.text = fullStoreAddr;
      if (storeLat != null && storeLng != null && storeLat != 0.0 && storeLng != 0.0) {
        _pickupLocation = LatLng(storeLat, storeLng);
      } else {
        _pickupLocation = null;
        LocationSearchService.geocodeAddress(fullStoreAddr).then((loc) {
          if (loc != null && mounted && _selectedGroceryStoreName == name) {
            setState(() => _pickupLocation = loc);
          }
        });
      }
      _isStoreDropdownOpen = false;
      _storeSearchCtrl.clear();
      _storeSearchResults = [];
      _searchingStoresByName = false;
    });
    _storeSearchFocus.unfocus();
    final travelFare = Task.calculateDistancePrice(dist, 'groceries');
    const handlingFee = 40.0;
    final totalBudget = travelFare + handlingFee;
    _syncAutoBudget(totalBudget);
    _compileDescriptionFromForm();
    if (_dropLocation != null && _pickupLocation != null) {
      _recalcDistance();
    }
  }

  Future<void> _setCustomGroceryStore(String storeName) async {
    final trimmed = storeName.trim();
    if (trimmed.isEmpty) return;

    final center = _dropLocation ?? _location;

    // Direct Google Maps URL support
    if (trimmed.startsWith('http://') ||
        trimmed.startsWith('https://') ||
        trimmed.contains('maps.app.goo.gl') ||
        trimmed.contains('google.com/maps') ||
        trimmed.contains('goo.gl/maps')) {
      final resolved = await LocationSearchService.resolveGoogleMapsUrl(trimmed, userLocation: center);
      if (mounted && resolved != null) {
        final resNorm = (resolved['name'] as String).toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');
        if (!_suggestedGroceryStoresList.any((s) => (s['name'] as String).toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '') == resNorm)) {
          _suggestedGroceryStoresList.insert(0, resolved);
        }
        _selectGroceryStore(resolved);
        return;
      }
    }
    if (center != null) {
      final matches = await LocationSearchService.searchStoresByName(
        trimmed,
        center,
        radiusKm: 10.0,
        areaFallback: _extractAreaName(_dropAddrCtrl.text),
      );
      if (mounted && matches.isNotEmpty) {
        final best = matches.first;
        final bestNorm = (best['name'] as String).toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');
        if (!_suggestedGroceryStoresList.any((s) => (s['name'] as String).toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '') == bestNorm)) {
          _suggestedGroceryStoresList.insert(0, best);
        }
        _selectGroceryStore(best);
        setState(() => _showCustomStoreInput = false);
        return;
      }
    }

    if (!mounted) return;
    LatLng? customLoc;
    double customDist = 2.0;
    if (center != null) {
      try {
        final queryWithArea = '$trimmed, ${_extractAreaName(_dropAddrCtrl.text)}';
        final geocoded = await LocationSearchService.geocodeAddress(queryWithArea);
        if (geocoded != null) {
          final distFromDrop = const Distance().as(LengthUnit.Kilometer, center, geocoded);
          if (distFromDrop <= 10.0) {
            customLoc = geocoded;
            customDist = distFromDrop.clamp(0.1, 10.0);
          }
        }
      } catch (_) {}
    }

    setState(() {
      _userPickedStoreManually = true;
      _selectedGroceryStoreName = trimmed;
      _calculatedDistanceKm = customDist.clamp(0.1, 10.0);
      _pickupAddrCtrl.text = trimmed;
      _pickupLocation = customLoc;
      _isStoreDropdownOpen = false;
      _showCustomStoreInput = false;
    });
    final travelFare = Task.calculateDistancePrice(customDist, 'groceries');
    const handlingFee = 40.0;
    final totalBudget = travelFare + handlingFee;
    _syncAutoBudget(totalBudget);
    _compileDescriptionFromForm();
  }

  void _showGroceryWeightLimitDialog(double currentWeight) {
    showDialog(
      context: context,
      builder: (alertCtx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: const Color(0xFFFEE2E2),
                borderRadius: BorderRadius.circular(10),
              ),
              child: const Icon(Icons.warning_amber_rounded, color: Color(0xFFDC2626), size: 26),
            ),
            const SizedBox(width: 10),
            const Expanded(
              child: Text(
                'Weight Limit Exceeded',
                style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: Color(0xFF102A56)),
              ),
            ),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Two-wheeler (Bike / Scooty) delivery has a strict maximum capacity of 20 kg for road safety.',
              style: TextStyle(fontSize: 13, color: Color(0xFF334155), height: 1.4),
            ),
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: const Color(0xFFFEF2F2),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: const Color(0xFFFECACA)),
              ),
              child: Column(
                children: [
                  const Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text('Max Allowed Weight:', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: Color(0xFF64748B))),
                      Text('20.0 kg', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: Color(0xFF102A56))),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text('Current Items Total:', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: Color(0xFFDC2626))),
                      Text('${currentWeight.toStringAsFixed(1)} kg', style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: Color(0xFFDC2626))),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            const Text(
              'Please manage weight or reduce item quantities in your list so that total weight stays within 20 kg.',
              style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: Color(0xFF475569)),
            ),
          ],
        ),
        actions: [
          ElevatedButton(
            onPressed: () {
              Navigator.pop(alertCtx);
              _openGroceryItemPicker();
            },
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFF2563EB),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
            ),
            child: const Text('Manage Weight & Items', style: TextStyle(fontWeight: FontWeight.w700, color: Colors.white)),
          ),
        ],
      ),
    );
  }

  Widget _buildGroceryLocationSection() {


    final hasSelectedStore = _selectedGroceryStoreName != null &&
        _selectedGroceryStoreName!.trim().isNotEmpty;

    final currentStore = _suggestedGroceryStoresList.firstWhere(
      (s) => s['name'] == _selectedGroceryStoreName,
      orElse: () => {
        'name': hasSelectedStore
            ? _selectedGroceryStoreName!
            : (_dropLocation == null
                ? 'Set Delivery Address first'
                : (_loadingNearbyStores
                    ? 'Finding stores within 10 km...'
                    : 'Search or Pick a Store')),
        'tag': 'Supermarket',
        'distanceKm': _calculatedDistanceKm ?? 0.0,
        'address': hasSelectedStore
            ? (_pickupAddrCtrl.text.trim().isNotEmpty
                ? _pickupAddrCtrl.text.trim()
                : 'Selected Store')
            : (_dropLocation == null
                ? 'Nearby stores load automatically once you set Delivery Address'
                : (_loadingNearbyStores
                    ? 'Fetching stores near your location'
                    : 'Tap search to enter store name or pick on map')),
        'icon': Icons.storefront_rounded,
        'color': const Color(0xFF16A34A),
        'hasAllItems': true,
      },
    );

    final dist = (_calculatedDistanceKm ?? (currentStore['distanceKm'] as num).toDouble()).clamp(0.1, 10.0);
    final isSearchingQuery = _storeSearchCtrl.text.trim().isNotEmpty;
    var displayedStores = (isSearchingQuery ? _storeSearchResults : _suggestedGroceryStoresList)
        .where((s) {
          final d = ((s['distanceKm'] ?? s['straightKm'] ?? 0.0) as num).toDouble();
          final st = ((s['straightKm'] ?? 0.0) as num).toDouble();
          if (d > 10.0 || st > 10.0) return false;
          return s['hasAllItems'] == true ||
              LocationSearchService.isAllItemsStore(
                s['name'] as String? ?? '',
                s['shopType'] as String? ?? '',
                s['amenity'] as String? ?? '',
              );
        })
        .toList();

    final selectedItemCats = _selectedGroceryItems.map((e) => e.category).toSet();
    final bool hasSelectedItems = selectedItemCats.isNotEmpty;

    int getStoreItemMatchScore(Map<String, dynamic> store) {
      if (!hasSelectedItems) return 0;
      final tag = (store['tag'] as String? ?? '').toLowerCase();
      final name = (store['name'] as String? ?? '').toLowerCase();
      final storeCats = (store['categories'] as List<dynamic>? ?? [])
          .map((e) => e.toString().toLowerCase())
          .toSet();
      final isAllStore = store['hasAllItems'] == true ||
          tag.contains('supermarket') ||
          name.contains('supermarket') ||
          name.contains('mart');

      bool directSpecializedMatch = false;
      for (final cat in selectedItemCats) {
        final catLower = cat.toLowerCase();
        if (storeCats.contains(catLower)) {
          directSpecializedMatch = true;
          break;
        }
        if (cat == 'Vegetables & Fruits') {
          if (tag.contains('vegetable') ||
              name.contains('vegetable') ||
              name.contains('vegitable') ||
              name.contains('bhaji') ||
              name.contains('fruit') ||
              name.contains('produce') ||
              name.contains('mandi')) {
            directSpecializedMatch = true;
            break;
          }
        } else if (cat == 'Staples & Dals' || cat == 'Oils & Masalas') {
          if (tag.contains('kirana') ||
              name.contains('kirana') ||
              name.contains('provision') ||
              name.contains('grocery')) {
            directSpecializedMatch = true;
            break;
          }
        } else if (cat == 'Dairy & Breakfast') {
          if (tag.contains('dairy') ||
              name.contains('dairy') ||
              name.contains('milk') ||
              name.contains('doodh')) {
            directSpecializedMatch = true;
            break;
          }
        }
      }

      if (directSpecializedMatch && !isAllStore) return 3; // Specialized store for selected items
      if (directSpecializedMatch && isAllStore) return 2;  // Supermarket with selected items
      if (isAllStore) return 1;                          // All-in-one supermarket
      return 0;                                          // Other stores
    }

    // Sort: 1) Match with selected items & category, 2) Proximity / Prominence
    displayedStores.sort((a, b) {
      if (hasSelectedItems) {
        final scoreA = getStoreItemMatchScore(a);
        final scoreB = getStoreItemMatchScore(b);
        if (scoreA != scoreB) {
          return scoreB.compareTo(scoreA); // Higher match score first!
        }
      }
      final distA = ((a['distanceKm'] ?? a['straightKm'] ?? 0.0) as num).toDouble();
      final distB = ((b['distanceKm'] ?? b['straightKm'] ?? 0.0) as num).toDouble();
      final distComp = distA.compareTo(distB);
      if (distComp != 0) return distComp;
      return ((b['ratingScore'] ?? 0.0) as num).compareTo((a['ratingScore'] ?? 0.0) as num);
    });

    // Deduplication pass: ensure zero repeated/duplicate stores in the UI list
    final seenNamesInUi = <String>{};
    final dedupedList = <Map<String, dynamic>>[];
    for (final s in displayedStores) {
      final norm = (s['name'] as String).toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');
      if (seenNamesInUi.add(norm)) {
        dedupedList.add(s);
      }
    }
    displayedStores = dedupedList;
    final hasDropAddr = _dropAddrCtrl.text.trim().isNotEmpty;

    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: const Color(0xFFE2E8F0), width: 1.2),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFF0F172A).withValues(alpha: 0.04),
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Top Route Journey Header
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
            decoration: const BoxDecoration(
              color: Color(0xFFF8FAFC),
              borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
              border: Border(bottom: BorderSide(color: Color(0xFFE2E8F0), width: 1)),
            ),
            child: Row(
              children: [
                const Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Pickup-to-Delivery Route',
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w800,
                          color: Color(0xFF0F172A),
                          letterSpacing: -0.2,
                        ),
                      ),
                      SizedBox(height: 2),
                      Text(
                        'Delivery address & store selection',
                        style: TextStyle(fontSize: 11, color: Color(0xFF64748B)),
                      ),
                    ],
                  ),
                ),
                if (_loadingNearbyStores)
                  const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2, color: Color(0xFF16A34A)),
                  )
                else if (hasDropAddr)
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(
                      color: const Color(0xFFF0FDF4),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: const Color(0xFFBBF7D0)),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.check_circle_rounded, size: 12, color: Color(0xFF16A34A)),
                        const SizedBox(width: 4),
                        Text(
                          dist <= 1.0 ? 'Flat ₹40 Zone' : '${dist.toStringAsFixed(1)} km',
                          style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: Color(0xFF15803D)),
                        ),
                      ],
                    ),
                  )
                else
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(
                      color: const Color(0xFFEFF6FF),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: const Color(0xFFBFDBFE)),
                    ),
                    child: const Text(
                      '10 km Radius',
                      style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: Color(0xFF2563EB)),
                    ),
                  ),
              ],
            ),
          ),

          Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // ─────────────────────────────────────────────────────────────
                // DELIVERY ADDRESS (DROP) - FULL EXTENDED WIDTH
                // ─────────────────────────────────────────────────────────────
                Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    const Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Delivery Address',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w800,
                              color: Color(0xFF0F172A),
                            ),
                          ),
                          Text(
                            'DELIVER TO HOME (DROP)',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w700,
                              color: Color(0xFFDC2626),
                              letterSpacing: 0.3,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    InkWell(
                      onTap: _saveGroceryDeliveryLocation,
                      borderRadius: BorderRadius.circular(8),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                        decoration: BoxDecoration(
                          color: const Color(0xFFEFF6FF),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: const Color(0xFFBFDBFE)),
                        ),
                        child: const Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.bookmark_add_outlined, size: 14, color: Color(0xFF2563EB)),
                            SizedBox(width: 4),
                            Text(
                              'Save Location',
                              style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: Color(0xFF2563EB)),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),

                // Delivery Subcard - Full Width
                Container(
                  margin: const EdgeInsets.only(top: 8),
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF8FAFC),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: const Color(0xFFFECACA), width: 1.2),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // ── SAVED LOCATIONS DROPDOWN (HOME, WORK, OTHER) ──
                      _buildGrocerySavedLocationsDropdown(),
                      const SizedBox(height: 8),

                      TextFormField(
                        controller: _dropAddrCtrl,
                        focusNode: _dropFocus,
                        onChanged: _onDropAddrChanged,
                        style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: Color(0xFF0F172A)),
                        decoration: InputDecoration(
                          isDense: true,
                          filled: true,
                          fillColor: Colors.white,
                          labelText: 'Delivery Address *',
                          labelStyle: const TextStyle(fontSize: 12, color: Color(0xFF64748B)),
                          hintText: 'House / Flat no, Building, Street, Area',
                          hintStyle: const TextStyle(fontSize: 12, color: Color(0xFF94A3B8)),
                          suffixIcon: _AddressActionButtons(
                            isLoading: _gettingDropGps,
                            accentColor: AppColors.danger,
                            onGps: () async {
                              _selectedGrocerySavedLocId = null;
                              await _getGpsForDrop();
                              if (mounted && _dropAddrCtrl.text.isNotEmpty) {
                                _userPickedStoreManually = false;
                                _updateSuggestedStoresForDrop(_dropAddrCtrl.text, _dropLocation);
                              }
                            },
                            onMap: () async {
                              _selectedGrocerySavedLocId = null;
                              await _pickMapForDrop();
                              if (mounted && _dropAddrCtrl.text.isNotEmpty) {
                                _userPickedStoreManually = false;
                                _updateSuggestedStoresForDrop(_dropAddrCtrl.text, _dropLocation);
                              }
                            },
                          ),
                          suffixIconConstraints: const BoxConstraints(maxHeight: 44),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(10),
                            borderSide: const BorderSide(color: Color(0xFFCBD5E1)),
                          ),
                          enabledBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(10),
                            borderSide: const BorderSide(color: Color(0xFFCBD5E1)),
                          ),
                          focusedBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(10),
                            borderSide: const BorderSide(color: AppColors.danger, width: 1.4),
                          ),
                          contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                        ),
                        validator: (v) {
                          if (v == null || v.trim().isEmpty) {
                            return 'Delivery address is required';
                          }
                          return null;
                        },
                      ),
                      LocationSuggestionsDropdown(
                        suggestions: _dropSuggestions,
                        isLoading: _searchingDrop,
                        accentColor: AppColors.danger,
                        onSelect: (s) {
                          _selectedGrocerySavedLocId = null;
                          _selectDropSuggestion(s);
                          _userPickedStoreManually = false;
                          _updateSuggestedStoresForDrop(s.fullAddress, s.toLatLng());
                        },
                        onDismiss: () => setState(() => _dropSuggestions = []),
                      ),
                      // ── Quick Save Address Prompt if text entered and not yet in saved locations ──
                      if (_dropAddrCtrl.text.trim().isNotEmpty &&
                          !_savedLocations.any((l) => (l['address'] as String? ?? '').trim().toLowerCase() == _dropAddrCtrl.text.trim().toLowerCase())) ...[
                        const SizedBox(height: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                          decoration: BoxDecoration(
                            color: const Color(0xFFEFF6FF),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: const Color(0xFFBFDBFE)),
                          ),
                          child: Row(
                            children: [
                              const Icon(Icons.bookmark_border_rounded, size: 16, color: Color(0xFF2563EB)),
                              const SizedBox(width: 8),
                              const Expanded(
                                child: Text(
                                  'Save as Home, Work, or Other for next time?',
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: Color(0xFF1E40AF)),
                                ),
                              ),
                              const SizedBox(width: 6),
                              InkWell(
                                onTap: _saveGroceryDeliveryLocation,
                                borderRadius: BorderRadius.circular(6),
                                child: Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFF2563EB),
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                  child: const Text(
                                    'Save',
                                    style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: Colors.white),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ],
                  ),
                ),

                // ─────────────────────────────────────────────────────────────
                // FULL-WIDTH ROUTE CONNECTOR & TRANSIT BAR
                // ─────────────────────────────────────────────────────────────
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  child: Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                    decoration: BoxDecoration(
                      color: const Color(0xFFEFF6FF),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: const Color(0xFFBFDBFE), width: 1.0),
                    ),
                    child: Row(
                      children: [
                        const Text('🛵', style: TextStyle(fontSize: 14)),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            hasDropAddr
                                ? '${dist.toStringAsFixed(1)} km bike transit • ~${(dist * 5 + 3).round()} mins'
                                : 'Enter delivery address above to show nearby stores',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              color: hasDropAddr ? const Color(0xFF1D4ED8) : const Color(0xFF64748B),
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        if (hasDropAddr)
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                            decoration: BoxDecoration(
                              color: const Color(0xFFDBEAFE),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              dist <= 1.0 ? 'Flat ₹40' : '₹${(30 + dist * 12).round()}',
                              style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, color: Color(0xFF1D4ED8)),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),

                // ─────────────────────────────────────────────────────────────
                // STORE ADDRESS (PICKUP) - COLLAPSIBLE STORE SELECTION
                // ─────────────────────────────────────────────────────────────
                Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    const Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Store Address',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w800,
                              color: Color(0xFF0F172A),
                            ),
                          ),
                          Text(
                            'BUY FROM STORE (PICKUP)',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w700,
                              color: Color(0xFF15803D),
                              letterSpacing: 0.3,
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (hasSelectedStore && !_isStoreDropdownOpen)
                      InkWell(
                        onTap: () {
                          setState(() {
                            _isStoreDropdownOpen = true;
                          });
                        },
                        borderRadius: BorderRadius.circular(8),
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                          decoration: BoxDecoration(
                            color: const Color(0xFFEFF6FF),
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: const Color(0xFFBFDBFE)),
                          ),
                          child: const Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                'Change Shop',
                                style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: Color(0xFF2563EB)),
                              ),
                              SizedBox(width: 4),
                              Icon(Icons.keyboard_arrow_down_rounded, size: 16, color: Color(0xFF2563EB)),
                            ],
                          ),
                        ),
                      )
                    else if (hasSelectedStore && _isStoreDropdownOpen)
                      InkWell(
                        onTap: () {
                          setState(() {
                            _isStoreDropdownOpen = false;
                            _storeSearchCtrl.clear();
                            _storeSearchResults = [];
                            _searchingStoresByName = false;
                          });
                          _storeSearchFocus.unfocus();
                        },
                        borderRadius: BorderRadius.circular(8),
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                          decoration: BoxDecoration(
                            color: const Color(0xFFF1F5F9),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: const Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                'Done',
                                style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: Color(0xFF475569)),
                              ),
                              SizedBox(width: 4),
                              Icon(Icons.keyboard_arrow_up_rounded, size: 16, color: Color(0xFF475569)),
                            ],
                          ),
                        ),
                      ),
                  ],
                ),

                // When store is selected and dropdown is collapsed: Show ONLY Selected Store Card
                if (hasSelectedStore && !_isStoreDropdownOpen) ...[
                  Container(
                    margin: const EdgeInsets.only(top: 8),
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                    decoration: BoxDecoration(
                      color: const Color(0xFFF8FAFC),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: const Color(0xFFBBF7D0), width: 1.2),
                    ),
                    child: InkWell(
                      onTap: () {
                        setState(() {
                          _isStoreDropdownOpen = true;
                        });
                      },
                      borderRadius: BorderRadius.circular(10),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: [
                          Container(
                            padding: const EdgeInsets.all(8),
                            decoration: BoxDecoration(
                              color: const Color(0xFFDCFCE7),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Icon(
                              currentStore['icon'] as IconData? ?? Icons.storefront_rounded,
                              size: 20,
                              color: const Color(0xFF15803D),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Wrap(
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  spacing: 6,
                                  runSpacing: 2,
                                  children: [
                                    const Text(
                                      'SELECTED STORE',
                                      style: TextStyle(fontSize: 10, fontWeight: FontWeight.w800, color: Color(0xFF15803D), letterSpacing: 0.4),
                                    ),
                                    Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
                                      decoration: BoxDecoration(
                                        color: const Color(0xFFDCFCE7),
                                        borderRadius: BorderRadius.circular(4),
                                      ),
                                      child: Text(
                                        currentStore['tag'] as String? ?? 'Verified Store',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(fontSize: 9.5, fontWeight: FontWeight.w700, color: Color(0xFF166534)),
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 3),
                                Text(
                                  currentStore['name'] as String,
                                  style: const TextStyle(
                                    fontSize: 14.5,
                                    fontWeight: FontWeight.w800,
                                    color: Color(0xFF0F172A),
                                    height: 1.25,
                                  ),
                                  maxLines: 2,
                                  softWrap: true,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                if ((currentStore['address'] as String? ?? '').isNotEmpty) ...[
                                  const SizedBox(height: 2),
                                  Text(
                                    currentStore['address'] as String,
                                    style: const TextStyle(fontSize: 11, color: Color(0xFF64748B)),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ],
                              ],
                            ),
                          ),
                          const SizedBox(width: 8),
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.end,
                            children: [
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                decoration: BoxDecoration(
                                  color: const Color(0xFFDCFCE7),
                                  borderRadius: BorderRadius.circular(8),
                                  border: Border.all(color: const Color(0xFF86EFAC)),
                                ),
                                child: Text(
                                  '${dist.toStringAsFixed(1)} km',
                                  style: const TextStyle(
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w700,
                                    color: Color(0xFF15803D),
                                  ),
                                ),
                              ),
                              const SizedBox(height: 6),
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                decoration: BoxDecoration(
                                  color: const Color(0xFFEFF6FF),
                                  borderRadius: BorderRadius.circular(6),
                                  border: Border.all(color: const Color(0xFFBFDBFE)),
                                ),
                                child: const Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text(
                                      'Change',
                                      style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: Color(0xFF2563EB)),
                                    ),
                                    SizedBox(width: 2),
                                    Icon(Icons.keyboard_arrow_down_rounded, size: 14, color: Color(0xFF2563EB)),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                ] else ...[
                  // 1. Enter Shop Name Input
                  Container(
                    margin: const EdgeInsets.only(top: 8),
                    child: TextField(
                      controller: _storeSearchCtrl,
                      focusNode: _storeSearchFocus,
                      onChanged: _onStoreSearchChanged,
                      style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: Color(0xFF0F172A)),
                      decoration: InputDecoration(
                        hintText: 'Enter shop name',
                        hintStyle: const TextStyle(fontSize: 12, color: Color(0xFF94A3B8)),
                        prefixIcon: const Icon(Icons.search_rounded, size: 18, color: Color(0xFF2563EB)),
                        suffixIcon: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (_searchingStoresByName)
                              const Padding(
                                padding: EdgeInsets.symmetric(horizontal: 8),
                                child: SizedBox(
                                  width: 16,
                                  height: 16,
                                  child: CircularProgressIndicator(strokeWidth: 2, color: Color(0xFF2563EB)),
                                ),
                              )
                            else if (_storeSearchCtrl.text.isNotEmpty)
                              IconButton(
                                icon: const Icon(Icons.clear_rounded, size: 18, color: Color(0xFF64748B)),
                                onPressed: () {
                                  _storeSearchCtrl.clear();
                                  setState(() {
                                    _storeSearchResults = [];
                                    _searchingStoresByName = false;
                                  });
                                },
                              ),
                            IconButton(
                              icon: const Icon(Icons.map_rounded, size: 19, color: Color(0xFF16A34A)),
                              tooltip: 'Pick on Map',
                              onPressed: _pickStoreFromGoogleMap,
                            ),
                          ],
                        ),
                        isDense: true,
                        filled: true,
                        fillColor: Colors.white,
                        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                          borderSide: const BorderSide(color: Color(0xFFCBD5E1)),
                        ),
                        enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                          borderSide: const BorderSide(color: Color(0xFFCBD5E1)),
                        ),
                        focusedBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                          borderSide: const BorderSide(color: Color(0xFF2563EB), width: 1.4),
                        ),
                      ),
                    ),
                  ),

                  // 2. While typing: Suggest related shops right below!
                  if (_storeSearchCtrl.text.trim().isNotEmpty) ...[
                    Container(
                      margin: const EdgeInsets.only(top: 6),
                      decoration: BoxDecoration(
                        color: const Color(0xFFF8FAFC),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: const Color(0xFFCBD5E1)),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (_searchingStoresByName && displayedStores.isEmpty)
                            const Padding(
                              padding: EdgeInsets.symmetric(vertical: 14),
                              child: Row(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2, color: Color(0xFF2563EB))),
                                  SizedBox(width: 10),
                                  Text('Searching matching stores...', style: TextStyle(fontSize: 12, color: Color(0xFF64748B))),
                                ],
                              ),
                            )
                          else if (displayedStores.isEmpty && !_searchingStoresByName)
                            Padding(
                              padding: const EdgeInsets.all(12),
                              child: Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      'Use "${_storeSearchCtrl.text.trim()}" as custom store',
                                      style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: Color(0xFF0F172A)),
                                    ),
                                  ),
                                  ElevatedButton(
                                    onPressed: () => _setCustomGroceryStore(_storeSearchCtrl.text.trim()),
                                    style: ElevatedButton.styleFrom(
                                      minimumSize: Size.zero,
                                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                                      backgroundColor: const Color(0xFF2563EB),
                                      foregroundColor: Colors.white,
                                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                                    ),
                                    child: const Text('Select', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700)),
                                  ),
                                ],
                              ),
                            )
                          else ...[
                            Padding(
                              padding: const EdgeInsets.only(left: 12, top: 8, bottom: 4),
                              child: Row(
                                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                children: [
                                  Expanded(
                                    child: Text(
                                      'SUGGESTED SHOPS (${displayedStores.length}):',
                                      style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: Color(0xFF64748B)),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  const Text(
                                    'Scroll to view all',
                                    style: TextStyle(fontSize: 9.5, fontWeight: FontWeight.w600, color: Color(0xFF94A3B8)),
                                  ),
                                ],
                              ),
                            ),
                            Container(
                              constraints: const BoxConstraints(maxHeight: 220),
                              child: Scrollbar(
                                thumbVisibility: displayedStores.length > 3,
                                child: ListView.builder(
                                  shrinkWrap: true,
                                  physics: const ClampingScrollPhysics(),
                                  itemCount: displayedStores.length,
                                  padding: const EdgeInsets.symmetric(vertical: 4),
                                  itemBuilder: (context, index) {
                                    final store = displayedStores[index];
                                    final isSel = _selectedGroceryStoreName == store['name'];
                                    final sDist = ((store['distanceKm'] as num).toDouble()).clamp(0.1, 10.0);
                                    return Container(
                                      margin: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                      decoration: BoxDecoration(
                                        color: isSel ? const Color(0xFFEFF6FF) : Colors.white,
                                        borderRadius: BorderRadius.circular(8),
                                        border: Border.all(
                                          color: isSel ? const Color(0xFF2563EB) : const Color(0xFFE2E8F0),
                                          width: isSel ? 1.4 : 1.0,
                                        ),
                                      ),
                                      child: InkWell(
                                        borderRadius: BorderRadius.circular(8),
                                        onTap: () {
                                          final stNorm = (store['name'] as String).toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');
                                          if (!_suggestedGroceryStoresList.any((s) => (s['name'] as String).toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '') == stNorm)) {
                                            _suggestedGroceryStoresList.insert(0, store);
                                          }
                                          _selectGroceryStore(store);
                                        },
                                        child: Padding(
                                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                                          child: Row(
                                            children: [
                                              Expanded(
                                                child: Column(
                                                  crossAxisAlignment: CrossAxisAlignment.start,
                                                  children: [
                                                    Text(
                                                      store['name'] as String,
                                                      style: TextStyle(
                                                        fontSize: 13,
                                                        fontWeight: isSel ? FontWeight.w800 : FontWeight.w600,
                                                        color: isSel ? const Color(0xFF1E3A8A) : const Color(0xFF1E293B),
                                                        height: 1.25,
                                                      ),
                                                      maxLines: 1,
                                                      overflow: TextOverflow.ellipsis,
                                                    ),
                                                    if ((store['address'] as String? ?? '').isNotEmpty &&
                                                        store['address'] != 'Local Area') ...[
                                                      const SizedBox(height: 2),
                                                      Text(
                                                        store['address'] as String,
                                                        style: const TextStyle(
                                                          fontSize: 10.5,
                                                          fontWeight: FontWeight.w500,
                                                          color: Color(0xFF64748B),
                                                        ),
                                                        maxLines: 1,
                                                        overflow: TextOverflow.ellipsis,
                                                      ),
                                                    ],
                                                  ],
                                                ),
                                              ),
                                              const SizedBox(width: 8),
                                              Container(
                                                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                                                decoration: BoxDecoration(
                                                  color: const Color(0xFFF1F5F9),
                                                  borderRadius: BorderRadius.circular(6),
                                                ),
                                                child: Text(
                                                  '${sDist.toStringAsFixed(1)} km',
                                                  style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: Color(0xFF475569)),
                                                ),
                                              ),
                                              const SizedBox(width: 8),
                                              Icon(
                                                isSel ? Icons.check_circle_rounded : Icons.radio_button_unchecked,
                                                color: isSel ? const Color(0xFF2563EB) : const Color(0xFFCBD5E1),
                                                size: 18,
                                              ),
                                            ],
                                          ),
                                        ),
                                      ),
                                    );
                                  },
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ] else ...[
                    // 3. When not typing: Scrollable list of nearby grocery, kirana & vegetable stores
                    if (displayedStores.isNotEmpty) ...[
                      const SizedBox(height: 10),
                      if (hasSelectedItems)
                        Container(
                          margin: const EdgeInsets.only(bottom: 6),
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                          decoration: BoxDecoration(
                            color: const Color(0xFFF0FDF4),
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: const Color(0xFFBBF7D0)),
                          ),
                          child: Row(
                            children: [
                              const Icon(Icons.auto_awesome_rounded, size: 14, color: Color(0xFF15803D)),
                              const SizedBox(width: 6),
                              Expanded(
                                child: Text(
                                  'Showing shops matching: ${selectedItemCats.join(', ')} (${_selectedGroceryItems.length} items)',
                                  style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: Color(0xFF166534)),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ],
                          ),
                        ),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Expanded(
                            child: Text(
                              hasSelectedItems
                                  ? 'RECOMMENDED STORES FOR YOUR ITEMS (${displayedStores.length}):'
                                  : 'NEARBY GROCERY, KIRANA & VEGETABLE STORES (${displayedStores.length}):',
                              style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: Color(0xFF64748B)),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          const SizedBox(width: 8),
                          const Text(
                            'Scroll to view all',
                            style: TextStyle(fontSize: 9.5, fontWeight: FontWeight.w600, color: Color(0xFF94A3B8)),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Container(
                        constraints: const BoxConstraints(maxHeight: 250),
                        child: Scrollbar(
                          thumbVisibility: displayedStores.length > 3,
                          child: ListView.builder(
                            shrinkWrap: true,
                            physics: const ClampingScrollPhysics(),
                            itemCount: displayedStores.length,
                            itemBuilder: (context, index) {
                              final store = displayedStores[index];
                              final isSel = _selectedGroceryStoreName == store['name'];
                              final sDist = ((store['distanceKm'] as num).toDouble()).clamp(0.1, 10.0);
                              return Container(
                                margin: const EdgeInsets.only(bottom: 6),
                                decoration: BoxDecoration(
                                  color: isSel ? const Color(0xFFEFF6FF) : Colors.white,
                                  borderRadius: BorderRadius.circular(10),
                                  border: Border.all(
                                    color: isSel ? const Color(0xFF2563EB) : const Color(0xFFE2E8F0),
                                    width: isSel ? 1.4 : 1.0,
                                  ),
                                ),
                                child: InkWell(
                                  borderRadius: BorderRadius.circular(10),
                                  onTap: () {
                                    final stNorm = (store['name'] as String).toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');
                                    if (!_suggestedGroceryStoresList.any((s) => (s['name'] as String).toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '') == stNorm)) {
                                      _suggestedGroceryStoresList.insert(0, store);
                                    }
                                    _selectGroceryStore(store);
                                  },
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                                    child: Row(
                                      crossAxisAlignment: CrossAxisAlignment.center,
                                      children: [
                                        Expanded(
                                          child: Column(
                                            crossAxisAlignment: CrossAxisAlignment.start,
                                            children: [
                                              Text(
                                                store['name'] as String,
                                                style: TextStyle(
                                                  fontSize: 13.5,
                                                  fontWeight: isSel ? FontWeight.w800 : FontWeight.w600,
                                                  color: isSel ? const Color(0xFF1E3A8A) : const Color(0xFF1E293B),
                                                  height: 1.25,
                                                ),
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                              ),
                                              if ((store['address'] as String? ?? '').isNotEmpty &&
                                                  store['address'] != 'Local Area') ...[
                                                const SizedBox(height: 2),
                                                Text(
                                                  store['address'] as String,
                                                  style: const TextStyle(
                                                    fontSize: 10.5,
                                                    fontWeight: FontWeight.w500,
                                                    color: Color(0xFF64748B),
                                                  ),
                                                  maxLines: 1,
                                                  overflow: TextOverflow.ellipsis,
                                                ),
                                              ],
                                            ],
                                          ),
                                        ),
                                        const SizedBox(width: 10),
                                        Container(
                                          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                                          decoration: BoxDecoration(
                                            color: const Color(0xFFF1F5F9),
                                            borderRadius: BorderRadius.circular(6),
                                          ),
                                          child: Text(
                                            '${sDist.toStringAsFixed(1)} km',
                                            style: const TextStyle(
                                              fontSize: 11,
                                              fontWeight: FontWeight.w700,
                                              color: Color(0xFF475569),
                                            ),
                                          ),
                                        ),
                                        const SizedBox(width: 8),
                                        Icon(
                                          isSel ? Icons.check_circle_rounded : Icons.radio_button_unchecked,
                                          color: isSel ? const Color(0xFF2563EB) : const Color(0xFFCBD5E1),
                                          size: 18,
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              );
                            },
                          ),
                        ),
                      ),
                    ],
                  ],
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildLocationFieldsSection() {
    final isGrocery = Task.isGroceryCategory(_selectedCategory);
    if (isGrocery) {
      return _buildGroceryLocationSection();
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (_isDelivery) ...[
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: const Color(0xFFE5EDF7), width: 1.2),
              boxShadow: [
                BoxShadow(
                  color: const Color(0xFF102A56).withValues(alpha: 0.03),
                  blurRadius: 8,
                  offset: const Offset(0, 2),
                ),
              ],
            ),
            child: Row(
              children: [
                Container(
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(
                    color: const Color(0xFFEFF6FF),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: const Icon(
                    Icons.local_shipping_rounded,
                    color: Color(0xFF2563EB),
                    size: 20,
                  ),
                ),
                const SizedBox(width: 12),
                const Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Pickup & Delivery Location',
                        style: TextStyle(
                          fontSize: 17.5,
                          fontWeight: FontWeight.w800,
                          color: Color(0xFF102A56),
                          letterSpacing: -0.2,
                        ),
                      ),
                      SizedBox(height: 2),
                      Text(
                        'Enter pickup and drop addresses (must be different)',
                        style: TextStyle(
                          fontSize: 12.5,
                          color: Color(0xFF52627A),
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
        ],
// ── Address fields (each with GPS + Map inline buttons) ──────
              if (_isDelivery) ...[
                // ── Pickup ─────────────────────────────────────────────
                // Saved chips for pickup
                if (_savedLocations.isNotEmpty) ...[
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        const Text('Saved:',
                            style: TextStyle(fontSize: 12, color: AppColors.gray, fontWeight: FontWeight.w500)),
                        const SizedBox(width: 8),
                        ..._savedLocations.map((loc) => Padding(
                          padding: const EdgeInsets.only(right: 8),
                          child: GestureDetector(
                            onTap: () => _fillPickupFromSaved(loc),
                            onLongPress: () => _addressOptions(loc),
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                              decoration: BoxDecoration(
                                color: AppColors.primary.withValues(alpha: 0.09),
                                borderRadius: BorderRadius.circular(20),
                                border: Border.all(color: AppColors.primary.withValues(alpha: 0.35)),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(_iconForLabel(loc['label'] as String), size: 14, color: AppColors.primary),
                                  const SizedBox(width: 5),
                                  Text(loc['label'] as String, style: const TextStyle(fontSize: 12, color: AppColors.primary, fontWeight: FontWeight.w600)),
                                ],
                              ),
                            ),
                          ),
                        )),
                      ],
                    ),
                  ),
                  const SizedBox(height: 8),
                ],
                // Pickup Address
                TextFormField(
                  controller: _pickupAddrCtrl,
                  focusNode: _pickupFocus,
                  onChanged: _onPickupAddrChanged,
                  decoration: InputDecoration(
                    labelText: isGrocery ? 'Store / Supermarket Address *' : 'Pickup Address *',
                    hintText: isGrocery ? 'Where to buy groceries from (Store / Supermarket)' : 'Where to pick up from',
                    prefixIcon:
                        Icon(isGrocery ? Icons.store_mall_directory_rounded : Icons.location_on, color: AppColors.primary),
                    suffixIcon: _AddressActionButtons(
                      isLoading: _gettingPickupGps,
                      accentColor: AppColors.primary,
                      onGps: _getGpsForPickup,
                      onMap: _pickMapForPickup,
                    ),
                    suffixIconConstraints:
                        const BoxConstraints(maxHeight: 48),
                  ),
                  validator: (v) {
                    if (v == null || v.trim().isEmpty) {
                      return isGrocery ? 'Store address is required' : 'Pickup address is required';
                    }
                    if (_dropAddrCtrl.text.trim().isNotEmpty &&
                        v.trim().toLowerCase() == _dropAddrCtrl.text.trim().toLowerCase()) {
                      return isGrocery
                          ? 'Store address must be different from delivery address'
                          : 'Pickup address must be different from drop address';
                    }
                    return null;
                  },
                ),
                LocationSuggestionsDropdown(
                  suggestions: _pickupSuggestions,
                  isLoading: _searchingPickup,
                  accentColor: AppColors.primary,
                  onSelect: _selectPickupSuggestion,
                  onDismiss: () => setState(() => _pickupSuggestions = []),
                ),
                if (_pickupLocation != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 3, left: 12),
                    child: Text(
                      'Pinned: ${_pickupLocation!.latitude.toStringAsFixed(5)}, '
                      '${_pickupLocation!.longitude.toStringAsFixed(5)}',
                      style: const TextStyle(color: AppColors.success, fontSize: 11),
                    ),
                  ),
                const SizedBox(height: 8),
                TextFormField(
                  controller: _pickupFlatCtrl,
                  textCapitalization: TextCapitalization.words,
                  decoration: const InputDecoration(
                    labelText: 'Pickup: Flat / House / Building name',
                    hintText: 'e.g. Flat 2B, Sunrise Apartments',
                    prefixIcon: Icon(Icons.home_outlined, color: AppColors.primary),
                  ),
                ),
                const SizedBox(height: 8),
                TextFormField(
                  controller: _pickupAreaCtrl,
                  textCapitalization: TextCapitalization.words,
                  decoration: const InputDecoration(
                    labelText: 'Pickup: Area / Sector / Locality',
                    hintText: 'e.g. Baner, Pune',
                    prefixIcon: Icon(Icons.map_outlined, color: AppColors.primary),
                  ),
                ),
                // Save pickup prompt
                if (_showPickupSavePrompt && _pickupLocation != null) ...[
                  const SizedBox(height: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                    decoration: BoxDecoration(
                      color: AppColors.primary.withValues(alpha: 0.06),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: AppColors.primary.withValues(alpha: 0.25)),
                    ),
                    child: Row(
                      children: [
                        const Icon(Icons.bookmark_add_outlined, size: 18, color: AppColors.primary),
                        const SizedBox(width: 8),
                        const Expanded(child: Text('Save pickup address for later?', style: TextStyle(fontSize: 12, color: AppColors.primary))),
                        GestureDetector(
                          onTap: () => _saveAddressEntry(
                            address: _pickupAddrCtrl.text.trim(),
                            flat: _pickupFlatCtrl.text.trim(),
                            area: _pickupAreaCtrl.text.trim(),
                            lat: _pickupLocation?.latitude,
                            lng: _pickupLocation?.longitude,
                            onSaved: () => setState(() => _showPickupSavePrompt = false),
                          ),
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                            decoration: BoxDecoration(color: AppColors.primary, borderRadius: BorderRadius.circular(8)),
                            child: const Text('SAVE', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: Colors.white)),
                          ),
                        ),
                        const SizedBox(width: 6),
                        GestureDetector(
                          onTap: () => setState(() => _showPickupSavePrompt = false),
                          child: const Icon(Icons.close, size: 16, color: AppColors.gray),
                        ),
                      ],
                    ),
                  ),
                ],
                const SizedBox(height: 12),
                // ── Drop ───────────────────────────────────────────────
                // Saved chips for drop
                if (_savedLocations.isNotEmpty) ...[
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        const Text('Saved:', style: TextStyle(fontSize: 12, color: AppColors.gray, fontWeight: FontWeight.w500)),
                        const SizedBox(width: 8),
                        ..._savedLocations.map((loc) => Padding(
                          padding: const EdgeInsets.only(right: 8),
                          child: GestureDetector(
                            onTap: () => _fillDropFromSaved(loc),
                            onLongPress: () => _addressOptions(loc),
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                              decoration: BoxDecoration(
                                color: AppColors.danger.withValues(alpha: 0.07),
                                borderRadius: BorderRadius.circular(20),
                                border: Border.all(color: AppColors.danger.withValues(alpha: 0.3)),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(_iconForLabel(loc['label'] as String), size: 14, color: AppColors.danger),
                                  const SizedBox(width: 5),
                                  Text(loc['label'] as String, style: const TextStyle(fontSize: 12, color: AppColors.danger, fontWeight: FontWeight.w600)),
                                ],
                              ),
                            ),
                          ),
                        )),
                      ],
                    ),
                  ),
                  const SizedBox(height: 8),
                ],
                // Drop Address
                TextFormField(
                  controller: _dropAddrCtrl,
                  focusNode: _dropFocus,
                  onChanged: _onDropAddrChanged,
                  decoration: InputDecoration(
                    labelText: isGrocery ? 'Delivery Address *' : 'Drop / Delivery Address *',
                    hintText: isGrocery ? 'Where to deliver groceries' : 'Where to deliver / drop off',
                    prefixIcon: Icon(isGrocery ? Icons.home_rounded : Icons.flag, color: AppColors.danger),
                    suffixIcon: _AddressActionButtons(
                      isLoading: _gettingDropGps,
                      accentColor: AppColors.danger,
                      onGps: _getGpsForDrop,
                      onMap: _pickMapForDrop,
                    ),
                    suffixIconConstraints: const BoxConstraints(maxHeight: 48),
                  ),
                  validator: (v) {
                    if (v == null || v.trim().isEmpty) {
                      return isGrocery ? 'Delivery address is required' : 'Drop address is required';
                    }
                    if (_pickupAddrCtrl.text.trim().isNotEmpty &&
                        v.trim().toLowerCase() == _pickupAddrCtrl.text.trim().toLowerCase()) {
                      return isGrocery
                          ? 'Delivery address must be different from store address'
                          : 'Drop address must be different from pickup address';
                    }
                    return null;
                  },
                ),
                LocationSuggestionsDropdown(
                  suggestions: _dropSuggestions,
                  isLoading: _searchingDrop,
                  accentColor: AppColors.danger,
                  onSelect: _selectDropSuggestion,
                  onDismiss: () => setState(() => _dropSuggestions = []),
                ),
                if (_dropLocation != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 3, left: 12),
                    child: Text(
                      'Pinned: ${_dropLocation!.latitude.toStringAsFixed(5)}, '
                      '${_dropLocation!.longitude.toStringAsFixed(5)}',
                      style: const TextStyle(
                          color: AppColors.danger, fontSize: 11),
                    ),
                  ),
                const SizedBox(height: 8),
                TextFormField(
                  controller: _dropFlatCtrl,
                  textCapitalization: TextCapitalization.words,
                  decoration: const InputDecoration(
                    labelText: 'Drop: Flat / House / Building name',
                    hintText: 'e.g. Flat 2B, Sunrise Apartments',
                    prefixIcon: Icon(Icons.home_outlined, color: AppColors.danger),
                  ),
                ),
                const SizedBox(height: 8),
                TextFormField(
                  controller: _dropAreaCtrl,
                  textCapitalization: TextCapitalization.words,
                  decoration: const InputDecoration(
                    labelText: 'Drop: Area / Sector / Locality',
                    hintText: 'e.g. Baner, Pune',
                    prefixIcon: Icon(Icons.map_outlined, color: AppColors.danger),
                  ),
                ),
                // Save drop prompt
                if (_showDropSavePrompt && _dropLocation != null) ...[
                  const SizedBox(height: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                    decoration: BoxDecoration(
                      color: AppColors.danger.withValues(alpha: 0.06),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: AppColors.danger.withValues(alpha: 0.25)),
                    ),
                    child: Row(
                      children: [
                        const Icon(Icons.bookmark_add_outlined, size: 18, color: AppColors.danger),
                        const SizedBox(width: 8),
                        const Expanded(child: Text('Save drop address for later?', style: TextStyle(fontSize: 12, color: AppColors.danger))),
                        GestureDetector(
                          onTap: () => _saveAddressEntry(
                            address: _dropAddrCtrl.text.trim(),
                            flat: _dropFlatCtrl.text.trim(),
                            area: _dropAreaCtrl.text.trim(),
                            lat: _dropLocation?.latitude,
                            lng: _dropLocation?.longitude,
                            onSaved: () => setState(() => _showDropSavePrompt = false),
                          ),
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                            decoration: BoxDecoration(color: AppColors.danger, borderRadius: BorderRadius.circular(8)),
                            child: const Text('SAVE', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: Colors.white)),
                          ),
                        ),
                        const SizedBox(width: 6),
                        GestureDetector(
                          onTap: () => setState(() => _showDropSavePrompt = false),
                          child: const Icon(Icons.close, size: 16, color: AppColors.gray),
                        ),
                      ],
                    ),
                  ),
                ],

                // ── Distance + minimum price card ────────────────────────
                if (_calculatedDistanceKm != null) ...[
                  const SizedBox(height: 10),
                  Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 14, vertical: 10),
                    decoration: BoxDecoration(
                      color: AppColors.primary.withValues(alpha: 0.07),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                          color: AppColors.primary.withValues(alpha: 0.3)),
                    ),
                    child: Row(
                      children: [
                        const Icon(Icons.route,
                            size: 18, color: AppColors.primary),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Distance: ${_calculatedDistanceKm!.toStringAsFixed(1)} km',
                                style: const TextStyle(
                                  fontWeight: FontWeight.w700,
                                  fontSize: 13,
                                  color: AppColors.primary,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                Task.distanceFareSummary(
                                  _calculatedDistanceKm!,
                                  _selectedCategory,
                                  vehicle: _deliveryVehicle,
                                ),
                                style: const TextStyle(
                                    fontSize: 12, color: AppColors.gray),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ] else ...[
                // NON-DELIVERY CATEGORY LOCATION SECTION (GROCERY BOX STYLE + DROPDOWN)
                Container(
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(color: const Color(0xFFE2E8F0), width: 1.2),
                    boxShadow: [
                      BoxShadow(
                        color: const Color(0xFF0F172A).withValues(alpha: 0.04),
                        blurRadius: 12,
                        offset: const Offset(0, 4),
                      ),
                    ],
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // Top Route / Location Journey Header
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
                        decoration: const BoxDecoration(
                          color: Color(0xFFF8FAFC),
                          borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
                          border: Border(bottom: BorderSide(color: Color(0xFFE2E8F0), width: 1)),
                        ),
                        child: Row(
                          children: [
                            const Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'Task Location',
                                    style: TextStyle(
                                      fontSize: 15,
                                      fontWeight: FontWeight.w800,
                                      color: Color(0xFF0F172A),
                                      letterSpacing: -0.2,
                                    ),
                                  ),
                                  SizedBox(height: 2),
                                  Text(
                                    'Where the helper or technician will visit',
                                    style: TextStyle(fontSize: 11, color: Color(0xFF64748B)),
                                  ),
                                ],
                              ),
                            ),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                              decoration: BoxDecoration(
                                color: const Color(0xFFEFF6FF),
                                borderRadius: BorderRadius.circular(8),
                                border: Border.all(color: const Color(0xFFBFDBFE)),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    _location != null ? Icons.check_circle_rounded : Icons.place_rounded,
                                    size: 12,
                                    color: const Color(0xFF2563EB),
                                  ),
                                  const SizedBox(width: 4),
                                  Text(
                                    _location != null ? 'Location Pinned' : 'On-Site Visit',
                                    style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: Color(0xFF2563EB)),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),

                      Padding(
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            // Header Row: Service Address title + "+ Save Location" action button
                            Row(
                              crossAxisAlignment: CrossAxisAlignment.center,
                              children: [
                                const Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        'Service Address',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 14,
                                          fontWeight: FontWeight.w800,
                                          color: Color(0xFF0F172A),
                                        ),
                                      ),
                                      Text(
                                        'TASK WORK LOCATION',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 10.5,
                                          fontWeight: FontWeight.w700,
                                          color: Color(0xFF2563EB),
                                          letterSpacing: 0.3,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(width: 8),
                                InkWell(
                                  onTap: _showSaveDialog,
                                  borderRadius: BorderRadius.circular(8),
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                                    decoration: BoxDecoration(
                                      color: const Color(0xFFEFF6FF),
                                      borderRadius: BorderRadius.circular(8),
                                      border: Border.all(color: const Color(0xFFBFDBFE)),
                                    ),
                                    child: const Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Icon(Icons.bookmark_add_outlined, size: 14, color: Color(0xFF2563EB)),
                                        SizedBox(width: 4),
                                        Text(
                                          'Save Location',
                                          style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: Color(0xFF2563EB)),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ],
                            ),

                            // Location Subcard - Full Width
                            Container(
                              margin: const EdgeInsets.only(top: 8),
                              padding: const EdgeInsets.all(12),
                              decoration: BoxDecoration(
                                color: const Color(0xFFF8FAFC),
                                borderRadius: BorderRadius.circular(14),
                                border: Border.all(color: const Color(0xFFBFDBFE), width: 1.2),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  // ── SAVED LOCATIONS DROPDOWN (HOME, WORK, OTHER) ──
                                  _buildTaskSavedLocationsDropdown(),
                                  const SizedBox(height: 8),

                                  TextFormField(
                                    controller: _addressCtrl,
                                    focusNode: _addressFocus,
                                    onChanged: _onAddressChanged,
                                    style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: Color(0xFF0F172A)),
                                    decoration: InputDecoration(
                                      isDense: true,
                                      filled: true,
                                      fillColor: Colors.white,
                                      labelText: 'Address / Landmark *',
                                      labelStyle: const TextStyle(fontSize: 12, color: Color(0xFF64748B)),
                                      hintText: 'Type locality, landmark or address',
                                      hintStyle: const TextStyle(fontSize: 12, color: Color(0xFF94A3B8)),
                                      prefixIcon: const Icon(Icons.location_on_rounded, size: 18, color: Color(0xFF2563EB)),
                                      suffixIcon: _AddressActionButtons(
                                        isLoading: _gettingLocation,
                                        accentColor: const Color(0xFF2563EB),
                                        onGps: () async {
                                          _selectedTaskSavedLocId = null;
                                          await _getLocation();
                                        },
                                        onMap: () async {
                                          _selectedTaskSavedLocId = null;
                                          await _pickLocationFromMap();
                                        },
                                      ),
                                      suffixIconConstraints: const BoxConstraints(maxHeight: 48),
                                      border: OutlineInputBorder(
                                        borderRadius: BorderRadius.circular(10),
                                        borderSide: const BorderSide(color: Color(0xFFCBD5E1)),
                                      ),
                                      enabledBorder: OutlineInputBorder(
                                        borderRadius: BorderRadius.circular(10),
                                        borderSide: const BorderSide(color: Color(0xFFCBD5E1)),
                                      ),
                                      focusedBorder: OutlineInputBorder(
                                        borderRadius: BorderRadius.circular(10),
                                        borderSide: const BorderSide(color: Color(0xFF2563EB), width: 1.4),
                                      ),
                                    ),
                                  ),

                                  LocationSuggestionsDropdown(
                                    suggestions: _addressSuggestions,
                                    isLoading: _searchingAddress,
                                    accentColor: const Color(0xFF2563EB),
                                    onSelect: (s) {
                                      _selectedTaskSavedLocId = null;
                                      _selectAddressSuggestion(s);
                                    },
                                    onDismiss: () => setState(() => _addressSuggestions = []),
                                  ),

                                  if (_location != null) ...[
                                    const SizedBox(height: 8),
                                    Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                                      decoration: BoxDecoration(
                                        color: const Color(0xFFECFDF5),
                                        borderRadius: BorderRadius.circular(8),
                                        border: Border.all(color: const Color(0xFFA7F3D0)),
                                      ),
                                      child: Row(
                                        children: [
                                          const Icon(Icons.check_circle_rounded, size: 14, color: Color(0xFF059669)),
                                          const SizedBox(width: 6),
                                          Expanded(
                                            child: Text(
                                              _locationLabel != null
                                                  ? 'Pinned: $_locationLabel'
                                                  : 'Pinned GPS Location (${_location!.latitude.toStringAsFixed(4)}, ${_location!.longitude.toStringAsFixed(4)})',
                                              style: const TextStyle(
                                                fontSize: 11.5,
                                                fontWeight: FontWeight.w600,
                                                color: Color(0xFF065F46),
                                              ),
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ],

                                  // Inline Quick Save Banner
                                  if (_showSavePrompt && _location != null) ...[
                                    const SizedBox(height: 8),
                                    Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                                      decoration: BoxDecoration(
                                        color: const Color(0xFFEFF6FF),
                                        borderRadius: BorderRadius.circular(10),
                                        border: Border.all(color: const Color(0xFFBFDBFE)),
                                      ),
                                      child: Row(
                                        children: [
                                          const Icon(Icons.bookmark_add_outlined, size: 16, color: Color(0xFF2563EB)),
                                          const SizedBox(width: 8),
                                          const Expanded(
                                            child: Text(
                                              'Save as Home, Work, or Other for next time?',
                                              style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: Color(0xFF1E3A8A)),
                                            ),
                                          ),
                                          GestureDetector(
                                            onTap: _showSaveDialog,
                                            child: Container(
                                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                                              decoration: BoxDecoration(
                                                color: const Color(0xFF2563EB),
                                                borderRadius: BorderRadius.circular(6),
                                              ),
                                              child: const Text(
                                                'Save',
                                                style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: Colors.white),
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ],

                                  // Flat & Area inputs
                                  const SizedBox(height: 8),
                                  TextFormField(
                                    controller: _flatNameCtrl,
                                    textCapitalization: TextCapitalization.words,
                                    style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: Color(0xFF0F172A)),
                                    decoration: InputDecoration(
                                      isDense: true,
                                      filled: true,
                                      fillColor: Colors.white,
                                      labelText: 'Flat / House / Building name (optional)',
                                      labelStyle: const TextStyle(fontSize: 12, color: Color(0xFF64748B)),
                                      hintText: 'e.g. Flat 2B, Sunrise Apartments',
                                      hintStyle: const TextStyle(fontSize: 12, color: Color(0xFF94A3B8)),
                                      prefixIcon: const Icon(Icons.home_outlined, size: 18),
                                      border: OutlineInputBorder(
                                        borderRadius: BorderRadius.circular(10),
                                        borderSide: const BorderSide(color: Color(0xFFCBD5E1)),
                                      ),
                                      enabledBorder: OutlineInputBorder(
                                        borderRadius: BorderRadius.circular(10),
                                        borderSide: const BorderSide(color: Color(0xFFCBD5E1)),
                                      ),
                                    ),
                                  ),

                                  const SizedBox(height: 8),
                                  TextFormField(
                                    controller: _areaCtrl,
                                    textCapitalization: TextCapitalization.words,
                                    style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: Color(0xFF0F172A)),
                                    decoration: InputDecoration(
                                      isDense: true,
                                      filled: true,
                                      fillColor: Colors.white,
                                      labelText: 'Area / Sector / Locality',
                                      labelStyle: const TextStyle(fontSize: 12, color: Color(0xFF64748B)),
                                      hintText: 'e.g. Baner, Pune',
                                      hintStyle: const TextStyle(fontSize: 12, color: Color(0xFF94A3B8)),
                                      prefixIcon: const Icon(Icons.map_outlined, size: 18),
                                      border: OutlineInputBorder(
                                        borderRadius: BorderRadius.circular(10),
                                        borderSide: const BorderSide(color: Color(0xFFCBD5E1)),
                                      ),
                                      enabledBorder: OutlineInputBorder(
                                        borderRadius: BorderRadius.circular(10),
                                        borderSide: const BorderSide(color: Color(0xFFCBD5E1)),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ],
      ],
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
        final updated = _freelancerQuote!;
        _syncAutoBudget(updated.suggestedBudget);
        _compileDescriptionFromForm();
      });
    }

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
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
          // Header
          Row(
            children: [
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: const Color(0xFFEAF2FF),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: const Icon(
                  Icons.calculate_rounded,
                  color: Color(0xFF2563EB),
                  size: 19,
                ),
              ),
              const SizedBox(width: 10),
              const Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Freelancer Pricing Model',
                      style: TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 13.5,
                        color: Color(0xFF102A56),
                      ),
                    ),
                    Text(
                      'Choose Per Project / Unit or Hourly rate',
                      style: TextStyle(fontSize: 11, color: Color(0xFF52627A)),
                    ),
                  ],
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                decoration: BoxDecoration(
                  color: const Color(0xFFEAF2FF),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  isHourly
                      ? '₹${_freelancerHourlyRate.toInt()}/hr'
                      : 'Min ₹${quote.minBudget.toInt()}',
                  style: const TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 11,
                    color: Color(0xFF2563EB),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),

          // Dual Mode Segmented Switcher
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
          const SizedBox(height: 12),

          if (!isHourly) ...[
            // Package / Unit Tiers
            Wrap(
              spacing: 6,
              runSpacing: 6,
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
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                    decoration: BoxDecoration(
                      color: selectedTier ? const Color(0xFFEAF2FF) : const Color(0xFFF8FAFC),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: selectedTier ? const Color(0xFF2563EB) : const Color(0xFFE2E8F0),
                        width: selectedTier ? 1.4 : 1.0,
                      ),
                    ),
                    child: Text(
                      t.label,
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: selectedTier ? FontWeight.w700 : FontWeight.w600,
                        color: selectedTier ? const Color(0xFF1D4ED8) : const Color(0xFF334155),
                      ),
                    ),
                  ),
                );
              }).toList(),
            ),
            const SizedBox(height: 10),
            if (tier.usesUnits) ...[
              Container(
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
                            'Number of ${tier.unitPlural}',
                            style: const TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w700,
                              color: Color(0xFF102A56),
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            tier.baseMin > 0
                                ? 'Base ₹${tier.baseSuggested.toInt()} + ₹${tier.perUnitSuggested.toInt()}/${tier.unitLabel}'
                                : '₹${tier.perUnitSuggested.toInt()} suggested / ${tier.unitLabel} (min ₹${tier.perUnitMin.toInt()})',
                            style: const TextStyle(
                              fontSize: 10.5,
                              color: Color(0xFF52627A),
                            ),
                          ),
                        ],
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
                      'Market suggested: ₹${quote.suggestedBudget.toInt()} (Min ₹${quote.minBudget.toInt()})',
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
            // Hourly Rate & Estimated Hours Steppers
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
                                    .clamp(cfg.minHourlyRate, 10000.0),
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
                              enabled: (_freelancerHourlyRate + 50) * _freelancerHours <= 50000,
                              onTap: () => updateQuoteAndSync(
                                () => _freelancerHourlyRate += 50,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        Text(
                          'Min ₹${cfg.minHourlyRate.toInt()}/hr',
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
                              enabled: _freelancerHours < cfg.maxHours &&
                                  (_freelancerHourlyRate * (_freelancerHours + 1)) <= 50000,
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

          const SizedBox(height: 10),

          // Separate Pass-Through Charges Disclosure / Toggle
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
                if (_selectedCategory == 'web_app_tech') ...[
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    children: [
                      GestureDetector(
                        onTap: () {
                          setState(() {
                            _separateChargesClientPaid = true;
                            _compileDescriptionFromForm();
                          });
                        },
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
                        onTap: () {
                          setState(() {
                            _separateChargesClientPaid = false;
                            _compileDescriptionFromForm();
                          });
                        },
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

  Widget _buildPriceBreakdownSection() {
    return ValueListenableBuilder<TextEditingValue>(
      valueListenable: _budgetCtrl,
      builder: (_, value, __) {
        final isGrocery = Task.isGroceryCategory(_selectedCategory);
        final isRepair = Task.isRepairCategory(_selectedCategory);
        final rawBudget = double.tryParse(value.text) ?? 0;
        final budget = isRepair
            ? Task.fixedVisitPriceForRepairCategory(_selectedCategory)
            : (isGrocery && rawBudget <= 0
                ? (Task.calculateDistancePrice(_calculatedDistanceKm ?? 0.8, 'groceries') + 40.0)
                : rawBudget);
        final isDelivery = const {'delivery', 'pickup', 'transport', 'moving'}.contains(_selectedCategory);
        final charge = isDelivery ? Task.serviceChargeForCategory(_selectedCategory).toDouble() : 0.0;
        const posterFee = Task.posterPlatformFeeFlat;
        final total = budget + charge + posterFee;
        final isGroceryLocationsPending = isGrocery &&
            (_dropAddrCtrl.text.trim().isEmpty ||
                (_pickupAddrCtrl.text.trim().isEmpty && _selectedGroceryStoreName == null));
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TaskPriceBreakdownCard(
              budget: budget,
              serviceCharge: charge,
              posterFee: posterFee,
              totalCost: total,
              isRepair: isRepair,
              isGrocery: isGrocery,
              distanceKm: _calculatedDistanceKm,
              locationsPending: isGroceryLocationsPending,
            ),
            if (_isFreelancer && _freelancerQuote != null) ...[
              const SizedBox(height: 6),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: Text(
                  'Excluded from platform fee: ${_freelancerQuote!.separateCostsTitle} (client-paid direct).',
                  style: const TextStyle(
                    fontSize: 11,
                    color: Color(0xFF64748B),
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
            ],
          ],
        );
      },
    );
  }

  Widget _buildRepairVisitingFeeCard() {
    final visitPrice = Task.fixedVisitPriceForRepairCategory(_selectedCategory).toInt();
    final visitTitle = Task.repairVisitTitle(_selectedCategory);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFE2E8F0), width: 1.2),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFF102A56).withValues(alpha: 0.04),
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
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: const Color(0xFFEEF2FF),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: const Icon(
                  Icons.handyman_rounded,
                  color: Color(0xFF4F46E5),
                  size: 22,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      visitTitle,
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                        color: Color(0xFF0F172A),
                        letterSpacing: -0.3,
                      ),
                    ),
                  ],
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                decoration: BoxDecoration(
                  color: const Color(0xFFEEF2FF),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: const Color(0xFFC7D2FE)),
                ),
                child: Text(
                  '₹$visitPrice',
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                    color: Color(0xFF4338CA),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: const Color(0xFFF8FAFC),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: const Color(0xFFE2E8F0)),
            ),
            child: Column(
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Icon(Icons.check_circle_rounded, size: 16, color: Color(0xFF10B981)),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Flat ₹12 platform fee incl. GST.',
                        style: TextStyle(
                          fontSize: 12,
                          color: Colors.grey.shade700,
                          height: 1.35,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Icon(Icons.info_outline_rounded, size: 16, color: Color(0xFFF59E0B)),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Spare parts & major labor are quoted after inspection and paid directly to technician.',
                        style: TextStyle(
                          fontSize: 12,
                          color: Colors.grey.shade700,
                          height: 1.35,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildRepairMaterialsBanner() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: const Color(0xFFFFFBEB),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFFDE68A), width: 1.2),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFFB45309).withValues(alpha: 0.05),
            blurRadius: 8,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 36,
            height: 36,
            decoration: const BoxDecoration(
              color: Color(0xFFFEF3C7),
              borderRadius: BorderRadius.all(Radius.circular(10)),
            ),
            child: const Icon(Icons.handyman_rounded, color: Color(0xFFD97706), size: 20),
          ),
          const SizedBox(width: 12),
          const Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Service Materials Policy',
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 13.5,
                    color: Color(0xFF92400E),
                  ),
                ),
                SizedBox(height: 3),
                Text(
                  'Materials and spare parts required for repair services are paid directly by the task poster and will NOT be included in this budget value.',
                  style: TextStyle(
                    fontSize: 11.5,
                    color: Color(0xFF78350F),
                    height: 1.35,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildGroceryItemsBanner() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: const Color(0xFFF0FDF4),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFBBF7D0), width: 1.2),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFF16A34A).withValues(alpha: 0.05),
            blurRadius: 8,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 36,
            height: 36,
            decoration: const BoxDecoration(
              color: Color(0xFFDCFCE7),
              borderRadius: BorderRadius.all(Radius.circular(10)),
            ),
            child: const Icon(Icons.shopping_basket_rounded, color: Color(0xFF16A34A), size: 20),
          ),
          const SizedBox(width: 12),
          const Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Grocery Items Policy',
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 13.5,
                    color: Color(0xFF15803D),
                  ),
                ),
                SizedBox(height: 3),
                Text(
                  'Cost of grocery items is paid separately by the task poster directly to the helper/store and is NOT included in this delivery budget value.',
                  style: TextStyle(
                    fontSize: 11.5,
                    color: Color(0xFF166534),
                    height: 1.35,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildDistanceCategoryRateBanner() {
    final isGrocery = Task.isGroceryCategory(_selectedCategory);
    final isMoving = _selectedCategory == 'moving';
    final isPickup = _selectedCategory == 'pickup';
    final title = isGrocery
        ? 'Grocery Delivery Rate'
        : (isMoving
            ? 'Moving & Packing Rate'
            : (isPickup ? 'Pick & Drop Rate' : 'Transport Rate'));
    final rateBadge = isGrocery
        ? '₹50 base + ₹12 / km'
        : (isMoving
            ? '₹400 base + ₹35 / km'
            : (isPickup ? 'Min ₹30 · ₹18 / km' : 'Min ₹50 · ₹18 / km'));
    final icon = isGrocery
        ? Icons.two_wheeler_rounded
        : (isMoving
            ? Icons.local_shipping_rounded
            : (isPickup
                ? Icons.electric_rickshaw_rounded
                : Icons.directions_car_rounded));
    final subtitle = isGrocery
        ? 'Store to drop distance fare (₹50 base + ₹12/km · Bike/Scooty up to 20kg)'
        : 'Distance fare is included in your budget (₹0 extra service charge)';

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFE5EDF7), width: 1.2),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFF102A56).withValues(alpha: 0.03),
            blurRadius: 8,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Row(
        children: [
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: const Color(0xFFEAF2FF),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(icon, color: const Color(0xFF2563EB), size: 20),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      title,
                      style: const TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 13.5,
                        color: Color(0xFF102A56),
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 9, vertical: 3),
                      decoration: BoxDecoration(
                        color: const Color(0xFFEAF2FF),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Text(
                        rateBadge,
                        style: const TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 11,
                          color: Color(0xFF2563EB),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 3),
                Text(
                  subtitle,
                  style: const TextStyle(
                    fontSize: 11,
                    color: Color(0xFF52627A),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildBottomContinueButton() {
    return Column(
      children: [
        Container(
          width: double.infinity,
          height: 52,
          decoration: BoxDecoration(
            gradient: const LinearGradient(
              colors: [Color(0xFF347BFA), Color(0xFF0B63F6)],
              begin: Alignment.centerLeft,
              end: Alignment.centerRight,
            ),
            borderRadius: BorderRadius.circular(16),
            boxShadow: [
              BoxShadow(
                color: const Color(0xFF0B63F6).withValues(alpha: 0.35),
                blurRadius: 14,
                offset: const Offset(0, 4),
              ),
            ],
          ),
          child: ElevatedButton(
            onPressed: _loading ? null : _submit,
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.transparent,
              foregroundColor: Colors.white,
              shadowColor: Colors.transparent,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
            ),
            child: _loading
                ? const SizedBox(
                    width: 22,
                    height: 22,
                    child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2.5),
                  )
                : const Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Flexible(
                        child: Text(
                          'Continue',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                        ),
                      ),
                      SizedBox(width: 8),
                      Icon(Icons.arrow_forward_rounded, size: 20, color: Colors.white),
                    ],
                  ),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF4F8FF),
      body: SafeArea(
        child: SingleChildScrollView(
          controller: _scrollCtrl,
          padding: const EdgeInsets.only(bottom: 24),
          child: Form(
            key: _formKey,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _buildTopHeader(),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _buildTaskTitleInput(),
                      const SizedBox(height: 18),
                      _buildCategorySection(),
                      const SizedBox(height: 24),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Suffix widget for address text fields: two icon buttons — GPS + Map picker.
class _AddressActionButtons extends StatelessWidget {
  final bool isLoading;
  final Color accentColor;
  final VoidCallback onGps;
  final VoidCallback onMap;

  const _AddressActionButtons({
    required this.isLoading,
    required this.accentColor,
    required this.onGps,
    required this.onMap,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (isLoading)
          const Padding(
            padding: EdgeInsets.all(14),
            child: SizedBox(
                width: 16,
                height: 16,
                child: CircularProgressIndicator(strokeWidth: 2)),
          )
        else
          IconButton(
            icon: Icon(Icons.my_location, size: 20, color: accentColor),
            tooltip: 'Use GPS',
            onPressed: onGps,
            padding: const EdgeInsets.all(8),
            constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
          ),
        IconButton(
          icon: Icon(Icons.map_outlined, size: 20, color: accentColor),
          tooltip: 'Pick on map',
          onPressed: onMap,
          padding: const EdgeInsets.all(8),
          constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
        ),
      ],
    );
  }
}
