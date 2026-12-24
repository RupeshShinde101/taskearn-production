import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import '../../core/services/partner_api_service.dart';
import '../../services/alarm_sound_service.dart';
import '../../theme/app_theme.dart';

/// Full-screen 120-second Store Order Alarm popup with continuous alarm tone,
/// item list preview, Accept (generates 4-digit Pickup OTP), and Reject buttons.
class StoreOrderAlarmDialog extends StatefulWidget {
  final int storeOrderId;
  final int taskId;
  final double itemsTotal;
  final List<Map<String, dynamic>> items;
  final DateTime? expiresAt;

  const StoreOrderAlarmDialog({
    super.key,
    required this.storeOrderId,
    required this.taskId,
    required this.itemsTotal,
    required this.items,
    this.expiresAt,
  });

  static final Set<int> _shownOrActiveOrderIds = {};
  static final Set<int> _shownOrActiveTaskIds = {};

  static Future<Map<String, dynamic>?> show(
    BuildContext context, {
    required int storeOrderId,
    required int taskId,
    required double itemsTotal,
    required List<Map<String, dynamic>> items,
    DateTime? expiresAt,
  }) {
    if (storeOrderId > 0) _shownOrActiveOrderIds.add(storeOrderId);
    if (taskId > 0) _shownOrActiveTaskIds.add(taskId);
    return showDialog<Map<String, dynamic>>(
      context: context,
      barrierDismissible: false,
      builder: (_) => StoreOrderAlarmDialog(
        storeOrderId: storeOrderId,
        taskId: taskId,
        itemsTotal: itemsTotal,
        items: items,
        expiresAt: expiresAt,
      ),
    );
  }

  /// Shows the Store Order Alarm dialog at most once per [storeOrderId] or [taskId] so
  /// foreground FCM, global user Socket.IO, and store polling never stack duplicates.
  static Future<Map<String, dynamic>?> showOnceIfUnseen(
    BuildContext context,
    Map<String, dynamic> rawData,
  ) async {
    final oid = int.tryParse(
          (rawData['storeOrderId'] ?? rawData['store_order_id'] ?? rawData['id'] ?? '').toString(),
        ) ??
        0;
    final tid = int.tryParse(
          (rawData['taskId'] ?? rawData['task_id'] ?? '').toString(),
        ) ??
        0;
    final items = parseItemsJson(rawData['itemsJson'] ?? rawData['items_json']);
    final isGarage = items.isNotEmpty && items.first['isGarageService'] == true;
    if (!context.mounted) return null;
    if (oid > 0) {
      if (_shownOrActiveOrderIds.contains(oid)) return null;
    } else if (isGarage && tid > 0) {
      if (_shownOrActiveTaskIds.contains(tid)) return null;
    } else {
      return null;
    }
    final total = double.tryParse(
          (rawData['itemsTotal'] ?? rawData['items_total'] ?? '0').toString(),
        ) ??
        0;
    final exp = parseUtcDateTime(rawData['offerExpiresAt'] ?? rawData['offer_expires_at']);
    return show(
      context,
      storeOrderId: oid,
      taskId: tid,
      itemsTotal: total,
      items: items,
      expiresAt: exp,
    );
  }

  /// Parses ISO-8601 (with or without Z/+00:00) and RFC-2822 GMT strings strictly as UTC
  /// so timezone-naive PostgreSQL timestamps are never shifted by IST (+5:30).
  static DateTime? parseUtcDateTime(dynamic raw) {
    final s = (raw ?? '').toString().trim();
    if (s.isEmpty) return null;
    try {
      final hasOffset = s.endsWith('Z') ||
          RegExp(r'[+-]\d{2}:?\d{2}$').hasMatch(s);
      if (hasOffset) {
        return DateTime.tryParse(s)?.toUtc();
      }
      final iso = DateTime.tryParse(s.replaceFirst(' ', 'T'));
      if (iso != null) {
        return DateTime.utc(
          iso.year,
          iso.month,
          iso.day,
          iso.hour,
          iso.minute,
          iso.second,
          iso.millisecond,
          iso.microsecond,
        );
      }
      return HttpDate.parse(s).toUtc();
    } catch (_) {
      return null;
    }
  }

  static List<Map<String, dynamic>> parseItemsJson(dynamic raw) {
    try {
      final decoded = raw is String ? jsonDecode(raw) : raw;
      if (decoded is List) {
        return decoded.map((e) => Map<String, dynamic>.from(e as Map)).toList();
      }
    } catch (_) {}
    return const [];
  }

  @override
  State<StoreOrderAlarmDialog> createState() => _StoreOrderAlarmDialogState();
}

