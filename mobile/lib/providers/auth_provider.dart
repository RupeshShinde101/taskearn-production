import 'dart:async';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_sign_in/google_sign_in.dart';
import '../core/app_config.dart';
import '../core/services/partner_api_service.dart';
import '../models/user.dart';
import '../services/api_service.dart';
import '../services/storage_service.dart';
import '../services/notification_service.dart';
import '../services/location_service.dart';
import '../utils/legal_constants.dart';

enum AuthStatus { unknown, authenticated, unauthenticated }

class AuthProvider extends ChangeNotifier {
  User? _user;
  AuthStatus _status = AuthStatus.unknown;
  bool _loading = false;
  String? _error;
  String? _kycSubmitMessage;
  bool _googleAgeConsentRequired = false;
  bool _pendingSuccessScreen = false;
  bool _googleAuthPending = false;
  /// Locally-uploaded avatar (data: URI). Persisted to a dedicated storage key
  /// so it survives refreshUser() calls where the backend ignores the field.
  String? _localAvatarUri;
  String _profileMode = 'poster';
  List<Map<String, dynamic>> _pendingPartnerAccounts = [];
  bool _requiresPartnerAccountSelection = false;
  String? _pendingGoogleCredential;
  String? _pendingGoogleEmail;
  String? _pendingGoogleName;
  String? _pendingGoogleAvatar;

  final GoogleSignIn _googleSignIn = GoogleSignIn(
    serverClientId: '874101147109-st0q2a3h1r2109vguko7g1cu0nmabcju.apps.googleusercontent.com',
    scopes: ['email', 'profile'],
  );

  User? get user => _user;
  AuthStatus get status => _status;
  bool get isLoggedIn => _status == AuthStatus.authenticated;
  bool get isLoading => _loading;
  String? get error => _error;
  bool get requiresGoogleAgeConsent => _googleAgeConsentRequired;
  bool get hasPendingGoogleRegistration => _pendingGoogleCredential != null;
  String? get pendingGoogleEmail => _pendingGoogleEmail;
  String? get pendingGoogleName => _pendingGoogleName;
  bool get pendingSuccessScreen => _pendingSuccessScreen;
  bool get googleAuthPending => _googleAuthPending;
  List<Map<String, dynamic>> get pendingPartnerAccounts =>
      List.unmodifiable(_pendingPartnerAccounts);
  bool get requiresPartnerAccountSelection =>
      AppConfig.isPartnerApp &&
      _requiresPartnerAccountSelection &&
      _pendingPartnerAccounts.length > 1;
  String get profileMode => AppConfig.appType;
  bool get isPosterMode => AppConfig.isPosterApp;
  bool get isHelperMode => AppConfig.isPartnerApp;
  bool get isPartnerMode => AppConfig.isPartnerApp;

  /// Client-side auto logout threshold: 30 days since last app use.
  static const Duration _kSessionDuration = Duration(days: 30);

  AuthProvider() {
    // Register a global 401 handler so any API call that receives an
    // "Invalid or expired token" response automatically clears the session
    // and redirects the user to login — regardless of where in the app it fires.
    ApiService.onUnauthorized = _handleUnauthorized;
    _profileMode = AppConfig.appType;
    _checkAuth();
  }

  /// Called by [ApiService] whenever the backend returns 401 while a JWT is
  /// stored.  Clears the session and marks the user as unauthenticated so the
  /// go_router redirect guard navigates to /login automatically.
  void _handleUnauthorized() async {
    if (_status == AuthStatus.unauthenticated) return;
    debugPrint('[AUTH] Received 401 — token expired or invalid. Forcing logout.');
    // Mark unauthenticated immediately so concurrent 401s are no-ops.
    _user = null;
    _status = AuthStatus.unauthenticated;
    _pendingSuccessScreen = false;
    _googleAgeConsentRequired = false;
    _googleAuthPending = false;
    notifyListeners();
    // Background cleanup — best-effort, failures don't matter here.
    unawaited(() async {
      try { await NotificationService.clearFcmToken(); } catch (_) {}
      await StorageService.clearSession();
    }());
  }

  Future<void> _checkAuth() async {
    final token = StorageService.getToken();
    if (token == null) {
      _status = AuthStatus.unauthenticated;
      notifyListeners();
      return;
    }

    // ── Client-side inactivity logout ──────────────────────────────────────
    final now = DateTime.now();
    var lastActive = StorageService.getSessionLastActive();
    if (lastActive == null) {
      final legacyExpiry = StorageService.getSessionExpiry();
      lastActive = legacyExpiry != null && legacyExpiry.isAfter(now)
          ? legacyExpiry.subtract(_kSessionDuration)
          : now;
      await StorageService.saveSessionLastActive(lastActive);
      await StorageService.clearLegacySessionExpiry();
    }

    if (now.difference(lastActive) >= _kSessionDuration) {
      debugPrint('[AUTH] Session inactive since $lastActive — clearing session.');
      await StorageService.clearSession();
      _status = AuthStatus.unauthenticated;
      notifyListeners();
      return;
    }

    await StorageService.touchSessionActivity();

    // ── Restore user instantly from local cache (no network wait) ──────────
    final cachedJson = StorageService.getUserJson();
    if (cachedJson != null) {
      // Inject locally-saved gender into the cached JSON so the emoji shows
      // immediately on startup without waiting for the network /auth/me call.
      if (cachedJson['gender'] == null || cachedJson['gender'].toString().isEmpty) {
        final localGender = StorageService.getGender();
        if (localGender != null) cachedJson['gender'] = localGender;
      }
      await _syncPartnerFields(cachedJson);
      _user = User.fromJson(cachedJson);
      if (_user!.isConfirmedUnderage) {
        await StorageService.clearSession();
        _user = null;
        _error = kMinAgeErrorMessage;
        _status = AuthStatus.unauthenticated;
        notifyListeners();
        return;
      }
      final cachedMode = StorageService.getString('profile_mode');
      if (cachedMode != null && cachedMode.isNotEmpty) {
        _profileMode = cachedMode;
      } else if (_user!.profileMode.isNotEmpty) {
        _profileMode = _user!.profileMode;
      }
      // Load and apply locally-uploaded avatar override
      _localAvatarUri = StorageService.getString('user_avatar_local');
      if (_localAvatarUri != null && _localAvatarUri!.isNotEmpty) {
        _user = _user!.copyWithAvatar(_localAvatarUri);
      }
      _status = AuthStatus.authenticated;
      notifyListeners(); // show the app immediately
    }

    // ── Background server verification & silent sliding token refresh ───────
    try {
      final data = await ApiService.get('/auth/me');
      final freshTok = data['token']?.toString();
      if (freshTok != null && freshTok.isNotEmpty) {
        await StorageService.saveToken(freshTok);
      }
      final userJson = Map<String, dynamic>.from((data['user'] ?? data) as Map);
      debugPrint('[AUTH] _checkAuth KYC fields: '
          'kyc_verified=${userJson["kyc_verified"]} '
          'kyc_status=${userJson["kyc_status"]} '
          'kycVerified=${userJson["kycVerified"]} '
          'kycStatus=${userJson["kycStatus"]}');
      // Inject locally-saved gender if server didn't return it (e.g. backend
      // not yet deployed with the gender column).
      if (userJson['gender'] == null || userJson['gender'].toString().isEmpty) {
        final localGender = StorageService.getGender();
        if (localGender != null) userJson['gender'] = localGender;
      } else {
        // Backend returned gender — keep local copy in sync.
        await StorageService.saveGender(userJson['gender'].toString());
      }
      await _syncPartnerFields(userJson);
      _user = User.fromJson(userJson);
      if (_user!.isConfirmedUnderage) {
        await StorageService.clearSession();
        _user = null;
        _error = kMinAgeErrorMessage;
        _status = AuthStatus.unauthenticated;
        notifyListeners();
        return;
      }
      final activeMode = StorageService.getString('profile_mode');
      if (activeMode != null && activeMode.isNotEmpty) {
        _profileMode = activeMode;
      } else if (_user!.profileMode.isNotEmpty) {
        _profileMode = _user!.profileMode;
        await StorageService.setString('profile_mode', _profileMode);
      }
      // Re-apply locally-uploaded avatar if server doesn't return one
      if (_localAvatarUri != null && _localAvatarUri!.isNotEmpty) {
        _user = _user!.copyWithAvatar(_localAvatarUri);
      }
      await StorageService.saveUserJson(userJson); // keep cache fresh
      final gatePending =
          StorageService.getBool('poster_profile_gate_pending') == true;
      final partnerConsentDone =
          StorageService.getBool('partner_consent_accepted_${_user!.id}') ==
              true;
      _googleAgeConsentRequired =
          (_user!.authProvider == 'google' && _user!.dob == null) ||
          isPartnerConsentMissing(_user) ||
          (AppConfig.isPartnerApp &&
              _user!.partnerOnboardingStatus == 'none' &&
              !partnerConsentDone) ||
          (!AppConfig.isPartnerApp &&
              gatePending &&
              isPosterProfileIncomplete(_user));
      _status = AuthStatus.authenticated;
      _registerFcmToken();
    } on ApiException catch (e) {
      if (e.statusCode == 401 || e.statusCode == 403) {
        // Token explicitly rejected by server — full logout
        await StorageService.clearSession();
        _user = null;
        _status = AuthStatus.unauthenticated;
      }
      // Other API errors (5xx, timeout): keep the cached user logged in
    } catch (_) {
      // Network unavailable — keep cached user, stay logged in
    }
    notifyListeners();
  }

