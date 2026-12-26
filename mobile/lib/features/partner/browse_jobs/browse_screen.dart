import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import '../../../core/config/app_config.dart';
import '../garage/garage_browse_tasks_view.dart';
import '../../../shared/providers/auth_provider.dart';
import '../../../shared/providers/task_provider.dart';
import '../../../shared/models/task.dart';
import '../../../shared/widgets/task_card.dart';
import '../../../core/location/location_service.dart';
import '../../../shared/widgets/task_screen_watermark.dart';
import '../../../shared/widgets/task_empty_state_illustration.dart';

/// Configuration for parent task category cards matching the design reference.
class BrowseCategoryConfig {
  final String label;
  final String subtitle;
  final List<String> categoryIds;
  final String? imageAsset;
  final List<Color> waveGradient;
  final bool isOther;

  const BrowseCategoryConfig({
    required this.label,
    required this.subtitle,
    required this.categoryIds,
    this.imageAsset,
    required this.waveGradient,
    this.isOther = false,
  });

  static const List<BrowseCategoryConfig> all = [
    BrowseCategoryConfig(
      label: 'Delivery and Transport',
      subtitle: 'Moving, delivery, transport',
      categoryIds: ['delivery', 'moving', 'transport', 'pickup'],
      imageAsset: 'assets/images/cat_3d_delivery.png',
      // Subtle, airy pastel sky blue
      waveGradient: [
        Color(0x30BAE6FD),
        Color(0x757DD3FC),
      ],
    ),
    BrowseCategoryConfig(
      label: 'Repair',
      subtitle: 'Plumbing, electrical, appliance',
      categoryIds: [
        'electrician',
        'plumbing',
        'carpentry',
        'painting',
        'vehicle',
      ],
      imageAsset: 'assets/images/cat_3d_repair.png',
      // Subtle, delicate warm peach/amber
      waveGradient: [
        Color(0x30FED7AA),
        Color(0x70FDBA74),
      ],
    ),
    BrowseCategoryConfig(
      label: 'Home',
      subtitle: 'Cleaning, cooking, laundry & care',
      categoryIds: [
        'cleaning',
        'cooking',
        'laundry',
        'gardening',
        'beauty',
      ],
      imageAsset: 'assets/images/cat_3d_home.png',
      // Subtle, soft mint green
      waveGradient: [
        Color(0x30BBF7D0),
        Color(0x7086EFAC),
      ],
    ),
    BrowseCategoryConfig(
      label: 'Grocery & Shopping',
      subtitle: 'Groceries & shopping delivery',
      categoryIds: [
        'shopping',
        'groceries',
      ],
      imageAsset: 'assets/images/cat_3d_shopping.png',
      // Subtle, soft lavender purple
      waveGradient: [
        Color(0x30DDD6FE),
        Color(0x70C4B5FD),
      ],
    ),
    BrowseCategoryConfig(
      label: 'Professional',
      subtitle: 'IT, design, writing, events',
      categoryIds: [
        'freelancer',
        'graphic_design',
        'web_app_tech',
        'video_audio_editing',
        'photography',
        'drawing',
        'event_help',
        'painting',
      ],
      imageAsset: 'assets/images/cat_3d_professional.png',
      // Subtle, soft ice cyan
      waveGradient: [
        Color(0x30BAE6FD),
        Color(0x70A5F3FC),
      ],
    ),
    BrowseCategoryConfig(
      label: 'Care Services',
      subtitle: 'Nursing, elder care, pet care',
      categoryIds: ['child_care', 'elder_care', 'pet_care'],
      imageAsset: 'assets/images/cat_3d_care.png',
      // Subtle, delicate blush rose
      waveGradient: [
        Color(0x30FECDD3),
        Color(0x70FDA4AF),
      ],
    ),
    BrowseCategoryConfig(
      label: 'Other',
      subtitle: 'Miscellaneous services',
      categoryIds: ['other'],
      // Subtle, soft neutral slate
      waveGradient: [
        Color(0x35E2E8F0),
        Color(0x75CBD5E1),
      ],
      isOther: true,
    ),
  ];
}

class BrowseScreen extends StatefulWidget {
  /// Set by the home screen before calling context.go('/browse') so that the
  /// browse screen can pre-select and filter by that category on arrival.
  static String? jumpToCategory;

  /// Specific subcategory requested from home screen tile (e.g. 'electrician', 'cooking', 'groceries').
  static String? jumpToSubCategory;

  /// Set before navigating to show tasks sorted by soonest-expiring first.
  static bool jumpToExpirySoon = false;