class _StoreOrderAlarmDialogState extends State<StoreOrderAlarmDialog> {
  late int _secondsLeft;
  Timer? _timer;
  bool _submitting = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final diff = widget.expiresAt != null
        ? widget.expiresAt!.toUtc().difference(DateTime.now().toUtc()).inSeconds
        : 120;
    // Never auto-dismiss in 1 second on clock/format skew; guarantee usable window.
    _secondsLeft = diff <= 10 ? 120 : diff.clamp(20, 120);
    AlarmSoundService.startAlarm();
    _timer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) {
        t.cancel();
        return;
      }
      if (_secondsLeft <= 1) {
        t.cancel();
        AlarmSoundService.stopAlarm();
        Navigator.of(context).pop({'timedOut': true});
      } else {
        setState(() => _secondsLeft -= 1);
      }
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    AlarmSoundService.stopAlarm();
    super.dispose();
  }

  Future<void> _respond(String action) async {
    if (_submitting) return;
    setState(() {
      _submitting = true;
      _error = null;
    });
    await AlarmSoundService.stopAlarm();
    try {
      final Map<String, dynamic> res;
      if (widget.storeOrderId > 0) {
        res = await PartnerApiService.respondStoreOrder(
          widget.storeOrderId,
          action,
        );
      } else if (action == 'accept' && widget.taskId > 0) {
        res = await PartnerApiService.acceptGarageServiceTask(widget.taskId);
      } else {
        res = {'success': true};
      }
      if (!mounted) return;
      _timer?.cancel();
      Navigator.of(context).pop({'action': action, ...res});
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _submitting = false;
        _error = e.toString().replaceFirst('Exception: ', '');
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final progress = _secondsLeft / 120.0;
    final firstMeta = widget.items.isNotEmpty ? widget.items.first : const <String, dynamic>{};
    final isGarage = firstMeta['isGarageService'] == true;
    final vehicleType = (firstMeta['vehicleType'] ?? '').toString();
    final brand = (firstMeta['brand'] ?? '').toString();
    final slotLabel = (firstMeta['slotLabel'] ?? '').toString();
    final materialOption = (firstMeta['materialOption'] ?? '').toString();
    return Dialog(
      insetPadding: const EdgeInsets.all(16),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.of(context).size.height * 0.84,
        ),
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
            Row(
              children: [
                Container(
                  width: 48,
                  height: 48,
                  decoration: BoxDecoration(
                    color: isGarage ? const Color(0xFFDBEAFE) : const Color(0xFFFEF3C7),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Icon(
                    isGarage ? Icons.car_repair_rounded : Icons.notifications_active_rounded,
                    color: isGarage ? const Color(0xFF2563EB) : const Color(0xFFD97706),
                    size: 28,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        isGarage ? 'New Vehicle Service!' : 'New Store Order!',
                        style: const TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w800,
                          color: Color(0xFF0F172A),
                        ),
                      ),
                      Text(
                        isGarage
                            ? 'Task #${widget.taskId} • ${vehicleType.isNotEmpty ? vehicleType.toUpperCase() : "Garage"}'
                            : 'Order #${widget.storeOrderId} • Task #${widget.taskId}',
                        style: const TextStyle(
                          fontSize: 12.5,
                          color: Color(0xFF64748B),
                        ),
                      ),
                    ],
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  decoration: BoxDecoration(
                    color: _secondsLeft <= 20
                        ? const Color(0xFFFEE2E2)
                        : const Color(0xFFDBEAFE),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Text(
                    '${_secondsLeft}s',
                    style: TextStyle(
                      fontWeight: FontWeight.w800,
                      color: _secondsLeft <= 20
                          ? const Color(0xFFDC2626)
                          : AppColors.primary,
                    ),
                  ),
                ),
                if (isGarage) ...[
                  const SizedBox(width: 4),
                  IconButton(
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                    tooltip: 'Close',
                    icon: const Icon(Icons.close_rounded,
                        color: Color(0xFF64748B), size: 22),
                    onPressed: _submitting
                        ? null
                        : () async {
                            _timer?.cancel();
                            await AlarmSoundService.stopAlarm();
                            if (context.mounted) {
                              Navigator.of(context).pop({'dismissed': true});
                            }
                          },
                  ),
                ],
              ],
            ),
            const SizedBox(height: 12),
            ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: LinearProgressIndicator(
                value: progress,
                minHeight: 6,
                backgroundColor: const Color(0xFFE2E8F0),
                valueColor: AlwaysStoppedAnimation<Color>(
                  _secondsLeft <= 20 ? const Color(0xFFDC2626) : AppColors.primary,
                ),
              ),
            ),
            const SizedBox(height: 14),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: const Color(0xFFF8FAFC),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: const Color(0xFFE2E8F0)),
              ),
              constraints: const BoxConstraints(maxHeight: 210),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    isGarage ? 'Requested Services' : 'Ordered Items',
                    style: const TextStyle(
                      fontWeight: FontWeight.w700,
                      fontSize: 13,
                      color: Color(0xFF334155),
                    ),
                  ),
                  if (isGarage && (brand.isNotEmpty || slotLabel.isNotEmpty)) ...[
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      children: [
                        if (brand.isNotEmpty)
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                            decoration: BoxDecoration(
                              color: const Color(0xFFEFF6FF),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Text(
                              'Brand: $brand',
                              style: const TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w700,
                                color: Color(0xFF1D4ED8),
                              ),
                            ),
                          ),
                        if (slotLabel.isNotEmpty)
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                            decoration: BoxDecoration(
                              color: const Color(0xFFFEF3C7),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Text(
                              'Slot: $slotLabel',
                              style: const TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w700,
                                color: Color(0xFFB45309),
                              ),
                            ),
                          ),
                        if (materialOption.isNotEmpty)
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                            decoration: BoxDecoration(
                              color: const Color(0xFFDCFCE7),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Text(
                              materialOption == 'poster_provides'
                                  ? 'Parts: Poster provides'
                                  : 'Parts: Bring (on-site bill)',
                              style: const TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w700,
                                color: Color(0xFF15803D),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ],
                  const SizedBox(height: 8),
                  ListView.separated(
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      itemCount: widget.items.length,
                      separatorBuilder: (_, __) => const Divider(height: 10),
                      itemBuilder: (_, idx) {
                        final item = widget.items[idx];
                        final name = item['name']?.toString() ?? 'Item';
                        final unit = item['unit']?.toString() ?? '';
                        final qty = item['quantity'] ?? 1;
                        final line = item['lineTotal'] ?? item['unitPrice'] ?? 0;
                        return Row(
                          children: [
                            Expanded(
                              child: Text(
                                '$qty × $name ${unit.isNotEmpty ? "($unit)" : ""}',
                                style: const TextStyle(
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                            Text(
                              '₹$line',
                              style: const TextStyle(
                                fontWeight: FontWeight.w700,
                                color: Color(0xFF0F172A),
                              ),
                            ),
                          ],
                        );
                      },
                    ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(
                color: const Color(0xFFECFDF5),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Expanded(
                    child: Text(
                      isGarage
                          ? 'Garage Payout (0% Fee)'
                          : 'Store Payout (0% Fee)',
                      maxLines: 2,
                      softWrap: true,
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: Color(0xFF065F46),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    '₹${widget.itemsTotal.toStringAsFixed(2)}',
                    style: const TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w800,
                      color: Color(0xFF059669),
                    ),
                  ),
                ],
              ),
            ),
            if (_error != null) ...[
              const SizedBox(height: 8),
              Text(
                _error!,
                style: const TextStyle(color: AppColors.danger, fontSize: 12.5),
              ),
            ],
            const SizedBox(height: 16),
            _SlideToAcceptBar(
              label: isGarage
                  ? 'Slide to Accept Service'
                  : 'Slide to Accept & Pack',
              submitting: _submitting,
              onAccepted: () => _respond('accept'),
            ),
            const SizedBox(height: 10),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton(
                onPressed: _submitting ? null : () => _respond('reject'),
                style: OutlinedButton.styleFrom(
                  foregroundColor: AppColors.danger,
                  side: const BorderSide(color: AppColors.danger),
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
                child: const Text(
                  'Reject',
                  style: TextStyle(fontWeight: FontWeight.w700),
                ),
              ),
            ),
          ],
        ),
        ),
      ),
    );
  }
}

