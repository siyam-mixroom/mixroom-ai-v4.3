import 'package:flutter_test/flutter_test.dart';
import 'package:mixroom/ai/v3/ai_v3_context.dart';
import 'package:mixroom/ai/v3/ai_v3_contract.dart';
import 'package:mixroom/ai/v3/ai_v3_preparer.dart';
import 'package:mixroom/ai/v3/ai_v3_resources.dart';

Map<String, dynamic> _command(
  String id,
  String type,
  Map<String, dynamic> arguments,
) => <String, dynamic>{'command_id': id, 'type': type, 'arguments': arguments};

AiV3Plan _plan(
  List<Map<String, dynamic>> commands, {
  bool allowResourceRefs = false,
}) => AiV3Plan.fromJson(<String, dynamic>{
  'schema_version': aiV3PlanVersion,
  'outcome': 'plan',
  'user_message': 'I prepared it.',
  'commands': commands,
  'question_options': const <String>[],
}, allowResourceRefs: allowResourceRefs);

Map<String, dynamic> _move(Map<String, dynamic> arguments, {String id = 'm'}) =>
    _command(id, 'clip.move_to_row', arguments);

Map<String, dynamic> _row(
  int rowId,
  int displayIndex,
  String name, {
  String? instrumentId,
}) => <String, dynamic>{
  'row_id': rowId,
  'display_index': displayIndex,
  'name': name,
  'lane_kind': instrumentId == null ? 'audio' : 'instrument',
  if (instrumentId != null) 'instrument_id': instrumentId,
  'gain_db': 0.0,
  'pan_signed': 0.0,
  'muted': false,
  'soloed': false,
  'color': 'none',
  'mix_processing_supported': false,
  'has_analyzable_audio': false,
};

/// Rows, top to bottom: Vocals (audio), Keys (piano), Drums (audio),
/// Bass (bass), FX (audio). Vocals holds an audio clip; Keys holds a MIDI clip.
AiV3CoreContext _context({
  List<Map<String, dynamic>> groups = const <Map<String, dynamic>>[],
}) => AiV3CoreContext(
  profile: AiV3ContextProfile.essential,
  stateDigest: 'move-to-row',
  data: <String, dynamic>{
    'project': <String, dynamic>{
      'bpm': 120.0,
      'beats_per_bar': 4,
      'playhead_beat': 0.0,
      'tempo_stretch_enabled': false,
      'row_capacity': <String, dynamic>{
        'current_rows': 5,
        'max_rows': 32,
        'can_create': true,
      },
    },
    'transport': <String, dynamic>{
      'playing': false,
      'recording': false,
      'metronome_enabled': false,
      'loop_enabled': false,
      'loop_start_ms': 0,
      'loop_end_ms': 0,
    },
    'selection': <String, dynamic>{
      'selected_row_id': 100,
      'selected_clip_ids': const <String>['vocal-clip'],
    },
    'rows': <Map<String, dynamic>>[
      _row(100, 0, 'Vocals')..['mix_processing_supported'] = true,
      _row(200, 1, 'Keys', instrumentId: 'piano')
        ..['mix_processing_supported'] = true,
      _row(300, 2, 'Drums'),
      _row(400, 3, 'Bass', instrumentId: 'bass'),
      _row(500, 4, 'FX'),
    ],
    'groups': groups,
    'master': <String, dynamic>{
      'gain_db': 0.0,
      'pan_signed': 0.0,
      'effects': const <Object>[],
    },
    'clips': <Map<String, dynamic>>[
      <String, dynamic>{
        'clip_id': 'vocal-clip',
        'row_id': 100,
        'display_index': 0,
        'kind': 'audio',
        'name': 'Lead take',
        'start_beat': 4.0,
        'length_beats': 8.0,
        'timeline_length_beats': 8.0,
        'pitch_semitones': 0.0,
        'stretch_to_project_tempo': false,
        'tempo_stretch_preserve_pitch': true,
        'source_tempo_bpm': 0.0,
        'tempo_warp_mode': 'complex',
        'trim_start_ms': 0.0,
        'trim_end_ms': 4000.0,
        'alignment_offset_ms': 0.0,
        'source_file': 'Project/Lead.wav',
      },
      <String, dynamic>{
        'clip_id': 'keys-clip',
        'row_id': 200,
        'display_index': 1,
        'kind': 'midi',
        'name': 'Chords',
        'start_beat': 0.0,
        'length_beats': 8.0,
      },
    ],
    'instruments': <String>['piano', 'bass'],
    'effects': const <Map<String, dynamic>>[],
    'library_assets': const <Map<String, dynamic>>[],
  },
);

