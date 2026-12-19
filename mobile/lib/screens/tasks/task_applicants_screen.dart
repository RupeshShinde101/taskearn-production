import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../models/task.dart';
import '../../providers/task_provider.dart';
import '../../theme/app_theme.dart';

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

  void _openApplicantDetail(TaskApplicant app) {
    showModalBottomSheet<void>(
      context: context,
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
              SizedBox(
                width: double.infinity,
                height: 48,
                child: ElevatedButton.icon(
                  onPressed: _hiringAppId != null
                      ? null
                      : () {
                          Navigator.pop(ctx);
                          _hireApplicant(app);
                        },
                  icon: const Icon(Icons.check_circle_outline_rounded, size: 20),
                  label: Text('Accept & Hire ${app.partnerName}'),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF059669),
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      appBar: AppBar(
        backgroundColor: Colors.white,
        elevation: 0,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Review Applicants',
              style: TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w800,
                color: Color(0xFF0F172A),
              ),
            ),
            Text(
              '${_applicants.length}/20 Applied • ${widget.task.title}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 12, color: Color(0xFF64748B)),
            ),
          ],
        ),
      ),
      body: RefreshIndicator(
        onRefresh: _load,
        child: _loading
            ? const Center(child: CircularProgressIndicator())
            : _applicants.isEmpty
                ? ListView(
                    children: const [
                      SizedBox(height: 120),
                      Center(
                        child: Column(
                          children: [
                            Icon(Icons.people_outline_rounded,
                                size: 54, color: Color(0xFF94A3B8)),
                            SizedBox(height: 10),
                            Text(
                              'No applications yet',
                              style: TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w700,
                                color: Color(0xFF0F172A),
                              ),
                            ),
                            SizedBox(height: 4),
                            Text(
                              'Up to 20 verified freelancers can apply.',
                              style: TextStyle(
                                  fontSize: 13, color: Color(0xFF64748B)),
                            ),
                          ],
                        ),
                      ),
                    ],
                  )
                : ListView.builder(
                    padding: const EdgeInsets.all(14),
                    itemCount: _applicants.length,
                    itemBuilder: (_, i) {
                      final app = _applicants[i];
                      final isHiring = _hiringAppId == app.id;
                      return Container(
                        margin: const EdgeInsets.only(bottom: 12),
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(color: const Color(0xFFE2E8F0)),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                CircleAvatar(
                                  radius: 20,
                                  backgroundColor: const Color(0xFFCCFBF1),
                                  child: Text(
                                    app.partnerName.isNotEmpty
                                        ? app.partnerName[0].toUpperCase()
                                        : 'F',
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w800,
                                      color: Color(0xFF0F766E),
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Row(
                                        children: [
                                          Flexible(
                                            child: Text(
                                              app.partnerName,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: const TextStyle(
                                                fontSize: 15,
                                                fontWeight: FontWeight.w800,
                                                color: Color(0xFF0F172A),
                                              ),
                                            ),
                                          ),
                                          if (app.isVerified) ...[
                                            const SizedBox(width: 4),
                                            const Icon(Icons.verified_rounded,
                                                size: 16,
                                                color: Color(0xFF059669)),
                                          ],
                                        ],
                                      ),
                                      Text(
                                        '★ ${app.rating.toStringAsFixed(1)} • ${app.tasksCompleted} jobs${app.deliveryTimeline.isNotEmpty ? " • ${app.deliveryTimeline}" : ""}',
                                        style: const TextStyle(
                                          fontSize: 12,
                                          color: Color(0xFF64748B),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                            if (app.proposalNote.isNotEmpty) ...[
                              const SizedBox(height: 10),
                              Text(
                                app.proposalNote,
                                maxLines: 3,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 13,
                                  color: Color(0xFF334155),
                                  height: 1.35,
                                ),
                              ),
                            ],
                            if (app.portfolioSamples.isNotEmpty) ...[
                              const SizedBox(height: 10),
                              SizedBox(
                                height: 60,
                                child: ListView.separated(
                                  scrollDirection: Axis.horizontal,
                                  itemCount: app.portfolioSamples.length,
                                  separatorBuilder: (_, __) =>
                                      const SizedBox(width: 6),
                                  itemBuilder: (_, idx) => ClipRRect(
                                    borderRadius: BorderRadius.circular(8),
                                    child: SizedBox(
                                      width: 72,
                                      height: 60,
                                      child: _PortfolioSampleImage(
                                          src: app.portfolioSamples[idx]),
                                    ),
                                  ),
                                ),
                              ),
                            ],
                            const SizedBox(height: 12),
                            Row(
                              children: [
                                Expanded(
                                  child: OutlinedButton(
                                    onPressed: () => _openApplicantDetail(app),
                                    style: OutlinedButton.styleFrom(
                                      shape: RoundedRectangleBorder(
                                        borderRadius: BorderRadius.circular(12),
                                      ),
                                    ),
                                    child: const Text('View Portfolio'),
                                  ),
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: ElevatedButton(
                                    onPressed: isHiring
                                        ? null
                                        : () => _hireApplicant(app),
                                    style: ElevatedButton.styleFrom(
                                      backgroundColor: const Color(0xFF059669),
                                      foregroundColor: Colors.white,
                                      shape: RoundedRectangleBorder(
                                        borderRadius: BorderRadius.circular(12),
                                      ),
                                    ),
                                    child: isHiring
                                        ? const SizedBox(
                                            width: 18,
                                            height: 18,
                                            child: CircularProgressIndicator(
                                              strokeWidth: 2,
                                              color: Colors.white,
                                            ),
                                          )
                                        : const Text('Accept & Hire'),
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      );
                    },
                  ),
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
