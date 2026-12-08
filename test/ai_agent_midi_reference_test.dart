import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mixroom/ai_agent/ai_agent_journal.dart';
import 'package:mixroom/ai_agent/ai_agent_protocol.dart';
import 'package:mixroom/ai_agent/ai_agent_session.dart';

void main() {
  test(
    'reference permissions follow the draft through the follow-up queue',
    () {
      final queue = AiAgentFollowUps()
        ..add('Edit this', midiReference: true)
        ..add('Edit this');
      expect(queue.takePrompt(), (text: 'Edit this', midiReference: true));
      expect(queue.takePrompt(), (text: 'Edit this', midiReference: false));
    },
  );

  test(
    'a cancelled reference batch can never use the next turn permissions',
    () async {
      final root = await Directory.systemTemp.createTemp(
        'mixroom-reference-cancel-',
      );
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final journal = _DelayedBatchJournal(root);
      final dispatched = <String>[];
      final session = AiAgentSession(
        url: 'ws://127.0.0.1:${server.port}/v1/ai/ws',
        tokenProvider: () async => 'test',
        projectId: 'project',
        locale: 'en',
        manifest: {},
        journal: journal,
        onQuery: (_, _) async => {},
        onAsk: (_) async => const AiAgentUserReply.cancelled(),
        onBatch: (frame) async {
          final id = frame['batch_id'] as String;
          dispatched.add(id);
          return aiAgentCommandResult(
            batchId: id,
            ok: true,
            stateDigest: 'digest',
          );
        },
      );
      server.listen((request) async {
        if (!WebSocketTransformer.isUpgradeRequest(request)) {
          request.response.statusCode = HttpStatus.notFound;
          await request.response.close();
          return;
        }
        final socket = await WebSocketTransformer.upgrade(request);
        void send(Map<String, Object?> frame) =>
            socket.add(jsonEncode({'project_id': 'project', ...frame}));
        var requests = 0;
        socket.listen((raw) async {
          final frame = jsonDecode(raw as String) as Map;
          switch (frame['type']) {
            case 'hello':
              send({'type': 'session.ready', 'replay': true});
            case 'user.message':
              final first = ++requests == 1;
              final run = first ? 'reference-run' : 'ordinary-run';
              send({
                'type': 'run.status',
                'run_id': run,
                'state': 'queued',
                'request_id': frame['message_id'],
              });
              send({
                'type': 'command.exec_batch',
                'run_id': run,
                'batch_id': first ? 'delayed' : 'ordinary',
                'commands': [
                  {
                    'name': 'midi.replace_notes',
                    'args': {'clip_id': 'existing'},
                  },
                ],
              });
              if (first) {
                await journal.entered.future;
                send({
                  'type': 'run.status',
                  'run_id': run,
                  'state': 'cancelled',
                });
              } else {
                journal.release.complete();
              }
            case 'command.result':
              if (frame['batch_id'] != 'ordinary') return;
              send({
                'type': 'assistant.done',
                'run_id': 'ordinary-run',
                'text': 'Done.',
              });
          }
        });
      });
      try {
        await journal.installationId();
        await expectLater(
          session
              .send(
                'Compose a new part.',
                conversationId: 'ref',
                midiReference: true,
              )
              .timeout(const Duration(seconds: 8)),
          throwsA(
            isA<AiAgentException>().having(
              (error) => error.code,
              'code',
              'cancelled',
            ),
          ),
        );
        expect(
          await session
              .send('Edit the source.', conversationId: 'ordinary')
              .timeout(const Duration(seconds: 8)),
          'Done.',
        );
        expect(dispatched, ['ordinary']);
      } finally {
        if (!journal.release.isCompleted) journal.release.complete();
        await session.close();
        await server.close(force: true);
        await root.delete(recursive: true);
      }
    },
  );

  for (final restored in [false, true]) {
    test(
      'a MIDI reference turn guards the complete batch, restored=$restored',
      () async {
        final root = await Directory.systemTemp.createTemp(
          'mixroom-reference-',
        );
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        final journal = AiAgentJournal(root);
        final results = <Map>[];
        final dispatched = <String>[];
        var ordinary = false;
        late final AiAgentSession session;
        session = AiAgentSession(
          url: 'ws://127.0.0.1:${server.port}/v1/ai/ws',
          tokenProvider: () async => 'test',
          projectId: 'project',
          locale: 'en',
          manifest: {},
          journal: journal,
          onAsk: (_) async => const AiAgentUserReply.cancelled(),
          onQuery: (_, _) async => {},
          stateDigestProvider: () => 'digest',
          onBatch: (frame) async {
            final id = frame['batch_id'] as String;
            dispatched.add(id);
            if (id == 'complement') {
              final saved = await journal.readTurn(
                session.scopeFor('reference'),
              );
              expect(saved?['midi_reference'], isTrue);
            }
            return aiAgentCommandResult(
              batchId: id,
              ok: true,
              stateDigest: 'digest',
            );
          },
        );
        final create = {
          'name': 'midi.create_clip',
          'args': {
            'destination': {
              'new_row': {'name': 'Countermelody'},
            },
          },
        };
        final replace = {
          'name': 'midi.replace_notes',
          'args': {'clip_id': 'source'},
        };
        server.listen((request) async {
          if (!WebSocketTransformer.isUpgradeRequest(request)) {
            request.response.statusCode = HttpStatus.notFound;
            await request.response.close();
            return;
          }
          final socket = await WebSocketTransformer.upgrade(request);
          String run() => ordinary ? 'ordinary-run' : 'reference-run';
          void send(Map value) => socket.add(jsonEncode(value));
          void batch(String id, List commands) => send({
            'type': 'command.exec_batch',
            'run_id': run(),
            'project_id': 'project',
            'batch_id': id,
            'commands': commands,
          });
          socket.listen((raw) {
            final frame = jsonDecode(raw as String) as Map;
            switch (frame['type']) {
              case 'hello':
                send({
                  'type': 'session.ready',
                  'replay': true,
                  if (frame['resume'] != null) 'resumed_run': {'run_id': run()},
                });
                if (frame['resume'] != null) batch('mixed', [create, replace]);
              case 'user.message':
                send({
                  'type': 'run.status',
                  'state': 'queued',
                  'run_id': run(),
                  'request_id': frame['message_id'],
                });
                if (ordinary) {
                  batch('explicit-edit', [replace]);
                } else {
                  batch('mixed', [create, replace]);
                }
              case 'command.result':
                results.add(frame);
                switch (frame['batch_id']) {
                  case 'mixed':
                    batch('existing', [
                      {
                        'name': 'midi.create_clip',
                        'args': {
                          'destination': {'row_id': 1, 'new_row': {}},
                        },
                      },
                    ]);
                  case 'existing':
                    batch('complement', [create]);
                  case 'complement':
                    batch('segmented', [
                      {
                        'command_id': 'part',
                        'name': 'row.create',
                        'args': {
                          'lane': {'kind': 'midi'},
                          'position': {'kind': 'end'},
                        },
                      },
                      for (var i = 0; i < 2; i++)
                        {
                          'name': 'midi.create_clip',
                          'args': {
                            'destination': {
                              'row_ref': {
                                'command_id': 'part',
                                'output': 'row',
                              },
                            },
                          },
                        },
                    ]);
                  case 'segmented':
                    batch('stale-row-ref', [
                      {
                        'name': 'midi.create_clip',
                        'args': {
                          'destination': {
                            'row_ref': {'command_id': 'part', 'output': 'row'},
                          },
                        },
                      },
                    ]);
                  default:
                    send({
                      'type': 'assistant.done',
                      'run_id': run(),
                      'project_id': 'project',
                      'text': 'Finished.',
                    });
                }
            }
          });
        });
        try {
          await journal.installationId();
          if (restored) {
            await journal.saveTurn(session.scopeFor('reference'), {
              'midi_reference': true,
              'cursor': '0-0',
              'run_id': 'reference-run',
            });
            await session
                .resume('reference')
                .timeout(const Duration(seconds: 8));
          } else {
            await session
                .send(
                  'Create a complementary part.',
                  conversationId: 'reference',
                  midiReference: true,
                )
                .timeout(const Duration(seconds: 8));
          }
          expect(results.map((entry) => entry['ok']), [
            false,
            false,
            true,
            true,
            false,
          ]);
          expect(results.first['rolled_back'], isTrue);
          expect(dispatched, ['complement', 'segmented']);
          ordinary = true;
          await session
              .send('Now edit the source.', conversationId: 'next')
              .timeout(const Duration(seconds: 8));
          expect(dispatched, ['complement', 'segmented', 'explicit-edit']);
        } finally {
          await session.close();
          await server.close(force: true);
          await root.delete(recursive: true);
        }
      },
    );
  }
}

class _DelayedBatchJournal extends AiAgentJournal {
  _DelayedBatchJournal(super.supportDirectory);

  final entered = Completer<void>();
  final release = Completer<void>();

  @override
  Future<Map<String, dynamic>?> execute(
    String scope,
    String batchId,
    Future<Map<String, dynamic>> Function() apply,
  ) async {
    if (batchId == 'delayed') {
      entered.complete();
      await release.future;
    }
    return super.execute(scope, batchId, apply);
  }
}
