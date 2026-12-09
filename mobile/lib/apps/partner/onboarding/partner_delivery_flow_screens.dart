import 'dart:io';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import '../../../core/services/partner_api_service.dart';
import '../../../providers/auth_provider.dart';
import '../../../services/storage_service.dart';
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

/// Delivery Step 2: Select Vehicle with 3D Icons (Bike & Scooty separate).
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
    return Theme(
      data: OnboardingPalette.themeOverlay(context),
      child: Scaffold(
        backgroundColor: OnboardingPalette.bg,
        appBar: AppBar(
          backgroundColor: OnboardingPalette.bg,
          title: const FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text('Select Vehicle', maxLines: 1, softWrap: false),
          ),
        ),
        body: Column(
          children: [
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(18, 10, 18, 24),
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 10, vertical: 5),
                    decoration: BoxDecoration(
                      color: OnboardingPalette.black,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: const Text(
                      'STEP 2 • DELIVERY VEHICLE',
                      style: TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w800,
                        color: Colors.white,
                        letterSpacing: 0.8,
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  const Text(
                    'Choose your vehicle',
                    style: TextStyle(
                      fontSize: 24,
                      fontWeight: FontWeight.w900,
                      color: OnboardingPalette.black,
                      letterSpacing: -0.5,
                    ),
                  ),
                  const SizedBox(height: 4),
                  const Text(
                    'Select the vehicle you will use for tasks.',
                    style: TextStyle(
                      fontSize: 13.5,
                      color: OnboardingPalette.subInk,
                    ),
                  ),
                  const SizedBox(height: 18),
                  ...PartnerVehicleChoice.all.map(_buildVehicleCard),
                ],
              ),
            ),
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
                  top: BorderSide(color: OnboardingPalette.border, width: 1),
                ),
              ),
              child: SizedBox(
                width: double.infinity,
                height: 54,
                child: ElevatedButton(
                  onPressed: _onContinue,
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Flexible(
                        child: Text(
                          'Continue with ${_selected.name}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      const SizedBox(width: 8),
                      const Icon(Icons.arrow_forward_rounded, size: 20),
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

  Widget _buildVehicleCard(PartnerVehicleChoice v) {
    final isSelected = _selected.id == v.id;
    return GestureDetector(
      onTap: () => setState(() => _selected = v),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOutCubic,
        margin: const EdgeInsets.only(bottom: 12),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
        decoration: BoxDecoration(
          color: OnboardingPalette.card,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(
            color:
                isSelected ? OnboardingPalette.black : OnboardingPalette.border,
            width: isSelected ? 2.2 : 1.2,
          ),
          boxShadow: isSelected
              ? const [
                  BoxShadow(
                    color: Color(0x18000000),
                    blurRadius: 12,
                    offset: Offset(0, 4),
                  ),
                ]
              : null,
        ),
        child: Row(
          children: [
            AnimatedScale(
              scale: isSelected ? 1.07 : 1.0,
              duration: const Duration(milliseconds: 180),
              child: Container(
                width: 80,
                height: 62,
                padding: const EdgeInsets.all(4),
                decoration: BoxDecoration(
                  color: OnboardingPalette.bg,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Image.asset(
                  v.imageAsset,
                  fit: BoxFit.contain,
                  errorBuilder: (_, __, ___) => const Icon(
                    Icons.two_wheeler_rounded,
                    size: 36,
                    color: OnboardingPalette.black,
                  ),
                ),
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    v.name,
                    style: const TextStyle(
                      fontSize: 16.5,
                      fontWeight: FontWeight.w800,
                      color: OnboardingPalette.black,
                      letterSpacing: -0.2,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    v.subtitle,
                    style: const TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w500,
                      color: OnboardingPalette.subInk,
                    ),
                  ),
                ],
              ),
            ),
            Icon(
              isSelected
                  ? Icons.radio_button_checked_rounded
                  : Icons.radio_button_off_rounded,
              color: isSelected
                  ? OnboardingPalette.black
                  : OnboardingPalette.border,
              size: 24,
            ),
          ],
        ),
      ),
    );
  }
}

/// Delivery Step 3: Partner Info + Camera Permission Live Photo.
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
          backgroundColor: OnboardingPalette.danger,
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
    return Theme(
      data: OnboardingPalette.themeOverlay(context),
      child: Scaffold(
        backgroundColor: OnboardingPalette.bg,
        appBar: AppBar(
          backgroundColor: OnboardingPalette.bg,
          title: const FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text('Partner Information', maxLines: 1, softWrap: false),
          ),
        ),
        body: Form(
          key: _formKey,
          child: Column(
            children: [
              Expanded(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(18, 10, 18, 24),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Container(
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: OnboardingPalette.card,
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(
                              color: OnboardingPalette.black, width: 1.4),
                        ),
                        child: Row(
                          children: [
                            Container(
                              width: 56,
                              height: 44,
                              padding: const EdgeInsets.all(4),
                              decoration: BoxDecoration(
                                color: OnboardingPalette.bg,
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: Image.asset(
                                widget.selectedVehicle.imageAsset,
                                fit: BoxFit.contain,
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  const Text(
                                    'SELECTED VEHICLE',
                                    style: TextStyle(
                                      fontSize: 10,
                                      fontWeight: FontWeight.w800,
                                      color: OnboardingPalette.subInk,
                                      letterSpacing: 0.7,
                                    ),
                                  ),
                                  Text(
                                    widget.selectedVehicle.name,
                                    style: const TextStyle(
                                      fontSize: 15.5,
                                      fontWeight: FontWeight.w800,
                                      color: OnboardingPalette.black,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 18),
                      TextFormField(
                        controller: _nameCtrl,
                        decoration: const InputDecoration(
                          labelText: 'Full Legal Name *',
                          prefixIcon: Icon(Icons.person_outline_rounded),
                        ),
                        validator: (v) => (v == null || v.trim().length < 2)
                            ? 'Enter your full name'
                            : null,
                      ),
                      const SizedBox(height: 12),
                      TextFormField(
                        controller: _phoneCtrl,
                        keyboardType: TextInputType.phone,
                        decoration: const InputDecoration(
                          labelText: 'Mobile Number *',
                          prefixIcon: Icon(Icons.phone_outlined),
                        ),
                        validator: (v) => (v == null || v.trim().length < 10)
                            ? 'Enter valid 10-digit mobile number'
                            : null,
                      ),
                      const SizedBox(height: 12),
                      TextFormField(
                        controller: _emailCtrl,
                        keyboardType: TextInputType.emailAddress,
                        decoration: const InputDecoration(
                          labelText: 'Email Address *',
                          prefixIcon: Icon(Icons.email_outlined),
                        ),
                        validator: (v) => (v == null || !v.contains('@'))
                            ? 'Enter a valid email address'
                            : null,
                      ),
                      const SizedBox(height: 12),
                      TextFormField(
                        controller: _addressCtrl,
                        maxLines: 2,
                        decoration: const InputDecoration(
                          labelText: 'Complete Residential Address *',
                          prefixIcon: Icon(Icons.location_on_outlined),
                        ),
                        validator: (v) => (v == null || v.trim().length < 8)
                            ? 'Enter complete address'
                            : null,
                      ),
                      const SizedBox(height: 12),
                      TextFormField(
                        controller: _pincodeCtrl,
                        keyboardType: TextInputType.number,
                        maxLength: 6,
                        decoration: const InputDecoration(
                          labelText: 'Pincode *',
                          prefixIcon: Icon(Icons.pin_drop_outlined),
                        ),
                        validator: (v) => (v == null || v.trim().length != 6)
                            ? 'Enter 6-digit pincode'
                            : null,
                      ),
                      const SizedBox(height: 14),
                      const Text(
                        'Live Selfie Verification *',
                        style: TextStyle(
                          fontSize: 14.5,
                          fontWeight: FontWeight.w800,
                          color: OnboardingPalette.black,
                        ),
                      ),
                      const SizedBox(height: 8),
                      InkWell(
                        onTap: _takeLivePhoto,
                        borderRadius: BorderRadius.circular(16),
                        child: Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(16),
                          decoration: BoxDecoration(
                            color: OnboardingPalette.card,
                            borderRadius: BorderRadius.circular(16),
                            border: Border.all(
                              color: _livePhoto != null
                                  ? OnboardingPalette.black
                                  : OnboardingPalette.border,
                              width: _livePhoto != null ? 2 : 1.2,
                            ),
                          ),
                          child: _livePhoto != null
                              ? Row(
                                  children: [
                                    ClipRRect(
                                      borderRadius: BorderRadius.circular(12),
                                      child: Image.file(
                                        File(_livePhoto!.path),
                                        width: 72,
                                        height: 72,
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
                                              fontWeight: FontWeight.w800,
                                              color: OnboardingPalette.black,
                                            ),
                                          ),
                                          SizedBox(height: 4),
                                          Text(
                                            'Tap to retake photo',
                                            style: TextStyle(
                                              fontSize: 12,
                                              color: OnboardingPalette.subInk,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                    const Icon(Icons.refresh_rounded,
                                        color: OnboardingPalette.black),
                                  ],
                                )
                              : Column(
                                  children: [
                                    Container(
                                      width: 52,
                                      height: 52,
                                      decoration: const BoxDecoration(
                                        color: OnboardingPalette.bg,
                                        shape: BoxShape.circle,
                                      ),
                                      child: const Icon(
                                        Icons.camera_front_rounded,
                                        color: OnboardingPalette.black,
                                        size: 26,
                                      ),
                                    ),
                                    const SizedBox(height: 10),
                                    const Text(
                                      'Capture Live Photo',
                                      style: TextStyle(
                                        fontSize: 14.5,
                                        fontWeight: FontWeight.w800,
                                        color: OnboardingPalette.black,
                                      ),
                                    ),
                                    const SizedBox(height: 3),
                                    const Text(
                                      'Camera permission required',
                                      style: TextStyle(
                                        fontSize: 12,
                                        color: OnboardingPalette.subInk,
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
                    top: BorderSide(color: OnboardingPalette.border, width: 1),
                  ),
                ),
                child: SizedBox(
                  width: double.infinity,
                  height: 54,
                  child: ElevatedButton(
                    onPressed: _onContinue,
                    child: const Text('Continue to Vehicle & KYC'),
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

  final _aadhaarCtrl = TextEditingController();
  final _panCtrl = TextEditingController();
  CapturedImageResult? _aadhaarFront;
  CapturedImageResult? _aadhaarBack;
  CapturedImageResult? _panFront;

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
    _aadhaarCtrl.dispose();
    _panCtrl.dispose();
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
          backgroundColor: OnboardingPalette.danger,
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
          backgroundColor: OnboardingPalette.danger,
        ),
      );
      return;
    }

    if (needsKyc &&
        (_aadhaarCtrl.text.trim().isEmpty ||
            _aadhaarFront == null ||
            _aadhaarBack == null ||
            _panCtrl.text.trim().isEmpty ||
            _panFront == null)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
              'Both Aadhaar Card (number, front & back) and PAN Card (number & front) are mandatory.'),
          backgroundColor: OnboardingPalette.danger,
        ),
      );
      return;
    }

    if (needsKyc) {
      final aErr = validateGovernmentIdNumber('aadhaar', _aadhaarCtrl.text);
      if (aErr != null) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(aErr), backgroundColor: OnboardingPalette.danger),
        );
        return;
      }
      final pErr = validateGovernmentIdNumber('pan', _panCtrl.text);
      if (pErr != null) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(pErr), backgroundColor: OnboardingPalette.danger),
        );
        return;
      }
    }

    if (!_locationConsent) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
              'Location tracking consent while using the app is mandatory for delivery dispatch & safety.'),
          backgroundColor: OnboardingPalette.danger,
        ),
      );
      return;
    }

    if (!_mvActDeclaration) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content:
              Text('Please accept the Motor Vehicles Act compliance declaration.'),
          backgroundColor: OnboardingPalette.danger,
        ),
      );
      return;
    }

    setState(() => _submitting = true);
    showPartnerAnimatedLoading(
      context,
      title: 'Submitting Vehicle Registration…',
      subtitle: 'Uploading MV Act 1988 documents, Aadhaar & PAN for review',
    );

    try {
      await StorageService.setBool('location_tracking_consent', true);
      if (!mounted) return;

      final auth = context.read<AuthProvider>();
      final aadhaarNumClean =
          _aadhaarCtrl.text.trim().replaceAll(RegExp(r'\s+'), '');
      final panNumClean =
          _panCtrl.text.trim().toUpperCase().replaceAll(RegExp(r'\s+'), '');

      if (needsKyc && _aadhaarFront != null && _panFront != null) {
        final scanA = await PartnerApiService.scanVerifyDocument(
          docType: 'aadhaar',
          docNumber: aadhaarNumClean,
          docImage: _aadhaarFront!.dataUri,
        );
        if (!mounted) return;
        if (scanA['ok'] == false) {
          Navigator.of(context, rootNavigator: true).pop();
          setState(() => _submitting = false);
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text((scanA['message'] ?? 'Aadhaar document mismatch').toString()),
              backgroundColor: OnboardingPalette.danger,
            ),
          );
          return;
        }
        final scanP = await PartnerApiService.scanVerifyDocument(
          docType: 'pan',
          docNumber: panNumClean,
          docImage: _panFront!.dataUri,
        );
        if (!mounted) return;
        if (scanP['ok'] == false) {
          Navigator.of(context, rootNavigator: true).pop();
          setState(() => _submitting = false);
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text((scanP['message'] ?? 'PAN document mismatch').toString()),
              backgroundColor: OnboardingPalette.danger,
            ),
          );
          return;
        }

        final kycOk = await auth.submitKyc(
          docType: 'aadhaar',
          docNumber: aadhaarNumClean,
          frontImagePath: _aadhaarFront!.path,
          backImagePath: _aadhaarBack?.path,
          panNumber: panNumClean,
          panFrontImagePath: _panFront!.path,
        );
        if (!mounted) return;
        if (!kycOk) {
          Navigator.of(context, rootNavigator: true).pop();
          setState(() => _submitting = false);
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(auth.error ?? 'KYC upload failed'),
              backgroundColor: OnboardingPalette.danger,
            ),
          );
          return;
        }
      }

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
        aadhaarNumber: aadhaarNumClean.isNotEmpty ? aadhaarNumClean : null,
        aadhaarFrontImage: _aadhaarFront?.dataUri,
        aadhaarBackImage: _aadhaarBack?.dataUri,
        panNumber: panNumClean.isNotEmpty ? panNumClean : null,
        panFrontImage: _panFront?.dataUri,
        locationConsent: _locationConsent,
      );

      await PartnerApiService.saveLocalPartnerState(
        category: 'delivery',
        subcategory: widget.selectedVehicle.id,
        status: 'pending',
        step: 'pending',
        address: widget.address,
      );
      await auth.refreshUser();
      if (!mounted) return;
      Navigator.of(context, rootNavigator: true).pop();
      setState(() => _submitting = false);

      Navigator.of(context).popUntil((r) => r.isFirst);
      if (mounted) {
        context.go('/partner-verification-pending', extra: 'Delivery Partner');
      }
    } catch (e) {
      if (!mounted) return;
      Navigator.of(context, rootNavigator: true).pop();
      setState(() => _submitting = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Submission failed: $e'),
          backgroundColor: OnboardingPalette.danger,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final user = context.watch<AuthProvider>().user;
    final needsKyc = !(user?.isKycVerified == true) &&
        (user?.kycStatus ?? '').toLowerCase() != 'pending';

    return Theme(
      data: OnboardingPalette.themeOverlay(context),
      child: Scaffold(
        backgroundColor: OnboardingPalette.bg,
        appBar: AppBar(
          backgroundColor: OnboardingPalette.bg,
          title: const FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              'Vehicle Registration & KYC',
              maxLines: 1,
              softWrap: false,
            ),
          ),
        ),
        body: Form(
          key: _formKey,
          child: Column(
            children: [
              Expanded(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(18, 10, 18, 28),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Container(
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: OnboardingPalette.card,
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(
                              color: OnboardingPalette.black, width: 1.4),
                        ),
                        child: const Row(
                          children: [
                            Icon(Icons.gavel_rounded,
                                color: OnboardingPalette.black),
                            SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                'Indian Motor Vehicles Act, 1988 & CMVR 1989 Compliance: DL, RC, Third-Party Insurance (s.146), and PUC (Rule 115) are mandatory.',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  color: OnboardingPalette.ink,
                                  height: 1.4,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 18),

                      // 1. Driving License
                      const _SectionHeading(
                          '1. Driving License (Section 3, MV Act 1988)'),
                      TextFormField(
                        controller: _dlNumberCtrl,
                        textCapitalization: TextCapitalization.characters,
                        decoration: const InputDecoration(
                          labelText: 'Driving License Number *',
                          hintText: 'e.g., MH1220210045812',
                        ),
                        validator: (v) => (v == null || v.trim().length < 8)
                            ? 'Enter valid DL number'
                            : null,
                      ),
                      const SizedBox(height: 10),
                      TextFormField(
                        controller: _dlExpiryCtrl,
                        decoration: const InputDecoration(
                          labelText: 'DL Valid Until (DD/MM/YYYY) *',
                          hintText: 'e.g., 15/08/2035',
                        ),
                        validator: (v) => (v == null || v.trim().isEmpty)
                            ? 'Enter DL expiry date'
                            : null,
                      ),
                      const SizedBox(height: 10),
                      _DocUploadTile(
                        label: 'Upload Driving License Photo *',
                        captured: _dlPhoto,
                        onTap: () async {
                          final res = await captureDocumentPhoto(context,
                              title: 'Driving License');
                          if (res != null && mounted) {
                            setState(() => _dlPhoto = res);
                          }
                        },
                      ),
                      const SizedBox(height: 18),

                      // 2. Vehicle RC
                      const _SectionHeading(
                          '2. Vehicle Registration Certificate (RC - s.39)'),
                      TextFormField(
                        controller: _rcNumberCtrl,
                        textCapitalization: TextCapitalization.characters,
                        decoration: const InputDecoration(
                          labelText: 'Vehicle Registration / RC Number *',
                          hintText: 'e.g., MH12AB1234',
                        ),
                        validator: (v) => (v == null || v.trim().length < 6)
                            ? 'Enter valid RC / Registration number'
                            : null,
                      ),
                      const SizedBox(height: 10),
                      TextFormField(
                        controller: _rcExpiryCtrl,
                        decoration: const InputDecoration(
                          labelText: 'RC Valid Until (DD/MM/YYYY) *',
                          hintText: 'e.g., 20/05/2034',
                        ),
                        validator: (v) => (v == null || v.trim().isEmpty)
                            ? 'Enter RC validity'
                            : null,
                      ),
                      const SizedBox(height: 10),
                      _DocUploadTile(
                        label: 'Upload Vehicle RC Photo *',
                        captured: _rcPhoto,
                        onTap: () async {
                          final res = await captureDocumentPhoto(context,
                              title: 'Vehicle RC Book / Smart Card');
                          if (res != null && mounted) {
                            setState(() => _rcPhoto = res);
                          }
                        },
                      ),
                      const SizedBox(height: 18),

                      // 3. Motor Insurance
                      const _SectionHeading(
                          '3. Motor Insurance Policy (s.146 MV Act)'),
                      TextFormField(
                        controller: _insuranceCtrl,
                        textCapitalization: TextCapitalization.characters,
                        decoration: const InputDecoration(
                          labelText: 'Insurance Policy Number *',
                          hintText: 'e.g., POL/2026/884120',
                        ),
                        validator: (v) => (v == null || v.trim().length < 5)
                            ? 'Enter valid Insurance Policy number'
                            : null,
                      ),
                      const SizedBox(height: 10),
                      TextFormField(
                        controller: _insuranceExpiryCtrl,
                        decoration: const InputDecoration(
                          labelText: 'Insurance Valid Until (DD/MM/YYYY) *',
                          hintText: 'e.g., 30/11/2027',
                        ),
                        validator: (v) => (v == null || v.trim().isEmpty)
                            ? 'Enter Insurance expiry date'
                            : null,
                      ),
                      const SizedBox(height: 10),
                      _DocUploadTile(
                        label: 'Upload Insurance Policy Copy *',
                        captured: _insurancePhoto,
                        onTap: () async {
                          final res = await captureDocumentPhoto(context,
                              title: 'Motor Insurance Policy');
                          if (res != null && mounted) {
                            setState(() => _insurancePhoto = res);
                          }
                        },
                      ),
                      const SizedBox(height: 18),

                      // 4. PUC Certificate
                      const _SectionHeading(
                          '4. Pollution Under Control (PUC - Rule 115)'),
                      TextFormField(
                        controller: _pucCtrl,
                        textCapitalization: TextCapitalization.characters,
                        decoration: const InputDecoration(
                          labelText: 'PUC Certificate Number *',
                          hintText: 'e.g., PUC-MH12-90412',
                        ),
                        validator: (v) => (v == null || v.trim().length < 4)
                            ? 'Enter PUC Certificate number'
                            : null,
                      ),
                      const SizedBox(height: 10),
                      TextFormField(
                        controller: _pucExpiryCtrl,
                        decoration: const InputDecoration(
                          labelText: 'PUC Valid Until (DD/MM/YYYY) *',
                          hintText: 'e.g., 12/06/2027',
                        ),
                        validator: (v) => (v == null || v.trim().isEmpty)
                            ? 'Enter PUC expiry date'
                            : null,
                      ),
                      const SizedBox(height: 10),
                      _DocUploadTile(
                        label: 'Upload PUC Certificate Photo *',
                        captured: _pucPhoto,
                        onTap: () async {
                          final res = await captureDocumentPhoto(context,
                              title: 'PUC Certificate');
                          if (res != null && mounted) {
                            setState(() => _pucPhoto = res);
                          }
                        },
                      ),

                      if (_isCommercialTransport) ...[
                        const SizedBox(height: 18),
                        const _SectionHeading(
                            '5. Commercial Permit & Fitness (s.56 & s.66 MV Act)'),
                        TextFormField(
                          controller: _permitCtrl,
                          textCapitalization: TextCapitalization.characters,
                          decoration: const InputDecoration(
                            labelText: 'Transport Permit Number *',
                          ),
                          validator: (v) => (v == null || v.trim().isEmpty)
                              ? 'Permit number required for commercial vehicles'
                              : null,
                        ),
                        const SizedBox(height: 10),
                        _DocUploadTile(
                          label: 'Upload Transport Permit Photo *',
                          captured: _permitPhoto,
                          onTap: () async {
                            final res = await captureDocumentPhoto(context,
                                title: 'Transport Permit');
                            if (res != null && mounted) {
                              setState(() => _permitPhoto = res);
                            }
                          },
                        ),
                        const SizedBox(height: 10),
                        TextFormField(
                          controller: _fitnessCtrl,
                          textCapitalization: TextCapitalization.characters,
                          decoration: const InputDecoration(
                            labelText: 'Fitness Certificate Number (Form 38) *',
                          ),
                          validator: (v) => (v == null || v.trim().isEmpty)
                              ? 'Fitness certificate required'
                              : null,
                        ),
                        const SizedBox(height: 10),
                        _DocUploadTile(
                          label: 'Upload Fitness Certificate Photo *',
                          captured: _fitnessPhoto,
                          onTap: () async {
                            final res = await captureDocumentPhoto(context,
                                title: 'Fitness Certificate');
                            if (res != null && mounted) {
                              setState(() => _fitnessPhoto = res);
                            }
                          },
                        ),
                      ],

                      if (needsKyc) ...[
                        const SizedBox(height: 18),
                        const _SectionHeading(
                            'Mandatory Identity KYC (Aadhaar + PAN)'),
                        TextFormField(
                          controller: _aadhaarCtrl,
                          keyboardType: TextInputType.number,
                          maxLength: 12,
                          decoration: const InputDecoration(
                            labelText: 'Aadhaar Card Number (12 digits) *',
                            counterText: '',
                          ),
                          validator: (v) => needsKyc
                              ? validateGovernmentIdNumber('aadhaar', v)
                              : null,
                        ),
                        const SizedBox(height: 10),
                        _DocUploadTile(
                          label: 'Upload Aadhaar Front Photo *',
                          captured: _aadhaarFront,
                          onTap: () async {
                            final res = await captureDocumentPhoto(context,
                                title: 'Aadhaar Front');
                            if (res != null && mounted) {
                              setState(() => _aadhaarFront = res);
                            }
                          },
                        ),
                        const SizedBox(height: 10),
                        _DocUploadTile(
                          label: 'Upload Aadhaar Back Photo *',
                          captured: _aadhaarBack,
                          onTap: () async {
                            final res = await captureDocumentPhoto(context,
                                title: 'Aadhaar Back');
                            if (res != null && mounted) {
                              setState(() => _aadhaarBack = res);
                            }
                          },
                        ),
                        const SizedBox(height: 14),
                        TextFormField(
                          controller: _panCtrl,
                          textCapitalization: TextCapitalization.characters,
                          maxLength: 10,
                          decoration: const InputDecoration(
                            labelText: 'PAN Card Number (10 chars) *',
                            counterText: '',
                          ),
                          validator: (v) => needsKyc
                              ? validateGovernmentIdNumber('pan', v)
                              : null,
                        ),
                        const SizedBox(height: 10),
                        _DocUploadTile(
                          label: 'Upload PAN Card Front Photo *',
                          captured: _panFront,
                          onTap: () async {
                            final res = await captureDocumentPhoto(context,
                                title: 'PAN Card Front');
                            if (res != null && mounted) {
                              setState(() => _panFront = res);
                            }
                          },
                        ),
                      ],

                      const SizedBox(height: 18),
                      Material(
                        color: OnboardingPalette.card,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(16),
                          side: const BorderSide(color: OnboardingPalette.border),
                        ),
                        clipBehavior: Clip.antiAlias,
                        child: Column(
                          children: [
                            SwitchListTile.adaptive(
                              activeThumbColor: OnboardingPalette.black,
                              value: _locationConsent,
                              onChanged: (v) =>
                                  setState(() => _locationConsent = v),
                              title: const Text(
                                'Location Tracking Consent (While Using App)',
                                style: TextStyle(
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w800,
                                  color: OnboardingPalette.black,
                                ),
                              ),
                              subtitle: const Text(
                                'Allow Workmate4u to track GPS location while using the app for live task dispatch & customer safety.',
                                style: TextStyle(
                                    fontSize: 12,
                                    color: OnboardingPalette.subInk),
                              ),
                            ),
                            const Divider(
                                height: 1, color: OnboardingPalette.border),
                            CheckboxListTile(
                              activeColor: OnboardingPalette.black,
                              value: _mvActDeclaration,
                              onChanged: (v) =>
                                  setState(() => _mvActDeclaration = v == true),
                              controlAffinity: ListTileControlAffinity.leading,
                              title: const Text(
                                'I declare that all submitted vehicle documents (DL, RC, Insurance, PUC) are genuine and valid under the Indian Motor Vehicles Act, 1988.',
                                style: TextStyle(
                                  fontSize: 12,
                                  height: 1.4,
                                  color: OnboardingPalette.ink,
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
                    top: BorderSide(color: OnboardingPalette.border, width: 1),
                  ),
                ),
                child: SizedBox(
                  width: double.infinity,
                  height: 54,
                  child: ElevatedButton(
                    onPressed: _submitting ? null : _submit,
                    child: const Text('Submit for Verification (24 Hours)'),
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

class _SectionHeading extends StatelessWidget {
  final String text;
  const _SectionHeading(this.text);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Text(
        text,
        style: const TextStyle(
          fontSize: 14.5,
          fontWeight: FontWeight.w800,
          color: OnboardingPalette.black,
        ),
      ),
    );
  }
}

class _DocUploadTile extends StatelessWidget {
  final String label;
  final CapturedImageResult? captured;
  final VoidCallback onTap;

  const _DocUploadTile({
    required this.label,
    required this.captured,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final done = captured != null;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
        decoration: BoxDecoration(
          color: OnboardingPalette.card,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: done ? OnboardingPalette.black : OnboardingPalette.border,
            width: done ? 1.8 : 1.2,
          ),
        ),
        child: Row(
          children: [
            Icon(
              done ? Icons.check_circle_rounded : Icons.upload_file_outlined,
              color: OnboardingPalette.black,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                done ? '$label (Uploaded)' : label,
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: done ? FontWeight.w800 : FontWeight.w600,
                  color: OnboardingPalette.black,
                ),
              ),
            ),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              decoration: BoxDecoration(
                color: done ? OnboardingPalette.black : OnboardingPalette.bg,
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(
                done ? 'Change' : 'Upload',
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w800,
                  color: done ? Colors.white : OnboardingPalette.black,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
