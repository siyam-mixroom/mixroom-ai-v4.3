import 'package:flutter_test/flutter_test.dart';
import 'package:mixroom/helpers/project_plugin_recovery.dart';
import 'package:mixroom/models/models.dart';

void main() {
  final missing = EffectSnapshot(
    'vst3:missing',
    false,
    {'mix': .4},
    displayName: 'Missing Delay',
    stateBase64: 'original-state',
  );
  final active = EffectSnapshot('Mixroom EQ', false, {'gain': .2});
  bool unavailable(EffectSnapshot effect) => effect == missing;

  test(
    'save retains unavailable slots and captures edits to active effects',
    () {
      final edited = EffectSnapshot('Mixroom EQ', true, {'gain': .7});
      final merged = retainUnavailableEffects(
        [missing, active],
        [edited],
        isUnavailable: unavailable,
      );
      expect(merged, [missing, edited]);
      expect(merged.first.stateBase64, 'original-state');
      expect(merged.first.bypassed, false);
      expect(
        retainUnavailableEffects(merged, [edited], isUnavailable: unavailable),
        [missing, edited],
      );
    },
  );

  test('removing an active effect does not remove missing plugin settings', () {
    expect(
      retainUnavailableEffects(
        [active, missing],
        [],
        isUnavailable: unavailable,
      ),
      [missing],
    );
  });

  test('removing an earlier effect keeps missing plugin before survivors', () {
    final later = EffectSnapshot('Mixroom Compressor', false, {});
    final merged = retainUnavailableEffects(
      [active, missing, later],
      [later],
      isUnavailable: unavailable,
    );
    expect(merged, [missing, later]);
    expect(
      retainUnavailableEffects(merged, [later], isUnavailable: unavailable),
      [missing, later],
    );
  });

  test(
    'duplicate effect deletion preserves the missing slot on either side',
    () {
      final first = EffectSnapshot('EQ', false, {}, runtimeInstanceId: 'eq-1');
      final second = EffectSnapshot('EQ', false, {}, runtimeInstanceId: 'eq-2');
      final editedSecond = EffectSnapshot('EQ', true, {
        'gain': .8,
      }, runtimeInstanceId: 'eq-2');
      final saved = [first, missing, second];
      final merged = retainUnavailableEffects(saved, [
        editedSecond,
      ], isUnavailable: unavailable);
      expect(merged, [missing, editedSecond]);
      expect(
        retainUnavailableEffects(merged, [
          editedSecond,
        ], isUnavailable: unavailable),
        [missing, editedSecond],
      );
      expect(
        retainUnavailableEffects(saved, [first], isUnavailable: unavailable),
        [first, missing],
      );
      expect(merged.first.stateBase64, 'original-state');
      expect(merged.last.params, {'gain': .8});
    },
  );

  test('display slots do not assign native indices to missing effects', () {
    final slots = projectEffectSlots([
      missing,
      active,
      missing,
      active,
    ], isUnavailable: unavailable);
    expect(slots.map((slot) => slot.nativeIndex), [null, 0, null, 1]);
  });

  test('reused snapshot values do not duplicate a matched live slot', () {
    expect(
      retainUnavailableEffects(
        [active, missing, active],
        [active],
        isUnavailable: unavailable,
      ),
      [active, missing],
    );
  });

  test('preset before-snapshots without runtime IDs keep the saved order', () {
    final first = EffectSnapshot('EQ', false, {}, runtimeInstanceId: 'eq-1');
    final last = EffectSnapshot('Gain', false, {}, runtimeInstanceId: 'gain-1');
    final beforeFirst = EffectSnapshot('EQ', false, {});
    final beforeLast = EffectSnapshot('Gain', false, {});
    expect(
      retainUnavailableEffects(
        [first, missing, last],
        [beforeFirst, beforeLast],
        isUnavailable: unavailable,
      ),
      [beforeFirst, missing, beforeLast],
    );
  });

  test(
    'successful retry captures live state without duplicating the plugin',
    () {
      final restored = EffectSnapshot(
        'vst3:missing',
        false,
        {},
        stateBase64: 'restored-state',
      );
      expect(
        retainUnavailableEffects(
          [missing, active],
          [restored, active],
          isUnavailable: (_) => false,
        ),
        [restored, active],
      );
    },
  );
}
