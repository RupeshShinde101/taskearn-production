import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import '../../../shared/models/task.dart';
import '../../../shared/providers/task_provider.dart';

/// Cobalt & White Browse Tasks view for Garage & Vehicle Partners.
class GarageBrowseTasksView extends StatefulWidget {
  final String garageName;
  final List<Task> tasks;
  final bool loading;
  final double? userLat;
  final double? userLng;
  final TextEditingController searchController;
  final Future<void> Function() onRefresh;

  const GarageBrowseTasksView({
    super.key,
    required this.garageName,
    required this.tasks,
    required this.loading,
    this.userLat,
    this.userLng,
    required this.searchController,
    required this.onRefresh,
  });

  @override
  State<GarageBrowseTasksView> createState() => _GarageBrowseTasksViewState();
}

class _GarageBrowseTasksViewState extends State<GarageBrowseTasksView> {
  String _vehicleFilter = 'all'; // 'all' | 'bike' | 'scooty' | 'car'
  int? _acceptingTaskId;

  String _detectVehicleType(Task t) {
    final txt = '${t.title} ${t.description}'.toLowerCase();
    if (txt.contains('scooty') || txt.contains('activa') || txt.contains('jupiter')) {
      return 'scooty';
    }
    if (txt.contains('car') ||
        txt.contains('sedan') ||
        txt.contains('suv') ||
        txt.contains('hatchback')) {
      return 'car';
    }
    if (txt.contains('bike') || txt.contains('motorcycle')) {
      return 'bike';
    }
    return 'vehicle';
  }

  double? _distanceKm(Task t) {
    if (widget.userLat == null ||
        widget.userLng == null ||
        t.latitude == 0 ||
        t.longitude == 0) {
      return null;
    }
    const r = 6371.0;
    final dLat = (t.latitude - widget.userLat!) * math.pi / 180.0;
    final dLng = (t.longitude - widget.userLng!) * math.pi / 180.0;
    final a = math.sin(dLat / 2) * math.sin(dLat / 2) +
        math.cos(widget.userLat! * math.pi / 180.0) *
            math.cos(t.latitude * math.pi / 180.0) *
            math.sin(dLng / 2) *
            math.sin(dLng / 2);
    return r * 2 * math.atan2(math.sqrt(a), math.sqrt(1 - a));
  }

