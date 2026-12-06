import 'package:flutter/material.dart';
import '../../models/grocery_item.dart';
import 'post_task_screen.dart';

class GroceryItemPickerScreen extends StatefulWidget {
  final List<SelectedGroceryItem> initialSelected;
  final bool isShopping;
  final String? stepLabel;
  final Future<List<SelectedGroceryItem>?> Function(
    BuildContext pickerContext,
    List<SelectedGroceryItem> selected,
  )? onSaveAndContinue;

  const GroceryItemPickerScreen({
    super.key,
    this.initialSelected = const [],
    this.isShopping = false,
    this.stepLabel,
    this.onSaveAndContinue,
  });

  @override
  State<GroceryItemPickerScreen> createState() => _GroceryItemPickerScreenState();
}

class _GroceryItemPickerScreenState extends State<GroceryItemPickerScreen> {
  late final Map<String, SelectedGroceryItem> _selectedMap;
  String _selectedCategory = 'All';
  String _searchQuery = '';
  final _searchCtrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    _selectedMap = {
      for (final item in widget.initialSelected) item.id: item.copyWith(),
    };
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  List<String> get _catalogCategories =>
      widget.isShopping ? ShoppingCatalog.categories : GroceryCatalog.categories;

  List<GroceryCatalogItem> get _catalogItems =>
      widget.isShopping ? ShoppingCatalog.allItems : GroceryCatalog.allItems;

  List<GroceryCatalogItem> get _filteredItems {
    return _catalogItems.where((item) {
      if (_selectedCategory != 'All' && item.category != _selectedCategory) {
        return false;
      }
      if (_searchQuery.isNotEmpty) {
        final q = _searchQuery.toLowerCase();
        final nameMatch = item.name.toLowerCase().contains(q);
        final catMatch = item.category.toLowerCase().contains(q);
        final brandMatch = item.popularBrands.any((b) => b.toLowerCase().contains(q));
        return nameMatch || catMatch || brandMatch;
      }
      return true;
    }).toList();
  }

