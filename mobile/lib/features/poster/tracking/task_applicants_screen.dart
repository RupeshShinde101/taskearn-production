import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../../shared/models/task.dart';
import '../../../shared/providers/task_provider.dart';
import '../../../core/theme/app_theme.dart';

/// Poster screen to review up to 20 Freelancer applicants, inspect each
/// partner's profile, bio, and portfolio samples/link, and hire one partner.
class TaskApplicantsScreen extends StatefulWidget {
  final Task task;

  const TaskApplicantsScreen({super.key, required this.task});

  @override
  State<TaskApplicantsScreen> createState() => _TaskApplicantsScreenState();
}

class _TaskApplicantsScreenState extends State<TaskApplicantsScreen> {
  List<TaskApplicant> _applicants = [];
  bool _loading = true;
  int? _hiringAppId;
  int? _rejectingAppId;
  String _filter = 'all';
  final Set<int> _expandedAppIds = {};

  static const _timelineOrder = {
    'same day': 0,
    '24 hours': 1,
    '2–3 days': 2,
    '2-3 days': 2,
    '1 week': 3,
    'flexible': 4,
  };

  List<TaskApplicant> get _filteredApplicants {
    final list = List<TaskApplicant>.from(_applicants);
    if (_filter == 'top_rated') {
      list.sort((a, b) => b.rating.compareTo(a.rating));
    } else if (_filter == 'with_samples') {
      return list
          .where((a) => a.portfolioSamples.isNotEmpty || a.portfolioUrl.isNotEmpty)
          .toList();
    } else if (_filter == 'fastest') {
      list.sort((a, b) {
        final da = _timelineOrder[a.deliveryTimeline.toLowerCase()] ?? 9;
        final db = _timelineOrder[b.deliveryTimeline.toLowerCase()] ?? 9;
        return da.compareTo(db);
      });
    }
    return list;
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    final list = await context
        .read<TaskProvider>()
        .fetchTaskApplications(widget.task.id);
    if (!mounted) return;
    setState(() {
      _applicants = list;
      if (list.isNotEmpty && _expandedAppIds.isEmpty) {
        _expandedAppIds.add(list.first.id);
      }
      _loading = false;
    });
  }

