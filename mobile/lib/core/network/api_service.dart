import 'dart:async' show TimeoutException, unawaited;
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';
import '../config/app_config.dart';
import '../storage/storage_service.dart';
import 'doh_helper.dart';

class ApiException implements Exception {
  final String message;
  final int? statusCode;
  final String? reasonCode;
  final bool acceptedByAnother;
  final Map<String, dynamic>? responseData;
  ApiException(
    this.message, {
    this.statusCode,
    this.reasonCode,
    this.acceptedByAnother = false,
    this.responseData,
  });

  @override
  String toString() => message;
}

class ApiService {
  static const String _prodUrl =
      'https://taskearn-production-production.up.railway.app/api';
  static const String _railwayHost =
      'taskearn-production-production.up.railway.app';
  // Last-resort IP confirmed working via direct TCP+TLS test.
  // Update if Railway migrates the deployment to a new IP.
  static const String _railwayFallbackIp = '153.52.255.78';
  static InternetAddress? _cachedRailwayAddr;

  static String get baseUrl => _prodUrl;

  /// Invoked by [_handleResponse] whenever the server returns 401 while
  /// a JWT token is stored in [StorageService].  Register this once in
  /// [AuthProvider] to clear the session and redirect to login globally.
  static void Function()? onUnauthorized;

  // ─── Custom HTTP client with DoH fallback for Railway host ─────────────────
  // Only this client has a connectionFactory — Firebase, Google Sign-In, and
  // all other packages use the default system-DNS client unaffected.
  static http.Client? _client;
  static http.Client get _httpClient =>
      _client ??= IOClient(_buildDartClient());

  static void _resetHttpClient() {
    try {
      _client?.close();
    } catch (_) {}
    _client = null;
  }

  static HttpClient _buildDartClient() {
    return HttpClient()..connectionFactory = _connectionFactory;
  }

  /// DNS-aware connection factory:
  /// • Proxy connections go to the proxy host (not the target).
  /// • Railway host: system DNS (4 s) → DoH fallback via [DohHelper].
  /// • All other hosts: system DNS as normal.
  /// IMPORTANT: When connectionFactory is set, dart:io does NOT auto-wrap in
  /// TLS. We must return a SecureSocket for HTTPS so TLS is established with
  /// the original hostname for SNI + cert verification — no security compromise.
  static Future<ConnectionTask<Socket>> _connectionFactory(
      Uri url, String? proxyHost, int? proxyPort) async {
    // ── Proxy: connect to the proxy, dart:io handles the CONNECT tunnel ──────
    if (proxyHost != null) {
      final addrs = await InternetAddress.lookup(proxyHost);
      if (addrs.isEmpty) throw SocketException('Failed host lookup: $proxyHost');
      final addr = addrs.firstWhere(
        (a) => a.type == InternetAddressType.IPv4,
        orElse: () => addrs.first,
      );
      return Socket.startConnect(addr, proxyPort!);
    }

    final host = url.host;
    final port =
        url.hasPort ? url.port : (url.isScheme('https') ? 443 : 80);

    // ── Railway backend: try system DNS → DoH fallback ───────────────────────
    if (host == _railwayHost) {
      InternetAddress? addr;

      try {
        final addrs = await InternetAddress.lookup(host)
            .timeout(const Duration(seconds: 4));
        if (addrs.isNotEmpty) {
          addr = addrs.firstWhere(
            (a) => a.type == InternetAddressType.IPv4,
            orElse: () => addrs.first,
          );
        }
      } on SocketException {
        // System DNS returned an error — fall through to DoH
      } on TimeoutException {
        // System DNS timed out — fall through to DoH
      } catch (_) {}

      addr ??= await DohHelper.resolve(host);
      if (addr != null) {
        _cachedRailwayAddr = addr;
      } else if (_cachedRailwayAddr != null) {
        addr = _cachedRailwayAddr;
      }

      // Absolute last resort: hardcoded known IP.
      // TCP+TLS to this IP with SNI=hostname is confirmed working.
      if (addr == null) {
        debugPrint('[API] DNS+DoH both failed — using hardcoded IP $_railwayFallbackIp');
        addr = InternetAddress(_railwayFallbackIp,
            type: InternetAddressType.IPv4);
      }

      debugPrint('[API] Connecting to $host via ${addr.address}:$port');
      // connectionFactory bypasses dart:io's auto-TLS wrapping.
      // For HTTPS: plain TCP to the resolved/hardcoded IP, then TLS with
      // hostname as SNI via SecureSocket.secure, wrapped in ConnectionTask.
      if (url.isScheme('https')) {
        final sf = Socket.connect(addr, port)
            .timeout(const Duration(seconds: 10))
            .then((plain) => SecureSocket.secure(plain, host: host)
                .timeout(const Duration(seconds: 10)));
        return Future.value(ConnectionTask.fromSocket(sf, () {}));
      }
      return Socket.startConnect(addr, port);
    }

    // ── All other hosts: normal system DNS ──────────────────────────────────
    final addrs = await InternetAddress.lookup(host);
    if (addrs.isEmpty) throw SocketException('Failed host lookup: $host');
    final addr = addrs.firstWhere(
      (a) => a.type == InternetAddressType.IPv4,
      orElse: () => addrs.first,
    );
    if (url.isScheme('https')) {
      final sf = Socket.connect(addr, port)
          .timeout(const Duration(seconds: 10))
          .then((plain) => SecureSocket.secure(plain, host: host)
              .timeout(const Duration(seconds: 10)));
      return Future.value(ConnectionTask.fromSocket(sf, () {}));
    }
    return Socket.startConnect(addr, port);
  }

