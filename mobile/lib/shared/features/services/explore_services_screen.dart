import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import '../../../core/theme/stitch_theme.dart';

class _ParentServiceCardData {
  final String firstCategoryId;
  final String badge;
  final String title;
  final String headline;
  final String subtitle;
  final String ctaLabel;
  final IconData icon;
  final Color badgeBg;
  final Color badgeInk;
  final Color iconTint;
  final Color iconBg;

  const _ParentServiceCardData({
    required this.firstCategoryId,
    required this.badge,
    required this.title,
    required this.headline,
    required this.subtitle,
    required this.ctaLabel,
    required this.icon,
    required this.badgeBg,
    required this.badgeInk,
    required this.iconTint,
    required this.iconBg,
  });
}

class ExploreServicesScreen extends StatelessWidget {
  const ExploreServicesScreen({super.key});

  static const _ParentServiceCardData _heroHome = _ParentServiceCardData(
    firstCategoryId: 'cleaning',
    badge: 'HOME SERVICES',
    title: 'Home',
    headline: 'Home chores piling up?',
    subtitle: 'Cleaning, Cooking, Laundry, Gardening & Beauty',
    ctaLabel: 'Book Home',
    icon: Icons.cleaning_services_rounded,
    badgeBg: Color(0x33FFFFFF),
    badgeInk: Colors.white,
    iconTint: Colors.white,
    iconBg: Color(0x26FFFFFF),
  );

  static const List<_ParentServiceCardData> _gridCategories = [
    _ParentServiceCardData(
      firstCategoryId: 'shopping',
      badge: '1 KM STORES',
      title: 'Grocery & Shopping',
      headline: 'Fresh essentials in 1 km',
      subtitle: 'Groceries & local shopping',
      ctaLabel: 'Order',
      icon: Icons.shopping_bag_rounded,
      badgeBg: StitchColors.accentCyan,
      badgeInk: StitchColors.accentCyanInk,
      iconTint: Color(0xFF0284C7),
      iconBg: Color(0xFFE0F2FE),
    ),
    _ParentServiceCardData(
      firstCategoryId: 'electrician',
      badge: 'REPAIR',
      title: 'Repair',
      headline: 'Wiring, taps or bike fix?',
      subtitle: 'Electrician, Plumber, Auto',
      ctaLabel: 'Book',
      icon: Icons.build_rounded,
      badgeBg: StitchColors.accentPeach,
      badgeInk: StitchColors.accentPeachInk,
      iconTint: Color(0xFFD97706),
      iconBg: Color(0xFFFEF3C7),
    ),
    _ParentServiceCardData(
      firstCategoryId: 'delivery',
      badge: 'FAST',
      title: 'Delivery & Transport',
      headline: 'Send parcels or shift fast',
      subtitle: 'Bike, Auto & Moving',
      ctaLabel: 'Book',
      icon: Icons.local_shipping_rounded,
      badgeBg: StitchColors.accentCyan,
      badgeInk: StitchColors.accentCyanInk,
      iconTint: Color(0xFFEA580C),
      iconBg: Color(0xFFFFEDD5),
    ),
    _ParentServiceCardData(
      firstCategoryId: 'freelancer',
      badge: 'PRO',
      title: 'Professional',
      headline: 'Design, photos & events',
      subtitle: 'Freelancer, Art & Shoot',
      ctaLabel: 'Book',
      icon: Icons.work_rounded,
      badgeBg: StitchColors.accentLavender,
      badgeInk: StitchColors.accentLavenderInk,
      iconTint: Color(0xFF4F46E5),
      iconBg: Color(0xFFE0E7FF),
    ),
    _ParentServiceCardData(
      firstCategoryId: 'child_care',
      badge: 'CARE',
      title: 'Care Services',
      headline: 'Kids, elders & pet care',
      subtitle: 'Trusted home caregivers',
      ctaLabel: 'Book',
      icon: Icons.favorite_rounded,
      badgeBg: StitchColors.accentPink,
      badgeInk: StitchColors.accentPinkInk,
      iconTint: Color(0xFFE11D48),
      iconBg: Color(0xFFFFE4E6),
    ),
    _ParentServiceCardData(
      firstCategoryId: 'other',
      badge: 'CUSTOM',
      title: 'Other',
      headline: 'Got a custom errand?',
      subtitle: 'Post any unique task',
      ctaLabel: 'Post',
      icon: Icons.auto_awesome_rounded,
      badgeBg: StitchColors.accentMint,
      badgeInk: StitchColors.accentMintInk,
      iconTint: StitchColors.primary,
      iconBg: StitchColors.surfaceLow,
    ),
  ];

