import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../../core/config/app_config.dart';
import '../../partner/garage/garage_my_jobs_view.dart';
import '../../../shared/providers/auth_provider.dart';
import '../../../shared/providers/notification_provider.dart';
import '../../../shared/providers/task_provider.dart';
import '../../../shared/providers/wallet_provider.dart';
import '../../../core/utils/image_utils.dart';
import '../../../shared/models/home_service_option.dart';
import '../../../shared/models/task.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/stitch_theme.dart';
import '../../../shared/widgets/task_card.dart';
import '../../../core/notifications/notification_service.dart';
import 'edit_task_screen.dart';
import 'task_applicants_screen.dart';

class MyTasksScreen extends StatefulWidget {
  const MyTasksScreen({super.key});

  @override
  State<MyTasksScreen> createState() => _MyTasksScreenState();
}

class _MyTasksScreenState extends State<MyTasksScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      context.read<TaskProvider>().fetchMyTasks();
    });
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isPartner = AppConfig.isPartnerApp;
    final auth = context.watch<AuthProvider>();
    final authUser = auth.user;
    if (isPartner && authUser?.isGaragePartner == true) {
      return Consumer<TaskProvider>(
        builder: (_, tasks, __) => GarageMyJobsView(
          garageName: (authUser?.name ?? '').trim().isNotEmpty
              ? authUser!.name.trim()
              : 'Garage Partner',
          acceptedJobs: tasks.myAcceptedTasks,
          completedJobs: tasks.myCompletedTasks,
          loading: tasks.isLoadingMy && !tasks.hasMyTasksData,
          onRefresh: () => tasks.fetchMyTasks(),
        ),
      );
    }
    final wallet = context.watch<WalletProvider>();
    final notifications = context.watch<NotificationProvider>();
    final firstName = auth.user?.name.split(' ').first ?? 'V';
    final currentUserId = auth.user?.id;
    final currentUserPhone = auth.user?.phone;

    return Scaffold(
      backgroundColor: StitchColors.canvas,
      body: StitchMapCanvasBackground(
        child: SafeArea(
          top: false,
          bottom: false,
          child: Column(
            children: [
              StitchBrandTopBar(
                includeStatusBarPadding: true,
                backgroundColor: Colors.transparent,
                showBottomBorder: false,
                userInitial: firstName,
                avatarImage: avatarImage(auth.user?.avatar),
                onAvatarTap: () => context.go('/profile'),
                walletBalanceText:
                    '₹${wallet.balance.balance.toStringAsFixed(0)}',
                onWalletTap: () => context.push('/wallet'),
                unreadCount: notifications.unreadCount,
                onNotificationTap: () => context.push('/notifications'),
              ),
              // ── Refined Cobalt Top Header & Segmented Tab Pill ──
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    AnimatedBuilder(
                      animation: _tabController,
                      builder: (_, __) => Consumer<TaskProvider>(
                        builder: (_, tProv, __) {
                          final onCompletedTab = _tabController.index == 1;
                          final activeCount = isPartner
                              ? tProv.myAcceptedTasks.length
                              : tProv.myPostedTasks
                                  .where((t) =>
                                      !_PostedTaskList._terminalStatuses
                                          .contains(t.status))
                                  .length;
                          final recentCount = _CompletedTaskList.filterRoleScoped(
                            tProv.myCompletedTasks,
                            isPartnerApp: isPartner,
                            currentUserId: currentUserId,
                            currentUserPhone: currentUserPhone,
                          ).length;
                          final badgeText = onCompletedTab
                              ? '$recentCount recent'
                              : '$activeCount active';
                          return Row(
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      isPartner
                                          ? 'My Partner Jobs'
                                          : 'My Tasks',
                                      style: const TextStyle(
                                        fontSize: 28,
                                        fontWeight: FontWeight.w700,
                                        color: StitchColors.onSurface,
                                        letterSpacing: -0.32,
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      isPartner
                                          ? 'Track your accepted & completed jobs'
                                          : 'Track your posted & completed tasks',
                                      style: const TextStyle(
                                        fontSize: 13.5,
                                        color: StitchColors.onSurfaceVariant,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              AnimatedSwitcher(
                                duration: const Duration(milliseconds: 160),
                                child: Container(
                                  key: ValueKey(badgeText),
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 11, vertical: 5),
                                  decoration: BoxDecoration(
                                    color: StitchColors.surfaceLowest,
                                    borderRadius: BorderRadius.circular(999),
                                    border: Border.all(
                                        color: StitchColors.outlineVariant),
                                    boxShadow: StitchColors.softCardShadow,
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Container(
                                        width: 8,
                                        height: 8,
                                        decoration: const BoxDecoration(
                                          color: StitchColors.primary,
                                          shape: BoxShape.circle,
                                        ),
                                      ),
                                      const SizedBox(width: 6),
                                      Text(
                                        badgeText,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          fontSize: 12,
                                          fontWeight: FontWeight.w600,
                                          color: StitchColors.primary,
                                          fontFeatures: [
                                            FontFeature.tabularFigures(),
                                          ],
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ],
                          );
                        },
                      ),
                    ),
                    const SizedBox(height: 14),
                    Container(
                      padding: const EdgeInsets.all(4),
                      decoration: BoxDecoration(
                        color: StitchColors.surfaceLowest,
                        borderRadius: BorderRadius.circular(999),
                        border:
                            Border.all(color: StitchColors.outlineVariant),
                        boxShadow: StitchColors.softCardShadow,
                      ),
                      child: TabBar(
                        controller: _tabController,
                        dividerColor: Colors.transparent,
                        indicatorSize: TabBarIndicatorSize.tab,
                        indicator: BoxDecoration(
                          gradient: StitchColors.cobaltGradient,
                          borderRadius: BorderRadius.circular(999),
                          boxShadow: [
                            BoxShadow(
                              color: StitchColors.brandCobalt
                                  .withValues(alpha: 0.22),
                              blurRadius: 8,
                              offset: const Offset(0, 2),
                            ),
                          ],
                        ),
                        labelColor: Colors.white,
                        unselectedLabelColor: StitchColors.onSurfaceVariant,
                        labelStyle: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                        ),
                        unselectedLabelStyle: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                        ),
                        tabs: [
                          Tab(
                            height: 40,
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Icon(Icons.assignment_outlined,
                                    size: 16),
                                const SizedBox(width: 6),
                                Flexible(
                                  child: Text(
                                    isPartner ? 'Accepted' : 'Posted',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const Tab(
                            height: 40,
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(Icons.task_alt_rounded, size: 16),
                                SizedBox(width: 6),
                                Flexible(
                                  child: Text(
                                    'Completed',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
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
              Expanded(
                child: Consumer<TaskProvider>(
                  builder: (_, tasks, __) {
                    // Show full spinner only on the very first load (no cached data yet).
                    // On subsequent refreshes show cached data + a subtle top progress bar.
                    final firstLoad =
                        tasks.isLoadingMy && !tasks.hasMyTasksData;
                    if (firstLoad) {
                      return const Center(
                        child: CircularProgressIndicator(
                          color: StitchColors.primary,
                        ),
                      );
                    }

                    // Bottom inset so content never hides behind the floating navbar.
                    final navbarInset =
                        MediaQuery.of(context).viewPadding.bottom + 75;

                    return Padding(
                      padding: EdgeInsets.only(bottom: navbarInset),
                      child: Stack(
                        children: [
                          TabBarView(
                            controller: _tabController,
                            children: [
                              if (!isPartner)
                                _PostedTaskList(tasks: tasks.myPostedTasks),
                              if (isPartner)
                                _TaskList(
                                  tasks: tasks.myAcceptedTasks,
                                  emptyMsg: 'No accepted jobs',
                                  onTap: (t) => context
                                      .push('/task-in-progress/${t.id}'),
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
                              child: LinearProgressIndicator(
                                minHeight: 2,
                                color: StitchColors.primary,
                              ),
                            ),
                        ],
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _StitchTaskEmptyCard extends StatelessWidget {
  final bool completedVariant;
  final String title;
  final String subtitle;
  final Widget footer;

  const _StitchTaskEmptyCard({
    required this.completedVariant,
    required this.title,
    required this.subtitle,
    required this.footer,
  });

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) => SingleChildScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: EdgeInsets.fromLTRB(
            16, 16, 16, MediaQuery.of(context).viewPadding.bottom + 80),
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: constraints.maxHeight - 32),
          child: Center(
            child: StitchFadeSlideIn(
              child: Container(
                width: double.infinity,
                decoration: BoxDecoration(
                  color: StitchColors.surfaceLowest,
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: StitchColors.outlineVariant),
                  boxShadow: StitchColors.softCardShadow,
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(19),
                  child: Stack(
                    children: [
                      if (!completedVariant)
                        Positioned(
                          top: -48,
                          right: -48,
                          child: IgnorePointer(
                            child: Container(
                              width: 144,
                              height: 144,
                              decoration: const BoxDecoration(
                                color: StitchColors.surfaceLow,
                                shape: BoxShape.circle,
                              ),
                            ),
                          ),
                        )
                      else
                        const Positioned(
                          top: 48,
                          left: 0,
                          right: 0,
                          height: 96,
                          child: IgnorePointer(
                            child: StitchCitySkylineSilhouette(),
                          ),
                        ),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(24, 32, 24, 32),
                        child: SizedBox(
                          width: double.infinity,
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              StitchClipboardIllustration(
                                completedVariant: completedVariant,
                                size: completedVariant ? 128 : 122,
                              ),
                              const SizedBox(height: 14),
                              Text(
                                title,
                                textAlign: TextAlign.center,
                                style: const TextStyle(
                                  color: StitchColors.onSurface,
                                  fontSize: 22,
                                  fontWeight: FontWeight.w600,
                                  letterSpacing: -0.18,
                                ),
                              ),
                              const SizedBox(height: 6),
                              ConstrainedBox(
                                constraints:
                                    const BoxConstraints(maxWidth: 280),
                                child: Text(
                                  subtitle,
                                  textAlign: TextAlign.center,
                                  style: const TextStyle(
                                    color: StitchColors.onSurfaceVariant,
                                    fontSize: 14,
                                    height: 1.4,
                                  ),
                                ),
                              ),
                              const SizedBox(height: 18),
                              footer,
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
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
      return _StitchTaskEmptyCard(
        completedVariant: false,
        title: 'No posted tasks',
        subtitle: 'Tap + to post a new task for local helpers',
        footer: StitchPressScale(
          pressedScale: 0.98,
          child: Container(
            decoration: BoxDecoration(
              gradient: StitchColors.cobaltGradient,
              borderRadius: BorderRadius.circular(999),
              boxShadow: [
                BoxShadow(
                  color: StitchColors.brandCobalt.withValues(alpha: 0.28),
                  blurRadius: 12,
                  offset: const Offset(0, 4),
                ),
              ],
            ),
            child: ElevatedButton.icon(
              onPressed: () => context.push('/post-task'),
              icon: const Icon(Icons.add_rounded, size: 18),
              label: const Text(
                'Post a Task',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                ),
              ),
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.transparent,
                shadowColor: Colors.transparent,
                foregroundColor: Colors.white,
                minimumSize: const Size(0, 46),
                padding:
                    const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(999),
                ),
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
            bottom: MediaQuery.of(context).viewPadding.bottom + 104),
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

          return StitchFadeSlideIn(
            delay: Duration(milliseconds: (i.clamp(0, 6)) * 30),
            child: Container(
              margin: const EdgeInsets.fromLTRB(16, 10, 16, 0),
              decoration: BoxDecoration(
                color: StitchColors.surfaceLowest,
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: StitchColors.outlineVariant),
                boxShadow: StitchColors.softCardShadow,
              ),
              child: Material(
                color: Colors.transparent,
                child: InkWell(
                  onTap: () => openInProgress
                      ? context.push('/poster-task-in-progress/${t.id}')
                      : context.push('/task/${t.id}'),
                  borderRadius: BorderRadius.circular(20),
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // ── Title + budget row ───────────────────────────────
                        Row(
                          children: [
                            Container(
                              width: 40,
                              height: 40,
                              decoration: BoxDecoration(
                                color: StitchColors.surfaceLow,
                                borderRadius: BorderRadius.circular(12),
                                border: Border.all(
                                    color: StitchColors.outlineVariant),
                              ),
                              child: Center(
                                child: Text(TaskCategory.iconFor(t.category),
                                    style: const TextStyle(fontSize: 20)),
                              ),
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
                                          color: StitchColors.onSurface),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis),
                                  const SizedBox(height: 2),
                                  Text(t.category,
                                      style: const TextStyle(
                                          color: StitchColors.onSurfaceVariant,
                                          fontSize: 12)),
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

                    // ── Freelancer Applicants CTA (shown before hiring) ───
                    if (!hasHelper && Task.isProfessionalCategory(t.category)) ...[
                      const SizedBox(height: 10),
                      SizedBox(
                        width: double.infinity,
                        child: OutlinedButton.icon(
                          onPressed: () async {
                            await Navigator.of(context).push(
                              MaterialPageRoute(
                                builder: (_) => TaskApplicantsScreen(task: t),
                              ),
                            );
                            if (context.mounted) {
                              context.read<TaskProvider>().fetchMyTasks();
                            }
                          },
                          icon: const Icon(Icons.people_outline_rounded, size: 18),
                          label: Text(
                              'Review Applicants (${t.applicantsCount}/20)'),
                          style: OutlinedButton.styleFrom(
                            foregroundColor: const Color(0xFF0F766E),
                            side: const BorderSide(color: Color(0xFF0F766E)),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                          ),
                        ),
                      ),
                    ],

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
                                  '/chat/${t.id}',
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
                  ],
                ),
              ),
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

  static List<Task> filterRoleScoped(
    List<Task> tasks, {
    required bool isPartnerApp,
    required String? currentUserId,
    required String? currentUserPhone,
  }) {
    return tasks.where((t) {
      final isPoster = currentUserId != null &&
          (t.posterId == currentUserId ||
              (currentUserPhone != null &&
                  currentUserPhone.isNotEmpty &&
                  t.posterPhone == currentUserPhone));
      // Keep Completed tab strictly role-scoped so Poster tasks never appear
      // in Partner "My Partner Jobs -> Completed" (and vice versa).
      return isPartnerApp ? !isPoster : isPoster;
    }).toList();
  }

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthProvider>();
    final currentUserId = auth.user?.id;
    final currentUserPhone = auth.user?.phone;

    final isPartnerApp = AppConfig.isPartnerApp;
    final visible = filterRoleScoped(
      tasks,
      isPartnerApp: isPartnerApp,
      currentUserId: currentUserId,
      currentUserPhone: currentUserPhone,
    );

    if (visible.isEmpty) {
      return _StitchTaskEmptyCard(
        completedVariant: true,
        title: 'No completed tasks',
        subtitle: 'Completed tasks are kept for 48 hours',
        footer: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
          decoration: BoxDecoration(
            color: StitchColors.surfaceLow,
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: StitchColors.outlineVariant),
          ),
          child: const Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.schedule_rounded,
                  size: 15, color: StitchColors.primary),
              SizedBox(width: 6),
              Flexible(
                child: Text(
                  '48-hour retention policy',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: StitchColors.primary,
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    }

    return RefreshIndicator(
      color: StitchColors.primary,
      onRefresh: () => context.read<TaskProvider>().fetchMyTasks(),
      child: ListView.builder(
        padding: EdgeInsets.only(
            bottom: MediaQuery.of(context).viewPadding.bottom + 104),
        itemCount: visible.length,
        itemBuilder: (_, i) {
          final t = visible[i];
          final isPoster = currentUserId != null &&
              (t.posterId == currentUserId ||
               (currentUserPhone != null && currentUserPhone.isNotEmpty && t.posterPhone == currentUserPhone));

          final expiry = _expiryLabel(t.completedAt);
          final expiryClr = _expiryColor(t.completedAt);
          return StitchFadeSlideIn(
            delay: Duration(milliseconds: (i.clamp(0, 6)) * 30),
            child: Container(
              margin: const EdgeInsets.fromLTRB(16, 10, 16, 0),
              decoration: BoxDecoration(
                color: StitchColors.surfaceLowest,
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: StitchColors.outlineVariant),
                boxShadow: StitchColors.softCardShadow,
              ),
              child: Material(
                color: Colors.transparent,
                child: InkWell(
                  onTap: () => onTap(t),
                  borderRadius: BorderRadius.circular(20),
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
                            bottomLeft: Radius.circular(19),
                            bottomRight: Radius.circular(19),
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
      return _StitchTaskEmptyCard(
        completedVariant: false,
        title: emptyMsg,
        subtitle: 'Browse available tasks and accept one to start earning',
        footer: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
          decoration: BoxDecoration(
            color: StitchColors.surfaceLow,
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: StitchColors.outlineVariant),
          ),
          child: const Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.explore_outlined,
                  size: 15, color: StitchColors.primary),
              SizedBox(width: 6),
              Text(
                'Check nearby tasks on Home',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: StitchColors.primary,
                ),
              ),
            ],
          ),
        ),
      );
    }

    return RefreshIndicator(
      color: StitchColors.primary,
      onRefresh: () => context.read<TaskProvider>().fetchMyTasks(),
      child: ListView.builder(
        padding: EdgeInsets.fromLTRB(
            16, 10, 16, MediaQuery.of(context).viewPadding.bottom + 80),
        itemCount: tasks.length,
        itemBuilder: (_, i) {
          final t = tasks[i];
          return StitchFadeSlideIn(
            delay: Duration(milliseconds: (i.clamp(0, 6)) * 30),
            child: TaskCard(
              task: t,
              cardColor: StitchColors.surfaceLowest,
              borderColor: StitchColors.outlineVariant,
              onTap: () => onTap(t),
            ),
          );
        },
      ),
    );
  }
}