AiV3PreparedBundle _prepare(
  List<Map<String, dynamic>> commands, {
  AiV3CoreContext? context,
}) => const AiV3CommandPreparer().prepare(
  plan: _plan(commands),
  context: context ?? _context(),
);

Matcher _preparationError(String code) => throwsA(
  isA<AiV3PreparationException>().having((error) => error.code, 'code', code),
);

void main() {
  group('clip.move_to_row contract', () {
    test('is an auto-applied command with stable clip targets only', () {
      expect(aiV3CommandTypes, contains('clip.move_to_row'));
      expect(
        aiV3ExecutionPolicyByCommandType['clip.move_to_row'],
        AiV3ExecutionPolicy.autoApply,
      );
      expect(
        aiV3RuntimeResourceRefConsumerTypes,
        isNot(contains('clip.move_to_row')),
      );
    });

    test('accepts a relative row count or an exact destination row', () {
      for (final arguments in <Map<String, dynamic>>[
        <String, dynamic>{'clip_id': 'vocal-clip', 'delta_rows': 1},
        <String, dynamic>{'clip_id': 'vocal-clip', 'delta_rows': -3},
        <String, dynamic>{'clip_id': 'vocal-clip', 'destination_row_id': 300},
      ]) {
        expect(
          _plan(<Map<String, dynamic>>[_move(arguments)]).commands.single.type,
          'clip.move_to_row',
        );
      }
    });

    test('rejects ambiguous, empty, and out-of-range moves', () {
      for (final arguments in <Map<String, dynamic>>[
        <String, dynamic>{'clip_id': 'vocal-clip'},
        <String, dynamic>{
          'clip_id': 'vocal-clip',
          'delta_rows': 1,
          'destination_row_id': 300,
        },
        <String, dynamic>{'clip_id': 'vocal-clip', 'delta_rows': 0},
        <String, dynamic>{'clip_id': 'vocal-clip', 'delta_rows': 1.5},
        <String, dynamic>{'clip_id': 'vocal-clip', 'delta_rows': 1025},
        <String, dynamic>{'clip_id': 'vocal-clip', 'destination_row_id': -1},
        <String, dynamic>{'clip_id': '', 'delta_rows': 1},
        <String, dynamic>{
          'clip_ref': <String, dynamic>{
            'command_id': 'x',
            'output': 'audio_clip',
          },
          'delta_rows': 1,
        },
      ]) {
        expect(
          () => _plan(<Map<String, dynamic>>[_move(arguments)]),
          throwsA(isA<AiV3ContractException>()),
          reason: '$arguments',
        );
      }
    });
  });

  group('clip.move_to_row preparation', () {
    test('moves an audio clip down past an instrument row', () {
      final prepared = _prepare(<Map<String, dynamic>>[
        _move(<String, dynamic>{'clip_id': 'vocal-clip', 'delta_rows': 1}),
      ]);

      final action = prepared.actions.single;
      expect(action.type, 'clip_edit');
      expect(action.data['operation'], 'move');
      expect(action.data['destination_row_id'], 300);
      expect(action.data['new_row_index'], 2);
      expect(action.data.containsKey('delta_ms'), isFalse);
      expect((action.data['target'] as Map)['clip_id'], 'vocal-clip');

      final receipt = prepared.receipts.single;
      expect(receipt['status'], 'prepared');
      expect(receipt['verified_l10n_key'], 'Moved {target} to {row}.');
      expect(receipt['verified_l10n_args'], <String, Object?>{
        'target': 'Lead take',
        'row': 'Drums',
      });
    });

    test('moves a MIDI clip to the next instrument row and back up', () {
      final down = _prepare(<Map<String, dynamic>>[
        _move(<String, dynamic>{'clip_id': 'keys-clip', 'delta_rows': 1}),
      ]);
      expect(down.actions.single.data['destination_row_id'], 400);

      final twoUp = _prepare(<Map<String, dynamic>>[
        _move(<String, dynamic>{'clip_id': 'vocal-clip', 'delta_rows': 2}),
        _move(<String, dynamic>{
          'clip_id': 'vocal-clip',
          'delta_rows': -1,
        }, id: 'm2'),
      ]);
      expect(
        twoUp.actions.map((action) => action.data['destination_row_id']),
        <int>[500, 300],
      );
    });

    test(
      'fails clearly when no row of the right kind is in that direction',
      () {
        expect(
          () => _prepare(<Map<String, dynamic>>[
            _move(<String, dynamic>{'clip_id': 'keys-clip', 'delta_rows': -1}),
          ]),
          _preparationError('v3_clip_move_row_unavailable'),
        );
        expect(
          () => _prepare(<Map<String, dynamic>>[
            _move(<String, dynamic>{'clip_id': 'vocal-clip', 'delta_rows': 3}),
          ]),
          _preparationError('v3_clip_move_row_unavailable'),
        );
      },
    );

    test('rejects a destination row that cannot hold the clip kind', () {
      expect(
        () => _prepare(<Map<String, dynamic>>[
          _move(<String, dynamic>{
            'clip_id': 'vocal-clip',
            'destination_row_id': 200,
          }),
        ]),
        _preparationError('v3_clip_destination_lane_mismatch'),
      );
      expect(
        () => _prepare(<Map<String, dynamic>>[
          _move(<String, dynamic>{
            'clip_id': 'keys-clip',
            'destination_row_id': 300,
          }),
        ]),
        _preparationError('v3_clip_destination_lane_mismatch'),
      );
      expect(
        () => _prepare(<Map<String, dynamic>>[
          _move(<String, dynamic>{
            'clip_id': 'vocal-clip',
            'destination_row_id': 999,
          }),
        ]),
        _preparationError('v3_row_id_unknown'),
      );
    });

    test('treats the current row as already satisfied', () {
      final prepared = _prepare(<Map<String, dynamic>>[
        _move(<String, dynamic>{
          'clip_id': 'vocal-clip',
          'destination_row_id': 100,
        }),
      ]);
      expect(prepared.actions, isEmpty);
      expect(prepared.receipts.single['status'], 'already_satisfied');
    });

    test('skips rows hidden inside a collapsed group', () {
      AiV3CoreContext grouped({required bool collapsed}) => _context(
        groups: <Map<String, dynamic>>[
          <String, dynamic>{
            'group_id': 'g1',
            'name': 'Stems',
            'member_row_ids': <int>[300, 500],
            'collapsed': collapsed,
          },
        ],
      );
      final expanded = _prepare(<Map<String, dynamic>>[
        _move(<String, dynamic>{'clip_id': 'vocal-clip', 'delta_rows': 2}),
      ], context: grouped(collapsed: false));
      expect(expanded.actions.single.data['destination_row_id'], 500);

      expect(
        () => _prepare(<Map<String, dynamic>>[
          _move(<String, dynamic>{'clip_id': 'vocal-clip', 'delta_rows': 2}),
        ], context: grouped(collapsed: true)),
        _preparationError('v3_clip_move_row_unavailable'),
      );

      final explicit = _prepare(<Map<String, dynamic>>[
        _move(<String, dynamic>{
          'clip_id': 'vocal-clip',
          'destination_row_id': 500,
        }),
      ], context: grouped(collapsed: true));
      expect(explicit.actions.single.data['destination_row_id'], 500);
    });

    test('later edits in the same plan target the new row', () {
      final prepared = _prepare(<Map<String, dynamic>>[
        _move(<String, dynamic>{'clip_id': 'vocal-clip', 'delta_rows': 1}),
        _command('nudge', 'clip.move_by_beats', <String, dynamic>{
          'clip_id': 'vocal-clip',
          'delta_beats': 2,
        }),
      ]);
      final nudgeTarget = prepared.actions.last.data['target'] as Map;
      expect(nudgeTarget['row_id'], 300);
      expect(nudgeTarget['row_index'], 2);
    });

    test('a sideways move keeps the clip on its current row', () {
      final prepared = _prepare(<Map<String, dynamic>>[
        _command('nudge', 'clip.move_by_beats', <String, dynamic>{
          'clip_id': 'vocal-clip',
          'delta_beats': 4,
        }),
      ]);
      final data = prepared.actions.single.data;
      expect(data['operation'], 'move');
      expect(data.containsKey('destination_row_id'), isFalse);
      expect((data['target'] as Map)['row_id'], 100);
    });

    test('rejects a clip that is not in the project', () {
      expect(
        () => _prepare(<Map<String, dynamic>>[
          _move(<String, dynamic>{'clip_id': 'missing-clip', 'delta_rows': 1}),
        ]),
        _preparationError('v3_clip_id_unknown'),
      );
    });

    test('rejects a row move after rows were created or deleted', () {
      expect(
        () => _prepare(<Map<String, dynamic>>[
          _command('delete', 'row.delete', <String, dynamic>{'row_id': 500}),
          _move(<String, dynamic>{'clip_id': 'vocal-clip', 'delta_rows': 1}),
        ]),
        _preparationError('v3_row_id_unknown'),
      );
    });
  });
}
