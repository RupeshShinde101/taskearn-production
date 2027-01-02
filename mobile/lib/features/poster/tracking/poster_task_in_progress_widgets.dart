part of 'poster_task_in_progress_screen.dart';

class _RevisionDialog extends StatefulWidget {
  final Future<bool> Function(String note) onSubmit;
  const _RevisionDialog({required this.onSubmit});

  @override
  State<_RevisionDialog> createState() => _RevisionDialogState();
}

class _RevisionDialogState extends State<_RevisionDialog> {
  final _ctrl = TextEditingController();
  bool _sending = false;

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final note = _ctrl.text.trim();
    if (note.isEmpty || _sending) return;
    setState(() => _sending = true);
    final ok = await widget.onSubmit(note);
    if (!mounted) return;
    Navigator.pop(context, ok);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Request Revision'),
      content: TextField(
        controller: _ctrl,
        maxLines: 3,
        autofocus: true,
        decoration: const InputDecoration(
          hintText: 'Explain what changes or fixes you need...',
          border: OutlineInputBorder(),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _sending ? null : () => Navigator.pop(context, false),
          child: const Text('Cancel'),
        ),
        ElevatedButton(
          onPressed: _sending ? null : _send,
          child: _sending
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Text('Send Feedback'),
        ),
      ],
    );
  }
}

/// Animated live rider map marker (pulsing radar ring + crisp white/emerald
/// badge + floating helper first-name pill).
class _LiveHelperMapMarker extends StatefulWidget {
  final String label;
  const _LiveHelperMapMarker({required this.label});

  @override
  State<_LiveHelperMapMarker> createState() => _LiveHelperMapMarkerState();
}

