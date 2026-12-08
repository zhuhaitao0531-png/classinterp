// Simultaneous-interpretation pipeline:
// mic -> far-field front end -> streaming ASR -> (provisional + final) MT.
import 'dart:async';
import 'dart:typed_data';

import 'package:record/record.dart';

import 'asr.dart';
import 'asr_worker.dart';
import 'reviser.dart';
import 'translator.dart';

class Segment {
  final int id;
  String src;
  String tgt;
  Lang lang;
  bool isFinal; // ASR finished this sentence
  bool tgtFinal; // translation is for the final text
  bool revised = false; // checked by the high-accuracy model
  final DateTime t0;
  Segment(this.id, this.src, this.lang)
      : tgt = '',
        isFinal = false,
        tgtFinal = false,
        t0 = DateTime.now();

  Map<String, dynamic> toJson() => {
        'id': id,
        'src': src,
        'tgt': tgt,
        'lang': lang.name,
        'final': isFinal,
        'tgtFinal': tgtFinal,
        'revised': revised,
        'ts': t0.millisecondsSinceEpoch,
      };

  factory Segment.fromJson(Map<String, dynamic> j) {
    final s = Segment(j['id'] as int, j['src'] as String,
        j['lang'] == 'en' ? Lang.en : Lang.zh);
    s.tgt = j['tgt'] as String? ?? '';
    s.isFinal = j['final'] == true;
    s.tgtFinal = j['tgtFinal'] == true;
    s.revised = j['revised'] == true;
    return s;
  }
}

enum Direction { auto, zh2en, en2zh }

class InterpPipeline {
  final AsrWorker asr;
  final Translator translator;

  /// Optional high-accuracy second opinion on finished sentences (computers).
  final Reviser? reviser;
  Direction direction;
  Duration provisionalEvery;

  final _recorder = AudioRecorder();
  StreamSubscription<Uint8List>? _sub;
  late final StreamSubscription<AsrUpdate> _asrSub;
  final _updates = StreamController<Segment>.broadcast();

  /// Emits a segment whenever its text or translation changes.
  Stream<Segment> get updates => _updates.stream;

  /// Input level 0..1 after the front end (~20 Hz, for the meter).
  Stream<double> get level => asr.level;

  final List<Segment> history = [];
  Segment? _open;
  int _nextId = 1;
  bool _mtBusy = false;
  final List<Segment> _finalQueue = [];
  DateTime _lastProvisional = DateTime.fromMillisecondsSinceEpoch(0);
  bool get running => _sub != null;

  InterpPipeline._(
      this.asr, this.translator, this.direction, this.provisionalEvery, this.reviser) {
    _asrSub = asr.updates.listen(_onAsr);
  }

  /// Spawns the background recognizer (loads the ASR model off the UI thread).
  static Future<InterpPipeline> create({
    required AsrWorkerConfig asr,
    required Translator translator,
    Direction direction = Direction.auto,
    Duration provisionalEvery = const Duration(milliseconds: 700),
    Reviser? reviser,
  }) async =>
      InterpPipeline._(
          await AsrWorker.spawn(asr), translator, direction, provisionalEvery, reviser);

  Future<List<InputDevice>> inputDevices() => _recorder.listInputDevices();

  Future<bool> start({InputDevice? device}) async {
    if (running) return true;
    if (!await _recorder.hasPermission()) return false;
    final stream = await _recorder.startStream(RecordConfig(
      encoder: AudioEncoder.pcm16bits,
      sampleRate: 16000,
      numChannels: 1,
      device: device,
      autoGain: false, // our own AGC is tuned for far-field speech
      echoCancel: false,
      noiseSuppress: true,
      androidConfig: const AndroidRecordConfig(
          audioSource: AndroidAudioSource.voiceRecognition),
    ));
    asr.reset();
    _sub = stream.listen(asr.feed);
    return true;
  }

  Future<void> stop() async {
    await _sub?.cancel();
    _sub = null;
    await _recorder.stop();
    final u = await asr.flush();
    if (u != null) _onAsr(u);
  }

  Lang _langFor(String text) {
    switch (direction) {
      case Direction.zh2en:
        return Lang.zh;
      case Direction.en2zh:
        return Lang.en;
      case Direction.auto:
        return detectLang(text);
    }
  }

  void _onAsr(AsrUpdate u) {
    final seg = _open ??= () {
      final s = Segment(_nextId++, u.text, _langFor(u.text));
      history.add(s);
      return s;
    }();
    seg.src = u.text;
    seg.lang = _langFor(u.text);
    if (u.isFinal) {
      seg.isFinal = true;
      _open = null;
      _finalQueue.add(seg);
      if (reviser != null && u.audio != null) _revise(seg, u.audio!);
    }
    _updates.add(seg);
    _pump();
  }

  void _revise(Segment seg, Float32List audio) {
    reviser!.revise(audio).then((better) {
      if (better == null || better.isEmpty || _updates.isClosed) return;
      if (!history.contains(seg)) return; // cleared meanwhile
      final pick = StreamingAsr.pick(seg.src, better);
      seg.revised = true;
      if (pick != seg.src) {
        seg.src = pick;
        seg.lang = _langFor(pick);
        seg.tgtFinal = false;
        _finalQueue.add(seg); // translate the corrected sentence again
      }
      _updates.add(seg);
      _pump();
    });
  }

  /// Final sentences first; otherwise a throttled provisional translation of
  /// the sentence still being spoken (the "simultaneous" feel).
  Future<void> _pump() async {
    if (_mtBusy) return;
    Segment? job;
    var isFinalJob = false;
    if (_finalQueue.isNotEmpty) {
      job = _finalQueue.removeAt(0);
      isFinalJob = true;
    } else if (_open != null &&
        _open!.src.runes.length >= 4 &&
        DateTime.now().difference(_lastProvisional) >= provisionalEvery) {
      job = _open;
      _lastProvisional = DateTime.now();
    }
    if (job == null) return;
    _mtBusy = true;
    final text = job.src;
    try {
      final out = await translator.translate(text, job.lang);
      // Don't let a stale provisional overwrite a newer final.
      if (isFinalJob || !job.tgtFinal) {
        job.tgt = out;
        job.tgtFinal = isFinalJob;
        _updates.add(job);
      }
    } catch (e) {
      job.tgt = '⚠ $e';
      _updates.add(job);
    } finally {
      _mtBusy = false;
    }
    if (_finalQueue.isNotEmpty || _open != null) {
      // Yield so UI/audio callbacks run between jobs.
      Future.delayed(const Duration(milliseconds: 10), _pump);
    }
  }

  void clear() {
    history.clear();
    _open = null;
    _finalQueue.clear();
  }

  Future<void> dispose() async {
    await stop();
    await _recorder.dispose();
    await _asrSub.cancel();
    await _updates.close();
    await asr.dispose();
    await translator.close();
    await reviser?.dispose();
  }
}
