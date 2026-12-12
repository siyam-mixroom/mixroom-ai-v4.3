import 'dart:math' as math;

import 'package:flutter/foundation.dart';

/// Recent microphone loudness, in 40 ms windows of mono 16 kHz PCM16.
class DictationWaveform extends ChangeNotifier {
  static const _windowSamples = 640;
  final _levels = Float32List(256);
  int _next = 0;
  int _samples = 0;
  int _sumSquares = 0;
  int? _lowByte;

  int get capacity => _levels.length;
  double recent(int age) => _levels[(_next - 1 - age) % capacity];

  void addPcm(Uint8List bytes) {
    var changed = false;
    var i = 0;
    void sample(int word) {
      final signed = word.toSigned(16);
      _sumSquares += signed * signed;
      if (++_samples < _windowSamples) return;
      final power = _sumSquares / (_windowSamples * 32768.0 * 32768.0);
      final db = power == 0 ? -60.0 : 10 * math.log(power) / math.ln10;
      _levels[_next] = ((db + 60) / 54).clamp(0.0, 1.0);
      _next = (_next + 1) % capacity;
      _sumSquares = _samples = 0;
      changed = true;
    }

    if (_lowByte != null && bytes.isNotEmpty) {
      sample(_lowByte! | (bytes[i++] << 8));
      _lowByte = null;
    }
    while (i + 1 < bytes.length) {
      sample(bytes[i] | (bytes[i + 1] << 8));
      i += 2;
    }
    if (i < bytes.length) _lowByte = bytes[i];
    if (changed) notifyListeners();
  }

  void clear() {
    _levels.fillRange(0, capacity, 0);
    _next = _samples = _sumSquares = 0;
    _lowByte = null;
  }
}
