import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:geocoding/geocoding.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';
import '../../models/grocery_item.dart';
import '../../models/task.dart';
import '../../services/location_search_service.dart';
import '../../services/location_service.dart';
import '../../services/storage_service.dart';
import '../../theme/app_theme.dart';
import '../../widgets/location_suggestions_dropdown.dart';
import '../../widgets/map_location_picker.dart';
import 'grocery_item_picker_screen.dart';
import 'grocery_shopping_confirm_items_screen.dart';

/// Step 1 of 4 for Grocery & Shopping child categories:
/// Replicates the full Grocery Location + Store Selection system:
/// - Delivery Address (Saved Locations, Autocomplete, GPS, Map Picker, Save Location)
/// - Live 10 km Nearby Store Search + Store Search by Name + Google Maps URL + Map Picker
/// - Transit Distance & Zone Indicator
/// - "Next" button -> Step 2 (Select Grocery / Shopping Items)
class GroceryShoppingLocationScreen extends StatefulWidget {
  static const routeName = '/grocery-shopping-location';

  final TaskCategory category;
  final String? initialTitle;
  final String? initialDropAddress;
  final LatLng? initialDropLocation;
  final String? initialStoreName;
  final String? initialPickupAddress;
  final LatLng? initialPickupLocation;
  final double? initialDistanceKm;
  final List<SelectedGroceryItem> initialItems;

  const GroceryShoppingLocationScreen({
    super.key,
    required this.category,
    this.initialTitle,
    this.initialDropAddress,
    this.initialDropLocation,
    this.initialStoreName,
    this.initialPickupAddress,
    this.initialPickupLocation,
    this.initialDistanceKm,
    this.initialItems = const [],
  });

  @override
  State<GroceryShoppingLocationScreen> createState() =>
      _GroceryShoppingLocationScreenState();
}

