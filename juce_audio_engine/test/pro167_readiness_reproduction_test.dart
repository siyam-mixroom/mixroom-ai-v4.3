// This test also runs unchanged against the ticket's base production API.
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:juce_audio_engine/juce_audio_engine.dart';

Map<String, dynamic> snapshot({bool deviceOpen = true}) => {
      'implementation': 'v2',
      'intent': 'playbackOnly',
      'captureConsistency': 'stable',
      'outputs': [
        {
          'direction': 'output',
          'nativePortType': 'Speaker',
          'normalizedKind': 'builtIn',
          'uid': 'test-speaker',
          'name': 'Test speaker',
          'channelCount': 2,
        },
      ],
      'session': {
        'category': 'AVAudioSessionCategoryPlayback',
        'mode': 'AVAudioSessionModeDefault',
        'sampleRateHz': 48000.0,
        'ioBufferDurationSeconds': 256 / 48000,
        'inputChannelCount': 0,
        'outputChannelCount': 2,
      },
      'juce': {
        'deviceOpen': deviceOpen,
        'audioCallbackAttached': true,
        'sampleRateHz': 48000.0,
        'bufferFrames': 256,
        'activeInputChannels': 0,
        'activeOutputChannels': 2,
      },
    };

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('juce_audio_engine');
  var callbackCode = 'ok';
  var deviceOpen = true;

  setUp(() async {
    callbackCode = 'ok';
    deviceOpen = true;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      switch (call.method) {
        case 'initialisePlaybackV2':
          return {
            'success': true,
            'diagnosticCode': 'ok',
            'snapshot': snapshot()
          };
        case 'getAudioRouteSnapshotV2':
          return snapshot(deviceOpen: deviceOpen);
        case 'validatePlaybackV2':
          return callbackCode;
        default:
          throw StateError('Unexpected native call: ${call.method}');
      }
    });
    expect(
      (await JuceAudioEngine.initialisePlaybackV2(
              platformOverride: TargetPlatform.iOS))
          .success,
      isTrue,
    );
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  test('control: healthy output is ready', () async {
    expect(
        await JuceAudioEngine.validatePlaybackV2(
            platformOverride: TargetPlatform.iOS),
        isTrue);
  });

  test(
      'lost callbacks reject an unchanged healthy-looking snapshot and can recover',
      () async {
    callbackCode = 'actual_state_unavailable';
    expect(
        await JuceAudioEngine.validatePlaybackV2(
            platformOverride: TargetPlatform.iOS),
        isFalse);
    callbackCode = 'ok';
    expect(
        await JuceAudioEngine.validatePlaybackV2(
            platformOverride: TargetPlatform.iOS),
        isTrue);
  });

  test('control: closed output is not ready', () async {
    deviceOpen = false;
    expect(
        await JuceAudioEngine.validatePlaybackV2(
            platformOverride: TargetPlatform.iOS),
        isFalse);
  });
}
