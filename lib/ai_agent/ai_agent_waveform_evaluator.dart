import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

/// The debug editor invokes an explicitly configured local tool on its own export.
/// Tool arguments and server frames never supply an executable or a file path.
class AiAgentWaveformEvaluator {
  static const _python = String.fromEnvironment('AI_AGENT_WAVEFORM_PYTHON');
  static const _ffmpeg = String.fromEnvironment('AI_AGENT_WAVEFORM_FFMPEG');
  static const _renderRetention = Duration(minutes: 10);
  static DateTime? _lastPruned;
  static Future<void>? _pruning;

  static Future<Directory> createRenderDirectory(Directory cache) async {
    final root = await Directory(p.join(cache.path, 'ai-agent-waveforms-v1'))
        .create(recursive: true);
    final now = DateTime.now();
    final lastPruned = _lastPruned;
    if (lastPruned == null || now.difference(lastPruned) >= _renderRetention) {
      _lastPruned = now;
      _pruning = _removeExpiredRenders(root, now.subtract(_renderRetention));
    }
    await _pruning;
    return root.createTemp('query-');
  }

  static Future<void> _removeExpiredRenders(
    Directory root,
    DateTime expiration,
  ) async {
    try {
      await for (final entry in root.list(followLinks: false)) {
        if (entry is! Directory ||
            !p.basename(entry.path).startsWith('query-')) {
          continue;
        }
        final stat = await entry.stat();
        if (stat.modified.isBefore(expiration)) {
          await entry.delete(recursive: true);
        }
      }
    } on FileSystemException {
      // Cache cleanup should leave the next render usable.
    }
  }

  static bool enabled(String gateway) {
    final url = Uri.tryParse(gateway);
    return kDebugMode &&
        Platform.isMacOS &&
        url?.scheme == 'ws' &&
        (url?.host == '127.0.0.1' || url?.host == '::1') &&
        _python.startsWith('/') &&
        _ffmpeg.startsWith('/');
  }

  static Future<Map<String, dynamic>?> measure(
    File artifact, {
    required String gateway,
    required String revision,
    required double startBeat,
    required double endBeat,
    required double durationSeconds,
    required int sampleRate,
    required String configuration,
    bool wholeSong = false,
    AiAgentRenderBudget? budget,
  }) async {
    if (!enabled(gateway)) return null;
    if (budget?.stopped == true) return null;
    Process? process;
    Timer? guard;
    try {
      final child = process = await Process.start(
        _python,
        [
          '-I',
          '-m',
          'ai_agent.composer.technical_audio',
          artifact.path,
          '--revision',
          revision,
          '--beats',
          '$startBeat',
          '$endBeat',
          '--ffmpeg',
          _ffmpeg,
          if (wholeSong) ...['--max-seconds', '141'],
        ],
        includeParentEnvironment: false,
        environment: const {
          'PATH': '/usr/bin:/bin',
          'OPENBLAS_NUM_THREADS': '1',
        },
      );
      if (budget != null) {
        guard = Timer.periodic(const Duration(milliseconds: 50), (timer) {
          if (budget.stopped) {
            timer.cancel();
            child.kill();
          }
        });
      }
      final lines = child.stdout.transform(utf8.decoder);
      final response = lines.fold(StringBuffer(), (output, chunk) {
        if (output.length + chunk.length > 24000) {
          child.kill();
          throw const FormatException('Oversized waveform report');
        }
        return output..write(chunk);
      });
      final results =
          await Future.wait<dynamic>([
            child.exitCode,
            child.stderr.drain<void>(),
            response,
          ]).timeout(
            budget == null ? const Duration(seconds: 30) : budget.remaining,
          );
      if (budget?.stopped == true) return null;
      if (results[0] != 0) {
        debugPrint('Local waveform meter failed with exit ${results[0]}.');
        return null;
      }
      final report = jsonDecode(results[2].toString());
      if (report is! Map<String, dynamic> ||
          !aiAgentWaveformMatches(
            report,
            revision: revision,
            startBeat: startBeat,
            endBeat: endBeat,
            durationSeconds: durationSeconds,
            sampleRate: sampleRate,
            wholeSong: wholeSong,
          )) {
        debugPrint(
          'Local waveform meter returned an incompatible render report.',
        );
        return null;
      }
      return {...report, 'render_config': configuration};
    } on Exception catch (error) {
      debugPrint(
        'Local waveform meter could not complete (${error.runtimeType}).',
      );
      return null;
    } finally {
      guard?.cancel();
      if (process != null) {
        process.kill();
        try {
          await process.exitCode.timeout(const Duration(seconds: 2));
        } on TimeoutException {
          process.kill(ProcessSignal.sigkill);
          await process.exitCode;
        }
      }
    }
  }
}

bool aiAgentWaveformMatches(
  Map<String, dynamic> report, {
  required String revision,
  required double startBeat,
  required double endBeat,
  required double durationSeconds,
  required int sampleRate,
  bool wholeSong = false,
}) {
  final range = report['range_beats'];
  final frames = report['frames'];
  final channels = report['channels'];
  final hash = report['sha256'];
  final loudness = report['loudness'];
  return revision.isNotEmpty &&
      sampleRate > 0 &&
      report['version'] == 'native-wave-audio-1' &&
      report['project_revision'] == revision &&
      report['sample_rate'] == sampleRate &&
      (channels == 2 || (!wholeSong && channels == 1)) &&
      range is List &&
      range.length == 2 &&
      range[0] == startBeat &&
      range[1] == endBeat &&
      frames is int &&
      frames > 0 &&
      frames / sampleRate >= durationSeconds - .004 &&
      frames / sampleRate <= durationSeconds + (wholeSong ? 20.004 : .004) &&
      hash is String &&
      RegExp(r'^[a-f0-9]{64}$').hasMatch(hash) &&
      loudness is Map &&
      loudness['evaluator'] is String;
}

/// One deadline covers both the JUCE clone render and its local meter.
class AiAgentRenderBudget {
  AiAgentRenderBudget(this.limit, this.cancelled);

  final Duration limit;
  final bool Function() cancelled;
  final Stopwatch _clock = Stopwatch()..start();

  Duration get remaining => limit - _clock.elapsed;
  bool get stopped => remaining.inMilliseconds <= 0 || cancelled();

  Timer watchNative(File output) {
    final marker = File('${output.path}.cancel');
    return Timer.periodic(const Duration(milliseconds: 50), (timer) {
      if (stopped) {
        timer.cancel();
        // Only touch the private directory owned by the current render.
        try {
          marker.writeAsBytesSync(const [1]);
        } on FileSystemException {
          // The independent native deadline still bounds this render.
        }
      }
    });
  }
}
