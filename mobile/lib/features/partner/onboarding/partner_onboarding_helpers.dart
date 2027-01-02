import 'dart:convert';
import 'dart:io';
import 'dart:ui';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:permission_handler/permission_handler.dart';
import '../execution/proof_camera_screen.dart';
import '../../../core/theme/stitch_theme.dart';
import '../verification/document_camera_screen.dart';

/// Shared Editorial #6395EE & #F2F0EF Design Tokens for Partner Onboarding

double? parseSafeDouble(dynamic v) {
  if (v == null) return null;
  if (v is num) return v.toDouble();
  return double.tryParse(v.toString().trim());
}

int? parseSafeInt(dynamic v) {
  if (v == null) return null;
  if (v is int) return v;
  if (v is num) return v.toInt();
  return int.tryParse(v.toString().trim()) ?? double.tryParse(v.toString().trim())?.toInt();
}

class OnboardingPalette {
  OnboardingPalette._();

  static const Color bg = Color(0xFFF2F0EF);
  static const Color card = Color(0xFFFFFFFF);
  static const Color black = Color(0xFF6395EE);
  static const Color ink = Color(0xFF2B2826);
  static const Color subInk = Color(0xFF475569);
  static const Color border = Color(0xFFD6D3D1);
  static const Color softFill = Color(0xFFE7E4E2);
  static const Color success = Color(0xFF15803D);
  static const Color danger = Color(0xFFB91C1C);

  static ThemeData themeOverlay(BuildContext context) {
    final base = Theme.of(context);
    return base.copyWith(
      scaffoldBackgroundColor: bg,
      colorScheme: base.colorScheme.copyWith(
        primary: black,
        onPrimary: Colors.white,
        surface: card,
        onSurface: ink,
      ),
      appBarTheme: const AppBarTheme(
        backgroundColor: bg,
        foregroundColor: black,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        titleTextStyle: TextStyle(
          color: black,
          fontSize: 18,
          fontWeight: FontWeight.w800,
          letterSpacing: -0.3,
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: card,
        labelStyle: const TextStyle(
          color: subInk,
          fontSize: 13.5,
          fontWeight: FontWeight.w600,
        ),
        hintStyle: const TextStyle(
          color: Color(0xFF9CA3AF),
          fontSize: 13.5,
        ),
        prefixIconColor: black,
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 15),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: const BorderSide(color: border, width: 1.2),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: const BorderSide(color: border, width: 1.2),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: const BorderSide(color: black, width: 2),
        ),
        errorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: const BorderSide(color: danger, width: 1.4),
        ),
        focusedErrorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: const BorderSide(color: danger, width: 2),
        ),
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          backgroundColor: black,
          foregroundColor: Colors.white,
          disabledBackgroundColor: const Color(0xFFA1A1AA),
          disabledForegroundColor: Colors.white,
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
          textStyle: const TextStyle(
            fontSize: 15.5,
            fontWeight: FontWeight.w800,
            letterSpacing: 0.1,
          ),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: black,
          side: const BorderSide(color: black, width: 1.5),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
          textStyle: const TextStyle(
            fontSize: 14.5,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
    );
  }
}

class PartnerSubOption {
  final String id;
  final String label;
  final String subtitle;
  final IconData icon;
  final String? imageAsset;

  const PartnerSubOption({
    required this.id,
    required this.label,
    required this.subtitle,
    required this.icon,
    this.imageAsset,
  });
}

/// Renders a fixed-size, clipped leading thumbnail (with icon fallback) so
/// Care & Partner subcategory images never overflow or overlap adjacent UI.
Widget partnerSubOptionLeading(
  PartnerSubOption? opt, {
  double size = 40,
  double radius = 12,
  Color bgColor = OnboardingPalette.bg,
  Color iconColor = OnboardingPalette.black,
  IconData fallbackIcon = Icons.list_alt_rounded,
}) {
  final iconWidget = Container(
    width: size,
    height: size,
    decoration: BoxDecoration(
      color: bgColor,
      borderRadius: BorderRadius.circular(radius),
    ),
    alignment: Alignment.center,
    child: Icon(
      opt?.icon ?? fallbackIcon,
      color: iconColor,
      size: size * 0.5,
    ),
  );
  final asset = opt?.imageAsset;
  if (asset == null || asset.isEmpty) return iconWidget;

  return ClipRRect(
    borderRadius: BorderRadius.circular(radius),
    child: SizedBox(
      width: size,
      height: size,
      child: Image.asset(
        asset,
        width: size,
        height: size,
        fit: BoxFit.cover,
        errorBuilder: (_, __, ___) => iconWidget,
      ),
    ),
  );
}

const List<PartnerSubOption> kStoreBusinessTypes = [
  PartnerSubOption(
    id: 'grocery',
    label: 'Grocery / Kirana',
    subtitle: 'Daily essentials, staples & packaged foods',
    icon: Icons.shopping_basket_outlined,
  ),
  PartnerSubOption(
    id: 'vegetable_shop',
    label: 'Vegetable & Fruit Shop',
    subtitle: 'Fresh farm vegetables, greens & fruits',
    icon: Icons.eco_outlined,
  ),
  PartnerSubOption(
    id: 'dairy',
    label: 'Dairy & Milk Parlour',
    subtitle: 'Milk, paneer, curd, ghee & butter',
    icon: Icons.local_drink_outlined,
  ),
  PartnerSubOption(
    id: 'clothing',
    label: 'Clothing & Apparel',
    subtitle: 'Men, women & kids garments',
    icon: Icons.checkroom_outlined,
  ),
];

const List<PartnerSubOption> kHomeServiceTypes = [
  PartnerSubOption(
    id: 'cooking',
    label: 'Cooking',
    subtitle: 'Daily meal prep & home chef services',
    icon: Icons.soup_kitchen_outlined,
  ),
  PartnerSubOption(
    id: 'cleaning',
    label: 'Cleaning',
    subtitle: 'Home, kitchen & deep cleaning',
    icon: Icons.cleaning_services_outlined,
  ),
  PartnerSubOption(
    id: 'laundry',
    label: 'Laundry',
    subtitle: 'Washing, ironing & garment care',
    icon: Icons.local_laundry_service_outlined,
  ),
  PartnerSubOption(
    id: 'gardening',
    label: 'Gardening',
    subtitle: 'Plant care & garden upkeep',
    icon: Icons.yard_outlined,
  ),
  PartnerSubOption(
    id: 'beauty',
    label: 'Beauty',
    subtitle: 'At-home salon & grooming',
    icon: Icons.face_retouching_natural_outlined,
  ),
];

const List<PartnerSubOption> kRepairServiceTypes = [
  PartnerSubOption(
    id: 'electrician',
    label: 'Electrician',
    subtitle: 'Wiring, switches, fans & lighting',
    icon: Icons.electrical_services_outlined,
  ),
  PartnerSubOption(
    id: 'plumbing',
    label: 'Plumbing',
    subtitle: 'Leaks, taps, pipes & fittings',
    icon: Icons.plumbing_outlined,
  ),
  PartnerSubOption(
    id: 'carpentry',
    label: 'Carpentry',
    subtitle: 'Furniture repair, doors & woodwork',
    icon: Icons.carpenter_outlined,
  ),
  PartnerSubOption(
    id: 'painting',
    label: 'Painting',
    subtitle: 'Interior & exterior wall painting',
    icon: Icons.format_paint_outlined,
  ),
  PartnerSubOption(
    id: 'garage',
    label: 'Garage & Vehicle Services',
    subtitle: '2W/4W servicing, oil change & repairs',
    icon: Icons.car_repair_outlined,
  ),
];

