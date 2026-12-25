part of 'task_in_progress_screen.dart';

extension _TaskInProgressSections on _TaskInProgressScreenState {
  Widget _buildVehicleCobaltScaffold(Task task, bool busy, bool hasPhone) {
    final specs = _parseVehicleSpecFields(task);
    final vehicleType = specs['vehicle type'] ?? 'Vehicle';
    final brandModel = specs['brand'] ?? specs['vehicle & model'] ?? 'Standard';
    final rawService = specs['services'] ??
        specs['service'] ??
        (task.title.isNotEmpty ? task.title : 'Vehicle Service');
    final serviceName = _stripServicePrice(rawService);
    final bookedSlot = specs['booked slot'] ?? 'Scheduled Slot';
    final material = specs['material'] ??
        specs['materials'] ??
        specs['material / parts'] ??
        'Partner brings (billed on-site)';
    final note = specs['note'] ??
        'Spare parts or additional material billed separately on-site or provided by user.';
    final address = (task.address != null && task.address!.isNotEmpty)
        ? GroceryCatalog.unescapeHtml(task.address!)
        : 'Pinned customer location';
    final posterName =
        (task.posterName.isNotEmpty && task.posterName != 'Anonymous')
            ? task.posterName
            : 'Task Poster';
    final isActivePhase =
        !_isPaymentReleased && !_isVerifyPending && !_proofSubmitted && !_isDone;

    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      body: RefreshIndicator(
        onRefresh: _load,
        child: SingleChildScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          child: Column(
            children: [
              // ── Curved Cobalt Header ──────────────────────────────────
              Container(
                width: double.infinity,
                padding: EdgeInsets.fromLTRB(
                  16,
                  MediaQuery.of(this.context).padding.top + 10,
                  16,
                  52,
                ),
                decoration: const BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [Color(0xFF2563EB), Color(0xFF1D4ED8)],
                  ),
                  borderRadius: BorderRadius.vertical(
                    bottom: Radius.circular(28),
                  ),
                ),
                child: Row(
                  children: [
                    InkWell(
                      onTap: () {
                        if (GoRouter.of(this.context).canPop()) {
                          this.context.pop();
                        } else {
                          this.context.go('/my-tasks');
                        }
                      },
                      borderRadius: BorderRadius.circular(12),
                      child: Container(
                        width: 40,
                        height: 40,
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.16),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: Colors.white.withValues(alpha: 0.24),
                          ),
                        ),
                        child: const Icon(
                          Icons.arrow_back_ios_new_rounded,
                          color: Colors.white,
                          size: 18,
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'WorkMate4U • Task #${task.id}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w600,
                              color: Color(0xFFDBEAFE),
                            ),
                          ),
                          const Text(
                            'Task In Progress',
                            style: TextStyle(
                              fontSize: 19,
                              fontWeight: FontWeight.w800,
                              color: Colors.white,
                              letterSpacing: -0.3,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 10, vertical: 5),
                      decoration: BoxDecoration(
                        color: const Color(0xFF10B981),
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Text(
                        _isDone ? 'COMPLETED' : 'IN PROGRESS',
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 10.5,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 0.4,
                        ),
                      ),
                    ),
                    const SizedBox(width: 4),
                    IconButton(
                      onPressed: _load,
                      icon: const Icon(Icons.refresh_rounded,
                          color: Colors.white, size: 22),
                      tooltip: 'Refresh',
                    ),
                  ],
                ),
              ),

