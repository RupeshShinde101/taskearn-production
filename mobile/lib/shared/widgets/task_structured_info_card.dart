import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import '../models/care_service_option.dart';
import '../models/home_service_option.dart';
import '../models/photography_pricing_option.dart';
import '../models/task.dart';

/// Clean structured summary card replacing raw "Description" boxes on
/// Task Detail & Task In-Progress screens. Strips internal tags and formats
/// service options, hourly rates, duration, time slots, or repair details.
class TaskStructuredInfoCard extends StatelessWidget {
  final Task task;
  final bool hideLocationRow;

  const TaskStructuredInfoCard({
    super.key,
    required this.task,
    this.hideLocationRow = false,
  });

  @override
  Widget build(BuildContext context) {
    final normCat = Task.normalizeCategoryKey(task.category);
    final isHome = Task.isHomeServiceCategory(normCat);
    final homeDetails = isHome
        ? HomeBookingDetails.tryParse(task.description, normCat)
        : null;
    final photoDetails = Task.isPhotographyCategory(normCat)
        ? PhotographyBookingDetails.tryParse(task.description)
        : null;
    final isRepair = Task.isRepairCategory(normCat);
    final isCare = Task.isCareServiceCategory(normCat);

    if (homeDetails != null) {
      return _buildHomeSummaryCard(homeDetails, normCat);
    }
    if (photoDetails != null) {
      return _buildPhotographySummaryCard(photoDetails);
    }
    final isVehicleBooking = normCat == 'vehicle' &&
        (task.description.contains('Vehicle Type:') ||
            task.description.contains('Booked Slot:'));
    if (isRepair && !isVehicleBooking) {
      return _buildRepairSummaryCard(normCat);
    }

    final cleanText = PhotographyBookingDetails.stripTag(
      HomeBookingDetails.stripTag(
        Task.unescapeHtml(task.description).replaceAll(
          RegExp(r'\[GROCERY_ITEMS\].*?\[/GROCERY_ITEMS\]', dotAll: true),
          '',
        ),
      ),
    ).trim();

    final parsedRows = _parseStructuredRows(cleanText);
    if (isCare) {
      return _buildCareSummaryCard(normCat, parsedRows);
    }
    final isVehicle = normCat == 'vehicle';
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
            icon: isVehicle
                ? Icons.car_repair_rounded
                : Icons.fact_check_outlined,
            iconBg: const Color(0xFFEEF2FF),
            iconColor: const Color(0xFF2563EB),
            title: isVehicle ? 'Vehicle Service Details' : 'Task Overview',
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
            label: details.isWeightBased ? 'Rate' : 'Hourly Rate',
            value: details.isWeightBased
                ? '₹${details.hourlyRate.toInt()} / kg'
                : '₹${details.hourlyRate.toInt()} / hr',
          ),
          const SizedBox(height: 10),
          _InfoTileRow(
            icon: details.isWeightBased
                ? Icons.scale_rounded
                : Icons.hourglass_bottom_rounded,
            label: details.isWeightBased ? 'Weight' : 'Duration',
            value: details.isWeightBased
                ? '${details.hours} kg'
                : '${details.hours} ${details.hours == 1 ? 'Hour' : 'Hours'}',
          ),
          if (!details.isWeightBased) ...[
            const SizedBox(height: 10),
            _InfoTileRow(
              icon: Icons.schedule_rounded,
              label: 'Time Slot',
              value: details.timeRange,
              highlightValue: true,
            ),
          ],
          if (boost > 0) ...[
            const SizedBox(height: 10),
            _InfoTileRow(
              icon: Icons.trending_up_rounded,
              label: 'Value Boost',
              value: '+₹${boost.toInt()}',
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildPhotographySummaryCard(PhotographyBookingDetails details) {
    final addons = details.addonNames;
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
            icon: Icons.camera_alt_outlined,
            iconBg: const Color(0xFFEEF2FF),
            iconColor: const Color(0xFF4F46E5),
            title: details.packageName,
            badge: details.twoStageEscrow ? '50/50 Escrow' : 'Photography',
          ),
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 12),
            child: Divider(height: 1, color: Color(0xFFE2E8F0)),
          ),
          _InfoTileRow(
            icon: Icons.timer_outlined,
            label: 'Scope',
            value: details.unitSummary,
          ),
          const SizedBox(height: 10),
          _InfoTileRow(
            icon: Icons.collections_outlined,
            label: 'Deliverables',
            value: details.deliverables,
          ),
          const SizedBox(height: 10),
          _InfoTileRow(
            icon: Icons.schedule_rounded,
            label: 'Turnaround',
            value: details.turnaround,
            highlightValue: true,
          ),
          const SizedBox(height: 10),
          _InfoTileRow(
            icon: Icons.tune_rounded,
            label: 'Revisions',
            value: details.revisions,
          ),
          if (addons.isNotEmpty) ...[
            const SizedBox(height: 10),
            _InfoTileRow(
              icon: Icons.add_circle_outline_rounded,
              label: 'Add-Ons',
              value: '${addons.join(', ')} (+₹${details.addonsPrice.toInt()})',
            ),
          ],
          if (details.passThroughDirect) ...[
            const SizedBox(height: 10),
            const _InfoTileRow(
              icon: Icons.receipt_long_outlined,
              label: 'Extras',
              value: 'Venue/tickets/prints paid direct by Poster (0% fee)',
            ),
          ],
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

