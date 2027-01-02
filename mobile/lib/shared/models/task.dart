import 'grocery_item.dart';

class CategoryBudgetSuggestion {
  final double minBudget;
  final double suggestedBudget;
  final double maxBudget;
  final String localityName;
  final String localityTier;

  const CategoryBudgetSuggestion({
    required this.minBudget,
    required this.suggestedBudget,
    required this.maxBudget,
    required this.localityName,
    required this.localityTier,
  });
}

class Task {
  final String id;
  final String title;
  final String description;
  final String category;
  final double budget;
  final double? serviceCharge;
  final String status;
  final String posterId;
  final String posterName;
  final String? posterAvatar;
  final double posterRating;
  final String? helperId;
  final String? helperName;
  final String? helperPhone;
  final double latitude;
  final double longitude;
  final String? address;
  final String? city;
  final double? distanceKm;
  final DateTime createdAt;
  final DateTime? expiresAt;
  final DateTime? acceptedAt;
  final DateTime? completedAt;
  final double? helperRating;
  final String? completionProof;
  final String? posterPhone;
  final bool isPaid;
  final bool isHidden;
  /// True when the poster has already submitted a rating for the helper on this task.
  final bool posterHasRatedHelper;
  /// True when the helper has already submitted a rating for the poster on this task.
  final bool helperHasRatedPoster;
  // ── Delivery-specific fields ──────────────────────────────────────────────
  /// For delivery/pickup tasks: the pickup / start-location address.
  final String? pickupAddress;
  /// For delivery/pickup tasks: the drop / destination address.
  final String? dropAddress;
  /// Drop location latitude (for navigation).
  final double? dropLatitude;
  /// Drop location longitude (for navigation).
  final double? dropLongitude;
  /// Release penalty amount (10% of total task value) — shown if helper abandons
  final double releasePenalty;
  /// Daily releases used (0-3) — max 3 releases per 24h before 48h suspension
  final int dailyReleasesUsed;
  /// Structured list of grocery items for grocery delivery tasks.
  final List<SelectedGroceryItem>? groceryItems;
  final String? orderType;
  final bool isPrepaid;
  final int? storeId;
  final int? storeOrderId;
  final Map<String, dynamic>? storeOrder;
  final List<Map<String, dynamic>>? storeOrders;
  final double extraStopFee;
  final String? reachedStoreAt;
  final String? reachedDeliveryAt;
  final bool hasDeliveryOtp;
  final String? deliveryOtp;
  final String? deliveryOtpVerifiedAt;
  final bool isTwoStageEscrow;
  final String? escrowStage;
  final String? stage1Otp;
  final String? stage1ReleasedAt;
  final double? stage1ReleasedAmount;
  final double? stage1PartnerNet;
  final double? stage2PartnerNet;
  final String? galleryLink;
  final String? gallerySubmittedAt;
  final Map<String, dynamic>? careDetails;
  final String? emergencyContact;
  final List<Map<String, dynamic>> careLogs;
  final bool hasJobDoneOtp;
  final String? jobDoneOtp;
  final String? jobDoneAt;
  final String? jobOtpVerifiedAt;
  final String? serviceReachedAt;
  final String? deliverableUrl;
  final String? deliverableFileName;
  final String? deliverableNote;
  final String? revisionNote;
  final int revisionCount;
  final int maxRevisions;
  final int applicantsCount;
  final bool hasApplied;
  final String? deliveryTimeline;

  bool get isJobOtpVerified =>
      jobOtpVerifiedAt != null && jobOtpVerifiedAt!.isNotEmpty;

  bool get isDeliveryReachedLocation =>
      (reachedDeliveryAt != null && reachedDeliveryAt!.isNotEmpty) ||
      (storeOrder?['reached_delivery_at'] != null) ||
      isDeliveryOtpVerified;
  bool get hasPartnerReachedLocation =>
      serviceReachedAt != null && serviceReachedAt!.trim().isNotEmpty;
  bool get isDeliveryOtpVerified =>
      (deliveryOtpVerifiedAt != null && deliveryOtpVerifiedAt!.isNotEmpty) ||
      (storeOrder?['delivery_otp_verified_at'] != null);

  bool get isPhotographyTwoStageEscrow =>
      isPhotographyCategory(category) && (isTwoStageEscrow || budget >= 2000.0);

  bool get isStage1Released =>
      escrowStage == 'stage1_released' ||
      escrowStage == 'stage2_released' ||
      (stage1ReleasedAt != null && stage1ReleasedAt!.trim().isNotEmpty);

  bool get isStage2Released => escrowStage == 'stage2_released';

  static const double kPlatformFeeRate = 0.12;
  bool get isCareService => isCareServiceCategory(category);

  double get partnerNetPayout {
    final comm = commissionAmountFor(category, budget);
    return double.parse((budget - comm).toStringAsFixed(2));
  }

  bool get isStoreDeliveryOrder =>
      orderType != 'vehicle_service' &&
      Task.normalizeCategoryKey(category) != 'vehicle' &&
      (orderType == 'store_delivery' ||
          orderType == 'multi_store_delivery' ||
          storeOrderId != null ||
          storeOrder != null);
  bool get isMultiStoreOrder =>
      orderType == 'multi_store_delivery' ||
      (storeOrders != null && storeOrders!.length > 1);
  String? get storeOrderStatus => storeOrder?['status']?.toString();
  bool get isStoreOrderPacked =>
      storeOrder?['packed_at'] != null ||
      storeOrderStatus == 'packed' ||
      isStoreOrderPickedUp;
  bool get isDeliveryReachedStore =>
      (reachedStoreAt != null && reachedStoreAt!.isNotEmpty) ||
      storeOrder?['reached_store_at'] != null ||
      isStoreOrderPickedUp;
  bool get isStoreOtpVerified =>
      storeOrder?['otp_verified_at'] != null || isStoreOrderPickedUp;
  bool get isStoreOrderPickedUp =>
      storeOrderStatus == 'picked_up' ||
      storeOrderStatus == 'delivered' ||
      storeOrder?['picked_up_at'] != null;
  String? get storeOrderName => storeOrder?['store_name']?.toString();
  String? get storeOrderAddress => storeOrder?['store_address']?.toString();
  String? get storeOrderPhone => storeOrder?['store_phone']?.toString();
  String? get storePickupOtp =>
      (storeOrder?['pickup_otp'] ?? storeOrder?['pickupOtp'])?.toString();
  double? get storeItemsTotal => double.tryParse(
      (storeOrder?['items_total'] ?? storeOrder?['itemsTotal'] ?? '').toString());
  dynamic get storeItemsJson => storeOrder?['items_json'];

  Task({
    required this.id,
    required this.title,
    required this.description,
    required this.category,
    required this.budget,
    this.serviceCharge,
    required this.status,
    required this.posterId,
    required this.posterName,
    this.posterAvatar,
    this.posterRating = 0.0,
    this.helperId,
    this.helperName,
    this.helperPhone,
    this.posterPhone,
    required this.latitude,
    required this.longitude,
    this.address,
    this.city,
    this.distanceKm,
    required this.createdAt,
    this.expiresAt,
    this.acceptedAt,
    this.completedAt,
    this.helperRating,
    this.completionProof,
    this.isPaid = false,
    this.isHidden = false,
    this.posterHasRatedHelper = false,
    this.helperHasRatedPoster = false,
    this.pickupAddress,
    this.dropAddress,
    this.dropLatitude,
    this.dropLongitude,
    this.releasePenalty = 0.0,
    this.dailyReleasesUsed = 0,
    this.groceryItems,
    this.orderType,
    this.isPrepaid = false,
    this.storeId,
    this.storeOrderId,
    this.storeOrder,
    this.storeOrders,
    this.extraStopFee = 0.0,
    this.reachedStoreAt,
    this.reachedDeliveryAt,
    this.hasDeliveryOtp = false,
    this.deliveryOtp,
    this.deliveryOtpVerifiedAt,
    this.isTwoStageEscrow = false,
    this.escrowStage,
    this.stage1Otp,
    this.stage1ReleasedAt,
    this.stage1ReleasedAmount,
    this.stage1PartnerNet,
    this.stage2PartnerNet,
    this.galleryLink,
    this.gallerySubmittedAt,
    this.careDetails,
    this.emergencyContact,
    this.careLogs = const [],
    this.hasJobDoneOtp = false,
    this.jobDoneOtp,
    this.jobDoneAt,
    this.jobOtpVerifiedAt,
    this.serviceReachedAt,
    this.deliverableUrl,
    this.deliverableFileName,
    this.deliverableNote,
    this.revisionNote,
    this.revisionCount = 0,
    this.maxRevisions = 5,
    this.applicantsCount = 0,
    this.hasApplied = false,
    this.deliveryTimeline,
  });

  // ── Timestamp parsing ────────────────────────────────────────────────────
  // Handles three server formats:
  //  1. ISO-8601 with timezone  "2026-07-12T10:30:00+00:00" / "...Z"
  //  2. ISO-8601 naive (UTC)    "2026-07-12T10:30:00.123"   (no Z / offset)
  //  3. RFC-1123 / HTTP-date    "Thu, 12 Jul 2026 10:30:00 GMT"  ← Flask 3 default
  //
  // Format 3 caused every task to show DateTime.now() on reopen because
  // Dart's DateTime.tryParse does not understand HTTP-date strings.

  /// Parse RFC-1123 / HTTP-date strings (Flask 3's default datetime format).
  /// Returns a local DateTime, or null if the string doesn't match.
  static DateTime? _parseRfc1123(String s) {
    const months = <String, int>{
      'jan': 1, 'feb': 2, 'mar': 3, 'apr': 4, 'may': 5, 'jun': 6,
      'jul': 7, 'aug': 8, 'sep': 9, 'oct': 10, 'nov': 11, 'dec': 12,
    };
    // Split on commas + whitespace, drop empties.
    final parts = s.split(RegExp(r'[,\s]+')).where((p) => p.isNotEmpty).toList();
    // With weekday:    ['Thu', '12', 'Jul', '2026', '10:30:00', 'GMT']
    // Without weekday: ['12',  'Jul', '2026', '10:30:00', 'GMT']
    final int dayIdx, monthIdx, yearIdx, timeIdx;
    if (parts.length >= 6 && int.tryParse(parts[0]) == null) {
      dayIdx = 1; monthIdx = 2; yearIdx = 3; timeIdx = 4;
    } else if (parts.length >= 5) {
      dayIdx = 0; monthIdx = 1; yearIdx = 2; timeIdx = 3;
    } else {
      return null;
    }
    final day   = int.tryParse(parts[dayIdx]);
    final month = months[parts[monthIdx].toLowerCase()];
    final year  = int.tryParse(parts[yearIdx]);
    final tp    = parts[timeIdx].split(':');
    if (day == null || month == null || year == null || tp.isEmpty) return null;
    final hour   = int.tryParse(tp[0]);
    final minute = tp.length > 1 ? int.tryParse(tp[1]) : 0;
    final second = tp.length > 2 ? (int.tryParse(tp[2]) ?? 0) : 0;
    if (hour == null || minute == null) return null;
    // HTTP-date is always UTC; convert to device-local for display.
    return DateTime.utc(year, month, day, hour, minute, second).toLocal();
  }

  /// Parse any date/time value the server may send and return a local DateTime.
  static DateTime _parseDate(dynamic value) {
    if (value == null) return DateTime.now().toUtc();
    final s = value.toString().trim();
    if (s.isEmpty) return DateTime.now().toUtc();
    // Detect an explicit timezone marker: trailing 'Z' or an offset like +05:30
    final hasZone =
        s.endsWith('Z') || RegExp(r'[+\-]\d{2}:?\d{2}$').hasMatch(s);
    if (!hasZone) {
      final utc = DateTime.tryParse('${s}Z');
      if (utc != null) return utc; // already UTC (isUtc=true)
    }
    final dt = DateTime.tryParse(s);
    if (dt != null) return dt.isUtc ? dt : dt.toUtc();
    // Last resort: RFC-1123 / HTTP-date from Flask's default JSON encoder.
    return _parseRfc1123(s)?.toUtc() ?? DateTime.now().toUtc();
  }

  /// Like [_parseDate] but returns null for null/empty/unparseable values
  /// instead of falling back to DateTime.now().  Used for optional timestamps
  /// (completedAt, acceptedAt) so we never invent a fake timestamp.
  static DateTime? _parseDateOrNull(dynamic value) {
    if (value == null) return null;
    final s = value.toString().trim();
    if (s.isEmpty) return null;
    final hasZone =
        s.endsWith('Z') || RegExp(r'[+\-]\d{2}:?\d{2}$').hasMatch(s);
    if (!hasZone) {
      final utc = DateTime.tryParse('${s}Z');
      if (utc != null) return utc;
    }
    final dt = DateTime.tryParse(s);
    if (dt != null) return dt.isUtc ? dt : dt.toUtc();
    return _parseRfc1123(s)?.toUtc();
  }

  /// Decodes HTML entities applied by backend sanitization (`html_escape()`),
  /// handling single or repeatedly escaped entities like `&amp;amp;`.
  static String unescapeHtml(String s) {
    if (!s.contains('&')) return s;
    var result = s;
    for (var i = 0; i < 3 && result.contains('&'); i++) {
      final decoded = result
          .replaceAll('&quot;', '"')
          .replaceAll('&#34;', '"')
          .replaceAll('&#x27;', "'")
          .replaceAll('&#39;', "'")
          .replaceAll('&apos;', "'")
          .replaceAll('&lt;', '<')
          .replaceAll('&gt;', '>')
          .replaceAll('&nbsp;', ' ')
          .replaceAll('&#38;', '&')
          .replaceAll('&#x26;', '&')
          .replaceAll('&amp;', '&');
      if (decoded == result) break;
      result = decoded;
    }
    return result;
  }

  static String? _unescapeNullable(String? s) {
    if (s == null) return null;
    final clean = unescapeHtml(s);
    return clean;
  }

  /// Returns the first non-empty string value found in [map] for any of [keys].
  static String _firstNonEmpty(Map<String, dynamic>? map, List<String> keys) {
    if (map == null) return '';
    for (final key in keys) {
      final v = map[key];
      if (v != null && v.toString().trim().isNotEmpty) return v.toString().trim();
    }
    return '';
  }

