import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:mixroom/ai/v3/ai_v3_contract.dart';
import 'package:uuid/uuid.dart';

/// Commands the open editor can already prepare and apply.
List<String> get aiAgentCommands {
  final names = aiV3CommandTypes.toList(growable: false)..sort();
  return names;
}

/// Agent batches are built and checked by the server, so they may carry a
/// whole song's parts. Model-written V3 plans keep the smaller cap.
const int aiAgentMaxBatchBytes = 512000;

const List<String> aiAgentQueries = <String>[
  'analysis.clip',
  'analysis.key_tempo',
  'analysis.master',
  'analysis.overlap',
  'analysis.roles',
  'analysis.rows',
  'clip.notes',
  'effects.catalog',
  'instruments.catalog',
  'library.search',
  'project.snapshot',
];

/// Analysis queries this app answers by rendering and measuring audio. Their
/// results still carry `source: "estimate"` when a render fails.
const List<String> aiAgentMeasuredQueries = <String>[
  'analysis.clip',
  'analysis.master',
  'analysis.rows',
];

/// The chat id on the wire. The saved session id can be longer than the
/// server's 36-character column, so it is hashed into a UUID.
String aiAgentConversationId(String sessionId) =>
    const Uuid().v5(Namespace.url.value, 'mixroom-ai-chat:$sessionId');

/// Messages typed while a turn runs. They are sent in order after it ends.
class AiAgentFollowUps {
  final List<String> _items = <String>[];

  bool get isEmpty => _items.isEmpty;
  int get length => _items.length;

  void add(String text) {
    final trimmed = text.trim();
    if (trimmed.isNotEmpty) _items.add(trimmed);
  }

  String? take() => _items.isEmpty ? null : _items.removeAt(0);

  void clear() => _items.clear();
}

/// The hello manifest. New commands such as project.set_key stay off until
/// the editor has a handler for them.
Map<String, dynamic> aiAgentManifest({
  required String appVersion,
  required String platform,
  String? deviceId,
  required bool canMutate,
  required List<Map<String, dynamic>> instruments,
  required List<Map<String, dynamic>> effects,
  List<String> measuredQueries = aiAgentMeasuredQueries,
}) {
  return <String, dynamic>{
    'schema_version': 'ai_v4_capability_manifest_1',
    'app_version': appVersion,
    'platform': platform,
    if (deviceId != null) 'device_id': deviceId,
    'commands': aiAgentCommands,
    'queries': aiAgentQueries,
    'measured_queries': measuredQueries,
    'renderers': const <String>[],
    'instruments': instruments
        .map(aiAgentInstrument)
        .where((item) => (item['instrument_id'] as String).isNotEmpty)
        .toList(growable: false),
    'effects': effects
        .map(aiAgentEffect)
        .where((item) => (item['effect_id'] as String).isNotEmpty)
        .toList(growable: false),
    'hosted_plugins': const <Object>[],
    'limits': const <String, Object>{
      'max_rows': 64,
      'max_notes_per_command': 256,
      'max_commands_per_batch': 16,
      'max_batch_bytes': aiAgentMaxBatchBytes,
    },
    'access': <String, Object>{
      'can_mutate': canMutate,
      'can_export': canMutate,
      'role': canMutate ? 'owner' : 'viewer',
    },
  };
}

Map<String, dynamic> aiAgentInstrument(Map<String, dynamic> raw) {
  final id = raw['instrument_id']?.toString().trim() ?? '';
  final ranges = <List<int>>[];
  final rawRanges = raw['playable_pitch_ranges'];
  if (rawRanges is List) {
    for (final range in rawRanges.whereType<Map>()) {
      final low = range['low'];
      final high = range['high'];
      if (low is int && high is int) ranges.add(<int>[low, high]);
    }
  }
  final noteNames = raw['note_names'];
  return <String, dynamic>{
    'instrument_id': id,
    'name': (raw['name']?.toString().trim().isNotEmpty ?? false)
        ? raw['name'].toString().trim()
        : id,
    'kind': id.startsWith('sfz.') ? 'sfz' : 'builtin',
    if ((raw['description']?.toString().trim() ?? '').isNotEmpty)
      'description': raw['description'].toString().trim(),
    if (ranges.isNotEmpty) 'playable_pitch_ranges': ranges,
    if (noteNames is Map && noteNames.isNotEmpty)
      'note_names': <String, String>{
        for (final entry in noteNames.entries)
          entry.key.toString(): entry.value.toString(),
      },
  };
}

