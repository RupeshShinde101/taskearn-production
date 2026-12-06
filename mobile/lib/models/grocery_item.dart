import 'dart:convert';
import 'package:flutter/material.dart';

/// Unit measurement type for grocery items.
enum GroceryUnitType {
  weight, // Measured in g / kg (onion, potato, tomato, atta, rice, dals, sugar, salt, etc.)
  liquid, // Measured in ml / L (milk, curd, cooking oil, ghee, shampoo)
  count,  // Measured in quantity / packs / pieces (bread, eggs, maggi, biscuits, chips, soap)
}

/// Predefined grocery item in the market catalog.
class GroceryCatalogItem {
  final String id;
  final String name;
  final String category;
  final String imageUrl;
  final String emoji;
  final Color bgColor;
  final List<String> popularBrands;
  final GroceryUnitType unitType;
  final List<String> prefilledPackages;

  const GroceryCatalogItem({
    required this.id,
    required this.name,
    required this.category,
    required this.imageUrl,
    required this.emoji,
    required this.bgColor,
    this.popularBrands = const [],
    this.unitType = GroceryUnitType.weight,
    this.prefilledPackages = const [],
  });

  List<String> get effectivePackages {
    if (prefilledPackages.isNotEmpty) return prefilledPackages;
    switch (unitType) {
      case GroceryUnitType.weight:
        return const ['250g', '500g', '1kg', '2kg', '5kg'];
      case GroceryUnitType.liquid:
        return const ['250ml', '500ml', '1L', '2L'];
      case GroceryUnitType.count:
        return const ['1 Pack', '2 Packs', '3 Packs', '5 Packs'];
    }
  }
}

/// An item selected and customized by the task poster.
class SelectedGroceryItem {
  final String id;
  final String name;
  final String category;
  final String imageUrl;
  final String emoji;
  String package;
  String qty;
  String kg;
  String gram;
  String litr;
  String rupee;
  String brand;

  SelectedGroceryItem({
    required this.id,
    required this.name,
    required this.category,
    required this.imageUrl,
    required this.emoji,
    this.package = '',
    this.qty = '',
    this.kg = '',
    this.gram = '',
    this.litr = '',
    this.rupee = '',
    this.brand = '',
  });

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'category': category,
    'image_url': imageUrl,
    'emoji': emoji,
    if (package.trim().isNotEmpty) 'package': package.trim(),
    if (qty.trim().isNotEmpty) 'qty': qty.trim(),
    if (kg.trim().isNotEmpty) 'kg': kg.trim(),
    if (gram.trim().isNotEmpty) 'gram': gram.trim(),
    if (litr.trim().isNotEmpty) 'litr': litr.trim(),
    if (rupee.trim().isNotEmpty) 'rupee': rupee.trim(),
    if (brand.trim().isNotEmpty) 'brand': brand.trim(),
  };

  /// Compact JSON for embedding inside task description without external photo URLs
  /// (prevents long numeric Unsplash photo IDs from triggering anti-phone filters).
  Map<String, dynamic> toCompactJson() => {
    'id': id,
    'name': name,
    'category': category,
    'emoji': emoji,
    if (package.trim().isNotEmpty) 'package': package.trim(),
    if (qty.trim().isNotEmpty) 'qty': qty.trim(),
    if (kg.trim().isNotEmpty) 'kg': kg.trim(),
    if (gram.trim().isNotEmpty) 'gram': gram.trim(),
    if (litr.trim().isNotEmpty) 'litr': litr.trim(),
    if (rupee.trim().isNotEmpty) 'rupee': rupee.trim(),
    if (brand.trim().isNotEmpty) 'brand': brand.trim(),
  };

  factory SelectedGroceryItem.fromJson(Map<String, dynamic> json) {
    final id = json['id']?.toString() ?? '';
    final name = GroceryCatalog.unescapeHtml(json['name']?.toString() ?? '');
    String resolvedImg = (json['image_url'] ?? json['imageUrl'])?.toString() ?? '';
    if (resolvedImg.isEmpty && (id.isNotEmpty || name.isNotEmpty)) {
      for (final c in [...GroceryCatalog.allItems, ...ShoppingCatalog.allItems]) {
        if ((id.isNotEmpty && c.id == id) ||
            (name.isNotEmpty && c.name.toLowerCase() == name.toLowerCase())) {
          resolvedImg = c.imageUrl;
          break;
        }
      }
    }
    return SelectedGroceryItem(
      id: id,
      name: name,
      category: GroceryCatalog.unescapeHtml(json['category']?.toString() ?? 'Groceries'),
      imageUrl: resolvedImg,
      emoji: json['emoji']?.toString() ?? '🛒',
      package: json['package']?.toString() ?? '',
      qty: json['qty']?.toString() ?? '',
      kg: json['kg']?.toString() ?? '',
      gram: json['gram']?.toString() ?? '',
      litr: json['litr']?.toString() ?? '',
      rupee: json['rupee']?.toString() ?? '',
      brand: json['brand']?.toString() ?? '',
    );
  }

  SelectedGroceryItem copyWith({
    String? package,
    String? qty,
    String? kg,
    String? gram,
    String? litr,
    String? rupee,
    String? brand,
  }) {
    return SelectedGroceryItem(
      id: id,
      name: name,
      category: category,
      imageUrl: imageUrl,
      emoji: emoji,
      package: package ?? this.package,
      qty: qty ?? this.qty,
      kg: kg ?? this.kg,
      gram: gram ?? this.gram,
      litr: litr ?? this.litr,
      rupee: rupee ?? this.rupee,
      brand: brand ?? this.brand,
    );
  }

  /// Estimated weight in kilograms (kg) for vehicle weight capacity calculation.
  double get estimatedWeightKg {
    // 1. Explicit kg
    if (kg.trim().isNotEmpty) {
      final val = double.tryParse(kg.trim());
      if (val != null && val > 0) return val;
    }
    // 2. Explicit gram
    if (gram.trim().isNotEmpty) {
      final val = double.tryParse(gram.trim());
      if (val != null && val > 0) return val / 1000.0;
    }
    // 3. Explicit litre (1L approx 1kg for milk, water, oil)
    if (litr.trim().isNotEmpty) {
      final val = double.tryParse(litr.trim());
      if (val != null && val > 0) return val;
    }
    // 4. Parse from package text (e.g. "250g", "500g", "1kg", "2kg", "5kg", "10kg", "250ml", "1L", "5L")
    final pkg = package.toLowerCase().trim();
    if (pkg.isNotEmpty) {
      final kgMatch = RegExp(r'(\d+(?:\.\d+)?)\s*kg').firstMatch(pkg);
      if (kgMatch != null) {
        return double.tryParse(kgMatch.group(1)!) ?? 1.0;
      }
      final gMatch = RegExp(r'(\d+(?:\.\d+)?)\s*g\b').firstMatch(pkg);
      if (gMatch != null) {
        return (double.tryParse(gMatch.group(1)!) ?? 500.0) / 1000.0;
      }
      final lMatch = RegExp(r'(\d+(?:\.\d+)?)\s*l\b').firstMatch(pkg);
      if (lMatch != null) {
        return double.tryParse(lMatch.group(1)!) ?? 1.0;
      }
      final mlMatch = RegExp(r'(\d+(?:\.\d+)?)\s*ml\b').firstMatch(pkg);
      if (mlMatch != null) {
        return (double.tryParse(mlMatch.group(1)!) ?? 500.0) / 1000.0;
      }
    }
    // 5. Quantity count items
    final count = int.tryParse(qty.trim()) ?? 1;
    if (id == 'bread') return count * 0.4;
    if (id == 'eggs') {
      if (package.contains('30')) return 1.8;
      if (package.contains('12')) return 0.7;
      return 0.35 * count;
    }
    if (id == 'banana') {
      if (package.contains('2 Dozen')) return 3.0;
      if (package.contains('1 Dozen') || package.contains('12')) return 1.5;
      return 0.75;
    }
    if (package.contains('bunch') || package.contains('gaddi')) {
      return count * 0.25; // 250g per bunch
    }
    return (count * 0.3).clamp(0.1, 20.0); // 300g per item fallback
  }

  /// Compact one-line summary for badges and card previews.
  String get requirementSummary {
    final parts = <String>[];
    if (package.trim().isNotEmpty) {
      parts.add(package.trim());
    } else {
      if (qty.trim().isNotEmpty) parts.add('${qty.trim()} Qty');
      if (kg.trim().isNotEmpty) parts.add('${kg.trim()} kg');
      if (gram.trim().isNotEmpty) parts.add('${gram.trim()} g');
      if (litr.trim().isNotEmpty) parts.add('${litr.trim()} L');
    }
    if (brand.trim().isNotEmpty) parts.add(brand.trim());
    if (rupee.trim().isNotEmpty) parts.add('₹${rupee.trim()}');
    if (parts.isEmpty) return 'Standard Pack';
    return parts.join(' · ');
  }

  /// Formatted string for task description bullet points.
  String get descriptionLine {
    final parts = <String>[];
    if (package.trim().isNotEmpty) {
      parts.add(package.trim());
    } else {
      if (qty.trim().isNotEmpty) parts.add('Qty: ${qty.trim()}');
      if (kg.trim().isNotEmpty) parts.add('${kg.trim()} kg');
      if (gram.trim().isNotEmpty) parts.add('${gram.trim()} g');
      if (litr.trim().isNotEmpty) parts.add('${litr.trim()} L');
    }
    if (brand.trim().isNotEmpty) parts.add('Brand: ${brand.trim()}');
    if (rupee.trim().isNotEmpty) parts.add('Est: ₹${rupee.trim()}');
    final details = parts.isNotEmpty ? ' (${parts.join(', ')})' : '';
    return '• $name$details';
  }

  String get formattedDescription => descriptionLine.replaceFirst('• ', '');
}

/// Comprehensive catalog of market grocery items organized by department.
class GroceryCatalog {
  static const double maxTwoWheelerWeightKg = 20.0;

  static const List<String> categories = [
    'All',
    'Vegetables & Fruits',
    'Dairy & Breakfast',
    'Staples & Dals',
    'Oils & Masalas',
    'Snacks & Beverages',
    'Cleaning & Household',
  ];

  static double calculateTotalWeightKg(Iterable<SelectedGroceryItem> items) {
    return items.fold<double>(0.0, (sum, item) => sum + item.estimatedWeightKg);
  }

