import 'package:classinterp/room/discovery.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('scanner hears a beacon on the same machine', () async {
    final scanner = RoomScanner();
    await scanner.start();
    final beacon = RoomBeacon(code: '4321', port: 8765, name: 'podium');
    await beacon.start();
    final rooms = await scanner.rooms
        .firstWhere((r) => r.any((x) => x.code == '4321'))
        .timeout(const Duration(seconds: 5));
    final r = rooms.firstWhere((x) => x.code == '4321');
    expect(r.port, 8765);
    expect(r.name, 'podium');
    beacon.stop();
    scanner.stop();
  });
}
