import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';
import '../../apps/partner/onboarding/partner_onboarding_helpers.dart';
import '../../core/app_config.dart';
import '../../core/services/partner_api_service.dart';
import '../../providers/auth_provider.dart';
import '../../theme/stitch_theme.dart';
import '../../utils/legal_constants.dart';
import '../../widgets/document_camera_screen.dart';
import '../../widgets/verification_cooldown_banner.dart';

class KycScreen extends StatefulWidget {
  const KycScreen({super.key});

  @override
  State<KycScreen> createState() => _KycScreenState();
}

class _KycScreenState extends State<KycScreen> {
  final _formKey = GlobalKey<FormState>();
  String _docType = 'aadhaar';
  final _docNumberCtrl = TextEditingController();
  final _panNumberCtrl = TextEditingController();
  String? _frontImagePath;
  String? _backImagePath;
  String? _panFrontImagePath;
  bool _consented = false;
  bool _loading = false;
  bool _scanningDoc = false;
  bool _scanMismatch = false;
  String? _scanMessage;

  @override
  void dispose() {
    _docNumberCtrl.dispose();
    _panNumberCtrl.dispose();
    super.dispose();
  }

  String _docLabel({required bool isFront, bool isPan = false}) {
    if (isPan) return 'Front of PAN Card';
    final docName = _docType == 'aadhaar' ? 'Aadhaar Card' : 'PAN Card';
    return '${isFront ? 'Front' : 'Back'} of $docName';
  }

