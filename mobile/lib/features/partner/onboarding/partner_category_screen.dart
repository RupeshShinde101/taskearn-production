import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import '../../../core/network/api_service.dart';
import '../services/partner_api_service.dart';
import '../../../shared/providers/auth_provider.dart';
import '../../../core/theme/stitch_theme.dart';
import 'partner_delivery_flow_screens.dart';
import 'partner_home_repair_onboarding_screen.dart';
import 'partner_onboarding_helpers.dart';
import 'partner_store_onboarding_screens.dart';

/// Screen 1 after Partner account creation (Stitch Refined Cobalt design):
/// 2x2 Role Grid + full-width Freelancer row card, dynamic sub-category selector,
/// and animated cobalt-gradient Continue pill CTA.
class PartnerCategoryScreen extends StatefulWidget {
  const PartnerCategoryScreen({super.key});

  @override
  State<PartnerCategoryScreen> createState() => _PartnerCategoryScreenState();
}

class _PartnerCategoryScreenState extends State<PartnerCategoryScreen> {
  final ScrollController _scrollCtrl = ScrollController();
  String? _selectedCategory; // 'store' | 'repair' | 'home' | 'delivery' | 'freelancer'
  String? _selectedSubcategory;
  bool _dropdownExpanded = false;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final user = context.read<AuthProvider>().user;
    if (user != null && user.hasSelectedPartnerCategory) {
      _selectedCategory = user.partnerCategory;
      _selectedSubcategory = user.partnerSubcategory;
      if (_selectedCategory != 'delivery' && _selectedSubcategory == null) {
        _dropdownExpanded = true;
      }
    } else {
      // Match HTML default active role highlight (Store Partner)
      _selectedCategory = 'store';
      _dropdownExpanded = true;
    }
  }

  @override
  void dispose() {
    _scrollCtrl.dispose();
    super.dispose();
  }

  List<PartnerSubOption> get _currentOptions {
    switch (_selectedCategory) {
      case 'store':
        return kStoreBusinessTypes;
      case 'home':
        return kHomeServiceTypes;
      case 'repair':
        return kRepairServiceTypes;
      case 'freelancer':
        return kFreelancerServiceTypes;
      case 'care':
        return kCareServiceTypes;
      default:
        return const [];
    }
  }

  String get _dropdownLabel {
    switch (_selectedCategory) {
      case 'store':
        return 'Select Business Type';
      case 'home':
        return 'Select Home Service Type';
      case 'repair':
        return 'Select Repair Service Type';
      case 'freelancer':
        return 'Select Freelancer Category';
      case 'care':
        return 'Select Care Service Category';
      default:
        return 'Select Type';
    }
  }

  String get _continueLabel {
    if (_selectedCategory == 'delivery') {
      return 'Continue to Select Vehicle';
    }
    if (_selectedCategory != null && _selectedSubcategory != null) {
      final opt = _currentOptions.where((o) => o.id == _selectedSubcategory);
      if (opt.isNotEmpty) return 'Continue with ${opt.first.label}';
    }
    switch (_selectedCategory) {
      case 'store':
        return 'Continue as Store Partner';
      case 'repair':
        return 'Continue as Repair Partner';
      case 'home':
        return 'Continue as Home Service';
      case 'freelancer':
        return 'Continue as Freelancer';
      case 'care':
        return 'Continue as Care Partner';
      default:
        return 'Continue';
    }
  }

  void _scrollToDropdown() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollCtrl.hasClients) {
        _scrollCtrl.animateTo(
          _scrollCtrl.position.maxScrollExtent,
          duration: const Duration(milliseconds: 280),
          curve: Curves.easeOutCubic,
        );
      }
    });
  }

  void _onTapCategory(String cat) {
    setState(() {
      if (cat == 'delivery') {
        _selectedCategory = 'delivery';
        _selectedSubcategory = null;
        _dropdownExpanded = false;
      } else {
        if (_selectedCategory != cat) {
          _selectedCategory = cat;
          _selectedSubcategory = null;
          _dropdownExpanded = true;
        } else {
          _dropdownExpanded = !_dropdownExpanded;
        }
      }
    });
    _scrollToDropdown();
  }

  void _onSelectSubOption(PartnerSubOption option) {
    setState(() {
      _selectedSubcategory = option.id;
    });
  }

  bool get _canContinue {
    if (_selectedCategory == null) return false;
    if (_selectedCategory == 'delivery') return true;
    return _selectedSubcategory != null && _selectedSubcategory!.isNotEmpty;
  }

  Future<void> _onContinue() async {
    if (!_canContinue || _saving) {
      if (_selectedCategory != null &&
          _selectedCategory != 'delivery' &&
          _selectedSubcategory == null) {
        setState(() => _dropdownExpanded = true);
        _scrollToDropdown();
      }
      return;
    }
    final cat = _selectedCategory!;
    final sub = _selectedSubcategory;

    setState(() => _saving = true);
    try {
      await PartnerApiService.selectPartnerCategory(
        partnerCategory: cat,
        partnerSubcategory: sub,
      );
      await PartnerApiService.saveLocalPartnerState(
        category: cat,
        subcategory: sub ?? '',
        status: 'none',
        step: cat == 'delivery'
            ? 'vehicle'
            : (cat == 'store' ? 'store_details' : 'home_repair_info'),
      );
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.message)),
      );
      if (e.statusCode == 409) {
        await context.read<AuthProvider>().refreshUser();
        if (!mounted) return;
        context.go('/home');
      }
      return;
    } catch (_) {
    } finally {
      if (mounted) setState(() => _saving = false);
    }

    if (!mounted) return;

    if (cat == 'delivery') {
      Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => const PartnerVehicleSelectScreen(),
        ),
      );
    } else if (cat == 'store') {
      Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => PartnerStoreDetailsScreen(
            storeCategory: sub!,
          ),
        ),
      );
    } else {
      final selectedOpt = _currentOptions.firstWhere(
        (o) => o.id == sub,
        orElse: () => _currentOptions.first,
      );
      Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => PartnerHomeRepairOnboardingScreen(
            partnerCategory: cat,
            serviceOption: selectedOpt,
          ),
        ),
      );
    }
  }

  Future<void> _handleSafeBack() async {
    if (_dropdownExpanded) {
      setState(() => _dropdownExpanded = false);
      return;
    }
    if (Navigator.of(context).canPop()) {
      Navigator.of(context).pop();
      return;
    }
    if (mounted) {
      context.go('/home');
    }
  }

  @override
  Widget build(BuildContext context) {
    final user = context.watch<AuthProvider>().user;
    final rawFirst = user?.name.trim().split(' ').first ?? '';
    final firstName = rawFirst.isNotEmpty ? rawFirst : 'Partner';
    final bottomPad = MediaQuery.of(context).padding.bottom;

    return Theme(
      data: partnerStitchThemeOverlay(context),
      child: PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) _handleSafeBack();
        },
        child: Scaffold(
          backgroundColor: StitchColors.canvas,
          body: StitchMapCanvasBackground(
            child: Column(
              children: [
                PartnerStitchHeader(
                  title: 'Choose Your Role',
                  onBack: _handleSafeBack,
                  showLogo: true,
                ),
                Expanded(
                  child: SingleChildScrollView(
                    controller: _scrollCtrl,
                    padding: EdgeInsets.fromLTRB(16, 16, 16, bottomPad + 32),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // Welcome Header
                        StitchFadeSlideIn(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const PartnerStitchEyebrow(
                                label: 'Step 1 of Onboarding',
                              ),
                              const SizedBox(height: 8),
                              Text(
                                'Welcome, $firstName',
                                style: const TextStyle(
                                  fontSize: 28,
                                  fontWeight: FontWeight.w700,
                                  color: StitchColors.onSurface,
                                  letterSpacing: -0.32,
                                  height: 1.21,
                                ),
                              ),
                              const SizedBox(height: 6),
                              const Text(
                                'Select your service category to unlock tailored onboarding, verification, and matching work.',
                                style: TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w400,
                                  color: StitchColors.onSurfaceVariant,
                                  height: 1.43,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 16),

                        // 2x2 Role Grid
                        StitchFadeSlideIn(
                          delay: const Duration(milliseconds: 40),
                          child: Column(
                            children: [
                              IntrinsicHeight(
                                child: Row(
                                  crossAxisAlignment: CrossAxisAlignment.stretch,
                                  children: [
                                    Expanded(
                                      child: _StitchRoleCard(
                                        title: 'Store Partner',
                                        subtitle:
                                            'Grocery, Veg, Dairy, Clothing, Garage',
                                        icon: Icons.storefront_outlined,
                                        activeIcon: Icons.storefront_rounded,
                                        iconBg: StitchColors.accentMint,
                                        iconInk: StitchColors.accentMintInk,
                                        selected: _selectedCategory == 'store',
                                        onTap: () => _onTapCategory('store'),
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: _StitchRoleCard(
                                        title: 'Repair Partner',
                                        subtitle:
                                            'Electrician, Plumbing, Carpentry, Paint',
                                        icon: Icons.handyman_outlined,
                                        activeIcon: Icons.handyman_rounded,
                                        iconBg: StitchColors.accentPeach,
                                        iconInk: StitchColors.accentPeachInk,
                                        selected: _selectedCategory == 'repair',
                                        onTap: () => _onTapCategory('repair'),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(height: 8),
                              IntrinsicHeight(
                                child: Row(
                                  crossAxisAlignment: CrossAxisAlignment.stretch,
                                  children: [
                                    Expanded(
                                      child: _StitchRoleCard(
                                        title: 'Home Service',
                                        subtitle:
                                            'Cooking, Cleaning, Laundry, Beauty',
                                        icon: Icons.home_work_outlined,
                                        activeIcon: Icons.home_work_rounded,
                                        iconBg: StitchColors.accentMint,
                                        iconInk: StitchColors.accentMintInk,
                                        selected: _selectedCategory == 'home',
                                        onTap: () => _onTapCategory('home'),
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: _StitchRoleCard(
                                        title: 'Delivery Partner',
                                        subtitle:
                                            'Bike, Scooty, Auto, Tempo & Truck',
                                        icon: Icons.two_wheeler_outlined,
                                        activeIcon: Icons.two_wheeler_rounded,
                                        iconBg: StitchColors.accentCyan,
                                        iconInk: StitchColors.accentCyanInk,
                                        selected:
                                            _selectedCategory == 'delivery',
                                        onTap: () => _onTapCategory('delivery'),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(height: 8),
                              _StitchFreelancerRowCard(
                                selected: _selectedCategory == 'freelancer',
                                onTap: () => _onTapCategory('freelancer'),
                              ),
                              const SizedBox(height: 8),
                              _StitchFreelancerRowCard(
                                title: 'Care Services',
                                subtitle: 'Child Care, Elder Care, Pet Care',
                                icon: Icons.favorite_outline_rounded,
                                activeIcon: Icons.favorite_rounded,
                                selected: _selectedCategory == 'care',
                                onTap: () => _onTapCategory('care'),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 16),

                        // Dynamic Sub-Category Selector Card
                        if (_selectedCategory != null)
                          StitchFadeSlideIn(
                            key: ValueKey('sub_$_selectedCategory'),
                            child: _StitchSubTypeCard(
                              eyebrow: _selectedCategory == 'delivery'
                                  ? 'Delivery Vehicle Onboarding'
                                  : _dropdownLabel,
                              hint: _selectedCategory == 'delivery'
                                  ? 'Tap Continue to choose Bike, Scooty, 3-Wheeler Auto, Tempo, or 14ft Truck.'
                                  : 'Tap to select from list',
                              expanded: _selectedCategory != 'delivery' &&
                                  _dropdownExpanded,
                              isDelivery: _selectedCategory == 'delivery',
                              selectedId: _selectedSubcategory,
                              options: _currentOptions,
                              onToggleExpand: () {
                                if (_selectedCategory == 'delivery') return;
                                setState(
                                  () => _dropdownExpanded = !_dropdownExpanded,
                                );
                                if (_dropdownExpanded) _scrollToDropdown();
                              },
                              onSelect: _onSelectSubOption,
                            ),
                          ),

                        const SizedBox(height: 18),

                        // Primary Continue CTA
                        StitchFadeSlideIn(
                          delay: const Duration(milliseconds: 90),
                          child: PartnerStitchPrimaryButton(
                            label: _continueLabel,
                            loading: _saving,
                            trailingIcon: Icons.arrow_forward_rounded,
                            onPressed: _canContinue ? _onContinue : null,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _StitchRoleCard extends StatelessWidget {
  final String title;
  final String subtitle;
  final IconData icon;
  final IconData activeIcon;
  final Color iconBg;
  final Color iconInk;
  final bool selected;
  final VoidCallback onTap;

  const _StitchRoleCard({
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.activeIcon,
    required this.iconBg,
    required this.iconInk,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return StitchPressScale(
      pressedScale: 0.98,
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 120),
        curve: const Cubic(0.2, 0.0, 0.0, 1.0),
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          gradient: selected
              ? const LinearGradient(
                  colors: [StitchColors.primary, StitchColors.primaryContainer],
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                )
              : null,
          color: selected ? null : StitchColors.surfaceLowest,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color:
                selected ? StitchColors.primary : StitchColors.outlineVariant,
            width: 1,
          ),
          boxShadow: selected
              ? [
                  BoxShadow(
                    color: StitchColors.primary.withValues(alpha: 0.24),
                    blurRadius: 16,
                    offset: const Offset(0, 6),
                  ),
                ]
              : StitchColors.softCardShadow,
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            AnimatedContainer(
              duration: const Duration(milliseconds: 120),
              width: 48,
              height: 48,
              decoration: BoxDecoration(
                color: selected ? StitchColors.surfaceLowest : iconBg,
                borderRadius: BorderRadius.circular(14),
                boxShadow: selected
                    ? [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.08),
                          blurRadius: 6,
                          offset: const Offset(0, 2),
                        ),
                      ]
                    : null,
              ),
              child: Icon(
                selected ? activeIcon : icon,
                size: 24,
                color: selected ? StitchColors.primary : iconInk,
              ),
            ),
            const SizedBox(height: 10),
            Text(
              title,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w600,
                color: selected ? Colors.white : StitchColors.onSurface,
                height: 1.35,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              subtitle,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w500,
                color: selected
                    ? Colors.white.withValues(alpha: 0.94)
                    : StitchColors.onSurfaceVariant,
                height: 1.33,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _StitchFreelancerRowCard extends StatelessWidget {
  final String title;
  final String subtitle;
  final IconData icon;
  final IconData activeIcon;
  final bool selected;
  final VoidCallback onTap;

  const _StitchFreelancerRowCard({
    this.title = 'Freelancer',
    this.subtitle = 'Design, Web/Tech, Video, Photo, Art, Events',
    this.icon = Icons.work_outline_rounded,
    this.activeIcon = Icons.work_rounded,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return StitchPressScale(
      pressedScale: 0.99,
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 120),
        curve: const Cubic(0.2, 0.0, 0.0, 1.0),
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          gradient: selected
              ? const LinearGradient(
                  colors: [StitchColors.primary, StitchColors.primaryContainer],
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                )
              : null,
          color: selected ? null : StitchColors.surfaceLowest,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color:
                selected ? StitchColors.primary : StitchColors.outlineVariant,
            width: 1,
          ),
          boxShadow: selected
              ? [
                  BoxShadow(
                    color: StitchColors.primary.withValues(alpha: 0.24),
                    blurRadius: 16,
                    offset: const Offset(0, 6),
                  ),
                ]
              : StitchColors.softCardShadow,
        ),
        child: Row(
          children: [
            AnimatedContainer(
              duration: const Duration(milliseconds: 120),
              width: 48,
              height: 48,
              decoration: BoxDecoration(
                color: selected
                    ? StitchColors.surfaceLowest
                    : StitchColors.accentLavender,
                borderRadius: BorderRadius.circular(14),
              ),
              child: Icon(
                selected ? activeIcon : icon,
                size: 24,
                color: selected
                    ? StitchColors.primary
                    : StitchColors.accentLavenderInk,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                      color: selected ? Colors.white : StitchColors.onSurface,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w500,
                      color: selected
                          ? Colors.white.withValues(alpha: 0.94)
                          : StitchColors.onSurfaceVariant,
                      height: 1.33,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Icon(
              Icons.chevron_right_rounded,
              size: 22,
              color: selected ? Colors.white : StitchColors.onSurfaceVariant,
            ),
          ],
        ),
      ),
    );
  }
}

class _StitchSubTypeCard extends StatelessWidget {
  final String eyebrow;
  final String hint;
  final bool expanded;
  final bool isDelivery;
  final String? selectedId;
  final List<PartnerSubOption> options;
  final VoidCallback onToggleExpand;
  final ValueChanged<PartnerSubOption> onSelect;

  const _StitchSubTypeCard({
    required this.eyebrow,
    required this.hint,
    required this.expanded,
    required this.isDelivery,
    required this.selectedId,
    required this.options,
    required this.onToggleExpand,
    required this.onSelect,
  });

  @override
  Widget build(BuildContext context) {
    PartnerSubOption? selectedOpt;
    for (final o in options) {
      if (o.id == selectedId) {
        selectedOpt = o;
        break;
      }
    }

    return PartnerStitchCard(
      padding: const EdgeInsets.all(16),
      borderColor: StitchColors.primary.withValues(alpha: 0.5),
      borderWidth: 1,
      radius: 20,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          InkWell(
            onTap: isDelivery ? null : onToggleExpand,
            borderRadius: BorderRadius.circular(12),
            child: Padding(
              padding: EdgeInsets.only(bottom: expanded ? 10 : 0),
              child: Row(
                children: [
                  isDelivery
                      ? Container(
                          width: 36,
                          height: 36,
                          decoration: BoxDecoration(
                            color: StitchColors.surfaceLow,
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(
                              color: StitchColors.outlineVariant,
                              width: 1,
                            ),
                          ),
                          child: const Icon(
                            Icons.two_wheeler_rounded,
                            color: StitchColors.primary,
                            size: 18,
                          ),
                        )
                      : partnerSubOptionLeading(
                          selectedOpt,
                          size: 36,
                          radius: 12,
                          bgColor: StitchColors.surfaceLow,
                          iconColor: StitchColors.primary,
                        ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          eyebrow,
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: StitchColors.primary,
                            letterSpacing: 0.2,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          isDelivery
                              ? hint
                              : (selectedOpt?.label ?? hint),
                          style: TextStyle(
                            fontSize: isDelivery ? 13.5 : 14,
                            fontWeight: selectedOpt != null && !isDelivery
                                ? FontWeight.w600
                                : FontWeight.w400,
                            color: selectedOpt != null && !isDelivery
                                ? StitchColors.onSurface
                                : StitchColors.onSurfaceVariant,
                            height: 1.35,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (!isDelivery)
                    AnimatedRotation(
                      turns: expanded ? 0.5 : 0.0,
                      duration: const Duration(milliseconds: 180),
                      child: const Icon(
                        Icons.keyboard_arrow_down_rounded,
                        size: 22,
                        color: StitchColors.primary,
                      ),
                    ),
                ],
              ),
            ),
          ),
          if (!isDelivery)
            ClipRect(
              child: AnimatedSize(
                duration: const Duration(milliseconds: 220),
                curve: Curves.easeOutCubic,
                alignment: Alignment.topCenter,
                child: expanded
                    ? Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Divider(
                            height: 1,
                            color: StitchColors.outlineVariant,
                          ),
                          const SizedBox(height: 10),
                          ...options.map((opt) {
                            final isSel = opt.id == selectedId;
                            return Padding(
                              padding: const EdgeInsets.only(bottom: 6),
                              child: Material(
                                color: isSel
                                    ? StitchColors.surfaceLow
                                    : StitchColors.surfaceLowest,
                                borderRadius: BorderRadius.circular(14),
                                child: InkWell(
                                  borderRadius: BorderRadius.circular(14),
                                  onTap: () => onSelect(opt),
                                  child: AnimatedContainer(
                                    duration: const Duration(milliseconds: 120),
                                    padding: const EdgeInsets.all(10),
                                    decoration: BoxDecoration(
                                      borderRadius: BorderRadius.circular(14),
                                      border: Border.all(
                                        color: isSel
                                            ? StitchColors.primary
                                            : Colors.transparent,
                                        width: 1,
                                      ),
                                    ),
                                    child: Row(
                                      children: [
                                        partnerSubOptionLeading(
                                          opt,
                                          size: 36,
                                          radius: 12,
                                          bgColor: StitchColors.surfaceLow,
                                          iconColor: StitchColors.primary,
                                        ),
                                        const SizedBox(width: 12),
                                        Expanded(
                                          child: Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            children: [
                                              Text(
                                                opt.label,
                                                style: const TextStyle(
                                                  fontSize: 14,
                                                  fontWeight: FontWeight.w600,
                                                  color: StitchColors.primary,
                                                ),
                                              ),
                                              const SizedBox(height: 1),
                                              Text(
                                                opt.subtitle,
                                                style: const TextStyle(
                                                  fontSize: 12.5,
                                                  color: StitchColors
                                                      .onSurfaceVariant,
                                                  height: 1.35,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                        if (isSel)
                                          const Icon(
                                            Icons.check_circle_rounded,
                                            color: StitchColors.primary,
                                            size: 20,
                                          ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            );
                          }),
                        ],
                      )
                    : const SizedBox(width: double.infinity, height: 0),
              ),
            ),
        ],
      ),
    );
  }
}
