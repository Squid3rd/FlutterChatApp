import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import 'api_client.dart';

/// Wait before reconnect number [attempt] (from 0): 0.5 s, doubling up to 15 s.
/// The exponent is capped because an unbounded one overflows after a few minutes offline.
Duration reconnectDelay(int attempt) => Duration(milliseconds: min(15000, 500 << min(attempt, 5)));

/// A self-reconnecting WebSocket to the backend's /ws endpoint.
class SocketService {
  SocketService({
    required this.token,
    required this.onEvent,
    required this.onConnected,
    WebSocketChannel Function(Uri uri)? open,
  }) : _open = open ?? WebSocketChannel.connect;

  final String token;
  final void Function(Map<String, dynamic> event) onEvent;

  /// Called on every connect. [missedEvents] is false only when the very first attempt succeeded;
  /// otherwise events may have been sent while there was no socket.
  final void Function({required bool missedEvents}) onConnected;

  final WebSocketChannel Function(Uri uri) _open;

  final connected = ValueNotifier<bool>(false);

  WebSocketChannel? _channel;
  StreamSubscription? _sub;
  Timer? _retry;
  int _attempt = 0;
  bool _closed = false;

  Future<void> connect() async {
    if (_closed) return;
    final uri = Uri.parse('${apiBaseUrl.replaceFirst('http', 'ws')}/ws').replace(queryParameters: {'token': token});
    try {
      final ch = _open(uri);
      await ch.ready;
      if (_closed) {
        ch.sink.close();
        return;
      }
      _channel = ch;
      final missedEvents = _attempt > 0;
      _attempt = 0;
      connected.value = true;
      onConnected(missedEvents: missedEvents);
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
    _retry = Timer(reconnectDelay(_attempt++), connect);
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