  factory Task.fromJson(Map<String, dynamic> json) {
    // ── location ────────────────────────────────────────────────────────────
    // API returns either a nested `location: {lat, lng, address}` object
    // OR flat columns `location_lat`, `location_lng`, `location_address`.
    final loc = json['location'];
    final locLat = loc is Map ? loc['lat'] : null;
    final locLng = loc is Map ? loc['lng'] : null;
    final locAddr = loc is Map ? loc['address'] : null;

    // ── pickup / destination ─────────────────────────────────────────────
    // Browse/user-task API returns:
    //   location: {lat, lng, address}   ← pickup location
    //   drop_location: {lat, lng, address} | null  ← drop location
    // Some task-detail endpoints may return pickup/destination instead.
    final pickup = json['pickup'];
    final destination = json['destination'];
    // The main public API uses drop_location (not destination)
    final dropLoc = json['drop_location'];

    // ── poster ───────────────────────────────────────────────────────────────
    // The API may return the poster as any of: postedBy, poster, posted_by
    // (populated nested object) OR as flat poster_id / poster_name fields.
    // MongoDB uses _id; SQL APIs use id. Handle all variants.
    final dynamic postedByRaw =
        json['postedBy'] ?? json['poster'] ?? json['posted_by'];
    final Map<String, dynamic>? postedBy =
        postedByRaw is Map<String, dynamic> ? postedByRaw : null;

    final posterId = _firstNonEmpty(postedBy, const ['_id', 'id'])
        .isNotEmpty
        ? _firstNonEmpty(postedBy, const ['_id', 'id'])
        : (json['poster_id']?.toString() ??
            (postedByRaw is String ? postedByRaw : null) ??
            '');
    final posterName = _firstNonEmpty(
            postedBy,
            const ['name', 'fullName', 'full_name', 'username', 'displayName'])
        .isNotEmpty
        ? _firstNonEmpty(
            postedBy,
            const ['name', 'fullName', 'full_name', 'username', 'displayName'])
        : (json['poster_name']?.toString() ?? '');
    final posterRating = double.tryParse(
            (_firstNonEmpty(postedBy,
                        const ['rating', 'averageRating', 'average_rating'])
                    .isNotEmpty
                ? _firstNonEmpty(
                    postedBy,
                    const ['rating', 'averageRating', 'average_rating'])
                : (json['poster_rating']?.toString() ?? '0'))) ??
        0.0;

    // ── helper ───────────────────────────────────────────────────────────────
    final helper = json['helper'];
    final helperIdRaw = (json['helper_id']
        ?? json['accepted_by']
        ?? (helper is Map ? helper['id'] : null))?.toString();
    final helperName = (helper is Map ? helper['name'] : null)?.toString()
        ?? json['helper_name']?.toString();
    final helperPhone = (helper is Map ? helper['phone'] : null)?.toString()
        ?? json['helper_phone']?.toString();

    // ── status ───────────────────────────────────────────────────────────────
    // API uses 'active' for open/browse tasks; normalise to 'posted'
    final rawStatus = (json['status'] ?? 'active').toString();
    final status = rawStatus == 'active' ? 'posted' : rawStatus;
    final parsedCategory = unescapeHtml((json['category'] ?? '').toString());
    final rawBudget = double.tryParse(
        (json['budget'] ?? json['price'] ?? json['amount'] ?? 0).toString(),
    ) ?? 0.0;

    return Task(
      id: json['id']?.toString() ?? json['_id']?.toString() ?? '',
      title: unescapeHtml((json['title'] ?? '').toString()),
      description: unescapeHtml((json['description'] ?? '').toString()),
      category: parsedCategory,
      budget: normalizeRepairBudget(parsedCategory, rawBudget),
      serviceCharge: json['service_charge'] != null
          ? double.tryParse(json['service_charge'].toString()) ?? 0.0
          : null,
      status: status,
      posterId: posterId,
      posterName: posterName.isNotEmpty ? unescapeHtml(posterName) : 'Anonymous',
      posterAvatar: json['poster_avatar']?.toString() ?? (() {
            final a = _firstNonEmpty(postedBy, const [
              'avatar', 'profilePicture', 'profile_picture', 'photo', 'image',
            ]);
            return a.isNotEmpty ? a : null;
          })(),
      posterRating: posterRating,
      helperId: (helperIdRaw?.isEmpty ?? true) ? null : helperIdRaw,
      helperName: _unescapeNullable(helperName),
      helperPhone: (helperPhone?.isEmpty ?? true) ? null : helperPhone,
      latitude: double.tryParse(
          (locLat ?? (pickup is Map ? pickup['lat'] : null) ?? json['latitude'] ?? json['lat'] ?? json['location_lat'] ?? 0).toString()
      ) ?? 0.0,
      longitude: double.tryParse(
          (locLng ?? (pickup is Map ? pickup['lng'] : null) ?? json['longitude'] ?? json['lng'] ?? json['location_lng'] ?? 0).toString()
      ) ?? 0.0,
      address: _unescapeNullable(locAddr?.toString()
          ?? (pickup is Map ? pickup['address'] : null)?.toString()
          ?? json['address']?.toString()
          ?? json['location_address']?.toString()),
      city: _unescapeNullable(json['city']?.toString()),
      distanceKm: (json['distance_km'] ?? json['distanceKm']) != null
          ? double.tryParse(
              (json['distance_km'] ?? json['distanceKm']).toString()
            ) ?? 0.0
          : null,
      createdAt: _parseDate(
          json['created_at'] ?? json['postedAt'] ?? json['posted_at']
      ),
      expiresAt: _parseDateOrNull(json['expiresAt'] ?? json['expires_at']),
      acceptedAt: _parseDateOrNull(json['accepted_at'] ?? json['acceptedAt']),
      completedAt: _parseDateOrNull(
          json['helper_final_completed_at'] ??
          json['paid_at'] ??
          json['payment_released_at'] ??
          json['completed_at'] ??
          json['completedAt'] ??
          json['verified_at']),
      helperRating: json['helper_rating'] != null
          ? double.tryParse(json['helper_rating'].toString()) ?? 0.0
          : null,
      completionProof: json['completion_proof']?.toString(),
      posterPhone: (() {
            final p = _firstNonEmpty(postedBy, const [
              'phone', 'phoneNumber', 'phone_number', 'mobile',
              'mobileNumber', 'mobile_number', 'contact', 'contactNumber',
            ]);
            return p.isNotEmpty
                ? p
                : (json['poster_phone']?.toString()
                    ?? json['posterPhone']?.toString()  // camelCase from some backends
                    ?? json['phone']?.toString());
          })(),
      isPaid: json['is_paid'] == true || json['status'] == 'paid' || json['status'] == 'payment_released' || json['status'] == 'done',
      isHidden: json['is_hidden'] == true,
      orderType: json['order_type']?.toString() ?? json['orderType']?.toString(),
      isPrepaid: json['is_prepaid'] == true || json['isPrepaid'] == true,
      storeId: int.tryParse((json['store_id'] ?? json['storeId'] ?? '').toString()),
      storeOrderId: int.tryParse((json['store_order_id'] ?? json['storeOrderId'] ?? '').toString()),
      storeOrder: json['store_order'] is Map
          ? Map<String, dynamic>.from(json['store_order'] as Map)
          : null,
      storeOrders: (json['store_orders'] ?? json['storeOrders']) is List
          ? ((json['store_orders'] ?? json['storeOrders']) as List)
              .whereType<Map>()
              .map((e) => Map<String, dynamic>.from(e))
              .toList()
          : null,
      extraStopFee: double.tryParse(
              (json['extra_stop_fee'] ?? json['extraStopFee'] ?? '0')
                  .toString()) ??
          0.0,
      reachedStoreAt: (json['reached_store_at'] ?? json['reachedStoreAt'])?.toString(),
      reachedDeliveryAt: (json['reached_delivery_at'] ?? json['reachedDeliveryAt'])?.toString(),
      hasDeliveryOtp: json['has_delivery_otp'] == true || json['hasDeliveryOtp'] == true,
      deliveryOtp: (json['delivery_otp'] ?? json['deliveryOtp'])?.toString(),
      deliveryOtpVerifiedAt: (json['delivery_otp_verified_at'] ?? json['deliveryOtpVerifiedAt'])?.toString(),
      isTwoStageEscrow: json['is_two_stage_escrow'] == true ||
          json['is_two_stage_escrow'] == 1 ||
          json['isTwoStageEscrow'] == true,
      escrowStage: (json['escrow_stage'] ?? json['escrowStage'])?.toString(),
      stage1Otp: (json['stage1_otp'] ?? json['stage1Otp'])?.toString(),
      stage1ReleasedAt: (json['stage1_released_at'] ?? json['stage1ReleasedAt'])?.toString(),
      stage1ReleasedAmount: double.tryParse((json['stage1_released_amount'] ?? json['stage1ReleasedAmount'] ?? '').toString()),
      stage1PartnerNet: double.tryParse((json['stage1_partner_net'] ?? json['stage1PartnerNet'] ?? '').toString()),
      stage2PartnerNet: double.tryParse((json['stage2_partner_net'] ?? json['stage2PartnerNet'] ?? '').toString()),
      galleryLink: (json['gallery_link'] ?? json['galleryLink'])?.toString(),
      gallerySubmittedAt: (json['gallery_submitted_at'] ?? json['gallerySubmittedAt'])?.toString(),
      careDetails: json['care_details'] is Map
          ? Map<String, dynamic>.from(json['care_details'] as Map)
          : null,
      emergencyContact: (json['emergency_contact'] ?? json['emergencyContact'])?.toString(),
      careLogs: json['care_logs'] is List
          ? (json['care_logs'] as List)
              .whereType<Map>()
              .map((e) => Map<String, dynamic>.from(e))
              .toList()
          : const [],
      hasJobDoneOtp: json['has_job_done_otp'] == true || json['hasJobDoneOtp'] == true,
      jobDoneOtp: (json['job_done_otp'] ?? json['jobDoneOtp'])?.toString(),
      jobDoneAt: (json['job_done_at'] ?? json['jobDoneAt'])?.toString(),
      jobOtpVerifiedAt: (json['job_otp_verified_at'] ?? json['jobOtpVerifiedAt'])?.toString(),
      serviceReachedAt: (json['service_reached_at'] ?? json['serviceReachedAt'])?.toString(),
      deliverableUrl: (json['deliverable_url'] ?? json['deliverableUrl'])?.toString(),
      deliverableFileName: (json['deliverable_file_name'] ?? json['deliverableFileName'])?.toString(),
      deliverableNote: _unescapeNullable((json['deliverable_note'] ?? json['deliverableNote'])?.toString()),
      revisionNote: _unescapeNullable((json['revision_note'] ?? json['revisionNote'])?.toString()),
      revisionCount: int.tryParse((json['revision_count'] ?? json['revisionCount'] ?? 0).toString()) ?? 0,
      maxRevisions: int.tryParse((json['max_revisions'] ?? json['maxRevisions'] ?? 5).toString()) ?? 5,
      applicantsCount: int.tryParse((json['applicants_count'] ?? json['applicantsCount'] ?? 0).toString()) ?? 0,
      hasApplied: json['has_applied'] == true || json['hasApplied'] == true,
      deliveryTimeline: (json['delivery_timeline'] ??
              json['deliveryTimeline'] ??
              json['hired_delivery_timeline'] ??
              json['hiredDeliveryTimeline'])
          ?.toString(),
      posterHasRatedHelper: json['poster_has_rated_helper'] == true,
      helperHasRatedPoster: json['helper_has_rated_poster'] == true,
      pickupAddress: _unescapeNullable((() {
        final direct = (pickup is Map ? pickup['address'] : null)?.toString()
            ?? json['pickup_address']?.toString()
            ?? json['pickupAddress']?.toString()
            ?? json['pickup_addr']?.toString()
            ?? json['from_address']?.toString();
        if (direct != null && direct.trim().isNotEmpty) return direct.trim();
        final rawAddr = locAddr?.toString() ?? json['address']?.toString() ?? json['location_address']?.toString() ?? '';
        final m = RegExp(r'Pickup:\s*(.+?)(?:\n|$)', caseSensitive: false).firstMatch(rawAddr);
        return m?.group(1)?.trim();
      })()),
      dropAddress: _unescapeNullable((() {
        final direct = (dropLoc is Map ? dropLoc['address'] : null)?.toString()
            ?? (destination is Map ? destination['address'] : null)?.toString()
            ?? json['drop_location_address']?.toString()
            ?? json['delivery_address']?.toString()
            ?? json['drop_address']?.toString()
            ?? json['dropAddress']?.toString()
            ?? json['deliveryAddress']?.toString()
            ?? json['to_address']?.toString()
            ?? json['destination_address']?.toString();
        if (direct != null && direct.trim().isNotEmpty) return direct.trim();
        final rawAddr = locAddr?.toString() ?? json['address']?.toString() ?? json['location_address']?.toString() ?? '';
        final m = RegExp(r'Drop:\s*(.+?)(?:\n|$)', caseSensitive: false).firstMatch(rawAddr);
        return m?.group(1)?.trim();
      })()),
      dropLatitude: (() {
        // Primary: drop_location nested object (browse/user-tasks API)
        if (dropLoc is Map && dropLoc['lat'] != null) {
          return double.tryParse(dropLoc['lat'].toString());
        }
        // Fallback: destination nested object (task-detail API)
        if (destination is Map && destination['lat'] != null) {
          return double.tryParse(destination['lat'].toString());
        }
        // Fallback: flat fields
        final f = json['drop_location_lat'] ?? json['drop_lat'] ?? json['drop_latitude'] ?? json['dropLat'] ?? json['destination_lat'];
        return f != null ? double.tryParse(f.toString()) : null;
      })(),
      dropLongitude: (() {
        if (dropLoc is Map && dropLoc['lng'] != null) {
          return double.tryParse(dropLoc['lng'].toString());
        }
        if (destination is Map && destination['lng'] != null) {
          return double.tryParse(destination['lng'].toString());
        }
        final f = json['drop_location_lng'] ?? json['drop_lng'] ?? json['drop_longitude'] ?? json['dropLng'] ?? json['destination_lng'];
        return f != null ? double.tryParse(f.toString()) : null;
      })(),
      releasePenalty: double.tryParse(
          (json['release_penalty'] ?? json['releasePenalty'] ?? json['penalty'] ?? 0).toString()
      ) ?? 0.0,
      dailyReleasesUsed: int.tryParse(
          (json['daily_releases_used'] ?? json['dailyReleasesUsed'] ?? json['dailyReleaseCount'] ?? 0).toString()
      ) ?? 0,
      groceryItems: Task.isGroceryOrShoppingCategory((json['category'] ?? '').toString())
          ? GroceryCatalog.parseGroceryItems(
              json['grocery_items'] ?? json['groceryItems'],
              json['description']?.toString(),
            )
          : null,
    );
  }

  int get revisionsRemaining =>
      (maxRevisions - revisionCount).clamp(0, maxRevisions);
  bool get canRequestRevision => revisionCount < maxRevisions;