Map<String, dynamic> aiAgentEffect(Map<String, dynamic> raw) {
  final parameters = <Map<String, dynamic>>[];
  final rawParameters = raw['parameters'];
  if (rawParameters is List) {
    for (final parameter in rawParameters.whereType<Map>()) {
      final id = parameter['parameter_id']?.toString().trim() ?? '';
      if (id.isEmpty) continue;
      parameters.add(<String, dynamic>{
        'parameter_id': id,
        'range': const <num>[0, 1],
      });
    }
  }
  return <String, dynamic>{
    'effect_id': raw['effect_id']?.toString() ?? '',
    if ((raw['name']?.toString().trim() ?? '').isNotEmpty)
      'name': raw['name'].toString().trim(),
    'parameters': parameters,
  };
}

String? unsupportedAgentCommand(List<Map<String, dynamic>> commands) {
  for (final command in commands) {
    final name = command['name']?.toString() ?? '';
    if (!aiV3CommandTypes.contains(name)) return name;
  }
  return null;
}

/// The editor's command contract requires a velocity on every note.
Map<String, dynamic> aiAgentAdaptCommand(Map<String, dynamic> command) {
  final args = Map<String, dynamic>.from(
    command['args'] as Map? ?? const <String, dynamic>{},
  );
  final notes = args['notes'];
  if (notes is List) {
    args['notes'] = notes
        .whereType<Map>()
        .map((raw) {
          final note = Map<String, dynamic>.from(raw);
          final pitch = _wholeInt(note['pitch']);
          if (pitch != null) note['pitch'] = pitch;
          note['velocity'] = note['velocity'] is num ? note['velocity'] : 0.8;
          note.removeWhere(
            (key, _) => !const <String>{
              'pitch',
              'start_beat',
              'length_beats',
              'velocity',
            }.contains(key),
          );
          return note;
        })
        .toList(growable: false);
  }
  return <String, dynamic>{
    'command_id': command['command_id']?.toString() ?? '',
    'type': command['name']?.toString() ?? '',
    'arguments': args,
  };
}

AiV3Plan aiAgentPlan({
  required List<Map<String, dynamic>> commands,
  required String label,
}) {
  final message = label.trim().isEmpty ? 'Apply the changes.' : label.trim();
  return AiV3Plan.fromJson(<String, dynamic>{
    'schema_version': aiV3PlanVersion,
    'outcome': 'plan',
    'user_message': message,
    'commands': commands.map(aiAgentAdaptCommand).toList(growable: false),
    'question_options': const <String>[],
  }, maxSerializedBytes: aiAgentMaxBatchBytes);
}

