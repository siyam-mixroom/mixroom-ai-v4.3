import 'package:mixroom/ai/v3/ai_v3_contract.dart';

import 'ai_agent_contract.g.dart';

// V4 dispatch uses the shared prepared-action executor. This adapter is the
// boundary for its legacy plan representation.
const int aiAgentMaxReplacementNotes = 2048;
const int aiAgentMaxBatchBytes = 512000;

final List<String> aiAgentCommands = List.unmodifiable(
  aiAgentPreparedCommands.where(aiV3CommandTypes.contains),
);

String? unsupportedAgentCommand(List<Map<String, dynamic>> commands) {
  for (final command in commands) {
    final name = command['name']?.toString() ?? '';
    if (!aiAgentCommands.contains(name) &&
        !aiAgentWholeSongPeakCommands.contains(name))
      return name;
  }
  return null;
}

/// The editor's command contract requires a velocity on every note.
Map<String, dynamic> aiAgentAdaptCommand(Map<String, dynamic> command) {
  final args = Map<String, dynamic>.from(
    command['args'] as Map? ?? const <String, dynamic>{},
  );
  if (command['name'] == 'project.set_master_gain_db') {
    args.remove('candidate_fingerprint');
  }
  final notes = args['notes'];
  if (command['name'] == 'midi.replace_notes' && notes is List &&
      notes.length > aiAgentMaxReplacementNotes) {
    throw const AiV3ContractException('agent_midi_replacement_too_large');
  }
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
  return AiV3Plan.fromJson(
    <String, dynamic>{
      'schema_version': aiV3PlanVersion,
      'outcome': 'plan',
      'user_message': message,
      'commands': commands.map(aiAgentAdaptCommand).toList(growable: false),
      'question_options': const <String>[],
    },
    allowResourceRefs: true,
    allowVerifiedMasterGain: true,
    resourceRefCommandTypes: const {'midi.create_clip'},
    maxSerializedBytes: aiAgentMaxBatchBytes,
  );
}

int? _wholeInt(Object? value) {
  if (value is int) return value;
  if (value is double && value == value.roundToDouble()) return value.toInt();
  return null;
}