  /// Parses the freelancer's committed delivery timeline string (e.g., "Same Day",
  /// "24 Hours", "2–3 Days", "1 Week", "Flexible") into a concrete [Duration].
  static Duration? parseDeliveryDuration(String? timeline) {
    final raw = (timeline ?? '').trim().toLowerCase();
    if (raw.isEmpty) return null;
    if (raw.contains('same day')) return const Duration(hours: 12);
    if (raw.contains('24 hour')) return const Duration(hours: 24);
    if (raw.contains('2–3 day') || raw.contains('2-3 day')) {
      return const Duration(days: 3);
    }
    if (raw.contains('1 week')) return const Duration(days: 7);
    if (raw.contains('flexible')) return const Duration(days: 7);

    final match = RegExp(r'(\d+)\s*(min|minute|hr|hour|day|week)').firstMatch(raw);
    if (match != null) {
      final n = int.tryParse(match.group(1) ?? '') ?? 1;
      final unit = match.group(2) ?? '';
      if (unit.startsWith('min')) return Duration(minutes: n);
      if (unit.startsWith('h')) return Duration(hours: n);
      if (unit.startsWith('d')) return Duration(days: n);
      if (unit.startsWith('w')) return Duration(days: n * 7);
    }
    return null;
  }

  /// Resolves a DateTime into local time safely even if a naive server timestamp
  /// was marked UTC by [_parseDate].
  static DateTime resolveLocalTimestamp(DateTime raw, {DateTime? reference}) {
    final now = reference ?? DateTime.now();
    if (!raw.isAfter(now)) return raw;
    final wallLocal = DateTime(
      raw.year,
      raw.month,
      raw.day,
      raw.hour,
      raw.minute,
      raw.second,
      raw.millisecond,
    );
    return wallLocal;
  }

  DateTime effectiveWorkStartLocal({DateTime? now}) {
    return resolveLocalTimestamp(acceptedAt ?? createdAt, reference: now);
  }

  DateTime? deadlineAt({String? timelineOverride, DateTime? now}) {
    final dur = parseDeliveryDuration(
      (timelineOverride != null && timelineOverride.trim().isNotEmpty)
          ? timelineOverride
          : deliveryTimeline,
    );
    if (dur == null) return null;
    return effectiveWorkStartLocal(now: now).add(dur);
  }

  bool isDeadlinePassed({String? timelineOverride, DateTime? now}) {
    final dl = deadlineAt(timelineOverride: timelineOverride, now: now);
    if (dl == null) return false;
    final ref = now ?? DateTime.now();
    final checkTime =
        ((status == 'completed' || status == 'paid') && completedAt != null)
            ? resolveLocalTimestamp(completedAt!, reference: ref)
            : ref;
    return checkTime.isAfter(dl);
  }

  /// Returns the effective agreed budget for freelancer tasks, applying a 5%
  /// reduction if the partner's committed deadline has passed.
  double effectiveFreelancerBudget({String? timelineOverride, DateTime? now}) {
    if (Task.isFreelancerCategory(category) &&
        isDeadlinePassed(timelineOverride: timelineOverride, now: now)) {
      return double.parse((budget * 0.95).toStringAsFixed(2));
    }
    return budget;
  }

  double effectivePosterTotal({String? timelineOverride, DateTime? now}) {
    final effBudget =
        effectiveFreelancerBudget(timelineOverride: timelineOverride, now: now);
    return effBudget +
        (serviceCharge ?? 0.0) +
        Task.posterPlatformFeeForCategory(category);
  }

  /// True for task categories that involve a pickup-to-drop delivery route.
  bool get isDeliveryType =>
      const {'delivery', 'pickup', 'transport', 'moving', 'groceries', 'grocery'}.contains(category.toLowerCase());

  /// Whether this task belongs to delivery / pickup / transport / moving categories.
  bool get isDeliveryCategory =>
      const {'delivery', 'pickup', 'transport', 'moving', 'groceries', 'grocery', 'shopping', 'errands'}.contains(category.toLowerCase());

  /// True for categories under Repair (where service materials/parts are paid separately by the poster).
  static bool isRepairCategory(String categoryId) {
    const repairCats = {'electrician', 'plumbing', 'carpentry', 'vehicle', 'painting'};
    return repairCats.contains(_normalizeCategoryKey(categoryId));
  }

  /// Current market visiting charge (fixed inspection & diagnosis fee, min ₹120) for repair child categories.
  static double fixedVisitPriceForRepairCategory(String category) {
    switch (_normalizeCategoryKey(category)) {
      case 'electrician':
      case 'plumbing':
      case 'painting':
        return 120.0;
      case 'carpentry':
        return 149.0;
      case 'vehicle':
        return 179.0;
      default:
        return 120.0;
    }
  }

  /// Normalizes legacy fixed visit prices (₹199/₹249/₹299 or ₹150/₹200) returned
  /// by existing records to the current market visit price for display/checkout.
  static double normalizeRepairBudget(String category, double rawBudget) {
    final cat = _normalizeCategoryKey(category);
    if (!isRepairCategory(cat)) return rawBudget;
    const legacyByCategory = <String, List<double>>{
      'electrician': [199.0, 150.0],
      'plumbing': [199.0, 150.0],
      'painting': [199.0, 150.0],
      'carpentry': [249.0, 200.0],
      'vehicle': [299.0, 200.0],
    };
    final legacy = legacyByCategory[cat];
    if (legacy != null &&
        legacy.any((old) => (rawBudget - old).abs() < 0.01)) {
      return fixedVisitPriceForRepairCategory(cat);
    }
    return rawBudget;
  }

  /// Display title for the repair visiting fee.
  static String repairVisitTitle(String category) {
    switch (_normalizeCategoryKey(category)) {
      case 'electrician':
        return 'Electrician Visiting Fee';
      case 'plumbing':
        return 'Plumber Visiting Fee';
      case 'carpentry':
        return 'Carpenter Visiting Fee';
      case 'painting':
        return 'Painter Visiting Fee';
      case 'vehicle':
        return 'Mechanic Visiting Fee';
      default:
        return 'Repair Visiting Fee';
    }
  }

  /// Whether this task is in the repair category hierarchy.
  bool get isRepairCategoryType => isRepairCategory(category);

  /// True for categories under Care Services (Child Care, Elder Care, Pet Care).
  static bool isCareServiceCategory(String categoryId) {
    const careCats = {'child_care', 'elder_care', 'pet_care'};
    return careCats.contains(_normalizeCategoryKey(categoryId));
  }

  /// True for on-site/location-based categories under Professional.
  static bool isProfessionalOnSiteCategory(String categoryId) {
    const proOnSiteCats = {'photography', 'drawing', 'event_help'};
    return proOnSiteCats.contains(_normalizeCategoryKey(categoryId));
  }

  /// True for categories that use the Home-style Step 1 Location -> Step 2 Pricing flow.
  static bool usesLocationScreenFlow(String categoryId) {
    return isRepairCategory(categoryId) ||
        isHomeServiceCategory(categoryId) ||
        isProfessionalOnSiteCategory(categoryId) ||
        isCareServiceCategory(categoryId);
  }

  /// True for categories under Home (Cleaning, Cooking, Laundry, Gardening, Beauty).
  static bool isHomeServiceCategory(String categoryId) {
    const homeCats = {'cleaning', 'cooking', 'laundry', 'gardening', 'beauty', 'home'};
    return homeCats.contains(_normalizeCategoryKey(categoryId));
  }

  /// True for Home or Repair categories (uses Job Done OTP + Razorpay workflow).
  static bool isHomeOrRepairCategory(String categoryId) {
    final key = _normalizeCategoryKey(categoryId);
    return isHomeServiceCategory(key) || isRepairCategory(key) || key == 'repair';
  }

  bool get isHomeOrRepair => isHomeOrRepairCategory(category);
  bool get usesJobDoneOtp => isHomeOrRepair || isCareService;

  /// Standard fixed price for Home parent child categories.
  static double fixedPriceForHomeCategory(String category) {
    switch (_normalizeCategoryKey(category)) {
      case 'laundry':
        return 60.0;
      case 'cooking':
        return 79.0;
      case 'gardening':
        return 250.0;
      case 'beauty':
        return 350.0;
      case 'cleaning':
      default:
        return 129.0;
    }
  }

  /// Display title for Home child category booking.
  static String homeServiceTitle(String category) {
    switch (_normalizeCategoryKey(category)) {
      case 'cleaning':
        return 'Home Cleaning Service';
      case 'cooking':
        return 'Home Cooking Service';
      case 'laundry':
        return 'Laundry & Ironing Service';
      case 'gardening':
        return 'Gardening & Lawn Care';
      case 'beauty':
        return 'Beauty & Salon at Home';
      default:
        return 'Home Service';
    }
  }

  static bool isGroceryCategory(String categoryId) {
    final c = _normalizeCategoryKey(categoryId);
    return const {
      'groceries',
      'grocery',
      'vegetable_shop',
      'vegetables',
      'dairy',
      'milk',
      'bakery',
      'supermarket',
    }.contains(c);
  }

  static bool isPhotographyCategory(String categoryId) {
    final c = _normalizeCategoryKey(categoryId);
    return c == 'photography' || c == 'photo';
  }

  static bool isDrawingCategory(String categoryId) {
    final c = _normalizeCategoryKey(categoryId);
    return c == 'drawing';
  }

  static bool isGroceryOrShoppingCategory(String categoryId) {
    final c = _normalizeCategoryKey(categoryId);
    return isGroceryCategory(categoryId) ||
        const {'shopping', 'clothing', 'apparel'}.contains(c);
  }

  /// Whether this task is a grocery delivery task.
  bool get isGroceryCategoryType => isGroceryCategory(category);

  /// The effective pickup address (or standard task address).
  String get effectivePickupAddress {
    if (pickupAddress != null && pickupAddress!.trim().isNotEmpty) {
      return pickupAddress!.trim();
    }
    if (address != null && address!.trim().isNotEmpty) {
      final m = RegExp(r'Pickup:\s*(.+?)(?:\n|$)', caseSensitive: false).firstMatch(address!);
      if (m != null && m.group(1)!.trim().isNotEmpty) {
        return m.group(1)!.trim();
      }
      return address!.trim();
    }
    return '';
  }

  /// The effective drop address.
  String? get effectiveDropAddress {
    if (dropAddress != null && dropAddress!.trim().isNotEmpty) {
      return dropAddress!.trim();
    }
    if (address != null && address!.trim().isNotEmpty) {
      final m = RegExp(r'Drop:\s*(.+?)(?:\n|$)', caseSensitive: false).firstMatch(address!);
      if (m != null && m.group(1)!.trim().isNotEmpty) {
        return m.group(1)!.trim();
      }
    }
    return null;
  }

  /// Helper platform fee / commission rate (12% inclusive of GST for general categories).
  static const double platformCommission = 0.12;

  /// Reduced helper platform fee / commission rate for Grocery & Shopping (10% inclusive of GST).
  static const double groceryPlatformCommission = 0.10;

  /// Flat poster platform fee (₹12 inclusive of GST for general categories).
  static const double posterPlatformFeeFlat = 12.0;

  /// Reduced flat poster platform fee for Grocery & Shopping (₹8 inclusive of GST).
  static const double groceryPosterPlatformFeeFlat = 8.0;

  /// Sliding & capped helper commission amount (inclusive of GST) for Photography:
  /// - <= ₹3,000: 12%
  /// - ₹3,001 – ₹10,000: 9%
  /// - > ₹10,000: 7% capped at ₹1,200 max
  static double photographyCommissionAmount(double totalTaskValue) {
    if (totalTaskValue <= 0) return 0.0;
    final double raw;
    if (totalTaskValue <= 3000.0) {
      raw = totalTaskValue * 0.12;
    } else if (totalTaskValue <= 10000.0) {
      raw = totalTaskValue * 0.09;
    } else {
      raw = (totalTaskValue * 0.07).clamp(0.0, 1200.0);
    }
    return double.parse(raw.toStringAsFixed(2));
  }

  /// Category + value aware helper commission amount (in ₹).
  static double commissionAmountFor(String categoryId, double totalTaskValue) {
    if (totalTaskValue <= 0) return 0.0;
    if (isGroceryOrShoppingCategory(categoryId)) {
      return double.parse((totalTaskValue * groceryPlatformCommission).toStringAsFixed(2));
    }
    if (isPhotographyCategory(categoryId)) {
      return photographyCommissionAmount(totalTaskValue);
    }
    return double.parse((totalTaskValue * platformCommission).toStringAsFixed(2));
  }

  /// Effective commission rate for a specific category and task value.
  static double commissionRateForAmount(String categoryId, double totalTaskValue) {
    if (totalTaskValue <= 0) return commissionRateForCategory(categoryId);
    return commissionAmountFor(categoryId, totalTaskValue) / totalTaskValue;
  }

  /// Human-readable commission tier label for display.
  static String commissionTierLabel(String categoryId, double totalTaskValue) {
    if (isGroceryOrShoppingCategory(categoryId)) return '10%';
    if (!isPhotographyCategory(categoryId)) return '12%';
    if (totalTaskValue <= 3000.0) return '12%';
    if (totalTaskValue <= 10000.0) return '9%';
    return (totalTaskValue * 0.07) > 1200.0 ? '7% (max ₹1,200)' : '7%';
  }

  /// Category-aware helper commission rate (10% for Grocery & Shopping, 12% otherwise).
  static double commissionRateForCategory(String categoryId) =>
      isGroceryOrShoppingCategory(categoryId) ? groceryPlatformCommission : platformCommission;

  /// Category-aware flat poster platform fee (₹8 for Grocery & Shopping, ₹12 otherwise).
  static double posterPlatformFeeForCategory(String categoryId) =>
      isGroceryOrShoppingCategory(categoryId) ? groceryPosterPlatformFeeFlat : posterPlatformFeeFlat;

  /// Per-task helper platform fee rate (sliding/capped for Photography, 10% for Grocery & Shopping, 12% otherwise).
  double get commissionRate => commissionRateForAmount(category, totalTaskValue);

  /// Exact helper commission amount in ₹ for this task.
  double get commissionAmount => commissionAmountFor(category, totalTaskValue);

  /// Poster percentage commission rate (0% — replaced by flat platform fee).
  double get posterCommissionRate => 0.0;

  /// Poster's platform fee: flat ₹8 for Grocery & Shopping, flat ₹12 for other categories (inclusive of GST).
  double get posterFee => posterPlatformFeeForCategory(category);

  /// Total base task value before helper commission.
  double get totalTaskValue => budget;

  /// Total amount the poster pays: budget + distance service charge + platform fee.
  double get totalPosterCost => totalTaskValue + (serviceCharge ?? 0.0) + posterFee;

  /// Legacy alias for total poster payment amount.
  double get totalAmount => totalPosterCost;

