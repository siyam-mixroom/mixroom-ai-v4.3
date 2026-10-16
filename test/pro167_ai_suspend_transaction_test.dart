import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:mixroom/ai/v3/ai_v3_transaction.dart';
import 'package:mixroom/screens/audio_editor.dart';

// Native replies and the foreground/readiness boundary are controlled. Undo
// capture, transaction verification, commit, and rollback are production code.
class _Mutation extends EditorUndoAction {
  _Mutation(this.description, this.applied, {this.reply});

  @override
  final String description;
  final Completer<void> applied;
  final Completer<void>? reply;
  int value = 0;
  int redos = 0;
  int undos = 0;

  @override
  Future<void> redo() async {
    redos++;
    value++;
    if (!applied.isCompleted) applied.complete();
    await reply?.future;
  }

  @override
  Future<void> undo() async {
    undos++;
    value--;
  }
}

void main() {
  for (final cancel in [false, true]) {
    test(
      'PRO-167 suspension between mutation and receipt ${cancel ? 'rolls back on cancellation' : 'resumes once'}',
      () async {
        final manager = EditorUndoManager();
        final mutated = Completer<void>();
        final nativeReply = Completer<void>();
        final atBoundary = Completer<void>();
        final ready = Completer<void>();
        final first = _Mutation('first', mutated, reply: nativeReply);
        final second = _Mutation('second', Completer<void>());
        var commits = 0;
        final execution = const AiV3LocalTransaction<EditorUndoAction, int>()
            .run(
              executeAndCapture: () => manager.captureActions(() async {
                await manager.execute(first);
                // The native mutation has completed and its receipt is captured
                // before the next safe foreground/audio-readiness boundary.
                atBoundary.complete();
                await ready.future;
                if (cancel) throw StateError('flow_cancelled');
                await manager.execute(second);
              }),
              verify: () async => first.value == 1 && second.value == 1,
              observe: () async => [first.value, second.value],
              rollback: (action) => action.undo(),
              commit: (captured) async {
                commits++;
                await manager.addWithoutExecute(
                  CompoundUndoAction('AI changes', captured),
                );
              },
            );
        final completion = cancel
            ? expectLater(
                execution,
                throwsA(isA<AiV3TransactionFailure<int>>()),
              )
            : null;
        await mutated.future;
        expect(first.value, 1);
        expect(second.redos, 0);
        nativeReply.complete();
        await atBoundary.future;
        expect(first.redos, 1);
        expect(first.undos, 0);
        expect(second.redos, 0);
        expect(manager.isCapturingActions, isTrue);
        expect(commits, 0);
        ready.complete();
        if (cancel) {
          await completion;
          expect(first.value, 0);
          expect(first.undos, 1);
          expect(second.redos, 0);
          expect(commits, 0);
          expect(manager.canUndo, isFalse);
        } else {
          final result = await execution;
          expect(result.captured, [same(first), same(second)]);
          expect(first.redos, 1);
          expect(second.redos, 1);
          expect(commits, 1);
          expect(manager.undoHistoryNewestFirst, hasLength(1));
          await manager.undo();
          expect([first.value, second.value], [0, 0]);
          await manager.redo();
          expect([first.value, second.value], [1, 1]);
          expect([first.redos, second.redos], [2, 2]);
        }
        expect(manager.isCapturingActions, isFalse);
      },
    );
  }

  test('PRO-167 cancellation while verification waits rolls completed actions back once', () async {
    final manager = EditorUndoManager();
    final verification = Completer<void>();
    final resume = Completer<void>();
    final actions = [
      _Mutation('a', Completer<void>()),
      _Mutation('b', Completer<void>()),
    ];
    var commits = 0;
    final execution = const AiV3LocalTransaction<EditorUndoAction, int>().run(
      executeAndCapture: () => manager.captureActions(() async {
        for (final action in actions) await manager.execute(action);
      }),
      verify: () async {
        verification.complete();
        await resume.future;
        throw StateError('access_lost');
      },
      observe: () async => actions.map((action) => action.value).toList(),
      rollback: (action) => action.undo(),
      commit: (_) async {
        commits++;
      },
    );
    final failure = expectLater(
      execution,
      throwsA(isA<AiV3TransactionFailure<int>>()),
    );
    await verification.future;
    expect(actions.map((action) => action.value), [1, 1]);
    expect(commits, 0);
    resume.complete();
    await failure;
    expect(actions.map((action) => action.value), [0, 0]);
    expect(actions.map((action) => action.redos), [1, 1]);
    expect(actions.map((action) => action.undos), [1, 1]);
    expect(commits, 0);
    expect(manager.canUndo, isFalse);
  });
}
