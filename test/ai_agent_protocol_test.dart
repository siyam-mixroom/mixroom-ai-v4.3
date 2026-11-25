import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:mixroom/ai/v3/ai_v3_contract.dart';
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
    expect(manifest['commands'], contains('project.set_tempo'));
    expect(manifest['commands'], contains('midi.create_clip'));
    expect(manifest['commands'], contains('mix.apply_goal'));
    expect(manifest['queries'], contains('analysis.overlap'));
    expect(manifest['queries'], contains('library.search'));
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