  /// Normalizes category IDs across snake_case, kebab-case, space-separated, and legacy web keys.
  static String normalizeCategoryKey(String category) {
    final clean = category.trim().toLowerCase().replaceAll('-', '_').replaceAll(' ', '_');
    switch (clean) {
      case 'techsupport':
        return 'tech_support';
      case 'eventhelp':
        return 'event_help';
      case 'freelance':
        return 'freelancer';
      case 'petcare':
        return 'pet_care';
      case 'childcare':
      case 'babysitting':
        return 'child_care';
      case 'eldercare':
        return 'elder_care';
      case 'grocery':
        return 'groceries';
      case 'dataentry':
        return 'data_entry';
      case 'businessadmin':
        return 'business_admin';
      case 'graphicdesign':
        return 'graphic_design';
      case 'videoaudioediting':
        return 'video_audio_editing';
      case 'digitalmarketing':
        return 'digital_marketing';
      case 'webapptech':
        return 'web_app_tech';
      default:
        return clean;
    }
  }

  static String _normalizeCategoryKey(String category) => normalizeCategoryKey(category);

  /// Minimum budget required for a given task category based on current market rates.
  static double minBudgetForCategory(String category, {String vehicle = 'bike'}) {
    final cat = _normalizeCategoryKey(category);
    if (isRepairCategory(cat)) {
      return fixedVisitPriceForRepairCategory(cat);
    }
    switch (cat) {
      // 1. Engineering & Skilled Trades
      case 'electrician':
      case 'plumbing':
        return 150.0;
      case 'carpentry':
      case 'vehicle':
        return 200.0;
      case 'tech_support':
        return 250.0;

      // 2. Home Services
      case 'laundry':
      case 'waste':
        return 100.0;
      case 'tailoring':
        return 150.0;
      case 'cooking':
        return 79.0;
      case 'gardening':
      case 'fitness':
        return 250.0;
      case 'cleaning':
        return 300.0;

      // 3. Grocery & Shopping
      case 'groceries':
      case 'grocery':
      case 'shopping':
        return 50.0;
      case 'event_help':
        return 400.0;
      case 'catering':
        return 500.0;

      // 4. Professional, Creative & Digital
      case 'data_entry':
        return 150.0;
      case 'beauty':
        return 250.0;
      case 'freelancer':
      case 'business_admin':
      case 'drawing':
        return 300.0;
      case 'graphic_design':
        return 400.0;
      case 'video_audio_editing':
        return 500.0;
      case 'digital_marketing':
        return 500.0;
      case 'web_app_tech':
        return 800.0;
      case 'photography':
        return 1500.0;

      // 5. Care Services
      case 'pet_care':
        return 150.0;
      case 'child_care':
        return 200.0;
      case 'elder_care':
        return 500.0;

      // Delivery & Moving - distance-based pricing with vehicle/category base minimums
      case 'delivery':
        return vehicle.toLowerCase() == 'rikshaw' ? 60.0 : 40.0; // Grocery-aligned base min
      case 'pickup':
        return 60.0; // Auto pick & drop base min
      case 'transport':
        return 60.0; // Vehicle transport base min
      case 'moving':
        return vehicle.toLowerCase() == 'truck' ? 950.0 : 400.0; // Moving truck ₹950 vs tempo ₹400 base min

      case 'other':
      default:
        return 100.0;
    }
  }

  /// Returns the per-km rate (in ₹) for a delivery-related category and vehicle.
  static double ratePerKmForCategory(String category, {String vehicle = 'bike'}) {
    final cat = _normalizeCategoryKey(category);
    switch (cat) {
      case 'delivery':
        return vehicle.toLowerCase() == 'rikshaw' ? 18.0 : 12.0;
      case 'pickup':
        return 18.0; // Rikshaw / Auto rate
      case 'transport':
        return 18.0; // Cab / Transport rate
      case 'moving':
        return vehicle.toLowerCase() == 'truck' ? 55.0 : 35.0; // Moving Truck: ₹55/km vs Tempo: ₹35/km
      case 'groceries':
      case 'grocery':
        return 12.0; // Bike / Scooty ₹12/km
      default:
        return 12.0;
    }
  }

  /// Calculates the price (in ₹) based on distance, category, and vehicle.
  static double calculateDistancePrice(double distanceKm, String category, {String vehicle = 'bike'}) {
    final cat = _normalizeCategoryKey(category);
    if (cat == 'groceries' || cat == 'grocery' || cat == 'shopping') {
      // Grocery & Shopping: min ₹30, or ₹30 base + ₹10/km
      const minFare = 30.0;
      const base = 30.0;
      const perKm = 10.0;
      final safeKm = distanceKm > 0 ? distanceKm : 0.0;
      final raw = base + (safeKm * perKm);
      return (raw < minFare ? minFare : raw).roundToDouble();
    }
    if (distanceKm <= 0) return 0.0;
    switch (cat) {
      case 'delivery':
        if (vehicle.toLowerCase() == 'rikshaw') {
          // Matches grocery model scaled for Rikshaw: <=1km flat ₹60, >1km ₹45 base + ₹18/km
          return distanceKm > 1.0
              ? (45.0 + (distanceKm * 18.0).roundToDouble())
              : 60.0;
        } else {
          // Matches grocery model for 2 Wheeler: <=1km flat ₹40, >1km ₹30 base + ₹12/km
          return distanceKm > 1.0
              ? (30.0 + (distanceKm * 12.0).roundToDouble())
              : 40.0;
        }
      case 'pickup':
      case 'transport':
        // Rikshaw / Transport uses scaled grocery distance model
        return distanceKm > 1.0
            ? (45.0 + (distanceKm * 18.0).roundToDouble())
            : 60.0;
      case 'moving':
        final isTruck = vehicle.toLowerCase() == 'truck';
        final base = isTruck ? 950.0 : 400.0;
        final rate = isTruck ? 55.0 : 35.0;
        final fare = base + (distanceKm * rate);
        return (fare < base ? base : fare).roundToDouble();
      default:
        final raw = distanceKm * 12.0;
        return (raw < 24.0 ? 24.0 : raw).roundToDouble();
    }
  }

  // ── Distance Fare Helpers ─────────────────────────────────────────────────
  /// Returns user-facing itemized fare breakdown for a distance-priced category.
  static String distanceFareSummary(double distanceKm, String category, {String vehicle = 'bike'}) {
    final total = calculateDistancePrice(distanceKm, category, vehicle: vehicle).toInt();
    final cat = _normalizeCategoryKey(category);
    if (cat == 'moving') {
      final isTruck = vehicle.toLowerCase() == 'truck';
      final vehName = isTruck ? 'Truck' : 'Tempo';
      return 'Estimated fare: ₹$total (${distanceKm.toStringAsFixed(1)} km · $vehName)';
    }
    if (cat == 'groceries' || cat == 'grocery') {
      return 'Estimated fare: ₹$total (${distanceKm.toStringAsFixed(1)} km · Bike/Scooty)';
    }
    final vehSuffix = cat == 'delivery'
        ? (vehicle.toLowerCase() == 'rikshaw' ? ' (Rikshaw)' : ' (Bike)')
        : (cat == 'pickup' ? ' (Rikshaw)' : '');
    return 'Estimated fare: ₹$total (${distanceKm.toStringAsFixed(1)} km$vehSuffix)';
  }

  /// Returns user-facing vehicle/service fare label without formulas.
  static String distancePriceDescription(double distanceKm, String category, {String vehicle = 'bike'}) {
    final cat = _normalizeCategoryKey(category);
    switch (cat) {
      case 'delivery':
        return vehicle.toLowerCase() == 'rikshaw'
            ? 'Rikshaw Delivery'
            : '2 Wheeler Bike';
      case 'pickup':
        return 'Rikshaw Pickup';
      case 'transport':
        return 'Vehicle Transport';
      case 'moving':
        return vehicle.toLowerCase() == 'truck' ? 'Mini Truck' : 'Tempo';
      case 'groceries':
      case 'grocery':
        return 'Bike / Scooty Delivery';
      default:
        return 'Distance Delivery';
    }
  }

  /// Returns true for remote-friendly freelancer categories where physical location is optional/not needed.
  static bool isFreelancerCategory(String category) {
    final c = _normalizeCategoryKey(category);
    return c == 'freelancer' || TaskCategoryGroup.freelancerChildIds.contains(c);
  }

  /// Returns true for all Care Services categories (Child Care, Elder Care, Pet Care).
  static bool isCareCategory(String category) {
    final c = _normalizeCategoryKey(category);
    return const {
      'care_services',
      'care',
      'child_care',
      'elder_care',
      'pet_care',
    }.contains(c);
  }

  /// Returns true for all Professional & Freelancer subcategories that open the dedicated brief & pricing flow.
  static bool isProfessionalCategory(String category) {
    final c = _normalizeCategoryKey(category);
    return isFreelancerCategory(c) ||
        const {
          'professional',
          'data_entry',
          'photography',
          'tech_support',
          'event_help',
        }.contains(c);
  }

  static const Map<String, FreelancerPricingConfig> _freelancerPricingConfigs = {
    'web_app_tech': FreelancerPricingConfig(
      categoryId: 'web_app_tech',
      minHourlyRate: 450.0,
      defaultHourlyRate: 650.0,
      maxHourlyRate: 1200.0,
      minHours: 2,
      defaultHours: 3,
      maxHours: 40,
      shortUnitHint: 'From ₹800 · /pkg, /page or /hr',
      separateCostsTitle: 'Domain & Hosting Separate',
      separateCostsDescription:
          'Domain registration (~₹900/yr), Hosting/VPS & paid APIs are paid directly by you (excluded from budget & platform fee).',
      tiers: [
        FreelancerPackageTier(
          id: 'bug_fix',
          label: 'Bug Fix / Script',
          tierLevel: 'Quick',
          benchmarkRange: '₹800–₹1,500',
          baseMin: 800.0,
          baseSuggested: 1100.0,
          baseMax: 1500.0,
          revisionsIncluded: 2,
          summaryHint: 'Targeted bug fix, plugin tweak or automation script',
        ),
        FreelancerPackageTier(
          id: 'landing_page',
          label: 'Landing Page',
          tierLevel: 'Standard',
          benchmarkRange: '₹2,500–₹4,000',
          baseMin: 2500.0,
          baseSuggested: 3200.0,
          baseMax: 4000.0,
          revisionsIncluded: 2,
          summaryHint: 'Custom single-page conversion layout & lead form',
        ),
        FreelancerPackageTier(
          id: 'website_pages',
          label: 'Website (/page)',
          tierLevel: 'Standard',
          benchmarkRange: '₹1,200–₹1,500/pg',
          unitLabel: 'page',
          unitPlural: 'pages',
          baseMin: 0.0,
          baseSuggested: 0.0,
          baseMax: 0.0,
          perUnitMin: 1200.0,
          perUnitSuggested: 1400.0,
          perUnitMax: 1500.0,
          minUnits: 1,
          defaultUnits: 1,
          maxUnits: 30,
          revisionsIncluded: 2,
          summaryHint: 'Responsive web pages, forms & basic SEO (8+ pages = ₹10k+ Pro site)',
        ),
        FreelancerPackageTier(
          id: 'app_mvp',
          label: 'App / E-comm',
          tierLevel: 'Pro',
          benchmarkRange: '₹10,000–₹25,000+',
          baseMin: 10000.0,
          baseSuggested: 16000.0,
          baseMax: 25000.0,
          revisionsIncluded: 3,
          summaryHint: 'Multi-screen mobile app or store with checkout',
        ),
      ],
    ),
    'graphic_design': FreelancerPricingConfig(
      categoryId: 'graphic_design',
      minHourlyRate: 350.0,
      defaultHourlyRate: 500.0,
      maxHourlyRate: 800.0,
      minHours: 1,
      defaultHours: 2,
      maxHours: 40,
      shortUnitHint: 'From ₹400 · /design or /hr',
      separateCostsTitle: 'Print & Stock Licenses Separate',
      separateCostsDescription:
          'Printing costs, paid stock photography & commercial font licenses are paid separately by client.',
      tiers: [
        FreelancerPackageTier(
          id: 'per_design',
          label: 'Post / Flyer',
          tierLevel: 'Quick',
          benchmarkRange: '₹400–₹700',
          unitLabel: 'design',
          unitPlural: 'designs',
          perUnitMin: 400.0,
          perUnitSuggested: 550.0,
          perUnitMax: 700.0,
          minUnits: 1,
          defaultUnits: 1,
          maxUnits: 30,
          revisionsIncluded: 2,
          summaryHint: 'Social post, flyer, thumbnail or banner design',
        ),
        FreelancerPackageTier(
          id: 'logo_pack',
          label: 'Logo Package',
          tierLevel: 'Standard',
          benchmarkRange: '₹1,500–₹2,500',
          baseMin: 1500.0,
          baseSuggested: 2000.0,
          baseMax: 2500.0,
          revisionsIncluded: 2,
          summaryHint: '2 concepts, vector SVG/PNG files & revisions',
        ),
        FreelancerPackageTier(
          id: 'brand_kit',
          label: 'Full Brand Kit',
          tierLevel: 'Pro',
          benchmarkRange: '₹4,500–₹8,000',
          baseMin: 4500.0,
          baseSuggested: 6000.0,
          baseMax: 8000.0,
          revisionsIncluded: 3,
          summaryHint: 'Logo, palette, typography guide & business cards',
        ),
        FreelancerPackageTier(
          id: 'brochure_pages',
          label: 'Brochure / Menu',
          tierLevel: 'Pro',
          benchmarkRange: '₹4,500–₹8,000',
          unitLabel: 'page',
          unitPlural: 'pages',
          perUnitMin: 550.0,
          perUnitSuggested: 750.0,
          perUnitMax: 1000.0,
          minUnits: 1,
          defaultUnits: 6,
          maxUnits: 24,
          revisionsIncluded: 2,
          summaryHint: 'Print-ready multi-page menu, catalogue or brochure',
        ),
      ],
    ),
    'drawing': FreelancerPricingConfig(
      categoryId: 'drawing',
      minHourlyRate: 250.0,
      defaultHourlyRate: 400.0,
      maxHourlyRate: 800.0,
      minHours: 1,
      defaultHours: 2,
      maxHours: 40,
      shortUnitHint: 'From ₹300 · /sketch or /hr',
      separateCostsTitle: 'Framing & Courier Paid Separately',
      separateCostsDescription:
          'Physical paper framing, protective courier shipping, or canvas board costs are paid separately by client.',
      tiers: [
        FreelancerPackageTier(
          id: 'pencil_sketch',
          label: 'Pencil Sketch',
          unitLabel: 'sketch',
          unitPlural: 'sketches',
          perUnitMin: 300.0,
          perUnitSuggested: 500.0,
          perUnitMax: 900.0,
          minUnits: 1,
          defaultUnits: 1,
          maxUnits: 20,
          summaryHint: 'Hand-drawn pencil portrait, line art or character doodle',
        ),
        FreelancerPackageTier(
          id: 'portrait_artwork',
          label: 'Portrait / Caricature',
          unitLabel: 'portrait',
          unitPlural: 'portraits',
          perUnitMin: 600.0,
          perUnitSuggested: 1000.0,
          perUnitMax: 2000.0,
          minUnits: 1,
          defaultUnits: 1,
          maxUnits: 10,
          summaryHint: 'Realistic A4/A3 charcoal/graphite portrait or funny caricature',
        ),
        FreelancerPackageTier(
          id: 'digital_illustration',
          label: 'Digital Art',
          unitLabel: 'artwork',
          unitPlural: 'artworks',
          perUnitMin: 800.0,
          perUnitSuggested: 1400.0,
          perUnitMax: 2800.0,
          minUnits: 1,
          defaultUnits: 1,
          maxUnits: 15,
          summaryHint: 'High-res digital painting, concept art, NFT or book cover art',
        ),
        FreelancerPackageTier(
          id: 'canvas_painting',
          label: 'Color / Canvas',
          baseMin: 1500.0,
          baseSuggested: 2500.0,
          baseMax: 5000.0,
          summaryHint: 'Acrylic/oil on canvas, framed custom artwork piece',
        ),
      ],
    ),
    'video_audio_editing': FreelancerPricingConfig(
      categoryId: 'video_audio_editing',
      minHourlyRate: 400.0,
      defaultHourlyRate: 600.0,
      maxHourlyRate: 1000.0,
      minHours: 1,
      defaultHours: 2,
      maxHours: 40,
      shortUnitHint: 'From ₹500 · /reel or /hr',
      separateCostsTitle: 'Licensed Music & B-Roll Separate',
      separateCostsDescription:
          'Paid music/SFX licenses, stock footage & AI voiceover credits are paid separately if requested.',
      tiers: [
        FreelancerPackageTier(
          id: 'short_reel',
          label: 'Reel / Short',
          tierLevel: 'Quick',
          benchmarkRange: '₹500–₹800',
          unitLabel: 'reel',
          unitPlural: 'reels',
          perUnitMin: 500.0,
          perUnitSuggested: 650.0,
          perUnitMax: 800.0,
          minUnits: 1,
          defaultUnits: 1,
          maxUnits: 30,
          revisionsIncluded: 2,
          summaryHint: '1 Short / Reel with captions, cuts & BGM',
        ),
        FreelancerPackageTier(
          id: 'three_reel_pack',
          label: '3-Reel Pack',
          tierLevel: 'Standard',
          benchmarkRange: '₹1,800',
          baseMin: 1500.0,
          baseSuggested: 1800.0,
          baseMax: 2200.0,
          revisionsIncluded: 2,
          summaryHint: '3 vertical reels with captions, cuts & BGM',
        ),
        FreelancerPackageTier(
          id: 'audio_episode',
          label: 'Audio / Podcast',
          tierLevel: 'Standard',
          benchmarkRange: '₹600–₹1,000',
          unitLabel: 'episode',
          unitPlural: 'episodes',
          perUnitMin: 600.0,
          perUnitSuggested: 800.0,
          perUnitMax: 1000.0,
          minUnits: 1,
          defaultUnits: 1,
          maxUnits: 20,
          revisionsIncluded: 2,
          summaryHint: 'Podcast / audio cleanup, levelling, intro/outro & mastering',
        ),
        FreelancerPackageTier(
          id: 'long_video_mins',
          label: 'YouTube / Promo',
          tierLevel: 'Pro',
          benchmarkRange: '₹600 + ₹500–₹600/min',
          unitLabel: 'min',
          unitPlural: 'mins',
          baseMin: 600.0,
          baseSuggested: 600.0,
          baseMax: 600.0,
          perUnitMin: 500.0,
          perUnitSuggested: 550.0,
          perUnitMax: 600.0,
          minUnits: 1,
          defaultUnits: 5,
          maxUnits: 45,
          revisionsIncluded: 2,
          summaryHint: 'Base ₹600 + ₹500–₹600/min edited for YouTube or promo videos',
        ),
      ],
    ),
    'freelancer': FreelancerPricingConfig(
      categoryId: 'freelancer',
      minHourlyRate: 300.0,
      defaultHourlyRate: 500.0,
      maxHourlyRate: 1200.0,
      minHours: 1,
      defaultHours: 2,
      maxHours: 40,
      shortUnitHint: 'From ₹300 · /project or /hr',
      separateCostsTitle: 'Third-Party Tools & Assets Separate',
      separateCostsDescription:
          'Domain, hosting, ad spend, printing & paid software licenses are billed directly to client.',
      tiers: [
        FreelancerPackageTier(
          id: 'general_project',
          label: 'Standard Project',
          baseMin: 300.0,
          baseSuggested: 500.0,
          baseMax: 1500.0,
          summaryHint: 'Single milestone freelance deliverable',
        ),
      ],
    ),
  };