  Future<bool> login(String email, String password) async {
    _loading = true;
    _error = null;
    notifyListeners();

    try {
      final data = await ApiService.post('/auth/login', body: {
        'email': email.trim(),
        'password': password,
        'appType': AppConfig.appType,
      });

      final token = data['token'] ?? data['access_token'];
      if (token != null) {
        await PartnerApiService.clearLocalPartnerState();
        final userJson = Map<String, dynamic>.from(data['user'] ?? data);
        await Future.wait([
          StorageService.saveToken(token),
          StorageService.saveUserId(''), // will be set below
          StorageService.touchSessionActivity(),
        ]);
        await _syncPartnerFields(userJson);
        _user = User.fromJson(userJson);
        if (_user!.isConfirmedUnderage) {
          await StorageService.clearSession();
          _user = null;
          _error = kMinAgeErrorMessage;
          _status = AuthStatus.unauthenticated;
          _loading = false;
          notifyListeners();
          return false;
        }
        await Future.wait([
          StorageService.saveUserId(_user!.id),
          StorageService.saveUserJson(_user!.toJson()),
        ]);
        _applyMultiPartnerAccounts(data);
        final partnerConsentDone =
            StorageService.getBool('partner_consent_accepted_${_user!.id}') ==
                true;
        _googleAgeConsentRequired = isPartnerConsentMissing(_user) ||
            (AppConfig.isPartnerApp &&
                _user!.partnerOnboardingStatus == 'none' &&
                !partnerConsentDone);
        _status = AuthStatus.authenticated;
        _loading = false;
        notifyListeners();
        unawaited(_registerFcmToken());
        return true;
      }

      _error = data['message'] ?? 'Login failed';
      _loading = false;
      notifyListeners();
      return false;
    } on ApiException catch (e) {
      _error = e.message;
      _loading = false;
      notifyListeners();
      return false;
    }
  }

  void _applyMultiPartnerAccounts(Map<String, dynamic> data) {
    if (!AppConfig.isPartnerApp) {
      _pendingPartnerAccounts = [];
      _requiresPartnerAccountSelection = false;
      return;
    }
    final rawList = data['partnerAccounts'];
    final currentEmail = (_user?.email ?? '').trim().toLowerCase();
    if (rawList is List && rawList.length > 1) {
      final filtered = rawList
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .where((acc) {
            if (currentEmail.isEmpty) return true;
            final accEmail = (acc['email'] ?? '').toString().trim().toLowerCase();
            return accEmail.isEmpty || accEmail == currentEmail;
          })
          .toList();
      if (filtered.length > 1) {
        _pendingPartnerAccounts = filtered;
        _requiresPartnerAccountSelection = true;
      } else {
        _pendingPartnerAccounts = [];
        _requiresPartnerAccountSelection = false;
      }
    } else {
      _pendingPartnerAccounts = [];
      _requiresPartnerAccountSelection = false;
    }
  }

  Future<bool> selectPartnerAccount(String targetUserId) async {
    _error = null;
    try {
      final data = await PartnerApiService.selectPartnerAccount(targetUserId);
      final token = data['token'] ?? data['access_token'];
      if (token == null) {
        _error = data['message']?.toString() ?? 'Could not switch account';
        notifyListeners();
        return false;
      }
      await PartnerApiService.clearLocalPartnerState();
      await StorageService.saveToken(token.toString());
      final userJson = Map<String, dynamic>.from(data['user'] ?? data);
      await _syncPartnerFields(userJson);
      _user = User.fromJson(userJson);
      await Future.wait([
        StorageService.saveUserId(_user!.id),
        StorageService.saveUserJson(_user!.toJson()),
        StorageService.touchSessionActivity(),
      ]);
      _pendingPartnerAccounts = [];
      _requiresPartnerAccountSelection = false;
      _status = AuthStatus.authenticated;
      notifyListeners();
      unawaited(_registerFcmToken());
      return true;
    } on ApiException catch (e) {
      _error = e.message;
      notifyListeners();
      return false;
    } catch (e) {
      _error = e.toString();
      notifyListeners();
      return false;
    }
  }

  static bool isPosterProfileIncomplete(User? user) {
    if (user == null || AppConfig.isPartnerApp) return false;
    final digits = (user.phone ?? '').replaceAll(RegExp(r'\D'), '');
    final gender = (user.gender ?? '').trim().toLowerCase();
    return user.name.trim().length < 2 ||
        digits.length < 10 ||
        (gender != 'male' && gender != 'female' && gender != 'other') ||
        user.dob == null;
  }

  static bool isPartnerConsentMissing(User? user) {
    if (user == null || !AppConfig.isPartnerApp) return false;
    return user.dob == null || !user.locationTrackingConsent;
  }

