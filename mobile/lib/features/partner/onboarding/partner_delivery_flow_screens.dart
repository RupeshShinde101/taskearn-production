import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import '../services/partner_api_service.dart';
import '../../../shared/providers/auth_provider.dart';
import '../../../core/storage/storage_service.dart';
import '../../../core/theme/stitch_theme.dart';
import 'partner_onboarding_helpers.dart';

class PartnerVehicleChoice {
  final String id; // 'bike' | 'scooty' | 'rikshaw' | 'tempo' | 'truck'
  final String name;
  final String subtitle;
  final String imageAsset;
  final String serverLabel;

  const PartnerVehicleChoice({
    required this.id,
    required this.name,
    required this.subtitle,
    required this.imageAsset,
    required this.serverLabel,
  });

  static const List<PartnerVehicleChoice> all = [
    PartnerVehicleChoice(
      id: 'bike',
      name: 'Bike',
      subtitle: 'Shopping, Grocery & Bike Delivery',
      imageAsset: 'assets/images/vehicle_motorcycle_3d.png',
      serverLabel: 'Two Wheeler (Bike / Motorcycle)',
    ),
    PartnerVehicleChoice(
      id: 'scooty',
      name: 'Scooty',
      subtitle: 'Shopping, Grocery & Scooty Delivery',
      imageAsset: 'assets/images/popup_delivery_scooter_3d.png',
      serverLabel: 'Two Wheeler (Scooty / Scooter)',
    ),
    PartnerVehicleChoice(
      id: 'rikshaw',
      name: '3 Wheeler',
      subtitle: 'Auto / Rikshaw Delivery & Moving',
      imageAsset: 'assets/images/popup_rikshaw_3d.png',
      serverLabel: 'Three Wheeler (Auto / Rickshaw)',
    ),
    PartnerVehicleChoice(
      id: 'tempo',
      name: 'Tempo',
      subtitle: 'Mini Truck Goods & Shifting',
      imageAsset: 'assets/images/popup_delivery_tempo_3d.png',
      serverLabel: 'Commercial / Tempo / Pickup Truck',
    ),
    PartnerVehicleChoice(
      id: 'truck',
      name: '14ft Truck',
      subtitle: 'Large Moving & Heavy Transport',
      imageAsset: 'assets/images/popup_moving_truck_3d.png',
      serverLabel: 'Commercial / 14ft Moving Truck',
    ),
  ];
}

/// Delivery Step 2: Select Vehicle (Stitch Refined Cobalt design).
class PartnerVehicleSelectScreen extends StatefulWidget {
  const PartnerVehicleSelectScreen({super.key});

  @override
  State<PartnerVehicleSelectScreen> createState() =>
      _PartnerVehicleSelectScreenState();
}