class _LiveHelperMapMarkerState extends State<_LiveHelperMapMarker>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulseCtrl;

  @override
  void initState() {
    super.initState();
    _pulseCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1600),
    )..repeat();
  }

  @override
  void dispose() {
    _pulseCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tag = widget.label.trim().isNotEmpty ? widget.label.trim() : 'Helper';
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        // Floating name pill above marker
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
          decoration: BoxDecoration(
            color: const Color(0xFF0F172A),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: Colors.white, width: 1.2),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.22),
                blurRadius: 4,
                offset: const Offset(0, 1),
              ),
            ],
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 5.5,
                height: 5.5,
                decoration: const BoxDecoration(
                  color: Color(0xFF22C55E),
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: 4),
              Flexible(
                child: Text(
                  tag,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 9.5,
                    fontWeight: FontWeight.w800,
                    height: 1.1,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 2),
        // Animated pulsing radar halo + crisp white/emerald rider icon
        SizedBox(
          width: 54,
          height: 54,
          child: Stack(
            alignment: Alignment.center,
            children: [
              AnimatedBuilder(
                animation: _pulseCtrl,
                builder: (_, __) {
                  final t = _pulseCtrl.value;
                  final size = 34.0 + (20.0 * t);
                  return Container(
                    width: size,
                    height: size,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: const Color(0xFF10B981)
                          .withValues(alpha: (1.0 - t) * 0.42),
                    ),
                  );
                },
              ),
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: Colors.white,
                  shape: BoxShape.circle,
                  border:
                      Border.all(color: const Color(0xFF059669), width: 2.8),
                  boxShadow: [
                    BoxShadow(
                      color: const Color(0xFF059669).withValues(alpha: 0.35),
                      blurRadius: 8,
                      offset: const Offset(0, 2),
                    ),
                  ],
                ),
                child: const Icon(
                  Icons.moped_rounded,
                  color: Color(0xFF059669),
                  size: 21,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _StoreOrderTimelineCard extends StatefulWidget {
  final Task task;
  final String helperName;
  final bool hasAssignedPartner;

  const _StoreOrderTimelineCard({
    required this.task,
    required this.helperName,
    required this.hasAssignedPartner,
  });

  @override
  State<_StoreOrderTimelineCard> createState() =>
      _StoreOrderTimelineCardState();
}

class _StoreOrderTimelineCardState extends State<_StoreOrderTimelineCard>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulseCtrl;
  bool _expanded = false;

  @override
  void initState() {
    super.initState();
    _pulseCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1100),
    )..repeat(reverse: true);
  }

  @override
  void dispose() {
    _pulseCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final task = widget.task;
    final helperName = widget.helperName;
    final hasAssignedPartner = widget.hasAssignedPartner;
    final storeName = task.storeOrderName ?? 'Partner Store';
    final isPacked = task.isStoreOrderPacked;
    final reachedStore = task.isDeliveryReachedStore;
    final pickedUp = task.isStoreOrderPickedUp;
    final delivered = task.status == 'completed' ||
        task.status == 'verify_pending' ||
        task.status == 'paid' ||
        task.status == 'payment_released' ||
        task.status == 'done';

    final steps = <({
      String shortLabel,
      String title,
      String subtitle,
      bool done,
      bool active,
      IconData icon,
    })>[
      (
        shortLabel: 'Packed',
        title: isPacked ? 'Order is packed' : 'Packing order',
        subtitle: isPacked
            ? '$storeName packed your items'
            : '$storeName is packing your items',
        done: isPacked,
        active: !isPacked && task.storeOrderStatus != 'pending_store_acceptance',
        icon: Icons.inventory_2_rounded,
      ),
      (
        shortLabel: 'Assigned',
        title: hasAssignedPartner ? 'Partner assigned' : 'Finding partner',
        subtitle: hasAssignedPartner
            ? '$helperName is on the way to $storeName'
            : 'Notifying nearby delivery partners',
        done: hasAssignedPartner,
        active: !hasAssignedPartner &&
            task.storeOrderStatus != 'pending_store_acceptance',
        icon: Icons.person_pin_circle_rounded,
      ),
      (
        shortLabel: 'At Store',
        title: 'Reached store',
        subtitle: reachedStore
            ? '$helperName arrived at $storeName'
            : 'Partner heading to $storeName',
        done: reachedStore,
        active: hasAssignedPartner && !reachedStore,
        icon: Icons.storefront_rounded,
      ),
      (
        shortLabel: 'Picked Up',
        title: pickedUp ? 'Order picked up' : 'Store handover',
        subtitle: pickedUp
            ? 'On the way to your delivery location'
            : 'Verifying pickup OTP at store',
        done: pickedUp,
        active: reachedStore && !pickedUp,
        icon: Icons.local_shipping_rounded,
      ),
      (
        shortLabel: 'Delivered',
        title: 'Delivered & Verify',
        subtitle: delivered
            ? 'Order arrived — verify proof & share OTP'
            : 'Proof & OTP verification on arrival',
        done: delivered,
        active: pickedUp && !delivered,
        icon: Icons.verified_rounded,
      ),
    ];

    int activeIdx = steps.indexWhere((s) => s.active);
    if (activeIdx == -1) {
      activeIdx = delivered ? steps.length - 1 : 0;
    }
    final current = steps[activeIdx];
    final doneCount = steps.where((s) => s.done).length;
    final progress = (doneCount / steps.length).clamp(0.15, 1.0);

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          InkWell(
            onTap: () => setState(() => _expanded = !_expanded),
            borderRadius: BorderRadius.circular(10),
            child: Row(
              children: [
                AnimatedBuilder(
                  animation: _pulseCtrl,
                  builder: (_, __) => Container(
                    width: 32,
                    height: 32,
                    decoration: BoxDecoration(
                      color: const Color(0xFF059669)
                          .withValues(alpha: 0.10 + (_pulseCtrl.value * 0.14)),
                      shape: BoxShape.circle,
                    ),
                    child: Icon(current.icon,
                        color: const Color(0xFF059669), size: 17),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: AnimatedSwitcher(
                    duration: const Duration(milliseconds: 300),
                    child: Column(
                      key: ValueKey('${current.title}-$doneCount'),
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          current.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w800,
                            color: Color(0xFF0F172A),
                          ),
                        ),
                        Text(
                          current.subtitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 11.5,
                            color: Color(0xFF64748B),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: const Color(0xFFECFDF5),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        '$doneCount/${steps.length}',
                        style: const TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w800,
                          color: Color(0xFF059669),
                        ),
                      ),
                      const SizedBox(width: 2),
                      Icon(
                        _expanded
                            ? Icons.keyboard_arrow_up_rounded
                            : Icons.keyboard_arrow_down_rounded,
                        size: 16,
                        color: const Color(0xFF059669),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: TweenAnimationBuilder<double>(
              tween: Tween(begin: 0, end: progress),
              duration: const Duration(milliseconds: 500),
              curve: Curves.easeOutCubic,
              builder: (_, val, __) => LinearProgressIndicator(
                value: val,
                minHeight: 5,
                backgroundColor: const Color(0xFFE2E8F0),
                valueColor:
                    const AlwaysStoppedAnimation<Color>(Color(0xFF059669)),
              ),
            ),
          ),
          const SizedBox(height: 6),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: steps.map((s) {
              final c = s.done
                  ? const Color(0xFF059669)
                  : s.active
                      ? const Color(0xFF2563EB)
                      : const Color(0xFF94A3B8);
              return Expanded(
                child: Text(
                  s.shortLabel,
                  textAlign: TextAlign.center,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 10,
                    fontWeight:
                        s.done || s.active ? FontWeight.w800 : FontWeight.w500,
                    color: c,
                  ),
                ),
              );
            }).toList(),
          ),
          AnimatedCrossFade(
            duration: const Duration(milliseconds: 250),
            crossFadeState: _expanded
                ? CrossFadeState.showSecond
                : CrossFadeState.showFirst,
            firstChild: const SizedBox.shrink(),
            secondChild: Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Column(
                children: steps.map((s) {
                  final color = s.done
                      ? const Color(0xFF059669)
                      : s.active
                          ? const Color(0xFF2563EB)
                          : const Color(0xFF94A3B8);
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: Row(
                      children: [
                        Icon(
                          s.done
                              ? Icons.check_circle_rounded
                              : Icons.radio_button_checked_rounded,
                          size: 16,
                          color: color,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            '${s.title} — ${s.subtitle}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: s.done || s.active
                                  ? FontWeight.w700
                                  : FontWeight.w500,
                              color: s.done || s.active
                                  ? const Color(0xFF0F172A)
                                  : const Color(0xFF64748B),
                            ),
                          ),
                        ),
                      ],
                    ),
                  );
                }).toList(),
              ),
            ),
          ),
          if (task.storeOrders != null && task.storeOrders!.length > 1) ...[
            const Divider(height: 18, color: Color(0xFFE2E8F0)),
            Row(
              children: [
                const Icon(Icons.store_mall_directory_rounded,
                    size: 16, color: Color(0xFF2563EB)),
                const SizedBox(width: 6),
                Text(
                  'Store Pickups (${task.storeOrders!.length} Stops)',
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w800,
                    color: Color(0xFF0F172A),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            ...task.storeOrders!.map((so) {
              final seq = so['stop_sequence'] ?? 1;
              final sName = (so['store_name'] ?? 'Store #$seq').toString();
              final sStatus = (so['status'] ?? 'pending_store_acceptance')
                  .toString()
                  .toLowerCase();
              final (label, fg, bg) = switch (sStatus) {
                'picked_up' || 'delivered' => (
                    'Picked Up ✅',
                    const Color(0xFF15803D),
                    const Color(0xFFDCFCE7)
                  ),
                'otp_verified' => (
                    'OTP Verified',
                    const Color(0xFF15803D),
                    const Color(0xFFDCFCE7)
                  ),
                'delivery_reached_store' => (
                    'Rider at Store',
                    const Color(0xFF1D4ED8),
                    const Color(0xFFDBEAFE)
                  ),
                'packed' => (
                    'Packed',
                    const Color(0xFF1D4ED8),
                    const Color(0xFFDBEAFE)
                  ),
                'accepted_packing' => (
                    'Packing',
                    const Color(0xFFB45309),
                    const Color(0xFFFEF3C7)
                  ),
                _ => (
                    'Waiting',
                    const Color(0xFF64748B),
                    const Color(0xFFF1F5F9)
                  ),
              };
              return Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Row(
                  children: [
                    Container(
                      width: 20,
                      height: 20,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: const Color(0xFFEFF6FF),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        '$seq',
                        style: const TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w800,
                          color: Color(0xFF1D4ED8),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        sName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: Color(0xFF0F172A),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(
                        color: bg,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Text(
                        label,
                        style: TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w800,
                          color: fg,
                        ),
                      ),
                    ),
                  ],
                ),
              );
            }),
          ],
        ],
      ),
    );
  }
}