Map<String, dynamic> aiAgentSnapshot(Map<String, dynamic> context) {
  final project = context['project'] is Map
      ? Map<String, dynamic>.from(context['project'] as Map)
      : const <String, dynamic>{};
  final rows = <Map<String, dynamic>>[];
  for (final raw in (context['rows'] as List? ?? const <Object>[])) {
    if (raw is! Map) continue;
    final row = Map<String, dynamic>.from(raw);
    if (row['row_id'] is! int) continue;
    final pan = row['pan_signed'];
    final groupId = row['group_id']?.toString().trim() ?? '';
    rows.add(<String, dynamic>{
      'row_id': row['row_id'],
      'name': row['name']?.toString() ?? '',
      'kind': row['lane_kind'] == 'instrument' ? 'midi' : 'audio',
      if ((row['instrument_id']?.toString().trim() ?? '').isNotEmpty)
        'instrument_id': row['instrument_id'].toString().trim(),
      'gain_db': (row['gain_db'] as num?)?.toDouble() ?? 0,
      if (pan is num && pan.isFinite)
        'pan': double.parse(pan.toStringAsFixed(3)),
      'muted': row['muted'] == true,
      'soloed': row['soloed'] == true,
      'role': aiAgentRole(row),
      'role_source': aiAgentRoleSource(row),
      if (groupId.isNotEmpty) 'group_id': groupId,
      'effects': <Map<String, dynamic>>[
        for (final effect
            in (row['effects'] as List? ?? const <Object>[]).whereType<Map>())
          <String, dynamic>{
            'effect_instance_id': effect['effect_instance_id']?.toString(),
            'effect_id': effect['effect_id']?.toString(),
            if ((effect['display_name']?.toString().trim() ?? '').isNotEmpty)
              'name': effect['display_name'].toString().trim(),
            'bypassed': effect['bypassed'] == true,
          },
      ],
      if (row['automation_targets'] is List)
        'automation_targets': row['automation_targets'],
    });
  }
  final clips = <Map<String, dynamic>>[];
  for (final raw in (context['clips'] as List? ?? const <Object>[])) {
    if (raw is! Map) continue;
    final clip = Map<String, dynamic>.from(raw);
    final kind = clip['kind']?.toString().toLowerCase() ?? '';
    clips.add(<String, dynamic>{
      'clip_id': clip['clip_id']?.toString() ?? '',
      'row_id': clip['row_id'],
      'kind': kind.contains('midi') ? 'midi' : 'audio',
      if ((clip['instrument_id']?.toString().trim() ?? '').isNotEmpty)
        'instrument_id': clip['instrument_id'].toString().trim(),
      'name': clip['name']?.toString() ?? '',
      'start_beat': (clip['start_beat'] as num?)?.toDouble() ?? 0,
      'length_beats': (clip['length_beats'] as num?)?.toDouble() ?? 0,
      if (kind.contains('midi'))
        'note_count': (clip['midi_notes'] as List?)?.length ?? 0,
      if (clip['midi_notes'] is List) 'midi_notes': clip['midi_notes'],
    });
  }
  final groups = <Map<String, dynamic>>[
    for (final group
        in (context['groups'] as List? ?? const <Object>[]).whereType<Map>())
      if ((group['group_id']?.toString().trim() ?? '').isNotEmpty)
        <String, dynamic>{
          'group_id': group['group_id'].toString().trim(),
          'name': group['name']?.toString() ?? '',
          'row_ids': (group['member_row_ids'] as List? ?? const <Object>[])
              .whereType<int>()
              .toList(growable: false),
          'gain_db': (group['gain_db'] as num?)?.toDouble() ?? 0,
          'muted': group['muted'] == true,
          'soloed': group['soloed'] == true,
        },
  ];
  final playhead = project['playhead_beat'];
  final key = _projectKey(project);
  return <String, dynamic>{
    'state_digest': context['state_digest']?.toString() ?? '',
    'project': <String, dynamic>{
      'project_id': project['project_id']?.toString() ?? 'local',
      'tempo_bpm': (project['bpm'] as num?)?.toDouble() ?? 120,
      'key': key.label,
      'key_source': key.source,
      'meter': <String, int>{
        'numerator': (project['beats_per_bar'] as num?)?.toInt() ?? 4,
        'denominator': (project['beat_unit'] as num?)?.toInt() ?? 4,
      },
      if (playhead is num && playhead.isFinite)
        'playhead_beat': playhead.toDouble(),
    },
    'selection': _agentSelection(context['selection'], rows, clips),
    'rows': rows,
    'clips': clips,
    'groups': groups,
  };
}

/// The V3 selection as stable ids, primary clip first. Ids that are not in
/// this snapshot are dropped.
Map<String, dynamic> _agentSelection(
  Object? raw,
  List<Map<String, dynamic>> rows,
  List<Map<String, dynamic>> clips,
) {
  final selection = raw is Map ? raw : const <String, dynamic>{};
  final rowIds = <Object?>{for (final row in rows) row['row_id']};
  final clipIds = <Object?>{for (final clip in clips) clip['clip_id']};
  final row = selection['selected_row_id'];
  final orderedClips = <String>[];
  for (final id in <Object?>[
    selection['primary_selected_clip_id'],
    ...(selection['selected_clip_ids'] as List? ?? const <Object?>[]),
  ]) {
    if (id is String && clipIds.contains(id) && !orderedClips.contains(id)) {
      orderedClips.add(id);
    }
  }
  return <String, dynamic>{
    'row_ids': <int>[if (row is int && rowIds.contains(row)) row],
    'clip_ids': orderedClips,
  };
}

