import '../../core/utils/legal_constants.dart';
import 'task.dart';

class User {
  final String id;
  final String name;
  final String email;
  final String? phone;
  final DateTime? dob;
  final String? avatar;
  final String? bio;
  final String? gender; // 'male' | 'female' | null
  final List<String> skills;
  final double rating;
  final int tasksCompleted;
  final int tasksPosted;
  final int reviewsCount;
  final String rank;
  final bool isKycVerified;
  final String? kycStatus; // 'pending', 'approved', 'rejected', null
  final bool isEmailVerified;
  final bool isSuspended;
  final DateTime? suspendedUntil;
  final String? referralCode;
  final DateTime createdAt;
  /// Number of task releases made today (resets daily). Max 3 before suspension.
  final int dailyReleaseCount;
  final String? authProvider; // 'email' | 'google' | null
  final String profileMode; // 'poster' | 'helper'
  final String? physicalVerificationStatus; // 'none' | 'pending' | 'verified' | 'rejected'
  final String? vehicleVerificationStatus; // 'none' | 'pending' | 'verified' | 'rejected'

  final String? kycFlagReason;
  final DateTime? kycRejectedAt;
  final String? physicalVerificationRejectReason;
  final DateTime? physicalVerificationRejectedAt;
  final String? vehicleVerificationRejectReason;
  final DateTime? vehicleVerificationRejectedAt;
  final String? partnerCategory; // 'store' | 'repair' | 'home' | 'delivery' | null
  final String? partnerSubcategory; // e.g. 'grocery', 'electrician', 'cleaning', 'bike'
  final String? partnerOnboardingStatus; // 'none' | 'pending' | 'verified' | 'rejected'
  final String? partnerOnboardingNotes;
  final DateTime? partnerOnboardingSubmittedAt;
  final String? partnerAddress;
  final String? partnerPincode;
  final bool locationTrackingConsent;

  User({
    required this.id,
    required this.name,
    required this.email,
    this.phone,
    this.dob,
    this.avatar,
    this.bio,
    this.gender,
    this.skills = const [],
    this.rating = 0.0,
    this.tasksCompleted = 0,
    this.tasksPosted = 0,
    this.reviewsCount = 0,
    this.rank = 'New',
    this.isKycVerified = false,
    this.kycStatus,
    this.isEmailVerified = false,
    this.isSuspended = false,
    this.suspendedUntil,
    this.referralCode,
    required this.createdAt,
    this.dailyReleaseCount = 0,
    this.authProvider,
    this.profileMode = 'poster',
    this.physicalVerificationStatus,
    this.vehicleVerificationStatus,
    this.kycFlagReason,
    this.kycRejectedAt,
    this.physicalVerificationRejectReason,
    this.physicalVerificationRejectedAt,
    this.vehicleVerificationRejectReason,
    this.vehicleVerificationRejectedAt,
    this.partnerCategory,
    this.partnerSubcategory,
    this.partnerOnboardingStatus,
    this.partnerOnboardingNotes,
    this.partnerOnboardingSubmittedAt,
    this.partnerAddress,
    this.partnerPincode,
    this.locationTrackingConsent = false,
  });