class _EscrowStageChip extends StatelessWidget {
  final String title;
  final String amount;
  final String status;
  final bool done;

  const _EscrowStageChip({
    required this.title,
    required this.amount,
    required this.status,
    required this.done,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: done ? const Color(0xFF4ADE80) : const Color(0xFFE2E8F0),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                done ? Icons.check_circle_rounded : Icons.schedule_rounded,
                size: 13.5,
                color: done ? const Color(0xFF16A34A) : const Color(0xFF6366F1),
              ),
              const SizedBox(width: 4),
              Expanded(
                child: Text(
                  title,
                  style: const TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w800,
                    color: Color(0xFF0F172A),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 3),
          Text(
            amount,
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w900,
              color: done ? const Color(0xFF15803D) : const Color(0xFF4338CA),
            ),
          ),
          const SizedBox(height: 2),
          Text(
            status,
            style: TextStyle(
              fontSize: 10.5,
              fontWeight: FontWeight.w600,
              color: done ? const Color(0xFF16A34A) : const Color(0xFF64748B),
            ),
          ),
        ],
      ),
    );
  }
}

class _AnimatedWaitingJobDoneCard extends StatefulWidget {
  final bool hasPartnerReached;
  const _AnimatedWaitingJobDoneCard({required this.hasPartnerReached});

