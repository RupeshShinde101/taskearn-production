import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:geocoding/geocoding.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';
import '../../models/task.dart';
import '../../services/location_search_service.dart';
import '../../services/location_service.dart';
import '../../services/storage_service.dart';
import '../../theme/app_theme.dart';
import '../../widgets/location_suggestions_dropdown.dart';
import '../../widgets/map_location_picker.dart';
import 'repair_price_breakdown_screen.dart';

/// Step 1 of 2 for all Repair child categories (Concept B):
/// Live Map Preview with Adjust on Map / Use GPS pills + compact Address Form Card
/// featuring quick-pick saved chips, Address/Landmark autocomplete, and side-by-side
/// Flat / House No. and Area / Locality inputs.
class RepairLocationScreen extends StatefulWidget {
  final TaskCategory category;
  final String? initialTitle;
  final String? initialAddress;
  final String? initialFlat;
  final String? initialArea;
  final LatLng? initialLocation;
  final String? initialLocationLabel;

  const RepairLocationScreen({
    super.key,
    required this.category,
    this.initialTitle,
    this.initialAddress,
    this.initialFlat,
    this.initialArea,
    this.initialLocation,
    this.initialLocationLabel,
  });

  @override
  State<RepairLocationScreen> createState() => _RepairLocationScreenState();
}

class _RepairLocationScreenState extends State<RepairLocationScreen> {
  static const _defaultCenter = LatLng(18.5204, 73.8567);

  final _addressCtrl = TextEditingController();
  final _flatNameCtrl = TextEditingController();
  final _areaCtrl = TextEditingController();
  final _addressFocus = FocusNode();
  final _mapSearchCtrl = TextEditingController();
  final _mapSearchFocus = FocusNode();
  final _mapController = MapController();

  Timer? _addressDebounce;
  Timer? _mapSearchDebounce;
  Timer? _mapDragDebounce;
  List<LocationSearchResult> _addressSuggestions = [];
  List<LocationSearchResult> _mapSearchResults = [];
  bool _searchingAddress = false;
  bool _searchingMap = false;
  bool _showMapSearchResults = false;
  bool _gettingLocation = false;
  bool _continuing = false;
  bool _mapReady = false;
  bool _isMapDragging = false;
  int _geocodeSeq = 0;

  LatLng? _location;
  String? _locationLabel;

  List<Map<String, dynamic>> _savedLocations = [];
  String? _selectedSavedLocId;

  @override
  void initState() {
    super.initState();
    _savedLocations = StorageService.getSavedLocations();
    if (widget.initialAddress != null &&
        widget.initialAddress!.trim().isNotEmpty) {
      _addressCtrl.text = widget.initialAddress!.trim();
    }
    if (widget.initialFlat != null && widget.initialFlat!.trim().isNotEmpty) {
      _flatNameCtrl.text = widget.initialFlat!.trim();
    }
    if (widget.initialArea != null && widget.initialArea!.trim().isNotEmpty) {
      _areaCtrl.text = widget.initialArea!.trim();
    }
    _location = widget.initialLocation;
    _locationLabel = widget.initialLocationLabel;
  }

