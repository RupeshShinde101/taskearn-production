import 'dart:async';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import '../providers/task_provider.dart';
import '../widgets/price_boost_slider_card.dart';

/// Tracks newly posted delivery/transport/moving tasks and notifies the poster
/// after 59 seconds with a bottom-sheet price-boost prompt if no helper has
/// accepted the task yet.
class DeliveryAcceptanceMonitor {
  DeliveryAcceptanceMonitor._();
  static final DeliveryAcceptanceMonitor instance =
      DeliveryAcceptanceMonitor._();

  GoRouter? _router;
  final Map<String, Timer> _timers = {};
  final Set<String> _promptedTaskIds = {};

  static const Set<String> trackedCategories = {
    'delivery',
    'transport',
    'moving',
    'pickup',
  };

  void attachRouter(GoRouter router) {
    _router = router;
  }

  void trackPostedTask({
    required String? taskId,
    required String category,
    required double currentBudget,
  }) {
    if (taskId == null || taskId.trim().isEmpty) return;
    final cat = category.toLowerCase().trim();
    if (!trackedCategories.contains(cat)) return;
    if (_promptedTaskIds.contains(taskId)) return;

    _timers[taskId]?.cancel();
    _timers[taskId] = Timer(const Duration(seconds: 59), () {
      _timers.remove(taskId);
      _checkAndPromptBoost(taskId, currentBudget);
    });
  }

  void cancelTask(String? taskId) {
    if (taskId == null || taskId.isEmpty) return;
    _timers.remove(taskId)?.cancel();
    _promptedTaskIds.add(taskId);
  }

  Future<void> _checkAndPromptBoost(String taskId, double fallbackBudget) async {
    if (_promptedTaskIds.contains(taskId)) return;

    final ctx = _router?.routerDelegate.navigatorKey.currentContext;
    if (ctx == null || !ctx.mounted) {
      // Retry briefly if navigation transition just finished.
      Future.delayed(const Duration(seconds: 2), () {
        if (!_promptedTaskIds.contains(taskId)) {
          _checkAndPromptBoost(taskId, fallbackBudget);
        }
      });
      return;
    }

    final provider = ctx.read<TaskProvider>();
    final latestTask = await provider.getTaskDetail(taskId);
    if (latestTask == null) return;

    final status = latestTask.status.toLowerCase().trim();
    final isStillWaiting = (status == 'posted' ||
            status == 'open' ||
            status == 'active') &&
        (latestTask.helperId == null || latestTask.helperId!.isEmpty);

    if (!isStillWaiting) {
      _promptedTaskIds.add(taskId);
      return;
    }

    final liveCtx = _router?.routerDelegate.navigatorKey.currentContext;
    if (liveCtx == null || !liveCtx.mounted) return;
    _promptedTaskIds.add(taskId);

    final baseBudget = latestTask.budget > 0 ? latestTask.budget : fallbackBudget;
    await showIncreasePriceBottomSheet(
      context: liveCtx,
      taskId: taskId,
      taskTitle: latestTask.title,
      currentBudget: baseBudget,
      serviceCharge: latestTask.serviceCharge ?? 0.0,
    );
  }