  bool get isConfirmedUnderage => dob != null && !isEligibleAdultDob(dob!);
  bool get isGoogleUser =>
      (authProvider ?? '').trim().toLowerCase() == 'google';
  bool get hasSelectedPartnerCategory =>
      partnerCategory != null && partnerCategory!.trim().isNotEmpty;
  bool get isGaragePartner {
    final sub = (partnerSubcategory ?? '').trim().toLowerCase();
    return sub == 'garage' || sub == 'vehicle';
  }
  bool get isStorePartner =>
      (partnerCategory ?? '').trim().toLowerCase() == 'store' &&
      !isGaragePartner;
  bool get isDeliveryPartner =>
      (partnerCategory ?? '').trim().toLowerCase() == 'delivery';
  bool get isHomePartner =>
      (partnerCategory ?? '').trim().toLowerCase() == 'home';
  bool get isRepairPartner =>
      (partnerCategory ?? '').trim().toLowerCase() == 'repair' ||
      ((partnerCategory ?? '').trim().toLowerCase() == 'store' &&
          isGaragePartner);
  bool get isFreelancerPartner =>
      (partnerCategory ?? '').trim().toLowerCase() == 'freelancer';
  bool get isCarePartner =>
      (partnerCategory ?? '').trim().toLowerCase() == 'care';
  bool get isPartnerOnboardingVerified {
    final onb = (partnerOnboardingStatus ?? 'none').trim().toLowerCase();
    if (onb == 'verified' || onb == 'approved') return true;
    final veh = (vehicleVerificationStatus ?? 'none').trim().toLowerCase();
    final phy = (physicalVerificationStatus ?? 'none').trim().toLowerCase();
    if (isDeliveryPartner && (veh == 'verified' || veh == 'approved')) return true;
    if ((isHomePartner || isRepairPartner || isFreelancerPartner || isCarePartner) &&
        (phy == 'verified' || phy == 'approved')) {
      return true;
    }
    return false;
  }
  bool get isPartnerOnboardingRejected {
    if (isPartnerOnboardingVerified) return false;
    final onb = (partnerOnboardingStatus ?? 'none').trim().toLowerCase();
    final kyc = (kycStatus ?? 'none').trim().toLowerCase();
    final veh = (vehicleVerificationStatus ?? 'none').trim().toLowerCase();
    final phy = (physicalVerificationStatus ?? 'none').trim().toLowerCase();
    if (onb == 'rejected' || kyc == 'rejected') return true;
    if (isDeliveryPartner && veh == 'rejected') return true;
    if ((isHomePartner || isRepairPartner || isFreelancerPartner || isCarePartner) &&
        phy == 'rejected') {
      return true;
    }
    return false;
  }
  bool get isPartnerOnboardingPending {
    if (isPartnerOnboardingRejected || isPartnerOnboardingVerified) return false;
    final onb = (partnerOnboardingStatus ?? 'none').trim().toLowerCase();
    return const {
      'pending',
      'new request',
      'submitted',
      'submitted by partner',
      'awaiting assignment',
      'assigned',
      'appointment scheduled',
      'visit started',
      'physical verification in progress',
      'verification submitted',
      'awaiting team leader review',
      'correction required',
      'reverification required',
      'team review completed',
      'awaiting admin decision',
      'under review',
      'under_review',
      'in_progress',
      'scheduled',
      'final_review',
      'action_required',
      'on hold',
    }.contains(onb);
  }

  /// Remaining time inside the 24-hour admin review SLA before auto-rejection.
  Duration? get pendingReviewRemaining {
    if (!isPartnerOnboardingPending || partnerOnboardingSubmittedAt == null) {
      return null;
    }
    return partnerOnboardingSubmittedAt!
        .toLocal()
        .add(const Duration(hours: 24))
        .difference(DateTime.now());
  }

  bool get isPendingTimedOut24h {
    final rem = pendingReviewRemaining;
    return rem != null && rem <= Duration.zero;
  }

  String? get effectiveOnboardingRejectionReason {
    for (final r in [
      partnerOnboardingNotes,
      kycFlagReason,
      vehicleVerificationRejectReason,
      physicalVerificationRejectReason,
    ]) {
      if (r != null && r.trim().isNotEmpty) return r.trim();
    }
    return null;
  }

  DateTime? get effectiveOnboardingRejectedAt {
    final candidates = [
      if (isDeliveryPartner) vehicleVerificationRejectedAt,
      if (isHomePartner || isRepairPartner || isFreelancerPartner || isCarePartner)
        physicalVerificationRejectedAt,
      kycRejectedAt,
      vehicleVerificationRejectedAt,
      physicalVerificationRejectedAt,
    ].whereType<DateTime>().toList();
    if (candidates.isEmpty) return null;
    candidates.sort((a, b) => b.compareTo(a));
    return candidates.first;
  }

