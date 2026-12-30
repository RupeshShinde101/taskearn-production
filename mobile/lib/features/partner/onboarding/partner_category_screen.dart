import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import '../../../core/network/api_service.dart';
import '../services/partner_api_service.dart';
import '../../../shared/providers/auth_provider.dart';
import 'partner_delivery_flow_screens.dart';
import 'partner_home_repair_onboarding_screen.dart';
import 'partner_onboarding_helpers.dart';
import 'partner_store_onboarding_screens.dart';

/// Screen 1 after Partner account creation:
/// Displays 4 Partner Categories with crisp 2D icons in Black & #F2F0EF styling.
/// Store, Home, and Repair open a clean non-overlapping collapsible dropdown;
/// Delivery navigates to the 3D Vehicle Selection screen (with Bike & Scooty).
class PartnerCategoryScreen extends StatefulWidget {
  const PartnerCategoryScreen({super.key});

  @override
  State<PartnerCategoryScreen> createState() => _PartnerCategoryScreenState();
}

class _PartnerCategoryScreenState extends State<PartnerCategoryScreen> {
  final ScrollController _scrollCtrl = ScrollController();
  String? _selectedCategory; // 'store' | 'repair' | 'home' | 'delivery'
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
      _dropdownExpanded = false;
    });
  }

  bool get _canContinue {
    if (_selectedCategory == null) return false;
    if (_selectedCategory == 'delivery') return true;
    return _selectedSubcategory != null && _selectedSubcategory!.isNotEmpty;
  }

  Future<void> _onContinue() async {
    if (!_canContinue || _saving) return;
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
    final firstName = user?.name.trim().split(' ').first ?? 'Partner';

    return Theme(
      data: OnboardingPalette.themeOverlay(context),
      child: PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) _handleSafeBack();
        },
        child: Scaffold(
          backgroundColor: OnboardingPalette.bg,
          appBar: AppBar(
            backgroundColor: OnboardingPalette.bg,
            elevation: 0,
            leading: IconButton(
              icon: const Icon(Icons.arrow_back_rounded,
                  color: OnboardingPalette.black),
              onPressed: _handleSafeBack,
            ),
            title: const FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text(
                'Choose Your Role',
                maxLines: 1,
                softWrap: false,
              ),
            ),
          ),
          body: SafeArea(
            child: Column(
              children: [
                Expanded(
                  child: SingleChildScrollView(
                    controller: _scrollCtrl,
                    padding: const EdgeInsets.fromLTRB(18, 10, 18, 24),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 10, vertical: 5),
                          decoration: BoxDecoration(
                            color: OnboardingPalette.black,
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: const Text(
                            'STEP 1 OF ONBOARDING',
                            style: TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w800,
                              color: Colors.white,
                              letterSpacing: 0.8,
                            ),
                          ),
                        ),
                        const SizedBox(height: 12),
                        Text(
                          'Welcome, $firstName',
                          style: const TextStyle(
                            fontSize: 26,
                            fontWeight: FontWeight.w900,
                            color: OnboardingPalette.black,
                            letterSpacing: -0.6,
                          ),
                        ),
                        const SizedBox(height: 6),
                        const Text(
                          'Select your service category to unlock tailored onboarding, verification, and matching work.',
                          style: TextStyle(
                            fontSize: 14,
                            color: OnboardingPalette.subInk,
                            height: 1.45,
                          ),
                        ),
                        const SizedBox(height: 20),

                        GridView.count(
                          crossAxisCount: 2,
                          shrinkWrap: true,
                          physics: const NeverScrollableScrollPhysics(),
                          mainAxisSpacing: 12,
                          crossAxisSpacing: 12,
                          childAspectRatio: 0.68,
                          children: [
                            _Category2DCard(
                              title: 'Store Partner',
                              subtitle: 'Grocery, Veg, Dairy, Clothing, Garage',
                              icon: Icons.storefront_outlined,
                              selected: _selectedCategory == 'store',
                              selectedBadge: _selectedCategory == 'store' &&
                                      _selectedSubcategory != null
                                  ? formatPartnerSubcategoryLabel(
                                      _selectedSubcategory)
                                  : null,
                              onTap: () => _onTapCategory('store'),
                            ),
                            _Category2DCard(
                              title: 'Repair Partner',
                              subtitle: 'Electrician, Plumbing, Carpentry, Paint',
                              icon: Icons.handyman_outlined,
                              selected: _selectedCategory == 'repair',
                              selectedBadge: _selectedCategory == 'repair' &&
                                      _selectedSubcategory != null
                                  ? formatPartnerSubcategoryLabel(
                                      _selectedSubcategory)
                                  : null,
                              onTap: () => _onTapCategory('repair'),
                            ),
                            _Category2DCard(
                              title: 'Home Service',
                              subtitle: 'Cooking, Cleaning, Laundry, Beauty',
                              icon: Icons.home_work_outlined,
                              selected: _selectedCategory == 'home',
                              selectedBadge: _selectedCategory == 'home' &&
                                      _selectedSubcategory != null
                                  ? formatPartnerSubcategoryLabel(
                                      _selectedSubcategory)
                                  : null,
                              onTap: () => _onTapCategory('home'),
                            ),
                            _Category2DCard(
                              title: 'Delivery Partner',
                              subtitle: 'Bike, Scooty, Auto, Tempo & Truck',
                              icon: Icons.two_wheeler_outlined,
                              selected: _selectedCategory == 'delivery',
                              selectedBadge: _selectedCategory == 'delivery'
                                  ? 'Select Vehicle Next'
                                  : null,
                              onTap: () => _onTapCategory('delivery'),
                            ),
                            _Category2DCard(
                              title: 'Freelancer',
                              subtitle:
                                  'Design, Web/Tech, Video, Photo, Art, Events',
                              icon: Icons.work_outline_rounded,
                              selected: _selectedCategory == 'freelancer',
                              selectedBadge: _selectedCategory == 'freelancer' &&
                                      _selectedSubcategory != null
                                  ? formatPartnerSubcategoryLabel(
                                      _selectedSubcategory)
                                  : null,
                              onTap: () => _onTapCategory('freelancer'),
                            ),
                            _Category2DCard(
                              title: 'Care Services',
                              subtitle: 'Child Care, Elder Care, Pet Care',
                              icon: Icons.favorite_outline_rounded,
                              selected: _selectedCategory == 'care',
                              selectedBadge: _selectedCategory == 'care' &&
                                      _selectedSubcategory != null
                                  ? formatPartnerSubcategoryLabel(
                                      _selectedSubcategory)
                                  : null,
                              onTap: () => _onTapCategory('care'),
                            ),
                          ],
                        ),
                        const SizedBox(height: 18),

                        if (_selectedCategory != null &&
                            _selectedCategory != 'delivery')
                          _CleanSubDropdown(
                            label: _dropdownLabel,
                            expanded: _dropdownExpanded,
                            selectedId: _selectedSubcategory,
                            options: _currentOptions,
                            onToggleExpand: () {
                              setState(
                                () => _dropdownExpanded = !_dropdownExpanded,
                              );
                              if (_dropdownExpanded) _scrollToDropdown();
                            },
                            onSelect: _onSelectSubOption,
                          ),

                        if (_selectedCategory == 'delivery')
                          Container(
                            padding: const EdgeInsets.all(16),
                            decoration: BoxDecoration(
                              color: OnboardingPalette.card,
                              borderRadius: BorderRadius.circular(16),
                              border: Border.all(
                                  color: OnboardingPalette.black, width: 1.4),
                            ),
                            child: const Row(
                              children: [
                                Icon(Icons.two_wheeler_rounded,
                                    color: OnboardingPalette.black, size: 26),
                                SizedBox(width: 12),
                                Expanded(
                                  child: Text(
                                    'Tap Continue to choose Bike, Scooty, 3-Wheeler Auto, Tempo, or 14ft Truck.',
                                    style: TextStyle(
                                      fontSize: 13,
                                      color: OnboardingPalette.ink,
                                      fontWeight: FontWeight.w600,
                                      height: 1.4,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ),
                ),

                // Fixed Bottom Continue CTA
                Container(
                  padding: EdgeInsets.fromLTRB(
                    18,
                    12,
                    18,
                    MediaQuery.of(context).padding.bottom + 14,
                  ),
                  decoration: const BoxDecoration(
                    color: OnboardingPalette.card,
                    border: Border(
                      top: BorderSide(
                          color: OnboardingPalette.border, width: 1),
                    ),
                  ),
                  child: SizedBox(
                    width: double.infinity,
                    height: 54,
                    child: ElevatedButton(
                      onPressed:
                          (_canContinue && !_saving) ? _onContinue : null,
                      child: _saving
                          ? const SizedBox(
                              width: 22,
                              height: 22,
                              child: CircularProgressIndicator(
                                strokeWidth: 2.5,
                                color: Colors.white,
                              ),
                            )
                          : Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Flexible(
                                  child: Text(
                                    _selectedCategory == 'delivery'
                                        ? 'Continue to Select Vehicle'
                                        : 'Continue',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                                const SizedBox(width: 8),
                                const Icon(Icons.arrow_forward_rounded,
                                    size: 20),
                              ],
                            ),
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

class _Category2DCard extends StatelessWidget {
  final String title;
  final String subtitle;
  final IconData icon;
  final bool selected;
  final String? selectedBadge;
  final VoidCallback onTap;

  const _Category2DCard({
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.selected,
    this.selectedBadge,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOutCubic,
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: selected ? OnboardingPalette.black : OnboardingPalette.card,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(
            color:
                selected ? OnboardingPalette.black : OnboardingPalette.border,
            width: selected ? 2 : 1.2,
          ),
          boxShadow: selected
              ? const [
                  BoxShadow(
                    color: Color(0x22000000),
                    blurRadius: 14,
                    offset: Offset(0, 6),
                  ),
                ]
              : null,
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              width: 48,
              height: 48,
              decoration: BoxDecoration(
                color: selected
                    ? Colors.white.withValues(alpha: 0.14)
                    : OnboardingPalette.bg,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: selected
                      ? Colors.white.withValues(alpha: 0.25)
                      : OnboardingPalette.border,
                ),
              ),
              child: Icon(
                icon,
                size: 26,
                color: selected ? Colors.white : OnboardingPalette.black,
              ),
            ),
            const SizedBox(height: 10),
            Text(
              title,
              textAlign: TextAlign.center,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w800,
                color: selected ? Colors.white : OnboardingPalette.black,
                letterSpacing: -0.2,
              ),
            ),
            const SizedBox(height: 5),
            if (selectedBadge != null)
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: OnboardingPalette.bg,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  selectedBadge!,
                  textAlign: TextAlign.center,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w800,
                    color: OnboardingPalette.black,
                    height: 1.2,
                  ),
                ),
              )
            else
              Text(
                subtitle,
                textAlign: TextAlign.center,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11,
                  color: selected
                      ? Colors.white.withValues(alpha: 0.78)
                      : OnboardingPalette.subInk,
                  height: 1.35,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _CleanSubDropdown extends StatelessWidget {
  final String label;
  final bool expanded;
  final String? selectedId;
  final List<PartnerSubOption> options;
  final VoidCallback onToggleExpand;
  final ValueChanged<PartnerSubOption> onSelect;

  const _CleanSubDropdown({
    required this.label,
    required this.expanded,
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

    return Container(
      decoration: BoxDecoration(
        color: OnboardingPalette.card,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: OnboardingPalette.black, width: 1.5),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          InkWell(
            borderRadius: BorderRadius.circular(18),
            onTap: onToggleExpand,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
              child: Row(
                children: [
                  partnerSubOptionLeading(
                    selectedOpt,
                    size: 40,
                    radius: 12,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          label.toUpperCase(),
                          style: const TextStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w800,
                            color: OnboardingPalette.subInk,
                            letterSpacing: 0.6,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          selectedOpt?.label ?? 'Tap to select from list',
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w800,
                            color: selectedOpt != null
                                ? OnboardingPalette.black
                                : OnboardingPalette.subInk,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Icon(
                    expanded
                        ? Icons.keyboard_arrow_up_rounded
                        : Icons.keyboard_arrow_down_rounded,
                    color: OnboardingPalette.black,
                    size: 26,
                  ),
                ],
              ),
            ),
          ),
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
                          color: OnboardingPalette.border,
                        ),
                        ...options.map((opt) {
                          final isSel = opt.id == selectedId;
                          return InkWell(
                            onTap: () => onSelect(opt),
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 16,
                                vertical: 12,
                              ),
                              color: isSel
                                  ? OnboardingPalette.bg
                                  : Colors.transparent,
                              child: Row(
                                children: [
                                  partnerSubOptionLeading(
                                    opt,
                                    size: 38,
                                    radius: 10,
                                    bgColor: isSel
                                        ? OnboardingPalette.black
                                        : OnboardingPalette.bg,
                                    iconColor: isSel
                                        ? Colors.white
                                        : OnboardingPalette.black,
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
                                            fontWeight: FontWeight.w800,
                                            color: OnboardingPalette.black,
                                          ),
                                        ),
                                        Text(
                                          opt.subtitle,
                                          style: const TextStyle(
                                            fontSize: 11.5,
                                            color: OnboardingPalette.subInk,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  if (isSel)
                                    const Icon(Icons.check_circle_rounded,
                                        color: OnboardingPalette.black,
                                        size: 20),
                                ],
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
