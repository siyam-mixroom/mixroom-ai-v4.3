import 'package:mixroom/models/models.dart';

/// Native chains omit unavailable plugins. Retain those saved slots while
/// capturing edits to the available effects, without changing saved bypasses.
List<EffectSnapshot> retainUnavailableEffects(
  List<EffectSnapshot> saved,
  List<EffectSnapshot> live, {
  required bool Function(EffectSnapshot) isUnavailable,
}) {
  if (!saved.any(isUnavailable)) return List<EffectSnapshot>.of(live);
  bool sameInstance(EffectSnapshot saved, EffectSnapshot live) =>
      saved.runtimeInstanceId.isNotEmpty && live.runtimeInstanceId.isNotEmpty
      ? saved.runtimeInstanceId == live.runtimeInstanceId
      : saved.effectId == live.effectId;
  // Match the surviving effects in order so removals before a missing plugin
  // do not move it past effects that originally followed it.
  final available = saved.where((effect) => !isUnavailable(effect)).toList();
  final lengths = List.generate(
    available.length + 1,
    (_) => List<int>.filled(live.length + 1, 0),
  );
  for (var i = available.length - 1; i >= 0; i--) {
    for (var j = live.length - 1; j >= 0; j--) {
      lengths[i][j] = sameInstance(available[i], live[j])
          ? 1 + lengths[i + 1][j + 1]
          : (lengths[i + 1][j] > lengths[i][j + 1]
                ? lengths[i + 1][j]
                : lengths[i][j + 1]);
    }
  }
  final matches = <int, int>{};
  var i = 0;
  var j = 0;
  while (i < available.length && j < live.length) {
    if (sameInstance(available[i], live[j])) {
      matches[i++] = j++;
    } else if (lengths[i + 1][j] >= lengths[i][j + 1]) {
      i++;
    } else {
      j++;
    }
  }

  final result = <EffectSnapshot>[];
  var liveIndex = 0;
  var availableIndex = 0;
  final pending = <EffectSnapshot>[];
  for (final effect in saved) {
    if (isUnavailable(effect)) {
      pending.add(effect);
    } else {
      final match = matches[availableIndex++];
      if (match == null) continue;
      result.addAll(live.sublist(liveIndex, match));
      result.addAll(pending);
      pending.clear();
      result.add(live[match]);
      liveIndex = match + 1;
    }
  }
  result.addAll(pending);
  result.addAll(live.skip(liveIndex));
  return result;
}

/// A displayed chain position. Missing effects have no native processor index.
class ProjectEffectSlot {
  const ProjectEffectSlot(this.effect, this.nativeIndex);

  final EffectSnapshot effect;
  final int? nativeIndex;
}

List<ProjectEffectSlot> projectEffectSlots(
  List<EffectSnapshot> effects, {
  required bool Function(EffectSnapshot) isUnavailable,
}) {
  var nativeIndex = 0;
  return [
    for (final effect in effects)
      ProjectEffectSlot(effect, isUnavailable(effect) ? null : nativeIndex++),
  ];
}