class _GroceryShoppingLocationScreenState
    extends State<GroceryShoppingLocationScreen> {
  static const _defaultCenter = LatLng(18.5204, 73.8567);

  final _dropAddrCtrl = TextEditingController();
  final _dropFocus = FocusNode();
  final _storeSearchCtrl = TextEditingController();
  final _storeSearchFocus = FocusNode();
  final _mapSearchCtrl = TextEditingController();
  final _mapSearchFocus = FocusNode();
  final _mapController = MapController();

  Timer? _dropDebounce;
  Timer? _storeSearchDebounce;
  Timer? _mapSearchDebounce;
  Timer? _mapDragDebounce;

  List<LocationSearchResult> _dropSuggestions = [];
  List<LocationSearchResult> _mapSearchResults = [];
  bool _searchingDrop = false;
  bool _searchingMap = false;
  bool _showMapSearchResults = false;
  bool _gettingDropGps = false;
  bool _mapReady = false;
  bool _isMapDragging = false;
  int _geocodeSeq = 0;

  LatLng? _dropLocation;
  LatLng? _pickupLocation;
  String? _selectedStoreName;
  String _pickupAddrText = '';
  double? _calculatedDistanceKm;

  List<Map<String, dynamic>> _savedLocations = [];
  String? _selectedSavedLocId;

  List<Map<String, dynamic>> _suggestedStores = [];
  List<Map<String, dynamic>> _storeSearchResults = [];
  bool _loadingNearbyStores = false;
  bool _searchingStoresByName = false;
  bool _isStoreDropdownOpen = false;
  bool _userPickedStoreManually = false;
  int _storeFetchSeq = 0;

  bool _nextLoading = false;
  late List<SelectedGroceryItem> _selectedItems;

  bool get _isShopping =>
      Task.normalizeCategoryKey(widget.category.id) == 'shopping';

  @override
  void initState() {
    super.initState();
    _savedLocations = StorageService.getSavedLocations();
    _selectedItems = List.from(widget.initialItems);

    if (widget.initialDropAddress != null &&
        widget.initialDropAddress!.trim().isNotEmpty) {
      _dropAddrCtrl.text = widget.initialDropAddress!.trim();
    }
    _dropLocation = widget.initialDropLocation;
    _pickupLocation = widget.initialPickupLocation;
    _selectedStoreName = widget.initialStoreName;
    _pickupAddrText = widget.initialPickupAddress?.trim() ?? '';
    _calculatedDistanceKm = widget.initialDistanceKm;

    _dropFocus.addListener(_onDropFocusChanged);

    if (_dropLocation != null) {
      _updateSuggestedStoresForDrop(_dropAddrCtrl.text, _dropLocation);
    }
  }

  @override
  void dispose() {
    _dropDebounce?.cancel();
    _storeSearchDebounce?.cancel();
    _mapSearchDebounce?.cancel();
    _mapDragDebounce?.cancel();
    _dropFocus.removeListener(_onDropFocusChanged);
    _dropAddrCtrl.dispose();
    _dropFocus.dispose();
    _storeSearchCtrl.dispose();
    _storeSearchFocus.dispose();
    _mapSearchCtrl.dispose();
    _mapSearchFocus.dispose();
    super.dispose();
  }

  void _moveMapTo(LatLng target) {
    if (!_mapReady) return;
    try {
      _mapController.move(target, 15.5);
    } catch (_) {}
  }

  void _loadSavedLocations() {
    final list = StorageService.getSavedLocations();
    if (mounted) {
      setState(() => _savedLocations = list);
    } else {
      _savedLocations = list;
    }
  }

  String _extractAreaName(String fullAddress) {
    final parts = fullAddress
        .split(',')
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();
    if (parts.length >= 2) return parts[parts.length - 2];
    if (parts.isNotEmpty) return parts.first;
    return '';
  }

  IconData _iconForLabel(String label) {
    final l = label.toLowerCase();
    if (l.contains('home') || l.contains('house')) return Icons.home_rounded;
    if (l.contains('work') || l.contains('office')) return Icons.work_rounded;
    return Icons.location_on_rounded;
  }

  void _onDropFocusChanged() async {
    final typed = _dropAddrCtrl.text.trim();
    if (!_dropFocus.hasFocus && typed.length >= 3 && _dropLocation == null) {
      try {
        final loc = await LocationSearchService.geocodeAddress(typed);
        if (loc != null && mounted) {
          _dropLocation = loc;
          _userPickedStoreManually = false;
          _moveMapTo(loc);
          _updateSuggestedStoresForDrop(typed, _dropLocation);
          _recalcDistance();
          setState(() {});
        }
      } catch (_) {}
    }
  }

  void _onDropAddrChanged(String text) {
    if (_selectedSavedLocId != null) {
      try {
        final current = _savedLocations.firstWhere(
          (l) => l['id']?.toString() == _selectedSavedLocId,
        );
        if ((current['address'] as String? ?? '').trim().toLowerCase() !=
            text.trim().toLowerCase()) {
          _selectedSavedLocId = null;
        }
      } catch (_) {
        _selectedSavedLocId = null;
      }
    }
    _dropDebounce?.cancel();
    final q = text.trim();
    if (q.length < 2) {
      if (q.isEmpty &&
          (_dropLocation != null || _calculatedDistanceKm != null)) {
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
          userLocation: _dropLocation,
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
    final coords = s.toLatLng();
    _mapDragDebounce?.cancel();
    _dropAddrCtrl.text = s.fullAddress;
    _dropLocation = coords;
    _dropSuggestions = [];
    _searchingDrop = false;
    _showMapSearchResults = false;
    _isMapDragging = false;
    _dropFocus.unfocus();
    _userPickedStoreManually = false;
    _moveMapTo(coords);
    _updateSuggestedStoresForDrop(s.fullAddress, coords);
    _recalcDistance();
    setState(() {});
  }

  Future<void> _getGpsForDrop() async {
    setState(() => _gettingDropGps = true);
    final loc = await LocationService.getCurrentLocation();
    if (!mounted) return;
    if (loc == null) {
      setState(() => _gettingDropGps = false);
      final perm = await Geolocator.checkPermission();
      if (!mounted) return;
      final msg = (perm == LocationPermission.denied ||
              perm == LocationPermission.deniedForever)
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

    _mapDragDebounce?.cancel();
    setState(() {
      _selectedSavedLocId = null;
      _dropLocation = loc;
      _gettingDropGps = false;
      _showMapSearchResults = false;
      _isMapDragging = false;
    });
    _moveMapTo(loc);

    await _reverseGeocodeDropPoint(loc);
  }

  Future<void> _pickMapForDrop() async {
    final result = await Navigator.push<Map<String, dynamic>>(
      context,
      MaterialPageRoute(
        builder: (_) => MapLocationPicker(initialLocation: _dropLocation),
        fullscreenDialog: true,
      ),
    );
    if (result != null && mounted) {
      final addr = result['address'] as String?;
      final picked = result['location'] as LatLng;
      _mapDragDebounce?.cancel();
      setState(() {
        _selectedSavedLocId = null;
        _dropLocation = picked;
        if (addr != null && addr.isNotEmpty) _dropAddrCtrl.text = addr;
        _dropSuggestions = [];
        _showMapSearchResults = false;
        _isMapDragging = false;
      });
      _moveMapTo(picked);
      _userPickedStoreManually = false;
      _updateSuggestedStoresForDrop(_dropAddrCtrl.text, _dropLocation);
      _recalcDistance();
    }
  }

  Future<void> _reverseGeocodeDropPoint(LatLng point) async {
    final seq = ++_geocodeSeq;
    try {
      final places =
          await placemarkFromCoordinates(point.latitude, point.longitude)
              .timeout(const Duration(seconds: 6));
      if (!mounted || seq != _geocodeSeq) return;
      if (places.isNotEmpty) {
        final p = places.first;
        final parts = [p.name, p.subLocality, p.locality]
            .where((s) => s != null && s.isNotEmpty)
            .map((s) => s!)
            .toList();
        final addr = parts.isEmpty ? null : parts.join(', ');
        if (addr != null) {
          setState(() {
            _dropAddrCtrl.text = addr;
          });
        }
      }
    } catch (_) {}

    if (mounted && seq == _geocodeSeq) {
      _userPickedStoreManually = false;
      _updateSuggestedStoresForDrop(_dropAddrCtrl.text, point);
      _recalcDistance();
    }
  }

  void _onPreviewMapTap(TapPosition _, LatLng point) {
    _mapDragDebounce?.cancel();
    setState(() {
      _selectedSavedLocId = null;
      _dropLocation = point;
      _dropSuggestions = [];
      _showMapSearchResults = false;
      _isMapDragging = false;
    });
    _mapSearchFocus.unfocus();
    _moveMapTo(point);
    _reverseGeocodeDropPoint(point);
  }

  void _onMapPositionChanged(MapPosition position, bool hasGesture) {
    if (!hasGesture) return;
    final center = position.center;
    if (center == null) return;

    setState(() {
      _selectedSavedLocId = null;
      _dropLocation = center;
      _isMapDragging = true;
      _showMapSearchResults = false;
    });

    _mapDragDebounce?.cancel();
    _mapDragDebounce = Timer(const Duration(milliseconds: 500), () {
      if (!mounted) return;
      setState(() => _isMapDragging = false);
      _reverseGeocodeDropPoint(center);
    });
  }

  void _onMapSearchChanged(String query) {
    _mapSearchDebounce?.cancel();
    final q = query.trim();
    if (q.length < 2) {
      setState(() {
        _mapSearchResults = [];
        _searchingMap = false;
        _showMapSearchResults = false;
      });
      return;
    }

    setState(() {
      _searchingMap = true;
      _showMapSearchResults = true;
    });

    _mapSearchDebounce = Timer(const Duration(milliseconds: 280), () async {
      try {
        final results = await LocationSearchService.search(
          q,
          userLocation: _dropLocation ?? _defaultCenter,
        );
        if (!mounted) return;
        setState(() {
          _mapSearchResults = results;
          _searchingMap = false;
        });
      } catch (_) {
        if (mounted) setState(() => _searchingMap = false);
      }
    });
  }

  void _selectMapSearchResult(LocationSearchResult s) {
    final coords = s.toLatLng();
    _mapDragDebounce?.cancel();
    setState(() {
      _selectedSavedLocId = null;
      _dropLocation = coords;
      _dropAddrCtrl.text = s.fullAddress;
      _mapSearchCtrl.text = s.title;
      _dropSuggestions = [];
      _mapSearchResults = [];
      _showMapSearchResults = false;
      _searchingMap = false;
      _isMapDragging = false;
    });
    _mapSearchFocus.unfocus();
    _moveMapTo(coords);
    _userPickedStoreManually = false;
    _updateSuggestedStoresForDrop(s.fullAddress, coords);
    _recalcDistance();
  }

  void _selectSavedLocation(Map<String, dynamic> loc) {
    final lat = (loc['lat'] as num?)?.toDouble();
    final lng = (loc['lng'] as num?)?.toDouble();
    final fullParts = <String>[
      if ((loc['flat'] as String?)?.isNotEmpty == true) loc['flat'] as String,
      if ((loc['area'] as String?)?.isNotEmpty == true) loc['area'] as String,
      if ((loc['address'] as String?)?.isNotEmpty == true)
        loc['address'] as String,
    ];
    final combined = fullParts.isNotEmpty
        ? fullParts.join(', ')
        : (loc['label'] as String? ?? '');

    _mapDragDebounce?.cancel();
    setState(() {
      _selectedSavedLocId = loc['id']?.toString();
      _dropAddrCtrl.text = combined;
      _dropSuggestions = [];
      _searchingDrop = false;
      _showMapSearchResults = false;
      _isMapDragging = false;
      if (lat != null && lng != null) {
        _dropLocation = LatLng(lat, lng);
      } else {
        _dropLocation = null;
      }
    });
    _dropFocus.unfocus();

    _userPickedStoreManually = false;
    if (_dropLocation != null) {
      _moveMapTo(_dropLocation!);
      _updateSuggestedStoresForDrop(_dropAddrCtrl.text, _dropLocation);
      _recalcDistance();
    } else if (combined.isNotEmpty) {
      LocationSearchService.geocodeAddress(combined).then((coords) {
        if (coords != null && mounted) {
          setState(() => _dropLocation = coords);
          _moveMapTo(coords);
          _updateSuggestedStoresForDrop(_dropAddrCtrl.text, coords);
          _recalcDistance();
        }
      });
    }
  }

  Future<void> _saveDeliveryLocation() async {
    final typed = _dropAddrCtrl.text.trim();
    if (typed.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Please enter or select a delivery address first.'),
          duration: Duration(seconds: 2),
        ),
      );
      return;
    }

    final nameCtrl = TextEditingController(text: 'Home');
    String selectedType = 'Home';
    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) => AlertDialog(
          backgroundColor: Colors.white,
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          title: const Text(
            'Save Delivery Address',
            style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
          ),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Choose a label:',
                  style: TextStyle(fontSize: 12, color: AppColors.gray),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: ['Home', 'Work', 'Other'].map((t) {
                    final sel = selectedType == t;
                    return GestureDetector(
                      onTap: () => setDlg(() {
                        selectedType = t;
                        nameCtrl.text = t == 'Other' ? '' : t;
                      }),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 14, vertical: 7),
                        decoration: BoxDecoration(
                          color: sel
                              ? const Color(0xFF2563EB)
                              : const Color(0xFFF1F5F9),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(
                            color: sel
                                ? const Color(0xFF2563EB)
                                : const Color(0xFFCBD5E1),
                          ),
                        ),
                        child: Text(
                          t,
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: sel ? Colors.white : const Color(0xFF334155),
                          ),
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
                    hintText: selectedType == 'Other'
                        ? 'e.g. Mom\'s place'
                        : 'e.g. $selectedType',
                    prefixIcon: const Icon(Icons.label_outline),
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel'),
            ),
            ElevatedButton(
              onPressed: () => Navigator.pop(ctx, true),
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF2563EB),
                foregroundColor: Colors.white,
                elevation: 0,
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10)),
              ),
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );

    if (saved != true || !mounted) return;
    final label =
        nameCtrl.text.trim().isEmpty ? selectedType : nameCtrl.text.trim();
    final newId = DateTime.now().millisecondsSinceEpoch.toString();
    await StorageService.addSavedLocation({
      'id': newId,
      'label': label,
      'address': typed,
      'flat': '',
      'area': _extractAreaName(typed),
      'lat': _dropLocation?.latitude,
      'lng': _dropLocation?.longitude,
    });
    _loadSavedLocations();
    setState(() => _selectedSavedLocId = newId);
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('\u201c$label\u201d saved!'),
          duration: const Duration(seconds: 2),
        ),
      );
    }
  }

  void _showManageSavedLocationsSheet() {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.white,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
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
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                    color: Color(0xFF0F172A),
                  ),
                ),
                const SizedBox(height: 12),
                if (_savedLocations.isEmpty)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 20),
                    child: Center(
                      child: Text(
                        'No saved locations yet.',
                        style: TextStyle(color: Color(0xFF94A3B8)),
                      ),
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
                              color: const Color(0xFFF1F5F9),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Icon(
                              _iconForLabel(loc['label'] as String? ?? ''),
                              size: 18,
                              color: const Color(0xFF2563EB),
                            ),
                          ),
                          title: Text(
                            loc['label'] as String? ?? 'Saved',
                            style: const TextStyle(
                                fontSize: 13.5, fontWeight: FontWeight.w700),
                          ),
                          subtitle: Text(
                            loc['address'] as String? ?? '',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                                fontSize: 11.5, color: Color(0xFF64748B)),
                          ),
                          trailing: IconButton(
                            icon: const Icon(Icons.delete_outline_rounded,
                                size: 18, color: Color(0xFFDC2626)),
                            onPressed: () async {
                              await StorageService.deleteSavedLocation(
                                  loc['id'] as String);
                              _loadSavedLocations();
                              if (_selectedSavedLocId ==
                                  loc['id']?.toString()) {
                                _selectedSavedLocId = null;
                              }
                              setSheetState(() {});
                              setState(() {});
                            },
                          ),
                          onTap: () {
                            Navigator.pop(ctx);
                            _selectSavedLocation(loc);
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

  // ─── Store fetching & searching ───────────────────────────────────────────
  void _updateSuggestedStoresForDrop(String dropAddr, LatLng? dropLoc) async {
    final area = _extractAreaName(dropAddr);
    if (dropLoc == null) {
      if (dropAddr.trim().length >= 3) {
        try {
          final geocoded =
              await LocationSearchService.geocodeAddress(dropAddr.trim());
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
            _suggestedStores = [];
            _selectedStoreName = null;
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
          _suggestedStores = [];
          _selectedStoreName = null;
        }
      });
    }

    final storeFuture = _isShopping
        ? LocationSearchService.searchNearbyShoppingStores(
            dropLoc,
            radiusKm: 10.0,
            areaFallback: area,
          )
        : LocationSearchService.searchNearbyGroceryStores(
            dropLoc,
            radiusKm: 10.0,
            areaFallback: area,
          );

    storeFuture.then((realStores) {
      if (!mounted || seq != _storeFetchSeq) return;
      setState(() {
        _loadingNearbyStores = false;
        _suggestedStores = realStores.where((s) {
          final d =
              ((s['distanceKm'] ?? s['straightKm'] ?? 0.0) as num).toDouble();
          final st = ((s['straightKm'] ?? 0.0) as num).toDouble();
          if (d > 10.0 || st > 10.0) return false;
          if (_isShopping) {
            return LocationSearchService.isNonGroceryShoppingStore(
              s['name'] as String? ?? '',
              s['shopType'] as String? ?? '',
              s['amenity'] as String? ?? '',
            );
          }
          return s['hasAllItems'] == true ||
              LocationSearchService.isAllItemsStore(
                s['name'] as String? ?? '',
                s['shopType'] as String? ?? '',
                s['amenity'] as String? ?? '',
              );
        }).toList();
        if (!_userPickedStoreManually &&
            _selectedStoreName == null &&
            _suggestedStores.isNotEmpty) {
          _selectStore(_suggestedStores.first, isManual: false);
        }
      });
    }).catchError((_) {
      if (mounted && seq == _storeFetchSeq) {
        setState(() => _loadingNearbyStores = false);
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

    if (q.startsWith('http://') ||
        q.startsWith('https://') ||
        q.contains('maps.app.goo.gl') ||
        q.contains('google.com/maps') ||
        q.contains('goo.gl/maps')) {
      setState(() => _searchingStoresByName = true);
      LocationSearchService.resolveGoogleMapsUrl(q, userLocation: _dropLocation)
          .then((resolved) {
        if (!mounted) return;
        setState(() => _searchingStoresByName = false);
        if (resolved != null) {
          final resNorm = (resolved['name'] as String)
              .toLowerCase()
              .replaceAll(RegExp(r'[^a-z0-9]'), '');
          if (!_suggestedStores.any((s) =>
              (s['name'] as String)
                  .toLowerCase()
                  .replaceAll(RegExp(r'[^a-z0-9]'), '') ==
              resNorm)) {
            _suggestedStores.insert(0, resolved);
          }
          _selectStore(resolved);
        }
      });
      return;
    }

    final inMem = _suggestedStores.where((s) {
      final name = (s['name'] as String? ?? '').toLowerCase();
      final addr = (s['address'] as String? ?? '').toLowerCase();
      final qLower = q.toLowerCase();
      return name.contains(qLower) || addr.contains(qLower);
    }).toList();

    setState(() {
      _storeSearchResults = inMem;
      _searchingStoresByName = true;
    });

    final center = _dropLocation ?? LocationSearchService.defaultPuneCenter;
    _storeSearchDebounce = Timer(const Duration(milliseconds: 220), () async {
      final area = _extractAreaName(_dropAddrCtrl.text);
      final matches = await LocationSearchService.searchStoresByName(
        q,
        center,
        radiusKm: 10.0,
        areaFallback: area,
        isShopping: _isShopping,
      );
      if (!mounted) return;
      if (_storeSearchCtrl.text.trim() != q) return;

      final merged = <Map<String, dynamic>>[...inMem];
      for (final m in matches) {
        final d =
            ((m['distanceKm'] ?? m['straightKm'] ?? 0.0) as num).toDouble();
        final st = ((m['straightKm'] ?? 0.0) as num).toDouble();
        if (d > 10.0 || st > 10.0) continue;
        if (!merged.any((ex) =>
            (ex['name'] as String).toLowerCase() ==
            (m['name'] as String).toLowerCase())) {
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

  Future<void> _pickStoreFromMap() async {
    final result = await Navigator.push<Map<String, dynamic>>(
      context,
      MaterialPageRoute(
        builder: (_) => MapLocationPicker(
          initialLocation: _pickupLocation ?? _dropLocation,
        ),
        fullscreenDialog: true,
      ),
    );
    if (result != null && mounted) {
      final picked = result['location'] as LatLng?;
      final addr = (result['address'] as String?)?.trim() ?? '';
      if (picked == null) return;

      String storeName = addr.split(',').first.trim();
      if (storeName.isEmpty) {
        storeName = _isShopping ? 'Selected Shop' : 'Selected Grocery Store';
      }

      double distKm = 1.5;
      if (_dropLocation != null) {
        final m = Geolocator.distanceBetween(
          picked.latitude,
          picked.longitude,
          _dropLocation!.latitude,
          _dropLocation!.longitude,
        );
        distKm = double.parse(
            ((m / 1000.0) * 1.25).clamp(0.2, 10.0).toStringAsFixed(1));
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
        final fullPickedAddr = addr.isNotEmpty &&
                !addr.toLowerCase().startsWith(storeName.toLowerCase())
            ? '$storeName, $addr'
            : (addr.isNotEmpty ? addr : storeName);
        _pickupAddrText = fullPickedAddr;
        _selectedStoreName = storeName;
        _calculatedDistanceKm = distKm;
        _suggestedStores.removeWhere((s) => s['name'] == storeName);
        _suggestedStores.insert(0, customStore);
        _isStoreDropdownOpen = false;
      });
      _recalcDistance();
    }
  }

  void _selectStore(Map<String, dynamic> store, {bool isManual = true}) {
    final dist = (store['distanceKm'] as num).toDouble().clamp(0.1, 10.0);
    final double? storeLat = (store['lat'] as num?)?.toDouble();
    final double? storeLng = (store['lng'] as num?)?.toDouble();
    final addr = (store['address'] as String?)?.trim() ?? '';
    final name = (store['name'] as String?)?.trim() ??
        (_isShopping ? 'Shop' : 'Grocery Store');
    final fullStoreAddr =
        addr.isNotEmpty && !addr.toLowerCase().startsWith(name.toLowerCase())
            ? '$name, $addr'
            : (addr.isNotEmpty ? addr : name);

    setState(() {
      _userPickedStoreManually = isManual;
      _selectedStoreName = name;
      _calculatedDistanceKm = dist;
      _pickupAddrText = fullStoreAddr;
      if (storeLat != null &&
          storeLng != null &&
          storeLat != 0.0 &&
          storeLng != 0.0) {
        _pickupLocation = LatLng(storeLat, storeLng);
      } else {
        _pickupLocation = null;
        LocationSearchService.geocodeAddress(fullStoreAddr).then((loc) {
          if (loc != null && mounted && _selectedStoreName == name) {
            setState(() => _pickupLocation = loc);
            _recalcDistance();
          }
        });
      }
      _isStoreDropdownOpen = false;
      _storeSearchCtrl.clear();
      _storeSearchResults = [];
      _searchingStoresByName = false;
    });
    _storeSearchFocus.unfocus();
    if (_dropLocation != null && _pickupLocation != null) {
      _recalcDistance();
    }
  }

  Future<void> _setCustomStore(String storeName) async {
    final trimmed = storeName.trim();
    if (trimmed.isEmpty) return;

    final center = _dropLocation;
    if (center != null) {
      final matches = await LocationSearchService.searchStoresByName(
        trimmed,
        center,
        radiusKm: 10.0,
        areaFallback: _extractAreaName(_dropAddrCtrl.text),
      );
      if (mounted && matches.isNotEmpty) {
        final best = matches.first;
        final bestNorm = (best['name'] as String)
            .toLowerCase()
            .replaceAll(RegExp(r'[^a-z0-9]'), '');
        if (!_suggestedStores.any((s) =>
            (s['name'] as String)
                .toLowerCase()
                .replaceAll(RegExp(r'[^a-z0-9]'), '') ==
            bestNorm)) {
          _suggestedStores.insert(0, best);
        }
        _selectStore(best);
        return;
      }
    }

    if (!mounted) return;
    LatLng? customLoc;
    double customDist = 2.0;
    if (center != null) {
      try {
        final queryWithArea =
            '$trimmed, ${_extractAreaName(_dropAddrCtrl.text)}';
        final geocoded =
            await LocationSearchService.geocodeAddress(queryWithArea);
        if (geocoded != null) {
          final distFromDrop =
              const Distance().as(LengthUnit.Kilometer, center, geocoded);
          if (distFromDrop <= 10.0) {
            customLoc = geocoded;
            customDist = distFromDrop.clamp(0.1, 10.0);
          }
        }
      } catch (_) {}
    }

    setState(() {
      _userPickedStoreManually = true;
      _selectedStoreName = trimmed;
      _calculatedDistanceKm = customDist.clamp(0.1, 10.0);
      _pickupAddrText = trimmed;
      _pickupLocation = customLoc;
      _isStoreDropdownOpen = false;
    });
  }

  Future<void> _recalcDistance() async {
    if (_pickupLocation == null || _dropLocation == null) return;
    final meters = const Distance().distance(_pickupLocation!, _dropLocation!);
    final immediateKm = double.parse(
        ((meters / 1000.0) * 1.25).clamp(0.1, 10.0).toStringAsFixed(1));
    if (mounted) setState(() => _calculatedDistanceKm = immediateKm);

    try {
      final roadKmRaw = await LocationService.calculateRoadDistance(
        _pickupLocation!,
        _dropLocation!,
      );
      final roadKm =
          double.parse(roadKmRaw.clamp(0.1, 10.0).toStringAsFixed(1));
      if (mounted) {
        setState(() => _calculatedDistanceKm = roadKm);
      }
    } catch (_) {}
  }

  Future<void> _onNext() async {
    final dropText = _dropAddrCtrl.text.trim();
    if (dropText.isEmpty && _dropLocation == null) {
      _dropFocus.requestFocus();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: const Text('Please enter or select your delivery address.'),
          backgroundColor: AppColors.danger,
          behavior: SnackBarBehavior.floating,
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        ),
      );
      return;
    }

    if ((_selectedStoreName == null || _selectedStoreName!.trim().isEmpty) &&
        _storeSearchCtrl.text.trim().isNotEmpty) {
      await _setCustomStore(_storeSearchCtrl.text.trim());
      if (!mounted) return;
    }

    if ((_selectedStoreName == null || _selectedStoreName!.trim().isEmpty) &&
        _pickupLocation == null &&
        _pickupAddrText.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(_isShopping
              ? 'Please select or enter a shop/store address.'
              : 'Please select a store from the list or pick on map.'),
          backgroundColor: AppColors.danger,
          behavior: SnackBarBehavior.floating,
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        ),
      );
      return;
    }

    setState(() => _nextLoading = true);

    try {
      if (_dropLocation == null && dropText.isNotEmpty) {
        _dropLocation = await LocationSearchService.geocodeAddress(dropText);
        if (_dropLocation == null) {
          final matches = await LocationSearchService.search(dropText);
          if (matches.isNotEmpty) {
            _dropLocation = matches.first.toLatLng();
          }
        }
      }

      if (!mounted) return;
      if (_dropLocation == null) {
        if (!mounted) return;
      setState(() => _nextLoading = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: const Text(
                'Please select a delivery suggestion, tap GPS, or pick on map.'),
            backgroundColor: AppColors.danger,
            behavior: SnackBarBehavior.floating,
            shape:
                RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
          ),
        );
        return;
      }

      if (_pickupLocation == null && _pickupAddrText.isNotEmpty) {
        _pickupLocation =
            await LocationSearchService.geocodeAddress(_pickupAddrText);
        if (_pickupLocation == null) {
          final area = _extractAreaName(dropText);
          if (area.isNotEmpty) {
            _pickupLocation = await LocationSearchService.geocodeAddress(
                '$_pickupAddrText, $area');
          }
        }
      }
      _pickupLocation ??= LatLng(
        _dropLocation!.latitude + 0.006,
        _dropLocation!.longitude + 0.006,
      );

      final meters =
          const Distance().distance(_pickupLocation!, _dropLocation!);
      if (meters < 50) {
        if (!mounted) return;
        if (!mounted) return;
      setState(() => _nextLoading = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(_isShopping
                ? 'Shop address and delivery address cannot be the same location.'
                : 'Store address and delivery address cannot be the same location.'),
            backgroundColor: AppColors.danger,
          ),
        );
        return;
      }

      final distKm =
          (_calculatedDistanceKm ?? ((meters / 1000.0) * 1.25)).clamp(0.1, 10.0);

      if (!mounted) return;
      setState(() => _nextLoading = false);

      final effectiveDropAddr = dropText.isNotEmpty
          ? dropText
          : '${_dropLocation!.latitude.toStringAsFixed(4)}, ${_dropLocation!.longitude.toStringAsFixed(4)}';
      final effectiveStoreName = _selectedStoreName?.trim().isNotEmpty == true
          ? _selectedStoreName!.trim()
          : (_isShopping ? 'Local Shop' : 'Grocery Store');
      final effectivePickupAddr = _pickupAddrText.isNotEmpty
          ? _pickupAddrText
          : effectiveStoreName;

      // Push Step 2 (Select Items)
      await Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => GroceryItemPickerScreen(
            initialSelected: _selectedItems,
            isShopping: _isShopping,
            stepLabel: 'Step 2 of 4',
            onSaveAndContinue: (pickerCtx, selectedList) async {
              _selectedItems = selectedList;
              final updated =
                  await Navigator.of(pickerCtx).push<List<SelectedGroceryItem>>(
                MaterialPageRoute(
                  builder: (_) => GroceryShoppingConfirmItemsScreen(
                    category: widget.category,
                    dropAddress: effectiveDropAddr,
                    dropLocation: _dropLocation!,
                    storeName: effectiveStoreName,
                    pickupAddress: effectivePickupAddr,
                    pickupLocation: _pickupLocation!,
                    distanceKm: double.parse(distKm.toStringAsFixed(1)),
                    initialItems: selectedList,
                    initialTitle: widget.initialTitle,
                  ),
                ),
              );
              return updated;
            },
          ),
        ),
      );
    } catch (_) {
      if (mounted) {
        if (!mounted) return;
      setState(() => _nextLoading = false);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Could not verify route locations. Please try again.'),
            backgroundColor: AppColors.danger,
          ),
        );
      }
    }
  }

  Widget _buildSavedLocationsDropdown() {
    Map<String, dynamic>? selectedLoc;
    if (_selectedSavedLocId != null) {
      try {
        selectedLoc = _savedLocations.firstWhere(
          (l) => l['id']?.toString() == _selectedSavedLocId,
        );
      } catch (_) {}
    }

    final hasSaved = _savedLocations.isNotEmpty;

    return Theme(
      data: Theme.of(context).copyWith(
        popupMenuTheme: PopupMenuThemeData(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
            side: const BorderSide(color: Color(0xFFE2E8F0)),
          ),
          color: Colors.white,
          elevation: 4,
        ),
      ),
      child: PopupMenuButton<String>(
        tooltip: 'Select Saved Location',
        offset: const Offset(0, 48),
        onSelected: (val) async {
          if (val == '__save_new__') {
            await _saveDeliveryLocation();
          } else if (val == '__manage__') {
            _showManageSavedLocationsSheet();
          } else {
            try {
              final loc = _savedLocations
                  .firstWhere((l) => l['id']?.toString() == val);
              _selectSavedLocation(loc);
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
                  Icon(Icons.bookmark_rounded,
                      size: 15, color: Color(0xFF2563EB)),
                  SizedBox(width: 8),
                  Text(
                    'SAVED LOCATIONS',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: Color(0xFF475569),
                      letterSpacing: 0.4,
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
                child: Text(
                  'No saved locations yet.',
                  style: TextStyle(fontSize: 12, color: Color(0xFF94A3B8)),
                ),
              ),
            );
          } else {
            for (final loc in _savedLocations) {
              final id = loc['id']?.toString() ?? '';
              final label = loc['label'] as String? ?? 'Saved';
              final addr = loc['address'] as String? ?? '';
              final isSelected =
                  selectedLoc != null && selectedLoc['id']?.toString() == id;
              items.add(
                PopupMenuItem<String>(
                  value: id,
                  height: 48,
                  child: Row(
                    children: [
                      Icon(_iconForLabel(label),
                          size: 17, color: const Color(0xFF2563EB)),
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
                                fontWeight: isSelected
                                    ? FontWeight.w700
                                    : FontWeight.w600,
                              ),
                            ),
                            if (addr.isNotEmpty)
                              Text(
                                addr,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                    fontSize: 11, color: Color(0xFF64748B)),
                              ),
                          ],
                        ),
                      ),
                      if (isSelected)
                        const Icon(Icons.check_circle_rounded,
                            size: 18, color: Color(0xFF16A34A)),
                    ],
                  ),
                ),
              );
            }
          }
          items.add(const PopupMenuDivider(height: 1));
          items.add(
            const PopupMenuItem<String>(
              value: '__save_new__',
              height: 42,
              child: Row(
                children: [
                  Icon(Icons.add_location_alt_outlined,
                      size: 16, color: Color(0xFF2563EB)),
                  SizedBox(width: 10),
                  Text(
                    '+ Save current address',
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: Color(0xFF2563EB),
                    ),
                  ),
                ],
              ),
            ),
          );
          if (hasSaved) {
            items.add(
              const PopupMenuItem<String>(
                value: '__manage__',
                height: 40,
                child: Row(
                  children: [
                    Icon(Icons.settings_outlined,
                        size: 15, color: Color(0xFF64748B)),
                    SizedBox(width: 10),
                    Text(
                      'Manage saved locations',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w500,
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
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            color: const Color(0xFFF8FAFC),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: selectedLoc != null
                  ? const Color(0xFF2563EB)
                  : const Color(0xFFCBD5E1),
            ),
          ),
          child: Row(
            children: [
              Icon(
                selectedLoc != null
                    ? _iconForLabel(selectedLoc['label'] as String? ?? 'Other')
                    : Icons.bookmark_outline_rounded,
                size: 18,
                color: selectedLoc != null
                    ? const Color(0xFF2563EB)
                    : const Color(0xFF64748B),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  selectedLoc != null
                      ? '${selectedLoc['label']}: ${selectedLoc['address'] ?? ''}'
                      : (hasSaved
                          ? 'Choose saved address (Home, Work, Other)'
                          : 'Saved locations (tap to save)'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight:
                        selectedLoc != null ? FontWeight.w600 : FontWeight.w500,
                    color: selectedLoc != null
                        ? const Color(0xFF0F172A)
                        : const Color(0xFF64748B),
                  ),
                ),
              ),
              if (selectedLoc != null)
                GestureDetector(
                  onTap: () => setState(() => _selectedSavedLocId = null),
                  child: const Padding(
                    padding: EdgeInsets.only(right: 4),
                    child: Icon(Icons.close_rounded,
                        size: 16, color: Color(0xFF64748B)),
                  ),
                ),
              const Icon(Icons.keyboard_arrow_down_rounded,
                  size: 20, color: Color(0xFF64748B)),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final hasSelectedStore =
        _selectedStoreName != null && _selectedStoreName!.trim().isNotEmpty;

    final currentStore = _suggestedStores.firstWhere(
      (s) => s['name'] == _selectedStoreName,
      orElse: () => {
        'name': hasSelectedStore
            ? _selectedStoreName!
            : (_dropLocation == null
                ? 'Set Delivery Address first'
                : (_loadingNearbyStores
                    ? 'Finding stores within 10 km...'
                    : 'Search or Pick a Store')),
        'tag': _isShopping ? 'Shop' : 'Supermarket',
        'distanceKm': _calculatedDistanceKm ?? 0.0,
        'address': hasSelectedStore
            ? (_pickupAddrText.isNotEmpty ? _pickupAddrText : 'Selected Store')
            : (_dropLocation == null
                ? 'Nearby stores load automatically once you set Delivery Address'
                : (_loadingNearbyStores
                    ? 'Fetching stores near your location'
                    : 'Tap search to enter shop name or pick on map')),
        'icon': Icons.storefront_rounded,
      },
    );

    final dist =
        (_calculatedDistanceKm ?? (currentStore['distanceKm'] as num).toDouble())
            .clamp(0.1, 10.0);
    final isSearchingQuery = _storeSearchCtrl.text.trim().isNotEmpty;
    var displayedStores =
        (isSearchingQuery ? _storeSearchResults : _suggestedStores).where((s) {
      final d = ((s['distanceKm'] ?? s['straightKm'] ?? 0.0) as num).toDouble();
      final st = ((s['straightKm'] ?? 0.0) as num).toDouble();
      if (d > 10.0 || st > 10.0) return false;
      if (_isShopping) return true;
      return s['hasAllItems'] == true ||
          LocationSearchService.isAllItemsStore(
            s['name'] as String? ?? '',
            s['shopType'] as String? ?? '',
            s['amenity'] as String? ?? '',
          );
    }).toList();

    final seenNames = <String>{};
    displayedStores = displayedStores.where((s) {
      final norm = (s['name'] as String)
          .toLowerCase()
          .replaceAll(RegExp(r'[^a-z0-9]'), '');
      return seenNames.add(norm);
    }).toList();

    final hasDropAddr = _dropAddrCtrl.text.trim().isNotEmpty;

    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      appBar: AppBar(
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.white,
        elevation: 0,
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(1),
          child: Container(height: 1, color: const Color(0xFFE2E8F0)),
        ),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_rounded, color: Color(0xFF0F172A)),
          onPressed: () => Navigator.of(context).pop(),
        ),
        title: const Text(
          'Enter Location',
          style: TextStyle(
            fontSize: 17.5,
            fontWeight: FontWeight.w700,
            color: Color(0xFF0F172A),
          ),
        ),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 14),
            child: Center(
              child: Text(
                'Step 1 of 4',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: Colors.grey.shade600,
                ),
              ),
            ),
          ),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _buildInteractiveMapBox(),
                  const SizedBox(height: 14),

                  // Route Header Card
                  Container(
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: const Color(0xFFE2E8F0)),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 16, vertical: 13),
                          decoration: const BoxDecoration(
                            color: Color(0xFFF8FAFC),
                            borderRadius: BorderRadius.vertical(
                                top: Radius.circular(16)),
                            border: Border(
                                bottom: BorderSide(color: Color(0xFFE2E8F0))),
                          ),
                          child: Row(
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      '${widget.category.icon}  ${widget.category.label} Route',
                                      style: const TextStyle(
                                        fontSize: 15,
                                        fontWeight: FontWeight.w700,
                                        color: Color(0xFF0F172A),
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    const Text(
                                      'Delivery address & store selection',
                                      style: TextStyle(
                                        fontSize: 11.5,
                                        color: Color(0xFF64748B),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              if (_loadingNearbyStores)
                                const SizedBox(
                                  width: 16,
                                  height: 16,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: Color(0xFF16A34A),
                                  ),
                                )
                              else if (hasDropAddr)
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 8, vertical: 3),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFFF0FDF4),
                                    borderRadius: BorderRadius.circular(8),
                                    border: Border.all(
                                        color: const Color(0xFFBBF7D0)),
                                  ),
                                  child: Text(
                                    '${dist.toStringAsFixed(1)} km',
                                    style: const TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w700,
                                      color: Color(0xFF15803D),
                                    ),
                                  ),
                                )
                              else
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 8, vertical: 3),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFFEFF6FF),
                                    borderRadius: BorderRadius.circular(8),
                                    border: Border.all(
                                        color: const Color(0xFFBFDBFE)),
                                  ),
                                  child: const Text(
                                    '10 km Radius',
                                    style: TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w700,
                                      color: Color(0xFF2563EB),
                                    ),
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
                              // DELIVERY ADDRESS (DROP)
                              Row(
                                children: [
                                  const Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          'Delivery Address',
                                          style: TextStyle(
                                            fontSize: 14,
                                            fontWeight: FontWeight.w700,
                                            color: Color(0xFF0F172A),
                                          ),
                                        ),
                                        Text(
                                          'DELIVER TO HOME (DROP)',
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
                                  TextButton.icon(
                                    onPressed: _saveDeliveryLocation,
                                    icon: const Icon(
                                        Icons.bookmark_add_outlined,
                                        size: 15),
                                    label: const Text(
                                      'Save',
                                      style: TextStyle(
                                          fontSize: 12,
                                          fontWeight: FontWeight.w600),
                                    ),
                                    style: TextButton.styleFrom(
                                      foregroundColor: const Color(0xFF2563EB),
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 8, vertical: 4),
                                      minimumSize: Size.zero,
                                      tapTargetSize:
                                          MaterialTapTargetSize.shrinkWrap,
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 8),

                              Container(
                                padding: const EdgeInsets.all(12),
                                decoration: BoxDecoration(
                                  color: const Color(0xFFF8FAFC),
                                  borderRadius: BorderRadius.circular(12),
                                  border: Border.all(
                                      color: const Color(0xFFFECACA)),
                                ),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    _buildSavedLocationsDropdown(),
                                    const SizedBox(height: 10),
                                    TextFormField(
                                      controller: _dropAddrCtrl,
                                      focusNode: _dropFocus,
                                      onChanged: _onDropAddrChanged,
                                      style: const TextStyle(
                                        fontSize: 13,
                                        fontWeight: FontWeight.w600,
                                        color: Color(0xFF0F172A),
                                      ),
                                      decoration: InputDecoration(
                                        isDense: true,
                                        filled: true,
                                        fillColor: Colors.white,
                                        labelText: 'Delivery Address *',
                                        labelStyle: const TextStyle(
                                            fontSize: 12,
                                            color: Color(0xFF64748B)),
                                        hintText:
                                            'House / Flat no, Building, Street, Area',
                                        hintStyle: const TextStyle(
                                            fontSize: 12,
                                            color: Color(0xFF94A3B8)),
                                        suffixIcon: Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            if (_gettingDropGps)
                                              const Padding(
                                                padding: EdgeInsets.all(12),
                                                child: SizedBox(
                                                  width: 16,
                                                  height: 16,
                                                  child:
                                                      CircularProgressIndicator(
                                                          strokeWidth: 2),
                                                ),
                                              )
                                            else
                                              IconButton(
                                                icon: const Icon(
                                                  Icons.my_location,
                                                  size: 19,
                                                  color: AppColors.danger,
                                                ),
                                                tooltip: 'Use GPS',
                                                onPressed: _getGpsForDrop,
                                              ),
                                            IconButton(
                                              icon: const Icon(
                                                Icons.map_outlined,
                                                size: 19,
                                                color: AppColors.danger,
                                              ),
                                              tooltip: 'Pick on map',
                                              onPressed: _pickMapForDrop,
                                            ),
                                          ],
                                        ),
                                        suffixIconConstraints:
                                            const BoxConstraints(maxHeight: 44),
                                        border: OutlineInputBorder(
                                          borderRadius:
                                              BorderRadius.circular(10),
                                          borderSide: const BorderSide(
                                              color: Color(0xFFCBD5E1)),
                                        ),
                                        enabledBorder: OutlineInputBorder(
                                          borderRadius:
                                              BorderRadius.circular(10),
                                          borderSide: const BorderSide(
                                              color: Color(0xFFCBD5E1)),
                                        ),
                                        focusedBorder: OutlineInputBorder(
                                          borderRadius:
                                              BorderRadius.circular(10),
                                          borderSide: const BorderSide(
                                              color: AppColors.danger,
                                              width: 1.4),
                                        ),
                                        contentPadding:
                                            const EdgeInsets.symmetric(
                                                horizontal: 12, vertical: 12),
                                      ),
                                    ),
                                    LocationSuggestionsDropdown(
                                      suggestions: _dropSuggestions,
                                      isLoading: _searchingDrop,
                                      accentColor: AppColors.danger,
                                      onSelect: _selectDropSuggestion,
                                      onDismiss: () => setState(
                                          () => _dropSuggestions = []),
                                    ),
                                  ],
                                ),
                              ),

                              // TRANSIT BAR
                              Padding(
                                padding:
                                    const EdgeInsets.symmetric(vertical: 12),
                                child: Container(
                                  width: double.infinity,
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 12, vertical: 9),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFFEFF6FF),
                                    borderRadius: BorderRadius.circular(10),
                                    border: Border.all(
                                        color: const Color(0xFFBFDBFE)),
                                  ),
                                  child: Row(
                                    children: [
                                      const Text('🛵',
                                          style: TextStyle(fontSize: 14)),
                                      const SizedBox(width: 8),
                                      Expanded(
                                        child: Text(
                                          hasDropAddr
                                              ? '${dist.toStringAsFixed(1)} km bike transit • ~${(dist * 5 + 3).round()} mins'
                                              : 'Enter delivery address above to show nearby stores',
                                          style: TextStyle(
                                            fontSize: 11.5,
                                            fontWeight: FontWeight.w700,
                                            color: hasDropAddr
                                                ? const Color(0xFF1D4ED8)
                                                : const Color(0xFF64748B),
                                          ),
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),

                              // STORE / SHOP ADDRESS (PICKUP)
                              Row(
                                children: [
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          _isShopping
                                              ? 'Shop / Store Address'
                                              : 'Store Address',
                                          style: const TextStyle(
                                            fontSize: 14,
                                            fontWeight: FontWeight.w700,
                                            color: Color(0xFF0F172A),
                                          ),
                                        ),
                                        const Text(
                                          'BUY FROM STORE (PICKUP)',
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
                                    TextButton.icon(
                                      onPressed: () => setState(
                                          () => _isStoreDropdownOpen = true),
                                      style: TextButton.styleFrom(
                                        backgroundColor:
                                            const Color(0xFFEFF6FF),
                                        foregroundColor:
                                            const Color(0xFF1D4ED8),
                                        padding: const EdgeInsets.symmetric(
                                            horizontal: 12, vertical: 7),
                                        minimumSize: Size.zero,
                                        tapTargetSize:
                                            MaterialTapTargetSize.shrinkWrap,
                                        shape: RoundedRectangleBorder(
                                          borderRadius:
                                              BorderRadius.circular(20),
                                          side: const BorderSide(
                                              color: Color(0xFF93C5FD)),
                                        ),
                                      ),
                                      icon: const Icon(
                                        Icons.swap_horiz_rounded,
                                        size: 16,
                                      ),
                                      label: const Text(
                                        'Change Shop',
                                        style: TextStyle(
                                          fontSize: 12.5,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                    )
                                  else if (hasSelectedStore &&
                                      _isStoreDropdownOpen)
                                    TextButton.icon(
                                      onPressed: () {
                                        setState(() {
                                          _isStoreDropdownOpen = false;
                                          _storeSearchCtrl.clear();
                                          _storeSearchResults = [];
                                          _searchingStoresByName = false;
                                        });
                                        _storeSearchFocus.unfocus();
                                      },
                                      style: TextButton.styleFrom(
                                        backgroundColor:
                                            const Color(0xFFF1F5F9),
                                        foregroundColor:
                                            const Color(0xFF334155),
                                        padding: const EdgeInsets.symmetric(
                                            horizontal: 12, vertical: 7),
                                        minimumSize: Size.zero,
                                        tapTargetSize:
                                            MaterialTapTargetSize.shrinkWrap,
                                        shape: RoundedRectangleBorder(
                                          borderRadius:
                                              BorderRadius.circular(20),
                                          side: const BorderSide(
                                              color: Color(0xFFCBD5E1)),
                                        ),
                                      ),
                                      icon: const Icon(
                                        Icons.check_rounded,
                                        size: 15,
                                      ),
                                      label: const Text(
                                        'Done',
                                        style: TextStyle(
                                          fontSize: 12.5,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                    ),
                                ],
                              ),

                              if (hasSelectedStore && !_isStoreDropdownOpen) ...[
                                Container(
                                  margin: const EdgeInsets.only(top: 6),
                                  padding: const EdgeInsets.all(12),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFFF8FAFC),
                                    borderRadius: BorderRadius.circular(12),
                                    border: Border.all(
                                        color: const Color(0xFFBBF7D0)),
                                  ),
                                  child: InkWell(
                                    onTap: () => setState(
                                        () => _isStoreDropdownOpen = true),
                                    child: Row(
                                      children: [
                                        Container(
                                          padding: const EdgeInsets.all(8),
                                          decoration: BoxDecoration(
                                            color: const Color(0xFFDCFCE7),
                                            borderRadius:
                                                BorderRadius.circular(10),
                                          ),
                                          child: const Icon(
                                            Icons.storefront_rounded,
                                            size: 20,
                                            color: Color(0xFF15803D),
                                          ),
                                        ),
                                        const SizedBox(width: 12),
                                        Expanded(
                                          child: Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            children: [
                                              Text(
                                                currentStore['name'] as String,
                                                style: const TextStyle(
                                                  fontSize: 14,
                                                  fontWeight: FontWeight.w700,
                                                  color: Color(0xFF0F172A),
                                                ),
                                                maxLines: 2,
                                                overflow: TextOverflow.ellipsis,
                                              ),
                                              if ((currentStore['address']
                                                          as String? ??
                                                      '')
                                                  .isNotEmpty) ...[
                                                const SizedBox(height: 2),
                                                Text(
                                                  currentStore['address']
                                                      as String,
                                                  style: const TextStyle(
                                                    fontSize: 11,
                                                    color: Color(0xFF64748B),
                                                  ),
                                                  maxLines: 1,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                ),
                                              ],
                                            ],
                                          ),
                                        ),
                                        const SizedBox(width: 8),
                                        Container(
                                          padding: const EdgeInsets.symmetric(
                                              horizontal: 8, vertical: 3),
                                          decoration: BoxDecoration(
                                            color: const Color(0xFFDCFCE7),
                                            borderRadius:
                                                BorderRadius.circular(8),
                                          ),
                                          child: Text(
                                            '${dist.toStringAsFixed(1)} km',
                                            style: const TextStyle(
                                              fontSize: 11,
                                              fontWeight: FontWeight.w700,
                                              color: Color(0xFF15803D),
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ] else ...[
                                const SizedBox(height: 8),
                                TextField(
                                  controller: _storeSearchCtrl,
                                  focusNode: _storeSearchFocus,
                                  onChanged: _onStoreSearchChanged,
                                  style: const TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w600,
                                    color: Color(0xFF0F172A),
                                  ),
                                  decoration: InputDecoration(
                                    hintText: _isShopping
                                        ? 'Enter shop / mall / store name'
                                        : 'Enter shop name',
                                    hintStyle: const TextStyle(
                                        fontSize: 12, color: Color(0xFF94A3B8)),
                                    prefixIcon: const Icon(Icons.search_rounded,
                                        size: 18, color: Color(0xFF2563EB)),
                                    suffixIcon: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        if (_searchingStoresByName)
                                          const Padding(
                                            padding: EdgeInsets.symmetric(
                                                horizontal: 8),
                                            child: SizedBox(
                                              width: 16,
                                              height: 16,
                                              child: CircularProgressIndicator(
                                                  strokeWidth: 2),
                                            ),
                                          )
                                        else if (_storeSearchCtrl
                                            .text.isNotEmpty)
                                          IconButton(
                                            icon: const Icon(
                                                Icons.clear_rounded,
                                                size: 18,
                                                color: Color(0xFF64748B)),
                                            onPressed: () {
                                              _storeSearchCtrl.clear();
                                              setState(() {
                                                _storeSearchResults = [];
                                                _searchingStoresByName = false;
                                              });
                                            },
                                          ),
                                        IconButton(
                                          icon: const Icon(Icons.map_rounded,
                                              size: 19,
                                              color: Color(0xFF16A34A)),
                                          tooltip: 'Pick on Map',
                                          onPressed: _pickStoreFromMap,
                                        ),
                                      ],
                                    ),
                                    isDense: true,
                                    filled: true,
                                    fillColor: Colors.white,
                                    contentPadding: const EdgeInsets.symmetric(
                                        horizontal: 14, vertical: 12),
                                    border: OutlineInputBorder(
                                      borderRadius: BorderRadius.circular(10),
                                      borderSide: const BorderSide(
                                          color: Color(0xFFCBD5E1)),
                                    ),
                                    enabledBorder: OutlineInputBorder(
                                      borderRadius: BorderRadius.circular(10),
                                      borderSide: const BorderSide(
                                          color: Color(0xFFCBD5E1)),
                                    ),
                                    focusedBorder: OutlineInputBorder(
                                      borderRadius: BorderRadius.circular(10),
                                      borderSide: const BorderSide(
                                          color: Color(0xFF2563EB), width: 1.4),
                                    ),
                                  ),
                                ),

                                if (_storeSearchCtrl.text.trim().isNotEmpty &&
                                    displayedStores.isEmpty &&
                                    !_searchingStoresByName) ...[
                                  const SizedBox(height: 8),
                                  Container(
                                    padding: const EdgeInsets.all(10),
                                    decoration: BoxDecoration(
                                      color: const Color(0xFFF8FAFC),
                                      borderRadius: BorderRadius.circular(10),
                                      border: Border.all(
                                          color: const Color(0xFFCBD5E1)),
                                    ),
                                    child: Row(
                                      children: [
                                        Expanded(
                                          child: Text(
                                            'Use "${_storeSearchCtrl.text.trim()}" as custom shop',
                                            style: const TextStyle(
                                              fontSize: 12.5,
                                              fontWeight: FontWeight.w600,
                                              color: Color(0xFF0F172A),
                                            ),
                                          ),
                                        ),
                                        ElevatedButton(
                                          onPressed: () => _setCustomStore(
                                              _storeSearchCtrl.text.trim()),
                                          style: ElevatedButton.styleFrom(
                                            minimumSize: Size.zero,
                                            padding: const EdgeInsets.symmetric(
                                                horizontal: 12, vertical: 6),
                                            backgroundColor:
                                                const Color(0xFF2563EB),
                                            foregroundColor: Colors.white,
                                            elevation: 0,
                                            shape: RoundedRectangleBorder(
                                                borderRadius:
                                                    BorderRadius.circular(8)),
                                          ),
                                          child: const Text('Select',
                                              style: TextStyle(
                                                  fontSize: 11.5,
                                                  fontWeight: FontWeight.w700)),
                                        ),
                                      ],
                                    ),
                                  ),
                                ] else if (displayedStores.isNotEmpty) ...[
                                  const SizedBox(height: 10),
                                  Text(
                                    'SUGGESTED SHOPS (${displayedStores.length})',
                                    style: const TextStyle(
                                      fontSize: 10.5,
                                      fontWeight: FontWeight.w700,
                                      color: Color(0xFF64748B),
                                    ),
                                  ),
                                  const SizedBox(height: 6),
                                  Container(
                                    constraints:
                                        const BoxConstraints(maxHeight: 220),
                                    child: ListView.builder(
                                      shrinkWrap: true,
                                      physics: const ClampingScrollPhysics(),
                                      itemCount: displayedStores.length,
                                      itemBuilder: (context, index) {
                                        final store = displayedStores[index];
                                        final isSel = _selectedStoreName ==
                                            store['name'];
                                        final sDist =
                                            ((store['distanceKm'] as num)
                                                    .toDouble())
                                                .clamp(0.1, 10.0);
                                        return Container(
                                          margin:
                                              const EdgeInsets.only(bottom: 6),
                                          decoration: BoxDecoration(
                                            color: isSel
                                                ? const Color(0xFFEFF6FF)
                                                : Colors.white,
                                            borderRadius:
                                                BorderRadius.circular(10),
                                            border: Border.all(
                                              color: isSel
                                                  ? const Color(0xFF2563EB)
                                                  : const Color(0xFFE2E8F0),
                                              width: isSel ? 1.4 : 1.0,
                                            ),
                                          ),
                                          child: InkWell(
                                            borderRadius:
                                                BorderRadius.circular(10),
                                            onTap: () {
                                              final stNorm =
                                                  (store['name'] as String)
                                                      .toLowerCase()
                                                      .replaceAll(
                                                          RegExp(r'[^a-z0-9]'),
                                                          '');
                                              if (!_suggestedStores.any((s) =>
                                                  (s['name'] as String)
                                                      .toLowerCase()
                                                      .replaceAll(
                                                          RegExp(r'[^a-z0-9]'),
                                                          '') ==
                                                  stNorm)) {
                                                _suggestedStores.insert(
                                                    0, store);
                                              }
                                              _selectStore(store);
                                            },
                                            child: Padding(
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                      horizontal: 12,
                                                      vertical: 9),
                                              child: Row(
                                                children: [
                                                  Expanded(
                                                    child: Column(
                                                      crossAxisAlignment:
                                                          CrossAxisAlignment
                                                              .start,
                                                      children: [
                                                        Text(
                                                          store['name']
                                                              as String,
                                                          style: TextStyle(
                                                            fontSize: 13,
                                                            fontWeight: isSel
                                                                ? FontWeight
                                                                    .w700
                                                                : FontWeight
                                                                    .w600,
                                                            color: const Color(
                                                                0xFF0F172A),
                                                          ),
                                                          maxLines: 1,
                                                          overflow: TextOverflow
                                                              .ellipsis,
                                                        ),
                                                        if ((store['address']
                                                                    as String? ??
                                                                '')
                                                            .isNotEmpty ||
                                                            (_isShopping &&
                                                                (store['tag']
                                                                            as String? ??
                                                                        '')
                                                                    .isNotEmpty))
                                                          Text(
                                                            _isShopping &&
                                                                    (store['tag']
                                                                                as String? ??
                                                                            '')
                                                                        .isNotEmpty
                                                                ? '${store['tag']}${(store['address'] as String? ?? '').isNotEmpty ? ' • ${store['address']}' : ''}'
                                                                : (store['address']
                                                                    as String),
                                                            style:
                                                                const TextStyle(
                                                              fontSize: 10.5,
                                                              color: Color(
                                                                  0xFF64748B),
                                                            ),
                                                          ),
                                                      ],
                                                    ),
                                                  ),
                                                  const SizedBox(width: 8),
                                                  Text(
                                                    '${sDist.toStringAsFixed(1)} km',
                                                    style: const TextStyle(
                                                      fontSize: 11,
                                                      fontWeight:
                                                          FontWeight.w700,
                                                      color: Color(0xFF475569),
                                                    ),
                                                  ),
                                                  const SizedBox(width: 8),
                                                  Icon(
                                                    isSel
                                                        ? Icons
                                                            .check_circle_rounded
                                                        : Icons
                                                            .radio_button_unchecked,
                                                    color: isSel
                                                        ? const Color(
                                                            0xFF2563EB)
                                                        : const Color(
                                                            0xFFCBD5E1),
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
                                ],
                              ],
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),

          // Fixed Bottom Bar with "Next" Button
          Container(
            padding: EdgeInsets.fromLTRB(
                16, 12, 16, MediaQuery.of(context).padding.bottom + 12),
            decoration: const BoxDecoration(
              color: Colors.white,
              border: Border(top: BorderSide(color: Color(0xFFE2E8F0))),
            ),
            child: SizedBox(
              width: double.infinity,
              height: 50,
              child: ElevatedButton(
                onPressed: _nextLoading ? null : _onNext,
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF2563EB),
                  foregroundColor: Colors.white,
                  disabledBackgroundColor: const Color(0xFF94A3B8),
                  elevation: 0,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                child: _nextLoading
                    ? const SizedBox(
                        width: 22,
                        height: 22,
                        child: CircularProgressIndicator(
                          color: Colors.white,
                          strokeWidth: 2.5,
                        ),
                      )
                    : const Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Text(
                            'Next',
                            style: TextStyle(
                              fontSize: 15.5,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          SizedBox(width: 8),
                          Icon(Icons.arrow_forward_rounded, size: 19),
                        ],
                      ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildInteractiveMapBox() {
    final center = _dropLocation ?? _defaultCenter;
    final mapHeight =
        (MediaQuery.of(context).size.height * 0.36).clamp(280.0, 350.0);

    return Container(
      height: mapHeight,
      width: double.infinity,
      decoration: BoxDecoration(
        color: const Color(0xFFE2E8F0),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFCBD5E1)),
      ),
      clipBehavior: Clip.antiAlias,
      child: Stack(
        children: [
          FlutterMap(
            mapController: _mapController,
            options: MapOptions(
              initialCenter: center,
              initialZoom: _dropLocation != null ? 15.5 : 13.5,
              onTap: _onPreviewMapTap,
              onPositionChanged: _onMapPositionChanged,
              onMapReady: () => setState(() => _mapReady = true),
            ),
            children: [
              TileLayer(
                urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                userAgentPackageName: 'com.workmate4u.workmate4u',
                maxZoom: 19,
              ),
              if (_pickupLocation != null)
                MarkerLayer(
                  markers: [
                    Marker(
                      point: _pickupLocation!,
                      width: 36,
                      height: 36,
                      child: Container(
                        decoration: BoxDecoration(
                          color: const Color(0xFF16A34A),
                          shape: BoxShape.circle,
                          border: Border.all(color: Colors.white, width: 2.5),
                        ),
                        child: const Icon(
                          Icons.storefront_rounded,
                          color: Colors.white,
                          size: 18,
                        ),
                      ),
                    ),
                  ],
                ),
            ],
          ),

          // Centered delivery pin that stays fixed at map center and lifts on pan
          IgnorePointer(
            child: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  AnimatedPadding(
                    duration: const Duration(milliseconds: 140),
                    padding: EdgeInsets.only(bottom: _isMapDragging ? 10 : 0),
                    child: const Icon(
                      Icons.location_on_rounded,
                      color: Color(0xFF2563EB),
                      size: 44,
                    ),
                  ),
                  Container(
                    width: _isMapDragging ? 10 : 7,
                    height: 4,
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.28),
                      borderRadius: BorderRadius.circular(4),
                    ),
                  ),
                ],
              ),
            ),
          ),

          // Top Search Bar + Live Results inside the Map Box
          Positioned(
            top: 10,
            left: 10,
            right: 10,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Container(
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: const Color(0xFFCBD5E1)),
                  ),
                  child: TextField(
                    controller: _mapSearchCtrl,
                    focusNode: _mapSearchFocus,
                    onChanged: _onMapSearchChanged,
                    textInputAction: TextInputAction.search,
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w500,
                      color: Color(0xFF0F172A),
                    ),
                    decoration: InputDecoration(
                      isDense: true,
                      hintText: 'Search delivery address, area or landmark…',
                      hintStyle: const TextStyle(
                        fontSize: 12.5,
                        color: Color(0xFF94A3B8),
                      ),
                      prefixIcon: const Icon(
                        Icons.search_rounded,
                        size: 19,
                        color: Color(0xFF2563EB),
                      ),
                      suffixIcon: _searchingMap
                          ? const Padding(
                              padding: EdgeInsets.all(11),
                              child: SizedBox(
                                width: 16,
                                height: 16,
                                child:
                                    CircularProgressIndicator(strokeWidth: 2),
                              ),
                            )
                          : (_mapSearchCtrl.text.isNotEmpty
                              ? IconButton(
                                  icon: const Icon(Icons.close_rounded,
                                      size: 18, color: Color(0xFF64748B)),
                                  onPressed: () {
                                    _mapSearchCtrl.clear();
                                    setState(() {
                                      _mapSearchResults = [];
                                      _showMapSearchResults = false;
                                      _searchingMap = false;
                                    });
                                  },
                                )
                              : null),
                      border: InputBorder.none,
                      contentPadding: const EdgeInsets.symmetric(
                          horizontal: 10, vertical: 11),
                    ),
                  ),
                ),
                if (_showMapSearchResults)
                  Container(
                    margin: const EdgeInsets.only(top: 6),
                    constraints: const BoxConstraints(maxHeight: 175),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: const Color(0xFFCBD5E1)),
                    ),
                    child: _searchingMap
                        ? const Padding(
                            padding: EdgeInsets.all(14),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                SizedBox(
                                  width: 15,
                                  height: 15,
                                  child:
                                      CircularProgressIndicator(strokeWidth: 2),
                                ),
                                SizedBox(width: 8),
                                Text(
                                  'Searching locations…',
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: Color(0xFF64748B),
                                  ),
                                ),
                              ],
                            ),
                          )
                        : _mapSearchResults.isEmpty
                            ? const Padding(
                                padding: EdgeInsets.all(14),
                                child: Text(
                                  'No places found. Try another keyword.',
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: Color(0xFF64748B),
                                  ),
                                  textAlign: TextAlign.center,
                                ),
                              )
                            : ListView.separated(
                                shrinkWrap: true,
                                padding: EdgeInsets.zero,
                                itemCount: _mapSearchResults.length,
                                separatorBuilder: (_, __) => const Divider(
                                    height: 1, color: Color(0xFFE2E8F0)),
                                itemBuilder: (_, i) {
                                  final r = _mapSearchResults[i];
                                  return ListTile(
                                    dense: true,
                                    leading: Icon(
                                      r.icon,
                                      size: 18,
                                      color: const Color(0xFF2563EB),
                                    ),
                                    title: Text(
                                      r.title,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        fontSize: 13,
                                        fontWeight: FontWeight.w600,
                                        color: Color(0xFF0F172A),
                                      ),
                                    ),
                                    subtitle: r.subtitle.isNotEmpty
                                        ? Text(
                                            r.subtitle,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(
                                              fontSize: 11,
                                              color: Color(0xFF64748B),
                                            ),
                                          )
                                        : null,
                                    onTap: () => _selectMapSearchResult(r),
                                  );
                                },
                              ),
                  ),
              ],
            ),
          ),

          // Bottom action pills: "Full Map" and "Use GPS"
          Positioned(
            left: 12,
            right: 12,
            bottom: 12,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                _MapOverlayPill(
                  icon: Icons.open_in_full_rounded,
                  label: 'Full Map',
                  onTap: _pickMapForDrop,
                ),
                const SizedBox(width: 10),
                _MapOverlayPill(
                  icon: Icons.my_location_rounded,
                  label: 'Use GPS',
                  loading: _gettingDropGps,
                  onTap: _gettingDropGps ? null : _getGpsForDrop,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _MapOverlayPill extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool loading;
  final VoidCallback? onTap;

  const _MapOverlayPill({
    required this.icon,
    required this.label,
    this.loading = false,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.white,
      borderRadius: BorderRadius.circular(22),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(22),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(22),
            border: Border.all(color: const Color(0xFFCBD5E1)),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (loading)
                const SizedBox(
                  width: 15,
                  height: 15,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              else
                Icon(icon, size: 16, color: const Color(0xFF0F172A)),
              const SizedBox(width: 6),
              Text(
                label,
                style: const TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  color: Color(0xFF0F172A),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
