// Joins a classroom room from the app (same protocol as the web page).
import 'dart:async';
import 'dart:convert';

import 'package:web_socket_channel/web_socket_channel.dart';

import '../engine/pipeline.dart';

class RoomClient {
  final Uri base; // e.g. http://192.168.1.20:8765/
  WebSocketChannel? _ch;
  final _segs = StreamController<Segment>.broadcast();
  final _state = StreamController<bool>.broadcast();
  bool _closed = false;
  Duration _retry = const Duration(milliseconds: 500);

  RoomClient(this.base);

  Stream<Segment> get segments => _segs.stream;
  Stream<bool> get connected => _state.stream;

  /// Accepts "192.168.1.20", "192.168.1.20:8765" or a full http URL.
  static Uri parse(String input) {
    var s = input.trim();
    if (!s.startsWith('http')) s = 'http://$s';
    final u = Uri.parse(s);
    return u.hasPort && u.port != 80 ? u : u.replace(port: 8765);
  }

  void connect() {
    if (_closed) return;
    final ws = base.replace(
        scheme: base.scheme == 'https' ? 'wss' : 'ws', path: '/ws');
    final ch = WebSocketChannel.connect(ws);
    _ch = ch;
    ch.ready.then((_) {
      _state.add(true);
      _retry = const Duration(milliseconds: 500);
    }).catchError((_) {});
    ch.stream.listen((data) {
      final m = jsonDecode(data as String) as Map<String, dynamic>;
      if (m['type'] == 'history') {
        for (final it in (m['items'] as List)) {
          _segs.add(Segment.fromJson(Map<String, dynamic>.from(it)));
        }
      } else if (m['type'] == 'seg') {
        _segs.add(Segment.fromJson(m));
      }
    }, onDone: _reconnect, onError: (_) => _reconnect());
  }

  void _reconnect() {
    _state.add(false);
    if (_closed) return;
    Future.delayed(_retry, connect);
    final next = _retry * 2;
    _retry = next > const Duration(seconds: 8) ? const Duration(seconds: 8) : next;
  }

  Future<void> close() async {
    _closed = true;
    await _ch?.sink.close();
    await _segs.close();
    await _state.close();
  }
}
