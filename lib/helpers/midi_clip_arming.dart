import 'package:mixroom/models/models.dart';

enum LiveMidiArmTarget { none, clip, rowVoice }

enum LiveMidiFollowUp { none, armRowVoice, useClip, disarmRowVoice }

LiveMidiFollowUp resolveLiveMidiFollowUp({
  required bool isInstrumentLane,
  required bool hasInstrument,
  required bool hasMidiClip,
  required bool rowVoiceArmed,
  required bool rowVoiceMatchesRow,
  required bool clipTargetAlreadyMatches,
}) {
  if (!isInstrumentLane || !hasInstrument) {
    return rowVoiceArmed
        ? LiveMidiFollowUp.disarmRowVoice
        : LiveMidiFollowUp.none;
  }
  if (hasMidiClip) {
    if (rowVoiceArmed || !clipTargetAlreadyMatches) {
      return LiveMidiFollowUp.useClip;
    }
    return LiveMidiFollowUp.none;
  }
  if (rowVoiceMatchesRow) return LiveMidiFollowUp.none;
  return LiveMidiFollowUp.armRowVoice;
}

LiveMidiArmTarget resolveLiveMidiArmTarget({
  required bool isInstrumentLane,
  required bool hasInstrument,
  required bool hasMidiClip,
}) {
  if (!isInstrumentLane || !hasInstrument) {
    return LiveMidiArmTarget.none;
  }
  if (hasMidiClip) {
    return LiveMidiArmTarget.clip;
  }
  return LiveMidiArmTarget.rowVoice;
}

AudioTrack? resolveArmedMidiClip({
  required List<AudioTrack> tracks,
  required int? activeMidiClipEngineId,
  required int primarySelectedClipIndex,
  int? requiredRowIndex,
  int? preferredRowIndex,
}) {
  bool isEligible(AudioTrack track) =>
      track.isMidi &&
      (requiredRowIndex == null || track.rowIndex == requiredRowIndex);

  AudioTrack? activeEditorClip() {
    if (activeMidiClipEngineId == null || activeMidiClipEngineId < 0) {
      return null;
    }
    for (final track in tracks) {
      if (track.engineClipId == activeMidiClipEngineId && isEligible(track)) {
        return track;
      }
    }
    return null;
  }

  AudioTrack? firstClipOnRow(int rowIndex) {
    for (final track in tracks) {
      if (isEligible(track) && track.rowIndex == rowIndex) {
        return track;
      }
    }
    return null;
  }

  AudioTrack? primarySelectedClip() {
    if (primarySelectedClipIndex >= 0 &&
        primarySelectedClipIndex < tracks.length) {
      final track = tracks[primarySelectedClipIndex];
      if (isEligible(track)) {
        return track;
      }
    }
    return null;
  }

  final active = activeEditorClip();
  if (preferredRowIndex != null) {
    if (active != null && active.rowIndex == preferredRowIndex) {
      return active;
    }
    final preferred = firstClipOnRow(preferredRowIndex);
    if (preferred != null) {
      return preferred;
    }
    return primarySelectedClip();
  }

  return active ?? primarySelectedClip();
}

int? resolveSelectedInstrumentLaneRecordingRow({
  required List<TimelineRow> rows,
  required int selectedRow,
}) {
  if (selectedRow < 0 || selectedRow >= rows.length) return null;
  return rows[selectedRow].isInstrumentLane ? selectedRow : null;
}

/// Row that should draw the live recording waveform.
///
/// During an audio take the preview stays on the row locked when recording
/// started, even if another track is selected. Outside an audio take it
/// follows the selection. A missing locked row returns null so the waveform
/// is not drawn on the newly selected track.
int? recordingPreviewRowIndex({
  required bool isAudioRecording,
  required int? lockedAudioRowIndex,
  required int selectedRow,
  bool isMidiRecording = false,
}) {
  if (isMidiRecording) return null;
  if (!isAudioRecording) return selectedRow;
  if (lockedAudioRowIndex == null || lockedAudioRowIndex < 0) return null;
  return lockedAudioRowIndex;
}
