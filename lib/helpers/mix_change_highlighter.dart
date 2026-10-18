import 'dart:async';

import 'package:flutter/widgets.dart';

class HaloKey {
  final String key;
  const HaloKey(this.key);

  @override
  bool operator ==(Object other) => other is HaloKey && other.key == key;

  @override
  int get hashCode => key.hashCode;
}

class MixChangeHighlighter {
  final ValueNotifier<Set<HaloKey>> active = ValueNotifier<Set<HaloKey>>(
    <HaloKey>{},
  );
  bool overlayOwnsHalos = false;
  final Map<HaloKey, Timer> _timers = {};
  final Map<Object, ({List<HaloKey> keys, BuildContext context})> _anchors = {};

  void registerAnchor(Object owner, List<HaloKey> keys, BuildContext context) {
    _anchors[owner] = (keys: keys, context: context);
  }

  void unregisterAnchor(Object owner) => _anchors.remove(owner);

  List<Rect> targetBounds(List<HaloKey> keys) {
    final bounds = <Rect>[];
    for (final anchor in _anchors.values) {
      if (!anchor.keys.any(keys.contains) || !anchor.context.mounted) continue;
      final box = anchor.context.findRenderObject();
      if (box is! RenderBox || !box.attached || !box.hasSize) continue;
      final rect = box.localToGlobal(Offset.zero) & box.size;
      if (!rect.isEmpty && rect.isFinite) bounds.add(rect);
    }
    return bounds;
  }

  void trigger(
    List<HaloKey> keys, {
    Duration duration = const Duration(milliseconds: 800),
    bool persistent = false,
  }) {
    if (keys.isEmpty) {
      clear();
      return;
    }
    if (persistent) overlayOwnsHalos = true;
    final next = {...active.value};
    for (final k in keys) {
      next.add(k);

      _timers[k]?.cancel();
      if (persistent) continue;
      _timers[k] = Timer(duration, () {
        final cur = {...active.value};
        cur.remove(k);
        active.value = cur;
        _timers.remove(k);
      });
    }
    active.value = next;
  }

  void clear() {
    overlayOwnsHalos = false;
    for (final t in _timers.values) {
      t.cancel();
    }
    _timers.clear();
    if (active.value.isEmpty) return;
    active.value = <HaloKey>{};
  }

  void dispose() {
    clear();
    _anchors.clear();
    active.dispose();
  }
}
