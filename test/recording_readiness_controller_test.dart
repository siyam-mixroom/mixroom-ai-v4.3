import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:juce_audio_engine/prepared_recording_session.dart';
import 'package:mixroom/helpers/recording_readiness_controller.dart';

PreparedRecordingSession session(String token) => PreparedRecordingSession(
  token: token,
  generation: 7,
  path: '/tmp/$token.wav',
  sampleRate: 48000,
  bufferFrames: 256,
  channelStart: 0,
  channelCount: 1,
);

void main() {
  test(
    'coalesces preparation and reuses compatible rows without reopening',
    () async {
      final released = <String>[];
      final controller = RecordingReadinessController(
        release: (s) async {
          released.add(s.token);
        },
      );
      final gate = Completer<PreparedRecordingSession?>();
      var calls = 0;
      final first = controller.prepare('same-input', () {
        calls++;
        return gate.future;
      });
      final second = controller.prepare('same-input', () async {
        calls++;
        return session('wrong');
      });
      expect(identical(first, second), isTrue);
      gate.complete(session('ready'));
      expect((await first)?.token, 'ready');
      expect(
        (await controller.prepare('same-input', () async {
          calls++;
          return null;
        }))?.token,
        'ready',
      );
      expect(calls, 1);
      expect(released, isEmpty);
      expect(controller.consume('other'), isNull);
      expect(controller.consume('same-input')?.token, 'ready');
      expect(controller.consume('same-input'), isNull);
      await controller.dispose();
      expect(
        released,
        isEmpty,
        reason: 'a consumed take belongs to native capture, not idle cleanup',
      );
    },
  );

  test(
    'superseded preparation is released before the next native operation',
    () async {
      final events = <String>[];
      final controller = RecordingReadinessController(
        release: (s) async {
          events.add('release:${s.token}');
        },
      );
      final gate = Completer<PreparedRecordingSession?>();
      final first = controller.prepare('old', () {
        events.add('open:old');
        return gate.future;
      });
      await Future<void>.delayed(Duration.zero);
      final second = controller.prepare('new', () async {
        events.add('open:new');
        return session('new');
      });
      gate.complete(session('old'));
      expect(await first, isNull);
      expect((await second)?.token, 'new');
      expect(events, ['open:old', 'release:old', 'open:new']);
      expect(controller.readyFor('old'), isNull);
      await controller.dispose();
      expect(events.last, 'release:new');
    },
  );

  test(
    'cancellation and disposal cannot publish an in-flight native result',
    () async {
      final released = <String>[];
      final controller = RecordingReadinessController(
        release: (s) async {
          released.add(s.token);
        },
      );
      final gate = Completer<PreparedRecordingSession?>();
      final pending = controller.prepare('input', () => gate.future);
      await Future<void>.delayed(Duration.zero);
      final disposed = controller.dispose();
      gate.complete(session('late'));
      expect(await pending, isNull);
      await disposed;
      expect(released, ['late']);
      expect(
        await controller.prepare(
          'after-exit',
          () async => session('forbidden'),
        ),
        isNull,
      );
    },
  );

  test(
    'permission, device or format invalidation discards only its idle writer',
    () async {
      final released = <String>[];
      final controller = RecordingReadinessController(
        release: (s) async {
          released.add(s.token);
        },
      );
      await controller.prepare('input', () async => session('first'));
      await controller.invalidate();
      expect(controller.readyFor('input'), isNull);
      await controller.prepare('input', () async => session('replacement'));
      expect(controller.readyFor('input')?.token, 'replacement');
      expect(released, ['first']);
      await controller.dispose();
      expect(released, ['first', 'replacement']);
    },
  );

  test(
    'failed preparation can be retried without poisoning the queue',
    () async {
      final controller = RecordingReadinessController(release: (_) async {});
      await expectLater(
        controller.prepare('input', () async => throw StateError('disk full')),
        throwsStateError,
      );
      expect(
        (await controller.prepare(
          'input',
          () async => session('retry'),
        ))?.token,
        'retry',
      );
      await controller.dispose();
    },
  );

  test('a cleanup failure does not block later preparation', () async {
    var fail = true;
    final controller = RecordingReadinessController(
      release: (_) async {
        if (fail) throw StateError('storage unavailable');
      },
    );
    await controller.prepare('input', () async => session('first'));
    await expectLater(controller.invalidate(), throwsStateError);
    fail = false;
    expect(
      (await controller.prepare(
        'input',
        () async => session('replacement'),
      ))?.token,
      'replacement',
    );
    await controller.dispose();
  });

  test('native epochs revoke readiness without an eligible row context', () async {
    final released = <String>[];
    final controller = RecordingReadinessController(
      release: (s) async => released.add(s.token),
    );
    await controller.prepare('input', () async => session('before-focus-loss'));
    // The caller need not have a current row key while its editor is inactive.
    expect(await controller.observeNativeGeneration(8), isTrue);
    expect(controller.readyFor('input'), isNull);
    expect(released, ['before-focus-loss']);
    await controller.prepare(
      'input',
      () async => PreparedRecordingSession(
        token: 'new-device',
        generation: 9,
        path: '/tmp/new-device.wav',
        sampleRate: 48000,
        bufferFrames: 256,
        channelStart: 0,
        channelCount: 1,
      ),
    );
    expect(await controller.observeNativeGeneration(8), isFalse);
    expect(await controller.observeNativeGeneration(9), isFalse);
    expect(controller.readyFor('input')?.token, 'new-device');
    expect(released, ['before-focus-loss']);
    await controller.dispose();
  });

  test('native device loss cancels pending preparation and its take', () async {
    final released = <String>[];
    final controller = RecordingReadinessController(
      release: (s) async => released.add(s.token),
    );
    final gate = Completer<PreparedRecordingSession?>();
    final pending = controller.prepare('input', () => gate.future);
    final take = controller.requestTake(takeId: 'pending', rowId: 42);
    await Future<void>.delayed(Duration.zero);
    final invalidated = controller.observeNativeGeneration(8);
    expect(controller.isCurrentTake(take), isFalse);
    gate.complete(session('late-device'));
    expect(await pending, isNull);
    expect(await invalidated, isTrue);
    expect(released, ['late-device']);
    expect(controller.readyFor('input'), isNull);
    await controller.dispose();
  });

  test(
    'take ownership binds a stable row and rejects stale cancellation',
    () async {
      final controller = RecordingReadinessController(release: (_) async {});
      final original = controller.requestTake(takeId: 'first', rowId: 42);
      expect(original.rowId, 42);
      final replacement = controller.requestTake(takeId: 'second', rowId: 71);
      expect(controller.isCurrentTake(original), isFalse);
      controller.finishRequestedTake(original);
      expect(controller.isCurrentTake(replacement), isTrue);
      await controller.invalidate();
      expect(controller.isCurrentTake(replacement), isFalse);
      final resumed = controller.requestTake(takeId: 'resumed', rowId: 42);
      expect(resumed.generation, greaterThan(replacement.generation));
      await controller.dispose();
      expect(controller.isCurrentTake(resumed), isFalse);
      expect(
        () => controller.requestTake(takeId: 'after-exit', rowId: 42),
        throwsStateError,
      );
    },
  );

  test('malformed and old native responses never advertise readiness', () {
    final valid = {
      'success': true,
      'token': 'native',
      'generation': 2,
      'sampleRate': 48000,
      'bufferFrames': 256,
      'channelCount': 1,
    };
    PreparedRecordingSession? parse(Map<String, Object> values) =>
        PreparedRecordingSession.fromMap(
          values,
          path: '/tmp/ready.wav',
          channelStart: 0,
          channelCount: 1,
        );
    expect(parse(valid), isNotNull);
    for (final override in <Map<String, Object>>[
      {'token': ''},
      {'success': false},
      {'generation': 2.0},
      {'generation': -1},
      {'sampleRate': double.nan},
      {'sampleRate': 0},
      {'bufferFrames': 0},
      {'channelCount': 2},
    ]) {
      expect(parse({...valid, ...override}), isNull);
    }
  });
}
