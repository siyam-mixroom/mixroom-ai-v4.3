import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

enum SamplePreviewStatus { unrequested, loading, ready, empty, failed }

/// Bounded, panel-owned preview work. Only the latest requested waveform is
/// queued; running decoders finish normally instead of cancelling shared audio.
class SamplePreviewStore extends ChangeNotifier {
  SamplePreviewStore({
    required this.loadWaveform,
    required this.loadDuration,
    this.waveformLimit = 128,
    this.durationLimit = 512,
  }) : assert(waveformLimit > 0),
       assert(durationLimit > 0);

  final Future<List<double>> Function(String) loadWaveform;
  final Future<Duration?> Function(String) loadDuration;
  final int waveformLimit, durationLimit;
  final _waveforms = <String, List<double>>{};
  final _waveformFailures = <String>{};
  final _durations = <String, Duration?>{};
  final _durationFailures = <String>{};
  final _durationJobs = <String, int>{};
  String? _selected, _pending, _active;
  bool _disposed = false;
  int _generation = 0;

  SamplePreviewStatus waveformStatus(String path) {
    if (_active == path || _pending == path) return SamplePreviewStatus.loading;
    if (_waveformFailures.contains(path)) return SamplePreviewStatus.failed;
    final result = _waveforms[path];
    if (result == null) return SamplePreviewStatus.unrequested;
    return result.isEmpty
        ? SamplePreviewStatus.empty
        : SamplePreviewStatus.ready;
  }

  List<double> waveform(String path) => _waveforms[path] ?? const [];
  Duration? duration(String path) => _durations[path];
  SamplePreviewStatus durationStatus(String path) {
    if (_durationJobs.containsKey(path)) return SamplePreviewStatus.loading;
    if (_durationFailures.contains(path)) return SamplePreviewStatus.failed;
    if (!_durations.containsKey(path)) return SamplePreviewStatus.unrequested;
    return _durations[path] == null
        ? SamplePreviewStatus.empty
        : SamplePreviewStatus.ready;
  }

  void requestWaveform(String path) {
    if (_disposed) return;
    _selected = path;
    if (_waveforms.containsKey(path)) {
      _waveforms[path] = _waveforms.remove(path)!;
      _pending = null;
      return;
    }
    if (_active == path || _pending == path) return;
    _pending = path;
    notifyListeners();
    if (_active == null) _drainWaveforms();
  }

  Future<void> _drainWaveforms() async {
    while (!_disposed && _pending != null) {
      final path = _pending!;
      final generation = _generation;
      _pending = null;
      _active = path;
      var failed = false;
      List<double> result;
      try {
        result = await loadWaveform(path);
      } catch (_) {
        failed = true;
        result = const [];
      }
      _active = null;
      if (_disposed) return;
      if (generation != _generation || path != _selected) continue;
      _waveforms[path] = List<double>.unmodifiable(result);
      if (failed) _waveformFailures.add(path);
      while (_waveforms.length > waveformLimit) {
        final oldest = _waveforms.keys.first;
        _waveforms.remove(oldest);
        _waveformFailures.remove(oldest);
      }
      notifyListeners();
    }
  }

  void requestDuration(String path) {
    if (_disposed || _durationJobs.containsKey(path)) return;
    if (_durations.containsKey(path)) {
      final result = _durations.remove(path);
      _durations[path] = result;
      return;
    }
    final generation = _generation;
    _durationJobs[path] = generation;
    _resolveDuration(path, generation);
  }

  Future<void> _resolveDuration(String path, int generation) async {
    Duration? result;
    var failed = false;
    try {
      result = await loadDuration(path);
    } catch (_) {
      failed = true;
    }
    if (_disposed || generation != _generation) return;
    _durationJobs.remove(path);
    _durations[path] = result;
    if (failed) _durationFailures.add(path);
    while (_durations.length > durationLimit) {
      final oldest = _durations.keys.firstWhere((key) => key != _selected);
      _durations.remove(oldest);
      _durationFailures.remove(oldest);
    }
    notifyListeners();
  }

  /// Refresh also invalidates terminal failures. Stale jobs may finish but
  /// cannot publish their old result into the refreshed cache.
  void refresh() {
    if (_disposed) return;
    _generation++;
    _waveforms.clear();
    _waveformFailures.clear();
    _durations.clear();
    _durationFailures.clear();
    _durationJobs.clear();
    final selected = _selected;
    _pending = selected;
    if (_active == null && selected != null) _drainWaveforms();
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _pending = null;
    super.dispose();
  }
}

/// Read/reduce on a native worker. The file path crosses isolates, not a large
/// PCM buffer. Chunked reads bound memory even for long recordings.
Future<List<double>> readSamplePreviewPcm(String path, int bars) =>
    Isolate.run(() => _reducePcm(path, bars));

List<double> _reducePcm(String path, int bars) {
  final file = File(path);
  if (!file.existsSync()) return const [];
  final samples = file.lengthSync() ~/ 2;
  if (samples == 0) return const [];
  final sums = List<double>.filled(bars, 0);
  final counts = List<int>.filled(bars, 0);
  final ends = List<int>.generate(
    bars,
    (i) => ((i + 1) * samples / bars).floor(),
  );
  final input = file.openSync();
  var sample = 0;
  var bin = 0;
  try {
    while (sample < samples) {
      final bytes = input.readSync(math.min(65536, (samples - sample) * 2));
      if (bytes.length < 2) break;
      for (var i = 0; i + 1 < bytes.length; i += 2, sample++) {
        while (bin < bars - 1 && sample >= ends[bin]) {
          bin++;
        }
        var value = bytes[i] | (bytes[i + 1] << 8);
        if (value >= 0x8000) value -= 0x10000;
        final normalized = value / 32768.0;
        sums[bin] += normalized * normalized;
        counts[bin]++;
      }
    }
  } finally {
    input.closeSync();
  }
  final peaks = List<double>.generate(
    bars,
    (i) => counts[i] == 0 ? 0 : math.sqrt(sums[i] / counts[i]).clamp(0.0, 1.0),
  );
  final maximum = peaks.reduce(math.max);
  if (maximum <= 0) return const [];
  return peaks
      .map((peak) => (peak / maximum).clamp(0.0, 1.0))
      .toList(growable: false);
}
