import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:ffmpeg_kit_flutter_new_full/ffmpeg_kit_config.dart';
import 'package:flutter/foundation.dart';

import '../ffmpeg/ffmpeg.dart';
import 'ai_agent_waveform_evaluator.dart';

/// Accept only the format requested from the isolated JUCE whole-song exporter.
Future<Map<String, dynamic>> _pcmIdentity(Uint8List bytes) async {
  final header = ByteData.sublistView(bytes);
  String tag(int offset) => ascii.decode(bytes.sublist(offset, offset + 4));
  if (bytes.length < 44 ||
      tag(0) != 'RIFF' ||
      tag(8) != 'WAVE' ||
      header.getUint32(4, Endian.little) + 8 != bytes.length) {
    throw const FormatException('Invalid WAV header');
  }
  bool stereoPcm = false;
  for (var offset = 12; offset + 8 <= bytes.length;) {
    final id = tag(offset);
    final size = header.getUint32(offset + 4, Endian.little);
    final start = offset + 8;
    if (start + size > bytes.length) break;
    if (id == 'fmt ' && size >= 16) {
      stereoPcm =
          header.getUint16(start, Endian.little) == 1 &&
          header.getUint16(start + 2, Endian.little) == 2 &&
          header.getUint32(start + 4, Endian.little) == 48000 &&
          header.getUint16(start + 12, Endian.little) == 4 &&
          header.getUint16(start + 14, Endian.little) == 16;
    }
    if (id == 'data' && stereoPcm && size > 0 && size % 4 == 0) {
      final frames = size ~/ 4;
      final pcm = Uint8List.sublistView(bytes, start, start + size);
      // Match the portable meter: hash the PCM format and frame count as well as the samples.
      final format = ByteData(16)
        ..setUint32(0, 48000, Endian.little)
        ..setUint32(4, 2, Endian.little)
        ..setUint64(8, frames, Endian.little);
      final pcmHash = await sha256
          .bind(Stream.fromIterable([format.buffer.asUint8List(), pcm]))
          .single;
      return {
        'sample_rate': 48000,
        'channels': 2,
        'frames': frames,
        'pcm_layout': 'stereo_lr',
        'sha256': sha256.convert(bytes).toString(),
        'pcm_sha256': pcmHash.toString(),
      };
    }
    offset = start + size + size % 2;
  }
  throw const FormatException('Expected a stereo 48 kHz PCM16 export');
}

Future<Map<String, dynamic>?> measureNativeMaster(
  File file, {
  required String revision,
  required double endBeat,
  required double seconds,
  required AiAgentRenderBudget budget,
}) async {
  if (budget.stopped || await file.length() > 141 * 48000 * 4 + 65536) {
    return null;
  }
  final identity = await compute(_pcmIdentity, await file.readAsBytes());
  if (budget.stopped) return null;
  final done = Completer<Session>();
  final session = await FFmpegKit.executeWithArgumentsAsync(
    [
      '-nostdin',
      '-hide_banner',
      '-nostats',
      '-protocol_whitelist',
      'file,pipe',
      '-f',
      'wav',
      '-i',
      file.path,
      '-vn',
      '-af',
      'ebur128=peak=sample+true:framelog=verbose',
      '-f',
      'null',
      '-',
    ],
    (session) => done.complete(session),
    (_) {},
  );
  final id = session.getSessionId();
  final guard = Timer.periodic(const Duration(milliseconds: 100), (timer) {
    if (budget.stopped && id != null) {
      timer.cancel();
      unawaited(FFmpegKit.cancel(id));
    }
  });
  try {
    final finished = await done.future.timeout(budget.remaining);
    if (budget.stopped || !ReturnCode.isSuccess(await finished.getReturnCode())) {
      return null;
    }
    final log = (await finished.getAllLogsAsString() ?? '')
        .split('Summary:')
        .last;
    double? value(String pattern) {
      final match = RegExp(pattern).firstMatch(log);
      return match == null ? null : double.tryParse(match[1]!);
    }

    final integrated = value(r'\bI:\s+(-?[\d.]+) LUFS');
    final peak = value(r'True peak:\s*Peak:\s+(-?[\d.]+) dBFS');
    final version = await FFmpegKitConfig.getFFmpegVersion();
    if (integrated == null ||
        integrated <= -70 ||
        peak == null ||
        version == null) {
      return null;
    }
    final result = {
      ...identity,
      'version': 'native-wave-audio-1',
      'project_revision': revision,
      'range_beats': [0.0, endBeat],
      'render_config': 'juce_whole_song_master_pcm16_v1',
      'loudness': {
        'evaluator': 'ffmpeg version $version',
        'integrated_lufs': integrated,
        'true_peak_dbtp': peak,
        'sample_peak_dbfs': value(r'Sample peak:\s*Peak:\s+(-?[\d.]+) dBFS'),
      },
    };
    return aiAgentWaveformMatches(
          result,
          revision: revision,
          startBeat: 0.0,
          endBeat: endBeat,
          durationSeconds: seconds,
          sampleRate: 48000,
          wholeSong: true,
        )
        ? result
        : null;
  } finally {
    guard.cancel();
    if (!done.isCompleted && id != null) await FFmpegKit.cancel(id);
  }
}
