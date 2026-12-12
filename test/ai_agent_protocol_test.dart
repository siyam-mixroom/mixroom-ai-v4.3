import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:mixroom/ai/v3/ai_v3_contract.dart';
import 'package:mixroom/ai_agent/ai_agent_contract.g.dart';
import 'package:mixroom/ai_agent/ai_agent_protocol.dart';

void main() {
  test('tempo and midi plans match the editor contract', () {
    final tempo = aiAgentPlan(
      label: 'Set the tempo',
      commands: <Map<String, dynamic>>[
        <String, dynamic>{
          'command_id': 'tempo-1',
          'name': 'project.set_tempo',
          'args': <String, dynamic>{
            'bpm': 100,
            'time_stretch_audio': false,
            'preserve_pitch': true,
          },
        },
      ],
    );
    expect(tempo.commands.single.type, 'project.set_tempo');
    expect(tempo.commands.single.arguments['bpm'], 100);

    final midi = aiAgentPlan(
      label: 'Add a beat',
      commands: <Map<String, dynamic>>[
        <String, dynamic>{
          'command_id': 'clip-1',
          'name': 'midi.create_clip',
          'args': <String, dynamic>{
            'destination': <String, int>{'row_id': 2},
            'start_beat': 0,
            'length_beats': 4,
            'notes': <Map<String, dynamic>>[
              <String, dynamic>{
                'pitch': 36.0,
                'start_beat': 0,
                'length_beats': 0.5,
                'channel': 1,
              },
            ],
          },
        },
      ],
    );
    final note =
        (midi.commands.single.arguments['notes'] as List).single as Map;
    expect(note['pitch'], 36);
    expect(note['velocity'], 0.8);
    expect(note.containsKey('channel'), isFalse);
  });

  test('dense replacements negotiate their own bound and reject oversized batches', () {
    final limits = aiAgentManifest(appVersion: '1.0.0', platform: 'macos', canMutate: true,
        instruments: [], effects: [])['limits'];
    expect(limits['max_notes_per_command'], 256);
    expect(limits['max_notes_per_replacement'], 2048);
    final note = {'pitch': 42, 'start_beat': .123, 'length_beats': .018, 'velocity': .711};
    AiV3Plan replacement(int count) => aiAgentPlan(label: 'Drum variation', commands: [
      {'command_id': 'edit-drums', 'name': 'midi.replace_notes', 'args': {
        'clip_id': 'drums', 'notes': List.filled(count, note),
      }},
    ]);
    final notes = replacement(2048).commands.single.arguments['notes'] as List;
    expect(notes, hasLength(2048));
    expect(notes.last, note);
    expect(() => replacement(2049), throwsA(isA<AiV3ContractException>()));
  });

  test('snapshot maps the editor context into the agent shape', () {
    final snapshot = aiAgentSnapshot(<String, dynamic>{
      'state_digest': 'digest-1',
      'project': <String, dynamic>{
        'project_id': 'project-1',
        'bpm': 92,
        'key': 'A minor',
        'beats_per_bar': 4,
        'beat_unit': 4,
      },
      'rows': <Map<String, dynamic>>[
        <String, dynamic>{
          'row_id': 3,
          'name': 'Keys',
          'lane_kind': 'instrument',
          'gain_db': -2,
        },
      ],
    });
    final project = snapshot['project'] as Map<String, dynamic>;
    final row = (snapshot['rows'] as List).single as Map<String, dynamic>;
    expect(project['tempo_bpm'], 92);
    expect(project['key'], 'A minor');
    expect(row['kind'], 'midi');
    expect(row['role'], 'synth');
    expect(row['role_source'], 'name');
    expect(project['key_source'], 'project');
  });

  test('snapshot reports mix state, groups and note counts', () {
    final snapshot = aiAgentSnapshot(<String, dynamic>{
      'project': <String, dynamic>{'bpm': 100},
      'rows': <Map<String, dynamic>>[
        <String, dynamic>{
          'row_id': 0,
          'name': 'Keys',
          'lane_kind': 'instrument',
          'pan_signed': -0.25,
          'soloed': true,
          'group_id': 'g-1',
          'role_override': 'synth',
          'effects': <Map<String, dynamic>>[
            <String, dynamic>{
              'effect_instance_id': 'fx-1',
              'effect_id': 'reverb',
              'display_name': 'Reverb',
              'bypassed': true,
            },
          ],
          'automation_targets': <String>['volume'],
        },
      ],
      'clips': <Map<String, dynamic>>[
        <String, dynamic>{
          'clip_id': 'c-1',
          'row_id': 0,
          'kind': 'midi',
          'midi_notes': <Map<String, dynamic>>[
            <String, dynamic>{'pitch': 60, 'start_beat': 0, 'length_beats': 1},
          ],
        },
      ],
      'groups': <Map<String, dynamic>>[
        <String, dynamic>{
          'group_id': 'g-1',
          'name': 'Music',
          'member_row_ids': <int>[0],
          'gain_db': -1,
        },
      ],
    });
    final row = (snapshot['rows'] as List).single as Map<String, dynamic>;
    expect(row['pan'], -0.25);
    expect(row['soloed'], isTrue);
    expect(row['group_id'], 'g-1');
    expect(row['role_source'], 'override');
    expect(row['automation_targets'], <String>['volume']);
    expect((row['effects'] as List).single, <String, dynamic>{
      'effect_instance_id': 'fx-1',
      'effect_id': 'reverb',
      'name': 'Reverb',
      'bypassed': true,
    });
    expect(((snapshot['clips'] as List).single as Map)['note_count'], 1);
    expect(((snapshot['groups'] as List).single as Map)['row_ids'], <int>[0]);
    final project = snapshot['project'] as Map<String, dynamic>;
    expect(project['key'], isNull);
    expect(project['key_source'], 'unset');
  });

  test('key, roles and estimates say where they came from', () {
    final context = <String, dynamic>{
      'project': <String, dynamic>{
        'bpm': 90,
        'estimated_key': <String, dynamic>{
          'tonic': 'D',
          'mode': 'minor',
          'confidence': 0.6,
        },
      },
      'rows': <Map<String, dynamic>>[
        <String, dynamic>{'row_id': 0, 'name': 'Drums', 'top_role': 'drums'},
      ],
      'clips': <Map<String, dynamic>>[
        <String, dynamic>{'clip_id': 'c-1', 'row_id': 0, 'kind': 'audio'},
      ],
      'effects': <Map<String, dynamic>>[
        <String, dynamic>{
          'effect_id': 'eq',
          'parameters': <Map<String, dynamic>>[
            <String, dynamic>{'parameter_id': 'low_gain'},
          ],
        },
      ],
    };
    final keyTempo =
        aiAgentQueryResult(context, 'analysis.key_tempo', const {}) as Map;
    expect(keyTempo['key'], <String, Object?>{
      'tonic': 'D',
      'mode': 'minor',
      'source': 'estimate',
      'confidence': 0.6,
    });
    final roles =
        aiAgentQueryResult(context, 'analysis.roles', const {}) as Map;
    expect(((roles['rows'] as List).single as Map)['source'], 'analysis');
    final clip = aiAgentQueryResult(context, 'analysis.clip', const {
      'clip_id': 'c-1',
    }) as Map;
    expect(clip['source'], 'estimate');
    final effects =
        aiAgentQueryResult(context, 'effects.catalog', const {}) as List;
    expect((effects.single as Map)['effect_id'], 'eq');
  });

  test('snapshot keeps the selection, primary clip first', () {
    final snapshot = aiAgentSnapshot(<String, dynamic>{
      'project': <String, dynamic>{'bpm': 120, 'playhead_beat': 8},
      'selection': <String, dynamic>{
        'selected_row_id': 3,
        'selected_clip_ids': <String>['c-1', 'c-2', 'gone'],
        'primary_selected_clip_id': 'c-2',
      },
      'rows': <Map<String, dynamic>>[
        <String, dynamic>{'row_id': 3, 'name': 'Bass'},
      ],
      'clips': <Map<String, dynamic>>[
        <String, dynamic>{'clip_id': 'c-1', 'row_id': 3},
        <String, dynamic>{'clip_id': 'c-2', 'row_id': 3},
      ],
    });
    expect(snapshot['selection'], <String, dynamic>{
      'row_ids': <int>[3],
      'clip_ids': <String>['c-2', 'c-1'],
    });
    expect((snapshot['project'] as Map)['playhead_beat'], 8.0);
  });

  test('message selection is omitted when nothing is selected', () {
    expect(aiAgentMessageSelection(), isNull);
    expect(
      aiAgentMessageSelection(
        rowId: 2,
        clipIds: <String>['c-9', 'c-9', ' '],
        playheadBeat: 4,
      ),
      <String, dynamic>{
        'row_ids': <int>[2],
        'clip_ids': <String>['c-9'],
        'playhead_beat': 4.0,
      },
    );
  });

  test('choice labels map to the agent answer', () {
    final approval = aiAgentChoiceAnswer(<String, dynamic>{
      'kind': 'approve_plan',
      'options': const <Map<String, String>>[
        <String, String>{'option_id': 'approve', 'label': 'Build it'},
        <String, String>{'option_id': 'edit', 'label': 'Change it'},
        <String, String>{'option_id': 'cancel', 'label': 'Cancel'},
      ],
    }, 'Build it');
    expect(approval, <String, dynamic>{'kind': 'approval', 'approved': true});

    final cancelled = aiAgentChoiceAnswer(<String, dynamic>{
      'kind': 'approve_plan',
      'options': const <Map<String, String>>[
        <String, String>{'option_id': 'cancel', 'label': 'Cancel'},
      ],
    }, 'Cancel');
    expect(cancelled['kind'], 'cancel');

    final genre = aiAgentChoiceAnswer(<String, dynamic>{
      'kind': 'clarify',
      'options': const <Map<String, String>>[
        <String, String>{'option_id': 'lofi', 'label': 'Lo-fi'},
      ],
    }, 'Lo-fi');
    expect(genre, <String, dynamic>{'kind': 'option', 'option_id': 'lofi'});
  });

  test('the manifest only advertises commands the editor can run', () {
    expect(
      unsupportedAgentCommand(<Map<String, dynamic>>[
        <String, dynamic>{'name': 'project.set_key'},
      ]),
      'project.set_key',
    );
    final manifest = aiAgentManifest(
      appVersion: '1.4.4+74',
      platform: 'macos',
      canMutate: true,
      instruments: const <Map<String, dynamic>>[],
      effects: const <Map<String, dynamic>>[],
    );
    expect(manifest['commands'], isNot(contains('project.set_key')));
    expect(manifest['commands'], unorderedEquals(aiAgentPreparedCommands));
    expect(manifest['commands'], contains('project.set_tempo'));
    expect(manifest['commands'], contains('midi.create_clip'));
    expect(manifest['commands'], contains('mix.apply_goal'));
    expect(manifest['queries'], contains('analysis.overlap'));
    expect(manifest['queries'], contains('library.search'));
    expect(manifest['queries'], contains('effects.catalog'));
    expect(manifest['queries'], isNot(contains('job.status')));
    expect(manifest['queries'], isNot(contains('analysis.midi_trial')));
    final trial = aiAgentManifest(
      appVersion: '1.4.4+74',
      platform: 'macos',
      canMutate: true,
      isolatedMidiTrial: true,
      instruments: const <Map<String, dynamic>>[],
      effects: const <Map<String, dynamic>>[],
    );
    expect(trial['queries'], contains('analysis.midi_trial'));
    expect(manifest['measured_queries'], contains('analysis.clip'));
    expect(
      (manifest['limits'] as Map)['max_batch_bytes'],
      aiAgentMaxBatchBytes,
    );
  });

  test('an agent batch may be larger than a model-written plan', () {
    Map<String, dynamic> part(int index) => <String, dynamic>{
      'command_id': 'clip-$index',
      'name': 'midi.create_clip',
      'args': <String, dynamic>{
        'destination': <String, int>{'row_id': 2},
        'start_beat': index * 64.0,
        'length_beats': 64.0,
        'notes': <Map<String, dynamic>>[
          for (var beat = 0; beat < 256; beat++)
            <String, dynamic>{
              'pitch': 36,
              'start_beat': beat / 4,
              'length_beats': 0.25,
            },
        ],
      },
    };
    final commands = <Map<String, dynamic>>[
      for (var index = 0; index < 6; index++) part(index),
    ];
    final plan = aiAgentPlan(label: 'Write the parts', commands: commands);
    final bytes = utf8.encode(jsonEncode(plan.toJson())).length;
    expect(bytes, greaterThan(aiV3MaxSerializedPlanBytes));
    expect(bytes, lessThan(aiAgentMaxBatchBytes));
    expect(
      () => AiV3Plan.fromJson(plan.toJson()),
      throwsA(
        isA<AiV3ContractException>().having(
          (error) => error.code,
          'code',
          'v3_provider_plan_too_large',
        ),
      ),
    );
  });

  test('overlap and library search use the editor index', () {
    final overlap = aiAgentQueryResult(
      <String, dynamic>{
        'state_digest': 'digest-1',
        'project': <String, dynamic>{'bpm': 100},
        'rows': const <Object>[],
        'overlap_matrix': <List<int>>[
          <int>[0, 1],
          <int>[1, 0],
        ],
        'overlap_row_ids': const <int>[4, 9],
      },
      'analysis.overlap',
      const <String, dynamic>{},
    );
    final rows = (overlap as Map)['rows'] as List;
    expect((rows.first as Map)['row_id'], 4);
    expect((rows.first as Map)['overlap'], <int>[0, 1]);

    final assets = aiAgentLibrarySearch(
      rolePaths: <String, List<String>>{
        'kick': <String>['Drums/kick_90bpm.wav', 'Drums/kick_140bpm.wav'],
        'hat': <String>['Drums/hat.wav'],
      },
      role: 'kick',
      bpmMin: 80,
      bpmMax: 100,
      query: 'kick',
      limit: 10,
    );
    expect(assets.single['asset_id'], 'Drums/kick_90bpm.wav');
    expect(assets.single['bpm'], 90);
  });

  test('a status frame is applied while a batch is still running', () async {
    final events = <String>[];
    final queue = AiAgentInboundQueue();
    final gate = Completer<void>();
    queue.add('command.exec_batch', () async {
      events.add('batch-start');
      await gate.future;
      events.add('batch-end');
    });
    await Future<void>.delayed(Duration.zero);
    queue.add('run.status', () async {
      events.add('status');
    });
    queue.add('assistant.delta', () async {
      events.add('delta');
    });
    await Future<void>.delayed(Duration.zero);
    expect(events, <String>['batch-start', 'status', 'delta']);
    gate.complete();
    await Future<void>.delayed(Duration.zero);
    expect(events, <String>['batch-start', 'status', 'delta', 'batch-end']);
  });

  test('follow-ups go out in order and Stop empties the queue', () {
    final queue = AiAgentFollowUps()
      ..add('make it darker')
      ..add('   ')
      ..add(' and slower ');
    expect(queue.length, 2);
    expect(queue.take(), 'make it darker');
    expect(queue.take(), 'and slower');
    expect(queue.take(), isNull);

    queue
      ..add('one')
      ..add('two')
      ..clear();
    expect(queue.isEmpty, isTrue);
    expect(queue.take(), isNull);
  });

  test('the chat id is a stable UUID per saved session id', () {
    final longSessionId = 'chat-${'x' * 36}';
    final first = aiAgentConversationId(longSessionId);
    expect(first, aiAgentConversationId(longSessionId));
    expect(first.length, 36);
    expect(
      RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-5[0-9a-f]{3}-').hasMatch(first),
      isTrue,
    );
    expect(aiAgentConversationId('rotated-session'), isNot(first));
  });

  test('a ping is answered while a long render is running', () {
    expect(aiAgentFrameIsLive('ping'), isTrue);
    expect(aiAgentFrameIsLive('query.exec'), isFalse);
  });

  test(
    'the idle watchdog ignores time spent waiting on the user or the editor',
    () async {
      var fired = 0;
      final watchdog = AiAgentIdleWatchdog(
        limit: const Duration(milliseconds: 40),
        onIdle: () => fired++,
      )..start();
      await watchdog.hold(
        () => Future<void>.delayed(const Duration(milliseconds: 120)),
      );
      expect(fired, 0);
      for (var i = 0; i < 4; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
        watchdog.touch();
      }
      expect(fired, 0);
      await Future<void>.delayed(const Duration(milliseconds: 80));
      expect(fired, 1);
      watchdog.start();
      watchdog.stop();
      await Future<void>.delayed(const Duration(milliseconds: 80));
      expect(fired, 1);
    },
  );

  test('a master estimate has no rendered preview', () {
    final result = aiAgentQueryResult(
      <String, dynamic>{'state_digest': 'test-project-digest'},
      'analysis.master',
      <String, dynamic>{'upload_preview': true},
    ) as Map<String, dynamic>;
    expect((result['analysis'] as Map)['source'], 'estimate');
    expect(result, isNot(contains('preview_path')));
    expect(result, isNot(contains('preview_upload_id')));
  });

  test('a loudness check renders only its window', () {
    final snapshot = jsonEncode(<Map<String, dynamic>>[
      <String, dynamic>{
        'clipId': 1,
        'alive': true,
        'startSec': 0.0,
        'lengthSec': 8.0,
        'fadeOutSec': 1.0,
      },
      <String, dynamic>{
        'clipId': 2,
        'alive': true,
        'startSec': 30.0,
        'lengthSec': 20.0,
        'fadeOutSec': 1.0,
      },
      <String, dynamic>{
        'clipId': 3,
        'alive': true,
        'startSec': 45.0,
        'lengthSec': 4.0,
        'fadeOutSec': 0.5,
      },
      <String, dynamic>{
        'clipId': 4,
        'alive': true,
        'startSec': 120.0,
        'lengthSec': 60.0,
        'fadeOutSec': 2.0,
      },
    ]);
    final clips = (jsonDecode(
      aiAgentWindowClipSnapshot(snapshot, startSec: 32, endSec: 48),
    ) as List).cast<Map<String, dynamic>>();
    expect(clips.map((clip) => clip['alive']), <bool>[
      false,
      true,
      true,
      false,
    ]);
    expect(clips[1]['lengthSec'], 18.0);
    expect(clips[2]['lengthSec'], 3.0);
    expect(clips[2]['fadeOutSec'], 0.0);
    expect(clips[3]['lengthSec'], 60.0);
  });
}
