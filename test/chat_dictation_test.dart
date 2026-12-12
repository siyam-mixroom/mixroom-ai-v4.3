import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mixroom/ai/chat_dictation.dart';
import 'package:mixroom/ai/chat_dictation_api.dart';

class Mic implements DictationMic {
  final audio = StreamController<Uint8List>(sync: true);
  final permission = Completer<void>()..complete();
  bool released = false;
  @override
  Future<Stream<Uint8List>> start(bool Function() current) async {
    await permission.future;
    return audio.stream;
  }

  @override
  Future<void> stop() => audio.close();
  @override
  Future<void> dispose() async {
    released = true;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const phrase = '피아노 at 90 BPM.';
  late Mic mic;
  late TextEditingController draft;
  late ChatDictation controller;
  late List<String> errors;
  late List<http.Request> requests;
  late Completer<http.Response> reply;
  late Completer<void> posted;
  late bool scope;

  setUp(() {
    mic = Mic();
    errors = [];
    requests = [];
    scope = true;
    reply = Completer();
    posted = Completer();
    draft = TextEditingController.fromValue(
      const TextEditingValue(
        text: 'Keep this',
        selection: TextSelection(baseOffset: 5, extentOffset: 9),
      ),
    );
    controller = ChatDictation(
      draft: draft,
      micFactory: () => mic,
      report: errors.add,
      apiFactory: () => ChatDictationApi(
        origin: Uri.parse('https://dictation.test'),
        token: () async => 'session',
        refresh: () async => 'new',
        client: MockClient((r) async {
          requests.add(r);
          posted.complete();
          return reply.future;
        }),
      ),
    );
  });
  tearDown(() {
    controller.dispose();
    draft.dispose();
  });
  Future<void> start() =>
      controller.start(prepare: (_) async => true, inScope: () => scope);
  Future<void> upload() async {
    await start();
    expect(controller.phase, DictationPhase.recording);
    mic.audio.add(Uint8List.fromList([17, 0, 123, 0]));
    final done = controller.finish(() => scope);
    await posted.future;
    expect(mic.released, isTrue);
    reply.complete(
      http.Response.bytes(utf8.encode(jsonEncode({'text': phrase})), 200),
    );
    await done;
  }

  test(
    'one authenticated bounded WAV becomes one editable selection replacement',
    () async {
      await upload();
      final r = requests.single;
      expect(r.url.path, '/v1/ai/dictation/transcriptions');
      expect(r.headers['Authorization'], 'Bearer session');
      expect(r.headers['Idempotency-Key'], isNotEmpty);
      expect(r.followRedirects, isFalse);
      final bytes = r.bodyBytes;
      expect(ascii.decode(bytes.sublist(0, 4)), 'RIFF');
      expect(ByteData.sublistView(bytes).getUint32(24, Endian.little), 16000);
      expect(bytes.sublist(44), [17, 0, 123, 0]);
      expect(draft.text, 'Keep $phrase');
      expect(draft.selection.extentOffset, draft.text.length);
      expect(controller.phase, DictationPhase.idle);
    },
  );
  test(
    'typing during upload requires explicit insert even if text is restored',
    () async {
      final uploading = upload();
      await posted.future;
      final original = draft.value;
      draft.text = 'edit';
      draft.value = original;
      await uploading;
      expect(controller.phase, DictationPhase.awaitingInsert);
      expect(draft.text, 'Keep this');
      draft.selection = const TextSelection.collapsed(offset: 9);
      controller.insert(() => scope);
      expect(draft.text, 'Keep this $phrase');
    },
  );
  test('late result after a scope change is discarded', () async {
    final uploading = upload();
    await posted.future;
    scope = false;
    await uploading;
    expect(controller.phase, DictationPhase.idle);
    expect(draft.text, 'Keep this');
  });
  test('cancel during upload discards late text', () async {
    final uploading = upload();
    await posted.future;
    await controller.cancel();
    await uploading;
    expect(draft.text, 'Keep this');
    expect(errors, isEmpty);
  });
  test(
    'release during permission or disclosure cannot start a recorder',
    () async {
      final permission = Completer<bool>();
      final started = controller.start(
        prepare: (_) => permission.future,
        inScope: () => scope,
      );
      await Future<void>.delayed(Duration.zero);
      await controller.finish(() => scope);
      permission.complete(true);
      await started;
      expect(controller.phase, DictationPhase.idle);
      expect(mic.audio.hasListener, isFalse);
      expect(requests, isEmpty);
    },
  );
  test(
    'recording cancel, input failure, and digital silence preserve the draft',
    () async {
      await start();
      await controller.cancel();
      expect(mic.released, isTrue);
      mic = Mic();
      await start();
      mic.audio.addError(StateError('device gone'));
      await controller.cancel();
      expect(errors.single, contains('microphone'));
      mic = Mic();
      await start();
      mic.audio.add(Uint8List(128));
      await controller.finish(() => scope);
      expect(errors.last, contains('speech'));
      expect(draft.text, 'Keep this');
      expect(requests, isEmpty);
    },
  );
  test('private origins and release transport rules', () {
    expect(dictationOrigin('http://127.0.0.1:8000', debug: true), isNotNull);
    for (final value in [
      'http://127.0.0.1:8000',
      'http://dictation.test',
      'https://user:pass@host',
      'https://host/path',
      'https://host?q=secret',
    ]) {
      expect(dictationOrigin(value, debug: false), isNull);
    }
    expect(dictationOrigin('https://dictation.test', debug: false), isNotNull);
  });
  test('refreshes once on a definite 401, preserves request ID, never retries a 503', () async {
    final responses = [401, 503].iterator;
    final api = ChatDictationApi(
      origin: Uri.parse('https://dictation.test'),
      token: () async => 'old',
      refresh: () async => 'fresh',
      client: MockClient((r) async {
        requests.add(r);
        responses.moveNext();
        return http.Response('', responses.current);
      }),
    );
    addTearDown(api.close);
    await expectLater(
      api.transcribe(Uint8List(0)),
      throwsA(isA<DictationError>()),
    );
    expect(requests.map((r) => r.headers['Authorization']), [
      'Bearer old',
      'Bearer fresh',
    ]);
    expect(
      requests.map((r) => r.headers['Idempotency-Key']).toSet(),
      hasLength(1),
    );
  });
  test('automatically finishes at 90 seconds and truncates an oversized final chunk', () async {
    await start();
    final pcm = Uint8List(ChatDictation.maxPcmBytes + 512);
    pcm[0] = 1;
    mic.audio.add(pcm);
    await posted.future;
    expect(requests.single.bodyBytes.length, 44 + 90 * 32000);
    reply.complete(http.Response('{"text":"Done"}', 200));
    await Future<void>.delayed(Duration.zero);
    expect(controller.phase, DictationPhase.idle);
    expect(draft.text, 'Keep Done');
  });

  test(
    'account change during token refresh prevents the audio upload',
    () async {
      final api = ChatDictationApi(
        origin: Uri.parse('https://dictation.test'),
        token: () async {
          scope = false;
          return 'session';
        },
        refresh: () async => null,
        inScope: () => scope,
        client: MockClient((r) async {
          requests.add(r);
          return http.Response('', 200);
        }),
      );
      addTearDown(api.close);
      await expectLater(
        api.transcribe(Uint8List(2)),
        throwsA(isA<DictationError>()),
      );
      expect(requests, isEmpty);
    },
  );
  testWidgets('editing history treats the transcript as one undoable change', (
    tester,
  ) async {
    final undo = UndoHistoryController();
    await tester.pumpWidget(
      MaterialApp(
        home: Material(
          child: TextField(
            autofocus: true,
            controller: draft,
            undoController: undo,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 600));
    draft.value = insertDictation(draft.value, phrase);
    await tester.pump(const Duration(milliseconds: 600));
    expect(undo.value.canUndo, isTrue);
    undo.undo();
    await tester.pump();
    expect(draft.text, 'Keep this');
    await tester.pumpWidget(const SizedBox.shrink());
    undo.dispose();
  });
}
