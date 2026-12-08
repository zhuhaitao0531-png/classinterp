// High-accuracy pass for computers: Fun-ASR-Nano re-reads each finished
// sentence in its own isolate. The fast path is never held up; when the
// better text arrives (~1-3 s later) the pipeline swaps it in and translates
// it again. Much better on regional accents, noisy rooms and subject terms;
// course terms ("hotwords") bias it towards names and jargon.
import 'dart:async';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:sherpa_onnx/sherpa_onnx.dart' as so;

import 'asr.dart';

class ReviserConfig {
  final String modelDir;
  final String hotwords; // comma separated
  final int threads;
  final String? nativeLibDir; // tests only, see AsrWorkerConfig
  const ReviserConfig(
      {required this.modelDir, this.hotwords = '', this.threads = 2, this.nativeLibDir});
}

class Reviser {
  final Isolate _iso;
  final SendPort _to;
  final ReceivePort _port;
  final Map<int, Completer<String?>> _jobs = {};
  int _next = 0;

  /// Jobs still waiting; older ones are dropped when the speaker outpaces
  /// the model, so revisions stay timely.
  static const maxPending = 3;

  Reviser._(this._iso, this._to, this._port, Stream<dynamic> rest) {
    rest.listen((m) {
      if (m is List && m.length == 2) {
        _jobs.remove(m[0] as int)?.complete(m[1] as String?);
      }
    });
  }

  /// Whether [dir] holds the model files.
  static bool available(String? dir) =>
      dir != null && File(p.join(dir, 'llm.int8.onnx')).existsSync();

  /// Normalizes user-typed terms (newlines, Chinese commas...) to "a,b,c".
  static String normalizeTerms(String raw) => raw
      .split(RegExp(r'[\n\r,，、;；]+'))
      .map((e) => e.trim())
      .where((e) => e.isNotEmpty)
      .toSet()
      .join(',');

  static Future<Reviser> spawn(ReviserConfig cfg) async {
    final rp = ReceivePort();
    final errors = ReceivePort();
    final iso = await Isolate.spawn(_main, [rp.sendPort, cfg],
        onError: errors.sendPort, debugName: 'reviser');
    final stream = rp.asBroadcastStream();
    final first = await Future.any([
      stream.first,
      errors.first.then((e) => throw Exception('reviser failed: $e')),
    ]).timeout(const Duration(seconds: 120));
    errors.close();
    return Reviser._(iso, first as SendPort, rp, stream);
  }

  /// Better text for [audio] (16 kHz), or null if dropped / failed.
  Future<String?> revise(Float32List audio) {
    // Drop the oldest waiting jobs if we fall behind.
    while (_jobs.length >= maxPending) {
      final k = _jobs.keys.first;
      _to.send(['cancel', k]);
      _jobs.remove(k)?.complete(null);
    }
    final id = _next++;
    final c = Completer<String?>();
    _jobs[id] = c;
    _to.send([
      id,
      TransferableTypedData.fromList(
          [audio.buffer.asUint8List(audio.offsetInBytes, audio.lengthInBytes)])
    ]);
    return c.future;
  }

  Future<void> dispose() async {
    for (final c in _jobs.values) {
      c.complete(null);
    }
    _jobs.clear();
    _to.send('stop');
    await Future.delayed(const Duration(milliseconds: 50));
    _iso.kill(priority: Isolate.beforeNextEvent);
    _port.close();
  }

  // ------------------------------------------------------------ isolate side
  static void _main(List<Object> args) {
    final out = args[0] as SendPort;
    final cfg = args[1] as ReviserConfig;
    if (cfg.nativeLibDir != null && Platform.isWindows) {
      DynamicLibrary.open('${cfg.nativeLibDir}${Platform.pathSeparator}onnxruntime.dll');
      StreamingAsr.initNative(cfg.nativeLibDir);
    }
    StreamingAsr.initNative();
    final d = cfg.modelDir;
    final rec = so.OfflineRecognizer(so.OfflineRecognizerConfig(
      model: so.OfflineModelConfig(
        funasrNano: so.OfflineFunAsrNanoModelConfig(
          encoderAdaptor: p.join(d, 'encoder_adaptor.int8.onnx'),
          llm: p.join(d, 'llm.int8.onnx'),
          embedding: p.join(d, 'embedding.int8.onnx'),
          tokenizer: p.join(d, 'Qwen3-0.6B'),
          hotwords: cfg.hotwords,
        ),
        tokens: '',
        numThreads: cfg.threads,
        debug: false,
      ),
    ));
    final inbox = ReceivePort();
    out.send(inbox.sendPort);
    final cancelled = <int>{};
    // Jobs are queued as messages; each runs to completion in order.
    inbox.listen((m) {
      if (m == 'stop') {
        rec.free();
        inbox.close();
        return;
      }
      if (m is List && m.length == 2 && m[0] == 'cancel') {
        cancelled.add(m[1] as int);
        return;
      }
      if (m is List && m.length == 2) {
        final id = m[0] as int;
        final audio = (m[1] as TransferableTypedData).materialize().asFloat32List();
        if (cancelled.remove(id)) return;
        String? text;
        final st = rec.createStream();
        try {
          // A little trailing silence helps the model end cleanly.
          final padded = Float32List(audio.length + 4800)..setAll(0, audio);
          st.acceptWaveform(samples: padded, sampleRate: 16000);
          rec.decode(st);
          text = StreamingAsr.tidy(rec.getResult(st).text);
        } catch (_) {
          text = null;
        } finally {
          st.free();
        }
        out.send([id, text]);
      }
    });
  }
}