const List<PartnerSubOption> kFreelancerServiceTypes = [
  PartnerSubOption(
    id: 'graphic_design',
    label: 'Graphic Design and Branding',
    subtitle: 'Logos, posters, social media & brand identity',
    icon: Icons.palette_outlined,
  ),
  PartnerSubOption(
    id: 'web_app_tech',
    label: 'Web, App, and Tech Projects',
    subtitle: 'Websites, mobile apps, scripts & tech fixes',
    icon: Icons.code_rounded,
  ),
  PartnerSubOption(
    id: 'video_audio_editing',
    label: 'Video And Audio Editing',
    subtitle: 'Reels, YouTube videos, podcasts & audio cleanup',
    icon: Icons.movie_creation_outlined,
  ),
  PartnerSubOption(
    id: 'photography',
    label: 'Photography',
    subtitle: 'Events, portraits, product & outdoor shoots',
    icon: Icons.camera_alt_outlined,
  ),
  PartnerSubOption(
    id: 'drawing',
    label: 'Drawing and Sketching',
    subtitle: 'Portraits, illustrations, artwork & custom sketches',
    icon: Icons.brush_outlined,
  ),
  PartnerSubOption(
    id: 'event_help',
    label: 'Event Help',
    subtitle: 'Event setup, coordination, hosting & on-site support',
    icon: Icons.celebration_outlined,
  ),
];

const List<PartnerSubOption> kCareServiceTypes = [
  PartnerSubOption(
    id: 'child_care',
    label: 'Child Care',
    subtitle: 'Babysitting, nanny care, homework & overnight supervision',
    icon: Icons.child_care_rounded,
    imageAsset: 'assets/images/subcats/child_care.png',
  ),
  PartnerSubOption(
    id: 'elder_care',
    label: 'Elder Care',
    subtitle: 'Non-medical attendant, mobility support, meals & companionship',
    icon: Icons.elderly_rounded,
    imageAsset: 'assets/images/subcats/elder_care.png',
  ),
  PartnerSubOption(
    id: 'pet_care',
    label: 'Pet Care',
    subtitle: 'Dog walking, drop-in feeding, home pet sitting & grooming',
    icon: Icons.pets_rounded,
    imageAsset: 'assets/images/subcats/pet_care.png',
  ),
];

String formatPartnerCategoryTitle(String? category, [String? subcategory]) {
  switch ((category ?? '').toLowerCase()) {
    case 'store':
      final sub = (subcategory ?? '').trim();
      if (sub.isNotEmpty) {
        return formatPartnerSubcategoryLabel(sub);
      }
      return 'Store Partner';
    case 'repair':
      if ((subcategory ?? '').trim().toLowerCase() == 'garage') {
        return 'Garage & Vehicle Services';
      }
      return 'Repair Partner';
    case 'home':
      return 'Home Service Partner';
    case 'delivery':
      return 'Delivery Partner';
    case 'freelancer':
      return 'Freelancer Partner';
    case 'care':
      return 'Care Services Partner';
    default:
      return 'Partner';
  }
}

/// Returns the accurate item-specific asset path for catalog items
/// in visual store categories (`grocery`, `vegetable_shop`, `dairy`, `clothing`).
/// Returns `null` for `garage` or custom items without a specific image match.
String? productAssetForStoreCategory(
  String? storeCategory, [
  Map<String, dynamic>? item,
]) {
  final cat = (storeCategory ?? '').toLowerCase();
  final name = (item?['name'] ?? '').toString().toLowerCase();
  if (cat == 'garage') {
    if (name.contains('oil')) return 'assets/images/services/svc_oil_change.png';
    if (name.contains('wash') || name.contains('general')) {
      return 'assets/images/services/svc_general_service.png';
    }
    if (name.contains('chain')) return 'assets/images/services/svc_chain_clean.png';
    if (name.contains('brake')) return 'assets/images/services/svc_brake_pad.png';
    if (name.contains('battery')) return 'assets/images/services/svc_battery.png';
    if (name.contains('clutch')) return 'assets/images/services/svc_clutch_cable.png';
    if (name.contains('ac ')) return 'assets/images/services/svc_ac_service.png';
    return 'assets/images/services/svc_tyre_puncture.png';
  }
  if (name.contains('ketchup') || name.contains('sauce')) {
    return 'assets/images/items/item_ketchup.png';
  }
  if (name.contains('hair oil') ||
      name.contains('parachute') ||
      name.contains('coconut')) {
    return 'assets/images/items/item_hair_oil.png';
  }
  if (name.contains('tomato')) return 'assets/images/items/item_tomatoes.png';
  if (name.contains('onion')) return 'assets/images/items/item_onions.png';
  if (name.contains('potato')) return 'assets/images/items/item_potatoes.png';
  if (name.contains('bhindi') || name.contains('okra') || name.contains('lady finger')) {
    return 'assets/images/items/item_bhindi.png';
  }
  if (name.contains('spinach') ||
      name.contains('palak') ||
      name.contains('coriander') ||
      name.contains('methi') ||
      name.contains('cauliflower') ||
      name.contains('gobhi') ||
      name.contains('ginger') ||
      name.contains('garlic') ||
      (name.contains('chilli') && name.contains('green'))) {
    return 'assets/images/items/item_spinach.png';
  }
  if (name.contains('banana')) return 'assets/images/items/item_bananas.png';
  if (name.contains('orange')) return 'assets/images/items/item_oranges.png';
  if (name.contains('apple')) return 'assets/images/items/item_apples.png';
  if (name.contains('pomegranate') || name.contains('anar')) {
    return 'assets/images/items/item_pomegranate.png';
  }
  if (name.contains('chaas') ||
      name.contains('buttermilk') ||
      name.contains('lassi')) {
    return 'assets/images/items/item_chaas.png';
  }
  if (name.contains('paneer')) return 'assets/images/items/item_paneer.png';
  if (name.contains('curd') || name.contains('dahi')) {
    return 'assets/images/items/item_curd.png';
  }
  if (name.contains('butter')) return 'assets/images/items/item_butter.png';
  if (name.contains('ghee')) return 'assets/images/items/item_ghee.png';
  if (name.contains('cheese')) return 'assets/images/items/item_cheese.png';
  if (name.contains('milk')) return 'assets/images/items/item_milk.png';
  if (name.contains('bread')) return 'assets/images/items/item_bread.png';
  if (name.contains('egg')) return 'assets/images/items/item_eggs.png';
  if (name.contains('tea')) return 'assets/images/items/item_tea.png';
  if (name.contains('coffee') || name.contains('bournvita')) {
    return 'assets/images/items/item_coffee.png';
  }
  if (name.contains('water') || name.contains('bisleri')) {
    return 'assets/images/items/item_water.png';
  }
  if (name.contains('cola') ||
      name.contains('thums') ||
      name.contains('soft drink') ||
      name.contains('soda')) {
    return 'assets/images/items/item_soft_drink.png';
  }
  if (name.contains('juice')) return 'assets/images/items/item_juice.png';
  if (name.contains('noodle') || name.contains('maggi')) {
    return 'assets/images/items/item_noodles.png';
  }
  if (name.contains('biscuit') ||
      name.contains('cookie') ||
      name.contains('parle') ||
      name.contains('marie') ||
      name.contains('good day')) {
    return 'assets/images/items/item_biscuits.png';
  }
  if (name.contains('bhujia') ||
      name.contains('chips') ||
      name.contains('lays') ||
      name.contains('sev') ||
      name.contains('namkeen')) {
    return 'assets/images/items/item_snacks.png';
  }
  if (name.contains('oats') || name.contains('corn flake')) {
    return 'assets/images/items/item_cereal.png';
  }
  if (name.contains('almond') ||
      name.contains('badam') ||
      name.contains('cashew') ||
      name.contains('kaju') ||
      name.contains('raisin') ||
      name.contains('kishmish')) {
    return 'assets/images/items/item_dry_fruits.png';
  }
  if (name.contains('toothpaste') || name.contains('colgate')) {
    return 'assets/images/items/item_toothpaste.png';
  }
  if (name.contains('soap') ||
      name.contains('dettol') ||
      name.contains('dove') ||
      name.contains('bathing bar')) {
    return 'assets/images/items/item_soap.png';
  }
  if (name.contains('shampoo')) return 'assets/images/items/item_shampoo.png';
  if (name.contains('detergent') ||
      name.contains('surf') ||
      name.contains('tide')) {
    return 'assets/images/items/item_detergent.png';
  }
  if (name.contains('dishwash') || name.contains('vim')) {
    return 'assets/images/items/item_dishwash.png';
  }
  if (name.contains('harpic') ||
      name.contains('lizol') ||
      name.contains('cleaner')) {
    return 'assets/images/items/item_cleaner.png';
  }
  if (name.contains('good knight') ||
      name.contains('mosquito') ||
      name.contains('refill')) {
    return 'assets/images/items/item_mosquito_repellent.png';
  }
  if (name.contains('matchbox') ||
      name.contains('agarbatti') ||
      name.contains('incense')) {
    return 'assets/images/items/item_agarbatti.png';
  }
  if (name.contains('atta') ||
      name.contains('wheat') ||
      name.contains('flour') ||
      name.contains('besan') ||
      name.contains('sooji') ||
      name.contains('rava') ||
      name.contains('maida') ||
      name.contains('daliya')) {
    return 'assets/images/items/item_atta.png';
  }
  if (name.contains('oil')) return 'assets/images/items/item_oil.png';
  if (name.contains('sugar') || name.contains('jaggery') || name.contains('gud')) {
    return 'assets/images/items/item_sugar.png';
  }
  if (name.contains('salt')) return 'assets/images/items/item_salt.png';
  if (name.contains('rice') ||
      name.contains('basmati') ||
      name.contains('poha') ||
      name.contains('kolam') ||
      name.contains('sabudana')) {
    return 'assets/images/items/item_rice.png';
  }
  if (name.contains('moong')) return 'assets/images/items/item_moong_dal.png';
  if (name.contains('toor') ||
      name.contains('dal') ||
      name.contains('chana') ||
      name.contains('masoor') ||
      name.contains('urad') ||
      name.contains('rajma') ||
      name.contains('peanut') ||
      name.contains('shengdana') ||
      name.contains('lentil')) {
    return 'assets/images/items/item_toor_dal.png';
  }
  if (name.contains('spice') ||
      name.contains('turmeric') ||
      name.contains('haldi') ||
      name.contains('chilli') ||
      name.contains('coriander') ||
      name.contains('dhaniya') ||
      name.contains('masala') ||
      name.contains('jeera') ||
      name.contains('cumin') ||
      name.contains('rai') ||
      name.contains('mustard seed') ||
      name.contains('hing') ||
      name.contains('pepper') ||
      name.contains('mirch') ||
      name.contains('cardamom') ||
      name.contains('elaichi') ||
      name.contains('tamarind') ||
      name.contains('imli')) {
    return 'assets/images/items/item_spices.png';
  }
  if (name.contains('kurti')) return 'assets/images/items/item_kurti.png';
  if (name.contains('dupatta') || name.contains('scarf')) {
    return 'assets/images/items/item_dupatta.png';
  }
  if (name.contains('jeans') || name.contains('denim')) {
    return 'assets/images/items/item_jeans.png';
  }
  if (name.contains('hoodie') ||
      name.contains('sweatshirt') ||
      name.contains('jogger') ||
      name.contains('track') ||
      name.contains('kids')) {
    return 'assets/images/items/item_hoodie.png';
  }
  if (name.contains('sock')) return 'assets/images/items/item_socks.png';
  if (name.contains('shirt')) return 'assets/images/items/item_shirt.png';

  final explicit = item?['image_asset']?.toString();
  if (explicit != null && explicit.isNotEmpty) return explicit;
  return null;
}

