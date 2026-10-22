import 'package:flutter_test/flutter_test.dart';
import 'package:mixroom/helpers/audio_hold_reason.dart';

void main() {
  test('reason codes map to the matching note', () {
    expect(
      audioHoldReasonFromCode('phone_call'),
      AudioHoldReason.phoneCall,
    );
    expect(audioHoldReasonFromCode('app_call'), AudioHoldReason.appCall);
    expect(audioHoldReasonFromCode('other_audio'), AudioHoldReason.otherAudio);
    expect(audioHoldReasonFromCode(null), AudioHoldReason.none);
    expect(audioHoldReasonFromCode('no_output'), AudioHoldReason.none);

    expect(
      audioHoldNoticeKey(AudioHoldReason.phoneCall),
      'A phone call is using the audio. Sound will start when the call ends.',
    );
    expect(
      audioHoldNoticeKey(AudioHoldReason.appCall),
      'A voice or video call is using the audio. Sound will start when the call ends.',
    );
    expect(
      audioHoldNoticeKey(AudioHoldReason.otherAudio),
      'Another app is using the audio. Sound will start when it stops.',
    );
    expect(audioHoldNoticeKey(AudioHoldReason.none), isNull);
  });

  test('only a call blocks reclaiming audio', () {
    expect(audioHoldBlocksReclaim(AudioHoldReason.phoneCall), isTrue);
    expect(audioHoldBlocksReclaim(AudioHoldReason.appCall), isTrue);
    expect(audioHoldBlocksReclaim(AudioHoldReason.otherAudio), isFalse);
    expect(audioHoldBlocksReclaim(AudioHoldReason.none), isFalse);
  });
}