  Future<bool> register({
    required String name,
    required String email,
    required String password,
    String? phone,
    String? dob,
    String? gender,
    String? referralCode,
    String? termsAcceptedAt,
  }) async {
    _loading = true;
    _error = null;
    notifyListeners();

    // ── Age eligibility check (18+ required under Indian law) ───────────────
    if (dob != null && dob.trim().isNotEmpty) {
      final parsedDob = DateTime.tryParse(dob.trim());
      if (parsedDob != null && !isEligibleAdultDob(parsedDob)) {
        _error = kMinAgeErrorMessage;
        _loading = false;
        notifyListeners();
        return false;
      }
    }

    // ── Pre-flight connectivity check ─────────────────────────────────────
    final connectivityResults = await Connectivity().checkConnectivity();
    final hasNetwork =
        connectivityResults.any((r) => r != ConnectivityResult.none);
    if (!hasNetwork) {
      _error =
          'No internet connection. Please enable mobile data or Wi-Fi and try again.';
      _loading = false;
      notifyListeners();
      return false;
    }

    final body = {
      'name': name.trim(),
      'email': email.trim(),
      'password': password,
      'appType': AppConfig.appType,
      if (phone != null) 'phone': phone,
      if (dob != null && dob.isNotEmpty) 'dob': dob,
      if (gender != null && gender.trim().isNotEmpty)
        'gender': gender.trim().toLowerCase(),
      if (referralCode != null && referralCode.isNotEmpty)
        'referral_code': referralCode.trim(),
      if (termsAcceptedAt != null) 'terms_accepted_at': termsAcceptedAt,
      'terms_version': kTermsVersion,
      'location_tracking_consent': true,
    };

    // ── Attempt registration (one auto-retry on transient network errors) ──
    ApiException? lastNetworkError;
    for (int attempt = 0; attempt < 2; attempt++) {
      if (attempt == 1) {
        // Brief pause before retry — lets DNS/connection recover
        await Future.delayed(const Duration(seconds: 3));
        debugPrint('[AUTH] register: retrying after transient network error…');
      }
      try {
        final data =
            await ApiService.post('/auth/register', body: body);

        final token = data['token'] ?? data['access_token'];
        if (token != null) {
          final parsedUser = User.fromJson(data['user'] ?? data);
          if (parsedUser.isConfirmedUnderage) {
            await StorageService.clearSession();
            _user = null;
            _error = kMinAgeErrorMessage;
            _status = AuthStatus.unauthenticated;
            _loading = false;
            notifyListeners();
            return false;
          }
          await PartnerApiService.clearLocalPartnerState();
          await StorageService.saveToken(token);
          if (gender != null && gender.trim().isNotEmpty) {
            await StorageService.saveGender(gender.trim().toLowerCase());
            _user = parsedUser.gender == null || parsedUser.gender!.isEmpty
                ? parsedUser.copyWith(gender: gender.trim().toLowerCase())
                : parsedUser;
          } else {
            _user = parsedUser;
          }
          await StorageService.saveUserId(_user!.id);
          await StorageService.saveUserJson(_user!.toJson());
          await StorageService.touchSessionActivity();
          _status = AuthStatus.authenticated;
          if (AppConfig.isPartnerApp) {
            await StorageService.setBool(
                'partner_consent_accepted_${_user!.id}', true);
          }
          _googleAgeConsentRequired = isPartnerConsentMissing(_user) ||
              (!AppConfig.isPartnerApp && isPosterProfileIncomplete(_user));
          await StorageService.setBool(
              'poster_profile_gate_pending', _googleAgeConsentRequired);
          _pendingSuccessScreen = true;
          unawaited(_registerFcmToken());
        }

        _loading = false;
        notifyListeners();
        return true;
      } on ApiException catch (e) {
        if (e.statusCode != null) {
          // Server responded with an error — don't retry, surface immediately
          _error = e.message;
          _loading = false;
          notifyListeners();
          return false;
        }
        // statusCode == null → network/connection error — save and maybe retry
        lastNetworkError = e;
      }
    }

    // Both attempts failed with a network error
    _error = lastNetworkError?.message ??
        'Could not connect to the server. Please try again.';
    _loading = false;
    notifyListeners();
    return false;
  }

  void clearPendingSuccessScreen() {
    _pendingSuccessScreen = false;
    notifyListeners();
  }

  Future<void> logout() async {
    final hadToken = StorageService.getToken();
    _user = null;
    _localAvatarUri = null;
    _pendingSuccessScreen = false;
    _googleAgeConsentRequired = false;
    _googleAuthPending = false;
    _pendingPartnerAccounts = [];
    _requiresPartnerAccountSelection = false;
    _status = AuthStatus.unauthenticated;
    notifyListeners();

    // Notify backend WHILE the JWT token is still attached so server revokes push_subscriptions!
    if (hadToken != null && hadToken.isNotEmpty) {
      try {
        await ApiService.post('/auth/logout',
            body: {'appType': AppConfig.appType}).timeout(const Duration(seconds: 4));
      } catch (_) {}
    }

    await PartnerApiService.clearLocalPartnerState();
    await StorageService.clearSession();
    await StorageService.setString('user_avatar_local', '');
    try {
      await _googleSignIn.signOut();
    } catch (_) {}
    unawaited(() async {
      try {
        await NotificationService.clearFcmToken();
      } catch (_) {}
    }());
  }

  /// Cleans up unapproved/rejected Partner onboarding data on backend, clears
  /// session tokens, and resets auth state so the user returns cleanly to Login.
  Future<void> resubmitPartnerAndReturnToLogin() async {
    try {
      await PartnerApiService.resubmitResetUnapprovedAccount();
    } catch (_) {}
    await logout();
  }

  /// Permanently delete the user's account and all data.
  Future<Map<String, dynamic>> deleteAccount({
    String? password,
    String? confirmText,
    bool verifyWithGoogle = false,
  }) async {
    try {
      final body = <String, dynamic>{};
      if (password != null && password.isNotEmpty) body['password'] = password;
      if (confirmText != null && confirmText.isNotEmpty) {
        body['confirmText'] = confirmText;
      }
      if (verifyWithGoogle) {
        try {
          var account = _googleSignIn.currentUser;
          account ??= await _googleSignIn.signInSilently();
          account ??= await _googleSignIn.signIn();
          final gAuth = await account?.authentication;
          final idTok = gAuth?.idToken;
          if (idTok == null || idTok.isEmpty) {
            return {
              'success': false,
              'message': 'Google verification cancelled.',
            };
          }
          body['googleCredential'] = idTok;
        } catch (_) {
          return {
            'success': false,
            'message': 'Could not verify with Google. Please try again.',
          };
        }
      }
      final res = await ApiService.post('/user/delete-account', body: body);
      if (res['success'] == true) {
        try { await _googleSignIn.signOut(); } catch (_) {}
        try { await NotificationService.clearFcmToken(); } catch (_) {}
        // Preserve display preference then wipe all other local data.
        final themeMode = StorageService.getThemeMode();
        await StorageService.clear();
        await StorageService.saveThemeMode(themeMode);
        _user = null;
        _localAvatarUri = null;
        _pendingSuccessScreen = false;
        _googleAgeConsentRequired = false;
        _googleAuthPending = false;
        _status = AuthStatus.unauthenticated;
        notifyListeners();
        return {'success': true};
      }
      return {'success': false, 'message': res['message'] ?? 'Failed to delete account'};
    } catch (e) {
      return {'success': false, 'message': e.toString()};
    }
  }

