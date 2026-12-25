part of 'profile_screen.dart';

class _EditProfileSheet extends StatefulWidget {
  final AuthProvider auth;
  const _EditProfileSheet({required this.auth});

  @override
  State<_EditProfileSheet> createState() => _EditProfileSheetState();
}

class _EditProfileSheetState extends State<_EditProfileSheet> {
  late final TextEditingController _nameCtrl;
  late final TextEditingController _phoneCtrl;
  String? _gender;
  bool _saving = false;
  File? _pickedImage;

  @override
  void initState() {
    super.initState();
    _nameCtrl  = TextEditingController(text: widget.auth.user?.name);
    _phoneCtrl = TextEditingController(text: widget.auth.user?.phone ?? '');
    _gender    = widget.auth.user?.gender;
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _phoneCtrl.dispose();
    super.dispose();
  }

  // â”€â”€ Image picking â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€
  Future<void> _pickImage(ImageSource source) async {
    if (source == ImageSource.camera) {
      final status = await Permission.camera.request();
      if (!status.isGranted) {
        if (!mounted) return;
        if (status.isPermanentlyDenied) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Camera permission denied. Enable it in app settings.'),
              action: SnackBarAction(label: 'Settings', onPressed: openAppSettings),
            ),
          );
        } else {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Camera permission denied')),
          );
        }
        return;
      }
      if (!mounted) return;
      final capturedPath = await Navigator.of(context).push<String>(
        MaterialPageRoute(
          builder: (_) => const ProofCameraScreen(
            initialFrontCamera: true,
            title: 'Profile Photo',
          ),
        ),
      );
      if (capturedPath != null && capturedPath.isNotEmpty && mounted) {
        setState(() => _pickedImage = File(capturedPath));
      }
      return;
    }

    final picker = ImagePicker();
    final XFile? picked = await picker.pickImage(
      source: source,
      maxWidth: 512,
      maxHeight: 512,
      imageQuality: 80,
    );

    if (picked != null && mounted) {
      setState(() => _pickedImage = File(picked.path));
    }
  }

  void _showImageSourceSheet() {
    showModalBottomSheet<void>(
      context: context,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(height: 8),
            Container(
              width: 40, height: 4,
              decoration: BoxDecoration(
                color: AppColors.border,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            const SizedBox(height: 12),
            ListTile(
              leading: const Icon(Icons.camera_alt_outlined, color: AppColors.primary),
              title: const Text('Take a Photo'),
              onTap: () { Navigator.pop(ctx); _pickImage(ImageSource.camera); },
            ),
            ListTile(
              leading: const Icon(Icons.photo_library_outlined, color: AppColors.primary),
              title: const Text('Choose from Gallery'),
              onTap: () { Navigator.pop(ctx); _pickImage(ImageSource.gallery); },
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }

  // â”€â”€ Save â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€
  Future<void> _save() async {
    if (_nameCtrl.text.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Name cannot be empty')),
      );
      return;
    }

    setState(() => _saving = true);

    // Encode picked image as base64 data URI and include in the same
    // profile-update request so name/gender are always valid fields.
    String? avatarDataUri;
    if (_pickedImage != null) {
      try {
        final bytes = await _pickedImage!.readAsBytes();
        final ext = _pickedImage!.path.split('.').last.toLowerCase();
        final mime = ext == 'png' ? 'image/png' : 'image/jpeg';
        avatarDataUri = 'data:$mime;base64,${base64Encode(bytes)}';
      } catch (_) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Could not read the selected photo. Please try again.'),
              backgroundColor: AppColors.danger,
            ),
          );
        }
        setState(() => _saving = false);
        return;
      }
    }

    final ok = await widget.auth.updateProfile(
      name: _nameCtrl.text,
      gender: _gender,
      phone: _phoneCtrl.text.trim().isNotEmpty ? _phoneCtrl.text.trim() : null,
      avatarDataUri: avatarDataUri,
    );

    if (!mounted) return;
    setState(() => _saving = false);

    Navigator.pop(context);

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(ok
            ? 'Profile updated successfully!'
            : (widget.auth.error ?? 'Failed to save profile. Please try again.')),
        backgroundColor: ok ? AppColors.success : AppColors.danger,
        duration: const Duration(seconds: 3),
      ),
    );
  }


  @override
  Widget build(BuildContext context) {
    final currentAvatarUrl = widget.auth.user?.avatar;
    return Padding(
      padding: EdgeInsets.fromLTRB(
          20, 20, 20, MediaQuery.of(context).viewInsets.bottom + 20),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Center(
              child: Text('Edit Profile',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
            ),
            const SizedBox(height: 16),

            // â”€â”€ Avatar picker â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€
            Center(
              child: GestureDetector(
                onTap: _saving ? null : _showImageSourceSheet,
                child: Stack(
                  children: [
                    CircleAvatar(
                      radius: 44,
                      backgroundColor: AppColors.light,
                      backgroundImage: _pickedImage != null
                          ? FileImage(_pickedImage!) as ImageProvider
                          : avatarImage(currentAvatarUrl),
                      child: (_pickedImage == null &&
                              (currentAvatarUrl == null || currentAvatarUrl.isEmpty))
                          ? Text(
                              widget.auth.user?.name.isNotEmpty == true
                                  ? widget.auth.user!.name[0].toUpperCase()
                                  : '?',
                              style: const TextStyle(
                                  fontSize: 32,
                                  fontWeight: FontWeight.w700,
                                  color: AppColors.primary))
                          : null,
                    ),
                    Positioned(
                      bottom: 0, right: 0,
                      child: Container(
                        width: 28, height: 28,
                        decoration: const BoxDecoration(
                          gradient: LinearGradient(colors: AppColors.gradient),
                          shape: BoxShape.circle,
                        ),
                        child: const Icon(Icons.camera_alt, color: Colors.white, size: 15),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 6),
            const Center(
              child: Text('Tap to change photo',
                  style: TextStyle(color: AppColors.gray, fontSize: 12)),
            ),
            const SizedBox(height: 16),

            TextField(
              controller: _nameCtrl,
              decoration: const InputDecoration(
                  labelText: 'Full Name',
                  prefixIcon: Icon(Icons.person_outline)),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _phoneCtrl,
              keyboardType: TextInputType.phone,
              decoration: const InputDecoration(
                  labelText: 'Mobile Number',
                  prefixIcon: Icon(Icons.phone_outlined),
                  hintText: '+91 XXXXXXXXXX'),
            ),
            const SizedBox(height: 16),

            // â”€â”€ Gender selection â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€
            const Text('Gender',
                style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: AppColors.dark)),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: _GenderOption(
                    label: 'Male', emoji: '👨',
                    selected: _gender == 'male',
                    onTap: () => setState(() => _gender = 'male'),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: _GenderOption(
                    label: 'Female', emoji: '👩',
                    selected: _gender == 'female',
                    onTap: () => setState(() => _gender = 'female'),
                  ),
                ),
              ],
            ),

            const SizedBox(height: 20),
            SizedBox(
              width: double.infinity,
              child: ElevatedButton(
                onPressed: _saving ? null : _save,
                child: _saving
                    ? const SizedBox(
                        height: 20, width: 20,
                        child: CircularProgressIndicator(
                            strokeWidth: 2, color: Colors.white))
                    : const Text('Save Changes'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// â”€â”€ Gender option tile â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€
class _GenderOption extends StatelessWidget {
  final String label;
  final String emoji;
  final bool selected;
  final VoidCallback onTap;
  const _GenderOption({
    required this.label,
    required this.emoji,
    required this.selected,
    required this.onTap,
  });


  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        padding: const EdgeInsets.symmetric(vertical: 14),
        decoration: BoxDecoration(
          color: selected
              ? AppColors.primary.withValues(alpha: 0.1)
              : AppColors.light,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: selected ? AppColors.primary : AppColors.border,
            width: selected ? 1.5 : 1,
          ),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(emoji, style: const TextStyle(fontSize: 28)),
            const SizedBox(height: 4),
            Text(
              label,
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w600,
                color: selected ? AppColors.primary : AppColors.dark,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// â”€â”€ Edit skills sheet â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€
class _EditSkillsSheet extends StatefulWidget {
  final AuthProvider auth;
  const _EditSkillsSheet({required this.auth});

  @override
  State<_EditSkillsSheet> createState() => _EditSkillsSheetState();
}

const List<String> _kVehicleSkills = [
  'Delivery',
  'Driving',
  'Moving & Packing',
];

const List<String> _kSensitiveSkillsList = [
  'Cleaning',
  'Cooking',
  'Plumbing',
  'Electrical',
  'Carpentry',
  'Pet Care',
  'Babysitting',
  'Elder Care',
];

const List<String> _kGeneralSkills = [
  'Painting',
  'Gardening',
  'Shopping',
  'Photography',
  'Video Editing',
  'Graphic Design',
  'Web Development',
  'Translation',
  'Errands',
  'Assembly',
  'Event Help',
  'Security',
];

class _EditSkillsSheetState extends State<_EditSkillsSheet> {
  late List<String> _selectedSkills;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _selectedSkills = List.from(widget.auth.user?.skills ?? []);
  }

  void _toggleSkill(String skill) {
    setState(() {
      if (_selectedSkills.contains(skill)) {
        _selectedSkills.remove(skill);
      } else {
        _selectedSkills.add(skill);
        final user = widget.auth.user;
        if (isVehicleSkill(skill) && user?.vehicleVerificationStatus != 'verified') {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            _showVehicleVerificationPrompt(skill);
          });
        }
      }
    });
  }

  void _showVehicleVerificationPrompt(String skill) {
    if (!mounted) return;
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (promptCtx) => Container(
        decoration: const BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
        child: SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: const BoxDecoration(
                        color: Color(0xFFDBEAFE),
                        shape: BoxShape.circle,
                      ),
                      child: const Icon(Icons.directions_car_rounded, color: Color(0xFF1D4ED8), size: 24),
                    ),
                    const SizedBox(width: 12),
                    const Expanded(
                      child: Text(
                        'Vehicle Verification Required',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                          color: Color(0xFF1E3A8A),
                          fontFamilyFallback: ['Roboto', 'Arial', 'sans-serif'],
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Text(
                  'Skill "$skill" requires vehicle documentation (Driving License & Vehicle RC) before you can accept vehicle tasks.',
                  style: const TextStyle(
                    fontSize: 13,
                    color: Color(0xFF475569),
                    height: 1.45,
                    fontFamilyFallback: ['Roboto', 'Arial', 'sans-serif'],
                  ),
                ),
                const SizedBox(height: 18),
                SizedBox(
                  width: double.infinity,
                  height: 48,
                  child: ElevatedButton.icon(
                    onPressed: () {
                      Navigator.pop(promptCtx);
                      final router = GoRouter.of(context);
                      Navigator.pop(context);
                      final vehicleSelected = _selectedSkills.where((s) => isVehicleSkill(s)).toList();
                      router.push('/vehicle-verification', extra: {
                        'skills': vehicleSelected.isNotEmpty ? vehicleSelected : [skill],
                      });
                    },
                    icon: const Icon(Icons.drive_eta_rounded, size: 18, color: Colors.white),
                    label: const Text(
                      'Open Verification Form',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                        fontFamilyFallback: ['Roboto', 'Arial', 'sans-serif'],
                      ),
                    ),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF1E40AF),
                      foregroundColor: Colors.white,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                      elevation: 0,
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

  Future<void> _save() async {
    final user = widget.auth.user;
    final isVerified = user?.physicalVerificationStatus == 'verified';
    final isVehicleVerified = user?.vehicleVerificationStatus == 'verified';

    // Sensitive skills cannot be saved directly by unverified helpers
    final sensitiveSelected = _selectedSkills.where((s) => kSensitiveSkills.contains(s)).toList();
    if (sensitiveSelected.isNotEmpty && !isVerified) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Sensitive skills (${sensitiveSelected.join(", ")}) require admin verification. Please request onboarding verification.',
            style: const TextStyle(fontFamilyFallback: ['Roboto', 'Arial', 'sans-serif']),
          ),
          backgroundColor: AppColors.danger,
        ),
      );
      return;
    }

    // Vehicle skills cannot be saved directly by unverified helpers
    final vehicleSelected = _selectedSkills.where((s) => isVehicleSkill(s)).toList();
    if (vehicleSelected.isNotEmpty && !isVehicleVerified) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Vehicle skills (${vehicleSelected.join(", ")}) require vehicle verification (DL & RC). Please submit verification.',
            style: const TextStyle(fontFamilyFallback: ['Roboto', 'Arial', 'sans-serif']),
          ),
          backgroundColor: AppColors.danger,
        ),
      );
      return;
    }

    setState(() => _saving = true);
    final ok = await widget.auth.updateProfile(skills: _selectedSkills);
    if (!mounted) return;
    setState(() => _saving = false);
    Navigator.pop(context);

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          ok
              ? 'Skills updated successfully!'
              : (widget.auth.error ?? 'Failed to save skills. Please try again.'),
          style: const TextStyle(fontFamilyFallback: ['Roboto', 'Arial', 'sans-serif']),
        ),
        backgroundColor: ok ? AppColors.success : AppColors.danger,
        duration: const Duration(seconds: 3),
      ),
    );
  }

  Widget _buildSkillCard(
    String skill, {
    required bool isSelected,
    required bool isVehicle,
    required bool isSensitive,
    required VoidCallback onTap,
  }) {
    final Color activeColor = isSensitive
        ? const Color(0xFFD97706)
        : isVehicle
            ? const Color(0xFF1D4ED8)
            : AppColors.primary;

    final Color activeBg = isSensitive
        ? const Color(0xFFFFFBEB)
        : isVehicle
            ? const Color(0xFFEFF6FF)
            : const Color(0xFFEEF2FF);

    final Color activeBorder = isSensitive
        ? const Color(0xFFF59E0B)
        : isVehicle
            ? const Color(0xFF3B82F6)
            : AppColors.primary;

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          constraints: const BoxConstraints(minHeight: 46),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          decoration: BoxDecoration(
            color: isSelected ? activeBg : Colors.white,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: isSelected ? activeBorder : const Color(0xFFE2E8F0),
              width: isSelected ? 1.5 : 1,
            ),
            boxShadow: isSelected
                ? [
                    BoxShadow(
                      color: activeColor.withValues(alpha: 0.10),
                      blurRadius: 4,
                      offset: const Offset(0, 2),
                    ),
                  ]
                : null,
          ),
          child: Row(
            children: [
              AnimatedContainer(
                duration: const Duration(milliseconds: 140),
                width: 18,
                height: 18,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: isSelected ? activeColor : Colors.transparent,
                  border: Border.all(
                    color: isSelected ? activeColor : const Color(0xFFCBD5E1),
                    width: 1.5,
                  ),
                ),
                child: isSelected
                    ? const Icon(Icons.check, size: 12, color: Colors.white)
                    : null,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  skill,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
                    color: isSelected ? activeColor : const Color(0xFF1E293B),
                    fontFamilyFallback: const ['Roboto', 'Arial', 'sans-serif'],
                  ),
                ),
              ),
              if (isVehicle) ...[
                const SizedBox(width: 4),
                Icon(
                  Icons.directions_car_rounded,
                  size: 15,
                  color: isSelected ? activeColor : const Color(0xFF94A3B8),
                ),
              ] else if (isSensitive) ...[
                const SizedBox(width: 4),
                Icon(
                  Icons.shield_rounded,
                  size: 15,
                  color: isSelected ? activeColor : const Color(0xFF94A3B8),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildTwoColumnGrid(List<String> skills, {bool spanLastIfOdd = false}) {
    final List<Widget> rows = [];
    for (int i = 0; i < skills.length; i += 2) {
      if (i + 1 < skills.length) {
        final s1 = skills[i];
        final s2 = skills[i + 1];
        rows.add(
          Row(
            children: [
              Expanded(
                child: _buildSkillCard(
                  s1,
                  isSelected: _selectedSkills.contains(s1),
                  isVehicle: isVehicleSkill(s1),
                  isSensitive: kSensitiveSkills.contains(s1),
                  onTap: () => _toggleSkill(s1),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _buildSkillCard(
                  s2,
                  isSelected: _selectedSkills.contains(s2),
                  isVehicle: isVehicleSkill(s2),
                  isSensitive: kSensitiveSkills.contains(s2),
                  onTap: () => _toggleSkill(s2),
                ),
              ),
            ],
          ),
        );
      } else {
        final s1 = skills[i];
        if (spanLastIfOdd) {
          rows.add(
            Row(
              children: [
                Expanded(
                  child: _buildSkillCard(
                    s1,
                    isSelected: _selectedSkills.contains(s1),
                    isVehicle: isVehicleSkill(s1),
                    isSensitive: kSensitiveSkills.contains(s1),
                    onTap: () => _toggleSkill(s1),
                  ),
                ),
              ],
            ),
          );
        } else {
          rows.add(
            Row(
              children: [
                Expanded(
                  child: _buildSkillCard(
                    s1,
                    isSelected: _selectedSkills.contains(s1),
                    isVehicle: isVehicleSkill(s1),
                    isSensitive: kSensitiveSkills.contains(s1),
                    onTap: () => _toggleSkill(s1),
                  ),
                ),
                const SizedBox(width: 8),
                const Expanded(child: SizedBox.shrink()),
              ],
            ),
          );
        }
      }
      if (i + 2 < skills.length || (i + 1 < skills.length && spanLastIfOdd)) {
        rows.add(const SizedBox(height: 8));
      }
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: rows,
    );
  }

  Widget _buildSectionHeader({
    required IconData icon,
    required String title,
    required String badgeText,
    required Color badgeBg,
    required Color badgeTextColor,
    required Color iconColor,
    required Color iconBg,
    required String subtitle,
    required int selectedCount,
    required int totalCount,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 30,
                height: 30,
                decoration: BoxDecoration(
                  color: iconBg,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Icon(icon, size: 16, color: iconColor),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Row(
                  children: [
                    Text(
                      title,
                      style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                        color: Color(0xFF0F172A),
                        fontFamilyFallback: ['Roboto', 'Arial', 'sans-serif'],
                      ),
                    ),
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2.5),
                      decoration: BoxDecoration(
                        color: badgeBg,
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        badgeText,
                        style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w700,
                          color: badgeTextColor,
                          fontFamilyFallback: const ['Roboto', 'Arial', 'sans-serif'],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              if (selectedCount > 0)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF1F5F9),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(
                    '$selectedCount/$totalCount',
                    style: const TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: Color(0xFF475569),
                      fontFamilyFallback: ['Roboto', 'Arial', 'sans-serif'],
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 4),
          Padding(
            padding: const EdgeInsets.only(left: 40),
            child: Text(
              subtitle,
              style: const TextStyle(
                fontSize: 11.5,
                color: Color(0xFF64748B),
                height: 1.3,
                fontFamilyFallback: ['Roboto', 'Arial', 'sans-serif'],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSensitiveWarningBanner(List<String> sensitiveSelected, bool isPending) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFFFFFBEB),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFFDE68A)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(6),
                decoration: BoxDecoration(
                  color: const Color(0xFFFEF3C7),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: const Icon(Icons.shield_rounded, color: Color(0xFFD97706), size: 18),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  isPending
                      ? 'Verification Under Admin Review'
                      : 'Physical Onboarding Required',
                  style: const TextStyle(
                    color: Color(0xFF92400E),
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    fontFamilyFallback: ['Roboto', 'Arial', 'sans-serif'],
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            isPending
                ? 'You have submitted an onboarding request. Once Admin approves it, your sensitive skills (${sensitiveSelected.join(", ")}) will be activated on your profile.'
                : 'Sensitive skills (${sensitiveSelected.join(", ")}) cannot be saved directly without physical verification. Submit an onboarding verification request below to enable them.',
            style: const TextStyle(
              color: Color(0xFF78350F),
              fontSize: 12,
              height: 1.45,
              fontFamilyFallback: ['Roboto', 'Arial', 'sans-serif'],
            ),
          ),
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            height: 42,
            child: ElevatedButton.icon(
              onPressed: () {
                final router = GoRouter.of(context);
                Navigator.pop(context);
                router.push('/physical-onboarding', extra: {'skills': sensitiveSelected});
              },
              icon: const Icon(Icons.send_rounded, size: 16, color: Colors.white),
              label: Text(
                isPending
                    ? 'View Pending Request'
                    : 'Send Onboarding Request (${sensitiveSelected.length} sensitive)',
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: Colors.white,
                  fontFamilyFallback: ['Roboto', 'Arial', 'sans-serif'],
                ),
              ),
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFFD97706),
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(horizontal: 12),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                elevation: 0,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildVehicleWarningBanner(List<String> vehicleSelected, bool isVehiclePending) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFFEFF6FF),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFBFDBFE)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(6),
                decoration: BoxDecoration(
                  color: const Color(0xFFDBEAFE),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: const Icon(Icons.directions_car_rounded, color: Color(0xFF1D4ED8), size: 18),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  isVehiclePending
                      ? 'Vehicle Verification Under Admin Review'
                      : 'Vehicle Verification Required',
                  style: const TextStyle(
                    color: Color(0xFF1E40AF),
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    fontFamilyFallback: ['Roboto', 'Arial', 'sans-serif'],
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            isVehiclePending
                ? 'You have submitted a vehicle verification request. Once Admin approves your DL and RC, your vehicle skills (${vehicleSelected.join(", ")}) will be activated on your profile.'
                : 'Vehicle skills (${vehicleSelected.join(", ")}) require vehicle and Driving License & RC verification. Direct save is disabled. Submit verification below to activate them.',
            style: const TextStyle(
              color: Color(0xFF1E3A8A),
              fontSize: 12,
              height: 1.45,
              fontFamilyFallback: ['Roboto', 'Arial', 'sans-serif'],
            ),
          ),
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            height: 42,
            child: ElevatedButton.icon(
              onPressed: () {
                final router = GoRouter.of(context);
                Navigator.pop(context);
                router.push('/vehicle-verification', extra: {'skills': vehicleSelected});
              },
              icon: const Icon(Icons.drive_eta_rounded, size: 16, color: Colors.white),
              label: Text(
                isVehiclePending
                    ? 'View Pending Vehicle Verification'
                    : 'Open Vehicle Verification Form (${vehicleSelected.length} skills)',
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: Colors.white,
                  fontFamilyFallback: ['Roboto', 'Arial', 'sans-serif'],
                ),
              ),
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF1D4ED8),
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(horizontal: 12),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                elevation: 0,
              ),
            ),
          ),
        ],
      ),
    );
  }


  @override
  Widget build(BuildContext context) {
    final user = widget.auth.user;
    final isVerified = user?.physicalVerificationStatus == 'verified';
    final isPending = user?.physicalVerificationStatus == 'pending';
    final isVehicleVerified = user?.vehicleVerificationStatus == 'verified';
    final isVehiclePending = user?.vehicleVerificationStatus == 'pending';

    final sensitiveSelected = _selectedSkills.where((s) => kSensitiveSkills.contains(s)).toList();
    final hasSensitive = sensitiveSelected.isNotEmpty;
    final bool disableSaveForSensitive = hasSensitive && !isVerified;

    final vehicleSelected = _selectedSkills.where((s) => isVehicleSkill(s)).toList();
    final hasVehicle = vehicleSelected.isNotEmpty;
    final bool disableSaveForVehicle = hasVehicle && !isVehicleVerified;

    final bool disableSave = disableSaveForSensitive || disableSaveForVehicle;

    final vehicleSelectedCount = _selectedSkills.where((s) => isVehicleSkill(s)).length;
    final sensitiveSelectedCount = _selectedSkills.where((s) => kSensitiveSkills.contains(s)).length;
    final generalSelectedCount = _selectedSkills.where((s) => !isVehicleSkill(s) && !kSensitiveSkills.contains(s)).length;

    return Container(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.of(context).size.height * 0.90,
      ),
      decoration: const BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // Fixed Top Bar: Drag handle, Header with title, count badge, close button
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 16, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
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
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      const Text(
                        'My Skills',
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w800,
                          color: Color(0xFF0F172A),
                          fontFamilyFallback: ['Roboto', 'Arial', 'sans-serif'],
                        ),
                      ),
                      const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                        decoration: BoxDecoration(
                          color: const Color(0xFFEEF2FF),
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: Text(
                          '${_selectedSkills.length} Selected',
                          style: const TextStyle(
                            color: Color(0xFF4F46E5),
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            fontFamilyFallback: ['Roboto', 'Arial', 'sans-serif'],
                          ),
                        ),
                      ),
                      const Spacer(),
                      IconButton(
                        icon: const Icon(Icons.close_rounded, size: 22, color: Color(0xFF64748B)),
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints(),
                        onPressed: () => Navigator.pop(context),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  const Text(
                    'Select skills so AI can match you with relevant tasks',
                    style: TextStyle(
                      color: Color(0xFF64748B),
                      fontSize: 12,
                      fontFamilyFallback: ['Roboto', 'Arial', 'sans-serif'],
                    ),
                  ),
                ],
              ),
            ),
            const Divider(height: 1, color: Color(0xFFF1F5F9)),
            // Scrollable categorized skills
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // 1. Vehicle Skills
                    _buildSectionHeader(
                      icon: Icons.directions_car_rounded,
                      title: 'Vehicle Required',
                      badgeText: isVehicleVerified
                          ? 'Verified'
                          : (isVehiclePending ? 'Under Review' : 'DL & RC Required'),
                      badgeBg: isVehicleVerified
                          ? const Color(0xFFDCFCE7)
                          : (isVehiclePending ? const Color(0xFFFEF3C7) : const Color(0xFFEFF6FF)),
                      badgeTextColor: isVehicleVerified
                          ? const Color(0xFF15803D)
                          : (isVehiclePending ? const Color(0xFFB45309) : const Color(0xFF1D4ED8)),
                      iconColor: const Color(0xFF1D4ED8),
                      iconBg: const Color(0xFFDBEAFE),
                      subtitle: 'Tasks involving driving, transport, or vehicle delivery',
                      selectedCount: vehicleSelectedCount,
                      totalCount: _kVehicleSkills.length,
                    ),
                    _buildTwoColumnGrid(_kVehicleSkills, spanLastIfOdd: true),
                    const SizedBox(height: 22),

                    // 2. Sensitive / In-Home Skills
                    _buildSectionHeader(
                      icon: Icons.shield_rounded,
                      title: 'Sensitive & In-Home',
                      badgeText: isVerified
                          ? 'Verified'
                          : (isPending ? 'Under Review' : 'Verification Required'),
                      badgeBg: isVerified
                          ? const Color(0xFFDCFCE7)
                          : const Color(0xFFFEF3C7),
                      badgeTextColor: isVerified
                          ? const Color(0xFF15803D)
                          : const Color(0xFFB45309),
                      iconColor: const Color(0xFFD97706),
                      iconBg: const Color(0xFFFEF3C7),
                      subtitle: 'In-home services requiring identity & physical onboarding',
                      selectedCount: sensitiveSelectedCount,
                      totalCount: _kSensitiveSkillsList.length,
                    ),
                    _buildTwoColumnGrid(_kSensitiveSkillsList),
                    const SizedBox(height: 22),

                    // 3. General Skills
                    _buildSectionHeader(
                      icon: Icons.bolt_rounded,
                      title: 'General Skills',
                      badgeText: 'Instant Match',
                      badgeBg: const Color(0xFFEEF2FF),
                      badgeTextColor: const Color(0xFF4F46E5),
                      iconColor: const Color(0xFF4F46E5),
                      iconBg: const Color(0xFFEEF2FF),
                      subtitle: 'No extra verification needed — start accepting tasks right away',
                      selectedCount: generalSelectedCount,
                      totalCount: _kGeneralSkills.length,
                    ),
                    _buildTwoColumnGrid(_kGeneralSkills),

                    // Warning banners if restricted skills selected
                    if (disableSaveForSensitive) ...[
                      const SizedBox(height: 18),
                      _buildSensitiveWarningBanner(sensitiveSelected, isPending),
                    ],
                    if (disableSaveForVehicle) ...[
                      const SizedBox(height: 18),
                      _buildVehicleWarningBanner(vehicleSelected, isVehiclePending),
                    ],
                  ],
                ),
              ),
            ),
            const Divider(height: 1, color: Color(0xFFF1F5F9)),
            // Fixed Bottom Bar: Save Button
            Padding(
              padding: EdgeInsets.fromLTRB(
                20, 12, 20, MediaQuery.of(context).viewInsets.bottom + 16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SizedBox(
                    width: double.infinity,
                    height: 48,
                    child: ElevatedButton(
                      onPressed: (_saving || disableSave) ? null : _save,
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFF4F46E5),
                        foregroundColor: Colors.white,
                        disabledBackgroundColor: const Color(0xFFE2E8F0),
                        disabledForegroundColor: const Color(0xFF94A3B8),
                        elevation: 0,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      child: _saving
                          ? const SizedBox(
                              height: 20,
                              width: 20,
                              child: CircularProgressIndicator(
                                  strokeWidth: 2, color: Colors.white))
                          : Text(
                              disableSave
                                  ? 'Save Disabled (Verification Required)'
                                  : 'Save Skills',
                              style: const TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w700,
                                fontFamilyFallback: ['Roboto', 'Arial', 'sans-serif'],
                              ),
                            ),
                    ),
                  ),
                  if (disableSave)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Text(
                        disableSaveForVehicle && disableSaveForSensitive
                            ? 'Deselect restricted skills to save general skills, or submit required verifications.'
                            : (disableSaveForVehicle
                                ? 'Deselect vehicle skills to save general skills, or open Vehicle Verification form.'
                                : 'Deselect sensitive skills to save general skills, or send onboarding request.'),
                        style: const TextStyle(
                          fontSize: 11.5,
                          color: Color(0xFF64748B),
                          height: 1.35,
                          fontFamilyFallback: ['Roboto', 'Arial', 'sans-serif'],
                        ),
                        textAlign: TextAlign.center,
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Compact label badge rendered directly inside the top Profile Hero Card
/// displaying KYC / account verification status without a separate card box.
class _ProfileVerifiedLabelBadge extends StatelessWidget {
  final User? user;
  final VoidCallback onTap;

  const _ProfileVerifiedLabelBadge({
    required this.user,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final isVerified = user?.isKycVerified ?? false;
    final kycStatus = user?.kycStatus;
    final canReapply = user?.canReapplyKyc ?? true;
    final rem = user?.kycReapplyRemaining ?? Duration.zero;

    final IconData icon;
    final String text;
    final Color bg;
    final Color fg;
    final Color border;

    if (isVerified) {
      icon = Icons.check_circle_rounded;
      text = 'Verified';
      bg = StitchColors.accentMint;
      fg = StitchColors.accentMintInk;
      border = StitchColors.accentMintInk.withValues(alpha: 0.28);
    } else if (kycStatus == 'pending') {
      icon = Icons.hourglass_top_rounded;
      text = 'KYC Pending';
      bg = StitchColors.accentPeach;
      fg = StitchColors.accentPeachInk;
      border = StitchColors.accentPeachInk.withValues(alpha: 0.25);
    } else if (kycStatus == 'rejected') {
      icon = Icons.error_outline_rounded;
      if (!canReapply) {
        final hours = rem.inHours;
        final minutes = rem.inMinutes % 60;
        text = 'KYC Rejected · ${hours}h ${minutes}m';
      } else {
        text = 'KYC Rejected · Reapply';
      }
      bg = StitchColors.errorContainer;
      fg = StitchColors.onErrorContainer;
      border = StitchColors.error.withValues(alpha: 0.30);
    } else {
      icon = Icons.verified_user_outlined;
      text = 'Verify KYC';
      bg = StitchColors.surfaceLowest;
      fg = StitchColors.primary;
      border = StitchColors.primaryContainer.withValues(alpha: 0.35);
    }

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: isVerified ? null : onTap,
        borderRadius: BorderRadius.circular(999),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: border),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 14, color: fg),
              const SizedBox(width: 5),
              Text(
                text,
                style: TextStyle(
                  color: fg,
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ── Section header ───────────────────────────────────────────────────────────
class _SectionHeader extends StatelessWidget {
  final String text;
  const _SectionHeader(this.text);
  @override
  Widget build(BuildContext context) => Text(text,
      style: const TextStyle(
          fontWeight: FontWeight.w700,
          fontSize: 15,
          color: AppColors.dark));
}

// â”€â”€ Empty skills hint â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€
class _EmptySkillsHint extends StatelessWidget {
  final VoidCallback onAdd;
  const _EmptySkillsHint({required this.onAdd});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onAdd,
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: AppColors.light,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: AppColors.border),
        ),
        child: const Row(
          children: [
            Icon(Icons.add_circle_outline, color: AppColors.gray),
            SizedBox(width: 10),
            Expanded(
              child: Text('Add your skills to get AI-matched tasks',
                  style: TextStyle(color: AppColors.gray)),
            ),
          ],
        ),
      ),
    );
  }
}