  static FreelancerPricingConfig? freelancerPricingConfigFor(String category) {
    final c = category.toLowerCase().replaceAll('-', '_');
    return _freelancerPricingConfigs[c];
  }

  static String freelancerShortUnitHint(String category) {
    return freelancerPricingConfigFor(category)?.shortUnitHint ??
        'From ₹${minBudgetForCategory(category).toInt()}';
  }

  static FreelancerPriceQuote calculateFreelancerQuote(
    String category, {
    String mode = 'package',
    String? tierId,
    int? units,
    double? hourlyRate,
    int? hours,
  }) {
    final cat = category.toLowerCase().replaceAll('-', '_');
    final cfg = freelancerPricingConfigFor(cat) ?? _freelancerPricingConfigs['freelancer']!;
    final entryFloor = minBudgetForCategory(cat);

    if (mode == 'hourly') {
      final effHours = (hours ?? cfg.defaultHours).clamp(cfg.minHours, cfg.maxHours);
      final rawRate = hourlyRate ?? cfg.defaultHourlyRate;
      final effRate = rawRate < cfg.minHourlyRate
          ? cfg.minHourlyRate
          : (rawRate > 10000.0 ? 10000.0 : rawRate);
      double minB = (cfg.minHourlyRate * effHours).roundToDouble();
      if (minB < entryFloor) minB = entryFloor;
      double sugB = (effRate * effHours).roundToDouble();
      if (sugB < minB) sugB = minB;
      double maxB = (cfg.maxHourlyRate * effHours).roundToDouble();
      if (maxB <= sugB) maxB = (sugB * 1.35).roundToDouble();

      final hrsLabel = effHours == 1 ? '1 hr' : '$effHours hrs';
      return FreelancerPriceQuote(
        pricingMode: 'hourly',
        scopeSummary: 'Hourly ($hrsLabel)',
        minBudget: minB,
        suggestedBudget: sugB,
        maxBudget: maxB,
        hourlyRate: effRate,
        hours: effHours,
        separateCostsTitle: cfg.separateCostsTitle,
        separateCostsDescription: cfg.separateCostsDescription,
      );
    }

    final tier = cfg.tierById(tierId);
    final effUnits = tier.usesUnits
        ? (units ?? tier.defaultUnits).clamp(tier.minUnits, tier.maxUnits)
        : 1;
    double minB = (tier.baseMin + (tier.usesUnits ? effUnits * tier.perUnitMin : 0.0)).roundToDouble();
    if (minB < entryFloor) minB = entryFloor;
    double sugB = (tier.baseSuggested + (tier.usesUnits ? effUnits * tier.perUnitSuggested : 0.0)).roundToDouble();
    if (sugB < minB) sugB = minB;
    double maxB = (tier.baseMax + (tier.usesUnits ? effUnits * tier.perUnitMax : 0.0)).roundToDouble();
    if (maxB <= sugB) maxB = (sugB * 1.35).roundToDouble();

    final summary = tier.usesUnits
        ? '${tier.label} ($effUnits ${effUnits == 1 ? tier.unitLabel : tier.unitPlural})'
        : tier.label;

    return FreelancerPriceQuote(
      pricingMode: 'package',
      scopeSummary: summary,
      minBudget: minB,
      suggestedBudget: sugB,
      maxBudget: maxB,
      tier: tier,
      units: tier.usesUnits ? effUnits : null,
      separateCostsTitle: cfg.separateCostsTitle,
      separateCostsDescription: cfg.separateCostsDescription,
    );
  }

  static int? _extractUnitCount(String text, List<String> nouns) {
    final nounPattern = nouns.map(RegExp.escape).join('|');
    final rx = RegExp(
      '\\b(\\d{1,3})\\s*(?:[a-zA-Z]+\\s+){0,2}(?:$nounPattern)s?\\b',
      caseSensitive: false,
    );
    final m = rx.firstMatch(text);
    if (m == null) return null;
    return int.tryParse(m.group(1) ?? '');
  }

  static FreelancerDetailsSuggestion suggestFreelancerFromDetails(
    String category, {
    String title = '',
    String description = '',
  }) {
    final cat = _normalizeCategoryKey(category);
    final cfg = freelancerPricingConfigFor(cat) ?? _freelancerPricingConfigs['freelancer']!;

    // Strip auto-generated scope/excluded lines so re-compilation doesn't loop.
    final cleanedDescLines = description
        .split('\n')
        .where((line) {
          final l = line.trim().toLowerCase();
          return !l.startsWith('• pricing scope:') &&
              !l.startsWith('• excluded costs:') &&
              !l.startsWith('• domain & hosting:');
        })
        .join(' ');
    final combined = '${title.trim()} $cleanedDescLines'.trim().toLowerCase();

    if (combined.isEmpty) {
      final defaultTier = cfg.tiers.first;
      final q = calculateFreelancerQuote(
        cat,
        mode: 'package',
        tierId: defaultTier.id,
        units: defaultTier.defaultUnits,
      );
      return FreelancerDetailsSuggestion(
        mode: 'package',
        tierId: defaultTier.id,
        units: defaultTier.usesUnits ? defaultTier.defaultUnits : null,
        hours: cfg.defaultHours,
        hourlyRate: cfg.defaultHourlyRate,
        hasDetailsMatch: false,
        reason: 'Standard ${q.scopeSummary}',
        quote: q,
      );
    }

    String mode = 'package';
    String tierId = cfg.tiers.first.id;
    int? units = cfg.tiers.first.usesUnits ? cfg.tiers.first.defaultUnits : null;
    int hours = cfg.defaultHours;
    double hourlyRate = cfg.defaultHourlyRate;
    bool matched = false;
    String reason = '';

    bool hasAny(List<String> keywords) =>
        keywords.any((k) => RegExp('\\b${RegExp.escape(k)}', caseSensitive: false).hasMatch(combined));

    final detectedHours = _extractUnitCount(combined, ['hr', 'hour']);

    switch (cat) {
      case 'web_app_tech':
        if (hasAny(['mobile app', 'flutter', 'android', 'ios', 'ecommerce', 'e-commerce', 'shopify', 'store', 'checkout', 'mvp', 'saas', 'full stack'])) {
          tierId = 'app_mvp';
          matched = true;
          reason = 'App / E-commerce scope in task details';
        } else if (hasAny(['landing page', 'one page', 'single page', 'conversion page'])) {
          tierId = 'landing_page';
          matched = true;
          reason = 'Landing page scope in task details';
        } else if (hasAny(['bug', 'fix', 'error', 'issue', 'debug', 'crash', 'script', 'plugin', 'automation'])) {
          tierId = 'bug_fix';
          matched = true;
          reason = 'Bug fix / script scope in task details';
        } else if (hasAny(['website', 'site', 'wordpress', 'react', 'web app', 'page', 'screen'])) {
          tierId = 'website_pages';
          final pages = _extractUnitCount(combined, ['page', 'screen']);
          if (pages != null && pages > 0) {
            units = pages;
            reason = '$pages ${pages == 1 ? 'page' : 'pages'} detected in task details';
          } else {
            units = 1;
            reason = 'Website scope detected in task details';
          }
          matched = true;
        } else if (detectedHours != null && detectedHours > 0) {
          mode = 'hourly';
          hours = detectedHours;
          matched = true;
          reason = '$hours ${hours == 1 ? 'hr' : 'hrs'} estimated in task details';
        }
        break;

      case 'graphic_design':
        if (hasAny(['brand kit', 'brand identity', 'branding', 'stationery', 'guidelines'])) {
          tierId = 'brand_kit';
          matched = true;
          reason = 'Full Brand Kit detected in task details';
        } else if (hasAny(['logo'])) {
          tierId = 'logo_pack';
          matched = true;
          reason = 'Logo package detected in task details';
        } else if (hasAny(['brochure', 'menu', 'catalogue', 'catalog', 'booklet', 'pamphlet'])) {
          tierId = 'brochure_pages';
          final pages = _extractUnitCount(combined, ['page', 'side']);
          units = (pages != null && pages > 0) ? pages : 2;
          matched = true;
          reason = '$units-page brochure/menu scope in task details';
        } else if (hasAny(['poster', 'flyer', 'banner', 'thumbnail', 'instagram', 'social', 'post', 'creative', 'design'])) {
          tierId = 'per_design';
          final cnt = _extractUnitCount(combined, ['design', 'post', 'poster', 'flyer', 'banner', 'thumbnail', 'creative']);
          units = (cnt != null && cnt > 0) ? cnt : 1;
          matched = true;
          reason = '$units ${units == 1 ? 'design' : 'designs'} detected in task details';
        } else if (detectedHours != null && detectedHours > 0) {
          mode = 'hourly';
          hours = detectedHours;
          matched = true;
          reason = '$hours ${hours == 1 ? 'hr' : 'hrs'} estimated in task details';
        }
        break;

      case 'drawing':
        if (hasAny(['canvas', 'oil', 'acrylic', 'color painting'])) {
          tierId = 'canvas_painting';
          matched = true;
          reason = 'Canvas / color artwork detected in task details';
        } else if (hasAny(['digital', 'concept art', 'illustration', 'nft', 'vector'])) {
          tierId = 'digital_illustration';
          final arts = _extractUnitCount(combined, ['artwork', 'illustration', 'piece', 'drawing']);
          units = (arts != null && arts > 0) ? arts : 1;
          matched = true;
          reason = '$units digital ${units == 1 ? 'artwork' : 'artworks'} detected in task details';
        } else if (hasAny(['portrait', 'caricature', 'charcoal', 'face'])) {
          tierId = 'portrait_artwork';
          final ports = _extractUnitCount(combined, ['portrait', 'caricature', 'face', 'sketch']);
          units = (ports != null && ports > 0) ? ports : 1;
          matched = true;
          reason = '$units ${units == 1 ? 'portrait' : 'portraits'} detected in task details';
        } else if (hasAny(['sketch', 'pencil', 'doodle', 'line art', 'drawing'])) {
          tierId = 'pencil_sketch';
          final cnt = _extractUnitCount(combined, ['sketch', 'drawing', 'doodle', 'page']);
          units = (cnt != null && cnt > 0) ? cnt : 1;
          matched = true;
          reason = '$units ${units == 1 ? 'sketch' : 'sketches'} detected in task details';
        } else if (detectedHours != null && detectedHours > 0) {
          mode = 'hourly';
          hours = detectedHours;
          matched = true;
          reason = '$hours ${hours == 1 ? 'hr' : 'hrs'} estimated in task details';
        }
        break;

      case 'video_audio_editing':
        if (hasAny(['podcast', 'audio', 'voiceover', 'voice', 'episode', 'mastering', 'noise'])) {
          tierId = 'audio_episode';
          final eps = _extractUnitCount(combined, ['episode', 'track', 'audio', 'podcast']);
          units = (eps != null && eps > 0) ? eps : 1;
          matched = true;
          reason = '$units audio/podcast ${units == 1 ? 'episode' : 'episodes'} in task details';
        } else if (hasAny(['youtube', 'long video', 'documentary', 'explainer', 'vlog', 'promo video']) ||
            _extractUnitCount(combined, ['min', 'minute']) != null) {
          tierId = 'long_video_mins';
          final mins = _extractUnitCount(combined, ['min', 'minute']);
          units = (mins != null && mins > 0) ? mins : 5;
          matched = true;
          reason = '$units min video edit detected in task details';
        } else if (hasAny(['3 reel', '3-reel', 'reel pack'])) {
          tierId = 'three_reel_pack';
          matched = true;
          reason = '3-Reel Pack detected in task details';
        } else if (hasAny(['reel', 'reels', 'short', 'shorts', 'vertical', 'instagram', 'tiktok'])) {
          final reels = _extractUnitCount(combined, ['reel', 'short', 'video', 'clip']);
          if (reels == 3) {
            tierId = 'three_reel_pack';
            matched = true;
            reason = '3-Reel Pack detected in task details';
          } else {
            tierId = 'short_reel';
            units = (reels != null && reels > 0) ? reels : 1;
            matched = true;
            reason = '$units ${units == 1 ? 'reel' : 'reels'} detected in task details';
          }
        } else if (detectedHours != null && detectedHours > 0) {
          mode = 'hourly';
          hours = detectedHours;
          matched = true;
          reason = '$hours ${hours == 1 ? 'hr' : 'hrs'} estimated in task details';
        }
        break;

      case 'freelancer':
      default:
        if (detectedHours != null && detectedHours > 0) {
          mode = 'hourly';
          hours = detectedHours;
          matched = true;
          reason = '$hours ${hours == 1 ? 'hr' : 'hrs'} scope in task details';
        } else if (hasAny(['website', 'app', 'ecommerce', 'dashboard', 'full'])) {
          mode = 'hourly';
          hours = 4;
          matched = true;
          reason = 'Multi-step project scope in task details';
        } else if (hasAny(['urgent', 'asap', 'complex', 'custom', 'content', 'writing', 'article'])) {
          mode = 'hourly';
          hours = 2;
          matched = true;
          reason = 'Custom freelance scope in task details';
        }
        break;
    }

    var quote = calculateFreelancerQuote(
      cat,
      mode: mode,
      tierId: tierId,
      units: units,
      hourlyRate: hourlyRate,
      hours: hours,
    );

    // Subtle urgency/complexity uplift (+20% rounded to ₹50) when urgent delivery or 4K/motion cues exist
    final isUrgentOrComplex = hasAny(['urgent', 'asap', 'same day', '4k', 'motion graphics', 'animation', 'custom api']);
    if (isUrgentOrComplex) {
      final bumpSug = ((quote.suggestedBudget * 1.20) / 50).round() * 50.0;
      final adjSug = bumpSug > quote.suggestedBudget ? bumpSug : quote.suggestedBudget;
      final adjMax = quote.maxBudget <= adjSug ? (adjSug * 1.35).roundToDouble() : quote.maxBudget;
      quote = FreelancerPriceQuote(
        pricingMode: quote.pricingMode,
        scopeSummary: '${quote.scopeSummary} · Priority',
        minBudget: quote.minBudget,
        suggestedBudget: adjSug,
        maxBudget: adjMax,
        hourlyRate: quote.hourlyRate,
        hours: quote.hours,
        tier: quote.tier,
        units: quote.units,
        separateCostsTitle: quote.separateCostsTitle,
        separateCostsDescription: quote.separateCostsDescription,
      );
      matched = true;
      reason = reason.isNotEmpty
          ? '$reason (+priority uplift)'
          : 'Priority / complex scope in task details';
    }

    if (reason.isEmpty) {
      reason = 'Based on ${quote.scopeSummary} (no location required)';
    }

    return FreelancerDetailsSuggestion(
      mode: mode,
      tierId: tierId,
      units: units,
      hours: hours,
      hourlyRate: hourlyRate,
      hasDetailsMatch: matched,
      reason: reason,
      quote: quote,
    );
  }

