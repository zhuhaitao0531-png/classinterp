// Streaming bilingual (zh/en code-switching) ASR on sherpa-onnx.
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
  so.OnlineStream _stream;
  String _lastPartial = '';
  static bool _bindingsReady = false;

  StreamingAsr._(this._rec, this._stream);

  /// Load the native library from [dir] (null = platform default).
  static void initNative([String? dir]) {
    if (_bindingsReady) return;
    so.initBindings(dir);
    _bindingsReady = true;
  }

  /// [trailingSilence] seconds of pause that ends a sentence (shorter = more
  /// "simultaneous", longer = fewer split sentences).
  static StreamingAsr create(String modelDir,
      {int threads = 2,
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
    return StreamingAsr._(rec, rec.createStream());
  }

  /// Feed 16 kHz float samples; returns an update when the text changed or a
  /// sentence ended, otherwise null.
  AsrUpdate? accept(Float32List samples) {
    _stream.acceptWaveform(samples: samples, sampleRate: 16000);
    while (_rec.isReady(_stream)) {
      _rec.decode(_stream);
    }
    final text = _clean(_rec.getResult(_stream).text);
    if (_rec.isEndpoint(_stream)) {
      _rec.reset(_stream);
      _lastPartial = '';
      return text.isEmpty ? null : AsrUpdate(text, true);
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
    final text = _clean(_rec.getResult(_stream).text);
    _stream.free();
    _stream = _rec.createStream();
    _lastPartial = '';
    return text.isEmpty ? null : AsrUpdate(text, true);
  }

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
  }
}
