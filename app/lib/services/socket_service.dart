import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import 'api_client.dart';

const _firstWindowMs = 3000;
const _maxDelayMs = 15000;

/// Close code for "this account's tokens were revoked" (logout-all or a password change).
const closeSessionRevoked = 4001;

/// Close code the server uses for two refusals, told apart by the close reason (see [refusalFor]).
const closePolicyViolation = 1008;

/// Close reason for "this user has too many sockets open" (backend `realtime.MaxConnsPerUser`).
const closeReasonTooManyConnections = 'too many connections';

/// Close reason for "this socket kept sending through its frame budget" (backend `errFrameFlood`).
const closeReasonTooManyFrames = 'too many frames';

/// Why the server turned the socket away.
enum SocketRefusal { tooManyConnections, tooManyFrames }

/// The refusal behind a close, or null for an ordinary close. A 1008 with an unknown reason counts as
/// [SocketRefusal.tooManyConnections], the one a well-behaved client can actually hit.
SocketRefusal? refusalFor(int? closeCode, String? closeReason) {
  if (closeCode != closePolicyViolation) return null;
  if (closeReason == closeReasonTooManyFrames) return SocketRefusal.tooManyFrames;
  return SocketRefusal.tooManyConnections;
}

/// While the server refuses us, each retry starts from the longest window and waits at least this much on top,
/// so a refused client doesn't loop connect → close a few times a second.
const refusedExtraDelay = Duration(seconds: 5);

/// A socket that stays open this long means the server accepted it, so the refusal notice goes away.
const _acceptedAfter = Duration(seconds: 10);

/// Longest wait before reconnect number [attempt] (from 0): 3 s, doubling up to 15 s.
/// The first window is wide on purpose: after a server restart every client drops at the same instant.
/// The exponent is capped because an unbounded one overflows after a few minutes offline.
Duration reconnectCeiling(int attempt) => Duration(milliseconds: min(_maxDelayMs, _firstWindowMs << min(attempt, 3)));

/// Wait before reconnect number [attempt]: uniform in [0, [reconnectCeiling]] ("full jitter"), so clients that
/// dropped together come back spread out instead of all hitting the server in the same moment.
Duration reconnectDelay(int attempt, Random random) =>
    Duration(milliseconds: random.nextInt(reconnectCeiling(attempt).inMilliseconds + 1));

/// A self-reconnecting WebSocket to the backend's /ws endpoint.
class SocketService {
  SocketService({
    required this.ticket,
    required this.onEvent,
    required this.onConnected,
    required this.onRevoked,
    WebSocketChannel Function(Uri uri)? open,
    Random? random,
  }) : _open = open ?? WebSocketChannel.connect,
       _random = random ?? Random();

  /// Fetches a fresh single-use ticket; called right before every connect. Throws [ApiException] on failure.
  final Future<String> Function() ticket;
  final void Function(Map<String, dynamic> event) onEvent;

  /// Called on every connect. [missedEvents] is false only when the very first attempt succeeded;
  /// otherwise events may have been sent while there was no socket.
  final void Function({required bool missedEvents}) onConnected;

  /// Called after a close with [closeSessionRevoked]. The socket then stays down until [reconnectNow].
  final VoidCallback onRevoked;

  final WebSocketChannel Function(Uri uri) _open;
  final Random _random;

  final connected = ValueNotifier<bool>(false);

  /// Set after a [closePolicyViolation] close, until a socket stays open for a while.
  /// Other closes (including 1013 "client too slow") just reconnect, and the store resyncs.
  final refusal = ValueNotifier<SocketRefusal?>(null);

  WebSocketChannel? _channel;
  StreamSubscription? _sub;
  Timer? _retry;
  Timer? _accepted;
  int _attempt = 0;
  bool _closed = false;

  /// Bumped by [reconnectNow], so a connect still in flight knows it was replaced.
  int _generation = 0;

  Future<void> connect() async {
    if (_closed) return;
    final generation = _generation;
    bool replaced() => _closed || generation != _generation;
    try {
      final uri = Uri.parse('${apiBaseUrl.replaceFirst('http', 'ws')}/ws')
          .replace(queryParameters: {'ticket': await ticket()});
      if (replaced()) return;
      final ch = _open(uri);
      await ch.ready;
      if (replaced()) {
        ch.sink.close();
        return;
      }
      _channel = ch;
      final missedEvents = _attempt > 0;
      _attempt = 0;
      connected.value = true;
      onConnected(missedEvents: missedEvents);
      _accepted = Timer(_acceptedAfter, () => refusal.value = null);
      _sub = ch.stream.listen(
        (data) {
          try {
            onEvent(jsonDecode(data as String) as Map<String, dynamic>);
          } catch (e) {
            debugPrint('bad ws frame: $e');
          }
        },
        onDone: () => _onClosed(ch.closeCode, ch.closeReason),
        onError: (_) => _scheduleReconnect(),
        cancelOnError: true,
      );
    } on ApiException catch (e) {
      // A 401 already ended the session through ApiClient; a 429 says how long to wait.
      if (!replaced()) _scheduleReconnect(atLeast: e.retryAfter);
    } catch (_) {
      if (!replaced()) _scheduleReconnect();
    }
  }

  /// Drops the current socket, if any, and connects again at once with a fresh ticket.
  /// For after a password change, whose new token makes the server close the old socket.
  void reconnectNow() {
    if (_closed) return;
    _generation++;
    _retry?.cancel();
    _accepted?.cancel();
    _sub?.cancel();
    _channel?.sink.close();
    _channel = null;
    connected.value = false;
    _attempt = max(_attempt, 1); // events may have been missed meanwhile
    connect();
  }

  void _onClosed(int? closeCode, String? closeReason) {
    if (closeCode != closeSessionRevoked) {
      _scheduleReconnect(refused: refusalFor(closeCode, closeReason));
      return;
    }
    connected.value = false;
    _accepted?.cancel();
    _sub?.cancel();
    _channel = null;
    _attempt = max(_attempt, 1);
    onRevoked();
  }

  void _scheduleReconnect({SocketRefusal? refused, Duration? atLeast}) {
    if (_closed) return;
    connected.value = false;
    _accepted?.cancel();
    _sub?.cancel();
    _channel = null;
    if (_closed || (_retry?.isActive ?? false)) return;
    if (refused != null) {
      refusal.value = refused;
      // The connect itself succeeded and reset the attempt count; start again from the longest window.
      _attempt = max(_attempt, 3);
    }
    var delay = reconnectDelay(_attempt++, _random);
    if (refused != null) delay += refusedExtraDelay;
    if (atLeast != null && delay < atLeast) delay = atLeast;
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
    _accepted?.cancel();
    _sub?.cancel();
    _channel?.sink.close();
    connected.dispose();
    refusal.dispose();
  }
}
