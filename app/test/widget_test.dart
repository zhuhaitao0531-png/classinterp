import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:classinterp/engine/asr.dart';
import 'package:classinterp/engine/audio_front.dart';
import 'package:classinterp/engine/translator.dart';
import 'package:classinterp/engine/unigram.dart';
import 'package:classinterp/room/room_client.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('UnigramTokenizer matches the validated Python prototype', () {
    const zhJson = 'assets/models/mt-zh-en/tokenizer.json';
    const enJson = 'assets/models/mt-en-zh/tokenizer.json';
    final haveModels = File(zhJson).existsSync() && File(enJson).existsSync();

    test('zh source', () async {
      final t = await UnigramTokenizer.load(zhJson);
      expect(t.encode('请大家打开课本第三十五页。'),
          [1307, 5213, 10965, 41639, 9230, 2385, 2806, 9]);
      expect(t.encode('今天我们来讲一下机器学习的基本概念。'),
          [4394, 230, 29261, 2389, 16183, 2886, 4690, 3738, 9]);
    }, skip: haveModels ? false : 'models not synced');

    test('en source', () async {
      final t = await UnigramTokenizer.load(enJson);
      expect(t.encode('Any questions before we move on?'),
          [4192, 1754, 438, 107, 2530, 19, 25]);
    }, skip: haveModels ? false : 'models not synced');

    test('full-width normalisation', () {
      expect(UnigramTokenizer.normalize('ＡＢＣ１２３　 x'), 'ABC123 x');
    });
  });

  group('detectLang', () {
    test('chinese', () => expect(detectLang('今天讲机器学习'), Lang.zh));
    test('english', () => expect(detectLang('machine learning today'), Lang.en));
    test('code-switching leans on Han',
        () => expect(detectLang('这个 gradient 很重要'), Lang.zh));
  });

  group('FarFieldFrontEnd', () {
    Float32List tone(double amp, int n) => Float32List.fromList(
        List.generate(n, (i) => amp * math.sin(2 * math.pi * 440 * i / 16000)));

    test('boosts a distant (quiet) speaker towards the target level', () {
      final fe = FarFieldFrontEnd();
      // a little room noise first so the noise floor is learned
      for (var i = 0; i < 20; i++) {
        fe.process(tone(0.0005, 1600));
      }
      double out = 0;
      for (var i = 0; i < 40; i++) {
        fe.process(tone(0.01, 1600)); // ~ -43 dBFS speech
        out = fe.lastRms;
      }
      expect(fe.gainDb, greaterThan(15));
      expect(out, greaterThan(0.05));
    });

    test('does not clip loud input', () {
      final fe = FarFieldFrontEnd();
      final y = fe.process(tone(0.9, 1600));
      expect(y.every((v) => v.abs() <= 1.0), isTrue);
    });
  });

  test('RoomClient.parse accepts bare IPs', () {
    expect(RoomClient.parse('192.168.1.20').toString(), 'http://192.168.1.20:8765');
    expect(RoomClient.parse('http://10.0.0.5:9000/').port, 9000);
  });

  test('two-pass keeps the draft when the second pass drops English words', () {
    expect(StreamingAsr.pick('这是第一种第二种叫呃与 always always什么意思啊', '这是第一种。第二种叫呃与OSOS什么意思啊？'),
        '这是第一种第二种叫呃与 always always什么意思啊');
    expect(StreamingAsr.pick('the homework is due next friday so please submitted on time',
        'The homework is due next Friday, so please submit it on time.'),
        'The homework is due next Friday, so please submit it on time.');
    expect(StreamingAsr.pick('请大家打开课本第三十五页', '请大家打开课本第35页。'), '请大家打开课本第35页。');
    expect(StreamingAsr.pick('draft', ''), 'draft');
  });

}