  /// Set by AI Suggested 'See all' to pre-populate the search field with a skill keyword.
  static String? jumpToSearch;

  /// Callback registered with MainShell to handle native Android back gesture.
  static bool Function()? onBackOverride;

  const BrowseScreen({super.key});

  @override
  State<BrowseScreen> createState() => _BrowseScreenState();
}

class _BrowseScreenState extends State<BrowseScreen> {
  final _searchCtrl = TextEditingController();
  String _selectedCategory = 'all';
  double _maxBudget = 5000;
  double _radiusKm = 10;
  Timer? _searchDebounce;
  bool _sortByExpiry = false;
  bool _radiusFilterActive = false;

  // Selected category when user taps on a category card to enter it
  BrowseCategoryConfig? _selectedCategoryConfig;
  // Specific subcategory filter when arriving from a specific home screen tile
  String? _selectedSubCategory;

  // User's current GPS location for radius filtering
  double? _userLat;
  double? _userLng;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Consume subcategory signal if present
    final subCat = BrowseScreen.jumpToSubCategory;
    if (subCat != null) {
      BrowseScreen.jumpToSubCategory = null;
      _selectedSubCategory = subCat.toLowerCase();
    }

    // Consume the category signal set by the home screen before navigating.
    final cat = BrowseScreen.jumpToCategory;
    if (cat != null) {
      BrowseScreen.jumpToCategory = null; // consume once
      final catLower = cat.toLowerCase();
      final catNorm = Task.normalizeCategoryKey(catLower);
      BrowseCategoryConfig? targetConfig;
      for (final config in BrowseCategoryConfig.all) {
        if (config.categoryIds.any((id) {
              final idNorm = Task.normalizeCategoryKey(id);
              return idNorm == catNorm ||
                  id.toLowerCase() == catLower ||
                  catLower.contains(id.toLowerCase()) ||
                  id.toLowerCase().contains(catLower);
            }) ||
            config.label.toLowerCase() == catLower ||
            config.label.toLowerCase().contains(catLower) ||
            catLower.contains(config.label.toLowerCase())) {
          targetConfig = config;
          break;
        }
      }
      setState(() {
        if (targetConfig != null) {
          _selectedCategoryConfig = targetConfig;
          _selectedCategory = 'all';
          _selectedSubCategory ??= catLower;
        } else {
          _selectedCategory = cat;
        }
      });
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _applyFilters();
      });
    }

    // Consume the expiry-sort signal.
    if (BrowseScreen.jumpToExpirySoon) {
      BrowseScreen.jumpToExpirySoon = false;
      _sortByExpiry = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _applyFilters();
      });
    }

    // Consume skill search signal from AI Suggested 'See all'.
    final skillSearch = BrowseScreen.jumpToSearch;
    if (skillSearch != null) {
      BrowseScreen.jumpToSearch = null;
      _searchCtrl.text = skillSearch;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _applyFilters();
      });
    }
  }

  @override
  void initState() {
    super.initState();
    BrowseScreen.onBackOverride = _handleBackPress;
    _searchCtrl.addListener(_onSearchChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      _applyFilters();
      await _fetchLocation();
      if (!mounted) return;
      if (_userLat != null && _userLng != null) {
        setState(() {});
      }
    });
  }

  bool _handleBackPress() {
    if (_selectedCategoryConfig != null) {
      setState(() {
        _selectedCategoryConfig = null;
        _selectedSubCategory = null;
      });
      return true;
    }
    return false;
  }

  Future<void> _fetchLocation() async {
    final pos = await LocationService.getCurrentLocation();
    if (!mounted) return;
    if (pos != null) {
      setState(() {
        _userLat = pos.latitude;
        _userLng = pos.longitude;
      });
    }
  }

  @override
  void dispose() {
    if (BrowseScreen.onBackOverride == _handleBackPress) {
      BrowseScreen.onBackOverride = null;
    }
    _searchDebounce?.cancel();
    _searchCtrl.removeListener(_onSearchChanged);
    _searchCtrl.dispose();
    super.dispose();
  }

  void _onSearchChanged() {
    _searchDebounce?.cancel();
    _searchDebounce = Timer(const Duration(milliseconds: 500), _applyFilters);
  }

  Future<void> _applyFilters({bool sortByExpiry = false}) async {
    final useExpiry = sortByExpiry || _sortByExpiry;
    final user = context.read<AuthProvider>().user;
    final isGaragePartner =
        AppConfig.isPartnerApp && user?.isGaragePartner == true;
    await context.read<TaskProvider>().fetchBrowseTasks(
          category: isGaragePartner ? 'vehicle' : _selectedCategory,
          search: _searchCtrl.text.trim().isNotEmpty
              ? _searchCtrl.text.trim()
              : null,
          maxBudget: _maxBudget < 5000 ? _maxBudget : null,
          radiusKm: _radiusFilterActive && _userLat != null ? _radiusKm : null,
          lat: _userLat,
          lng: _userLng,
          excludePosterId: null,
          sort: useExpiry ? 'expiry' : null,
          expiringSoon: useExpiry,
          refresh: true,
        );
  }

  /// Matches a task against a parent category configuration.
  static BrowseCategoryConfig _findCategoryForTask(Task task) {
    final taskCat = task.category.trim().toLowerCase();
    final taskNorm = Task.normalizeCategoryKey(taskCat);
    for (final config in BrowseCategoryConfig.all) {
      if (config.isOther) continue;
      for (final id in config.categoryIds) {
        final idLower = id.toLowerCase();
        final idNorm = Task.normalizeCategoryKey(idLower);
        if (taskNorm == idNorm ||
            taskCat == idLower ||
            taskCat.contains(idLower) ||
            idLower.contains(taskCat) ||
            taskNorm.contains(idNorm) ||
            idNorm.contains(taskNorm)) {
          return config;
        }
      }
      final labelLower = config.label.toLowerCase();
      if (taskCat == labelLower ||
          labelLower.contains(taskCat) ||
          taskCat.contains(labelLower)) {
        return config;
      }
    }
    return BrowseCategoryConfig.all.firstWhere((c) => c.isOther);
  }

  static bool _matchesFreelancerSubcategory(String taskCat, String pSub) {
    final sub = pSub.trim().toLowerCase();
    if (sub.isEmpty) return Task.isFreelancerCategory(taskCat);
    final taskNorm = Task.normalizeCategoryKey(taskCat);
    final subNorm = Task.normalizeCategoryKey(sub);
    return taskNorm == subNorm ||
        taskCat.trim().toLowerCase() == sub ||
        taskNorm.contains(subNorm) ||
        subNorm.contains(taskNorm);
  }

  @override
  Widget build(BuildContext context) {
    final authUser = context.watch<AuthProvider>().user;
    final pCat = (authUser?.partnerCategory ?? '').trim().toLowerCase();
    final pSub = (authUser?.partnerSubcategory ?? '').trim().toLowerCase();
    final isGaragePartner = AppConfig.isPartnerApp &&
        (authUser?.isGaragePartner == true ||
            pSub == 'garage' ||
            pSub == 'vehicle' ||
            pSub == 'auto_repair');

    return PopScope(
      canPop: _selectedCategoryConfig == null,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _selectedCategoryConfig != null) {
          setState(() {
            _selectedCategoryConfig = null;
            _selectedSubCategory = null;
          });
        }
      },
      child: TaskScreenWatermark(
        child: Scaffold(
          backgroundColor: Colors.transparent,
          body: SafeArea(
            top: !isGaragePartner,
            bottom: false,
            child: Consumer<TaskProvider>(
              builder: (_, tasks, __) {
                // Group tasks by category config
                final Map<BrowseCategoryConfig, List<Task>> categoryTasksMap =
                    {};
                for (final config in BrowseCategoryConfig.all) {
                  categoryTasksMap[config] = [];
                }
                for (final task in tasks.browseTasks) {
                  if (AppConfig.isPartnerApp &&
                      pCat == 'freelancer' &&
                      !_matchesFreelancerSubcategory(task.category, pSub)) {
                    continue;
                  }
                  if (AppConfig.isPartnerApp && pCat == 'care') {
                    final taskNorm = Task.normalizeCategoryKey(task.category);
                    final subNorm = Task.normalizeCategoryKey(pSub);
                    if (!Task.isCareCategory(task.category)) {
                      continue;
                    }
                    if (subNorm.isNotEmpty && taskNorm != subNorm) {
                      continue;
                    }
                  }
                  final config = _findCategoryForTask(task);
                  categoryTasksMap[config]!.add(task);
                }

                // Directly show Cobalt & White Garage & Vehicle tasks for Garage Partners
                if (isGaragePartner) {
                  final vehicleTasks = tasks.browseTasks.where((t) {
                    final cat = t.category.trim().toLowerCase();
                    return Task.normalizeCategoryKey(cat) == 'vehicle' ||
                        cat.contains('vehicle') ||
                        cat.contains('garage');
                  }).toList();
                  return GarageBrowseTasksView(
                    garageName: (authUser?.name ?? '').trim().isNotEmpty
                        ? authUser!.name.trim()
                        : 'Garage Partner',
                    tasks: vehicleTasks,
                    loading: tasks.isLoadingBrowse,
                    userLat: _userLat,
                    userLng: _userLng,
                    searchController: _searchCtrl,
                    onRefresh: () => _applyFilters(),
                  );
                }

                // If user is inside a specific category view
                if (_selectedCategoryConfig != null) {
                  final catTasks =
                      categoryTasksMap[_selectedCategoryConfig!] ?? [];
                  return _buildCategoryDetailView(
                      _selectedCategoryConfig!, catTasks);
                }

                // Main Browse Category Cards View
                return _buildMainCategoriesView(tasks, categoryTasksMap);
              },
            ),
          ),
        ),
      ),
    );
  }

  /// Main Browse Tasks Screen showing Category Cards matching reference design.
  Widget _buildMainCategoriesView(TaskProvider tasks,
      Map<BrowseCategoryConfig, List<Task>> categoryTasksMap) {
    final query = _searchCtrl.text.trim().toLowerCase();

    final user = context.watch<AuthProvider>().user;
    final pCat = (user?.partnerCategory ?? '').toLowerCase();
    final pSub = (user?.partnerSubcategory ?? '').toLowerCase();

    // Show ALL categories in Poster mode; strictly filter in Partner mode
    final List<BrowseCategoryConfig> visibleCategories = [];
    for (final config in BrowseCategoryConfig.all) {
      if (AppConfig.isPartnerApp && pCat.isNotEmpty) {
        if (pCat == 'store') {
          continue;
        } else if (pCat == 'delivery') {
          if (config.label != 'Delivery and Transport' &&
              config.label != 'Grocery & Shopping') {
            continue;
          }
        } else if (pCat == 'home') {
          final allowGrocery = pSub == 'grocery' && config.label == 'Grocery & Shopping';
          if (config.label != 'Home' && !allowGrocery) {
            continue;
          }
        } else if (pCat == 'repair') {
          if (config.label != 'Repair') {
            continue;
          }
        } else if (pCat == 'freelancer') {
          if (config.label != 'Professional') {
            continue;
          }
        } else if (pCat == 'care') {
          if (config.label != 'Care Services') {
            continue;
          }
        }
      }
      if (query.isNotEmpty) {
        final catTasks = categoryTasksMap[config] ?? [];
        final matchesLabel = config.label.toLowerCase().contains(query);
        final matchesSub = config.subtitle.toLowerCase().contains(query);
        final matchesTasks = catTasks.any((t) =>
            t.title.toLowerCase().contains(query) ||
            t.description.toLowerCase().contains(query));
        if (!matchesLabel && !matchesSub && !matchesTasks) {
          continue;
        }
      }
      visibleCategories.add(config);
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Top Header matching Image Reference
        Padding(
          padding: const EdgeInsets.fromLTRB(18, 14, 18, 6),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: const [
                    Text(
                      'Browse Tasks',
                      style: TextStyle(
                        color: Color(0xFF0F172A),
                        fontSize: 26,
                        fontWeight: FontWeight.w800,
                        letterSpacing: -0.4,
                        fontFamilyFallback: ['Roboto', 'Arial', 'sans-serif'],
                      ),
                    ),
                    SizedBox(height: 4),
                    Text(
                      'Find tasks posted by people near you.',
                      style: TextStyle(
                        color: Color(0xFF64748B),
                        fontSize: 14,
                        fontWeight: FontWeight.w400,
                        fontFamilyFallback: ['Roboto', 'Arial', 'sans-serif'],
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),

        // Search bar with exact placeholder 'Search tasks, categories...'
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 14),
          child: Container(
            height: 52,
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                color: const Color(0xFFDCE7F5),
                width: 1.5,
              ),
              boxShadow: [
                BoxShadow(
                  color: const Color(0xFF2563EB).withValues(alpha: 0.05),
                  blurRadius: 14,
                  offset: const Offset(0, 4),
                ),
              ],
            ),
            child: TextField(
              controller: _searchCtrl,
              style: const TextStyle(
                color: Color(0xFF0F172A),
                fontSize: 15,
                fontWeight: FontWeight.w500,
                fontFamilyFallback: ['Roboto', 'Arial', 'sans-serif'],
              ),
              decoration: InputDecoration(
                hintText: 'Search tasks, categories...',
                hintStyle: const TextStyle(
                  color: Color(0xFF94A3B8),
                  fontSize: 14.5,
                  fontWeight: FontWeight.w400,
                  fontFamilyFallback: ['Roboto', 'Arial', 'sans-serif'],
                ),
                prefixIcon: const Icon(
                  Icons.search_rounded,
                  color: Color(0xFF2563EB),
                  size: 24,
                ),
                suffixIcon: _searchCtrl.text.isNotEmpty
                    ? IconButton(
                        icon: const Icon(Icons.close_rounded,
                            color: Color(0xFF94A3B8), size: 20),
                        onPressed: () {
                          _searchCtrl.clear();
                          _applyFilters();
                        },
                      )
                    : null,
                border: InputBorder.none,
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 14,
                ),
              ),
              onSubmitted: (_) => _applyFilters(),
            ),
          ),
        ),

        // Category Cards List OR Empty State
        Expanded(
          child: Builder(
            builder: (_) {
              // When search query matches no categories or tasks
              if (visibleCategories.isEmpty) {
                return RefreshIndicator(
                  onRefresh: () => _applyFilters(),
                  child: LayoutBuilder(
                    builder: (context, constraints) => SingleChildScrollView(
                      physics: const AlwaysScrollableScrollPhysics(),
                      padding: EdgeInsets.fromLTRB(
                        32,
                        12,
                        32,
                        MediaQuery.of(context).viewPadding.bottom + 16,
                      ),
                      child: ConstrainedBox(
                        constraints: BoxConstraints(
                          minHeight: math.max(0.0, constraints.maxHeight - 28),
                        ),
                        child: Center(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const EmptyTasksClipboardIllustration(
                                type: EmptyTasksClipboardType.browse,
                              ),
                              const SizedBox(height: 18),
                              const Text(
                                'No categories or tasks found',
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  fontSize: 20,
                                  fontWeight: FontWeight.w700,
                                  color: Color(0xFF0F172A),
                                  letterSpacing: -0.2,
                                  fontFamilyFallback: ['Roboto', 'Arial', 'sans-serif'],
                                ),
                              ),
                              const SizedBox(height: 8),
                              const Text(
                                'Try searching with another keyword or clear search',
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w400,
                                  color: Color(0xFF64748B),
                                  fontFamilyFallback: ['Roboto', 'Arial', 'sans-serif'],
                                ),
                              ),
                              const SizedBox(height: 24),
                              OutlinedButton.icon(
                                onPressed: () {
                                  _searchCtrl.clear();
                                  _applyFilters();
                                },
                                icon: const Icon(Icons.close_rounded, size: 18),
                                label: const Text('Clear Search'),
                                style: OutlinedButton.styleFrom(
                                  foregroundColor: const Color(0xFF2563EB),
                                  side: const BorderSide(
                                      color: Color(0xFF2563EB), width: 1.5),
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 32, vertical: 13),
                                  shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(24)),
                                  textStyle: const TextStyle(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w600,
                                    fontFamilyFallback: ['Roboto', 'Arial', 'sans-serif'],
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                );
              }

              // Display Category Cards matching reference design
              return RefreshIndicator(
                onRefresh: () => _applyFilters(),
                child: ListView.builder(
                  physics: const AlwaysScrollableScrollPhysics(),
                  padding: EdgeInsets.fromLTRB(
                    16,
                    2,
                    16,
                    MediaQuery.of(context).viewPadding.bottom + 85,
                  ),
                  itemCount: visibleCategories.length,
                  itemBuilder: (_, i) {
                    final config = visibleCategories[i];
                    final catTasks = categoryTasksMap[config] ?? [];
                    return _buildCategoryCard(config, catTasks);
                  },
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  /// Category Card matching design reference:
  /// - Exact proportional height: 90px
  /// - Soft, subtle translucent background wave cradling the 3D illustration
  /// - Perfectly centered vertical alignment for title, illustration, and chevron
  /// - Expanded title with 20px left margin
  /// - Prominent 72x72 3D illustration with 14px gap to chevron
  /// - 18px right padding with 22px chevron
  Widget _buildCategoryCard(
      BrowseCategoryConfig config, List<Task> catTasks) {
    return Container(
      height: 90,
      margin: const EdgeInsets.only(bottom: 14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(
          color: const Color(0xFFE2E8F0),
          width: 1.2,
        ),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFF0F172A).withValues(alpha: 0.035),
            blurRadius: 16,
            offset: const Offset(0, 4),
          ),
          BoxShadow(
            color: const Color(0xFF2563EB).withValues(alpha: 0.02),
            blurRadius: 8,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      clipBehavior: Clip.antiAlias,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(22),
          onTap: () {
            setState(() {
              _selectedCategoryConfig = config;
              _selectedSubCategory = null;
            });
          },
          child: Stack(
            children: [
              // Soft organic curved wave on the right matching category theme
              Positioned.fill(
                child: CustomPaint(
                  painter: _CategoryCardWavePainter(config.waveGradient),
                ),
              ),

              // Content Row: Only Title, Illustration, and Chevron
              Padding(
                padding: const EdgeInsets.only(left: 20, right: 18),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    // Only Title inside card data as requested
                    Expanded(
                      child: Text(
                        config.label,
                        style: const TextStyle(
                          fontSize: 17.5,
                          fontWeight: FontWeight.w700,
                          color: Color(0xFF0F172A),
                          letterSpacing: -0.3,
                          fontFamilyFallback: ['Roboto', 'Arial', 'sans-serif'],
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),

                    // SVG / 3D Illustration (enlarged to 72x72 for better proportions)
                    _buildIllustration(config),

                    const SizedBox(width: 14),

                    // Chevron right navigation indicator
                    const Icon(
                      Icons.chevron_right_rounded,
                      color: Color(0xFF334155),
                      size: 22,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Builds category illustration: 3D asset or 3 glossy blue dots for Other.
  Widget _buildIllustration(BrowseCategoryConfig config) {
    if (config.isOther || config.imageAsset == null) {
      return const _ThreeDots3DIllustration();
    }
    return SizedBox(
      width: 72,
      height: 72,
      child: Center(
        child: Image.asset(
          config.imageAsset!,
          width: 72,
          height: 72,
          fit: BoxFit.contain,
          filterQuality: FilterQuality.high,
          errorBuilder: (_, __, ___) => const _ThreeDots3DIllustration(),
        ),
      ),
    );
  }

  static bool _matchesSubCategory(Task task, String subCategory) {
    final tCat = Task.normalizeCategoryKey(task.category);
    final target = Task.normalizeCategoryKey(subCategory);
    if (target.isEmpty || target == 'all') {
      return true;
    }
    if (target == 'repair' && Task.isRepairCategory(tCat)) {
      return true;
    }
    if (tCat == target) {
      return true;
    }
    if ((target == 'groceries' || target == 'grocery') &&
        (tCat == 'groceries' || tCat == 'grocery')) {
      return true;
    }
    if (target == 'shopping' &&
        (tCat == 'shopping' || tCat == 'groceries' || tCat == 'grocery')) {
      return true;
    }
    if (target == 'delivery' &&
        (tCat == 'delivery' ||
            tCat == 'pickup' ||
            tCat == 'transport' ||
            tCat == 'moving')) {
      return true;
    }
    if (target == 'garage' &&
        (tCat == 'vehicle' ||
            tCat == 'vehicle_service' ||
            tCat == 'auto_repair')) {
      return true;
    }
    if (tCat.contains(target) || target.contains(tCat)) {
      return true;
    }
    final titleLower = task.title.toLowerCase();
    final descLower = task.description.toLowerCase();
    if (titleLower.contains(target) || descLower.contains(target)) {
      return true;
    }
    return false;
  }

  static String _formatSubCatName(String name) {
    if (name.isEmpty) return name;
    return '${name[0].toUpperCase()}${name.substring(1)}';
  }

  /// Detailed category view shown when user taps and enters into a category.
  /// Shows category title, subtitle, task count badge, and full task list.
  Widget _buildCategoryDetailView(
      BrowseCategoryConfig config, List<Task> catTasks,
      {bool isGaragePartner = false}) {
    final isSubCatActive = _selectedSubCategory != null &&
        _selectedSubCategory != 'repair' &&
        _selectedSubCategory != 'all' &&
        _selectedSubCategory!.toLowerCase() != config.label.toLowerCase();

    final List<Task> matchingSubTasks = isSubCatActive
        ? catTasks
            .where((t) => _matchesSubCategory(t, _selectedSubCategory!))
            .toList()
        : catTasks;

    // Show matching subtasks if any; otherwise fallback to showing all category tasks
    // so tasks are never hidden when tapping from Home Screen or Browse screen.
    final List<Task> effectiveTasks =
        (isSubCatActive && matchingSubTasks.isNotEmpty)
            ? matchingSubTasks
            : catTasks;

    return Column(
      children: [
        // Navigation Bar with Back Button
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 10),
          child: Row(
            children: [
              if (!isGaragePartner) ...[
                GestureDetector(
                  onTap: () => setState(() {
                    _selectedCategoryConfig = null;
                    _selectedSubCategory = null;
                  }),
                  child: Container(
                    width: 42,
                    height: 42,
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: const Color(0xFFDCE7F5),
                        width: 1.5,
                      ),
                      boxShadow: [
                        BoxShadow(
                          color:
                              const Color(0xFF2563EB).withValues(alpha: 0.06),
                          blurRadius: 8,
                          offset: const Offset(0, 2),
                        ),
                      ],
                    ),
                    child: const Center(
                      child: Icon(
                        Icons.arrow_back_ios_new_rounded,
                        color: Color(0xFF0F172A),
                        size: 18,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 14),
              ],
              Expanded(
                child: Text(
                  isGaragePartner
                      ? 'Garage & Vehicle Tasks'
                      : (isSubCatActive
                          ? '${_formatSubCatName(_selectedSubCategory!)} Tasks'
                          : config.label),
                  style: const TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w700,
                    color: Color(0xFF0F172A),
                    letterSpacing: -0.3,
                    fontFamilyFallback: ['Roboto', 'Arial', 'sans-serif'],
                  ),
                  maxLines: 2,
                  softWrap: true,
                ),
              ),
            ],
          ),
        ),

        // Category Header Card (Title, Subtitle details, and Task count badge)
        Container(
          margin: const EdgeInsets.fromLTRB(16, 4, 16, 12),
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(22),
            border: Border.all(color: const Color(0xFFE2E8F0), width: 1.2),
            boxShadow: [
              BoxShadow(
                color: const Color(0xFF0F172A).withValues(alpha: 0.035),
                blurRadius: 16,
                offset: const Offset(0, 4),
              ),
            ],
          ),
          clipBehavior: Clip.antiAlias,
          child: Stack(
            children: [
              Positioned.fill(
                child: CustomPaint(
                  painter: _CategoryCardWavePainter(config.waveGradient),
                ),
              ),
              Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          config.label,
                          style: const TextStyle(
                            fontSize: 18.5,
                            fontWeight: FontWeight.w800,
                            color: Color(0xFF0F172A),
                            letterSpacing: -0.2,
                            fontFamilyFallback: ['Roboto', 'Arial', 'sans-serif'],
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          config.subtitle,
                          style: const TextStyle(
                            fontSize: 13,
                            color: Color(0xFF64748B),
                            fontWeight: FontWeight.w400,
                            fontFamilyFallback: ['Roboto', 'Arial', 'sans-serif'],
                          ),
                        ),
                        const SizedBox(height: 10),
                        Wrap(
                          spacing: 8,
                          runSpacing: 6,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            // Badge showing count of available tasks
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 5,
                              ),
                              decoration: BoxDecoration(
                                color: const Color(0xFFEFF6FF),
                                borderRadius: BorderRadius.circular(12),
                                border: Border.all(
                                  color: const Color(0xFFBFDBFE),
                                  width: 1,
                                ),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  const Icon(
                                    Icons.layers_rounded,
                                    color: Color(0xFF2563EB),
                                    size: 14,
                                  ),
                                  const SizedBox(width: 5),
                                  Text(
                                    '${effectiveTasks.length} ${effectiveTasks.length == 1 ? 'task' : 'tasks'} available',
                                    style: const TextStyle(
                                      color: Color(0xFF2563EB),
                                      fontSize: 12,
                                      fontWeight: FontWeight.w700,
                                      fontFamilyFallback: ['Roboto', 'Arial', 'sans-serif'],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            if (isSubCatActive && matchingSubTasks.isNotEmpty)
                              GestureDetector(
                                onTap: () => setState(() => _selectedSubCategory = null),
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 9,
                                    vertical: 4,
                                  ),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFFFEF3C7),
                                    borderRadius: BorderRadius.circular(12),
                                    border: Border.all(
                                      color: const Color(0xFFFDE68A),
                                      width: 1,
                                    ),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Text(
                                        'Only ${_formatSubCatName(_selectedSubCategory!)}',
                                        style: const TextStyle(
                                          color: Color(0xFFB45309),
                                          fontSize: 11.5,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                      const SizedBox(width: 4),
                                      const Icon(
                                        Icons.close_rounded,
                                        size: 13,
                                        color: Color(0xFFB45309),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  _buildIllustration(config),
                ],
              ),
            ],
          ),
        ),

        // List of Tasks in this category
        Expanded(
          child: RefreshIndicator(
            onRefresh: () => _applyFilters(),
            child: effectiveTasks.isEmpty
                ? LayoutBuilder(
                    builder: (context, constraints) => SingleChildScrollView(
                      physics: const AlwaysScrollableScrollPhysics(),
                      padding: EdgeInsets.fromLTRB(
                        32,
                        12,
                        32,
                        MediaQuery.of(context).viewPadding.bottom + 16,
                      ),
                      child: ConstrainedBox(
                        constraints: BoxConstraints(
                          minHeight: math.max(0.0, constraints.maxHeight - 28),
                        ),
                        child: Center(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const EmptyTasksClipboardIllustration(
                                type: EmptyTasksClipboardType.browse,
                              ),
                              const SizedBox(height: 16),
                              Text(
                                isSubCatActive
                                    ? 'No ${_formatSubCatName(_selectedSubCategory!)} tasks right now'
                                    : 'No tasks in this category',
                                textAlign: TextAlign.center,
                                style: const TextStyle(
                                  fontSize: 18,
                                  fontWeight: FontWeight.w700,
                                  color: Color(0xFF0F172A),
                                  fontFamilyFallback: ['Roboto', 'Arial', 'sans-serif'],
                                ),
                              ),
                              const SizedBox(height: 6),
                              Text(
                                isSubCatActive
                                    ? 'Tap "Only ${_formatSubCatName(_selectedSubCategory!)}" above to view all ${config.label} tasks or post one below.'
                                    : 'New tasks posted by clients for ${config.label.toLowerCase()} will appear here.',
                                textAlign: TextAlign.center,
                                style: const TextStyle(
                                  fontSize: 13.5,
                                  color: Color(0xFF64748B),
                                  fontFamilyFallback: ['Roboto', 'Arial', 'sans-serif'],
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  )
                : ListView.builder(
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: EdgeInsets.fromLTRB(
                      16,
                      4,
                      16,
                      MediaQuery.of(context).viewPadding.bottom + 85,
                    ),
                    itemCount: effectiveTasks.length,
                    itemBuilder: (_, i) {
                      final isEven = i.isEven;
                      return TaskCard(
                        task: effectiveTasks[i],
                        userLat: _userLat,
                        userLng: _userLng,
                        cardColor: isEven
                            ? const Color(0xFFEEF2FF)
                            : const Color(0xFFFEF7EE),
                        borderColor: isEven
                            ? const Color(0xFFC7D2FE)
                            : const Color(0xFFFDE2C4),
                        onTap: () =>
                            context.push('/task/${effectiveTasks[i].id}'),
                      );
                    },
                  ),
          ),
        ),
      ],
    );
  }
}

/// Organic bezier wave painter drawing a delicate, soft translucent pastel curve on the right.
class _CategoryCardWavePainter extends CustomPainter {
  final List<Color> colors;

  const _CategoryCardWavePainter(this.colors);

  @override
  void paint(Canvas canvas, Size size) {
    if (colors.isEmpty) return;

    final paint = Paint()
      ..shader = LinearGradient(
        colors: colors.length > 1 ? colors : [colors.first, colors.first],
        begin: Alignment.bottomLeft,
        end: Alignment.topRight,
      ).createShader(
        Rect.fromLTWH(size.width * 0.48, 0, size.width * 0.52, size.height),
      )
      ..style = PaintingStyle.fill;

    final path = Path();
    path.moveTo(size.width, size.height);
    path.lineTo(size.width * 0.56, size.height);
    path.cubicTo(
      size.width * 0.66,
      size.height * 0.95,
      size.width * 0.70,
      size.height * 0.22,
      size.width,
      size.height * 0.08,
    );
    path.close();

    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(covariant _CategoryCardWavePainter oldDelegate) =>
      oldDelegate.colors != colors;
}

/// 3D Glossy Blue Dots illustration for the 'Other' category matching reference.
class _ThreeDots3DIllustration extends StatelessWidget {
  const _ThreeDots3DIllustration();

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 72,
      height: 72,
      child: Center(
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: List.generate(
            3,
            (index) => Container(
              margin: const EdgeInsets.symmetric(horizontal: 3),
              width: 11,
              height: 11,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: const RadialGradient(
                  center: Alignment(-0.35, -0.35),
                  radius: 0.85,
                  colors: [
                    Color(0xFF60A5FA),
                    Color(0xFF2563EB),
                    Color(0xFF1D4ED8),
                  ],
                ),
                boxShadow: [
                  BoxShadow(
                    color: const Color(0xFF2563EB).withValues(alpha: 0.35),
                    blurRadius: 4,
                    offset: const Offset(0, 2),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
