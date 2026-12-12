import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:mixroom/widgets/chat_dictation_strip.dart';
import 'package:mixroom/widgets/chat_usage_ring.dart';
import 'package:mixroom/widgets/editor_bottom_ui.dart';
import 'package:mixroom/config/llm_config.dart';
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
      } else if (req.uri.path == '/v1/ai/me/quota') {
        req.response.write(
          jsonEncode({
            'daily': {'used': 8, 'remaining': 12, 'limit': 20},
            'weekly': {'used': 15, 'remaining': 85, 'limit': 100},
            'extra_prompts_remaining': 0,
            'can_submit': true,
          }),
        );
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
    final capture = GlobalKey();
    await tester.pumpWidget(
      RepaintBoundary(
        key: capture,
        child: buildIntegrationTestApp(
          home: AudioEditorScreen(mode: 'edit', projectDir: fixture.directory),
        ),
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
    expect(find.text('Agent'), findsNothing);
    final ring = find.byType(ChatUsageRing);
    await waitFor(ring);
    if (LlmConfig.aiAgentEnabled) {
      await waitFor(
        find.byTooltip(
          'Prompt usage\nDaily  8/20 · 60% left\nWeekly  15/100 · 85% left',
        ),
      );
    }
    await tester.tap(ring.first);
    await waitFor(find.text('Prompt usage'));
    final close = find.text('Close').hitTestable();
    await waitFor(close);
    await tester.tap(close.last);
    await waitFor(dictate.hitTestable());
    await tester.tap(dictate.first);
    final consent = find.text('Allow dictation');
    await waitFor(consent);
    await tester.tap(consent.first);
    final cancel = find.byTooltip('Cancel dictation');
    final finish = find.byTooltip('Stop dictation');
    await waitFor(finish);
    final strip = find.byType(ChatDictationStrip);
    expect(
      tester.getCenter(cancel.first).dx,
      lessThan(tester.getCenter(strip).dx),
    );
    expect(
      tester.getCenter(finish.first).dx,
      greaterThan(tester.getCenter(strip).dx),
    );
    expect(find.byIcon(Icons.check).hitTestable(), findsNothing);
    await tester.tap(cancel.first);
    await waitFor(dictate);
    expect(uploads, 0);
    await tester.tap(dictate.first);
    await waitFor(finish);
    final pcm = ByteData(2 * 640 * 150);
    for (var i = 0; i < pcm.lengthInBytes ~/ 2; i++) {
      final envelope =
          math.max(0.0, math.sin(i / 3700)) *
          (0.1 + 0.9 * math.sin(i / 1200).abs());
      pcm.setInt16(
        i * 2,
        (11500 * envelope * math.sin(i / 11)).round(),
        Endian.little,
      );
    }
    mic.audio!.add(pcm.buffer.asUint8List());
    await tester.pump(const Duration(milliseconds: 100));
    final levels = tester.widget<ChatDictationStrip>(strip).waveform;
    expect(
      List.generate(150, levels.recent).any((level) => level > .6),
      isTrue,
    );
    const output = String.fromEnvironment('DICTATION_UI_CAPTURE');
    if (output.isNotEmpty) {
      final surface = find
          .ancestor(of: strip, matching: find.byType(EditorBottomGlassSurface))
          .first;
      final boundary =
          capture.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final img = await boundary.toImage(pixelRatio: 2);
      final rect = tester.getRect(surface);
      final origin = boundary.globalToLocal(rect.topLeft);
      final src = Rect.fromLTWH(
        origin.dx * 2,
        origin.dy * 2,
        rect.width * 2,
        rect.height * 2,
      );
      final recorder = ui.PictureRecorder();
      Canvas(recorder).drawImageRect(img, src, Offset.zero & src.size, Paint());
      final picture = recorder.endRecording();
      final cropped = await picture.toImage(
        src.width.ceil(),
        src.height.ceil(),
      );
      final png = await cropped.toByteData(format: ui.ImageByteFormat.png);
      await File(output).writeAsBytes(png!.buffer.asUint8List());
      cropped.dispose();
      picture.dispose();
      img.dispose();
    }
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
