import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

/// Reads the native 16-bit WAV locally and returns bounded numeric evidence.
Future<Map<String, dynamic>> aiAgentMeasurePcmWave(
  File file, {
  required double durationSeconds,
}) async {
  if (!durationSeconds.isFinite || durationSeconds <= 0) return {};
  final reader = await file.open();
  try {
    final fileLength = await reader.length();
    final header = await reader.read(12);
    if (header.length != 12 ||
        String.fromCharCodes(header.sublist(0, 4)) != 'RIFF' ||
        String.fromCharCodes(header.sublist(8)) != 'WAVE') {
      return {};
    }
    var channels = 0;
    var sampleRate = 0;
    while (await reader.position() + 8 <= fileLength) {
      final chunk = await reader.read(8);
      final kind = String.fromCharCodes(chunk.sublist(0, 4));
      final size = ByteData.sublistView(chunk).getUint32(4, Endian.little);
      final offset = await reader.position();
      if (offset + size > fileLength) return {};
      if (kind == 'fmt ' && size >= 16 && size <= 1024) {
        final format = ByteData.sublistView(await reader.read(size));
        final encoding = format.getUint16(0, Endian.little);
        final pcm =
            encoding == 1 ||
            (encoding == 0xfffe &&
                size >= 40 &&
                format.getUint32(24, Endian.little) == 1);
        if (!pcm || format.getUint16(14, Endian.little) != 16) return {};
        channels = format.getUint16(2, Endian.little);
        sampleRate = format.getUint32(4, Endian.little);
      } else if (kind == 'data' &&
          (channels == 1 || channels == 2) &&
          sampleRate >= 8000 &&
          sampleRate <= 192000) {
        final frames = math.min(
          size ~/ (channels * 2),
          (math.min(45, durationSeconds) * sampleRate).round(),
        );
        if (frames <= 0) return {};
        return await _measure(
          reader,
          frames: frames,
          channels: channels,
          sampleRate: sampleRate,
        );
      }
      await reader.setPosition(offset + size + (size.isOdd ? 1 : 0));
    }
    return {};
  } finally {
    await reader.close();
  }
}

Future<Map<String, dynamic>> _measure(
  RandomAccessFile reader, {
  required int frames,
  required int channels,
  required int sampleRate,
}) async {
  var remaining = frames;
  var samplePeak = 0;
  var fullScale = 0;
  var totalPower = 0.0;
  var windowPower = 0.0;
  var windowUsed = 0;
  final windowFrames = sampleRate ~/ 10;
  final windows = <double>[];
  while (remaining > 0) {
    final request = math.min(remaining, 4096);
    final block = ByteData.sublistView(
      await reader.read(request * channels * 2),
    );
    if (block.lengthInBytes != request * channels * 2) return {};
    for (var index = 0; index < block.lengthInBytes; index += channels * 2) {
      for (var channel = 0; channel < channels; channel++) {
        final magnitude = block
            .getInt16(index + channel * 2, Endian.little)
            .abs();
        samplePeak = math.max(samplePeak, magnitude);
        if (magnitude >= 32767) fullScale++;
        final normalized = magnitude / 32768;
        windowPower += normalized * normalized;
      }
      windowUsed++;
      if (windowUsed == windowFrames) {
        windows.add(_db(math.sqrt(windowPower / (windowUsed * channels))));
        totalPower += windowPower;
        windowPower = 0;
        windowUsed = 0;
      }
    }
    remaining -= request;
  }
  if (windowUsed != 0) {
    windows.add(_db(math.sqrt(windowPower / (windowUsed * channels))));
    totalPower += windowPower;
  }
  final active = windows.where((level) => level > -65).toList()..sort();
  final first = windows.indexWhere((level) => level > -65);
  final last = windows.lastIndexWhere((level) => level > -65);
  final internalSilence = first < last
      ? windows.sublist(first, last).where((level) => level <= -65).length
      : 0;
  return {
    'sample_peak_dbfs': _db(samplePeak / 32768),
    'pcm_rms': math.sqrt(totalPower / (frames * channels)),
    'full_scale_sample_ratio': fullScale / (frames * channels),
    'pcm_channels': channels,
    'pcm_sample_rate': sampleRate,
    'pcm_duration_seconds': frames / sampleRate,
    'internal_silence_seconds': internalSilence / 10,
    if (active.length >= 5)
      'active_rms_range_db':
          active[(active.length * .9).floor()] -
          active[(active.length * .1).floor()],
  };
}

double _db(double linear) =>
    linear == 0 ? -120 : 20 * math.log(linear) / math.ln10;

/// Keeps the historical sampled peak and identifies stereo coverage explicitly.
Map<String, dynamic> aiAgentVerifiedRenderAnalysis(
  Map<String, dynamic> raw,
  Map<String, dynamic> pcm,
  String source,
) {
  final nested = raw['audioStats'];
  final stats = nested is Map ? Map<String, dynamic>.from(nested) : raw;
  final result = <String, dynamic>{...stats, ...pcm};
  if (result['integrated_lufs_est'] is! num && pcm.isEmpty) return {};
  result['source'] = source;
  final monoSamplePeak = result.remove('true_peak_dbfs');
  if (pcm['sample_peak_dbfs'] == null && monoSamplePeak is num) {
    result['sample_peak_dbfs'] = monoSamplePeak;
    result['peak_coverage'] = 'mono_16k_sample_windows';
  } else if (pcm['sample_peak_dbfs'] != null) {
    result['peak_coverage'] = 'rendered_pcm_channels';
  }
  if (pcm['pcm_channels'] != 2) {
    result.remove('phase_corr');
    result.remove('side_ratio');
    result.remove('stereo_imbalance');
  }
  return result;
}