  Future<void> _pickImage({required bool isFront, bool isPan = false}) async {
    final label = _docLabel(isFront: isFront, isPan: isPan);
    final source = await showModalBottomSheet<ImageSource>(
      context: context,
      backgroundColor: StitchColors.surfaceLowest,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (modalCtx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'Capture $label',
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                  color: StitchColors.onSurface,
                ),
              ),
              const SizedBox(height: 4),
              const Text(
                'Standard ID Card Frame (1.59:1)',
                style: TextStyle(
                  fontSize: 12,
                  color: StitchColors.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 12),
              ListTile(
                leading: const CircleAvatar(
                  backgroundColor: StitchColors.surfaceLow,
                  child: Icon(
                    Icons.camera_alt_outlined,
                    color: StitchColors.primary,
                  ),
                ),
                title: const Text(
                  'Take Photo with ID Frame Camera',
                  style: TextStyle(fontWeight: FontWeight.w600),
                ),
                subtitle: const Text(
                  'Locked Aadhaar / PAN / ID card aspect ratio',
                ),
                onTap: () => Navigator.pop(modalCtx, ImageSource.camera),
              ),
              ListTile(
                leading: const CircleAvatar(
                  backgroundColor: StitchColors.surfaceLow,
                  child: Icon(
                    Icons.photo_library_outlined,
                    color: StitchColors.primary,
                  ),
                ),
                title: const Text(
                  'Choose from Gallery',
                  style: TextStyle(fontWeight: FontWeight.w600),
                ),
                subtitle: const Text('Auto-fitted to ID card frame'),
                onTap: () => Navigator.pop(modalCtx, ImageSource.gallery),
              ),
            ],
          ),
        ),
      ),
    );
    if (source == null || !mounted) return;

    String? selectedPath;
    if (source == ImageSource.camera) {
      selectedPath = await DocumentCameraScreen.capture(
        context,
        documentTitle: label,
      );
    } else {
      final picker = ImagePicker();
      final file = await picker.pickImage(
        source: ImageSource.gallery,
        imageQuality: 85,
      );
      if (file != null) {
        selectedPath = await cropDocumentToCardRatio(file.path);
      }
    }

    if (selectedPath != null && mounted) {
      setState(() {
        if (isPan) {
          _panFrontImagePath = selectedPath;
          _scanMismatch = false;
          _scanMessage = null;
        } else if (isFront) {
          _frontImagePath = selectedPath;
          _scanMismatch = false;
          _scanMessage = null;
        } else {
          _backImagePath = selectedPath;
        }
      });
      if (isPan && _panNumberCtrl.text.trim().isNotEmpty) {
        await _verifyFrontScan(showFeedback: true);
      } else if (isFront && _docNumberCtrl.text.trim().isNotEmpty) {
        await _verifyFrontScan(showFeedback: true);
      }
    }
  }

  Future<bool> _scanSingleImage({
    required String docType,
    required String docNumber,
    required String imagePath,
    required bool showFeedback,
  }) async {
    final bytes = await File(imagePath).readAsBytes();
    final dataUri = 'data:image/jpeg;base64,${base64Encode(bytes)}';
    final res = await PartnerApiService.scanVerifyDocument(
      docType: docType,
      docNumber: docNumber.trim().toUpperCase(),
      docImage: dataUri,
    );
    if (!mounted) return false;
    final ok = res['ok'] != false;
    final msg = (res['message'] ?? '').toString().trim();
    setState(() {
      _scanMismatch = !ok;
      _scanMessage = ok
          ? (msg.isNotEmpty ? msg : 'Document & ID number verified')
          : (msg.isNotEmpty
              ? msg
              : 'Uploaded document does not match $docType or entered number');
    });
    if (!ok && showFeedback) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(_scanMessage!),
          backgroundColor: StitchColors.error,
          duration: const Duration(seconds: 4),
        ),
      );
    }
    return ok;
  }

  Future<bool> _verifyFrontScan({bool showFeedback = true}) async {
    final effectiveType = AppConfig.isPartnerApp ? 'aadhaar' : _docType;
    final fmtErr = validateGovernmentIdNumber(effectiveType, _docNumberCtrl.text);
    if (fmtErr != null) {
      if (mounted) {
        setState(() {
          _scanMismatch = true;
          _scanMessage = fmtErr;
        });
        if (showFeedback) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(fmtErr), backgroundColor: StitchColors.error),
          );
        }
      }
      return false;
    }
    if (AppConfig.isPartnerApp && _panNumberCtrl.text.trim().isNotEmpty) {
      final panErr = validateGovernmentIdNumber('pan', _panNumberCtrl.text);
      if (panErr != null) {
        if (mounted) {
          setState(() {
            _scanMismatch = true;
            _scanMessage = panErr;
          });
          if (showFeedback) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text(panErr),
                backgroundColor: StitchColors.error,
              ),
            );
          }
        }
        return false;
      }
    }
    if (_frontImagePath == null && _panFrontImagePath == null) return true;
    try {
      setState(() {
        _scanningDoc = true;
        _scanMismatch = false;
        _scanMessage = 'Scanning document image…';
      });
      if (_frontImagePath != null) {
        final ok1 = await _scanSingleImage(
          docType: effectiveType,
          docNumber: _docNumberCtrl.text,
          imagePath: _frontImagePath!,
          showFeedback: showFeedback,
        );
        if (!ok1) {
          if (mounted) setState(() => _scanningDoc = false);
          return false;
        }
      }
      if (AppConfig.isPartnerApp &&
          _panFrontImagePath != null &&
          _panNumberCtrl.text.trim().isNotEmpty) {
        final ok2 = await _scanSingleImage(
          docType: 'pan',
          docNumber: _panNumberCtrl.text,
          imagePath: _panFrontImagePath!,
          showFeedback: showFeedback,
        );
        if (!ok2) {
          if (mounted) setState(() => _scanningDoc = false);
          return false;
        }
      }
      if (mounted) setState(() => _scanningDoc = false);
      return true;
    } catch (_) {
      if (mounted) setState(() => _scanningDoc = false);
      return true;
    }
  }

  String _formatDuration(Duration? d) {
    if (d == null) return '0m';
    final h = d.inHours;
    final m = d.inMinutes % 60;
    if (h > 0) return '${h}h ${m}m';
    return '${m}m';
  }

  Future<void> _submit() async {
    if (_loading) return;
    if (!_formKey.currentState!.validate()) return;

    final auth = context.read<AuthProvider>();
    final user = auth.user;

    if (user != null && !user.canReapplyKyc) {
      final rem = user.kycReapplyRemaining ?? Duration.zero;
      final hours = rem.inHours;
      final minutes = rem.inMinutes % 60;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'KYC verification was recently rejected. You can reapply in ${hours}h ${minutes}m.',
          ),
          backgroundColor: StitchColors.error,
        ),
      );
      return;
    }

    if (auth.user?.isConfirmedUnderage == true) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(kMinAgeErrorMessage),
          backgroundColor: StitchColors.error,
        ),
      );
      return;
    }

    if (_frontImagePath == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Please upload the front of your document.'),
          backgroundColor: StitchColors.error,
        ),
      );
      return;
    }
    final effectiveType = AppConfig.isPartnerApp ? 'aadhaar' : _docType;
    if (effectiveType == 'aadhaar' && _backImagePath == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Please upload the back of your Aadhaar card.'),
          backgroundColor: StitchColors.error,
        ),
      );
      return;
    }
    if (AppConfig.isPartnerApp && _panFrontImagePath == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Please upload the front photo of your PAN Card.'),
          backgroundColor: StitchColors.error,
        ),
      );
      return;
    }
    if (!_consented) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Please accept the declaration to proceed.'),
          backgroundColor: StitchColors.error,
        ),
      );
      return;
    }
    setState(() => _loading = true);
    final alreadyScanned =
        _scanMessage != null && !_scanMismatch && !_scanningDoc;
    if (!alreadyScanned) {
      final scanOk = await _verifyFrontScan(showFeedback: true);
      if (!scanOk || !mounted) {
        if (mounted) setState(() => _loading = false);
        return;
      }
    }
    final ok = await auth.submitKyc(
      docType: effectiveType,
      docNumber: _docNumberCtrl.text.trim(),
      frontImagePath: _frontImagePath!,
      backImagePath: _backImagePath,
      panNumber: AppConfig.isPartnerApp
          ? _panNumberCtrl.text.trim().toUpperCase()
          : null,
      panFrontImagePath: AppConfig.isPartnerApp ? _panFrontImagePath : null,
    );
    if (!mounted) return;
    setState(() => _loading = false);

    if (ok) {
      if (AppConfig.isPartnerApp) {
        await PartnerApiService.saveLocalPartnerState(
          category: auth.user?.partnerCategory ?? 'partner',
          status: 'pending',
          step: 'pending',
        );
        await auth.refreshUser();
      }
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
              'KYC submitted! Verification review completes within 24 hours.'),
          backgroundColor: StitchColors.accentMintInk,
          duration: Duration(seconds: 4),
        ),
      );
      if (AppConfig.isPartnerApp) {
        context.go(
          '/partner-verification-pending',
          extra: auth.user?.partnerCategory ?? 'Partner Verification',
        );
      } else {
        context.pop();
      }
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content:
              Text(auth.error ?? 'KYC submission failed. Please try again.'),
          backgroundColor: StitchColors.error,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final user = context.watch<AuthProvider>().user;
    final bottomPad = MediaQuery.of(context).padding.bottom;

    return Theme(
      data: partnerStitchThemeOverlay(context),
      child: Scaffold(
        backgroundColor: StitchColors.canvas,
        body: StitchMapCanvasBackground(
          child: Column(
            children: [
              const PartnerStitchHeader(
                title: 'KYC Verification',
                showLogo: true,
              ),
              Expanded(
                child: SingleChildScrollView(
                  padding: EdgeInsets.fromLTRB(16, 16, 16, bottomPad + 32),
                  child: Form(
                    key: _formKey,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // Status & Cooldown banner (only renders when pending/rejected)
                        if ((user?.kycStatus ?? '') == 'pending' ||
                            (user?.kycStatus ?? '') == 'rejected') ...[
                          VerificationCooldownBanner(
                            verificationTitle: 'KYC Verification',
                            status: (user?.isKycVerified == true)
                                ? 'verified'
                                : (user?.kycStatus ?? 'none'),
                            rejectionReason: user?.kycFlagReason,
                            rejectedAt: user?.kycRejectedAt,
                          ),
                          const SizedBox(height: 14),
                        ],

                        // Trust Callout
                        StitchFadeSlideIn(
                          child: PartnerStitchCard(
                            padding: const EdgeInsets.all(12),
                            borderColor: StitchColors.primaryContainer
                                .withValues(alpha: 0.4),
                            child: const Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Padding(
                                  padding: EdgeInsets.only(top: 1),
                                  child: Icon(
                                    Icons.info_outline_rounded,
                                    color: StitchColors.primary,
                                    size: 20,
                                  ),
                                ),
                                SizedBox(width: 10),
                                Expanded(
                                  child: Text(
                                    'KYC verification builds trust with task posters and may unlock higher-value tasks.',
                                    style: TextStyle(
                                      fontSize: 14,
                                      color: StitchColors.onSurface,
                                      height: 1.43,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(height: 14),

                        // Requirement Notice (Partner) or Document Type Toggle (Poster)
                        if (AppConfig.isPartnerApp)
                          StitchFadeSlideIn(
                            delay: const Duration(milliseconds: 40),
                            child: Container(
                              width: double.infinity,
                              padding: const EdgeInsets.all(12),
                              decoration: BoxDecoration(
                                color: StitchColors.surfaceLow,
                                borderRadius: BorderRadius.circular(20),
                                border: Border.all(
                                  color: StitchColors.outlineVariant,
                                ),
                              ),
                              child: const Text(
                                'Partner Onboarding KYC requires BOTH Aadhaar Card (Front & Back) and PAN Card (Front).',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  color: StitchColors.onSurface,
                                  height: 1.38,
                                ),
                              ),
                            ),
                          )
                        else
                          StitchFadeSlideIn(
                            delay: const Duration(milliseconds: 40),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Text(
                                  'Document Type',
                                  style: TextStyle(
                                    fontSize: 14,
                                    fontWeight: FontWeight.w600,
                                    color: StitchColors.onSurface,
                                  ),
                                ),
                                const SizedBox(height: 8),
                                Row(
                                  children: [
                                    _DocTypeChip(
                                      label: 'Aadhaar',
                                      selected: _docType == 'aadhaar',
                                      onTap: () => setState(() {
                                        _docType = 'aadhaar';
                                        _frontImagePath = null;
                                        _backImagePath = null;
                                      }),
                                    ),
                                    const SizedBox(width: 8),
                                    _DocTypeChip(
                                      label: 'PAN Card',
                                      selected: _docType == 'pan',
                                      onTap: () => setState(() {
                                        _docType = 'pan';
                                        _frontImagePath = null;
                                        _backImagePath = null;
                                      }),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        const SizedBox(height: 14),

                        // Identity Numbers Card
                        StitchFadeSlideIn(
                          delay: const Duration(milliseconds: 70),
                          child: PartnerStitchCard(
                            child: Column(
                              children: [
                                TextFormField(
                                  controller: _docNumberCtrl,
                                  textCapitalization:
                                      TextCapitalization.characters,
                                  keyboardType: (AppConfig.isPartnerApp ||
                                          _docType == 'aadhaar')
                                      ? TextInputType.number
                                      : TextInputType.text,
                                  inputFormatters: [
                                    LengthLimitingTextInputFormatter(
                                      (!AppConfig.isPartnerApp &&
                                              _docType == 'pan')
                                          ? 10
                                          : 12,
                                    ),
                                  ],
                                  style: const TextStyle(
                                    fontSize: 14,
                                    fontWeight: FontWeight.w500,
                                    fontFeatures: [
                                      FontFeature.tabularFigures()
                                    ],
                                  ),
                                  decoration: InputDecoration(
                                    hintText: (AppConfig.isPartnerApp ||
                                            _docType == 'aadhaar')
                                        ? 'Aadhaar Number (12 digits)'
                                        : 'PAN Number (e.g. ABCDE1234F)',
                                    prefixIcon: const Icon(
                                      Icons.credit_card_outlined,
                                      size: 20,
                                    ),
                                  ),
                                  validator: (v) => validateGovernmentIdNumber(
                                    AppConfig.isPartnerApp
                                        ? 'aadhaar'
                                        : _docType,
                                    v,
                                  ),
                                ),
                                if (AppConfig.isPartnerApp) ...[
                                  const SizedBox(height: 12),
                                  TextFormField(
                                    controller: _panNumberCtrl,
                                    textCapitalization:
                                        TextCapitalization.characters,
                                    inputFormatters: [
                                      LengthLimitingTextInputFormatter(10),
                                    ],
                                    style: const TextStyle(
                                      fontSize: 14,
                                      fontWeight: FontWeight.w500,
                                      letterSpacing: 0.4,
                                    ),
                                    decoration: const InputDecoration(
                                      hintText:
                                          'PAN Card Number (e.g. ABCDE1234F) *',
                                      prefixIcon: Icon(
                                        Icons.badge_outlined,
                                        size: 20,
                                      ),
                                    ),
                                    validator: (v) =>
                                        validateGovernmentIdNumber('pan', v),
                                  ),
                                ],
                                if (_scanningDoc || _scanMessage != null) ...[
                                  const SizedBox(height: 12),
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 12,
                                      vertical: 10,
                                    ),
                                    decoration: BoxDecoration(
                                      color: _scanningDoc
                                          ? StitchColors.surfaceLow
                                          : (_scanMismatch
                                              ? StitchColors.errorContainer
                                              : StitchColors.accentMint),
                                      borderRadius: BorderRadius.circular(14),
                                      border: Border.all(
                                        color: _scanningDoc
                                            ? StitchColors.outlineVariant
                                            : (_scanMismatch
                                                ? StitchColors.error
                                                : StitchColors.accentMintInk
                                                    .withValues(alpha: 0.35)),
                                      ),
                                    ),
                                    child: Row(
                                      children: [
                                        Icon(
                                          _scanMismatch
                                              ? Icons.error_outline_rounded
                                              : Icons.verified_outlined,
                                          size: 18,
                                          color: _scanMismatch
                                              ? StitchColors.error
                                              : StitchColors.accentMintInk,
                                        ),
                                        const SizedBox(width: 8),
                                        Expanded(
                                          child: Text(
                                            _scanMessage ??
                                                'Scanning document…',
                                            style: TextStyle(
                                              fontSize: 12,
                                              fontWeight: FontWeight.w600,
                                              color: _scanMismatch
                                                  ? StitchColors.error
                                                  : StitchColors.onSurface,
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
                        ),
                        const SizedBox(height: 16),

                        // Document Photos Section
                        StitchFadeSlideIn(
                          delay: const Duration(milliseconds: 110),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text(
                                'Document Photos',
                                style: TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w600,
                                  color: StitchColors.onSurface,
                                ),
                              ),
                              const SizedBox(height: 10),
                              _ImagePickerCard(
                                label: (AppConfig.isPartnerApp ||
                                        _docType == 'aadhaar')
                                    ? 'Front of Aadhaar'
                                    : 'Front of PAN Card',
                                imagePath: _frontImagePath,
                                icon: Icons.document_scanner_outlined,
                                onPick: () => _pickImage(isFront: true),
                              ),
                              if (AppConfig.isPartnerApp ||
                                  _docType == 'aadhaar') ...[
                                const SizedBox(height: 10),
                                _ImagePickerCard(
                                  label: 'Back of Aadhaar',
                                  imagePath: _backImagePath,
                                  icon: Icons.flip_to_back_outlined,
                                  onPick: () => _pickImage(isFront: false),
                                ),
                              ],
                              if (AppConfig.isPartnerApp) ...[
                                const SizedBox(height: 10),
                                _ImagePickerCard(
                                  label: 'Front of PAN Card *',
                                  imagePath: _panFrontImagePath,
                                  icon: Icons.credit_card_outlined,
                                  onPick: () =>
                                      _pickImage(isFront: true, isPan: true),
                                ),
                              ],
                            ],
                          ),
                        ),
                        const SizedBox(height: 16),

                        // Legal Declaration Card
                        StitchFadeSlideIn(
                          delay: const Duration(milliseconds: 150),
                          child: PartnerStitchCard(
                            child: InkWell(
                              onTap: () =>
                                  setState(() => _consented = !_consented),
                              borderRadius: BorderRadius.circular(10),
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  SizedBox(
                                    width: 24,
                                    height: 24,
                                    child: Checkbox(
                                      value: _consented,
                                      onChanged: (v) => setState(
                                          () => _consented = v ?? false),
                                      materialTapTargetSize:
                                          MaterialTapTargetSize.shrinkWrap,
                                      visualDensity: VisualDensity.compact,
                                    ),
                                  ),
                                  const SizedBox(width: 12),
                                  const Expanded(
                                    child: Text(
                                      'I confirm that I am at least 18 years old (legal adult age in India), the documents submitted are genuine and belong solely to me, and I will never share this account or allow any minor (<18) to perform tasks. I understand that false age or fraudulent KYC submission results in permanent suspension, wallet freeze, and legal action.',
                                      style: TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w600,
                                        color: StitchColors.onSurface,
                                        height: 1.42,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(height: 20),

                        // Primary Submit CTA
                        StitchFadeSlideIn(
                          delay: const Duration(milliseconds: 190),
                          child: Column(
                            children: [
                              if (user?.isKycVerified == true)
                                Container(
                                  width: double.infinity,
                                  padding:
                                      const EdgeInsets.symmetric(vertical: 14),
                                  decoration: BoxDecoration(
                                    color: StitchColors.accentMint,
                                    borderRadius: BorderRadius.circular(999),
                                    border: Border.all(
                                      color: StitchColors.accentMintInk
                                          .withValues(alpha: 0.3),
                                    ),
                                  ),
                                  child: const Row(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                      Icon(
                                        Icons.verified_rounded,
                                        color: StitchColors.accentMintInk,
                                        size: 20,
                                      ),
                                      SizedBox(width: 8),
                                      Text(
                                        'KYC Verified Successfully',
                                        style: TextStyle(
                                          color: StitchColors.accentMintInk,
                                          fontWeight: FontWeight.w600,
                                          fontSize: 15,
                                        ),
                                      ),
                                    ],
                                  ),
                                )
                              else if (user?.kycStatus == 'pending')
                                const PartnerStitchPrimaryButton(
                                  label: 'Under Review (Completes in 24 hrs)',
                                  loading: false,
                                  onPressed: null,
                                  leadingIcon: Icons.hourglass_top_rounded,
                                )
                              else if (user?.kycStatus == 'rejected' &&
                                  !(user?.canReapplyKyc ?? true))
                                PartnerStitchPrimaryButton(
                                  label:
                                      'Reapply in ${_formatDuration(user!.kycReapplyRemaining)}',
                                  loading: false,
                                  onPressed: null,
                                  leadingIcon: Icons.timer_outlined,
                                )
                              else
                                PartnerStitchPrimaryButton(
                                  label: user?.kycStatus == 'rejected'
                                      ? 'Reapply KYC Verification'
                                      : 'Submit for Verification',
                                  loading: _loading,
                                  onPressed: _submit,
                                  leadingIcon: user?.kycStatus == 'rejected'
                                      ? Icons.refresh_rounded
                                      : Icons.verified_rounded,
                                ),
                              const SizedBox(height: 10),
                              const Text(
                                'Your documents are encrypted and stored securely. Verification review completes within 24 hours.',
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  color: StitchColors.onSurfaceVariant,
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  height: 1.4,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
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

class _DocTypeChip extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _DocTypeChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return StitchPressScale(
      pressedScale: 0.96,
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 120),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        decoration: BoxDecoration(
          gradient: selected ? StitchColors.cobaltGradient : null,
          color: selected ? null : StitchColors.surfaceLowest,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
            color:
                selected ? StitchColors.primary : StitchColors.outlineVariant,
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            color: selected ? Colors.white : StitchColors.onSurface,
            fontSize: 13,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
    );
  }
}

class _ImagePickerCard extends StatelessWidget {
  final String label;
  final String? imagePath;
  final IconData icon;
  final VoidCallback onPick;

  const _ImagePickerCard({
    required this.label,
    required this.imagePath,
    required this.icon,
    required this.onPick,
  });

  @override
  Widget build(BuildContext context) {
    final done = imagePath != null;
    return StitchPressScale(
      pressedScale: 0.99,
      onTap: onPick,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 120),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: done ? StitchColors.accentMint : StitchColors.surfaceLowest,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: done
                ? StitchColors.accentMintInk.withValues(alpha: 0.45)
                : StitchColors.outlineVariant,
            width: done ? 1.4 : 1,
          ),
          boxShadow: StitchColors.softCardShadow,
        ),
        child: Row(
          children: [
            Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(
                color: done
                    ? StitchColors.surfaceLowest
                    : StitchColors.surfaceLow,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(
                done ? Icons.check_circle_rounded : icon,
                color: done ? StitchColors.accentMintInk : StitchColors.primary,
                size: 20,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                done ? '$label ✓' : 'Tap to upload $label',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: done
                      ? StitchColors.accentMintInk
                      : StitchColors.onSurface,
                ),
              ),
            ),
            Icon(
              Icons.chevron_right_rounded,
              size: 20,
              color: done
                  ? StitchColors.accentMintInk
                  : StitchColors.onSurfaceVariant,
            ),
          ],
        ),
      ),
    );
  }
}
