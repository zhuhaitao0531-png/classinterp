// Classroom broadcast: the presenter's device serves a tiny web page + a
// WebSocket on the LAN. Students scan the QR code; any phone browser
// (Android / HarmonyOS / iOS) or the app itself can listen. Seat distance
// no longer matters because audio is captured at the front of the room.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:shelf/shelf.dart';
import 'package:shelf/shelf_io.dart' as io;
import 'package:shelf_web_socket/shelf_web_socket.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import '../engine/pipeline.dart';
import 'discovery.dart';
import 'listener_page.dart';

class RoomServer {
  final int port;
  final String code;
  HttpServer? _server;
  RoomBeacon? _beacon;
  final Set<WebSocketChannel> _clients = {};
  final List<Segment> Function() history;
  int get listeners => _clients.length;
  final _count = StreamController<int>.broadcast();
  Stream<int> get listenerCount => _count.stream;

  RoomServer({required this.history, this.port = 8765, String? code})
      : code = code ?? (1000 + Random().nextInt(9000)).toString();

  Future<String> start() async {
    final ws = webSocketHandler((WebSocketChannel ch, String? _) {
      _clients.add(ch);
      _count.add(_clients.length);
      ch.sink.add(jsonEncode({
        'type': 'history',
        'code': code,
        'items': history().map((s) => s.toJson()).toList(),
      }));
      ch.stream.listen((_) {}, onDone: () {
        _clients.remove(ch);
        _count.add(_clients.length);
      }, onError: (_) {
        _clients.remove(ch);
        _count.add(_clients.length);
      });
    });

    FutureOr<Response> handler(Request r) {
      final path = r.url.path;
      if (path == 'ws') return ws(r);
      if (path == '' || path == 'index.html' || path == 'r/$code') {
        return Response.ok(listenerHtml(code),
            headers: {'content-type': 'text/html; charset=utf-8'});
      }
      if (path == 'export.txt') {
        final b = StringBuffer();
        for (final s in history()) {
          b.writeln(s.src);
          b.writeln(s.tgt);
          b.writeln();
        }
        return Response.ok(b.toString(),
            headers: {'content-type': 'text/plain; charset=utf-8'});
      }
      return Response.notFound('not found');
    }

    _server = await io.serve(handler, InternetAddress.anyIPv4, port,
        shared: true);
    try {
      _beacon = RoomBeacon(code: code, port: port, name: Platform.localHostname);
      await _beacon!.start();
    } catch (_) {} // discovery is best effort; QR / address still work
    final ip = await lanIp();
    return 'http://$ip:$port/';
  }

  void broadcast(Segment s) {
    if (_clients.isEmpty) return;
    final msg = jsonEncode({'type': 'seg', ...s.toJson()});
    for (final c in _clients.toList()) {
      try {
        c.sink.add(msg);
      } catch (_) {
        _clients.remove(c);
      }
    }
  }

  Future<void> stop() async {
    _beacon?.stop();
    _beacon = null;
    // Copy first: closing a sink fires onDone, which removes it from _clients.
    final all = _clients.toList();
    _clients.clear();
    for (final c in all) {
      await c.sink.close();
    }
    await _server?.close(force: true);
    _server = null;
  }

  /// Best-guess LAN IPv4 (prefers 192.168.x / 10.x / 172.16-31.x).
  static Future<String> lanIp() async {
    final ifs = await NetworkInterface.list(type: InternetAddressType.IPv4);
    String? fallback;
    for (final i in ifs) {
      final name = i.name.toLowerCase();
      if (name.contains('vmware') ||
          name.contains('virtual') ||
          name.contains('vethernet') ||
          name.contains('docker')) {
        continue;
      }
      for (final a in i.addresses) {
        final s = a.address;
        if (a.isLoopback) continue;
        if (s.startsWith('192.168.') ||
            s.startsWith('10.') ||
            RegExp(r'^172\.(1[6-9]|2\d|3[01])\.').hasMatch(s)) {
          return s;
        }
        fallback ??= s;
      }
    }
    return fallback ?? '127.0.0.1';
  }
}
