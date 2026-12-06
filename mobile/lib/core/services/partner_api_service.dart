import '../../services/api_service.dart';

/// Client API wrapper for Partner verifications, Store Partner management,
/// strict <= 5 km partner store discovery, and two-stage prepaid escrow.
class PartnerApiService {
  PartnerApiService._();

  // ── Partner Vehicle & Per-Skill Verifications ───────────────────────────

  static Future<Map<String, dynamic>> getVehicleStatus() async {
    final res = await ApiService.get('/partner/vehicle-verification/status');
    return Map<String, dynamic>.from(res as Map);
  }

  static Future<Map<String, dynamic>> submitVehicleVerification({
    required String vehicleType,
    required String dlNumber,
    required String rcNumber,
    String? dlImage,
    String? rcImage,
    String? notes,
  }) async {
    final res = await ApiService.post('/partner/vehicle-verification/request', body: {
      'vehicleType': vehicleType,
      'dlNumber': dlNumber,
      'rcNumber': rcNumber,
      if (dlImage != null) 'dlImage': dlImage,
      if (rcImage != null) 'rcImage': rcImage,
      if (notes != null && notes.isNotEmpty) 'notes': notes,
    });
    return Map<String, dynamic>.from(res as Map);
  }

  static Future<List<Map<String, dynamic>>> getPartnerSkills() async {
    final res = await ApiService.get('/partner/skills');
    final list = (res['skills'] as List?) ?? const [];
    return list.map((e) => Map<String, dynamic>.from(e as Map)).toList();
  }

  static Future<Map<String, dynamic>> requestSkillVerification(
    List<Map<String, String>> skills, {
    String? notes,
  }) async {
    final res = await ApiService.post('/partner/skills/request', body: {
      'skills': skills,
      if (notes != null && notes.isNotEmpty) 'notes': notes,
    });
    return Map<String, dynamic>.from(res as Map);
  }

  static Future<List<Map<String, dynamic>>> getPartnerEligibleTasks({
    double? lat,
    double? lng,
    double radiusKm = 15.0,
  }) async {
    final res = await ApiService.get('/partner/tasks', queryParams: {
      if (lat != null) 'lat': lat.toString(),
      if (lng != null) 'lng': lng.toString(),
      'radius': radiusKm.toString(),
    });
    final list = (res['tasks'] as List?) ?? const [];
    return list.map((e) => Map<String, dynamic>.from(e as Map)).toList();
  }

  // ── Store Partner Management & 120s Order Alarms ────────────────────────

  static Future<Map<String, dynamic>> createStore({
    required String storeName,
    required String category,
    required String address,
    required double lat,
    required double lng,
    String openTime = '08:00',
    String closeTime = '22:00',
    String? kycDocUrl,
  }) async {
    final res = await ApiService.post('/partner/stores', body: {
      'storeName': storeName,
      'category': category,
      'address': address,
      'lat': lat,
      'lng': lng,
      'openTime': openTime,
      'closeTime': closeTime,
      if (kycDocUrl != null) 'kycDocUrl': kycDocUrl,
    });
    return Map<String, dynamic>.from(res as Map);
  }

  static Future<List<Map<String, dynamic>>> getMyStores() async {
    final res = await ApiService.get('/partner/stores/mine');
    final list = (res['stores'] as List?) ?? const [];
    return list.map((e) => Map<String, dynamic>.from(e as Map)).toList();
  }

  static Future<Map<String, dynamic>> toggleStoreOpen(
      int storeId, bool isOpen) async {
    final res = await ApiService.patch('/partner/stores/$storeId/toggle-open',
        body: {'isOpen': isOpen});
    return Map<String, dynamic>.from(res as Map);
  }

  static Future<List<Map<String, dynamic>>> getMasterProducts(
      {String? category}) async {
    final res = await ApiService.get('/partner/master-products', queryParams: {
      if (category != null && category.isNotEmpty) 'category': category,
    });
    final list = (res['products'] as List?) ?? const [];
    return list.map((e) => Map<String, dynamic>.from(e as Map)).toList();
  }

  static Future<List<Map<String, dynamic>>> getStoreProducts(
      int storeId) async {
    final res = await ApiService.get('/partner/stores/$storeId/products');
    final list = (res['products'] as List?) ?? const [];
    return list.map((e) => Map<String, dynamic>.from(e as Map)).toList();
  }