  Future<void> refreshUser() async {
    try {
      final data = await ApiService.get('/auth/me');
      final userJson = Map<String, dynamic>.from(
          (data['user'] ?? data) as Map);
      // DEBUG: log KYC-related fields from API response
      debugPrint('[AUTH] /auth/me raw KYC fields: '
          'kyc_verified=${userJson["kyc_verified"]} '
          'kyc_status=${userJson["kyc_status"]} '
          'kycVerified=${userJson["kycVerified"]} '
          'kycStatus=${userJson["kycStatus"]} '
          'is_kyc_verified=${userJson["is_kyc_verified"]}');
      debugPrint('[AUTH] All keys: ${userJson.keys.toList()}');
      if (userJson['gender'] == null || userJson['gender'].toString().isEmpty) {
        final localGender = StorageService.getGender();
        if (localGender != null) userJson['gender'] = localGender;
      } else {
        await StorageService.saveGender(userJson['gender'].toString());
      }
      await _syncPartnerFields(userJson);
      _user = User.fromJson(userJson);
      if (_user!.isConfirmedUnderage) {
        await StorageService.clearSession();
        _user = null;
        _error = kMinAgeErrorMessage;
        _status = AuthStatus.unauthenticated;
        notifyListeners();
        return;
      }
      final activeMode = StorageService.getString('profile_mode');
      if (activeMode != null && activeMode.isNotEmpty) {
        _profileMode = activeMode;
      } else if (_user!.profileMode.isNotEmpty) {
        _profileMode = _user!.profileMode;
        await StorageService.setString('profile_mode', _profileMode);
      }
      // Always re-apply locally-uploaded avatar — backend ignores the avatar
      // field on PUT /user/profile so /auth/me won't return our new photo.
      if (_localAvatarUri != null && _localAvatarUri!.isNotEmpty) {
        _user = _user!.copyWithAvatar(_localAvatarUri);
      }
      await StorageService.saveUserJson(userJson); // keep cache fresh
      notifyListeners();
    } catch (e) {
      debugPrint('[AUTH] refreshUser error: $e');
    }
  }

  Future<void> _syncPartnerFields(Map<String, dynamic> userJson) async {
    final srvCat = userJson['partnerCategory']?.toString() ??
        userJson['partner_category']?.toString();
    if (srvCat != null && srvCat.isNotEmpty) {
      await StorageService.setString('partner_setup_category', srvCat);
    } else {
      final localCat = StorageService.getString('partner_setup_category');
      if (localCat != null && localCat.isNotEmpty) {
        userJson['partnerCategory'] = localCat;
      }
    }

    final srvSub = userJson['partnerSubcategory']?.toString() ??
        userJson['partner_subcategory']?.toString();
    if (srvSub != null && srvSub.isNotEmpty) {
      await StorageService.setString('partner_setup_subcategory', srvSub);
    } else {
      final localSub = StorageService.getString('partner_setup_subcategory');
      if (localSub != null && localSub.isNotEmpty) {
        userJson['partnerSubcategory'] = localSub;
      }
    }

    final rawSrvSt = (userJson['partnerOnboardingStatus']?.toString() ??
            userJson['partner_onboarding_status']?.toString() ??
            '')
        .trim()
        .toLowerCase();
    final srvSt = rawSrvSt == 'approved'
        ? 'verified'
        : (const {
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
          }.contains(rawSrvSt)
            ? 'pending'
            : rawSrvSt);

    final vehSt = (userJson['vehicleVerificationStatus'] ??
            userJson['vehicle_verification_status'] ??
            '')
        .toString()
        .trim()
        .toLowerCase();
    final phySt = (userJson['physicalVerificationStatus'] ??
            userJson['physical_verification_status'] ??
            '')
        .toString()
        .trim()
        .toLowerCase();
    final kycSt = (userJson['kycStatus'] ?? userJson['kyc_status'] ?? '')
        .toString()
        .trim()
        .toLowerCase();
    final localCat =
        (userJson['partnerCategory'] ?? '').toString().trim().toLowerCase();

    if (srvSt == 'verified' ||
        (localCat == 'delivery' &&
            (vehSt == 'verified' || vehSt == 'approved')) ||
        ((localCat == 'home' || localCat == 'repair') &&
            (phySt == 'verified' || phySt == 'approved'))) {
      userJson['partnerOnboardingStatus'] = 'verified';
      await StorageService.setString('partner_setup_status', 'verified');
    } else if (localCat == 'store') {
      try {
        final stores = await PartnerApiService.getMyStores();
        final rejectedStore = stores.cast<Map<String, dynamic>?>().firstWhere(
              (s) =>
                  s != null &&
                  s['is_verified'] != true &&
                  (s['reject_reason'] ?? '').toString().trim().isNotEmpty,
              orElse: () => null,
            );
        if (stores.any((s) => s['is_verified'] == true)) {
          userJson['partnerOnboardingStatus'] = 'verified';
          await StorageService.setString('partner_setup_status', 'verified');
        } else if (rejectedStore != null) {
          userJson['partnerOnboardingStatus'] = 'rejected';
          userJson['partnerOnboardingNotes'] = rejectedStore['reject_reason'];
          await StorageService.setString('partner_setup_status', 'rejected');
        } else if (stores.isNotEmpty) {
          final hasKyc = kycSt == 'pending' ||
              kycSt == 'verified' ||
              kycSt == 'approved';
          if (hasKyc) {
            userJson['partnerOnboardingStatus'] = 'pending';
            await StorageService.setString('partner_setup_status', 'pending');
          } else {
            userJson['partnerOnboardingStatus'] = 'none';
            await StorageService.setString('partner_setup_status', 'none');
          }
        } else if (srvSt.isNotEmpty && srvSt != 'none') {
          userJson['partnerOnboardingStatus'] = srvSt;
          await StorageService.setString('partner_setup_status', srvSt);
        }
      } catch (_) {
        if (srvSt.isNotEmpty && srvSt != 'none') {
          userJson['partnerOnboardingStatus'] = srvSt;
          await StorageService.setString('partner_setup_status', srvSt);
        } else {
          final localSt = StorageService.getString('partner_setup_status');
          if (localSt != null && localSt.isNotEmpty && localSt != 'verified') {
            userJson['partnerOnboardingStatus'] = localSt;
          }
        }
      }
    } else if (srvSt == 'rejected' ||
        kycSt == 'rejected' ||
        vehSt == 'rejected' ||
        phySt == 'rejected') {
      userJson['partnerOnboardingStatus'] = 'rejected';
      await StorageService.setString('partner_setup_status', 'rejected');
    } else if (srvSt == 'pending' ||
        (localCat == 'delivery' &&
            vehSt == 'pending' &&
            (kycSt == 'pending' || kycSt == 'verified' || kycSt == 'approved')) ||
        ((localCat == 'home' || localCat == 'repair') && phySt == 'pending')) {
      userJson['partnerOnboardingStatus'] = 'pending';
      await StorageService.setString('partner_setup_status', 'pending');
    } else {
      final localSt = StorageService.getString('partner_setup_status');
      // Never allow local cache alone to grant 'verified' status
      if (localSt != null && localSt.isNotEmpty && localSt != 'verified') {
        userJson['partnerOnboardingStatus'] = localSt;
      }
    }
    if ((userJson['partnerOnboardingSubmittedAt'] ??
                userJson['partner_onboarding_submitted_at']) ==
            null &&
        (userJson['partnerOnboardingStatus'] ?? '')
                .toString()
                .toLowerCase() ==
            'pending') {
      final localSubAt = StorageService.getString('partner_setup_submitted_at');
      if (localSubAt != null && localSubAt.isNotEmpty) {
        userJson['partnerOnboardingSubmittedAt'] = localSubAt;
      }
    }
  }

