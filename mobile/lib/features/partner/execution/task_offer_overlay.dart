import 'dart:ui' show ImageFilter;
import 'package:flutter/material.dart';
import '../../../core/config/app_config.dart';
import '../../../shared/models/task.dart';
import '../services/task_offer_queue_service.dart';
import '../browse_jobs/freelancer_apply_sheet.dart';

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

        return LayoutBuilder(
          builder: (ctx, constraints) {
            final mqSize = MediaQuery.sizeOf(ctx);
            final boxW = constraints.hasBoundedWidth
                ? constraints.maxWidth
                : mqSize.width;
            final boxH = constraints.hasBoundedHeight
                ? constraints.maxHeight
                : mqSize.height;
            return SizedBox(
              width: boxW,
              height: boxH,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  Positioned.fill(
                    child: BackdropFilter(
                      filter: ImageFilter.blur(sigmaX: 7, sigmaY: 7),
                      child: Container(
                        color: const Color(0xFF0F172A).withValues(alpha: 0.42),
                      ),
                    ),
                  ),
                  Center(
                    child: SafeArea(
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 18,
                          vertical: 20,
                        ),
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 420),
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
                                        offset: const Offset(0, 12),
                                        child: FractionallySizedBox(
                                          widthFactor: 0.90,
                                          child: Container(
                                            height: 36,
                                            decoration: BoxDecoration(
                                              color: const Color(0xFFF1F5F9),
                                              borderRadius:
                                                  BorderRadius.circular(20),
                                              border: Border.all(
                                                color: const Color(0xFFCBD5E1),
                                              ),
                                            ),
                                          ),
                                        ),
                                      ),
                                    Dismissible(
                                      key: ValueKey('task_offer_${top.taskId}'),
                                      direction: DismissDirection.horizontal,
                                      onDismissed: (_) =>
                                          queue.dismissOfferBySwipe(top.taskId),
                                      child: _OfferPopupCard(
                                        offer: top,
                                        queuedCount: queuedCount,
                                        onIgnore: () =>
                                            queue.ignoreOffer(top.taskId),
                                        onAccept: () =>
                                            queue.acceptOffer(top.taskId),
                                      ),
                                    ),
                                  ],
                                ),
                                if (hasOlder && !top.isMissed) ...[
                                  const SizedBox(height: 16),
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 12,
                                      vertical: 4,
                                    ),
                                    decoration: BoxDecoration(
                                      color:
                                          Colors.white.withValues(alpha: 0.94),
                                      borderRadius: BorderRadius.circular(999),
                                      border: Border.all(
                                          color: const Color(0xFFE2E8F0)),
                                      boxShadow: [
                                        BoxShadow(
                                          color: Colors.black
                                              .withValues(alpha: 0.08),
                                          blurRadius: 8,
                                          offset: const Offset(0, 2),
                                        ),
                                      ],
                                    ),
                                    child: Text(
                                      '${stack.length - 1} more • Swipe left/right',
                                      style: const TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.w700,
                                        color: Color(0xFF475569),
                                      ),
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }
}

class _OfferPopupCard extends StatelessWidget {
  final TaskOfferItem offer;
  final int queuedCount;
  final VoidCallback onIgnore;
  final VoidCallback onAccept;

