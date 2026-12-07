// Two-pass bilingual (zh/en code-switching) ASR on sherpa-onnx.
// Pass 1: a small streaming zipformer shows words while the speaker talks.
// Pass 2: when a sentence ends, SenseVoice re-reads that sentence's audio and
// its (much more accurate, punctuated) text replaces the live draft. SenseVoice
// handles accented English and spontaneous speech far better than pass 1.
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:sherpa_onnx/sherpa_onnx.dart' as so;

class AsrUpdate {
  final String text;
  final bool isFinal;
  const AsrUpdate(this.text, this.isFinal);
}

class StreamingAsr {
  final so.OnlineRecognizer _rec;
  final so.OfflineRecognizer? _refiner;
  so.OnlineStream _stream;
  String _lastPartial = '';
  // Audio of the current sentence (everything since the last reset).
  final List<Float32List> _buf = [];
  int _bufLen = 0;
  static bool _bindingsReady = false;

  StreamingAsr._(this._rec, this._stream, this._refiner);

  /// Load the native library from [dir] (null = platform default).
  static void initNative([String? dir]) {
    if (_bindingsReady) return;
    so.initBindings(dir);
    _bindingsReady = true;
  }

  /// [trailingSilence] seconds of pause that ends a sentence (shorter = more
  /// "simultaneous", longer = fewer split sentences).
  static StreamingAsr create(String modelDir,
      {String? refineDir,
      int threads = 2,
      double trailingSilence = 0.8,
      double maxUtterance = 12}) {
    initNative();
    final model = so.OnlineModelConfig(
      transducer: so.OnlineTransducerModelConfig(
        encoder: p.join(modelDir, 'encoder-epoch-99-avg-1.int8.onnx'),
        decoder: p.join(modelDir, 'decoder-epoch-99-avg-1.int8.onnx'),
        joiner: p.join(modelDir, 'joiner-epoch-99-avg-1.int8.onnx'),
      ),
      tokens: p.join(modelDir, 'tokens.txt'),
      modelType: 'zipformer',
      numThreads: threads,
      debug: false,
    );
    final rec = so.OnlineRecognizer(so.OnlineRecognizerConfig(
      model: model,
      ruleFsts: '',
      enableEndpoint: true,
      rule1MinTrailingSilence: 2.4,
      rule2MinTrailingSilence: trailingSilence,
      rule3MinUtteranceLength: maxUtterance,
    ));
    so.OfflineRecognizer? refiner;
    if (refineDir != null) {
      refiner = so.OfflineRecognizer(so.OfflineRecognizerConfig(
        model: so.OfflineModelConfig(
          senseVoice: so.OfflineSenseVoiceModelConfig(
            model: p.join(refineDir, 'model.int8.onnx'),
            language: 'auto',
            useInverseTextNormalization: true,
          ),
          tokens: p.join(refineDir, 'tokens.txt'),
          numThreads: threads,
          debug: false,
        ),
      ));
    }
    return StreamingAsr._(rec, rec.createStream(), refiner);
  }

  /// Feed 16 kHz float samples; returns an update when the text changed or a
  /// sentence ended, otherwise null.
  AsrUpdate? accept(Float32List samples) {
    _stream.acceptWaveform(samples: samples, sampleRate: 16000);
    if (_refiner != null) {
      _buf.add(Float32List.fromList(samples));
      _bufLen += samples.length;
    }
    while (_rec.isReady(_stream)) {
      _rec.decode(_stream);
    }
    final text = _clean(_rec.getResult(_stream).text);
    if (_rec.isEndpoint(_stream)) {
      _rec.reset(_stream);
      _lastPartial = '';
      final fin = text.isEmpty ? '' : _refine(text);
      _clearBuf();
      return fin.isEmpty ? null : AsrUpdate(fin, true);
    }
    if (text != _lastPartial) {
      _lastPartial = text;
      return text.isEmpty ? null : AsrUpdate(text, false);
    }
    return null;
  }

  /// Force-finish the current sentence (e.g. on stop).
  AsrUpdate? flush() {
    _stream.inputFinished();
    while (_rec.isReady(_stream)) {
      _rec.decode(_stream);
    }
    var text = _clean(_rec.getResult(_stream).text);
    if (text.isNotEmpty) text = _refine(text);
    _clearBuf();
    _stream.free();
    _stream = _rec.createStream();
    _lastPartial = '';
    return text.isEmpty ? null : AsrUpdate(text, true);
  }

  void _clearBuf() {
    _buf.clear();
    _bufLen = 0;
  }

  /// Second pass over the finished sentence; falls back to the draft.
  String _refine(String draft) {
    final r = _refiner;
    if (r == null || _bufLen < 1600) return draft;
    final all = Float32List(_bufLen + 4800); // + 0.3 s tail padding
    var o = 0;
    for (final b in _buf) {
      all.setAll(o, b);
      o += b.length;
    }
    final st = r.createStream();
    try {
      st.acceptWaveform(samples: all, sampleRate: 16000);
      r.decode(st);
      final t = tidy(r.getResult(st).text);
      return pick(draft, t);
    } catch (_) {
      return draft;
    } finally {
      st.free();
    }
  }

  /// Choose between the streaming draft and the SenseVoice text. SenseVoice
  /// is better almost everywhere, but in Chinese sentences with English words
  /// mixed in it sometimes drops the English ("always" -> "OSOS"); when it
  /// lost most of the Latin letters the draft heard, keep the draft.
  static String pick(String draft, String refined) {
    if (refined.isEmpty) return draft;
    int latin(String s) => RegExp(r'[A-Za-z]').allMatches(s).length;
    final d = latin(draft);
    if (d >= 4 && latin(refined) < d * 0.6) return draft;
    return refined;
  }

  /// SenseVoice text: trim, drop stray spaces between Han characters.
  static String tidy(String s) => s
      .trim()
      .replaceAllMapped(RegExp(r'([一-鿿，。？！])\s+(?=[一-鿿])'), (m) => m[1]!);

  /// The bilingual model emits upper-case English with spaces between
  /// tokens; make it readable: lower-case English, no spaces between Han.
  static String _clean(String s) {
    var t = s.trim().toLowerCase();
    t = t.replaceAllMapped(
        RegExp(r'([一-鿿])\s+(?=[一-鿿])'), (m) => m[1]!);
    if (t.isNotEmpty && RegExp(r'^[a-z]').hasMatch(t)) {
      t = t[0].toUpperCase() + t.substring(1);
    }
    t = t.replaceAll(RegExp(r'\bi\b'), 'I');
    return t;
  }

  void free() {
    _stream.free();
    _rec.free();
    _refiner?.free();
  }
}
