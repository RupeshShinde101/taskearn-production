import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../models/care_service_option.dart';
import '../models/task.dart';
import '../providers/task_provider.dart';

/// Live Care Services Activity & SOS Panel shared by Poster and Partner
/// In-Progress screens.
class CareLivePanel extends StatefulWidget {
  final Task task;
  final bool isPartner;

  const CareLivePanel({
    super.key,
    required this.task,
    required this.isPartner,
  });

  @override
  State<CareLivePanel> createState() => _CareLivePanelState();
}

class _CareLivePanelState extends State<CareLivePanel> {
  bool _busy = false;

  List<String> _milestonesForCategory(String cat) {
    final norm = Task.normalizeCategoryKey(cat);
    if (norm == 'child_care') {
      return const [
        'Checked In',
        'Meal / Feeding Done',
        'Play / Homework Update',
        'Ready for Handover',
      ];
    }
    if (norm == 'elder_care') {
      return const [
        'Checked In',
        'Meal Assisted',
        'Medication Reminder Given',
        'Comfort & Mobility Check',
      ];
    }
    return const [
      'Checked In',
      'Walk / Exercise Done',
      'Feeding & Water Done',
      'Care Completed',
    ];
  }

  Future<void> _logMilestone(String label) async {
    if (_busy) return;
    setState(() => _busy = true);
    final ok = await context.read<TaskProvider>().addCareLog(
          widget.task.id,
          label: label,
        );
    if (!mounted) return;
    setState(() => _busy = false);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          ok ? 'Care update sent: $label' : 'Could not send care update',
        ),
      ),
    );
  }

  Future<void> _triggerSos() async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Trigger Care SOS Alert?'),
        content: const Text(
          'This immediately sends an urgent safety alert to the other party and logs an emergency timestamp.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFFDC2626),
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Send SOS'),
          ),
        ],
      ),
    );
    if (confirm != true || !mounted) return;
    setState(() => _busy = true);
    final res = await context.read<TaskProvider>().triggerCareSos(widget.task.id);
    if (!mounted) return;
    setState(() => _busy = false);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        backgroundColor: const Color(0xFFDC2626),
        content: Text(
          res != null
              ? 'SOS alert sent!'
              : 'Failed to send SOS alert. Please call emergency contact directly.',
        ),
      ),
    );
  }

  String _formatTime(String iso) {
    final dt = DateTime.tryParse(iso)?.toLocal();
    if (dt == null) return '';
    final h = dt.hour % 12 == 0 ? 12 : dt.hour % 12;
    final m = dt.minute.toString().padLeft(2, '0');
    final ampm = dt.hour >= 12 ? 'PM' : 'AM';
    return '$h:$m $ampm';
  }

  @override
  Widget build(BuildContext context) {
    final normCat = Task.normalizeCategoryKey(widget.task.category);
    final info = CareServiceCatalog.infoFor(normCat);
    final accent = info.accentColor;
    final logs = widget.task.careLogs;
    final milestones = _milestonesForCategory(normCat);

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: accent.withValues(alpha: 0.28)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(7),
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(info.icon, size: 18, color: accent),
              ),
              const SizedBox(width: 9),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      widget.isPartner
                          ? 'Care Shift Updates'
                          : 'Live Care Updates',
                      style: const TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w800,
                        color: Color(0xFF0F172A),
                      ),
                    ),
                    Text(
                      '${info.title} • OTP & Safety Protected',
                      style: const TextStyle(
                        fontSize: 11,
                        color: Color(0xFF64748B),
                      ),
                    ),
                  ],
                ),
              ),
              OutlinedButton.icon(
                onPressed: _busy ? null : _triggerSos,
                style: OutlinedButton.styleFrom(
                  foregroundColor: const Color(0xFFDC2626),
                  side: const BorderSide(color: Color(0xFFFCA5A5)),
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  minimumSize: Size.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                icon: const Icon(Icons.sos_rounded, size: 15),
                label: const Text(
                  'SOS',
                  style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800),
                ),
              ),
            ],
          ),
          if (widget.isPartner) ...[
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: milestones.map((m) {
                final logged = logs.any((e) => e['label'] == m);
                return ActionChip(
                  avatar: Icon(
                    logged ? Icons.check_circle_rounded : Icons.add_circle_outline,
                    size: 15,
                    color: logged ? Colors.white : accent,
                  ),
                  label: Text(
                    m,
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                      color: logged ? Colors.white : const Color(0xFF334155),
                    ),
                  ),
                  backgroundColor:
                      logged ? accent : const Color(0xFFF8FAFC),
                  side: BorderSide(
                    color: logged ? accent : const Color(0xFFE2E8F0),
                  ),
                  onPressed: _busy ? null : () => _logMilestone(m),
                );
              }).toList(),
            ),
          ],
          const SizedBox(height: 12),
          if (logs.isEmpty)
            Text(
              widget.isPartner
                  ? 'Tap a milestone above to share real-time care updates with the poster.'
                  : 'Caregiver updates will appear here as soon as the shift begins.',
              style: const TextStyle(fontSize: 12, color: Color(0xFF64748B)),
            )
          else
            ...logs.reversed.take(6).map((entry) {
              final label = (entry['label'] ?? '').toString();
              final note = (entry['note'] ?? '').toString();
              final timeStr = _formatTime((entry['at'] ?? '').toString());
              final isSos = label.toUpperCase().contains('SOS');
              return Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(
                      isSos ? Icons.warning_rounded : Icons.check_circle_rounded,
                      size: 16,
                      color: isSos ? const Color(0xFFDC2626) : accent,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  label,
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w700,
                                    color: isSos
                                        ? const Color(0xFFDC2626)
                                        : const Color(0xFF1E293B),
                                  ),
                                ),
                              ),
                              if (timeStr.isNotEmpty)
                                Text(
                                  timeStr,
                                  style: const TextStyle(
                                    fontSize: 10.5,
                                    color: Color(0xFF94A3B8),
                                  ),
                                ),
                            ],
                          ),
                          if (note.isNotEmpty)
                            Text(
                              note,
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
            }),
        ],
      ),
    );
  }
}
