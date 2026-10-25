import 'package:flutter_test/flutter_test.dart';
import 'package:mixroom/helpers/dbfs_meter_visuals.dart';
import 'package:mixroom/models/models.dart';

void main() {
  final start = DateTime.utc(2026);

  test('peak holds for 900 ms then decays using elapsed time', () {
    final peak = DbfsMeterVisuals.advancePeakHold(
      currentDb: -6,
      previousDb: double.negativeInfinity,
      lastUpdate: start,
      freezeUntil: start,
      now: start,
    );
    expect(peak.freezeUntil, start.add(const Duration(milliseconds: 900)));
    double advance(int milliseconds, {int lastMilliseconds = 0}) =>
        DbfsMeterVisuals.advancePeakHold(
          currentDb: -30,
          previousDb: peak.db,
          lastUpdate: start.add(Duration(milliseconds: lastMilliseconds)),
          freezeUntil: peak.freezeUntil,
          now: start.add(Duration(milliseconds: milliseconds)),
        ).db;

    expect(advance(899), -6);
    expect(advance(900), -6);
    expect(advance(1000, lastMilliseconds: 850), closeTo(-7.1, 0.00001));
    expect(advance(2900), closeTo(-28, 0.00001));
    expect(advance(3900), -30);
  });

  test('new peaks restart the hold and silence resets it immediately', () {
    final now = start.add(const Duration(seconds: 2));
    final peak = DbfsMeterVisuals.advancePeakHold(
      currentDb: -3,
      previousDb: -12,
      lastUpdate: start,
      freezeUntil: start,
      now: now,
    );
    expect(peak.db, -3);
    expect(peak.freezeUntil, now.add(const Duration(milliseconds: 900)));
    final silent = DbfsMeterVisuals.advancePeakHold(
      currentDb: double.negativeInfinity,
      previousDb: peak.db,
      lastUpdate: now,
      freezeUntil: peak.freezeUntil,
      now: now,
    );
    expect(silent.db, double.negativeInfinity);
  });

  test(
    'identical levels publish decaying holds and become idle once settled',
    () {
      var now = start;
      var lastUpdate = start;
      var freezeUntil = start;
      var heldDb = double.negativeInfinity;
      final meters = MeterBus(
        numRows: 0,
        updateVisualState: (snapshot) {
          final next = DbfsMeterVisuals.advancePeakHold(
            currentDb: DbfsMeterVisuals.ampToDbfs(snapshot.master.peakL),
            previousDb: heldDb,
            lastUpdate: lastUpdate,
            freezeUntil: freezeUntil,
            now: now,
          );
          final changed = next.db != heldDb;
          heldDb = next.db;
          lastUpdate = now;
          freezeUntil = next.freezeUntil;
          return changed;
        },
      );
      addTearDown(meters.dispose);
      var notifications = 0;
      meters.addListener(() => notifications++);
      void tick(int milliseconds, double amplitude) {
        now = start.add(Duration(milliseconds: milliseconds));
        meters.updateFromPacked([
          amplitude,
          amplitude,
          amplitude,
          amplitude,
          0,
        ]);
      }

      tick(0, 1);
      tick(100, 0.1);
      expect(heldDb, 0);
      expect(notifications, 2);
      tick(800, 0.1);
      expect(notifications, 2);
      tick(1000, 0.1);
      expect(heldDb, closeTo(-1.1, 0.00001));
      expect(notifications, 3);
      tick(3000, 0.1);
      expect(heldDb, closeTo(-20, 0.00001));
      expect(notifications, 4);
      tick(4000, 0.1);
      expect(notifications, 4);
      meters.zeroAll();
      expect(heldDb, double.negativeInfinity);
      expect(notifications, 5);
    },
  );
}