  static const List<GroceryCatalogItem> allItems = [
    // ── Fresh Vegetables & Fruits ──────────────────────────────────────────
    GroceryCatalogItem(
      id: 'methi',
      name: 'Fresh Methi (Fenugreek Leaves)',
      category: 'Vegetables & Fruits',
      emoji: '🌿',
      bgColor: Color(0xFFECFDF5),
      imageUrl: 'https://images.unsplash.com/photo-1576045057995-568f588f82fb?auto=format&fit=crop&w=300&q=80',
      popularBrands: ['Fresh Farm', 'Local Mandi'],
      unitType: GroceryUnitType.weight,
      prefilledPackages: ['1 Bunch (Gaddi)', '2 Bunches', '250g', '500g', '1kg'],
    ),
    GroceryCatalogItem(
      id: 'palak',
      name: 'Fresh Palak (Spinach)',
      category: 'Vegetables & Fruits',
      emoji: '🍃',
      bgColor: Color(0xFFF0FDF4),
      imageUrl: 'https://images.unsplash.com/photo-1576045057995-568f588f82fb?auto=format&fit=crop&w=300&q=80',
      popularBrands: ['Fresh Farm', 'Organic Local'],
      unitType: GroceryUnitType.weight,
      prefilledPackages: ['1 Bunch (Gaddi)', '2 Bunches', '250g', '500g', '1kg'],
    ),
    GroceryCatalogItem(
      id: 'coriander',
      name: 'Coriander / Kothimbir (Dhaniya)',
      category: 'Vegetables & Fruits',
      emoji: '🌿',
      bgColor: Color(0xFFECFDF5),
      imageUrl: 'https://images.unsplash.com/photo-1508747703725-719777637510?auto=format&fit=crop&w=300&q=80',
      popularBrands: ['Fresh Mandi', 'Local Market'],
      unitType: GroceryUnitType.weight,
      prefilledPackages: ['1 Bunch', '2 Bunches', '100g', '250g'],
    ),
    GroceryCatalogItem(
      id: 'mint',
      name: 'Mint Leaves (Pudina)',
      category: 'Vegetables & Fruits',
      emoji: '🌿',
      bgColor: Color(0xFFF0FDF4),
      imageUrl: 'https://images.unsplash.com/photo-1628556270448-4d4e4148e1b1?auto=format&fit=crop&w=300&q=80',
      popularBrands: ['Fresh Mandi'],
      unitType: GroceryUnitType.weight,
      prefilledPackages: ['1 Bunch', '100g', '250g'],
    ),
    GroceryCatalogItem(
      id: 'potato',
      name: 'Potato (Aloo)',
      category: 'Vegetables & Fruits',
      emoji: '🥔',
      bgColor: Color(0xFFFEF3C7),
      imageUrl: 'https://images.unsplash.com/photo-1518977676601-b53f82aba655?auto=format&fit=crop&w=300&q=80',
      popularBrands: ['Fresh Local', 'Jyoti Aloo'],
      unitType: GroceryUnitType.weight,
      prefilledPackages: ['500g', '1kg', '2kg', '5kg'],
    ),
    GroceryCatalogItem(
      id: 'onion',
      name: 'Onion (Pyaz)',
      category: 'Vegetables & Fruits',
      emoji: '🧅',
      bgColor: Color(0xFFFCE7F3),
      imageUrl: 'https://images.unsplash.com/photo-1618512496248-a07fe83aa8cb?auto=format&fit=crop&w=300&q=80',
      popularBrands: ['Fresh Nashik', 'Fresh Local'],
      unitType: GroceryUnitType.weight,
      prefilledPackages: ['250g', '500g', '1kg', '2kg', '5kg'],
    ),
    GroceryCatalogItem(
      id: 'tomato',
      name: 'Tomato (Tamatar)',
      category: 'Vegetables & Fruits',
      emoji: '🍅',
      bgColor: Color(0xFFFEE2E2),
      imageUrl: 'https://images.unsplash.com/photo-1592924357228-91a4daadcfea?auto=format&fit=crop&w=300&q=80',
      popularBrands: ['Fresh Local', 'Hybrid / Country'],
      unitType: GroceryUnitType.weight,
      prefilledPackages: ['250g', '500g', '1kg', '2kg'],
    ),
    GroceryCatalogItem(
      id: 'green_chillies',
      name: 'Green Chillies (Hari Mirch)',
      category: 'Vegetables & Fruits',
      emoji: '🌶️',
      bgColor: Color(0xFFECFDF5),
      imageUrl: 'https://images.unsplash.com/photo-1588252303782-cb80119abd6d?auto=format&fit=crop&w=300&q=80',
      popularBrands: ['Fresh Local'],
      unitType: GroceryUnitType.weight,
      prefilledPackages: ['100g', '250g', '500g'],
    ),
    GroceryCatalogItem(
      id: 'lemon',
      name: 'Fresh Lemons (Nimbu)',
      category: 'Vegetables & Fruits',
      emoji: '🍋',
      bgColor: Color(0xFFFEF9C3),
      imageUrl: 'https://images.unsplash.com/photo-1534939561126-855b8675edd7?auto=format&fit=crop&w=300&q=80',
      popularBrands: ['Fresh Local'],
      unitType: GroceryUnitType.count,
      prefilledPackages: ['4 Pcs', '6 Pcs', '12 Pcs', '250g'],
    ),
    GroceryCatalogItem(
      id: 'ginger',
      name: 'Fresh Ginger (Adrak)',
      category: 'Vegetables & Fruits',
      emoji: '🫚',
      bgColor: Color(0xFFFEF3C7),
      imageUrl: 'https://images.unsplash.com/photo-1615485290382-441e4d049cb5?auto=format&fit=crop&w=300&q=80',
      popularBrands: ['Fresh Local'],
      unitType: GroceryUnitType.weight,
      prefilledPackages: ['100g', '250g', '500g'],
    ),
    GroceryCatalogItem(
      id: 'garlic',
      name: 'Garlic (Lehsun)',
      category: 'Vegetables & Fruits',
      emoji: '🧄',
      bgColor: Color(0xFFF8FAFC),
      imageUrl: 'https://images.unsplash.com/photo-1540148426945-6cf22a6b2383?auto=format&fit=crop&w=300&q=80',
      popularBrands: ['Fresh Local', 'Desi Garlic'],
      unitType: GroceryUnitType.weight,
      prefilledPackages: ['100g', '250g', '500g'],
    ),
    GroceryCatalogItem(
      id: 'bhindi',
      name: 'Ladyfinger / Bhindi (Okra)',
      category: 'Vegetables & Fruits',
      emoji: '🥒',
      bgColor: Color(0xFFECFDF5),
      imageUrl: 'https://images.unsplash.com/photo-1625944525533-473f1a3d54e7?auto=format&fit=crop&w=300&q=80',
      popularBrands: ['Fresh Mandi'],
      unitType: GroceryUnitType.weight,
      prefilledPackages: ['250g', '500g', '1kg'],
    ),
    GroceryCatalogItem(
      id: 'capsicum',
      name: 'Capsicum (Shimla Mirch)',
      category: 'Vegetables & Fruits',
      emoji: '🫑',
      bgColor: Color(0xFFDCFCE7),
      imageUrl: 'https://images.unsplash.com/photo-1563565375-f3fdfdbefa83?auto=format&fit=crop&w=300&q=80',
      popularBrands: ['Fresh Green'],
      unitType: GroceryUnitType.weight,
      prefilledPackages: ['250g', '500g', '1kg'],
    ),
    GroceryCatalogItem(
      id: 'cauliflower',
      name: 'Cauliflower (Phool Gobi)',
      category: 'Vegetables & Fruits',
      emoji: '🥦',
      bgColor: Color(0xFFF1F5F9),
      imageUrl: 'https://images.unsplash.com/photo-1568584711075-3d021a7c3ca3?auto=format&fit=crop&w=300&q=80',
      popularBrands: ['Fresh Farm'],
      unitType: GroceryUnitType.weight,
      prefilledPackages: ['1 Pc (~500g)', '2 Pcs', '1kg'],
    ),
    GroceryCatalogItem(
      id: 'cabbage',
      name: 'Cabbage (Patta Gobi)',
      category: 'Vegetables & Fruits',
      emoji: '🥬',
      bgColor: Color(0xFFECFDF5),
      imageUrl: 'https://images.unsplash.com/photo-1550989460-0adf9ea622e2?auto=format&fit=crop&w=300&q=80',
      popularBrands: ['Fresh Farm'],
      unitType: GroceryUnitType.weight,
      prefilledPackages: ['1 Pc (~500g)', '1kg'],
    ),
    GroceryCatalogItem(
      id: 'carrot',
      name: 'Carrot (Gajar)',
      category: 'Vegetables & Fruits',
      emoji: '🥕',
      bgColor: Color(0xFFFFF7ED),
      imageUrl: 'https://images.unsplash.com/photo-1598170845058-32b9d6a5c317?auto=format&fit=crop&w=300&q=80',
      popularBrands: ['Red Delhi', 'Orange Local'],
      unitType: GroceryUnitType.weight,
      prefilledPackages: ['250g', '500g', '1kg'],
    ),
    GroceryCatalogItem(
      id: 'cucumber',
      name: 'Cucumber (Kheera / Kakdi)',
      category: 'Vegetables & Fruits',
      emoji: '🥒',
      bgColor: Color(0xFFF0FDF4),
      imageUrl: 'https://images.unsplash.com/photo-1604977042946-1eecc30f269e?auto=format&fit=crop&w=300&q=80',
      popularBrands: ['Fresh Local'],
      unitType: GroceryUnitType.weight,
      prefilledPackages: ['500g', '1kg'],
    ),
    GroceryCatalogItem(
      id: 'green_peas',
      name: 'Fresh Green Peas (Matar)',
      category: 'Vegetables & Fruits',
      emoji: '🫛',
      bgColor: Color(0xFFDCFCE7),
      imageUrl: 'https://images.unsplash.com/photo-1587735243615-c03f25aaff15?auto=format&fit=crop&w=300&q=80',
      popularBrands: ['Fresh Local', 'Safal Frozen'],
      unitType: GroceryUnitType.weight,
      prefilledPackages: ['250g', '500g', '1kg'],
    ),
    GroceryCatalogItem(
      id: 'lauki',
      name: 'Bottle Gourd (Lauki / Doodhi)',
      category: 'Vegetables & Fruits',
      emoji: '🥒',
      bgColor: Color(0xFFF0FDF4),
      imageUrl: 'https://images.unsplash.com/photo-1604977042946-1eecc30f269e?auto=format&fit=crop&w=300&q=80',
      popularBrands: ['Fresh Mandi'],
      unitType: GroceryUnitType.weight,
      prefilledPackages: ['1 Pc (~500g)', '1kg'],
    ),
    GroceryCatalogItem(
      id: 'karela',
      name: 'Bitter Gourd (Karela)',
      category: 'Vegetables & Fruits',
      emoji: '🥒',
      bgColor: Color(0xFFECFDF5),
      imageUrl: 'https://images.unsplash.com/photo-1625944525533-473f1a3d54e7?auto=format&fit=crop&w=300&q=80',
      popularBrands: ['Fresh Local'],
      unitType: GroceryUnitType.weight,
      prefilledPackages: ['250g', '500g', '1kg'],
    ),
    GroceryCatalogItem(
      id: 'baingan',
      name: 'Brinjal / Baingan (Eggplant)',
      category: 'Vegetables & Fruits',
      emoji: '🍆',
      bgColor: Color(0xFFF5F3FF),
      imageUrl: 'https://images.unsplash.com/photo-1528825871115-3581a5387919?auto=format&fit=crop&w=300&q=80',
      popularBrands: ['Bharta Baingan', 'Small Round'],
      unitType: GroceryUnitType.weight,
      prefilledPackages: ['250g', '500g', '1kg'],
    ),
    GroceryCatalogItem(
      id: 'beetroot',
      name: 'Beetroot (Chukandar)',
      category: 'Vegetables & Fruits',
      emoji: '🍠',
      bgColor: Color(0xFFFDF2F8),
      imageUrl: 'https://images.unsplash.com/photo-1598170845058-32b9d6a5c317?auto=format&fit=crop&w=300&q=80',
      popularBrands: ['Fresh Local'],
      unitType: GroceryUnitType.weight,
      prefilledPackages: ['250g', '500g', '1kg'],
    ),
    GroceryCatalogItem(
      id: 'apple',
      name: 'Fresh Apples (Seb)',
      category: 'Vegetables & Fruits',
      emoji: '🍎',
      bgColor: Color(0xFFFEE2E2),
      imageUrl: 'https://images.unsplash.com/photo-1560806887-1e4cd0b6cbd6?auto=format&fit=crop&w=300&q=80',
      popularBrands: ['Shimla', 'Kinnaur', 'Washington'],
      unitType: GroceryUnitType.weight,
      prefilledPackages: ['500g', '1kg', '2kg'],
    ),
    GroceryCatalogItem(
      id: 'banana',
      name: 'Bananas (Kela)',
      category: 'Vegetables & Fruits',
      emoji: '🍌',
      bgColor: Color(0xFFFEF9C3),
      imageUrl: 'https://images.unsplash.com/photo-1571771894821-ce9b6c11b08e?auto=format&fit=crop&w=300&q=80',
      popularBrands: ['Robusta', 'Yellaki'],
      unitType: GroceryUnitType.count,
      prefilledPackages: ['6 Pcs', '12 Pcs (1 Dozen)', '2 Dozen'],
    ),
    GroceryCatalogItem(
      id: 'orange',
      name: 'Fresh Oranges / Santra',
      category: 'Vegetables & Fruits',
      emoji: '🍊',
      bgColor: Color(0xFFFFF7ED),
      imageUrl: 'https://images.unsplash.com/photo-1611080626919-7cf5a9dbab5b?auto=format&fit=crop&w=300&q=80',
      popularBrands: ['Nagpur', 'Kinnow'],
      unitType: GroceryUnitType.weight,
      prefilledPackages: ['500g', '1kg', '2kg'],
    ),
    GroceryCatalogItem(
      id: 'pomegranate',
      name: 'Pomegranate (Anar)',
      category: 'Vegetables & Fruits',
      emoji: '🍇',
      bgColor: Color(0xFFFEE2E2),
      imageUrl: 'https://images.unsplash.com/photo-1615485290382-441e4d049cb5?auto=format&fit=crop&w=300&q=80',
      popularBrands: ['Bhagwa A Grade'],
      unitType: GroceryUnitType.weight,
      prefilledPackages: ['500g', '1kg'],
    ),

    // ── Dairy & Breakfast ──────────────────────────────────────────────────
    GroceryCatalogItem(
      id: 'milk',
      name: 'Fresh Milk',
      category: 'Dairy & Breakfast',
      emoji: '🥛',
      bgColor: Color(0xFFEFF6FF),
      imageUrl: 'https://images.unsplash.com/photo-1550583724-b2692b85b150?auto=format&fit=crop&w=300&q=80',
      popularBrands: ['Amul', 'Mother Dairy', 'Nandini', 'Govind'],
      unitType: GroceryUnitType.liquid,
      prefilledPackages: ['250ml', '500ml', '1L', '2L'],
    ),
    GroceryCatalogItem(
      id: 'curd',
      name: 'Curd / Dahi',
      category: 'Dairy & Breakfast',
      emoji: '🥣',
      bgColor: Color(0xFFF0FDF4),
      imageUrl: 'https://images.unsplash.com/photo-1571212515416-fef01fc43637?auto=format&fit=crop&w=300&q=80',
      popularBrands: ['Amul', 'Mother Dairy', 'Gowardhan'],
      unitType: GroceryUnitType.liquid,
      prefilledPackages: ['200g', '400g', '500g', '1kg'],
    ),
    GroceryCatalogItem(
      id: 'paneer',
      name: 'Fresh Paneer',
      category: 'Dairy & Breakfast',
      emoji: '🧀',
      bgColor: Color(0xFFFFFBEB),
      imageUrl: 'https://images.unsplash.com/photo-1631452180519-c014fe946bc7?auto=format&fit=crop&w=300&q=80',
      popularBrands: ['Amul', 'Mother Dairy', 'Local Dairy'],
      unitType: GroceryUnitType.weight,
      prefilledPackages: ['200g', '500g', '1kg'],
    ),
    GroceryCatalogItem(
      id: 'butter',
      name: 'Butter',
      category: 'Dairy & Breakfast',
      emoji: '🧈',
      bgColor: Color(0xFFFEF3C7),
      imageUrl: 'https://images.unsplash.com/photo-1589985270826-4b7bb135bc9d?auto=format&fit=crop&w=300&q=80',
      popularBrands: ['Amul', 'Nutralite', 'Mother Dairy'],
      unitType: GroceryUnitType.count,
      prefilledPackages: ['100g Pack', '500g Pack'],
    ),
    GroceryCatalogItem(
      id: 'cheese',
      name: 'Cheese Slices / Block',
      category: 'Dairy & Breakfast',
      emoji: '🧀',
      bgColor: Color(0xFFFFF7ED),
      imageUrl: 'https://images.unsplash.com/photo-1486297678162-eb2a19b0a32d?auto=format&fit=crop&w=300&q=80',
      popularBrands: ['Amul', 'Britannia', 'Go Cheese'],
      unitType: GroceryUnitType.count,
      prefilledPackages: ['10 Slices', '200g Block', '400g Block'],
    ),
    GroceryCatalogItem(
      id: 'bread',
      name: 'Fresh Bread',
      category: 'Dairy & Breakfast',
      emoji: '🍞',
      bgColor: Color(0xFFFDF4FF),
      imageUrl: 'https://images.unsplash.com/photo-1509440159596-0249088772ff?auto=format&fit=crop&w=300&q=80',
      popularBrands: ['Britannia', 'Modern', 'Harvest Gold'],
      unitType: GroceryUnitType.count,
      prefilledPackages: ['1 Pack', '2 Packs', 'Brown Bread'],
    ),
    GroceryCatalogItem(
      id: 'eggs',
      name: 'Eggs (Tray / Pack)',
      category: 'Dairy & Breakfast',
      emoji: '🥚',
      bgColor: Color(0xFFFFFBEB),
      imageUrl: 'https://images.unsplash.com/photo-1506976785307-8732e854ad03?auto=format&fit=crop&w=300&q=80',
      popularBrands: ['Fresh Farm', 'Eggoz', 'Suguna'],
      unitType: GroceryUnitType.count,
      prefilledPackages: ['6 Eggs', '12 Eggs', '30 Tray'],
    ),

    // ── Staples & Dals ─────────────────────────────────────────────────────
    GroceryCatalogItem(
      id: 'atta',
      name: 'Atta / Wheat Flour',
      category: 'Staples & Dals',
      emoji: '🌾',
      bgColor: Color(0xFFFEF2F2),
      imageUrl: 'https://images.unsplash.com/photo-1574323347407-f5e1ad6d020b?auto=format&fit=crop&w=300&q=80',
      popularBrands: ['Aashirvaad', 'Fortune', 'Patanjali', 'Chakki Fresh'],
      unitType: GroceryUnitType.weight,
      prefilledPackages: ['1kg', '5kg', '10kg'],
    ),
    GroceryCatalogItem(
      id: 'rice',
      name: 'Rice (Basmati / Kolam)',
      category: 'Staples & Dals',
      emoji: '🍚',
      bgColor: Color(0xFFF8FAFC),
      imageUrl: 'https://images.unsplash.com/photo-1586201375761-83865001e31c?auto=format&fit=crop&w=300&q=80',
      popularBrands: ['India Gate', 'Daawat', 'Fortune', 'Wada Kolam'],
      unitType: GroceryUnitType.weight,
      prefilledPackages: ['1kg', '5kg', '10kg'],
    ),
    GroceryCatalogItem(
      id: 'toor_dal',
      name: 'Toor / Arhar Dal',
      category: 'Staples & Dals',
      emoji: '🥣',
      bgColor: Color(0xFFFEF9C3),
      imageUrl: 'https://images.unsplash.com/photo-1546833999-b9f581a1996d?auto=format&fit=crop&w=300&q=80',
      popularBrands: ['Tata Sampann', 'Fortune', 'Catch'],
      unitType: GroceryUnitType.weight,
      prefilledPackages: ['500g', '1kg', '2kg'],
    ),
    GroceryCatalogItem(
      id: 'moong_dal',
      name: 'Moong Dal (Yellow / Green)',
      category: 'Staples & Dals',
      emoji: '🥣',
      bgColor: Color(0xFFECFDF5),
      imageUrl: 'https://images.unsplash.com/photo-1546833999-b9f581a1996d?auto=format&fit=crop&w=300&q=80',
      popularBrands: ['Tata Sampann', 'Fortune', 'Organic Tattva'],
      unitType: GroceryUnitType.weight,
      prefilledPackages: ['500g', '1kg', '2kg'],
    ),
    GroceryCatalogItem(
      id: 'chana_dal',
      name: 'Chana Dal',
      category: 'Staples & Dals',
      emoji: '🧆',
      bgColor: Color(0xFFFFFBEB),
      imageUrl: 'https://images.unsplash.com/photo-1589301760014-d929f3979dbc?auto=format&fit=crop&w=300&q=80',
      popularBrands: ['Tata Sampann', 'Rajdhani', 'Fortune'],
      unitType: GroceryUnitType.weight,
      prefilledPackages: ['500g', '1kg', '2kg'],
    ),
    GroceryCatalogItem(
      id: 'urad_dal',
      name: 'Urad Dal (Split / White)',
      category: 'Staples & Dals',
      emoji: '🥣',
      bgColor: Color(0xFFF1F5F9),
      imageUrl: 'https://images.unsplash.com/photo-1546833999-b9f581a1996d?auto=format&fit=crop&w=300&q=80',
      popularBrands: ['Tata Sampann', 'Fortune'],
      unitType: GroceryUnitType.weight,
      prefilledPackages: ['500g', '1kg', '2kg'],
    ),
    GroceryCatalogItem(
      id: 'masoor_dal',
      name: 'Masoor Dal (Red Lentils)',
      category: 'Staples & Dals',
      emoji: '🥣',
      bgColor: Color(0xFFFFF1F2),
      imageUrl: 'https://images.unsplash.com/photo-1546833999-b9f581a1996d?auto=format&fit=crop&w=300&q=80',
      popularBrands: ['Tata Sampann', 'Fortune'],
      unitType: GroceryUnitType.weight,
      prefilledPackages: ['500g', '1kg', '2kg'],
    ),
    GroceryCatalogItem(
      id: 'besan',
      name: 'Besan / Gram Flour',
      category: 'Staples & Dals',
      emoji: '🌾',
      bgColor: Color(0xFFFEF3C7),
      imageUrl: 'https://images.unsplash.com/photo-1589301760014-d929f3979dbc?auto=format&fit=crop&w=300&q=80',
      popularBrands: ['Tata Sampann', 'Rajdhani', 'Fortune'],
      unitType: GroceryUnitType.weight,
      prefilledPackages: ['500g', '1kg', '2kg'],
    ),
    GroceryCatalogItem(
      id: 'maida',
      name: 'Maida / All Purpose Flour',
      category: 'Staples & Dals',
      emoji: '🌾',
      bgColor: Color(0xFFF8FAFC),
      imageUrl: 'https://images.unsplash.com/photo-1509440159596-0249088772ff?auto=format&fit=crop&w=300&q=80',
      popularBrands: ['Rajdhani', 'Fortune'],
      unitType: GroceryUnitType.weight,
      prefilledPackages: ['500g', '1kg'],
    ),
    GroceryCatalogItem(
      id: 'poha',
      name: 'Poha / Flattened Rice',
      category: 'Staples & Dals',
      emoji: '🌾',
      bgColor: Color(0xFFF1F5F9),
      imageUrl: 'https://images.unsplash.com/photo-1601050690597-df0568f70950?auto=format&fit=crop&w=300&q=80',
      popularBrands: ['Tata Sampann', 'MTR', 'Loose Best'],
      unitType: GroceryUnitType.weight,
      prefilledPackages: ['500g', '1kg'],
    ),
    GroceryCatalogItem(
      id: 'sooji',
      name: 'Sooji / Rava',
      category: 'Staples & Dals',
      emoji: '🌾',
      bgColor: Color(0xFFFFF7ED),
      imageUrl: 'https://images.unsplash.com/photo-1509440159596-0249088772ff?auto=format&fit=crop&w=300&q=80',
      popularBrands: ['Tata Sampann', 'Rajdhani', 'Fortune'],
      unitType: GroceryUnitType.weight,
      prefilledPackages: ['500g', '1kg'],
    ),
    GroceryCatalogItem(
      id: 'sugar',
      name: 'Sugar / Cheeni',
      category: 'Staples & Dals',
      emoji: '🍬',
      bgColor: Color(0xFFF8FAFC),
      imageUrl: 'https://images.unsplash.com/photo-1622484216805-4c07ea86d70d?auto=format&fit=crop&w=300&q=80',
      popularBrands: ['Madhur', 'Trust', 'Mawana'],
      unitType: GroceryUnitType.weight,
      prefilledPackages: ['1kg', '2kg', '5kg'],
    ),
    GroceryCatalogItem(
      id: 'salt',
      name: 'Iodized Salt',
      category: 'Staples & Dals',
      emoji: '🧂',
      bgColor: Color(0xFFEFF6FF),
      imageUrl: 'https://images.unsplash.com/photo-1626082927389-6cd097cdc6ec?auto=format&fit=crop&w=300&q=80',
      popularBrands: ['Tata Salt', 'Aashirvaad', 'Patanjali'],
      unitType: GroceryUnitType.weight,
      prefilledPackages: ['1kg Pack', '2kg Pack'],
    ),
    GroceryCatalogItem(
      id: 'jaggery',
      name: 'Jaggery / Gud',
      category: 'Staples & Dals',
      emoji: '🍯',
      bgColor: Color(0xFFFEF3C7),
      imageUrl: 'https://images.unsplash.com/photo-1589301760014-d929f3979dbc?auto=format&fit=crop&w=300&q=80',
      popularBrands: ['Organic Tattva', 'Local Kolhapur'],
      unitType: GroceryUnitType.weight,
      prefilledPackages: ['500g', '1kg'],
    ),

    // ── Oils & Masalas ─────────────────────────────────────────────────────
    GroceryCatalogItem(
      id: 'cooking_oil',
      name: 'Cooking / Sunflower Oil',
      category: 'Oils & Masalas',
      emoji: '🌻',
      bgColor: Color(0xFFFEF3C7),
      imageUrl: 'https://images.unsplash.com/photo-1474979266404-7eaacbcd87c5?auto=format&fit=crop&w=300&q=80',
      popularBrands: ['Fortune', 'Gemini', 'Saffola', 'Dhara'],
      unitType: GroceryUnitType.liquid,
      prefilledPackages: ['500ml', '1L', '2L', '5L Jar'],
    ),
    GroceryCatalogItem(
      id: 'mustard_oil',
      name: 'Mustard Oil (Sarson)',
      category: 'Oils & Masalas',
      emoji: '🛢️',
      bgColor: Color(0xFFFEF08A),
      imageUrl: 'https://images.unsplash.com/photo-1474979266404-7eaacbcd87c5?auto=format&fit=crop&w=300&q=80',
      popularBrands: ['Fortune Kachi Ghani', 'Engine', 'Emami'],
      unitType: GroceryUnitType.liquid,
      prefilledPackages: ['500ml', '1L', '2L'],
    ),
    GroceryCatalogItem(
      id: 'ghee',
      name: 'Pure Desi Ghee',
      category: 'Oils & Masalas',
      emoji: '🧈',
      bgColor: Color(0xFFFFFBEB),
      imageUrl: 'https://images.unsplash.com/photo-1589985270826-4b7bb135bc9d?auto=format&fit=crop&w=300&q=80',
      popularBrands: ['Amul', 'Gowardhan', 'Patanjali', 'Mother Dairy'],
      unitType: GroceryUnitType.liquid,
      prefilledPackages: ['200ml', '500ml', '1L'],
    ),
    GroceryCatalogItem(
      id: 'haldi_powder',
      name: 'Turmeric / Haldi Powder',
      category: 'Oils & Masalas',
      emoji: '🟡',
      bgColor: Color(0xFFFEF9C3),
      imageUrl: 'https://images.unsplash.com/photo-1615485290382-441e4d049cb5?auto=format&fit=crop&w=300&q=80',
      popularBrands: ['Everest', 'MDH', 'Catch', 'Tata Sampann'],
      unitType: GroceryUnitType.weight,
      prefilledPackages: ['100g', '200g', '500g'],
    ),
    GroceryCatalogItem(
      id: 'chilli_powder',
      name: 'Red Chilli / Mirch Powder',
      category: 'Oils & Masalas',
      emoji: '🌶️',
      bgColor: Color(0xFFFEE2E2),
      imageUrl: 'https://images.unsplash.com/photo-1627662236973-4fd8358fa206?auto=format&fit=crop&w=300&q=80',
      popularBrands: ['Everest', 'MDH', 'Catch', 'Tata Sampann'],
      unitType: GroceryUnitType.weight,
      prefilledPackages: ['100g', '200g', '500g'],
    ),
    GroceryCatalogItem(
      id: 'dhaniya_powder',
      name: 'Coriander / Dhaniya Powder',
      category: 'Oils & Masalas',
      emoji: '🌿',
      bgColor: Color(0xFFECFDF5),
      imageUrl: 'https://images.unsplash.com/photo-1596040033229-a9821ebd058d?auto=format&fit=crop&w=300&q=80',
      popularBrands: ['Everest', 'MDH', 'Catch', 'Tata Sampann'],
      unitType: GroceryUnitType.weight,
      prefilledPackages: ['100g', '200g', '500g'],
    ),
    GroceryCatalogItem(
      id: 'garam_masala',
      name: 'Garam Masala',
      category: 'Oils & Masalas',
      emoji: '🥣',
      bgColor: Color(0xFFFFF7ED),
      imageUrl: 'https://images.unsplash.com/photo-1596040033229-a9821ebd058d?auto=format&fit=crop&w=300&q=80',
      popularBrands: ['Everest', 'MDH', 'Catch'],
      unitType: GroceryUnitType.weight,
      prefilledPackages: ['50g', '100g', '200g'],
    ),
    GroceryCatalogItem(
      id: 'jeera',
      name: 'Cumin Seeds (Jeera)',
      category: 'Oils & Masalas',
      emoji: '🧂',
      bgColor: Color(0xFFFEF3C7),
      imageUrl: 'https://images.unsplash.com/photo-1596040033229-a9821ebd058d?auto=format&fit=crop&w=300&q=80',
      popularBrands: ['Catch', 'Tata Sampann', 'MDH'],
      unitType: GroceryUnitType.weight,
      prefilledPackages: ['100g', '200g', '500g'],
    ),
    GroceryCatalogItem(
      id: 'rai',
      name: 'Mustard Seeds (Rai / Sarson)',
      category: 'Oils & Masalas',
      emoji: '🧂',
      bgColor: Color(0xFFF8FAFC),
      imageUrl: 'https://images.unsplash.com/photo-1596040033229-a9821ebd058d?auto=format&fit=crop&w=300&q=80',
      popularBrands: ['Catch', 'Tata Sampann'],
      unitType: GroceryUnitType.weight,
      prefilledPackages: ['100g', '200g'],
    ),

    // ── Snacks & Beverages ─────────────────────────────────────────────────
    GroceryCatalogItem(
      id: 'tea',
      name: 'Tea / Chai Patti',
      category: 'Snacks & Beverages',
      emoji: '☕',
      bgColor: Color(0xFFFEF3C7),
      imageUrl: 'https://images.unsplash.com/photo-1594631252845-29fc4cc8cde9?auto=format&fit=crop&w=300&q=80',
      popularBrands: ['Tata Tea Gold', 'Red Label', 'Wagh Bakri', 'Society'],
      unitType: GroceryUnitType.weight,
      prefilledPackages: ['250g', '500g', '1kg'],
    ),
    GroceryCatalogItem(
      id: 'coffee',
      name: 'Instant Coffee Powder',
      category: 'Snacks & Beverages',
      emoji: '☕',
      bgColor: Color(0xFFFFF7ED),
      imageUrl: 'https://images.unsplash.com/photo-1587734195503-904fca47e0e9?auto=format&fit=crop&w=300&q=80',
      popularBrands: ['Nescafe Classic', 'BRU', 'Continental'],
      unitType: GroceryUnitType.weight,
      prefilledPackages: ['50g Jar', '100g Jar', '200g Jar'],
    ),
    GroceryCatalogItem(
      id: 'maggi',
      name: 'Maggi 2-Min Noodles',
      category: 'Snacks & Beverages',
      emoji: '🍜',
      bgColor: Color(0xFFFEF9C3),
      imageUrl: 'https://images.unsplash.com/photo-1612927601601-6638404737ce?auto=format&fit=crop&w=300&q=80',
      popularBrands: ['Nestle Maggi', 'Yippee', 'Knorr'],
      unitType: GroceryUnitType.count,
      prefilledPackages: ['1 Pack', '4 Pack (Family)', 'Special Masala'],
    ),
    GroceryCatalogItem(
      id: 'biscuits',
      name: 'Biscuits / Cookies',
      category: 'Snacks & Beverages',
      emoji: '🍪',
      bgColor: Color(0xFFFFFBEB),
      imageUrl: 'https://images.unsplash.com/photo-1558961363-fa8fdf82db35?auto=format&fit=crop&w=300&q=80',
      popularBrands: ['Parle-G', 'Britannia Good Day', 'Marie Gold', 'Oreo'],
      unitType: GroceryUnitType.count,
      prefilledPackages: ['1 Pack', '2 Packs', 'Family Pack'],
    ),
    GroceryCatalogItem(
      id: 'chips',
      name: 'Potato Chips & Snacks',
      category: 'Snacks & Beverages',
      emoji: '🥔',
      bgColor: Color(0xFFFEF08A),
      imageUrl: 'https://images.unsplash.com/photo-1566478989037-eec170784d0b?auto=format&fit=crop&w=300&q=80',
      popularBrands: ["Lay's", 'Kurkure', 'Bingo', "Haldiram's"],
      unitType: GroceryUnitType.count,
      prefilledPackages: ['1 Pack', '2 Packs', '3 Packs'],
    ),
    GroceryCatalogItem(
      id: 'ketchup',
      name: 'Tomato Ketchup',
      category: 'Snacks & Beverages',
      emoji: '🍅',
      bgColor: Color(0xFFFEE2E2),
      imageUrl: 'https://images.unsplash.com/photo-1592924357228-91a4daadcfea?auto=format&fit=crop&w=300&q=80',
      popularBrands: ['Kissan', 'Maggi Pichkoo', 'Heinz'],
      unitType: GroceryUnitType.weight,
      prefilledPackages: ['500g Bottle', '1kg Refill'],
    ),

    // ── Cleaning & Household ───────────────────────────────────────────────
    GroceryCatalogItem(
      id: 'soap',
      name: 'Bathing Soap',
      category: 'Cleaning & Household',
      emoji: '🧼',
      bgColor: Color(0xFFEFF6FF),
      imageUrl: 'https://images.unsplash.com/photo-1607006314646-63304c51950e?auto=format&fit=crop&w=300&q=80',
      popularBrands: ['Dettol', 'Dove', 'Lifebuoy', 'Pears', 'Cinthol'],
      unitType: GroceryUnitType.count,
      prefilledPackages: ['1 Bar', '3 Bar Pack', '4+1 Saver Pack'],
    ),
    GroceryCatalogItem(
      id: 'detergent',
      name: 'Detergent Powder / Liquid',
      category: 'Cleaning & Household',
      emoji: '🫧',
      bgColor: Color(0xFFE0F2FE),
      imageUrl: 'https://images.unsplash.com/photo-1583947215259-38e31be8751f?auto=format&fit=crop&w=300&q=80',
      popularBrands: ['Surf Excel', 'Ariel', 'Tide', 'Rin'],
      unitType: GroceryUnitType.weight,
      prefilledPackages: ['500g', '1kg', '2kg', '4kg'],
    ),
    GroceryCatalogItem(
      id: 'dishwash',
      name: 'Dishwash Bar / Gel',
      category: 'Cleaning & Household',
      emoji: '🍽️',
      bgColor: Color(0xFFDCFCE7),
      imageUrl: 'https://images.unsplash.com/photo-1585421514738-01798e348b17?auto=format&fit=crop&w=300&q=80',
      popularBrands: ['Vim', 'Pril', 'Exo'],
      unitType: GroceryUnitType.liquid,
      prefilledPackages: ['250ml', '500ml', '750ml Refill', '1 Bar'],
    ),
    GroceryCatalogItem(
      id: 'toothpaste',
      name: 'Toothpaste',
      category: 'Cleaning & Household',
      emoji: '🪥',
      bgColor: Color(0xFFEFF6FF),
      imageUrl: 'https://images.unsplash.com/photo-1559599101-f09722fb4948?auto=format&fit=crop&w=300&q=80',
      popularBrands: ['Colgate', 'Closeup', 'Dabur Red', 'Sensodyne'],
      unitType: GroceryUnitType.count,
      prefilledPackages: ['100g Tube', '150g Tube', '200g Saver Pack'],
    ),
    GroceryCatalogItem(
      id: 'shampoo',
      name: 'Hair Shampoo',
      category: 'Cleaning & Household',
      emoji: '🧴',
      bgColor: Color(0xFFF3E8FF),
      imageUrl: 'https://images.unsplash.com/photo-1535585209827-a15fcdbc4c2d?auto=format&fit=crop&w=300&q=80',
      popularBrands: ['Clinic Plus', 'Head & Shoulders', 'Dove', 'Pantene'],
      unitType: GroceryUnitType.liquid,
      prefilledPackages: ['180ml Bottle', '340ml Bottle', '650ml Pump'],
    ),
    GroceryCatalogItem(
      id: 'floor_cleaner',
      name: 'Floor Cleaner (Lizol / Surface)',
      category: 'Cleaning & Household',
      emoji: '🪣',
      bgColor: Color(0xFFFEF3C7),
      imageUrl: 'https://images.unsplash.com/photo-1583947215259-38e31be8751f?auto=format&fit=crop&w=300&q=80',
      popularBrands: ['Lizol', 'Dettol', 'Colin'],
      unitType: GroceryUnitType.liquid,
      prefilledPackages: ['500ml', '1L', '2L'],
    ),
    GroceryCatalogItem(
      id: 'toilet_cleaner',
      name: 'Toilet Cleaner (Harpic)',
      category: 'Cleaning & Household',
      emoji: '🚽',
      bgColor: Color(0xFFE0E7FF),
      imageUrl: 'https://images.unsplash.com/photo-1585421514738-01798e348b17?auto=format&fit=crop&w=300&q=80',
      popularBrands: ['Harpic Power Plus', 'Domex'],
      unitType: GroceryUnitType.liquid,
      prefilledPackages: ['500ml', '1L'],
    ),
    GroceryCatalogItem(
      id: 'garbage_bags',
      name: 'Dustbin Garbage Bags',
      category: 'Cleaning & Household',
      emoji: '🗑️',
      bgColor: Color(0xFFF1F5F9),
      imageUrl: 'https://images.unsplash.com/photo-1583947215259-38e31be8751f?auto=format&fit=crop&w=300&q=80',
      popularBrands: ['Shalimar', 'Presto'],
      unitType: GroceryUnitType.count,
      prefilledPackages: ['1 Roll (30 Bags)', '2 Rolls (60 Bags)'],
    ),
  ];