/// Canonical display category label for grouping & filtering store catalog items.
String storeProductCategoryLabel(
  Map<String, dynamic> item, [
  String? storeCategory,
]) {
  final sc = (storeCategory ?? '').toLowerCase().trim();
  final name = (item['name'] ?? '').toString().toLowerCase();

  // Strict per-store-category isolation so items from one category never mix into another.
  if (sc == 'garage') {
    if (name.startsWith('bike ') || name.contains('bike ')) return 'Bike Services';
    if (name.startsWith('scooty ') || name.contains('scooty ')) return 'Scooty Services';
    if (name.startsWith('car ') || name.contains('car ')) return 'Car Services';
    return 'Tyre & General Services';
  }
  if (sc == 'clothing' || sc == 'shopping') {
    if (name.contains('jeans') ||
        name.contains('track') ||
        name.contains('hoodie') ||
        name.contains('winter')) {
      return 'Bottoms & Winterwear';
    }
    if (name.contains('sock') ||
        name.contains('dupatta') ||
        name.contains('scarf') ||
        name.contains('cable')) {
      return 'Accessories';
    }
    return 'Men & Women Wear';
  }
  if (sc == 'dairy' || sc == 'dairy_milk' || sc == 'milk') {
    if (name.contains('milk') || name.contains('curd') || name.contains('dahi')) {
      return 'Milk & Curd';
    }
    if (name.contains('paneer') ||
        name.contains('butter') ||
        name.contains('ghee') ||
        name.contains('cheese')) {
      return 'Paneer, Butter & Ghee';
    }
    return 'Dairy & Beverages';
  }
  if (sc == 'vegetable_shop' ||
      sc == 'vegetable' ||
      sc == 'vegetables' ||
      sc == 'fruits') {
    if (name.contains('apple') ||
        name.contains('banana') ||
        name.contains('pomegranate') ||
        name.contains('anar') ||
        name.contains('orange') ||
        name.contains('fruit')) {
      return 'Fresh Fruits';
    }
    if (name.contains('spinach') ||
        name.contains('palak') ||
        name.contains('methi') ||
        name.contains('coriander')) {
      return 'Greens & Herbs';
    }
    return 'Fresh Vegetables';
  }

  if (name.contains('tomato') ||
      name.contains('onion') ||
      name.contains('potato') ||
      name.contains('spinach') ||
      name.contains('palak') ||
      name.contains('banana') ||
      name.contains('apple') ||
      name.contains('pomegranate') ||
      name.contains('anar') ||
      name.contains('fruit') ||
      name.contains('vegetable')) {
    return 'Vegetables & Fruits';
  }
  if (name.contains('milk') ||
      name.contains('paneer') ||
      name.contains('curd') ||
      name.contains('dahi') ||
      name.contains('butter') ||
      name.contains('ghee') ||
      name.contains('cheese') ||
      name.contains('chaas') ||
      name.contains('lassi')) {
    return 'Dairy & Fresh';
  }
  if (name.contains('atta') ||
      name.contains('wheat') ||
      name.contains('rice') ||
      name.contains('dal') ||
      name.contains('lentil') ||
      name.contains('sugar')) {
    return 'Atta, Rice & Staples';
  }
  if (name.contains('oil') ||
      name.contains('salt') ||
      name.contains('spice') ||
      name.contains('turmeric') ||
      name.contains('chilli') ||
      name.contains('masala')) {
    return 'Masala, Oil & Salt';
  }
  return 'Other Items';
}

/// Shared visual product thumbnail widget supporting network imageUrl,
/// local catalog asset images, and clean icon fallback.
class StoreProductThumbnail extends StatelessWidget {
  final String? storeCategory;
  final Map<String, dynamic> item;
  final double size;
  final double? width;
  final double? height;
  final double borderRadius;
  final bool showBorder;

  const StoreProductThumbnail({
    super.key,
    required this.storeCategory,
    required this.item,
    this.size = 64,
    this.width,
    this.height,
    this.borderRadius = 12,
    this.showBorder = true,
  });

