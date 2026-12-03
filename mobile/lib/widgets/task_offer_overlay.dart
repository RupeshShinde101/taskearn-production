import 'package:flutter/material.dart';
import '../models/task.dart';
import '../services/task_offer_queue_service.dart';
import '../theme/app_theme.dart';

/// Top drop-down overlay displaying real-time helper task offers with a
/// 10-second live timer, alarm indicator, swipe-to-older stack navigation
/// (without undo), X ignore action, and "You missed this task" state.
class TaskOfferOverlay extends StatelessWidget {
  final TaskOfferQueueService? service;

  const TaskOfferOverlay({super.key, this.service});

  @override
  Widget build(BuildContext context) {
    final queue = service ?? TaskOfferQueueService.instance;
    return ListenableBuilder(
      listenable: queue,
      builder: (context, _) {
        final stack = queue.visibleStack;
        if (stack.isEmpty) return const SizedBox.shrink();

        final top = stack.last;
        final hasOlder = stack.length > 1;
        final queuedCount = queue.pendingQueue.length;

        return SafeArea(
          bottom: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
            child: Material(
              color: Colors.transparent,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Stack(
                    clipBehavior: Clip.none,
                    alignment: Alignment.topCenter,
                    children: [
                      if (hasOlder)
                        Transform.translate(
                          offset: const Offset(0, 10),
                          child: FractionallySizedBox(
                            widthFactor: 0.94,
                            child: Container(
                              height: 36,
                              decoration: BoxDecoration(
                                color: const Color(0xFFE0E7FF),
                                borderRadius: BorderRadius.circular(18),
                                border: Border.all(color: const Color(0xFFC7D2FE)),
                              ),
                              alignment: Alignment.bottomCenter,
                              padding: const EdgeInsets.only(bottom: 6),
                              child: Text(
                                '${stack.length - 1} older popup below • Swipe top card',
                                style: const TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                  color: Color(0xFF3730A3),
                                ),
                              ),
                            ),
                          ),
                        ),
                      Dismissible(
                        key: ValueKey('task_offer_${top.taskId}'),
                        direction: DismissDirection.horizontal,
                        onDismissed: (_) => queue.dismissOfferBySwipe(top.taskId),
                        child: _OfferPopupCard(
                          offer: top,
                          queuedCount: queuedCount,
                          hasOlder: hasOlder,
                          onIgnore: () => queue.ignoreOffer(top.taskId),
                          onAccept: () => queue.acceptOffer(top.taskId),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class _OfferPopupCard extends StatelessWidget {
  final TaskOfferItem offer;
  final int queuedCount;
  final bool hasOlder;
  final VoidCallback onIgnore;
  final VoidCallback onAccept;

  const _OfferPopupCard({
    required this.offer,
    required this.queuedCount,
    required this.hasOlder,
    required this.onIgnore,
    required this.onAccept,
  });

  String? _distanceLabel() {
    final km = offer.distanceKm;
    if (km == null) return null;
    if (km < 1.0) {
      return '${(km * 1000).round().clamp(10, 999)} m away';
    }
    return '${km.toStringAsFixed(1)} km away';
  }

  @override
  Widget build(BuildContext context) {
    final catLabel = TaskCategory.labelFor(offer.category);
    final distText = _distanceLabel();
    final progress = (offer.secondsRemaining /
            TaskOfferQueueService.offerCountdownSeconds)
        .clamp(0.0, 1.0);

    if (offer.isMissed) {
      return Container(
        width: double.infinity,
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: const Color(0xFFFEF2F2),
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: const Color(0xFFFCA5A5), width: 1.5),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.14),
              blurRadius: 16,
              offset: const Offset(0, 6),
            ),
          ],
        ),
        child: Row(
          children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: const Color(0xFFFEE2E2),
                borderRadius: BorderRadius.circular(12),
              ),
              child: const Icon(
                Icons.running_with_errors_rounded,
                color: Color(0xFFDC2626),
              ),
            ),
            const SizedBox(width: 12),
            const Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'You missed this task',
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w800,
                      color: Color(0xFF991B1B),
                    ),
                  ),
                  SizedBox(height: 2),
                  Text(
                    'Someone already accepted it.',
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: Color(0xFFB91C1C),
                    ),
                  ),
                ],
              ),
            ),
            InkWell(
              onTap: onIgnore,
              borderRadius: BorderRadius.circular(20),
              child: const Padding(
                padding: EdgeInsets.all(6),
                child: Icon(Icons.close_rounded, color: Color(0xFF991B1B)),
              ),
            ),
          ],
        ),
      );
    }

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFFEEF2FF),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: const Color(0xFF93C5FD), width: 1.5),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFF0F172A).withValues(alpha: 0.16),
            blurRadius: 18,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Top strip: Task Available badge + Countdown + X Ignore
          Row(
            children: [
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: const Color(0xFF2563EB),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      offer.timerEnded
                          ? Icons.notifications_paused_outlined
                          : Icons.notifications_active_rounded,
                      color: Colors.white,
                      size: 13,
                    ),
                    const SizedBox(width: 4),
                    Text(
                      offer.timerEnded
                          ? 'TASK OFFER'
                          : 'TASK AVAILABLE • ${offer.secondsRemaining}s',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 11,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ],
                ),
              ),
              if (queuedCount > 0) ...[
                const SizedBox(width: 6),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                  decoration: BoxDecoration(
                    color: const Color(0xFFFEF7EE),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: const Color(0xFFFED7AA)),
                  ),
                  child: Text(
                    '+$queuedCount next',
                    style: const TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w700,
                      color: Color(0xFF9A3412),
                    ),
                  ),
                ),
              ],
              const Spacer(),
              InkWell(
                onTap: onIgnore,
                borderRadius: BorderRadius.circular(20),
                child: Container(
                  padding: const EdgeInsets.all(5),
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.9),
                    shape: BoxShape.circle,
                    border: Border.all(color: const Color(0xFFCBD5E1)),
                  ),
                  child: const Icon(
                    Icons.close_rounded,
                    size: 18,
                    color: Color(0xFF475569),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),

          // Task-card style core info (Icon + Category/Title + Task Value)
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: const Color(0xFFDBEAFE)),
                ),
                alignment: Alignment.center,
                child: Text(
                  TaskCategory.iconFor(offer.category),
                  style: const TextStyle(fontSize: 20),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      catLabel.toUpperCase(),
                      style: const TextStyle(
                        color: Color(0xFF2563EB),
                        fontSize: 11,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 0.35,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      offer.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 14.5,
                        color: AppColors.dark,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Text(
                '₹${offer.price.toStringAsFixed(0)}',
                style: const TextStyle(
                  fontWeight: FontWeight.w900,
                  fontSize: 19,
                  color: Color(0xFF2563EB),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),

          // Clean chips: Distance + Time Slot (when available)
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              if (distText != null)
                _InfoChip(
                  icon: Icons.near_me_rounded,
                  label: distText,
                  fg: const Color(0xFF0F172A),
                  bg: Colors.white,
                  border: const Color(0xFFCBD5E1),
                ),
              if (offer.timeSlot.isNotEmpty)
                _InfoChip(
                  icon: Icons.schedule_rounded,
                  label: offer.timeSlot,
                  fg: const Color(0xFF9A3412),
                  bg: const Color(0xFFFEF7EE),
                  border: const Color(0xFFFED7AA),
                ),
            ],
          ),
          const SizedBox(height: 10),

          if (!offer.timerEnded) ...[
            ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: LinearProgressIndicator(
                value: progress,
                minHeight: 5,
                backgroundColor: const Color(0xFFDBEAFE),
                valueColor: AlwaysStoppedAnimation<Color>(
                  offer.secondsRemaining <= 3
                      ? const Color(0xFFEA580C)
                      : const Color(0xFF2563EB),
                ),
              ),
            ),
            const SizedBox(height: 10),
          ],

          // CTA Row: Accept Now (+ hint if swipe reveals older popup)
          Row(
            children: [
              if (hasOlder)
                const Padding(
                  padding: EdgeInsets.only(right: 10),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.swipe_rounded,
                          size: 15, color: Color(0xFF475569)),
                      SizedBox(width: 4),
                      Text(
                        'Swipe',
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                          color: Color(0xFF475569),
                        ),
                      ),
                    ],
                  ),
                ),
              Expanded(
                child: ElevatedButton(
                  onPressed: offer.isAccepting ? null : onAccept,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF16A34A),
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                    elevation: 0,
                  ),
                  child: offer.isAccepting
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(
                            color: Colors.white,
                            strokeWidth: 2.2,
                          ),
                        )
                      : const Text(
                          'Accept Now',
                          style: TextStyle(
                            fontSize: 14.5,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _InfoChip extends StatelessWidget {
  final IconData icon;
  final String label;
  final Color fg;
  final Color bg;
  final Color border;

  const _InfoChip({
    required this.icon,
    required this.label,
    required this.fg,
    required this.bg,
    required this.border,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 13, color: fg),
          const SizedBox(width: 5),
          Text(
            label,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              color: fg,
            ),
          ),
        ],
      ),
    );
  }
}