  /// Unescapes HTML entities that the backend's `html_escape()` applies to descriptions/addresses.
  static String unescapeHtml(String s) {
    if (!s.contains('&')) return s;
    var result = s;
    for (var i = 0; i < 3 && result.contains('&'); i++) {
      final decoded = result
          .replaceAll('&quot;', '"')
          .replaceAll('&#34;', '"')
          .replaceAll('&#x27;', "'")
          .replaceAll('&#39;', "'")
          .replaceAll('&apos;', "'")
          .replaceAll('&lt;', '<')
          .replaceAll('&gt;', '>')
          .replaceAll('&nbsp;', ' ')
          .replaceAll('&#38;', '&')
          .replaceAll('&#x26;', '&')
          .replaceAll('&amp;', '&');
      if (decoded == result) break;
      result = decoded;
    }
    return result;
  }

  /// Serializes grocery items into a safe JSON tag for description storage.
  static String encodeGroceryItemsJson(List<SelectedGroceryItem> items) {
    return '[GROCERY_ITEMS]${jsonEncode(items.map((e) => e.toCompactJson()).toList())}[/GROCERY_ITEMS]';
  }

  /// Parses grocery items from JSON or task description fallback.
  static List<SelectedGroceryItem> parseGroceryItems(dynamic raw, [String? description]) {
    final list = <SelectedGroceryItem>[];
    if (raw is List) {
      for (final item in raw) {
        if (item is Map) {
          list.add(SelectedGroceryItem.fromJson(Map<String, dynamic>.from(item)));
        }
      }
      if (list.isNotEmpty) return list;
    }

    // Try parsing encoded JSON block inside description: [GROCERY_ITEMS]...[/GROCERY_ITEMS]
    if (description != null && description.isNotEmpty) {
      final cleanDesc = unescapeHtml(description);
      final match = RegExp(r'\[GROCERY_ITEMS\](.*?)\[/GROCERY_ITEMS\]', dotAll: true, caseSensitive: false).firstMatch(cleanDesc);
      if (match != null) {
        try {
          final decoded = jsonDecode(match.group(1)!.trim());
          if (decoded is List) {
            for (final item in decoded) {
              if (item is Map) {
                list.add(SelectedGroceryItem.fromJson(Map<String, dynamic>.from(item)));
              }
            }
            if (list.isNotEmpty) return list;
          }
        } catch (_) {}
      }

      // Fallback 1: parse indented dash lines ("  - Item Name (details)")
      final descWithoutJson = cleanDesc.replaceAll(
        RegExp(r'\[GROCERY_ITEMS\].*?\[/GROCERY_ITEMS\]', dotAll: true, caseSensitive: false),
        '',
      );
      final dashMatches = RegExp(r'^\s*-\s+([^\n]+)$', multiLine: true).allMatches(descWithoutJson);
      for (final m in dashMatches) {
        final line = m.group(1)?.trim() ?? '';
        if (line.isEmpty) continue;
        final parsed = _parseFormattedLine(line);
        if (parsed != null) list.add(parsed);
      }
      if (list.isNotEmpty) return list;

      // Fallback 2: parse non-metadata bullet points
      const skipPrefixes = [
        'vehicle',
        'store',
        'supermarket',
        'handling',
        'grocery item',
        'selected grocery',
        'materials',
        'pricing',
        'excluded',
        'domain',
        'note',
      ];
      final bulletMatches = RegExp(r'•\s*([^\n]+)').allMatches(descWithoutJson);
      for (final m in bulletMatches) {
        final line = m.group(1)?.trim() ?? '';
        final lower = line.toLowerCase();
        if (line.isEmpty || skipPrefixes.any((p) => lower.startsWith(p))) {
          continue;
        }
        final parsed = _parseFormattedLine(line);
        if (parsed != null) list.add(parsed);
      }
    }
    return list;
  }