  @override
  State<_AnimatedWaitingJobDoneCard> createState() =>
      _AnimatedWaitingJobDoneCardState();
}

class _AnimatedWaitingJobDoneCardState
    extends State<_AnimatedWaitingJobDoneCard>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1600),
    )..repeat(reverse: true);
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final reached = widget.hasPartnerReached;
    final accent = reached ? const Color(0xFF059669) : const Color(0xFF2563EB);
    final softBg = reached ? const Color(0xFFECFDF5) : const Color(0xFFEFF6FF);
    final border = reached ? const Color(0xFFA7F3D0) : const Color(0xFFBFDBFE);

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: border, width: 1.3),
        boxShadow: [
          BoxShadow(
            color: accent.withValues(alpha: 0.08),
            blurRadius: 18,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: Column(
        children: [
          AnimatedBuilder(
            animation: _ctrl,
            builder: (_, __) {
              final scale = 1.0 + (_ctrl.value * 0.14);
              final ringAlpha = 0.25 - (_ctrl.value * 0.15);
              return Stack(
                alignment: Alignment.center,
                children: [
                  Transform.scale(
                    scale: scale,
                    child: Container(
                      width: 68,
                      height: 68,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: accent.withValues(alpha: ringAlpha),
                      ),
                    ),
                  ),
                  Container(
                    width: 52,
                    height: 52,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: softBg,
                      border: Border.all(color: border, width: 1.5),
                    ),
                    child: Icon(
                      reached
                          ? Icons.build_circle_rounded
                          : Icons.directions_bike_rounded,
                      color: accent,
                      size: 26,
                    ),
                  ),
                ],
              );
            },
          ),
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(
              color: softBg,
              borderRadius: BorderRadius.circular(999),
              border: Border.all(color: border),
            ),
            child: Text(
              reached
                  ? 'Partner Reached Your Location'
                  : 'Partner On The Way',
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w800,
                color: accent,
              ),
            ),
          ),
          const SizedBox(height: 10),
          Text(
            reached
                ? 'Waiting for Partner to Mark Job Done'
                : 'Partner Heading to Your Location',
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontWeight: FontWeight.w800,
              fontSize: 15.5,
              color: Color(0xFF0F172A),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            reached
                ? 'Your partner is at your location. Once they finish the service and tap Job Done, a 4-digit OTP box will appear here.'
                : 'You will be notified as soon as your partner reaches your location.',
            textAlign: TextAlign.center,
            style: const TextStyle(
              color: Color(0xFF64748B),
              fontSize: 12.5,
              height: 1.45,
            ),
          ),
          const SizedBox(height: 14),
          ClipRRect(
            borderRadius: BorderRadius.circular(999),
            child: LinearProgressIndicator(
              minHeight: 5,
              backgroundColor: softBg,
              valueColor: AlwaysStoppedAnimation<Color>(accent),
            ),
          ),
        ],
      ),
    );
  }
}