  Future<bool> updateProfile({
    String? name,
    String? bio,
    String? gender,
    String? avatarDataUri,
    List<String>? skills,
    String? phone,
    String? email,
  }) async {
    _loading = true;
    notifyListeners();

    try {
      final body = <String, dynamic>{};
      if (name != null && name.trim().isNotEmpty) body['name'] = name.trim();
      if (bio != null) body['bio'] = bio.trim();
      if (gender != null) body['gender'] = gender;
      if (skills != null) body['skills'] = skills;
      if (phone != null && phone.trim().isNotEmpty) body['phone'] = phone.trim();
      if (email != null && email.trim().isNotEmpty) body['email'] = email.trim();
      if (avatarDataUri != null && avatarDataUri.isNotEmpty) {
        body['profile_photo'] = avatarDataUri;
      }

      await ApiService.put('/user/profile', body: body);
      // Persist gender locally immediately so the home emoji updates even
      // before the backend returns the field in /auth/me response.
      if (gender != null) await StorageService.saveGender(gender);

      // Store avatar locally and apply immediately.
      // Backend ignores the avatar field on PUT /user/profile, so we keep
      // it in-memory (_localAvatarUri) and re-apply after every server fetch.
      if (avatarDataUri != null && avatarDataUri.isNotEmpty) {
        _localAvatarUri = avatarDataUri;
        await StorageService.setString('user_avatar_local', avatarDataUri);
        if (_user != null) {
          _user = _user!.copyWithAvatar(avatarDataUri);
          notifyListeners(); // Immediate visual feedback — no waiting for server
        }
      }

      await refreshUser();
      _loading = false;
      notifyListeners();
      return true;
    } on ApiException catch (e) {
      _error = e.message;
      _loading = false;
      notifyListeners();
      return false;
    }
  }

  Future<void> setProfileMode(String mode) async {
    if (mode != 'poster' && mode != 'helper') return;
    _profileMode = mode;
    await StorageService.setString('profile_mode', mode);
    if (_user != null) {
      _user = _user!.copyWith(profileMode: mode);
      await StorageService.saveUserJson(_user!.toJson());
    }
    notifyListeners();
    // Re-register FCM device token with new profile_mode so backend filters match alerts
    unawaited(_registerFcmToken());
    try {
      await ApiService.put('/user/profile', body: {'profile_mode': mode});
    } catch (_) {}
  }

  /// Register a device FCM token with the backend for push notifications.
  Future<void> updateFcmToken(String token) async {
    try {
      final res = await ApiService.post('/user/device-token', body: {
        'token': token,
        'platform': 'android',
        'appType': AppConfig.appType,
        'profile_mode': AppConfig.appType,
      });
      debugPrint('[FCM] device-token saved: $res');
    } catch (e) {
      debugPrint('[FCM] updateFcmToken error: $e');
    }
  }

  /// Send current GPS coordinates to the backend.
  /// The backend uses this to push matched-task notifications within 10 km.
  Future<void> updateUserLocation(double lat, double lng) async {
    try {
      await ApiService.post('/user/location', body: {
        'lat': lat,
        'lng': lng,
      });
      debugPrint('[AUTH] Location sent to backend: $lat, $lng');
    } catch (_) {} // non-critical, fail silently
  }

  /// Message returned by the backend after a KYC submit (e.g. "auto-verified" vs "pending").
  String? get kycSubmitMessage => _kycSubmitMessage;

  /// Submit KYC with Aadhaar (front + back) or PAN (front only).
  /// Images are sent as multipart/form-data (binary bytes, ~25% smaller than
  /// base64 JSON) so the request stays well under proxy size limits.
  /// The backend converts the files to base64 data URIs before storing in the
  /// DB, ensuring the admin panel can render them inline without 414 errors.
  Future<bool> submitKyc({
    required String docType,
    required String docNumber,
    required String frontImagePath,
    String? backImagePath, // required for aadhaar, null for pan
    String? panNumber,
    String? panFrontImagePath,
  }) async {
    _loading = true;
    _error = null;
    _kycSubmitMessage = null;
    notifyListeners();
    try {
      // Normalise document number (uppercase, no spaces)
      final normNumber = docNumber.trim().toUpperCase().replaceAll(' ', '');

      final fields = <String, String>{
        'documentType': docType,
        'documentNumber': normNumber,
        if (panNumber != null && panNumber.trim().isNotEmpty)
          'panNumber': panNumber.trim().toUpperCase().replaceAll(' ', ''),
        'acknowledged': 'true',
      };

      final filePaths = <String, String>{
        'documentImageFront': frontImagePath,
        if (backImagePath != null) 'documentImageBack': backImagePath,
        if (panFrontImagePath != null) 'panImageFront': panFrontImagePath,
      };

      // Send binary files via multipart — backend converts to base64 data URI
      // and stores in DB so the admin panel can display images as inline <img>.
      final response = await ApiService.postMultipart(
        '/user/kyc/submit',
        fields: fields,
        filePaths: filePaths,
        timeout: const Duration(seconds: 120),
      );
      _kycSubmitMessage = response['message'] as String?;
      await refreshUser();
      _loading = false;
      notifyListeners();
      return true;
    } on ApiException catch (e) {
      _error = e.message;
      _loading = false;
      notifyListeners();
      return false;
    } catch (e) {
      _error = 'Failed to submit KYC. Please try again.';
      _loading = false;
      notifyListeners();
      return false;
    }
  }

  /// Simple Google sign-up/login: opens the account picker and creates or
  /// logs in the account on the backend in one step.
  /// Submit physical onboarding & verification request to Admin for sensitive skills.
  Future<bool> submitPhysicalOnboardingRequest({
    required String name,
    required String address,
    required String primaryPhone,
    required String alternativePhone,
    required List<String> skills,
    String? govtIdType,
    String? govtIdNumber,
    String? preferredSlot,
    String? notes,
  }) async {
    _loading = true;
    _error = null;
    notifyListeners();
    try {
      final response = await ApiService.post(
        '/helper/physical-verification/request',
        body: {
          'name': name.trim(),
          'address': address.trim(),
          'primaryPhone': primaryPhone.trim(),
          'alternativePhone': alternativePhone.trim(),
          'skills': skills,
          'govtIdType': (govtIdType != null && govtIdType.trim().isNotEmpty)
              ? govtIdType.trim()
              : 'In-person Verification',
          'govtIdNumber': (govtIdNumber != null && govtIdNumber.trim().isNotEmpty)
              ? govtIdNumber.trim()
              : 'To be verified in-person',
          'preferredSlot': (preferredSlot != null && preferredSlot.trim().isNotEmpty)
              ? preferredSlot.trim()
              : 'Flexible / In-person',
          if (notes != null && notes.trim().isNotEmpty) 'notes': notes.trim(),
        },
      );
      if (response != null && response['success'] == true) {
        if (_user != null) {
          _user = _user!.copyWith(physicalVerificationStatus: 'pending');
        }
        try {
          await refreshUser();
        } catch (_) {}
        _loading = false;
        notifyListeners();
        return true;
      } else {
        _error = response?['message']?.toString() ?? 'Failed to submit physical onboarding request.';
        _loading = false;
        notifyListeners();
        return false;
      }
    } on ApiException catch (e) {
      _error = e.message;
      _loading = false;
      notifyListeners();
      return false;
    } catch (e) {
      _error = 'Failed to submit request. Please try again.';
      _loading = false;
      notifyListeners();
      return false;
    }
  }