// â”€â”€ Shared widgets â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€
class _StatCell extends StatelessWidget {
  final IconData icon;
  final String label;
  final String value;
  const _StatCell({
    required this.icon,
    required this.label,
    required this.value,
  });

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(
                color: StitchColors.surfaceLow,
                borderRadius: BorderRadius.circular(11),
                border: Border.all(color: StitchColors.outlineVariant),
              ),
              child: Icon(icon, size: 19, color: StitchColors.primary),
            ),
            const SizedBox(width: 10),
            Flexible(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    value,
                    style: const TextStyle(
                      fontWeight: FontWeight.w800,
                      fontSize: 20,
                      color: StitchColors.onSurface,
                    ),
                  ),
                  Text(
                    label,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: StitchColors.onSurfaceVariant,
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                      height: 1.2,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _MenuItem extends StatelessWidget {
  final IconData icon;
  final String title;
  final String? subtitle;
  final VoidCallback onTap;
  final String? badge;
  final Color? badgeColor;

  const _MenuItem({
    required this.icon,
    required this.title,
    this.subtitle,
    required this.onTap,
    this.badge,
    this.badgeColor,
  });


  @override
  Widget build(BuildContext context) {
    final hasCustomBadge = badgeColor != null;
    final badgeBg = hasCustomBadge
        ? badgeColor!.withValues(alpha: 0.13)
        : StitchColors.accentPeach;
    final badgeTextColor = badgeColor ?? StitchColors.accentPeachInk;

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
          child: Row(
            children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: StitchColors.surfaceLow,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: StitchColors.outlineVariant),
                ),
                alignment: Alignment.center,
                child: Icon(
                  icon,
                  color: StitchColors.primary,
                  size: 20,
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            title,
                            style: const TextStyle(
                              color: StitchColors.onSurface,
                              fontWeight: FontWeight.w600,
                              fontSize: 14.5,
                            ),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                          if (subtitle != null) ...[
                            const SizedBox(height: 1),
                            Text(
                              subtitle!,
                              style: const TextStyle(
                                color: StitchColors.onSurfaceVariant,
                                fontSize: 12.5,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ],
                        ],
                      ),
                    ),
                    if (badge != null) ...[
                      const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3.5),
                        decoration: BoxDecoration(
                          color: badgeBg,
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Text(
                          badge!,
                          style: TextStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w700,
                            color: badgeTextColor,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const Icon(
                Icons.chevron_right_rounded,
                color: StitchColors.onSurfaceMuted,
                size: 20,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _DeleteAccountInfoRow extends StatelessWidget {
  final IconData icon;
  final String text;
  const _DeleteAccountInfoRow({required this.icon, required this.text});


  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 28,
            height: 28,
            decoration: BoxDecoration(
              color: const Color(0xFFFEF2F2),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Icon(icon, size: 16, color: const Color(0xFFDC2626)),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(top: 3),
              child: Text(
                text,
                style: const TextStyle(
                  fontSize: 12.5,
                  height: 1.38,
                  color: Color(0xFF475569),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _StoreProfileRow extends StatelessWidget {
  final String label;
  final String value;
  const _StoreProfileRow({required this.label, required this.value});


  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 118,
            child: Text(
              label,
              style: const TextStyle(
                fontSize: 12.5,
                color: Color(0xFF64748B),
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
          Expanded(
            child: Text(
              value.isEmpty ? '—' : value,
              textAlign: TextAlign.right,
              style: const TextStyle(
                fontSize: 12.5,
                color: Color(0xFF0F172A),
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _GarageBentoCard extends StatelessWidget {
  final IconData icon;
  final String value;
  final String label;
  final VoidCallback onTap;

  const _GarageBentoCard({
    required this.icon,
    required this.value,
    required this.label,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.white,
      borderRadius: BorderRadius.circular(18),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(18),
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: const Color(0xFFE2E8F0)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: const Color(0xFFEFF6FF),
                  borderRadius: BorderRadius.circular(11),
                ),
                child: Icon(icon, color: const Color(0xFF2563EB), size: 20),
              ),
              const SizedBox(height: 8),
              Text(
                value,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w800,
                  color: Color(0xFF0F172A),
                ),
              ),
              const SizedBox(height: 2),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 11.5,
                  color: Color(0xFF64748B),
                  fontWeight: FontWeight.w500,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _GarageMenuGroup extends StatelessWidget {
  final List<Widget> items;

  const _GarageMenuGroup({required this.items});

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          for (var i = 0; i < items.length; i++) ...[
            if (i > 0)
              const Divider(height: 1, thickness: 1, color: Color(0xFFF1F5F9)),
            items[i],
          ],
        ],
      ),
    );
  }
}

class _ProfileHeroCornerPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final sx = size.width / 360.0;
    final sy = size.height / 220.0;
    canvas.drawPath(
      Path()
        ..addPolygon([
          Offset(240 * sx, 0),
          Offset(360 * sx, 0),
          Offset(360 * sx, 70 * sy),
          Offset(270 * sx, 85 * sy),
        ], true),
      Paint()..color = StitchColors.accentMint.withValues(alpha: 0.45),
    );
    final road = Paint()
      ..color = Colors.white.withValues(alpha: 0.55)
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(
        Offset(190 * sx, 220 * sy),
        Offset(370 * sx, 40 * sy),
        road..strokeWidth = 10 * sx);
    canvas.drawLine(
        Offset(-10 * sx, 160 * sy),
        Offset(180 * sx, -10 * sy),
        road..strokeWidth = 8 * sx);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