/// What the user had selected when they sent a message, as stable ids.
Map<String, dynamic>? aiAgentMessageSelection({
  int? rowId,
  List<String> clipIds = const <String>[],
  double? playheadBeat,
}) {
  final clips = <String>[];
  for (final id in clipIds) {
    final trimmed = id.trim();
    if (trimmed.isNotEmpty && !clips.contains(trimmed)) clips.add(trimmed);
  }
  if (rowId == null && clips.isEmpty) return null;
  return <String, dynamic>{
    'row_ids': <int>[if (rowId != null) rowId],
    'clip_ids': clips,
    if (playheadBeat != null && playheadBeat.isFinite && playheadBeat >= 0)
      'playhead_beat': playheadBeat,
  };
}

Object aiAgentQueryResult(
  Map<String, dynamic> context,
  String name,
  Map<String, dynamic> args,
) {
  final snapshot = aiAgentSnapshot(context);
  switch (name) {
    case 'project.snapshot':
      return snapshot;
    case 'analysis.rows':
      return <String, dynamic>{
        'rows': [
          for (final raw in (snapshot['rows'] as List).whereType<Map>())
            () {
              final row = Map<String, dynamic>.from(raw);
              return <String, dynamic>{
                'row_id': row['row_id'],
                'name': row['name'],
                'role': row['role'],
                'gain_db': row['gain_db'],
                'analysis': _analysis(row),
              };
            }(),
        ],
        'overlap_matrix': _overlapMatrix(context),
        'state_digest': snapshot['state_digest'],
      };
    case 'analysis.overlap':
      final matrix = _overlapMatrix(context);
      final rowIds = context['overlap_row_ids'] is List
          ? (context['overlap_row_ids'] as List)
          : const <Object>[];
      return <String, dynamic>{
        'rows': <Map<String, dynamic>>[
          for (var index = 0; index < matrix.length; index++)
            <String, dynamic>{
              'row_id': index < rowIds.length && rowIds[index] is int
                  ? rowIds[index]
                  : index,
              'overlap': matrix[index],
            },
        ],
        'overlap_matrix': matrix,
      };
    case 'analysis.roles':
      return <String, dynamic>{
        'rows': [
          for (final row in (snapshot['rows'] as List).cast<Map>())
            <String, dynamic>{
              'row_id': row['row_id'],
              'role': row['role'],
              'source': row['role_source'],
            },
        ],
      };
    case 'analysis.key_tempo':
      final project = snapshot['project'] as Map<String, dynamic>;
      final raw = context['project'] is Map
          ? Map<String, dynamic>.from(context['project'] as Map)
          : const <String, dynamic>{};
      final recorded = _projectKey(raw);
      final label = recorded.label;
      final key = label == null ? null : _splitKey(label);
      return <String, dynamic>{
        'key': <String, Object?>{
          'tonic': key?.$1,
          'mode': key?.$2,
          'source': recorded.source,
          'confidence': recorded.confidence,
        },
        'tempo': <String, Object>{
          'bpm': project['tempo_bpm'],
          'source': 'project',
          'confidence': 1,
        },
      };
    case 'effects.catalog':
      final catalog = context['effects'];
      if (catalog is! List) return const <Map<String, dynamic>>[];
      return catalog
          .whereType<Map>()
          .map((item) => aiAgentEffect(Map<String, dynamic>.from(item)))
          .where((item) => (item['effect_id'] as String).isNotEmpty)
          .toList(growable: false);
    case 'analysis.master':
      final rows = (snapshot['rows'] as List).cast<Map<String, dynamic>>();
      final lufs = _masterLufs(rows);
      return <String, dynamic>{
        'analysis': <String, Object>{
          'integrated_lufs_est': lufs,
          'true_peak_dbfs': lufs <= -70 ? -70 : math.min(-0.1, lufs + 10),
          'source': 'estimate',
        },
      };
    case 'analysis.clip':
      final clipId = args['clip_id']?.toString() ?? '';
      Map<String, dynamic>? found;
      for (final item in (snapshot['clips'] as List).whereType<Map>()) {
        if (item['clip_id'] == clipId) {
          found = Map<String, dynamic>.from(item);
          break;
        }
      }
      if (found == null) throw const AiAgentQueryException('no such clip');
      Map<String, dynamic> row = const <String, dynamic>{
        'role': 'other',
        'gain_db': 0,
      };
      for (final item in (snapshot['rows'] as List).whereType<Map>()) {
        if (item['row_id'] == found['row_id']) {
          row = Map<String, dynamic>.from(item);
          break;
        }
      }
      return _analysis(row);
    case 'clip.notes':
      final clipId = args['clip_id']?.toString() ?? '';
      final clips = (snapshot['clips'] as List).whereType<Map>();
      final found = clips.where((item) => item['clip_id'] == clipId);
      if (found.isEmpty || found.first['kind'] != 'midi') {
        throw const AiAgentQueryException('no such MIDI clip');
      }
      final clip = found.first;
      return <String, dynamic>{
        'clip_id': clipId,
        'length_beats': clip['length_beats'],
        'notes': clip['midi_notes'] ?? const <Object>[],
      };
    case 'library.search':
      return aiAgentLibrarySearch(
        rolePaths: _rolePaths(context['library_role_paths']),
        role: args['role']?.toString(),
        bpmMin: args['bpm_min'] as num?,
        bpmMax: args['bpm_max'] as num?,
        tags: (args['tags'] as List? ?? const <Object>[])
            .map((tag) => tag.toString().toLowerCase())
            .where((tag) => tag.isNotEmpty)
            .toList(growable: false),
        query: args['query']?.toString(),
        limit: (args['limit'] as num?)?.toInt() ?? 10,
      );
    case 'instruments.catalog':
      final catalog = context['instrument_catalog'];
      if (catalog is! List) return const <Map<String, dynamic>>[];
      return catalog
          .whereType<Map>()
          .map((item) => aiAgentInstrument(Map<String, dynamic>.from(item)))
          .toList(growable: false);
    default:
      throw AiAgentQueryException('unknown query $name');
  }
}

