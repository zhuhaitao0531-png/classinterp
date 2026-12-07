// LAN auto-discovery: the host announces its room over UDP broadcast once a
// second; student apps listen and join without scanning or typing anything.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

const discoveryPort = 8766;

class FoundRoom {
  final String ip;
  final int port;
  final String code;
  final String name;
  DateTime seen;
  FoundRoom(this.ip, this.port, this.code, this.name, this.seen);
  String get address => '$ip:$port';
}

/// Host side: broadcast {ci, code, port, name} every second.
class RoomBeacon {
  final String code;
  final int port;
  final String name;
  RawDatagramSocket? _sock;
  Timer? _timer;
  RoomBeacon({required this.code, required this.port, required this.name});

  Future<void> start() async {
    _sock = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0)
      ..broadcastEnabled = true;
    final msg = utf8.encode(jsonEncode({'ci': 1, 'code': code, 'port': port, 'name': name}));
    Future<void> send() async {
      final targets = {InternetAddress('255.255.255.255')};
      // Directed /24 broadcasts too: some routers drop the limited broadcast.
      try {
        for (final i in await NetworkInterface.list(type: InternetAddressType.IPv4)) {
          for (final a in i.addresses) {
            if (a.isLoopback) continue;
            final p = a.address.split('.');
            targets.add(InternetAddress('${p[0]}.${p[1]}.${p[2]}.255'));
          }
        }
      } catch (_) {}
      for (final t in targets) {
        try {
          _sock?.send(msg, t, discoveryPort);
        } catch (_) {}
      }
    }

    await send();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) => send());
  }

  void stop() {
    _timer?.cancel();
    _sock?.close();
    _sock = null;
  }
}

/// Student side: collect rooms heard in the last few seconds.
class RoomScanner {
  RawDatagramSocket? _sock;
  Timer? _prune;
  final Map<String, FoundRoom> _rooms = {};
  final _out = StreamController<List<FoundRoom>>.broadcast();
  Stream<List<FoundRoom>> get rooms => _out.stream;
  List<FoundRoom> get current => _rooms.values.toList();

  Future<void> start() async {
    _sock = await RawDatagramSocket.bind(InternetAddress.anyIPv4, discoveryPort,
        reuseAddress: true)
      ..broadcastEnabled = true;
    _sock!.listen((ev) {
      if (ev != RawSocketEvent.read) return;
      final d = _sock?.receive();
      if (d == null) return;
      try {
        final m = jsonDecode(utf8.decode(d.data)) as Map<String, dynamic>;
        if (m['ci'] != 1) return;
        final r = FoundRoom(d.address.address, m['port'] as int, '${m['code']}',
            '${m['name'] ?? ''}', DateTime.now());
        final isNew = !_rooms.containsKey(r.address) || _rooms[r.address]!.code != r.code;
        _rooms[r.address] = r;
        if (isNew) _emit();
      } catch (_) {}
    });
    _prune = Timer.periodic(const Duration(seconds: 2), (_) {
      final now = DateTime.now();
      final before = _rooms.length;
      _rooms.removeWhere((_, r) => now.difference(r.seen) > const Duration(seconds: 5));
      if (_rooms.length != before) _emit();
    });
  }

  void _emit() => _out.add(current);

  void stop() {
    _prune?.cancel();
    _sock?.close();
    _sock = null;
    _rooms.clear();
  }
}