  static Map<String, String> get _headers {
    final token = StorageService.getToken();
    return {
      'Content-Type': 'application/json',
      'Accept': 'application/json',
      'X-App-Type': AppConfig.appType,
      if (token != null) 'Authorization': 'Bearer $token',
    };
  }

  // ─── NETWORK ERROR WRAPPER ────────────────────────────────────────────────
  static Future<dynamic> _safeRequest(
      Future<http.Response> Function() fn) async {
    for (int attempt = 0; attempt < 2; attempt++) {
      try {
        return _handleResponse(await fn());
      } on SocketException catch (e) {
        if (attempt == 0) {
          _resetHttpClient();
          continue;
        }
        final msg = e.message.toLowerCase();
        if (msg.contains('failed host lookup') ||
            msg.contains('network is unreachable')) {
          throw ApiException(
              'Cannot reach the server. Check your internet connection and try again.',
              statusCode: null);
        }
        throw ApiException('No internet connection. Please check your network.',
            statusCode: null);
      } on TlsException {
        if (attempt == 0) {
          _resetHttpClient();
          continue;
        }
        throw ApiException('Secure connection failed. Please try again.',
            statusCode: null);
      } on HttpException {
        if (attempt == 0) {
          _resetHttpClient();
          continue;
        }
        throw ApiException('Network error. Please try again.', statusCode: null);
      } on http.ClientException catch (e) {
        if (attempt == 0) {
          _resetHttpClient();
          continue;
        }
        final msg = e.message.toLowerCase();
        if (msg.contains('handshake') ||
            msg.contains('tls') ||
            msg.contains('certificate')) {
          throw ApiException('Secure connection failed. Please try again.',
              statusCode: null);
        }
        throw ApiException('Network error. Please try again.', statusCode: null);
      } on TimeoutException {
        throw ApiException('Request timed out. Please try again.',
            statusCode: null);
      } on ApiException {
        // Never wrap our own exceptions — let the caller see the real message/statusCode.
        rethrow;
      } catch (e) {
        // Catch-all safety net for unexpected platform errors (not ApiException).
        throw ApiException('Connection error. Please try again.',
            statusCode: null);
      }
    }
  }