class AiAgentQueryException implements Exception {
  const AiAgentQueryException(this.message);
  final String message;

  @override
  String toString() => message;
}

String aiAgentRole(Map<String, dynamic> row) {
  const known = <String>{'vocals', 'drums', 'bass', 'guitar', 'synth', 'other'};
  final override = row['role_override']?.toString().trim().toLowerCase() ?? '';
  if (known.contains(override)) return override;
  final top = row['top_role']?.toString().trim().toLowerCase() ?? '';
  if (known.contains(top)) return top;
  final name = '${row['name']} ${row['instrument_id']}'.toLowerCase();
  if (name.contains('drum') || name.contains('kit')) return 'drums';
  if (name.contains('bass')) return 'bass';
  if (name.contains('vocal') || name.contains('vox')) return 'vocals';
  if (name.contains('guitar')) return 'guitar';
  if (row['lane_kind'] == 'instrument' || row['kind'] == 'midi') {
    return 'synth';
  }
  return 'other';
}

/// Where [aiAgentRole] got its answer: the user's override, the editor's
/// audio analysis, or a guess from the row name and instrument.
String aiAgentRoleSource(Map<String, dynamic> row) {
  const known = <String>{'vocals', 'drums', 'bass', 'guitar', 'synth', 'other'};
  final override = row['role_override']?.toString().trim().toLowerCase() ?? '';
  if (known.contains(override)) return 'override';
  final top = row['top_role']?.toString().trim().toLowerCase() ?? '';
  if (known.contains(top)) return 'analysis';
  return 'name';
}

Map<String, dynamic> aiAgentChoiceAnswer(
  Map<String, dynamic> frame,
  String text, {
  bool cancelled = false,
}) {
  if (cancelled || text.trim().isEmpty) {
    return const <String, dynamic>{'kind': 'cancel'};
  }
  final options = (frame['options'] as List? ?? const <Object>[])
      .whereType<Map>()
      .map((option) => Map<String, dynamic>.from(option))
      .toList(growable: false);
  final matched = _optionId(options, text);
  final kind = frame['kind']?.toString() ?? '';
  if (kind == 'approve_plan') {
    if (matched == 'approve') {
      return const <String, dynamic>{'kind': 'approval', 'approved': true};
    }
    if (matched == 'cancel') return const <String, dynamic>{'kind': 'cancel'};
    if (matched == 'edit') {
      return const <String, dynamic>{
        'kind': 'approval',
        'approved': false,
        'edits': 'Change it',
      };
    }
    return <String, dynamic>{
      'kind': 'approval',
      'approved': false,
      'edits': text.trim(),
    };
  }
  if (matched != null) {
    return <String, dynamic>{'kind': 'option', 'option_id': matched};
  }
  return <String, dynamic>{'kind': 'text', 'text': text.trim()};
}