  static bool _matchesAreaToken(String areaLower, String token) {
    final escaped = RegExp.escape(token);
    return RegExp('(^|[\\s,/\\-])$escaped(\$|[\\s,/\\-])').hasMatch(areaLower);
  }

  static String _formatLocalityTitle(String raw) {
    const upperAcronyms = {'bkc', 'omr', 'hsr', 'btm', 'dlf', 'mg', 'sb', 'fc', 'jm', 'jp', 'nibm', 'sg', 'ncr'};
    return raw
        .trim()
        .split(RegExp(r'\s+'))
        .where((w) => w.isNotEmpty)
        .map((w) {
          final lower = w.toLowerCase();
          if (upperAcronyms.contains(lower)) return lower.toUpperCase();
          return w.length > 1 ? w[0].toUpperCase() + lower.substring(1) : w.toUpperCase();
        })
        .join(' ');
  }

  static String _extractFallbackLocality(String areaText) {
    final segments = areaText
        .split(',')
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toList();
    final skipGeneric = RegExp(
      r'^(flat|house|plot|shop|room|floor|wing|bldg|building|sector|phase|block|apt|apartment|society|road|rd|near|opp|opposite|behind|india|maharashtra|karnataka|delhi|telangana|tamil nadu|west bengal|gujarat|\d+[a-z]?|\d{5,6})$',
      caseSensitive: false,
    );
    for (final seg in segments) {
      if (RegExp(r'^\d+$').hasMatch(seg)) continue;
      final firstWord = seg.split(RegExp(r'\s+')).first;
      if (skipGeneric.hasMatch(seg) ||
          RegExp(r'^(flat|house|plot|shop|room|floor)\b', caseSensitive: false).hasMatch(firstWord)) {
        continue;
      }
      final cleaned = seg.replaceAll(RegExp(r'\s*\b\d{6}\b$'), '').trim();
      if (cleaned.length >= 2) {
        return _formatLocalityTitle(cleaned);
      }
    }
    if (segments.isNotEmpty) {
      return _formatLocalityTitle(segments.first);
    }
    return 'Your Area';
  }

