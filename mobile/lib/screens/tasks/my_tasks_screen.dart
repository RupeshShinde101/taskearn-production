import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../core/app_config.dart';
import '../../providers/auth_provider.dart';
import '../../providers/task_provider.dart';
import '../../providers/wallet_provider.dart';
import '../../models/home_service_option.dart';
import '../../models/task.dart';
import '../../theme/app_theme.dart';
import '../../widgets/task_card.dart';
import '../../widgets/confirm_payment_dialog.dart';
import '../../widgets/task_empty_state_illustration.dart';
import '../../services/notification_service.dart';
import 'edit_task_screen.dart';

class MyTasksScreen extends StatefulWidget {
  const MyTasksScreen({super.key});

  @override
  State<MyTasksScreen> createState() => _MyTasksScreenState();
}

class _MyTasksScreenState extends State<MyTasksScreen> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      context.read<TaskProvider>().fetchMyTasks();
    });
  }

  @override
  Widget build(BuildContext context) {
    final isPartner = AppConfig.isPartnerApp;

    return DefaultTabController(
      key: ValueKey(isPartner),
      length: 2,
      child: Scaffold(
        appBar: AppBar(
          title: Text(isPartner ? 'My Partner Jobs' : 'My Tasks'),
          bottom: TabBar(
            labelColor: AppColors.primary,
            unselectedLabelColor: AppColors.gray,
            indicatorColor: AppColors.primary,
            tabs: [
              if (!isPartner) const Tab(text: 'Posted'),
              if (isPartner) const Tab(text: 'Accepted'),
              const Tab(text: 'Completed'),
            ],
          ),
        ),
        body: Consumer<TaskProvider>(
          builder: (_, tasks, __) {
            // Show full spinner only on the very first load (no cached data yet).
            // On subsequent refreshes show cached data + a subtle top progress bar.
            final firstLoad = tasks.isLoadingMy && !tasks.hasMyTasksData;
            if (firstLoad) {
              return const Center(child: CircularProgressIndicator());
            }

            // Bottom inset so content never hides behind the floating navbar.
            // viewPadding.bottom = raw device safe-area (unaffected by nested
            // Scaffolds); +75 covers the navbar container (65) + padding (10).
            final navbarInset =
                MediaQuery.of(context).viewPadding.bottom + 75;

            return Padding(
              padding: EdgeInsets.only(bottom: navbarInset),
              child: Stack(
                children: [
                  TabBarView(
                    children: [
                      if (!isPartner)
                        _PostedTaskList(tasks: tasks.myPostedTasks),
                      if (isPartner)
                        _TaskList(
                          tasks: tasks.myAcceptedTasks,
                          emptyMsg: 'No accepted jobs',
                          onTap: (t) => context.push('/task-in-progress/${t.id}'),
                        ),
                      _CompletedTaskList(
                        tasks: tasks.myCompletedTasks,
                        onTap: (t) => context.push('/task/${t.id}'),
                      ),
                    ],
                  ),
                  // Subtle top bar shown while silently refreshing cached data.
                  if (tasks.isLoadingMy)
                    const Positioned(
                      top: 0,
                      left: 0,
                      right: 0,
                      child: LinearProgressIndicator(minHeight: 2),
                    ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}

// ── Posted tasks tab — full poster-management UI ─────────────────────────────
class _PostedTaskList extends StatelessWidget {
  final List<Task> tasks;
  const _PostedTaskList({required this.tasks});

  static const _cancellableStatuses = {'posted', 'accepted', 'in_progress'};
  // Tasks in these states are finished/cancelled — hide from the Posted tab.
  static const _terminalStatuses = {
    'done', 'finished', 'paid', 'verified', 'payment_released',
    'cancelled', 'poster_cancelled', 'rejected', 'expired',
  };

  @override
  Widget build(BuildContext context) {
    final visibleTasks =
        tasks.where((t) => !_terminalStatuses.contains(t.status)).toList();

    if (visibleTasks.isEmpty) {
      return LayoutBuilder(
        builder: (context, constraints) => SingleChildScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: EdgeInsets.fromLTRB(24, 16, 24, MediaQuery.of(context).viewPadding.bottom + 80),
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: constraints.maxHeight - 20),
            child: const Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  EmptyTasksClipboardIllustration(type: EmptyTasksClipboardType.posted),
                  SizedBox(height: 12),
                  Text(
                    'No posted tasks',
                    style: TextStyle(
                      color: AppColors.dark,
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  SizedBox(height: 4),
                  Text(
                    'Tap + to post a new task for local helpers',
                    style: TextStyle(color: AppColors.gray, fontSize: 13),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    return RefreshIndicator(
      onRefresh: () => context.read<TaskProvider>().fetchMyTasks(),
      child: ListView.builder(
        padding: EdgeInsets.only(
            bottom: MediaQuery.of(context).viewPadding.bottom + 80),
        itemCount: visibleTasks.length,
        itemBuilder: (_, i) {
          final t = visibleTasks[i];
          final hasHelper = t.helperId != null && t.helperId!.isNotEmpty;
          final stLower = t.status.toLowerCase();
          final storeStLower = (t.storeOrderStatus ?? '').toLowerCase();
          final openInProgress = hasHelper ||
              stLower == 'in_progress' ||
              stLower == 'assigned' ||
              stLower == 'completed' ||
              stLower == 'verify_pending' ||
              (t.isStoreDeliveryOrder &&
                  storeStLower.isNotEmpty &&
                  storeStLower != 'pending_store_acceptance' &&
                  storeStLower != 'rejected' &&
                  storeStLower != 'expired');
          final canCancel = _cancellableStatuses.contains(t.status);
          final needsVerify = t.status == 'completed' || t.status == 'verify_pending';
          final canEdit = !hasHelper &&
              (t.status == 'posted' || t.status == 'open' || t.status == 'active');

          final isEven = i.isEven;
          final cardBg =
              isEven ? const Color(0xFFEEF2FF) : const Color(0xFFFEF7EE);
          final cardBorder =
              isEven ? const Color(0xFFC7D2FE) : const Color(0xFFFDE2C4);

          return Card(
            color: cardBg,
            elevation: 0,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
              side: BorderSide(color: cardBorder, width: 1.2),
            ),
            margin: const EdgeInsets.fromLTRB(12, 8, 12, 0),
            child: InkWell(
              onTap: () => openInProgress
                  ? context.push('/poster-task-in-progress/${t.id}')
                  : context.push('/task/${t.id}'),
              borderRadius: BorderRadius.circular(16),
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // ── Title + budget row ───────────────────────────────
                    Row(
                      children: [
                        Container(
                          width: 40, height: 40,
                          decoration: BoxDecoration(
                            color: AppColors.primary.withValues(alpha: 0.08),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Center(child: Text(TaskCategory.iconFor(t.category),
                              style: const TextStyle(fontSize: 20))),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(t.title,
                                  style: const TextStyle(
                                      fontWeight: FontWeight.w700,
                                      fontSize: 14,
                                      color: AppColors.dark),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis),
                              const SizedBox(height: 2),
                              Text(t.category,
                                  style: const TextStyle(
                                      color: AppColors.gray, fontSize: 12)),
                            ],
                          ),
                        ),
                      ],
                    ),

                    // ── Status badge + Time Slot badge ───────────────────
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        _StatusBadge(status: t.status, needsVerify: needsVerify),
                        if (HomeBookingDetails.tryParse(t.description, t.category)
                                case final booking?
                            when !booking.isWeightBased &&
                                booking.timeRange.trim().isNotEmpty)
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 9, vertical: 4),
                            decoration: BoxDecoration(
                              color: const Color(0xFFFEF7EE),
                              borderRadius: BorderRadius.circular(8),
                              border:
                                  Border.all(color: const Color(0xFFFED7AA)),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Icon(
                                  Icons.schedule_rounded,
                                  size: 13,
                                  color: Color(0xFFEA580C),
                                ),
                                const SizedBox(width: 4),
                                Text(
                                  booking.timeRange.trim(),
                                  style: const TextStyle(
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w700,
                                    color: Color(0xFF9A3412),
                                  ),
                                ),
                              ],
                            ),
                          ),
                      ],
                    ),

                    // ── Helper info (shown when task is accepted) ───────
                    if (hasHelper) ...[
                      const SizedBox(height: 10),
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 10, vertical: 8),
                        decoration: BoxDecoration(
                          color: AppColors.primary.withValues(alpha: 0.06),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                              color: AppColors.primary.withValues(alpha: 0.2)),
                        ),
                        child: Row(
                          children: [
                            CircleAvatar(
                              radius: 14,
                              backgroundColor:
                                  AppColors.primary.withValues(alpha: 0.15),
                              child: Text(
                                (t.helperName?.isNotEmpty == true)
                                    ? t.helperName![0].toUpperCase()
                                    : 'H',
                                style: const TextStyle(
                                    color: AppColors.primary,
                                    fontWeight: FontWeight.w700,
                                    fontSize: 12),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  const Text('Helper Assigned',
                                      style: TextStyle(
                                          color: AppColors.gray,
                                          fontSize: 10,
                                          fontWeight: FontWeight.w500)),
                                  Text(
                                    t.helperName ?? 'Helper',
                                    style: const TextStyle(
                                        color: AppColors.dark,
                                        fontWeight: FontWeight.w600,
                                        fontSize: 13),
                                  ),
                                ],
                              ),
                            ),
                            const Icon(Icons.person_outline,
                                color: AppColors.primary, size: 18),
                          ],
                        ),
                      ),
                    ],

                    // ── Action buttons ──────────────────────────────────
                    // Contact buttons for helper (In-app Chat & Phone Call)
                    if (hasHelper) ...[
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          if (t.helperPhone != null && t.helperPhone!.isNotEmpty) ...[
                            Expanded(
                              child: OutlinedButton.icon(
                                icon: const Icon(Icons.call, size: 16),
                                label: const Text('Call'),
                                style: OutlinedButton.styleFrom(
                                  foregroundColor: AppColors.success,
                                  side: const BorderSide(color: AppColors.success),
                                  minimumSize: const Size(double.infinity, 36),
                                  padding: const EdgeInsets.symmetric(horizontal: 8),
                                ),
                                onPressed: () async {
                                  final uri = Uri(scheme: 'tel', path: t.helperPhone);
                                  try {
                                    await launchUrl(uri,
                                        mode: LaunchMode.externalApplication);
                                  } catch (_) {}
                                },
                              ),
                            ),
                            const SizedBox(width: 8),
                          ],
                          Expanded(
                            child: OutlinedButton.icon(
                              icon: const Icon(Icons.chat_bubble_outline_rounded, size: 16),
                              label: const Text('Chat'),
                              style: OutlinedButton.styleFrom(
                                foregroundColor: const Color(0xFF6366F1),
                                side: const BorderSide(color: Color(0xFF6366F1)),
                                minimumSize: const Size(double.infinity, 36),
                                padding: const EdgeInsets.symmetric(horizontal: 8),
                              ),
                              onPressed: () {
                                context.push(
                                  '/chat/' + t.id,
                                  extra: {
                                    'taskId': t.id,
                                    'taskTitle': t.title,
                                    'otherName': t.helperName ?? 'Helper',
                                    'otherRole': 'Helper',
                                    'otherPhone': t.helperPhone,
                                    'category': t.category,
                                    'budget': t.budget,
                                    'status': t.status,
                                    'isPoster': true,
                                  },
                                );
                              },
                            ),
                          ),
                        ],
                      ),
                    ],

                    if (canEdit || canCancel) ...[
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          // Edit button (only when no helper assigned)
                          if (canEdit) ...[
                            Expanded(
                              child: OutlinedButton.icon(
                                icon: const Icon(Icons.edit_outlined, size: 16),
                                label: const Text('Edit'),
                                onPressed: () async {
                                  final updated =
                                      await Navigator.of(context, rootNavigator: true).push<bool>(
                                    MaterialPageRoute(
                                      fullscreenDialog: true,
                                      builder: (_) =>
                                          EditTaskScreen(task: t),
                                    ),
                                  );
                                  if (updated == true &&
                                      context.mounted) {
                                    context
                                        .read<TaskProvider>()
                                        .fetchMyTasks();
                                  }
                                },
                                style: OutlinedButton.styleFrom(
                                  foregroundColor: AppColors.primary,
                                  side: const BorderSide(
                                      color: AppColors.primary),
                                  minimumSize:
                                      const Size(double.infinity, 38),
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 12),
                                ),
                              ),
                            ),
                            if (canCancel) const SizedBox(width: 8),
                          ],
                          // Cancel button
                          if (canCancel)
                            Expanded(
                              child: OutlinedButton.icon(
                                icon: const Icon(Icons.cancel_outlined,
                                    size: 16),
                                label: Text(hasHelper
                                    ? 'Cancel'
                                    : 'Cancel Task'),
                                onPressed: () =>
                                    _confirmCancel(context, t, hasHelper),
                                style: OutlinedButton.styleFrom(
                                  foregroundColor: AppColors.danger,
                                  side: const BorderSide(
                                      color: AppColors.danger),
                                  minimumSize:
                                      const Size(double.infinity, 38),
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 12),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ],

                    // ── Verify / Pay Now action buttons ────────────────
                    if (needsVerify) ...[
                      const SizedBox(height: 10),
                      if (t.isPrepaid ||
                          t.orderType == 'store_delivery' ||
                          Task.isGroceryOrShoppingCategory(t.category))
                        SizedBox(
                          width: double.infinity,
                          child: ElevatedButton.icon(
                            icon: const Icon(Icons.verified_user_rounded,
                                size: 17),
                            label: const Text('Verify Proof'),
                            style: ElevatedButton.styleFrom(
                              backgroundColor: const Color(0xFF059669),
                              foregroundColor: Colors.white,
                              minimumSize: const Size(double.infinity, 40),
                              shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(10)),
                            ),
                            onPressed: () =>
                                context.push('/poster-task-in-progress/${t.id}'),
                          ),
                        )
                      else
                        Row(
                          children: [
                            Expanded(
                              child: OutlinedButton.icon(
                                icon: const Icon(Icons.remove_red_eye_outlined,
                                    size: 16),
                                label: const Text('Verify'),
                                style: OutlinedButton.styleFrom(
                                  foregroundColor: const Color(0xFFFF6B35),
                                  side: const BorderSide(
                                      color: Color(0xFFFF6B35)),
                                  minimumSize:
                                      const Size(double.infinity, 38),
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 8),
                                ),
                                onPressed: () =>
                                    _showProofDialog(context, t),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: ElevatedButton.icon(
                                icon: const Icon(Icons.payments_outlined,
                                    size: 16),
                                label: const Text('Pay Now'),
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: const Color(0xFFFF6B35),
                                  foregroundColor: Colors.white,
                                  minimumSize:
                                      const Size(double.infinity, 38),
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 8),
                                  shape: RoundedRectangleBorder(
                                      borderRadius:
                                          BorderRadius.circular(8)),
                                ),
                                onPressed: () =>
                                    _showPayNowDialog(context, t),
                              ),
                            ),
                          ],
                        ),
                    ],
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Future<void> _confirmCancel(
      BuildContext context, Task t, bool hasHelper) async {
    final confirm = await showDialog<bool>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.55),
      builder: (ctx) => Dialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
        insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 40),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 28, 24, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Icon + title
              Row(
                children: [
                  Container(
                    width: 44, height: 44,
                    decoration: BoxDecoration(
                      color: AppColors.danger.withValues(alpha: 0.1),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: const Icon(Icons.cancel_outlined,
                        color: AppColors.danger, size: 22),
                  ),
                  const SizedBox(width: 14),
                  const Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Cancel Task',
                          style: TextStyle(
                              fontSize: 18, fontWeight: FontWeight.w800,
                              color: Color(0xFF1E293B), letterSpacing: -0.4)),
                      Text('This cannot be undone',
                          style: TextStyle(fontSize: 12, color: Color(0xFF94A3B8))),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 20),
              // Info banner
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: hasHelper
                      ? const Color(0xFFFFF7ED)
                      : const Color(0xFFFEF2F2),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: hasHelper
                        ? const Color(0xFFFED7AA)
                        : const Color(0xFFFECACA),
                  ),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(
                      hasHelper ? Icons.warning_amber_rounded : Icons.info_outline_rounded,
                      size: 16,
                      color: hasHelper ? const Color(0xFFF97316) : AppColors.danger,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        hasHelper
                            ? 'The helper will be notified and released.'
                            : 'Are you sure you want to cancel this task? It will be removed from the board.',
                        style: TextStyle(
                          fontSize: 13,
                          color: hasHelper
                              ? const Color(0xFFC2410C)
                              : const Color(0xFFDC2626),
                          height: 1.45,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 24),
              // Buttons
              Row(
                children: [
                  Expanded(
                    child: TextButton(
                      onPressed: () => Navigator.of(ctx).pop(false),
                      style: TextButton.styleFrom(
                        foregroundColor: const Color(0xFF64748B),
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                          side: const BorderSide(color: Color(0xFFE2E8F0)),
                        ),
                      ),
                      child: const Text('Keep Task',
                          style: TextStyle(fontWeight: FontWeight.w600, fontSize: 14)),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: ElevatedButton.icon(
                      onPressed: () => Navigator.of(ctx).pop(true),
                      icon: const Icon(Icons.cancel_outlined, size: 16),
                      label: const Text('Yes, Cancel',
                          style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppColors.danger,
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        elevation: 0,
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14)),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
    if (confirm != true || !context.mounted) return;
    final ok = await context
        .read<TaskProvider>()
        .cancelTask(t.id, hasHelper: hasHelper);
    // Show immediate local notification for ALL task cancellations.
    // Uses workmate4u_payment (Importance.max) to guarantee heads-up popup
    // independently of FCM delivery and channel settings.
    if (ok) {
      NotificationService.showCancellationNotification(t.title)
          .catchError((_) {});
    }
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(ok ? 'Task cancelled.' : 'Failed to cancel task.'),
        backgroundColor: ok ? AppColors.success : AppColors.danger,
      ));
    }
  }

  // ── Shows completion proof photo + Pay Now entry point ──────────────────
  void _showProofDialog(BuildContext context, Task t) {
    // If the task object already has the proof URL use it directly;
    // otherwise fetch from the /proofs endpoint (avoids a stale list cache).
    final taskProvider = context.read<TaskProvider>();
    final Future<String?> proofFuture =
        (t.completionProof != null && t.completionProof!.isNotEmpty)
            ? Future.value(t.completionProof)
            : taskProvider
                .fetchTaskProofs(t.id)
                .then((urls) => urls.isEmpty ? null : urls.first);

    showDialog(
      context: context,
      builder: (ctx) => Dialog(
        shape:
            RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        clipBehavior: Clip.antiAlias,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Header
            Container(
              color: AppColors.primary.withValues(alpha: 0.07),
              padding:
                  const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              child: Row(
                children: [
                  const Icon(Icons.task_alt,
                      color: AppColors.primary, size: 20),
                  const SizedBox(width: 8),
                  const Expanded(
                    child: Text('Completion Proof',
                        style: TextStyle(
                            fontWeight: FontWeight.w700, fontSize: 15)),
                  ),
                  GestureDetector(
                    onTap: () => Navigator.pop(ctx),
                    child: const Icon(Icons.close,
                        size: 20, color: AppColors.gray),
                  ),
                ],
              ),
            ),
            // Proof image — fetch from backend if not on the task object
            FutureBuilder<String?>(
              future: proofFuture,
              builder: (_, snap) {
                if (snap.connectionState != ConnectionState.done) {
                  return const SizedBox(
                    height: 120,
                    child: Center(child: CircularProgressIndicator()),
                  );
                }
                final proofUrl = snap.data;
                if (proofUrl != null && proofUrl.isNotEmpty) {
                  return _buildProofImage(proofUrl, height: 240);
                }
                return Container(
                  height: 100,
                  color: AppColors.light,
                  child: const Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.image_not_supported_outlined,
                            color: AppColors.gray, size: 36),
                        SizedBox(height: 4),
                        Text('No proof photo submitted yet.',
                            style: TextStyle(
                                color: AppColors.gray, fontSize: 12)),
                      ],
                    ),
                  ),
                );
              },
            ),
            // Task + helper info
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (t.helperName != null)
                    Text('Submitted by: ${t.helperName}',
                        style: const TextStyle(
                            color: AppColors.gray, fontSize: 12)),
                  const SizedBox(height: 3),
                  Text(t.title,
                      style: const TextStyle(
                          fontWeight: FontWeight.w600, fontSize: 14),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis),
                ],
              ),
            ),
            // Verified button — confirms proof is accepted; pay separately via Pay Now card button
            Padding(
              padding: const EdgeInsets.all(16),
              child: ElevatedButton.icon(
                icon: const Icon(Icons.verified_outlined, size: 18),
                label: const Text('Verified'),
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.success,
                  foregroundColor: Colors.white,
                  minimumSize: const Size(double.infinity, 48),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10)),
                ),
                onPressed: () => Navigator.pop(ctx),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildProofImage(String proof, {double height = 240}) {
    final trimmed = proof.trim();
    Widget content;
    if (trimmed.startsWith('data:')) {
      final commaIdx = trimmed.indexOf(',');
      if (commaIdx != -1) {
        try {
          content = Image.memory(
            base64Decode(trimmed.substring(commaIdx + 1)),
            width: double.infinity,
            height: double.infinity,
            fit: BoxFit.contain,
            errorBuilder: (_, __, ___) => _buildProofError(),
          );
        } catch (_) {
          content = _buildProofError();
        }
      } else {
        content = _buildProofError();
      }
    } else {
      content = Image.network(
        trimmed,
        width: double.infinity,
        height: double.infinity,
        fit: BoxFit.contain,
        loadingBuilder: (_, child, progress) => progress == null
            ? child
            : const Center(child: CircularProgressIndicator()),
        errorBuilder: (_, __, ___) => _buildProofError(),
      );
    }
    return Container(
      width: double.infinity,
      color: const Color(0xFFF1F5F9),
      child: AspectRatio(
        aspectRatio: 4 / 3,
        child: content,
      ),
    );
  }

  Widget _buildProofError() => Container(
        height: 100,
        color: AppColors.light,
        child: const Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.broken_image_outlined,
                  color: AppColors.gray, size: 36),
              SizedBox(height: 4),
              Text('Could not load image',
                  style: TextStyle(color: AppColors.gray, fontSize: 12)),
            ],
          ),
        ),
      );

  // ── Wallet check + price breakdown + payment ─────────────────────────────
  void _showPayNowDialog(BuildContext context, Task t) async {
    if (t.isHomeOrRepair) {
      context.push('/poster-task-in-progress/${t.id}');
      return;
    }
    final wallet = context.read<WalletProvider>();
    await wallet.fetchWallet();
    if (!context.mounted) return;

    final budget = t.budget;
    final charge = t.serviceCharge ?? 0;
    final posterFee = t.posterFee;
    final total = t.totalPosterCost;

    // Insufficient balance check with polished modal
    if (wallet.balance.balance < total) {
      await ConfirmPaymentDialog.showInsufficientBalance(
        context: context,
        totalCost: total,
        currentBalance: wallet.balance.balance,
        budget: budget,
        serviceCharge: charge,
        posterFee: posterFee,
      );
      return;
    }
    if (!context.mounted) return;

    // Show modernized Confirm Payment dialog (Helper receives is removed)
    final ok = await ConfirmPaymentDialog.show(
      context: context,
      budget: budget,
      serviceCharge: charge,
      posterFee: posterFee,
      totalCost: total,
      currentWalletBalance: wallet.balance.balance,
      onConfirm: () => context.read<TaskProvider>().payHelper(t.id),
    );

    if (ok != null && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(ok
              ? 'Payment released to helper successfully!'
              : (context.read<TaskProvider>().error ??
                  'Payment failed. Try again.')),
          backgroundColor: ok ? AppColors.success : AppColors.danger,
        ),
      );
    }
  }
}

