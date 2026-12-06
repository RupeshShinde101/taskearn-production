import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';
import '../../apps/partner/onboarding/partner_onboarding_helpers.dart';
import '../../core/services/partner_api_service.dart';
import '../../providers/auth_provider.dart';
import '../../theme/app_theme.dart';
import '../../utils/legal_constants.dart';
import '../../widgets/document_camera_screen.dart';
import '../../widgets/gradient_button.dart';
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
  String? _frontImagePath;
  String? _backImagePath;
  bool _consented = false;
  bool _loading = false;
  bool _scanningDoc = false;
  bool _scanMismatch = false;
  String? _scanMessage;

  @override
  void dispose() {
    _docNumberCtrl.dispose();
    super.dispose();
  }

  String _docLabel({required bool isFront}) {
    final docName = _docType == 'aadhaar'
        ? 'Aadhaar Card'
        : _docType == 'voter_id'
            ? 'Voter ID'
            : 'PAN Card';
    return '${isFront ? 'Front' : 'Back'} of $docName';
  }

  Future<void> _pickImage({required bool isFront}) async {
    final label = _docLabel(isFront: isFront);
    final source = await showModalBottomSheet<ImageSource>(
      context: context,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (modalCtx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'Capture $label',
                style:
                    const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 4),
              const Text(
                'Standard ID Card Frame (1.59:1)',
                style: TextStyle(fontSize: 12, color: Color(0xFF64748B)),
              ),
              const SizedBox(height: 12),
              ListTile(
                leading: const CircleAvatar(
                  backgroundColor: Color(0xFFEFF6FF),
                  child: Icon(Icons.camera_alt_outlined,
                      color: AppColors.primary),
                ),
                title: const Text('Take Photo with ID Frame Camera'),
                subtitle:
                    const Text('Locked Aadhaar / PAN / ID card aspect ratio'),
                onTap: () => Navigator.pop(modalCtx, ImageSource.camera),
              ),
              ListTile(
                leading: const CircleAvatar(
                  backgroundColor: Color(0xFFEFF6FF),
                  child: Icon(Icons.photo_library_outlined,
                      color: AppColors.primary),
                ),
                title: const Text('Choose from Gallery'),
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
        if (isFront) {
          _frontImagePath = selectedPath;
          _scanMismatch = false;
          _scanMessage = null;
        } else {
          _backImagePath = selectedPath;
        }
      });
      if (isFront && _docNumberCtrl.text.trim().isNotEmpty) {
        await _verifyFrontScan(showFeedback: true);
      }
    }
  }

  Future<bool> _verifyFrontScan({bool showFeedback = true}) async {
    final fmtErr = validateGovernmentIdNumber(_docType, _docNumberCtrl.text);
    if (fmtErr != null) {
      if (mounted) {
        setState(() {
          _scanMismatch = true;
          _scanMessage = fmtErr;
        });
        if (showFeedback) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(fmtErr), backgroundColor: AppColors.danger),
          );
        }
      }
      return false;
    }
    if (_frontImagePath == null) return true;
    try {
      setState(() {
        _scanningDoc = true;
        _scanMismatch = false;
        _scanMessage = 'Scanning document image…';
      });
      final bytes = await File(_frontImagePath!).readAsBytes();
      final dataUri = 'data:image/jpeg;base64,${base64Encode(bytes)}';
      final res = await PartnerApiService.scanVerifyDocument(
        docType: _docType,
        docNumber: _docNumberCtrl.text.trim().toUpperCase(),
        docImage: dataUri,
      );
      if (!mounted) return false;
      final ok = res['ok'] != false;
      final msg = (res['message'] ?? '').toString().trim();
      setState(() {
        _scanningDoc = false;
        _scanMismatch = !ok;
        _scanMessage = ok
            ? (msg.isNotEmpty ? msg : 'Document & ID number verified')
            : (msg.isNotEmpty
                ? msg
                : 'Uploaded document does not match $_docType or entered number');
      });
      if (!ok && showFeedback) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(_scanMessage!),
            backgroundColor: AppColors.danger,
            duration: const Duration(seconds: 4),
          ),
        );
      }
      return ok;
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
    if (!_formKey.currentState!.validate()) return;

    final auth = context.read<AuthProvider>();
    final user = auth.user;

    // Check 24-hour cooldown if previously rejected
    if (user != null && !user.canReapplyKyc) {
      final rem = user.kycReapplyRemaining ?? Duration.zero;
      final hours = rem.inHours;
      final minutes = rem.inMinutes % 60;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'KYC verification was recently rejected. You can reapply in ${hours}h ${minutes}m.',
          ),
          backgroundColor: AppColors.danger,
        ),
      );
      return;
    }

    if (auth.user?.isConfirmedUnderage == true) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(kMinAgeErrorMessage),
          backgroundColor: AppColors.danger,
        ),
      );
      return;
    }

    // Require email to be verified before KYC submission
    if (auth.user?.isEmailVerified == false) {
      await _showEmailVerificationDialog(auth);
      return;
    }

    if (_frontImagePath == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Please upload the front of your document.'),
          backgroundColor: AppColors.danger,
        ),
      );
      return;
    }
    // Aadhaar and Voter ID require both sides
    if ((_docType == 'aadhaar' || _docType == 'voter_id') && _backImagePath == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Please upload the back of your document.'),
          backgroundColor: AppColors.danger,
        ),
      );
      return;
    }
    if (!_consented) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Please accept the declaration to proceed.'),
          backgroundColor: AppColors.danger,
        ),
      );
      return;
    }
    final scanOk = await _verifyFrontScan(showFeedback: true);
    if (!scanOk || !mounted) return;
    setState(() => _loading = true);
    final ok = await auth.submitKyc(
      docType: _docType,
      docNumber: _docNumberCtrl.text.trim(),
      frontImagePath: _frontImagePath!,
      backImagePath: _backImagePath,
    );
    if (!mounted) return;
    setState(() => _loading = false);

    if (ok) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('KYC submitted! Verification review completes within 24 hours.'),
          backgroundColor: AppColors.success,
          duration: Duration(seconds: 4),
        ),
      );
      context.pop();
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(auth.error ?? 'KYC submission failed. Please try again.'),
          backgroundColor: AppColors.danger,
        ),
      );
    }
  }

  Future<void> _showEmailVerificationDialog(AuthProvider auth) async {
    final otpCtrl = TextEditingController();

    // Send OTP first
    final sent = await auth.sendEmailVerificationOtp();
    if (!mounted) return;
    if (!sent) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(auth.error ?? 'Could not send verification email'),
        backgroundColor: AppColors.danger,
      ));
      return;
    }

    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
      content: Text('Verification OTP sent to your email'),
      backgroundColor: AppColors.primary,
    ));

    final verified = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (dialogCtx) => Dialog(
        backgroundColor: Colors.transparent,
        child: Container(
          padding: const EdgeInsets.all(22),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(24),
            border: Border.all(color: const Color(0xFFE2E8F0)),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Container(
                width: 54,
                height: 54,
                decoration: BoxDecoration(
                  color: const Color(0xFFEEF2FF),
                  borderRadius: BorderRadius.circular(16),
                ),
                child: const Icon(Icons.mark_email_read_rounded,
                    color: Color(0xFF2563EB), size: 28),
              ),
              const SizedBox(height: 14),
              const Text(
                'Verify Email OTP',
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w800,
                  color: Color(0xFF0F172A),
                ),
              ),
              const SizedBox(height: 6),
              Text(
                'Enter the 6-digit code sent to ${auth.user?.email ?? "your email"}',
                textAlign: TextAlign.center,
                style: const TextStyle(
                    color: AppColors.gray, fontSize: 13, height: 1.4),
              ),
              const SizedBox(height: 16),
              TextField(
                controller: otpCtrl,
                keyboardType: TextInputType.number,
                textAlign: TextAlign.center,
                maxLength: 6,
                style: const TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 6,
                ),
                decoration: InputDecoration(
                  hintText: '• • • • • •',
                  counterText: '',
                  filled: true,
                  fillColor: const Color(0xFFF8FAFC),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                    borderSide: const BorderSide(color: Color(0xFFCBD5E1)),
                  ),
                ),
              ),
              const SizedBox(height: 18),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () => Navigator.pop(dialogCtx, false),
                      style: OutlinedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(vertical: 13),
                        side: const BorderSide(color: Color(0xFFCBD5E1)),
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14)),
                      ),
                      child: const Text('Cancel'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: ElevatedButton(
                      onPressed: () async {
                        if (otpCtrl.text.trim().length != 6) return;
                        final ok =
                            await auth.verifyEmailOtp(otpCtrl.text.trim());
                        if (!dialogCtx.mounted) return;
                        Navigator.pop(dialogCtx, ok);
                      },
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppColors.primary,
                        foregroundColor: Colors.white,
                        elevation: 0,
                        padding: const EdgeInsets.symmetric(vertical: 13),
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14)),
                      ),
                      child: const Text('Verify OTP',
                          style: TextStyle(fontWeight: FontWeight.w700)),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );

    if (!mounted) return;
    if (verified == true) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('Email verified! You can now submit KYC.'),
        backgroundColor: AppColors.success,
      ));
      // Re-trigger submission now that email is verified
      await _submit();
    } else if (auth.error != null) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(auth.error!),
        backgroundColor: AppColors.danger,
      ));
    }
  }

  @override
  Widget build(BuildContext context) {
    final user = context.watch<AuthProvider>().user;

    return Scaffold(
      appBar: AppBar(title: const Text('KYC Verification')),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: Form(
          key: _formKey,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Status & Cooldown banner
              VerificationCooldownBanner(
                verificationTitle: 'KYC Verification',
                status: (user?.isKycVerified == true)
                    ? 'verified'
                    : (user?.kycStatus ?? 'none'),
                rejectionReason: user?.kycFlagReason,
                rejectedAt: user?.kycRejectedAt,
              ),
              const SizedBox(height: 12),

              // Email verification warning
              if (user?.isEmailVerified == false)
                Container(
                  margin: const EdgeInsets.only(bottom: 8),
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: AppColors.warning.withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: AppColors.warning.withValues(alpha: 0.4)),
                  ),
                  child: const Row(
                    children: [
                      Icon(Icons.warning_amber_rounded, color: AppColors.warning, size: 20),
                      SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          'Your email is not verified. Email verification is required before KYC submission.',
                          style: TextStyle(color: AppColors.dark, fontSize: 12, height: 1.4),
                        ),
                      ),
                    ],
                  ),
                ),
              const SizedBox(height: 8),

              // Info card
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: AppColors.primary.withValues(alpha: 0.06),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                      color: AppColors.primary.withValues(alpha: 0.2)),
                ),
                child: const Row(
                  children: [
                    Icon(Icons.info_outline, color: AppColors.primary, size: 20),
                    SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        'KYC verification builds trust with task posters and may unlock higher-value tasks.',
                        style:
                            TextStyle(color: AppColors.dark, fontSize: 13, height: 1.4),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 24),

              const Text('Document Type',
                  style: TextStyle(fontWeight: FontWeight.w600, color: AppColors.dark)),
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
                      })),
                  const SizedBox(width: 8),
                  _DocTypeChip(
                      label: 'PAN Card',
                      selected: _docType == 'pan',
                      onTap: () => setState(() {
                        _docType = 'pan';
                        _frontImagePath = null;
                        _backImagePath = null;
                      })),
                  const SizedBox(width: 8),
                  _DocTypeChip(
                      label: 'Voter ID',
                      selected: _docType == 'voter_id',
                      onTap: () => setState(() {
                        _docType = 'voter_id';
                        _frontImagePath = null;
                        _backImagePath = null;
                      })),
                ],
              ),
              const SizedBox(height: 16),

              TextFormField(
                controller: _docNumberCtrl,
                textCapitalization: TextCapitalization.characters,
                maxLength: _docType == 'pan' ? 10 : 12,
                decoration: InputDecoration(
                  counterText: '',
                  labelText: _docType == 'aadhaar'
                      ? 'Aadhaar Number (12 digits)'
                      : _docType == 'pan'
                          ? 'PAN Number (e.g. ABCDE1234F)'
                          : 'Voter ID Number',
                  prefixIcon: const Icon(Icons.credit_card_outlined),
                ),
                validator: (v) => validateGovernmentIdNumber(_docType, v),
              ),
              if (_scanningDoc || _scanMessage != null) ...[
                const SizedBox(height: 10),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  decoration: BoxDecoration(
                    color: _scanningDoc
                        ? const Color(0xFFF1F5F9)
                        : (_scanMismatch
                            ? AppColors.danger.withValues(alpha: 0.1)
                            : AppColors.success.withValues(alpha: 0.1)),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: _scanningDoc
                          ? const Color(0xFFCBD5E1)
                          : (_scanMismatch ? AppColors.danger : AppColors.success),
                    ),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        _scanMismatch ? Icons.error_outline : Icons.verified_outlined,
                        size: 18,
                        color: _scanMismatch ? AppColors.danger : AppColors.success,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          _scanMessage ?? 'Scanning document…',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: _scanMismatch ? AppColors.danger : AppColors.dark,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 20),

              const Text('Document Photo',
                  style: TextStyle(fontWeight: FontWeight.w600, color: AppColors.dark)),
              const SizedBox(height: 8),
              _ImagePickerCard(
                label: _docType == 'aadhaar'
                    ? 'Front of Aadhaar'
                    : _docType == 'voter_id'
                        ? 'Front of Voter ID'
                        : 'Front of PAN Card',
                imagePath: _frontImagePath,
                icon: Icons.document_scanner_outlined,
                onPick: () => _pickImage(isFront: true),
              ),
              if (_docType == 'aadhaar' || _docType == 'voter_id') ...[  
                const SizedBox(height: 12),
                _ImagePickerCard(
                  label: _docType == 'aadhaar'
                      ? 'Back of Aadhaar'
                      : 'Back of Voter ID',
                  imagePath: _backImagePath,
                  icon: Icons.flip_outlined,
                  onPick: () => _pickImage(isFront: false),
                ),
              ],
              const SizedBox(height: 28),

              // Legal declaration — user must consent before submitting
              GestureDetector(
                onTap: () => setState(() => _consented = !_consented),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Checkbox(
                      value: _consented,
                      onChanged: (v) => setState(() => _consented = v ?? false),
                      activeColor: AppColors.primary,
                      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      visualDensity: VisualDensity.compact,
                    ),
                    const SizedBox(width: 8),
                    const Expanded(
                      child: Text(
                        'I confirm that I am at least 18 years old (legal adult age in India), the documents submitted are genuine and belong solely to me, and I will never share this account or allow any minor (<18) to perform tasks. I understand that false age or fraudulent KYC submission results in permanent suspension, wallet freeze, and legal action.',
                        style: TextStyle(color: AppColors.dark, fontSize: 12, height: 1.5),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              if (user?.isKycVerified == true)
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  decoration: BoxDecoration(
                    color: AppColors.success.withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: AppColors.success.withValues(alpha: 0.3)),
                  ),
                  child: const Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(Icons.verified, color: AppColors.success, size: 20),
                      SizedBox(width: 8),
                      Text(
                        'KYC Verified Successfully',
                        style: TextStyle(
                          color: AppColors.success,
                          fontWeight: FontWeight.w700,
                          fontSize: 15,
                        ),
                      ),
                    ],
                  ),
                )
              else if (user?.kycStatus == 'pending')
                const GradientButton(
                  label: 'Under Review (Completes in 24 hrs)',
                  loading: false,
                  onPressed: null,
                  icon: Icons.hourglass_top_rounded,
                )
              else if (user?.kycStatus == 'rejected' && !(user?.canReapplyKyc ?? true))
                GradientButton(
                  label: 'Reapply in ${_formatDuration(user!.kycReapplyRemaining)}',
                  loading: false,
                  onPressed: null,
                  icon: Icons.timer_outlined,
                )
              else
                GradientButton(
                  label: user?.kycStatus == 'rejected'
                      ? 'Reapply KYC Verification'
                      : 'Submit for Verification',
                  loading: _loading,
                  onPressed: _submit,
                  icon: user?.kycStatus == 'rejected'
                      ? Icons.refresh_rounded
                      : Icons.verified_outlined,
                ),

              const SizedBox(height: 16),
              const Center(
                child: Text(
                  'Your documents are encrypted and stored securely.\nVerification review completes within 24 hours.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: AppColors.gray, fontSize: 12, height: 1.4),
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
  const _DocTypeChip(
      {required this.label, required this.selected, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        decoration: BoxDecoration(
          color: selected ? AppColors.primary : AppColors.light,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
              color: selected ? AppColors.primary : AppColors.border),
        ),
        child: Text(label,
            style: TextStyle(
                color: selected ? Colors.white : AppColors.gray,
                fontSize: 13,
                fontWeight: FontWeight.w500)),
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
    return GestureDetector(
      onTap: onPick,
      child: Container(
        height: 80,
        decoration: BoxDecoration(
          color: imagePath != null
              ? AppColors.success.withValues(alpha: 0.06)
              : AppColors.light,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: imagePath != null
                ? AppColors.success.withValues(alpha: 0.4)
                : AppColors.border,
            style: BorderStyle.solid,
          ),
        ),
        child: Row(
          children: [
            const SizedBox(width: 16),
            Icon(
              imagePath != null ? Icons.check_circle : icon,
              color: imagePath != null ? AppColors.success : AppColors.gray,
              size: 28,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                imagePath != null ? '$label ✓' : 'Tap to upload $label',
                style: TextStyle(
                    color: imagePath != null ? AppColors.success : AppColors.gray,
                    fontWeight: FontWeight.w500),
              ),
            ),
            const Icon(Icons.chevron_right, color: AppColors.grayLight),
            const SizedBox(width: 8),
          ],
        ),
      ),
    );
  }
}
