import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mixroom/ai_agent/ai_agent_render_metrics.dart';
import 'package:mixroom/ai_agent/ai_agent_waveform_evaluator.dart';

void main() {
  test(
    '16-bit native WAV shape measures full scale and internal silence',
    () async {
      final temp = await Directory.systemTemp.createTemp('render-evidence-');
      addTearDown(() => temp.delete(recursive: true));
      final file = File('${temp.path}/stereo.wav');
      await file.writeAsBytes(_wave(channels: 2));
      final result = await aiAgentMeasurePcmWave(file, durationSeconds: .3);
      expect(result['pcm_channels'], 2);
      expect(result['pcm_sample_rate'], 8000);
      expect(result['internal_silence_seconds'], closeTo(.1, 1e-6));
      expect(result['sample_peak_dbfs'], closeTo(0, 1e-6));
      expect(result['full_scale_sample_ratio'], closeTo(1 / 3, 1e-6));
      final proof = aiAgentVerifiedRenderAnalysis(
        {
          'audioStats': {
            'integrated_lufs_est': -19.0,
            'true_peak_dbfs': -14.0,
            'phase_corr': -.75,
          },
          'roleProbs': {'fixture': 1},
        },
        result,
        'export',
      );
      expect(proof['sample_peak_dbfs'], 0);
      expect(proof['phase_corr'], -.75);
      expect(proof['integrated_lufs_est'], -19.0);
      expect(proof.containsKey('roleProbs'), isFalse);
      expect(proof.containsKey('true_peak_dbfs'), isFalse);
    },
  );

  test('mono evidence omits stereo fields and labels the fallback peak', () {
    final proof = aiAgentVerifiedRenderAnalysis(
      {
        'integrated_lufs_est': -17.0,
        'true_peak_dbfs': -9.0,
        'side_ratio': 0.0,
        'phase_corr': 1.0,
        'stereo_imbalance': 0.0,
      },
      {'pcm_channels': 1},
      'render',
    );
    expect(proof['sample_peak_dbfs'], -9);
    expect(proof['peak_coverage'], 'mono_16k_sample_windows');
    expect(proof.containsKey('side_ratio'), isFalse);
    expect(proof.containsKey('phase_corr'), isFalse);
    expect(proof.containsKey('stereo_imbalance'), isFalse);
  });

  test(
    'verified waveform identity must match revision, window and PCM shape',
    () {
      final report = <String, dynamic>{
        'version': 'native-wave-audio-1',
        'project_revision': 'current',
        'sample_rate': 48000,
        'range_beats': [2.0, 10.0],
        'channels': 2,
        'frames': 192000,
        'sha256': 'f' * 64,
        'loudness': {'evaluator': 'ffmpeg version fixture'},
      };
      bool matches(Map<String, dynamic> value) => aiAgentWaveformMatches(
        value,
        revision: 'current',
        startBeat: 2,
        endBeat: 10,
        durationSeconds: 4,
        sampleRate: 48000,
      );
      expect(matches(report), isTrue);
      expect(matches({...report, 'project_revision': 'stale'}), isFalse);
      expect(
        matches({
          ...report,
          'range_beats': [0, 8],
        }),
        isFalse,
      );
      expect(matches({...report, 'frames': 96000}), isFalse);
      expect(matches({...report, 'sha256': 'truncated'}), isFalse);
    },
  );
}

List<int> _wave({required int channels}) {
  const sampleRate = 8000;
  const frames = 2400;
  final width = channels * 2;
  final data = ByteData(44 + frames * width);
  final bytes = data.buffer.asUint8List();
  bytes.setRange(0, 4, 'RIFF'.codeUnits);
  data.setUint32(4, bytes.length - 8, Endian.little);
  bytes.setRange(8, 16, 'WAVEfmt '.codeUnits);
  data.setUint32(16, 16, Endian.little);
  data.setUint16(20, 1, Endian.little);
  data.setUint16(22, channels, Endian.little);
  data.setUint32(24, sampleRate, Endian.little);
  data.setUint32(28, sampleRate * width, Endian.little);
  data.setUint16(32, width, Endian.little);
  data.setUint16(34, 16, Endian.little);
  bytes.setRange(36, 40, 'data'.codeUnits);
  data.setUint32(40, frames * width, Endian.little);
  for (var i = 0; i < frames; i++) {
    final amplitude = i < 800
        ? -32768
        : i < 1600
        ? 0
        : -8192;
    for (var channel = 0; channel < channels; channel++) {
      data.setInt16(44 + i * width + channel * 2, amplitude, Endian.little);
    }
  }
  return bytes;
}
