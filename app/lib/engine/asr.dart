// Two-pass bilingual (zh/en code-switching) ASR on sherpa-onnx.
// Pass 1: a small streaming zipformer shows words while the speaker talks.
// Pass 2: when a sentence ends, SenseVoice re-reads that sentence's audio and
// its (much more accurate, punctuated) text replaces the live draft. SenseVoice
// handles accented English and spontaneous speech far better than pass 1.
import 'dart:math';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:sherpa_onnx/sherpa_onnx.dart' as so;

class AsrUpdate {
  final String text;
  final bool isFinal;

  /// For finished sentences (when requested): their audio, so a slower,
  /// more accurate model can re-read them later.
  final Float32List? audio;
  const AsrUpdate(this.text, this.isFinal, [this.audio]);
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

  /// Attach each finished sentence's audio to its update (for the reviser).
  bool keepAudio = false;

  /// Audio of the open clause from [from] samples (after the context) on.
  Float32List? _audio([int? end]) {
    if (!keepAudio || _bufLen == 0) return null;
    final all = _joined(0);
    final s = (_ctxSec * 16000).round().clamp(0, all.length);
    final e = (end ?? all.length).clamp(s, all.length);
    return Float32List.fromList(Float32List.sublistView(all, s, e));
  }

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

  // ---- live second pass ("commit clauses while the speaker goes on") ----
  // While a sentence is still being spoken, SenseVoice re-reads its audio
  // about once a second. The accurate text replaces the live draft, and as
  // soon as a punctuation mark is followed by more speech, the clause before
  // it is finished: it is emitted as final (and translated) right away and
  // its audio is dropped. Long sentences no longer wait for a pause.
  int _sinceInterim = 0; // samples since the last live decode
  int _interimGap = 16000; // adaptive: >= 1 s and >= 2x the last decode time
  String _svText = ''; // SenseVoice text of the buffer at the last live decode
  String _zAt = ''; // the draft at that moment
  String _lastZ = ''; // draft at the last attempt (skip when nothing new)
  // After a cut, the buffer starts with this much already-committed audio,
  // kept only as acoustic context; tokens inside it are dropped.
  double _ctxSec = 0;
  // The fast recognizer keeps running across early cuts. Times are in its
  // stream's clock: where the SenseVoice buffer starts, and the last cut
  // (only its words after the cut belong to the open clause).
  double _bufStartSec = 0;
  double _zCutSec = 0;

  static const _strongPunct = {'。', '？', '！', '.', '?', '!'};
  static const _punct = {..._strongPunct, '，', ',', '；', ';'};

  /// Feed 16 kHz float samples; returns the updates this chunk produced
  /// (live text changes, finished clauses, finished sentences).
  List<AsrUpdate> accept(Float32List samples) {
    final out = <AsrUpdate>[];
    _stream.acceptWaveform(samples: samples, sampleRate: 16000);
    if (_refiner != null) {
      _buf.add(Float32List.fromList(samples));
      _bufLen += samples.length;
      _sinceInterim += samples.length;
    }
    _drain();
    var draft = _draft();
    if (_rec.isEndpoint(_stream)) {
      _rec.reset(_stream);
      final fin = draft.isEmpty && _zCutSec <= 0 ? '' : _refine(draft);
      final audio = fin.isEmpty ? null : _audio();
      _clearBuf();
      if (fin.isNotEmpty) out.add(AsrUpdate(fin, true, audio));
      return out;
    }
    if (_refiner != null &&
        draft.isNotEmpty &&
        draft != _lastZ &&
        _bufLen >= 19200 &&
        _sinceInterim >= _interimGap) {
      if (_interim(draft, out)) draft = _draft();
    }
    final shown = _shown(draft);
    if (shown != _lastPartial) {
      _lastPartial = shown;
      if (shown.isNotEmpty) out.add(AsrUpdate(shown, false));
    }
    return out;
  }

  void _drain() {
    while (_rec.isReady(_stream)) {
      _rec.decode(_stream);
    }
  }

  /// Live decode of the open sentence; returns true if a clause was committed.
  bool _interim(String draft, List<AsrUpdate> out) {
    _sinceInterim = 0;
    _lastZ = draft;
    final sw = Stopwatch()..start();
    final res = _decodeBuf(pad: false);
    // Slow device: decode less often so recognition keeps up with real time.
    _interimGap = max(16000, sw.elapsedMilliseconds * 32);
    if (res == null) return false;
    final (toks, ts) = _fresh(res);
    if (toks.join().trim().isEmpty) return false;
    var cut = -1;
    // Short sentences wait for the pause and are read whole (most accurate);
    // only a long run-on stretch is cut early, at a full stop first and at a
    // comma only once it gets really long.
    final spokenSec = _bufLen / 16000 - _ctxSec;
    if (spokenSec >= 4.5 && ts.length == toks.length) {
      // Latest punctuation that is followed by at least two more tokens.
      for (var i = 0; i < toks.length - 2; i++) {
        final t = toks[i].trim();
        if (!_punct.contains(t)) continue;
        final size = _units(toks.sublist(0, i + 1).join());
        final strong = _strongPunct.contains(t);
        if (!strong && spokenSec < 7) continue;
        if (size >= (strong ? 4 : 8)) cut = i;
      }
    }
    if (cut < 0) {
      _svText = tidy(toks.join());
      _zAt = draft;
      return false;
    }
    final clause = tidy(toks.sublist(0, cut + 1).join());
    // Punctuation is emitted right at the end of the clause; cutting just
    // after it (never past the next word) keeps the next word whole.
    final cutSec = min(ts[cut] + 0.04, (ts[cut] + ts[cut + 1]) / 2);
    final cutSample = ((cutSec + _ctxSec) * 16000).round();
    out.add(AsrUpdate(clause, true, _audio(cutSample)));
    _keepFrom(cutSample);
    _svText = tidy(toks.sublist(cut + 1).join());
    _zAt = '';
    _lastPartial = '';
    return true;
  }

