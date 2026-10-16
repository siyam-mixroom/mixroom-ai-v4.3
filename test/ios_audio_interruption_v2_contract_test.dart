import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

String objectiveCMethod(String source, String signature) {
  final start = source.indexOf(signature);
  expect(start, isNonNegative, reason: '$signature must exist');
  final next = source.indexOf('\n- (', start + signature.length);
  return source.substring(start, next < 0 ? source.length : next);
}

void main() {
  late String plugin;
  late String editor;
  late String coordinator;
  late String jucePolicyPatch;

  setUpAll(() {
    plugin = File('juce_audio_engine/ios/Classes/JuceAudioEnginePlugin.m')
        .readAsStringSync();
    editor = File('lib/screens/audio_editor.dart').readAsStringSync();
    coordinator = File('juce_audio_engine/lib/audio_route_coordinator_v2.dart')
        .readAsStringSync();
    jucePolicyPatch = File(
      'tools/ios/juce_vendor/mixroom_ios_audio_session_policy.patch',
    ).readAsStringSync();
  });

  test(
    'native observer distinguishes interruption lifecycle without mutation',
    () {
      final observer = objectiveCMethod(
        plugin,
        '- (void)handleIOSAudioRouteChangeV2:(NSNotification *)notification {',
      );

      expect(observer, contains('AVAudioSessionInterruptionTypeKey'));
      expect(observer, contains('AVAudioSessionInterruptionTypeEnded'));
      expect(observer, contains('AVAudioSessionInterruptionOptionKey'));
      expect(observer, contains('AVAudioSessionInterruptionWasSuspendedKey'));
      expect(observer, contains('AVAudioSessionInterruptionReasonKey'));
      expect(observer, contains('UIApplicationDidEnterBackgroundNotification'));
      expect(observer, contains('@"audioInterruptionBegan"'));
      expect(observer, contains('@"audioInterruptionEnded"'));
      expect(
        observer,
        contains(
          'if ((interruptionBegan && !duplicateSuspendedInterruption) ||',
        ),
      );
      expect(observer, contains('pausePlaybackForRouteChangeV2ObjC'));
      expect(observer, isNot(contains('setActive:')));
      expect(observer, isNot(contains('setCategory:')));
      expect(observer, isNot(contains('setPreferredInput:')));
      expect(observer, isNot(contains('reconfigurePlaybackRouteV2ObjC')));
    },
  );

  test(
    'recovery defers rather than waiting indefinitely and preserves the engine',
    () {
      expect(coordinator, contains("return 'audio_interrupted'"));
      expect(coordinator, contains('reconcileInterruption'));
      expect(coordinator, contains('_applyCompletion'));
      expect(coordinator, contains('cancelPendingRecoveryForShutdown'));
      expect(coordinator, isNot(contains('_interruptionEndedCompletion')));
      final start = editor.indexOf(
        'Future<void> _recoverV2PlaybackAfterAudioSessionInvalidation(',
      );
      final end = editor.indexOf(
        'Future<void> _synchronizeIOSRouteSafetyPositionV2',
        start,
      );
      final recovery = editor.substring(start, end);
      expect(recovery, isNot(contains('JuceAudioEngine.shutdown')));
      expect(recovery, isNot(contains('coordinator?.dispose')));
      expect(recovery, contains('_cleanupV2InterruptedAudio'));
      expect(editor, isNot(contains('Reopen the audio editor')));
    },
  );

  test('foreground recovery is explicit and native observers publish service loss/reset', () {
    final start = editor.indexOf(
      'Future<void> _resumeIOSV2AudioAfterForeground()',
    );
    final end = editor.indexOf(
      'String? _backgroundRecordingImpactNotice',
      start,
    );
    expect(
      editor.substring(start, end),
      contains('reconcileInterruption: true'),
    );
    final observer = objectiveCMethod(
      plugin,
      '- (void)handleIOSAudioRouteChangeV2:(NSNotification *)notification {',
    );
    expect(
      observer,
      contains('AVAudioSessionMediaServicesWereLostNotification'),
    );
    expect(
      observer,
      contains('AVAudioSessionMediaServicesWereResetNotification'),
    );
    expect(observer, isNot(contains('else if (foregroundRecovery)')));
    expect(
      plugin,
      contains('reconcilingPlayback && self.iosAppBackgroundedV2'),
    );
    expect(observer, contains('self.iosAppBackgroundedV2 = YES'));
    expect(observer, contains('self.iosAppBackgroundedV2 = NO'));
    expect(observer, isNot(contains('setActive:')));
  });

  test('JUCE quiesces stream-format notifications before disposal', () {
    final closeStart = jucePolicyPatch.indexOf(
      '+                    mixroomIOSUnregisterAudioUnitPropertyOwner(this);',
    );
    final closeEnd = jucePolicyPatch.indexOf(
      'AudioComponentInstanceDispose(audioUnit);',
      closeStart,
    );
    final close = jucePolicyPatch.substring(closeStart, closeEnd);

    expect(close, contains('AudioUnitRemovePropertyListenerWithUserData'));
    expect(close, contains('AudioOutputUnitStop(audioUnit)'));
    expect(close, isNot(contains('AudioOutputUnitStart(audioUnit)')));

    final createStart = jucePolicyPatch.indexOf(
      '+            mixroomIOSRegisterAudioUnitPropertyOwner(this);',
    );
    final addListener = jucePolicyPatch.indexOf(
      'AudioUnitAddPropertyListener(audioUnit',
      createStart,
    );
    expect(createStart, isNonNegative);
    expect(createStart, lessThan(addListener));

    final dispatchStart = jucePolicyPatch.indexOf(
      'static void dispatchAudioUnitPropertyChange',
    );
    final dispatchEnd = jucePolicyPatch.indexOf('\n@@', dispatchStart);
    expect(dispatchStart, isNonNegative);
    expect(dispatchEnd, greaterThan(dispatchStart));
    final dispatch = jucePolicyPatch.substring(dispatchStart, dispatchEnd);
    expect(dispatch, contains('mixroomIOSAudioUnitPropertyMutex'));
    expect(dispatch, contains('mixroomIOSAudioUnitPropertyOwners.find(data)'));
    expect(
      dispatch.indexOf('mixroomIOSAudioUnitPropertyOwners.find(data)'),
      lessThan(dispatch.indexOf('handleAudioUnitPropertyChange')),
    );
    expect(jucePolicyPatch, isNot(contains('Future.delayed')));
  });
}