  static Future<Map<String, dynamic>> addStoreProducts(
      int storeId, List<Map<String, dynamic>> products) async {
    final res = await ApiService.post('/partner/stores/$storeId/products',
        body: {'products': products});
    return Map<String, dynamic>.from(res as Map);
  }

  static Future<List<Map<String, dynamic>>> getStoreOrders(int storeId) async {
    final res = await ApiService.get('/partner/stores/$storeId/orders');
    final list = (res['orders'] as List?) ?? const [];
    return list.map((e) => Map<String, dynamic>.from(e as Map)).toList();
  }

  static Future<Map<String, dynamic>> respondStoreOrder(
      int orderId, String action) async {
    final res = await ApiService.post('/partner/store-orders/$orderId/respond',
        body: {'action': action});
    return Map<String, dynamic>.from(res as Map);
  }

  static Future<Map<String, dynamic>> markOrderPickedUp(
      int orderId, String pickupOtp) async {
    final res = await ApiService.post('/partner/store-orders/$orderId/pickup',
        body: {'pickupOtp': pickupOtp});
    return Map<String, dynamic>.from(res as Map);
  }

  // ── Poster: Strict <= 5 km Partner Store Discovery & Prepaid Checkout ───

  static Future<List<Map<String, dynamic>>> getNearbyPartnerStores({
    required double lat,
    required double lng,
    String category = 'all',
  }) async {
    final res = await ApiService.get('/poster/stores/nearby', queryParams: {
      'lat': lat.toString(),
      'lng': lng.toString(),
      'category': category,
    });
    final list = (res['stores'] as List?) ?? const [];
    return list.map((e) => Map<String, dynamic>.from(e as Map)).toList();
  }

  static Future<Map<String, dynamic>> getPosterStoreCatalog(int storeId) async {
    final res = await ApiService.get('/poster/stores/$storeId/products');
    return Map<String, dynamic>.from(res as Map);
  }

  static Future<Map<String, dynamic>> quoteStoreOrder({
    required int storeId,
    required List<Map<String, dynamic>> items,
    required double dropLat,
    required double dropLng,
  }) async {
    final res = await ApiService.post('/poster/store-orders/quote', body: {
      'storeId': storeId,
      'items': items,
      'dropLat': dropLat,
      'dropLng': dropLng,
    });
    return Map<String, dynamic>.from(res as Map);
  }

  static Future<Map<String, dynamic>> createStoreRazorpayOrder({
    required int storeId,
    required List<Map<String, dynamic>> items,
    required double dropLat,
    required double dropLng,
  }) async {
    final res = await ApiService.post(
      '/poster/store-orders/create-razorpay-order',
      body: {
        'storeId': storeId,
        'items': items,
        'dropLat': dropLat,
        'dropLng': dropLng,
      },
    );
    return Map<String, dynamic>.from(res as Map);
  }

  static Future<Map<String, dynamic>> checkoutStoreOrder({
    required int storeId,
    required List<Map<String, dynamic>> items,
    required double dropLat,
    required double dropLng,
    required String dropAddress,
    required String paymentMethod,
    String? razorpayOrderId,
    String? razorpayPaymentId,
    String? razorpaySignature,
  }) async {
    final res = await ApiService.post('/poster/store-orders/checkout', body: {
      'storeId': storeId,
      'items': items,
      'dropLat': dropLat,
      'dropLng': dropLng,
      'dropAddress': dropAddress,
      'paymentMethod': paymentMethod,
      if (razorpayOrderId != null) 'razorpayOrderId': razorpayOrderId,
      if (razorpayPaymentId != null) 'razorpayPaymentId': razorpayPaymentId,
      if (razorpaySignature != null) 'razorpaySignature': razorpaySignature,
    });
    return Map<String, dynamic>.from(res as Map);
  }

  static Future<Map<String, dynamic>> confirmOrderReceived(int taskId) async {
    final res =
        await ApiService.post('/poster/tasks/$taskId/confirm-received');
    return Map<String, dynamic>.from(res as Map);
  }

  static Future<Map<String, dynamic>> disputeOrderEscrow(
      int taskId, String reason) async {
    final res = await ApiService.post('/tasks/$taskId/dispute-escrow',
        body: {'reason': reason});
    return Map<String, dynamic>.from(res as Map);
  }
}