  void _showWeightLimitExceededDialog({
    required double currentWeight,
    required double attemptedWeight,
    required double itemWeight,
  }) {
    showDialog(
      context: context,
      builder: (alertCtx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: const Color(0xFFFEE2E2),
                borderRadius: BorderRadius.circular(10),
              ),
              child: const Icon(Icons.warning_amber_rounded, color: Color(0xFFDC2626), size: 26),
            ),
            const SizedBox(width: 10),
            const Expanded(
              child: Text(
                'Weight Limit Exceeded',
                style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: Color(0xFF102A56)),
              ),
            ),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Two-wheeler (Bike / Scooty) delivery has a strict maximum capacity of 20 kg for road safety.',
              style: TextStyle(fontSize: 13, color: Color(0xFF334155), height: 1.4),
            ),
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: const Color(0xFFFEF2F2),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: const Color(0xFFFECACA)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text('Max Allowed Weight:', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: Color(0xFF64748B))),
                      Text('20.0 kg', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: Color(0xFF102A56))),
                    ],
                  ),
                  const SizedBox(height: 5),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text('Current Cart Weight:', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: Color(0xFF64748B))),
                      Text('${currentWeight.toStringAsFixed(1)} kg', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: Color(0xFF102A56))),
                    ],
                  ),
                  if (itemWeight > 0) ...[
                    const SizedBox(height: 5),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Text('Item Weight:', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: Color(0xFFDC2626))),
                        Text('+${itemWeight.toStringAsFixed(1)} kg', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: Color(0xFFDC2626))),
                      ],
                    ),
                  ],
                  const Divider(height: 14, thickness: 1, color: Color(0xFFFECACA)),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text('Total If Added:', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: Color(0xFFDC2626))),
                      Text('${attemptedWeight.toStringAsFixed(1)} kg', style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: Color(0xFFDC2626))),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            const Text(
              'Please manage weight or reduce item quantities to keep total weight under 20 kg.',
              style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: Color(0xFF475569)),
            ),
          ],
        ),
        actions: [
          ElevatedButton(
            onPressed: () => Navigator.pop(alertCtx),
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFF2563EB),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
            ),
            child: const Text('Manage Weight & Items', style: TextStyle(fontWeight: FontWeight.w700, color: Colors.white)),
          ),
        ],
      ),
    );
  }

  void _openItemRequirementDialog(GroceryCatalogItem item) {
    final existing = _selectedMap[item.id];

    // Initial prefilled package
    String selectedPackage = existing?.package ?? '';
    if (selectedPackage.isEmpty) {
      if (existing?.gram.isNotEmpty == true) {
        selectedPackage = '${existing!.gram}g';
      } else if (existing?.kg.isNotEmpty == true) {
        selectedPackage = '${existing!.kg}kg';
      } else if (existing?.litr.isNotEmpty == true) {
        selectedPackage = '${existing!.litr}L';
      } else if (existing?.qty.isNotEmpty == true) {
        selectedPackage = '${existing!.qty} Pack';
      } else if (item.effectivePackages.isNotEmpty) {
        selectedPackage = item.effectivePackages.first;
      }
    }

    int currentQty = int.tryParse(existing?.qty ?? '') ?? 1;
    if (currentQty < 1) currentQty = 1;
    final qtyCtrl = TextEditingController(text: currentQty.toString());

    String selectedBrand = existing?.brand ?? '';
    final brandCtrl = TextEditingController(text: selectedBrand);

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (modalCtx, setModalState) {
            return Container(
              padding: EdgeInsets.only(
                bottom: MediaQuery.of(modalCtx).viewInsets.bottom + 18,
                left: 18,
                right: 18,
                top: 14,
              ),
              decoration: const BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
              ),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Handle bar
                    Center(
                      child: Container(
                        width: 40,
                        height: 4,
                        decoration: BoxDecoration(
                          color: const Color(0xFFCBD5E1),
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                    ),
                    const SizedBox(height: 14),

                    // Header: Image + Name + Remove (if editing) + Close
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        Container(
                          width: 48,
                          height: 48,
                          decoration: BoxDecoration(
                            color: item.bgColor,
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(color: const Color(0xFFE2E8F0)),
                          ),
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(13),
                            child: Image.network(
                              item.imageUrl,
                              width: 48,
                              height: 48,
                              fit: BoxFit.cover,
                              errorBuilder: (_, __, ___) => Center(
                                child: Text(item.emoji, style: const TextStyle(fontSize: 24)),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                item.name,
                                style: const TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w800,
                                  color: Color(0xFF102A56),
                                ),
                                maxLines: 2,
                                softWrap: true,
                              ),
                              const SizedBox(height: 2),
                              Text(
                                item.category,
                                style: const TextStyle(
                                  fontSize: 11.5,
                                  color: Color(0xFF64748B),
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                            ],
                          ),
                        ),
                        if (existing != null) ...[
                          TextButton.icon(
                            onPressed: () {
                              setState(() {
                                _selectedMap.remove(item.id);
                              });
                              Navigator.pop(modalCtx);
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: Text('Removed ${item.name} from your list'),
                                  duration: const Duration(seconds: 2),
                                  behavior: SnackBarBehavior.floating,
                                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                                ),
                              );
                            },
                            style: TextButton.styleFrom(
                              foregroundColor: const Color(0xFFDC2626),
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                            ),
                            icon: const Icon(Icons.delete_outline_rounded, size: 18, color: Color(0xFFDC2626)),
                            label: const Text('Remove', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                          ),
                        ],
                        IconButton(
                          onPressed: () => Navigator.pop(modalCtx),
                          icon: const Icon(Icons.close_rounded, color: Color(0xFF64748B)),
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints(),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),

                    // ── Unit Specific Package / Value Option ──
                    if (item.unitType == GroceryUnitType.weight) ...[
                      const Text(
                        'Select Package Weight',
                        style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: Color(0xFF102A56)),
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: item.effectivePackages.map((pkg) {
                          final isSel = selectedPackage == pkg;
                          return GestureDetector(
                            onTap: () {
                              setModalState(() {
                                selectedPackage = pkg;
                              });
                            },
                            child: AnimatedContainer(
                              duration: const Duration(milliseconds: 150),
                              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                              decoration: BoxDecoration(
                                color: isSel ? const Color(0xFF2563EB) : const Color(0xFFF1F5F9),
                                borderRadius: BorderRadius.circular(12),
                                border: Border.all(
                                  color: isSel ? const Color(0xFF2563EB) : const Color(0xFFE2E8F0),
                                  width: 1.2,
                                ),
                              ),
                              child: Text(
                                pkg,
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w700,
                                  color: isSel ? Colors.white : const Color(0xFF334155),
                                ),
                              ),
                            ),
                          );
                        }).toList(),
                      ),
                    ] else if (item.unitType == GroceryUnitType.liquid) ...[
                      const Text(
                        'Select Volume / Pack',
                        style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: Color(0xFF102A56)),
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: item.effectivePackages.map((pkg) {
                          final isSel = selectedPackage == pkg;
                          return GestureDetector(
                            onTap: () {
                              setModalState(() {
                                selectedPackage = pkg;
                              });
                            },
                            child: AnimatedContainer(
                              duration: const Duration(milliseconds: 150),
                              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                              decoration: BoxDecoration(
                                color: isSel ? const Color(0xFF2563EB) : const Color(0xFFF1F5F9),
                                borderRadius: BorderRadius.circular(12),
                                border: Border.all(
                                  color: isSel ? const Color(0xFF2563EB) : const Color(0xFFE2E8F0),
                                  width: 1.2,
                                ),
                              ),
                              child: Text(
                                pkg,
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w700,
                                  color: isSel ? Colors.white : const Color(0xFF334155),
                                ),
                              ),
                            ),
                          );
                        }).toList(),
                      ),
                    ] else ...[
                      // Count item: Stepper with editable value
                      const Text(
                        'Select Quantity',
                        style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: Color(0xFF102A56)),
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Container(
                            decoration: BoxDecoration(
                              color: const Color(0xFFF1F5F9),
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(color: const Color(0xFFE2E8F0)),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                IconButton(
                                  icon: const Icon(Icons.remove_rounded, color: Color(0xFF1E293B)),
                                  onPressed: () {
                                    if (currentQty > 1) {
                                      setModalState(() {
                                        currentQty--;
                                        qtyCtrl.text = currentQty.toString();
                                        selectedPackage = '$currentQty Pack${currentQty > 1 ? 's' : ''}';
                                      });
                                    }
                                  },
                                ),
                                Container(
                                  width: 44,
                                  alignment: Alignment.center,
                                  child: TextField(
                                    controller: qtyCtrl,
                                    keyboardType: TextInputType.number,
                                    textAlign: TextAlign.center,
                                    style: const TextStyle(
                                      fontSize: 16,
                                      fontWeight: FontWeight.w800,
                                      color: Color(0xFF102A56),
                                    ),
                                    decoration: const InputDecoration(
                                      border: InputBorder.none,
                                      isDense: true,
                                      contentPadding: EdgeInsets.zero,
                                    ),
                                    onChanged: (val) {
                                      final parsed = int.tryParse(val.trim());
                                      if (parsed != null && parsed > 0 && parsed <= 50) {
                                        currentQty = parsed;
                                        selectedPackage = '$currentQty Pack${currentQty > 1 ? 's' : ''}';
                                      }
                                    },
                                  ),
                                ),
                                IconButton(
                                  icon: const Icon(Icons.add_rounded, color: Color(0xFF1E293B)),
                                  onPressed: () {
                                    if (currentQty < 50) {
                                      setModalState(() {
                                        currentQty++;
                                        qtyCtrl.text = currentQty.toString();
                                        selectedPackage = '$currentQty Pack${currentQty > 1 ? 's' : ''}';
                                      });
                                    }
                                  },
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: SingleChildScrollView(
                              scrollDirection: Axis.horizontal,
                              child: Row(
                                children: item.effectivePackages.map((pkg) {
                                  final isSel = selectedPackage == pkg;
                                  return Padding(
                                    padding: const EdgeInsets.only(right: 6),
                                    child: GestureDetector(
                                      onTap: () {
                                        setModalState(() {
                                          selectedPackage = pkg;
                                          final m = RegExp(r'(\d+)').firstMatch(pkg);
                                          if (m != null) {
                                            currentQty = int.tryParse(m.group(1)!) ?? currentQty;
                                            qtyCtrl.text = currentQty.toString();
                                          }
                                        });
                                      },
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                                        decoration: BoxDecoration(
                                          color: isSel ? const Color(0xFF2563EB) : const Color(0xFFF8FAFC),
                                          borderRadius: BorderRadius.circular(10),
                                          border: Border.all(
                                            color: isSel ? const Color(0xFF2563EB) : const Color(0xFFE2E8F0),
                                          ),
                                        ),
                                        child: Text(
                                          pkg,
                                          style: TextStyle(
                                            fontSize: 12,
                                            fontWeight: FontWeight.w700,
                                            color: isSel ? Colors.white : const Color(0xFF475569),
                                          ),
                                        ),
                                      ),
                                    ),
                                  );
                                }).toList(),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],

                    const SizedBox(height: 14),

                    // Popular Brands (if available)
                    if (item.popularBrands.isNotEmpty) ...[
                      const Text(
                        'Brand Preference (Optional)',
                        style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: Color(0xFF102A56)),
                      ),
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: [
                          GestureDetector(
                            onTap: () {
                              setModalState(() {
                                selectedBrand = '';
                                brandCtrl.clear();
                              });
                            },
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                              decoration: BoxDecoration(
                                color: selectedBrand.isEmpty ? const Color(0xFFEFF6FF) : const Color(0xFFF8FAFC),
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(
                                  color: selectedBrand.isEmpty ? const Color(0xFF2563EB) : const Color(0xFFE2E8F0),
                                ),
                              ),
                              child: Text(
                                'Any Brand',
                                style: TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: selectedBrand.isEmpty ? FontWeight.w800 : FontWeight.w500,
                                  color: selectedBrand.isEmpty ? const Color(0xFF2563EB) : const Color(0xFF64748B),
                                ),
                              ),
                            ),
                          ),
                          ...item.popularBrands.map((b) {
                            final isSel = selectedBrand == b;
                            return GestureDetector(
                              onTap: () {
                                setModalState(() {
                                  selectedBrand = b;
                                  brandCtrl.text = b;
                                });
                              },
                              child: Container(
                                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                                decoration: BoxDecoration(
                                  color: isSel ? const Color(0xFFEFF6FF) : const Color(0xFFF8FAFC),
                                  borderRadius: BorderRadius.circular(10),
                                  border: Border.all(
                                    color: isSel ? const Color(0xFF2563EB) : const Color(0xFFE2E8F0),
                                  ),
                                ),
                                child: Text(
                                  b,
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    fontWeight: isSel ? FontWeight.w800 : FontWeight.w500,
                                    color: isSel ? const Color(0xFF2563EB) : const Color(0xFF334155),
                                  ),
                                ),
                              ),
                            );
                          }),
                        ],
                      ),
                      const SizedBox(height: 12),
                    ],

                    const SizedBox(height: 14),

                    // Direct Add / Update in List Button
                    SizedBox(
                      width: double.infinity,
                      height: 48,
                      child: ElevatedButton.icon(
                        onPressed: () {
                          final finalPkg = selectedPackage.isNotEmpty
                              ? selectedPackage
                              : (item.unitType == GroceryUnitType.count ? '$currentQty Pack' : item.effectivePackages.first);

                          String q = '';
                          String k = '';
                          String g = '';
                          String l = '';

                          if (item.unitType == GroceryUnitType.count) {
                            q = currentQty.toString();
                          } else {
                            final gMatch = RegExp(r'(\d+)\s*g\b', caseSensitive: false).firstMatch(finalPkg);
                            if (gMatch != null) g = gMatch.group(1)!;

                            final kgMatch = RegExp(r'(\d+)\s*kg\b', caseSensitive: false).firstMatch(finalPkg);
                            if (kgMatch != null) k = kgMatch.group(1)!;

                            final mlMatch = RegExp(r'(\d+)\s*ml\b', caseSensitive: false).firstMatch(finalPkg);
                            if (mlMatch != null) g = mlMatch.group(1)!;

                            final lMatch = RegExp(r'(\d+)\s*L\b', caseSensitive: false).firstMatch(finalPkg);
                            if (lMatch != null) l = lMatch.group(1)!;
                          }

                          final selected = SelectedGroceryItem(
                            id: item.id,
                            name: item.name,
                            category: item.category,
                            imageUrl: item.imageUrl,
                            emoji: item.emoji,
                            package: finalPkg,
                            qty: q,
                            kg: k,
                            gram: g,
                            litr: l,
                            rupee: existing?.rupee ?? '',
                            brand: selectedBrand.isNotEmpty ? selectedBrand : brandCtrl.text.trim(),
                          );

                          // Check 20kg weight limit for two-wheeler delivery
                          final currentWeightExcludingThis = _selectedMap.values
                              .where((e) => e.id != item.id)
                              .fold<double>(0.0, (sum, e) => sum + e.estimatedWeightKg);
                          final itemWeight = selected.estimatedWeightKg;
                          final attemptedTotal = currentWeightExcludingThis + itemWeight;

                          if (itemWeight > GroceryCatalog.maxTwoWheelerWeightKg ||
                              attemptedTotal > GroceryCatalog.maxTwoWheelerWeightKg) {
                            _showWeightLimitExceededDialog(
                              currentWeight: currentWeightExcludingThis,
                              attemptedWeight: attemptedTotal,
                              itemWeight: itemWeight,
                            );
                            return;
                          }

                          setState(() {
                            _selectedMap[item.id] = selected;
                          });
                          Navigator.pop(modalCtx);
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text('Added ${item.name} ($finalPkg) to list'),
                              duration: const Duration(seconds: 2),
                              behavior: SnackBarBehavior.floating,
                              backgroundColor: const Color(0xFF15803D),
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                            ),
                          );
                        },
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFF2563EB),
                          foregroundColor: Colors.white,
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                          elevation: 0,
                        ),
                        icon: Icon(existing != null ? Icons.check_circle_rounded : Icons.add_shopping_cart_rounded, size: 18),
                        label: Text(
                          existing != null ? 'Update in List' : 'Add to List',
                          style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  bool _isSavingAndRedirecting = false;

  void _openAddCustomItemSheet() {
    final nameCtrl = TextEditingController();
    final qtyCtrl = TextEditingController(text: '1');
    final specCtrl = TextEditingController();
    final brandCtrl = TextEditingController();

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => StatefulBuilder(
        builder: (modalCtx, setModalState) => Container(
          padding: EdgeInsets.only(
            bottom: MediaQuery.of(modalCtx).viewInsets.bottom + 18,
            left: 18,
            right: 18,
            top: 14,
          ),
          decoration: const BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
          ),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Center(
                  child: Container(
                    width: 38,
                    height: 4,
                    decoration: BoxDecoration(
                      color: const Color(0xFFCBD5E1),
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                Text(
                  widget.isShopping
                      ? 'Add Shopping Item'
                      : 'Add Custom Grocery Item',
                  style: const TextStyle(
                    fontSize: 16.5,
                    fontWeight: FontWeight.w700,
                    color: Color(0xFF0F172A),
                  ),
                ),
                const SizedBox(height: 14),
                TextField(
                  controller: nameCtrl,
                  textCapitalization: TextCapitalization.words,
                  decoration: InputDecoration(
                    labelText: 'Item Name *',
                    hintText: widget.isShopping
                        ? 'e.g. USB-C Cable, Notebook, Shirt'
                        : 'e.g. Organic Honey, Millet',
                    isDense: true,
                    border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10)),
                  ),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: qtyCtrl,
                        keyboardType: TextInputType.number,
                        decoration: InputDecoration(
                          labelText: 'Qty',
                          hintText: '1',
                          isDense: true,
                          border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(10)),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      flex: 2,
                      child: TextField(
                        controller: specCtrl,
                        decoration: InputDecoration(
                          labelText: 'Size / Weight / Pack',
                          hintText: 'e.g. 500g, 1 Pack, Medium',
                          isDense: true,
                          border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(10)),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: brandCtrl,
                  decoration: InputDecoration(
                    labelText: 'Brand / Color / Notes (optional)',
                    hintText: 'e.g. Black, Amul, Medium size',
                    isDense: true,
                    border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10)),
                  ),
                ),
                const SizedBox(height: 16),
                SizedBox(
                  width: double.infinity,
                  height: 48,
                  child: ElevatedButton(
                    onPressed: () {
                      final name = nameCtrl.text.trim();
                      if (name.isEmpty) {
                        ScaffoldMessenger.of(modalCtx).showSnackBar(
                          const SnackBar(
                              content: Text('Please enter an item name')),
                        );
                        return;
                      }
                      final qtyVal = qtyCtrl.text.trim().isNotEmpty
                          ? qtyCtrl.text.trim()
                          : '1';
                      final spec = specCtrl.text.trim();
                      final pkgText = spec.isNotEmpty
                          ? (int.tryParse(qtyVal) != null &&
                                  int.parse(qtyVal) > 1
                              ? '$qtyVal × $spec'
                              : spec)
                          : '$qtyVal Qty';
                      final customId =
                          'custom_${DateTime.now().millisecondsSinceEpoch}';
                      final item = SelectedGroceryItem(
                        id: customId,
                        name: name,
                        category:
                            widget.isShopping ? 'Shopping' : 'Custom Item',
                        imageUrl: '',
                        emoji: widget.isShopping ? '🛍️' : '🛒',
                        package: pkgText,
                        qty: qtyVal,
                        brand: brandCtrl.text.trim(),
                      );
                      final currentW = GroceryCatalog.calculateTotalWeightKg(
                          _selectedMap.values);
                      if (currentW + item.estimatedWeightKg >
                          GroceryCatalog.maxTwoWheelerWeightKg) {
                        _showWeightLimitExceededDialog(
                          currentWeight: currentW,
                          attemptedWeight: currentW + item.estimatedWeightKg,
                          itemWeight: item.estimatedWeightKg,
                        );
                        return;
                      }
                      setState(() => _selectedMap[customId] = item);
                      Navigator.pop(modalCtx);
                    },
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF2563EB),
                      foregroundColor: Colors.white,
                      elevation: 0,
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12)),
                    ),
                    child: const Text(
                      'Add to List',
                      style:
                          TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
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

  Future<void> _saveAndRedirectToPostTask() async {
    if (_isSavingAndRedirecting || !mounted) return;
    _isSavingAndRedirecting = true;

    final totalW = GroceryCatalog.calculateTotalWeightKg(_selectedMap.values);
    if (totalW > GroceryCatalog.maxTwoWheelerWeightKg) {
      _showWeightLimitExceededDialog(
        currentWeight: totalW,
        attemptedWeight: totalW,
        itemWeight: 0,
      );
      _isSavingAndRedirecting = false;
      return;
    }

    final selectedList = _selectedMap.values.toList();
    if (widget.onSaveAndContinue != null) {
      if (selectedList.isEmpty) {
        _isSavingAndRedirecting = false;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Please add at least 1 item to continue.'),
          ),
        );
        return;
      }
      try {
        final updated =
            await widget.onSaveAndContinue!(context, selectedList);
        if (updated != null && mounted) {
          setState(() {
            _selectedMap
              ..clear()
              ..addEntries(updated.map((e) => MapEntry(e.id, e)));
          });
        }
      } finally {
        _isSavingAndRedirecting = false;
      }
      return;
    }

    if (Navigator.of(context).canPop()) {
      Navigator.of(context).pop(selectedList);
    } else {
      Navigator.of(context).pushReplacement(
        MaterialPageRoute(
          builder: (_) => PostTaskScreen(
            initialCategory: widget.isShopping ? 'shopping' : 'groceries',
            initialGroceryItems: selectedList,
          ),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final items = _filteredItems;
    final totalAdded = _selectedMap.length;
    final totalWeight = GroceryCatalog.calculateTotalWeightKg(_selectedMap.values);
    final weightProgress = (totalWeight / GroceryCatalog.maxTwoWheelerWeightKg).clamp(0.0, 1.0);
    final isNearLimit = totalWeight >= 16.0;
    final isOverLimit = totalWeight > GroceryCatalog.maxTwoWheelerWeightKg;

    return PopScope(
      canPop: widget.onSaveAndContinue != null,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        _saveAndRedirectToPostTask();
      },
      child: Scaffold(
        backgroundColor: const Color(0xFFF8FAFC),
        appBar: AppBar(
          backgroundColor: Colors.white,
          elevation: 0,
          scrolledUnderElevation: 1,
          titleSpacing: 0,
          centerTitle: false,
          title: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              widget.isShopping
                  ? 'Select Shopping Items'
                  : 'Select Grocery Items',
              style: const TextStyle(
                fontWeight: FontWeight.w800,
                fontSize: 17.5,
                color: Color(0xFF102A56),
              ),
            ),
          ),
          leading: IconButton(
            icon: const Icon(Icons.arrow_back_rounded, color: Color(0xFF102A56)),
            onPressed: widget.onSaveAndContinue != null
                ? () => Navigator.of(context).pop()
                : (_isSavingAndRedirecting ? null : _saveAndRedirectToPostTask),
          ),
        actions: [
          if (widget.stepLabel != null)
            Padding(
              padding: const EdgeInsets.only(right: 12),
              child: Center(
                child: Text(
                  widget.stepLabel!,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: Colors.grey.shade600,
                  ),
                ),
              ),
            )
          else if (totalAdded > 0)
            Padding(
              padding: const EdgeInsets.only(right: 12),
              child: Center(
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  decoration: BoxDecoration(
                    color: isOverLimit ? const Color(0xFFFEE2E2) : const Color(0xFFDCFCE7),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: isOverLimit ? const Color(0xFFFCA5A5) : const Color(0xFF86EFAC)),
                  ),
                  child: Text(
                    '$totalAdded · ${totalWeight.toStringAsFixed(1)} kg',
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                      color: isOverLimit ? const Color(0xFF991B1B) : const Color(0xFF166534),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
      body: Column(
        children: [
          // Vehicle capacity & Weight limit indicator
          Container(
            color: Colors.white,
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: isOverLimit
                    ? const Color(0xFFFEF2F2)
                    : (isNearLimit ? const Color(0xFFFFFBEB) : const Color(0xFFF0FDF4)),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: isOverLimit
                      ? const Color(0xFFFCA5A5)
                      : (isNearLimit ? const Color(0xFFFDE68A) : const Color(0xFFBBF7D0)),
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Expanded(
                        child: Row(
                          children: [
                            Text(
                              isOverLimit ? '⚠️' : '🛵',
                              style: const TextStyle(fontSize: 14),
                            ),
                            const SizedBox(width: 6),
                            Flexible(
                              child: Text(
                                'Bike / Scooty Capacity:',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                  color: isOverLimit
                                      ? const Color(0xFF991B1B)
                                      : (isNearLimit ? const Color(0xFF92400E) : const Color(0xFF166534)),
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        '${totalWeight.toStringAsFixed(1)} / 20.0 kg',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w800,
                          color: isOverLimit
                              ? const Color(0xFFDC2626)
                              : (isNearLimit ? const Color(0xFFD97706) : const Color(0xFF15803D)),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 5),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(4),
                    child: LinearProgressIndicator(
                      value: weightProgress,
                      minHeight: 5,
                      backgroundColor: const Color(0xFFE2E8F0),
                      valueColor: AlwaysStoppedAnimation<Color>(
                        isOverLimit
                            ? const Color(0xFFDC2626)
                            : (isNearLimit ? const Color(0xFFD97706) : const Color(0xFF16A34A)),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),

          // Search & Filters Header
          Container(
            color: Colors.white,
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Search field + Custom Item button
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _searchCtrl,
                        onChanged: (v) => setState(() => _searchQuery = v.trim()),
                        style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
                        decoration: InputDecoration(
                          hintText: widget.isShopping
                              ? 'Search shopping items (e.g. T-Shirt, Charger, Notebook...)'
                              : 'Search items (e.g. Methi, Palak, Milk, Atta...)',
                          hintStyle: const TextStyle(fontSize: 13, color: Color(0xFF94A3B8)),
                          prefixIcon: const Icon(Icons.search_rounded, color: Color(0xFF2563EB)),
                          suffixIcon: _searchQuery.isNotEmpty
                              ? IconButton(
                                  icon: const Icon(Icons.clear_rounded, size: 18),
                                  onPressed: () {
                                    _searchCtrl.clear();
                                    setState(() => _searchQuery = '');
                                  },
                                )
                              : null,
                          filled: true,
                          fillColor: const Color(0xFFF1F5F9),
                          contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                          isDense: true,
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(12),
                            borderSide: BorderSide.none,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    SizedBox(
                      height: 42,
                      child: OutlinedButton.icon(
                        onPressed: _openAddCustomItemSheet,
                        icon: const Icon(Icons.add_rounded, size: 17),
                        label: const Text(
                          'Custom',
                          style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
                        ),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: const Color(0xFF2563EB),
                          side: const BorderSide(color: Color(0xFFBFDBFE)),
                          backgroundColor: const Color(0xFFEFF6FF),
                          minimumSize: const Size(0, 42),
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),

                // Category chips
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: _catalogCategories.map((cat) {
                      final isSel = cat == _selectedCategory;
                      return Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: GestureDetector(
                          onTap: () => setState(() => _selectedCategory = cat),
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 150),
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                            decoration: BoxDecoration(
                              color: isSel ? const Color(0xFF2563EB) : const Color(0xFFF8FAFC),
                              borderRadius: BorderRadius.circular(20),
                              border: Border.all(
                                color: isSel ? const Color(0xFF2563EB) : const Color(0xFFE2E8F0),
                              ),
                            ),
                            child: Text(
                              cat,
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: isSel ? FontWeight.w700 : FontWeight.w500,
                                color: isSel ? Colors.white : const Color(0xFF475569),
                              ),
                            ),
                          ),
                        ),
                      );
                    }).toList(),
                  ),
                ),
              ],
            ),
          ),

          // Items list — one item card in one row
          Expanded(
            child: items.isEmpty
                ? Center(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        const Icon(Icons.search_off_rounded, size: 48, color: Color(0xFF94A3B8)),
                        const SizedBox(height: 10),
                        Text(
                          widget.isShopping
                              ? 'No shopping items found for "$_searchQuery"'
                              : 'No grocery items found for "$_searchQuery"',
                          style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: Color(0xFF64748B)),
                        ),
                      ],
                    ),
                  )
                : ListView.builder(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 88),
                    itemCount: items.length,
                    itemBuilder: (context, index) {
                      final item = items[index];
                      final isSelected = _selectedMap.containsKey(item.id);
                      final selectedInfo = _selectedMap[item.id];
                      final isEven = index.isEven;

                      return Container(
                        margin: const EdgeInsets.only(bottom: 10),
                        decoration: BoxDecoration(
                          color: isSelected
                              ? Colors.white
                              : (isEven
                                  ? const Color(0xFFEEF2FF)
                                  : const Color(0xFFFEF7EE)),
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(
                            color: isSelected
                                ? const Color(0xFF2563EB)
                                : (isEven
                                    ? const Color(0xFFC7D2FE)
                                    : const Color(0xFFFDE2C4)),
                            width: isSelected ? 1.5 : 1.0,
                          ),
                        ),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(16),
                          onTap: () => _openItemRequirementDialog(item),
                          child: Padding(
                            padding: const EdgeInsets.all(12),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.center,
                              children: [
                                // Crisp Item Product Image with emoji fallback
                                Container(
                                  width: 68,
                                  height: 68,
                                  decoration: BoxDecoration(
                                    color: Colors.white,
                                    borderRadius: BorderRadius.circular(14),
                                    border: Border.all(color: const Color(0xFFE2E8F0)),
                                  ),
                                  child: ClipRRect(
                                    borderRadius: BorderRadius.circular(13),
                                    child: Image.network(
                                      item.imageUrl,
                                      width: 68,
                                      height: 68,
                                      fit: BoxFit.cover,
                                      loadingBuilder: (_, child, prog) {
                                        if (prog == null) return child;
                                        return Container(
                                          color: item.bgColor,
                                          child: Center(
                                            child: Text(item.emoji,
                                                style: const TextStyle(fontSize: 28)),
                                          ),
                                        );
                                      },
                                      errorBuilder: (_, __, ___) => Container(
                                        color: item.bgColor,
                                        child: Center(
                                          child: Text(item.emoji,
                                              style: const TextStyle(fontSize: 28)),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 12),

                                // Item details (no cropped text)
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        item.name,
                                        style: const TextStyle(
                                          fontWeight: FontWeight.w800,
                                          fontSize: 15,
                                          color: Color(0xFF102A56),
                                          letterSpacing: -0.2,
                                          height: 1.25,
                                        ),
                                      ),
                                      const SizedBox(height: 4),
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                            horizontal: 8, vertical: 2),
                                        decoration: BoxDecoration(
                                          color: Colors.white.withValues(alpha: 0.9),
                                          borderRadius: BorderRadius.circular(6),
                                          border: Border.all(
                                              color: const Color(0xFFCBD5E1)),
                                        ),
                                        child: Text(
                                          item.category,
                                          style: const TextStyle(
                                            fontSize: 11,
                                            color: Color(0xFF475569),
                                            fontWeight: FontWeight.w700,
                                          ),
                                        ),
                                      ),
                                      if (isSelected && selectedInfo != null) ...[
                                        const SizedBox(height: 6),
                                        Container(
                                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                          decoration: BoxDecoration(
                                            color: const Color(0xFFF0FDF4),
                                            borderRadius: BorderRadius.circular(8),
                                            border: Border.all(color: const Color(0xFFBBF7D0)),
                                          ),
                                          child: Text(
                                            selectedInfo.requirementSummary,
                                            style: const TextStyle(
                                              fontSize: 11.5,
                                              fontWeight: FontWeight.w700,
                                              color: Color(0xFF15803D),
                                            ),
                                          ),
                                        ),
                                      ] else if (item.popularBrands.isNotEmpty) ...[
                                        const SizedBox(height: 5),
                                        Text(
                                          'Brands: ${item.popularBrands.join(', ')}',
                                          style: const TextStyle(
                                            fontSize: 11,
                                            color: Color(0xFF64748B),
                                            fontWeight: FontWeight.w500,
                                          ),
                                        ),
                                      ],
                                    ],
                                  ),
                                ),
                                const SizedBox(width: 8),

                                // Right action button
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                                  decoration: BoxDecoration(
                                    color: isSelected ? const Color(0xFFDCFCE7) : const Color(0xFFEFF6FF),
                                    borderRadius: BorderRadius.circular(10),
                                    border: Border.all(
                                      color: isSelected ? const Color(0xFF86EFAC) : const Color(0xFFBFDBFE),
                                    ),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(
                                        isSelected ? Icons.edit_rounded : Icons.add_rounded,
                                        size: 16,
                                        color: isSelected ? const Color(0xFF166534) : const Color(0xFF2563EB),
                                      ),
                                      const SizedBox(width: 4),
                                      Text(
                                        isSelected ? 'Edit' : 'Add',
                                        style: TextStyle(
                                          fontSize: 12,
                                          fontWeight: FontWeight.w800,
                                          color: isSelected ? const Color(0xFF166534) : const Color(0xFF2563EB),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),

      // Bottom Bar with "Save & Continue" button
      bottomNavigationBar: Container(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
        decoration: const BoxDecoration(
          color: Colors.white,
          border: Border(top: BorderSide(color: Color(0xFFE2E8F0))),
        ),
        child: SafeArea(
          top: false,
          child: SizedBox(
            width: double.infinity,
            height: 50,
            child: ElevatedButton.icon(
              onPressed: _isSavingAndRedirecting ? null : _saveAndRedirectToPostTask,
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF2563EB),
                foregroundColor: Colors.white,
                elevation: 0,
                minimumSize: const Size(double.infinity, 50),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
              ),
              icon: const Icon(Icons.check_circle_outline_rounded, size: 20),
              label: Text(
                totalAdded > 0 ? 'Save & Continue ($totalAdded Items · ${totalWeight.toStringAsFixed(1)} kg)' : 'Save & Continue',
                style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}
}
