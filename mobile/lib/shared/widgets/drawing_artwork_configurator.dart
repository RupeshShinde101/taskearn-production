import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import '../models/drawing_booking_option.dart';
import '../../core/theme/stitch_theme.dart';

/// Full conditional customer artwork & live-event booking configurator for
/// `Drawing & Sketching` under `Professional` (Pune Artist Pricing Model).
class DrawingArtworkConfigurator extends StatefulWidget {
  final DrawingArtworkConfig config;
  final DrawingQuoteBreakdown quote;
  final ValueChanged<DrawingArtworkConfig> onChanged;
  final TextEditingController descriptionController;
  final TextEditingController deliveryAddressController;
  final TextEditingController pinController;
  final TextEditingController recipientController;
  final TextEditingController phoneController;
  final TextEditingController venueController;

  const DrawingArtworkConfigurator({
    super.key,
    required this.config,
    required this.quote,
    required this.onChanged,
    required this.descriptionController,
    required this.deliveryAddressController,
    required this.pinController,
    required this.recipientController,
    required this.phoneController,
    required this.venueController,
  });

  @override
  State<DrawingArtworkConfigurator> createState() =>
      _DrawingArtworkConfiguratorState();
}

class _DrawingArtworkConfiguratorState
    extends State<DrawingArtworkConfigurator> {
  final ImagePicker _picker = ImagePicker();

  DrawingArtworkConfig get _cfg => widget.config;

  Future<void> _pickReferencePhotos() async {
    try {
      final picked = await _picker.pickMultiImage(imageQuality: 85);
      if (!mounted || picked.isEmpty) return;
      final existing = List<DrawingReferencePhoto>.from(_cfg.referencePhotos);
      for (final x in picked) {
        existing.add(
          DrawingReferencePhoto(
            path: x.path,
            name: x.name,
            isPrimary: existing.isEmpty,
          ),
        );
      }
      widget.onChanged(
        _cfg.copyWith(referencePhotos: existing, noReferenceNeeded: false),
      );
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Unable to open gallery on this device.')),
      );
    }
  }

  Future<void> _pickSingleCameraPhoto() async {
    try {
      final picked = await _picker.pickImage(
        source: ImageSource.camera,
        imageQuality: 85,
      );
      if (!mounted || picked == null) return;
      final existing = List<DrawingReferencePhoto>.from(_cfg.referencePhotos);
      existing.add(
        DrawingReferencePhoto(
          path: picked.path,
          name: picked.name,
          isPrimary: existing.isEmpty,
        ),
      );
      widget.onChanged(
        _cfg.copyWith(referencePhotos: existing, noReferenceNeeded: false),
      );
    } catch (_) {}
  }

  Future<void> _replacePhoto(int index) async {
    try {
      final picked = await _picker.pickImage(
        source: ImageSource.gallery,
        imageQuality: 85,
      );
      if (!mounted || picked == null) return;
      final list = List<DrawingReferencePhoto>.from(_cfg.referencePhotos);
      list[index] = list[index].copyWith(path: picked.path, name: picked.name);
      widget.onChanged(_cfg.copyWith(referencePhotos: list));
    } catch (_) {}
  }

  void _markPrimary(int index) {
    final list = <DrawingReferencePhoto>[];
    for (int i = 0; i < _cfg.referencePhotos.length; i++) {
      list.add(_cfg.referencePhotos[i].copyWith(isPrimary: i == index));
    }
    widget.onChanged(_cfg.copyWith(referencePhotos: list));
  }

  void _removePhoto(int index) {
    final list = List<DrawingReferencePhoto>.from(_cfg.referencePhotos);
    final wasPrimary = list[index].isPrimary;
    list.removeAt(index);
    if (wasPrimary && list.isNotEmpty) {
      list[0] = list[0].copyWith(isPrimary: true);
    }
    widget.onChanged(_cfg.copyWith(referencePhotos: list));
  }

  void _previewPhoto(DrawingReferencePhoto photo) {
    showDialog(
      context: context,
      builder: (ctx) => Dialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        clipBehavior: Clip.antiAlias,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              color: StitchColors.surfaceLow,
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      photo.isPrimary
                          ? '${photo.name} (Primary Reference)'
                          : photo.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 13.5,
                        color: StitchColors.onSurface,
                      ),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close_rounded, size: 20),
                    onPressed: () => Navigator.pop(ctx),
                  ),
                ],
              ),
            ),
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 360),
              child: File(photo.path).existsSync()
                  ? Image.file(File(photo.path), fit: BoxFit.contain)
                  : const Padding(
                      padding: EdgeInsets.all(32),
                      child: Icon(Icons.image_outlined,
                          size: 64, color: StitchColors.primary),
                    ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildScreen1ServiceCard(),
        const SizedBox(height: 12),
        if (!_cfg.isLiveEvent) ...[
          _buildScreen2SpecificationsCard(),
          const SizedBox(height: 12),
          _buildScreen3ReferenceFramePackageCard(),
          const SizedBox(height: 12),
          _buildScreen4TimelineDeliveryCard(),
        ] else ...[
          _buildScreen5LiveEventCard(),
        ],
      ],
    );
  }

  // ══════════════════════════════════════════════════════════
  // SCREEN 1 — COMMISSION TYPE
  // ══════════════════════════════════════════════════════════
  Widget _buildScreen1ServiceCard() {
    final paperMedia = DrawingCommissionCatalog.mediaOptions
        .where((m) => !m.isCanvas)
        .toList();
    final canvasMedia = DrawingCommissionCatalog.mediaOptions
        .where((m) => m.isCanvas)
        .toList();

    return _SectionCard(
      stepLabel: '1. SELECT SERVICE',
      icon: Icons.palette_rounded,
      title: 'Commission Type',
      subtitle: 'Choose artwork commission or live event booking',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Main Category Segmented Switcher
          Container(
            padding: const EdgeInsets.all(4),
            decoration: BoxDecoration(
              color: StitchColors.surfaceLow,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: StitchColors.outlineVariant),
            ),
            child: Row(
              children: [
                Expanded(
                  child: _SegmentButton(
                    key: const Key('drawing_mode_commission'),
                    icon: Icons.brush_rounded,
                    label: 'Commissioned Artwork',
                    selected: !_cfg.isLiveEvent,
                    onTap: () => widget.onChanged(
                      _cfg.copyWith(
                        serviceCategory: DrawingServiceCategory.commission,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 4),
                Expanded(
                  child: _SegmentButton(
                    key: const Key('drawing_mode_event'),
                    icon: Icons.celebration_rounded,
                    label: 'Live Event Artist',
                    selected: _cfg.isLiveEvent,
                    onTap: () => widget.onChanged(
                      _cfg.copyWith(
                        serviceCategory: DrawingServiceCategory.liveEvent,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),

          if (!_cfg.isLiveEvent) ...[
            const _FieldLabel('Paper Media'),
            const SizedBox(height: 6),
            Wrap(
              spacing: 7,
              runSpacing: 7,
              children: paperMedia.map((m) {
                final selected = _cfg.mediaId == m.id;
                final startPrice = m.pricesBySize['a4'] ?? 1800;
                return _ChoicePill(
                  label: m.label,
                  badge: '₹${startPrice.toInt()} A4',
                  icon: m.icon,
                  selected: selected,
                  onTap: () {
                    final nextPack =
                        DrawingCommissionCatalog.defaultPackagingFor(
                      isCanvas: false,
                      sizeId: _cfg.paperSizeId,
                    );
                    widget.onChanged(
                      _cfg.copyWith(
                        mediaId: m.id,
                        packagingId: nextPack,
                        frameId: _cfg.frameId == 'floating_frame'
                            ? 'premium_wooden'
                            : _cfg.frameId,
                      ),
                    );
                  },
                );
              }).toList(),
            ),
            const SizedBox(height: 12),
            const _FieldLabel('Canvas Media'),
            const SizedBox(height: 6),
            Wrap(
              spacing: 7,
              runSpacing: 7,
              children: canvasMedia.map((m) {
                final selected = _cfg.mediaId == m.id;
                final startPrice = m.pricesBySize['8x10'] ?? 2500;
                return _ChoicePill(
                  label: m.label,
                  badge: 'from ₹${startPrice.toInt()}',
                  icon: m.icon,
                  selected: selected,
                  onTap: () {
                    final nextPack =
                        DrawingCommissionCatalog.defaultPackagingFor(
                      isCanvas: true,
                      sizeId: _cfg.canvasSizeId,
                    );
                    widget.onChanged(
                      _cfg.copyWith(
                        mediaId: m.id,
                        packagingId: nextPack,
                      ),
                    );
                  },
                );
              }).toList(),
            ),
          ] else ...[
            const _FieldLabel('Event Service'),
            const SizedBox(height: 6),
            Wrap(
              spacing: 7,
              runSpacing: 7,
              children: DrawingCommissionCatalog.eventTypes.map((ev) {
                final selected = _cfg.eventTypeId == ev.id;
                return _ChoicePill(
                  label: ev.label,
                  icon: ev.icon,
                  selected: selected,
                  onTap: () {
                    final pkgs = DrawingCommissionCatalog.packagesForEventType(
                        ev.id);
                    widget.onChanged(
                      _cfg.copyWith(
                        eventTypeId: ev.id,
                        eventPackageId: pkgs.first.id,
                      ),
                    );
                  },
                );
              }).toList(),
            ),
          ],
        ],
      ),
    );
  }

  // ══════════════════════════════════════════════════════════
  // SCREEN 2 — ARTWORK SPECIFICATIONS (Conditional Paper vs Canvas)
  // ══════════════════════════════════════════════════════════
  Widget _buildScreen2SpecificationsCard() {
    final isCanvas = _cfg.isCanvasMedia;
    final media = _cfg.selectedMedia;
    final sizeList = isCanvas
        ? DrawingCommissionCatalog.canvasSizes
        : DrawingCommissionCatalog.paperSizes;
    final detail = DrawingCommissionCatalog.detailById(_cfg.detailLevelId);
    final paperQuals =
        DrawingCommissionCatalog.paperQualitiesForMedia(media.id);

    return _SectionCard(
      stepLabel: '2. CONFIGURE YOUR ARTWORK',
      icon: Icons.tune_rounded,
      title: 'Artwork Specifications',
      subtitle: isCanvas
          ? 'Canvas sizes, subjects, finish & gesso prep'
          : 'Paper sizes, subjects, detailing & paper tier',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Size selector (Paper ONLY vs Canvas ONLY)
          _FieldLabel(
            isCanvas
                ? 'Canvas Size (${media.label})'
                : 'Paper Size (${media.label})',
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 7,
            runSpacing: 7,
            children: sizeList.map((sz) {
              final selected = _cfg.activeSizeId == sz.id;
              final price = media.pricesBySize[sz.id];
              return _ChoicePill(
                label: sz.label,
                badge: price != null ? '₹${price.toInt()}' : 'Quote',
                selected: selected,
                onTap: () {
                  final nextPack = DrawingCommissionCatalog.defaultPackagingFor(
                    isCanvas: isCanvas,
                    sizeId: sz.id,
                  );
                  if (isCanvas) {
                    widget.onChanged(
                      _cfg.copyWith(canvasSizeId: sz.id, packagingId: nextPack),
                    );
                  } else {
                    widget.onChanged(
                      _cfg.copyWith(paperSizeId: sz.id, packagingId: nextPack),
                    );
                  }
                },
              );
            }).toList(),
          ),
          if (DrawingCommissionCatalog.sizeById(
            _cfg.activeSizeId,
            isCanvas: isCanvas,
          ).isCustomManual) ...[
            const SizedBox(height: 6),
            const _InlineNote(
              icon: Icons.info_outline_rounded,
              text:
                  'A1 / Custom dimensions are quoted manually after reviewing reference photo & expected hours.',
              isWarning: true,
            ),
          ],
          const SizedBox(height: 14),

          // Number of Subjects
          const _FieldLabel('Number of Subjects'),
          const SizedBox(height: 6),
          Wrap(
            spacing: 7,
            runSpacing: 7,
            children: [
              for (int n = 1; n <= 5; n++)
                _ChoicePill(
                  label: n == 5 ? '5+ Subjects' : '$n ${n == 1 ? "Subject" : "Subjects"}',
                  badge: n == 1
                      ? 'Base'
                      : n == 2
                          ? '+40%'
                          : n == 3
                              ? '+75%'
                              : n == 4
                                  ? '+105%'
                                  : 'Manual',
                  selected: _cfg.subjectCount == n,
                  onTap: () => widget.onChanged(_cfg.copyWith(subjectCount: n)),
                ),
            ],
          ),
          const SizedBox(height: 14),

          // Detailing / Complexity
          const _FieldLabel('Artwork Complexity / Detailing'),
          const SizedBox(height: 6),
          Wrap(
            spacing: 7,
            runSpacing: 7,
            children: DrawingCommissionCatalog.detailLevels.map((lvl) {
              final selected = _cfg.detailLevelId == lvl.id;
              return _ChoicePill(
                label: lvl.label,
                selected: selected,
                onTap: () =>
                    widget.onChanged(_cfg.copyWith(detailLevelId: lvl.id)),
              );
            }).toList(),
          ),
          const SizedBox(height: 6),
          _InlineNote(
            icon: Icons.auto_fix_high_rounded,
            text: '${detail.label}: ${detail.description}',
          ),
          const SizedBox(height: 14),

          // Background
          const _FieldLabel('Background'),
          const SizedBox(height: 6),
          Wrap(
            spacing: 7,
            runSpacing: 7,
            children: DrawingCommissionCatalog.backgrounds.map((bg) {
              return _ChoicePill(
                label: bg.label,
                badge: bg.badge,
                selected: _cfg.backgroundId == bg.id,
                onTap: () =>
                    widget.onChanged(_cfg.copyWith(backgroundId: bg.id)),
              );
            }).toList(),
          ),
          const SizedBox(height: 10),

          // Extra Add-On Toggles (Pet + Lettering from Table 6)
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _ToggleChip(
                label: 'Add Pet to Portrait (+35%)',
                icon: Icons.pets_rounded,
                selected: _cfg.petAdded,
                onTap: () =>
                    widget.onChanged(_cfg.copyWith(petAdded: !_cfg.petAdded)),
              ),
              _ToggleChip(
                label: 'Custom Lettering / Date (+₹250)',
                icon: Icons.title_rounded,
                selected: _cfg.customLettering,
                onTap: () => widget.onChanged(
                  _cfg.copyWith(customLettering: !_cfg.customLettering),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),

          // Material Quality Upgrades (Conditional: Paper vs Canvas+Gesso)
          if (!isCanvas) ...[
            const _FieldLabel('Paper Quality Upgrade'),
            const SizedBox(height: 6),
            ...paperQuals.map((tier) {
              final selected = _cfg.paperQualityId == tier.id;
              return _OptionListTile(
                title: tier.label,
                subtitle: tier.spec,
                badge: tier.badge,
                selected: selected,
                onTap: () =>
                    widget.onChanged(_cfg.copyWith(paperQualityId: tier.id)),
              );
            }),
            if (media.id == 'watercolour')
              const Padding(
                padding: EdgeInsets.only(top: 4),
                child: _InlineNote(
                  icon: Icons.water_drop_rounded,
                  text:
                      'Watercolour uses suitable watercolour paper by default (ordinary cartridge paper is never used).',
                ),
              ),
          ] else ...[
            const _FieldLabel('Canvas Quality Tier'),
            const SizedBox(height: 6),
            Wrap(
              spacing: 7,
              runSpacing: 7,
              children: DrawingCommissionCatalog.canvasQualities.map((tier) {
                return _ChoicePill(
                  label: tier.label,
                  badge: tier.badge,
                  selected: _cfg.canvasQualityId == tier.id,
                  onTap: () => widget.onChanged(
                    _cfg.copyWith(canvasQualityId: tier.id),
                  ),
                );
              }).toList(),
            ),
            const SizedBox(height: 12),
            const _FieldLabel('Gesso Preparation'),
            const SizedBox(height: 6),
            Wrap(
              spacing: 7,
              runSpacing: 7,
              children: DrawingCommissionCatalog.gessoPreps.map((prep) {
                return _ChoicePill(
                  label: prep.label,
                  badge: prep.badge,
                  selected: _cfg.gessoPrepId == prep.id,
                  onTap: () =>
                      widget.onChanged(_cfg.copyWith(gessoPrepId: prep.id)),
                );
              }).toList(),
            ),
          ],
        ],
      ),
    );
  }

  // ══════════════════════════════════════════════════════════
  // SCREEN 3 — REFERENCE PHOTOS, FRAMING & PACKAGE
  // ══════════════════════════════════════════════════════════
  Widget _buildScreen3ReferenceFramePackageCard() {
    final isCanvas = _cfg.isCanvasMedia;
    final frameOptions = DrawingCommissionCatalog.frameOptionsFor(
      isCanvas: isCanvas,
      sizeId: _cfg.activeSizeId,
    );

    return _SectionCard(
      stepLabel: '3. REFERENCE, FRAMING & PACKAGE',
      icon: Icons.photo_library_outlined,
      title: 'References & Finishing',
      subtitle: 'Upload clear reference photos, frame & package',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const _FieldLabel('Custom Description & Instructions'),
          const SizedBox(height: 6),
          TextFormField(
            controller: widget.descriptionController,
            minLines: 2,
            maxLines: 4,
            style: const TextStyle(fontSize: 13.5, color: StitchColors.onSurface),
            decoration: _inputDecoration(
              'Pose, clothing, dress details, background preferences, names, dates...',
            ),
          ),
          const SizedBox(height: 14),

          // Reference Photos Upload
          Row(
            children: [
              const Expanded(
                child: _FieldLabel('Reference Photographs'),
              ),
              TextButton.icon(
                onPressed: _pickSingleCameraPhoto,
                icon: const Icon(Icons.camera_alt_outlined, size: 16),
                label: const Text('Camera', style: TextStyle(fontSize: 12)),
                style: TextButton.styleFrom(
                  foregroundColor: StitchColors.primary,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  minimumSize: Size.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          InkWell(
            onTap: _pickReferencePhotos,
            borderRadius: BorderRadius.circular(14),
            child: Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 14),
              decoration: BoxDecoration(
                color: StitchColors.surfaceLow,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: StitchColors.primaryContainer.withValues(alpha: 0.45),
                ),
              ),
              child: Row(
                children: [
                  Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      color: StitchColors.surfaceLowest,
                      borderRadius: BorderRadius.circular(11),
                      border: Border.all(color: StitchColors.outlineVariant),
                    ),
                    child: const Icon(
                      Icons.add_photo_alternate_rounded,
                      color: StitchColors.primary,
                      size: 21,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          _cfg.referencePhotos.isEmpty
                              ? 'Upload Reference Photo(s)'
                              : 'Add More Reference Photos (${_cfg.referencePhotos.length} selected)',
                          style: const TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w700,
                            color: StitchColors.onSurface,
                          ),
                        ),
                        const Text(
                          'Multiple photos supported • Tap to mark Primary or preview',
                          style: TextStyle(
                            fontSize: 11.5,
                            color: StitchColors.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const Icon(Icons.chevron_right_rounded,
                      color: StitchColors.primary),
                ],
              ),
            ),
          ),
          if (_cfg.referencePhotos.isNotEmpty) ...[
            const SizedBox(height: 10),
            SizedBox(
              height: 116,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: _cfg.referencePhotos.length,
                separatorBuilder: (_, __) => const SizedBox(width: 8),
                itemBuilder: (ctx, idx) {
                  final p = _cfg.referencePhotos[idx];
                  return Container(
                    width: 104,
                    decoration: BoxDecoration(
                      color: StitchColors.surfaceLowest,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: p.isPrimary
                            ? StitchColors.primary
                            : StitchColors.outlineVariant,
                        width: p.isPrimary ? 1.8 : 1,
                      ),
                    ),
                    child: Column(
                      children: [
                        Expanded(
                          child: GestureDetector(
                            onTap: () => _previewPhoto(p),
                            child: ClipRRect(
                              borderRadius: const BorderRadius.vertical(
                                top: Radius.circular(11),
                              ),
                              child: Stack(
                                fit: StackFit.expand,
                                children: [
                                  File(p.path).existsSync()
                                      ? Image.file(File(p.path),
                                          fit: BoxFit.cover)
                                      : const ColoredBox(
                                          color: StitchColors.surfaceLow,
                                          child: Icon(Icons.image_outlined,
                                              color: StitchColors.primary),
                                        ),
                                  if (p.isPrimary)
                                    Positioned(
                                      top: 4,
                                      left: 4,
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 6,
                                          vertical: 2,
                                        ),
                                        decoration: BoxDecoration(
                                          color: StitchColors.primary,
                                          borderRadius:
                                              BorderRadius.circular(999),
                                        ),
                                        child: const Text(
                                          'Primary',
                                          style: TextStyle(
                                            color: Colors.white,
                                            fontSize: 9.5,
                                            fontWeight: FontWeight.w700,
                                          ),
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ),
                        ),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                          children: [
                            IconButton(
                              tooltip: 'Set primary',
                              icon: Icon(
                                p.isPrimary
                                    ? Icons.star_rounded
                                    : Icons.star_border_rounded,
                                size: 17,
                                color: StitchColors.primary,
                              ),
                              constraints: const BoxConstraints(
                                  minWidth: 28, minHeight: 28),
                              padding: EdgeInsets.zero,
                              onPressed: () => _markPrimary(idx),
                            ),
                            IconButton(
                              tooltip: 'Replace photo',
                              icon: const Icon(Icons.swap_horiz_rounded,
                                  size: 17, color: StitchColors.onSurfaceVariant),
                              constraints: const BoxConstraints(
                                  minWidth: 28, minHeight: 28),
                              padding: EdgeInsets.zero,
                              onPressed: () => _replacePhoto(idx),
                            ),
                            IconButton(
                              tooltip: 'Remove photo',
                              icon: const Icon(Icons.delete_outline_rounded,
                                  size: 17, color: StitchColors.error),
                              constraints: const BoxConstraints(
                                  minWidth: 28, minHeight: 28),
                              padding: EdgeInsets.zero,
                              onPressed: () => _removePhoto(idx),
                            ),
                          ],
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),
          ] else ...[
            const SizedBox(height: 6),
            _ToggleChip(
              label: 'Conceptual / custom art (no portrait photo needed)',
              icon: Icons.draw_outlined,
              selected: _cfg.noReferenceNeeded,
              onTap: () => widget.onChanged(
                _cfg.copyWith(noReferenceNeeded: !_cfg.noReferenceNeeded),
              ),
            ),
          ],
          const SizedBox(height: 14),

          // Frame Requirements
          const _FieldLabel('Frame Requirement (Auto-matched Size)'),
          const SizedBox(height: 6),
          Wrap(
            spacing: 7,
            runSpacing: 7,
            children: frameOptions.map((f) {
              return _ChoicePill(
                label: f.label,
                badge: f.badge,
                selected: _cfg.frameId == f.id,
                onTap: () => widget.onChanged(_cfg.copyWith(frameId: f.id)),
              );
            }).toList(),
          ),
          if (!isCanvas && _cfg.frameId != 'none') ...[
            const SizedBox(height: 8),
            Row(
              children: [
                const Text(
                  'Glazing: ',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: StitchColors.onSurfaceVariant,
                  ),
                ),
                const SizedBox(width: 6),
                _ChoicePill(
                  label: 'Acrylic',
                  selected: _cfg.paperGlazing == 'acrylic',
                  onTap: () =>
                      widget.onChanged(_cfg.copyWith(paperGlazing: 'acrylic')),
                ),
                const SizedBox(width: 6),
                _ChoicePill(
                  label: 'Glass',
                  selected: _cfg.paperGlazing == 'glass',
                  onTap: () =>
                      widget.onChanged(_cfg.copyWith(paperGlazing: 'glass')),
                ),
              ],
            ),
            const SizedBox(height: 6),
            const _InlineNote(
              icon: Icons.verified_outlined,
              text:
                  'Includes backing board & hanging hardware. Frame price is itemised separately.',
            ),
          ],
          const SizedBox(height: 14),

          // Package Tier
          const _FieldLabel('Package Tier (Zero Double-Charging)'),
          const SizedBox(height: 6),
          _OptionListTile(
            title: 'Classic',
            subtitle:
                'Detailed artwork, standard material, no frame, basic protection',
            badge: '₹1,800 base',
            selected: _cfg.packageId == 'classic',
            onTap: () => widget.onChanged(_cfg.copyWith(packageId: 'classic')),
          ),
          _OptionListTile(
            title: 'Signature',
            subtitle:
                'Includes Premium material (+15%), Basic frame (₹850 allowance) & gift pack',
            badge: '+₹1,000',
            selected: _cfg.packageId == 'signature',
            onTap: () {
              widget.onChanged(
                _cfg.copyWith(
                  packageId: 'signature',
                  paperQualityId: !isCanvas && _cfg.paperQualityId == 'studio'
                      ? 'premium'
                      : _cfg.paperQualityId,
                  canvasQualityId:
                      isCanvas && _cfg.canvasQualityId == 'standard'
                          ? 'premium'
                          : _cfg.canvasQualityId,
                  frameId: _cfg.frameId == 'none' ? 'basic_black' : _cfg.frameId,
                ),
              );
            },
          ),
          _OptionListTile(
            title: 'Premium',
            subtitle:
                'Includes Realistic finish, Artist-grade material, ₹1,200 frame & premium pack',
            badge: '+₹2,000',
            selected: _cfg.packageId == 'premium',
            onTap: () {
              widget.onChanged(
                _cfg.copyWith(
                  packageId: 'premium',
                  detailLevelId:
                      (_cfg.detailLevelId == 'basic' ||
                              _cfg.detailLevelId == 'detailed')
                          ? 'realistic'
                          : _cfg.detailLevelId,
                  paperQualityId: !isCanvas ? 'archival' : _cfg.paperQualityId,
                  canvasQualityId:
                      isCanvas ? 'artist_grade' : _cfg.canvasQualityId,
                  frameId:
                      (_cfg.frameId == 'none' ||
                              _cfg.frameId == 'basic_black' ||
                              _cfg.frameId == 'basic_brown')
                          ? 'premium_wooden'
                          : _cfg.frameId,
                ),
              );
            },
          ),
        ],
      ),
    );
  }

  // ══════════════════════════════════════════════════════════
  // SCREEN 4 — TIMELINE & DELIVERY
  // ══════════════════════════════════════════════════════════
  Widget _buildScreen4TimelineDeliveryCard() {
    final isCanvas = _cfg.isCanvasMedia;
    final packList = DrawingCommissionCatalog.packagingOptionsFor(
      isCanvas: isCanvas,
      sizeId: _cfg.activeSizeId,
    );
    final delivList = DrawingCommissionCatalog.deliveryMethodsFor(
      isCanvas: isCanvas,
      sizeId: _cfg.activeSizeId,
    );

    return _SectionCard(
      stepLabel: '4. TIMELINE & DELIVERY',
      icon: Icons.local_shipping_outlined,
      title: 'Completion & Dispatch',
      subtitle: 'Working-day completion & separate courier estimate',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const _FieldLabel('Completion Speed'),
          const SizedBox(height: 6),
          Wrap(
            spacing: 7,
            runSpacing: 7,
            children: DrawingCommissionCatalog.speeds.map((sp) {
              return _ChoicePill(
                label: sp.label,
                badge: sp.note,
                selected: _cfg.speedId == sp.id,
                onTap: () => widget.onChanged(_cfg.copyWith(speedId: sp.id)),
              );
            }).toList(),
          ),
          const SizedBox(height: 8),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(11),
            decoration: BoxDecoration(
              color: StitchColors.accentMint,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: StitchColors.accentMintInk.withValues(alpha: 0.22),
              ),
            ),
            child: Row(
              children: [
                const Icon(Icons.schedule_rounded,
                    size: 18, color: StitchColors.accentMintInk),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Estimated Artwork Completion (Working Days)',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: StitchColors.accentMintInk,
                        ),
                      ),
                      Text(
                        widget.quote.completionEstimateWorkingDays,
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w800,
                          color: StitchColors.accentMintInk,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),

          const _FieldLabel('Packaging'),
          const SizedBox(height: 6),
          Wrap(
            spacing: 7,
            runSpacing: 7,
            children: packList.map((pk) {
              return _ChoicePill(
                label: pk.label,
                badge: pk.customCost ? 'Actual' : '₹${pk.price.toInt()}',
                selected: _cfg.packagingId == pk.id,
                onTap: () =>
                    widget.onChanged(_cfg.copyWith(packagingId: pk.id)),
              );
            }).toList(),
          ),
          const SizedBox(height: 14),

          const _FieldLabel('Delivery Method'),
          const SizedBox(height: 6),
          ...delivList.map((d) {
            return _OptionListTile(
              title: d.label,
              subtitle: '${d.subtitle} · ${d.deliveryDays}',
              badge: d.estPrice == 0 ? 'Free' : '₹${d.estPrice.toInt()}',
              selected: _cfg.deliveryMethodId == d.id,
              onTap: () =>
                  widget.onChanged(_cfg.copyWith(deliveryMethodId: d.id)),
            );
          }),

          if (_cfg.deliveryMethodId != 'studio_pickup') ...[
            const SizedBox(height: 10),
            const _FieldLabel('Delivery Details (PIN, Recipient & Contact)'),
            const SizedBox(height: 6),
            Row(
              children: [
                SizedBox(
                  width: 116,
                  child: TextFormField(
                    controller: widget.pinController,
                    keyboardType: TextInputType.number,
                    maxLength: 6,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                    decoration: _inputDecoration('PIN Code *').copyWith(
                      counterText: '',
                    ),
                    onChanged: (v) =>
                        widget.onChanged(_cfg.copyWith(deliveryPin: v)),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: TextFormField(
                    controller: widget.phoneController,
                    keyboardType: TextInputType.phone,
                    maxLength: 10,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                    decoration: _inputDecoration('Contact Phone *').copyWith(
                      counterText: '',
                    ),
                    onChanged: (v) =>
                        widget.onChanged(_cfg.copyWith(contactPhone: v)),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            TextFormField(
              controller: widget.recipientController,
              decoration: _inputDecoration('Recipient Full Name *'),
              onChanged: (v) =>
                  widget.onChanged(_cfg.copyWith(recipientName: v)),
            ),
            const SizedBox(height: 8),
            TextFormField(
              controller: widget.deliveryAddressController,
              minLines: 2,
              maxLines: 3,
              decoration: _inputDecoration('Full Delivery Address & Landmark *'),
              onChanged: (v) =>
                  widget.onChanged(_cfg.copyWith(deliveryAddress: v)),
            ),
          ],
          const SizedBox(height: 8),
          _InlineNote(
            icon: Icons.schedule_send_outlined,
            text:
                'Separate Delivery Timeline: ${widget.quote.deliveryEstimateTime}. Oil canvas dispatches only after drying.',
          ),
        ],
      ),
    );
  }

  // ══════════════════════════════════════════════════════════
  // SCREEN 5 — LIVE EVENT ARTIST BOOKING
  // ══════════════════════════════════════════════════════════
  Widget _buildScreen5LiveEventCard() {
    final packages =
        DrawingCommissionCatalog.packagesForEventType(_cfg.eventTypeId);
    final activePkg = DrawingCommissionCatalog.packageForEvent(
      _cfg.eventTypeId,
      _cfg.eventPackageId,
    );

    return _SectionCard(
      stepLabel: '5. EVENT ARTIST REQUIREMENTS',
      icon: Icons.event_available_rounded,
      title: 'Live Event Booking',
      subtitle: 'Packages, date, venue & solo-artist availability',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const _FieldLabel('Select Package'),
          const SizedBox(height: 6),
          ...packages.map((pkg) {
            return _OptionListTile(
              title: '${pkg.label} (${pkg.durationLabel})',
              subtitle: pkg.note,
              badge: '₹${pkg.startingPrice.toInt()}',
              selected: activePkg.id == pkg.id,
              onTap: () =>
                  widget.onChanged(_cfg.copyWith(eventPackageId: pkg.id)),
            );
          }),
          const SizedBox(height: 12),

          const _FieldLabel('Event Date & Venue Schedule'),
          const SizedBox(height: 6),
          Row(
            children: [
              Expanded(
                flex: 5,
                child: InkWell(
                  onTap: () async {
                    final now = DateTime.now();
                    final picked = await showDatePicker(
                      context: context,
                      initialDate: _cfg.eventDate.isBefore(now)
                          ? now
                          : _cfg.eventDate,
                      firstDate: now,
                      lastDate: now.add(const Duration(days: 365)),
                    );
                    if (picked != null) {
                      widget.onChanged(_cfg.copyWith(eventDate: picked));
                    }
                  },
                  borderRadius: BorderRadius.circular(12),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 10, vertical: 10),
                    decoration: BoxDecoration(
                      color: StitchColors.surfaceLow,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: StitchColors.outlineVariant),
                    ),
                    child: Row(
                      children: [
                        const Icon(Icons.calendar_today_rounded,
                            size: 15, color: StitchColors.primary),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            '${_cfg.eventDate.day}/${_cfg.eventDate.month}/${_cfg.eventDate.year}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontWeight: FontWeight.w700,
                              fontSize: 12.5,
                              color: StitchColors.onSurface,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                flex: 6,
                child: Container(
                  padding: const EdgeInsets.all(3),
                  decoration: BoxDecoration(
                    color: StitchColors.surfaceLow,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: StitchColors.outlineVariant),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: _SegmentButton(
                          icon: Icons.meeting_room_outlined,
                          label: 'Indoor',
                          selected: !_cfg.isOutdoorVenue,
                          onTap: () => widget.onChanged(
                            _cfg.copyWith(isOutdoorVenue: false),
                          ),
                        ),
                      ),
                      const SizedBox(width: 3),
                      Expanded(
                        child: _SegmentButton(
                          icon: Icons.park_outlined,
                          label: 'Outdoor',
                          selected: _cfg.isOutdoorVenue,
                          onTap: () => widget.onChanged(
                            _cfg.copyWith(isOutdoorVenue: true),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: TextFormField(
                  initialValue: _cfg.startTime,
                  decoration: _inputDecoration('Start Time'),
                  onChanged: (v) =>
                      widget.onChanged(_cfg.copyWith(startTime: v)),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: TextFormField(
                  initialValue: _cfg.endTime,
                  decoration: _inputDecoration('End Time'),
                  onChanged: (v) => widget.onChanged(_cfg.copyWith(endTime: v)),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          TextFormField(
            controller: widget.venueController,
            minLines: 2,
            maxLines: 3,
            decoration: _inputDecoration('Venue Address & Hall Name *'),
            onChanged: (v) =>
                widget.onChanged(_cfg.copyWith(venueAddress: v)),
          ),
          const SizedBox(height: 10),

          // Expected guests & Extra hours steppers
          Row(
            children: [
              Expanded(
                child: _StepperBox(
                  label: 'Expected Guests',
                  valueText: '${_cfg.expectedGuests}',
                  canDecrement: _cfg.expectedGuests > 20,
                  canIncrement: _cfg.expectedGuests < 2000,
                  onDecrement: () => widget.onChanged(
                    _cfg.copyWith(
                      expectedGuests:
                          (_cfg.expectedGuests - 20).clamp(10, 2000),
                    ),
                  ),
                  onIncrement: () => widget.onChanged(
                    _cfg.copyWith(
                      expectedGuests:
                          (_cfg.expectedGuests + 20).clamp(10, 2000),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _StepperBox(
                  label: 'Extra Hrs (+₹3k/hr)',
                  valueText: '+${_cfg.additionalHours}h',
                  canDecrement: _cfg.additionalHours > 0,
                  canIncrement: _cfg.additionalHours < 6,
                  onDecrement: () => widget.onChanged(
                    _cfg.copyWith(additionalHours: _cfg.additionalHours - 1),
                  ),
                  onIncrement: () => widget.onChanged(
                    _cfg.copyWith(additionalHours: _cfg.additionalHours + 1),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),

          // Event Add-Ons
          const _FieldLabel('Event Add-Ons'),
          const SizedBox(height: 6),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _ToggleChip(
                label: 'Colour Guest Portraits (+25%)',
                icon: Icons.color_lens_outlined,
                selected: _cfg.colourGuestPortraits,
                onTap: () => widget.onChanged(
                  _cfg.copyWith(
                    colourGuestPortraits: !_cfg.colourGuestPortraits,
                  ),
                ),
              ),
              _ToggleChip(
                label: 'Custom Event Branding (+₹1,000)',
                icon: Icons.badge_outlined,
                selected: _cfg.customEventBranding,
                onTap: () => widget.onChanged(
                  _cfg.copyWith(
                    customEventBranding: !_cfg.customEventBranding,
                  ),
                ),
              ),
              _ToggleChip(
                label: 'Outside Pune Travel (Actual cost)',
                icon: Icons.directions_car_outlined,
                selected: _cfg.outsidePuneTravel,
                onTap: () => widget.onChanged(
                  _cfg.copyWith(outsidePuneTravel: !_cfg.outsidePuneTravel),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          TextFormField(
            controller: widget.descriptionController,
            minLines: 2,
            maxLines: 3,
            decoration: _inputDecoration(
              'Event theme, setup time (${_cfg.setupTime}), special requests...',
            ),
          ),
          const SizedBox(height: 10),
          const _InlineNote(
            icon: Icons.info_outline_rounded,
            text:
                'Venue setup: table, chairs, safe workspace, lighting & permission required. Solo-artist capacity prevents overlapping date bookings.',
          ),
        ],
      ),
    );
  }

  InputDecoration _inputDecoration(String hint) {
    return InputDecoration(
      isDense: true,
      hintText: hint,
      hintStyle: const TextStyle(fontSize: 12.5, color: StitchColors.onSurfaceMuted),
      filled: true,
      fillColor: StitchColors.surfaceLow,
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: StitchColors.outlineVariant),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: StitchColors.outlineVariant),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: StitchColors.primary, width: 1.5),
      ),
    );
  }
}

class _SectionCard extends StatelessWidget {
  final String stepLabel;
  final IconData icon;
  final String title;
  final String subtitle;
  final Widget child;

  const _SectionCard({
    required this.stepLabel,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(15),
      decoration: BoxDecoration(
        color: StitchColors.surfaceLowest,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: StitchColors.outlineVariant),
        boxShadow: StitchColors.softCardShadow,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
            decoration: BoxDecoration(
              color: StitchColors.surfaceLow,
              borderRadius: BorderRadius.circular(999),
              border: Border.all(color: StitchColors.outlineVariant),
            ),
            child: Text(
              stepLabel,
              style: const TextStyle(
                fontSize: 10,
                fontWeight: FontWeight.w800,
                color: StitchColors.primary,
                letterSpacing: 0.4,
              ),
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  gradient: StitchColors.cobaltGradient,
                  borderRadius: BorderRadius.circular(11),
                ),
                child: Icon(icon, color: Colors.white, size: 19),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: const TextStyle(
                        fontSize: 15.5,
                        fontWeight: FontWeight.w800,
                        color: StitchColors.onSurface,
                      ),
                    ),
                    Text(
                      subtitle,
                      style: const TextStyle(
                        fontSize: 11.5,
                        color: StitchColors.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 12),
            child: Divider(height: 1, color: StitchColors.outlineVariant),
          ),
          child,
        ],
      ),
    );
  }
}

class _FieldLabel extends StatelessWidget {
  final String text;
  const _FieldLabel(this.text);

  @override
  Widget build(BuildContext context) {
    return Text(
      text,
      style: const TextStyle(
        fontSize: 12.5,
        fontWeight: FontWeight.w800,
        color: StitchColors.onSurface,
      ),
    );
  }
}

class _SegmentButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _SegmentButton({
    super.key,
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        padding: const EdgeInsets.symmetric(vertical: 9, horizontal: 6),
        decoration: BoxDecoration(
          gradient: selected ? StitchColors.cobaltGradient : null,
          color: selected ? null : Colors.transparent,
          borderRadius: BorderRadius.circular(11),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              icon,
              size: 15,
              color: selected ? Colors.white : StitchColors.onSurfaceVariant,
            ),
            const SizedBox(width: 5),
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                  color: selected ? Colors.white : StitchColors.onSurfaceVariant,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ChoicePill extends StatelessWidget {
  final String label;
  final String? badge;
  final IconData? icon;
  final bool selected;
  final VoidCallback onTap;

  const _ChoicePill({
    required this.label,
    this.badge,
    this.icon,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 140),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
        decoration: BoxDecoration(
          gradient: selected ? StitchColors.cobaltGradient : null,
          color: selected ? null : StitchColors.surfaceLow,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: selected
                ? StitchColors.primary
                : StitchColors.outlineVariant,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null) ...[
              Icon(
                icon,
                size: 14,
                color: selected ? Colors.white : StitchColors.primary,
              ),
              const SizedBox(width: 5),
            ],
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: selected ? Colors.white : StitchColors.onSurface,
                ),
              ),
            ),
            if (badge != null) ...[
              const SizedBox(width: 5),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: selected
                      ? Colors.white.withValues(alpha: 0.22)
                      : StitchColors.surfaceLowest,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  badge!,
                  style: TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w700,
                    color: selected ? Colors.white : StitchColors.primary,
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

class _OptionListTile extends StatelessWidget {
  final String title;
  final String subtitle;
  final String badge;
  final bool selected;
  final VoidCallback onTap;

  const _OptionListTile({
    required this.title,
    required this.subtitle,
    required this.badge,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 7),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            color: selected ? StitchColors.secondaryContainer.withValues(alpha: 0.45) : StitchColors.surfaceLow,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: selected
                  ? StitchColors.primary
                  : StitchColors.outlineVariant,
              width: selected ? 1.5 : 1.0,
            ),
          ),
          child: Row(
            children: [
              Icon(
                selected
                    ? Icons.radio_button_checked_rounded
                    : Icons.radio_button_off_rounded,
                size: 18,
                color: selected
                    ? StitchColors.primary
                    : StitchColors.onSurfaceMuted,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: StitchColors.onSurface,
                      ),
                    ),
                    const SizedBox(height: 1),
                    Text(
                      subtitle,
                      style: const TextStyle(
                        fontSize: 11,
                        color: StitchColors.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: selected
                      ? StitchColors.primary
                      : StitchColors.surfaceLowest,
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(
                    color: selected
                        ? StitchColors.primary
                        : StitchColors.outlineVariant,
                  ),
                ),
                child: Text(
                  badge,
                  style: TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w700,
                    color: selected ? Colors.white : StitchColors.primary,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ToggleChip extends StatelessWidget {
  final String label;
  final IconData icon;
  final bool selected;
  final VoidCallback onTap;

  const _ToggleChip({
    required this.label,
    required this.icon,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 140),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
        decoration: BoxDecoration(
          color: selected
              ? StitchColors.accentMint
              : StitchColors.surfaceLow,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: selected
                ? StitchColors.accentMintInk.withValues(alpha: 0.45)
                : StitchColors.outlineVariant,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              selected ? Icons.check_box_rounded : Icons.check_box_outline_blank_rounded,
              size: 16,
              color: selected
                  ? StitchColors.accentMintInk
                  : StitchColors.onSurfaceVariant,
            ),
            const SizedBox(width: 6),
            Icon(
              icon,
              size: 14,
              color: selected
                  ? StitchColors.accentMintInk
                  : StitchColors.primary,
            ),
            const SizedBox(width: 5),
            Flexible(
              child: Text(
                label,
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                  color: selected
                      ? StitchColors.accentMintInk
                      : StitchColors.onSurface,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _InlineNote extends StatelessWidget {
  final IconData icon;
  final String text;
  final bool isWarning;

  const _InlineNote({
    required this.icon,
    required this.text,
    this.isWarning = false,
  });

  @override
  Widget build(BuildContext context) {
    final bg = isWarning ? StitchColors.accentPeach : StitchColors.surfaceLow;
    final fg =
        isWarning ? StitchColors.accentPeachInk : StitchColors.onSurfaceVariant;
    final border = isWarning
        ? StitchColors.accentPeachInk.withValues(alpha: 0.30)
        : StitchColors.outlineVariant;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: border),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 15, color: fg),
          const SizedBox(width: 7),
          Expanded(
            child: Text(
              text,
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: fg,
                height: 1.3,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _StepperBox extends StatelessWidget {
  final String label;
  final String valueText;
  final bool canDecrement;
  final bool canIncrement;
  final VoidCallback onDecrement;
  final VoidCallback onIncrement;

  const _StepperBox({
    required this.label,
    required this.valueText,
    required this.canDecrement,
    required this.canIncrement,
    required this.onDecrement,
    required this.onIncrement,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: StitchColors.surfaceLow,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: StitchColors.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: const TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              color: StitchColors.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 6),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              _MiniBtn(
                icon: Icons.remove_rounded,
                enabled: canDecrement,
                onTap: onDecrement,
              ),
              Text(
                valueText,
                style: const TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w800,
                  color: StitchColors.onSurface,
                ),
              ),
              _MiniBtn(
                icon: Icons.add_rounded,
                enabled: canIncrement,
                onTap: onIncrement,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _MiniBtn extends StatelessWidget {
  final IconData icon;
  final bool enabled;
  final VoidCallback onTap;

  const _MiniBtn({
    required this.icon,
    required this.enabled,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: enabled ? onTap : null,
      child: Container(
        width: 28,
        height: 28,
        decoration: BoxDecoration(
          color: enabled ? StitchColors.surfaceLowest : StitchColors.surfaceLow,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: StitchColors.outlineVariant),
        ),
        child: Icon(
          icon,
          size: 16,
          color: enabled ? StitchColors.primary : StitchColors.onSurfaceMuted,
        ),
      ),
    );
  }
}
