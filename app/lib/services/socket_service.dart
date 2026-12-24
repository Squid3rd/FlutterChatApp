import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import 'api_client.dart';

/// A self-reconnecting WebSocket to the backend's /ws endpoint.
class SocketService {
  SocketService({required this.token, required this.onEvent, this.onReconnected});

  final String token;
  final void Function(Map<String, dynamic> event) onEvent;

  /// Called after a reconnect (not the first connect) so callers can resync.
  final VoidCallback? onReconnected;

  final connected = ValueNotifier<bool>(false);

  WebSocketChannel? _channel;
  StreamSubscription? _sub;
  Timer? _retry;
  int _attempt = 0;
  bool _everConnected = false;
  bool _closed = false;

  Future<void> connect() async {
    if (_closed) return;
    final uri = Uri.parse('${apiBaseUrl.replaceFirst('http', 'ws')}/ws').replace(queryParameters: {'token': token});
    try {
      final ch = WebSocketChannel.connect(uri);
      await ch.ready;
      if (_closed) {
        ch.sink.close();
        return;
      }
      _channel = ch;
      _attempt = 0;
      connected.value = true;
      if (_everConnected) onReconnected?.call();
      _everConnected = true;
      _sub = ch.stream.listen(
        (data) {
          try {
            onEvent(jsonDecode(data as String) as Map<String, dynamic>);
          } catch (e) {
            debugPrint('bad ws frame: $e');
          }
        },
        onDone: _scheduleReconnect,
        onError: (_) => _scheduleReconnect(),
        cancelOnError: true,
      );
    } catch (_) {
      _scheduleReconnect();
    }
  }

  void _scheduleReconnect() {
    if (_closed) return;
    connected.value = false;
    _sub?.cancel();
    _channel = null;
    if (_closed || (_retry?.isActive ?? false)) return;
    final delay = Duration(milliseconds: min(15000, 500 * pow(2, _attempt++).toInt()));
    _retry = Timer(delay, connect);
  }

  /// Sends a frame. Returns false when offline so the caller can fall back to REST.
  bool send(Map<String, dynamic> frame) {
    final ch = _channel;
    if (ch == null || !connected.value) return false;
    ch.sink.add(jsonEncode(frame));
    return true;
  }

  void dispose() {
    _closed = true;
    _retry?.cancel();
    _sub?.cancel();
    _channel?.sink.close();
    connected.dispose();
  }
}
