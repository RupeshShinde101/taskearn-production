import 'dart:async';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import 'package:geocoding/geocoding.dart';
import 'package:latlong2/latlong.dart' hide Path;
import '../../partner/onboarding/partner_onboarding_helpers.dart';
import '../store_orders/partner_store_order_screen.dart';
import '../../partner/services/partner_api_service.dart';
import '../../../shared/providers/auth_provider.dart';
import '../../../shared/providers/task_provider.dart';
import '../../../shared/models/task.dart';
import '../../../shared/models/grocery_item.dart';
import 'package:geolocator/geolocator.dart';
import '../../partner/services/delivery_acceptance_monitor.dart';
import '../../../core/location/location_service.dart';
import '../../../core/storage/storage_service.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/stitch_theme.dart';
import '../../../core/location/location_search_service.dart';
import '../../../shared/widgets/app_dialogs.dart';
import '../../../shared/widgets/hero_map_background.dart';
import '../../../shared/widgets/location_suggestions_dropdown.dart';
import '../../../shared/widgets/map_location_picker.dart';
import '../../../shared/widgets/profile_mode_switch_dialog.dart';
import '../widgets/confirm_post_task_dialog.dart';
import '../../../shared/widgets/task_price_breakdown_card.dart';
import '../widgets/category_task_posting_dialog.dart';
import '../widgets/task_posted_success_dialog.dart';
import '../widgets/vehicle_task_posting_dialog.dart';
import '../../../core/utils/task_validation.dart';
import '../task_flows/delivery_location_sheet.dart';
import '../task_flows/freelancer_booking_screen.dart';
import '../task_flows/category_location_sheet.dart';
import '../task_flows/category_price_breakdown_screen.dart';
import '../task_flows/grocery_shopping_location_screen.dart';
import '../task_flows/repair_location_screen.dart';
part 'post_task_location_sections.dart';
part 'post_task_saved_locations.dart';
part 'post_task_submit.dart';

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
  final _descCtrl = TextEditingController();
  final _budgetCtrl = TextEditingController();
  final _budgetFieldKey = GlobalKey<FormFieldState<String>>();

  // FocusNodes so we can jump cursor to the first invalid field
  final _descFocus    = FocusNode();
  final _budgetFocus  = FocusNode();
  final _pickupFocus  = FocusNode();
  final _dropFocus    = FocusNode();
  final _addressFocus = FocusNode();
  final _addressCtrl = TextEditingController();

  String _buildAutoTaskTitle() {
    final label = TaskCategory.labelFor(_selectedCategory);
    if (Task.isRepairCategory(_selectedCategory)) {
      return Task.repairVisitTitle(_selectedCategory);
    }
    if ((_selectedCategory == 'groceries' || _selectedCategory == 'grocery') &&
        (_selectedGroceryStoreName ?? '').trim().isNotEmpty) {
      return '$label from ${_selectedGroceryStoreName!.trim()}';
    }
    if (_isDelivery) {
      final drop = _dropAreaCtrl.text.trim().isNotEmpty
          ? _dropAreaCtrl.text.trim()
          : _dropAddrCtrl.text.trim();
      if (drop.isNotEmpty) {
        final shortDrop = drop.split(',').first.trim();
        if (shortDrop.isNotEmpty) return '$label to $shortDrop';
      }
      return '$label Task';
    }
    final area = _areaCtrl.text.trim();
    if (area.isNotEmpty) {
      return '$label in $area';
    }
    return '$label Service';
  }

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
      title: _buildAutoTaskTitle(),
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
        title: _buildAutoTaskTitle(),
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
    'freelancer':  ['What service do you need?', 'Skill level required?', 'Expected hours or deliverables?', 'Tools/software needed?', 'Deadline?'],
    'graphic_design':      ['Type of design needed?', 'Number of designs / pages?', 'Brand style / colours?', 'Dimensions / format?', 'Deadline?'],
    'web_app_tech':        ['Project type (website/app/bug fix)?', 'Number of pages / features?', 'Tech stack / platform?', 'Timeline / deadline?'],
    'video_audio_editing': ['Type of video/audio edit?', 'How many reels / mins?', 'Raw footage length?', 'Subtitles / music / effects?', 'Deadline?'],
    'carpentry':   ['What carpentry work?', 'Materials needed?', 'Approximate dimensions?'],
    'painting':    ['What to paint?', 'Colour preference?', 'Area size?'],
    'drawing':     ['What type of drawing/sketch?', 'Medium (pencil/charcoal/digital/canvas)?', 'Reference photo available?', 'Dimensions/size?'],
    'beauty':      ['What treatment/service?', 'At-home or salon?', 'Duration?', 'Gender preference?'],
    'pet_care':    ['Type of pet?', 'Care needed?', 'Duration?', 'Vaccinated?'],
    'child_care':  ['Age of child?', 'Duration?', 'Special needs?'],
    'elder_care':  ['Type of care?', 'Duration?', 'Medical needs?'],
    'photography': ['Type of shoot?', 'Duration?', 'Location?', 'Deliverables?'],
    'gardening':   ['Type of work?', 'Garden size?', 'Tools needed?'],
    'event_help':  ['Event type?', 'No. of guests?', 'Duration?', 'What help needed?'],
    'other':       ['Describe the task clearly?', 'Skills needed?', 'Expected duration?'],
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
        c1: StitchColors.primary,
        c2: StitchColors.secondary,
        footerNote: 'Remote / Online • Configure scope & pricing on next screen',
      );
    }
    switch (group.label) {
      case 'Delivery and Transport':
      case 'Delivery & Moving':
        return (
          bgAsset: 'assets/images/cat_delivery.jpg',
          badgeAsset: 'assets/images/stitch/cat_delivery_moto.png',
          c1: StitchColors.primary,
          c2: StitchColors.secondary,
          footerNote: 'Live distance-based fair pricing • Verified helpers',
        );
      case 'Repair':
        return (
          bgAsset: 'assets/images/cat_repair.jpg',
          badgeAsset: 'assets/images/stitch/cat_repair_tools.png',
          c1: StitchColors.primary,
          c2: StitchColors.secondary,
          footerNote: 'Skilled technicians nearby • Pay only after completion',
        );
      case 'Home':
      case 'Home & Lifestyle':
        return (
          bgAsset: 'assets/images/cat_home.jpg',
          badgeAsset: 'assets/images/stitch/cat_home_house.png',
          c1: StitchColors.primary,
          c2: StitchColors.secondary,
          footerNote: 'Trusted home helpers • Flexible time slots',
        );
      case 'Grocery & Shopping':
        return (
          bgAsset: 'assets/images/cat_shopping.jpg',
          badgeAsset: 'assets/images/stitch/cat_grocery_cart.png',
          c1: StitchColors.primary,
          c2: StitchColors.secondary,
          footerNote: 'Fast local grocery & shopping deliveries around you',
        );
      case 'Professional':
        return (
          bgAsset: 'assets/images/cat_professional.jpg',
          badgeAsset: 'assets/images/stitch/cat_professional_briefcase.png',
          c1: StitchColors.primary,
          c2: StitchColors.secondary,
          footerNote: 'Verified pros & remote freelance specialists',
        );
      case 'Care Services':
        return (
          bgAsset: 'assets/images/cat_care.jpg',
          badgeAsset: 'assets/images/stitch/cat_care_heart.png',
          c1: StitchColors.primary,
          c2: StitchColors.secondary,
          footerNote: 'KYC-verified & background-checked caregivers',
        );
      default:
        return (
          bgAsset: 'assets/images/cat_other.jpg',
          badgeAsset: 'assets/images/stitch/cat_other_city.png',
          c1: StitchColors.primary,
          c2: StitchColors.secondary,
          footerNote: 'Post custom tasks & receive offers quickly',
        );
    }
  }

  IconData _popupHeaderIcon(String groupLabel) {
    switch (groupLabel) {
      case 'Repair':
        return Icons.build_rounded;
      case 'Care Services':
        return Icons.favorite_rounded;
      case 'Grocery & Shopping':
        return Icons.shopping_cart_rounded;
      case 'Professional':
        return Icons.work_rounded;
      case 'Freelancer':
        return Icons.laptop_mac_rounded;
      case 'Home':
      case 'Home & Lifestyle':
        return Icons.home_rounded;
      default:
        return Icons.assignment_rounded;
    }
  }

  ({IconData icon, Color bg, Color fg, String? subtitle}) _subCategoryVisualMeta(
      String id) {
    switch (id) {
      case 'electrician':
        return (
          icon: Icons.bolt_rounded,
          bg: StitchColors.secondaryContainer,
          fg: StitchColors.primary,
          subtitle: 'Wiring, switches, fans & appliances',
        );
      case 'plumbing':
        return (
          icon: Icons.plumbing_rounded,
          bg: StitchColors.accentCyan,
          fg: StitchColors.accentCyanInk,
          subtitle: 'Leaks, taps, pipes & bathroom fittings',
        );
      case 'carpentry':
        return (
          icon: Icons.handyman_rounded,
          bg: StitchColors.accentPeach,
          fg: StitchColors.accentPeachInk,
          subtitle: 'Furniture assembly, doors & shelves',
        );
      case 'painting':
        return (
          icon: Icons.format_paint_rounded,
          bg: StitchColors.accentLavender,
          fg: StitchColors.accentLavenderInk,
          subtitle: 'Interior walls, touch-ups & waterproofing',
        );
      case 'vehicle':
        return (
          icon: Icons.directions_car_rounded,
          bg: StitchColors.accentMint,
          fg: StitchColors.accentMintInk,
          subtitle: 'Bike & car servicing, puncture & wash',
        );
      case 'child_care':
        return (
          icon: Icons.child_care_rounded,
          bg: StitchColors.accentPeach,
          fg: StitchColors.accentPeachInk,
          subtitle: 'Trusted babysitting & after-school care',
        );
      case 'elder_care':
        return (
          icon: Icons.elderly_rounded,
          bg: StitchColors.accentPink,
          fg: StitchColors.accentPinkInk,
          subtitle: 'Companionship, mobility & daily support',
        );
      case 'pet_care':
        return (
          icon: Icons.pets_rounded,
          bg: StitchColors.accentMint,
          fg: StitchColors.accentMintInk,
          subtitle: 'Dog walking, feeding & grooming visits',
        );
      case 'shopping':
        return (
          icon: Icons.shopping_bag_rounded,
          bg: StitchColors.accentLavender,
          fg: StitchColors.accentLavenderInk,
          subtitle: 'Clothing, retail store runs, gifts & essentials',
        );
      case 'groceries':
        return (
          icon: Icons.local_grocery_store_rounded,
          bg: StitchColors.accentMint,
          fg: StitchColors.accentMintInk,
          subtitle: 'Grocery, vegetables, dairy & milk parlours',
        );
      case 'freelancer':
        return (
          icon: Icons.laptop_mac_rounded,
          bg: StitchColors.secondaryContainer,
          fg: StitchColors.primary,
          subtitle: null,
        );
      case 'photography':
        return (
          icon: Icons.photo_camera_rounded,
          bg: StitchColors.accentPink,
          fg: StitchColors.accentPinkInk,
          subtitle: null,
        );
      case 'drawing':
        return (
          icon: Icons.brush_rounded,
          bg: StitchColors.accentPeach,
          fg: StitchColors.accentPeachInk,
          subtitle: null,
        );
      case 'event_help':
        return (
          icon: Icons.celebration_rounded,
          bg: StitchColors.accentLavender,
          fg: StitchColors.accentLavenderInk,
          subtitle: null,
        );
      case 'graphic_design':
        return (
          icon: Icons.palette_rounded,
          bg: StitchColors.accentPink,
          fg: StitchColors.accentPinkInk,
          subtitle: 'Logos, banners, social & print designs',
        );
      case 'web_app_tech':
        return (
          icon: Icons.code_rounded,
          bg: StitchColors.accentCyan,
          fg: StitchColors.accentCyanInk,
          subtitle: 'Websites, apps, scripts & fixes',
        );
      case 'video_audio_editing':
        return (
          icon: Icons.movie_creation_rounded,
          bg: StitchColors.accentPeach,
          fg: StitchColors.accentPeachInk,
          subtitle: 'Reels, cuts, captions & audio cleanup',
        );
      case 'cleaning':
        return (
          icon: Icons.cleaning_services_rounded,
          bg: StitchColors.accentCyan,
          fg: StitchColors.accentCyanInk,
          subtitle: 'Home deep cleaning, kitchen & bathroom',
        );
      case 'cooking':
        return (
          icon: Icons.restaurant_rounded,
          bg: StitchColors.accentPeach,
          fg: StitchColors.accentPeachInk,
          subtitle: 'Home-style meals & kitchen prep',
        );
      case 'laundry':
        return (
          icon: Icons.local_laundry_service_rounded,
          bg: StitchColors.accentLavender,
          fg: StitchColors.accentLavenderInk,
          subtitle: 'Washing, ironing & folding assistance',
        );
      case 'gardening':
        return (
          icon: Icons.yard_rounded,
          bg: StitchColors.accentMint,
          fg: StitchColors.accentMintInk,
          subtitle: 'Plant care, pruning & balcony upkeep',
        );
      case 'errands':
        return (
          icon: Icons.run_circle_rounded,
          bg: StitchColors.secondaryContainer,
          fg: StitchColors.primary,
          subtitle: 'Document runs & everyday pickups',
        );
      case 'queue_standing':
        return (
          icon: Icons.schedule_rounded,
          bg: StitchColors.accentPeach,
          fg: StitchColors.accentPeachInk,
          subtitle: 'Line holding at banks, offices & counters',
        );
      default:
        return (
          icon: Icons.grid_view_rounded,
          bg: StitchColors.surfaceLow,
          fg: StitchColors.primary,
          subtitle: null,
        );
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
        initialTitle: null,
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

    final selectedCat = await showSmoothGeneralDialog<TaskCategory?>(
      context: context,
      pageBuilder: (ctx) {
        final maxH = MediaQuery.of(ctx).size.height - 48;
        return Center(
          child: Container(
            margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
            constraints: BoxConstraints(maxWidth: 440, maxHeight: maxH),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(26),
              boxShadow: StitchColors.sheetShadow,
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(26),
              child: Material(
                color: StitchColors.surfaceLowest,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    // ── Refined Cobalt Gradient Hero Header ──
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
                                  theme.c1.withValues(alpha: 0.94),
                                  theme.c2.withValues(alpha: 0.92),
                                ],
                              ),
                            ),
                          ),
                        ),
                        Positioned(
                          right: 6,
                          bottom: 4,
                          child: IgnorePointer(
                            child: Opacity(
                              opacity: 0.28,
                              child: Image.asset(
                                theme.badgeAsset,
                                width: 108,
                                height: 108,
                                fit: BoxFit.contain,
                                errorBuilder: (_, __, ___) => const SizedBox.shrink(),
                              ),
                            ),
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 16, 16, 28),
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
                                        width: 38,
                                        height: 38,
                                        decoration: BoxDecoration(
                                          color: Colors.white.withValues(alpha: 0.20),
                                          shape: BoxShape.circle,
                                          border: Border.all(
                                            color: Colors.white.withValues(alpha: 0.26),
                                          ),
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
                                      width: 40,
                                      height: 40,
                                      alignment: Alignment.center,
                                      decoration: BoxDecoration(
                                        color: Colors.white.withValues(alpha: 0.20),
                                        shape: BoxShape.circle,
                                        border: Border.all(
                                          color: Colors.white.withValues(alpha: 0.26),
                                        ),
                                      ),
                                      child: Icon(
                                        _popupHeaderIcon(group.label),
                                        color: Colors.white,
                                        size: 20,
                                      ),
                                    ),
                                  const Spacer(),
                                  GestureDetector(
                                    onTap: () => Navigator.pop(ctx, null),
                                    child: Container(
                                      width: 36,
                                      height: 36,
                                      decoration: BoxDecoration(
                                        color: Colors.white.withValues(alpha: 0.20),
                                        shape: BoxShape.circle,
                                        border: Border.all(
                                          color: Colors.white.withValues(alpha: 0.26),
                                        ),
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
                              const SizedBox(height: 12),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 11, vertical: 5),
                                decoration: BoxDecoration(
                                  color: Colors.white,
                                  borderRadius: BorderRadius.circular(20),
                                  boxShadow: [
                                    BoxShadow(
                                      color: Colors.black.withValues(alpha: 0.10),
                                      blurRadius: 6,
                                      offset: const Offset(0, 2),
                                    ),
                                  ],
                                ),
                                child: Text(
                                  breadcrumb,
                                  style: const TextStyle(
                                    color: StitchColors.primary,
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                              const SizedBox(height: 10),
                              Text(
                                group.label,
                                style: const TextStyle(
                                  fontSize: 25,
                                  fontWeight: FontWeight.w800,
                                  color: Colors.white,
                                  letterSpacing: -0.4,
                                ),
                              ),
                              const SizedBox(height: 3),
                              Text(
                                subtitle,
                                style: TextStyle(
                                  fontSize: 13,
                                  color: Colors.white.withValues(alpha: 0.90),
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
                            height: 16,
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                color: StitchColors.surfaceLowest,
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
                                      horizontal: 14, vertical: 6),
                                  itemCount: group.subCategories.length,
                                  separatorBuilder: (_, __) => const Divider(
                                    height: 1,
                                    thickness: 1,
                                    color: StitchColors.outlineVariant,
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
                                    final visual = _subCategoryVisualMeta(c.id);
                                    return InkWell(
                                      borderRadius: BorderRadius.circular(12),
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
                                            horizontal: 6, vertical: 13),
                                        decoration: BoxDecoration(
                                          color: sel
                                              ? StitchColors.surfaceLow
                                              : Colors.transparent,
                                          borderRadius:
                                              BorderRadius.circular(12),
                                        ),
                                        child: Row(
                                          children: [
                                            Container(
                                              width: 44,
                                              height: 44,
                                              alignment: Alignment.center,
                                              decoration: BoxDecoration(
                                                color: visual.bg,
                                                borderRadius:
                                                    BorderRadius.circular(12),
                                              ),
                                              child: Icon(
                                                visual.icon,
                                                size: 22,
                                                color: visual.fg,
                                              ),
                                            ),
                                            const SizedBox(width: 14),
                                            Expanded(
                                              child: Column(
                                                crossAxisAlignment:
                                                    CrossAxisAlignment.start,
                                                mainAxisSize: MainAxisSize.min,
                                                children: [
                                                  Text(
                                                    c.label,
                                                    style: TextStyle(
                                                      fontSize: 15.5,
                                                      fontWeight: sel
                                                          ? FontWeight.w700
                                                          : FontWeight.w600,
                                                      color: sel
                                                          ? StitchColors.primary
                                                          : StitchColors.onSurface,
                                                      letterSpacing: -0.2,
                                                      height: 1.2,
                                                    ),
                                                    maxLines: 2,
                                                    overflow:
                                                        TextOverflow.ellipsis,
                                                  ),
                                                  if (visual.subtitle != null) ...[
                                                    const SizedBox(height: 2),
                                                    Text(
                                                      visual.subtitle!,
                                                      style: const TextStyle(
                                                        fontSize: 13,
                                                        fontWeight:
                                                            FontWeight.w400,
                                                        color: StitchColors
                                                            .onSurfaceVariant,
                                                        height: 1.3,
                                                      ),
                                                      maxLines: 2,
                                                      overflow:
                                                          TextOverflow.ellipsis,
                                                    ),
                                                  ],
                                                ],
                                              ),
                                            ),
                                            const SizedBox(width: 10),
                                            if (sel && !isFreelancerEntry)
                                              const Icon(
                                                Icons.check_circle_rounded,
                                                size: 22,
                                                color: StitchColors.primary,
                                              )
                                            else
                                              Container(
                                                width: 32,
                                                height: 32,
                                                decoration: BoxDecoration(
                                                  color: sel
                                                      ? StitchColors
                                                          .secondaryContainer
                                                      : StitchColors.surfaceLow,
                                                  shape: BoxShape.circle,
                                                ),
                                                child: Icon(
                                                  Icons.chevron_right_rounded,
                                                  size: 18,
                                                  color: sel
                                                      ? StitchColors.primary
                                                      : StitchColors
                                                          .onSurfaceVariant,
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
                                padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                                child: Container(
                                  width: double.infinity,
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 12, vertical: 10),
                                  decoration: BoxDecoration(
                                    color: StitchColors.surfaceLow,
                                    borderRadius: BorderRadius.circular(14),
                                    border: Border.all(
                                      color: StitchColors.outlineVariant,
                                    ),
                                  ),
                                  child: Row(
                                    crossAxisAlignment: CrossAxisAlignment.center,
                                    children: [
                                      Icon(
                                        (parentGroup != null ||
                                                group.label == 'Freelancer')
                                            ? Icons.public_rounded
                                            : Icons.verified_user_outlined,
                                        size: 15,
                                        color: StitchColors.primary,
                                      ),
                                      const SizedBox(width: 8),
                                      Expanded(
                                        child: Text(
                                          theme.footerNote,
                                          style: const TextStyle(
                                            fontSize: 12,
                                            fontWeight: FontWeight.w500,
                                            color: StitchColors.onSurfaceVariant,
                                            height: 1.3,
                                          ),
                                          softWrap: true,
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
      if (Task.isFreelancerCategory(selectedCat.id)) {
        // Remote Freelancer categories: skip location popup card and go directly to Pricing screen
        await Future.delayed(const Duration(milliseconds: 280));
        if (mounted) {
          await _openFreelancerPricingFlow(selectedCat);
        }
        return;
      } else if (Task.usesLocationScreenFlow(selectedCat.id)) {
        // Wait for showGeneralDialog exit transition (230ms) to completely finish
        // before pushing the dedicated Home-style Location page.
        await Future.delayed(const Duration(milliseconds: 280));
        if (mounted) {
          await _openRepairFlow(selectedCat, parentGroup: group);
        }
        return;
      } else if (Task.isGroceryOrShoppingCategory(selectedCat.id)) {
        await Future.delayed(const Duration(milliseconds: 280));
        if (mounted) {
          await _openGroceryShoppingFlow(selectedCat);
        }
        return;
      } else if (Task.isProfessionalCategory(selectedCat.id)) {
        await Future.delayed(const Duration(milliseconds: 280));
        if (mounted) {
          await _openFreelancerFlow(selectedCat);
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
          initialTitle: null,
          onLocationConfirmed: _applyConfirmedLocationData,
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
          initialTitle: null,
        ),
      ),
    );
  }

  Future<void> _openGroceryShoppingFlow(TaskCategory category) async {
    if (!mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute(
        settings: const RouteSettings(
          name: GroceryShoppingLocationScreen.routeName,
        ),
        builder: (_) => GroceryShoppingLocationScreen(
          category: category,
          initialTitle: null,
          initialDropAddress: _dropAddrCtrl.text.trim().isNotEmpty
              ? _dropAddrCtrl.text.trim()
              : null,
          initialDropLocation: _dropLocation,
          initialStoreName: _selectedGroceryStoreName,
          initialPickupAddress: _pickupAddrCtrl.text.trim().isNotEmpty
              ? _pickupAddrCtrl.text.trim()
              : null,
          initialPickupLocation: _pickupLocation,
          initialDistanceKm: _calculatedDistanceKm,
          initialItems: _selectedGroceryItems,
        ),
      ),
    );
  }

  Future<void> _openFreelancerFlow(TaskCategory category) async {
    if (!mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => FreelancerBookingScreen(
          category: category,
          initialTitle: null,
        ),
      ),
    );
  }

  Future<void> _openRepairFlow(
    TaskCategory category, {
    TaskCategoryGroup? parentGroup,
  }) async {
    if (!mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => RepairLocationScreen(
          category: category,
          parentGroup: parentGroup,
          initialTitle: null,
          initialAddress: _addressCtrl.text.trim().isNotEmpty
              ? _addressCtrl.text.trim()
              : null,
          initialFlat: _flatNameCtrl.text.trim().isNotEmpty
              ? _flatNameCtrl.text.trim()
              : null,
          initialArea:
              _areaCtrl.text.trim().isNotEmpty ? _areaCtrl.text.trim() : null,
          initialLocation: _location,
          initialLocationLabel: _locationLabel,
        ),
      ),
    );
  }

  Future<void> _openFreelancerPricingFlow(TaskCategory category) async {
    if (!mounted) return;
    final proGroup = TaskCategoryGroup.all.firstWhere(
      (g) => g.label == 'Professional',
      orElse: () => TaskCategoryGroup.freelancerGroup,
    );
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => CategoryPriceBreakdownScreen(
          parentGroup: proGroup,
          subCategory: category,
          address: 'Remote / Online',
          initialTitle: null,
          isStepTwo: false,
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
      final resolvedGroup = targetGroup;
      if (shouldOpenPopup && resolvedGroup != null && mounted) {
        await Future.delayed(const Duration(milliseconds: 280));
        if (mounted) {
          final isDelivery = resolvedGroup.label == 'Delivery and Transport' ||
              resolvedGroup.label == 'Delivery & Moving' ||
              resolvedGroup.categoryIds.contains('delivery');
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
              initialTitle: null,
            );
          } else {
            final parentGroup = (resolvedGroup == TaskCategoryGroup.freelancerGroup)
                ? TaskCategoryGroup.all.firstWhere((g) => g.label == 'Professional')
                : null;
            await _showSubCategorySheet(
              resolvedGroup,
              parentGroup: parentGroup,
              highlightSelected: !isParent,
            );
          }
        }
      } else if (widget.initialCategory != null &&
          Task.isFreelancerCategory(widget.initialCategory!) &&
          mounted) {
        await Future.delayed(const Duration(milliseconds: 280));
        if (mounted) {
          final cat = TaskCategory.all.firstWhere(
            (c) => c.id == widget.initialCategory!,
            orElse: () => TaskCategory(
              id: widget.initialCategory!,
              label: TaskCategory.labelFor(widget.initialCategory!),
              icon: '💼',
            ),
          );
          await _openFreelancerPricingFlow(cat);
        }
      } else if (widget.initialCategory != null &&
          Task.usesLocationScreenFlow(widget.initialCategory!) &&
          mounted) {
        await Future.delayed(const Duration(milliseconds: 280));
        if (mounted) {
          final cat = TaskCategory.all.firstWhere(
            (c) => c.id == widget.initialCategory!,
            orElse: () => TaskCategory(
              id: widget.initialCategory!,
              label: widget.initialCategory!,
              icon: '🔧',
            ),
          );
          await _openRepairFlow(cat);
        }
      } else if (widget.initialCategory != null &&
          Task.isProfessionalCategory(widget.initialCategory!) &&
          mounted) {
        await Future.delayed(const Duration(milliseconds: 280));
        if (mounted) {
          final cat = TaskCategory.all.firstWhere(
            (c) => c.id == widget.initialCategory!,
            orElse: () => TaskCategory(
              id: widget.initialCategory!,
              label: widget.initialCategory!,
              icon: '💼',
            ),
          );
          await _openFreelancerFlow(cat);
        }
      } else if (widget.initialCategory != null &&
          Task.isGroceryOrShoppingCategory(widget.initialCategory!) &&
          _selectedGroceryItems.isEmpty &&
          (widget.initialGroceryItems == null || widget.initialGroceryItems!.isEmpty) &&
          mounted) {
        await Future.delayed(const Duration(milliseconds: 280));
        if (mounted) {
          final cat = TaskCategory.all.firstWhere(
            (c) => c.id == widget.initialCategory!,
            orElse: () => TaskCategory(
              id: widget.initialCategory!,
              label: widget.initialCategory!,
              icon: '🛒',
            ),
          );
          await _openGroceryShoppingFlow(cat);
        }
      } else if (_selectedGroceryItems.isNotEmpty) {
        _safeScrollTo(320.0);
      }
    });
  }

  @override
  void dispose() {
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
    _descCtrl.dispose();
    _budgetCtrl.dispose();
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
  static String? _checkBannedContent(String title, String description) =>
      TaskValidation.checkBannedContent(title, description);

  /// Controllers for each question in the description form.
  final Map<String, TextEditingController> _descFormControllers = {};

  /// Focus nodes for each question in the description form.
  final Map<String, FocusNode> _descFormFocusNodes = {};

  /// Controller for optional special instructions / additional notes.
  final _additionalNotesCtrl = TextEditingController();
  final _additionalNotesFocus = FocusNode();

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
      await Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => PartnerStoreOrderScreen(
            category: Task.normalizeCategoryKey(_selectedCategory) == 'shopping'
                ? 'shopping'
                : 'grocery',
            initialDropAddress: _dropAddrCtrl.text.isNotEmpty ? _dropAddrCtrl.text : null,
            initialDropLat: _dropLocation?.latitude ?? _location?.latitude,
            initialDropLng: _dropLocation?.longitude ?? _location?.longitude,
          ),
        ),
      );
    } catch (e) {
      debugPrint('[PostTask] _openGroceryItemPicker error: $e');
    } finally {
      _isOpeningGroceryPicker = false;
    }
  }

  void _onLocationAreaChanged() {
    if (_isDelivery) {
      _checkAndEstimateDistance();
    } else {
      _syncAreaBudgetIfAuto();
    }
    if (mounted) setState(() {});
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
      title: _buildAutoTaskTitle(),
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
            child: StitchAnimatedHeroMap(
              fadeBottom: true,
              showDashedRoute: false,
              beaconTop: 52,
              beaconRightOffset: 148,
              beaconLeftMinFactor: 0.54,
              mapCenterYFactor: 0.48,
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
                            context.go('/my-tasks');
                          }
                        },
                        child: Container(
                          width: 40,
                          height: 40,
                          decoration: BoxDecoration(
                            color: StitchColors.surfaceLowest,
                            shape: BoxShape.circle,
                            border: Border.all(color: StitchColors.outlineVariant),
                            boxShadow: StitchColors.softCardShadow,
                          ),
                          child: const Icon(
                            Icons.arrow_back,
                            color: StitchColors.primary,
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
                            fontSize: 30,
                            fontWeight: FontWeight.w800,
                            color: StitchColors.onSurface,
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
                          color: StitchColors.onSurfaceVariant,
                          height: 1.35,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 6),
              StitchHeroBob(
                offset: 4,
                child: SizedBox(
                  width: 152,
                  height: 156,
                  child: Image.asset(
                    avatarAsset,
                    fit: BoxFit.contain,
                    alignment: Alignment.bottomCenter,
                    errorBuilder: (_, __, ___) =>
                        const SizedBox(width: 152, height: 156),
                  ),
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
            initialTitle: null,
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
            initialTitle: null,
            onLocationConfirmed: _applyConfirmedLocationData,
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
        duration: const Duration(milliseconds: 180),
        constraints: const BoxConstraints(minHeight: 82),
        padding: const EdgeInsets.fromLTRB(10, 10, 8, 10),
        decoration: BoxDecoration(
          gradient: isSelected ? StitchColors.cobaltGradient : null,
          color: isSelected ? null : StitchColors.surfaceLowest,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: isSelected ? StitchColors.primary : StitchColors.outlineVariant,
            width: 1.2,
          ),
          boxShadow: isSelected
              ? [
                  BoxShadow(
                    color: StitchColors.brandCobalt.withValues(alpha: 0.28),
                    blurRadius: 14,
                    offset: const Offset(0, 5),
                  ),
                ]
              : StitchColors.softCardShadow,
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
                      color: isSelected ? Colors.white : StitchColors.onSurface,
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
              const Icon(
                Icons.chevron_right_rounded,
                size: 18,
                color: StitchColors.onSurfaceVariant,
              ),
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
        image: 'assets/images/stitch/cat_delivery_moto.png',
      ),
      (
        label: 'Repair',
        groupName: 'Repair',
        defaultId: 'repair',
        image: 'assets/images/stitch/cat_repair_tools.png',
      ),
      (
        label: 'Home',
        groupName: 'Home',
        defaultId: 'cleaning',
        image: 'assets/images/stitch/cat_home_house.png',
      ),
      (
        label: 'Grocery & Shopping',
        groupName: 'Grocery & Shopping',
        defaultId: 'shopping',
        image: 'assets/images/stitch/cat_grocery_cart.png',
      ),
      (
        label: 'Professional',
        groupName: 'Professional',
        defaultId: 'freelancer',
        image: 'assets/images/stitch/cat_professional_briefcase.png',
      ),
      (
        label: 'Care Services',
        groupName: 'Care Services',
        defaultId: 'child_care',
        image: 'assets/images/stitch/cat_care_heart.png',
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
                color: StitchColors.surfaceLowest,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: StitchColors.outlineVariant),
                boxShadow: StitchColors.softCardShadow,
              ),
              child: const Icon(
                Icons.grid_view_rounded,
                color: StitchColors.primary,
                size: 20,
              ),
            ),
            const SizedBox(width: 10),
            const Expanded(
              child: Text(
                'Select Category',
                style: TextStyle(
                  fontSize: 18.5,
                  fontWeight: FontWeight.w800,
                  color: StitchColors.onSurface,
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
          onTap: () => _openOtherFlow(),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            constraints: const BoxConstraints(minHeight: 82),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(
              gradient: isOtherSelected ? StitchColors.cobaltGradient : null,
              color: isOtherSelected ? null : StitchColors.surfaceLowest,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(
                color: isOtherSelected
                    ? StitchColors.primary
                    : StitchColors.outlineVariant,
                width: 1.2,
              ),
              boxShadow: isOtherSelected
                  ? [
                      BoxShadow(
                        color: StitchColors.brandCobalt.withValues(alpha: 0.28),
                        blurRadius: 14,
                        offset: const Offset(0, 5),
                      ),
                    ]
                  : StitchColors.softCardShadow,
            ),
            child: Row(
              children: [
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: isOtherSelected
                        ? Colors.white.withValues(alpha: 0.20)
                        : StitchColors.surfaceLow,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Icon(
                    Icons.more_horiz_rounded,
                    color: isOtherSelected ? Colors.white : StitchColors.primary,
                    size: 22,
                  ),
                ),
                const SizedBox(width: 12),
                Text(
                  'Other',
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: isOtherSelected
                        ? Colors.white
                        : StitchColors.onSurface,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Align(
                    alignment: Alignment.bottomRight,
                    child: Image.asset(
                      'assets/images/stitch/cat_other_city.png',
                      height: 68,
                      fit: BoxFit.contain,
                      alignment: Alignment.bottomRight,
                      errorBuilder: (_, __, ___) => Image.asset(
                        'assets/images/cat_3d_other_skyline.png',
                        height: 60,
                        fit: BoxFit.contain,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Icon(
                  Icons.chevron_right_rounded,
                  size: 20,
                  color: isOtherSelected
                      ? Colors.white
                      : StitchColors.onSurfaceVariant,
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
            hintText: _isDelivery && _calculatedDistanceKm != null
                ? 'Suggested ₹${Task.calculateDistancePrice(_calculatedDistanceKm!, _selectedCategory, vehicle: _deliveryVehicle).toInt()} (${_calculatedDistanceKm!.toStringAsFixed(1)} km)'
                : (_isFreelancer && _freelancerQuote != null
                    ? 'Suggested ₹${_freelancerQuote!.suggestedBudget.toInt()} (${_freelancerQuote!.scopeSummary})'
                    : 'Enter your budget amount'),
            helperText: _isDelivery && _calculatedDistanceKm != null
                ? 'Estimated fare: ₹${Task.calculateDistancePrice(_calculatedDistanceKm!, _selectedCategory, vehicle: _deliveryVehicle).toInt()} (${_calculatedDistanceKm!.toStringAsFixed(1)} km)'
                : (_isFreelancer && _freelancerQuote != null
                    ? '${_freelancerQuote!.scopeSummary} (${_freelancerQuote!.separateCostsTitle})'
                    : 'Set the amount you want to offer for this task'),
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
            if (n == null || n <= 0) return 'Please enter a budget greater than ₹0';
            final minB = Task.minBudgetForCategory(_selectedCategory, vehicle: _deliveryVehicle);
            if (n < minB) return 'Minimum budget for this category is ₹${minB.toInt()}';
            if (n > 50000) return 'Maximum budget is ₹50,000';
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

    // Fetch ONLY verified Partner Stores (from Partner App's Store Partner category), sorted highest rank first
    final isShoppingCat = Task.normalizeCategoryKey(_selectedCategory) == 'shopping';
    PartnerApiService.getRankedPartnerStoresForLocation(
      lat: dropLoc.latitude,
      lng: dropLoc.longitude,
      isShopping: isShoppingCat,
      radiusKm: 1.0,
    ).then((partnerStores) {
      if (!mounted || seq != _storeFetchSeq) return;
      setState(() {
        _loadingNearbyStores = false;
        _suggestedGroceryStoresList = partnerStores.where((s) {
          final d = parseSafeDouble(s['distanceKm'] ?? s['straightKm']) ?? 0.0;
          return d <= 1.0;
        }).toList();
        if (!_userPickedStoreManually && _selectedGroceryStoreName == null && _suggestedGroceryStoresList.isNotEmpty) {
          _selectGroceryStore(_suggestedGroceryStoresList.first, isManual: false);
        }
      });
    }).catchError((_) {
      if (mounted && seq == _storeFetchSeq) {
        setState(() {
          _loadingNearbyStores = false;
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

    final qLower = q.toLowerCase();
    final inMem = _suggestedGroceryStoresList.where((s) {
      final name = (s['name'] as String? ?? '').toLowerCase();
      final addr = (s['address'] as String? ?? '').toLowerCase();
      final cat = (s['category'] as String? ?? '').toLowerCase();
      return name.contains(qLower) || addr.contains(qLower) || cat.contains(qLower);
    }).toList()
      ..sort((a, b) => (parseSafeDouble(b['rankScore']) ?? 0.0)
          .compareTo(parseSafeDouble(a['rankScore']) ?? 0.0));

    setState(() {
      _storeSearchResults = inMem;
      _searchingStoresByName = false;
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
    final dist = (parseSafeDouble(store['distanceKm']) ?? 1.2).clamp(0.1, 10.0);
    final double? storeLat = parseSafeDouble(store['lat']);
    final double? storeLng = parseSafeDouble(store['lng'] ?? store['lon']);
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
    final dropLoc = _dropLocation ?? _location;
    if (store['isPartnerStore'] == true &&
        parseSafeInt(store['id']) != null &&
        dropLoc != null &&
        isManual) {
      PartnerStoreOrderScreen.openForStore(
        context,
        store: store,
        dropAddress: _dropAddrCtrl.text.trim(),
        dropLat: dropLoc.latitude,
        dropLng: dropLoc.longitude,
        category: store['category']?.toString(),
      );
    }
  }

  Future<void> _setCustomGroceryStore(String storeName) async {
    final trimmed = storeName.trim().toLowerCase();
    if (trimmed.isEmpty) return;

    final matches = _suggestedGroceryStoresList.where(
      (s) => (s['name'] as String? ?? '').toLowerCase().contains(trimmed),
    );
    if (matches.isNotEmpty) {
      _selectGroceryStore(matches.first);
      return;
    }

    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Only verified Partner Stores registered in the Partner app are available here.'),
      ),
    );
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

  void _updateState(VoidCallback fn) => setState(fn);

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
        final posterFee = Task.posterPlatformFeeForCategory(_selectedCategory);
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
        ? 'Store to drop delivery fare (Bike/Scooty up to 20kg)'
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

  Future<void> _openOtherFlow() async {
    final otherGroup = TaskCategoryGroup.all.firstWhere(
      (g) => g.label == 'Other',
      orElse: () => const TaskCategoryGroup(
        label: 'Other',
        icon: '📋',
        categoryIds: ['other'],
      ),
    );
    setState(() {
      _applySelectedCategory('other');
    });
    _checkAndEstimateDistance();
    final locData = await CategoryLocationSheet.show(
      context,
      parentGroup: otherGroup,
      initialAddress: _dropAddrCtrl.text.isNotEmpty ? _dropAddrCtrl.text : null,
      initialLocation: _dropLocation ?? _location,
      initialTitle: null,
      onLocationConfirmed: _applyConfirmedLocationData,
    );
    if (locData != null && mounted) {
      await _navigateToCategoryPriceBreakdown(
        parentGroup: otherGroup,
        subCategory: otherGroup.subCategories.isNotEmpty
            ? otherGroup.subCategories.first
            : null,
        locationData: locData,
      );
    }
  }

  void _applyConfirmedLocationData(Map<String, dynamic> data) {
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
  }

  Widget _buildBottomContinueButton() {
    return Column(
      children: [
        Container(
          width: double.infinity,
          height: 54,
          decoration: BoxDecoration(
            gradient: StitchColors.cobaltGradient,
            borderRadius: BorderRadius.circular(999),
            boxShadow: [
              BoxShadow(
                color: StitchColors.brandCobalt.withValues(alpha: 0.30),
                blurRadius: 16,
                offset: const Offset(0, 6),
              ),
            ],
          ),
          child: ElevatedButton(
            onPressed: _loading
                ? null
                : () {
                  if (Task.isFreelancerCategory(_selectedCategory)) {
                    final cat = TaskCategory.all.firstWhere(
                      (c) => c.id == _selectedCategory,
                      orElse: () => TaskCategory(
                        id: _selectedCategory,
                        label: TaskCategory.labelFor(_selectedCategory),
                        icon: '💼',
                      ),
                    );
                    _openFreelancerPricingFlow(cat);
                  } else if (Task.usesLocationScreenFlow(_selectedCategory)) {
                    final cat = TaskCategory.all.firstWhere(
                      (c) => c.id == _selectedCategory,
                      orElse: () => TaskCategory(
                        id: _selectedCategory,
                        label: _selectedCategory,
                        icon: Task.isHomeServiceCategory(_selectedCategory) ? '🏠' : '🔧',
                      ),
                    );
                    _openRepairFlow(cat);
                  } else if (Task.isProfessionalCategory(_selectedCategory)) {
                    final cat = TaskCategory.all.firstWhere(
                      (c) => c.id == _selectedCategory,
                      orElse: () => TaskCategory(
                        id: _selectedCategory,
                        label: _selectedCategory,
                        icon: '💼',
                      ),
                    );
                    _openFreelancerFlow(cat);
                  } else if (_selectedCategory == 'delivery' ||
                      _selectedCategory == 'moving') {
                    DeliveryLocationSheet.show(
                      context,
                      initialPickupAddress: _pickupAddrCtrl.text.isNotEmpty
                          ? _pickupAddrCtrl.text
                          : null,
                      initialPickupLocation: _pickupLocation,
                      initialDropAddress:
                          _dropAddrCtrl.text.isNotEmpty ? _dropAddrCtrl.text : null,
                      initialDropLocation: _dropLocation,
                      initialTitle: null,
                    );
                  } else if (Task.isGroceryOrShoppingCategory(_selectedCategory)) {
                    final cat = TaskCategory.all.firstWhere(
                      (c) => c.id == _selectedCategory,
                      orElse: () => TaskCategory(
                        id: _selectedCategory,
                        label: _selectedCategory,
                        icon: '🛒',
                      ),
                    );
                    _openGroceryShoppingFlow(cat);
                  } else if (_selectedCategory == 'other') {
                    _openOtherFlow();
                  } else {
                    _submit();
                  }
                  },
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.transparent,
              foregroundColor: Colors.white,
              shadowColor: Colors.transparent,
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(999)),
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
      backgroundColor: StitchColors.canvas,
      body: StitchMapCanvasBackground(
        child: SafeArea(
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
                      _buildCategorySection(),
                      if (_selectedCategory == 'delivery' ||
                          _selectedCategory == 'moving') ...[
                        // Handled via dedicated Delivery Location -> Vehicle -> Price Breakdown flow
                      ] else if (Task.isGroceryOrShoppingCategory(_selectedCategory) ||
                          Task.usesLocationScreenFlow(_selectedCategory) ||
                          _isFreelancer) ...[
                        // Handled via dedicated multi-step / pricing screens (not shown inline on PostTaskScreen)
                      ] else if (_isDelivery) ...[
                        const SizedBox(height: 16),
                        _buildDistanceCategoryRateBanner(),
                      ],
                      if (Task.usesLocationScreenFlow(_selectedCategory) ||
                          _isFreelancer ||
                          _selectedCategory == 'delivery' ||
                          _selectedCategory == 'moving' ||
                          _selectedCategory == 'other' ||
                          Task.isGroceryOrShoppingCategory(_selectedCategory)) ...[
                        const SizedBox(height: 16),
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                            color: StitchColors.surfaceLow,
                            borderRadius: BorderRadius.circular(20),
                            border: Border.all(color: StitchColors.outlineVariant),
                          ),
                          child: Row(
                            children: [
                              Container(
                                width: 34,
                                height: 34,
                                decoration: BoxDecoration(
                                  color: StitchColors.surfaceLowest,
                                  shape: BoxShape.circle,
                                  border: Border.all(color: StitchColors.outlineVariant),
                                ),
                                child: Icon(
                                  _isFreelancer ? Icons.public_rounded : Icons.route_rounded,
                                  size: 18,
                                  color: StitchColors.primary,
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Text(
                                  (_selectedCategory == 'delivery' ||
                                          _selectedCategory == 'moving')
                                      ? 'Tap Continue to set pickup & drop locations, choose a vehicle & review pricing.'
                                      : _selectedCategory == 'other'
                                          ? 'Tap Continue to describe your custom task & set your budget.'
                                          : Task.isGroceryOrShoppingCategory(_selectedCategory)
                                              ? 'Tap Continue to set your ${TaskCategory.labelFor(_selectedCategory)} location, select items & review pricing.'
                                              : _isFreelancer
                                                  ? 'Tap Continue to configure your ${TaskCategory.labelFor(_selectedCategory)} scope & review pricing.'
                                                  : 'Tap Continue to set your ${TaskCategory.labelFor(_selectedCategory)} service location & review pricing.',
                                  style: const TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w500,
                                    color: StitchColors.onSurfaceVariant,
                                    height: 1.35,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ] else ...[
                        const SizedBox(height: 16),
                        _buildLocationFieldsSection(),
                        if (!Task.isGroceryCategory(_selectedCategory)) ...[
                          const SizedBox(height: 16),
                          _buildSuggestedBudgetCard(),
                          _buildBudgetField(),
                        ],
                        const SizedBox(height: 16),
                        _buildPriceBreakdownSection(),
                      ],
                      const SizedBox(height: 24),
                      _buildBottomContinueButton(),
                      const SizedBox(height: 12),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
      ),
    );
  }
}
