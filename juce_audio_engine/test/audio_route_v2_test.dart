import 'package:flutter_test/flutter_test.dart';
import 'package:juce_audio_engine/audio_route_v2.dart';

AudioRouteSnapshotV2 snapshot({
  List<AudioRouteEndpointV2> inputs = const <AudioRouteEndpointV2>[],
  List<AudioRouteEndpointV2> outputs = const <AudioRouteEndpointV2>[],
  AudioSessionFactsV2 session = const AudioSessionFactsV2(),
  JuceRouteFactsV2 juce = const JuceRouteFactsV2(),
}) {
  return AudioRouteSnapshotV2(
    capturedAtUtc: DateTime.utc(2026, 8, 8),
    captureDurationMs: 3,
    implementation: BluetoothImplementationV2.legacy,
    generation: null,
    transitionId: null,
    coordinatorManaged: false,
    captureConsistency: AudioRouteCaptureConsistencyV2.stable,
    inputs: inputs,
    outputs: outputs,
    session: session,
    juce: juce,
    unavailableReasons: const <String, String>{},
  );
}

void main() {
  test('route endpoint parses optional CoreAudio clock domain', () {
    final endpoint = AudioRouteEndpointV2.fromMap(<String, dynamic>{
      'direction': 'input',
      'nativePortType': 'builtIn',
      'normalizedKind': 'builtIn',
      'uid': 'input-uid',
      'name': 'Input',
      'channelCount': 2,
      'clockDomain': 42,
    });

    expect(endpoint.channelCount, 2);
    expect(endpoint.clockDomain, 42);
    expect(endpoint.toRawMap()['clockDomain'], 42);
  });

  test('monitoring intent round-trips through route snapshots', () {
    final parsed = AudioRouteSnapshotV2.fromMap(<String, dynamic>{
      'intent': 'monitoring',
    });

    expect(parsed.intent, AudioRouteIntentV2.monitoring);
    expect(parsed.toRawMap()['intent'], 'monitoring');
  });

  test('parses every endpoint and preserves unknown native port types', () {
    final parsed = AudioRouteSnapshotV2.fromMap(<String, dynamic>{
      'schemaVersion': 1,
      'capturedAtUtc': '2026-08-08T10:00:00Z',
      'captureDurationMs': 7,
      'implementation': 'legacy',
      'generation': null,
      'transitionId': null,
      'coordinatorManaged': false,
      'captureConsistency': 'stable',
      'inputs': <Map<String, dynamic>>[
        <String, dynamic>{
          'direction': 'input',
          'nativePortType': 'BluetoothHFP',
          'normalizedKind': 'bluetoothDuplex',
          'uid': 'input-a',
          'name': 'Headset microphone',
          'channelCount': 1,
        },
        <String, dynamic>{
          'direction': 'input',
          'nativePortType': 'FutureInputPort',
          'normalizedKind': 'unknown',
          'uid': 'input-b',
          'name': 'Future input',
          'channelCount': 0,
        },
      ],
      'outputs': <Map<String, dynamic>>[
        <String, dynamic>{
          'direction': 'output',
          'nativePortType': 'BluetoothA2DPOutput',
          'normalizedKind': 'bluetoothMedia',
          'uid': 'output-a',
          'name': 'Headphones',
          'channelCount': 2,
        },
        <String, dynamic>{
          'direction': 'output',
          'nativePortType': 'FutureOutputPort',
          'normalizedKind': 'unknown',
          'uid': 'output-b',
          'name': 'Future output',
          'channelCount': null,
        },
      ],
      'session': <String, dynamic>{},
      'juce': <String, dynamic>{},
      'unavailableReasons': <String, String>{},
      'futureField': 'ignored',
    });

    expect(parsed.inputs, hasLength(2));
    expect(parsed.outputs, hasLength(2));
    expect(parsed.outputs.last.nativePortType, 'FutureOutputPort');
    expect(parsed.outputs.last.normalizedKind, AudioRouteKindV2.unknown);
    expect(parsed.outputs.last.channelCount, isNull);
    expect(parsed.inputs.last.channelCount, 0);
    expect(parsed.hasBluetoothOutput, isTrue);
  });

  test('keeps missing diagnostic values distinct from legitimate zero', () {
    final parsed = AudioRouteSnapshotV2.fromMap(<String, dynamic>{
      'capturedAtUtc': '2026-08-08T10:00:00Z',
      'captureDurationMs': 0,
      'captureConsistency': 'unavailable',
      'session': <String, dynamic>{
        'inputChannelCount': 0,
        'outputChannelCount': null,
      },
      'juce': <String, dynamic>{
        'activeInputChannels': 0,
        'activeOutputChannels': null,
        'xRunCount': null,
      },
      'unavailableReasons': <String, String>{
        'juce.xRunCount': 'unsupportedByIosBackend',
      },
    });

    expect(parsed.session.inputChannelCount, 0);
    expect(parsed.session.outputChannelCount, isNull);
    expect(parsed.juce.activeInputChannels, 0);
    expect(parsed.juce.activeOutputChannels, isNull);
    expect(parsed.juce.inputOpen, isFalse);
    expect(parsed.juce.xRunCount, isNull);
    expect(
      parsed.unavailableReasons['juce.xRunCount'],
      'unsupportedByIosBackend',
    );
  });

  test('parses read-only observation evidence independently of coordinator',
      () {
    final parsed = AudioRouteSnapshotV2.fromMap(<String, dynamic>{
      'capturedAtUtc': '2026-08-11T01:00:00Z',
      'implementation': 'v2',
      'generation': 2,
      'transitionId': null,
      'coordinatorManaged': false,
      'captureConsistency': 'stable',
      'observation': <String, dynamic>{
        'active': true,
        'meaningfulChangeCount': 2,
        'lastCause': 'oldDeviceUnavailable',
      },
    });

    expect(parsed.generation, 2);
    expect(parsed.coordinatorManaged, isFalse);
    expect(parsed.observation.active, isTrue);
    expect(parsed.observation.meaningfulChangeCount, 2);
    expect(parsed.observation.lastCause, 'oldDeviceUnavailable');
  });

  test('input-open availability remains unknown without a JUCE channel count',
      () {
    const facts = JuceRouteFactsV2(activeInputChannels: null);

    expect(facts.inputOpen, isNull);
    expect(facts.toMap()['inputOpen'], isNull);
  });

  test(
      'parses Android Oboe facts without confusing requested and accepted values',
      () {
    final facts = JuceRouteFactsV2.fromMap(<String, dynamic>{
      'requestedSampleRateHz': null,
      'sampleRateHz': 48000,
      'requestedBufferFrames': 1024,
      'bufferFrames': 960,
      'oboeSampleRateHz': 44100,
      'oboeBufferFrames': 1024,
      'routedDeviceId': '37',
      'audioBackend': 'AAudio',
      'performanceMode': 'None',
      'sharingMode': 'Shared',
      'bufferCapacityFrames': 1920,
      'framesPerBurst': 240,
      'framesPerCallback': null,
      'streamState': 'Started',
      'futureOboeFact': true,
    });

    expect(facts.requestedSampleRateHz, isNull);
    expect(facts.sampleRateHz, 48000);
    expect(facts.requestedBufferFrames, 1024);
    expect(facts.bufferFrames, 960);
    expect(facts.oboeSampleRateHz, 44100);
    expect(facts.oboeBufferFrames, 1024);
    expect(facts.routedDeviceId, '37');
    expect(facts.audioBackend, 'AAudio');
    expect(facts.performanceMode, 'None');
    expect(facts.framesPerCallback, isNull);
  });

  test('preserves AVAudioSession and JUCE disagreement', () {
    final value = snapshot(
      session: const AudioSessionFactsV2(
        sampleRateHz: 48000,
        inputChannelCount: 1,
        outputChannelCount: 2,
      ),
      juce: const JuceRouteFactsV2(
        sampleRateHz: 44100,
        bufferFrames: 512,
        activeInputChannels: 0,
        activeOutputChannels: 2,
      ),
    );
    final reparsed = AudioRouteSnapshotV2.fromMap(value.toRawMap());

    expect(reparsed.session.sampleRateHz, 48000);
    expect(reparsed.juce.sampleRateHz, 44100);
    expect(reparsed.session.inputChannelCount, 1);
    expect(reparsed.juce.activeInputChannels, 0);
    expect(reparsed.juce.inputOpen, isFalse);
  });

  test('playback startup result preserves verified snapshot and future fields',
      () {
    final result = AudioPlaybackStartupResultV2.fromMap(<String, dynamic>{
      'success': true,
      'diagnosticCode': 'ok',
      'bluetoothCommunicationQualityReduced': true,
      'futureResultField': true,
      'snapshot': snapshot().toRawMap()
        ..['implementation'] = 'v2'
        ..['futureSnapshotField'] = 'ignored',
    });

    expect(result.success, isTrue);
    expect(result.diagnosticCode, 'ok');
    expect(result.bluetoothCommunicationQualityReduced, isTrue);
    expect(result.playbackDeferred, isFalse);
    expect(result.audioHoldReason, 'none');
    expect(result.snapshot.implementation, BluetoothImplementationV2.v2);
  });

  test('deferred playback is explicit and absent means the device opened', () {
    final deferred = AudioPlaybackStartupResultV2.fromMap(<String, dynamic>{
      'success': true,
      'diagnosticCode': 'audio_held_by_another_app',
      'playbackDeferred': true,
      'audioHoldReason': 'app_call',
      'snapshot': snapshot().toRawMap(),
    });
    final omitted = AudioPlaybackStartupResultV2.fromMap(<String, dynamic>{
      'success': true,
      'diagnosticCode': 'ok',
      'snapshot': snapshot().toRawMap(),
    });

    expect(deferred.playbackDeferred, isTrue);
    expect(deferred.diagnosticCode, 'audio_held_by_another_app');
    expect(deferred.audioHoldReason, 'app_call');
    expect(omitted.playbackDeferred, isFalse);
    expect(omitted.audioHoldReason, 'none');
  });

  test('JUCE callback readiness remains nullable and forward compatible', () {
    final present = JuceRouteFactsV2.fromMap(<String, dynamic>{
      'audioCallbackAttached': true,
    });
    final missing = JuceRouteFactsV2.fromMap(const <String, dynamic>{});

    expect(present.audioCallbackAttached, isTrue);
    expect(missing.audioCallbackAttached, isNull);
  });

  test('macOS clock facts preserve native graph and callback agreement', () {
    final facts = JuceRouteFactsV2.fromMap(<String, dynamic>{
      'sampleRateHz': 16000,
      'bufferFrames': 320,
      'projectGraphSampleRateHz': 16000,
      'projectGraphBufferFrames': 320,
      'outputCallbackProofSampleRateHz': 16000,
      'outputCallbackProofFrames': 320,
    });

    expect(facts.projectGraphSampleRateHz, 16000);
    expect(facts.projectGraphBufferFrames, 320);
    expect(facts.outputCallbackProofSampleRateHz, 16000);
    expect(facts.outputCallbackProofFrames, 320);
    expect(facts.toMap()['outputCallbackProofFrames'], 320);
  });

  test('missing playback startup snapshot fails closed', () {
    final result = AudioPlaybackStartupResultV2.fromMap(<String, dynamic>{
      'success': false,
      'diagnosticCode': 'actual_state_unavailable',
    });

    expect(result.success, isFalse);
    expect(
      result.snapshot.captureConsistency,
      AudioRouteCaptureConsistencyV2.unavailable,
    );
  });

  test('route-change event preserves generation and tolerates future fields',
      () {
    final event = AudioRouteChangeEventV2.fromMap(<String, dynamic>{
      'generation': 7,
      'cause': 'defaultOutputChanged',
      'fingerprint': 'output-7',
      'transportWasPlaying': true,
      'snapshot': <String, dynamic>{
        'implementation': 'v2',
        'generation': 7,
        'captureConsistency': 'stable',
      },
      'futureField': <String, Object>{'ignored': true},
    });

    expect(event.generation, 7);
    expect(event.fingerprint, 'output-7');
    expect(event.transportWasPlaying, isTrue);
    expect(event.requiresReconfiguration, isFalse);
    expect(event.snapshot.implementation, BluetoothImplementationV2.v2);
  });

  test('route-change event carries explicit forced reconfiguration evidence',
      () {
    final event = AudioRouteChangeEventV2.fromMap(<String, dynamic>{
      'generation': 8,
      'cause': 'nativeStreamDisconnected',
      'fingerprint': 'unchanged-output',
      'requiresReconfiguration': true,
      'snapshot': <String, dynamic>{
        'implementation': 'v2',
        'generation': 8,
        'captureConsistency': 'stable',
      },
    });

    expect(event.requiresReconfiguration, isTrue);
  });

  test('interruption diagnostics are optional and forward compatible', () {
    final withFacts = AudioRouteSnapshotV2.fromMap(<String, dynamic>{
      'implementation': 'v2',
      'captureConsistency': 'stable',
      'interruption': <String, dynamic>{
        'phase': 'ended',
        'wasSuspended': true,
        'shouldResumeHint': true,
        'reason': 1,
        'recoveryOutcome': 'pending',
        'futureField': 'ignored',
      },
    });
    final withoutFacts = AudioRouteSnapshotV2.fromMap(<String, dynamic>{
      'implementation': 'v2',
      'captureConsistency': 'stable',
    });

    expect(withFacts.interruption?.phase, 'ended');
    expect(withFacts.interruption?.wasSuspended, isTrue);
    expect(withFacts.interruption?.shouldResumeHint, isTrue);
    expect(withFacts.interruption?.reason, 1);
    expect(withFacts.interruption?.recoveryOutcome, 'pending');
    expect(withoutFacts.interruption, isNull);
  });

  test('legacy SCO probe diagnostics preserve the physical validation gate',
      () {
    final snapshot = AudioRouteSnapshotV2.fromMap(<String, dynamic>{
      'implementation': 'v2',
      'captureConsistency': 'stable',
      'duplexProbe': <String, dynamic>{
        'status': 'restored',
        'diagnosticCode': 'ok',
        'validationStage': 'complete',
        'categoryOptions': <String>[],
        'selectionMode': 'androidLegacySco',
        'physicalValidationPending': true,
        'operationId': 4,
        'elapsedMs': 1700,
      },
    });

    expect(snapshot.duplexProbe?.selectionMode, 'androidLegacySco');
    expect(snapshot.duplexProbe?.physicalValidationPending, isTrue);
    expect(
      snapshot.duplexProbe?.toRawMap()['physicalValidationPending'],
      isTrue,
    );
  });

  test('independent-input probe preserves separate callback facts', () {
    final snapshot = AudioRouteSnapshotV2.fromMap(<String, dynamic>{
      'implementation': 'v2',
      'captureConsistency': 'stable',
      'duplexProbe': <String, dynamic>{
        'status': 'restored',
        'diagnosticCode': 'ok',
        'validationStage': 'duplexVerified',
        'categoryOptions': <String>[],
        'selectionMode': 'macOSIndependentInput',
        'actualCallbackCount': 2,
        'inputCallbackCount': 2,
        'outputCallbackCount': 1,
        'inputSampleRateHz': 16000.0,
        'inputBufferFrames': 512,
        'operationId': 7,
        'elapsedMs': 850,
      },
    });

    final probe = snapshot.duplexProbe;
    expect(probe?.inputCallbackCount, 2);
    expect(probe?.outputCallbackCount, 1);
    expect(probe?.inputSampleRateHz, 16000.0);
    expect(probe?.inputBufferFrames, 512);
    expect(probe?.toRawMap()['selectionMode'], 'macOSIndependentInput');
  });

  test('transition result parses fallback and fails closed without snapshot',
      () {
    final fallback = AudioRouteTransitionResultV2.fromMap(<String, dynamic>{
      'status': 'fallback',
      'generation': 9,
      'transitionId': 3,
      'diagnosticCode': 'fallback_succeeded',
      'elapsedMs': 24,
      'bluetoothCommunicationQualityReduced': true,
      'snapshot': <String, dynamic>{
        'implementation': 'v2',
        'captureConsistency': 'stable',
      },
    });
    final malformed = AudioRouteTransitionResultV2.fromMap(<String, dynamic>{});

    expect(fallback.succeeded, isTrue);
    expect(fallback.status, AudioRouteTransitionStatusV2.fallback);
    expect(fallback.bluetoothCommunicationQualityReduced, isTrue);
    expect(malformed.succeeded, isFalse);
    expect(malformed.bluetoothCommunicationQualityReduced, isFalse);
    expect(
      malformed.snapshot.captureConsistency,
      AudioRouteCaptureConsistencyV2.unavailable,
    );
  });
}
