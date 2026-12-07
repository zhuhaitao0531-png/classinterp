// Measures how soon finished text appears while audio plays in real time.
// Run with tool/test_asr.ps1 (needs the native libs) and the eval clips in
// ../eval/accent (downloaded separately, not in git).
import 'dart:io';
import 'dart:typed_data';

import 'package:classinterp/engine/asr.dart';
import 'package:classinterp/engine/asr_worker.dart';
import 'package:flutter_test/flutter_test.dart';

import 'asr_worker_test.dart' show pcmOf;

const clips = ['../eval/accent/far_3.wav', '../eval/accent/noise_en.wav'];
final enabled = Platform.environment['SHERPA_TEST'] == '1' &&
    clips.every((c) => File(c).existsSync());

void main() {
  for (final clip in clips) {
    test('finished text arrives while the speaker keeps talking: $clip', () async {
      final w = await AsrWorker.spawn(AsrWorkerConfig(
          modelDir: 'assets/models/asr-zh-en',
          refineDir: 'assets/models/sensevoice',
          farField: false,
          nativeLibDir: Platform.environment['SHERPA_LIB_DIR']));
      final sw = Stopwatch();
      final log = <String>[];
      var finals = 0;
      final sub = w.updates.listen((AsrUpdate u) {
        if (u.isFinal) {
          finals++;
          log.add('${(sw.elapsedMilliseconds / 1000).toStringAsFixed(2)}s  ${u.text}');
        }
      });
      final pcm = pcmOf(clip);
      final all = Uint8List.fromList([...pcm, ...Uint8List(16000 * 2 * 2)]);
      final speechEnd = pcm.length / 32000;
      sw.start();
      for (var o = 0; o < all.length; o += 3200) {
        w.feed(Uint8List.sublistView(all, o, (o + 3200).clamp(0, all.length)));
        await Future.delayed(const Duration(milliseconds: 100));
      }
      await Future.delayed(const Duration(milliseconds: 500));
      final rest = await w.flush();
      if (rest != null) {
        finals++;
        log.add('${(sw.elapsedMilliseconds / 1000).toStringAsFixed(2)}s  (stop) ${rest.text}');
      }
      await sub.cancel();
      await w.dispose();
      // ignore: avoid_print
      print('$clip  speech ends at ${speechEnd.toStringAsFixed(2)}s\n  ${log.join('\n  ')}');
      expect(finals, greaterThanOrEqualTo(2),
          reason: 'clauses should be committed before the speaker stops');
    }, timeout: const Timeout(Duration(minutes: 2)), skip: enabled ? false : 'set SHERPA_TEST=1');
  }
}