  // ─── GET ────────────────────────────────────────────────────────────────────
  static Future<dynamic> get(String path,
      {Map<String, String>? queryParams}) async {
    Uri uri = Uri.parse('$baseUrl$path');
    if (queryParams != null && queryParams.isNotEmpty) {
      uri = uri.replace(queryParameters: queryParams);
    }
    return _safeRequest(
      () => _httpClient.get(uri, headers: _headers).timeout(const Duration(seconds: 30)),
    );
  }

  // ─── POST ───────────────────────────────────────────────────────────────────
  static Future<dynamic> post(String path,
      {Map<String, dynamic>? body,
      Duration timeout = const Duration(seconds: 30)}) async {
    return _safeRequest(
      () => _httpClient
          .post(
            Uri.parse('$baseUrl$path'),
            headers: _headers,
            body: body != null ? jsonEncode(body) : null,
          )
          .timeout(timeout),
    );
  }

  // ─── PUT ────────────────────────────────────────────────────────────────────
  static Future<dynamic> put(String path, {Map<String, dynamic>? body}) async {
    return _safeRequest(
      () => _httpClient
          .put(
            Uri.parse('$baseUrl$path'),
            headers: _headers,
            body: body != null ? jsonEncode(body) : null,
          )
          .timeout(const Duration(seconds: 30)),
    );
  }

  // ─── PATCH ──────────────────────────────────────────────────────────────────
  static Future<dynamic> patch(String path, {Map<String, dynamic>? body}) async {
    return _safeRequest(
      () => _httpClient
          .patch(
            Uri.parse('$baseUrl$path'),
            headers: _headers,
            body: body != null ? jsonEncode(body) : null,
          )
          .timeout(const Duration(seconds: 30)),
    );
  }

  // ─── DELETE ─────────────────────────────────────────────────────────────────
  static Future<dynamic> delete(String path) async {
    return _safeRequest(
      () => _httpClient
          .delete(Uri.parse('$baseUrl$path'), headers: _headers)
          .timeout(const Duration(seconds: 30)),
    );
  }

  // ─── MULTIPART (single file upload) ────────────────────────────────────────
  static Future<dynamic> uploadFile(
    String path,
    String filePath,
    String fieldName, {
    Map<String, String>? fields,
  }) async {
    final token = StorageService.getToken();
    final request = http.MultipartRequest('POST', Uri.parse('$baseUrl$path'));

    if (token != null) {
      request.headers['Authorization'] = 'Bearer $token';
    }

    request.files.add(await http.MultipartFile.fromPath(fieldName, filePath));
    if (fields != null) request.fields.addAll(fields);

    try {
      final streamed = await _httpClient.send(request).timeout(const Duration(seconds: 60));
      final response = await http.Response.fromStream(streamed);
      return _handleResponse(response);
    } on SocketException {
      throw ApiException('No internet connection. Please check your network.', statusCode: null);
    } on TlsException {
      throw ApiException('Secure connection failed. Please try again.', statusCode: null);
    } on HttpException catch (e) {
      debugPrint('[API] uploadFile HttpException: $e');
      throw ApiException('Network error. Please try again.', statusCode: null);
    } on http.ClientException {
      throw ApiException('Network error. Please try again.', statusCode: null);
    } on TimeoutException {
      throw ApiException('Request timed out. Please try again.', statusCode: null);
    } catch (e) {
      debugPrint('[API] uploadFile unexpected error: ${e.runtimeType}: $e');
      throw ApiException('Connection error. Please try again.', statusCode: null);
    }
  }

