import 'package:flutter/material.dart';
import '../models/home_service_option.dart';
import '../models/task.dart';

/// Clean structured summary card replacing raw "Description" boxes on
/// Task Detail & Task In-Progress screens. Strips internal tags and formats
/// service options, hourly rates, duration, time slots, or repair details.
class TaskStructuredInfoCard extends StatelessWidget {
  final Task task;

  const TaskStructuredInfoCard({super.key, required this.task});

  @override
  Widget build(BuildContext context) {
    final normCat = Task.normalizeCategoryKey(task.category);
    final isHome = Task.isHomeServiceCategory(normCat);
    final homeDetails = isHome
        ? HomeBookingDetails.tryParse(task.description, normCat)
        : null;
    final isRepair = Task.isRepairCategory(normCat);

    if (homeDetails != null) {
      return _buildHomeSummaryCard(homeDetails, normCat);
    }
    if (isRepair) {
      return _buildRepairSummaryCard(normCat);
    }

    final cleanText = HomeBookingDetails.stripTag(
      Task.unescapeHtml(task.description).replaceAll(
        RegExp(r'\[GROCERY_ITEMS\].*?\[/GROCERY_ITEMS\]', dotAll: true),
        '',
      ),
    ).trim();

    final parsedRows = _parseStructuredRows(cleanText);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _HeaderBar(
            icon: Icons.fact_check_outlined,
            iconBg: const Color(0xFFEEF2FF),
            iconColor: const Color(0xFF2563EB),
            title: 'Task Overview',
            badge: TaskCategory.labelFor(task.category),
          ),
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 12),
            child: Divider(height: 1, color: Color(0xFFE2E8F0)),
          ),
          if (parsedRows.isEmpty)
            Text(
              Task.unescapeHtml(task.title),
              style: const TextStyle(
                fontSize: 13.5,
                color: Color(0xFF334155),
                height: 1.45,
              ),
            )
          else
            ...parsedRows.asMap().entries.map((entry) {
              final isLast = entry.key == parsedRows.length - 1;
              final item = entry.value;
              return Padding(
                padding: EdgeInsets.only(bottom: isLast ? 0 : 10),
                child: _InfoTileRow(
                  icon: item.icon,
                  label: item.label,
                  value: item.value,
                ),
              );
            }),
        ],
      ),
    );
  }

  Widget _buildHomeSummaryCard(HomeBookingDetails details, String normCat) {
    final boost = details.boostAmount;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _HeaderBar(
            icon: Icons.home_repair_service_outlined,
            iconBg: const Color(0xFFEEF2FF),
            iconColor: const Color(0xFF2563EB),
            title: Task.homeServiceTitle(normCat),
            badge: TaskCategory.labelFor(normCat),
          ),
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 12),
            child: Divider(height: 1, color: Color(0xFFE2E8F0)),
          ),
          _InfoTileRow(
            icon: Icons.cleaning_services_outlined,
            label: 'Service Type',
            value: details.packageLabel,
          ),
          const SizedBox(height: 10),
          _InfoTileRow(
            icon: Icons.payments_outlined,
            label: 'Hourly Rate',
            value: '₹${details.hourlyRate.toInt()} / hr',
          ),
          const SizedBox(height: 10),
          _InfoTileRow(
            icon: Icons.hourglass_bottom_rounded,
            label: 'Duration',
            value:
                '${details.hours} ${details.hours == 1 ? 'Hour' : 'Hours'}',
          ),
          const SizedBox(height: 10),
          _InfoTileRow(
            icon: Icons.schedule_rounded,
            label: 'Time Slot',
            value: details.timeRange,
            highlightValue: true,
          ),
          if (boost > 0) ...[
            const SizedBox(height: 10),
            _InfoTileRow(
              icon: Icons.trending_up_rounded,
              label: 'Value Boost',
              value: '+₹${boost.toInt()}',
            ),
          ],
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 12),
            child: Divider(height: 1, color: Color(0xFFE2E8F0)),
          ),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: const Color(0xFFFEF7EE),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: const Color(0xFFFED7AA)),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Expanded(
                  child: Text(
                    'Service Calc (₹${details.hourlyRate.toInt()}/hr × ${details.hours} ${details.hours == 1 ? 'hr' : 'hrs'})',
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: Color(0xFF9A3412),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  '₹${details.baseTotal.toInt()}',
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w900,
                    color: Color(0xFF0F172A),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildRepairSummaryCard(String normCat) {
    final visitTitle = Task.repairVisitTitle(normCat);
    final visitPrice = Task.fixedVisitPriceForRepairCategory(normCat);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _HeaderBar(
            icon: Icons.build_circle_outlined,
            iconBg: const Color(0xFFEEF2FF),
            iconColor: const Color(0xFF2563EB),
            title: visitTitle,
            badge: TaskCategory.labelFor(normCat),
          ),
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 12),
            child: Divider(height: 1, color: Color(0xFFE2E8F0)),
          ),
          const _InfoTileRow(
            icon: Icons.search_rounded,
            label: 'Visit Scope',
            value: 'On-site inspection, fault check & upfront repair quote',
          ),
          const SizedBox(height: 10),
          _InfoTileRow(
            icon: Icons.currency_rupee_rounded,
            label: 'Standard Visit Fee',
            value: '₹${visitPrice.toInt()}',
            highlightValue: true,
          ),
          const SizedBox(height: 10),
          const _InfoTileRow(
            icon: Icons.inventory_2_outlined,
            label: 'Materials & Parts',
            value: 'Paid separately by poster on actual bill if needed',
          ),
        ],
      ),
    );
  }

  List<_ParsedInfoRow> _parseStructuredRows(String text) {
    if (text.isEmpty) return const [];
    final rows = <_ParsedInfoRow>[];
    final lines = text.split('\n').map((l) => l.trim()).where((l) => l.isNotEmpty);
    for (final raw in lines) {
      final line = raw.replaceFirst(RegExp(r'^[-•*→]\s*'), '');
      final kv = RegExp(r'^([^:]{2,32}):\s*(.+)$').firstMatch(line);
      if (kv != null) {
        final key = kv.group(1)!.trim();
        final val = kv.group(2)!.trim();
        rows.add(_ParsedInfoRow(
          icon: _iconForKey(key),
          label: key,
          value: val,
        ));
      } else {
        rows.add(_ParsedInfoRow(
          icon: Icons.info_outline_rounded,
          label: 'Note',
          value: line,
        ));
      }
    }
    return rows;
  }

  IconData _iconForKey(String key) {
    final k = key.toLowerCase();
    if (k.contains('vehicle')) return Icons.local_shipping_outlined;
    if (k.contains('location') || k.contains('address')) {
      return Icons.location_on_outlined;
    }
    if (k.contains('time') || k.contains('slot')) return Icons.schedule_rounded;
    if (k.contains('rate') || k.contains('price') || k.contains('cost')) {
      return Icons.payments_outlined;
    }
    if (k.contains('service') || k.contains('scope')) {
      return Icons.work_outline_rounded;
    }
    return Icons.check_circle_outline_rounded;
  }
}