  @override
  void dispose() {
    _addressDebounce?.cancel();
    _mapSearchDebounce?.cancel();
    _mapDragDebounce?.cancel();
    _addressCtrl.dispose();
    _flatNameCtrl.dispose();
    _areaCtrl.dispose();
    _addressFocus.dispose();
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

  IconData _iconForLabel(String label) {
    final l = label.toLowerCase();
    if (l.contains('home') || l.contains('house')) return Icons.home_outlined;
    if (l.contains('work') || l.contains('office')) return Icons.work_outline;
    return Icons.location_on_outlined;
  }

  Map<String, dynamic>? _findSavedByLabel(String type) {
    final t = type.toLowerCase();
    for (final loc in _savedLocations) {
      final l = (loc['label'] as String? ?? '').trim().toLowerCase();
      if (t == 'home' && (l == 'home' || l.contains('home'))) return loc;
      if (t == 'work' && (l == 'work' || l.contains('work') || l.contains('office'))) {
        return loc;
      }
      if (t == 'other' && !l.contains('home') && !l.contains('work') && !l.contains('office')) {
        return loc;
      }
    }
    return null;
  }

  void _selectSavedLocation(Map<String, dynamic> loc) {
    final lat = (loc['lat'] as num?)?.toDouble();
    final lng = (loc['lng'] as num?)?.toDouble();
    final addr = (loc['address'] as String?) ?? '';
    setState(() {
      _selectedSavedLocId = loc['id']?.toString();
      _addressCtrl.text = addr;
      _flatNameCtrl.text = (loc['flat'] as String?) ?? '';
      _areaCtrl.text = (loc['area'] as String?) ?? '';
      _addressSuggestions = [];
      _searchingAddress = false;
      if (lat != null && lng != null) {
        _location = LatLng(lat, lng);
        _locationLabel = addr.isNotEmpty ? addr : (loc['label'] as String?);
      }
    });
    _addressFocus.unfocus();
    if (lat != null && lng != null) {
      _moveMapTo(LatLng(lat, lng));
    } else if (addr.trim().isNotEmpty) {
      LocationSearchService.geocodeAddress(addr.trim()).then((coords) {
        if (coords != null && mounted) {
          setState(() {
            _location = coords;
            _locationLabel = addr.trim();
          });
          _moveMapTo(coords);
        }
      });
    }
  }

  Future<void> _onQuickChipTap(String chipType) async {
    final existing = _findSavedByLabel(chipType);
    if (existing != null) {
      _selectSavedLocation(existing);
      return;
    }
    await _showSaveDialog(initialType: chipType);
  }

  void _onAddressChanged(String text) {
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
          userLocation: _location ?? _defaultCenter,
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
    final coords = s.toLatLng();
    setState(() {
      _selectedSavedLocId = null;
      _addressCtrl.text = s.fullAddress;
      _location = coords;
      _locationLabel = s.fullAddress;
      _addressSuggestions = [];
      _searchingAddress = false;
    });
    _addressFocus.unfocus();
    _moveMapTo(coords);
  }

  Future<void> _getLocation() async {
    setState(() => _gettingLocation = true);
    final loc = await LocationService.getCurrentLocation();
    if (!mounted) return;
    if (loc == null) {
      setState(() => _gettingLocation = false);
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

    setState(() {
      _selectedSavedLocId = null;
      _location = loc;
      _locationLabel = null;
      _gettingLocation = false;
    });
    _moveMapTo(loc);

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
        if (mounted && addr != null) {
          setState(() {
            _locationLabel = addr;
            _addressCtrl.text = addr;
          });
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
      final picked = result['location'] as LatLng;
      setState(() {
        _selectedSavedLocId = null;
        _location = picked;
        _locationLabel = addr;
        if (addr != null && addr.isNotEmpty) {
          _addressCtrl.text = addr;
        }
        _addressSuggestions = [];
      });
      _moveMapTo(picked);
    }
  }

  Future<void> _reverseGeocodePoint(LatLng point) async {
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
            _locationLabel = addr;
            _addressCtrl.text = addr;
          });
        }
      }
    } catch (_) {}
  }

  void _onPreviewMapTap(TapPosition _, LatLng point) {
    _mapDragDebounce?.cancel();
    setState(() {
      _selectedSavedLocId = null;
      _location = point;
      _addressSuggestions = [];
      _showMapSearchResults = false;
      _isMapDragging = false;
    });
    _mapSearchFocus.unfocus();
    _moveMapTo(point);
    _reverseGeocodePoint(point);
  }

  void _onMapPositionChanged(MapPosition position, bool hasGesture) {
    if (!hasGesture) return;
    final center = position.center;
    if (center == null) return;

    setState(() {
      _selectedSavedLocId = null;
      _location = center;
      _isMapDragging = true;
      _showMapSearchResults = false;
    });

    _mapDragDebounce?.cancel();
    _mapDragDebounce = Timer(const Duration(milliseconds: 450), () {
      if (!mounted) return;
      setState(() => _isMapDragging = false);
      _reverseGeocodePoint(center);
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
          userLocation: _location ?? _defaultCenter,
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
      _location = coords;
      _locationLabel = s.fullAddress;
      _addressCtrl.text = s.fullAddress;
      _mapSearchCtrl.text = s.title;
      _mapSearchResults = [];
      _showMapSearchResults = false;
      _searchingMap = false;
      _isMapDragging = false;
    });
    _mapSearchFocus.unfocus();
    _moveMapTo(coords);
  }

  Future<void> _showSaveDialog({String initialType = 'Home'}) async {
    final hasText = _addressCtrl.text.trim().isNotEmpty ||
        _flatNameCtrl.text.trim().isNotEmpty ||
        _areaCtrl.text.trim().isNotEmpty;
    if (!hasText) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content:
            Text('Please enter an address first, then tap to save it.'),
        duration: Duration(seconds: 2),
      ));
      return;
    }

    String selectedType = initialType;
    final nameCtrl =
        TextEditingController(text: selectedType == 'Other' ? '' : selectedType);
    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) => AlertDialog(
          backgroundColor: Colors.white,
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          title: const Text(
            'Save Address',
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
                        ? 'e.g. Mom\'s place, Gym'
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
      'address': _addressCtrl.text.trim(),
      'flat': _flatNameCtrl.text.trim(),
      'area': _areaCtrl.text.trim(),
      'lat': _location?.latitude,
      'lng': _location?.longitude,
    });
    _loadSavedLocations();
    setState(() {
      _selectedSavedLocId = newId;
    });
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('\u201c$label\u201d saved!'),
          duration: const Duration(seconds: 2),
        ),
      );
    }
  }

  Future<void> _editSavedLocation(Map<String, dynamic> loc) async {
    final labelCtrl =
        TextEditingController(text: loc['label'] as String? ?? '');
    final addrCtrl =
        TextEditingController(text: loc['address'] as String? ?? '');
    final flatCtrl = TextEditingController(text: loc['flat'] as String? ?? '');
    final areaCtrl = TextEditingController(text: loc['area'] as String? ?? '');

    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Text(
          'Edit Address',
          style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
        ),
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
    );
    if (saved != true || !mounted) return;
    await StorageService.addSavedLocation({
      'id': loc['id'],
      'label':
          labelCtrl.text.trim().isEmpty ? 'Saved' : labelCtrl.text.trim(),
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
        duration: Duration(seconds: 2),
      ));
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
                Row(
                  children: [
                    const Expanded(
                      child: Text(
                        'Saved Locations',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                          color: Color(0xFF0F172A),
                        ),
                      ),
                    ),
                    TextButton.icon(
                      onPressed: () async {
                        Navigator.pop(ctx);
                        await _showSaveDialog();
                      },
                      icon: const Icon(Icons.add_rounded, size: 17),
                      label: const Text('Save New'),
                      style: TextButton.styleFrom(
                        foregroundColor: const Color(0xFF2563EB),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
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
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              IconButton(
                                icon: const Icon(Icons.edit_outlined,
                                    size: 18, color: Color(0xFF2563EB)),
                                onPressed: () async {
                                  await _editSavedLocation(loc);
                                  setSheetState(() {});
                                  setState(() {});
                                },
                              ),
                              IconButton(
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
                            ],
                          ),
                          onTap: () {
                            Navigator.pop(ctx);
                            _selectSavedLocation(loc);
                          },
                        );
                      },
                    ),
                  ),
                const SizedBox(height: 8),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _onContinue() async {
    final typed = _addressCtrl.text.trim();
    final flat = _flatNameCtrl.text.trim();
    final area = _areaCtrl.text.trim();

    if (typed.isEmpty && _location == null) {
      _addressFocus.requestFocus();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: const Text(
              'Please enter your service address, use GPS, or pick on map.'),
          backgroundColor: AppColors.danger,
          behavior: SnackBarBehavior.floating,
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        ),
      );
      return;
    }

    setState(() => _continuing = true);

    try {
      if (_location == null) {
        final query = [typed, area].where((s) => s.isNotEmpty).join(', ');
        LatLng? resolved = await LocationSearchService.geocodeAddress(query);
        if (resolved == null && query.isNotEmpty) {
          final matches = await LocationSearchService.search(query);
          if (matches.isNotEmpty) {
            resolved = matches.first.toLatLng();
          }
        }
        _location = resolved;
      }

      if (!mounted) return;
      if (_location == null) {
        setState(() => _continuing = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: const Text(
                'Please select a suggestion, tap Use GPS, or adjust pin on the map.'),
            backgroundColor: AppColors.danger,
            behavior: SnackBarBehavior.floating,
            shape:
                RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
          ),
        );
        return;
      }

      final addrParts = <String>[
        if (flat.isNotEmpty) flat,
        if (area.isNotEmpty) area,
        if (typed.isNotEmpty) typed,
      ];
      final fullAddress = addrParts.isNotEmpty
          ? addrParts.join(', ')
          : (_locationLabel ??
              '${_location!.latitude.toStringAsFixed(4)}, ${_location!.longitude.toStringAsFixed(4)}');

      setState(() => _continuing = false);

      Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => RepairPriceBreakdownScreen(
            category: widget.category,
            fullAddress: fullAddress,
            rawAddress: typed,
            flat: flat,
            area: area,
            location: _location!,
            initialTitle: widget.initialTitle,
          ),
        ),
      );
    } catch (_) {
      if (mounted) {
        setState(() => _continuing = false);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
                'Could not verify location. Please pick on map or try again.'),
            backgroundColor: AppColors.danger,
          ),
        );
      }
    }
  }

  Widget _buildMapPreviewCard() {
    final center = _location ?? _defaultCenter;
    final mapHeight =
        (MediaQuery.of(context).size.height * 0.40).clamp(300.0, 380.0);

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
              initialZoom: _location != null ? 15.5 : 13.5,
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
            ],
          ),

          // Centered pin that stays fixed at map center and lifts when user pans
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
                      hintText: 'Search address, area or landmark…',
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

          // Bottom action pills: "Adjust on Map" and "Use GPS"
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
                  onTap: _pickLocationFromMap,
                ),
                const SizedBox(width: 10),
                _MapOverlayPill(
                  icon: Icons.my_location_rounded,
                  label: 'Use GPS',
                  loading: _gettingLocation,
                  onTap: _gettingLocation ? null : _getLocation,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildQuickSavedChips() {
    final homeLoc = _findSavedByLabel('home');
    final workLoc = _findSavedByLabel('work');
    final otherLoc = _findSavedByLabel('other');

    bool isChipSelected(Map<String, dynamic>? loc) =>
        loc != null && loc['id']?.toString() == _selectedSavedLocId;

    return Row(
      children: [
        Expanded(
          child: _SavedChipButton(
            icon: Icons.home_outlined,
            label: 'Home',
            selected: isChipSelected(homeLoc),
            onTap: () => _onQuickChipTap('Home'),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: _SavedChipButton(
            icon: Icons.work_outline,
            label: 'Work',
            selected: isChipSelected(workLoc),
            onTap: () => _onQuickChipTap('Work'),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: _SavedChipButton(
            icon: Icons.location_on_outlined,
            label: 'Other',
            selected: isChipSelected(otherLoc),
            onTap: () => _onQuickChipTap('Other'),
          ),
        ),
        const SizedBox(width: 6),
        InkWell(
          onTap: _showManageSavedLocationsSheet,
          borderRadius: BorderRadius.circular(20),
          child: Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: const Color(0xFFF1F5F9),
              shape: BoxShape.circle,
              border: Border.all(color: const Color(0xFFE2E8F0)),
            ),
            child: const Icon(
              Icons.bookmark_outline_rounded,
              size: 18,
              color: Color(0xFF475569),
            ),
          ),
        ),
      ],
    );
  }

  InputDecoration _fieldDecoration({
    required String label,
    required String hint,
  }) {
    return InputDecoration(
      isDense: true,
      filled: true,
      fillColor: Colors.white,
      labelText: label,
      floatingLabelBehavior: FloatingLabelBehavior.always,
      labelStyle: const TextStyle(
        fontSize: 13,
        fontWeight: FontWeight.w600,
        color: Color(0xFF334155),
      ),
      hintText: hint,
      hintStyle: const TextStyle(fontSize: 12.5, color: Color(0xFF94A3B8)),
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 13),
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
        borderSide: const BorderSide(color: Color(0xFF2563EB), width: 1.5),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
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
                'Step 1 of 2',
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
            child: LayoutBuilder(
              builder: (context, constraints) => SingleChildScrollView(
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 18),
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    minHeight: (constraints.maxHeight - 36)
                        .clamp(0.0, double.infinity),
                  ),
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 480),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          // 1. Live Map Preview Card
                          _buildMapPreviewCard(),
                          const SizedBox(height: 16),

                          // 2. Clean Address Form Card
                          Container(
                            padding: const EdgeInsets.all(16),
                            decoration: BoxDecoration(
                              color: Colors.white,
                              borderRadius: BorderRadius.circular(16),
                              border:
                                  Border.all(color: const Color(0xFFE2E8F0)),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                _buildQuickSavedChips(),
                                const SizedBox(height: 16),

                                TextFormField(
                                  controller: _addressCtrl,
                                  focusNode: _addressFocus,
                                  onChanged: _onAddressChanged,
                                  style: const TextStyle(
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.w500,
                                    color: Color(0xFF0F172A),
                                  ),
                                  decoration: _fieldDecoration(
                                    label: 'Address / Landmark *',
                                    hint: 'Street, building or landmark',
                                  ),
                                ),

                                LocationSuggestionsDropdown(
                                  suggestions: _addressSuggestions,
                                  isLoading: _searchingAddress,
                                  accentColor: const Color(0xFF2563EB),
                                  onSelect: _selectAddressSuggestion,
                                  onDismiss: () =>
                                      setState(() => _addressSuggestions = []),
                                ),

                                if (_location != null) ...[
                                  const SizedBox(height: 8),
                                  Row(
                                    children: [
                                      const Icon(Icons.check_circle_rounded,
                                          size: 14, color: Color(0xFF16A34A)),
                                      const SizedBox(width: 5),
                                      Expanded(
                                        child: Text(
                                          _locationLabel ??
                                              'Location pinned (${_location!.latitude.toStringAsFixed(4)}, ${_location!.longitude.toStringAsFixed(4)})',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                            fontSize: 11.5,
                                            fontWeight: FontWeight.w600,
                                            color: Color(0xFF15803D),
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ],

                                const SizedBox(height: 14),

                                // Side-by-side Flat / House No. and Area / Locality
                                Row(
                                  children: [
                                    Expanded(
                                      child: TextFormField(
                                        controller: _flatNameCtrl,
                                        textCapitalization:
                                            TextCapitalization.words,
                                        style: const TextStyle(
                                          fontSize: 13,
                                          fontWeight: FontWeight.w500,
                                          color: Color(0xFF0F172A),
                                        ),
                                        decoration: _fieldDecoration(
                                          label: 'Flat / House No.',
                                          hint: 'e.g. Apt 402',
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 10),
                                    Expanded(
                                      child: TextFormField(
                                        controller: _areaCtrl,
                                        textCapitalization:
                                            TextCapitalization.words,
                                        style: const TextStyle(
                                          fontSize: 13,
                                          fontWeight: FontWeight.w500,
                                          color: Color(0xFF0F172A),
                                        ),
                                        decoration: _fieldDecoration(
                                          label: 'Area / Locality',
                                          hint: 'e.g. Baner',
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
                  ),
                ),
              ),
            ),
          ),

          // Fixed plain white bottom bar with solid Continue button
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
                onPressed: _continuing ? null : _onContinue,
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF2563EB),
                  foregroundColor: Colors.white,
                  disabledBackgroundColor: const Color(0xFF94A3B8),
                  elevation: 0,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(25),
                  ),
                ),
                child: _continuing
                    ? const SizedBox(
                        width: 22,
                        height: 22,
                        child: CircularProgressIndicator(
                            color: Colors.white, strokeWidth: 2.5),
                      )
                    : const Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Text(
                            'Continue',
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

class _SavedChipButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _SavedChipButton({
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(22),
      child: Container(
        height: 36,
        padding: const EdgeInsets.symmetric(horizontal: 8),
        decoration: BoxDecoration(
          color: selected ? const Color(0xFFEFF6FF) : const Color(0xFFF1F5F9),
          borderRadius: BorderRadius.circular(22),
          border: Border.all(
            color:
                selected ? const Color(0xFF2563EB) : const Color(0xFFE2E8F0),
            width: selected ? 1.4 : 1.0,
          ),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              icon,
              size: 15,
              color: selected
                  ? const Color(0xFF2563EB)
                  : const Color(0xFF475569),
            ),
            const SizedBox(width: 5),
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: selected
                      ? const Color(0xFF1D4ED8)
                      : const Color(0xFF334155),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