  /// Remaining 24-hour cooling period specifically for this rejected account.
  Duration? get onboardingCooldownRemaining {
    if (!isPartnerOnboardingRejected) return null;
    final rejectedAt = effectiveOnboardingRejectedAt;
    if (rejectedAt == null) return null;
    final diff =
        rejectedAt.toLocal().add(const Duration(hours: 24)).difference(DateTime.now());
    return diff.isNegative ? Duration.zero : diff;
  }

  factory User.fromJson(Map<String, dynamic> json) {
    final kycStatus = json['kyc_status']?.toString();
    final rawDob = json['dob'] ?? json['date_of_birth'] ?? json['dateOfBirth'];
    return User(
      id: json['id']?.toString() ?? json['_id']?.toString() ?? '',
      name: Task.unescapeHtml((json['name'] ?? '').toString()),
      email: json['email'] ?? '',
      phone: json['phone'],
      dob: rawDob != null && rawDob.toString().trim().isNotEmpty
          ? DateTime.tryParse(rawDob.toString().trim())
          : null,
      avatar: json['avatar'] ?? json['profilePhoto'],
      bio: json['bio'] != null ? Task.unescapeHtml(json['bio'].toString()) : null,
      gender: json['gender']?.toString(),
      skills: (json['skills'] as List? ?? []).map((s) => s.toString()).toList(),
      rating: double.tryParse((json['rating'] ?? 0).toString()) ?? 0.0,
      tasksCompleted: json['tasksCompleted'] ?? json['tasks_completed'] ?? 0,
      tasksPosted: json['tasksPosted'] ?? json['tasks_posted'] ?? 0,
      reviewsCount: json['reviewsCount'] ?? json['reviews_count'] ?? 0,
      rank: json['rank'] ?? 'New',
      // Treat as verified when ANY known KYC field indicates approval
      isKycVerified: (json['kyc_verified'] == true) ||
          (json['kycVerified'] == true) ||
          (json['is_kyc_verified'] == true) ||
          (kycStatus == 'approved') ||
          (kycStatus == 'verified') ||
          (json['kycStatus']?.toString() == 'approved') ||
          (json['kycStatus']?.toString() == 'verified'),
      kycStatus: kycStatus ?? json['kycStatus']?.toString(),
      isEmailVerified: json['email_verified'] == true ||
          json['is_email_verified'] == true ||
          json['emailVerified'] == true,
      isSuspended: json['is_suspended'] ?? false,
      suspendedUntil: json['suspended_until'] != null
          ? DateTime.tryParse(json['suspended_until'].toString())
          : (json['suspension_ends_at'] != null
              ? DateTime.tryParse(json['suspension_ends_at'].toString())
              : null),
      referralCode: json['referral_code'],
      createdAt: json['created_at'] != null
          ? DateTime.tryParse(json['created_at']) ?? DateTime.now()
          : DateTime.now(),
      dailyReleaseCount: int.tryParse(
              (json['dailyReleaseCount'] ?? json['daily_release_count'] ?? 0).toString()) ?? 0,
      authProvider: (json['auth_provider'] ?? json['authProvider'])?.toString(),
      profileMode: json['profile_mode']?.toString() ?? json['profileMode']?.toString() ?? 'poster',
      physicalVerificationStatus: json['physical_verification_status']?.toString() ?? json['physicalVerificationStatus']?.toString(),
      vehicleVerificationStatus: json['vehicle_verification_status']?.toString() ?? json['vehicleVerificationStatus']?.toString(),
      kycFlagReason: json['kyc_flag_reason']?.toString() ?? json['kycFlagReason']?.toString(),
      kycRejectedAt: json['kyc_rejected_at'] != null
          ? DateTime.tryParse(json['kyc_rejected_at'].toString())
          : null,
      physicalVerificationRejectReason: json['physical_verification_reject_reason']?.toString() ?? json['physicalVerificationRejectReason']?.toString(),
      physicalVerificationRejectedAt: json['physical_verification_rejected_at'] != null
          ? DateTime.tryParse(json['physical_verification_rejected_at'].toString())
          : null,
      vehicleVerificationRejectReason: json['vehicle_verification_reject_reason']?.toString() ?? json['vehicleVerificationRejectReason']?.toString(),
      vehicleVerificationRejectedAt: json['vehicle_verification_rejected_at'] != null
          ? DateTime.tryParse(json['vehicle_verification_rejected_at'].toString())
          : null,
      partnerCategory: json['partner_category']?.toString() ?? json['partnerCategory']?.toString(),
      partnerSubcategory: json['partner_subcategory']?.toString() ?? json['partnerSubcategory']?.toString(),
      partnerOnboardingStatus: json['partner_onboarding_status']?.toString() ?? json['partnerOnboardingStatus']?.toString(),
      partnerOnboardingNotes: json['partner_onboarding_notes']?.toString() ?? json['partnerOnboardingNotes']?.toString(),
      partnerOnboardingSubmittedAt: (json['partnerOnboardingSubmittedAt'] ?? json['partner_onboarding_submitted_at']) != null
          ? DateTime.tryParse((json['partnerOnboardingSubmittedAt'] ?? json['partner_onboarding_submitted_at']).toString())
          : null,
      partnerAddress: json['partner_address']?.toString() ?? json['partnerAddress']?.toString(),
      partnerPincode: json['partner_pincode']?.toString() ?? json['partnerPincode']?.toString(),
      locationTrackingConsent: (json['location_tracking_consent'] == true) ||
          (json['locationTrackingConsent'] == true),
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'email': email,
        'phone': phone,
        if (dob != null)
          'dob':
              '${dob!.year}-${dob!.month.toString().padLeft(2, '0')}-${dob!.day.toString().padLeft(2, '0')}',
        'avatar': avatar,
        'bio': bio,
        'gender': gender,
        'skills': skills,
        'rating': rating,
        'tasks_completed': tasksCompleted,
        'tasks_posted': tasksPosted,
        'kyc_verified': isKycVerified,
        'kyc_status': kycStatus,
        'email_verified': isEmailVerified,
        'is_suspended': isSuspended,
        'referral_code': referralCode,
        'created_at': createdAt.toIso8601String(),
        'dailyReleaseCount': dailyReleaseCount,
        'auth_provider': authProvider,
        'profile_mode': profileMode,
        'physical_verification_status': physicalVerificationStatus,
        'vehicle_verification_status': vehicleVerificationStatus,
        'kyc_flag_reason': kycFlagReason,
        'kyc_rejected_at': kycRejectedAt?.toIso8601String(),
        'physical_verification_reject_reason': physicalVerificationRejectReason,
        'physical_verification_rejected_at': physicalVerificationRejectedAt?.toIso8601String(),
        'vehicle_verification_reject_reason': vehicleVerificationRejectReason,
        'vehicle_verification_rejected_at': vehicleVerificationRejectedAt?.toIso8601String(),
        'partner_category': partnerCategory,
        'partner_subcategory': partnerSubcategory,
        'partner_onboarding_status': partnerOnboardingStatus,
        'partner_onboarding_notes': partnerOnboardingNotes,
        if (partnerOnboardingSubmittedAt != null)
          'partner_onboarding_submitted_at': partnerOnboardingSubmittedAt!.toIso8601String(),
        'partner_address': partnerAddress,
        'partner_pincode': partnerPincode,
        'location_tracking_consent': locationTrackingConsent,
      };

  User copyWith({
    String? id,
    String? name,
    String? email,
    String? phone,
    DateTime? dob,
    String? avatar,
    String? bio,
    String? gender,
    List<String>? skills,
    double? rating,
    int? tasksCompleted,
    int? tasksPosted,
    int? reviewsCount,
    String? rank,
    bool? isKycVerified,
    String? kycStatus,
    bool? isEmailVerified,
    bool? isSuspended,
    DateTime? suspendedUntil,
    String? referralCode,
    DateTime? createdAt,
    int? dailyReleaseCount,
    String? authProvider,
    String? profileMode,
    String? physicalVerificationStatus,
    String? vehicleVerificationStatus,
    String? kycFlagReason,
    DateTime? kycRejectedAt,
    String? physicalVerificationRejectReason,
    DateTime? physicalVerificationRejectedAt,
    String? vehicleVerificationRejectReason,
    DateTime? vehicleVerificationRejectedAt,
    String? partnerCategory,
    String? partnerSubcategory,
    String? partnerOnboardingStatus,
    String? partnerOnboardingNotes,
    DateTime? partnerOnboardingSubmittedAt,
    String? partnerAddress,
    String? partnerPincode,
    bool? locationTrackingConsent,
  }) =>
      User(
        id: id ?? this.id,
        name: name ?? this.name,
        email: email ?? this.email,
        phone: phone ?? this.phone,
        dob: dob ?? this.dob,
        avatar: avatar ?? this.avatar,
        bio: bio ?? this.bio,
        gender: gender ?? this.gender,
        skills: skills ?? this.skills,
        rating: rating ?? this.rating,
        tasksCompleted: tasksCompleted ?? this.tasksCompleted,
        tasksPosted: tasksPosted ?? this.tasksPosted,
        reviewsCount: reviewsCount ?? this.reviewsCount,
        rank: rank ?? this.rank,
        isKycVerified: isKycVerified ?? this.isKycVerified,
        kycStatus: kycStatus ?? this.kycStatus,
        isEmailVerified: isEmailVerified ?? this.isEmailVerified,
        isSuspended: isSuspended ?? this.isSuspended,
        suspendedUntil: suspendedUntil ?? this.suspendedUntil,
        referralCode: referralCode ?? this.referralCode,
        createdAt: createdAt ?? this.createdAt,
        dailyReleaseCount: dailyReleaseCount ?? this.dailyReleaseCount,
        authProvider: authProvider ?? this.authProvider,
        profileMode: profileMode ?? this.profileMode,
        physicalVerificationStatus: physicalVerificationStatus ?? this.physicalVerificationStatus,
        vehicleVerificationStatus: vehicleVerificationStatus ?? this.vehicleVerificationStatus,
        kycFlagReason: kycFlagReason ?? this.kycFlagReason,
        kycRejectedAt: kycRejectedAt ?? this.kycRejectedAt,
        physicalVerificationRejectReason: physicalVerificationRejectReason ?? this.physicalVerificationRejectReason,
        physicalVerificationRejectedAt: physicalVerificationRejectedAt ?? this.physicalVerificationRejectedAt,
        vehicleVerificationRejectReason: vehicleVerificationRejectReason ?? this.vehicleVerificationRejectReason,
        vehicleVerificationRejectedAt: vehicleVerificationRejectedAt ?? this.vehicleVerificationRejectedAt,
        partnerCategory: partnerCategory ?? this.partnerCategory,
        partnerSubcategory: partnerSubcategory ?? this.partnerSubcategory,
        partnerOnboardingStatus: partnerOnboardingStatus ?? this.partnerOnboardingStatus,
        partnerOnboardingNotes: partnerOnboardingNotes ?? this.partnerOnboardingNotes,
        partnerOnboardingSubmittedAt: partnerOnboardingSubmittedAt ?? this.partnerOnboardingSubmittedAt,
        partnerAddress: partnerAddress ?? this.partnerAddress,
        partnerPincode: partnerPincode ?? this.partnerPincode,
        locationTrackingConsent: locationTrackingConsent ?? this.locationTrackingConsent,
      );

  /// Returns remaining Duration before user can reapply for KYC (24 hours after rejection).
  Duration? get kycReapplyRemaining {
    if (kycStatus != 'rejected' || kycRejectedAt == null) return null;
    final diff = kycRejectedAt!.toLocal().add(const Duration(hours: 24)).difference(DateTime.now());
    return diff.isNegative ? Duration.zero : diff;
  }

  bool get canReapplyKyc {
    if (kycStatus != 'rejected') return true;
    final rem = kycReapplyRemaining;
    return rem == null || rem == Duration.zero;
  }

  /// Returns remaining Duration before helper can reapply for physical onboarding.
  Duration? get physicalVerificationReapplyRemaining {
    if (physicalVerificationStatus != 'rejected' || physicalVerificationRejectedAt == null) return null;
    final diff = physicalVerificationRejectedAt!.toLocal().add(const Duration(hours: 24)).difference(DateTime.now());
    return diff.isNegative ? Duration.zero : diff;
  }

  bool get canReapplyPhysicalVerification {
    if (physicalVerificationStatus != 'rejected') return true;
    final rem = physicalVerificationReapplyRemaining;
    return rem == null || rem == Duration.zero;
  }

  /// Returns remaining Duration before helper can reapply for vehicle verification.
  Duration? get vehicleVerificationReapplyRemaining {
    if (vehicleVerificationStatus != 'rejected' || vehicleVerificationRejectedAt == null) return null;
    final diff = vehicleVerificationRejectedAt!.toLocal().add(const Duration(hours: 24)).difference(DateTime.now());
    return diff.isNegative ? Duration.zero : diff;
  }

  bool get canReapplyVehicleVerification {
    if (vehicleVerificationStatus != 'rejected') return true;
    final rem = vehicleVerificationReapplyRemaining;
    return rem == null || rem == Duration.zero;
  }

  /// Returns a copy of this User with only the avatar replaced.
  /// Preserves ALL fields (unlike toJson→fromJson which loses rank etc.).
  User copyWithAvatar(String? newAvatar) => User(
        id: id,
        name: name,
        email: email,
        phone: phone,
        dob: dob,
        avatar: newAvatar,
        bio: bio,
        gender: gender,
        skills: skills,
        rating: rating,
        tasksCompleted: tasksCompleted,
        tasksPosted: tasksPosted,
        reviewsCount: reviewsCount,
        rank: rank,
        isKycVerified: isKycVerified,
        kycStatus: kycStatus,
        isEmailVerified: isEmailVerified,
        isSuspended: isSuspended,
        suspendedUntil: suspendedUntil,
        referralCode: referralCode,
        createdAt: createdAt,
        dailyReleaseCount: dailyReleaseCount,
        authProvider: authProvider,
        profileMode: profileMode,
        physicalVerificationStatus: physicalVerificationStatus,
        vehicleVerificationStatus: vehicleVerificationStatus,
        kycFlagReason: kycFlagReason,
        kycRejectedAt: kycRejectedAt,
        physicalVerificationRejectReason: physicalVerificationRejectReason,
        physicalVerificationRejectedAt: physicalVerificationRejectedAt,
        vehicleVerificationRejectReason: vehicleVerificationRejectReason,
        vehicleVerificationRejectedAt: vehicleVerificationRejectedAt,
        partnerCategory: partnerCategory,
        partnerSubcategory: partnerSubcategory,
        partnerOnboardingStatus: partnerOnboardingStatus,
        partnerOnboardingNotes: partnerOnboardingNotes,
        partnerOnboardingSubmittedAt: partnerOnboardingSubmittedAt,
        partnerAddress: partnerAddress,
        partnerPincode: partnerPincode,
        locationTrackingConsent: locationTrackingConsent,
      );
}
