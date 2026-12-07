// Real-audio test of the background recognizer. Needs the synced models and
// the sherpa-onnx native library on PATH (see tool/test_asr.ps1); skipped
// otherwise.
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:classinterp/engine/asr.dart';
import 'package:classinterp/engine/asr_worker.dart';
import 'package:flutter_test/flutter_test.dart';

const modelDir = 'assets/models/asr-zh-en';
final enabled = File('$modelDir/tokens.txt').existsSync() &&
    Platform.environment['SHERPA_TEST'] == '1';

Uint8List pcmOf(String wav) {
  final b = File(wav).readAsBytesSync();
  // find the "data" chunk
  var i = 12;
  while (i + 8 < b.length) {
    final id = String.fromCharCodes(b.sublist(i, i + 4));
    final len = ByteData.sublistView(b, i + 4, i + 8).getUint32(0, Endian.little);
    if (id == 'data') return Uint8List.sublistView(b, i + 8, i + 8 + len);
    i += 8 + len;
  }
  throw StateError('no data chunk in $wav');
}

void main() {
  for (final farField in [false, true]) {
    test('worker transcribes real speech (farField=$farField), UI thread stays free',
        () async {
      final w = await AsrWorker.spawn(
          AsrWorkerConfig(modelDir: modelDir, refineDir: 'assets/models/sensevoice', farField: farField, pauseSec: 0.8,
              nativeLibDir: Platform.environment['SHERPA_LIB_DIR']));
      final finals = <String>[];
      final sub = w.updates.listen((AsrUpdate u) {
        if (u.isFinal) finals.add(u.text);
      });

      // Main-isolate responsiveness probe: a 16 ms "frame" timer.
      var maxGap = 0;
      var last = DateTime.now();
      final probe = Timer.periodic(const Duration(milliseconds: 16), (_) {
        final now = DateTime.now();
        maxGap = now.difference(last).inMilliseconds > maxGap
            ? now.difference(last).inMilliseconds
            : maxGap;
        last = now;
      });

      final sw = Stopwatch()..start();
      var audioMs = 0;
      for (final n in ['0', '1', '2', '3', 'en1', 'en3']) {
        final pcm = pcmOf('test/fixtures/$n.wav');
        final silence = Uint8List(16000 * 2 * 3 ~/ 2); // 1.5 s → endpoint
        final all = Uint8List.fromList([...pcm, ...silence]);
        audioMs += all.length ~/ 32;
        for (var o = 0; o < all.length; o += 3200) {
          // 100 ms chunks at ~real-time pace, like a microphone
          w.feed(Uint8List.sublistView(all, o, (o + 3200).clamp(0, all.length)));
          await Future.delayed(const Duration(milliseconds: 100));
        }
      }
      await Future.delayed(const Duration(milliseconds: 500));
      final rest = await w.flush();
      if (rest != null) finals.add(rest.text);
      probe.cancel();
      await sub.cancel();
      await w.dispose();

      // ignore: avoid_print
      print('farField=$farField audio=${audioMs}ms wall=${sw.elapsedMilliseconds}ms '
          'maxUiGap=${maxGap}ms\n  ${finals.join('\n  ')}');
      expect(finals.length, greaterThanOrEqualTo(6));
      expect(finals.join(' '), contains('gradient descent'));
      expect(finals.join(' '), contains('submit it on time'));
      expect(finals.join(' '), isNotEmpty);
      expect(maxGap, lessThan(120), reason: 'UI isolate was blocked');
    }, timeout: const Timeout(Duration(minutes: 3)), skip: enabled ? false : 'set SHERPA_TEST=1');
  }
}
