import 'package:flutter/material.dart';
import 'package:latlong2/latlong.dart';
import '../../core/config/app_config.dart';
import '../models/home_service_option.dart';
import '../models/task.dart';
import '../../core/location/location_service.dart';
import '../../core/theme/app_theme.dart';

class TaskCard extends StatelessWidget {
  final Task task;
  final VoidCallback onTap;
  final Widget? trailing;
  final double? userLat;
  final double? userLng;
  final Color cardColor;
  final Color borderColor;

  const TaskCard({
    super.key,
    required this.task,
    required this.onTap,
    this.trailing,
    this.userLat,
    this.userLng,
    this.cardColor = const Color(0xFFEEF2FF),
    this.borderColor = const Color(0xFFC7D2FE),
  });

  double? _resolveDistanceKm() {
    final lat = userLat ?? LocationService.lastKnownLatLng?.latitude;
    final lng = userLng ?? LocationService.lastKnownLatLng?.longitude;
    if (lat != null &&
        lng != null &&
        (task.latitude != 0.0 || task.longitude != 0.0)) {
      final meters = LocationService.distanceBetween(
        LatLng(lat, lng),
        LatLng(task.latitude, task.longitude),
      );
      return meters / 1000.0;
    }
    return task.distanceKm;
  }

  String? _formatDistanceOnly() {
    final km = _resolveDistanceKm();
    if (km != null) {
      if (km < 1.0) {
        final meters = (km * 1000).round().clamp(10, 999);
        return '$meters m from you';
      }
      return '${km.toStringAsFixed(1)} km from you';
    }
    if (Task.isFreelancerCategory(task.category) &&
        task.latitude == 0.0 &&
        task.longitude == 0.0) {
      return 'Remote / Online';
    }
    return null;
  }

  String? _resolveTimeSlot() {
    final home = HomeBookingDetails.tryParse(task.description, task.category);
    if (home != null && !home.isWeightBased && home.timeRange.trim().isNotEmpty) {
      return home.timeRange.trim();
    }
    final m = RegExp(
      r'(?:•\s*)?Time Slot:\s*([^\n]+)',
      caseSensitive: false,
    ).firstMatch(task.description);
    final raw = m?.group(1)?.trim() ?? '';
    return raw.isNotEmpty ? raw : null;
  }

  @override
  Widget build(BuildContext context) {
    final categoryLabel = TaskCategory.labelFor(task.category);
    final cleanTitle = Task.unescapeHtml(task.title).trim();
    final distanceText = _formatDistanceOnly();
    final timeSlot = _resolveTimeSlot();

    return Card(
      color: cardColor,
      elevation: 0,
      margin: const EdgeInsets.only(bottom: 10),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: borderColor),
      ),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(16),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Top row: Icon + Category Name & Title + Task Value
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.92),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: const Color(0xFFDBEAFE)),
                    ),
                    child: Center(
                      child: Text(
                        TaskCategory.iconFor(task.category),
                        style: const TextStyle(fontSize: 21),
                      ),
                    ),
                  ),
                  const SizedBox(width: 11),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          categoryLabel.toUpperCase(),
                          style: const TextStyle(
                            color: Color(0xFF2563EB),
                            fontSize: 11.5,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 0.35,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          cleanTitle,
                          style: const TextStyle(
                            fontWeight: FontWeight.w700,
                            fontSize: 14.5,
                            color: AppColors.dark,
                            height: 1.3,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 10),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      const Text(
                        'TASK VALUE',
                        style: TextStyle(
                          fontSize: 9.5,
                          fontWeight: FontWeight.w700,
                          color: Color(0xFF64748B),
                          letterSpacing: 0.3,
                        ),
                      ),
                      const SizedBox(height: 1),
                      Text(
                        '₹${(AppConfig.isPartnerApp ? task.partnerNetPayout : task.budget).toStringAsFixed(0)}',
                        style: const TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: 18.5,
                          color: Color(0xFF2563EB),
                        ),
                      ),
                    ],
                  ),
                  if (trailing != null) ...[
                    const SizedBox(width: 4),
                    trailing!,
                  ],
                ],
              ),

              // Bottom pills: Distance + Time Slot (when scheduled)
              if (distanceText != null || timeSlot != null) ...[
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    if (distanceText != null)
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 10, vertical: 6),
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.92),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: const Color(0xFFCBD5E1)),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(
                              Icons.near_me_rounded,
                              size: 14,
                              color: Color(0xFF2563EB),
                            ),
                            const SizedBox(width: 6),
                            Text(
                              distanceText,
                              style: const TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w700,
                                color: Color(0xFF0F172A),
                              ),
                            ),
                          ],
                        ),
                      ),
                    if (timeSlot != null)
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 10, vertical: 6),
                        decoration: BoxDecoration(
                          color: const Color(0xFFFEF7EE),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: const Color(0xFFFED7AA)),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(
                              Icons.schedule_rounded,
                              size: 14,
                              color: Color(0xFFEA580C),
                            ),
                            const SizedBox(width: 5),
                            Text(
                              timeSlot,
                              style: const TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w700,
                                color: Color(0xFF9A3412),
                              ),
                            ),
                          ],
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
  }
}
