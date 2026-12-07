// On-device Marian (opus-mt) translator: encoder + merged decoder with KV
// cache, greedy decoding. Mirrors the validated Python prototype.
import 'dart:typed_data';

import 'package:flutter_onnxruntime/flutter_onnxruntime.dart';
import 'package:path/path.dart' as p;

import 'unigram.dart';

class MarianTranslator {
  static const int _layers = 6, _heads = 8, _headDim = 64;
  static const int _eos = 0, _pad = 65000;

  final OrtSession _enc, _dec;
  final UnigramTokenizer tok;

  MarianTranslator._(this._enc, this._dec, this.tok);

  static Future<MarianTranslator> load(String dir, {int threads = 2}) async {
    final ort = OnnxRuntime();
    final opts = OrtSessionOptions(intraOpNumThreads: threads);
    final enc = await ort.createSession(
        p.join(dir, 'encoder_model_quantized.onnx'),
        options: opts);
    final dec = await ort.createSession(
        p.join(dir, 'decoder_model_merged_quantized.onnx'),
        options: opts);
    final tok = await UnigramTokenizer.load(p.join(dir, 'tokenizer.json'));
    return MarianTranslator._(enc, dec, tok);
  }

  Future<String> translate(String text, {int maxNew = 128}) async {
    if (text.trim().isEmpty) return '';
    final ids = [...tok.encode(text), _eos];
    final toFree = <OrtValue>[];
    Future<OrtValue> mk(dynamic data, List<int> shape) async {
      final v = await OrtValue.fromList(data, shape);
      toFree.add(v);
      return v;
    }

    try {
      final inputIds = await mk(Int64List.fromList(ids), [1, ids.length]);
      final mask = await mk(
          Int64List.fromList(List.filled(ids.length, 1)), [1, ids.length]);
      final encOut =
          await _enc.run({'input_ids': inputIds, 'attention_mask': mask});
      final hidden = encOut['last_hidden_state']!;
      toFree.add(hidden);

      final empty = await mk(Float32List(0), [1, _heads, 0, _headDim]);
      final past = <String, OrtValue>{};
      for (var l = 0; l < _layers; l++) {
        for (final k in const [
          'decoder.key',
          'decoder.value',
          'encoder.key',
          'encoder.value'
        ]) {
          past['past_key_values.$l.$k'] = empty;
        }
      }

      final out = <int>[];
      var cur = _pad;
      var first = true;
      for (var step = 0; step < maxNew; step++) {
        final cache = await mk(<bool>[!first], [1]);
        final cur64 = await mk(Int64List.fromList([cur]), [1, 1]);
        final res = await _dec.run({
          'encoder_attention_mask': mask,
          'input_ids': cur64,
          'encoder_hidden_states': hidden,
          'use_cache_branch': cache,
          ...past,
        });
        final logitsV = res['logits']!;
        final logits = await logitsV.asFlattenedList();
        await logitsV.dispose();
        // argmax over the last position, never emitting <pad>.
        final vocab = logits.length ~/ logitsV.shape[1];
        final base = logits.length - vocab;
        var best = -1;
        var bestV = double.negativeInfinity;
        for (var i = 0; i < vocab; i++) {
          if (i == _pad) continue;
          final v = (logits[base + i] as num).toDouble();
          if (v > bestV) {
            bestV = v;
            best = i;
          }
        }
        cur = best;
        // Swap in the new cache; free what is no longer referenced.
        for (var l = 0; l < _layers; l++) {
          for (final k in const ['decoder.key', 'decoder.value']) {
            final old = past['past_key_values.$l.$k']!;
            past['past_key_values.$l.$k'] = res['present.$l.$k']!;
            if (!identical(old, empty)) await old.dispose();
          }
          for (final k in const ['encoder.key', 'encoder.value']) {
            final pres = res['present.$l.$k']!;
            if (first) {
              past['past_key_values.$l.$k'] = pres;
            } else {
              await pres.dispose();
            }
          }
        }
        first = false;
        if (cur == _eos) break;
        out.add(cur);
      }
      for (final v in past.values.toSet()) {
        if (!identical(v, empty)) await v.dispose();
      }
      return tok.decode(out, skip: const {_eos, _pad});
    } finally {
      for (final v in toFree) {
        try {
          await v.dispose();
        } catch (_) {}
      }
    }
  }

  Future<void> close() async {
    await _enc.close();
    await _dec.close();
  }
}