class _ParsedInfoRow {
  final IconData icon;
  final String label;
  final String value;

  const _ParsedInfoRow({
    required this.icon,
    required this.label,
    required this.value,
  });
}

class _HeaderBar extends StatelessWidget {
  final IconData icon;
  final Color iconBg;
  final Color iconColor;
  final String title;
  final String badge;

  const _HeaderBar({
    required this.icon,
    required this.iconBg,
    required this.iconColor,
    required this.title,
    required this.badge,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Container(
          width: 36,
          height: 36,
          decoration: BoxDecoration(
            color: iconBg,
            borderRadius: BorderRadius.circular(10),
          ),
          child: Icon(icon, color: iconColor, size: 19),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            title,
            style: const TextStyle(
              fontSize: 15.5,
              fontWeight: FontWeight.w800,
              color: Color(0xFF0F172A),
            ),
          ),
        ),
        const SizedBox(width: 8),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
          decoration: BoxDecoration(
            color: const Color(0xFFEFF6FF),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: const Color(0xFFBFDBFE)),
          ),
          child: Text(
            badge,
            style: const TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              color: Color(0xFF1D4ED8),
            ),
          ),
        ),
      ],
    );
  }
}

class _InfoTileRow extends StatelessWidget {
  final IconData icon;
  final String label;
  final String value;
  final bool highlightValue;

  const _InfoTileRow({
    required this.icon,
    required this.label,
    required this.value,
    this.highlightValue = false,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 2),
          child: Icon(icon, size: 16, color: const Color(0xFF64748B)),
        ),
        const SizedBox(width: 8),
        SizedBox(
          width: 112,
          child: Text(
            label,
            style: const TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
              color: Color(0xFF64748B),
            ),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            value,
            style: TextStyle(
              fontSize: 13,
              fontWeight: highlightValue ? FontWeight.w800 : FontWeight.w700,
              color: highlightValue
                  ? const Color(0xFF1D4ED8)
                  : const Color(0xFF0F172A),
              height: 1.35,
            ),
          ),
        ),
      ],
    );
  }
}
