// SentencePiece-Unigram tokenizer for Marian (opus-mt) models, read from a
// Hugging Face tokenizer.json. Viterbi segmentation over piece scores.
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

class UnigramTokenizer {
  final List<String> vocab;
  final Map<String, double> _score;
  final Map<String, int> _ids;
  final int unkId;
  final int _maxLen;
  final double _minScore;

  static const String meta = '▁';

  UnigramTokenizer._(this.vocab, this._score, this._ids, this.unkId,
      this._maxLen, this._minScore);

  static Future<UnigramTokenizer> load(String tokenizerJsonPath) async {
    final j = jsonDecode(await File(tokenizerJsonPath).readAsString())
        as Map<String, dynamic>;
    final model = j['model'] as Map<String, dynamic>;
    final raw = model['vocab'] as List<dynamic>;
    final vocab = <String>[];
    final score = <String, double>{};
    final ids = <String, int>{};
    var maxLen = 1;
    var minScore = 0.0;
    for (var i = 0; i < raw.length; i++) {
      final e = raw[i] as List<dynamic>;
      final p = e[0] as String;
      final s = (e[1] as num).toDouble();
      vocab.add(p);
      score[p] = s;
      ids.putIfAbsent(p, () => i);
      maxLen = math.max(maxLen, p.length);
      minScore = math.min(minScore, s);
    }
    return UnigramTokenizer._(vocab, score, ids,
        (model['unk_id'] as int?) ?? 1, maxLen, minScore);
  }

  /// Light normalisation: full-width ASCII -> half-width, collapse spaces.
  static String normalize(String text) {
    final b = StringBuffer();
    for (final r in text.runes) {
      if (r == 0x3000) {
        b.write(' ');
      } else if (r >= 0xFF01 && r <= 0xFF5E) {
        b.writeCharCode(r - 0xFEE0);
      } else {
        b.writeCharCode(r);
      }
    }
    return b.toString().trim().split(RegExp(r'\s+')).join(' ');
  }

  List<int> encode(String input) {
    final text = meta + normalize(input).replaceAll(' ', meta);
    // Work on UTF-16 code units; vocab pieces are matched by substring.
    final n = text.length;
    final best = List<double>.filled(n + 1, double.negativeInfinity);
    final from = List<int>.filled(n + 1, -1);
    best[0] = 0;
    for (var i = 0; i < n; i++) {
      if (best[i] == double.negativeInfinity) continue;
      var matched = false;
      final maxL = math.min(_maxLen, n - i);
      for (var l = 1; l <= maxL; l++) {
        final s = _score[text.substring(i, i + l)];
        if (s == null) continue;
        matched = true;
        final c = best[i] + s;
        if (c > best[i + l]) {
          best[i + l] = c;
          from[i + l] = i;
        }
      }
      if (!matched) {
        // Unknown char (keep surrogate pairs together).
        var l = 1;
        if (i + 1 < n &&
            (text.codeUnitAt(i) & 0xFC00) == 0xD800 &&
            (text.codeUnitAt(i + 1) & 0xFC00) == 0xDC00) {
          l = 2;
        }
        final c = best[i] + _minScore - 10;
        if (c > best[i + l]) {
          best[i + l] = c;
          from[i + l] = i;
        }
      }
    }
    final out = <int>[];
    var j = n;
    while (j > 0) {
      final i = from[j];
      out.add(_ids[text.substring(i, j)] ?? unkId);
      j = i;
    }
    return out.reversed.toList();
  }

  String decode(List<int> ids, {Set<int> skip = const {}}) {
    final b = StringBuffer();
    for (final id in ids) {
      if (skip.contains(id) || id < 0 || id >= vocab.length) continue;
      b.write(vocab[id]);
    }
    return b.toString().replaceAll(meta, ' ').trim();
  }
}
