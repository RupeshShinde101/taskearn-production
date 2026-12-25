import 'package:flutter/material.dart';

/// Standard white AppBar with a 1px bottom divider and right-aligned step/radius label.
PreferredSizeWidget buildTaskFlowAppBar(
  BuildContext context, {
  required String title,
  required String trailingText,
}) {
  return AppBar(
    backgroundColor: Colors.white,
    surfaceTintColor: Colors.white,
    elevation: 0,
    bottom: PreferredSize(
      preferredSize: const Size.fromHeight(1),
      child: Container(height: 1, color: const Color(0xFFE2E8F0)),
    ),
    leading: IconButton(
      icon: const Icon(Icons.arrow_back_rounded, color: Color(0xFF0F172A)),
      onPressed: () => Navigator.of(context).pop(),
    ),
    title: Text(
      title,
      style: const TextStyle(
        fontSize: 17.5,
        fontWeight: FontWeight.w700,
        color: Color(0xFF0F172A),
      ),
    ),
    actions: [
      Padding(
        padding: const EdgeInsets.only(right: 14),
        child: Center(
          child: Text(
            trailingText,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: Colors.grey.shade600,
            ),
          ),
        ),
      ),
    ],
  );
}

/// Fixed white bottom action bar shared across task-flow location and pricing screens.
class TaskFlowBottomButtonBar extends StatelessWidget {
  final String label;
  final bool loading;
  final VoidCallback onPressed;
  final double borderRadius;
  final bool showArrow;

  const TaskFlowBottomButtonBar({
    super.key,
    required this.label,
    required this.loading,
    required this.onPressed,
    this.borderRadius = 12,
    this.showArrow = true,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: EdgeInsets.fromLTRB(
        16,
        12,
        16,
        MediaQuery.of(context).padding.bottom + 12,
      ),
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(top: BorderSide(color: Color(0xFFE2E8F0))),
      ),
      child: SizedBox(
        width: double.infinity,
        height: 50,
        child: ElevatedButton(
          onPressed: loading ? null : onPressed,
          style: ElevatedButton.styleFrom(
            backgroundColor: const Color(0xFF2563EB),
            foregroundColor: Colors.white,
            disabledBackgroundColor: const Color(0xFF94A3B8),
            elevation: 0,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(borderRadius),
            ),
          ),
          child: loading
              ? const SizedBox(
                  width: 22,
                  height: 22,
                  child: CircularProgressIndicator(
                    color: Colors.white,
                    strokeWidth: 2.5,
                  ),
                )
              : (showArrow
                  ? Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Text(
                          label,
                          style: const TextStyle(
                            fontSize: 15.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(width: 8),
                        const Icon(Icons.arrow_forward_rounded, size: 19),
                      ],
                    )
                  : Text(
                      label,
                      style: const TextStyle(
                        fontSize: 15.5,
                        fontWeight: FontWeight.w700,
                      ),
                    )),
        ),
      ),
    );
  }
}
