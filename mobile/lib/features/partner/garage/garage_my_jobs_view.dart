import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import '../../../shared/models/task.dart';

/// Cobalt & White My Jobs view for Garage & Vehicle Partners.
class GarageMyJobsView extends StatefulWidget {
  final String garageName;
  final List<Task> acceptedJobs;
  final List<Task> completedJobs;
  final bool loading;
  final Future<void> Function() onRefresh;

  const GarageMyJobsView({
    super.key,
    required this.garageName,
    required this.acceptedJobs,
    required this.completedJobs,
    required this.loading,
    required this.onRefresh,
  });

  @override
  State<GarageMyJobsView> createState() => _GarageMyJobsViewState();
}

class _GarageMyJobsViewState extends State<GarageMyJobsView> {
  String _tab = 'active'; // 'active' | 'completed'

  String _detectVehicleType(Task t) {
    final txt = '${t.title} ${t.description}'.toLowerCase();
    if (txt.contains('scooty') ||
        txt.contains('activa') ||
        txt.contains('jupiter')) {
      return 'Scooty';
    }
    if (txt.contains('car') ||
        txt.contains('sedan') ||
        txt.contains('suv') ||
        txt.contains('hatchback')) {
      return 'Car';
    }
    if (txt.contains('bike') || txt.contains('motorcycle')) {
      return 'Bike';
    }
    return 'Vehicle';
  }

  (String, Color, Color) _statusBadge(Task t) {
    final st = t.status.toLowerCase();
    if (st == 'verify_pending' || st == 'completed') {
      return (
        'Pending Payment',
        const Color(0xFFFEF3C7),
        const Color(0xFFB45309),
      );
    }
    if (st == 'paid' || st == 'done' || st == 'payment_released') {
      return (
        'Completed',
        const Color(0xFFECFDF5),
        const Color(0xFF047857),
      );
    }
    if (st == 'in_progress') {
      return (
        'In Progress',
        const Color(0xFFEFF6FF),
        const Color(0xFF1D4ED8),
      );
    }
    return (
      'Accepted',
      const Color(0xFFEDE9FE),
      const Color(0xFF6D28D9),
    );
  }

  @override
  Widget build(BuildContext context) {
    final topPad = MediaQuery.of(context).padding.top;
    final activeList = widget.acceptedJobs;
    final completedList = widget.completedJobs;
    final visible = _tab == 'active' ? activeList : completedList;

    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      body: RefreshIndicator(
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
                        '${widget.garageName.toUpperCase()} • Garage Schedule',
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
                            'My Jobs',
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
                              '${activeList.length} Active',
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

                // Overlapping White Tab Selector Card
                Padding(
                  padding: EdgeInsets.fromLTRB(16, topPad + 86, 16, 0),
                  child: Container(
                    padding: const EdgeInsets.all(6),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(18),
                      border: Border.all(color: const Color(0xFFDBEAFE)),
                      boxShadow: [
                        BoxShadow(
                          color:
                              const Color(0xFF2563EB).withValues(alpha: 0.10),
                          blurRadius: 20,
                          offset: const Offset(0, 8),
                        ),
                      ],
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: _TabPill(
                            label: 'Active (${activeList.length})',
                            selected: _tab == 'active',
                            onTap: () => setState(() => _tab = 'active'),
                          ),
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: _TabPill(
                            label: 'Completed (${completedList.length})',
                            selected: _tab == 'completed',
                            onTap: () => setState(() => _tab = 'completed'),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),

            const SizedBox(height: 16),

            if (widget.loading && visible.isEmpty)
              const Padding(
                padding: EdgeInsets.all(36),
                child: Center(
                  child: CircularProgressIndicator(color: Color(0xFF2563EB)),
                ),
              )
            else if (visible.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Container(
                  padding: const EdgeInsets.all(24),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(color: const Color(0xFFE2E8F0)),
                  ),
                  child: Column(
                    children: [
                      const Icon(
                        Icons.work_outline_rounded,
                        size: 38,
                        color: Color(0xFF2563EB),
                      ),
                      const SizedBox(height: 10),
                      Text(
                        _tab == 'active'
                            ? 'No active garage jobs yet'
                            : 'No completed garage jobs yet',
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w800,
                          color: Color(0xFF0F172A),
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        _tab == 'active'
                            ? 'Accept a vehicle task from the Tasks tab to start.'
                            : 'Completed and paid garage jobs will appear here.',
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          fontSize: 12.5,
                          color: Color(0xFF64748B),
                        ),
                      ),
                    ],
                  ),
                ),
              )
            else
              ...visible.map((t) {
                final vtLabel = _detectVehicleType(t);
                final (stText, stBg, stFg) = _statusBadge(t);
                final addr = (t.pickupAddress ?? t.address ?? '').trim();
                final isCompleted = _tab == 'completed';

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
                          color:
                              const Color(0xFF0F172A).withValues(alpha: 0.04),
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
                              child: Wrap(
                                spacing: 6,
                                runSpacing: 6,
                                children: [
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 9,
                                      vertical: 4,
                                    ),
                                    decoration: BoxDecoration(
                                      color: stBg,
                                      borderRadius: BorderRadius.circular(8),
                                    ),
                                    child: Text(
                                      stText,
                                      style: TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.w800,
                                        color: stFg,
                                      ),
                                    ),
                                  ),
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
                                      vtLabel,
                                      style: const TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.w800,
                                        color: Color(0xFF2563EB),
                                      ),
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
                        const SizedBox(height: 8),
                        Text(
                          t.title,
                          style: const TextStyle(
                            fontSize: 15.5,
                            fontWeight: FontWeight.w800,
                            color: Color(0xFF0F172A),
                            height: 1.35,
                          ),
                        ),
                        if (addr.isNotEmpty) ...[
                          const SizedBox(height: 6),
                          Text(
                            'Location: $addr',
                            style: const TextStyle(
                              fontSize: 12.5,
                              color: Color(0xFF475569),
                              height: 1.4,
                            ),
                          ),
                        ],
                        if (t.posterName.trim().isNotEmpty) ...[
                          const SizedBox(height: 3),
                          Text(
                            'Customer: ${t.posterName.trim()}',
                            style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: Color(0xFF64748B),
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
                            if (!isCompleted) ...[
                              const SizedBox(width: 10),
                              Expanded(
                                flex: 3,
                                child: ElevatedButton(
                                  onPressed: () => context.push(
                                    '/task-in-progress/${t.id}',
                                  ),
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
                                  child: const Text(
                                    'Open Job',
                                    maxLines: 1,
                                    softWrap: false,
                                    style: TextStyle(
                                      fontWeight: FontWeight.w800,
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
                );
              }),
          ],
        ),
      ),
    );
  }
}

class _TabPill extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _TabPill({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        height: 40,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: selected ? const Color(0xFF2563EB) : const Color(0xFFF1F5F9),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Text(
          label,
          maxLines: 1,
          softWrap: false,
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w800,
            color: selected ? Colors.white : const Color(0xFF475569),
          ),
        ),
      ),
    );
  }
}
