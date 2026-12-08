import 'package:socket_io_client/socket_io_client.dart' as io;
import 'package:flutter/foundation.dart';
import '../../services/api_service.dart';
import '../../services/storage_service.dart';

/// Creates a resilient Socket.IO client configured for Railway/Gunicorn proxies.
/// Uses polling-first transport upgrade, attaches the JWT in `auth`, and enables
/// automatic reconnection to eliminate premature disconnect churn.
io.Socket createAuthenticatedSocket({
  void Function(dynamic)? onError,
}) {
  final rawOrigin = ApiService.baseUrl.replaceFirst(RegExp(r'/api/?$'), '');
  final parsed = Uri.tryParse(rawOrigin);
  final origin = (parsed != null && !parsed.hasPort)
      ? parsed
          .replace(port: parsed.scheme == 'https' ? 443 : 80)
          .toString()
      : rawOrigin;
  final token = (StorageService.getToken() ?? '').trim();
  final builder = io.OptionBuilder()
      // Gunicorn gthread + Railway proxy delivers Engine.IO events instantly over
      // HTTPS long-polling without triggering WebSocket upgrade 200 rejections.
      .setTransports(['polling'])
      .enableReconnection()
      .setReconnectionAttempts(10)
      .setReconnectionDelay(2000)
      .setReconnectionDelayMax(10000)
      .disableAutoConnect();

  if (token.isNotEmpty) {
    builder.setAuth({'token': token});
  }

  final socket = io.io(origin, builder.build());
  socket.onConnect((_) {
    debugPrint('[Socket.IO] Connected ($origin)');
  });
  socket.onConnectError((err) {
    debugPrint('[Socket.IO] connect_error: $err');
    onError?.call(err);
  });
  return socket;
}

/// Attaches the stored JWT token to room-join payloads (`join_task`, `join_store`).
Map<String, dynamic> socketJoinPayload(Map<String, dynamic> fields) {
  final token = (StorageService.getToken() ?? '').trim();
  return {
    ...fields,
    if (token.isNotEmpty) 'token': token,
  };
}