  /// Admin: Approve physical onboarding request (automatically activates skills on helper profile)
  Future<bool> adminApprovePhysicalVerification(int requestId) async {
    try {
      final response = await ApiService.post('/admin/physical-verification/$requestId/approve');
      return response != null && response['success'] == true;
    } catch (_) {
      return false;
    }
  }

  /// Admin: Reject physical onboarding request
  Future<bool> adminRejectPhysicalVerification(int requestId, {String? reason}) async {
    try {
      final response = await ApiService.post(
        '/admin/physical-verification/$requestId/reject',
        body: {
          if (reason != null && reason.trim().isNotEmpty) 'reason': reason.trim(),
        },
      );
      return response != null && response['success'] == true;
    } catch (_) {
      return false;
    }
  }

  /// Submit vehicle verification request (DL & RC) for vehicle-dependent skills
  Future<bool> submitVehicleVerificationRequest({
    required String name,
    required String address,
    required String primaryPhone,
    String? alternativePhone,
    required List<String> skills,
    required String dlNumber,
    required String dlImagePath,
    required String rcNumber,
    required String rcImagePath,
    String? vehicleType,
    String? notes,
  }) async {
    _loading = true;
    _error = null;
    notifyListeners();
    try {
      final fields = <String, String>{
        'name': name.trim(),
        'address': address.trim(),
        'primaryPhone': primaryPhone.trim(),
        if (alternativePhone != null && alternativePhone.trim().isNotEmpty)
          'alternativePhone': alternativePhone.trim(),
        'skills': skills.join(','),
        'dlNumber': dlNumber.trim().toUpperCase(),
        'rcNumber': rcNumber.trim().toUpperCase(),
        if (vehicleType != null && vehicleType.trim().isNotEmpty) 'vehicleType': vehicleType.trim(),
        if (notes != null && notes.trim().isNotEmpty) 'notes': notes.trim(),
      };

      final filePaths = <String, String>{
        'dlImage': dlImagePath,
        'rcImage': rcImagePath,
      };

      final response = await ApiService.postMultipart(
        '/helper/vehicle-verification/request',
        fields: fields,
        filePaths: filePaths,
        timeout: const Duration(seconds: 120),
      );

      if (response != null && response['success'] == true) {
        if (_user != null) {
          _user = _user!.copyWith(vehicleVerificationStatus: 'pending');
        }
        try {
          await refreshUser();
        } catch (_) {}
        _loading = false;
        notifyListeners();
        return true;
      } else {
        _error = response?['message'] ?? 'Failed to submit vehicle verification request';
        _loading = false;
        notifyListeners();
        return false;
      }
    } on ApiException catch (e) {
      _error = e.message;
      _loading = false;
      notifyListeners();
      return false;
    } catch (e) {
      _error = 'Error submitting vehicle verification: $e';
      _loading = false;
      notifyListeners();
      return false;
    }
  }

  /// Admin: Approve helper vehicle verification request
  Future<bool> adminApproveVehicleVerification(int requestId) async {
    try {
      final response = await ApiService.post(
        '/admin/vehicle-verification/$requestId/approve',
        body: {'requestId': requestId},
      );
      return response != null && response['success'] == true;
    } catch (_) {
      return false;
    }
  }

  /// Admin: Reject helper vehicle verification request
  Future<bool> adminRejectVehicleVerification(int requestId, {String? reason}) async {
    try {
      final response = await ApiService.post(
        '/admin/vehicle-verification/$requestId/reject',
        body: {
          'requestId': requestId,
          if (reason != null && reason.trim().isNotEmpty) 'reason': reason.trim(),
        },
      );
      return response != null && response['success'] == true;
    } catch (_) {
      return false;
    }
  }