  static CategoryBudgetSuggestion getBudgetSuggestion(
    String category, {
    String? areaText,
    double? distanceKm,
    String vehicle = 'bike',
    String? freelancerMode,
    String? tierId,
    int? units,
    double? hourlyRate,
    int? hours,
    String? title,
    String? description,
  }) {
    final cat = _normalizeCategoryKey(category);
    if (isRepairCategory(cat)) {
      final visit = fixedVisitPriceForRepairCategory(cat);
      return CategoryBudgetSuggestion(
        minBudget: visit,
        suggestedBudget: visit,
        maxBudget: visit,
        localityName: 'Fixed Visiting Fee',
        localityTier: 'Doorstep Inspection',
      );
    }
    if (isFreelancerCategory(cat)) {
      if (freelancerMode != null) {
        final q = calculateFreelancerQuote(
          cat,
          mode: freelancerMode,
          tierId: tierId,
          units: units,
          hourlyRate: hourlyRate,
          hours: hours,
        );
        return CategoryBudgetSuggestion(
          minBudget: q.minBudget,
          suggestedBudget: q.suggestedBudget,
          maxBudget: q.maxBudget,
          localityName: freelancerMode == 'hourly' ? 'Hourly Rate' : 'Task Scope',
          localityTier: q.scopeSummary,
        );
      }
      final det = suggestFreelancerFromDetails(
        cat,
        title: title ?? '',
        description: description ?? '',
      );
      return CategoryBudgetSuggestion(
        minBudget: det.quote.minBudget,
        suggestedBudget: det.quote.suggestedBudget,
        maxBudget: det.quote.maxBudget,
        localityName: det.hasDetailsMatch ? 'Task Details' : 'Remote Service',
        localityTier: det.reason,
      );
    }
    final areaRaw = (areaText ?? '').trim();
    final areaLower = areaRaw.toLowerCase();

    double multiplier = 1.0;
    String tier = 'Standard Area';
    String detectedName = 'Your Area';

    // 1. Premium & IT / High-Demand Hubs nationwide (1.25x)
    const premiumAreas = <String, String>{
      // Pune
      'koregaon park': 'IT & High-Demand Hub',
      'kalyani nagar': 'IT & High-Demand Hub',
      'viman nagar': 'IT & High-Demand Hub',
      'model colony': 'IT & High-Demand Hub',
      'senapati bapat': 'IT & High-Demand Hub',
      'boat club': 'IT & High-Demand Hub',
      'prabhat road': 'IT & High-Demand Hub',
      'sb road': 'IT & High-Demand Hub',
      'hinjewadi': 'IT & High-Demand Hub',
      'balewadi': 'IT & High-Demand Hub',
      'magarpatta': 'IT & High-Demand Hub',
      'koregaon': 'IT & High-Demand Hub',
      'kalyani': 'IT & High-Demand Hub',
      'kharadi': 'IT & High-Demand Hub',
      'baner': 'IT & High-Demand Hub',
      'wakad': 'IT & High-Demand Hub',
      'aundh': 'IT & High-Demand Hub',
      'bavdhan': 'IT & High-Demand Hub',
      'pashan': 'IT & High-Demand Hub',
      'viman': 'IT & High-Demand Hub',
      'prabhat': 'IT & High-Demand Hub',
      // Mumbai
      'bandra kurla': 'Metro High-Demand Hub',
      'nariman point': 'Metro High-Demand Hub',
      'cuffe parade': 'Metro High-Demand Hub',
      'malabar hill': 'Metro High-Demand Hub',
      'lower parel': 'Metro High-Demand Hub',
      'andheri west': 'Metro High-Demand Hub',
      'goregaon east': 'Metro High-Demand Hub',
      'bandra': 'Metro High-Demand Hub',
      'worli': 'Metro High-Demand Hub',
      'powai': 'Metro High-Demand Hub',
      'juhu': 'Metro High-Demand Hub',
      'colaba': 'Metro High-Demand Hub',
      'prabhadevi': 'Metro High-Demand Hub',
      'versova': 'Metro High-Demand Hub',
      'bkc': 'Metro High-Demand Hub',
      // Bengaluru
      'electronic city': 'IT & High-Demand Hub',
      'sadashivanagar': 'Metro High-Demand Hub',
      'hsr layout': 'IT & High-Demand Hub',
      'marathahalli': 'IT & High-Demand Hub',
      'koramangala': 'IT & High-Demand Hub',
      'indiranagar': 'IT & High-Demand Hub',
      'whitefield': 'IT & High-Demand Hub',
      'bellandur': 'IT & High-Demand Hub',
      'sarjapur': 'IT & High-Demand Hub',
      'manyata': 'IT & High-Demand Hub',
      'mg road': 'Metro High-Demand Hub',
      'ulsoor': 'Metro High-Demand Hub',
      'hebbal': 'IT & High-Demand Hub',
      'hsr': 'IT & High-Demand Hub',
      // Delhi NCR
      'connaught place': 'Metro High-Demand Hub',
      'golf course road': 'IT & High-Demand Hub',
      'greater kailash': 'Metro High-Demand Hub',
      'defence colony': 'Metro High-Demand Hub',
      'south extension': 'Metro High-Demand Hub',
      'chanakyapuri': 'Metro High-Demand Hub',
      'vasant vihar': 'Metro High-Demand Hub',
      'vasant kunj': 'Metro High-Demand Hub',
      'cyber city': 'IT & High-Demand Hub',
      'dlf phase': 'IT & High-Demand Hub',
      'hauz khas': 'Metro High-Demand Hub',
      'saket': 'Metro High-Demand Hub',
      'dlf': 'IT & High-Demand Hub',
      // Hyderabad
      'financial district': 'IT & High-Demand Hub',
      'jubilee hills': 'Metro High-Demand Hub',
      'banjara hills': 'Metro High-Demand Hub',
      'hitec city': 'IT & High-Demand Hub',
      'hitech city': 'IT & High-Demand Hub',
      'gachibowli': 'IT & High-Demand Hub',
      'madhapur': 'IT & High-Demand Hub',
      'kondapur': 'IT & High-Demand Hub',
      'kokapet': 'IT & High-Demand Hub',
      // Chennai
      'besant nagar': 'Metro High-Demand Hub',
      'nungambakkam': 'Metro High-Demand Hub',
      'sholinganallur': 'IT & High-Demand Hub',
      'anna nagar': 'Metro High-Demand Hub',
      'poes garden': 'Metro High-Demand Hub',
      'alwarpet': 'Metro High-Demand Hub',
      't nagar': 'Metro High-Demand Hub',
      'adyar': 'Metro High-Demand Hub',
      'omr': 'IT & High-Demand Hub',
      // Kolkata
      'ballygunge': 'Metro High-Demand Hub',
      'park street': 'Metro High-Demand Hub',
      'salt lake': 'IT & High-Demand Hub',
      'sector v': 'IT & High-Demand Hub',
      'new town': 'IT & High-Demand Hub',
      'alipore': 'Metro High-Demand Hub',
      // Ahmedabad
      'sindhu bhavan': 'Metro High-Demand Hub',
      'prahlad nagar': 'Metro High-Demand Hub',
      'sg highway': 'Metro High-Demand Hub',
      'bodakdev': 'Metro High-Demand Hub',
      'satellite': 'Metro High-Demand Hub',
    };

    // 2. Central & Established City Areas (1.10x)
    const centralAreas = <String, String>{
      // Pune Central
      'shivaji nagar': 'Central Pune',
      'shivajinagar': 'Central Pune',
      'sahakar nagar': 'Central Pune',
      'karve nagar': 'Central Pune',
      'sadashiv peth': 'Central Pune',
      'erandwane': 'Central Pune',
      'bibvewadi': 'Central Pune',
      'wanowrie': 'Central Pune',
      'sadashiv': 'Central Pune',
      'kothrud': 'Central Pune',
      'swargate': 'Central Pune',
      'kondhwa': 'Central Pune',
      'deccan': 'Central Pune',
      'sahakar': 'Central Pune',
      'fc road': 'Central Pune',
      'jm road': 'Central Pune',
      'karve': 'Central Pune',
      'camp': 'Central Pune',
      'nibm': 'Central Pune',
      'peth': 'Central Pune',
      // Mumbai Suburbs / Established
      'vile parle': 'Metro City Area',
      'ghatkopar': 'Metro City Area',
      'santacruz': 'Metro City Area',
      'kandivali': 'Metro City Area',
      'borivali': 'Metro City Area',
      'andheri': 'Metro City Area',
      'goregaon': 'Metro City Area',
      'matunga': 'Metro City Area',
      'chembur': 'Metro City Area',
      'mulund': 'Metro City Area',
      'kharghar': 'Metro City Area',
      'dadar': 'Metro City Area',
      'malad': 'Metro City Area',
      'vashi': 'Metro City Area',
      'kurla': 'Metro City Area',
      'thane': 'Metro City Area',
      // Bengaluru Established
      'malleshwaram': 'Metro City Area',
      'malleswaram': 'Metro City Area',
      'banashankari': 'Metro City Area',
      'rajajinagar': 'Metro City Area',
      'vijayanagar': 'Metro City Area',
      'btm layout': 'Metro City Area',
      'yelahanka': 'Metro City Area',
      'jayanagar': 'Metro City Area',
      'jp nagar': 'Metro City Area',
      'btm': 'Metro City Area',
      // Delhi NCR Established
      'rajouri garden': 'Metro City Area',
      'lajpat nagar': 'Metro City Area',
      'mayur vihar': 'Metro City Area',
      'indirapuram': 'Metro City Area',
      'karol bagh': 'Metro City Area',
      'pitampura': 'Metro City Area',
      'janakpuri': 'Metro City Area',
      'new delhi': 'Metro City Area',
      'gurugram': 'Metro City Area',
      'gurgaon': 'Metro City Area',
      'dwarka': 'Metro City Area',
      'rohini': 'Metro City Area',
      'noida': 'Metro City Area',
      'delhi': 'Metro City Area',
      // Other Metro Hubs & City Names
      'secunderabad': 'Metro City Area',
      'thoraipakkam': 'Metro City Area',
      'tollygunge': 'Metro City Area',
      'navrangpura': 'Metro City Area',
      'velachery': 'Metro City Area',
      'mylapore': 'Metro City Area',
      'bengaluru': 'Metro City Area',
      'bangalore': 'Metro City Area',
      'hyderabad': 'Metro City Area',
      'ahmedabad': 'Metro City Area',
      'chandigarh': 'Metro City Area',
      'guindy': 'Metro City Area',
      'behala': 'Metro City Area',
      'bopal': 'Metro City Area',
      'mumbai': 'Metro City Area',
      'chennai': 'Metro City Area',
      'kolkata': 'Metro City Area',
      'pune': 'Metro City Area',
    };

    // 3. Suburban / Developing & Tier-2 Cities (1.0x)
    const broadCityTokens = <String>{
      'nashik', 'surat', 'kochi', 'patna', 'jaipur', 'indore', 'bhopal',
      'nagpur', 'lucknow', 'vadodara', 'coimbatore', 'visakhapatnam',
      'howrah', 'faridabad', 'ghaziabad', 'navi mumbai', 'greater noida',
      'mohali', 'mumbai', 'pune', 'bengaluru', 'bangalore', 'delhi',
      'new delhi', 'hyderabad', 'chennai', 'kolkata', 'ahmedabad',
      'chandigarh', 'gurugram', 'gurgaon', 'noida', 'thane',
    };
    const suburbanAreas = <String>[
      'navi mumbai', 'greater noida', 'visakhapatnam', 'coimbatore',
      'chinchwad', 'tathawade', 'ambegaon', 'dombivli', 'punawale',
      'faridabad', 'ghaziabad', 'vadodara', 'hadapsar', 'pimpri',
      'bhosari', 'wagholi', 'mira road', 'zirakpur', 'lucknow',
      'akurdi', 'kalyan', 'panvel', 'howrah', 'mohali', 'nagpur',
      'jaipur', 'indore', 'bhopal', 'nigdi', 'moshi', 'warje',
      'ravet', 'katraj', 'dhayari', 'vasai', 'virar', 'nashik',
      'surat', 'kochi', 'patna',
    ];

    String? matchedToken;
    if (areaLower.isNotEmpty) {
      for (final entry in premiumAreas.entries) {
        if (_matchesAreaToken(areaLower, entry.key)) {
          multiplier = 1.25;
          tier = entry.value;
          matchedToken = entry.key;
          detectedName = _formatLocalityTitle(entry.key);
          break;
        }
      }
      if (multiplier == 1.0) {
        for (final entry in centralAreas.entries) {
          if (_matchesAreaToken(areaLower, entry.key)) {
            multiplier = 1.10;
            tier = entry.value;
            matchedToken = entry.key;
            detectedName = _formatLocalityTitle(entry.key);
            break;
          }
        }
      }
      if (multiplier == 1.0) {
        for (final a in suburbanAreas) {
          if (_matchesAreaToken(areaLower, a)) {
            multiplier = 1.0;
            tier = 'Suburban Hub';
            matchedToken = a;
            detectedName = _formatLocalityTitle(a);
            break;
          }
        }
      }
    }

    if (areaRaw.isNotEmpty &&
        (detectedName == 'Your Area' ||
            (matchedToken != null && broadCityTokens.contains(matchedToken)))) {
      final fallback = _extractFallbackLocality(areaRaw);
      if (fallback != 'Your Area') {
        detectedName = fallback;
      }
    }

    double baseSuggested;
    double baseMax;

    switch (cat) {
      case 'electrician':
      case 'plumbing':
        baseSuggested = 200.0;
        baseMax = 400.0;
        break;
      case 'carpentry':
        baseSuggested = 250.0;
        baseMax = 500.0;
        break;
      case 'repair':
      case 'tech_support':
        baseSuggested = 350.0;
        baseMax = 650.0;
        break;
      case 'painting':
        baseSuggested = 700.0;
        baseMax = 1400.0;
        break;
      case 'vehicle':
        baseSuggested = 350.0;
        baseMax = 750.0;
        break;
      case 'cleaning':
        baseSuggested = 400.0;
        baseMax = 900.0;
        break;
      case 'cooking':
        baseSuggested = 350.0;
        baseMax = 650.0;
        break;
      case 'laundry':
        baseSuggested = 150.0;
        baseMax = 250.0;
        break;
      case 'waste':
        baseSuggested = 150.0;
        baseMax = 350.0;
        break;
      case 'tailoring':
        baseSuggested = 250.0;
        baseMax = 600.0;
        break;
      case 'gardening':
        baseSuggested = 350.0;
        baseMax = 700.0;
        break;
      case 'fitness':
        baseSuggested = 400.0;
        baseMax = 900.0;
        break;
      case 'groceries':
      case 'shopping':
        baseSuggested = 150.0;
        baseMax = 250.0;
        break;
      case 'event_help':
        baseSuggested = 550.0;
        baseMax = 1000.0;
        break;
      case 'catering':
        baseSuggested = 1500.0;
        baseMax = 5000.0;
        break;
      case 'data_entry':
        baseSuggested = 250.0;
        baseMax = 450.0;
        break;
      case 'beauty':
        baseSuggested = 400.0;
        baseMax = 900.0;
        break;
      case 'freelancer':
        baseSuggested = 500.0;
        baseMax = 1500.0;
        break;
      case 'graphic_design':
      case 'drawing':
        baseSuggested = 600.0;
        baseMax = 1500.0;
        break;
      case 'web_app_tech':
        baseSuggested = 1500.0;
        baseMax = 4000.0;
        break;
      case 'video_audio_editing':
        baseSuggested = 750.0;
        baseMax = 2000.0;
        break;
      case 'digital_marketing':
        baseSuggested = 1000.0;
        baseMax = 2500.0;
        break;
      case 'business_admin':
        baseSuggested = 500.0;
        baseMax = 1000.0;
        break;
      case 'photography':
        baseSuggested = 2500.0;
        baseMax = 5500.0;
        break;
      case 'pet_care':
        baseSuggested = 200.0;
        baseMax = 400.0;
        break;
      case 'child_care':
        baseSuggested = 300.0;
        baseMax = 600.0;
        break;
      case 'elder_care':
        baseSuggested = 700.0;
        baseMax = 1300.0;
        break;
      case 'moving':
        if (distanceKm != null && distanceKm > 0) {
          baseSuggested = calculateDistancePrice(distanceKm, 'moving', vehicle: vehicle);
          baseMax = (baseSuggested * 1.35).roundToDouble();
        } else {
          baseSuggested = vehicle.toLowerCase() == 'truck' ? 1200.0 : 600.0;
          baseMax = vehicle.toLowerCase() == 'truck' ? 2500.0 : 1500.0;
        }
        break;
      case 'delivery':
      case 'pickup':
      case 'transport':
        if (distanceKm != null && distanceKm > 0) {
          final distPrice = calculateDistancePrice(distanceKm, cat, vehicle: vehicle);
          baseSuggested = distPrice;
          baseMax = (distPrice * 1.30).roundToDouble();
        } else {
          baseSuggested = cat == 'delivery'
              ? (vehicle == 'rikshaw' ? 60.0 : 40.0)
              : (cat == 'pickup' ? 70.0 : 100.0);
          baseMax = baseSuggested * 1.5;
        }
        break;
      case 'grocery':
        // ₹12/km (min ₹100) + ₹50 handling charge
        if (distanceKm != null && distanceKm > 0) {
          final distPrice = calculateDistancePrice(distanceKm, cat, vehicle: vehicle);
          baseSuggested = distPrice + 50.0;
          baseMax = ((distPrice + 50.0) * 1.30).roundToDouble();
        } else {
          baseSuggested = 150.0;
          baseMax = 200.0;
        }
        break;
      case 'other':
      default:
        baseSuggested = 200.0;
        baseMax = 450.0;
        break;
    }

    final isGroc = cat == 'groceries' || cat == 'grocery';
    final extraHandling = isGroc ? 50.0 : 0.0;
    final catMin = minBudgetForCategory(cat, vehicle: vehicle) + extraHandling;
    const distCats = {'delivery', 'pickup', 'transport', 'moving', 'groceries', 'grocery'};
    final distFloor = (distCats.contains(cat) && distanceKm != null && distanceKm > 0)
        ? (calculateDistancePrice(distanceKm, cat, vehicle: vehicle) + extraHandling)
        : 0.0;
    final minB = distFloor > catMin ? distFloor : catMin;
    double suggested = ((baseSuggested * multiplier) / 5).round() * 5.0;
    if (minB > 0 && suggested < minB) suggested = minB;
    double maxB = ((baseMax * multiplier) / 5).round() * 5.0;
    if (maxB <= suggested) maxB = suggested + 30.0;

    return CategoryBudgetSuggestion(
      minBudget: minB,
      suggestedBudget: suggested,
      maxBudget: maxB,
      localityName: detectedName,
      localityTier: tier,
    );
  }

  /// Returns the platform service charge estimate (in ₹) for a task category.
  /// The actual charge is distance-based and finalised by the backend.
  /// This is used as a front-end estimate in previews and confirmations.
  static int serviceChargeForCategory(String category) {
    switch (category) {
      case 'delivery':
      case 'pickup':
      case 'transport':
        return 0; // extra service charge removed (distance included in budget)
      case 'moving':
        return 0; // extra service charge removed for moving
      default:
        return 0;
    }
  }

  /// Net amount the helper earns after helper commission is deducted
  /// from the total task value (budget + service charge).
  double get netEarning {
    if (extraStopFee > 0 && totalTaskValue > extraStopFee) {
      final routePart = totalTaskValue - extraStopFee;
      return routePart - commissionAmountFor(category, routePart) + extraStopFee;
    }
    return totalTaskValue - commissionAmount;
  }

  /// Max daily releases allowed before 48h suspension.
  static const int maxDailyReleases = 3;

  /// Remaining releases allowed today (0 to maxDailyReleases).
  int get remainingReleases => (maxDailyReleases - dailyReleasesUsed).clamp(0, maxDailyReleases);

  /// Returns a copy of this task with the given fields replaced.
  Task copyWith({
    String? status,
    DateTime? completedAt,
    bool? isPaid,
    String? helperName,
    String? helperId,
    String? helperPhone,
    List<SelectedGroceryItem>? groceryItems,
  }) {
    return Task(
      id: id,
      title: title,
      description: description,
      category: category,
      budget: budget,
      serviceCharge: serviceCharge,
      status: status ?? this.status,
      posterId: posterId,
      posterName: posterName,
      posterAvatar: posterAvatar,
      posterRating: posterRating,
      helperId: helperId ?? this.helperId,
      helperName: helperName ?? this.helperName,
      helperPhone: helperPhone ?? this.helperPhone,
      posterPhone: posterPhone,
      latitude: latitude,
      longitude: longitude,
      address: address,
      city: city,
      distanceKm: distanceKm,
      createdAt: createdAt,
      acceptedAt: acceptedAt,
      completedAt: completedAt ?? this.completedAt,
      helperRating: helperRating,
      completionProof: completionProof,
      isPaid: isPaid ?? this.isPaid,
      isHidden: isHidden,
      posterHasRatedHelper: posterHasRatedHelper,
      helperHasRatedPoster: helperHasRatedPoster,
      pickupAddress: pickupAddress,
      dropAddress: dropAddress,
      dropLatitude: dropLatitude,
      dropLongitude: dropLongitude,
      releasePenalty: releasePenalty,
      dailyReleasesUsed: dailyReleasesUsed,
      groceryItems: groceryItems ?? this.groceryItems,
      isTwoStageEscrow: isTwoStageEscrow,
      escrowStage: escrowStage,
      stage1Otp: stage1Otp,
      stage1ReleasedAt: stage1ReleasedAt,
      stage1ReleasedAmount: stage1ReleasedAmount,
      stage1PartnerNet: stage1PartnerNet,
      stage2PartnerNet: stage2PartnerNet,
      galleryLink: galleryLink,
      gallerySubmittedAt: gallerySubmittedAt,
    );
  }

