import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import '../../../shared/models/task.dart';
import '../../../shared/providers/auth_provider.dart';
import '../../../shared/providers/task_provider.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/task_validation.dart';
import '../widgets/category_task_posting_dialog.dart';
import '../../../shared/widgets/profile_mode_switch_dialog.dart';

/// Dedicated Project Brief & Pricing screen for all Professional & Freelancer
/// subcategories (`graphic_design`, `web_app_tech`, `video_audio_editing`,
/// `photography`, `drawing`, `event_help`, `data_entry`, `tutoring`, `tech_support`).
class FreelancerBookingScreen extends StatefulWidget {
  final TaskCategory category;
  final String? initialTitle;

  const FreelancerBookingScreen({
    super.key,
    required this.category,
    this.initialTitle,
  });

  @override
  State<FreelancerBookingScreen> createState() =>
      _FreelancerBookingScreenState();
}

class _FreelancerBookingScreenState extends State<FreelancerBookingScreen> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _titleCtrl;
  final _briefCtrl = TextEditingController();
  final _venueCtrl = TextEditingController();
  late final TextEditingController _budgetCtrl;
  String _selectedTierId = '';
  String _selectedTimeline = '2–3 Days';
  bool _submitting = false;

  static const _timelines = [
    'Same Day',
    '24 Hours',
    '2–3 Days',
    '1 Week',
    'Flexible',
  ];

  bool get _needsVenue {
    final id = Task.normalizeCategoryKey(widget.category.id);
    return id == 'photography' || id == 'event_help';
  }

  FreelancerPricingConfig? get _pricingConfig =>
      Task.freelancerPricingConfigFor(widget.category.id);

  double get _minBudget => Task.minBudgetForCategory(widget.category.id);

  double _tierSuggestedPrice(FreelancerPackageTier tier) {
    final base = tier.baseSuggested > 0 ? tier.baseSuggested : tier.baseMin;
    if (base > 0) return base;
    final perUnit =
        tier.perUnitSuggested > 0 ? tier.perUnitSuggested : tier.perUnitMin;
    return perUnit * (tier.defaultUnits > 0 ? tier.defaultUnits : 1);
  }

  @override
  void initState() {
    super.initState();
    _titleCtrl = TextEditingController(
      text: (widget.initialTitle != null && widget.initialTitle!.trim().isNotEmpty)
          ? widget.initialTitle!.trim()
          : '${widget.category.label} Project',
    );
    final tiers = _pricingConfig?.tiers ?? const <FreelancerPackageTier>[];
    if (tiers.isNotEmpty) {
      _selectedTierId = tiers.first.id;
      final initialPrice = _tierSuggestedPrice(tiers.first);
      _budgetCtrl = TextEditingController(
        text: (initialPrice > 0 ? initialPrice : _minBudget).toInt().toString(),
      );
    } else {
      _budgetCtrl = TextEditingController(
        text: _minBudget.toInt().toString(),
      );
    }
  }

  @override
  void dispose() {
    _titleCtrl.dispose();
    _briefCtrl.dispose();
    _venueCtrl.dispose();
    _budgetCtrl.dispose();
    super.dispose();
  }

  double get _parsedBudget =>
      double.tryParse(_budgetCtrl.text.trim()) ?? _minBudget;

  Future<void> _onPostPressed() async {
    if (!_formKey.currentState!.validate()) return;
    final budget = _parsedBudget;
    if (budget < _minBudget) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
              'Minimum budget for ${widget.category.label} is ₹${_minBudget.toInt()}'),
          backgroundColor: AppColors.warning,
        ),
      );
      return;
    }

    final posterFee = Task.posterPlatformFeeForCategory(widget.category.id);
    final total = budget + posterFee;

    final confirmed = await showDialog<bool>(
      context: context,
      barrierDismissible: true,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        title: const Text('Confirm Project'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              _titleCtrl.text.trim(),
              style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15),
            ),
            const SizedBox(height: 10),
            _row('Category', widget.category.label),
            const SizedBox(height: 4),
            _row('Timeline', _selectedTimeline),
            const SizedBox(height: 8),
            const Divider(),
            _row('Project Budget', '₹${budget.toInt()}'),
            const SizedBox(height: 4),
            _row('Platform Fee & GST', '₹${posterFee.toInt()}'),
            const SizedBox(height: 6),
            _row('Payable on Approval', '₹${total.toInt()}', bold: true),
            const SizedBox(height: 8),
            const Text(
              'Pay via Razorpay only after reviewing the submitted deliverable. Includes up to 5 revisions.',
              style: TextStyle(fontSize: 12, color: Color(0xFF64748B)),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Post Project'),
          ),
        ],
      ),
    );

    if (confirmed == true && mounted) {
      await _submitTask();
    }
  }

  Widget _row(String label, String value, {bool bold = false}) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(
          label,
          style: TextStyle(
            fontSize: 13,
            color: bold ? const Color(0xFF0F172A) : const Color(0xFF64748B),
            fontWeight: bold ? FontWeight.w800 : FontWeight.w500,
          ),
        ),
        Text(
          value,
          style: TextStyle(
            fontSize: bold ? 15 : 13,
            color: bold ? const Color(0xFF0F766E) : const Color(0xFF0F172A),
            fontWeight: bold ? FontWeight.w800 : FontWeight.w700,
          ),
        ),
      ],
    );
  }

  Future<void> _submitTask() async {
    final title = _titleCtrl.text.trim();
    final brief = _briefCtrl.text.trim();
    final venue = _venueCtrl.text.trim();
    final description = [
      '• Category: ${widget.category.label}',
      '• Timeline: $_selectedTimeline',
      if (_needsVenue && venue.isNotEmpty) '• Venue / City: $venue',
      if (!_needsVenue) '• Mode: Remote / Online Deliverable',
      if (brief.isNotEmpty) '• Brief: $brief',
    ].join('\n');

    final banned = TaskValidation.checkBannedContent(title, description);
    if (banned != null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(banned), backgroundColor: AppColors.danger),
      );
      return;
    }

    final auth = context.read<AuthProvider>();
    if (!auth.isPosterMode) {
      final switched = await showProfileModeSwitchDialog(
        context,
        targetMode: 'poster',
        title: 'Switch to Poster Profile',
        message:
            'Posting tasks requires a Poster profile. Switch to Poster mode to continue?',
        actionLabel: 'Switch to Poster & Continue',
      );
      if (switched != true || !mounted) return;
    }

    if (!(auth.user?.isKycVerified ?? false)) {
      showDialog(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('KYC Verification Required'),
          content: const Text(
              'Please complete KYC verification before posting a project.'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel'),
            ),
            ElevatedButton(
              onPressed: () {
                Navigator.pop(ctx);
                context.push('/kyc');
              },
              child: const Text('Verify KYC'),
            ),
          ],
        ),
      );
      return;
    }

    final budget = _parsedBudget;
    final taskData = <String, dynamic>{
      'title': title,
      'description': description,
      'category': widget.category.id,
      'price': budget,
      'budget': budget,
      'service_charge': 0.0,
      'serviceCharge': 0.0,
      'max_revisions': 5,
      'maxRevisions': 5,
      'location': {
        'lat': 0.0,
        'lng': 0.0,
        'address': _needsVenue && venue.isNotEmpty
            ? venue
            : 'Remote / Online Deliverable',
      },
    };

    setState(() => _submitting = true);
    final taskProvider = context.read<TaskProvider>();
    final parentGroup = TaskCategoryGroup.all.firstWhere(
      (g) => g.containsCategory(widget.category.id),
      orElse: () => const TaskCategoryGroup(
        label: 'Professional',
        icon: '💼',
        categoryIds: ['freelancer'],
      ),
    );

    final posterFee = Task.posterPlatformFeeForCategory(widget.category.id);
    final postedOk = await CategoryTaskPostingDialog.show(
      context: context,
      parentGroup: parentGroup,
      subCategory: widget.category,
      category: widget.category.id,
      budget: budget + posterFee,
      address: _needsVenue && venue.isNotEmpty
          ? venue
          : 'Remote / Online Deliverable',
      customTitle: title,
      onPostTask: () => taskProvider.postTask(taskData),
      onTrackInMyTasks: () {
        if (mounted) context.go('/my-tasks');
      },
      onBackToHome: () {
        if (mounted) context.go('/home');
      },
    );
    if (!mounted) return;
    setState(() => _submitting = false);

    if (postedOk == true) {
      if (mounted) context.go('/my-tasks');
    } else {
      final err = taskProvider.error;
      if (err != null && err.isNotEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(err),
            backgroundColor: AppColors.danger,
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final cfg = _pricingConfig;
    final tiers = cfg?.tiers ?? const <FreelancerPackageTier>[];
    final budget = _parsedBudget;
    final posterFee = Task.posterPlatformFeeForCategory(widget.category.id);
    final total = budget + posterFee;

    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      appBar: AppBar(
        backgroundColor: Colors.white,
        elevation: 0,
        title: Text(
          widget.category.label,
          style: const TextStyle(
            fontSize: 17,
            fontWeight: FontWeight.w800,
            color: Color(0xFF0F172A),
          ),
        ),
      ),
      bottomNavigationBar: SafeArea(
        child: Container(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
          decoration: const BoxDecoration(
            color: Colors.white,
            border: Border(top: BorderSide(color: Color(0xFFE2E8F0))),
          ),
          child: SizedBox(
            height: 50,
            child: ElevatedButton(
              onPressed: _submitting ? null : _onPostPressed,
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF0F766E),
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
              ),
              child: _submitting
                  ? const SizedBox(
                      width: 22,
                      height: 22,
                      child: CircularProgressIndicator(
                          strokeWidth: 2.5, color: Colors.white),
                    )
                  : Text(
                      'Post Project • Pay ₹${total.toInt()} on Approval',
                      style: const TextStyle(
                          fontSize: 15, fontWeight: FontWeight.w800),
                    ),
            ),
          ),
        ),
      ),
      body: Form(
        key: _formKey,
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: double.infinity,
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
                        Text(widget.category.icon,
                            style: const TextStyle(fontSize: 22)),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            _needsVenue
                                ? 'On-Site ${widget.category.label}'
                                : 'Remote ${widget.category.label}',
                            style: const TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w800,
                              color: Color(0xFF0F172A),
                            ),
                          ),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 8, vertical: 4),
                          decoration: BoxDecoration(
                            color: const Color(0xFFECFDF5),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: const Text(
                            'Pay on Preview',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              color: Color(0xFF047857),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      controller: _titleCtrl,
                      decoration: InputDecoration(
                        labelText: 'Project Title',
                        filled: true,
                        fillColor: const Color(0xFFF8FAFC),
                        border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(12)),
                      ),
                      validator: (v) => (v == null || v.trim().length < 4)
                          ? 'Enter a short project title'
                          : null,
                    ),
                    const SizedBox(height: 10),
                    TextFormField(
                      controller: _briefCtrl,
                      maxLines: 3,
                      decoration: InputDecoration(
                        labelText: 'Project Brief & Requirements',
                        hintText:
                            'Describe deliverables, style, dimensions, or goals...',
                        filled: true,
                        fillColor: const Color(0xFFF8FAFC),
                        border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(12)),
                      ),
                      validator: (v) => (v == null || v.trim().length < 8)
                          ? 'Describe your requirements (min 8 chars)'
                          : null,
                    ),
                    if (_needsVenue) ...[
                      const SizedBox(height: 10),
                      TextFormField(
                        controller: _venueCtrl,
                        decoration: InputDecoration(
                          labelText: 'Event / Shoot Location',
                          hintText: 'Area, venue name, or city',
                          prefixIcon: const Icon(Icons.location_on_outlined),
                          filled: true,
                          fillColor: const Color(0xFFF8FAFC),
                          border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(12)),
                        ),
                        validator: (v) => (v == null || v.trim().isEmpty)
                            ? 'Enter shoot/event location'
                            : null,
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 14),
              if (tiers.isNotEmpty) ...[
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: const Color(0xFFE2E8F0)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Choose Package Tier',
                        style: TextStyle(
                          fontSize: 14.5,
                          fontWeight: FontWeight.w800,
                          color: Color(0xFF0F172A),
                        ),
                      ),
                      const SizedBox(height: 10),
                      ...tiers.map((tier) {
                        final selected = _selectedTierId == tier.id;
                        final tierPrice = _tierSuggestedPrice(tier);
                        return Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: InkWell(
                            onTap: () {
                              setState(() {
                                _selectedTierId = tier.id;
                                _budgetCtrl.text =
                                    tierPrice.toInt().toString();
                              });
                            },
                            borderRadius: BorderRadius.circular(12),
                            child: Container(
                              padding: const EdgeInsets.all(12),
                              decoration: BoxDecoration(
                                color: selected
                                    ? const Color(0xFFF0FDFA)
                                    : const Color(0xFFF8FAFC),
                                borderRadius: BorderRadius.circular(12),
                                border: Border.all(
                                  color: selected
                                      ? const Color(0xFF0F766E)
                                      : const Color(0xFFE2E8F0),
                                  width: selected ? 1.5 : 1.0,
                                ),
                              ),
                              child: Row(
                                children: [
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          tier.label,
                                          style: const TextStyle(
                                            fontWeight: FontWeight.w700,
                                            fontSize: 13.5,
                                            color: Color(0xFF0F172A),
                                          ),
                                        ),
                                        if (tier.summaryHint.isNotEmpty) ...[
                                          const SizedBox(height: 2),
                                          Text(
                                            tier.summaryHint,
                                            style: const TextStyle(
                                              fontSize: 12,
                                              color: Color(0xFF64748B),
                                            ),
                                          ),
                                        ],
                                      ],
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Text(
                                    '₹${tierPrice.toInt()}',
                                    style: const TextStyle(
                                      fontSize: 14,
                                      fontWeight: FontWeight.w800,
                                      color: Color(0xFF0F766E),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        );
                      }),
                    ],
                  ),
                ),
                const SizedBox(height: 14),
              ],
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: const Color(0xFFE2E8F0)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Budget & Timeline',
                      style: TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w800,
                        color: Color(0xFF0F172A),
                      ),
                    ),
                    const SizedBox(height: 10),
                    TextFormField(
                      controller: _budgetCtrl,
                      keyboardType: TextInputType.number,
                      onChanged: (_) => setState(() {}),
                      validator: (v) {
                        final n = double.tryParse((v ?? '').trim());
                        if (n == null || n < _minBudget) {
                          return 'Minimum budget is ₹${_minBudget.toInt()}';
                        }
                        if (n > 50000) {
                          return 'Maximum budget is ₹50,000';
                        }
                        return null;
                      },
                      decoration: InputDecoration(
                        labelText: 'Project Budget (Min ₹${_minBudget.toInt()})',
                        prefixText: '₹ ',
                        filled: true,
                        fillColor: const Color(0xFFF8FAFC),
                        border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(12)),
                      ),
                    ),
                    const SizedBox(height: 10),
                    DropdownButtonFormField<String>(
                      initialValue: _selectedTimeline,
                      decoration: InputDecoration(
                        labelText: 'Delivery Timeline',
                        filled: true,
                        fillColor: const Color(0xFFF8FAFC),
                        border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(12)),
                      ),
                      items: _timelines
                          .map((t) => DropdownMenuItem(value: t, child: Text(t)))
                          .toList(),
                      onChanged: (v) {
                        if (v != null) setState(() => _selectedTimeline = v);
                      },
                    ),
                    const SizedBox(height: 14),
                    _row('Project Budget', '₹${budget.toInt()}'),
                    const SizedBox(height: 6),
                    _row('Platform Fee & GST', '₹${posterFee.toInt()}'),
                    const Divider(height: 18),
                    _row('Total Payable on Approval', '₹${total.toInt()}',
                        bold: true),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
