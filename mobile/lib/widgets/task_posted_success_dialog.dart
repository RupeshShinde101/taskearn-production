import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

/// Clean bottom-sheet slide-up confirmation shown after a task is posted.
/// No price is displayed on the confirmation sheet.
class TaskPostedSuccessDialog extends StatefulWidget {
  final String title;
  final String category;
  final double budget;
  final String? taskId;
  final VoidCallback? onViewTasks;
  final VoidCallback? onGoHome;

  const TaskPostedSuccessDialog({
    super.key,
    required this.title,
    required this.category,
    required this.budget,
    this.taskId,
    this.onViewTasks,
    this.onGoHome,
  });

  static Future<void> show({
    required BuildContext context,
    required String title,
    required String category,
    required double budget,
    String? taskId,
    VoidCallback? onViewTasks,
    VoidCallback? onGoHome,
  }) async {
    await showModalBottomSheet<void>(
      context: context,
      isDismissible: false,
      enableDrag: false,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black.withValues(alpha: 0.48),
      builder: (ctx) => TaskPostedSuccessDialog(
        title: title,
        category: category,
        budget: budget,
        taskId: taskId,
        onViewTasks: onViewTasks,
        onGoHome: onGoHome,
      ),
    );
  }

  @override
  State<TaskPostedSuccessDialog> createState() =>
      _TaskPostedSuccessDialogState();
}

class _TaskPostedSuccessDialogState extends State<TaskPostedSuccessDialog> {
  void _handleTrackTask() {
    Navigator.of(context).pop();
    if (widget.onViewTasks != null) {
      widget.onViewTasks!();
    } else {
      context.go('/my-tasks');
    }
  }

  void _handleDone() {
    Navigator.of(context).pop();
    if (widget.onGoHome != null) {
      widget.onGoHome!();
    } else {
      context.go('/home');
    }
  }

  String _formatCategory(String cat) {
    final clean = cat.trim().replaceAll('_', ' ');
    if (clean.isEmpty) return 'Task';
    return clean
        .split(' ')
        .where((w) => w.isNotEmpty)
        .map((w) => w[0].toUpperCase() + w.substring(1).toLowerCase())
        .join(' ');
  }

  @override
  Widget build(BuildContext context) {
    final categoryLabel = _formatCategory(widget.category);

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _handleTrackTask();
      },
      child: Container(
        width: double.infinity,
        decoration: const BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
        ),
        child: SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Top drag handle
                Center(
                  child: Container(
                    width: 36,
                    height: 4,
                    decoration: BoxDecoration(
                      color: const Color(0xFFCBD5E1),
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                const SizedBox(height: 18),

                // Check icon + Task Posted + Category (no price)
                Row(
                  children: [
                    Container(
                      width: 48,
                      height: 48,
                      decoration: const BoxDecoration(
                        color: Color(0xFF16A34A),
                        shape: BoxShape.circle,
                      ),
                      child: const Icon(
                        Icons.check_rounded,
                        color: Colors.white,
                        size: 28,
                      ),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'Task Posted',
                            style: TextStyle(
                              fontSize: 19,
                              fontWeight: FontWeight.w700,
                              color: Color(0xFF0F172A),
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            categoryLabel,
                            style: const TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w600,
                              color: Color(0xFF64748B),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),

                const Text(
                  'Waiting for nearby helper to accept.',
                  style: TextStyle(
                    fontSize: 13.5,
                    color: Color(0xFF334155),
                    fontWeight: FontWeight.w500,
                  ),
                ),
                const SizedBox(height: 20),

                // Side-by-side Done & Track Task buttons
                Row(
                  children: [
                    Expanded(
                      child: SizedBox(
                        height: 48,
                        child: OutlinedButton(
                          onPressed: _handleDone,
                          style: OutlinedButton.styleFrom(
                            foregroundColor: const Color(0xFF0F172A),
                            side: const BorderSide(color: Color(0xFFCBD5E1)),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(24),
                            ),
                          ),
                          child: const Text(
                            'Done',
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: SizedBox(
                        height: 48,
                        child: ElevatedButton(
                          onPressed: _handleTrackTask,
                          style: ElevatedButton.styleFrom(
                            backgroundColor: const Color(0xFF2563EB),
                            foregroundColor: Colors.white,
                            elevation: 0,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(24),
                            ),
                          ),
                          child: const Text(
                            'Track Task',
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
