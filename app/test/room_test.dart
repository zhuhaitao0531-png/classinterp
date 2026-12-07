import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:classinterp/engine/pipeline.dart';
import 'package:classinterp/engine/translator.dart';
import 'package:classinterp/room/room_client.dart';
import 'package:classinterp/room/room_server.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('room server: page, history and live segments reach a listener', () async {
    final hist = [Segment(1, '大家好', Lang.zh)..tgt = 'Hello everyone'..isFinal = true..tgtFinal = true];
    final srv = RoomServer(history: () => hist, port: 18765, code: '4321');
    await srv.start();
    try {
      // 1) the student page is served and carries the room code
      final page = await (await HttpClient().getUrl(Uri.parse('http://127.0.0.1:18765/')))
          .close()
          .then((r) => r.transform(utf8.decoder).join());
      expect(page, contains('课堂同传 4321'));
      expect(page, contains("'/ws'"));

      // 2) the app client gets history, then live updates
      final client = RoomClient(RoomClient.parse('127.0.0.1:18765'));
      final got = <Segment>[];
      final sub = client.segments.listen(got.add);
      client.connect();
      await _until(() => got.isNotEmpty && srv.listeners == 1);
      expect(got.first.tgt, 'Hello everyone');

      final live = Segment(2, '请打开课本', Lang.zh)..tgt = 'Please open the book';
      srv.broadcast(live);
      await _until(() => got.length >= 2);
      expect(got.last.id, 2);
      expect(got.last.tgtFinal, isFalse);

      await sub.cancel();
      await client.close();
    } finally {
      await srv.stop();
    }
  });
}

Future<void> _until(bool Function() ok) async {
  final end = DateTime.now().add(const Duration(seconds: 5));
  while (!ok()) {
    if (DateTime.now().isAfter(end)) throw TimeoutException('condition not met');
    await Future.delayed(const Duration(milliseconds: 20));
  }
}
