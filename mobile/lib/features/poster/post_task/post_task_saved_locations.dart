part of 'post_task_screen.dart';

extension _PostTaskSavedLocations on _PostTaskScreenState {
  Future<void> _showSaveDialog() async {
    // Require at least one text field to have content
    final hasText = _addressCtrl.text.trim().isNotEmpty ||
        _flatNameCtrl.text.trim().isNotEmpty ||
        _areaCtrl.text.trim().isNotEmpty;
    if (!hasText) {
      ScaffoldMessenger.of(this.context).showSnackBar(const SnackBar(
          content: Text(
              'Please fill in at least the address or area before saving.'),
          duration: Duration(seconds: 2)));
      return;
    }
    final nameCtrl = TextEditingController(text: 'Home');
    String selectedType = 'Home';
    final saved = await showDialog<bool>(
      context: this.context,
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
    if (saved != true || !this.mounted) return;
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
    this._updateState(() => _showSavePrompt = false);
    if (this.mounted) {
      ScaffoldMessenger.of(this.context).showSnackBar(SnackBar(
          content: Text('\u201c$label\u201d saved!'),
          duration: const Duration(seconds: 2)));
    }
  }

  // ─── Generic save helper used by pickup / drop ───────────────────────────

  // ─── Long-press options (Edit / Remove) for any saved address chip ────────
  Future<void> _addressOptions(Map<String, dynamic> loc) async {
    final action = await showModalBottomSheet<String>(
      context: this.context,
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
    if (!this.mounted) return;
    if (action == 'edit') {
      await _editSavedLocation(loc);
    } else if (action == 'delete') {
      await StorageService.deleteSavedLocation((loc['id'] ?? '').toString());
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
      context: this.context,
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
    if (saved != true || !this.mounted) return;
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
    if (this.mounted) {
      ScaffoldMessenger.of(this.context).showSnackBar(const SnackBar(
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
      ScaffoldMessenger.of(this.context).showSnackBar(const SnackBar(
          content: Text(
              'Please fill in at least the address or area before saving.'),
          duration: Duration(seconds: 2)));
      return null;
    }
    final nameCtrl = TextEditingController(text: 'Home');
    String selectedType = 'Home';
    final saved = await showDialog<bool>(
      context: this.context,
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
    if (saved != true || !this.mounted) return null;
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
    if (this.mounted) {
      ScaffoldMessenger.of(this.context).showSnackBar(SnackBar(
          content: Text('\u201c$label\u201d saved!'),
          duration: const Duration(seconds: 2)));
    }
    return newLoc;
  }

  void _fillPickupFromSaved(Map<String, dynamic> loc) {
    final lat = (loc['lat'] as num?)?.toDouble();
    final lng = (loc['lng'] as num?)?.toDouble();
    this._updateState(() {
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
    this._updateState(() {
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
      ScaffoldMessenger.of(this.context).showSnackBar(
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
          if (this.mounted) {
            this._updateState(() {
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
        this._updateState(() {});
      },
    );

    if (savedLoc != null && this.mounted) {
      this._updateState(() {
        _selectedGrocerySavedLocId = savedLoc['id']?.toString();
      });
    }
  }

  void _selectGrocerySavedLocation(Map<String, dynamic> loc) {
    this._updateState(() {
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
        if (geocoded != null && this.mounted) {
          this._updateState(() {
            _dropLocation = geocoded;
          });
        }
      } catch (_) {}
    }
    _updateSuggestedStoresForDrop(_dropAddrCtrl.text, _dropLocation);
  }

  void _showManageSavedLocationsSheet() {
    showModalBottomSheet(
      context: this.context,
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
                                  if (!this.mounted) return;
                                  setSheetState(() {});
                                  this._updateState(() {});
                                },
                              ),
                              IconButton(
                                icon: const Icon(Icons.delete_outline_rounded, size: 18, color: Color(0xFFDC2626)),
                                onPressed: () async {
                                  await StorageService.deleteSavedLocation((loc['id'] ?? '').toString());
                                  _loadSavedLocations();
                                  if (_selectedGrocerySavedLocId == loc['id']?.toString()) {
                                    _selectedGrocerySavedLocId = null;
                                  }
                                  if (_selectedTaskSavedLocId == loc['id']?.toString()) {
                                    _selectedTaskSavedLocId = null;
                                  }
                                  setSheetState(() {});
                                  this._updateState(() {});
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

  Widget _buildGrocerySavedLocationsDropdown() => _buildSavedLocationsDropdown(
    selectedId: _selectedGrocerySavedLocId,
    currentAddress: _dropAddrCtrl.text,
    emptyHint: 'Tap to save delivery location',
    onSetSelectedId: (id) => _selectedGrocerySavedLocId = id,
    onSaveNew: _saveGroceryDeliveryLocation,
    onSelectLoc: _selectGrocerySavedLocation,
  );

  Widget _buildTaskSavedLocationsDropdown() => _buildSavedLocationsDropdown(
    selectedId: _selectedTaskSavedLocId,
    currentAddress: _addressCtrl.text,
    emptyHint: 'Tap to save task location',
    onSetSelectedId: (id) => _selectedTaskSavedLocId = id,
    onSaveNew: _showSaveDialog,
    onSelectLoc: _selectTaskSavedLocation,
  );

  Widget _buildSavedLocationsDropdown({
    required String? selectedId,
    required String currentAddress,
    required String emptyHint,
    required ValueChanged<String?> onSetSelectedId,
    required Future<void> Function() onSaveNew,
    required void Function(Map<String, dynamic> loc) onSelectLoc,
  }) {
    Map<String, dynamic>? selectedLoc;
    if (selectedId != null) {
      try {
        selectedLoc = _savedLocations.firstWhere(
          (l) => l['id']?.toString() == selectedId,
        );
      } catch (_) {}
    }
    if (selectedLoc == null && currentAddress.trim().isNotEmpty) {
      try {
        selectedLoc = _savedLocations.firstWhere(
          (l) =>
              (l['address'] as String? ?? '').trim().toLowerCase() ==
              currentAddress.trim().toLowerCase(),
        );
        onSetSelectedId(selectedLoc['id']?.toString());
      } catch (_) {}
    }

    final hasSaved = _savedLocations.isNotEmpty;

    return Theme(
      data: Theme.of(this.context).copyWith(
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
            await onSaveNew();
          } else if (val == '__manage__') {
            _showManageSavedLocationsSheet();
          } else {
            try {
              final loc = _savedLocations.firstWhere((l) => l['id']?.toString() == val);
              onSelectLoc(loc);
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
                              : emptyHint),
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
                    this._updateState(() {
                      onSetSelectedId(null);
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
}