class _PartnerVehicleSelectScreenState
    extends State<PartnerVehicleSelectScreen> {
  late PartnerVehicleChoice _selected;

  @override
  void initState() {
    super.initState();
    _selected = PartnerVehicleChoice.all.first;
  }

  Future<void> _onContinue() async {
    try {
      await PartnerApiService.selectPartnerCategory(
        partnerCategory: 'delivery',
        partnerSubcategory: _selected.id,
      );
      await PartnerApiService.saveLocalPartnerState(
        category: 'delivery',
        subcategory: _selected.id,
        step: 'delivery_info',
      );
    } catch (_) {}
    if (!mounted) return;
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => PartnerDeliveryInfoScreen(selectedVehicle: _selected),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final bottomPad = MediaQuery.of(context).padding.bottom;
    return Theme(
      data: partnerStitchThemeOverlay(context),
      child: Scaffold(
        backgroundColor: StitchColors.canvas,
        body: StitchMapCanvasBackground(
          child: Column(
            children: [
              const PartnerStitchHeader(
                title: 'Select Vehicle',
                showLogo: true,
              ),
              Expanded(
                child: ListView(
                  padding: EdgeInsets.fromLTRB(16, 16, 16, bottomPad + 32),
                  children: [
                    const StitchFadeSlideIn(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          PartnerStitchEyebrow(
                            label: 'Step 2 • Delivery Vehicle',
                          ),
                          SizedBox(height: 8),
                          Text(
                            'Choose your vehicle',
                            style: TextStyle(
                              fontSize: 28,
                              fontWeight: FontWeight.w700,
                              color: StitchColors.onSurface,
                              letterSpacing: -0.32,
                              height: 1.21,
                            ),
                          ),
                          SizedBox(height: 4),
                          Text(
                            'Select the vehicle you will use for tasks.',
                            style: TextStyle(
                              fontSize: 14,
                              color: StitchColors.onSurfaceVariant,
                              height: 1.43,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 16),
                    for (var i = 0; i < PartnerVehicleChoice.all.length; i++)
                      StitchFadeSlideIn(
                        delay: Duration(milliseconds: 35 * (i + 1)),
                        child: _buildVehicleCard(PartnerVehicleChoice.all[i]),
                      ),
                    const SizedBox(height: 8),
                    StitchFadeSlideIn(
                      delay: const Duration(milliseconds: 220),
                      child: PartnerStitchPrimaryButton(
                        label: 'Continue with ${_selected.name}',
                        trailingIcon: Icons.arrow_forward_rounded,
                        onPressed: _onContinue,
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
  }

  Widget _buildVehicleCard(PartnerVehicleChoice v) {
    final isSelected = _selected.id == v.id;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: StitchPressScale(
        pressedScale: 0.99,
        onTap: () => setState(() => _selected = v),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          curve: const Cubic(0.2, 0.0, 0.0, 1.0),
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: StitchColors.surfaceLowest,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: isSelected
                  ? StitchColors.primary
                  : StitchColors.outlineVariant,
              width: isSelected ? 2 : 1,
            ),
            boxShadow: StitchColors.softCardShadow,
          ),
          child: Row(
            children: [
              AnimatedScale(
                scale: isSelected ? 1.05 : 1.0,
                duration: const Duration(milliseconds: 160),
                curve: Curves.easeOutCubic,
                child: Container(
                  width: 64,
                  height: 56,
                  padding: const EdgeInsets.all(6),
                  decoration: BoxDecoration(
                    color: StitchColors.surfaceLow,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: StitchColors.outlineVariant),
                  ),
                  child: Image.asset(
                    v.imageAsset,
                    fit: BoxFit.contain,
                    errorBuilder: (_, __, ___) => const Icon(
                      Icons.two_wheeler_rounded,
                      size: 32,
                      color: StitchColors.primary,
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
                      v.name,
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                        color: isSelected
                            ? StitchColors.primary
                            : StitchColors.onSurface,
                        height: 1.35,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      v.subtitle,
                      style: const TextStyle(
                        fontSize: 13.5,
                        color: StitchColors.onSurfaceVariant,
                        height: 1.35,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              AnimatedContainer(
                duration: const Duration(milliseconds: 120),
                width: 20,
                height: 20,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: isSelected
                        ? StitchColors.primary
                        : StitchColors.outlineVariant,
                    width: 2,
                  ),
                ),
                alignment: Alignment.center,
                child: AnimatedScale(
                  scale: isSelected ? 1.0 : 0.0,
                  duration: const Duration(milliseconds: 140),
                  curve: Curves.easeOutBack,
                  child: Container(
                    width: 10,
                    height: 10,
                    decoration: const BoxDecoration(
                      color: StitchColors.primary,
                      shape: BoxShape.circle,
                    ),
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

/// Delivery Step 3: Partner Info + Live Selfie Verification (Stitch Refined Cobalt design).
class PartnerDeliveryInfoScreen extends StatefulWidget {
  final PartnerVehicleChoice selectedVehicle;

  const PartnerDeliveryInfoScreen({
    super.key,
    required this.selectedVehicle,
  });

  @override
  State<PartnerDeliveryInfoScreen> createState() =>
      _PartnerDeliveryInfoScreenState();
}

class _PartnerDeliveryInfoScreenState extends State<PartnerDeliveryInfoScreen> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _nameCtrl;
  late final TextEditingController _phoneCtrl;
  late final TextEditingController _emailCtrl;
  late final TextEditingController _addressCtrl;
  late final TextEditingController _pincodeCtrl;
  CapturedImageResult? _livePhoto;

  @override
  void initState() {
    super.initState();
    final user = context.read<AuthProvider>().user;
    _nameCtrl = TextEditingController(text: user?.name ?? '');
    _phoneCtrl = TextEditingController(text: user?.phone ?? '');
    _emailCtrl = TextEditingController(text: user?.email ?? '');
    _addressCtrl = TextEditingController(
      text: user?.partnerAddress ??
          StorageService.getString('partner_setup_address') ??
          '',
    );
    _pincodeCtrl = TextEditingController(
      text: user?.partnerPincode ??
          StorageService.getString('partner_setup_pincode') ??
          '',
    );
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _phoneCtrl.dispose();
    _emailCtrl.dispose();
    _addressCtrl.dispose();
    _pincodeCtrl.dispose();
    super.dispose();
  }

  Future<void> _takeLivePhoto() async {
    final res = await captureLivePhoto(context, frontCamera: true);
    if (res != null && mounted) {
      setState(() => _livePhoto = res);
    }
  }

  Future<void> _onContinue() async {
    if (!_formKey.currentState!.validate()) return;
    if (_livePhoto == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Please capture your live photo to continue.'),
          backgroundColor: StitchColors.error,
        ),
      );
      return;
    }

    await PartnerApiService.saveLocalPartnerState(
      category: 'delivery',
      subcategory: widget.selectedVehicle.id,
      step: 'vehicle_docs',
      address: _addressCtrl.text.trim(),
      pincode: _pincodeCtrl.text.trim(),
    );

    if (!mounted) return;
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => PartnerVehicleDocsScreen(
          selectedVehicle: widget.selectedVehicle,
          name: _nameCtrl.text.trim(),
          phone: _phoneCtrl.text.trim(),
          email: _emailCtrl.text.trim(),
          address:
              '${_addressCtrl.text.trim()}, PIN ${_pincodeCtrl.text.trim()}',
          livePhotoDataUri: _livePhoto!.dataUri,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final bottomPad = MediaQuery.of(context).padding.bottom;
    return Theme(
      data: partnerStitchThemeOverlay(context),
      child: Scaffold(
        backgroundColor: StitchColors.canvas,
        body: StitchMapCanvasBackground(
          child: Form(
            key: _formKey,
            child: Column(
              children: [
                const PartnerStitchHeader(
                  title: 'Partner Information',
                  showLogo: true,
                ),
                Expanded(
                  child: SingleChildScrollView(
                    padding: EdgeInsets.fromLTRB(16, 16, 16, bottomPad + 32),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // Selected Vehicle Summary Card
                        StitchFadeSlideIn(
                          child: PartnerStitchCard(
                            padding: const EdgeInsets.all(12),
                            borderColor:
                                StitchColors.primary.withValues(alpha: 0.5),
                            child: Row(
                              children: [
                                Container(
                                  width: 56,
                                  height: 48,
                                  padding: const EdgeInsets.all(4),
                                  decoration: BoxDecoration(
                                    color: StitchColors.surfaceLow,
                                    borderRadius: BorderRadius.circular(14),
                                    border: Border.all(
                                        color: StitchColors.outlineVariant),
                                  ),
                                  child: Image.asset(
                                    widget.selectedVehicle.imageAsset,
                                    fit: BoxFit.contain,
                                    errorBuilder: (_, __, ___) => const Icon(
                                      Icons.two_wheeler_rounded,
                                      color: StitchColors.primary,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      const Text(
                                        'Selected Vehicle',
                                        style: TextStyle(
                                          fontSize: 12,
                                          fontWeight: FontWeight.w600,
                                          color: StitchColors.onSurfaceVariant,
                                        ),
                                      ),
                                      Text(
                                        widget.selectedVehicle.name,
                                        style: const TextStyle(
                                          fontSize: 16,
                                          fontWeight: FontWeight.w600,
                                          color: StitchColors.primary,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                StitchPressScale(
                                  pressedScale: 0.95,
                                  onTap: () => Navigator.of(context).maybePop(),
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 10,
                                      vertical: 5,
                                    ),
                                    decoration: BoxDecoration(
                                      color: StitchColors.surfaceLow,
                                      borderRadius: BorderRadius.circular(999),
                                      border: Border.all(
                                        color: StitchColors.outlineVariant,
                                      ),
                                    ),
                                    child: const Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Icon(
                                          Icons.edit_outlined,
                                          size: 14,
                                          color: StitchColors.primary,
                                        ),
                                        SizedBox(width: 4),
                                        Text(
                                          'Change',
                                          style: TextStyle(
                                            fontSize: 12,
                                            fontWeight: FontWeight.w600,
                                            color: StitchColors.primary,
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
                        const SizedBox(height: 16),

                        // Personal Details Form Card
                        StitchFadeSlideIn(
                          delay: const Duration(milliseconds: 50),
                          child: PartnerStitchCard(
                            child: Column(
                              children: [
                                PartnerStitchLabeledField(
                                  label: 'Full Legal Name *',
                                  field: TextFormField(
                                    controller: _nameCtrl,
                                    decoration: const InputDecoration(
                                      hintText: 'Enter your full legal name',
                                      prefixIcon: Icon(
                                        Icons.person_outline_rounded,
                                        size: 20,
                                      ),
                                    ),
                                    validator: (v) =>
                                        (v == null || v.trim().length < 2)
                                            ? 'Enter your full name'
                                            : null,
                                  ),
                                ),
                                const SizedBox(height: 16),
                                PartnerStitchLabeledField(
                                  label: 'Mobile Number *',
                                  field: TextFormField(
                                    controller: _phoneCtrl,
                                    keyboardType: TextInputType.phone,
                                    inputFormatters: [
                                      FilteringTextInputFormatter.digitsOnly,
                                      LengthLimitingTextInputFormatter(10),
                                    ],
                                    style: const TextStyle(
                                      fontSize: 14,
                                      fontWeight: FontWeight.w500,
                                      fontFeatures: [
                                        FontFeature.tabularFigures()
                                      ],
                                    ),
                                    decoration: const InputDecoration(
                                      hintText: 'Enter 10-digit mobile number',
                                      prefixIcon: Icon(
                                        Icons.call_outlined,
                                        size: 20,
                                      ),
                                    ),
                                    validator: (v) =>
                                        (v == null || v.trim().length < 10)
                                            ? 'Enter valid 10-digit mobile number'
                                            : null,
                                  ),
                                ),
                                const SizedBox(height: 16),
                                PartnerStitchLabeledField(
                                  label: 'Email Address *',
                                  field: TextFormField(
                                    controller: _emailCtrl,
                                    keyboardType: TextInputType.emailAddress,
                                    decoration: const InputDecoration(
                                      hintText: 'Enter your email address',
                                      prefixIcon: Icon(
                                        Icons.mail_outline_rounded,
                                        size: 20,
                                      ),
                                    ),
                                    validator: (v) =>
                                        (v == null || !v.contains('@'))
                                            ? 'Enter a valid email address'
                                            : null,
                                  ),
                                ),
                                const SizedBox(height: 16),
                                PartnerStitchLabeledField(
                                  label: 'Complete Residential Address *',
                                  field: TextFormField(
                                    controller: _addressCtrl,
                                    maxLines: 2,
                                    decoration: const InputDecoration(
                                      hintText:
                                          'House / Flat No., Street, Landmark',
                                      prefixIcon: Icon(
                                        Icons.location_on_outlined,
                                        size: 20,
                                      ),
                                    ),
                                    validator: (v) =>
                                        (v == null || v.trim().length < 8)
                                            ? 'Enter complete address'
                                            : null,
                                  ),
                                ),
                                const SizedBox(height: 16),
                                PartnerStitchLabeledField(
                                  label: 'Pincode *',
                                  trailing: ValueListenableBuilder<
                                      TextEditingValue>(
                                    valueListenable: _pincodeCtrl,
                                    builder: (_, val, __) => Text(
                                      '${val.text.length}/6',
                                      style: const TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w500,
                                        color: StitchColors.onSurfaceVariant,
                                        fontFeatures: [
                                          FontFeature.tabularFigures()
                                        ],
                                      ),
                                    ),
                                  ),
                                  field: TextFormField(
                                    controller: _pincodeCtrl,
                                    keyboardType: TextInputType.number,
                                    inputFormatters: [
                                      FilteringTextInputFormatter.digitsOnly,
                                      LengthLimitingTextInputFormatter(6),
                                    ],
                                    style: const TextStyle(
                                      fontSize: 14,
                                      fontWeight: FontWeight.w500,
                                      fontFeatures: [
                                        FontFeature.tabularFigures()
                                      ],
                                    ),
                                    decoration: const InputDecoration(
                                      hintText: '6-digit area pincode',
                                      prefixIcon: Icon(
                                        Icons.pin_drop_outlined,
                                        size: 20,
                                      ),
                                    ),
                                    validator: (v) =>
                                        (v == null || v.trim().length != 6)
                                            ? 'Enter 6-digit pincode'
                                            : null,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(height: 16),

                        // Live Selfie Verification Card
                        StitchFadeSlideIn(
                          delay: const Duration(milliseconds: 100),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text(
                                'Live Selfie Verification *',
                                style: TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w600,
                                  color: StitchColors.primary,
                                ),
                              ),
                              const SizedBox(height: 8),
                              _livePhoto != null
                                  ? StitchPressScale(
                                      pressedScale: 0.99,
                                      onTap: _takeLivePhoto,
                                      child: PartnerStitchCard(
                                        padding: const EdgeInsets.all(14),
                                        borderColor: StitchColors.primary,
                                        borderWidth: 1.6,
                                        child: Row(
                                          children: [
                                            ClipRRect(
                                              borderRadius:
                                                  BorderRadius.circular(14),
                                              child: Image.file(
                                                File(_livePhoto!.path),
                                                width: 68,
                                                height: 68,
                                                fit: BoxFit.cover,
                                              ),
                                            ),
                                            const SizedBox(width: 14),
                                            const Expanded(
                                              child: Column(
                                                crossAxisAlignment:
                                                    CrossAxisAlignment.start,
                                                children: [
                                                  Text(
                                                    'Live Photo Captured',
                                                    style: TextStyle(
                                                      fontSize: 14.5,
                                                      fontWeight:
                                                          FontWeight.w600,
                                                      color:
                                                          StitchColors.primary,
                                                    ),
                                                  ),
                                                  SizedBox(height: 3),
                                                  Text(
                                                    'Tap to retake photo',
                                                    style: TextStyle(
                                                      fontSize: 12,
                                                      color: StitchColors
                                                          .onSurfaceVariant,
                                                    ),
                                                  ),
                                                ],
                                              ),
                                            ),
                                            Container(
                                              width: 36,
                                              height: 36,
                                              decoration: const BoxDecoration(
                                                color: StitchColors.surfaceLow,
                                                shape: BoxShape.circle,
                                              ),
                                              child: const Icon(
                                                Icons.refresh_rounded,
                                                color: StitchColors.primary,
                                                size: 18,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    )
                                  : PartnerStitchDashedBox(
                                      onTap: _takeLivePhoto,
                                      child: Column(
                                        children: [
                                          Container(
                                            width: 48,
                                            height: 48,
                                            decoration: BoxDecoration(
                                              color: StitchColors.surfaceLow,
                                              shape: BoxShape.circle,
                                              border: Border.all(
                                                color:
                                                    StitchColors.outlineVariant,
                                              ),
                                            ),
                                            child: const Icon(
                                              Icons.photo_camera_outlined,
                                              color: StitchColors.primary,
                                              size: 24,
                                            ),
                                          ),
                                          const SizedBox(height: 8),
                                          const Text(
                                            'Capture Live Photo',
                                            style: TextStyle(
                                              fontSize: 14,
                                              fontWeight: FontWeight.w600,
                                              color: StitchColors.primary,
                                            ),
                                          ),
                                          const SizedBox(height: 3),
                                          const Text(
                                            'Camera permission required',
                                            style: TextStyle(
                                              fontSize: 12,
                                              fontWeight: FontWeight.w600,
                                              color:
                                                  StitchColors.onSurfaceVariant,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 20),

                        // Primary CTA
                        StitchFadeSlideIn(
                          delay: const Duration(milliseconds: 140),
                          child: PartnerStitchPrimaryButton(
                            label: 'Continue to Vehicle & KYC',
                            trailingIcon: Icons.arrow_forward_rounded,
                            onPressed: _onContinue,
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

/// Delivery Step 4: Indian Motor Vehicles Act (1988) & CMVR (1989) Vehicle Registration,
/// Mandatory Documents (DL, RC, Motor Insurance, PUC, Permit/Fitness), User KYC, and Location Consent.
class PartnerVehicleDocsScreen extends StatefulWidget {
  final PartnerVehicleChoice selectedVehicle;
  final String name;
  final String phone;
  final String email;
  final String address;
  final String livePhotoDataUri;

  const PartnerVehicleDocsScreen({
    super.key,
    required this.selectedVehicle,
    required this.name,
    required this.phone,
    required this.email,
    required this.address,
    required this.livePhotoDataUri,
  });

  @override
  State<PartnerVehicleDocsScreen> createState() =>
      _PartnerVehicleDocsScreenState();
}

class _PartnerVehicleDocsScreenState extends State<PartnerVehicleDocsScreen> {
  final _formKey = GlobalKey<FormState>();
  final _dlNumberCtrl = TextEditingController();
  final _dlExpiryCtrl = TextEditingController();
  final _rcNumberCtrl = TextEditingController();
  final _rcExpiryCtrl = TextEditingController();
  final _insuranceCtrl = TextEditingController();
  final _insuranceExpiryCtrl = TextEditingController();
  final _pucCtrl = TextEditingController();
  final _pucExpiryCtrl = TextEditingController();
  final _permitCtrl = TextEditingController();
  final _fitnessCtrl = TextEditingController();

  CapturedImageResult? _dlPhoto;
  CapturedImageResult? _rcPhoto;
  CapturedImageResult? _insurancePhoto;
  CapturedImageResult? _pucPhoto;
  CapturedImageResult? _permitPhoto;
  CapturedImageResult? _fitnessPhoto;

  bool _locationConsent = true;
  bool _mvActDeclaration = false;
  bool _submitting = false;

  bool get _isCommercialTransport =>
      widget.selectedVehicle.id != 'bike' &&
      widget.selectedVehicle.id != 'scooty';

  @override
  void dispose() {
    _dlNumberCtrl.dispose();
    _dlExpiryCtrl.dispose();
    _rcNumberCtrl.dispose();
    _rcExpiryCtrl.dispose();
    _insuranceCtrl.dispose();
    _insuranceExpiryCtrl.dispose();
    _pucCtrl.dispose();
    _pucExpiryCtrl.dispose();
    _permitCtrl.dispose();
    _fitnessCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;
    final user = context.read<AuthProvider>().user;
    final needsKyc = !(user?.isKycVerified == true) &&
        (user?.kycStatus ?? '').toLowerCase() != 'pending';

    if (_dlPhoto == null ||
        _rcPhoto == null ||
        _insurancePhoto == null ||
        _pucPhoto == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
              'Please upload Driving License, RC, Motor Insurance, and PUC Certificate photos.'),
          backgroundColor: StitchColors.error,
        ),
      );
      return;
    }

    if (_isCommercialTransport &&
        (_permitPhoto == null || _fitnessPhoto == null)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
              'Commercial vehicles require Permit & Fitness Certificate photos under MV Act 1988.'),
          backgroundColor: StitchColors.error,
        ),
      );
      return;
    }

    if (!_locationConsent) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
              'Location tracking consent while using the app is mandatory for delivery dispatch & safety.'),
          backgroundColor: StitchColors.error,
        ),
      );
      return;
    }

    if (!_mvActDeclaration) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content:
              Text('Please accept the Motor Vehicles Act compliance declaration.'),
          backgroundColor: StitchColors.error,
        ),
      );
      return;
    }

    setState(() => _submitting = true);

    try {
      await StorageService.setBool('location_tracking_consent', true);
      if (!mounted) return;

      final auth = context.read<AuthProvider>();

      await PartnerApiService.submitVehicleVerification(
        vehicleType: widget.selectedVehicle.serverLabel,
        dlNumber: _dlNumberCtrl.text.trim().toUpperCase(),
        dlExpiry: _dlExpiryCtrl.text.trim(),
        rcNumber: _rcNumberCtrl.text.trim().toUpperCase(),
        rcExpiry: _rcExpiryCtrl.text.trim(),
        vehicleRegNumber: _rcNumberCtrl.text.trim().toUpperCase(),
        dlImage: _dlPhoto!.dataUri,
        rcImage: _rcPhoto!.dataUri,
        insuranceNumber: _insuranceCtrl.text.trim().toUpperCase(),
        insuranceExpiry: _insuranceExpiryCtrl.text.trim(),
        insuranceImage: _insurancePhoto!.dataUri,
        pucNumber: _pucCtrl.text.trim().toUpperCase(),
        pucExpiry: _pucExpiryCtrl.text.trim(),
        pucImage: _pucPhoto!.dataUri,
        permitNumber: _permitCtrl.text.trim().toUpperCase(),
        permitImage: _permitPhoto?.dataUri,
        fitnessNumber: _fitnessCtrl.text.trim().toUpperCase(),
        fitnessImage: _fitnessPhoto?.dataUri,
        name: widget.name,
        phone: widget.phone,
        email: widget.email,
        address: widget.address,
        livePhoto: widget.livePhotoDataUri,
        locationConsent: _locationConsent,
      );

      await PartnerApiService.saveLocalPartnerState(
        category: 'delivery',
        subcategory: widget.selectedVehicle.id,
        status: needsKyc ? 'none' : 'pending',
        step: needsKyc ? 'kyc' : 'pending',
        address: widget.address,
      );
      if (!mounted) return;
      setState(() => _submitting = false);

      if (needsKyc) {
        await context.push('/kyc');
        if (!mounted) return;
        await auth.refreshUser();
        final updatedKyc = (auth.user?.kycStatus ?? 'none').toLowerCase();
        if (updatedKyc == 'pending' ||
            updatedKyc == 'verified' ||
            updatedKyc == 'approved') {
          if (mounted) {
            context.go('/partner-verification-pending',
                extra: 'Delivery Partner');
          }
        }
        return;
      }

      await auth.refreshUser();
      if (mounted) {
        context.go('/partner-verification-pending', extra: 'Delivery Partner');
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _submitting = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Submission failed: $e'),
          backgroundColor: StitchColors.error,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final user = context.watch<AuthProvider>().user;
    final needsKyc = !(user?.isKycVerified == true) &&
        (user?.kycStatus ?? '').toLowerCase() != 'pending';
    final bottomPad = MediaQuery.of(context).padding.bottom;

    return Theme(
      data: partnerStitchThemeOverlay(context),
      child: Scaffold(
        backgroundColor: StitchColors.canvas,
        body: StitchMapCanvasBackground(
          child: Form(
            key: _formKey,
            child: Column(
              children: [
                const PartnerStitchHeader(
                  title: 'Vehicle Registration & KYC',
                  showLogo: true,
                ),
                Expanded(
                  child: SingleChildScrollView(
                    padding: EdgeInsets.fromLTRB(16, 16, 16, bottomPad + 32),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // Compliance Notice Banner
                        StitchFadeSlideIn(
                          child: PartnerStitchCard(
                            padding: const EdgeInsets.all(12),
                            borderColor: StitchColors.primaryContainer
                                .withValues(alpha: 0.4),
                            child: Row(
                              children: [
                                Container(
                                  width: 36,
                                  height: 36,
                                  decoration: BoxDecoration(
                                    color: StitchColors.surfaceLow,
                                    borderRadius: BorderRadius.circular(12),
                                    border: Border.all(
                                        color: StitchColors.outlineVariant),
                                  ),
                                  child: const Icon(
                                    Icons.gavel_rounded,
                                    color: StitchColors.primary,
                                    size: 20,
                                  ),
                                ),
                                const SizedBox(width: 12),
                                const Expanded(
                                  child: Text(
                                    'Indian Motor Vehicles Act, 1988 & CMVR 1989 Compliance: DL, RC, Third-Party Insurance (s.146), and PUC (Rule 115) are mandatory.',
                                    style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w600,
                                      color: StitchColors.onSurface,
                                      height: 1.38,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(height: 14),

                        // 1. Driving License
                        StitchFadeSlideIn(
                          delay: const Duration(milliseconds: 40),
                          child: _DocSectionCard(
                            title: '1. Driving License (Section 3, MV Act 1988)',
                            numberController: _dlNumberCtrl,
                            numberHint: 'Driving License Number *',
                            numberValidator: (v) =>
                                (v == null || v.trim().length < 8)
                                    ? 'Enter valid DL number'
                                    : null,
                            expiryController: _dlExpiryCtrl,
                            expiryHint: 'DL Valid Until (DD/MM/YYYY) *',
                            expiryValidator: (v) =>
                                (v == null || v.trim().isEmpty)
                                    ? 'Enter DL expiry date'
                                    : null,
                            uploadLabel: 'Upload Driving License Photo *',
                            captured: _dlPhoto,
                            onUpload: () async {
                              final res = await captureDocumentPhoto(context,
                                  title: 'Driving License');
                              if (res != null && mounted) {
                                setState(() => _dlPhoto = res);
                              }
                            },
                          ),
                        ),
                        const SizedBox(height: 14),

                        // 2. Vehicle Registration Certificate
                        StitchFadeSlideIn(
                          delay: const Duration(milliseconds: 70),
                          child: _DocSectionCard(
                            title:
                                '2. Vehicle Registration Certificate (RC - s.39)',
                            numberController: _rcNumberCtrl,
                            numberHint: 'Vehicle Registration / RC Number *',
                            numberValidator: (v) =>
                                (v == null || v.trim().length < 6)
                                    ? 'Enter valid RC / Registration number'
                                    : null,
                            expiryController: _rcExpiryCtrl,
                            expiryHint: 'RC Valid Until (DD/MM/YYYY) *',
                            expiryValidator: (v) =>
                                (v == null || v.trim().isEmpty)
                                    ? 'Enter RC validity'
                                    : null,
                            uploadLabel: 'Upload Vehicle RC Photo *',
                            captured: _rcPhoto,
                            onUpload: () async {
                              final res = await captureDocumentPhoto(context,
                                  title: 'Vehicle RC Book / Smart Card');
                              if (res != null && mounted) {
                                setState(() => _rcPhoto = res);
                              }
                            },
                          ),
                        ),
                        const SizedBox(height: 14),

                        // 3. Motor Insurance Policy
                        StitchFadeSlideIn(
                          delay: const Duration(milliseconds: 100),
                          child: _DocSectionCard(
                            title: '3. Motor Insurance Policy (s.146 MV Act)',
                            numberController: _insuranceCtrl,
                            numberHint: 'Insurance Policy Number *',
                            numberValidator: (v) =>
                                (v == null || v.trim().length < 5)
                                    ? 'Enter valid Insurance Policy number'
                                    : null,
                            expiryController: _insuranceExpiryCtrl,
                            expiryHint: 'Insurance Valid Until (DD/MM/YYYY) *',
                            expiryValidator: (v) =>
                                (v == null || v.trim().isEmpty)
                                    ? 'Enter Insurance expiry date'
                                    : null,
                            uploadLabel: 'Upload Insurance Policy Copy *',
                            captured: _insurancePhoto,
                            onUpload: () async {
                              final res = await captureDocumentPhoto(context,
                                  title: 'Motor Insurance Policy');
                              if (res != null && mounted) {
                                setState(() => _insurancePhoto = res);
                              }
                            },
                          ),
                        ),
                        const SizedBox(height: 14),

                        // 4. PUC Certificate
                        StitchFadeSlideIn(
                          delay: const Duration(milliseconds: 130),
                          child: _DocSectionCard(
                            title:
                                '4. Pollution Under Control (PUC - Rule 115)',
                            numberController: _pucCtrl,
                            numberHint: 'PUC Certificate Number *',
                            numberValidator: (v) =>
                                (v == null || v.trim().length < 4)
                                    ? 'Enter PUC Certificate number'
                                    : null,
                            expiryController: _pucExpiryCtrl,
                            expiryHint: 'PUC Valid Until (DD/MM/YYYY) *',
                            expiryValidator: (v) =>
                                (v == null || v.trim().isEmpty)
                                    ? 'Enter PUC expiry date'
                                    : null,
                            uploadLabel: 'Upload PUC Certificate Photo *',
                            captured: _pucPhoto,
                            onUpload: () async {
                              final res = await captureDocumentPhoto(context,
                                  title: 'PUC Certificate');
                              if (res != null && mounted) {
                                setState(() => _pucPhoto = res);
                              }
                            },
                          ),
                        ),

                        // 5. Commercial Permit & Fitness (if commercial vehicle)
                        if (_isCommercialTransport) ...[
                          const SizedBox(height: 14),
                          PartnerStitchCard(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Text(
                                  '5. Commercial Permit & Fitness (s.56 & s.66 MV Act)',
                                  style: TextStyle(
                                    fontSize: 16,
                                    fontWeight: FontWeight.w600,
                                    color: StitchColors.primary,
                                  ),
                                ),
                                const SizedBox(height: 12),
                                TextFormField(
                                  controller: _permitCtrl,
                                  textCapitalization:
                                      TextCapitalization.characters,
                                  decoration: const InputDecoration(
                                    hintText: 'Transport Permit Number *',
                                  ),
                                  validator: (v) =>
                                      (v == null || v.trim().isEmpty)
                                          ? 'Permit number required for commercial vehicles'
                                          : null,
                                ),
                                const SizedBox(height: 10),
                                _StitchDocUploadRow(
                                  label: 'Upload Transport Permit Photo *',
                                  captured: _permitPhoto,
                                  onTap: () async {
                                    final res = await captureDocumentPhoto(
                                        context,
                                        title: 'Transport Permit');
                                    if (res != null && mounted) {
                                      setState(() => _permitPhoto = res);
                                    }
                                  },
                                ),
                                const SizedBox(height: 12),
                                TextFormField(
                                  controller: _fitnessCtrl,
                                  textCapitalization:
                                      TextCapitalization.characters,
                                  decoration: const InputDecoration(
                                    hintText:
                                        'Fitness Certificate Number (Form 38) *',
                                  ),
                                  validator: (v) =>
                                      (v == null || v.trim().isEmpty)
                                          ? 'Fitness certificate required'
                                          : null,
                                ),
                                const SizedBox(height: 10),
                                _StitchDocUploadRow(
                                  label: 'Upload Fitness Certificate Photo *',
                                  captured: _fitnessPhoto,
                                  onTap: () async {
                                    final res = await captureDocumentPhoto(
                                        context,
                                        title: 'Fitness Certificate');
                                    if (res != null && mounted) {
                                      setState(() => _fitnessPhoto = res);
                                    }
                                  },
                                ),
                              ],
                            ),
                          ),
                        ],
                        const SizedBox(height: 14),

                        // Location Consent & Declaration Card
                        StitchFadeSlideIn(
                          delay: const Duration(milliseconds: 160),
                          child: PartnerStitchCard(
                            child: Column(
                              children: [
                                Row(
                                  children: [
                                    const Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            'Location Tracking Consent (While Using App)',
                                            style: TextStyle(
                                              fontSize: 14,
                                              fontWeight: FontWeight.w600,
                                              color: StitchColors.primary,
                                            ),
                                          ),
                                          SizedBox(height: 2),
                                          Text(
                                            'Allow WorkMate4U to track GPS location while using the app for live task dispatch & customer safety.',
                                            style: TextStyle(
                                              fontSize: 12,
                                              fontWeight: FontWeight.w500,
                                              color:
                                                  StitchColors.onSurfaceVariant,
                                              height: 1.35,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                    const SizedBox(width: 12),
                                    PartnerStitchSwitch(
                                      value: _locationConsent,
                                      onChanged: (v) =>
                                          setState(() => _locationConsent = v),
                                    ),
                                  ],
                                ),
                                const Padding(
                                  padding: EdgeInsets.symmetric(vertical: 12),
                                  child: Divider(
                                    height: 1,
                                    color: StitchColors.outlineVariant,
                                  ),
                                ),
                                InkWell(
                                  onTap: () => setState(() =>
                                      _mvActDeclaration = !_mvActDeclaration),
                                  borderRadius: BorderRadius.circular(10),
                                  child: Row(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      SizedBox(
                                        width: 24,
                                        height: 24,
                                        child: Checkbox(
                                          value: _mvActDeclaration,
                                          onChanged: (v) => setState(() =>
                                              _mvActDeclaration = v == true),
                                          materialTapTargetSize:
                                              MaterialTapTargetSize.shrinkWrap,
                                          visualDensity: VisualDensity.compact,
                                        ),
                                      ),
                                      const SizedBox(width: 10),
                                      const Expanded(
                                        child: Text(
                                          'I declare that all submitted vehicle documents (DL, RC, Insurance, PUC) are genuine and valid under the Indian Motor Vehicles Act, 1988.',
                                          style: TextStyle(
                                            fontSize: 12,
                                            fontWeight: FontWeight.w600,
                                            color: StitchColors.onSurface,
                                            height: 1.38,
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
                        const SizedBox(height: 20),

                        // Primary Submit CTA
                        StitchFadeSlideIn(
                          delay: const Duration(milliseconds: 190),
                          child: PartnerStitchPrimaryButton(
                            label: needsKyc
                                ? 'Submit & Continue'
                                : 'Submit for Verification (24 Hours)',
                            loading: _submitting,
                            trailingIcon: Icons.arrow_forward_rounded,
                            onPressed: _submit,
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

class _DocSectionCard extends StatelessWidget {
  final String title;
  final TextEditingController numberController;
  final String numberHint;
  final FormFieldValidator<String> numberValidator;
  final TextEditingController expiryController;
  final String expiryHint;
  final FormFieldValidator<String> expiryValidator;
  final String uploadLabel;
  final CapturedImageResult? captured;
  final VoidCallback onUpload;

  const _DocSectionCard({
    required this.title,
    required this.numberController,
    required this.numberHint,
    required this.numberValidator,
    required this.expiryController,
    required this.expiryHint,
    required this.expiryValidator,
    required this.uploadLabel,
    required this.captured,
    required this.onUpload,
  });

  @override
  Widget build(BuildContext context) {
    return PartnerStitchCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: const TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w600,
              color: StitchColors.primary,
            ),
          ),
          const SizedBox(height: 12),
          TextFormField(
            controller: numberController,
            textCapitalization: TextCapitalization.characters,
            decoration: InputDecoration(hintText: numberHint),
            validator: numberValidator,
          ),
          const SizedBox(height: 10),
          TextFormField(
            controller: expiryController,
            decoration: InputDecoration(hintText: expiryHint),
            validator: expiryValidator,
          ),
          const SizedBox(height: 10),
          _StitchDocUploadRow(
            label: uploadLabel,
            captured: captured,
            onTap: onUpload,
          ),
        ],
      ),
    );
  }
}

class _StitchDocUploadRow extends StatelessWidget {
  final String label;
  final CapturedImageResult? captured;
  final VoidCallback onTap;

  const _StitchDocUploadRow({
    required this.label,
    required this.captured,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final done = captured != null;
    return PartnerStitchDashedBox(
      onTap: onTap,
      showShadow: false,
      color: done ? StitchColors.accentMint : StitchColors.surfaceLow,
      borderColor: done
          ? StitchColors.accentMintInk.withValues(alpha: 0.45)
          : StitchColors.primaryContainer.withValues(alpha: 0.5),
      borderRadius: 14,
      strokeWidth: 1.2,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      child: Row(
        children: [
          Icon(
            done ? Icons.check_circle_rounded : Icons.upload_file_outlined,
            size: 18,
            color: done ? StitchColors.accentMintInk : StitchColors.primary,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              done ? '$label (Uploaded)' : label,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: done ? StitchColors.accentMintInk : StitchColors.primary,
              ),
            ),
          ),
          const SizedBox(width: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
            decoration: BoxDecoration(
              color: done ? StitchColors.primary : StitchColors.surfaceLowest,
              borderRadius: BorderRadius.circular(999),
              border: Border.all(
                color:
                    done ? StitchColors.primary : StitchColors.outlineVariant,
              ),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.04),
                  blurRadius: 3,
                  offset: const Offset(0, 1),
                ),
              ],
            ),
            child: Text(
              done ? 'Change' : 'Upload',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: done ? Colors.white : StitchColors.primary,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