  /// Flat JSON map that can be fed back into [Task.fromJson].
  Map<String, dynamic> toJson() => {
    'id': id,
    'title': title,
    'description': description,
    'category': category,
    'budget': budget,
    if (serviceCharge != null) 'service_charge': serviceCharge,
    'status': status,
    'poster_id': posterId,
    'poster_name': posterName,
    if (posterAvatar != null) 'poster_avatar': posterAvatar,
    'poster_rating': posterRating,
    if (posterPhone != null) 'poster_phone': posterPhone,
    if (helperId != null) 'helper_id': helperId,
    if (helperName != null) 'helper_name': helperName,
    if (helperPhone != null) 'helper_phone': helperPhone,
    'latitude': latitude,
    'longitude': longitude,
    if (address != null) 'address': address,
    if (city != null) 'city': city,
    if (distanceKm != null) 'distance_km': distanceKm,
    'created_at': createdAt.toIso8601String(),
    if (acceptedAt != null) 'accepted_at': acceptedAt!.toIso8601String(),
    if (completedAt != null) 'completed_at': completedAt!.toIso8601String(),
    if (helperRating != null) 'helper_rating': helperRating,
    if (completionProof != null) 'completion_proof': completionProof,
    'is_paid': isPaid,
    'is_hidden': isHidden,
    'poster_has_rated_helper': posterHasRatedHelper,
    'helper_has_rated_poster': helperHasRatedPoster,
    if (pickupAddress != null) 'pickup_address': pickupAddress,
    if (dropAddress != null) 'delivery_address': dropAddress,
    if (dropLatitude != null) 'drop_lat': dropLatitude,
    if (dropLongitude != null) 'drop_lng': dropLongitude,
    'release_penalty': releasePenalty,
    'daily_releases_used': dailyReleasesUsed,
    if (groceryItems != null && groceryItems!.isNotEmpty)
      'grocery_items': groceryItems!.map((e) => e.toJson()).toList(),
    if (isTwoStageEscrow) 'is_two_stage_escrow': true,
    if (escrowStage != null) 'escrow_stage': escrowStage,
    if (stage1Otp != null) 'stage1_otp': stage1Otp,
    if (stage1ReleasedAt != null) 'stage1_released_at': stage1ReleasedAt,
    if (stage1ReleasedAmount != null) 'stage1_released_amount': stage1ReleasedAmount,
    if (stage1PartnerNet != null) 'stage1_partner_net': stage1PartnerNet,
    if (stage2PartnerNet != null) 'stage2_partner_net': stage2PartnerNet,
    if (galleryLink != null) 'gallery_link': galleryLink,
    if (gallerySubmittedAt != null) 'gallery_submitted_at': gallerySubmittedAt,
  };

  String get statusLabel {
    switch (status) {
      case 'posted':
      case 'open':
      case 'active':
        return 'Open';
      case 'accepted':
        return 'Accepted';
      case 'in_progress':
      case 'verify_pending':
        return 'In Progress';
      case 'payment_released':
        return 'Payment Released';
      case 'completed':
        return 'Awaiting Verification';
      case 'verified':
      case 'paid':
        return 'Completed';
      case 'cancelled':
        return 'Cancelled';
      default:
        return status;
    }
  }
}

// Task categories matching the web app
class TaskCategory {
  final String id;
  final String label;
  final String icon;

  const TaskCategory({required this.id, required this.label, required this.icon});

  static const List<TaskCategory> all = [
    TaskCategory(id: 'delivery', label: 'Delivery', icon: '🚚'),
    // TaskCategory(id: 'pickup', label: 'Pickup', icon: '📦'),   // disabled
    // TaskCategory(id: 'transport', label: 'Transport', icon: '🚗'), // disabled
    TaskCategory(id: 'moving', label: 'Moving', icon: '🏠'),
    TaskCategory(id: 'groceries', label: 'Groceries', icon: '🛒'),
    TaskCategory(id: 'cooking', label: 'Cooking', icon: '🍳'),
    TaskCategory(id: 'cleaning', label: 'Cleaning', icon: '🧹'),
    TaskCategory(id: 'laundry', label: 'Laundry', icon: '👕'),
    TaskCategory(id: 'shopping', label: 'Shopping', icon: '🛍️'),
    TaskCategory(id: 'electrician', label: 'Electrician', icon: '⚡'),
    TaskCategory(id: 'plumbing', label: 'Plumbing', icon: '🔧'),
    TaskCategory(id: 'carpentry', label: 'Carpentry', icon: '🛠️'),
    TaskCategory(id: 'painting', label: 'Painting', icon: '🎨'),
    TaskCategory(id: 'vehicle', label: 'Vehicle', icon: '🚘'),
    TaskCategory(id: 'freelancer', label: 'Freelancer', icon: '💼'),
    TaskCategory(id: 'drawing', label: 'Drawing & Sketching', icon: '🎨'),
    TaskCategory(id: 'graphic_design', label: 'Graphic Design & Branding', icon: '🎨'),
    TaskCategory(id: 'web_app_tech', label: 'Web, App & Tech Projects', icon: '🌐'),
    TaskCategory(id: 'video_audio_editing', label: 'Video & Audio Editing', icon: '🎬'),
    TaskCategory(id: 'photography', label: 'Photography', icon: '📷'),
    TaskCategory(id: 'gardening', label: 'Gardening', icon: '🌱'),
    TaskCategory(id: 'beauty', label: 'Beauty', icon: '💅'),
    TaskCategory(id: 'pet_care', label: 'Pet Care', icon: '🐾'),
    TaskCategory(id: 'child_care', label: 'Child Care', icon: '👶'),
    TaskCategory(id: 'elder_care', label: 'Elder Care', icon: '👴'),
    TaskCategory(id: 'event_help', label: 'Event Help', icon: '🎉'),
    TaskCategory(id: 'other', label: 'Other', icon: '📋'),
  ];

  static const Set<String> subcatAssetIds = {
    'beauty',
    'carpentry',
    'child_care',
    'cleaning',
    'cooking',
    'delivery',
    'drawing',
    'elder_care',
    'electrician',
    'event_help',
    'freelancer',
    'gardening',
    'graphic_design',
    'groceries',
    'laundry',
    'moving',
    'other',
    'painting',
    'pet_care',
    'photography',
    'plumbing',
    'shopping',
    'vehicle',
    'video_audio_editing',
    'web_app_tech',
  };

  /// Returns the custom squircle PNG asset path for [category], or null.
  static String? subcatAssetFor(String category) {
    if (subcatAssetIds.contains(category)) {
      return 'assets/images/subcats/$category.png';
    }
    return null;
  }

  /// Returns the icon emoji for [category], falling back to '📋' if not found.
  static String iconFor(String category) {
    final norm = category.trim().toLowerCase();
    return all.firstWhere(
      (c) => c.id == norm,
      orElse: () => const TaskCategory(id: '', label: '', icon: '📋'),
    ).icon;
  }

  /// Returns the human-readable category name for [category].
  static String labelFor(String category) {
    final clean = Task.unescapeHtml(category.trim());
    if (clean.isEmpty) return 'General';
    final norm = clean.toLowerCase();
    for (final c in all) {
      if (c.id == norm || c.label.toLowerCase() == norm) {
        return c.label;
      }
    }
    return clean
        .split(RegExp(r'[_\s]+'))
        .where((w) => w.isNotEmpty)
        .map((w) => w[0].toUpperCase() + w.substring(1).toLowerCase())
        .join(' ');
  }
}

class TaskApplicant {
  final int id;
  final String taskId;
  final String partnerId;
  final String partnerName;
  final String partnerAvatar;
  final double rating;
  final int tasksCompleted;
  final bool isVerified;
  final String partnerSubcategory;
  final String proposalNote;
  final String deliveryTimeline;
  final String portfolioUrl;
  final List<String> portfolioSamples;
  final String bio;
  final String status;
  final String createdAt;

  const TaskApplicant({
    required this.id,
    required this.taskId,
    required this.partnerId,
    required this.partnerName,
    this.partnerAvatar = '',
    this.rating = 5.0,
    this.tasksCompleted = 0,
    this.isVerified = false,
    this.partnerSubcategory = '',
    this.proposalNote = '',
    this.deliveryTimeline = '',
    this.portfolioUrl = '',
    this.portfolioSamples = const [],
    this.bio = '',
    this.status = 'pending',
    this.createdAt = '',
  });

  factory TaskApplicant.fromJson(Map<String, dynamic> json) {
    final rawSamples = json['portfolioSamples'] ?? json['portfolio_samples'];
    final samples = rawSamples is List
        ? rawSamples.map((e) => e.toString()).where((s) => s.isNotEmpty).toList()
        : const <String>[];
    return TaskApplicant(
      id: int.tryParse((json['id'] ?? 0).toString()) ?? 0,
      taskId: (json['taskId'] ?? json['task_id'] ?? '').toString(),
      partnerId: (json['partnerId'] ?? json['partner_id'] ?? '').toString(),
      partnerName: (json['partnerName'] ?? json['partner_name'] ?? 'Freelancer').toString(),
      partnerAvatar: (json['partnerAvatar'] ?? json['partner_avatar'] ?? '').toString(),
      rating: double.tryParse((json['rating'] ?? 5.0).toString()) ?? 5.0,
      tasksCompleted: int.tryParse((json['tasksCompleted'] ?? json['tasks_completed'] ?? 0).toString()) ?? 0,
      isVerified: json['isVerified'] == true,
      partnerSubcategory: (json['partnerSubcategory'] ?? json['partner_subcategory'] ?? '').toString(),
      proposalNote: (json['proposalNote'] ?? json['proposal_note'] ?? '').toString(),
      deliveryTimeline: (json['deliveryTimeline'] ?? json['delivery_timeline'] ?? '').toString(),
      portfolioUrl: (json['portfolioUrl'] ?? json['portfolio_url'] ?? '').toString(),
      portfolioSamples: samples,
      bio: (json['bio'] ?? '').toString(),
      status: (json['status'] ?? 'pending').toString(),
      createdAt: (json['createdAt'] ?? json['created_at'] ?? '').toString(),
    );
  }
}

class FreelancerPackageTier {
  final String id;
  final String label;
  final String tierLevel;
  final String benchmarkRange;
  final String unitLabel;
  final String unitPlural;
  final double baseMin;
  final double baseSuggested;
  final double baseMax;
  final double perUnitMin;
  final double perUnitSuggested;
  final double perUnitMax;
  final int minUnits;
  final int defaultUnits;
  final int maxUnits;
  final int revisionsIncluded;
  final String summaryHint;

  const FreelancerPackageTier({
    required this.id,
    required this.label,
    this.tierLevel = '',
    this.benchmarkRange = '',
    this.unitLabel = '',
    this.unitPlural = '',
    this.baseMin = 0.0,
    this.baseSuggested = 0.0,
    this.baseMax = 0.0,
    this.perUnitMin = 0.0,
    this.perUnitSuggested = 0.0,
    this.perUnitMax = 0.0,
    this.minUnits = 1,
    this.defaultUnits = 1,
    this.maxUnits = 1,
    this.revisionsIncluded = 2,
    this.summaryHint = '',
  });

  bool get usesUnits => perUnitMin > 0 && maxUnits > 1;
}

class FreelancerPricingConfig {
  final String categoryId;
  final List<FreelancerPackageTier> tiers;
  final double minHourlyRate;
  final double defaultHourlyRate;
  final double maxHourlyRate;
  final int minHours;
  final int defaultHours;
  final int maxHours;
  final String shortUnitHint;
  final String separateCostsTitle;
  final String separateCostsDescription;

  const FreelancerPricingConfig({
    required this.categoryId,
    required this.tiers,
    required this.minHourlyRate,
    required this.defaultHourlyRate,
    required this.maxHourlyRate,
    this.minHours = 1,
    this.defaultHours = 2,
    this.maxHours = 40,
    required this.shortUnitHint,
    required this.separateCostsTitle,
    required this.separateCostsDescription,
  });

  FreelancerPackageTier tierById(String? id) {
    if (id != null) {
      for (final t in tiers) {
        if (t.id == id) return t;
      }
    }
    return tiers.first;
  }
}

class FreelancerPriceQuote {
  final String pricingMode;
  final String scopeSummary;
  final double minBudget;
  final double suggestedBudget;
  final double maxBudget;
  final double? hourlyRate;
  final int? hours;
  final FreelancerPackageTier? tier;
  final int? units;
  final String separateCostsTitle;
  final String separateCostsDescription;

  const FreelancerPriceQuote({
    required this.pricingMode,
    required this.scopeSummary,
    required this.minBudget,
    required this.suggestedBudget,
    required this.maxBudget,
    this.hourlyRate,
    this.hours,
    this.tier,
    this.units,
    required this.separateCostsTitle,
    required this.separateCostsDescription,
  });
}

class FreelancerDetailsSuggestion {
  final String mode;
  final String tierId;
  final int? units;
  final int hours;
  final double hourlyRate;
  final bool hasDetailsMatch;
  final String reason;
  final FreelancerPriceQuote quote;

  const FreelancerDetailsSuggestion({
    required this.mode,
    required this.tierId,
    required this.units,
    required this.hours,
    required this.hourlyRate,
    required this.hasDetailsMatch,
    required this.reason,
    required this.quote,
  });
}

/// A parent/group category for the hierarchical category picker in post task.
class TaskCategoryGroup {
  final String label;
  final String icon;
  final List<String> categoryIds;

  const TaskCategoryGroup({
    required this.label,
    required this.icon,
    required this.categoryIds,
  });

  static const List<String> freelancerChildIds = [
    'graphic_design',
    'web_app_tech',
    'video_audio_editing',
  ];

  static const TaskCategoryGroup freelancerGroup = TaskCategoryGroup(
    label: 'Freelancer',
    icon: '💼',
    categoryIds: freelancerChildIds,
  );

  bool containsCategory(String id) {
    if (categoryIds.contains(id)) return true;
    if (categoryIds.contains('freelancer') && freelancerChildIds.contains(id)) {
      return true;
    }
    return false;
  }

  List<TaskCategory> get subCategories => categoryIds
      .map((id) => TaskCategory.all.firstWhere(
            (c) => c.id == id,
            orElse: () => TaskCategory(id: id, label: id, icon: '📋'),
          ))
      .toList();

    static const List<TaskCategoryGroup> all = [
    TaskCategoryGroup(
      label: 'Repair',
      icon: '🔧',
      categoryIds: ['electrician', 'plumbing', 'carpentry', 'painting', 'vehicle'],
    ),
    TaskCategoryGroup(
      label: 'Home',
      icon: '🏠',
      categoryIds: ['cleaning', 'cooking', 'laundry', 'gardening', 'beauty'],
    ),
    TaskCategoryGroup(
      label: 'Delivery and Transport',
      icon: '🚚',
      categoryIds: ['delivery', 'moving'],
    ),
    TaskCategoryGroup(
      label: 'Grocery & Shopping',
      icon: '🛒',
      categoryIds: ['shopping', 'groceries'],
    ),
    TaskCategoryGroup(
      label: 'Professional',
      icon: '💼',
      categoryIds: ['freelancer', 'photography', 'drawing', 'event_help'],
    ),
    TaskCategoryGroup(
      label: 'Care Services',
      icon: '❤️',
      categoryIds: ['child_care', 'elder_care', 'pet_care'],
    ),
    TaskCategoryGroup(
      label: 'Other',
      icon: '📋',
      categoryIds: ['other'],
    ),
  ];
}
