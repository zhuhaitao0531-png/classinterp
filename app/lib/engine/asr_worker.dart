// Runs the far-field front end + streaming ASR in a background isolate so the
// UI thread never blocks on recognition (keeps scrolling/animation at 60 fps).
import 'dart:async';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'asr.dart';
import 'audio_front.dart';

class AsrWorkerConfig {
  final String modelDir;

  /// SenseVoice model dir for the accurate second pass (null = draft only).
  final String? refineDir;
  final double pauseSec;
  final bool farField;
  final double maxGainDb;
  final int threads;

  /// Send each finished sentence's audio along (for the accurate reviser).
  final bool sendAudio;

  /// Tests only: directory holding the sherpa-onnx + onnxruntime native libs.
  /// Windows 11 ships an old onnxruntime.dll in System32 that wins the DLL
  /// search for test runners; preloading by full path avoids it. Installed
  /// apps keep the DLLs next to the exe and need nothing.
  final String? nativeLibDir;
  const AsrWorkerConfig({
    this.nativeLibDir,
    required this.modelDir,
    this.refineDir,
    this.pauseSec = 0.8,
    this.farField = true,
    this.maxGainDb = 30,
    this.threads = 2,
    this.sendAudio = false,
  });
}

/// Message from the worker: either a level (double) or an ASR update.
class AsrWorker {
  final Isolate _iso;
  final SendPort _toWorker;
  final ReceivePort _port;
  late final StreamSubscription _sub;
  final _updates = StreamController<AsrUpdate>.broadcast();
  final _level = StreamController<double>.broadcast();
  Completer<AsrUpdate?>? _flush;

  AsrWorker._(this._iso, this._toWorker, this._port, Stream<dynamic> rest) {
    _sub = rest.listen((m) {
      if (m is double) {
        _level.add(m);
      } else if (m is List && m.length >= 2) {
        final a = m.length > 2 && m[2] is TransferableTypedData
            ? (m[2] as TransferableTypedData).materialize().asFloat32List()
            : null;
        _updates.add(AsrUpdate(m[0] as String, m[1] as bool, a));
      } else if (m is _Flushed) {
        _flush?.complete(m.text == null
            ? null
            : AsrUpdate(m.text!, true, m.audio?.materialize().asFloat32List()));
        _flush = null;
      }
    });
  }

  Stream<AsrUpdate> get updates => _updates.stream;
  Stream<double> get level => _level.stream;

  static Future<AsrWorker> spawn(AsrWorkerConfig cfg) async {
    final rp = ReceivePort();
    final errors = ReceivePort();
    final iso = await Isolate.spawn(_main, [rp.sendPort, cfg],
        onError: errors.sendPort, debugName: 'asr');
    final stream = rp.asBroadcastStream();
    // First message is the worker's SendPort; an isolate error beats it.
    final first = await Future.any([
      stream.first,
      errors.first.then((e) => throw Exception('ASR worker failed: $e')),
    ]).timeout(const Duration(seconds: 60));
    errors.close();
    return AsrWorker._(iso, first as SendPort, rp, stream.skip(0));
  }

  /// Send 16-bit PCM bytes (zero-copy transfer).
  void feed(Uint8List pcm16) =>
      _toWorker.send(TransferableTypedData.fromList([pcm16]));

  void reset() => _toWorker.send('reset');

  Future<AsrUpdate?> flush() {
    _flush = Completer();
    _toWorker.send('flush');
    return _flush!.future.timeout(const Duration(seconds: 3), onTimeout: () => null);
  }

  Future<void> dispose() async {
    _toWorker.send('stop');
    await Future.delayed(const Duration(milliseconds: 50));
    _iso.kill(priority: Isolate.beforeNextEvent);
    await _sub.cancel();
    _port.close();
    await _updates.close();
    await _level.close();
  }

  // ------------------------------------------------------------ isolate side
  static void _main(List<Object> args) {
    final out = args[0] as SendPort;
    final cfg = args[1] as AsrWorkerConfig;
    if (cfg.nativeLibDir != null && Platform.isWindows) {
      DynamicLibrary.open(
          '${cfg.nativeLibDir}${Platform.pathSeparator}onnxruntime.dll');
      StreamingAsr.initNative(cfg.nativeLibDir);
    }
    final asr = StreamingAsr.create(cfg.modelDir,
        refineDir: cfg.refineDir,
        threads: cfg.threads, trailingSilence: cfg.pauseSec)
      ..keepAudio = cfg.sendAudio;
    final fe = FarFieldFrontEnd(enabled: cfg.farField, maxGainDb: cfg.maxGainDb);
    final inbox = ReceivePort();
    out.send(inbox.sendPort);
    var lastLevelAt = 0;
    final sw = Stopwatch()..start();
    inbox.listen((m) {
      if (m is TransferableTypedData) {
        final bytes = m.materialize().asUint8List();
        final bd = ByteData.sublistView(bytes);
        final n = bytes.length ~/ 2;
        final f = Float32List(n);
        for (var i = 0; i < n; i++) {
          f[i] = bd.getInt16(i * 2, Endian.little) / 32768.0;
        }
        final y = fe.process(f);
        // ~20 Hz level updates are plenty for a meter
        if (sw.elapsedMilliseconds - lastLevelAt >= 50) {
          lastLevelAt = sw.elapsedMilliseconds;
          out.send((fe.lastRms * 5).clamp(0.0, 1.0).toDouble());
        }
        for (final u in asr.accept(y)) {
          out.send([u.text, u.isFinal, if (u.audio != null) _tt(u.audio!)]);
        }
      } else if (m == 'reset') {
        fe.reset();
      } else if (m == 'flush') {
        final u = asr.flush();
        out.send(_Flushed(u?.text, u?.audio == null ? null : _tt(u!.audio!)));
      } else if (m == 'stop') {
        asr.free();
        inbox.close();
      }
    });
  }
}

TransferableTypedData _tt(Float32List a) =>
    TransferableTypedData.fromList([a.buffer.asUint8List(a.offsetInBytes, a.lengthInBytes)]);

class _Flushed {
  final String? text;
  final TransferableTypedData? audio;
  const _Flushed(this.text, [this.audio]);
}