  Future<bool> loginWithGoogle({
    String? referralCode,
    DateTime? dob,
    String? phone,
    String? nameOverride,
    String? termsAcceptedAt,
  }) async {
    _loading = true;
    _error = null;
    _googleAgeConsentRequired = false;
    notifyListeners();

    if (dob != null && !isEligibleAdultDob(dob)) {
      _error = kMinAgeErrorMessage;
      _loading = false;
      notifyListeners();
      return false;
    }

    final connectivityResults = await Connectivity().checkConnectivity();
    if (!connectivityResults.any((r) => r != ConnectivityResult.none)) {
      _error =
          'No internet connection. Please enable mobile data or Wi-Fi and try again.';
      _loading = false;
      notifyListeners();
      return false;
    }

    try {
      GoogleSignInAccount? account;
      try {
        account = await _googleSignIn.signIn();
      } on PlatformException catch (e) {
        if (e.code == 'network_error') {
          debugPrint('[Google] signIn network_error, clearing cache & retrying once…');
          try {
            await _googleSignIn.signOut();
          } catch (_) {}
          await Future.delayed(const Duration(milliseconds: 500));
          account = await _googleSignIn.signIn();
        } else {
          rethrow;
        }
      }
      if (account == null) {
        _loading = false;
        notifyListeners();
        return false;
      }

      String? idToken;
      try {
        final googleAuth = await account.authentication;
        idToken = googleAuth.idToken;
      } catch (e) {
        debugPrint('[Google] account.authentication error: $e');
        _error = 'Google authentication failed. Please try again.';
        _loading = false;
        notifyListeners();
        return false;
      }

      if (idToken == null) {
        _error = 'Could not get ID token from Google. Please try again.';
        _loading = false;
        notifyListeners();
        return false;
      }

      // ID token ready — show bridge screen now so the animation plays while the API runs.
      _googleAuthPending = true;
      notifyListeners();

      final data = await ApiService.post('/auth/google', body: {
        'credential': idToken,
        'appType': AppConfig.appType,
        'email': account.email,
        'name': nameOverride?.isNotEmpty == true
            ? nameOverride
            : account.displayName,
        'avatar': account.photoUrl,
        'defer_registration': dob == null && termsAcceptedAt == null,
        if (referralCode != null && referralCode.isNotEmpty)
          'referral_code': referralCode,
        if (dob != null)
          'dob': '${dob.year}-${dob.month.toString().padLeft(2, '0')}-${dob.day.toString().padLeft(2, '0')}',
        if (phone != null && phone.isNotEmpty) 'phone': phone,
        if (termsAcceptedAt != null) 'terms_accepted_at': termsAcceptedAt,
        'terms_version': kTermsVersion,
      }, timeout: const Duration(seconds: 60));

      if (data['needsRegistration'] == true) {
        final pending = data['pendingGoogleUser'] is Map
            ? Map<String, dynamic>.from(data['pendingGoogleUser'] as Map)
            : const <String, dynamic>{};
        _pendingGoogleCredential = idToken;
        _pendingGoogleEmail =
            (pending['email'] ?? account.email).toString();
        _pendingGoogleName =
            (pending['name'] ?? account.displayName ?? '').toString();
        _pendingGoogleAvatar =
            (pending['avatar'] ?? account.photoUrl)?.toString();
        _googleAgeConsentRequired = true;
        _pendingSuccessScreen = true;
        _googleAuthPending = false;
        _loading = false;
        notifyListeners();
        return true;
      }

      final token = data['token'] ?? data['access_token'];
      if (token != null) {
        await PartnerApiService.clearLocalPartnerState();
        await StorageService.saveToken(token);
        final userJson = Map<String, dynamic>.from(data['user'] ?? data);
        await _syncPartnerFields(userJson);
        _user = User.fromJson(userJson);
        if (_user!.isConfirmedUnderage) {
          await StorageService.clearSession();
          try { await _googleSignIn.signOut(); } catch (_) {}
          _user = null;
          _status = AuthStatus.unauthenticated;
          _googleAuthPending = false;
          _googleAgeConsentRequired = false;
          _pendingSuccessScreen = false;
          _error = kMinAgeErrorMessage;
          _loading = false;
          notifyListeners();
          return false;
        }
        await StorageService.saveUserId(_user!.id);
        await StorageService.saveUserJson(_user!.toJson());
        await StorageService.touchSessionActivity();
        _applyMultiPartnerAccounts(data);
        _status = AuthStatus.authenticated;

        final isNewUser = data['isNewUser'] == true;
        final partnerConsentDone =
            StorageService.getBool('partner_consent_accepted_${_user!.id}') ==
                true;
        _googleAgeConsentRequired = isNewUser ||
            _user!.dob == null ||
            isPartnerConsentMissing(_user) ||
            (AppConfig.isPartnerApp &&
                _user!.partnerOnboardingStatus == 'none' &&
                !partnerConsentDone) ||
            (!AppConfig.isPartnerApp && isPosterProfileIncomplete(_user));
        await StorageService.setBool(
            'poster_profile_gate_pending', _googleAgeConsentRequired);
        _pendingSuccessScreen = _googleAgeConsentRequired;

        _googleAuthPending = false;
        _loading = false;
        notifyListeners();
        _registerFcmToken();
        return true;
      }

      _error = data['message'] ?? 'Google sign-in failed';
      _googleAuthPending = false;
      _loading = false;
      notifyListeners();
      return false;
    } on ApiException catch (e) {
      _error = e.message.contains('timed out')
          ? 'Google sign-in is taking too long. Please check your connection and try again.'
          : e.message;
      _googleAuthPending = false;
      _loading = false;
      notifyListeners();
      return false;
    } on PlatformException catch (e) {
      debugPrint('[Google] PlatformException: code=${e.code} message=${e.message}');
      if (e.message != null &&
          (e.message!.contains(': 10') || e.message!.contains('DEVELOPER_ERROR'))) {
        _error = 'Google sign-in is not configured for this app build. Please contact support.';
      } else if (e.code == 'network_error') {
        _error =
            'Google Sign-In could not reach Google servers. Please check your Wi-Fi / mobile data or device date & time and try again.';
      } else {
        _error = 'Google sign-in failed. Please try again.';
      }
      _googleAuthPending = false;
      _loading = false;
      notifyListeners();
      return false;
    } catch (e) {
      debugPrint('[Google] loginWithGoogle error: $e');
      _error = 'Google sign-in failed. Please try again.';
      _googleAuthPending = false;
      _loading = false;
      notifyListeners();
      return false;
    }
  }

  Future<void> cancelPendingGoogleAuth() async {
    final wasAuthenticated = _status == AuthStatus.authenticated;
    _pendingGoogleCredential = null;
    _pendingGoogleEmail = null;
    _pendingGoogleName = null;
    _pendingGoogleAvatar = null;
    _googleAgeConsentRequired = false;
    _pendingSuccessScreen = false;
    _googleAuthPending = false;
    _error = null;
    if (wasAuthenticated) {
      await logout();
      return;
    }
    notifyListeners();
    unawaited(() async {
      try {
        await StorageService.setBool('poster_profile_gate_pending', false);
      } catch (_) {}
      try {
        await _googleSignIn.signOut();
      } catch (_) {}
    }());
  }

