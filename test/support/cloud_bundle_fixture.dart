import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:mixroom/helpers/project_compatibility_service.dart';

Uint8List cloudToneWav({
  Duration duration = const Duration(milliseconds: 50),
  double frequencyHz = 440,
  double amplitude = 8000 / 32767,
}) {
  final samples = (duration.inMicroseconds * 48000 / 1000000).round();
  final bytes = Uint8List(44 + samples * 2);
  final data = ByteData.sublistView(bytes);
  void ascii(int offset, String text) {
    for (var i = 0; i < text.length; i++) {
      data.setUint8(offset + i, text.codeUnitAt(i));
    }
  }

  ascii(0, 'RIFF');
  data.setUint32(4, bytes.length - 8, Endian.little);
  ascii(8, 'WAVE');
  ascii(12, 'fmt ');
  data.setUint32(16, 16, Endian.little);
  data.setUint16(20, 1, Endian.little);
  data.setUint16(22, 1, Endian.little);
  data.setUint32(24, 48000, Endian.little);
  data.setUint32(28, 96000, Endian.little);
  data.setUint16(32, 2, Endian.little);
  data.setUint16(34, 16, Endian.little);
  ascii(36, 'data');
  data.setUint32(40, samples * 2, Endian.little);
  for (var i = 0; i < samples; i++) {
    data.setInt16(
      44 + i * 2,
      (math.sin(2 * math.pi * frequencyHz * i / 48000) * amplitude * 32767)
          .round(),
      Endian.little,
    );
  }
  return bytes;
}

Future<File> createCloudBundle(
  Directory root, {
  String label = 'First revision',
  bool plugin = false,
  bool builtInEffect = false,
  bool compatible = false,
  bool stale = false,
  bool missingMidiRender = false,
  Duration duration = const Duration(milliseconds: 50),
  double frequencyHz = 440,
  double amplitude = 8000 / 32767,
  Map<String, dynamic>? projectTemplate,
}) async {
  final source = Directory('${root.path}/source_$label');
  await Directory('${source.path}/audio').create(recursive: true);
  final wav = cloudToneWav(
    duration: duration,
    frequencyHz: frequencyHz,
    amplitude: amplitude,
  );
  await File('${source.path}/audio/tone.wav').writeAsBytes(wav);
  final json = <String, dynamic>{
    if (projectTemplate != null)
      ...jsonDecode(jsonEncode(projectTemplate)) as Map<String, dynamic>,
    'version': projectTemplate?['version'] ?? 1,
    'projectId': 'source-id',
    'name': 'Owner Original',
    'createdAt': 1,
    'tempoBpm': projectTemplate == null ? 120 : 120.0,
    'tracks': [
      {
        if (projectTemplate != null)
          ...((projectTemplate['tracks'] as List).first as Map)
              .cast<String, dynamic>(),
        'fileName': 'tone.wav',
        'clipType': 'audio',
        'clipId': 'clip-1',
        'rowIndex': 0,
        'label': label,
        'offset': 0.0,
        'trimStartMs': 0,
        'trimEndMs': duration.inMilliseconds,
      },
      if (missingMidiRender)
        {
          'fileName': 'saved-midi-placeholder.wav',
          'clipType': 'midi',
          'clipId': 'saved-midi-1',
          'rowIndex': 1,
          'label': 'Saved synth',
          'offset': 0.0,
          'trimStartMs': 0,
          'trimEndMs': duration.inMilliseconds,
          'sourceTempoBpm': 120.0,
          'instrumentId': 'mixroom.basic_synth',
          'instrumentName': 'Basic Synth',
          'instrumentParams': <String, double>{},
          'midiNotes': [
            {'id': 'saved-note-1', 'pitch': 60, 'startBeat': 0.0,
              'lengthBeats': 1.0, 'velocity': 0.5},
          ],
        },
    ],
    'master': {
      if (projectTemplate != null)
        ...(projectTemplate['master'] as Map).cast<String, dynamic>(),
      'gain': (projectTemplate?['master'] as Map?)?['gain'] ?? 1.0,
      'pan': (projectTemplate?['master'] as Map?)?['pan'] ?? 0.5,
      'effects': {
        'effects': [
          if (builtInEffect)
            {
              'effectId': 'EQ Parametric',
              'displayName': 'EQ Parametric',
              'pluginOrigin': 'builtin',
              'bypassed': false,
              'params': <String, dynamic>{},
            },
          if (plugin)
            {
              'effectId': 'AudioUnit:Effects:com.acme.limiter',
              'displayName': 'Acme Limiter',
              'pluginOrigin': 'third_party',
              'pluginState': 'canonical-plugin-state',
            },
        ],
      },
    },
  };
  await File('${source.path}/project.json').writeAsString(jsonEncode(json));
  if (compatible) {
    await Directory('${source.path}/compatibility/audio').create(recursive: true);
    await File('${source.path}/compatibility/audio/master.wav').writeAsBytes(wav);
    final dependencies = ProjectCompatibilityService.inspect(json).dependencies;
    final artifacts = <ProjectCompatibilityArtifact>[];
    for (final dependency in dependencies) {
      const fileName = 'compatibility/audio/master.wav';
      await Directory('${source.path}/compatibility/audio')
          .create(recursive: true);
      await File('${source.path}/$fileName').writeAsBytes(wav);
      artifacts.add(
        ProjectCompatibilityArtifact(
          dependencyKey: dependency.key,
          fileName: fileName,
          fingerprint: ProjectCompatibilityService.artifactFingerprint(
            json,
            dependency,
          ),
        ),
      );
    }
    await ProjectCompatibilityService.writeCompatibleCopy(
      projectDir: source,
      sourceProject: json,
      artifacts: artifacts,
      referenceMixFileName: 'compatibility/audio/master.wav',
    );
    if (stale) {
      json['tempoBpm'] = 135;
      await File('${source.path}/project.json').writeAsString(jsonEncode(json));
    }
  }
  final archive = Archive();
  await for (final entry in source.list(recursive: true)) {
    if (entry is! File) continue;
    final bytes = await entry.readAsBytes();
    archive.addFile(
      ArchiveFile(
        entry.path.substring(source.path.length + 1),
        bytes.length,
        bytes,
      ),
    );
  }
  return File('${root.path}/$label.mixroom')
    ..writeAsBytesSync(ZipEncoder().encode(archive));
}