class _StatusBadge extends StatelessWidget {
  final String status;
  final bool needsVerify;
  const _StatusBadge({required this.status, required this.needsVerify});

  @override
  Widget build(BuildContext context) {
    final (label, color) = switch (status) {
      'posted' || 'active' => ('Open', AppColors.primary),
      'accepted' || 'in_progress' => ('In Progress', AppColors.warning),
      'completed' || 'verify_pending' => ('Needs Verification', const Color(0xFFFF6B35)),
      'payment_released' => ('Payment Released', AppColors.success),
      'verified' || 'paid' || 'done' || 'finished' => ('Completed', AppColors.success),
      'cancelled' || 'poster_cancelled' => ('Cancelled', AppColors.grayLight),
      'expired' => ('Expired', AppColors.danger),
      'rejected' => ('Rejected', AppColors.danger),
      _ => (status, AppColors.gray),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: color.withValues(alpha: 0.3)),
      ),
      child: Text(label,
          style: TextStyle(
              color: color, fontSize: 11, fontWeight: FontWeight.w600)),
    );
  }
}

// ── Completed tasks tab — shows 48 h expiry countdown ───────────────────────
class _CompletedTaskList extends StatelessWidget {
  final List<Task> tasks;
  final void Function(Task) onTap;

  const _CompletedTaskList({required this.tasks, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthProvider>();
    final currentUserId = auth.user?.id;
    final currentUserPhone = auth.user?.phone;

    final isPartnerApp = AppConfig.isPartnerApp;
    final visible = tasks.where((t) {
      final isPoster = currentUserId != null &&
          (t.posterId == currentUserId ||
              (currentUserPhone != null &&
                  currentUserPhone.isNotEmpty &&
                  t.posterPhone == currentUserPhone));
      // Keep Completed tab strictly role-scoped so Poster tasks never appear
      // in Partner "My Partner Jobs → Completed" (and vice versa).
      return isPartnerApp ? !isPoster : isPoster;
    }).toList();

    if (visible.isEmpty) {
      return LayoutBuilder(
        builder: (context, constraints) => SingleChildScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: EdgeInsets.fromLTRB(24, 16, 24, MediaQuery.of(context).viewPadding.bottom + 80),
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: constraints.maxHeight - 20),
            child: const Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  EmptyTasksClipboardIllustration(type: EmptyTasksClipboardType.completed),
                  SizedBox(height: 12),
                  Text(
                    'No completed tasks',
                    style: TextStyle(
                      color: AppColors.dark,
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  SizedBox(height: 4),
                  Text(
                    'Completed tasks are kept for 48 hours',
                    style: TextStyle(color: AppColors.gray, fontSize: 13),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    return RefreshIndicator(
      onRefresh: () => context.read<TaskProvider>().fetchMyTasks(),
      child: ListView.builder(
        padding: EdgeInsets.only(
            bottom: MediaQuery.of(context).viewPadding.bottom + 80),
        itemCount: visible.length,
        itemBuilder: (_, i) {
          final t = visible[i];
          final isPoster = currentUserId != null &&
              (t.posterId == currentUserId ||
               (currentUserPhone != null && currentUserPhone.isNotEmpty && t.posterPhone == currentUserPhone));

          final expiry = _expiryLabel(t.completedAt);
          final expiryClr = _expiryColor(t.completedAt);
          return Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            child: Card(
              elevation: 1,
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14)),
              child: InkWell(
                onTap: () => onTap(t),
                borderRadius: BorderRadius.circular(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // ── Task info ──────────────────────────────────────────
                    Padding(
                      padding: const EdgeInsets.fromLTRB(14, 14, 14, 10),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              // Category icon
                              Container(
                                width: 38,
                                height: 38,
                                decoration: BoxDecoration(
                                  color: AppColors.primary
                                      .withValues(alpha: 0.08),
                                  borderRadius: BorderRadius.circular(10),
                                ),
                                child: Center(
                                  child: Text(
                                    TaskCategory.iconFor(t.category),
                                    style: const TextStyle(fontSize: 19),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      t.title,
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w700,
                                        fontSize: 14,
                                        color: AppColors.dark,
                                      ),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                    Text(
                                      t.category,
                                      style: const TextStyle(
                                          fontSize: 11,
                                          color: AppColors.gray),
                                    ),
                                  ],
                                ),
                              ),
                              // Budget & Role badge
                              Column(
                                crossAxisAlignment: CrossAxisAlignment.end,
                                children: [
                                  Text(
                                    '₹${t.budget.toStringAsFixed(0)}',
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w800,
                                      fontSize: 16,
                                      color: AppColors.success,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                            horizontal: 6, vertical: 2),
                                        decoration: BoxDecoration(
                                          color: (isPoster ? AppColors.primary : const Color(0xFF8B5CF6))
                                              .withValues(alpha: 0.1),
                                          borderRadius: BorderRadius.circular(5),
                                        ),
                                        child: Text(
                                          isPoster ? 'Posted' : 'Completed',
                                          style: TextStyle(
                                              fontSize: 9.5,
                                              color: isPoster ? AppColors.primary : const Color(0xFF8B5CF6),
                                              fontWeight: FontWeight.w700),
                                        ),
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            ],
                          ),
                          const SizedBox(height: 10),
                          const Divider(height: 1),
                          const SizedBox(height: 10),

                          // ── Partner info row ──────────────────────────────
                          Row(
                            children: [
                              Icon(
                                isPoster ? Icons.handyman_outlined : Icons.person_outline,
                                size: 15,
                                color: AppColors.gray,
                              ),
                              const SizedBox(width: 5),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      isPoster
                                          ? (t.helperName != null && t.helperName!.trim().isNotEmpty
                                              ? 'Helper: ${t.helperName}'
                                              : 'Assigned Helper')
                                          : (t.posterName.trim().isNotEmpty
                                              ? 'Poster: ${t.posterName}'
                                              : 'Unknown Poster'),
                                      style: const TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w600,
                                        color: AppColors.dark,
                                      ),
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                    if ((isPoster ? t.helperId : t.posterId) != null &&
                                        (isPoster ? t.helperId! : t.posterId).isNotEmpty)
                                      Text(
                                        '${isPoster ? "Helper" : "Poster"} ID: ${(isPoster ? t.helperId! : t.posterId).length > 12 ? '${(isPoster ? t.helperId! : t.posterId).substring(0, 12)}…' : (isPoster ? t.helperId! : t.posterId)}',
                                        style: const TextStyle(
                                            fontSize: 10,
                                            color: AppColors.grayLight,
                                            fontFamily: 'monospace'),
                                      ),
                                  ],
                                ),
                              ),
                              if (t.completedAt != null)
                                Text(
                                  _formatDate(t.completedAt!),
                                  style: const TextStyle(
                                      fontSize: 11, color: AppColors.gray),
                                ),
                            ],
                          ),
                        ],
                      ),
                    ),

                    // ── Expiry bar ─────────────────────────────────────────
                    Container(
                        width: double.infinity,
                        padding: const EdgeInsets.symmetric(
                            horizontal: 14, vertical: 7),
                        decoration: BoxDecoration(
                          color: expiryClr.withValues(alpha: 0.07),
                          borderRadius: const BorderRadius.only(
                            bottomLeft: Radius.circular(14),
                            bottomRight: Radius.circular(14),
                          ),
                          border: Border(
                            top: BorderSide(
                                color: expiryClr.withValues(alpha: 0.2)),
                          ),
                        ),
                        child: Row(
                          children: [
                            Icon(Icons.access_time_rounded,
                                size: 13, color: expiryClr),
                            const SizedBox(width: 5),
                            Text(
                              expiry,
                              style: TextStyle(
                                  fontSize: 11,
                                  color: expiryClr,
                                  fontWeight: FontWeight.w600),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  String _formatDate(DateTime dt) =>
      '${dt.day}/${dt.month}/${dt.year % 100}';

  /// Returns a human-readable expiry string based on completedAt + 48 h.
  /// Always returns a valid string so the 48h timer is always visible on completed tasks.
  String _expiryLabel(DateTime? completedAt) {
    if (completedAt == null) return 'Disappears in 48h';
    final target = completedAt.toLocal().add(const Duration(hours: 48));
    final remaining = target.difference(DateTime.now());
    if (remaining.isNegative) return 'Expiring soon (kept for 48h)';
    final h = remaining.inHours;
    final m = remaining.inMinutes % 60;
    if (h >= 1) return 'Disappears in ${h}h ${m}m';
    if (m >= 1) return 'Disappears in ${m}m';
    return 'Expiring in < 1m';
  }

  Color _expiryColor(DateTime? completedAt) {
    if (completedAt == null) return AppColors.primary;
    final target = completedAt.toLocal().add(const Duration(hours: 48));
    final remaining = target.difference(DateTime.now());
    if (remaining.isNegative) return AppColors.danger;
    if (remaining.inHours < 6) return AppColors.danger;
    if (remaining.inHours < 24) return AppColors.warning;
    return AppColors.success;
  }
}


class _TaskList extends StatelessWidget {
  final List<Task> tasks;
  final String emptyMsg;
  final void Function(Task) onTap;

  const _TaskList({
    required this.tasks,
    required this.emptyMsg,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    if (tasks.isEmpty) {
      return LayoutBuilder(
        builder: (context, constraints) => SingleChildScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: EdgeInsets.fromLTRB(24, 16, 24, MediaQuery.of(context).viewPadding.bottom + 80),
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: constraints.maxHeight - 20),
            child: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const EmptyTasksClipboardIllustration(type: EmptyTasksClipboardType.accepted),
                  const SizedBox(height: 12),
                  Text(
                    emptyMsg,
                    style: const TextStyle(
                      color: AppColors.dark,
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 4),
                  const Text(
                    'Browse available tasks and accept one to start earning',
                    style: TextStyle(color: AppColors.gray, fontSize: 13),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    return RefreshIndicator(
      onRefresh: () => context.read<TaskProvider>().fetchMyTasks(),
      child: ListView.builder(
        padding: EdgeInsets.fromLTRB(
            16, 10, 16, MediaQuery.of(context).viewPadding.bottom + 80),
        itemCount: tasks.length,
        itemBuilder: (_, i) {
          final t = tasks[i];
          final isEven = i.isEven;
          return TaskCard(
            task: t,
            cardColor:
                isEven ? const Color(0xFFEEF2FF) : const Color(0xFFFEF7EE),
            borderColor:
                isEven ? const Color(0xFFC7D2FE) : const Color(0xFFFDE2C4),
            onTap: () => onTap(t),
          );
        },
      ),
    );
  }
}