  static SelectedGroceryItem? _parseFormattedLine(String line) {
    final trimmed = line.trim();
    if (trimmed.isEmpty) return null;

    // Supports formats like "Fresh Palak (Spinach) (1 Bunch, Qty: 2, 500 g, Brand: X, ₹40)"
    // or "Fresh Palak - 500 g, Qty: 2"
    String rawName = trimmed;
    String details = '';
    final parenMatch = RegExp(r'^(.+?)\s*\(([^()]*?(?:Qty:|kg|g\b|L\b|Brand:|₹|Pack|Bunch|Piece|Bottle|Box)[^()]*)\)\s*$', caseSensitive: false)
        .firstMatch(trimmed);
    if (parenMatch != null) {
      rawName = parenMatch.group(1)?.trim() ?? trimmed;
      details = parenMatch.group(2)?.trim() ?? '';
    } else if (trimmed.contains(' — ')) {
      final parts = trimmed.split(' — ');
      rawName = parts.first.trim();
      details = parts.sublist(1).join(' — ').trim();
    } else if (trimmed.contains(': ')) {
      final parts = trimmed.split(': ');
      rawName = parts.first.trim();
      details = parts.sublist(1).join(': ').trim();
    }

    String pkg = '';
    String qty = '';
    String kg = '';
    String gram = '';
    String litr = '';
    String rupee = '';
    String brand = '';

    final qtyMatch = RegExp(r'Qty:\s*([0-9.]+)', caseSensitive: false).firstMatch(details);
    if (qtyMatch != null) qty = qtyMatch.group(1) ?? '';

    final kgMatch = RegExp(r'([0-9.]+)\s*kg\b', caseSensitive: false).firstMatch(details);
    if (kgMatch != null) kg = kgMatch.group(1) ?? '';

    final gMatch = RegExp(r'([0-9.]+)\s*g(?:ram|rams|m)?\b', caseSensitive: false).firstMatch(details);
    if (gMatch != null) gram = gMatch.group(1) ?? '';

    final lMatch = RegExp(r'([0-9.]+)\s*(?:L|ltr|litr|litre|ml)\b', caseSensitive: false).firstMatch(details);
    if (lMatch != null) litr = lMatch.group(1) ?? '';

    final rupeeMatch = RegExp(r'₹\s*([0-9.]+)', caseSensitive: false).firstMatch(details);
    if (rupeeMatch != null) rupee = rupeeMatch.group(1) ?? '';

    final brandMatch = RegExp(r'Brand:\s*([^,)]+)', caseSensitive: false).firstMatch(details);
    if (brandMatch != null) brand = brandMatch.group(1)?.trim() ?? '';

    String imageUrl = '';
    String category = 'Groceries';
    String emoji = '🛒';
    String id = rawName.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '_');
    for (final c in [...allItems, ...ShoppingCatalog.allItems]) {
      if (c.name.toLowerCase() == rawName.toLowerCase()) {
        id = c.id;
        imageUrl = c.imageUrl;
        category = c.category;
        emoji = c.emoji;
        break;
      }
    }

