import 'package:flutter/material.dart';
import 'package:latlong2/latlong.dart';
import '../../models/grocery_item.dart';
import '../../models/task.dart';
import '../../theme/app_theme.dart';
import 'grocery_shopping_price_breakdown_screen.dart';

/// Step 3 of 4 for Grocery & Shopping child categories:
/// Confirm Selected Items screen where the user reviews, edits/updates,
/// removes, or adds items, then taps "Confirm" to proceed to Pricing.
class GroceryShoppingConfirmItemsScreen extends StatefulWidget {
  final TaskCategory category;
  final String dropAddress;
  final LatLng dropLocation;
  final String storeName;
  final String pickupAddress;
  final LatLng pickupLocation;
  final double distanceKm;
  final List<SelectedGroceryItem> initialItems;
  final String? initialTitle;

  const GroceryShoppingConfirmItemsScreen({
    super.key,
    required this.category,
    required this.dropAddress,
    required this.dropLocation,
    required this.storeName,
    required this.pickupAddress,
    required this.pickupLocation,
    required this.distanceKm,
    required this.initialItems,
    this.initialTitle,
  });

  @override
  State<GroceryShoppingConfirmItemsScreen> createState() =>
      _GroceryShoppingConfirmItemsScreenState();
}

class _GroceryShoppingConfirmItemsScreenState
    extends State<GroceryShoppingConfirmItemsScreen> {
  late List<SelectedGroceryItem> _items;

  @override
  void initState() {
    super.initState();
    _items = widget.initialItems.map((e) => e.copyWith()).toList();
  }

  void _removeItem(int index) {
    final removed = _items[index];
    setState(() => _items.removeAt(index));
    ScaffoldMessenger.of(context).clearSnackBars();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('Removed ${removed.name}'),
        action: SnackBarAction(
          label: 'Undo',
          onPressed: () {
            if (!mounted) return;
            setState(() => _items.insert(index.clamp(0, _items.length), removed));
          },
        ),
        duration: const Duration(seconds: 3),
      ),
    );
  }

  void _editItem(int index) {
    final item = _items[index];
    final pkgCtrl = TextEditingController(text: item.package);
    final qtyCtrl =
        TextEditingController(text: item.qty.isNotEmpty ? item.qty : '1');
    final brandCtrl = TextEditingController(text: item.brand);

    // Check if catalog item exists for quick package presets
    GroceryCatalogItem? catalogItem;
    for (final c in GroceryCatalog.allItems) {
      if (c.id == item.id) {
        catalogItem = c;
        break;
      }
    }
    final presets = catalogItem?.effectivePackages ?? const <String>[];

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
                Row(
                  children: [
                    Text(item.emoji, style: const TextStyle(fontSize: 22)),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        'Edit ${item.name}',
                        style: const TextStyle(
                          fontSize: 16.5,
                          fontWeight: FontWeight.w700,
                          color: Color(0xFF0F172A),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                if (presets.isNotEmpty) ...[
                  const Text(
                    'Quick Pack Size',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: Color(0xFF475569),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: presets.map((p) {
                      final sel = pkgCtrl.text.trim() == p;
                      return GestureDetector(
                        onTap: () => setModalState(() => pkgCtrl.text = p),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 12, vertical: 6),
                          decoration: BoxDecoration(
                            color: sel
                                ? const Color(0xFF2563EB)
                                : const Color(0xFFF1F5F9),
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(
                              color: sel
                                  ? const Color(0xFF2563EB)
                                  : const Color(0xFFCBD5E1),
                            ),
                          ),
                          child: Text(
                            p,
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                              color: sel
                                  ? Colors.white
                                  : const Color(0xFF334155),
                            ),
                          ),
                        ),
                      );
                    }).toList(),
                  ),
                  const SizedBox(height: 12),
                ],
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: qtyCtrl,
                        keyboardType: TextInputType.number,
                        decoration: InputDecoration(
                          labelText: 'Quantity',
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
                        controller: pkgCtrl,
                        decoration: InputDecoration(
                          labelText: 'Pack / Weight / Size',
                          hintText: 'e.g. 1kg, 500ml, Medium',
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
                    labelText: 'Brand / Notes (optional)',
                    hintText: 'e.g. Amul, Tata, Black color',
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
                      final updated = item.copyWith(
                        package: pkgCtrl.text.trim(),
                        qty: qtyCtrl.text.trim().isNotEmpty
                            ? qtyCtrl.text.trim()
                            : '1',
                        brand: brandCtrl.text.trim(),
                      );
                      final otherWeight = _items
                          .asMap()
                          .entries
                          .where((e) => e.key != index)
                          .fold<double>(
                              0.0, (s, e) => s + e.value.estimatedWeightKg);
                      if (otherWeight + updated.estimatedWeightKg >
                          GroceryCatalog.maxTwoWheelerWeightKg) {
                        ScaffoldMessenger.of(modalCtx).showSnackBar(
                          const SnackBar(
                            content: Text(
                                'Total weight cannot exceed 20.0 kg for two-wheeler delivery.'),
                            backgroundColor: AppColors.danger,
                          ),
                        );
                        return;
                      }
                      setState(() => _items[index] = updated);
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
                      'Update Item',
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

  void _onConfirm() {
    if (_items.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Please keep at least 1 item or tap Add Items.'),
          backgroundColor: AppColors.danger,
        ),
      );
      return;
    }
    final totalW = GroceryCatalog.calculateTotalWeightKg(_items);
    if (totalW > GroceryCatalog.maxTwoWheelerWeightKg) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Please reduce total weight below 20.0 kg.'),
          backgroundColor: AppColors.danger,
        ),
      );
      return;
    }

    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => GroceryShoppingPriceBreakdownScreen(
          category: widget.category,
          dropAddress: widget.dropAddress,
          dropLocation: widget.dropLocation,
          storeName: widget.storeName,
          pickupAddress: widget.pickupAddress,
          pickupLocation: widget.pickupLocation,
          distanceKm: widget.distanceKm,
          selectedItems: _items,
          initialTitle: widget.initialTitle,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final totalWeight = GroceryCatalog.calculateTotalWeightKg(_items);
    final weightProgress =
        (totalWeight / GroceryCatalog.maxTwoWheelerWeightKg).clamp(0.0, 1.0);
    final isOverWeight = totalWeight > GroceryCatalog.maxTwoWheelerWeightKg;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        Navigator.of(context).pop(_items);
      },
      child: Scaffold(
        backgroundColor: const Color(0xFFF8FAFC),
        appBar: AppBar(
          backgroundColor: Colors.white,
          surfaceTintColor: Colors.white,
          elevation: 0,
          bottom: PreferredSize(
            preferredSize: const Size.fromHeight(1),
            child: Container(height: 1, color: const Color(0xFFE2E8F0)),
          ),
          leading: IconButton(
            icon:
                const Icon(Icons.arrow_back_rounded, color: Color(0xFF0F172A)),
            onPressed: () => Navigator.of(context).pop(_items),
          ),
          title: const Text(
            'Confirm Items',
            style: TextStyle(
              fontSize: 17.5,
              fontWeight: FontWeight.w700,
              color: Color(0xFF0F172A),
            ),
          ),
          actions: [
            Padding(
              padding: const EdgeInsets.only(right: 14),
              child: Center(
                child: Text(
                  'Step 3 of 4',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: Colors.grey.shade600,
                  ),
                ),
              ),
            ),
          ],
        ),
        body: Column(
          children: [
            // Route + Capacity Summary Strip
            Container(
              color: Colors.white,
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.storefront_rounded,
                          size: 16, color: Color(0xFF16A34A)),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          '${widget.storeName} → ${widget.dropAddress}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                            color: Color(0xFF334155),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        '${widget.distanceKm.toStringAsFixed(1)} km',
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: Color(0xFF2563EB),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        '${_items.length} ${_items.length == 1 ? 'Item' : 'Items'} Selected',
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          color: Color(0xFF0F172A),
                        ),
                      ),
                      Row(
                        children: [
                          Text(
                            '${totalWeight.toStringAsFixed(1)} / 20.0 kg',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: isOverWeight
                                  ? AppColors.danger
                                  : const Color(0xFF15803D),
                            ),
                          ),
                          const SizedBox(width: 10),
                          TextButton.icon(
                            onPressed: () => Navigator.of(context).pop(_items),
                            icon: const Icon(Icons.add_rounded, size: 16),
                            label: const Text(
                              'Add / Edit',
                              style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            style: TextButton.styleFrom(
                              foregroundColor: const Color(0xFF2563EB),
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 8, vertical: 4),
                              minimumSize: Size.zero,
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(4),
                    child: LinearProgressIndicator(
                      value: weightProgress,
                      minHeight: 5,
                      backgroundColor: const Color(0xFFE2E8F0),
                      valueColor: AlwaysStoppedAnimation<Color>(
                        isOverWeight
                            ? AppColors.danger
                            : const Color(0xFF16A34A),
                      ),
                    ),
                  ),
                ],
              ),
            ),

            const Divider(height: 1, color: Color(0xFFE2E8F0)),

            // Items List
            Expanded(
              child: _items.isEmpty
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(Icons.shopping_bag_outlined,
                                size: 46, color: Color(0xFF94A3B8)),
                            const SizedBox(height: 12),
                            const Text(
                              'No items in your list',
                              style: TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w700,
                                color: Color(0xFF0F172A),
                              ),
                            ),
                            const SizedBox(height: 6),
                            const Text(
                              'Tap below to select items for your order.',
                              style: TextStyle(
                                fontSize: 13,
                                color: Color(0xFF64748B),
                              ),
                            ),
                            const SizedBox(height: 16),
                            OutlinedButton.icon(
                              onPressed: () => Navigator.of(context).pop(_items),
                              style: OutlinedButton.styleFrom(
                                minimumSize: const Size(0, 44),
                              ),
                              icon: const Icon(Icons.add_rounded),
                              label: const Text('Select Items'),
                            ),
                          ],
                        ),
                      ),
                    )
                  : ListView.separated(
                      padding: const EdgeInsets.fromLTRB(16, 14, 16, 24),
                      itemCount: _items.length,
                      separatorBuilder: (_, __) => const SizedBox(height: 10),
                      itemBuilder: (context, index) {
                        final item = _items[index];
                        return Container(
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(color: const Color(0xFFE2E8F0)),
                          ),
                          child: Row(
                            children: [
                              Container(
                                width: 52,
                                height: 52,
                                decoration: BoxDecoration(
                                  color: const Color(0xFFF1F5F9),
                                  borderRadius: BorderRadius.circular(12),
                                ),
                                child: item.imageUrl.isNotEmpty
                                    ? ClipRRect(
                                        borderRadius: BorderRadius.circular(12),
                                        child: Image.network(
                                          item.imageUrl,
                                          fit: BoxFit.cover,
                                          errorBuilder: (_, __, ___) => Center(
                                            child: Text(item.emoji,
                                                style: const TextStyle(
                                                    fontSize: 24)),
                                          ),
                                        ),
                                      )
                                    : Center(
                                        child: Text(item.emoji,
                                            style:
                                                const TextStyle(fontSize: 24)),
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
                                        fontSize: 14.5,
                                        fontWeight: FontWeight.w700,
                                        color: Color(0xFF0F172A),
                                      ),
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                    const SizedBox(height: 3),
                                    Text(
                                      '${item.requirementSummary} · ${item.estimatedWeightKg.toStringAsFixed(1)} kg',
                                      style: const TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w600,
                                        color: Color(0xFF15803D),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              IconButton(
                                icon: const Icon(Icons.edit_outlined,
                                    size: 19, color: Color(0xFF2563EB)),
                                tooltip: 'Edit item',
                                onPressed: () => _editItem(index),
                              ),
                              IconButton(
                                icon: const Icon(Icons.delete_outline_rounded,
                                    size: 19, color: Color(0xFFDC2626)),
                                tooltip: 'Remove item',
                                onPressed: () => _removeItem(index),
                              ),
                            ],
                          ),
                        );
                      },
                    ),
            ),

            // Fixed Bottom Bar with Confirm Button
            Container(
              padding: EdgeInsets.fromLTRB(
                  16, 12, 16, MediaQuery.of(context).padding.bottom + 12),
              decoration: const BoxDecoration(
                color: Colors.white,
                border: Border(top: BorderSide(color: Color(0xFFE2E8F0))),
              ),
              child: SizedBox(
                width: double.infinity,
                height: 50,
                child: ElevatedButton(
                  onPressed: _items.isEmpty ? null : _onConfirm,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF2563EB),
                    foregroundColor: Colors.white,
                    disabledBackgroundColor: const Color(0xFF94A3B8),
                    elevation: 0,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  child: const Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text(
                        'Confirm',
                        style: TextStyle(
                          fontSize: 15.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      SizedBox(width: 8),
                      Icon(Icons.arrow_forward_rounded, size: 19),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
