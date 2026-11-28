import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mixroom/ai_agent/ai_agent_journal.dart';
import 'package:mixroom/ai_agent/ai_agent_protocol.dart';
import 'package:mixroom/ai_agent/ai_agent_session.dart';

void main() {
  test('two journals in the same process execute a batch once', () async {
    final directory = await Directory.systemTemp.createTemp('mixroom-journal-');
    final first = AiAgentJournal(directory);
    final second = AiAgentJournal(directory);
    final started = Completer<void>();
    final release = Completer<void>();
    var edits = 0;
    try {
      await first.installationId();
      final initial = first.execute('scope', 'batch', () async {
        edits++;
        started.complete();
        await release.future;
        return {'state_digest': 'after-edit'};
      });
      await started.future;
      final concurrent = second.execute('scope', 'batch', () async {
        edits++;
        return {'state_digest': 'wrong-edit'};
      });
      release.complete();
      expect(await initial, {'state_digest': 'after-edit'});
      expect(await concurrent, {
        'state_digest': 'after-edit',
        'duplicate': true,
      });
      expect(edits, 1);
    } finally {
      if (!release.isCompleted) release.complete();
      await directory.delete(recursive: true);
    }
  });

  test('restart resubmits the same unacknowledged message ID', () async {
    final directory = await Directory.systemTemp.createTemp('mixroom-request-');
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final requests = <Map<String, dynamic>>[];
    final sockets = <WebSocket>[];
    final firstRequest = Completer<void>();
    var edits = 0;
    server.listen((request) async {
      if (!WebSocketTransformer.isUpgradeRequest(request)) {
        request.response.statusCode = HttpStatus.notFound;
        await request.response.close();
        return;
      }
      final socket = await WebSocketTransformer.upgrade(request);
      sockets.add(socket);
      socket.listen((raw) {
        final message = jsonDecode(raw as String) as Map<String, dynamic>;
        switch (message['type']) {
          case 'hello':
            socket.add(jsonEncode({'type': 'session.ready', 'replay': true}));
          case 'user.message':
            requests.add(message);
            if (requests.length == 1) {
              firstRequest.complete();
              return;
            }
            // An operation without a run and a status with the wrong project
            // cannot establish authority before the actual acknowledgement.
            socket.add(
              jsonEncode({
                'type': 'command.exec_batch',
                'project_id': 'project',
                'batch_id': 'unscoped',
              }),
            );
            socket.add(
              jsonEncode({
                'type': 'run.status',
                'request_id': message['message_id'],
                'run_id': 'other-run',
                'project_id': 'other-project',
              }),
            );
            socket.add(
              jsonEncode({
                'type': 'run.status',
                'request_id': message['message_id'],
                'run_id': 'run',
              }),
            );
            socket.add(
              jsonEncode({
                'type': 'assistant.done',
                'run_id': 'run',
                'project_id': 'project',
                'cursor': '100-0',
                'text': 'Recovered.',
              }),
            );
        }
      });
    });

    AiAgentSession newSession() => AiAgentSession(
      url: 'ws://127.0.0.1:${server.port}/v1/ai/ws',
      tokenProvider: () async => 'fixture-token',
      projectId: 'project',
      locale: 'en',
      manifest: {},
      journal: AiAgentJournal(directory),
      onQuery: (_, _) async => {},
      onAsk: (_) async => const AiAgentUserReply.cancelled(),
      onBatch: (_) async {
        edits++;
        return {};
      },
    );

    final first = newSession();
    final restarted = newSession();
    final reopened = newSession();
    try {
      await first.journal!.installationId();
      final closing = expectLater(
        first.send(
          'edit',
          conversationId: 'chat',
          selection: {
            'row_ids': [1],
          },
        ),
        throwsA(isA<AiAgentException>()),
      );
      await firstRequest.future.timeout(const Duration(seconds: 4));
      final saved = await first.journal!.readTurn(first.scopeFor('chat'));
      expect(saved?['request'], requests.single);
      expect(saved?['run_id'], isNull);
      await first.close();
      await closing;
      expect(await restarted.hasSavedRun('chat'), isTrue);
      expect(
        await restarted.resume('chat').timeout(const Duration(seconds: 4)),
        'Recovered.',
      );
      expect(requests, hasLength(2));
      expect(requests.last, requests.first);
      expect(edits, 0);
      expect(await restarted.hasSavedRun('chat'), isFalse);
      // Simulate exiting after the terminal frame arrived before the chat saved it.
      await restarted.close();
      final completion = (await reopened.pendingCompletions('chat')).single;
      expect(completion.text, 'Recovered.');
      expect(completion.deliveryId, 'run');
      expect(await reopened.pendingCompletions('another-chat'), isEmpty);
      // The next project save acknowledges the message, with no network retry.
      await reopened.acknowledgeCompletion('chat', completion);
      expect(await reopened.pendingCompletions('chat'), isEmpty);
      expect(requests, hasLength(2));
    } finally {
      await restarted.close();
      await reopened.close();
      await Future.wait(sockets.map((socket) => socket.close()));
      await server.close(force: true);
      await directory.delete(recursive: true);
    }
  });

  for (final reauth in [true, false]) {
    final reason = reauth ? 'token expiry' : 'backpressure';
    test(
      'reconnect after $reason replays the receipt without a second edit',
      () async {
        final directory = await Directory.systemTemp.createTemp(
          'mixroom-journal-',
        );
        final journal = AiAgentJournal(directory);
        final device = await journal.installationId();
        expect(await AiAgentJournal(directory).installationId(), device);
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        final failures = <Object>[];
        var connections = 0;
        var edits = 0;
        var refreshes = 0;
        final firstClosed = Completer<void>();
        final receiptDelivered = Completer<void>();
        final editStarted = Completer<void>();
        final steeringReceived = Completer<void>();
        final steeringFrames = <Map<String, dynamic>>[];
        final batch = <String, dynamic>{
          'type': 'command.exec_batch',
          'v': 1,
          'run_id': 'run',
          'project_id': 'project',
          'batch_id': 'batch',
          'cursor': '100-0',
        };

        server.listen((request) async {
          if (!WebSocketTransformer.isUpgradeRequest(request)) {
            request.response.statusCode = HttpStatus.notFound;
            await request.response.close();
            return;
          }
          final socket = await WebSocketTransformer.upgrade(request);
          final connection = ++connections;
          socket.listen((raw) async {
            try {
              final frame = jsonDecode(raw as String) as Map<String, dynamic>;
              switch (frame['type']) {
                case 'hello':
                  expect(frame['replay'], isTrue);
                  if (connection == 2) {
                    expect(frame['resume']['run_id'], 'run');
                    expect(
                      frame['access_token'],
                      reauth ? 'refreshed-token' : 'original-token',
                    );
                  }
                  socket.add(
                    jsonEncode({
                      'type': 'session.ready',
                      'replay': true,
                      'steering': !reauth,
                      if (connection == 2) 'resumed_run': {'run_id': 'run'},
                    }),
                  );
                  if (connection == 2) {
                    socket.add(jsonEncode({...batch, 'run_id': 'old-run'}));
                    socket.add(
                      jsonEncode({...batch, 'project_id': 'other-project'}),
                    );
                    final pending = {...batch}..remove('cursor');
                    socket.add(jsonEncode(pending));
                  }
                case 'user.message':
                  expect(connection, 1);
                  socket.add(
                    jsonEncode({
                      'type': 'run.status',
                      'state': 'queued',
                      'request_id': frame['message_id'],
                      'run_id': 'run',
                    }),
                  );
                  socket.add(jsonEncode(batch));
                case 'user.steer':
                  steeringFrames.add(frame);
                  if (connection == 1) {
                    steeringReceived.complete();
                  } else {
                    socket.add(
                      jsonEncode({
                        'type': 'steering.ack',
                        'run_id': 'run',
                        'project_id': 'project',
                        'steering_id': frame['steering_id'],
                        'accepted': true,
                      }),
                    );
                  }
                case 'command.result':
                  expect(frame['run_id'], 'run');
                  expect(frame['project_id'], 'project');
                  expect(frame['batch_id'], 'batch');
                  if (connection == 1) {
                    socket.add(
                      jsonEncode({
                        'type': 'error',
                        if (!reauth) 'run_id': 'run',
                        'error': {
                          'code': reauth ? 'reauth_required' : 'busy',
                          'retryable': !reauth,
                        },
                      }),
                    );
                    if (reauth) unawaited(socket.close(4401));
                    if (!firstClosed.isCompleted) firstClosed.complete();
                  } else {
                    if (!receiptDelivered.isCompleted) {
                      receiptDelivered.complete();
                    }
                    socket.add(
                      jsonEncode({
                        'type': 'assistant.done',
                        'run_id': 'run',
                        'project_id': 'project',
                        'cursor': '101-0',
                        'text': 'Edit verified.',
                      }),
                    );
                  }
              }
            } catch (error) {
              failures.add(error);
            }
          });
        });

        final session = AiAgentSession(
          url: 'ws://127.0.0.1:${server.port}/v1/ai/ws',
          tokenProvider: () async => 'original-token',
          refreshTokenProvider: () async {
            refreshes++;
            return 'refreshed-token';
          },
          projectId: 'project',
          locale: 'en',
          manifest: {'device_id': device},
          journal: journal,
          onQuery: (_, _) async => {},
          onAsk: (_) async => const AiAgentUserReply.cancelled(),
          onBatch: (frame) async {
            edits++;
            expect(frame['run_id'], 'run');
            expect(frame['project_id'], 'project');
            if (!reauth) {
              editStarted.complete();
              await steeringReceived.future;
            }
            return aiAgentCommandResult(
              batchId: 'batch',
              ok: true,
              stateDigest: 'after-edit',
            );
          },
        );

        try {
          // The second gateway replays the pending operation without a cursor when
          // the first socket already advanced the client's event cursor.
          final turn = session.send('edit', conversationId: 'conversation');
          if (!reauth) {
            await editStarted.future.timeout(const Duration(seconds: 4));
            expect(await session.steer('Use 117 BPM instead.'), isTrue);
          }
          await firstClosed.future.timeout(const Duration(seconds: 4));
          await receiptDelivered.future.timeout(const Duration(seconds: 5));
          expect(await turn, 'Edit verified.');
          expect(failures, isEmpty);
          expect(connections, 2);
          expect(refreshes, reauth ? 1 : 0);
          expect(edits, 1);
          if (!reauth) {
            expect(steeringFrames, hasLength(2));
            expect(steeringFrames.first, steeringFrames.last);
          }
        } finally {
          if (!steeringReceived.isCompleted) steeringReceived.complete();
          await session.close();
          await server.close(force: true);
          await directory.delete(recursive: true);
        }
      },
    );
  }

  test(
    'an interrupted journal entry blocks a second mutation after restart',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'mixroom-journal-',
      );
      try {
        final journal = AiAgentJournal(directory);
        await journal.installationId();
        var edits = 0;
        await expectLater(
          journal.execute('scope', 'batch', () async {
            edits++;
            throw StateError('interrupted after execution');
          }),
          throwsStateError,
        );
        final restarted = AiAgentJournal(directory);
        final receipt = await restarted.execute('scope', 'batch', () async {
          edits++;
          return {};
        });
        expect(receipt, isNull);
        expect(edits, 1);
      } finally {
        await directory.delete(recursive: true);
      }
    },
  );
}
