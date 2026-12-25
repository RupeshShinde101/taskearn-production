import 'dart:async';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import '../../../shared/models/home_service_option.dart';
import '../../../shared/models/task.dart';
import '../../../core/notifications/notification_service.dart';
import '../../../core/storage/storage_service.dart';

/// Monitors accepted tasks with scheduled time slots (e.g. "9-11 AM") for the
/// current helper and shows an in-app popup + local reminder near the slot window.
class TimeSlotReminderService {
  TimeSlotReminderService._();
  static final TimeSlotReminderService instance = TimeSlotReminderService._();

  GoRouter? _router;
  Timer? _checkTimer;
  StreamSubscription<Map<String, dynamic>>? _fcmReminderSub;
  List<Task> _acceptedTasks = const [];
  final Set<String> _shownInSession = {};
  bool _dialogOpen = false;

  void attach({
    required GoRouter router,
    required List<Task> acceptedTasks,
  }) {
    _router = router;
    _acceptedTasks = acceptedTasks;

    _fcmReminderSub ??=
        NotificationService.onTimeSlotReminder.stream.listen((data) {
      final tid =
          data['task_id']?.toString() ?? data['taskId']?.toString() ?? '';
      final title = data['title']?.toString() ?? 'Time Slot Reminder';
      final body = data['body']?.toString() ??
          'Your scheduled service time slot is coming up.';
      final slot = data['time_slot']?.toString() ?? '';
      _showReminderPopup(
        taskId: tid,
        title: title,
        body: body,
        timeSlot: slot,
      );
    });

    _checkTimer ??= Timer.periodic(
      const Duration(minutes: 1),
      (_) => checkDueSlots(),
    );
    checkDueSlots();
  }

  void updateAcceptedTasks(List<Task> acceptedTasks) {
    _acceptedTasks = acceptedTasks;
    checkDueSlots();
  }

  /// Parses the start hour (24h) and minute from strings like "9-11 AM",
  /// "11 AM-1 PM", "2-4 PM", "14:00-16:00".
  static DateTime? parseSlotStartForDate(String slotText, DateTime referenceDay) {
    final trimmed = slotText.trim();
    if (trimmed.isEmpty) return null;

    final startPart = trimmed.split('-').first.trim().toUpperCase();
    final fullUpper = trimmed.toUpperCase();
    final hasStartAm = startPart.contains('AM');
    final hasStartPm = startPart.contains('PM');
    final rangeEndsPm = fullUpper.endsWith('PM') && !hasStartAm && !startPart.contains('11') && !startPart.contains('12');

    final numMatch = RegExp(r'(\d{1,2})(?::(\d{2}))?').firstMatch(startPart);
    if (numMatch == null) return null;
    int hour = int.tryParse(numMatch.group(1)!) ?? 0;
    final minute = int.tryParse(numMatch.group(2) ?? '0') ?? 0;

    if (hasStartPm || (!hasStartAm && !hasStartPm && rangeEndsPm && hour < 12)) {
      if (hour < 12) hour += 12;
    } else if (hasStartAm && hour == 12) {
      hour = 0;
    }

    return DateTime(
      referenceDay.year,
      referenceDay.month,
      referenceDay.day,
      hour.clamp(0, 23),
      minute.clamp(0, 59),
    );
  }

  static bool isWithinReminderWindow(DateTime now, DateTime slotStart) {
    final diffMinutes = slotStart.difference(now).inMinutes;
    // Trigger 20 minutes before slot start up to 15 minutes after slot start.
    return diffMinutes <= 20 && diffMinutes >= -15;
  }

  static String? extractTimeSlot(Task task) {
    final home = HomeBookingDetails.tryParse(task.description, task.category);
    if (home != null && !home.isWeightBased && home.timeRange.trim().isNotEmpty) {
      return home.timeRange.trim();
    }
    final match = RegExp(
      r'(?:•\s*)?Time Slot:\s*([^\n]+)',
      caseSensitive: false,
    ).firstMatch(task.description);
    final raw = match?.group(1)?.trim() ?? '';
    return raw.isNotEmpty ? raw : null;
  }

  void checkDueSlots({DateTime? nowOverride}) {
    final now = nowOverride ?? DateTime.now();
    for (final task in _acceptedTasks) {
      final st = task.status.toLowerCase().trim();
      if (st != 'accepted' && st != 'in_progress') continue;

      final slotText = extractTimeSlot(task);
      if (slotText == null || slotText.isEmpty) continue;

      final reminderKey = 'slot_reminded_${task.id}_$slotText';
      if (_shownInSession.contains(reminderKey)) continue;
      try {
        if (StorageService.getBool(reminderKey)) continue;
      } catch (_) {}

      final slotStart = parseSlotStartForDate(slotText, now);
      if (slotStart == null) continue;
      if (!isWithinReminderWindow(now, slotStart)) continue;

      _shownInSession.add(reminderKey);
      try {
        unawaited(StorageService.setBool(reminderKey, true));
      } catch (_) {}

      final title = 'Time Slot Reminder ($slotText)';
      final body = '${Task.unescapeHtml(task.title)} starts around $slotText.';
      unawaited(NotificationService.showReminderNotification(
        title: '⏰ $title',
        body: body,
        taskId: task.id,
      ));
      _showReminderPopup(
        taskId: task.id,
        title: title,
        body: body,
        timeSlot: slotText,
      );
      break;
    }
  }

  void _showReminderPopup({
    required String taskId,
    required String title,
    required String body,
    required String timeSlot,
  }) {
    if (_dialogOpen) return;
    final ctx = _router?.routerDelegate.navigatorKey.currentContext;
    if (ctx == null || !ctx.mounted) return;
    _dialogOpen = true;

    showDialog<void>(
      context: ctx,
      builder: (dialogCtx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        backgroundColor: const Color(0xFFF8FAFC),
        titlePadding: const EdgeInsets.fromLTRB(20, 20, 20, 8),
        contentPadding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
        title: Row(
          children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: const Color(0xFFFEF7EE),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: const Color(0xFFFED7AA)),
              ),
              child: const Icon(
                Icons.alarm_on_rounded,
                color: Color(0xFFEA580C),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                title,
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w800,
                  color: Color(0xFF0F172A),
                ),
              ),
            ),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (timeSlot.isNotEmpty) ...[
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                decoration: BoxDecoration(
                  color: const Color(0xFFEEF2FF),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: const Color(0xFFC7D2FE)),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.schedule_rounded,
                        size: 14, color: Color(0xFF2563EB)),
                    const SizedBox(width: 6),
                    Text(
                      timeSlot,
                      style: const TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w800,
                        color: Color(0xFF1D4ED8),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 10),
            ],
            Text(
              body,
              style: const TextStyle(
                fontSize: 13.5,
                color: Color(0xFF334155),
                height: 1.4,
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogCtx).pop(),
            child: const Text('Got it'),
          ),
          if (taskId.isNotEmpty)
            ElevatedButton(
              onPressed: () {
                Navigator.of(dialogCtx).pop();
                _router?.push('/task-in-progress/$taskId');
              },
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF2563EB),
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
              child: const Text('Open Task'),
            ),
        ],
      ),
    ).whenComplete(() {
      _dialogOpen = false;
    });
  }

  void dispose() {
    _checkTimer?.cancel();
    _fcmReminderSub?.cancel();
  }
}
