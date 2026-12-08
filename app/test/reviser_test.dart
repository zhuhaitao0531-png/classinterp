// High-accuracy reviser on real clips. Needs the native libs (tool/test_asr.ps1)
// and the Fun-ASR-Nano model in ../models/funasr-nano (not in git).
import 'dart:io';
import 'dart:typed_data';

import 'package:classinterp/engine/model_store.dart';
import 'package:classinterp/engine/reviser.dart';
import 'package:flutter_test/flutter_test.dart';

import 'asr_worker_test.dart' show pcmOf;

const nano = '../models/funasr-nano';
final enabled = Platform.environment['SHERPA_TEST'] == '1' &&
    Reviser.available(nano) &&
    File('../eval/accent/far_2.wav').existsSync();

Float32List floats(Uint8List pcm) {
  final bd = ByteData.sublistView(pcm);
  return Float32List.fromList(
      List.generate(pcm.length ~/ 2, (i) => bd.getInt16(i * 2, Endian.little) / 32768.0));
}

void main() {
  test('course terms are normalized', () {
    expect(Reviser.normalizeTerms('梯度下降，backpropagation\n孙膑、 孙膑 ;'),
        '梯度下降,backpropagation,孙膑');
  });

  test('model location next to the app', () {
    expect(ModelStore.nanoDirFor(r'C:\app\classinterp.exe', 'windows'),
        r'C:\app\models\funasr-nano');
    expect(ModelStore.nanoDirFor('/A/ClassInterp.app/Contents/MacOS/classinterp', 'macos'),
        '/A/ClassInterp.app/Contents/Resources/models/funasr-nano');
  });

  test('reviser re-reads a noisy far-field clip, course terms help', () async {
    final r = await Reviser.spawn(ReviserConfig(
        modelDir: nano,
        hotwords: Reviser.normalizeTerms('沈杜公路，渣男线'),
        nativeLibDir: Platform.environment['SHERPA_LIB_DIR']));
    final sw = Stopwatch()..start();
    final t = await r.revise(floats(pcmOf('../eval/accent/far_2.wav')));
    // ignore: avoid_print
    print('${sw.elapsedMilliseconds} ms: $t');
    await r.dispose();
    expect(t, contains('沈杜公路'));
  }, timeout: const Timeout(Duration(minutes: 3)), skip: enabled ? false : 'needs model');
}
