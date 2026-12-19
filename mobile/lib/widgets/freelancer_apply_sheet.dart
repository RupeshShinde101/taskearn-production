import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';
import '../providers/task_provider.dart';
import '../theme/app_theme.dart';

/// Bottom sheet for Freelancer Partners to apply for a project (max 20)
/// with a pitch, estimated timeline, portfolio link, and sample images.
class FreelancerApplySheet extends StatefulWidget {
  final String taskId;
  final String taskTitle;
  final int applicantsCount;

  const FreelancerApplySheet({
    super.key,
    required this.taskId,
    required this.taskTitle,
    this.applicantsCount = 0,
  });

  static Future<bool?> show(
    BuildContext context, {
    required String taskId,
    required String taskTitle,
    int applicantsCount = 0,
  }) {
    return showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (_) => FreelancerApplySheet(
        taskId: taskId,
        taskTitle: taskTitle,
        applicantsCount: applicantsCount,
      ),
    );
  }

  @override
  State<FreelancerApplySheet> createState() => _FreelancerApplySheetState();
}

class _FreelancerApplySheetState extends State<FreelancerApplySheet> {
  final _noteCtrl = TextEditingController();
  final _urlCtrl = TextEditingController();
  String _timeline = '2–3 Days';
  List<String> _samples = [];
  bool _loadingPortfolio = true;
  bool _submitting = false;

  static const _timelines = [
    'Same Day',
    '24 Hours',
    '2–3 Days',
    '1 Week',
    'Flexible',
  ];

  @override
  void initState() {
    super.initState();
    _loadSavedPortfolio();
  }

  Future<void> _loadSavedPortfolio() async {
    final data = await context.read<TaskProvider>().fetchPartnerPortfolio();
    if (!mounted) return;
    setState(() {
      _urlCtrl.text = (data['portfolioUrl'] ?? '').toString();
      final raw = data['portfolioSamples'];
      if (raw is List) {
        _samples = raw.map((e) => e.toString()).where((s) => s.isNotEmpty).toList();
      }
      _loadingPortfolio = false;
    });
  }

  @override
  void dispose() {
    _noteCtrl.dispose();
    _urlCtrl.dispose();
    super.dispose();
  }

  Future<void> _pickSample() async {
    if (_samples.length >= 6) return;
    final picker = ImagePicker();
    final x = await picker.pickImage(
      source: ImageSource.gallery,
      maxWidth: 1024,
      imageQuality: 75,
    );
    if (x == null || !mounted) return;
    final bytes = await x.readAsBytes();
    final b64 = 'data:image/jpeg;base64,${base64Encode(bytes)}';
    setState(() => _samples = [..._samples, b64]);
  }

