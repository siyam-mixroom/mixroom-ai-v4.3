/// Wrap a playhead into an active loop region without overshooting the end.
///
/// Tiny loop ranges are shorter than UI tick and poll intervals, so the
/// visual clock must wrap in the same way the audio engine does.
Duration wrapTransportClockToLoop({
  required Duration clock,
  required bool loopEnabled,
  required int loopStartMs,
  required int loopEndMs,
}) {
  if (!isTransportLoopRegionValid(
    loopEnabled: loopEnabled,
    loopStartMs: loopStartMs,
    loopEndMs: loopEndMs,
  )) {
    return clock;
  }
  final int startUs = loopStartMs * 1000;
  final int endUs = loopEndMs * 1000;
  final int clockUs = clock.inMicroseconds;
  if (clockUs < endUs) return clock;
  final int lengthUs = endUs - startUs;
  if (lengthUs <= 0) return Duration(microseconds: startUs);
  return Duration(microseconds: startUs + ((clockUs - startUs) % lengthUs));
}

/// True when looping is on and the region has a positive length.
bool isTransportLoopRegionValid({
  required bool loopEnabled,
  required int loopStartMs,
  required int loopEndMs,
}) => loopEnabled && loopEndMs > loopStartMs;

/// True when the clock left the loop by the end and came back in at the start.
///
/// A short loop is only a few poll intervals long, so a small backward read
/// must not count. That false wrap restarts notes and yanks the playhead.
bool transportLoopedFromEndToStart({
  required double previousSec,
  required double nextSec,
  required bool loopEnabled,
  required int loopStartMs,
  required int loopEndMs,
}) {
  if (!previousSec.isFinite || !nextSec.isFinite) return false;
  if (!isTransportLoopRegionValid(
    loopEnabled: loopEnabled,
    loopStartMs: loopStartMs,
    loopEndMs: loopEndMs,
  )) {
    return false;
  }
  final startSec = loopStartMs / 1000.0;
  final endSec = loopEndMs / 1000.0;
  final lengthSec = endSec - startSec;
  if (lengthSec <= 0.0) return false;
  if (nextSec + 0.02 >= previousSec) return false;
  if (previousSec - nextSec <= lengthSec * 0.5) return false;
  final previousInto = previousSec - startSec;
  final nextInto = nextSec - startSec;
  return previousInto > lengthSec * 0.55 && nextInto < lengthSec * 0.45;
}

/// Chooses the on-screen playhead after an engine transport read.
///
/// The screen clock runs a little ahead of the engine between polls. On a
/// short loop that lead wraps back to the start, and the next engine read
/// then snaps the playhead backward. Keeping the ahead clock stops the buzz.
/// A real end-to-start wrap is still taken from the engine.
double reconcileLoopedPlayheadSeconds({
  required double displayedSec,
  required double nativeSec,
  required bool loopEnabled,
  required int loopStartMs,
  required int loopEndMs,
}) {
  if (!nativeSec.isFinite) {
    return displayedSec.isFinite ? displayedSec : 0.0;
  }
  if (!displayedSec.isFinite ||
      !isTransportLoopRegionValid(
        loopEnabled: loopEnabled,
        loopStartMs: loopStartMs,
        loopEndMs: loopEndMs,
      )) {
    return nativeSec;
  }
  final shown = _loopedSeconds(
    displayedSec,
    loopEnabled: loopEnabled,
    loopStartMs: loopStartMs,
    loopEndMs: loopEndMs,
  );
  final native = _loopedSeconds(
    nativeSec,
    loopEnabled: loopEnabled,
    loopStartMs: loopStartMs,
    loopEndMs: loopEndMs,
  );
  if (transportLoopedFromEndToStart(
    previousSec: shown,
    nextSec: native,
    loopEnabled: loopEnabled,
    loopStartMs: loopStartMs,
    loopEndMs: loopEndMs,
  )) {
    return native;
  }
  if (native + 0.004 < shown) {
    final behind = shown - native;
    final lengthSec = (loopEndMs - loopStartMs) / 1000.0;
    if (behind <= 0.07 && behind < lengthSec * 0.5) return shown;
  }
  return native;
}

double _loopedSeconds(
  double seconds, {
  required bool loopEnabled,
  required int loopStartMs,
  required int loopEndMs,
}) {
  final wrapped = wrapTransportClockToLoop(
    clock: Duration(microseconds: (seconds * 1000000.0).round()),
    loopEnabled: loopEnabled,
    loopStartMs: loopStartMs,
    loopEndMs: loopEndMs,
  );
  return wrapped.inMicroseconds / 1000000.0;
}