  @override
  Widget build(BuildContext context) {
    final imageUrl =
        (item['image_url'] ?? item['imageUrl'] ?? '').toString().trim();
    final assetPath = productAssetForStoreCategory(storeCategory, item);

    Widget fallbackIcon() => Container(
          color: const Color(0xFFEDF3FC),
          alignment: Alignment.center,
          child: Icon(
            (storeCategory ?? '').toLowerCase() == 'garage'
                ? Icons.build_circle_outlined
                : Icons.shopping_bag_outlined,
            color: OnboardingPalette.black,
            size: (size * 0.44).clamp(24.0, 44.0),
          ),
        );

    Widget inner;
    if (imageUrl.isNotEmpty) {
      inner = Image.network(
        imageUrl,
        fit: BoxFit.cover,
        width: double.infinity,
        height: double.infinity,
        errorBuilder: (_, __, ___) => assetPath != null
            ? Image.asset(
                assetPath,
                fit: BoxFit.cover,
                width: double.infinity,
                height: double.infinity,
                errorBuilder: (_, __, ___) => fallbackIcon(),
              )
            : fallbackIcon(),
      );
    } else if (assetPath != null) {
      inner = Image.asset(
        assetPath,
        fit: BoxFit.cover,
        width: double.infinity,
        height: double.infinity,
        errorBuilder: (_, __, ___) => fallbackIcon(),
      );
    } else {
      inner = fallbackIcon();
    }

    return Container(
      width: width ?? size,
      height: height ?? size,
      decoration: BoxDecoration(
        color: OnboardingPalette.bg,
        borderRadius: BorderRadius.circular(borderRadius),
        border: showBorder ? Border.all(color: OnboardingPalette.border) : null,
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(
            showBorder ? (borderRadius - 1).clamp(0, 24) : borderRadius),
        child: inner,
      ),
    );
  }
}

String formatPartnerSubcategoryLabel(String? sub) {
  if (sub == null || sub.isEmpty) return '';
  final subLower = sub.trim().toLowerCase();
  for (final list in [
    kStoreBusinessTypes,
    kHomeServiceTypes,
    kRepairServiceTypes,
    kFreelancerServiceTypes,
    kCareServiceTypes,
  ]) {
    for (final opt in list) {
      if (opt.id == subLower || opt.label.toLowerCase() == subLower) {
        return opt.label;
      }
    }
  }
  switch (sub.toLowerCase()) {
    case 'bike':
      return 'Bike (Motorcycle)';
    case 'scooty':
      return 'Scooty (Scooter)';
    case 'auto':
    case 'rikshaw':
      return '3 Wheeler (Auto / Rikshaw)';
    case 'tempo':
      return 'Tempo (Mini Truck)';
    case 'truck':
      return '14ft Truck';
    case 'car':
      return '4 Wheeler (Car)';
    default:
      return sub.replaceAll('_', ' ').toUpperCase();
  }
}

class CapturedImageResult {
  final String path;
  final String dataUri;
  final int sizeBytes;

  const CapturedImageResult({
    required this.path,
    required this.dataUri,
    required this.sizeBytes,
  });
}

Future<bool> ensureCameraPermission(BuildContext context) async {
  if (kIsWeb) return true;
  final status = await Permission.camera.status;
  if (status.isGranted) return true;
  final req = await Permission.camera.request();
  if (req.isGranted) return true;
  if (!context.mounted) return false;
  await showDialog<void>(
    context: context,
    builder: (ctx) => AlertDialog(
      backgroundColor: OnboardingPalette.card,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      title: const Text(
        'Camera Permission Required',
        style: TextStyle(fontWeight: FontWeight.w800, color: OnboardingPalette.black),
      ),
      content: const Text(
        'Workmate4u Partner requires camera access to capture your live verification photo and KYC documents.',
        style: TextStyle(color: OnboardingPalette.subInk, height: 1.45),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx),
          child: const Text('Cancel', style: TextStyle(color: OnboardingPalette.subInk)),
        ),
        ElevatedButton(
          onPressed: () {
            Navigator.pop(ctx);
            openAppSettings();
          },
          style: ElevatedButton.styleFrom(
            backgroundColor: OnboardingPalette.black,
            foregroundColor: Colors.white,
          ),
          child: const Text('Open Settings'),
        ),
      ],
    ),
  );
  return false;
}

Future<CapturedImageResult?> captureLivePhoto(
  BuildContext context, {
  bool frontCamera = true,
}) async {
  final ok = await ensureCameraPermission(context);
  if (!ok || !context.mounted) return null;
  try {
    // Use the in-app ProofCameraScreen instead of ImagePicker(source: camera)
    // so Android never launches an external Camera activity that can kill
    // MainActivity in the background and restart the app on OK.
    final capturedPath = await Navigator.of(context).push<String>(
      MaterialPageRoute(
        builder: (_) => ProofCameraScreen(
          initialFrontCamera: frontCamera,
          title: frontCamera ? 'Live Selfie' : 'Live Photo',
        ),
      ),
    );
    if (capturedPath == null || capturedPath.isEmpty) return null;
    final bytes = await File(capturedPath).readAsBytes();
    final ext = capturedPath.toLowerCase().endsWith('.png') ? 'png' : 'jpeg';
    final dataUri = 'data:image/$ext;base64,${base64Encode(bytes)}';
    return CapturedImageResult(
      path: capturedPath,
      dataUri: dataUri,
      sizeBytes: bytes.length,
    );
  } catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Could not open camera: $e'),
          backgroundColor: OnboardingPalette.danger,
        ),
      );
    }
    return null;
  }
}

Future<CapturedImageResult?> captureDocumentPhoto(
  BuildContext context, {
  required String title,
  bool allowGallery = true,
}) async {
  ImageSource? source = ImageSource.camera;
  if (allowGallery) {
    source = await showModalBottomSheet<ImageSource>(
      context: context,
      backgroundColor: OnboardingPalette.card,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 18, horizontal: 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 40,
                height: 4,
                margin: const EdgeInsets.only(bottom: 14),
                decoration: BoxDecoration(
                  color: OnboardingPalette.border,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              Text(
                'Upload $title',
                style: const TextStyle(
                  fontSize: 16.5,
                  fontWeight: FontWeight.w800,
                  color: OnboardingPalette.black,
                ),
              ),
              const SizedBox(height: 10),
              ListTile(
                leading: const CircleAvatar(
                  backgroundColor: OnboardingPalette.bg,
                  child: Icon(Icons.camera_alt_outlined,
                      color: OnboardingPalette.black),
                ),
                title: const Text('Capture with Camera',
                    style: TextStyle(fontWeight: FontWeight.w700)),
                subtitle: const Text('Framed document capture'),
                onTap: () => Navigator.pop(ctx, ImageSource.camera),
              ),
              ListTile(
                leading: const CircleAvatar(
                  backgroundColor: OnboardingPalette.bg,
                  child: Icon(Icons.photo_library_outlined,
                      color: OnboardingPalette.black),
                ),
                title: const Text('Choose from Gallery',
                    style: TextStyle(fontWeight: FontWeight.w700)),
                subtitle: const Text('PNG or JPEG up to 2 MB'),
                onTap: () => Navigator.pop(ctx, ImageSource.gallery),
              ),
            ],
          ),
        ),
      ),
    );
  }
  if (source == null || !context.mounted) return null;

  String? chosenPath;
  if (source == ImageSource.camera) {
    final permOk = await ensureCameraPermission(context);
    if (!permOk || !context.mounted) return null;
    chosenPath = await DocumentCameraScreen.capture(
      context,
      documentTitle: title,
    );
  } else {
    final picker = ImagePicker();
    final picked = await picker.pickImage(
      source: ImageSource.gallery,
      imageQuality: 92,
      maxWidth: 1600,
    );
    if (picked != null) {
      chosenPath = await cropDocumentToCardRatio(picked.path);
    }
  }
  if (chosenPath == null) return null;

  final bytes = await File(chosenPath).readAsBytes();
  if (bytes.length > 2 * 1024 * 1024) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
              'Image exceeds 2 MB limit. Please capture a clearer smaller image.'),
          backgroundColor: OnboardingPalette.danger,
        ),
      );
    }
    return null;
  }
  final ext = chosenPath.toLowerCase().endsWith('.png') ? 'png' : 'jpeg';
  final dataUri = 'data:image/$ext;base64,${base64Encode(bytes)}';
  return CapturedImageResult(
    path: chosenPath,
    dataUri: dataUri,
    sizeBytes: bytes.length,
  );
}

