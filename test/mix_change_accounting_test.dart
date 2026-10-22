import 'package:flutter_test/flutter_test.dart';
import 'package:mixroom/models/mixing_result.dart';

void main() {
  test('19 completed changes remain 19 with an internal reorder in undo', () {
    final accounting = MixChangeAccounting();
    final undo = <void Function()>[];
    var gain = 1.0;
    var effectOrder = <String>['Limiter', 'EQ'];
    for (var i = 0; i < 19; i++) {
      final previous = gain;
      gain += 0.01;
      undo.add(() => gain = previous);
      accounting.recordChange('Adjusted gain on track ${i + 1}');
    }
    final previousOrder = effectOrder;
    effectOrder = <String>['EQ', 'Limiter'];
    undo.add(() => effectOrder = previousOrder);

    final report = accounting.toReport(attempted: 19);
    expect(undo, hasLength(20));
    expect(report.applied, 19);
    expect(report.summaries, hasLength(report.applied));
    expect(report.changed, isTrue);
    expect(report.partial, isFalse);
    for (final revert in undo.reversed) {
      revert();
    }
    expect(gain, 1.0);
    expect(effectOrder, <String>['Limiter', 'EQ']);
  });

  test('restriction notices never count as applied changes', () {
    final accounting = MixChangeAccounting()
      ..recordChange('Adjusted master gain')
      ..recordSkipped('Reverb is available on Starter and higher plans.');
    final report = accounting.toReport(attempted: 2);
    expect(report.applied, 1);
    expect(report.summaries, <String>['Adjusted master gain']);
    expect(report.skippedReasons, hasLength(1));
    expect(report.partial, isTrue);
  });

  test('an unchanged setting and housekeeping alone report no changes', () {
    final accounting = MixChangeAccounting();
    var gain = 1.0;
    void setGain(double next) {
      if (gain == next) return;
      gain = next;
      accounting.recordChange('Adjusted gain');
    }

    setGain(1.0);
    final report = accounting.toReport(attempted: 1);
    expect(report.applied, 0);
    expect(report.summaries, isEmpty);
    expect(report.changed, isFalse);
  });

  test('one reset counts once even when it removes several effects', () {
    final accounting = MixChangeAccounting();
    final effects = <String>['EQ', 'Compressor', 'Limiter'];
    while (effects.isNotEmpty) {
      effects.removeLast();
    }
    accounting.recordChange('Removed all effects on master');
    final report = accounting.toReport(attempted: 1);
    expect(report.applied, 1);
    expect(report.summaries, hasLength(1));
  });

  test('failed native master insertion preserves other successful changes', () {
    final accounting = MixChangeAccounting()..recordChange('Adjusted gain');
    final undo = <String>['gain'];
    for (final inserted in <bool>[false, true]) {
      if (accounting.recordChangeIfSucceeded(inserted, 'Added master EQ',
          failureReason: 'Could not add the requested master effect.')) {
        undo.add('master EQ');
      }
    }
    final report = accounting.toReport(attempted: 3);
    expect(report.applied, 2);
    expect(report.summaries, <String>['Adjusted gain', 'Added master EQ']);
    expect(report.partial, isTrue);
    expect(report.skippedReasons, hasLength(1));
    expect(undo, <String>['gain', 'master EQ']);
  });

  test('completed reports retain their counts when accounting continues', () {
    final accounting = MixChangeAccounting()..recordChange('Added EQ');
    final report = accounting.toReport(attempted: 1);
    accounting.recordChange('Adjusted gain');
    expect(report.applied, 1);
    expect(report.summaries, <String>['Added EQ']);
  });
}
