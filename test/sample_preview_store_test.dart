import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mixroom/helpers/sample_preview_store.dart';

Future<void> flush() => Future<void>.delayed(Duration.zero);

void main() {
  test(
    'empty and failed previews/durations are terminal until refresh',
    () async {
      var waves = 0, durations = 0;
      final store = SamplePreviewStore(
        loadWaveform: (_) async {
          waves++;
          if (waves == 1) throw StateError('bad file');
          return [];
        },
        loadDuration: (_) async {
          durations++;
          throw StateError('bad metadata');
        },
      );
      store.requestWaveform('a');
      store.requestDuration('a');
      await flush();
      expect(store.waveformStatus('a'), SamplePreviewStatus.failed);
      expect(store.durationStatus('a'), SamplePreviewStatus.failed);
      for (var i = 0; i < 20; i++) {
        store.requestWaveform('a');
        store.requestDuration('a');
      }
      await flush();
      expect([waves, durations], [1, 1]);
      store.refresh();
      store.requestDuration('a');
      await flush();
      expect(store.waveformStatus('a'), SamplePreviewStatus.empty);
      expect([waves, durations], [2, 2]);
      store.requestWaveform('a');
      await flush();
      expect(waves, 2);
      store.dispose();
    },
  );

  test(
    'one active waveform, latest queued selection, stale result ignored',
    () async {
      final pending = <String, Completer<List<double>>>{};
      final started = <String>[];
      final store = SamplePreviewStore(
        loadWaveform: (path) {
          started.add(path);
          return (pending[path] = Completer()).future;
        },
        loadDuration: (_) async => null,
      );
      store.requestWaveform('a');
      store.requestWaveform('a');
      store.requestWaveform('b');
      store.requestWaveform('c');
      expect(started, ['a']);
      pending['a']!.complete([1]);
      await flush();
      expect(started, ['a', 'c']);
      expect(store.waveform('a'), isEmpty);
      pending['c']!.complete([.5]);
      await flush();
      expect(store.waveform('c'), [.5]);
      store.dispose();
    },
  );

  test(
    'refresh and disposal reject old jobs and never notify disposed listeners',
    () async {
      final first = Completer<List<double>>();
      var jobs = 0, notifications = 0;
      final store = SamplePreviewStore(
        loadWaveform: (_) {
          jobs++;
          return jobs == 1 ? first.future : Future.value([.25]);
        },
        loadDuration: (_) async => null,
      )..addListener(() => notifications++);
      store.requestWaveform('a');
      store.refresh();
      first.complete([1]);
      await flush();
      expect(jobs, 2);
      expect(store.waveform('a'), [.25]);
      final before = notifications;
      store.dispose();
      store.requestWaveform('b');
      store.refresh();
      expect(notifications, before);
    },
  );

  test('LRU bounds waveform and duration caches', () async {
    var waves = 0, durations = 0;
    final store = SamplePreviewStore(
      waveformLimit: 2,
      durationLimit: 2,
      loadWaveform: (_) async {
        waves++;
        return [1];
      },
      loadDuration: (_) async {
        durations++;
        return const Duration(seconds: 1);
      },
    );
    for (final path in ['a', 'b', 'a', 'c']) {
      store.requestWaveform(path);
      store.requestDuration(path);
      await flush();
    }
    expect([waves, durations], [3, 3]);
    expect(store.waveformStatus('a'), SamplePreviewStatus.ready);
    expect(store.waveformStatus('b'), SamplePreviewStatus.unrequested);
    expect(store.durationStatus('b'), SamplePreviewStatus.unrequested);
    expect(store.waveformStatus('c'), SamplePreviewStatus.ready);
    store.dispose();
  });

  test('duration eviction protects the selected preview', () async {
    final store = SamplePreviewStore(
      durationLimit: 2,
      loadWaveform: (_) async => [1],
      loadDuration: (_) async => const Duration(seconds: 1),
    );
    store.requestWaveform('selected');
    for (final path in ['selected', 'other', 'last']) {
      store.requestDuration(path);
      await flush();
    }
    expect(store.durationStatus('selected'), SamplePreviewStatus.ready);
    expect(store.durationStatus('other'), SamplePreviewStatus.unrequested);
    expect(store.durationStatus('last'), SamplePreviewStatus.ready);
    store.dispose();
  });

  test(
    'worker preserves original RMS bins and normalization across chunks',
    () async {
      final dir = await Directory.systemTemp.createTemp('sample_pcm_test_');
      try {
        for (final count in [0, 3, 70000]) {
          final data = ByteData(count * 2);
          for (var i = 0; i < count; i++) {
            data.setInt16(i * 2, ((i % 59) - 29) * 900, Endian.little);
          }
          final file = File('${dir.path}/$count.raw');
          await file.writeAsBytes(data.buffer.asUint8List());
          final result = await readSamplePreviewPcm(file.path, 640);
          if (count == 0) {
            expect(result, isEmpty);
            continue;
          }
          final reference = List<double>.generate(640, (bin) {
            final start = (bin * count / 640).floor(),
                end = ((bin + 1) * count / 640).floor();
            var sum = 0.0;
            for (var i = start; i < end; i++) {
              final v = data.getInt16(i * 2, Endian.little) / 32768;
              sum += v * v;
            }
            return end == start ? 0 : math.sqrt(sum / (end - start));
          });
          final maximum = reference.reduce(math.max);
          for (var i = 0; i < 640; i++) {
            expect(result[i], closeTo(reference[i] / maximum, 1e-12));
          }
        }
        final silence = File('${dir.path}/silent.raw');
        await silence.writeAsBytes(Uint8List(2048));
        expect(await readSamplePreviewPcm(silence.path, 640), isEmpty);
        expect(
          await readSamplePreviewPcm('${dir.path}/missing.raw', 640),
          isEmpty,
        );
      } finally {
        await dir.delete(recursive: true);
      }
    },
  );
}