  // ─── MULTIPART (multiple files + text fields) ────────────────────────────────
  /// Sends a multipart/form-data POST with any number of file attachments and
  /// plain-text fields.  Use this instead of [post] when uploading files so
  /// the server receives actual file bytes (not base64 strings in JSON) and
  /// can forward them to cloud storage, returning a URL rather than raw data.
  static Future<dynamic> postMultipart(
    String path, {
    Map<String, String>? fields,
    Map<String, String>? filePaths, // fieldName -> absolute file path
    Duration timeout = const Duration(seconds: 120),
  }) async {
    final token = StorageService.getToken();

    for (int attempt = 0; attempt < 2; attempt++) {
      final request = http.MultipartRequest('POST', Uri.parse('$baseUrl$path'));

      if (token != null) {
        request.headers['Authorization'] = 'Bearer $token';
      }
      request.headers['Accept'] = 'application/json';

      if (fields != null) request.fields.addAll(fields);

      if (filePaths != null) {
        for (final entry in filePaths.entries) {
          request.files
              .add(await http.MultipartFile.fromPath(entry.key, entry.value));
        }
      }

      final mpClient = IOClient(_buildDartClient());
      try {
        final streamed = await mpClient.send(request).timeout(timeout);
        final response = await http.Response.fromStream(streamed);
        return _handleResponse(response);
      } on SocketException catch (e) {
        debugPrint('[API] postMultipart SocketException (attempt $attempt): $e');
        if (attempt == 0) {
          _cachedRailwayAddr = null;
          _resetHttpClient();
          continue;
        }
        throw ApiException(
            'No internet connection. Please check your network.',
            statusCode: null);
      } on TlsException catch (e) {
        debugPrint('[API] postMultipart TlsException (attempt $attempt): $e');
        if (attempt == 0) {
          _resetHttpClient();
          continue;
        }
        throw ApiException('Secure connection failed. Please try again.',
            statusCode: null);
      } on HttpException catch (e) {
        debugPrint('[API] postMultipart HttpException (attempt $attempt): $e');
        if (attempt == 0) {
          _resetHttpClient();
          continue;
        }
        throw ApiException('Network error. Please try again.',
            statusCode: null);
      } on http.ClientException catch (e) {
        debugPrint('[API] postMultipart ClientException (attempt $attempt): $e');
        if (attempt == 0) {
          _resetHttpClient();
          continue;
        }
        throw ApiException('Network error. Please try again.', statusCode: null);
      } on TimeoutException {
        throw ApiException('Request timed out. Please try again.',
            statusCode: null);
      } on ApiException {
        rethrow;
      } catch (e) {
        debugPrint('[API] postMultipart error (attempt $attempt): ${e.runtimeType}: $e');
        if (attempt == 0) {
          _resetHttpClient();
          continue;
        }
        throw ApiException('Connection error. Please try again.',
            statusCode: null);
      } finally {
        try {
          mpClient.close();
        } catch (_) {}
      }
    }
  }

  // ─── RESPONSE HANDLER ───────────────────────────────────────────────────────
  static dynamic _handleResponse(http.Response response) {
    final body = utf8.decode(response.bodyBytes);
    dynamic data;
    final hasStoredToken = StorageService.getToken() != null;

    try {
      data = jsonDecode(body);
    } catch (_) {
      data = {'message': body};
    }

    if (response.statusCode >= 200 && response.statusCode < 300) {
      if (hasStoredToken) {
        unawaited(StorageService.touchSessionActivity());
      }
      return data;
    }

    final message = data is Map
        ? (data['error'] ?? data['message'] ?? 'Request failed')
        : 'Request failed';

    if (response.statusCode != 404) {
      debugPrint('[API] ERROR ${response.statusCode} ${response.request?.url}: $message');
    }

    // When the server rejects an authenticated session token, signal AuthProvider.
    // Skip paths where 401 means wrong password / already-signed-out action.
    final reqPath = response.request?.url.path ?? '';
    final isActionPassword401 = reqPath.endsWith('/user/delete-account') ||
        reqPath.endsWith('/user/change-password') ||
        reqPath.endsWith('/auth/logout') ||
        reqPath.endsWith('/auth/login') ||
        reqPath.endsWith('/auth/register') ||
        reqPath.endsWith('/auth/google');
    if (response.statusCode == 401 && hasStoredToken && !isActionPassword401) {
      onUnauthorized?.call();
    }

    final dataMap = data is Map ? Map<String, dynamic>.from(data) : null;
    throw ApiException(
      message.toString(),
      statusCode: response.statusCode,
      reasonCode: dataMap?['reasonCode']?.toString(),
      acceptedByAnother: dataMap?['acceptedByAnother'] == true,
      responseData: dataMap,
    );
  }
}
