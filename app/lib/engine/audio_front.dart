// Far-field audio front end, run on 16 kHz mono float samples before ASR:
//  1. 2nd-order high-pass @ 100 Hz (HVAC / desk rumble)
//  2. Noise-floor tracking + soft gate (keeps the recognizer from hallucinating
//     on room noise)
//  3. Smoothed AGC towards a speech target level, up to +30 dB, so a speaker
//     10-20 m away reaches the level the ASR model was trained on.
import 'dart:math' as math;
import 'dart:typed_data';

class FarFieldFrontEnd {
  final int sampleRate;
  double maxGainDb;
  double targetRms; // ~ -20 dBFS
  bool enabled;

  // biquad state
  late final double _b0, _b1, _b2, _a1, _a2;
  double _x1 = 0, _x2 = 0, _y1 = 0, _y2 = 0;

  double _gain = 1.0;
  double _noise = 1e-3; // tracked noise-floor RMS
  double lastRms = 0; // for the level meter
  double get gainDb => 20 * math.log(_gain) / math.ln10;

  FarFieldFrontEnd({
    this.sampleRate = 16000,
    this.maxGainDb = 30,
    this.targetRms = 0.1,
    this.enabled = true,
  }) {
    const fc = 100.0, q = 0.7071;
    final w0 = 2 * math.pi * fc / sampleRate;
    final alpha = math.sin(w0) / (2 * q);
    final cw = math.cos(w0);
    final a0 = 1 + alpha;
    _b0 = (1 + cw) / 2 / a0;
    _b1 = -(1 + cw) / a0;
    _b2 = (1 + cw) / 2 / a0;
    _a1 = -2 * cw / a0;
    _a2 = (1 - alpha) / a0;
  }

  Float32List process(Float32List x) {
    if (!enabled) {
      lastRms = _rms(x);
      return x;
    }
    final y = Float32List(x.length);
    for (var i = 0; i < x.length; i++) {
      final v = _b0 * x[i] + _b1 * _x1 + _b2 * _x2 - _a1 * _y1 - _a2 * _y2;
      _x2 = _x1;
      _x1 = x[i];
      _y2 = _y1;
      _y1 = v;
      y[i] = v;
    }
    final rms = _rms(y);
    // Noise floor: fast down, slow up.
    _noise = rms < _noise ? 0.9 * _noise + 0.1 * rms : 0.999 * _noise + 0.001 * rms;
    final snr = rms / (_noise + 1e-9);
    final isSpeech = snr > 2.0; // ~6 dB above floor

    final maxGain = math.pow(10, maxGainDb / 20).toDouble();
    if (isSpeech && rms > 1e-5) {
      final want = (targetRms / rms).clamp(0.5, maxGain);
      // attack faster than release
      final k = want < _gain ? 0.3 : 0.05;
      _gain += (want - _gain) * k;
    }
    // soft gate: attenuate non-speech by 12 dB rather than muting (keeps
    // word onsets intact)
    final g = isSpeech ? _gain : _gain * 0.25;
    for (var i = 0; i < y.length; i++) {
      final v = y[i] * g;
      y[i] = v > 1 ? 1 : (v < -1 ? -1 : v); // hard clip guard
    }
    lastRms = _rms(y);
    return y;
  }

  static double _rms(Float32List x) {
    if (x.isEmpty) return 0;
    var s = 0.0;
    for (final v in x) {
      s += v * v;
    }
    return math.sqrt(s / x.length);
  }

  void reset() {
    _x1 = _x2 = _y1 = _y2 = 0;
    _gain = 1.0;
    _noise = 1e-3;
  }
}