  const _OfferPopupCard({
    required this.offer,
    required this.queuedCount,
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
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        decoration: BoxDecoration(
          color: const Color(0xFFFEF2F2),
          borderRadius: BorderRadius.circular(22),
          border: Border.all(color: const Color(0xFFFCA5A5), width: 1.4),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.12),
              blurRadius: 18,
              offset: const Offset(0, 6),
            ),
          ],
        ),
        child: Row(
          children: [
            Container(
              width: 42,
              height: 42,
              decoration: BoxDecoration(
                color: const Color(0xFFFEE2E2),
                borderRadius: BorderRadius.circular(13),
              ),
              child: const Icon(
                Icons.running_with_errors_rounded,
                color: Color(0xFFDC2626),
                size: 22,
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

    // Option C • Floating Pill Offer Popup Design with refined spacing & margins
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: const Color(0xFFE2E8F0), width: 1.2),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFF0F172A).withValues(alpha: 0.14),
            blurRadius: 24,
            offset: const Offset(0, 10),
          ),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Top Header Row: Floating Pill timer + Close X
          Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 11,
                  vertical: 5,
                ),
                decoration: BoxDecoration(
                  color: const Color(0xFFF8FAFF),
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(
                    color: const Color(0xFF93C5FD),
                    width: 1.2,
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.circle,
                      size: 7,
                      color: offer.secondsRemaining <= 5
                          ? const Color(0xFFEA580C)
                          : const Color(0xFF2563EB),
                    ),
                    const SizedBox(width: 6),
                    Text(
                      'TASK AVAILABLE • ${offer.secondsRemaining}s',
                      style: const TextStyle(
                        color: Color(0xFF1E3A8A),
                        fontSize: 11,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 0.3,
                      ),
                    ),
                  ],
                ),
              ),
              if (queuedCount > 0) ...[
                const SizedBox(width: 8),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: const Color(0xFFFEF7EE),
                    borderRadius: BorderRadius.circular(999),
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
                borderRadius: BorderRadius.circular(999),
                child: Container(
                  padding: const EdgeInsets.all(6),
                  decoration: const BoxDecoration(
                    color: Color(0xFFF1F5F9),
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(
                    Icons.close_rounded,
                    size: 17,
                    color: Color(0xFF475569),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 11),

          // Thin rounded countdown track
          ClipRRect(
            borderRadius: BorderRadius.circular(999),
            child: LinearProgressIndicator(
              value: progress,
              minHeight: 4.5,
              backgroundColor: const Color(0xFFE2E8F0),
              valueColor: AlwaysStoppedAnimation<Color>(
                offer.secondsRemaining <= 5
                    ? const Color(0xFFEA580C)
                    : const Color(0xFF2563EB),
              ),
            ),
          ),
          const SizedBox(height: 14),

          // Core Task Info: Category Icon Box + Title/Category + Floating Price Pill
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Container(
                width: 46,
                height: 46,
                decoration: BoxDecoration(
                  color: const Color(0xFFFEF7EE),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: const Color(0xFFFED7AA)),
                ),
                alignment: Alignment.center,
                child: Text(
                  TaskCategory.iconFor(offer.category),
                  style: const TextStyle(fontSize: 22),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      offer.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 15.5,
                        height: 1.25,
                        color: Color(0xFF0F172A),
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      catLabel,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: Color(0xFF64748B),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 11,
                  vertical: 7,
                ),
                decoration: BoxDecoration(
                  color: const Color(0xFFEEF2FF),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: const Color(0xFFC7D2FE)),
                ),
                child: Text(
                  '₹${(AppConfig.isPartnerApp ? offer.price * 0.88 : offer.price).toStringAsFixed(0)}',
                  style: const TextStyle(
                    fontWeight: FontWeight.w900,
                    fontSize: 16.5,
                    color: Color(0xFF1E3A8A),
                  ),
                ),
              ),
            ],
          ),

          if (distText != null || offer.timeSlot.isNotEmpty) ...[
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                if (distText != null)
                  _InfoChip(
                    icon: Icons.near_me_rounded,
                    label: distText,
                    fg: const Color(0xFF9A3412),
                    bg: const Color(0xFFFEF7EE),
                    border: const Color(0xFFFED7AA),
                  ),
                if (offer.timeSlot.isNotEmpty)
                  _InfoChip(
                    icon: Icons.schedule_rounded,
                    label: offer.timeSlot,
                    fg: const Color(0xFF3730A3),
                    bg: const Color(0xFFEEF2FF),
                    border: const Color(0xFFC7D2FE),
                  ),
              ],
            ),
          ],
          const SizedBox(height: 14),

          // Full-width Floating Pill Accept CTA
          SizedBox(
            width: double.infinity,
            height: 46,
            child: ElevatedButton(
              onPressed: offer.isAccepting
                  ? null
                  : () {
                      if (Task.isProfessionalCategory(offer.category)) {
                        TaskOfferQueueService.instance
                            .dismissOfferBySwipe(offer.taskId);
                        FreelancerApplySheet.show(
                          context,
                          taskId: offer.taskId,
                          taskTitle: offer.title,
                        );
                      } else {
                        onAccept();
                      }
                    },
              style: ElevatedButton.styleFrom(
                backgroundColor: Task.isProfessionalCategory(offer.category)
                    ? const Color(0xFF0F766E)
                    : const Color(0xFF16A34A),
                foregroundColor: Colors.white,
                shape: const StadiumBorder(),
                elevation: 0,
              ),
              child: offer.isAccepting
                  ? const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(
                        color: Colors.white,
                        strokeWidth: 2.2,
                      ),
                    )
                  : Text(
                      Task.isProfessionalCategory(offer.category)
                          ? 'Apply Now'
                          : 'Accept Now',
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 0.2,
                      ),
                    ),
            ),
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
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(999),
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
              fontSize: 11.5,
              fontWeight: FontWeight.w700,
              color: fg,
            ),
          ),
        ],
      ),
    );
  }
}