Future<void> showPartnerAnimatedLoading(
  BuildContext context, {
  String title = 'Submitting Request…',
  String subtitle = 'Securing & verifying your onboarding details',
}) {
  return showDialog<void>(
    context: context,
    barrierDismissible: false,
    barrierColor: Colors.black.withValues(alpha: 0.55),
    builder: (_) => PopScope(
      canPop: false,
      child: Center(
        child: Material(
          color: Colors.transparent,
          child: Container(
            margin: const EdgeInsets.symmetric(horizontal: 32),
            padding: const EdgeInsets.fromLTRB(24, 28, 24, 26),
            decoration: BoxDecoration(
              color: OnboardingPalette.bg,
              borderRadius: BorderRadius.circular(24),
              border: Border.all(color: OnboardingPalette.black, width: 1.5),
              boxShadow: const [
                BoxShadow(
                  color: Color(0x33000000),
                  blurRadius: 28,
                  offset: Offset(0, 12),
                ),
              ],
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 64,
                  height: 64,
                  decoration: const BoxDecoration(
                    color: OnboardingPalette.black,
                    shape: BoxShape.circle,
                  ),
                  child: const Padding(
                    padding: EdgeInsets.all(16),
                    child: CircularProgressIndicator(
                      strokeWidth: 3.2,
                      valueColor: AlwaysStoppedAnimation<Color>(Colors.white),
                    ),
                  ),
                ),
                const SizedBox(height: 20),
                Text(
                  title,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 17.5,
                    fontWeight: FontWeight.w900,
                    color: OnboardingPalette.black,
                    letterSpacing: -0.3,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  subtitle,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w500,
                    color: OnboardingPalette.subInk,
                    height: 1.45,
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

Future<bool> showLeaveOnboardingDialog(BuildContext context) async {
  final shouldExit = await showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (ctx) => AlertDialog(
      backgroundColor: OnboardingPalette.bg,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(22),
        side: const BorderSide(color: OnboardingPalette.black, width: 1.5),
      ),
      icon: Container(
        width: 54,
        height: 54,
        decoration: const BoxDecoration(
          color: OnboardingPalette.black,
          shape: BoxShape.circle,
        ),
        child: const Icon(Icons.warning_amber_rounded,
            color: Colors.white, size: 28),
      ),
      title: const Text(
        'Leave Verification Process?',
        textAlign: TextAlign.center,
        style: TextStyle(
          fontSize: 17.5,
          fontWeight: FontWeight.w900,
          color: OnboardingPalette.ink,
        ),
      ),
      content: const Text(
        'You are leaving the setup process. Unsaved details on this step will be lost and you must complete verification before accessing Partner features.',
        textAlign: TextAlign.center,
        style: TextStyle(
          fontSize: 13.5,
          color: OnboardingPalette.subInk,
          height: 1.48,
        ),
      ),
      actionsAlignment: MainAxisAlignment.center,
      actions: [
        OutlinedButton(
          onPressed: () => Navigator.pop(ctx, true),
          style: OutlinedButton.styleFrom(
            foregroundColor: OnboardingPalette.black,
            side: const BorderSide(color: OnboardingPalette.black, width: 1.4),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
          ),
          child: const Text('Exit', style: TextStyle(fontWeight: FontWeight.w800)),
        ),
        const SizedBox(width: 8),
        ElevatedButton(
          onPressed: () => Navigator.pop(ctx, false),
          style: ElevatedButton.styleFrom(
            backgroundColor: OnboardingPalette.black,
            foregroundColor: Colors.white,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
          ),
          child: const Text('Continue',
              style: TextStyle(fontWeight: FontWeight.w800)),
        ),
      ],
    ),
  );
  return shouldExit == true;
}

Future<void> showPartnerGatingPopup(
  BuildContext context, {
  required String title,
  required String message,
  String primaryLabel = 'Check Status',
  VoidCallback? onPrimary,
}) {
  return showDialog<void>(
    context: context,
    builder: (ctx) => AlertDialog(
      backgroundColor: OnboardingPalette.bg,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(22),
        side: const BorderSide(color: OnboardingPalette.black, width: 1.4),
      ),
      icon: Container(
        width: 56,
        height: 56,
        decoration: const BoxDecoration(
          color: OnboardingPalette.black,
          shape: BoxShape.circle,
        ),
        child: const Icon(Icons.verified_user_outlined,
            color: Colors.white, size: 28),
      ),
      title: Text(
        title,
        textAlign: TextAlign.center,
        style: const TextStyle(
          fontSize: 17.5,
          fontWeight: FontWeight.w900,
          color: OnboardingPalette.ink,
        ),
      ),
      content: Text(
        message,
        textAlign: TextAlign.center,
        style: const TextStyle(
          fontSize: 13.5,
          color: OnboardingPalette.subInk,
          height: 1.5,
        ),
      ),
      actionsAlignment: MainAxisAlignment.center,
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx),
          child: const Text(
            'Close',
            style: TextStyle(
              color: OnboardingPalette.subInk,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
        if (onPrimary != null)
          ElevatedButton(
            onPressed: () {
              Navigator.pop(ctx);
              onPrimary();
            },
            style: ElevatedButton.styleFrom(
              backgroundColor: OnboardingPalette.black,
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
            child: Text(primaryLabel),
          ),
      ],
    ),
  );
}

// ── Strict Indian Government ID Validators ───────────────────────────────────

String _normalizeDocType(String raw) {
  final lower = raw.trim().toLowerCase();
  if (lower.contains('pan')) return 'pan';
  if (lower.contains('aadhaar') || lower.contains('aadhar')) return 'aadhaar';
  if (lower.contains('driving') || lower == 'dl' || lower.contains('license')) {
    return 'driving_license';
  }
  return lower;
}

/// Validates a 12-digit Indian Aadhaar number using UIDAI Verhoeff checksum.
bool isValidAadhaarVerhoeff(String raw) {
  final digits = raw.replaceAll(RegExp(r'[\s-]'), '');
  if (!RegExp(r'^[2-9][0-9]{11}$').hasMatch(digits)) return false;
  if (digits.split('').toSet().length <= 1) return false;
  const d = [
    [0, 1, 2, 3, 4, 5, 6, 7, 8, 9],
    [1, 2, 3, 4, 0, 6, 7, 8, 9, 5],
    [2, 3, 4, 0, 1, 7, 8, 9, 5, 6],
    [3, 4, 0, 1, 2, 8, 9, 5, 6, 7],
    [4, 0, 1, 2, 3, 9, 5, 6, 7, 8],
    [5, 9, 8, 7, 6, 0, 4, 3, 2, 1],
    [6, 5, 9, 8, 7, 1, 0, 4, 3, 2],
    [7, 6, 5, 9, 8, 2, 1, 0, 4, 3],
    [8, 7, 6, 5, 9, 3, 2, 1, 0, 4],
    [9, 8, 7, 6, 5, 4, 3, 2, 1, 0],
  ];
  const p = [
    [0, 1, 2, 3, 4, 5, 6, 7, 8, 9],
    [1, 5, 7, 6, 2, 8, 3, 0, 9, 4],
    [5, 8, 0, 3, 7, 9, 6, 1, 4, 2],
    [8, 9, 1, 6, 0, 4, 3, 5, 2, 7],
    [9, 4, 5, 3, 1, 2, 6, 8, 7, 0],
    [4, 2, 8, 6, 5, 7, 3, 9, 0, 1],
    [2, 7, 9, 3, 8, 0, 6, 4, 1, 5],
    [7, 0, 4, 6, 9, 1, 3, 2, 5, 8],
  ];
  var c = 0;
  for (var i = 0; i < digits.length; i++) {
    final digit = int.parse(digits[digits.length - 1 - i]);
    c = d[c][p[i % 8][digit]];
  }
  return c == 0;
}

/// Validates PAN, Aadhaar, or Driving License number strictly.
/// Returns `null` when valid, or a clear error message explaining the mismatch.
String? validateGovernmentIdNumber(String docType, String? rawValue) {
  final raw = (rawValue ?? '').trim().toUpperCase();
  if (raw.isEmpty) return 'Document number is required';
  final clean = raw.replaceAll(RegExp(r'[\s-]+'), '');
  final normalized = _normalizeDocType(docType);

  if (normalized == 'pan') {
    if (RegExp(r'^\d{12}$').hasMatch(clean)) {
      return 'Aadhaar number entered in PAN field. Select Aadhaar or enter 10-char PAN (e.g. ABCDE1234F).';
    }
    if (!RegExp(r'^[A-Z]{5}[0-9]{4}[A-Z]$').hasMatch(clean)) {
      return 'Invalid PAN format. Expected 5 letters + 4 digits + 1 letter (e.g. ABCDE1234F).';
    }
    return null;
  }

  if (normalized == 'aadhaar') {
    if (RegExp(r'^[A-Z]{5}[0-9]{4}[A-Z]$').hasMatch(clean)) {
      return 'PAN number entered in Aadhaar field. Select PAN Card or enter 12-digit Aadhaar.';
    }
    if (!RegExp(r'^\d{12}$').hasMatch(clean)) {
      return 'Aadhaar must be exactly 12 digits.';
    }
    if (!isValidAadhaarVerhoeff(clean)) {
      return 'Invalid Aadhaar number (UIDAI checksum check failed).';
    }
    return null;
  }

  if (normalized == 'driving_license') {
    if (!RegExp(r'^[A-Z]{2}[0-9]{2}[0-9A-Z]{6,13}$').hasMatch(clean)) {
      return 'Invalid Driving License format (e.g. MH1220210012345).';
    }
    return null;
  }

  if (clean.length < 6) {
    return 'Enter a valid document number (min 6 characters).';
  }
  return null;
}

/// Validates an optional alternate mobile number without accepting fake placeholders.
String? validateAlternateMobile(String? rawValue, {String? primaryPhone}) {
  final trimmed = (rawValue ?? '').trim();
  if (trimmed.isEmpty) return null;
  var digits = trimmed.replaceAll(RegExp(r'\D'), '');
  if (digits.length == 12 && digits.startsWith('91')) {
    digits = digits.substring(2);
  }
  if (!RegExp(r'^[6-9]\d{9}$').hasMatch(digits)) {
    return 'Enter a valid 10-digit Indian mobile number';
  }
  if (digits == '9000000000' ||
      digits == '9999999999' ||
      digits.split('').toSet().length <= 2) {
    return 'Please enter a real alternate phone number (or leave blank)';
  }
  if (primaryPhone != null) {
    var primaryDigits = primaryPhone.replaceAll(RegExp(r'\D'), '');
    if (primaryDigits.length == 12 && primaryDigits.startsWith('91')) {
      primaryDigits = primaryDigits.substring(2);
    }
    if (primaryDigits.isNotEmpty && digits == primaryDigits) {
      return 'Alternate mobile must differ from primary number';
    }
  }
  return null;
}

/// Reusable collapsible card dropdown styled like Vehicle Verification sections.
class OnboardingCollapsibleCard extends StatefulWidget {
  final String title;
  final String? subtitle;
  final IconData icon;
  final String? badgeText;
  final bool badgeOk;
  final bool initiallyExpanded;
  final Widget child;

  const OnboardingCollapsibleCard({
    super.key,
    required this.title,
    required this.icon,
    required this.child,
    this.subtitle,
    this.badgeText,
    this.badgeOk = false,
    this.initiallyExpanded = true,
  });

  @override
  State<OnboardingCollapsibleCard> createState() =>
      _OnboardingCollapsibleCardState();
}

class _OnboardingCollapsibleCardState extends State<OnboardingCollapsibleCard> {
  late bool _expanded;

  @override
  void initState() {
    super.initState();
    _expanded = widget.initiallyExpanded;
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: OnboardingPalette.card,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: _expanded
              ? OnboardingPalette.black.withValues(alpha: 0.45)
              : OnboardingPalette.border,
          width: _expanded ? 1.5 : 1.1,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.03),
            blurRadius: 10,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Column(
        children: [
          InkWell(
            onTap: () => setState(() => _expanded = !_expanded),
            borderRadius: BorderRadius.vertical(
              top: const Radius.circular(17),
              bottom: Radius.circular(_expanded ? 0 : 17),
            ),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
              decoration: BoxDecoration(
                color: _expanded
                    ? OnboardingPalette.black.withValues(alpha: 0.06)
                    : OnboardingPalette.card,
                borderRadius: BorderRadius.vertical(
                  top: const Radius.circular(17),
                  bottom: Radius.circular(_expanded ? 0 : 17),
                ),
              ),
              child: Row(
                children: [
                  Container(
                    width: 38,
                    height: 38,
                    decoration: BoxDecoration(
                      color: OnboardingPalette.black.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(11),
                    ),
                    child: Icon(widget.icon,
                        color: OnboardingPalette.black, size: 20),
                  ),
                  const SizedBox(width: 11),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          widget.title,
                          style: const TextStyle(
                            fontSize: 14.5,
                            fontWeight: FontWeight.w800,
                            color: OnboardingPalette.ink,
                          ),
                        ),
                        if (widget.subtitle != null &&
                            widget.subtitle!.trim().isNotEmpty) ...[
                          const SizedBox(height: 2),
                          Text(
                            widget.subtitle!,
                            style: const TextStyle(
                              fontSize: 12,
                              color: OnboardingPalette.subInk,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  if (widget.badgeText != null &&
                      widget.badgeText!.trim().isNotEmpty) ...[
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 8, vertical: 4),
                      decoration: BoxDecoration(
                        color: widget.badgeOk
                            ? OnboardingPalette.success.withValues(alpha: 0.12)
                            : OnboardingPalette.softFill,
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Text(
                        widget.badgeText!,
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: widget.badgeOk
                              ? OnboardingPalette.success
                              : OnboardingPalette.subInk,
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                  ],
                  AnimatedRotation(
                    turns: _expanded ? 0.5 : 0.0,
                    duration: const Duration(milliseconds: 180),
                    child: Container(
                      padding: const EdgeInsets.all(4),
                      decoration: BoxDecoration(
                        color: _expanded
                            ? OnboardingPalette.black
                            : OnboardingPalette.softFill,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Icon(
                        Icons.keyboard_arrow_down_rounded,
                        size: 18,
                        color: _expanded
                            ? Colors.white
                            : OnboardingPalette.ink,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          AnimatedCrossFade(
            duration: const Duration(milliseconds: 200),
            crossFadeState: _expanded
                ? CrossFadeState.showFirst
                : CrossFadeState.showSecond,
            firstChild: Padding(
              padding: const EdgeInsets.fromLTRB(14, 14, 14, 16),
              child: widget.child,
            ),
            secondChild: const SizedBox(width: double.infinity),
          ),
        ],
      ),
    );
  }
}

// ── Stitch Refined Cobalt Partner Onboarding UI Kit ──────────────────────────

/// Theme overlay matching the Stitch Refined Cobalt Partner HTML design tokens.
ThemeData partnerStitchThemeOverlay(BuildContext context) {
  final base = Theme.of(context);
  return base.copyWith(
    scaffoldBackgroundColor: StitchColors.canvas,
    colorScheme: base.colorScheme.copyWith(
      primary: StitchColors.primary,
      onPrimary: Colors.white,
      secondary: StitchColors.secondary,
      surface: StitchColors.surfaceLowest,
      onSurface: StitchColors.onSurface,
      error: StitchColors.error,
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: StitchColors.surfaceLow,
      labelStyle: const TextStyle(
        color: StitchColors.onSurfaceVariant,
        fontSize: 13,
        fontWeight: FontWeight.w500,
      ),
      hintStyle: const TextStyle(
        color: StitchColors.onSurfaceVariant,
        fontSize: 14,
        fontWeight: FontWeight.w400,
      ),
      prefixIconColor: StitchColors.primary,
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: const BorderSide(color: StitchColors.outlineVariant, width: 1),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: const BorderSide(color: StitchColors.outlineVariant, width: 1),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: const BorderSide(color: StitchColors.primary, width: 1.5),
      ),
      errorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: const BorderSide(color: StitchColors.error, width: 1.2),
      ),
      focusedErrorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: const BorderSide(color: StitchColors.error, width: 1.6),
      ),
    ),
    checkboxTheme: CheckboxThemeData(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
      side: const BorderSide(color: StitchColors.outline, width: 1.4),
      fillColor: WidgetStateProperty.resolveWith((states) {
        if (states.contains(WidgetState.selected)) {
          return StitchColors.primary;
        }
        return Colors.white;
      }),
      checkColor: const WidgetStatePropertyAll(Colors.white),
    ),
    textSelectionTheme: const TextSelectionThemeData(
      cursorColor: StitchColors.primary,
      selectionColor: Color(0x330046B8),
      selectionHandleColor: StitchColors.primary,
    ),
  );
}

/// Sticky frosted contextual header used across all Partner Stitch screens.
class PartnerStitchHeader extends StatelessWidget {
  final String title;
  final Color? titleColor;
  final bool showBack;
  final VoidCallback? onBack;
  final bool showLogo;
  final Widget? trailing;

  const PartnerStitchHeader({
    super.key,
    required this.title,
    this.titleColor,
    this.showBack = true,
    this.onBack,
    this.showLogo = true,
    this.trailing,
  });

  @override
  Widget build(BuildContext context) {
    final topPad = MediaQuery.of(context).padding.top;
    return ClipRect(
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 10, sigmaY: 10),
        child: Container(
          padding: EdgeInsets.fromLTRB(16, topPad + 10, 16, 10),
          decoration: BoxDecoration(
            color: StitchColors.surfaceLowest.withValues(alpha: 0.95),
            border: const Border(
              bottom: BorderSide(color: StitchColors.outlineVariant, width: 1),
            ),
          ),
          child: Row(
            children: [
              if (showBack) ...[
                StitchPressScale(
                  pressedScale: 0.95,
                  onTap: onBack ?? () => Navigator.of(context).maybePop(),
                  child: Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(
                      color: StitchColors.surfaceLowest,
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: StitchColors.outlineVariant,
                        width: 1,
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.05),
                          blurRadius: 4,
                          offset: const Offset(0, 1),
                        ),
                      ],
                    ),
                    child: const Icon(
                      Icons.arrow_back_rounded,
                      size: 20,
                      color: StitchColors.primary,
                    ),
                  ),
                ),
                const SizedBox(width: 10),
              ],
              Expanded(
                child: Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                    color: titleColor ?? StitchColors.onSurface,
                    letterSpacing: -0.1,
                  ),
                ),
              ),
              if (trailing != null) ...[
                const SizedBox(width: 8),
                trailing!,
              ] else if (showLogo) ...[
                const SizedBox(width: 8),
                Image.asset(
                  'assets/images/stitch/w4u_logo.png',
                  height: 26,
                  fit: BoxFit.contain,
                  errorBuilder: (_, __, ___) => const Text(
                    'W4U',
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w800,
                      color: StitchColors.primary,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Pill eyebrow badge matching HTML `Step 1 of Onboarding` / `18+ Eligibility`.
class PartnerStitchEyebrow extends StatelessWidget {
  final String label;
  final Color dotColor;
  final Color textColor;
  final Color backgroundColor;
  final Color borderColor;

  const PartnerStitchEyebrow({
    super.key,
    required this.label,
    this.dotColor = StitchColors.primary,
    this.textColor = StitchColors.primary,
    this.backgroundColor = StitchColors.surfaceLowest,
    this.borderColor = const Color(0x661A73E8),
  });

  const PartnerStitchEyebrow.mint({
    super.key,
    required this.label,
  })  : dotColor = StitchColors.accentMintInk,
        textColor = StitchColors.accentMintInk,
        backgroundColor = StitchColors.accentMint,
        borderColor = const Color(0x3300633C);

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
      decoration: BoxDecoration(
        color: backgroundColor,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: borderColor, width: 1),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.04),
            blurRadius: 4,
            offset: const Offset(0, 1),
          ),
        ],
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 6,
            height: 6,
            decoration: BoxDecoration(
              color: dotColor,
              shape: BoxShape.circle,
            ),
          ),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: textColor,
                letterSpacing: 0.25,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Primary pill cobalt-gradient CTA button matching all HTML partner screens.
class PartnerStitchPrimaryButton extends StatelessWidget {
  final String label;
  final VoidCallback? onPressed;
  final bool loading;
  final IconData? leadingIcon;
  final IconData? trailingIcon;

  const PartnerStitchPrimaryButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.loading = false,
    this.leadingIcon,
    this.trailingIcon,
  });

  @override
  Widget build(BuildContext context) {
    final enabled = onPressed != null && !loading;
    return StitchPressScale(
      pressedScale: 0.98,
      onTap: enabled ? onPressed : null,
      child: AnimatedOpacity(
        duration: const Duration(milliseconds: 120),
        opacity: enabled || loading ? 1.0 : 0.5,
        child: Container(
          width: double.infinity,
          height: 52,
          decoration: BoxDecoration(
            gradient: StitchColors.cobaltGradient,
            borderRadius: BorderRadius.circular(999),
            boxShadow: enabled
                ? [
                    BoxShadow(
                      color: StitchColors.primary.withValues(alpha: 0.28),
                      blurRadius: 14,
                      offset: const Offset(0, 5),
                    ),
                  ]
                : null,
          ),
          child: Material(
            color: Colors.transparent,
            child: InkWell(
              borderRadius: BorderRadius.circular(999),
              onTap: enabled ? onPressed : null,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: Center(
                  child: loading
                      ? const SizedBox(
                          width: 22,
                          height: 22,
                          child: CircularProgressIndicator(
                            strokeWidth: 2.4,
                            color: Colors.white,
                          ),
                        )
                      : Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (leadingIcon != null) ...[
                              Icon(leadingIcon, size: 18, color: Colors.white),
                              const SizedBox(width: 8),
                            ],
                            Flexible(
                              child: Text(
                                label,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 14.5,
                                  fontWeight: FontWeight.w600,
                                  color: Colors.white,
                                  letterSpacing: 0.1,
                                ),
                              ),
                            ),
                            if (trailingIcon != null) ...[
                              const SizedBox(width: 8),
                              Icon(trailingIcon, size: 18, color: Colors.white),
                            ],
                          ],
                        ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Sticky frosted bottom action bar for catalog / multi-section screens.
class PartnerStitchBottomBar extends StatelessWidget {
  final Widget child;

  const PartnerStitchBottomBar({super.key, required this.child});

  @override
  Widget build(BuildContext context) {
    final bottomPad = MediaQuery.of(context).padding.bottom;
    return ClipRect(
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 10, sigmaY: 10),
        child: Container(
          padding: EdgeInsets.fromLTRB(16, 12, 16, bottomPad + 12),
          decoration: BoxDecoration(
            color: StitchColors.surfaceLowest.withValues(alpha: 0.95),
            border: const Border(
              top: BorderSide(color: StitchColors.outlineVariant, width: 1),
            ),
          ),
          child: child,
        ),
      ),
    );
  }
}

/// Soft elevated white card container used across Partner Stitch forms & lists.
class PartnerStitchCard extends StatelessWidget {
  final Widget child;
  final EdgeInsetsGeometry padding;
  final Color borderColor;
  final double borderWidth;
  final double radius;
  final Color color;

  const PartnerStitchCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(16),
    this.borderColor = StitchColors.outlineVariant,
    this.borderWidth = 1,
    this.radius = 20,
    this.color = StitchColors.surfaceLowest,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: padding,
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(color: borderColor, width: borderWidth),
        boxShadow: StitchColors.softCardShadow,
      ),
      child: child,
    );
  }
}

/// Labeled form field matching HTML Partner Info / Store Setup / Vehicle KYC inputs.
class PartnerStitchLabeledField extends StatelessWidget {
  final String label;
  final Widget? trailing;
  final Widget field;

  const PartnerStitchLabeledField({
    super.key,
    required this.label,
    required this.field,
    this.trailing,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Flexible(
              child: Text(
                label,
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: StitchColors.onSurfaceVariant,
                  letterSpacing: 0.2,
                ),
              ),
            ),
            if (trailing != null) trailing!,
          ],
        ),
        const SizedBox(height: 6),
        field,
      ],
    );
  }
}

/// Crisp animated toggle pill matching HTML peer-checked Cobalt switch.
class PartnerStitchSwitch extends StatelessWidget {
  final bool value;
  final ValueChanged<bool> onChanged;

  const PartnerStitchSwitch({
    super.key,
    required this.value,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: () => onChanged(!value),
      behavior: HitTestBehavior.opaque,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        curve: const Cubic(0.2, 0.0, 0.0, 1.0),
        width: 44,
        height: 24,
        padding: const EdgeInsets.all(2),
        decoration: BoxDecoration(
          color: value ? StitchColors.primary : StitchColors.outlineVariant,
          borderRadius: BorderRadius.circular(999),
        ),
        child: AnimatedAlign(
          duration: const Duration(milliseconds: 160),
          curve: const Cubic(0.2, 0.0, 0.0, 1.0),
          alignment: value ? Alignment.centerRight : Alignment.centerLeft,
          child: Container(
            width: 20,
            height: 20,
            decoration: BoxDecoration(
              color: Colors.white,
              shape: BoxShape.circle,
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.14),
                  blurRadius: 3,
                  offset: const Offset(0, 1),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Dashed border box painter for live selfie / store photo / document upload rows.
class PartnerStitchDashedBox extends StatelessWidget {
  final Widget child;
  final Color color;
  final Color borderColor;
  final double borderRadius;
  final double strokeWidth;
  final EdgeInsetsGeometry padding;
  final VoidCallback? onTap;
  final bool showShadow;

  const PartnerStitchDashedBox({
    super.key,
    required this.child,
    this.color = StitchColors.surfaceLowest,
    this.borderColor = const Color(0x991A73E8),
    this.borderRadius = 20,
    this.strokeWidth = 1.4,
    this.padding = const EdgeInsets.all(24),
    this.onTap,
    this.showShadow = true,
  });

  @override
  Widget build(BuildContext context) {
    final content = CustomPaint(
      painter: _DashedRRectPainter(
        color: borderColor,
        radius: borderRadius,
        strokeWidth: strokeWidth,
      ),
      child: Container(
        width: double.infinity,
        padding: padding,
        decoration: BoxDecoration(
          color: color,
          borderRadius: BorderRadius.circular(borderRadius),
          boxShadow: showShadow ? StitchColors.softCardShadow : null,
        ),
        child: child,
      ),
    );

    if (onTap == null) return content;
    return StitchPressScale(
      pressedScale: 0.99,
      onTap: onTap,
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(borderRadius),
        child: InkWell(
          borderRadius: BorderRadius.circular(borderRadius),
          onTap: onTap,
          child: content,
        ),
      ),
    );
  }
}

class _DashedRRectPainter extends CustomPainter {
  final Color color;
  final double radius;
  final double strokeWidth;

  const _DashedRRectPainter({
    required this.color,
    required this.radius,
    required this.strokeWidth,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = strokeWidth
      ..style = PaintingStyle.stroke;

    final rrect = RRect.fromRectAndRadius(
      Rect.fromLTWH(
        strokeWidth / 2,
        strokeWidth / 2,
        size.width - strokeWidth,
        size.height - strokeWidth,
      ),
      Radius.circular(radius),
    );
    final path = Path()..addRRect(rrect);
    const dashWidth = 6.0;
    const dashSpace = 4.5;
    for (final metric in path.computeMetrics()) {
      double distance = 0;
      while (distance < metric.length) {
        final next = (distance + dashWidth).clamp(0.0, metric.length);
        canvas.drawPath(metric.extractPath(distance, next), paint);
        distance += dashWidth + dashSpace;
      }
    }
  }

  @override
  bool shouldRepaint(covariant _DashedRRectPainter oldDelegate) =>
      oldDelegate.color != color ||
      oldDelegate.radius != radius ||
      oldDelegate.strokeWidth != strokeWidth;
}

/// Modal entrance animation matching HTML `modalPop` (240ms cubic-bezier(0.16,1,0.3,1)).
class PartnerStitchModalPop extends StatefulWidget {
  final Widget child;

  const PartnerStitchModalPop({super.key, required this.child});

  @override
  State<PartnerStitchModalPop> createState() => _PartnerStitchModalPopState();
}

class _PartnerStitchModalPopState extends State<PartnerStitchModalPop>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;
  late final Animation<double> _curved;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 240),
    );
    _curved = CurvedAnimation(
      parent: _ctrl,
      curve: const Cubic(0.16, 1.0, 0.3, 1.0),
    );
    if (stitchIsTestBinding) {
      _ctrl.value = 1.0;
    } else {
      _ctrl.forward();
    }
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (stitchIsTestBinding ||
        (MediaQuery.maybeDisableAnimationsOf(context) ?? false)) {
      return widget.child;
    }
    return AnimatedBuilder(
      animation: _curved,
      builder: (_, child) {
        final v = _curved.value;
        return Opacity(
          opacity: v.clamp(0.0, 1.0),
          child: Transform.translate(
            offset: Offset(0, 8 * (1 - v)),
            child: Transform.scale(
              scale: 0.95 + 0.05 * v,
              child: child,
            ),
          ),
        );
      },
      child: widget.child,
    );
  }
}

/// Standard bottom action bar shared across Partner onboarding screens.
class OnboardingBottomBar extends StatelessWidget {
  final Widget child;
  const OnboardingBottomBar({super.key, required this.child});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: EdgeInsets.fromLTRB(
        18,
        12,
        18,
        MediaQuery.of(context).padding.bottom + 14,
      ),
      decoration: const BoxDecoration(
        color: OnboardingPalette.card,
        border: Border(
          top: BorderSide(color: OnboardingPalette.border, width: 1),
        ),
      ),
      child: SizedBox(
        width: double.infinity,
        height: 54,
        child: child,
      ),
    );
  }
}