  /// Saves mandatory profile fields (Name, Mobile, Gender on Poster) + 18+ DOB
  /// and Terms/Privacy/Location consent after account creation (or completes
  /// deferred Google account creation in DB once all consents are accepted).
  Future<bool> submitGoogleAgeAndConsent({
    required DateTime dob,
    required String termsAcceptedAt,
    String? name,
    String? phone,
    String? gender,
  }) async {
    _error = null;
    if (!isEligibleAdultDob(dob)) {
      _error = kMinAgeErrorMessage;
      notifyListeners();
      return false;
    }
    try {
      final cleanName = name?.trim();
      final cleanPhone = phone?.trim();
      final cleanGender = gender?.trim().toLowerCase();
      final dobStr =
          '${dob.year}-${dob.month.toString().padLeft(2, '0')}-${dob.day.toString().padLeft(2, '0')}';

      if (_pendingGoogleCredential != null) {
        final data = await ApiService.post('/auth/google', body: {
          'credential': _pendingGoogleCredential!,
          'appType': AppConfig.appType,
          if (_pendingGoogleEmail != null) 'email': _pendingGoogleEmail,
          'name': (cleanName != null && cleanName.isNotEmpty)
              ? cleanName
              : (_pendingGoogleName ?? ''),
          if (_pendingGoogleAvatar != null) 'avatar': _pendingGoogleAvatar,
          'dob': dobStr,
          if (cleanPhone != null && cleanPhone.isNotEmpty) 'phone': cleanPhone,
          if (cleanGender != null && cleanGender.isNotEmpty)
            'gender': cleanGender,
          'terms_accepted_at': termsAcceptedAt,
          'terms_version': kTermsVersion,
          'location_tracking_consent': true,
        }, timeout: const Duration(seconds: 60));

        final token = data['token'] ?? data['access_token'];
        if (token == null) {
          _error = data['message'] ?? 'Could not complete Google registration.';
          notifyListeners();
          return false;
        }
        await PartnerApiService.clearLocalPartnerState();
        await StorageService.saveToken(token);
        final userJson = Map<String, dynamic>.from(data['user'] ?? data);
        if (cleanGender != null && cleanGender.isNotEmpty) {
          userJson['gender'] ??= cleanGender;
          await StorageService.saveGender(cleanGender);
        }
        await _syncPartnerFields(userJson);
        _user = User.fromJson(userJson);
        await StorageService.saveUserId(_user!.id);
        await StorageService.saveUserJson(_user!.toJson());
        await StorageService.touchSessionActivity();
        await StorageService.setBool('poster_profile_gate_pending', false);
        _applyMultiPartnerAccounts(data);
        final partnerConsentDone =
            StorageService.getBool('partner_consent_accepted_${_user!.id}') ==
                true;
        _googleAgeConsentRequired = isPartnerConsentMissing(_user) ||
            (AppConfig.isPartnerApp &&
                _user!.partnerOnboardingStatus == 'none' &&
                !partnerConsentDone);
        _status = AuthStatus.authenticated;
        _pendingGoogleCredential = null;
        _pendingGoogleEmail = null;
        _pendingGoogleName = null;
        _pendingGoogleAvatar = null;
        _googleAgeConsentRequired = false;
        _pendingSuccessScreen = false;
        notifyListeners();
        _registerFcmToken();
        return true;
      }

      final body = <String, dynamic>{
        if (cleanName != null && cleanName.isNotEmpty) 'name': cleanName,
        if (cleanPhone != null && cleanPhone.isNotEmpty) 'phone': cleanPhone,
        if (cleanGender != null && cleanGender.isNotEmpty)
          'gender': cleanGender,
        'dob': dobStr,
        'terms_accepted_at': termsAcceptedAt,
        'terms_version': kTermsVersion,
        'location_tracking_consent': true,
      };

      if (cleanGender != null && cleanGender.isNotEmpty) {
        await StorageService.saveGender(cleanGender);
      }

      final data = await ApiService.put('/user/profile', body: body);
      if (data['user'] != null) {
        final merged = Map<String, dynamic>.from(data['user'] as Map);
        if ((merged['gender'] == null || merged['gender'].toString().isEmpty) &&
            cleanGender != null &&
            cleanGender.isNotEmpty) {
          merged['gender'] = cleanGender;
        }
        _user = User.fromJson(merged);
        await StorageService.saveUserJson(_user!.toJson());
      } else if (_user != null) {
        _user = User.fromJson({
          ..._user!.toJson(),
          if (cleanName != null && cleanName.isNotEmpty) 'name': cleanName,
          if (cleanPhone != null && cleanPhone.isNotEmpty) 'phone': cleanPhone,
          if (cleanGender != null && cleanGender.isNotEmpty)
            'gender': cleanGender,
          'dob': body['dob'],
          'locationTrackingConsent': true,
        });
        await StorageService.saveUserJson(_user!.toJson());
      }
      await StorageService.setBool('poster_profile_gate_pending', false);
      if (AppConfig.isPartnerApp && _user != null) {
        await StorageService.setBool(
            'partner_consent_accepted_${_user!.id}', true);
      }
      _googleAgeConsentRequired = false;
      _pendingSuccessScreen = false;
      notifyListeners();
      return true;
    } on ApiException catch (e) {
      debugPrint('[submitGoogleAgeAndConsent] ApiException: ${e.message}');
      _error = e.message;
      notifyListeners();
      return false;
    } catch (e) {
      debugPrint('[submitGoogleAgeAndConsent] error: $e');
      _error = 'Failed to save age and consent verification. Please try again.';
      notifyListeners();
      return false;
    }
  }

  void clearError() {
    _error = null;
    _kycSubmitMessage = null;
    notifyListeners();
  }

  // ── Change Password ────────────────────────────────────────────────────────
  Future<bool> changePassword({
    required String currentPassword,
    required String newPassword,
  }) async {
    _loading = true;
    _error = null;
    notifyListeners();
    try {
      await ApiService.post('/auth/change-password', body: {
        'current_password': currentPassword,
        'new_password': newPassword,
      });
      _loading = false;
      notifyListeners();
      return true;
    } on ApiException catch (e) {
      _error = e.message;
      _loading = false;
      notifyListeners();
      return false;
    }
  }

  // ── Forgot Password — Step 1: send OTP to email ──────────────────────────
  /// Returns the resetToken on success (needed for steps 2 & 3), or null on failure.
  Future<String?> forgotPasswordSendOtp(String email) async {
    _loading = true;
    _error = null;
    notifyListeners();
    try {
      final data = await ApiService.post('/auth/forgot-password', body: {'email': email.trim()});
      _loading = false;
      notifyListeners();
      final token = data['resetToken']?.toString() ??
          data['reset_token']?.toString() ??
          data['token']?.toString();
      return token; // may be null if backend omits it (some implementations)
    } on ApiException catch (e) {
      _error = e.message;
      _loading = false;
      notifyListeners();
      return null;
    }
  }

  // ── Forgot Password — Step 2: verify OTP ────────────────────────────────
  /// Verifies the OTP against the resetToken from step 1.
  Future<bool> verifyForgotPasswordOtp({
    required String resetToken,
    required String otp,
  }) async {
    _loading = true;
    _error = null;
    notifyListeners();
    try {
      await ApiService.post('/auth/verify-otp', body: {
        'resetToken': resetToken,
        'otp': otp.trim(),
      });
      _loading = false;
      notifyListeners();
      return true;
    } on ApiException catch (e) {
      _error = e.message;
      _loading = false;
      notifyListeners();
      return false;
    }
  }

  // ── Forgot Password — Step 3: reset password with token ──────────────────
  Future<bool> resetPasswordWithToken({
    required String resetToken,
    required String newPassword,
  }) async {
    _loading = true;
    _error = null;
    notifyListeners();
    try {
      await ApiService.post('/auth/reset-password', body: {
        'resetToken': resetToken,
        'newPassword': newPassword,
      });
      _loading = false;
      notifyListeners();
      return true;
    } on ApiException catch (e) {
      _error = e.message;
      _loading = false;
      notifyListeners();
      return false;
    }
  }

  // ── Email Verification — send OTP ─────────────────────────────────────────
  Future<bool> sendEmailVerificationOtp() async {
    _error = null;
    try {
      await ApiService.post('/auth/send-verification-otp',
          body: {'email': _user?.email ?? ''});
      return true;
    } on ApiException catch (e) {
      _error = e.message;
      notifyListeners();
      return false;
    }
  }

  // ── Email Verification — verify OTP ──────────────────────────────────────
  Future<bool> verifyEmailOtp(String otp) async {
    _loading = true;
    _error = null;
    notifyListeners();
    try {
      await ApiService.post('/auth/verify-email', body: {
        'email': _user?.email ?? '',
        'otp': otp.trim(),
      });
      await refreshUser();
      _loading = false;
      notifyListeners();
      return true;
    } on ApiException catch (e) {
      _error = e.message;
      _loading = false;
      notifyListeners();
      return false;
    }
  }

  /// Registers the FCM device token with the backend after login.
  Future<void> _registerFcmToken() async {
    try {
      final token = await NotificationService.getToken();
      debugPrint('[FCM] Device token: ${token?.substring(0, 20)}...');
      if (token != null) {
        await updateFcmToken(token);
        NotificationService.onTokenRefresh(updateFcmToken);
        // GPS location update: fire-and-forget, don't block FCM registration
        try {
          LocationService.getCurrentLocation().then((loc) {
            if (loc != null) updateUserLocation(loc.latitude, loc.longitude);
          });
        } catch (_) {}
      } else {
        debugPrint('[FCM] ⚠️ getToken() returned null');
      }
    } catch (e) {
      debugPrint('[FCM] _registerFcmToken error: $e');
    }
  }
}