  Future<void> _acceptTask(Task t) async {
    final tid = int.tryParse(t.id) ?? 0;
    if (tid <= 0 || _acceptingTaskId != null) return;
    setState(() => _acceptingTaskId = tid);
    try {
      final ok = await context.read<TaskProvider>().acceptTask(t.id);
      if (!mounted) return;
      if (ok) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Job accepted! Opening task workflow...'),
            backgroundColor: Color(0xFF059669),
          ),
        );
        context.push('/task-in-progress/${t.id}');
      } else {
        final err = context.read<TaskProvider>().error ??
            'Could not accept this vehicle task.';
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(err),
            backgroundColor: const Color(0xFFDC2626),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _acceptingTaskId = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final topPad = MediaQuery.of(context).padding.top;
    final query = widget.searchController.text.trim().toLowerCase();
    final filtered = widget.tasks.where((t) {
      final vt = _detectVehicleType(t);
      if (_vehicleFilter != 'all' && vt != _vehicleFilter) return false;
      if (query.isNotEmpty) {
        final hay =
            '${t.title} ${t.description} ${t.pickupAddress ?? t.address ?? ''}'
                .toLowerCase();
        if (!hay.contains(query)) return false;
      }
      return true;
    }).toList();

    return RefreshIndicator(
      color: const Color(0xFF2563EB),
      onRefresh: widget.onRefresh,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: EdgeInsets.only(
          bottom: MediaQuery.of(context).viewPadding.bottom + 100,
        ),
        children: [
          Stack(
            clipBehavior: Clip.none,
            children: [
              // Cobalt Hero Header
              Container(
                width: double.infinity,
                padding: EdgeInsets.fromLTRB(20, topPad + 14, 20, 52),
                decoration: const BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [Color(0xFF2563EB), Color(0xFF1D4ED8)],
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${widget.garageName.toUpperCase()} • Live Vehicle Queue',
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: Color(0xFFDBEAFE),
                      ),
                    ),
                    const SizedBox(height: 6),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Text(
                          'Browse Tasks',
                          style: TextStyle(
                            fontSize: 24,
                            fontWeight: FontWeight.w900,
                            color: Colors.white,
                            letterSpacing: -0.4,
                          ),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 5,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.18),
                            borderRadius: BorderRadius.circular(999),
                            border: Border.all(
                              color: Colors.white.withValues(alpha: 0.28),
                            ),
                          ),
                          child: Text(
                            '${filtered.length} Available',
                            style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w800,
                              color: Colors.white,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),

              // Overlapping White Search + Filter Card
              Padding(
                padding: EdgeInsets.fromLTRB(16, topPad + 86, 16, 0),
                child: Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(color: const Color(0xFFDBEAFE)),
                    boxShadow: [
                      BoxShadow(
                        color: const Color(0xFF2563EB).withValues(alpha: 0.10),
                        blurRadius: 20,
                        offset: const Offset(0, 8),
                      ),
                    ],
                  ),
                  child: Column(
                    children: [
                      TextField(
                        controller: widget.searchController,
                        onChanged: (_) => setState(() {}),
                        decoration: InputDecoration(
                          hintText: 'Search bike, scooty, or car jobs...',
                          hintStyle: const TextStyle(
                            fontSize: 13,
                            color: Color(0xFF64748B),
                          ),
                          prefixIcon: const Icon(
                            Icons.search_rounded,
                            color: Color(0xFF64748B),
                            size: 20,
                          ),
                          filled: true,
                          fillColor: const Color(0xFFF8FAFC),
                          isDense: true,
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 11,
                          ),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(12),
                            borderSide:
                                const BorderSide(color: Color(0xFFE2E8F0)),
                          ),
                          enabledBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(12),
                            borderSide:
                                const BorderSide(color: Color(0xFFE2E8F0)),
                          ),
                        ),
                      ),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          for (final opt in const [
                            ('all', 'All'),
                            ('bike', 'Bike'),
                            ('scooty', 'Scooty'),
                            ('car', 'Car'),
                          ]) ...[
                            if (opt.$1 != 'all') const SizedBox(width: 8),
                            GestureDetector(
                              onTap: () =>
                                  setState(() => _vehicleFilter = opt.$1),
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 14,
                                  vertical: 7,
                                ),
                                decoration: BoxDecoration(
                                  color: _vehicleFilter == opt.$1
                                      ? const Color(0xFF2563EB)
                                      : const Color(0xFFF1F5F9),
                                  borderRadius: BorderRadius.circular(10),
                                ),
                                child: Text(
                                  opt.$2,
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w700,
                                    color: _vehicleFilter == opt.$1
                                        ? Colors.white
                                        : const Color(0xFF475569),
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),

          const SizedBox(height: 14),

          if (widget.loading && filtered.isEmpty)
            const Padding(
              padding: EdgeInsets.all(36),
              child: Center(
                child: CircularProgressIndicator(color: Color(0xFF2563EB)),
              ),
            )
          else if (filtered.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Container(
                padding: const EdgeInsets.all(24),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: const Color(0xFFE2E8F0)),
                ),
                child: const Column(
                  children: [
                    Icon(
                      Icons.car_repair_rounded,
                      size: 38,
                      color: Color(0xFF2563EB),
                    ),
                    SizedBox(height: 10),
                    Text(
                      'No available vehicle service tasks right now',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                        color: Color(0xFF0F172A),
                      ),
                    ),
                    SizedBox(height: 4),
                    Text(
                      'Pull down to refresh for new Bike, Scooty, or Car requests.',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 12.5,
                        color: Color(0xFF64748B),
                      ),
                    ),
                  ],
                ),
              ),
            )
          else
            ...filtered.map((t) {
              final vt = _detectVehicleType(t);
              final vtLabel =
                  '${vt[0].toUpperCase()}${vt.substring(1)}';
              final dist = _distanceKm(t);
              final badge = dist != null
                  ? '$vtLabel • ${dist.toStringAsFixed(1)} km'
                  : vtLabel;
              final addr = (t.pickupAddress ?? t.address ?? '').trim();
              final tid = int.tryParse(t.id) ?? 0;
              final isAccepting = tid > 0 && _acceptingTaskId == tid;

              return Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                child: Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(color: const Color(0xFFE2E8F0)),
                    boxShadow: [
                      BoxShadow(
                        color: const Color(0xFF0F172A).withValues(alpha: 0.04),
                        blurRadius: 16,
                        offset: const Offset(0, 4),
                      ),
                    ],
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 9,
                                    vertical: 4,
                                  ),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFFEFF6FF),
                                    borderRadius: BorderRadius.circular(8),
                                    border: Border.all(
                                      color: const Color(0xFFBFDBFE),
                                    ),
                                  ),
                                  child: Text(
                                    badge,
                                    style: const TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w800,
                                      color: Color(0xFF2563EB),
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 6),
                                Text(
                                  t.title,
                                  style: const TextStyle(
                                    fontSize: 15.5,
                                    fontWeight: FontWeight.w800,
                                    color: Color(0xFF0F172A),
                                    height: 1.35,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 10),
                          Text(
                            '₹${t.budget.toStringAsFixed(0)}',
                            style: const TextStyle(
                              fontSize: 20,
                              fontWeight: FontWeight.w900,
                              color: Color(0xFF059669),
                            ),
                          ),
                        ],
                      ),
                      if (addr.isNotEmpty) ...[
                        const SizedBox(height: 8),
                        Text(
                          'Location: $addr',
                          style: const TextStyle(
                            fontSize: 12.5,
                            color: Color(0xFF475569),
                            height: 1.4,
                          ),
                        ),
                      ],
                      if (t.description.trim().isNotEmpty) ...[
                        const SizedBox(height: 4),
                        Text(
                          t.description.trim(),
                          maxLines: 2,
                          style: const TextStyle(
                            fontSize: 12,
                            color: Color(0xFF64748B),
                            height: 1.4,
                          ),
                        ),
                      ],
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Expanded(
                            flex: 2,
                            child: OutlinedButton(
                              onPressed: () => context.push('/task/${t.id}'),
                              style: OutlinedButton.styleFrom(
                                minimumSize: const Size(0, 46),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                ),
                                foregroundColor: const Color(0xFF0F172A),
                                side: const BorderSide(
                                  color: Color(0xFFCBD5E1),
                                ),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(12),
                                ),
                              ),
                              child: const Text(
                                'Details',
                                maxLines: 1,
                                softWrap: false,
                                style: TextStyle(fontWeight: FontWeight.w700),
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            flex: 3,
                            child: ElevatedButton(
                              onPressed:
                                  isAccepting ? null : () => _acceptTask(t),
                              style: ElevatedButton.styleFrom(
                                minimumSize: const Size(0, 46),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                ),
                                backgroundColor: const Color(0xFF2563EB),
                                foregroundColor: Colors.white,
                                elevation: 0,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(12),
                                ),
                              ),
                              child: isAccepting
                                  ? const SizedBox(
                                      width: 18,
                                      height: 18,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                        color: Colors.white,
                                      ),
                                    )
                                  : const Text(
                                      'Accept Job',
                                      maxLines: 1,
                                      softWrap: false,
                                      style: TextStyle(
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
            }),
        ],
      ),
    );
  }
}
