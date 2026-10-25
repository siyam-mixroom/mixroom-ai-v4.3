import 'package:flutter_test/flutter_test.dart';
import 'package:mixroom/models/models.dart';

void main() {
  test('listeners receive one complete master and row snapshot', () {
    final meters = MeterBus(numRows: 2);
    addTearDown(meters.dispose);
    var notifications = 0;
    meters.addListener(() {
      notifications++;
      expect(meters.master.peakL, 0.8);
      expect(meters.rows[0].peakL, 0.4);
      expect(meters.rows[1].peakL, 0.2);
    });

    meters.updateFromPacked([
      0.8,
      0.7,
      0.6,
      0.5,
      0,
      0.4,
      0.3,
      0.2,
      0.1,
      1,
      0.2,
      0.1,
      0.1,
      0.1,
      0,
    ]);

    expect(notifications, 1);
    expect(meters.rows[0].clip, isTrue);
  });

  test('unchanged snapshots do not invalidate UI; clip-only changes do', () {
    final meters = MeterBus(numRows: 1);
    addTearDown(meters.dispose);
    var notifications = 0;
    meters.addListener(() => notifications++);
    final silence = List<double>.filled(10, 0);
    meters.updateFromPacked(silence);
    expect(notifications, 0);
    final clipped = [...silence]..[9] = 1;
    meters.updateFromPacked(clipped);
    final frame = meters.rows[0];
    meters.updateFromPacked(clipped);
    expect(notifications, 1);
    expect(identical(meters.rows[0], frame), isTrue);
    meters.updateFromPacked(silence);
    expect(notifications, 2);
    expect(meters.rows[0].clip, isFalse);
  });

  test('partial snapshots preserve missing rows and clamp input', () {
    final meters = MeterBus(numRows: 2);
    addTearDown(meters.dispose);
    meters.setRow(
      1,
      const MeterFrame(
        peakL: 0.5,
        peakR: 0.5,
        rmsL: 0.25,
        rmsR: 0.25,
        clip: true,
      ),
    );
    meters.updateFromPacked([-1, 2, -1, 2, 0, 99, 0.3, 0.2, 0.1, 0, 1]);
    expect(meters.master.peakL, 0);
    expect(meters.master.peakR, 1);
    expect(meters.rows[0].peakL, 1);
    expect(meters.rows[1].peakL, 0.5);
    expect(meters.rows[1].clip, isTrue);
    meters.updateFromPacked([]);
    meters.updateFromPacked([0, 0]);
    expect(meters.master.peakR, 1);
  });

  test('extended native stride retains row alignment', () {
    final meters = MeterBus(numRows: 1);
    addTearDown(meters.dispose);
    meters.updateFromPacked([
      0.8,
      0.7,
      0.6,
      0.5,
      0,
      99,
      0.4,
      0.3,
      0.2,
      0.1,
      1,
      99,
    ], stride: 6);
    expect(meters.rows[0].peakL, 0.4);
    expect(meters.rows[0].clip, isTrue);
  });
}
