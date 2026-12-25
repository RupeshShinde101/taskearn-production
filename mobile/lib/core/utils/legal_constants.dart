/// Shared legal age, terms version, and eligibility helpers for WORKMATE4U PRIVATE LIMITED India.
///
/// Under Indian law (Indian Majority Act, 1875 s. 3; Indian Contract Act, 1872
/// s. 11; Child and Adolescent Labour (Prohibition and Regulation) Act, 1986;
/// Motor Vehicles Act, 1988; Information Technology Act, 2000 s. 79;
/// Bharatiya Nyaya Sanhita, 2023; Consumer Protection Act, 2019;
/// Digital Personal Data Protection Act, 2023 s. 2(f) & s. 9), users must be
/// at least 18 years old to enter binding contracts, accept or post tasks,
/// and consent to personal data processing.
library;

const String kCorporateEntityName = 'WORKMATE4U PRIVATE LIMITED';
const int kMinimumLegalAge = 18;
const String kTermsVersion = '2026-12-24';
const String kLegalEffectiveDate = 'December 24, 2026';

const String kMinAgeErrorMessage =
    'You must be at least 18 years old (legal adult age in India) to use Workmate4u.';

const String kEligibilitySummaryText =
    '18+ Adults Only (India): Users below 18 years are strictly prohibited.';

const String kIntermediaryDisclaimerText =
    'WORKMATE4U PRIVATE LIMITED is strictly a neutral technology intermediary under Section 79 of the Information Technology Act, 2000. Store Partners, Delivery Partners, Repair & Garage / Vehicle Service Partners, Home Service Partners, and Freelancer / Professional Partners act solely as independent third-party merchants/contractors. WORKMATE4U PRIVATE LIMITED is NOT liable for merchant goods, spare parts/materials, GST/FSSAI compliance, traffic/MV Act violations, personal injury, IP/deliverable disputes, fraud, transit damages, or service disputes.';

/// Returns the user's completed age in whole years relative to [now].
int calculateAgeInYears(DateTime dob, {DateTime? now}) {
  final ref = now ?? DateTime.now();
  int age = ref.year - dob.year;
  if (ref.month < dob.month || (ref.month == dob.month && ref.day < dob.day)) {
    age--;
  }
  return age;
}

/// Returns true iff [dob] is at least [kMinimumLegalAge] (18) years old.
bool isEligibleAdultDob(DateTime dob, {DateTime? now}) {
  return calculateAgeInYears(dob, now: now) >= kMinimumLegalAge;
}

/// Returns the latest selectable calendar date that still satisfies the 18+
/// requirement relative to [now]. Handles leap-day reference dates safely so a
/// 17-year-old born on March 1 cannot pass when today is Feb 29.
DateTime maxEligibleDob({DateTime? now}) {
  final ref = now ?? DateTime.now();
  final targetYear = ref.year - kMinimumLegalAge;
  final isTargetLeap =
      (targetYear % 4 == 0 && targetYear % 100 != 0) || (targetYear % 400 == 0);
  final safeDay =
      (ref.month == 2 && ref.day == 29 && !isTargetLeap) ? 28 : ref.day;
  return DateTime(targetYear, ref.month, safeDay);
}

/// Returns a safe default `initialDate` for DOB pickers, clamped to
/// `[DateTime(1920), maxEligibleDob(now: now)]`.
DateTime defaultInitialDob({DateTime? currentDob, DateTime? now}) {
  final ref = now ?? DateTime.now();
  final maxDob = maxEligibleDob(now: ref);
  if (currentDob != null) {
    if (currentDob.isAfter(maxDob)) return maxDob;
    if (currentDob.isBefore(DateTime(1920))) return DateTime(1920);
    return currentDob;
  }
  final targetYear = ref.year - 22;
  final isTargetLeap =
      (targetYear % 4 == 0 && targetYear % 100 != 0) || (targetYear % 400 == 0);
  final safeDay =
      (ref.month == 2 && ref.day == 29 && !isTargetLeap) ? 28 : ref.day;
  final suggested = DateTime(targetYear, ref.month, safeDay);
  return suggested.isAfter(maxDob) ? maxDob : suggested;
}