  Future<void> _submit() async {
    final note = _noteCtrl.text.trim();
    if (note.length < 10) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Please write a short pitch (at least 10 characters).'),
          backgroundColor: AppColors.warning,
        ),
      );
      return;
    }
    setState(() => _submitting = true);
    final ok = await context.read<TaskProvider>().applyForTask(
          widget.taskId,
          proposalNote: note,
          deliveryTimeline: _timeline,
          portfolioUrl: _urlCtrl.text.trim(),
          portfolioSamples: _samples,
        );
    if (!mounted) return;
    setState(() => _submitting = false);
    if (ok) {
      Navigator.pop(context, true);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Application sent! Poster will review your profile & portfolio.'),
          backgroundColor: AppColors.success,
        ),
      );
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
              context.read<TaskProvider>().error ?? 'Could not submit application'),
          backgroundColor: AppColors.danger,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    return Padding(
      padding: EdgeInsets.fromLTRB(18, 16, 18, bottomInset + 18),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Expanded(
                  child: Text(
                    'Apply for Project',
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w800,
                      color: Color(0xFF0F172A),
                    ),
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                  decoration: BoxDecoration(
                    color: const Color(0xFFEFF6FF),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Text(
                    '${widget.applicantsCount}/20 Applied',
                    style: const TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                      color: Color(0xFF1D4ED8),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              widget.taskTitle,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 13.5,
                fontWeight: FontWeight.w600,
                color: Color(0xFF475569),
              ),
            ),
            const SizedBox(height: 14),
            TextField(
              controller: _noteCtrl,
              maxLines: 3,
              decoration: InputDecoration(
                labelText: 'Why should the poster hire you?',
                hintText: 'Share relevant experience, approach & deliverables...',
                filled: true,
                fillColor: const Color(0xFFF8FAFC),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
            ),
            const SizedBox(height: 10),
            DropdownButtonFormField<String>(
              initialValue: _timeline,
              decoration: InputDecoration(
                labelText: 'Estimated Delivery Timeline',
                filled: true,
                fillColor: const Color(0xFFF8FAFC),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
                isDense: true,
              ),
              items: _timelines
                  .map((t) => DropdownMenuItem(value: t, child: Text(t)))
                  .toList(),
              onChanged: (v) {
                if (v != null) setState(() => _timeline = v);
              },
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _urlCtrl,
              keyboardType: TextInputType.url,
              decoration: InputDecoration(
                labelText: 'Portfolio Link (Behance, GitHub, Drive)',
                hintText: 'https://...',
                prefixIcon: const Icon(Icons.link_rounded, size: 19),
                filled: true,
                fillColor: const Color(0xFFF8FAFC),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
                isDense: true,
              ),
            ),
            const SizedBox(height: 12),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  'Portfolio Samples (${_samples.length}/6)',
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: Color(0xFF0F172A),
                  ),
                ),
                if (_samples.length < 6)
                  TextButton.icon(
                    onPressed: _pickSample,
                    icon: const Icon(Icons.add_photo_alternate_outlined, size: 18),
                    label: const Text('Add Sample'),
                  ),
              ],
            ),
            if (_loadingPortfolio)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 8),
                child: LinearProgressIndicator(minHeight: 2),
              )
            else if (_samples.isNotEmpty)
              SizedBox(
                height: 74,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: _samples.length,
                  separatorBuilder: (_, __) => const SizedBox(width: 8),
                  itemBuilder: (_, idx) => Stack(
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(10),
                        child: _SampleThumb(src: _samples[idx], size: 70),
                      ),
                      Positioned(
                        top: 2,
                        right: 2,
                        child: GestureDetector(
                          onTap: () => setState(() => _samples.removeAt(idx)),
                          child: Container(
                            padding: const EdgeInsets.all(2),
                            decoration: const BoxDecoration(
                              color: Colors.black54,
                              shape: BoxShape.circle,
                            ),
                            child: const Icon(Icons.close,
                                size: 13, color: Colors.white),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            const SizedBox(height: 16),
            SizedBox(
              width: double.infinity,
              height: 48,
              child: ElevatedButton(
                onPressed: _submitting ? null : _submit,
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF0F766E),
                  foregroundColor: Colors.white,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
                child: _submitting
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(
                            strokeWidth: 2.2, color: Colors.white),
                      )
                    : const Text(
                        'Submit Application',
                        style: TextStyle(
                            fontSize: 15, fontWeight: FontWeight.w800),
                      ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Bottom sheet allowing Freelancer Partners to save their bio, portfolio URL,
/// and up to 6 sample images to auto-attach when applying.
class FreelancerPortfolioSheet extends StatefulWidget {
  const FreelancerPortfolioSheet({super.key});

  static Future<void> show(BuildContext context) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (_) => const FreelancerPortfolioSheet(),
    );
  }

  @override
  State<FreelancerPortfolioSheet> createState() =>
      _FreelancerPortfolioSheetState();
}

class _FreelancerPortfolioSheetState extends State<FreelancerPortfolioSheet> {
  final _bioCtrl = TextEditingController();
  final _urlCtrl = TextEditingController();
  List<String> _samples = [];
  bool _loading = true;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final data = await context.read<TaskProvider>().fetchPartnerPortfolio();
    if (!mounted) return;
    setState(() {
      _bioCtrl.text = (data['bio'] ?? '').toString();
      _urlCtrl.text = (data['portfolioUrl'] ?? '').toString();
      final raw = data['portfolioSamples'];
      if (raw is List) {
        _samples = raw.map((e) => e.toString()).where((s) => s.isNotEmpty).toList();
      }
      _loading = false;
    });
  }

  @override
  void dispose() {
    _bioCtrl.dispose();
    _urlCtrl.dispose();
    super.dispose();
  }

  Future<void> _pickSample() async {
    if (_samples.length >= 6) return;
    final picker = ImagePicker();
    final x = await picker.pickImage(
      source: ImageSource.gallery,
      maxWidth: 1024,
      imageQuality: 75,
    );
    if (x == null || !mounted) return;
    final bytes = await x.readAsBytes();
    setState(() => _samples = [..._samples, 'data:image/jpeg;base64,${base64Encode(bytes)}']);
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    final ok = await context.read<TaskProvider>().savePartnerPortfolio(
          bio: _bioCtrl.text,
          portfolioUrl: _urlCtrl.text,
          portfolioSamples: _samples,
        );
    if (!mounted) return;
    setState(() => _saving = false);
    if (ok) {
      Navigator.pop(context);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Portfolio saved!'),
          backgroundColor: AppColors.success,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    return Padding(
      padding: EdgeInsets.fromLTRB(18, 16, 18, bottomInset + 18),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'My Freelancer Portfolio',
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w800,
                color: Color(0xFF0F172A),
              ),
            ),
            const SizedBox(height: 4),
            const Text(
              'Posters review your bio, link, and work samples before hiring you.',
              style: TextStyle(fontSize: 12.5, color: Color(0xFF64748B)),
            ),
            const SizedBox(height: 14),
            if (_loading)
              const Center(child: CircularProgressIndicator())
            else ...[
              TextField(
                controller: _bioCtrl,
                maxLines: 3,
                decoration: InputDecoration(
                  labelText: 'Short Bio & Specialization',
                  filled: true,
                  fillColor: const Color(0xFFF8FAFC),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _urlCtrl,
                keyboardType: TextInputType.url,
                decoration: InputDecoration(
                  labelText: 'Portfolio URL (Behance, Dribbble, GitHub, Drive)',
                  prefixIcon: const Icon(Icons.link_rounded, size: 19),
                  filled: true,
                  fillColor: const Color(0xFFF8FAFC),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                  isDense: true,
                ),
              ),
              const SizedBox(height: 12),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    'Work Samples (${_samples.length}/6)',
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  if (_samples.length < 6)
                    TextButton.icon(
                      onPressed: _pickSample,
                      icon: const Icon(Icons.add_photo_alternate_outlined, size: 18),
                      label: const Text('Add Sample'),
                    ),
                ],
              ),
              if (_samples.isNotEmpty)
                SizedBox(
                  height: 74,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    itemCount: _samples.length,
                    separatorBuilder: (_, __) => const SizedBox(width: 8),
                    itemBuilder: (_, idx) => Stack(
                      children: [
                        ClipRRect(
                          borderRadius: BorderRadius.circular(10),
                          child: _SampleThumb(src: _samples[idx], size: 70),
                        ),
                        Positioned(
                          top: 2,
                          right: 2,
                          child: GestureDetector(
                            onTap: () => setState(() => _samples.removeAt(idx)),
                            child: Container(
                              padding: const EdgeInsets.all(2),
                              decoration: const BoxDecoration(
                                color: Colors.black54,
                                shape: BoxShape.circle,
                              ),
                              child: const Icon(Icons.close,
                                  size: 13, color: Colors.white),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              const SizedBox(height: 16),
              SizedBox(
                width: double.infinity,
                height: 48,
                child: ElevatedButton(
                  onPressed: _saving ? null : _save,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF0F766E),
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                  child: _saving
                      ? const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(
                              strokeWidth: 2.2, color: Colors.white),
                        )
                      : const Text(
                          'Save Portfolio',
                          style: TextStyle(
                              fontSize: 15, fontWeight: FontWeight.w800),
                        ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _SampleThumb extends StatelessWidget {
  final String src;
  final double size;

  const _SampleThumb({required this.src, required this.size});

  @override
  Widget build(BuildContext context) {
    if (src.startsWith('data:image')) {
      final idx = src.indexOf('base64,');
      if (idx != -1) {
        try {
          final bytes = base64Decode(src.substring(idx + 7));
          return Image.memory(bytes, width: size, height: size, fit: BoxFit.cover);
        } catch (_) {}
      }
    }
    return Image.network(
      src,
      width: size,
      height: size,
      fit: BoxFit.cover,
      errorBuilder: (_, __, ___) => Container(
        width: size,
        height: size,
        color: const Color(0xFFE2E8F0),
        child: const Icon(Icons.image_not_supported_outlined, size: 22),
      ),
    );
  }
}
