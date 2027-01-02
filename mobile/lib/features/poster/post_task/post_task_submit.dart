part of 'post_task_screen.dart';

extension _PostTaskSubmit on _PostTaskScreenState {
  Future<void> _submit() async {
    if (Task.isGroceryCategory(_selectedCategory)) {
      final dist = _calculatedDistanceKm ?? 0.8;
      final autoGroceryBudget = Task.calculateDistancePrice(dist, 'groceries') + 40.0;
      _syncAutoBudget(autoGroceryBudget);
    }
    _compileDescriptionFromForm();
    final autoTitle = _buildAutoTaskTitle();
    if (Task.isRepairCategory(_selectedCategory)) {
      _syncAutoBudget(Task.fixedVisitPriceForRepairCategory(_selectedCategory));
      if (_descCtrl.text.trim().isEmpty || _descCtrl.text.trim().length < 10) {
        final visitTitle = Task.repairVisitTitle(_selectedCategory);
        _descCtrl.text = '• Service: $visitTitle\n• Details: $visitTitle service requested\n• Materials/Parts: Paid separately by task poster on actual bill';
      }
    }

    if (!_formKey.currentState!.validate()) {
      // Scroll to top and jump cursor to the first invalid field
      _safeScrollToTop();
      final missing = <String>[];
      FocusNode? firstInvalidFocus;
      if (!Task.isRepairCategory(_selectedCategory) && _descCtrl.text.trim().length < 10) {
        _descCtrl.text = '$autoTitle (${TaskCategory.labelFor(_selectedCategory)} task)';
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
          ScaffoldMessenger.of(this.context).showSnackBar(SnackBar(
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
      ScaffoldMessenger.of(this.context).showSnackBar(SnackBar(
        content: Text(msg),
        backgroundColor: AppColors.danger,
        duration: const Duration(seconds: 3),
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      ));
      return;
    }

    // ── Client-side banned keyword check ────────────────────────────────────
    final bannedResult = _PostTaskScreenState._checkBannedContent(autoTitle, _descCtrl.text);
    if (bannedResult != null) {
      if (this.mounted) {
        ScaffoldMessenger.of(this.context).showSnackBar(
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
      if (!this.mounted) return;
      if (_pickupLocation == null) {
        ScaffoldMessenger.of(this.context).showSnackBar(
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
          ScaffoldMessenger.of(this.context).showSnackBar(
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
      ScaffoldMessenger.of(this.context).showSnackBar(
        const SnackBar(
          content: Text(
              'Please set a location — tap the map icon next to the address field'),
        ),
      );
      return;
    }

    // auth reference
    final auth = this.context.read<AuthProvider>();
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
      if (!this.mounted) return;
    }
    if (!this.mounted) return;

    // KYC must be verified to post a task
    // auth reference
    if (!(auth.user?.isKycVerified ?? false)) {
      showKycRequiredDialog(context);
      return;
    }

    final isRepair = Task.isRepairCategory(_selectedCategory);
    final double budget = isRepair
        ? Task.fixedVisitPriceForRepairCategory(_selectedCategory)
        : (double.tryParse(_budgetCtrl.text) ?? 0);
    if (!isRepair && budget <= 0) {
      ScaffoldMessenger.of(this.context).showSnackBar(
        const SnackBar(content: Text('Please enter a budget greater than ₹0')),
      );
      return;
    }
    final isDelivery = const {'delivery', 'pickup', 'transport', 'moving'}.contains(_selectedCategory);
    final charge = isDelivery ? Task.serviceChargeForCategory(_selectedCategory).toDouble() : 0.0;
    final posterFee = Task.posterPlatformFeeForCategory(_selectedCategory);
    final total  = budget + charge + posterFee;

    // Confirm posting — payment is collected AFTER the helper completes the task
    final confirm = await ConfirmPostTaskDialog.show(
      context,
      title: 'Post Your Task',
      totalText: '₹${total.toStringAsFixed(0)}',
      rows: [
        MapEntry('Category', TaskCategory.labelFor(_selectedCategory)),
        MapEntry('Task Budget', '₹${budget.toStringAsFixed(0)}'),
        if (charge > 0)
          MapEntry('Service Fee', '₹${charge.toStringAsFixed(0)}'),
        if (posterFee > 0)
          MapEntry('Platform Fee', '₹${posterFee.toStringAsFixed(0)}'),
      ],
      trustText: 'You only pay after helper finishes & you verify.',
      editLabel: 'Cancel',
    );
    if (confirm != true || !this.mounted) return;

    this._updateState(() => _loading = true);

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
      'title': autoTitle,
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

    if (Task.isGroceryOrShoppingCategory(_selectedCategory)) {
      this._updateState(() => _loading = false);
      await _openGroceryItemPicker();
      return;
    }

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

      final taskProvider = this.context.read<TaskProvider>();
      final postedOk = await VehicleTaskPostingDialog.show(
        context: this.context,
        category: _selectedCategory,
        vehicleType: vehicleType,
        budget: postedBudget,
        distanceKm: _calculatedDistanceKm,
        customTitle: autoTitle,
        onPostTask: () async {
          final ok = await taskProvider.postTask(taskData);
          if (ok) {
            DeliveryAcceptanceMonitor.instance.trackPostedTask(
              taskId: taskProvider.lastCreatedTaskId,
              category: _selectedCategory,
              currentBudget: postedBudget,
            );
          }
          return ok;
        },
        onTrackInMyTasks: () {
          if (this.mounted) this.context.go('/my-tasks');
        },
        onBackToHome: () {
          if (this.mounted) this.context.go('/home');
        },
      );

      if (!this.mounted) return;
      this._updateState(() => _loading = false);

      if (postedOk == true) {
        if (this.mounted) {
          this.context.go('/my-tasks');
        }
      } else {
        ScaffoldMessenger.of(this.context).showSnackBar(
          SnackBar(
            content: Text(
              this.context.read<TaskProvider>().error ?? 'Failed to post task',
            ),
          ),
        );
      }
      return;
    }

    if (Task.isFreelancerCategory(_selectedCategory)) {
      final postedBudget = double.tryParse(_budgetCtrl.text) ?? 0.0;
      final taskProvider = this.context.read<TaskProvider>();
      final parentGroup = TaskCategoryGroup.all.firstWhere(
        (g) => g.containsCategory(_selectedCategory),
        orElse: () => const TaskCategoryGroup(
          label: 'Professional',
          icon: '💼',
          categoryIds: ['freelancer'],
        ),
      );
      final subCat = TaskCategory.all.firstWhere(
        (c) => c.id == _selectedCategory,
        orElse: () => TaskCategory(
          id: _selectedCategory,
          label: _selectedCategory,
          icon: '💼',
        ),
      );
      final postedOk = await CategoryTaskPostingDialog.show(
        context: this.context,
        parentGroup: parentGroup,
        subCategory: subCat,
        category: _selectedCategory,
        budget: postedBudget,
        address: _addressCtrl.text.trim().isNotEmpty
            ? _addressCtrl.text.trim()
            : 'Remote / Online Deliverable',
        customTitle: autoTitle,
        onPostTask: () => taskProvider.postTask(taskData),
        onTrackInMyTasks: () {
          if (this.mounted) this.context.go('/my-tasks');
        },
        onBackToHome: () {
          if (this.mounted) this.context.go('/home');
        },
      );

      if (!this.mounted) return;
      this._updateState(() => _loading = false);

      if (postedOk == true) {
        if (this.mounted) this.context.go('/my-tasks');
      } else {
        ScaffoldMessenger.of(this.context).showSnackBar(
          SnackBar(
            content: Text(taskProvider.error ?? 'Failed to post task'),
          ),
        );
      }
      return;
    }

    final ok = await this.context.read<TaskProvider>().postTask(taskData);

    if (!this.mounted) return;
    this._updateState(() => _loading = false);

    if (ok) {
      final provider = this.context.read<TaskProvider>();
      final createdTaskId = provider.lastCreatedTaskId;
      final postedTitle = autoTitle;
      final postedBudget = double.tryParse(_budgetCtrl.text) ?? 0.0;

      var navigated = false;
      await TaskPostedSuccessDialog.show(
        context: this.context,
        title: postedTitle,
        category: _selectedCategory,
        budget: postedBudget,
        taskId: createdTaskId,
        onViewTasks: () {
          navigated = true;
          if (this.mounted) this.context.go('/my-tasks');
        },
        onGoHome: () {
          navigated = true;
          if (this.mounted) this.context.go('/home');
        },
      );

      if (!navigated && this.mounted) {
        this.context.go('/my-tasks');
      }
    } else {
      ScaffoldMessenger.of(this.context).showSnackBar(
        SnackBar(
            content: Text(
                this.context.read<TaskProvider>().error ?? 'Failed to post task')),
      );
    }
  }

  void _compileDescriptionFromForm() {
    final prompts = _PostTaskScreenState._prompts[_selectedCategory] ?? _PostTaskScreenState._prompts['other']!;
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
}