String aiAgentQuestionText(Map<String, dynamic> frame) {
  final prompt = frame['prompt']?.toString().trim() ?? '';
  final plan = frame['plan'];
  if (plan is! Map) return prompt;
  final sections = plan['sections'];
  if (sections is! List || sections.isEmpty) return prompt;
  final lines = <String>[prompt, ''];
  for (final section in sections.whereType<Map>().take(8)) {
    final name = section['name']?.toString().trim() ?? 'Section';
    final parts = section['parts'];
    final roles = parts is List
        ? parts
              .whereType<Map>()
              .map((part) => part['role']?.toString().trim() ?? '')
              .where((role) => role.isNotEmpty)
              .join(', ')
        : '';
    lines.add(roles.isEmpty ? name : '$name: $roles');
  }
  return lines.join('\n');
}

List<String> aiAgentOptionLabels(Map<String, dynamic> frame) {
  return (frame['options'] as List? ?? const <Object>[])
      .whereType<Map>()
      .map((option) => option['label']?.toString().trim() ?? '')
      .where((label) => label.isNotEmpty)
      .toList(growable: false);
}

Map<String, dynamic> aiAgentCommandResult({
  required String batchId,
  required bool ok,
  required String stateDigest,
  List<Map<String, dynamic>> receipts = const <Map<String, dynamic>>[],
  String? failedCommandId,
  bool rolledBack = false,
  bool userDeclined = false,
  bool duplicate = false,
  String? errorCode,
  String? errorMessage,
  bool retryable = false,
}) {
  return <String, dynamic>{
    'type': 'command.result',
    'v': 1,
    'batch_id': batchId,
    'ok': ok,
    'receipts': receipts,
    'state_digest': stateDigest,
    if (failedCommandId != null || !ok) 'failed_command_id': failedCommandId,
    if (!ok) 'rolled_back': rolledBack,
    if (userDeclined) 'user_declined': true,
    if (duplicate) 'duplicate': true,
    if (!ok && errorCode != null)
      'error': <String, Object>{
        'code': errorCode,
        'message': errorMessage ?? errorCode,
        'retryable': retryable,
      },
  };
}

List<Map<String, dynamic>> aiAgentReceipts({
  required List<Map<String, dynamic>> commands,
  required bool ok,
  required List<Map<String, dynamic>> observed,
  String? errorCode,
  String? errorMessage,
}) {
  final clips = <String, String>{};
  final rows = <String, int>{};
  for (final item in observed) {
    final commandId = item['producer_command_id']?.toString() ?? '';
    if (commandId.isEmpty) continue;
    final clipId = item['runtime_clip_id']?.toString() ?? '';
    if (item['kind'] == 'midi_clip_created' && clipId.isNotEmpty) {
      clips[commandId] = clipId;
    }
    final rowId = item['runtime_row_id'];
    if (rowId is int) rows[commandId] = rowId;
  }
  return <Map<String, dynamic>>[
    for (final command in commands)
      <String, dynamic>{
        'command_id': command['command_id']?.toString() ?? '',
        'ok': ok,
        if (ok)
          'outputs': <String, Object>{
            if (clips[command['command_id']] != null)
              'midi_clip': clips[command['command_id']]!,
            if (rows[command['command_id']] != null)
              'row': rows[command['command_id']]!,
          },
        if (ok) 'readback': const <String, Object>{},
        if (!ok)
          'error': <String, Object>{
            'code': errorCode ?? 'apply_failed',
            'message': errorMessage ?? 'the change was not applied',
            'retryable': false,
          },
      },
  ];
}

int? _wholeInt(Object? value) {
  if (value is int) return value;
  if (value is double && value == value.roundToDouble()) return value.toInt();
  return null;
}

