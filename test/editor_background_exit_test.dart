import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mixroom/helpers/editor_background_exit.dart';

class _Draft extends StatefulWidget {
  const _Draft({required this.onExit, required this.onDispose});
  final void Function(String) onExit;
  final VoidCallback onDispose;
  @override
  State<_Draft> createState() => _DraftState();
}

class _DraftState extends State<_Draft> {
  final text = TextEditingController(text: '120');
  @override
  void dispose() {
    widget.onDispose();
    text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: Column(
      children: [
        TextField(controller: text),
        TextButton(
          onPressed: () => widget.onExit(text.text),
          child: const Text('Exit'),
        ),
      ],
    ),
  );
}

void main() {
  testWidgets(
    'Exit reveals a usable library while checkpoint completion is held, then preserves the latest edit',
    (tester) async {
      final blocked = Completer<void>();
      String? persistedTempo;
      final navigation = GlobalKey<NavigatorState>();
      var disposed = false, libraryTaps = 0, saved = false;
      EditorExitTask? task;
      await tester.pumpWidget(
        MaterialApp(
          navigatorKey: navigation,
          home: Scaffold(
            body: TextButton(
              onPressed: () {
                libraryTaps++;
              },
              child: const Text('Project library'),
            ),
          ),
        ),
      );
      late EditorBackgroundRoute<void> route;
      route = EditorBackgroundRoute<void>(
        builder: (_) => _Draft(
          onDispose: () {
            disposed = true;
          },
          onExit: (tempo) {
            task = EditorExitTask(
              onError: (error, _) {
                fail('$error');
              },
              saveAndClose: () async {
                await blocked.future;
                persistedTempo = tempo;
                saved = true;
              },
            );
            unawaited(route.leave(task!, null));
          },
        ),
      );
      unawaited(navigation.currentState!.push(route));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '143');
      await tester.tap(find.text('Exit'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 16));
      try {
        expect(
          find.text('Project library'),
          findsOneWidget,
          reason: 'Navigation must not wait for the checkpoint lock.',
        );
        await tester.tap(find.text('Project library'));
        expect(libraryTaps, 1);
        expect(saved, false);
        expect(
          disposed,
          false,
          reason: 'Keep the edited document alive until it is saved.',
        );
      } finally {
        blocked.complete();
        await tester.pump();
        await task!.done;
        await tester.pumpAndSettle();
      }
      expect(disposed, true);
      expect(persistedTempo, '143');
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets('a failed save retains edits and Retry closes exactly once', (
    tester,
  ) async {
    final navigation = GlobalKey<NavigatorState>();
    var attempts = 0, disposed = 0;
    VoidCallback? retry;
    String? saved;
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: navigation,
        home: const Scaffold(body: Center(child: Text('Library'))),
      ),
    );
    late EditorBackgroundRoute<void> route;
    route = EditorBackgroundRoute<void>(
      builder: (_) => _Draft(
        onDispose: () {
          disposed++;
        },
        onExit: (text) {
          unawaited(
            route.leave(
              EditorExitTask(
                saveAndClose: () async {
                  attempts++;
                  if (attempts == 1) throw StateError('disk full');
                  saved = text;
                },
                onError: (_, action) {
                  retry = action;
                },
              ),
              null,
            ),
          );
        },
      ),
    );
    unawaited(navigation.currentState!.push(route));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '147');
    await tester.tap(find.text('Exit'));
    await tester.pumpAndSettle();
    expect(find.text('Library'), findsOneWidget);
    expect(attempts, 1);
    expect(disposed, 0);
    expect(retry, isNotNull);
    retry!();
    retry!();
    await tester.pumpAndSettle();
    expect(saved, '147');
    expect(attempts, 2);
    expect(disposed, 1);
    expect(tester.takeException(), isNull);
  });
  testWidgets('late save completion leaves a newly opened route intact', (
    tester,
  ) async {
    final navigation = GlobalKey<NavigatorState>();
    final checkpoint = Completer<void>();
    var disposed = false, openedTaps = 0;
    String? exitResult;
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: navigation,
        home: const Scaffold(body: Text('Library')),
      ),
    );
    late EditorBackgroundRoute<String> outgoing;
    outgoing = EditorBackgroundRoute<String>(
      builder: (_) => _Draft(
        onDispose: () {
          disposed = true;
        },
        onExit: (_) {
          unawaited(
            outgoing.leave(
              EditorExitTask(
                saveAndClose: () => checkpoint.future,
                onError: (error, _) => fail('$error'),
              ),
              'open-latest',
            ),
          );
        },
      ),
    );
    unawaited(
      navigation.currentState!.push(outgoing).then((value) {
        exitResult = value;
      }),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Exit'));
    await tester.pumpAndSettle();
    expect(exitResult, 'open-latest');
    expect(disposed, false);
    final successor = MaterialPageRoute<void>(
      builder: (_) => Scaffold(
        body: TextButton(
          onPressed: () {
            openedTaps++;
          },
          child: const Text('Newly opened project'),
        ),
      ),
    );
    unawaited(navigation.currentState!.push(successor));
    await tester.pumpAndSettle();
    checkpoint.complete();
    await tester.pumpAndSettle();
    expect(disposed, true);
    expect(successor.isCurrent, true);
    await tester.tap(find.text('Newly opened project'));
    expect(openedTaps, 1);
    expect(tester.takeException(), isNull);
  });
}
