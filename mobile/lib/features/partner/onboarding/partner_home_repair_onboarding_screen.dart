import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import '../services/partner_api_service.dart';
import '../../../shared/providers/auth_provider.dart';
import '../../../core/storage/storage_service.dart';
import 'partner_onboarding_helpers.dart';

/// Home & Repair Step 2: Partner Info, Address, Mobile, Email, Identity Document Upload,
/// and Live Photo Confirmation — dispatched to WorkmateAdmin for 24-hour verification.
class PartnerHomeRepairOnboardingScreen extends StatefulWidget {
  final String partnerCategory; // 'home' | 'repair'
  final PartnerSubOption serviceOption;

  const PartnerHomeRepairOnboardingScreen({
    super.key,
    required this.partnerCategory,
    required this.serviceOption,
  });

  @override
  State<PartnerHomeRepairOnboardingScreen> createState() =>
      _PartnerHomeRepairOnboardingScreenState();
}

class _PartnerHomeRepairOnboardingScreenState
    extends State<PartnerHomeRepairOnboardingScreen> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _nameCtrl;
  late final TextEditingController _phoneCtrl;
  final _altPhoneCtrl = TextEditingController();
  late final TextEditingController _emailCtrl;
  late final TextEditingController _addressCtrl;
  late final TextEditingController _pincodeCtrl;
  final _aadhaarCtrl = TextEditingController();
  final _panCtrl = TextEditingController();
  final _notesCtrl = TextEditingController();

  CapturedImageResult? _aadhaarFront;
  CapturedImageResult? _aadhaarBack;
  CapturedImageResult? _panFront;
  CapturedImageResult? _livePhoto;
  bool _photoConfirmed = false;
  bool _declarationAccepted = false;
  bool _submitting = false;
  bool _scanningDoc = false;
  String? _scanStatusMessage;
  bool _scanMismatch = false;
  final Set<String> _garageVehicleTypes = {'bike', 'scooty', 'car'};

  bool get _isGarage =>
      widget.serviceOption.id == 'garage' || widget.serviceOption.id == 'vehicle';
  bool _aadhaarScanPassed = false;
  bool _panScanPassed = false;

  bool get _isCarePartner => widget.partnerCategory.toLowerCase() == 'care';

  @override
  void initState() {
    super.initState();
    final user = context.read<AuthProvider>().user;
    _nameCtrl = TextEditingController(text: user?.name ?? '');
    final rawDigits = (user?.phone ?? '').replaceAll(RegExp(r'\D'), '');
    final initialPhone = rawDigits.length > 10
        ? rawDigits.substring(rawDigits.length - 10)
        : rawDigits;
    _phoneCtrl = TextEditingController(text: initialPhone);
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
    _altPhoneCtrl.dispose();
    _emailCtrl.dispose();
    _addressCtrl.dispose();
    _pincodeCtrl.dispose();
    _aadhaarCtrl.dispose();
    _panCtrl.dispose();
    _notesCtrl.dispose();
    super.dispose();
  }

  Future<void> _captureLiveSelfie() async {
    final res = await captureLivePhoto(context, frontCamera: true);
    if (res != null && mounted) {
      setState(() {
        _livePhoto = res;
        _photoConfirmed = true;
      });
    }
  }

  Future<bool> _verifyDocScan({
    required String docType,
    required TextEditingController ctrl,
    required CapturedImageResult? img,
    bool showFeedback = true,
  }) async {
    final fmtErr = validateGovernmentIdNumber(docType, ctrl.text);
    if (fmtErr != null) {
      if (mounted) {
        setState(() {
          _scanMismatch = true;
          _scanStatusMessage = fmtErr;
        });
        if (showFeedback) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(fmtErr), backgroundColor: OnboardingPalette.danger),
          );
        }
      }
      return false;
    }
    if (img == null) return true;
    setState(() {
      _scanningDoc = true;
      _scanMismatch = false;
      _scanStatusMessage = 'Scanning uploaded $docType image…';
    });
    final res = await PartnerApiService.scanVerifyDocument(
      docType: docType,
      docNumber: ctrl.text.trim().toUpperCase(),
      docImage: img.dataUri,
    );
    if (!mounted) return false;
    final ok = res['ok'] != false;
    final msg = (res['message'] ?? '').toString().trim();
    setState(() {
      _scanningDoc = false;
      _scanMismatch = !ok;
      _scanStatusMessage = ok
          ? (msg.isNotEmpty ? msg : '$docType image & number verified')
          : (msg.isNotEmpty
              ? msg
              : 'Uploaded document does not match $docType or entered number');
    });
    if (!ok && showFeedback) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(_scanStatusMessage!),
          backgroundColor: OnboardingPalette.danger,
          duration: const Duration(seconds: 4),
        ),
      );
    }
    return ok;
  }

  Future<void> _showMissingFieldPopup(String message) async {
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        title: const Row(
          children: [
            Icon(Icons.error_outline_rounded, color: OnboardingPalette.danger),
            SizedBox(width: 8),
            Expanded(
              child: Text(
                'Required Field Missing',
                style: TextStyle(
                  fontSize: 16.5,
                  fontWeight: FontWeight.w800,
                  color: OnboardingPalette.black,
                ),
              ),
            ),
          ],
        ),
        content: Text(
          message,
          style: const TextStyle(
            fontSize: 13.5,
            color: OnboardingPalette.ink,
            height: 1.4,
          ),
        ),
        actions: [
          ElevatedButton(
            onPressed: () => Navigator.of(ctx).pop(),
            style: ElevatedButton.styleFrom(
              backgroundColor: OnboardingPalette.black,
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
              ),
            ),
            child: const Text('OK'),
          ),
        ],
      ),
    );
  }

  String? _findFirstMissingFieldMessage() {
    if (_nameCtrl.text.trim().length < 2) {
      return 'Please fill in Full Legal Name.';
    }
    final phoneDigits = _phoneCtrl.text.replaceAll(RegExp(r'\D'), '');
    if (phoneDigits.length != 10) {
      return 'Please fill in a valid 10-digit Mobile Number.';
    }
    if (validateAlternateMobile(_altPhoneCtrl.text, primaryPhone: _phoneCtrl.text) != null) {
      return 'Alternative Mobile must be a valid 10-digit number different from Mobile Number.';
    }
    if (!_emailCtrl.text.trim().contains('@')) {
      return 'Please fill in a valid Email Address.';
    }
    if (_addressCtrl.text.trim().length < 8) {
      return 'Please fill in your Full Residential Address.';
    }
    if (_pincodeCtrl.text.trim().length != 6) {
      return 'Please fill in a valid 6-digit Pincode.';
    }
    if (validateGovernmentIdNumber('Aadhaar Card', _aadhaarCtrl.text) != null) {
      return 'Please fill in your 12-digit Aadhaar Number.';
    }
    if (_aadhaarFront == null) {
      return 'Please upload the Front photo of your Aadhaar Card.';
    }
    if (_aadhaarBack == null) {
      return 'Please upload the Back photo of your Aadhaar Card.';
    }
    if (validateGovernmentIdNumber('PAN Card', _panCtrl.text) != null) {
      return 'Please fill in your 10-character PAN Number.';
    }
    if (_panFront == null) {
      return 'Please upload the Front photo of your PAN Card.';
    }
    if (_livePhoto == null || !_photoConfirmed) {
      return 'Please capture and confirm your Live Photo.';
    }
    if (!_declarationAccepted) {
      return 'Please accept the onboarding verification declaration.';
    }
    return null;
  }

  Future<void> _submit() async {
    if (_submitting) return;
    final formValid = _formKey.currentState?.validate() ?? false;
    final missingMsg = _findFirstMissingFieldMessage();
    if (!formValid || missingMsg != null) {
      await _showMissingFieldPopup(
        missingMsg ?? 'Please fill in all required fields before submitting.',
      );
      return;
    }

    setState(() => _submitting = true);
    showPartnerAnimatedLoading(
      context,
      title: 'Submitting Verification Request…',
      subtitle: 'Sending your profile, Aadhaar, PAN & live photo to Workmate4u Admin',
    );

    if (!_aadhaarScanPassed || !_panScanPassed) {
      final scanResults = await Future.wait([
        _aadhaarScanPassed
            ? Future.value(true)
            : _verifyDocScan(
                docType: 'Aadhaar Card',
                ctrl: _aadhaarCtrl,
                img: _aadhaarFront,
                showFeedback: true,
              ),
        _panScanPassed
            ? Future.value(true)
            : _verifyDocScan(
                docType: 'PAN Card',
                ctrl: _panCtrl,
                img: _panFront,
                showFeedback: true,
              ),
      ]);
      if (!mounted) return;
      if (scanResults.any((ok) => !ok)) {
        Navigator.of(context, rootNavigator: true).pop();
        setState(() => _submitting = false);
        return;
      }
      _aadhaarScanPassed = true;
      _panScanPassed = true;
    }

    try {
      if (_isGarage && _garageVehicleTypes.isEmpty) {
        Navigator.of(context, rootNavigator: true).pop();
        setState(() => _submitting = false);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Select at least one vehicle type (Bike, Scooty, or Car).'),
            backgroundColor: OnboardingPalette.danger,
          ),
        );
        return;
      }
      final vTypesStr = _garageVehicleTypes
          .map((e) => e.isEmpty ? '' : '${e[0].toUpperCase()}${e.substring(1)}')
          .where((e) => e.isNotEmpty)
          .join(', ');
      final extraNote = _notesCtrl.text.trim();
      final combinedNotes = _isGarage
          ? 'Vehicle Types: $vTypesStr${extraNote.isNotEmpty ? ' • $extraNote' : ''}'
          : (extraNote.isNotEmpty ? extraNote : null);
      final aadhaarVal = _aadhaarCtrl.text.trim().replaceAll(RegExp(r'\s+'), '');
      final panVal = _panCtrl.text.trim().toUpperCase().replaceAll(RegExp(r'\s+'), '');
      await PartnerApiService.submitHomeRepairOnboarding(
        partnerCategory: widget.partnerCategory,
        serviceType: widget.serviceOption.label,
        name: _nameCtrl.text.trim(),
        phone: _phoneCtrl.text.trim(),
        alternativePhone: _altPhoneCtrl.text.trim().isNotEmpty
            ? _altPhoneCtrl.text.trim()
            : null,
        email: _emailCtrl.text.trim(),
        address: _addressCtrl.text.trim(),
        pincode: _pincodeCtrl.text.trim(),
        govtIdType: 'Aadhaar + PAN',
        govtIdNumber: 'AADHAAR:$aadhaarVal | PAN:$panVal',
        aadhaarNumber: aadhaarVal,
        aadhaarFrontImage: _aadhaarFront!.dataUri,
        aadhaarBackImage: _aadhaarBack!.dataUri,
        panNumber: panVal,
        panFrontImage: _panFront!.dataUri,
        docFrontPath: _aadhaarFront!.path,
        docBackPath: _aadhaarBack!.path,
        docFrontImage: _aadhaarFront!.dataUri,
        docBackImage: _aadhaarBack!.dataUri,
        livePhoto: _livePhoto!.dataUri,
        notes: _isCarePartner
            ? 'Care Role: ${widget.serviceOption.label}'
            : combinedNotes,
      );

      if (_isGarage) {
        await StorageService.setString(
          'garage_vehicle_types',
          _garageVehicleTypes.join(','),
        );
      }

      await PartnerApiService.saveLocalPartnerState(
        category: widget.partnerCategory,
        subcategory: widget.serviceOption.id,
        status: 'pending',
        step: 'pending',
        address: _addressCtrl.text.trim(),
        pincode: _pincodeCtrl.text.trim(),
      );
      if (mounted) {
        await context.read<AuthProvider>().refreshUser();
      }
      if (!mounted) return;
      Navigator.of(context, rootNavigator: true).pop();
      setState(() => _submitting = false);

      final label =
          '${formatPartnerCategoryTitle(widget.partnerCategory)} (${widget.serviceOption.label})';
      if (mounted) {
        context.go('/partner-verification-pending', extra: label);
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
    return Theme(
      data: OnboardingPalette.themeOverlay(context),
      child: Scaffold(
        backgroundColor: OnboardingPalette.bg,
        appBar: AppBar(
          backgroundColor: OnboardingPalette.bg,
          title: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              '${widget.serviceOption.label} Onboarding',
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
                        child: Row(
                          children: [
                            partnerSubOptionLeading(
                              widget.serviceOption,
                              size: 44,
                              radius: 12,
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    formatPartnerCategoryTitle(
                                            widget.partnerCategory)
                                        .toUpperCase(),
                                    style: const TextStyle(
                                      fontSize: 10,
                                      fontWeight: FontWeight.w800,
                                      color: OnboardingPalette.subInk,
                                      letterSpacing: 0.7,
                                    ),
                                  ),
                                  Text(
                                    widget.serviceOption.label,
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
                      OnboardingCollapsibleCard(
                        title: '1. Partner Information',
                        subtitle: 'Contact, email & residential address details',
                        icon: Icons.person_outline_rounded,
                        badgeText: _nameCtrl.text.trim().isNotEmpty &&
                                _phoneCtrl.text.trim().length >= 10
                            ? 'Filled'
                            : 'Required',
                        badgeOk: _nameCtrl.text.trim().isNotEmpty &&
                            _phoneCtrl.text.trim().length >= 10,
                        initiallyExpanded: true,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            if (_isGarage) ...[
                              const Text(
                                'Vehicle Types Served *',
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w800,
                                  color: OnboardingPalette.ink,
                                ),
                              ),
                              const SizedBox(height: 8),
                              Wrap(
                                spacing: 8,
                                runSpacing: 8,
                                children: [
                                  for (final opt in const [
                                    ('bike', 'Bike'),
                                    ('scooty', 'Scooty'),
                                    ('car', 'Car'),
                                  ])
                                    FilterChip(
                                      label: Text(
                                        opt.$2,
                                        style: TextStyle(
                                          fontWeight: FontWeight.w700,
                                          color: _garageVehicleTypes.contains(opt.$1)
                                              ? Colors.white
                                              : OnboardingPalette.ink,
                                        ),
                                      ),
                                      selected: _garageVehicleTypes.contains(opt.$1),
                                      selectedColor: OnboardingPalette.black,
                                      checkmarkColor: Colors.white,
                                      onSelected: (v) => setState(() {
                                        if (v) {
                                          _garageVehicleTypes.add(opt.$1);
                                        } else {
                                          _garageVehicleTypes.remove(opt.$1);
                                        }
                                      }),
                                    ),
                                  ActionChip(
                                    label: Text(
                                      'All of Above',
                                      style: TextStyle(
                                        fontWeight: FontWeight.w700,
                                        color: _garageVehicleTypes.length == 3
                                            ? Colors.white
                                            : OnboardingPalette.ink,
                                      ),
                                    ),
                                    backgroundColor: _garageVehicleTypes.length == 3
                                        ? OnboardingPalette.black
                                        : OnboardingPalette.card,
                                    onPressed: () => setState(() {
                                      if (_garageVehicleTypes.length == 3) {
                                        _garageVehicleTypes.clear();
                                      } else {
                                        _garageVehicleTypes
                                          ..clear()
                                          ..addAll(const ['bike', 'scooty', 'car']);
                                      }
                                    }),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 14),
                            ],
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
                              maxLength: 10,
                              inputFormatters: [
                                FilteringTextInputFormatter.digitsOnly,
                                LengthLimitingTextInputFormatter(10),
                              ],
                              decoration: const InputDecoration(
                                labelText: 'Mobile Number *',
                                counterText: '',
                                prefixIcon: Icon(Icons.phone_outlined),
                              ),
                              validator: (v) {
                                final digits = (v ?? '').replaceAll(RegExp(r'\D'), '');
                                return digits.length != 10
                                    ? 'Enter valid 10-digit mobile number'
                                    : null;
                              },
                            ),
                            const SizedBox(height: 12),
                            TextFormField(
                              controller: _altPhoneCtrl,
                              keyboardType: TextInputType.phone,
                              maxLength: 10,
                              inputFormatters: [
                                FilteringTextInputFormatter.digitsOnly,
                                LengthLimitingTextInputFormatter(10),
                              ],
                              decoration: const InputDecoration(
                                labelText: 'Alternative Mobile (Optional)',
                                hintText: 'Leave blank if none',
                                counterText: '',
                                prefixIcon: Icon(Icons.contact_phone_outlined),
                              ),
                              validator: (v) => validateAlternateMobile(
                                v,
                                primaryPhone: _phoneCtrl.text,
                              ),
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
                                  ? 'Enter valid email address'
                                  : null,
                            ),
                            const SizedBox(height: 12),
                            TextFormField(
                              controller: _addressCtrl,
                              maxLines: 2,
                              decoration: const InputDecoration(
                                labelText: 'Full Residential Address *',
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
                          ],
                        ),
                      ),
                      const SizedBox(height: 14),

                      OnboardingCollapsibleCard(
                        title: '2. Identity Documents (Aadhaar & PAN)',
                        subtitle: 'Mandatory Aadhaar + PAN — OCR format & scan check',
                        icon: Icons.badge_outlined,
                        badgeText: _aadhaarFront != null &&
                                _aadhaarBack != null &&
                                _panFront != null &&
                                !_scanMismatch
                            ? 'Uploaded'
                            : 'Required',
                        badgeOk: _aadhaarFront != null &&
                            _aadhaarBack != null &&
                            _panFront != null &&
                            !_scanMismatch,
                        initiallyExpanded: true,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            TextFormField(
                              controller: _aadhaarCtrl,
                              keyboardType: TextInputType.number,
                              maxLength: 12,
                              decoration: const InputDecoration(
                                labelText: 'Aadhaar Number (12 digits) *',
                                counterText: '',
                                helperText: 'Format: 12 digits UIDAI Aadhaar number',
                              ),
                              validator: (v) =>
                                  validateGovernmentIdNumber('Aadhaar Card', v),
                            ),
                            const SizedBox(height: 12),
                            _IdUploadRow(
                              label: 'Upload Aadhaar Front *',
                              uploaded: _aadhaarFront != null,
                              onTap: () async {
                                final res = await captureDocumentPhoto(context,
                                    title: 'Aadhaar Card Front');
                                if (res != null && mounted) {
                                  setState(() {
                                    _aadhaarFront = res;
                                    _aadhaarScanPassed = false;
                                    _scanStatusMessage = null;
                                    _scanMismatch = false;
                                  });
                                  final ok = await _verifyDocScan(
                                    docType: 'Aadhaar Card',
                                    ctrl: _aadhaarCtrl,
                                    img: _aadhaarFront,
                                    showFeedback: true,
                                  );
                                  if (mounted) _aadhaarScanPassed = ok;
                                }
                              },
                            ),
                            const SizedBox(height: 10),
                            _IdUploadRow(
                              label: 'Upload Aadhaar Back *',
                              uploaded: _aadhaarBack != null,
                              onTap: () async {
                                final res = await captureDocumentPhoto(
                                    context,
                                    title: 'Aadhaar Card Back');
                                if (res != null && mounted) {
                                  setState(() => _aadhaarBack = res);
                                }
                              },
                            ),
                            const SizedBox(height: 16),
                            TextFormField(
                              controller: _panCtrl,
                              textCapitalization: TextCapitalization.characters,
                              maxLength: 10,
                              decoration: const InputDecoration(
                                labelText: 'PAN Card Number (10 chars) *',
                                counterText: '',
                                helperText:
                                    'Format: 5 letters + 4 digits + 1 letter (e.g. ABCDE1234F)',
                              ),
                              validator: (v) =>
                                  validateGovernmentIdNumber('PAN Card', v),
                            ),
                            const SizedBox(height: 12),
                            _IdUploadRow(
                              label: 'Upload PAN Card Front *',
                              uploaded: _panFront != null,
                              onTap: () async {
                                final res = await captureDocumentPhoto(context,
                                    title: 'PAN Card Front');
                                if (res != null && mounted) {
                                  setState(() {
                                    _panFront = res;
                                    _panScanPassed = false;
                                    _scanStatusMessage = null;
                                    _scanMismatch = false;
                                  });
                                  final ok = await _verifyDocScan(
                                    docType: 'PAN Card',
                                    ctrl: _panCtrl,
                                    img: _panFront,
                                    showFeedback: true,
                                  );
                                  if (mounted) _panScanPassed = ok;
                                }
                              },
                            ),
                            if (_scanningDoc || _scanStatusMessage != null) ...[
                              const SizedBox(height: 10),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 12, vertical: 10),
                                decoration: BoxDecoration(
                                  color: _scanningDoc
                                      ? OnboardingPalette.softFill
                                      : (_scanMismatch
                                          ? OnboardingPalette.danger
                                              .withValues(alpha: 0.1)
                                          : OnboardingPalette.success
                                              .withValues(alpha: 0.1)),
                                  borderRadius: BorderRadius.circular(12),
                                  border: Border.all(
                                    color: _scanningDoc
                                        ? OnboardingPalette.border
                                        : (_scanMismatch
                                            ? OnboardingPalette.danger
                                            : OnboardingPalette.success),
                                  ),
                                ),
                                child: Row(
                                  children: [
                                    if (_scanningDoc)
                                      const SizedBox(
                                        width: 16,
                                        height: 16,
                                        child: CircularProgressIndicator(
                                            strokeWidth: 2),
                                      )
                                    else
                                      Icon(
                                        _scanMismatch
                                            ? Icons.error_outline_rounded
                                            : Icons.verified_outlined,
                                        size: 18,
                                        color: _scanMismatch
                                            ? OnboardingPalette.danger
                                            : OnboardingPalette.success,
                                      ),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: Text(
                                        _scanStatusMessage ??
                                            'Checking document…',
                                        style: TextStyle(
                                          fontSize: 12,
                                          fontWeight: FontWeight.w600,
                                          color: _scanMismatch
                                              ? OnboardingPalette.danger
                                              : OnboardingPalette.ink,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                      const SizedBox(height: 14),

                      OnboardingCollapsibleCard(
                        title: '3. Live Photo & Declaration',
                        subtitle: 'Selfie confirmation & consent for review',
                        icon: Icons.camera_front_rounded,
                        badgeText: (_livePhoto != null && _photoConfirmed)
                            ? 'Ready'
                            : 'Required',
                        badgeOk: _livePhoto != null && _photoConfirmed,
                        initiallyExpanded: true,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                      InkWell(
                        onTap: _captureLiveSelfie,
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
                              ? Column(
                                  children: [
                                    Row(
                                      children: [
                                        ClipRRect(
                                          borderRadius:
                                              BorderRadius.circular(12),
                                          child: Image.file(
                                            File(_livePhoto!.path),
                                            width: 74,
                                            height: 74,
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
                                                  color:
                                                      OnboardingPalette.black,
                                                ),
                                              ),
                                              SizedBox(height: 4),
                                              Text(
                                                'Tap to retake photo',
                                                style: TextStyle(
                                                  fontSize: 12,
                                                  color:
                                                      OnboardingPalette.subInk,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                        const Icon(Icons.refresh_rounded,
                                            color: OnboardingPalette.black),
                                      ],
                                    ),
                                    Material(
                                      type: MaterialType.transparency,
                                      child: CheckboxListTile(
                                        activeColor: OnboardingPalette.black,
                                        contentPadding: EdgeInsets.zero,
                                        value: _photoConfirmed,
                                        onChanged: (v) => setState(
                                            () => _photoConfirmed = v == true),
                                        controlAffinity:
                                            ListTileControlAffinity.leading,
                                        title: const Text(
                                          'I confirm this live photo clearly shows my face.',
                                          style: TextStyle(fontSize: 12),
                                        ),
                                      ),
                                    ),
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
                                      'Camera permission required for partner selfie',
                                      style: TextStyle(
                                        fontSize: 12,
                                        color: OnboardingPalette.subInk,
                                      ),
                                    ),
                                  ],
                                ),
                        ),
                      ),
                      if (!_isCarePartner) ...[
                        const SizedBox(height: 14),
                        TextFormField(
                          controller: _notesCtrl,
                          maxLines: 2,
                          decoration: const InputDecoration(
                            labelText:
                                'Experience / Tools / Trade Notes (Optional)',
                          ),
                        ),
                      ],
                      const SizedBox(height: 12),
                      Material(
                        type: MaterialType.transparency,
                        child: CheckboxListTile(
                          activeColor: OnboardingPalette.black,
                          contentPadding: EdgeInsets.zero,
                          value: _declarationAccepted,
                          onChanged: (v) =>
                              setState(() => _declarationAccepted = v == true),
                          controlAffinity: ListTileControlAffinity.leading,
                          title: const Text(
                            'I confirm all details and documents belong solely to me and consent to Workmate4u Admin verification.',
                            style: TextStyle(
                              fontSize: 12.5,
                              height: 1.4,
                              color: OnboardingPalette.ink,
                            ),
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
              OnboardingBottomBar(
                child: ElevatedButton(
                    onPressed: _submitting ? null : _submit,
                    child: Text(
                      _submitting
                          ? 'Submitting Verification…'
                          : 'Confirm & Submit for Verification',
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

class _IdUploadRow extends StatelessWidget {
  final String label;
  final bool uploaded;
  final VoidCallback onTap;

  const _IdUploadRow({
    required this.label,
    required this.uploaded,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
        decoration: BoxDecoration(
          color: OnboardingPalette.card,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color:
                uploaded ? OnboardingPalette.black : OnboardingPalette.border,
            width: uploaded ? 1.8 : 1.2,
          ),
        ),
        child: Row(
          children: [
            Icon(
              uploaded ? Icons.check_circle_rounded : Icons.badge_outlined,
              color: OnboardingPalette.black,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                uploaded ? '$label (Uploaded)' : label,
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: uploaded ? FontWeight.w800 : FontWeight.w600,
                  color: OnboardingPalette.black,
                ),
              ),
            ),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              decoration: BoxDecoration(
                color: uploaded ? OnboardingPalette.black : OnboardingPalette.bg,
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(
                uploaded ? 'Change' : 'Upload',
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w800,
                  color: uploaded ? Colors.white : OnboardingPalette.black,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
