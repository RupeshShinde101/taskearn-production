part of 'task_in_progress_screen.dart';

class _BreakdownRow extends StatelessWidget {
  final String label;
  final String value;
  final bool bold;
  final Color? valueColor;

  const _BreakdownRow({
    required this.label,
    required this.value,
    this.bold = false,
    this.valueColor,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(
          label,
          style: TextStyle(
            color: bold ? AppColors.dark : AppColors.gray,
            fontSize: 13,
            fontWeight: bold ? FontWeight.w700 : FontWeight.w400,
          ),
        ),
        Text(
          value,
          style: TextStyle(
            color: valueColor ?? (bold ? AppColors.dark : AppColors.gray),
            fontSize: 13,
            fontWeight: bold ? FontWeight.w800 : FontWeight.w600,
          ),
        ),
      ],
    );
  }
}

class _InProgressGroceryItemsList extends StatelessWidget {
  final List<SelectedGroceryItem> items;
  final Set<int> pickedIndices;
  final ValueChanged<int> onTogglePicked;

  const _InProgressGroceryItemsList({
    required this.items,
    required this.pickedIndices,
    required this.onTogglePicked,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: List.generate(items.length, (idx) {
        final item = items[idx];
        final isPicked = pickedIndices.contains(idx);
        final pkg = item.package.trim();
        final qty = item.qty.trim();
        final kg = item.kg.trim();
        final gram = item.gram.trim();
        final litr = item.litr.trim();
        final brand = item.brand.trim();
        final rupee = item.rupee.trim();

        final tags = <Widget>[
          if (pkg.isNotEmpty)
            _tag(pkg, const Color(0xFFF1F5F9), const Color(0xFF334155)),
          if (qty.isNotEmpty)
            _tag('Qty: $qty', const Color(0xFFEFF6FF), const Color(0xFF1D4ED8)),
          if (kg.isNotEmpty)
            _tag('$kg kg', const Color(0xFFF0FDF4), const Color(0xFF15803D)),
          if (gram.isNotEmpty)
            _tag('$gram g', const Color(0xFFF0FDF4), const Color(0xFF15803D)),
          if (litr.isNotEmpty)
            _tag('$litr L', const Color(0xFFE0F2FE), const Color(0xFF0284C7)),
          if (brand.isNotEmpty)
            _tag(brand, const Color(0xFFFAF5FF), const Color(0xFF7E22CE)),
          if (rupee.isNotEmpty)
            _tag('Est. ₹$rupee', const Color(0xFFFFFBEB),
                const Color(0xFFB45309)),
        ];

        return GestureDetector(
          onTap: () => onTogglePicked(idx),
          child: Container(
            width: double.infinity,
            margin: EdgeInsets.only(bottom: idx == items.length - 1 ? 0 : 8),
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: isPicked ? const Color(0xFFF0FDF4) : Colors.white,
              borderRadius: BorderRadius.circular(13),
              border: Border.all(
                color: isPicked
                    ? const Color(0xFF86EFAC)
                    : const Color(0xFFE2E8F0),
                width: 1.1,
              ),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Container(
                  width: 50,
                  height: 50,
                  decoration: BoxDecoration(
                    color: const Color(0xFFF8FAFC),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: const Color(0xFFE2E8F0)),
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(9),
                    child: item.imageUrl.isNotEmpty
                        ? Image.network(
                            item.imageUrl,
                            width: 50,
                            height: 50,
                            fit: BoxFit.cover,
                            errorBuilder: (_, __, ___) => Center(
                              child: Text(item.emoji,
                                  style: const TextStyle(fontSize: 24)),
                            ),
                          )
                        : Center(
                            child: Text(item.emoji,
                                style: const TextStyle(fontSize: 24)),
                          ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        item.name,
                        style: TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 14,
                          color: isPicked
                              ? const Color(0xFF64748B)
                              : const Color(0xFF0F172A),
                          decoration: isPicked
                              ? TextDecoration.lineThrough
                              : TextDecoration.none,
                          height: 1.25,
                        ),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      if (tags.isNotEmpty) ...[
                        const SizedBox(height: 5),
                        Wrap(spacing: 5, runSpacing: 4, children: tags),
                      ],
                    ],
                  ),
                ),
                const SizedBox(width: 10),
                Container(
                  width: 24,
                  height: 24,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: isPicked
                        ? const Color(0xFF16A34A)
                        : Colors.transparent,
                    border: Border.all(
                      color: isPicked
                          ? const Color(0xFF16A34A)
                          : const Color(0xFF94A3B8),
                      width: 1.8,
                    ),
                  ),
                  child: isPicked
                      ? const Icon(Icons.check_rounded,
                          size: 15, color: Colors.white)
                      : null,
                ),
              ],
            ),
          ),
        );
      }),
    );
  }

  static Widget _tag(String text, Color bg, Color textCol) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Text(
        text,
        style: TextStyle(
            fontSize: 11.5, fontWeight: FontWeight.w700, color: textCol),
      ),
    );
  }
}

class _NavigatePillButton extends StatelessWidget {
  final Color bgColor;
  final Color fgColor;
  final VoidCallback onTap;

  const _NavigatePillButton({
    required this.bgColor,
    required this.fgColor,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: bgColor,
      borderRadius: BorderRadius.circular(20),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(20),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'Navigate',
                style: TextStyle(
                  color: fgColor,
                  fontSize: 12.5,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(width: 3),
              Icon(Icons.north_east_rounded, size: 14, color: fgColor),
            ],
          ),
        ),
      ),
    );
  }
}

class _DottedVerticalConnector extends StatelessWidget {
  const _DottedVerticalConnector();

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: List.generate(
        4,
        (i) => Container(
          width: 3,
          height: 3,
          margin: EdgeInsets.only(bottom: i == 3 ? 0 : 3.5),
          decoration: const BoxDecoration(
            color: Color(0xFF94A3B8),
            shape: BoxShape.circle,
          ),
        ),
      ),
    );
  }
}

class _DashedBorderBox extends StatelessWidget {
  final Widget child;
  final double borderRadius;
  final Color color;

  const _DashedBorderBox({
    required this.child,
    this.borderRadius = 14,
    this.color = const Color(0xFF94A3B8),
  });

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      painter: _DashedRRectPainter(
        borderRadius: borderRadius,
        color: color,
      ),
      child: child,
    );
  }
}

class _DashedRRectPainter extends CustomPainter {
  final double borderRadius;
  final Color color;

  _DashedRRectPainter({required this.borderRadius, required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 1.4
      ..style = PaintingStyle.stroke;

    final rrect = RRect.fromRectAndRadius(
      Offset.zero & size,
      Radius.circular(borderRadius),
    );
    final path = Path()..addRRect(rrect);
    const dashWidth = 6.0;
    const dashSpace = 4.0;
    for (final metric in path.computeMetrics()) {
      double distance = 0;
      while (distance < metric.length) {
        final end = (distance + dashWidth).clamp(0.0, metric.length);
        canvas.drawPath(metric.extractPath(distance, end), paint);
        distance += dashWidth + dashSpace;
      }
    }
  }

  @override
  bool shouldRepaint(covariant _DashedRRectPainter oldDelegate) =>
      oldDelegate.color != color || oldDelegate.borderRadius != borderRadius;
}