/// The key the project records, or the editor's estimate of it. A project
/// with neither reports a null key with source `unset`.
({String? label, String source, double? confidence}) _projectKey(
  Map<String, dynamic> project,
) {
  final key = project['key']?.toString().trim() ?? '';
  if (key.isNotEmpty && key != 'null') {
    return (label: key, source: 'project', confidence: 1.0);
  }
  final estimated = project['estimated_key'];
  if (estimated is String && estimated.trim().isNotEmpty) {
    return (label: estimated.trim(), source: 'estimate', confidence: null);
  }
  if (estimated is Map) {
    final tonic = estimated['tonic']?.toString().trim() ?? '';
    final mode = estimated['mode']?.toString().trim() ?? '';
    final confidence = estimated['confidence'];
    if (tonic.isNotEmpty) {
      return (
        label: mode.isEmpty ? tonic : '$tonic $mode',
        source: 'estimate',
        confidence: confidence is num ? confidence.toDouble() : null,
      );
    }
  }
  return (label: null, source: 'unset', confidence: null);
}

(String, String) _splitKey(String label) {
  final parts = label.trim().split(RegExp(r'\s+'));
  final tonic = parts.isEmpty || parts.first.isEmpty ? 'C' : parts.first;
  final mode = label.toLowerCase().contains('min') ? 'minor' : 'major';
  return (tonic, mode);
}

String? _optionId(List<Map<String, dynamic>> options, String text) {
  final lower = text.trim().toLowerCase();
  for (final option in options) {
    final id = option['option_id']?.toString() ?? '';
    final label = option['label']?.toString().trim().toLowerCase() ?? '';
    if (id.isEmpty) continue;
    if (lower == label || lower == id.toLowerCase()) return id;
  }
  return null;
}

Map<String, dynamic> _analysis(Map<String, dynamic> row) {
  final role = row['role']?.toString() ?? aiAgentRole(row);
  final gain = (row['gain_db'] as num?)?.toDouble() ?? 0;
  final base = switch (role) {
    'drums' => -16.0,
    'bass' => -18.0,
    'vocals' => -17.0,
    'synth' => -20.0,
    _ => -21.0,
  };
  final lufs = base + gain;
  return <String, dynamic>{
    'integrated_lufs_est': double.parse(lufs.toStringAsFixed(2)),
    'true_peak_dbfs': double.parse(
      math.min(-0.1, lufs + 12).toStringAsFixed(2),
    ),
    'source': 'estimate',
  };
}

List<List<int>> _overlapMatrix(Map<String, dynamic> context) {
  final raw = context['overlap_matrix'];
  if (raw is! List) return const <List<int>>[];
  return <List<int>>[
    for (final row in raw)
      if (row is List)
        <int>[
          for (final cell in row)
            if (cell is num) cell.toInt() else 0,
        ],
  ];
}

Map<String, List<String>> _rolePaths(Object? raw) {
  if (raw is! Map) return const <String, List<String>>{};
  return <String, List<String>>{
    for (final entry in raw.entries)
      entry.key.toString(): (entry.value is List)
          ? (entry.value as List)
                .map((path) => path.toString())
                .where((path) => path.isNotEmpty)
                .toList(growable: false)
          : const <String>[],
  };
}

/// Filter the editor's role index. BPM is read from the path when it is tagged.
List<Map<String, dynamic>> aiAgentLibrarySearch({
  required Map<String, List<String>> rolePaths,
  String? role,
  num? bpmMin,
  num? bpmMax,
  List<String> tags = const <String>[],
  String? query,
  int limit = 10,
}) {
  final wantedRole = role?.trim().toLowerCase();
  final needle = query?.trim().toLowerCase() ?? '';
  final assets = <Map<String, dynamic>>[];
  final roles = rolePaths.keys.toList()..sort();
  for (final itemRole in roles) {
    if (wantedRole != null &&
        wantedRole.isNotEmpty &&
        wantedRole != 'null' &&
        itemRole != wantedRole) {
      continue;
    }
    for (final path in rolePaths[itemRole] ?? const <String>[]) {
      final name = path.split('/').last;
      final bpm = _bpmInPath(path);
      if (bpmMin != null && bpm != null && bpm < bpmMin) continue;
      if (bpmMax != null && bpm != null && bpm > bpmMax) continue;
      final haystack = '$itemRole $path'.toLowerCase();
      if (needle.isNotEmpty && needle != 'null' && !haystack.contains(needle)) {
        continue;
      }
      if (tags.any((tag) => tag.isNotEmpty && !haystack.contains(tag))) {
        continue;
      }
      assets.add(<String, dynamic>{
        'asset_id': path,
        'name': name,
        'role': itemRole,
        if (bpm != null) 'bpm': bpm,
        'tags': tags
            .where((tag) => haystack.contains(tag))
            .toList(growable: false),
      });
      if (assets.length >= limit) return assets;
    }
  }
  return assets;
}

