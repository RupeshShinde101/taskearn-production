import 'package:flutter/material.dart';
import '../../../core/utils/legal_constants.dart';

class PrivacyScreen extends StatelessWidget {
  const PrivacyScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      appBar: AppBar(
        backgroundColor: const Color(0xFF10B981),
        foregroundColor: Colors.white,
        title: const Text('Privacy Policy',
            style: TextStyle(fontWeight: FontWeight.w700, fontSize: 18)),
        centerTitle: true,
        elevation: 0,
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _header(),
            const SizedBox(height: 16),

            _infoBox(
              'STRICT 18+ ELIGIBILITY (DPDP ACT SECTION 9): Under Section 2(f) of India\'s Digital Personal Data Protection Act, 2023, anyone under 18 years of age is legally a "child". Workmate4u is exclusively for verified adults aged 18+. We never knowingly collect, track, profile, or retain personal data of anyone under 18.',
              isWarning: true,
            ),

            _section(
              '1. Introduction & Compliance Framework',
              'WORKMATE4U PRIVATE LIMITED ("Company", "Workmate4u", "we", "us", "our") respects your privacy and processes personal data strictly in accordance with Indian law. This Privacy Policy explains what information we collect across the Workmate4u mobile app and website (https://workmate4u.com), why we process it, whom we share it with, how long we retain it, and your legal rights.\n\nThis Privacy Policy is published in compliance with Section 43A and Section 79 of the Information Technology Act, 2000, the IT (Reasonable Security Practices and Procedures and Sensitive Personal Data or Information) Rules, 2011 ("SPDI Rules"), the IT (Intermediary Guidelines and Digital Media Ethics Code) Rules, 2021, and India\'s Digital Personal Data Protection Act, 2023 ("DPDP Act, 2023"). WORKMATE4U PRIVATE LIMITED operates strictly as an intermediary technology platform; violating platform data guidelines, stalking, harassment, or illegal data disclosure by any user leads to immediate permanent ban and criminal prosecution under Indian law.',
            ),

            _infoBox(
              'Summary: We collect only what is strictly required to verify your 18+ identity, match nearby tasks, process payments/withdrawals, and protect user safety. We NEVER sell personal data and NEVER run third-party advertising trackers.',
            ),

            _section('2. Data Fiduciary & Grievance Contact', null, bullets: [
              'Data Fiduciary / Operator: WORKMATE4U PRIVATE LIMITED, India',
              'Website: https://workmate4u.com',
              'Privacy & Grievance Officer: Workmate4u Grievance Cell — info@workmate4u.com',
            ]),

            _section('3. Personal Data We Collect', null, subsections: [
              const _SubSection(
                '3.1 Registration, Profile & Age Verification Data',
                'Information you provide when registering or updating your profile:',
                bullets: [
                  'Full Name, Email Address (plus OTP verification state), and Mobile Number — identity, account security, task coordination, and transactional notices;',
                  'Date of Birth (DOB) — mandatory to verify that you are at least 18 years old under Indian law;',
                  'Terms Acceptance Timestamp & Version — legal audit trail of consent to these Terms and this Privacy Policy;',
                  'Optional Gender Selection ("male" / "female") — used solely to customize in-app illustration avatars if chosen;',
                  'Password (stored only as a salted PBKDF2-SHA256 hash, never plaintext) or Google Sign-In claims (email, name, profile photo URL, and Google account identifier);',
                  'Profile Photo, Bio, Active Profile Mode (Poster / Helper), Helper "My Skills", and Referral Code usage.',
                ],
              ),
              const _SubSection(
                '3.2 KYC Verification & Physical Onboarding Data (Sensitive Data)',
                'Collected when you verify identity or register for Sensitive Skills:',
                bullets: [
                  'Partner Category Onboarding, Portfolio, Live Photos & Vehicle/Store Proofs: When onboarding as a Store Partner, Delivery Partner, Home Service Partner, Repair Partner, or Freelancer Partner (Graphic Design & Branding, Web/App & Tech, Video & Audio Editing, Photography, Drawing & Sketching, Event Help), we collect your selected service category/specialty, live camera verification selfie (or live Store + Owner business proof photo), residential/shop address with pincode, GST registration status & 15-digit GSTIN (when toggled ON), Store catalog items/pricing, Freelancer Portfolio items (project titles, links, sample images, bio/skills) and task application proposals, and Indian Motor Vehicles Act documents (Driving Licence, RC, Motor Insurance Policy, PUC Certificate, and Commercial Permit/Fitness Certificate) strictly for 24-hour Admin verification, Poster applicant review, regulatory compliance, and anti-fraud protection;',
                  'Identity KYC: Selected document type (Aadhaar 12-digit or PAN 10-character), document number, and uploaded front/back document photos captured in our standard ID card ratio (1.59:1) frame — used strictly for identity authentication, anti-fraud, task eligibility, and payout compliance;',
                  'Physical Onboarding (Sensitive Skills: Cleaning, Delivery, Driving, Cooking, Plumbing, Electrical, Carpentry, Moving & Packing, Pet Care, Babysitting, Elder Care): Full legal name, complete residential address, primary and alternative emergency phone numbers, optional experience/driving-licence notes, and admin physical visit verification status.',
                ],
              ),
              const _SubSection(
                '3.3 Tasks, Completion Proof, Wallet & Bank Withdrawal Details',
                null,
                bullets: [
                  'Task Details & Structured Service Metadata: Task titles, structured overview fields, Home service configurations (selected package/BHK size, Home Cooking Family Size Selector & meal inclusions, hourly rate, hours, scheduled time slot stored via [HOME_BOOKING] tags), Garage & Vehicle Service details (Vehicle Type [Bike, Scooty, Car], Brand, Model, Service selection, Material/Parts preference, and Urgent/Scheduled arrival slot), Repair & Care Services inspection/booking scope, Professional/Freelancer project briefs & timelines, Grocery & Shopping item manifests ([GROCERY_ITEMS]), vehicle selection, optional Task Value Boost amounts (+₹10–₹50), pickup/drop/service addresses, saved locations, budgets, and platform fee ledgers;',
                  'Automated 59-Second Match Status Checks: After posting an eligible Delivery, Transport, or Moving task, the app schedules a single status check at 59 seconds to query whether a Helper has accepted the task and, if still open, prompts the Poster with an optional price-boost bottom sheet;',
                  'Completion Proof Photos, Freelancer Deliverables, Revisions & Work Duration: Live in-app camera-captured proof photos for physical/delivery tasks, Freelancer deliverable submissions (preview links, delivery notes, and preview images), up to 5 revision requests/history per Freelancer task, acceptance/completion timestamps used to display live work duration, ratings, reviews, rank badges, and task release/abandonment counts;',
                  'Wallet Top-Ups: Processed by Razorpay Software Pvt. Ltd. We receive payment confirmation status, transaction reference IDs, and masked instrument summaries — we do NOT store card numbers, CVV, or UPI PINs;',
                  'Bank Withdrawal Details: Bank Name, Account Holder Name, 9–18 digit Bank Account Number, and 11-character IFSC Code collected over HTTPS to execute KYC-verified NEFT/IMPS/Razorpay payouts. If you opt to "Save payment details", those details are stored locally inside device app storage (SharedPreferences) solely for your convenience.',
                ],
              ),
              const _SubSection(
                '3.4 In-App Encrypted Chat & Optional Call Coordination',
                null,
                bullets: [
                  'Task Chat Messages & Images: Messages and photos exchanged in 1-on-1 task chat are transmitted over HTTPS/TLS with application-level task-room encryption (enc:v1:), and stored to deliver history and resolve safety or payment disputes;',
                  'External Dialer / Coordination Links: When active tasks surface a quick-dial ("Call") link, tapping it launches your device\'s telecom dialer or external app. Workmate4u does NOT record voice call audio; external carriers and apps operate under their own privacy policies.',
                ],
              ),
              const _SubSection(
                '3.5 Location Tracing Consent, Radius Dispatch & Technical Logs',
                null,
                bullets: [
                  'Account Creation Location Consent & Proximity Matching (10 km / 30 km): During account registration or Google profile completion, you provide explicit consent for GPS location tracing in Helper Mode so Workmate4u can dispatch skill-matched real-time task offers exclusively within 10 km of Repair, Home, and Grocery & Shopping tasks (and within 30 km for Delivery, Moving & Transport tasks), place map pins, and estimate route distance;',
                  'Push Notifications & Real-Time Offer Signals: Firebase Cloud Messaging (FCM) device token and Socket.IO alerts for matched live task offers, Freelancer application/hire/revision updates, task_updated offer boosts, task_taken status cancellations, time_slot_reminder alerts, chats, completions, and wallet updates;',
                  'Device & Security Telemetry: Device model, OS version, app version, IP address, API error logs, and rate-limiting logs to prevent spam, fraud, and DNS/network failures;',
                  'Local Storage (SharedPreferences): Caches your JWT authentication token, location-consent flag, adaptive popup ignore/acceptance counters, active session timestamp, profile cache, Poster/Helper mode, saved task addresses, and optional saved bank payout fields on your device.',
                ],
              ),
              const _SubSection(
                '3.6 Live Helper Location Tracking & Consent (Physical & Delivery Tasks Only)',
                'In compliance with Section 6 (Informed Consent) of India\'s DPDP Act, 2023 and Google Play Location Policies:',
                bullets: [
                  'Affirmative Consent at Registration & Task Acceptance: Users consent to proximity tracing (10 km / 30 km offer radius) during account setup, and before accepting any physical, on-site, grocery, delivery, moving, or errand task, Helpers confirm that accepting the task shares live GPS coordinates with the Task Poster while the task is active;',
                  'Active-Task Live Sharing & Helper Radius Discovery: Live task tracking for a Poster starts ONLY when a Helper accepts an active physical task and stops on completion, release, or cancellation; lightweight Helper proximity pings run only while signed in in Helper Mode with location consent enabled to keep 10 km / 30 km dispatch accurate;',
                  'Professional / Freelancer Category Exemption: Remote / online Professional (Freelancer) tasks are completely exempt from live GPS tracking — no live location is collected, requested, or shown to the Task Poster for Professional category tasks;',
                  'Strictly Scoped Visibility: Live GPS coordinates, distance, and ETA are visible exclusively to the authenticated Task Poster of that specific active task on the in-app tracking mini-map — never publicly or to other users;',
                  'Initial Location Fallback: Until the first live GPS fix arrives upon task acceptance, the platform may briefly display the Helper\'s most recently recorded approximate app location solely to initiate tracking for that active physical task;',
                  'Withdrawal of Consent: Helpers may revoke location permission anytime in device Settings or release an active task (noting that live location sharing is required to execute physical/delivery tasks).',
                ],
              ),
            ]),

            _section('4. How & Why We Process Your Data', null, bullets: [
              'Verify your 18+ legal age, email OTP, KYC identity, and Sensitive Skill physical onboarding;',
              'Create and maintain your Poster/Helper account and execute marketplace contracts;',
              'Match tasks using location proximity, configured Helper skills, and automated AI ranking convenience (never profiling minors);',
              'Facilitate task chat, proof verification, wallet payments, platform fee/commission accounting (₹12 poster fee & 12% helper fee), release-limit enforcement, negative-balance holds, and ₹100+ bank payouts;',
              'Prevent scam/illegal tasks, duplicate accounts, off-platform fee evasion, and fraud;',
              'Investigate safety reports, resolve payment/quality disputes, and honour user grievances;',
              'Fulfil statutory Indian legal duties (IT Act, Income Tax, GST, PMLA, RBI, and lawful court/police directions).',
            ]),
            _infoBox(
              'Lawful Basis (DPDP Act, 2023): Processing relies on your explicit informed consent (Section 6), contractual necessity for requested services, and statutory legitimate uses under Section 7 (compliance with Indian law, court orders, fraud prevention, and safety enforcement).',
            ),

            _section('5. How Information Is Shared', null, subsections: [
              const _SubSection(
                '5.1 With Other Verified Users',
                'Before task acceptance, Task Poster identity and exact pickup, store, or delivery addresses are hidden on public Browse cards and pre-acceptance Task Details (which present structured Task Overview cards and item manifests rather than unformatted dumps) to safeguard user privacy. Once a Helper accepts a task, necessary task address details, in-app encrypted chat, call coordination, and (for non-Professional physical/delivery tasks only) the assigned Helper\'s live GPS location and ETA are shared strictly between the Poster and assigned Helper until task completion.',
              ),
              const _SubSection('5.2 With Service Providers & Infrastructure Partners', null, bullets: [
                'Razorpay Software Pvt. Ltd. — wallet top-ups, bank payouts, and payment fraud screening;',
                'Google LLC — Google Sign-In authentication, Google Play Services Geocoder, Google Maps navigation links, and DNS-over-HTTPS fallback (dns.google);',
                'Google Firebase (FCM) — real-time push notifications;',
                'Twilio SendGrid — email OTP verification and transactional email delivery;',
                'Railway & Netlify — managed cloud servers, PostgreSQL database hosting, and web CDN;',
                'OpenStreetMap Tile Servers (tile.openstreetmap.org), Nominatim, Komoot Photon & OSRM — live tracking map tile rendering, HTTPS address autocomplete, geocoding, and road-distance estimation (receives map tile/search coordinates & device IP);',
                'Cloudflare DoH (cloudflare-dns.com) — encrypted DNS fallback to keep connectivity working when carrier DNS fails.',
              ]),
              const _SubSection(
                '5.3 Legal, Regulatory & Safety Disclosures',
                'We may disclose records when strictly necessary to comply with lawful Indian court orders, police/cyber-crime requisitions under the IT Act or BNSS/BNS, tax/PMLA audits, or to investigate suspected child/adolescent exploitation, violence, or financial fraud.',
              ),
            ]),
            _infoBox(
              'Zero Data Brokering: Workmate4u does NOT sell personal data, rent contact lists, or embed third-party ad-tech SDKs.',
            ),

            _section(
              '6. International Data Transfers',
              'While our primary service targets India, certain cloud/messaging partners (such as Google/Firebase or SendGrid) may process data on servers outside India. All cross-border transfers comply with Section 16 of the DPDP Act, 2023 and applicable Government of India notifications.',
            ),

            _section('7. Data Security & Breach Response', null, bullets: [
              'HTTPS / TLS encryption across all client-server API and Socket.IO traffic;',
              'Passwords hashed using salted PBKDF2-SHA256; signed JWT tokens stored in app storage;',
              'Task chat safeguarded via TLS + task-room application encryption (enc:v1:);',
              'Restricted role-based access controls, audit logging, and automated rate-limiting on backend servers;',
              'PCI-DSS compliant card/UPI processing solely on Razorpay\'s infrastructure;',
              'In the unlikely event of a personal data breach, we will notify affected Users and the Data Protection Board of India promptly as mandated under Section 8(6) of the DPDP Act, 2023.',
            ]),

            _section('8. Data Retention Schedule',
                'Completed job cards remain visible in My Jobs / Completed History for 48 hours for quick reference, while Wallet, Net Earnings, KYC, and tax/audit records are retained strictly per statutory Indian accounting and DPDP Act, 2023 requirements.'),
            _retentionTable(),

            _section(
              '9. Your Rights Under the DPDP Act, 2023 & Account Deletion',
              'As a Data Principal in India, you may exercise the following rights:',
              bullets: [
                'Right to Access Information (s. 11): Request a summary of your personal data processed and third parties with whom it was shared;',
                'Right to Correction, Completion & Updating (s. 12): Update profile details in-app or request correction of inaccurate records;',
                'Right to Erasure / Withdraw Consent (s. 12 & s. 6): Delete your account via Profile → Delete My Account or email info@workmate4u.com. Account deletion cannot complete while active tasks, open disputes, or negative wallet balances exist, and financial, KYC, tax, and fraud-prevention records required under Indian law are preserved strictly in restricted archive until statutory expiry;',
                'Right to Nominate (s. 14): Designate an adult nominee to exercise data rights in case of incapacity or death by emailing info@workmate4u.com;',
                'Right of Grievance Redressal & Appeal (s. 13): Contact our Grievance Officer first; unresolved grievances may be escalated to the Data Protection Board of India.',
              ],
            ),

            _section(
              '10. Zero Tolerance for Children\'s & Minor Data (Under 18)',
              'Under Section 2(f) and Section 9 of the DPDP Act, 2023, any person below eighteen (18) years of age is a child. Workmate4u does NOT target, onboard, profile, monitor, or knowingly process data of individuals under 18. Date-of-birth gates restrict registration strictly to 18+ adults. If we learn that an account belongs to or is operated by someone under 18, we immediately suspend access, terminate the account, and erase non-statutory personal data (retaining only minimum fraud/compliance block identifiers where legally required). Please report any suspected underage user immediately to info@workmate4u.com.',
            ),

            _section('11. Device Permissions & Local Storage', null, bullets: [
              'Location: Nearby task matching, pickup/drop distance, map pin selection, and active-task tracking (manageable anytime in Android Settings);',
              'Camera & Photos/Media: Profile avatars, KYC Aadhaar/PAN documents, and task completion proof photos;',
              'Notifications: Real-time task alerts, chat replies, and payment confirmations;',
              'Local Storage: Used strictly for login session persistence, saved task locations, mode state, and optional saved payout fields — never for ad tracking.',
            ]),

            _section('12. Grievance & Data Protection Officer', null, bullets: [
              'Designation: Workmate4u Grievance Cell',
              'Email: info@workmate4u.com',
              'Website: https://workmate4u.com',
              'Timeline: Acknowledged within 24 hours; resolved within 15 days under IT Rules 2021 / statutory DPDP grievance timelines.',
            ]),

            _section(
              '13. Changes to This Privacy Policy',
              'We may update this Privacy Policy periodically to reflect new app features or Indian regulatory requirements. Material updates will be notified in-app at least 7 days prior to taking effect.',
            ),

            const SizedBox(height: 16),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: const Color(0xFFD1FAE5),
                borderRadius: BorderRadius.circular(12),
              ),
              child: const Text(
                'Last Updated: $kLegalEffectiveDate\nEffective Date: $kLegalEffectiveDate\nPolicy Version: $kTermsVersion',
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: Color(0xFF065F46),
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            const SizedBox(height: 32),
          ],
        ),
      ),
    );
  }

  Widget _header() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [Color(0xFF10B981), Color(0xFF0EA5E9)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(16),
      ),
      child: const Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.shield_rounded, color: Colors.white, size: 32),
          SizedBox(height: 10),
          Text('Privacy Policy',
              style: TextStyle(
                  color: Colors.white,
                  fontSize: 22,
                  fontWeight: FontWeight.w800)),
          SizedBox(height: 4),
          Text('How Workmate4u collects, verifies, uses & protects your data (18+ Only).',
              style: TextStyle(color: Colors.white70, fontSize: 13)),
          SizedBox(height: 8),
          Text(
            'Effective Date: $kLegalEffectiveDate  •  IT Act 2000 & DPDP Act 2023',
            style: TextStyle(
                color: Colors.white70,
                fontSize: 11,
                fontWeight: FontWeight.w500),
          ),
        ],
      ),
    );
  }

  Widget _retentionTable() {
    const rows = [
      ['Account profile & DOB verification', 'While active + 30 days backup purge'],
      ['KYC (Aadhaar/PAN) & Physical Onboarding records', 'Active status + up to 8 years (PMLA / anti-fraud audit)'],
      ['Wallet, Razorpay & bank withdrawal records', 'Up to 8 years (Income Tax / PMLA / RBI regulations)'],
      ['Task records, completion proof photos, chat & reviews', 'Up to 5 years (disputes, safety & tax)'],
      ['Live task GPS tracking coordinates (physical/delivery tasks only)', 'Live sharing stops immediately on completion/cancellation; raw coordinate logs auto-deleted within 30 days'],
      ['Server security & API access logs', 'Up to 12 months'],
      ['Grievance & support tickets', 'Up to 3 years (or final legal resolution)'],
    ];
    return Container(
      margin: const EdgeInsets.only(bottom: 20),
      decoration: BoxDecoration(
        border: Border.all(color: const Color(0xFFE2E8F0)),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: const BoxDecoration(
              color: Color(0xFFF8FAFC),
              borderRadius: BorderRadius.only(
                topLeft: Radius.circular(10),
                topRight: Radius.circular(10),
              ),
            ),
            child: const Row(
              children: [
                Expanded(
                    flex: 2,
                    child: Text('Data Type',
                        style: TextStyle(
                            fontWeight: FontWeight.w700,
                            fontSize: 12,
                            color: Color(0xFF1E293B)))),
                Expanded(
                    flex: 2,
                    child: Text('Retention Period',
                        style: TextStyle(
                            fontWeight: FontWeight.w700,
                            fontSize: 12,
                            color: Color(0xFF1E293B)))),
              ],
            ),
          ),
          ...rows.asMap().entries.map((e) => Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                decoration: BoxDecoration(
                  color: e.key.isEven ? Colors.white : const Color(0xFFF8FAFC),
                  border: const Border(
                      top: BorderSide(color: Color(0xFFE2E8F0))),
                ),
                child: Row(
                  children: [
                    Expanded(
                        flex: 2,
                        child: Text(e.value[0],
                            style: const TextStyle(
                                fontSize: 12, color: Color(0xFF475569)))),
                    Expanded(
                        flex: 2,
                        child: Text(e.value[1],
                            style: const TextStyle(
                                fontSize: 12, color: Color(0xFF475569)))),
                  ],
                ),
              )),
        ],
      ),
    );
  }

  Widget _section(String title, String? body,
      {List<String>? bullets, List<_SubSection>? subsections}) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: const Color(0xFF10B981).withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(8),
              border: const Border(
                  left: BorderSide(color: Color(0xFF10B981), width: 3)),
            ),
            child: Text(title,
                style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: Color(0xFF1E293B))),
          ),
          const SizedBox(height: 8),
          if (body != null) _bodyText(body),
          if (bullets != null) _bulletList(bullets),
          if (subsections != null)
            ...subsections.map((s) => _renderSubSection(s)),
        ],
      ),
    );
  }

  Widget _renderSubSection(_SubSection s) {
    return Padding(
      padding: const EdgeInsets.only(top: 10, left: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(s.title,
              style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: Color(0xFF059669))),
          const SizedBox(height: 4),
          if (s.body != null) _bodyText(s.body!),
          if (s.bullets != null) _bulletList(s.bullets!),
        ],
      ),
    );
  }

  Widget _bodyText(String text) => Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: Text(text,
            style: const TextStyle(
                fontSize: 13, color: Color(0xFF475569), height: 1.6)),
      );

  Widget _bulletList(List<String> items) => Column(
        children: items
            .map((item) => Padding(
                  padding: const EdgeInsets.only(bottom: 5, left: 4),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('• ',
                          style: TextStyle(
                              color: Color(0xFF10B981),
                              fontWeight: FontWeight.w700,
                              fontSize: 13)),
                      Expanded(
                          child: Text(item,
                              style: const TextStyle(
                                  fontSize: 13,
                                  color: Color(0xFF475569),
                                  height: 1.5))),
                    ],
                  ),
                ))
            .toList(),
      );

  Widget _infoBox(String text, {bool isWarning = false}) => Container(
        margin: const EdgeInsets.only(bottom: 16),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color:
              isWarning ? const Color(0xFFFEF3C7) : const Color(0xFFECFDF5),
          borderRadius: BorderRadius.circular(10),
          border: Border(
              left: BorderSide(
                  color: isWarning
                      ? const Color(0xFFF59E0B)
                      : const Color(0xFF10B981),
                  width: 3)),
        ),
        child: Text(text,
            style: TextStyle(
                fontSize: 12,
                color: isWarning
                    ? const Color(0xFF92400E)
                    : const Color(0xFF065F46),
                height: 1.6)),
      );
}

class _SubSection {
  final String title;
  final String? body;
  final List<String>? bullets;
  const _SubSection(this.title, this.body, {this.bullets});
}