  Future<void> _hireApplicant(TaskApplicant app) async {
    if (_hiringAppId != null) return;
    setState(() => _hiringAppId = app.id);
    final ok = await context
        .read<TaskProvider>()
        .acceptTaskApplicant(widget.task.id, app.id);
    if (!mounted) return;
    setState(() => _hiringAppId = null);
    if (ok) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('${app.partnerName} hired! Opening Task In Progress.'),
          backgroundColor: AppColors.success,
        ),
      );
      context.go('/poster-task-in-progress/${widget.task.id}');
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
              context.read<TaskProvider>().error ?? 'Could not hire partner'),
          backgroundColor: AppColors.danger,
        ),
      );
    }
  }

  Future<void> _rejectApplicant(TaskApplicant app) async {
    if (_rejectingAppId != null || _hiringAppId != null) return;
    setState(() => _rejectingAppId = app.id);
    final ok = await context
        .read<TaskProvider>()
        .rejectTaskApplicant(widget.task.id, app.id);
    if (!mounted) return;
    setState(() {
      _rejectingAppId = null;
      if (ok) {
        _applicants.removeWhere((a) => a.id == app.id);
      }
    });
    if (ok) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            '${app.partnerName} rejected. A slot is now open for new applicants.',
          ),
          backgroundColor: const Color(0xFF475569),
        ),
      );
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            context.read<TaskProvider>().error ?? 'Could not reject applicant',
          ),
          backgroundColor: AppColors.danger,
        ),
      );
    }
  }

  void _openApplicantDetail(TaskApplicant app) {
    showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (ctx) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.78,
        maxChildSize: 0.94,
        minChildSize: 0.5,
        builder: (_, scrollCtrl) => SingleChildScrollView(
          controller: scrollCtrl,
          padding: const EdgeInsets.fromLTRB(18, 16, 18, 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  CircleAvatar(
                    radius: 26,
                    backgroundColor: const Color(0xFFCCFBF1),
                    child: Text(
                      app.partnerName.isNotEmpty
                          ? app.partnerName[0].toUpperCase()
                          : 'F',
                      style: const TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w800,
                        color: Color(0xFF0F766E),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Flexible(
                              child: Text(
                                app.partnerName,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 17,
                                  fontWeight: FontWeight.w800,
                                  color: Color(0xFF0F172A),
                                ),
                              ),
                            ),
                            if (app.isVerified) ...[
                              const SizedBox(width: 6),
                              const Icon(Icons.verified_rounded,
                                  size: 18, color: Color(0xFF059669)),
                            ],
                          ],
                        ),
                        const SizedBox(height: 3),
                        Text(
                          '★ ${app.rating.toStringAsFixed(1)} • ${app.tasksCompleted} Projects Completed',
                          style: const TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                            color: Color(0xFF64748B),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              if (app.bio.isNotEmpty) ...[
                const SizedBox(height: 14),
                const Text(
                  'About Freelancer',
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w800,
                    color: Color(0xFF0F172A),
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  app.bio,
                  style: const TextStyle(
                    fontSize: 13,
                    color: Color(0xFF475569),
                    height: 1.4,
                  ),
                ),
              ],
              if (app.proposalNote.isNotEmpty) ...[
                const SizedBox(height: 14),
                const Text(
                  'Proposal Pitch',
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w800,
                    color: Color(0xFF0F172A),
                  ),
                ),
                const SizedBox(height: 6),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF8FAFC),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: const Color(0xFFE2E8F0)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        app.proposalNote,
                        style: const TextStyle(
                          fontSize: 13,
                          color: Color(0xFF1E293B),
                          height: 1.4,
                        ),
                      ),
                      if (app.deliveryTimeline.isNotEmpty) ...[
                        const SizedBox(height: 8),
                        Text(
                          'Estimated Delivery: ${app.deliveryTimeline}',
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: Color(0xFF0F766E),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
              if (app.portfolioUrl.isNotEmpty) ...[
                const SizedBox(height: 14),
                InkWell(
                  onTap: () async {
                    final u = Uri.tryParse(app.portfolioUrl.startsWith('http')
                        ? app.portfolioUrl
                        : 'https://${app.portfolioUrl}');
                    if (u != null) {
                      await launchUrl(u, mode: LaunchMode.externalApplication);
                    }
                  },
                  borderRadius: BorderRadius.circular(12),
                  child: Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: const Color(0xFFEFF6FF),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: const Color(0xFFBFDBFE)),
                    ),
                    child: Row(
                      children: [
                        const Icon(Icons.link_rounded,
                            color: Color(0xFF1D4ED8), size: 20),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            app.portfolioUrl,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                              color: Color(0xFF1D4ED8),
                              decoration: TextDecoration.underline,
                            ),
                          ),
                        ),
                        const Icon(Icons.open_in_new_rounded,
                            color: Color(0xFF1D4ED8), size: 17),
                      ],
                    ),
                  ),
                ),
              ],
              if (app.portfolioSamples.isNotEmpty) ...[
                const SizedBox(height: 14),
                const Text(
                  'Portfolio Samples',
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w800,
                    color: Color(0xFF0F172A),
                  ),
                ),
                const SizedBox(height: 8),
                GridView.builder(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: 2,
                    crossAxisSpacing: 8,
                    mainAxisSpacing: 8,
                    childAspectRatio: 1.25,
                  ),
                  itemCount: app.portfolioSamples.length,
                  itemBuilder: (_, idx) => ClipRRect(
                    borderRadius: BorderRadius.circular(12),
                    child: _PortfolioSampleImage(src: app.portfolioSamples[idx]),
                  ),
                ),
              ],
              const SizedBox(height: 20),
              Row(
                children: [
                  Expanded(
                    child: SizedBox(
                      height: 48,
                      child: OutlinedButton.icon(
                        onPressed: (_hiringAppId != null || _rejectingAppId != null)
                            ? null
                            : () {
                                Navigator.pop(ctx);
                                _rejectApplicant(app);
                              },
                        icon: const Icon(Icons.close_rounded, size: 19),
                        label: const Text('Reject'),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: const Color(0xFFDC2626),
                          side: const BorderSide(color: Color(0xFFFCA5A5)),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    flex: 2,
                    child: SizedBox(
                      height: 48,
                      child: ElevatedButton.icon(
                        onPressed: (_hiringAppId != null || _rejectingAppId != null)
                            ? null
                            : () {
                                Navigator.pop(ctx);
                                _hireApplicant(app);
                              },
                        icon: const Icon(Icons.check_circle_outline_rounded, size: 20),
                        label: const Text('Accept & Hire'),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFF059669),
                          foregroundColor: Colors.white,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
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
    );
  }

  Widget _buildFilterChip(String id, String label) {
    final active = _filter == id;
    return GestureDetector(
      onTap: () => setState(() => _filter = id),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        decoration: BoxDecoration(
          color: active ? const Color(0xFF0F172A) : const Color(0xFFF1F5F9),
          borderRadius: BorderRadius.circular(20),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 12,
            fontWeight: active ? FontWeight.w700 : FontWeight.w600,
            color: active ? Colors.white : const Color(0xFF475569),
            letterSpacing: -0.1,
          ),
        ),
      ),
    );
  }

  Widget _buildStatPill({
    required String label,
    required Color bg,
    required Color fg,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 11.5,
          fontWeight: FontWeight.w700,
          color: fg,
          letterSpacing: -0.1,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final visible = _filteredApplicants;
    return Scaffold(
      backgroundColor: const Color(0xFFF5F7FB),
      appBar: AppBar(
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.white,
        elevation: 0,
        titleSpacing: 0,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Review Applicants',
              style: TextStyle(
                fontSize: 18.5,
                fontWeight: FontWeight.w800,
                letterSpacing: -0.35,
                color: Color(0xFF0F172A),
              ),
            ),
            Text(
              '${widget.task.title} • ₹${widget.task.budget.toStringAsFixed(0)}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w500,
                color: Color(0xFF64748B),
              ),
            ),
          ],
        ),
        actions: [
          Container(
            margin: const EdgeInsets.only(right: 14),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
            decoration: BoxDecoration(
              color: const Color(0xFFCCFBF1),
              borderRadius: BorderRadius.circular(20),
            ),
            child: Text(
              '${_applicants.length}/20',
              style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w800,
                color: Color(0xFF0F766E),
              ),
            ),
          ),
        ],
      ),
      body: Column(
        children: [
          Container(
            width: double.infinity,
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
            decoration: const BoxDecoration(
              color: Colors.white,
              border: Border(
                bottom: BorderSide(color: Color(0xFFE5E7EB)),
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(99),
                  child: LinearProgressIndicator(
                    value: (_applicants.length / 20).clamp(0.0, 1.0),
                    minHeight: 5,
                    backgroundColor: const Color(0xFFE2E8F0),
                    valueColor: const AlwaysStoppedAnimation<Color>(
                      Color(0xFF0D9488),
                    ),
                  ),
                ),
                const SizedBox(height: 11),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      _buildFilterChip('all', 'All (${_applicants.length})'),
                      const SizedBox(width: 8),
                      _buildFilterChip('top_rated', 'Top Rated'),
                      const SizedBox(width: 8),
                      _buildFilterChip('with_samples', 'With Samples'),
                      const SizedBox(width: 8),
                      _buildFilterChip('fastest', 'Fastest'),
                    ],
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: RefreshIndicator(
              onRefresh: _load,
              child: _loading
                  ? const Center(child: CircularProgressIndicator())
                  : visible.isEmpty
                      ? ListView(
                          children: [
                            const SizedBox(height: 110),
                            Center(
                              child: Column(
                                children: [
                                  const Icon(Icons.people_outline_rounded,
                                      size: 54, color: Color(0xFF94A3B8)),
                                  const SizedBox(height: 10),
                                  Text(
                                    _applicants.isEmpty
                                        ? 'No applications yet'
                                        : 'No matching applicants',
                                    style: const TextStyle(
                                      fontSize: 16,
                                      fontWeight: FontWeight.w700,
                                      letterSpacing: -0.2,
                                      color: Color(0xFF0F172A),
                                    ),
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    _applicants.isEmpty
                                        ? 'Up to 20 verified freelancers can apply.'
                                        : 'Try selecting another filter chip above.',
                                    style: const TextStyle(
                                        fontSize: 13, color: Color(0xFF64748B)),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        )
                      : ListView.builder(
                          padding: const EdgeInsets.fromLTRB(14, 14, 14, 96),
                          itemCount: visible.length,
                          itemBuilder: (_, i) {
                            final app = visible[i];
                            final isHiring = _hiringAppId == app.id;
                            final isExpanded = _expandedAppIds.contains(app.id);
                            return Container(
                              margin: const EdgeInsets.only(bottom: 12),
                              padding: const EdgeInsets.all(15),
                              decoration: BoxDecoration(
                                color: Colors.white,
                                borderRadius: BorderRadius.circular(18),
                                border:
                                    Border.all(color: const Color(0xFFE5E7EB)),
                                boxShadow: [
                                  BoxShadow(
                                    color: Colors.black.withValues(alpha: 0.03),
                                    blurRadius: 12,
                                    offset: const Offset(0, 4),
                                  ),
                                ],
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  InkWell(
                                    borderRadius: BorderRadius.circular(10),
                                    onTap: () => setState(() {
                                      if (isExpanded) {
                                        _expandedAppIds.remove(app.id);
                                      } else {
                                        _expandedAppIds.add(app.id);
                                      }
                                    }),
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Row(
                                          children: [
                                            Container(
                                              width: 44,
                                              height: 44,
                                              decoration: const BoxDecoration(
                                                shape: BoxShape.circle,
                                                gradient: LinearGradient(
                                                  colors: [
                                                    Color(0xFF0D9488),
                                                    Color(0xFF2563EB),
                                                  ],
                                                  begin: Alignment.topLeft,
                                                  end: Alignment.bottomRight,
                                                ),
                                              ),
                                              alignment: Alignment.center,
                                              child: Text(
                                                app.partnerName.isNotEmpty
                                                    ? app.partnerName[0]
                                                        .toUpperCase()
                                                    : 'F',
                                                style: const TextStyle(
                                                  fontSize: 17,
                                                  fontWeight: FontWeight.w800,
                                                  color: Colors.white,
                                                ),
                                              ),
                                            ),
                                            const SizedBox(width: 11),
                                            Expanded(
                                              child: Row(
                                                children: [
                                                  Flexible(
                                                    child: Text(
                                                      app.partnerName,
                                                      maxLines: 1,
                                                      overflow:
                                                          TextOverflow.ellipsis,
                                                      style: const TextStyle(
                                                        fontSize: 15.5,
                                                        fontWeight:
                                                            FontWeight.w700,
                                                        letterSpacing: -0.25,
                                                        color:
                                                            Color(0xFF0F172A),
                                                      ),
                                                    ),
                                                  ),
                                                  if (app.isVerified) ...[
                                                    const SizedBox(width: 5),
                                                    const Icon(
                                                      Icons.verified_rounded,
                                                      size: 17,
                                                      color: Color(0xFF059669),
                                                    ),
                                                  ],
                                                ],
                                              ),
                                            ),
                                            const SizedBox(width: 6),
                                            AnimatedRotation(
                                              turns: isExpanded ? 0.5 : 0.0,
                                              duration: const Duration(
                                                  milliseconds: 200),
                                              child: Container(
                                                padding:
                                                    const EdgeInsets.all(5),
                                                decoration: BoxDecoration(
                                                  color:
                                                      const Color(0xFFF1F5F9),
                                                  borderRadius:
                                                      BorderRadius.circular(9),
                                                ),
                                                child: const Icon(
                                                  Icons
                                                      .keyboard_arrow_down_rounded,
                                                  size: 20,
                                                  color: Color(0xFF334155),
                                                ),
                                              ),
                                            ),
                                          ],
                                        ),
                                        const SizedBox(height: 10),
                                        Wrap(
                                          spacing: 6,
                                          runSpacing: 6,
                                          children: [
                                            _buildStatPill(
                                              label:
                                                  '★ ${app.rating.toStringAsFixed(1)}',
                                              bg: const Color(0xFFFEF3C7),
                                              fg: const Color(0xFFB45309),
                                            ),
                                            _buildStatPill(
                                              label:
                                                  '${app.tasksCompleted} completed',
                                              bg: const Color(0xFFF1F5F9),
                                              fg: const Color(0xFF475569),
                                            ),
                                            if (app.deliveryTimeline.isNotEmpty)
                                              _buildStatPill(
                                                label:
                                                    '${app.deliveryTimeline} delivery',
                                                bg: const Color(0xFFCCFBF1),
                                                fg: const Color(0xFF0F766E),
                                              ),
                                          ],
                                        ),
                                      ],
                                    ),
                                  ),
                                  AnimatedCrossFade(
                                    firstChild: const SizedBox.shrink(),
                                    secondChild: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        if (app.bio.isNotEmpty) ...[
                                          const SizedBox(height: 11),
                                          Text(
                                            app.bio,
                                            style: const TextStyle(
                                              fontSize: 12.5,
                                              color: Color(0xFF475569),
                                              height: 1.4,
                                            ),
                                          ),
                                        ],
                                        if (app.proposalNote.isNotEmpty) ...[
                                          const SizedBox(height: 11),
                                          Container(
                                            width: double.infinity,
                                            padding: const EdgeInsets.all(11),
                                            decoration: BoxDecoration(
                                              color: const Color(0xFFF8FAFC),
                                              borderRadius:
                                                  BorderRadius.circular(12),
                                              border: Border.all(
                                                  color:
                                                      const Color(0xFFE2E8F0)),
                                            ),
                                            child: Row(
                                              crossAxisAlignment:
                                                  CrossAxisAlignment.start,
                                              children: [
                                                const Icon(
                                                  Icons.format_quote_rounded,
                                                  size: 18,
                                                  color: Color(0xFF0D9488),
                                                ),
                                                const SizedBox(width: 6),
                                                Expanded(
                                                  child: Text(
                                                    app.proposalNote,
                                                    style: const TextStyle(
                                                      fontSize: 13,
                                                      color: Color(0xFF334155),
                                                      height: 1.4,
                                                    ),
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
                                        ],
                                        if (app.portfolioSamples.isNotEmpty ||
                                            app.portfolioUrl.isNotEmpty) ...[
                                          const SizedBox(height: 12),
                                          const Text(
                                            'Portfolio & Samples',
                                            style: TextStyle(
                                              fontSize: 12,
                                              fontWeight: FontWeight.w700,
                                              color: Color(0xFF475569),
                                              letterSpacing: -0.1,
                                            ),
                                          ),
                                        ],
                                        if (app.portfolioUrl.isNotEmpty) ...[
                                          const SizedBox(height: 8),
                                          InkWell(
                                            onTap: () async {
                                              final u = Uri.tryParse(
                                                  app.portfolioUrl
                                                          .startsWith('http')
                                                      ? app.portfolioUrl
                                                      : 'https://${app.portfolioUrl}');
                                              if (u != null) {
                                                await launchUrl(u,
                                                    mode: LaunchMode
                                                        .externalApplication);
                                              }
                                            },
                                            borderRadius:
                                                BorderRadius.circular(10),
                                            child: Container(
                                              width: double.infinity,
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                      horizontal: 10,
                                                      vertical: 8),
                                              decoration: BoxDecoration(
                                                color: const Color(0xFFEFF6FF),
                                                borderRadius:
                                                    BorderRadius.circular(10),
                                                border: Border.all(
                                                    color: const Color(
                                                        0xFFBFDBFE)),
                                              ),
                                              child: Row(
                                                children: [
                                                  const Icon(
                                                      Icons.link_rounded,
                                                      size: 16,
                                                      color: Color(0xFF1D4ED8)),
                                                  const SizedBox(width: 6),
                                                  Expanded(
                                                    child: Text(
                                                      app.portfolioUrl,
                                                      maxLines: 1,
                                                      overflow:
                                                          TextOverflow.ellipsis,
                                                      style: const TextStyle(
                                                        fontSize: 12,
                                                        fontWeight:
                                                            FontWeight.w700,
                                                        color:
                                                            Color(0xFF1D4ED8),
                                                      ),
                                                    ),
                                                  ),
                                                  const Icon(
                                                      Icons
                                                          .open_in_new_rounded,
                                                      size: 14,
                                                      color: Color(0xFF1D4ED8)),
                                                ],
                                              ),
                                            ),
                                          ),
                                        ],
                                        if (app.portfolioSamples.isNotEmpty) ...[
                                          const SizedBox(height: 8),
                                          SizedBox(
                                            height: 72,
                                            child: ListView.separated(
                                              scrollDirection: Axis.horizontal,
                                              itemCount:
                                                  app.portfolioSamples.length,
                                              separatorBuilder: (_, __) =>
                                                  const SizedBox(width: 8),
                                              itemBuilder: (_, idx) =>
                                                  GestureDetector(
                                                onTap: () =>
                                                    _openApplicantDetail(app),
                                                child: ClipRRect(
                                                  borderRadius:
                                                      BorderRadius.circular(12),
                                                  child: SizedBox(
                                                    width: 72,
                                                    height: 72,
                                                    child:
                                                        _PortfolioSampleImage(
                                                      src: app
                                                          .portfolioSamples[idx],
                                                    ),
                                                  ),
                                                ),
                                              ),
                                            ),
                                          ),
                                        ],
                                        const SizedBox(height: 14),
                                        Row(
                                          children: [
                                            Expanded(
                                              child: SizedBox(
                                                height: 42,
                                                child: OutlinedButton(
                                                  onPressed: () =>
                                                      _openApplicantDetail(app),
                                                  style:
                                                      OutlinedButton.styleFrom(
                                                    minimumSize: Size.zero,
                                                    padding: const EdgeInsets
                                                        .symmetric(
                                                        horizontal: 8),
                                                    foregroundColor:
                                                        const Color(0xFF1D4ED8),
                                                    side: const BorderSide(
                                                        color:
                                                            Color(0xFFCBD5E1)),
                                                    shape:
                                                        RoundedRectangleBorder(
                                                      borderRadius:
                                                          BorderRadius.circular(
                                                              12),
                                                    ),
                                                  ),
                                                  child: const Text(
                                                    'Portfolio',
                                                    maxLines: 1,
                                                    softWrap: false,
                                                    overflow:
                                                        TextOverflow.ellipsis,
                                                    style: TextStyle(
                                                      fontSize: 12.5,
                                                      fontWeight:
                                                          FontWeight.w700,
                                                    ),
                                                  ),
                                                ),
                                              ),
                                            ),
                                            const SizedBox(width: 8),
                                            SizedBox(
                                              height: 42,
                                              child: OutlinedButton(
                                                onPressed: (_rejectingAppId == app.id || isHiring)
                                                    ? null
                                                    : () => _rejectApplicant(app),
                                                style: OutlinedButton.styleFrom(
                                                  minimumSize: Size.zero,
                                                  padding: const EdgeInsets.symmetric(
                                                      horizontal: 12),
                                                  foregroundColor:
                                                      const Color(0xFFDC2626),
                                                  side: const BorderSide(
                                                      color: Color(0xFFFCA5A5)),
                                                  shape: RoundedRectangleBorder(
                                                    borderRadius:
                                                        BorderRadius.circular(12),
                                                  ),
                                                ),
                                                child: _rejectingAppId == app.id
                                                    ? const SizedBox(
                                                        width: 16,
                                                        height: 16,
                                                        child: CircularProgressIndicator(
                                                          strokeWidth: 2,
                                                          color: Color(0xFFDC2626),
                                                        ),
                                                      )
                                                    : const Text(
                                                        'Reject',
                                                        style: TextStyle(
                                                          fontSize: 12.5,
                                                          fontWeight: FontWeight.w700,
                                                        ),
                                                      ),
                                              ),
                                            ),
                                            const SizedBox(width: 8),
                                            Expanded(
                                              child: SizedBox(
                                                height: 42,
                                                child: ElevatedButton(
                                                  onPressed: (isHiring || _rejectingAppId == app.id)
                                                      ? null
                                                      : () =>
                                                          _hireApplicant(app),
                                                  style:
                                                      ElevatedButton.styleFrom(
                                                    minimumSize: Size.zero,
                                                    padding: const EdgeInsets
                                                        .symmetric(
                                                        horizontal: 10),
                                                    backgroundColor:
                                                        const Color(0xFF0D9488),
                                                    foregroundColor:
                                                        Colors.white,
                                                    elevation: 0,
                                                    shape:
                                                        RoundedRectangleBorder(
                                                      borderRadius:
                                                          BorderRadius.circular(
                                                              12),
                                                    ),
                                                  ),
                                                  child: isHiring
                                                      ? const SizedBox(
                                                          width: 18,
                                                          height: 18,
                                                          child:
                                                              CircularProgressIndicator(
                                                            strokeWidth: 2,
                                                            color: Colors.white,
                                                          ),
                                                        )
                                                      : const Text(
                                                          'Accept & Hire',
                                                          maxLines: 1,
                                                          softWrap: false,
                                                          overflow: TextOverflow
                                                              .ellipsis,
                                                          style: TextStyle(
                                                            fontSize: 12.5,
                                                            fontWeight:
                                                                FontWeight.w700,
                                                          ),
                                                        ),
                                                ),
                                              ),
                                            ),
                                          ],
                                        ),
                                      ],
                                    ),
                                    crossFadeState: isExpanded
                                        ? CrossFadeState.showSecond
                                        : CrossFadeState.showFirst,
                                    duration: const Duration(milliseconds: 200),
                                  ),
                                ],
                              ),
                            );
                          },
                        ),
            ),
          ),
        ],
      ),
    );
  }
}

class _PortfolioSampleImage extends StatelessWidget {
  final String src;
  const _PortfolioSampleImage({required this.src});

  @override
  Widget build(BuildContext context) {
    if (src.startsWith('data:image')) {
      final idx = src.indexOf('base64,');
      if (idx != -1) {
        try {
          return Image.memory(base64Decode(src.substring(idx + 7)),
              fit: BoxFit.cover);
        } catch (_) {}
      }
    }
    return Image.network(
      src,
      fit: BoxFit.cover,
      errorBuilder: (_, __, ___) => Container(
        color: const Color(0xFFE2E8F0),
        child: const Icon(Icons.image_not_supported_outlined),
      ),
    );
  }
}