/// Token and phase frames. A batch or a question must not hold these back.
/// Cuts an export clip snapshot to the window [startSec, endSec). The offline
/// render ends at the last live clip, so a loudness check renders only the
/// window instead of the whole song.
String aiAgentWindowClipSnapshot(
  String snapshotJson, {
  required double startSec,
  required double endSec,
}) {
  final decoded = jsonDecode(snapshotJson);
  if (decoded is! List || endSec <= startSec) return snapshotJson;
  final clips = <Map<String, dynamic>>[];
  for (final item in decoded.whereType<Map>()) {
    final clip = Map<String, dynamic>.from(item);
    final start = (clip['startSec'] as num?)?.toDouble() ?? 0;
    final length = (clip['lengthSec'] as num?)?.toDouble() ?? 0;
    if (start >= endSec || start + length <= startSec) {
      clip['alive'] = false;
    } else if (start + length > endSec) {
      clip['lengthSec'] = endSec - start;
      clip['fadeOutSec'] = 0.0;
    }
    clips.add(clip);
  }
  return jsonEncode(clips);
}

bool aiAgentFrameIsLive(String type) =>
    type == 'assistant.delta' || type == 'run.status' || type == 'ping';

/// Fires [onIdle] only after the server has been silent for [limit] during a
/// turn. Time spent in [hold] (the user answering, the editor rendering or
/// applying) does not count, so a long build that keeps reporting never trips it.
class AiAgentIdleWatchdog {
  AiAgentIdleWatchdog({required this.limit, required this.onIdle});

  final Duration limit;
  final void Function() onIdle;
  Timer? _timer;
  int _held = 0;
  bool _armed = false;

  void start() {
    _armed = true;
    _reset();
  }

  void stop() {
    _armed = false;
    _reset();
  }

  void touch() => _reset();

  Future<T> hold<T>(Future<T> Function() work) async {
    _held++;
    _reset();
    try {
      return await work();
    } finally {
      _held = math.max(0, _held - 1);
      _reset();
    }
  }

  void _reset() {
    _timer?.cancel();
    _timer = null;
    if (!_armed || _held > 0) return;
    _timer = Timer(limit, () {
      _armed = false;
      onIdle();
    });
  }
}

/// Serializes replies that the worker is waiting on, and lets live frames through.
class AiAgentInboundQueue {
  Future<void> _chain = Future<void>.value();
  int _pending = 0;

  bool add(
    String type,
    Future<void> Function() handle, {
    void Function(Object error, StackTrace stack)? onError,
  }) {
    if (aiAgentFrameIsLive(type)) {
      unawaited(_run(handle, onError));
      return true;
    }
    if (_pending >= 64) return false;
    _pending++;
    _chain = _chain.then((_) async {
      try {
        await _run(handle, onError);
      } finally {
        _pending--;
      }
    });
    return true;
  }

  Future<void> _run(
    Future<void> Function() handle,
    void Function(Object error, StackTrace stack)? onError,
  ) async {
    try {
      await handle();
    } catch (error, stack) {
      onError?.call(error, stack);
    }
  }
}

int? _bpmInPath(String path) {
  final match = RegExp(
    r'(?:^|[^\d])(\d{2,3})\s*bpm',
    caseSensitive: false,
  ).firstMatch(path);
  if (match == null) return null;
  return int.tryParse(match.group(1)!);
}

double _masterLufs(List<Map<String, dynamic>> rows) {
  var linear = 0.0;
  for (final row in rows) {
    if (row['muted'] == true) continue;
    final lufs = (_analysis(row)['integrated_lufs_est'] as num).toDouble();
    linear += math.pow(10, lufs / 10).toDouble();
  }
  if (linear <= 0) return -70;
  return double.parse((10 * math.log(linear) / math.ln10).toStringAsFixed(2));
}
