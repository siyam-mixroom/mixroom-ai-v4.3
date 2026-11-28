import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:mixroom/config/llm_config.dart';
import 'package:mixroom/helpers/project_manager.dart';
import 'package:mixroom/screens/audio_editor.dart';

import 'ai_v3_eval_fixture.dart';
import 'test_harness.dart';

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;
  final endpoint = Uri.tryParse(LlmConfig.aiAgentBaseUrl);
  final enabled = endpoint?.scheme == 'ws' && endpoint?.host == '127.0.0.1';

  testWidgets('native assistant tempo edit is applied once across reconnect', (
    tester,
  ) async {
    final root = await Directory.systemTemp.createTemp('mixroom-native-agent-');
    ProjectManager.setRootDirectoryForTesting(root);
    addTearDown(() async {
      ProjectManager.setRootDirectoryForTesting(null);
      await root.delete(recursive: true);
    });
    final directory = await createDevelopmentEvalFixture('empty_one_row');
    final controller = AudioEditorEvaluationController();
    final gateway = await _LoopbackGateway.start(endpoint!.port);
    try {
      await tester.pumpWidget(
        buildIntegrationTestApp(
          home: AudioEditorScreen(
            mode: 'edit',
            projectDir: directory.directory,
            isProEntitled: true,
            evaluationController: controller,
          ),
        ),
      );
      final deadline = DateTime.now().add(const Duration(minutes: 2));
      while (!controller.isAttached ||
          controller.snapshot()['project_ready'] != true) {
        if (DateTime.now().isAfter(deadline)) fail('The editor did not start.');
        await tester.pump(const Duration(milliseconds: 100));
      }
      final initial = controller.snapshot();
      final tempo = initial['tempo_bpm'];
      final undoDepth = initial['undo_depth'] as int;
      await tester.runAsync(
        () => controller
            .submit('Set the tempo to 111 BPM.')
            .timeout(const Duration(seconds: 30)),
      );
      expect(gateway.errors, isEmpty);
      expect(gateway.receipts, hasLength(2));
      expect(gateway.receipts.first['ok'], isTrue);
      expect(
        gateway.receipts.last['state_digest'],
        gateway.receipts.first['state_digest'],
      );
      expect(controller.snapshot()['tempo_bpm'], 111.0);
      expect(controller.snapshot()['undo_depth'], undoDepth + 1);
      await controller.undo();
      expect(controller.snapshot()['tempo_bpm'], tempo);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      await gateway.close();
    }
  }, skip: !enabled);
}

class _LoopbackGateway {
  _LoopbackGateway(this.server);

  static Future<_LoopbackGateway> start(int port) async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, port);
    final gateway = _LoopbackGateway(server);
    server.listen(gateway._handle);
    return gateway;
  }

  final HttpServer server;
  final sockets = <WebSocket>[];
  final receipts = <Map<String, dynamic>>[];
  final errors = <Object>[];
  static const run = 'native-test-run';
  Map<String, dynamic>? _batch;
  String? _project;

  Future<void> _handle(HttpRequest request) async {
    if (request.uri.path == '/v1/ai/dev/token') {
      request.response.headers.contentType = ContentType.json;
      request.response.write(jsonEncode({'access_token': 'native-fixture'}));
      await request.response.close();
      return;
    }
    final socket = await WebSocketTransformer.upgrade(request);
    sockets.add(socket);
    void send(Map<String, dynamic> frame) =>
        socket.add(jsonEncode({'v': 1, ...frame}));
    socket.listen((raw) async {
      try {
        final frame = jsonDecode(raw as String) as Map<String, dynamic>;
        switch (frame['type']) {
          case 'hello':
            final resume = frame['resume'];
            _project ??= frame['project_id'] as String;
            expect(frame['project_id'], _project);
            if (resume != null) expect(resume['run_id'], run);
            send({
              'type': 'session.ready',
              'replay': true,
              if (resume != null) 'resumed_run': {'run_id': run},
            });
            if (resume != null) {
              send({..._batch!}..remove('cursor'));
            }
          case 'user.message':
            send({
              'type': 'run.status',
              'run_id': run,
              'request_id': frame['message_id'],
              'state': 'queued',
            });
            send({
              'type': 'query.exec',
              'run_id': run,
              'project_id': _project,
              'query_id': 'snapshot',
              'name': 'project.snapshot',
              'args': {'profile': 'essential'},
              'cursor': '1-0',
            });
          case 'query.result':
            expect(frame['ok'], isTrue);
            final digest = frame['result']['state_digest'];
            expect(
              digest,
              isA<String>().having(
                (value) => value.isNotEmpty,
                'nonempty',
                true,
              ),
            );
            _batch = {
              'type': 'command.exec_batch',
              'run_id': run,
              'project_id': _project,
              'batch_id': 'set-tempo',
              'transaction_id': run,
              'label': 'Set tempo',
              'requires_confirmation': false,
              'expected_state_digest': digest,
              'cursor': '2-0',
              'commands': [
                {
                  'command_id': 'tempo',
                  'name': 'project.set_tempo',
                  'args': {
                    'bpm': 111.0,
                    'time_stretch_audio': false,
                    'preserve_pitch': true,
                  },
                },
              ],
            };
            send(_batch!);
          case 'command.result':
            receipts.add(frame);
            if (receipts.length == 1) {
              await socket.close(WebSocketStatus.goingAway);
            } else {
              send({
                'type': 'assistant.done',
                'run_id': run,
                'project_id': _project,
                'cursor': '3-0',
                'text': 'The tempo is now 111 BPM.',
              });
            }
        }
      } catch (error) {
        errors.add(error);
        send({
          'type': 'error',
          'run_id': run,
          'error': {'code': 'internal', 'message': 'Fixture failed.'},
        });
      }
    });
  }

  Future<void> close() async {
    await Future.wait(sockets.map((socket) => socket.close()));
    await server.close(force: true);
  }
}