  static Future<void> showIncreasePriceBottomSheet({
    required BuildContext context,
    required String taskId,
    required String taskTitle,
    required double currentBudget,
    double serviceCharge = 0.0,
  }) async {
    double selectedBoost = 20.0;
    bool saving = false;

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (sheetCtx) {
        return StatefulBuilder(
          builder: (sheetCtx, setSheetState) {
            final newBudget = currentBudget + selectedBoost;
            return SafeArea(
              top: false,
              child: Container(
                padding: EdgeInsets.fromLTRB(
                  18,
                  12,
                  18,
                  MediaQuery.of(sheetCtx).viewInsets.bottom + 18,
                ),
                decoration: const BoxDecoration(
                  color: Color(0xFFF8FAFC),
                  borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Center(
                      child: Container(
                        width: 40,
                        height: 4,
                        decoration: BoxDecoration(
                          color: const Color(0xFFCBD5E1),
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                    ),
                    const SizedBox(height: 14),
                    Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: const Color(0xFFFEF7EE),
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(color: const Color(0xFFFED7AA)),
                      ),
                      child: Row(
                        children: [
                          Container(
                            width: 42,
                            height: 42,
                            decoration: BoxDecoration(
                              color: const Color(0xFFFFEDD5),
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: const Icon(
                              Icons.timer_outlined,
                              color: Color(0xFFEA580C),
                              size: 22,
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Text(
                                  'No one is accepting your task yet',
                                  style: TextStyle(
                                    fontSize: 15.5,
                                    fontWeight: FontWeight.w800,
                                    color: Color(0xFF0F172A),
                                  ),
                                ),
                                const SizedBox(height: 3),
                                Text(
                                  '59s elapsed for "$taskTitle". Increase task value by ₹10–₹50 to attract delivery partners faster.',
                                  style: const TextStyle(
                                    fontSize: 12,
                                    color: Color(0xFF7C2D12),
                                    height: 1.35,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 14),
                    PriceBoostSliderCard(
                      baseBudget: currentBudget,
                      boostAmount: selectedBoost,
                      minBoost: 10.0,
                      maxBoost: 50.0,
                      title: 'Increase Task Price',
                      subtitle: 'Slide from +₹10 up to +₹50',
                      onBoostChanged: (val) {
                        setSheetState(() => selectedBoost = val);
                      },
                    ),
                    const SizedBox(height: 16),
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton(
                            onPressed: saving
                                ? null
                                : () => Navigator.of(sheetCtx).pop(),
                            style: OutlinedButton.styleFrom(
                              padding: const EdgeInsets.symmetric(vertical: 14),
                              side: const BorderSide(color: Color(0xFFCBD5E1)),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(14),
                              ),
                              backgroundColor: Colors.white,
                            ),
                            child: const Text(
                              'Keep ₹ Same',
                              style: TextStyle(
                                fontWeight: FontWeight.w700,
                                color: Color(0xFF475569),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          flex: 2,
                          child: ElevatedButton(
                            onPressed: saving
                                ? null
                                : () async {
                                    setSheetState(() => saving = true);
                                    final tp = context.read<TaskProvider>();
                                    final ok = await tp.updateTask(taskId, {
                                      'price': newBudget,
                                      'budget': newBudget,
                                      if (serviceCharge > 0)
                                        'service_charge': serviceCharge,
                                    });
                                    if (!sheetCtx.mounted) return;
                                    Navigator.of(sheetCtx).pop();
                                    if (context.mounted) {
                                      ScaffoldMessenger.of(context)
                                          .showSnackBar(
                                        SnackBar(
                                          content: Text(
                                            ok
                                                ? 'Task value increased to ₹${newBudget.toInt()} (+₹${selectedBoost.toInt()})'
                                                : (tp.error ??
                                                    'Could not update task value'),
                                          ),
                                          backgroundColor: ok
                                              ? const Color(0xFF16A34A)
                                              : const Color(0xFFDC2626),
                                        ),
                                      );
                                    }
                                  },
                            style: ElevatedButton.styleFrom(
                              padding: const EdgeInsets.symmetric(vertical: 14),
                              backgroundColor: const Color(0xFF2563EB),
                              foregroundColor: Colors.white,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(14),
                              ),
                              elevation: 0,
                            ),
                            child: saving
                                ? const SizedBox(
                                    width: 18,
                                    height: 18,
                                    child: CircularProgressIndicator(
                                      color: Colors.white,
                                      strokeWidth: 2,
                                    ),
                                  )
                                : Text(
                                    'Increase by +₹${selectedBoost.toInt()}',
                                    style: const TextStyle(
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
              ),
            );
          },
        );
      },
    );
  }
}