  Widget _buildCareSummaryCard(String normCat, List<_ParsedInfoRow> parsedRows) {
    final info = CareServiceCatalog.infoFor(normCat);
    final accent = info.accentColor;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: accent.withValues(alpha: 0.25)),
        boxShadow: [
          BoxShadow(
            color: accent.withValues(alpha: 0.05),
            blurRadius: 10,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _HeaderBar(
            icon: info.icon,
            iconBg: accent.withValues(alpha: 0.12),
            iconColor: accent,
            title: '${info.title} Summary',
            badge: info.subtitle,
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
          const SizedBox(height: 12),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            decoration: BoxDecoration(
              color: accent.withValues(alpha: 0.06),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: accent.withValues(alpha: 0.20)),
            ),
            child: Row(
              children: [
                Icon(Icons.verified_user_outlined, size: 15, color: accent),
                const SizedBox(width: 7),
                Expanded(
                  child: Text(
                    'Aadhaar + PCC Verified Caregiver • OTP Protected Visit',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: accent,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  List<_ParsedInfoRow> _parseStructuredRows(String text) {
    if (text.isEmpty) return const [];
    final rows = <_ParsedInfoRow>[];
    final seen = <String>{};
    final lines = text.split('\n').map((l) => l.trim()).where((l) => l.isNotEmpty);
    for (final raw in lines) {
      final line = raw.replaceFirst(RegExp(r'^[-•*→]\s*'), '');
      final kv = RegExp(r'^([^:]{2,32}):\s*(.+)$').firstMatch(line);
      if (kv != null) {
        final key = kv.group(1)!.trim();
        final keyLow = key.toLowerCase();
        final val = kv.group(2)!.trim();
        if (hideLocationRow &&
            (keyLow == 'location' || keyLow == 'address')) {
          continue;
        }
        final sig = '$keyLow:$val';
        if (!seen.add(sig)) continue;
        rows.add(_ParsedInfoRow(
          icon: _iconForKey(key),
          label: key,
          value: val,
        ));
      } else {
        if (!seen.add(line.toLowerCase())) continue;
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
    if (k.contains('care type') || k.contains('children')) {
      return Icons.child_care_rounded;
    }
    if (k.contains('elder') || k.contains('assistance') || k.contains('support')) {
      return Icons.elderly_rounded;
    }
    if (k.contains('pet') || k.contains('service type')) {
      return Icons.pets_rounded;
    }
    if (k.contains('duration')) return Icons.timer_outlined;
    if (k.contains('schedule')) return Icons.event_available_rounded;
    if (k.contains('food')) return Icons.restaurant_rounded;
    if (k.contains('overnight')) return Icons.nightlight_round;
    if (k.contains('link') || k.contains('url') || k.contains('reference')) {
      return Icons.link_rounded;
    }
    if (k.contains('vehicle')) return Icons.two_wheeler_rounded;
    if (k.contains('brand')) return Icons.verified_outlined;
    if (k.contains('material') || k.contains('part')) {
      return Icons.build_outlined;
    }
    if (k.contains('urgent')) return Icons.flash_on_rounded;
    if (k.contains('note')) return Icons.info_outline_rounded;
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

  bool get _isLink {
    final trimmed = value.trim();
    if (trimmed.isEmpty) return false;
    final lower = trimmed.toLowerCase();
    if (lower.startsWith('http://') ||
        lower.startsWith('https://') ||
        lower.startsWith('www.')) {
      return true;
    }
    final lbl = label.toLowerCase();
    return (lbl.contains('link') || lbl.contains('url')) &&
        trimmed.contains('.') &&
        !trimmed.contains(' ');
  }

  Future<void> _openLink(BuildContext context) async {
    var raw = value.trim();
    if (!raw.toLowerCase().startsWith('http://') &&
        !raw.toLowerCase().startsWith('https://')) {
      raw = 'https://$raw';
    }
    final uri = Uri.tryParse(raw);
    if (uri == null) return;
    try {
      var ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
      if (!ok) {
        ok = await launchUrl(uri, mode: LaunchMode.platformDefault);
      }
      if (!ok && context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not open reference link')),
        );
      }
    } catch (_) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not open reference link')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final isLink = _isLink;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 2),
          child: Icon(
            icon,
            size: 16,
            color: isLink ? const Color(0xFF2563EB) : const Color(0xFF64748B),
          ),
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
          child: isLink
              ? InkWell(
                  onTap: () => _openLink(context),
                  borderRadius: BorderRadius.circular(6),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Text(
                          value,
                          style: const TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            color: Color(0xFF2563EB),
                            decoration: TextDecoration.underline,
                            decorationColor: Color(0xFF2563EB),
                            height: 1.35,
                          ),
                        ),
                      ),
                      const SizedBox(width: 4),
                      const Padding(
                        padding: EdgeInsets.only(top: 2),
                        child: Icon(
                          Icons.open_in_new_rounded,
                          size: 14,
                          color: Color(0xFF2563EB),
                        ),
                      ),
                    ],
                  ),
                )
              : Text(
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