              // ── Overlapping Main Content ──────────────────────────────
              Transform.translate(
                offset: const Offset(0, -34),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Column(
                    children: [
                      // ── Customer Location Hero Card ───────────────────
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(
                          gradient: const LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            colors: [Colors.white, Color(0xFFF8FAFF)],
                          ),
                          borderRadius: BorderRadius.circular(20),
                          border: Border.all(
                            color: const Color(0xFFBFDBFE),
                            width: 1.5,
                          ),
                          boxShadow: [
                            BoxShadow(
                              color: const Color(0xFF0F172A)
                                  .withValues(alpha: 0.06),
                              blurRadius: 20,
                              offset: const Offset(0, 8),
                            ),
                          ],
                        ),
                        child: Column(
                          children: [
                            Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Container(
                                  width: 48,
                                  height: 48,
                                  decoration: BoxDecoration(
                                    color: const Color(0xFFEFF6FF),
                                    borderRadius: BorderRadius.circular(14),
                                    border: Border.all(
                                        color: const Color(0xFFDBEAFE)),
                                  ),
                                  child: const Icon(
                                    Icons.location_on_rounded,
                                    color: Color(0xFF2563EB),
                                    size: 24,
                                  ),
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Row(
                                        mainAxisAlignment:
                                            MainAxisAlignment.spaceBetween,
                                        children: [
                                          const Text(
                                            'CUSTOMER LOCATION',
                                            style: TextStyle(
                                              fontSize: 11,
                                              fontWeight: FontWeight.w800,
                                              color: Color(0xFF2563EB),
                                              letterSpacing: 0.6,
                                            ),
                                          ),
                                          Container(
                                            padding: const EdgeInsets.symmetric(
                                                horizontal: 8, vertical: 3),
                                            decoration: BoxDecoration(
                                              color: const Color(0xFFEFF6FF),
                                              borderRadius:
                                                  BorderRadius.circular(8),
                                            ),
                                            child: const Text(
                                              'Live GPS',
                                              style: TextStyle(
                                                fontSize: 11,
                                                fontWeight: FontWeight.w700,
                                                color: Color(0xFF1D4ED8),
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                      const SizedBox(height: 4),
                                      Text(
                                        address,
                                        style: const TextStyle(
                                          fontSize: 15.5,
                                          fontWeight: FontWeight.w700,
                                          color: Color(0xFF0F172A),
                                          height: 1.3,
                                        ),
                                      ),
                                      const SizedBox(height: 2),
                                      const Text(
                                        'Tap Navigate for turn-by-turn GPS route',
                                        style: TextStyle(
                                          fontSize: 12,
                                          color: Color(0xFF64748B),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 14),
                            SizedBox(
                              width: double.infinity,
                              height: 50,
                              child: ElevatedButton.icon(
                                onPressed: _openNavigation,
                                icon: const Icon(Icons.near_me_rounded,
                                    size: 20),
                                label: const Text(
                                  'Navigate to Location',
                                  style: TextStyle(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: const Color(0xFF2563EB),
                                  foregroundColor: Colors.white,
                                  elevation: 4,
                                  shadowColor: const Color(0xFF2563EB)
                                      .withValues(alpha: 0.35),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(14),
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 12),

                      // ── Poster Contact Card ───────────────────────────
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 14, vertical: 12),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(20),
                          border: Border.all(color: const Color(0xFFE2E8F0)),
                        ),
                        child: Row(
                          children: [
                            CircleAvatar(
                              radius: 22,
                              backgroundColor: const Color(0xFFEFF6FF),
                              backgroundImage: (task.posterAvatar != null &&
                                      task.posterAvatar!.isNotEmpty)
                                  ? NetworkImage(task.posterAvatar!)
                                  : null,
                              child: (task.posterAvatar == null ||
                                      task.posterAvatar!.isEmpty)
                                  ? Text(
                                      posterName[0].toUpperCase(),
                                      style: const TextStyle(
                                        color: Color(0xFF2563EB),
                                        fontWeight: FontWeight.w800,
                                        fontSize: 17,
                                      ),
                                    )
                                  : null,
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    posterName,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 15,
                                      fontWeight: FontWeight.w700,
                                      color: Color(0xFF0F172A),
                                    ),
                                  ),
                                  const Text(
                                    'Task Poster • Verified',
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: Color(0xFF64748B),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            InkWell(
                              onTap: _callPoster,
                              borderRadius: BorderRadius.circular(12),
                              child: Container(
                                width: 44,
                                height: 44,
                                decoration: BoxDecoration(
                                  color: hasPhone
                                      ? const Color(0xFFECFDF5)
                                      : const Color(0xFFF1F5F9),
                                  borderRadius: BorderRadius.circular(12),
                                  border: Border.all(
                                    color: hasPhone
                                        ? const Color(0xFFA7F3D0)
                                        : const Color(0xFFE2E8F0),
                                  ),
                                ),
                                child: Icon(
                                  Icons.call_rounded,
                                  size: 20,
                                  color: hasPhone
                                      ? const Color(0xFF059669)
                                      : const Color(0xFF94A3B8),
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            InkWell(
                              onTap: () {
                                this.context.push(
                                  '/chat/${task.id}',
                                  extra: {
                                    'taskId': task.id,
                                    'taskTitle': task.title,
                                    'otherName': task.posterName,
                                    'otherRole': 'Task Poster',
                                    'otherPhone': task.posterPhone,
                                    'category': task.category,
                                    'budget': task.budget,
                                    'status': task.status,
                                    'isPoster': false,
                                  },
                                );
                              },
                              borderRadius: BorderRadius.circular(12),
                              child: Container(
                                width: 44,
                                height: 44,
                                decoration: BoxDecoration(
                                  color: const Color(0xFFEFF6FF),
                                  borderRadius: BorderRadius.circular(12),
                                  border: Border.all(
                                      color: const Color(0xFFBFDBFE)),
                                ),
                                child: const Icon(
                                  Icons.chat_bubble_outline_rounded,
                                  size: 20,
                                  color: Color(0xFF2563EB),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 12),

                      // ── Vehicle Service Details (NO Service Price) ────
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(20),
                          border: Border.all(color: const Color(0xFFE2E8F0)),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                const Text(
                                  'Vehicle Service Details',
                                  style: TextStyle(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w800,
                                    color: Color(0xFF0F172A),
                                  ),
                                ),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 10, vertical: 4),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFFEFF6FF),
                                    borderRadius: BorderRadius.circular(20),
                                  ),
                                  child: Text(
                                    vehicleType,
                                    style: const TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w700,
                                      color: Color(0xFF2563EB),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 12),
                            IntrinsicHeight(
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  Expanded(
                                    child: _buildVehicleSpecTile(
                                        'Vehicle & Model', brandModel),
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: _buildVehicleSpecTile(
                                        'Service', serviceName),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(height: 10),
                            IntrinsicHeight(
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  Expanded(
                                    child: _buildVehicleSpecTile(
                                        'Booked Slot', bookedSlot),
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: _buildVehicleSpecTile(
                                        'Material / Parts', material),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(height: 10),
                            Container(
                              width: double.infinity,
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 12, vertical: 10),
                              decoration: BoxDecoration(
                                color: const Color(0xFFFFFBEB),
                                borderRadius: BorderRadius.circular(12),
                                border: Border.all(
                                    color: const Color(0xFFFDE68A)),
                              ),
                              child: Text(
                                'Note: $note',
                                style: const TextStyle(
                                  fontSize: 12,
                                  color: Color(0xFF92400E),
                                  height: 1.4,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 14),

                      // ── Status / OTP / Actions ────────────────────────
                      if (_isPaymentReleased)
                        _buildPaymentReleasedBanner()
                      else if (_isVerifyPending || _proofSubmitted)
                        _buildHomeRepairOtpBanner(task)
                      else if (_isDone)
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                            color: const Color(0xFFECFDF5),
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(color: const Color(0xFFA7F3D0)),
                          ),
                          child: const Row(
                            children: [
                              Icon(Icons.check_circle_rounded,
                                  color: Color(0xFF059669)),
                              SizedBox(width: 10),
                              Text(
                                'Task Completed',
                                style: TextStyle(
                                  fontWeight: FontWeight.w800,
                                  color: Color(0xFF065F46),
                                ),
                              ),
                            ],
                          ),
                        ),

                      if (isActivePhase) ...[
                        if (!_hasReachedServiceLocation)
                          _buildBottomActionButton(
                            onPressed: busy
                                ? null
                                : () async {
                                    final messenger =
                                        ScaffoldMessenger.of(this.context);
                                    final tid = int.tryParse(task.id) ?? 0;
                                    if (tid > 0) {
                                      try {
                                        await PartnerApiService
                                            .markServiceReachedLocation(tid);
                                      } catch (e) {
                                        if (this.mounted) {
                                          messenger.showSnackBar(
                                            SnackBar(
                                              content: Text(
                                                  'Failed to notify poster: $e'),
                                              backgroundColor:
                                                  Colors.red.shade600,
                                            ),
                                          );
                                        }
                                        return;
                                      }
                                    }
                                    await _saveLocalDeliveryMilestone(
                                        'service_reached');
                                    if (this.mounted) {
                                      this._updateState(() =>
                                          _reachedServiceLocation = true);
                                      messenger.showSnackBar(
                                        const SnackBar(
                                          content: Text(
                                              'Notified poster that you reached the location!'),
                                          backgroundColor: Color(0xFF059669),
                                        ),
                                      );
                                    }
                                  },
                            icon: Icons.check_rounded,
                            label: 'Reach to Location',
                            color: const Color(0xFF059669),
                          )
                        else
                          _buildBottomActionButton(
                            onPressed: busy ? null : _markJobDone,
                            icon: Icons.task_alt_rounded,
                            label: 'Job Done',
                            color: const Color(0xFF16A34A),
                            loading: _submitting,
                          ),
                        const SizedBox(height: 10),
                        SizedBox(
                          width: double.infinity,
                          height: 48,
                          child: OutlinedButton(
                            onPressed: busy ? null : _releaseTask,
                            style: OutlinedButton.styleFrom(
                              foregroundColor: const Color(0xFFDC2626),
                              side: const BorderSide(
                                color: Color(0xFFFECACA),
                                width: 1.5,
                              ),
                              backgroundColor: Colors.white,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(14),
                              ),
                            ),
                            child: _abandoning
                                ? const SizedBox(
                                    width: 18,
                                    height: 18,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                      color: Color(0xFFDC2626),
                                    ),
                                  )
                                : const Text(
                                    'Release Task',
                                    style: TextStyle(
                                      fontSize: 14,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildVehicleSpecTile(String label, String value) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: const TextStyle(
              fontSize: 11,
              color: Color(0xFF64748B),
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 3),
          Text(
            value,
            style: const TextStyle(
              fontSize: 13,
              color: Color(0xFF0F172A),
              fontWeight: FontWeight.w700,
              height: 1.3,
            ),
          ),
        ],
      ),
    );
  }

  // ── Banner shown while waiting for poster to verify ───────────────────────
  List<Map<String, dynamic>> _parseStoreOrderItems(dynamic raw) {
    if (raw == null) return [];
    dynamic data = raw;
    if (raw is String && raw.trim().isNotEmpty) {
      try {
        data = jsonDecode(raw);
      } catch (_) {
        return [];
      }
    }
    if (data is List) {
      return data
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
    }
    return [];
  }

  String _effectiveDeliveryOtp(Task task) {
    return (task.storePickupOtp ?? '').trim();
  }

  Widget _buildDeliveryOrderSummaryStrip(Task task) {
    final bool isStore = task.isStoreDeliveryOrder && task.storeOrderId != null;
    final String catKey = Task.normalizeCategoryKey(task.category);
    final String badgeLabel = isStore
        ? 'Store Partner Order'
        : catKey == 'grocery'
            ? 'Grocery Delivery'
            : catKey == 'shopping'
                ? 'Shopping Delivery'
                : 'Express Delivery';
    final IconData badgeIcon = isStore
        ? Icons.storefront_rounded
        : catKey == 'grocery'
            ? Icons.local_grocery_store_rounded
            : catKey == 'shopping'
                ? Icons.shopping_bag_rounded
                : Icons.local_shipping_rounded;
    final Color accent = isStore
        ? const Color(0xFF15803D)
        : catKey == 'grocery' || catKey == 'shopping'
            ? const Color(0xFF0F766E)
            : const Color(0xFF2563EB);
    final Color bgTint = isStore
        ? const Color(0xFFDCFCE7)
        : catKey == 'grocery' || catKey == 'shopping'
            ? const Color(0xFFCCFBF1)
            : const Color(0xFFDBEAFE);

    final bool reached = _hasReachedStore(task);
    final bool pickedUp = _hasPickedUp(task);
    final bool otpVerified = isStore ? task.isStoreOtpVerified : pickedUp;
    final bool delivered = _isVerifyPending || _isDone;
    final String otp = _effectiveDeliveryOtp(task);

    Widget stepPill(String numLabel, String title,
        {required bool done, required bool active}) {
      return Expanded(
        child: Column(
          children: [
            Container(
              width: 26,
              height: 26,
              decoration: BoxDecoration(
                color: done
                    ? const Color(0xFF16A34A)
                    : active
                        ? const Color(0xFF3B43E6)
                        : const Color(0xFFE2E8F0),
                shape: BoxShape.circle,
              ),
              child: Center(
                child: done
                    ? const Icon(Icons.check_rounded,
                        size: 15, color: Colors.white)
                    : Text(
                        numLabel,
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w800,
                          color:
                              active ? Colors.white : const Color(0xFF64748B),
                        ),
                      ),
              ),
            ),
            const SizedBox(height: 4),
            Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 10.5,
                fontWeight: active || done ? FontWeight.w800 : FontWeight.w600,
                color: done
                    ? const Color(0xFF15803D)
                    : active
                        ? const Color(0xFF3B43E6)
                        : const Color(0xFF64748B),
              ),
            ),
          ],
        ),
      );
    }

    return Column(
      children: [
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: const Color(0xFFE2E8F0)),
            boxShadow: [
              BoxShadow(
                color: const Color(0xFF0F172A).withValues(alpha: 0.03),
                blurRadius: 8,
                offset: const Offset(0, 2),
              ),
            ],
          ),
          child: Column(
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Expanded(
                    child: Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 10, vertical: 5),
                          decoration: BoxDecoration(
                            color: bgTint,
                            borderRadius: BorderRadius.circular(20),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(badgeIcon, size: 14, color: accent),
                              const SizedBox(width: 5),
                              Text(
                                badgeLabel,
                                style: TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w800,
                                  color: accent,
                                ),
                              ),
                            ],
                          ),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 8, vertical: 4),
                          decoration: BoxDecoration(
                            color: const Color(0xFFF1F5F9),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Text(
                            isStore
                                ? 'Order #${task.storeOrderId}'
                                : 'Task #${task.id}',
                            style: const TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              color: Color(0xFF475569),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 10),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Text(
                        '₹${task.partnerNetPayout.toStringAsFixed(0)}',
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w900,
                          color: Color(0xFF15803D),
                        ),
                      ),
                      const Text(
                        'Your Payout',
                        style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w600,
                          color: Color(0xFF64748B),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 12),
              const Divider(height: 1, color: Color(0xFFF1F5F9)),
              const SizedBox(height: 12),
              Row(
                children: [
                  stepPill('1', isStore ? 'At Store' : 'At Pickup',
                      done: reached, active: !reached),
                  stepPill('2', 'OTP',
                      done: otpVerified && reached,
                      active: reached && !otpVerified),
                  stepPill('3', 'Picked Up',
                      done: pickedUp, active: reached && otpVerified && !pickedUp),
                  stepPill('4', 'Delivered',
                      done: delivered, active: pickedUp && !delivered),
                ],
              ),
            ],
          ),
        ),
        if (!delivered && isStore) ...[
          const SizedBox(height: 10),
          if (!reached)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
              decoration: BoxDecoration(
                color: const Color(0xFFFFFBEB),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: const Color(0xFFFDE68A)),
              ),
              child: const Row(
                children: [
                  Icon(Icons.lock_outline_rounded,
                      size: 18, color: Color(0xFFB45309)),
                  SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'Pickup OTP & Delivery Address unlock after you reach the store and tap "Reached to Store"',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: Color(0xFF92400E),
                      ),
                    ),
                  ),
                ],
              ),
            )
          else
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  colors: pickedUp || (isStore && otpVerified)
                      ? [const Color(0xFFDCFCE7), const Color(0xFFF0FDF4)]
                      : [const Color(0xFFEFF6FF), const Color(0xFFEEF2FF)],
                ),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(
                  color: pickedUp || (isStore && otpVerified)
                      ? const Color(0xFF16A34A)
                      : const Color(0xFF3B43E6),
                  width: 1.4,
                ),
              ),
              child: Row(
                children: [
                  Container(
                    width: 42,
                    height: 42,
                    decoration: BoxDecoration(
                      color: pickedUp || (isStore && otpVerified)
                          ? const Color(0xFF16A34A)
                          : const Color(0xFF3B43E6),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Icon(
                      pickedUp || (isStore && otpVerified)
                          ? Icons.verified_rounded
                          : Icons.pin_rounded,
                      color: Colors.white,
                      size: 22,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          otp.isEmpty
                              ? 'Pickup OTP: Loading...'
                              : pickedUp
                                  ? 'Order Picked Up • OTP $otp ✓'
                                  : (isStore && otpVerified)
                                      ? 'OTP $otp Verified ✓'
                                      : 'Pickup OTP: ${otp.split('').join(' ')}',
                          style: TextStyle(
                            fontSize: pickedUp ? 14.5 : 18,
                            fontWeight: FontWeight.w900,
                            letterSpacing: pickedUp ? 0.2 : 1.0,
                            color: pickedUp || (isStore && otpVerified)
                                ? const Color(0xFF15803D)
                                : const Color(0xFF1E3A8A),
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          otp.isEmpty
                              ? 'Tap refresh icon at top-right if OTP does not appear'
                              : pickedUp
                                  ? 'Navigate to delivery address & upload proof photo'
                                  : (isStore && otpVerified)
                                      ? 'Tap "Order Picked Up" below to start delivery'
                                      : 'Share this 4-digit OTP with Store Partner',
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                            color: pickedUp || (isStore && otpVerified)
                                ? const Color(0xFF166534)
                                : const Color(0xFF3730A3),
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

  Widget _buildStoreOrderDeliveryCard(Task task) {
    final storeName = task.storeOrderName ?? 'Partner Store';
    final storeAddr = (task.storeOrderAddress ?? '').trim().isNotEmpty
        ? task.storeOrderAddress!.trim()
        : (task.pickupAddress ?? '');
    final storePhone = (task.storeOrderPhone ?? '').trim();
    final otp = (task.storePickupOtp ?? '').trim();
    final isPacked = task.isStoreOrderPacked;
    final isReachedStore = task.isDeliveryReachedStore;
    final isOtpVerified = task.isStoreOtpVerified;
    final isPickedUp = task.isStoreOrderPickedUp;
    final isDone = _isDone;
    final items = _parseStoreOrderItems(task.storeItemsJson);
    final itemsTotal = task.storeItemsTotal ?? 0.0;

    final statusLabel = isDone
        ? 'Delivered'
        : isPickedUp
            ? 'Order Picked Up • Out for Delivery'
            : isOtpVerified
                ? 'OTP Verified • Tap Order Picked Up'
                : isReachedStore
                    ? 'At Store • Share Pickup OTP'
                    : isPacked
                        ? 'Packed • Head to Store'
                        : 'Accepted • Packing';

    final statusColor = (isPickedUp || isOtpVerified || isDone)
        ? const Color(0xFF15803D)
        : const Color(0xFF1D4ED8);
    final statusBg = (isPickedUp || isOtpVerified || isDone)
        ? const Color(0xFFDCFCE7)
        : const Color(0xFFDBEAFE);

    Widget stepRow(String title, String sub, {required bool done, bool active = false}) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Row(
          children: [
            Container(
              width: 22,
              height: 22,
              decoration: BoxDecoration(
                color: done
                    ? const Color(0xFF16A34A)
                    : active
                        ? const Color(0xFF2563EB)
                        : const Color(0xFFE2E8F0),
                shape: BoxShape.circle,
              ),
              child: Icon(
                done ? Icons.check_rounded : Icons.circle,
                size: done ? 14 : 8,
                color: done || active ? Colors.white : const Color(0xFF94A3B8),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w800,
                      color: done || active
                          ? const Color(0xFF0F172A)
                          : const Color(0xFF64748B),
                    ),
                  ),
                  Text(
                    sub,
                    style: const TextStyle(
                      fontSize: 11.5,
                      color: Color(0xFF64748B),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      );
    }

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: const Color(0xFFE2E8F0), width: 1.2),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFF0F172A).withValues(alpha: 0.04),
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
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      storeName,
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w900,
                        color: Color(0xFF0F172A),
                      ),
                    ),
                    if (storeAddr.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(
                        storeAddr,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 12,
                          color: Color(0xFF64748B),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              if (storePhone.isNotEmpty)
                IconButton(
                  tooltip: 'Call Store',
                  onPressed: () async {
                    final uri = Uri.parse('tel:$storePhone');
                    if (await canLaunchUrl(uri)) await launchUrl(uri);
                  },
                  icon: const Icon(Icons.call_rounded, color: Color(0xFF16A34A)),
                ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                decoration: BoxDecoration(
                  color: statusBg,
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Text(
                  statusLabel,
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w800,
                    color: statusColor,
                  ),
                ),
              ),
              const Spacer(),
              Text(
                'Order #${task.storeOrderId}',
                style: const TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  color: Color(0xFF64748B),
                ),
              ),
            ],
          ),
          if (!isPickedUp && isReachedStore && otp.isNotEmpty) ...[
            const SizedBox(height: 12),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 16),
              decoration: BoxDecoration(
                color: isOtpVerified
                    ? const Color(0xFFDCFCE7)
                    : const Color(0xFFEFF6FF),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: isOtpVerified
                      ? const Color(0xFF16A34A)
                      : const Color(0xFF3B82F6),
                  width: 1.4,
                ),
              ),
              child: Column(
                children: [
                  Text(
                    isOtpVerified ? 'OTP Verified ✓' : 'Pickup OTP: $otp',
                    style: TextStyle(
                      fontWeight: FontWeight.w900,
                      fontSize: 22,
                      color: isOtpVerified
                          ? const Color(0xFF15803D)
                          : const Color(0xFF0F172A),
                      letterSpacing: 1.2,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    isOtpVerified
                        ? 'Store Partner verified OTP • Tap "Order Picked Up" below'
                        : 'Share this 4-digit OTP with Store Partner to verify order',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: isOtpVerified
                          ? const Color(0xFF15803D)
                          : const Color(0xFF475569),
                    ),
                  ),
                ],
              ),
            ),
          ] else if (!isPickedUp && !isReachedStore) ...[
            const SizedBox(height: 10),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 12),
              decoration: BoxDecoration(
                color: const Color(0xFFF8FAFC),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: const Color(0xFFE2E8F0)),
              ),
              child: const Text(
                'Tap "Reached to Store" at the shop to reveal Pickup OTP & Delivery Address',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: Color(0xFF475569),
                ),
              ),
            ),
          ],
          const SizedBox(height: 14),
          if (task.storeOrders != null && task.storeOrders!.length > 1) ...[
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              margin: const EdgeInsets.only(bottom: 14),
              decoration: BoxDecoration(
                color: const Color(0xFFF8FAFC),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: const Color(0xFFE2E8F0)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.route_rounded,
                          size: 16, color: Color(0xFF2563EB)),
                      const SizedBox(width: 6),
                      Text(
                        'Pickup Stops (${task.storeOrders!.length} Stores)',
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w800,
                          color: Color(0xFF0F172A),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  ...() {
                    final sorted = List<Map<String, dynamic>>.from(
                        task.storeOrders!)
                      ..sort((a, b) =>
                          ((a['stop_sequence'] as num?)?.toInt() ?? 1)
                              .compareTo(
                                  (b['stop_sequence'] as num?)?.toInt() ?? 1));
                    final activeIdx = sorted.indexWhere((so) {
                      final st =
                          (so['status'] ?? '').toString().toLowerCase();
                      return st != 'picked_up' && st != 'delivered';
                    });
                    return sorted.asMap().entries.map((entry) {
                      final idx = entry.key;
                      final so = entry.value;
                      final seq = (so['stop_sequence'] as num?)?.toInt() ??
                          (idx + 1);
                      final sName =
                          (so['store_name'] ?? 'Store #$seq').toString();
                      final sAddr = (so['store_address'] ?? '').toString();
                      final sStatus =
                          (so['status'] ?? '').toString().toLowerCase();
                      final sItemsTotal =
                          (so['items_total'] as num?)?.toDouble() ?? 0.0;
                      final sOtp = (so['pickup_otp'] ?? '').toString().trim();
                      final sLat = (so['store_lat'] as num?)?.toDouble();
                      final sLng = (so['store_lng'] as num?)?.toDouble();
                      final stopPickedUp =
                          sStatus == 'picked_up' || sStatus == 'delivered';
                      final isActiveStop = idx == activeIdx;
                      return Container(
                        margin: const EdgeInsets.only(bottom: 8),
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: stopPickedUp
                                ? const Color(0xFF86EFAC)
                                : isActiveStop
                                    ? const Color(0xFF3B82F6)
                                    : const Color(0xFFE2E8F0),
                            width: isActiveStop ? 1.4 : 1.0,
                          ),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    'Stop $seq • $sName',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.w800,
                                      color: Color(0xFF0F172A),
                                    ),
                                  ),
                                ),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 8, vertical: 3),
                                  decoration: BoxDecoration(
                                    color: stopPickedUp
                                        ? const Color(0xFFDCFCE7)
                                        : isActiveStop
                                            ? const Color(0xFFDBEAFE)
                                            : const Color(0xFFF1F5F9),
                                    borderRadius: BorderRadius.circular(10),
                                  ),
                                  child: Text(
                                    stopPickedUp
                                        ? '✅ Picked Up'
                                        : isActiveStop
                                            ? 'Next Stop'
                                            : 'Queued',
                                    style: TextStyle(
                                      fontSize: 10.5,
                                      fontWeight: FontWeight.w800,
                                      color: stopPickedUp
                                          ? const Color(0xFF15803D)
                                          : isActiveStop
                                              ? const Color(0xFF1D4ED8)
                                              : const Color(0xFF64748B),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            if (isActiveStop) ...[
                              if (sAddr.isNotEmpty) ...[
                                const SizedBox(height: 4),
                                Text(
                                  sAddr,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 11.5,
                                    color: Color(0xFF64748B),
                                  ),
                                ),
                              ],
                              const SizedBox(height: 6),
                              Row(
                                children: [
                                  if (sItemsTotal > 0)
                                    Text(
                                      'Items: ₹${sItemsTotal.toStringAsFixed(0)}',
                                      style: const TextStyle(
                                        fontSize: 11.5,
                                        fontWeight: FontWeight.w700,
                                        color: Color(0xFF0F172A),
                                      ),
                                    ),
                                  if (sOtp.isNotEmpty && isReachedStore) ...[
                                    const SizedBox(width: 10),
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 8, vertical: 2),
                                      decoration: BoxDecoration(
                                        color: const Color(0xFFEFF6FF),
                                        borderRadius: BorderRadius.circular(8),
                                      ),
                                      child: Text(
                                        'OTP: $sOtp',
                                        style: const TextStyle(
                                          fontSize: 11.5,
                                          fontWeight: FontWeight.w900,
                                          color: Color(0xFF1D4ED8),
                                        ),
                                      ),
                                    ),
                                  ],
                                  const Spacer(),
                                  if (sLat != null && sLng != null)
                                    TextButton.icon(
                                      style: TextButton.styleFrom(
                                        padding: const EdgeInsets.symmetric(
                                            horizontal: 8, vertical: 4),
                                        minimumSize: Size.zero,
                                        tapTargetSize:
                                            MaterialTapTargetSize.shrinkWrap,
                                      ),
                                      onPressed: () async {
                                        final uri = Uri.parse(
                                            'https://www.google.com/maps/dir/?api=1&destination=$sLat,$sLng');
                                        if (await canLaunchUrl(uri)) {
                                          await launchUrl(uri,
                                              mode: LaunchMode
                                                  .externalApplication);
                                        }
                                      },
                                      icon: const Icon(
                                          Icons.navigation_rounded,
                                          size: 14),
                                      label: const Text(
                                        'Navigate',
                                        style: TextStyle(
                                          fontSize: 11.5,
                                          fontWeight: FontWeight.w800,
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                            ],
                          ],
                        ),
                      );
                    });
                  }(),
                ],
              ),
            ),
          ],
          stepRow(
            '1. Reached to Store',
            isReachedStore
                ? 'Arrived at $storeName'
                : 'Navigate to $storeName & tap Reached to Store',
            done: isReachedStore || isPickedUp || isDone,
            active: !isReachedStore && !isPickedUp && !isDone,
          ),
          stepRow(
            '2. Share Pickup OTP',
            isOtpVerified
                ? 'OTP verified by Store Partner ✓'
                : isReachedStore
                    ? 'Show Pickup OTP $otp to Store Partner'
                    : 'Unlocks after Reached to Store',
            done: isOtpVerified || isPickedUp || isDone,
            active: isReachedStore && !isOtpVerified,
          ),
          stepRow(
            '3. Order Picked Up',
            isPickedUp
                ? 'Collected from store — head to delivery address'
                : isOtpVerified
                    ? 'Tap "Order Picked Up" below'
                    : 'Waiting for OTP verification',
            done: isPickedUp || isDone,
            active: isOtpVerified && !isPickedUp,
          ),
          stepRow(
            '4. Delivered to Customer',
            'Upload delivery proof photo & tap Delivered',
            done: isDone,
            active: isPickedUp && !isDone,
          ),
          if (items.isNotEmpty) ...[
            const Divider(height: 18, color: Color(0xFFE2E8F0)),
            const Text(
              'Order Items',
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w800,
                color: Color(0xFF0F172A),
              ),
            ),
            const SizedBox(height: 6),
            ...items.map((it) {
              final qty = it['quantity'] ?? it['qty'] ?? 1;
              final name = (it['name'] ?? 'Item').toString();
              final unit = (it['unit'] ?? '').toString();
              final price = (it['lineTotal'] ?? it['price'] ?? 0).toString();
              return Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        '${qty}x $name${unit.isNotEmpty ? " ($unit)" : ""}',
                        style: const TextStyle(
                          fontSize: 12.5,
                          color: Color(0xFF334155),
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    Text(
                      '₹$price',
                      style: const TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                        color: Color(0xFF0F172A),
                      ),
                    ),
                  ],
                ),
              );
            }),
            if (itemsTotal > 0) ...[
              const SizedBox(height: 4),
              Row(
                children: [
                  const Text(
                    'Items Subtotal (Prepaid)',
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                      color: Color(0xFF64748B),
                    ),
                  ),
                  const Spacer(),
                  Text(
                    '₹${itemsTotal.toStringAsFixed(0)}',
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w900,
                      color: Color(0xFF0F172A),
                    ),
                  ),
                ],
              ),
            ],
          ],
        ],
      ),
    );
  }

  Widget _buildPhotographyTwoStageMilestonesCard(Task task, bool busy) {
    final totalNet = task.partnerNetPayout;
    final stage1Net = task.stage1PartnerNet ?? (totalNet * 0.5);
    final stage2Net = (totalNet - stage1Net).clamp(0.0, totalNet);
    final s1Done = task.isStage1Released;
    final commTier = Task.commissionTierLabel(task.category, task.totalTaskValue);

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: s1Done ? const Color(0xFF86EFAC) : const Color(0xFFC7D2FE),
          width: 1.3,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(7),
                decoration: BoxDecoration(
                  color: const Color(0xFFEEF2FF),
                  borderRadius: BorderRadius.circular(9),
                ),
                child: const Icon(Icons.camera_alt_rounded,
                    size: 17, color: Color(0xFF4F46E5)),
              ),
              const SizedBox(width: 8),
              const Expanded(
                child: Text(
                  '2-Stage Photography Escrow',
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w800,
                    color: Color(0xFF0F172A),
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: const Color(0xFFF1F5F9),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Text(
                  'Fee: $commTier',
                  style: const TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w700,
                    color: Color(0xFF334155),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: s1Done ? const Color(0xFFF0FDF4) : const Color(0xFFF8FAFC),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color:
                    s1Done ? const Color(0xFF4ADE80) : const Color(0xFFE2E8F0),
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      s1Done
                          ? Icons.check_circle_rounded
                          : Icons.looks_one_rounded,
                      size: 17,
                      color: s1Done
                          ? const Color(0xFF16A34A)
                          : const Color(0xFF4F46E5),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        'Stage 1: On-Site Shoot (₹${stage1Net.toStringAsFixed(0)} net)',
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w800,
                          color: Color(0xFF0F172A),
                        ),
                      ),
                    ),
                    if (s1Done)
                      const Text(
                        'PAID ✓',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w900,
                          color: Color(0xFF16A34A),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 5),
                if (s1Done)
                  Text(
                    '₹${stage1Net.toStringAsFixed(0)} credited to your wallet. Now edit and deliver the cloud gallery link below for Stage 2.',
                    style: const TextStyle(
                      fontSize: 11.5,
                      color: Color(0xFF166534),
                      height: 1.35,
                    ),
                  )
                else ...[
                  const Text(
                    'After wrapping the on-site shoot, ask Poster for the 4-digit Shoot OTP to unlock your first 50% payout.',
                    style: TextStyle(
                      fontSize: 11.5,
                      color: Color(0xFF475569),
                      height: 1.35,
                    ),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _stage1OtpCtrl,
                          keyboardType: TextInputType.number,
                          maxLength: 4,
                          decoration: InputDecoration(
                            counterText: '',
                            hintText: '4-digit Shoot OTP',
                            isDense: true,
                            contentPadding: const EdgeInsets.symmetric(
                                horizontal: 12, vertical: 10),
                            filled: true,
                            fillColor: Colors.white,
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(10),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      ElevatedButton(
                        onPressed: (_verifyingStage1Otp || busy)
                            ? null
                            : () => _verifyPhotographyStage1Otp(task),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFF4F46E5),
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(
                              horizontal: 14, vertical: 11),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10),
                          ),
                        ),
                        child: _verifyingStage1Otp
                            ? const SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: Colors.white,
                                ),
                              )
                            : const Text(
                                'Claim 50%',
                                style: TextStyle(
                                    fontWeight: FontWeight.w700, fontSize: 13),
                              ),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 10),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color:
                  s1Done ? const Color(0xFFF0F9FF) : const Color(0xFFF8FAFC),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color:
                    s1Done ? const Color(0xFFBAE6FD) : const Color(0xFFE2E8F0),
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      Icons.looks_two_rounded,
                      size: 17,
                      color: s1Done
                          ? const Color(0xFF0284C7)
                          : const Color(0xFF94A3B8),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        'Stage 2: Edited Gallery Link (₹${stage2Net.toStringAsFixed(0)} net)',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w800,
                          color: s1Done
                              ? const Color(0xFF0C4A6E)
                              : const Color(0xFF64748B),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  s1Done
                      ? 'Paste your Google Drive / Dropbox / Cloud Gallery link below (+ optional preview photo) to claim remaining 50%.'
                      : 'Complete Stage 1 OTP above to unlock gallery delivery & Stage 2 payout.',
                  style: TextStyle(
                    fontSize: 11.5,
                    color: s1Done
                        ? const Color(0xFF075985)
                        : const Color(0xFF94A3B8),
                    height: 1.35,
                  ),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: _galleryLinkCtrl,
                  enabled: s1Done && !busy,
                  keyboardType: TextInputType.url,
                  decoration: InputDecoration(
                    hintText:
                        'https://drive.google.com/... (Edited Photos Link)',
                    isDense: true,
                    contentPadding: const EdgeInsets.symmetric(
                        horizontal: 12, vertical: 10),
                    filled: true,
                    fillColor: Colors.white,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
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

  Widget _buildHomeRepairOtpBanner(Task task) {
    final otp = (task.jobDoneOtp ?? _jobDoneOtpLocal ?? '').trim();
    final otpVerified = task.isJobOtpVerified;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: otpVerified ? const Color(0xFFF0FDF4) : const Color(0xFFEFF6FF),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: otpVerified ? const Color(0xFF86EFAC) : const Color(0xFF93C5FD),
          width: 1.4,
        ),
      ),
      child: Column(
        children: [
          Icon(
            otpVerified ? Icons.verified_rounded : Icons.lock_clock_rounded,
            color: otpVerified ? const Color(0xFF16A34A) : const Color(0xFF1D4ED8),
            size: 32,
          ),
          const SizedBox(height: 8),
          Text(
            otpVerified ? 'OTP Verified by Poster' : 'Unique Task OTP',
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w800,
              color: otpVerified ? const Color(0xFF15803D) : const Color(0xFF1E3A8A),
            ),
          ),
          if (!otpVerified) ...[
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: const Color(0xFFBFDBFE)),
              ),
              child: Text(
                otp.isNotEmpty ? otp : '----',
                style: const TextStyle(
                  fontSize: 32,
                  fontWeight: FontWeight.w900,
                  letterSpacing: 8,
                  color: Color(0xFF0F172A),
                ),
              ),
            ),
            const SizedBox(height: 10),
            const Text(
              'Share this unique OTP with the Poster to verify job completion and proceed to payment.',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 12.5,
                color: Color(0xFF1E40AF),
                height: 1.4,
              ),
            ),
          ] else ...[
            const SizedBox(height: 6),
            const Text(
              'Waiting for Poster to complete payment via Razorpay. Once payment is received, "Mark as Completed" will appear below.',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 12.5,
                color: Color(0xFF166534),
                height: 1.4,
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildDeliveryOtpInputCard(Task task) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFF3B43E6), width: 1.2),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            _isStoreOrder(task)
                ? (task.hasDeliveryOtp
                    ? 'Poster Verified Proof ✓ — Enter Delivery OTP'
                    : 'Enter 4-Digit Delivery OTP from Poster')
                : 'Enter 4-Digit Pickup OTP from Poster',
            style: const TextStyle(
              fontSize: 13.5,
              fontWeight: FontWeight.w800,
              color: Color(0xFF0F172A),
            ),
          ),
          const SizedBox(height: 4),
          Text(
            !_isStoreOrder(task)
                ? 'Ask the Poster for the 4-digit Pickup OTP shown on their screen to unlock the drop location.'
                : (task.hasDeliveryOtp
                    ? 'Ask the Poster for the 4-digit Delivery OTP shown on their screen to complete & release your payout.'
                    : 'Once the Poster taps Verified on your proof photo, enter their 4-digit Delivery OTP below to auto-release payout.'),
            style: const TextStyle(
              fontSize: 11.5,
              color: Color(0xFF475569),
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _deliveryOtpCtrl,
                  keyboardType: TextInputType.number,
                  maxLength: 4,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w900,
                    letterSpacing: 6,
                  ),
                  decoration: InputDecoration(
                    counterText: '',
                    hintText: '4-digit OTP',
                    hintStyle: const TextStyle(
                      fontSize: 13,
                      letterSpacing: 0,
                      fontWeight: FontWeight.w500,
                    ),
                    contentPadding: const EdgeInsets.symmetric(
                        horizontal: 12, vertical: 10),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              ElevatedButton(
                onPressed: _verifyingDeliveryOtp
                    ? null
                    : () {
                        final tid = int.tryParse(task.id);
                        if (tid != null) _verifyDeliveryOtp(tid);
                      },
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF16A34A),
                  foregroundColor: Colors.white,
                  minimumSize: const Size(0, 48),
                  padding: const EdgeInsets.symmetric(
                      horizontal: 18, vertical: 12),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
                child: _verifyingDeliveryOtp
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : const Text(
                        'Verify OTP',
                        style: TextStyle(fontWeight: FontWeight.w800),
                      ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildWaitingBanner(Task task) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.warning.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(14),
        border:
            Border.all(color: AppColors.warning.withValues(alpha: 0.3)),
      ),
      child: Column(
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: AppColors.warning.withValues(alpha: 0.15),
                  shape: BoxShape.circle,
                ),
                child: const Icon(Icons.hourglass_empty_rounded,
                    color: AppColors.warning, size: 24),
              ),
              const SizedBox(width: 12),
              const Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Waiting for Verification',
                      style: TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 14,
                          color: AppColors.dark),
                    ),
                    SizedBox(height: 2),
                    Text(
                      'Your proof has been submitted. The poster will verify it and your payout will be released automatically.',
                      style: TextStyle(
                          color: AppColors.gray,
                          fontSize: 12,
                          height: 1.4),
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (((_isStoreOrder(task) && _hasReachedDelivery(task)) ||
                  (task.isDeliveryCategory && !_isStoreOrder(task))) &&
              !task.isDeliveryOtpVerified &&
              !_isDone) ...[
            const SizedBox(height: 14),
            _buildDeliveryOtpInputCard(task),
          ],
          if (task.completionProof != null &&
              task.completionProof!.isNotEmpty) ...[  // proof stored as base64 data URI or URL
            const SizedBox(height: 12),
            _buildProofFrame(
              child: _buildProofImage(task.completionProof!),
            ),
            const SizedBox(height: 6),
            const Text('Submitted proof photo',
                style:
                    TextStyle(color: AppColors.gray, fontSize: 11)),
          ] else if (_submittedProofPath != null) ...[
            const SizedBox(height: 12),
            _buildProofFrame(
              child: Image.file(
                File(_submittedProofPath!),
                width: double.infinity,
                height: double.infinity,
                fit: BoxFit.contain,
                gaplessPlayback: true,
                errorBuilder: (_, __, ___) => _proofErrorWidget(),
              ),
            ),
            const SizedBox(height: 6),
            const Text('Submitted proof photo',
                style:
                    TextStyle(color: AppColors.gray, fontSize: 11)),
          ],
        ],
      ),
    );
  }
}
