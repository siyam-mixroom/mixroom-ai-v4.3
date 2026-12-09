import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:mixroom/helpers/daw_onboarding_prefs.dart';
import 'package:mixroom/helpers/project_manager.dart';
import 'package:mixroom/screens/audio_editor.dart';
// The fixture replaces only the physical microphone and remote server.
// ignore: depend_on_referenced_packages
import 'package:record_platform_interface/record_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'ai_v3_eval_fixture.dart';
import 'test_harness.dart';

class _Mic extends RecordPlatform {
  StreamController<Uint8List>? audio;
  RecordConfig? config;
  @override
  Future<void> create(String recorderId) async {}
  @override
  Future<bool> hasPermission(String recorderId, {bool request = true}) async =>
      true;
  @override
  Future<Stream<Uint8List>> startStream(
    String recorderId,
    RecordConfig config,
  ) async {
    this.config = config;
    audio = StreamController();
    return audio!.stream;
  }

  @override
  Stream<RecordState> onStateChanged(String id) => const Stream.empty();
  @override
  Future<String?> stop(String id) async {
    await audio?.close();
    return null;
  }

  @override
  Future<void> dispose(String id) async {}
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _LocalOnly extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) =>
      super.createHttpClient(context)
        ..findProxy = (uri) {
          if (uri.host == '127.0.0.1') return 'DIRECT';
          throw const SocketException(
            'Only loopback is available in this fixture',
          );
        };
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('dictates into the real editor and leaves the message editable', (
    tester,
  ) async {
    expect(
      const String.fromEnvironment('AI_DICTATION_BASE_URL'),
      'http://127.0.0.1:49389',
    );
    final mic = _Mic();
    final platform = RecordPlatform.instance;
    RecordPlatform.instance = mic;
    final overrides = HttpOverrides.current;
    HttpOverrides.global = _LocalOnly();
    final root = await Directory.systemTemp.createTemp(
      'mixroom-chat-dictation-',
    );
    ProjectManager.setRootDirectoryForTesting(root);
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 49389);
    var uploads = 0;
    String? authorization;
    Uint8List? bytes;
    const transcript = 'Use a warm piano at 90 BPM.';
    server.listen((req) async {
      req.response.headers.contentType = ContentType.json;
      if (req.uri.path == '/v1/ai/dev/token') {
        req.response.write(jsonEncode({'access_token': 'fixture'}));
      } else if (req.uri.path == '/v1/ai/dictation/transcriptions') {
        authorization = req.headers.value('authorization');
        final data = await req.fold<BytesBuilder>(
          BytesBuilder(),
          (b, c) => b..add(c),
        );
        bytes = data.takeBytes();
        uploads++;
        req.response.write(jsonEncode({'text': transcript}));
      } else {
        req.response.statusCode = HttpStatus.notFound;
      }
      await req.response.close();
    });
    addTearDown(() async {
      RecordPlatform.instance = platform;
      HttpOverrides.global = overrides;
      await server.close(force: true);
      ProjectManager.setRootDirectoryForTesting(null);
      await root.delete(recursive: true);
    });
    SharedPreferences.setMockInitialValues({});
    await DawOnboardingPrefs.markSeen(null);
    await DawOnboardingPrefs.markSeen('integration-user');
    final fixture = await createDevelopmentEvalFixture('empty_one_row');
    await tester.pumpWidget(
      buildIntegrationTestApp(
        home: AudioEditorScreen(mode: 'edit', projectDir: fixture.directory),
      ),
    );
    Future<void> waitFor(Finder finder) async {
      for (var i = 0; i < 160 && finder.evaluate().isEmpty; i++) {
        await tester.pump(const Duration(milliseconds: 150));
      }
      expect(finder, findsWidgets);
    }

    final dictate = find.byTooltip('Dictate message');
    await waitFor(dictate);
    await tester.tap(dictate.first);
    final consent = find.text('Allow dictation');
    await waitFor(consent);
    await tester.tap(consent.first);
    final cancel = find.byTooltip('Cancel dictation');
    final finish = find.byTooltip('Finish dictation');
    await waitFor(finish);
    await tester.tap(cancel.first);
    await waitFor(dictate);
    expect(uploads, 0);
    await tester.tap(dictate.first);
    await waitFor(finish);
    mic.audio!.add(Uint8List.fromList([1, 0, 2, 0]));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(finish.first);
    for (var i = 0; i < 100 && find.text(transcript).evaluate().isEmpty; i++) {
      await tester.pump(const Duration(milliseconds: 100));
      final insert = find.text('Insert at cursor');
      if (insert.evaluate().isNotEmpty) await tester.tap(insert.first);
    }
    final draft = find.byWidgetPredicate(
      (w) => w is EditableText && w.controller.text == transcript,
    );
    expect(draft, findsOneWidget);
    expect(uploads, 1);
    expect(authorization, 'Bearer fixture');
    expect(bytes!.sublist(0, 4), ascii.encode('RIFF'));
    expect(mic.config!.encoder, AudioEncoder.pcm16bits);
    expect(mic.config!.sampleRate, 16000);
    expect(mic.config!.numChannels, 1);
    await tester.enterText(draft, 'Change the tempo.');
    expect(find.text('Change the tempo.'), findsWidgets);
    await tester.tap(find.text('Change the tempo.').first);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.keyM);
    await waitFor(finish);
    mic.audio!.add(Uint8List.fromList([3, 0, 4, 0]));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.sendKeyUpEvent(LogicalKeyboardKey.keyM);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
    await waitFor(dictate);
    expect(uploads, 2);
    expect(
      find.byWidgetPredicate(
        (w) => w is EditableText && w.controller.text.contains(transcript),
      ),
      findsOneWidget,
    );
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 350));
  });
}