    return SelectedGroceryItem(
      id: id,
      name: rawName,
      category: category,
      imageUrl: imageUrl,
      emoji: emoji,
      package: pkg,
      qty: qty,
      kg: kg,
      gram: gram,
      litr: litr,
      rupee: rupee,
      brand: brand,
    );
  }
}

/// Comprehensive catalog of non-grocery Shopping items (no dairy, vegetables, kirana, or supermarket staples).
class ShoppingCatalog {
  static const List<String> categories = [
    'All',
    'Clothing & Fashion',
    'Footwear & Bags',
    'Mobile & Electronics',
    'Books & Stationery',
    'Pharmacy & Health',
    'Beauty & Grooming',
    'Home, Kitchen & Hardware',
    'Gifts & Celebrations',
    'Sports, Toys & Pet Care',
    'Auto & Bike Essentials',
  ];

  static const List<GroceryCatalogItem> allItems = [
    // ── Clothing & Fashion ──────────────────────────────────────────────────
    GroceryCatalogItem(
      id: 'shop_tshirt',
      name: 'T-Shirts / Polo Tees',
      category: 'Clothing & Fashion',
      emoji: '👕',
      bgColor: Color(0xFFEEF2FF),
      imageUrl: 'https://images.unsplash.com/photo-1521572163474-6864f9cf17ab?auto=format&fit=crop&w=300&q=80',
      popularBrands: ['Jockey', 'Allen Solly', 'US Polo', 'Puma', 'Zudio'],
      unitType: GroceryUnitType.count,
      prefilledPackages: ['Size S', 'Size M', 'Size L', 'Size XL'],
    ),
    GroceryCatalogItem(
      id: 'shop_shirt_kurta',
      name: 'Casual Shirts / Kurtas',
      category: 'Clothing & Fashion',
      emoji: '🧥',
      bgColor: Color(0xFFEFF6FF),
      imageUrl: 'https://images.unsplash.com/photo-1602810318383-e386cc2a3ccf?auto=format&fit=crop&w=300&q=80',
      popularBrands: ['Fabindia', 'Manyavar', 'Louis Philippe', 'Peter England'],
      unitType: GroceryUnitType.count,
      prefilledPackages: ['Size S', 'Size M', 'Size L', 'Size XL'],
    ),
    GroceryCatalogItem(
      id: 'shop_jeans',
      name: 'Jeans / Trousers / Track Pants',
      category: 'Clothing & Fashion',
      emoji: '👖',
      bgColor: Color(0xFFF1F5F9),
      imageUrl: 'https://images.unsplash.com/photo-1542272604-787c3835535d?auto=format&fit=crop&w=300&q=80',
      popularBrands: ['Levi\'s', 'Pepe Jeans', 'Jockey', 'Nike'],
      unitType: GroceryUnitType.count,
      prefilledPackages: ['Waist 28', 'Waist 30', 'Waist 32', 'Waist 34'],
    ),
    GroceryCatalogItem(
      id: 'shop_hoodie_raincoat',
      name: 'Hoodies / Jackets / Raincoat',
      category: 'Clothing & Fashion',
      emoji: '🧥',
      bgColor: Color(0xFFFEF7EE),
      imageUrl: 'https://images.unsplash.com/photo-1556821840-3a63f95609a7?auto=format&fit=crop&w=300&q=80',
      popularBrands: ['Wildcraft', 'Decathlon', 'H&M', 'Puma'],
      unitType: GroceryUnitType.count,
      prefilledPackages: ['Size M', 'Size L', 'Size XL', 'Free Size'],
    ),
    GroceryCatalogItem(
      id: 'shop_kids_wear',
      name: 'Kids Wear Sets',
      category: 'Clothing & Fashion',
      emoji: '🧒',
      bgColor: Color(0xFFFDF2F8),
      imageUrl: 'https://images.unsplash.com/photo-1519238263530-99bdd11df2ea?auto=format&fit=crop&w=300&q=80',
      popularBrands: ['FirstCry', 'Max', 'Hopscotch', 'Gini & Jony'],
      unitType: GroceryUnitType.count,
      prefilledPackages: ['2-4 Yrs', '4-6 Yrs', '6-8 Yrs', '8-10 Yrs'],
    ),
    GroceryCatalogItem(
      id: 'shop_socks_hankies',
      name: 'Socks / Handkerchiefs / Caps',
      category: 'Clothing & Fashion',
      emoji: '🧦',
      bgColor: Color(0xFFF0FDF4),
      imageUrl: 'https://images.unsplash.com/photo-1586350977771-b3b0abd50c82?auto=format&fit=crop&w=300&q=80',
      popularBrands: ['Jockey', 'Puma', 'Adidas', 'VIP'],
      unitType: GroceryUnitType.count,
      prefilledPackages: ['Pack of 3', 'Pack of 5', 'Single Cap'],
    ),
    GroceryCatalogItem(
      id: 'shop_towels',
      name: 'Bath & Face Towels',
      category: 'Clothing & Fashion',
      emoji: '🛁',
      bgColor: Color(0xFFE0F2FE),
      imageUrl: 'https://images.unsplash.com/photo-1616627561950-9f746e330187?auto=format&fit=crop&w=300&q=80',
      popularBrands: ['Bombay Dyeing', 'Spaces', 'Trident'],
      unitType: GroceryUnitType.count,
      prefilledPackages: ['1 Bath Towel', '2 Hand Towels', 'Combo Set'],
    ),

    // ── Footwear & Bags ──────────────────────────────────────────────────────
    GroceryCatalogItem(
      id: 'shop_shoes',
      name: 'Sports / Casual Shoes',
      category: 'Footwear & Bags',
      emoji: '👟',
      bgColor: Color(0xFFEEF2FF),
      imageUrl: 'https://images.unsplash.com/photo-1542291026-7eec264c27ff?auto=format&fit=crop&w=300&q=80',
      popularBrands: ['Nike', 'Campus', 'Puma', 'Skechers', 'Bata'],
      unitType: GroceryUnitType.count,
      prefilledPackages: ['UK 7', 'UK 8', 'UK 9', 'UK 10'],
    ),
    GroceryCatalogItem(
      id: 'shop_sandals',
      name: 'Sandals / Flip-Flops / Slippers',
      category: 'Footwear & Bags',
      emoji: '🩴',
      bgColor: Color(0xFFFEF7EE),
      imageUrl: 'https://images.unsplash.com/photo-1603487742131-4160ec999306?auto=format&fit=crop&w=300&q=80',
      popularBrands: ['Bata', 'Crocs', 'Sparx', 'Paragon'],
      unitType: GroceryUnitType.count,
      prefilledPackages: ['UK 7', 'UK 8', 'UK 9', 'UK 10'],
    ),
    GroceryCatalogItem(
      id: 'shop_backpack',
      name: 'School / Office Backpack',
      category: 'Footwear & Bags',
      emoji: '🎒',
      bgColor: Color(0xFFF1F5F9),
      imageUrl: 'https://images.unsplash.com/photo-1553062407-98eeb64c6a62?auto=format&fit=crop&w=300&q=80',
      popularBrands: ['Wildcraft', 'American Tourister', 'Skybags', 'Safari'],
      unitType: GroceryUnitType.count,
      prefilledPackages: ['15.6" Laptop Bag', '25L Bag', '35L Backpack'],
    ),
    GroceryCatalogItem(
      id: 'shop_handbag_wallet',
      name: 'Handbag / Sling Bag / Wallet',
      category: 'Footwear & Bags',
      emoji: '👜',
      bgColor: Color(0xFFFDF2F8),
      imageUrl: 'https://images.unsplash.com/photo-1584917865442-de89df76afd3?auto=format&fit=crop&w=300&q=80',
      popularBrands: ['Lavie', 'Baggit', 'Da Milano', 'Titan', 'Woodland'],
      unitType: GroceryUnitType.count,
      prefilledPackages: ['1 Wallet', '1 Sling Bag', '1 Tote Bag'],
    ),
    GroceryCatalogItem(
      id: 'shop_belt_umbrella',
      name: 'Leather Belt & Umbrella',
      category: 'Footwear & Bags',
      emoji: '☂️',
      bgColor: Color(0xFFE0F2FE),
      imageUrl: 'https://images.unsplash.com/photo-1534349762230-e0cadf78f5da?auto=format&fit=crop&w=300&q=80',
      popularBrands: ['Sun Brand', 'Citizen', 'Woodland', 'Allen Solly'],
      unitType: GroceryUnitType.count,
      prefilledPackages: ['1 Umbrella', '1 Leather Belt', 'Foldable Umbrella'],
    ),

    // ── Mobile & Electronics ─────────────────────────────────────────────────
    GroceryCatalogItem(
      id: 'shop_charger',
      name: 'Fast Charger / Wall Adapter',
      category: 'Mobile & Electronics',
      emoji: '🔌',
      bgColor: Color(0xFFEFF6FF),
      imageUrl: 'https://images.unsplash.com/photo-1583863788434-e58a36330cf0?auto=format&fit=crop&w=300&q=80',
      popularBrands: ['Apple', 'Samsung', 'Anker', 'Mi', 'Boat'],
      unitType: GroceryUnitType.count,
      prefilledPackages: ['20W USB-C', '33W Fast Charger', '65W Adapter'],
    ),
    GroceryCatalogItem(
      id: 'shop_cable',
      name: 'USB-C / Lightning Charging Cable',
      category: 'Mobile & Electronics',
      emoji: '🔗',
      bgColor: Color(0xFFF1F5F9),
      imageUrl: 'https://images.unsplash.com/photo-1615526675159-e248c3021d3f?auto=format&fit=crop&w=300&q=80',
      popularBrands: ['Boat', 'Anker', 'Portronics', 'Apple', 'Mi'],
      unitType: GroceryUnitType.count,
      prefilledPackages: ['USB-C 1m', 'Lightning 1m', 'Micro-USB 1m'],
    ),
    GroceryCatalogItem(
      id: 'shop_powerbank',
      name: 'Power Bank',
      category: 'Mobile & Electronics',
      emoji: '🔋',
      bgColor: Color(0xFFEEF2FF),
      imageUrl: 'https://images.unsplash.com/photo-1609091839311-d5365f9ff1c5?auto=format&fit=crop&w=300&q=80',
      popularBrands: ['Mi', 'Ambrane', 'Anker', 'URBN', 'Boat'],
      unitType: GroceryUnitType.count,
      prefilledPackages: ['10,000 mAh', '20,000 mAh'],
    ),
    GroceryCatalogItem(
      id: 'shop_earbuds',
      name: 'Wired / Wireless Earbuds',
      category: 'Mobile & Electronics',
      emoji: '🎧',
      bgColor: Color(0xFFF3E8FF),
      imageUrl: 'https://images.unsplash.com/photo-1590658268037-6bf12165a8df?auto=format&fit=crop&w=300&q=80',
      popularBrands: ['Boat', 'OnePlus', 'JBL', 'Sony', 'Noise'],
      unitType: GroceryUnitType.count,
      prefilledPackages: ['TWS Earbuds', 'Wired Type-C', '3.5mm Wired'],
    ),
    GroceryCatalogItem(
      id: 'shop_case_glass',
      name: 'Phone Cover & Tempered Glass',
      category: 'Mobile & Electronics',
      emoji: '📱',
      bgColor: Color(0xFFE0F2FE),
      imageUrl: 'https://images.unsplash.com/photo-1601784551446-20c9e07cdbdb?auto=format&fit=crop&w=300&q=80',
      popularBrands: ['Spigen', 'Ringke', 'Local Store', 'DailyObjects'],
      unitType: GroceryUnitType.count,
      prefilledPackages: ['Tempered Glass', 'Silicone Cover', 'Cover + Glass'],
    ),
    GroceryCatalogItem(
      id: 'shop_extension',
      name: 'Extension Board / Multi-Plug Socket',
      category: 'Mobile & Electronics',
      emoji: '⚡',
      bgColor: Color(0xFFFEF7EE),
      imageUrl: 'https://images.unsplash.com/photo-1558089687-f282ffcbc126?auto=format&fit=crop&w=300&q=80',
      popularBrands: ['Belkin', 'GM Modular', 'Anchor', 'Havells'],
      unitType: GroceryUnitType.count,
      prefilledPackages: ['4-Socket 2m', '6-Socket Spike Guard', 'Multi-Plug'],
    ),
    GroceryCatalogItem(
      id: 'shop_pendrive',
      name: 'Pen Drive / Memory Card',
      category: 'Mobile & Electronics',
      emoji: '💾',
      bgColor: Color(0xFFF1F5F9),
      imageUrl: 'https://images.unsplash.com/photo-1597872200969-2b65d56bd16b?auto=format&fit=crop&w=300&q=80',
      popularBrands: ['SanDisk', 'HP', 'Samsung', 'Kingston'],
      unitType: GroceryUnitType.count,
      prefilledPackages: ['32GB', '64GB', '128GB'],
    ),
    GroceryCatalogItem(
      id: 'shop_batteries',
      name: 'AA / AAA Battery Pack',
      category: 'Mobile & Electronics',
      emoji: '🪫',
      bgColor: Color(0xFFFEF3C7),
      imageUrl: 'https://images.unsplash.com/photo-1619641805634-b867f535071b?auto=format&fit=crop&w=300&q=80',
      popularBrands: ['Duracell', 'Eveready', 'Nippo', 'Panasonic'],
      unitType: GroceryUnitType.count,
      prefilledPackages: ['AA Pack of 4', 'AAA Pack of 4', 'Pack of 8'],
    ),

    // ── Books & Stationery ───────────────────────────────────────────────────
    GroceryCatalogItem(
      id: 'shop_notebooks',
      name: 'Notebooks / Spiral Registers',
      category: 'Books & Stationery',
      emoji: '📓',
      bgColor: Color(0xFFEEF2FF),
      imageUrl: 'https://images.unsplash.com/photo-1531346878377-a5be20888e57?auto=format&fit=crop&w=300&q=80',
      popularBrands: ['Classmate', 'Navneet', 'Camlin', 'Sundaram'],
      unitType: GroceryUnitType.count,
      prefilledPackages: ['Pack of 3', 'Pack of 6', '300 Pages A4'],
    ),
    GroceryCatalogItem(
      id: 'shop_pens',
      name: 'Ball & Gel Pens / Markers Pack',
      category: 'Books & Stationery',
      emoji: '🖊️',
      bgColor: Color(0xFFE0F2FE),
      imageUrl: 'https://images.unsplash.com/photo-1585336261022-680e295ce3fe?auto=format&fit=crop&w=300&q=80',
      popularBrands: ['Cello', 'Reynolds', 'Parker', 'Pilot', 'Faber-Castell'],
      unitType: GroceryUnitType.count,
      prefilledPackages: ['Pack of 5 Blue', 'Pack of 10 Mix', '4 Whiteboard Markers'],
    ),
    GroceryCatalogItem(
      id: 'shop_a4_paper',
      name: 'A4 Printing Paper',
      category: 'Books & Stationery',
      emoji: '📄',
      bgColor: Color(0xFFF8FAFC),
      imageUrl: 'https://images.unsplash.com/photo-1586075010923-2dd4570fb338?auto=format&fit=crop&w=300&q=80',
      popularBrands: ['JK Copier', 'TNPL', 'B2B Century', 'Trident'],
      unitType: GroceryUnitType.count,
      prefilledPackages: ['100 Sheets', '500 Sheets Ream (75 GSM)'],
    ),
    GroceryCatalogItem(
      id: 'shop_folders',
      name: 'Document Folders / Clear Files',
      category: 'Books & Stationery',
      emoji: '📁',
      bgColor: Color(0xFFFEF7EE),
      imageUrl: 'https://images.unsplash.com/photo-1568667256549-094345857637?auto=format&fit=crop&w=300&q=80',
      popularBrands: ['Solo', 'Kangaroo', 'Oddy', 'WorldOne'],
      unitType: GroceryUnitType.count,
      prefilledPackages: ['1 Zip Folder', '20-Leaf Display Book', 'Pack of 5 L-Folders'],
    ),
    GroceryCatalogItem(
      id: 'shop_desk_tools',
      name: 'Sticky Notes, Tape, Scissors & Glue',
      category: 'Books & Stationery',
      emoji: '✂️',
      bgColor: Color(0xFFFEF3C7),
      imageUrl: 'https://images.unsplash.com/photo-1513542789411-b6a5d4f31634?auto=format&fit=crop&w=300&q=80',
      popularBrands: ['3M Post-it', 'Fevicol', 'Kangaro', 'Cello'],
      unitType: GroceryUnitType.count,
      prefilledPackages: ['Desk Combo Pack', 'Sticky Notes Pack', 'Tape + Scissors'],
    ),
    GroceryCatalogItem(
      id: 'shop_calculator',
      name: 'Exam Pad / Geometry Box / Calculator',
      category: 'Books & Stationery',
      emoji: '🧮',
      bgColor: Color(0xFFF1F5F9),
      imageUrl: 'https://images.unsplash.com/photo-1587145820266-a5951ee6f620?auto=format&fit=crop&w=300&q=80',
      popularBrands: ['Casio', 'Camlin', 'Classmate', 'Orpat'],
      unitType: GroceryUnitType.count,
      prefilledPackages: ['Geometry Box', 'Scientific Calculator', 'Exam Pad'],
    ),
    GroceryCatalogItem(
      id: 'shop_art_kit',
      name: 'Art Colors & Sketchbook',
      category: 'Books & Stationery',
      emoji: '🎨',
      bgColor: Color(0xFFFDF2F8),
      imageUrl: 'https://images.unsplash.com/photo-1513364776144-60967b0f800f?auto=format&fit=crop&w=300&q=80',
      popularBrands: ['Faber-Castell', 'Camlin', 'Doms', 'Brustro'],
      unitType: GroceryUnitType.count,
      prefilledPackages: ['24 Color Pencils', 'Acrylic Set + Brush', 'A4 Sketchbook'],
    ),

    // ── Pharmacy & Health ────────────────────────────────────────────────────
    GroceryCatalogItem(
      id: 'shop_pain_relief',
      name: 'Pain Relief Spray / Balm',
      category: 'Pharmacy & Health',
      emoji: '💊',
      bgColor: Color(0xFFECFDF5),
      imageUrl: 'https://images.unsplash.com/photo-1584308666744-24d5c474f2ae?auto=format&fit=crop&w=300&q=80',
      popularBrands: ['Volini', 'Moov', 'Zandu Balm', 'Iodex', 'Amrutanjan'],
      unitType: GroceryUnitType.count,
      prefilledPackages: ['60g Spray', '100g Spray', '50g Balm Jar'],
    ),
    GroceryCatalogItem(
      id: 'shop_first_aid',
      name: 'Bandages & First-Aid Kit',
      category: 'Pharmacy & Health',
      emoji: '🩹',
      bgColor: Color(0xFFFEF2F2),
      imageUrl: 'https://images.unsplash.com/photo-1603398938378-e54eab446dde?auto=format&fit=crop&w=300&q=80',
      popularBrands: ['Band-Aid', 'Hansaplast', 'Dettol', '3M'],
      unitType: GroceryUnitType.count,
      prefilledPackages: ['20 Strips Pack', 'Cotton + Antiseptic', 'Full First-Aid Box'],
    ),
    GroceryCatalogItem(
      id: 'shop_thermometer',
      name: 'Digital Thermometer / Oximeter',
      category: 'Pharmacy & Health',
      emoji: '🌡️',
      bgColor: Color(0xFFEFF6FF),
      imageUrl: 'https://images.unsplash.com/photo-1584036561566-baf8f5f1b144?auto=format&fit=crop&w=300&q=80',
      popularBrands: ['Dr. Morepen', 'Omron', 'Dr. Trust', 'Rossmax'],
      unitType: GroceryUnitType.count,
      prefilledPackages: ['Digital Thermometer', 'Pulse Oximeter'],
    ),
    GroceryCatalogItem(
      id: 'shop_hot_bag',
      name: 'Hot Water Bag / Heating Pad',
      category: 'Pharmacy & Health',
      emoji: '♨️',
      bgColor: Color(0xFFFEF7EE),
      imageUrl: 'https://images.unsplash.com/photo-1576091160550-2173dba999ef?auto=format&fit=crop&w=300&q=80',
      popularBrands: ['Flamingo', 'Dr. Trust', 'Apollo Pharmacy'],
      unitType: GroceryUnitType.count,
      prefilledPackages: ['Electric Gel Bag', 'Rubber Bottle (2L)'],
    ),
    GroceryCatalogItem(
      id: 'shop_masks_sanitizer',
      name: 'Hand Sanitizer & Face Masks',
      category: 'Pharmacy & Health',
      emoji: '😷',
      bgColor: Color(0xFFE0F2FE),
      imageUrl: 'https://images.unsplash.com/photo-1584483766114-2cea6facdf57?auto=format&fit=crop&w=300&q=80',
      popularBrands: ['Dettol', 'Savlon', 'Lifebuoy', 'Wildcraft'],
      unitType: GroceryUnitType.count,
      prefilledPackages: ['200ml + 5 Masks', '500ml Pump Bottle', 'N95 Pack of 5'],
    ),
    GroceryCatalogItem(
      id: 'shop_ors',
      name: 'Glucon-D / ORS Electrolyte Packs',
      category: 'Pharmacy & Health',
      emoji: '🧪',
      bgColor: Color(0xFFFEF3C7),
      imageUrl: 'https://images.unsplash.com/photo-1587854692152-cbe660dbde88?auto=format&fit=crop&w=300&q=80',
      popularBrands: ['Electral', 'ORSL', 'Glucon-D', 'Enerzal'],
      unitType: GroceryUnitType.count,
      prefilledPackages: ['5 ORS Sachets', '4x200ml Tetra Pack', '500g Jar'],
    ),

    // ── Beauty & Grooming ────────────────────────────────────────────────────
    GroceryCatalogItem(
      id: 'shop_perfume',
      name: 'Perfume / Body Mist / Deodorant',
      category: 'Beauty & Grooming',
      emoji: '🧴',
      bgColor: Color(0xFFF3E8FF),
      imageUrl: 'https://images.unsplash.com/photo-1541643600914-78b084683601?auto=format&fit=crop&w=300&q=80',
      popularBrands: ['Fogg', 'Nivea', 'Engage', 'Bella Vita', 'Wild Stone'],
      unitType: GroceryUnitType.liquid,
      prefilledPackages: ['150ml Deo Spray', '50ml EDP Perfume', '100ml Perfume'],
    ),
    GroceryCatalogItem(
      id: 'shop_skincare',
      name: 'Sunscreen / Moisturizer / Face Wash',
      category: 'Beauty & Grooming',
      emoji: '✨',
      bgColor: Color(0xFFFEF7EE),
      imageUrl: 'https://images.unsplash.com/photo-1556228720-195a672e8a03?auto=format&fit=crop&w=300&q=80',
      popularBrands: ['Minimalist', 'Cetaphil', 'Nivea', 'Mamaearth', 'Garnier'],
      unitType: GroceryUnitType.count,
      prefilledPackages: ['50g Tube', '100ml Pack', '200ml Bottle'],
    ),
    GroceryCatalogItem(
      id: 'shop_makeup',
      name: 'Lipstick / Kajal / Nail Polish',
      category: 'Beauty & Grooming',
      emoji: '💄',
      bgColor: Color(0xFFFDF2F8),
      imageUrl: 'https://images.unsplash.com/photo-1586495777744-4413f21062fa?auto=format&fit=crop&w=300&q=80',
      popularBrands: ['Lakme', 'Maybelline', 'Sugar', 'Nykaa', 'Faces Canada'],
      unitType: GroceryUnitType.count,
      prefilledPackages: ['1 Lipstick', '1 Kajal Pencil', 'Lipstick + Nail Paint'],
    ),
    GroceryCatalogItem(
      id: 'shop_trimmer',
      name: 'Beard Trimmer / Shaving Kit',
      category: 'Beauty & Grooming',
      emoji: '🪒',
      bgColor: Color(0xFFEFF6FF),
      imageUrl: 'https://images.unsplash.com/photo-1621607512214-68297480165e?auto=format&fit=crop&w=300&q=80',
      popularBrands: ['Philips', 'Gillette', 'Bombay Shaving Co.', 'Mi'],
      unitType: GroceryUnitType.count,
      prefilledPackages: ['1 Trimmer', 'Razor + 4 Blades', 'Foam + Razor'],
    ),
    GroceryCatalogItem(
      id: 'shop_hair_dryer',
      name: 'Hair Dryer / Straightener',
      category: 'Beauty & Grooming',
      emoji: '💇',
      bgColor: Color(0xFFFCE7F3),
      imageUrl: 'https://images.unsplash.com/photo-1522338140262-f46f5913618a?auto=format&fit=crop&w=300&q=80',
      popularBrands: ['Philips', 'Vega', 'Havells', 'Ikonic'],
      unitType: GroceryUnitType.count,
      prefilledPackages: ['1000W Hair Dryer', 'Ceramic Straightener'],
    ),
    GroceryCatalogItem(
      id: 'shop_comb_clips',
      name: 'Comb / Hair Brush / Hair Clips',
      category: 'Beauty & Grooming',
      emoji: '🪞',
      bgColor: Color(0xFFF1F5F9),
      imageUrl: 'https://images.unsplash.com/photo-1590159763121-7c9ff312185d?auto=format&fit=crop&w=300&q=80',
      popularBrands: ['Vega', 'Roots', 'Gubb', 'Nykaa'],
      unitType: GroceryUnitType.count,
      prefilledPackages: ['Paddle Brush', 'Comb + Rubber Bands', 'Hair Clips Set'],
    ),

    // ── Home, Kitchen & Hardware ─────────────────────────────────────────────
    GroceryCatalogItem(
      id: 'shop_bedsheet',
      name: 'Cotton Bedsheet & Pillow Covers',
      category: 'Home, Kitchen & Hardware',
      emoji: '🛏️',
      bgColor: Color(0xFFEEF2FF),
      imageUrl: 'https://images.unsplash.com/photo-1629949009765-40fc74c9ec21?auto=format&fit=crop&w=300&q=80',
      popularBrands: ['Bombay Dyeing', 'Spaces', 'Story@Home', 'D\'Decor'],
      unitType: GroceryUnitType.count,
      prefilledPackages: ['Single + 1 Pillow', 'Double + 2 Pillows', 'King Size Set'],
    ),
    GroceryCatalogItem(
      id: 'shop_bottle',
      name: 'Steel Water Bottle / Thermos Flask',
      category: 'Home, Kitchen & Hardware',
      emoji: '🍶',
      bgColor: Color(0xFFE0F2FE),
      imageUrl: 'https://images.unsplash.com/photo-1602143407151-7111542de6e8?auto=format&fit=crop&w=300&q=80',
      popularBrands: ['Milton', 'Cello', 'Borosil', 'Pigeon'],
      unitType: GroceryUnitType.count,
      prefilledPackages: ['750ml Steel', '1L Thermosteel Flask', 'Pack of 2'],
    ),
    GroceryCatalogItem(
      id: 'shop_lunchbox',
      name: 'Lunch Box / Storage Containers',
      category: 'Home, Kitchen & Hardware',
      emoji: '🍱',
      bgColor: Color(0xFFF0FDF4),
      imageUrl: 'https://images.unsplash.com/photo-1610701596007-11502861dcfa?auto=format&fit=crop&w=300&q=80',
      popularBrands: ['Milton', 'Signoraware', 'Tupperware', 'Borosil'],
      unitType: GroceryUnitType.count,
      prefilledPackages: ['3-Container Steel Tiffin', 'Glass Lunch Box'],
    ),
    GroceryCatalogItem(
      id: 'shop_led_bulb',
      name: 'LED Bulbs / Emergency Light',
      category: 'Home, Kitchen & Hardware',
      emoji: '💡',
      bgColor: Color(0xFFFEF3C7),
      imageUrl: 'https://images.unsplash.com/photo-1550985616-10810253b84d?auto=format&fit=crop&w=300&q=80',
      popularBrands: ['Philips', 'Syska', 'Wipro', 'Havells'],
      unitType: GroceryUnitType.count,
      prefilledPackages: ['9W LED (Pack of 2)', '12W Inverter Bulb', 'Rechargeable Torch'],
    ),
    GroceryCatalogItem(
      id: 'shop_padlock',
      name: 'Door Padlock / Hardware Tools',
      category: 'Home, Kitchen & Hardware',
      emoji: '🔒',
      bgColor: Color(0xFFF1F5F9),
      imageUrl: 'https://images.unsplash.com/photo-1581147036324-c17ac41dfa6c?auto=format&fit=crop&w=300&q=80',
      popularBrands: ['Godrej', 'Link', 'Taparia', 'Stanley'],
      unitType: GroceryUnitType.count,
      prefilledPackages: ['Navtal Padlock (65mm)', 'Screwdriver Kit', 'Hammer + Pliers'],
    ),
    GroceryCatalogItem(
      id: 'shop_mseal',
      name: 'M-Seal / Super Glue / Adhesive',
      category: 'Home, Kitchen & Hardware',
      emoji: '🧪',
      bgColor: Color(0xFFFEF7EE),
      imageUrl: 'https://images.unsplash.com/photo-1504148455328-c376907d081c?auto=format&fit=crop&w=300&q=80',
      popularBrands: ['Pidilite', 'FeviKwik', 'M-Seal', 'Araldite'],
      unitType: GroceryUnitType.count,
      prefilledPackages: ['100g M-Seal', 'FeviKwik Pack of 4', 'Araldite Standard'],
    ),
    GroceryCatalogItem(
      id: 'shop_pooja',
      name: 'Pooja Items (Agarbatti, Diyas, Camphor)',
      category: 'Home, Kitchen & Hardware',
      emoji: '🪔',
      bgColor: Color(0xFFFFFBEB),
      imageUrl: 'https://images.unsplash.com/photo-1604422542032-b8b8c04d34e4?auto=format&fit=crop&w=300&q=80',
      popularBrands: ['Cycle Pure', 'Mangaldeep', 'Zed Black', 'Phool'],
      unitType: GroceryUnitType.count,
      prefilledPackages: ['Agarbatti + Camphor', '12 Clay Diyas + Wicks', 'Full Pooja Kit'],
    ),

    // ── Gifts & Celebrations ─────────────────────────────────────────────────
    GroceryCatalogItem(
      id: 'shop_bouquet',
      name: 'Fresh Flower Bouquet',
      category: 'Gifts & Celebrations',
      emoji: '💐',
      bgColor: Color(0xFFFDF2F8),
      imageUrl: 'https://images.unsplash.com/photo-1526047932273-341f2a7631f9?auto=format&fit=crop&w=300&q=80',
      popularBrands: ['Ferns N Petals', 'Local Florist', 'FlowerAura'],
      unitType: GroceryUnitType.count,
      prefilledPackages: ['12 Red Roses', 'Mixed Seasonal Bouquet', 'Orchid Bunch'],
    ),
    GroceryCatalogItem(
      id: 'shop_balloons',
      name: 'Birthday Balloons, Candles & Banner',
      category: 'Gifts & Celebrations',
      emoji: '🎈',
      bgColor: Color(0xFFEEF2FF),
      imageUrl: 'https://images.unsplash.com/photo-1530103862676-de8c9debad1d?auto=format&fit=crop&w=300&q=80',
      popularBrands: ['Party Propz', 'Archies', 'Local Party Shop'],
      unitType: GroceryUnitType.count,
      prefilledPackages: ['Happy Birthday Combo', '30 Metallic Balloons', 'Number Candle'],
    ),
    GroceryCatalogItem(
      id: 'shop_greeting_wrap',
      name: 'Greeting Card & Gift Wrapping Paper',
      category: 'Gifts & Celebrations',
      emoji: '🎀',
      bgColor: Color(0xFFFEF7EE),
      imageUrl: 'https://images.unsplash.com/photo-1513885535751-8b9238bd345a?auto=format&fit=crop&w=300&q=80',
      popularBrands: ['Archies', 'Hallmark', 'Local Gift Shop'],
      unitType: GroceryUnitType.count,
      prefilledPackages: ['Card + 2 Gift Bags', '5 Wrapping Sheets + Ribbon'],
    ),
    GroceryCatalogItem(
      id: 'shop_soft_toy',
      name: 'Soft Toy / Teddy Bear',
      category: 'Gifts & Celebrations',
      emoji: '🧸',
      bgColor: Color(0xFFFCE7F3),
      imageUrl: 'https://images.unsplash.com/photo-1559454403-b8fb88521f11?auto=format&fit=crop&w=300&q=80',
      popularBrands: ['Dimpy Stuff', 'Archies', 'Miniso', 'Hamleys'],
      unitType: GroceryUnitType.count,
      prefilledPackages: ['Small (25 cm)', 'Medium (40 cm)', 'Large (60 cm)'],
    ),
    GroceryCatalogItem(
      id: 'shop_mug_frame',
      name: 'Showpiece / Mug / Photo Frame',
      category: 'Gifts & Celebrations',
      emoji: '🖼️',
      bgColor: Color(0xFFE0F2FE),
      imageUrl: 'https://images.unsplash.com/photo-1514228742587-6b1558fcca3d?auto=format&fit=crop&w=300&q=80',
      popularBrands: ['Chumbak', 'Archies', 'Miniso', 'Gift Store'],
      unitType: GroceryUnitType.count,
      prefilledPackages: ['Ceramic Gift Mug', '5x7 Photo Frame', 'Gift Box Hamper'],
    ),

    // ── Sports, Toys & Pet Care ──────────────────────────────────────────────
    GroceryCatalogItem(
      id: 'shop_badminton',
      name: 'Badminton Racket & Shuttlecocks',
      category: 'Sports, Toys & Pet Care',
      emoji: '🏸',
      bgColor: Color(0xFFF0FDF4),
      imageUrl: 'https://images.unsplash.com/photo-1626224583764-f87db24ac4ea?auto=format&fit=crop&w=300&q=80',
      popularBrands: ['Yonex', 'Li-Ning', 'Cosco', 'Nivia'],
      unitType: GroceryUnitType.count,
      prefilledPackages: ['Pair + 6 Shuttles', 'Single Pro Racket', '6-Shuttle Tube'],
    ),
    GroceryCatalogItem(
      id: 'shop_cricket_football',
      name: 'Cricket Tennis Ball / Football',
      category: 'Sports, Toys & Pet Care',
      emoji: '⚽',
      bgColor: Color(0xFFEEF2FF),
      imageUrl: 'https://images.unsplash.com/photo-1575361204480-aadea25e6e68?auto=format&fit=crop&w=300&q=80',
      popularBrands: ['Nivia', 'Cosco', 'Vicky', 'SG', 'MRF'],
      unitType: GroceryUnitType.count,
      prefilledPackages: ['Size 5 Football', '3 Cricket Tennis Balls', 'Leather Cricket Ball'],
    ),
    GroceryCatalogItem(
      id: 'shop_yoga_mat',
      name: 'Yoga Mat / Skipping Rope',
      category: 'Sports, Toys & Pet Care',
      emoji: '🧘',
      bgColor: Color(0xFFF3E8FF),
      imageUrl: 'https://images.unsplash.com/photo-1601925260368-ae2f83cf8b7f?auto=format&fit=crop&w=300&q=80',
      popularBrands: ['Boldfit', 'Strauss', 'Decathlon', 'Nivia'],
      unitType: GroceryUnitType.count,
      prefilledPackages: ['6mm Yoga Mat + Strap', '8mm Anti-Slip Mat', 'Skipping Rope'],
    ),
    GroceryCatalogItem(
      id: 'shop_toys',
      name: 'Kids Toy / Puzzle / Board Game',
      category: 'Sports, Toys & Pet Care',
      emoji: '🎲',
      bgColor: Color(0xFFFEF7EE),
      imageUrl: 'https://images.unsplash.com/photo-1611996575749-79a3a250f948?auto=format&fit=crop&w=300&q=80',
      popularBrands: ['Funskool', 'Mattel', 'Hot Wheels', 'Hasbro'],
      unitType: GroceryUnitType.count,
      prefilledPackages: ['UNO / Monopoly', 'Chess Board', 'Rubik\'s Cube / Toy Car'],
    ),
    GroceryCatalogItem(
      id: 'shop_pet_care',
      name: 'Pet Collar, Leash, Toy & Pet Bowl',
      category: 'Sports, Toys & Pet Care',
      emoji: '🐾',
      bgColor: Color(0xFFFEF3C7),
      imageUrl: 'https://images.unsplash.com/photo-1583511655857-d19b40a7a54e?auto=format&fit=crop&w=300&q=80',
      popularBrands: ['Heads Up For Tails', 'Trixie', 'Pet Store'],
      unitType: GroceryUnitType.count,
      prefilledPackages: ['Collar + Leash', 'Steel Pet Bowl', 'Chew Toy'],
    ),

    // ── Auto & Bike Essentials ───────────────────────────────────────────────
    GroceryCatalogItem(
      id: 'shop_helmet',
      name: 'Helmet & Riding Gloves',
      category: 'Auto & Bike Essentials',
      emoji: '🪖',
      bgColor: Color(0xFFF1F5F9),
      imageUrl: 'https://images.unsplash.com/photo-1558981806-ec527fa84c39?auto=format&fit=crop&w=300&q=80',
      popularBrands: ['Studds', 'Vega', 'Steelbird', 'Axor'],
      unitType: GroceryUnitType.count,
      prefilledPackages: ['Full Face (M)', 'Full Face (L)', 'Open Face + Gloves'],
    ),
    GroceryCatalogItem(
      id: 'shop_bike_mount',
      name: 'Bike Phone Mount / Cover',
      category: 'Auto & Bike Essentials',
      emoji: '🏍️',
      bgColor: Color(0xFFEEF2FF),
      imageUrl: 'https://images.unsplash.com/photo-1558981403-c5f9899a28bc?auto=format&fit=crop&w=300&q=80',
      popularBrands: ['Bobo', 'Portronics', 'Raida'],
      unitType: GroceryUnitType.count,
      prefilledPackages: ['Metal Phone Holder', 'Waterproof Bike Cover'],
    ),
    GroceryCatalogItem(
      id: 'shop_microfiber',
      name: 'Microfiber Cleaning Cloth',
      category: 'Auto & Bike Essentials',
      emoji: '🧽',
      bgColor: Color(0xFFE0F2FE),
      imageUrl: 'https://images.unsplash.com/photo-1563453392212-326f5e854473?auto=format&fit=crop&w=300&q=80',
      popularBrands: ['3M', 'ShineXPro', 'Wavex'],
      unitType: GroceryUnitType.count,
      prefilledPackages: ['Pack of 2 (500 GSM)', 'Pack of 4'],
    ),
  ];
}