  /// Han characters + Latin words: a rough clause length.
  static int _units(String s) =>
      RegExp(r'[一-鿿]').allMatches(s).length +
      RegExp(r'[A-Za-z]+').allMatches(s).length;

  /// Drop the audio before [sample]; re-feed the rest to the live recognizer.
  void _keepFrom(int sample) {
    final all = _joined(0);
    final cutAt = sample.clamp(0, all.length);
    final from = max(0, cutAt - 8000); // keep 0.5 s before the cut as context
    final rest = Float32List.sublistView(all, from);
    final start = _bufStartSec;
    _clearBuf();
    _buf.add(Float32List.fromList(rest));
    _bufLen = rest.length;
    // The streaming model stamps words ~0.25 s later than SenseVoice.
    _zCutSec = start + cutAt / 16000 + 0.25;
    _bufStartSec = start + from / 16000;
    _ctxSec = (cutAt - from) / 16000;
  }

  /// The fast recognizer's words of the open clause (after the last cut).
  String _draft() {
    final r = _rec.getResult(_stream);
    if (_zCutSec <= 0 || r.timestamps.length != r.tokens.length) {
      return _clean(r.text);
    }
    final b = StringBuffer();
    for (var i = 0; i < r.tokens.length; i++) {
      if (r.timestamps[i] >= _zCutSec) b.write(r.tokens[i]);
    }
    return _clean(b.toString());
  }

  /// What to show live: the accurate SenseVoice text plus any words the
  /// fast draft heard after it.
  String _shown(String draft) {
    if (_svText.isEmpty) return draft;
    var suffix = '';
    if (draft.startsWith(_zAt)) {
      suffix = draft.substring(_zAt.length);
    } else if (draft.length > _zAt.length) {
      suffix = draft.substring(_zAt.length);
      final sp = suffix.indexOf(' ');
      if (RegExp(r'^[A-Za-z]').hasMatch(suffix)) {
        suffix = sp < 0 ? '' : suffix.substring(sp);
      }
    }
    suffix = suffix.trim();
    if (suffix.isEmpty) return _svText;
    var base = _svText.replaceAll(RegExp(r'[。.！!？?]$'), '');
    final latinJoin = RegExp(r'[A-Za-z0-9]$').hasMatch(base) &&
        RegExp(r'^[A-Za-z0-9]').hasMatch(suffix);
    return '$base${latinJoin ? ' ' : ''}$suffix';
  }

  /// Tokens (and times relative to the new audio) after the context part.
  (List<String>, List<double>) _fresh(so.OfflineRecognizerResult r) {
    if (_ctxSec <= 0 || r.timestamps.length != r.tokens.length) {
      return (r.tokens, r.timestamps);
    }
    final toks = <String>[], ts = <double>[];
    for (var i = 0; i < r.tokens.length; i++) {
      if (r.timestamps[i] < _ctxSec - 0.02) continue;
      if (toks.isEmpty && _punct.contains(r.tokens[i].trim())) continue;
      toks.add(r.tokens[i]);
      ts.add(r.timestamps[i] - _ctxSec);
    }
    return (toks, ts);
  }

  void _resetLive() {
    _ctxSec = 0;
    _zCutSec = 0;
    _bufStartSec = 0;
    _sinceInterim = 0;
    _svText = '';
    _zAt = '';
    _lastZ = '';
    _lastPartial = '';
  }

  /// Force-finish the current sentence (e.g. on stop).
  AsrUpdate? flush() {
    _stream.inputFinished();
    _drain();
    var text = _draft();
    if (text.isNotEmpty || _zCutSec > 0) text = _refine(text);
    final audio = text.isEmpty ? null : _audio();
    _clearBuf();
    _stream.free();
    _stream = _rec.createStream();
    return text.isEmpty ? null : AsrUpdate(text, true, audio);
  }

  void _clearBuf() {
    _buf.clear();
    _bufLen = 0;
    _resetLive();
  }

  Float32List _joined(int pad) {
    final all = Float32List(_bufLen + pad);
    var o = 0;
    for (final b in _buf) {
      all.setAll(o, b);
      o += b.length;
    }
    return all;
  }

  so.OfflineRecognizerResult? _decodeBuf({required bool pad}) {
    final r = _refiner;
    if (r == null || _bufLen < 1600) return null;
    final st = r.createStream();
    try {
      st.acceptWaveform(samples: _joined(pad ? 4800 : 0), sampleRate: 16000);
      r.decode(st);
      return r.getResult(st);
    } catch (_) {
      return null;
    } finally {
      st.free();
    }
  }

  /// Second pass over the finished sentence; falls back to the draft.
  String _refine(String draft) {
    final res = _decodeBuf(pad: true); // + 0.3 s tail padding
    if (res == null) return draft;
    final text = _ctxSec > 0 ? _fresh(res).$1.join() : res.text;
    return pick(draft, tidy(text));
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