class _SlideToAcceptBar extends StatefulWidget {
  final String label;
  final bool submitting;
  final VoidCallback onAccepted;

  const _SlideToAcceptBar({
    required this.label,
    required this.submitting,
    required this.onAccepted,
  });

  @override
  State<_SlideToAcceptBar> createState() => _SlideToAcceptBarState();
}

class _SlideToAcceptBarState extends State<_SlideToAcceptBar> {
  double _drag = 0.0;

  @override
  void didUpdateWidget(covariant _SlideToAcceptBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.submitting && !widget.submitting) {
      _drag = 0.0;
    }
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        const height = 52.0;
        const thumbSize = 44.0;
        final maxDrag = (constraints.maxWidth - thumbSize - 8).clamp(1.0, 600.0);
        final offset = (_drag * maxDrag).clamp(0.0, maxDrag);

        return Container(
          height: height,
          padding: const EdgeInsets.all(4),
          decoration: BoxDecoration(
            color: const Color(0xFF16A34A),
            borderRadius: BorderRadius.circular(28),
          ),
          child: Stack(
            alignment: Alignment.centerLeft,
            children: [
              Center(
                child: widget.submitting
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(
                          strokeWidth: 2.2,
                          color: Colors.white,
                        ),
                      )
                    : Text(
                        widget.label,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 14.5,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
              ),
              if (!widget.submitting)
                Positioned(
                  left: offset,
                  child: GestureDetector(
                    onHorizontalDragUpdate: (d) {
                      setState(() {
                        _drag = (_drag + d.delta.dx / maxDrag).clamp(0.0, 1.0);
                      });
                    },
                    onHorizontalDragEnd: (_) {
                      if (_drag >= 0.82) {
                        setState(() => _drag = 1.0);
                        widget.onAccepted();
                      } else {
                        setState(() => _drag = 0.0);
                      }
                    },
                    child: Container(
                      width: thumbSize,
                      height: thumbSize,
                      decoration: const BoxDecoration(
                        color: Colors.white,
                        shape: BoxShape.circle,
                      ),
                      child: const Icon(
                        Icons.keyboard_double_arrow_right_rounded,
                        color: Color(0xFF16A34A),
                        size: 26,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}
