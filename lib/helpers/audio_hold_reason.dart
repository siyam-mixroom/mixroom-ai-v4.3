enum AudioHoldReason { none, phoneCall, appCall, otherAudio }

/// A phone or ringtone owns the output. A voice or video call is [appCall].
/// [otherAudio] is another app playing, with no call. [none] is not a hold.
AudioHoldReason audioHoldReasonFromCode(String? code) {
  switch (code) {
    case 'phone_call':
      return AudioHoldReason.phoneCall;
    case 'app_call':
      return AudioHoldReason.appCall;
    case 'other_audio':
      return AudioHoldReason.otherAudio;
    default:
      return AudioHoldReason.none;
  }
}

/// Phone and app calls must not reclaim the audio session.
/// Other playing audio can mix, so it does not block an already-open project.
bool audioHoldBlocksReclaim(AudioHoldReason reason) {
  return reason == AudioHoldReason.phoneCall ||
      reason == AudioHoldReason.appCall;
}

/// English key for the note. Null when nothing is holding the audio.
String? audioHoldNoticeKey(AudioHoldReason reason) {
  switch (reason) {
    case AudioHoldReason.phoneCall:
      return 'A phone call is using the audio. Sound will start when the call ends.';
    case AudioHoldReason.appCall:
      return 'A voice or video call is using the audio. Sound will start when the call ends.';
    case AudioHoldReason.otherAudio:
      return 'Another app is using the audio. Sound will start when it stops.';
    case AudioHoldReason.none:
      return null;
  }
}