  void _openParentPopup(BuildContext context, _ParentServiceCardData item) {
    context.push(
      '/post-task?category=${item.firstCategoryId}&is_parent=true&open_popup=true',
    );
  }

  @override
  Widget build(BuildContext context) {
    return StitchMapCanvasBackground(
      child: SafeArea(
        bottom: false,
        child: CustomScrollView(
          slivers: [
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 12),
                child: Row(
                  children: [
                    const Text(
                      'Explore Services',
                      style: TextStyle(
                        fontSize: 23,
                        fontWeight: FontWeight.w800,
                        color: StitchColors.onSurface,
                        letterSpacing: -0.5,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 11,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: StitchColors.surfaceHigh,
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: const Text(
                        '7 Categories',
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w700,
                          color: StitchColors.primary,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                child: _HeroParentCard(
                  item: _heroHome,
                  onTap: () => _openParentPopup(context, _heroHome),
                ),
              ),
            ),
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 110),
              sliver: SliverGrid(
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 2,
                  mainAxisSpacing: 12,
                  crossAxisSpacing: 12,
                  childAspectRatio: 0.84,
                ),
                delegate: SliverChildBuilderDelegate(
                  (context, index) {
                    final item = _gridCategories[index];
                    return _GridParentCard(
                      item: item,
                      onTap: () => _openParentPopup(context, item),
                    );
                  },
                  childCount: _gridCategories.length,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _HeroParentCard extends StatelessWidget {
  final _ParentServiceCardData item;
  final VoidCallback onTap;

  const _HeroParentCard({required this.item, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(22),
        child: Ink(
          decoration: BoxDecoration(
            gradient: StitchColors.cobaltGradient,
            borderRadius: BorderRadius.circular(22),
            boxShadow: StitchColors.softCardShadow,
          ),
          padding: const EdgeInsets.all(18),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 9,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: item.badgeBg,
                        borderRadius: BorderRadius.circular(16),
                      ),
                      child: Text(
                        item.badge,
                        style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w800,
                          color: item.badgeInk,
                          letterSpacing: 0.4,
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      item.headline,
                      style: const TextStyle(
                        fontSize: 19,
                        fontWeight: FontWeight.w800,
                        color: Colors.white,
                        height: 1.15,
                        letterSpacing: -0.3,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      item.subtitle,
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w500,
                        color: Colors.white.withValues(alpha: 0.9),
                        height: 1.3,
                      ),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 12),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 9,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(24),
                      ),
                      child: Text(
                        item.ctaLabel,
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w800,
                          color: StitchColors.primary,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              Container(
                width: 72,
                height: 72,
                decoration: BoxDecoration(
                  color: item.iconBg,
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Icon(
                  item.icon,
                  size: 38,
                  color: item.iconTint,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _GridParentCard extends StatelessWidget {
  final _ParentServiceCardData item;
  final VoidCallback onTap;

  const _GridParentCard({required this.item, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(20),
        child: Ink(
          decoration: BoxDecoration(
            color: StitchColors.surfaceLowest,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: StitchColors.outlineVariant),
            boxShadow: StitchColors.softCardShadow,
          ),
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      color: item.iconBg,
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Icon(
                      item.icon,
                      size: 24,
                      color: item.iconTint,
                    ),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: item.badgeBg,
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Text(
                      item.badge,
                      style: TextStyle(
                        fontSize: 9.5,
                        fontWeight: FontWeight.w800,
                        color: item.badgeInk,
                        letterSpacing: 0.3,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Text(
                item.headline,
                style: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w800,
                  color: StitchColors.onSurface,
                  height: 1.2,
                  letterSpacing: -0.2,
                ),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              const SizedBox(height: 4),
              Text(
                item.subtitle,
                style: const TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w500,
                  color: StitchColors.onSurfaceVariant,
                  height: 1.25,
                ),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              const Spacer(),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 7,
                ),
                decoration: BoxDecoration(
                  gradient: StitchColors.cobaltGradient,
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      item.ctaLabel,
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: Colors.white,
                      ),
                    ),
                    const SizedBox(width: 4),
                    const Icon(
                      Icons.arrow_forward_rounded,
                      size: 14,
                      color: Colors.white,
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
}
