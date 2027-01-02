part of 'post_task_screen.dart';

extension _PostTaskLocationSections on _PostTaskScreenState {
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

    final dist = (_calculatedDistanceKm ?? parseSafeDouble(currentStore['distanceKm']) ?? 1.2).clamp(0.1, 10.0);
    final isSearchingQuery = _storeSearchCtrl.text.trim().isNotEmpty;
    var displayedStores = (isSearchingQuery ? _storeSearchResults : _suggestedGroceryStoresList)
        .where((s) {
          final d = parseSafeDouble(s['distanceKm'] ?? s['straightKm']) ?? 0.0;
          return d <= 10.0 && (s['isPartnerStore'] == true || s['hasAllItems'] == true);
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
      final distA = parseSafeDouble(a['distanceKm'] ?? a['straightKm']) ?? 0.0;
      final distB = parseSafeDouble(b['distanceKm'] ?? b['straightKm']) ?? 0.0;
      final rankA = parseSafeDouble(a['rankScore'] ?? a['ratingScore']) ?? 0.0;
      final rankB = parseSafeDouble(b['rankScore'] ?? b['ratingScore']) ?? 0.0;
      final rankComp = rankB.compareTo(rankA);
      if (rankComp != 0) return rankComp;
      return distA.compareTo(distB);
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
                              if (this.mounted && _dropAddrCtrl.text.isNotEmpty) {
                                _userPickedStoreManually = false;
                                _updateSuggestedStoresForDrop(_dropAddrCtrl.text, _dropLocation);
                              }
                            },
                            onMap: () async {
                              _selectedGrocerySavedLocId = null;
                              await _pickMapForDrop();
                              if (this.mounted && _dropAddrCtrl.text.isNotEmpty) {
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
                        onDismiss: () => this._updateState(() => _dropSuggestions = []),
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
                          this._updateState(() {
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
                          this._updateState(() {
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
                        this._updateState(() {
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
                                  this._updateState(() {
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
                                    final sDist = (parseSafeDouble(store['distanceKm']) ?? 1.2).clamp(0.1, 10.0);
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
                              final sDist = (parseSafeDouble(store['distanceKm']) ?? 1.2).clamp(0.1, 10.0);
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
                                  Icon(_iconForLabel((loc['label'] ?? '').toString()), size: 14, color: AppColors.primary),
                                  const SizedBox(width: 5),
                                  Text((loc['label'] ?? '').toString(), style: const TextStyle(fontSize: 12, color: AppColors.primary, fontWeight: FontWeight.w600)),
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
                  onDismiss: () => this._updateState(() => _pickupSuggestions = []),
                ),
                if (_pickupLocation != null)
                  const Padding(
                    padding: EdgeInsets.only(top: 3, left: 12),
                    child: Text(
                      'Pickup Location Pinned',
                      style: TextStyle(color: AppColors.success, fontSize: 11),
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
                            onSaved: () => this._updateState(() => _showPickupSavePrompt = false),
                          ),
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                            decoration: BoxDecoration(color: AppColors.primary, borderRadius: BorderRadius.circular(8)),
                            child: const Text('SAVE', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: Colors.white)),
                          ),
                        ),
                        const SizedBox(width: 6),
                        GestureDetector(
                          onTap: () => this._updateState(() => _showPickupSavePrompt = false),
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
                                  Icon(_iconForLabel((loc['label'] ?? '').toString()), size: 14, color: AppColors.danger),
                                  const SizedBox(width: 5),
                                  Text((loc['label'] ?? '').toString(), style: const TextStyle(fontSize: 12, color: AppColors.danger, fontWeight: FontWeight.w600)),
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
                  onDismiss: () => this._updateState(() => _dropSuggestions = []),
                ),
                if (_dropLocation != null)
                  const Padding(
                    padding: EdgeInsets.only(top: 3, left: 12),
                    child: Text(
                      'Drop Location Pinned',
                      style: TextStyle(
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
                            onSaved: () => this._updateState(() => _showDropSavePrompt = false),
                          ),
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                            decoration: BoxDecoration(color: AppColors.danger, borderRadius: BorderRadius.circular(8)),
                            child: const Text('SAVE', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: Colors.white)),
                          ),
                        ),
                        const SizedBox(width: 6),
                        GestureDetector(
                          onTap: () => this._updateState(() => _showDropSavePrompt = false),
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
                                    onDismiss: () => this._updateState(() => _addressSuggestions = []),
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
                                                  : 'Pinned GPS Location',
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
