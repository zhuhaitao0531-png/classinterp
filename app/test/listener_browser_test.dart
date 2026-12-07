// Runs the student listener page in headless Chromium (Python Playwright).
// Skipped automatically when Playwright is not available.
import 'dart:convert';
import 'dart:io';

import 'package:classinterp/engine/pipeline.dart';
import 'package:classinterp/engine/translator.dart';
import 'package:classinterp/room/room_server.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final shot = Platform.environment['LISTENER_SHOT'] ??
      '${Directory.systemTemp.path}${Platform.pathSeparator}listener.png';

  test('listener page works in a phone browser', () async {
    final hist = [
      Segment(1, '大家好，今天我们讲机器学习。', Lang.zh)
        ..tgt = 'Hello everyone'
        ..isFinal = true
        ..tgtFinal = true,
    ];
    final srv = RoomServer(history: () => hist, port: 18766, code: '2468');
    await srv.start();
    try {
      final py = await Process.start(
          'python', ['-I', '-X', 'utf8', 'tool/listener_e2e.py', 'http://127.0.0.1:18766/', shot]);
      final out = StringBuffer();
      py.stderr.transform(utf8.decoder).listen(out.write);
      await for (final line in py.stdout.transform(utf8.decoder).transform(const LineSplitter())) {
        out.writeln(line);
        if (line == 'READY') {
          final f = Segment(2, 'Any questions before we move on?', Lang.en)
            ..tgt = '在我们继续之前，有什么问题吗？'
            ..isFinal = true
            ..tgtFinal = true;
          srv.broadcast(f);
          srv.broadcast(Segment(3, '请大家打开课本第三十', Lang.zh)..tgt = 'Please open your textbook');
          srv.broadcast(Segment(3, '请大家打开课本第三十五页。', Lang.zh)
            ..tgt = 'Please open page 35 of the book.'
            ..isFinal = true
            ..tgtFinal = true);
        }
      }
      final code = await py.exitCode;
      // ignore: avoid_print
      print(out);
      expect(code, 0, reason: out.toString());
    } finally {
      await srv.stop();
    }
  }, timeout: const Timeout(Duration(seconds: 60)));
}
