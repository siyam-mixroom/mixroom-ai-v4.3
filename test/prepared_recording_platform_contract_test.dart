import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:juce_audio_engine/juce_audio_engine.dart';
import 'package:juce_audio_engine/prepared_recording_session.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('juce_audio_engine');
  final calls = <MethodCall>[];
  Map<String, Object> reply = {};
  setUp(() {
    calls.clear();
    reply = {
      'success': true,
      'token': 'native-token',
      'generation': 8,
      'sampleRate': 48000,
      'bufferFrames': 128,
      'channelCount': 1,
    };
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          calls.add(call);
          return call.method == 'releasePreparedRecording' ? null : reply;
        });
  });
  tearDown(
    () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null),
  );
  Future<PreparedRecordingSession?> prepare() =>
      JuceAudioEngine.prepareRecordingSession(
        path: '/temporary/prepared.wav',
        generation: 8,
        channelStart: 0,
        channelCount: 1,
      );

  test(
    'activation forwards the native token, generation, take and transport mode',
    () async {
      final session = await prepare();
      expect(session, isNotNull);
      expect(calls.single.arguments['channelCount'], 1);
      reply = {'success': true, 'diagnosticCode': 'ok'};
      final started = await JuceAudioEngine.activatePreparedRecording(
        session!,
        takeId: 'take-123',
        transport: PreparedRecordingTransport.punchIn,
        positionSeconds: 4,
      );
      expect(started.success, isTrue);
      expect(calls.last.arguments, {
        'token': 'native-token',
        'generation': 8,
        'takeId': 'take-123',
        'transportMode': 0,
        'positionSeconds': 4.0,
      });
    },
  );
  test('an unusable native writer is released by its own token', () async {
    reply['bufferFrames'] = 0;
    expect(await prepare(), isNull);
    expect(calls.map((c) => c.method), [
      'prepareRecordingSession',
      'releasePreparedRecording',
    ]);
    expect(calls.last.arguments, {'token': 'native-token'});
  });
  test('storage errors retain an actionable diagnostic', () async {
    reply = {'success': false, 'diagnosticCode': 'writer_prepare_failed'};
    await expectLater(
      prepare(),
      throwsA(
        isA<PlatformException>().having(
          (error) => error.code,
          'code',
          'writer_prepare_failed',
        ),
      ),
    );
    expect(calls, hasLength(1));
  });
  test('a stale file-preparation reply releases its cleanup handle without readiness', () async {
    reply = {
      'success': false,
      'token': 'unsealed-writer',
      'diagnosticCode': 'stale_generation',
    };
    expect(await prepare(), isNull);
    expect(calls.map((call) => call.method), [
      'prepareRecordingSession',
      'releasePreparedRecording',
    ]);
    expect(calls.last.arguments, {'token': 'unsealed-writer'});
  });
}
