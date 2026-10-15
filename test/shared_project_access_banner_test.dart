import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mixroom/widgets/shared_project_access_banner.dart';
import 'package:mixroom/helpers/cloud_sync_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  for (final scale in [1.0, 1.6]) {
    for (final width in [320.0, 768.0, 1280.0]) {
      testWidgets(
        'Frozen recovery action and retained-error status wrap at width $width scale $scale',
        (tester) async {
          tester.view.physicalSize = Size(width, 800);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);
          final fonts = FontLoader('Pretendard')
            ..addFont(rootBundle.load('assets/fonts/Pretendard-Regular.otf'));
          await fonts.load();
          final icons = FontLoader('MaterialIcons')
            ..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'));
          await icons.load();
          final capture = GlobalKey();
          await tester.pumpWidget(
            RepaintBoundary(
              key: capture,
              child: MaterialApp(
                debugShowCheckedModeBanner: false,
                theme: ThemeData(
                  brightness: Brightness.dark,
                  fontFamily: 'Pretendard',
                ),
                builder: (context, child) => MediaQuery(
                  data: MediaQuery.of(context)
                      .copyWith(textScaler: TextScaler.linear(scale)),
                  child: child!,
                ),
                home: Scaffold(
                  backgroundColor: const Color(0xFF172534),
                  body: Center(
                    child: SharedProjectAccessBanner(
                      editor: false,
                      owner: 'Alexandra · Project Owner',
                      status: 'Published; local Frozen mix recovery needs Retry. Your candidate and receipt are kept.',
                      actions: SharedProjectActionsMenu(
                        triggerKey: const Key('frozen_recovery_actions'),
                        onSelected: (_) {},
                        actions: const [
                          SharedProjectAction(
                            'recover-frozen',
                            'Retry Frozen mix recovery',
                          ),
                          SharedProjectAction(
                            'frozen-error',
                            'The retained Frozen mix needs recovery. Files are kept; no new mix will be created.',
                            enabled: false,
                          ),
                          SharedProjectAction('copy', 'Save a copy'),
                          SharedProjectAction('audio', 'Export audio'),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(
            find.text(
              'Published; local Frozen mix recovery needs Retry. Your candidate and receipt are kept.',
            ),
            findsNothing,
          );
          expect(
            tester
                .widget<Text>(find.text('Owned by Alexandra · Project Owner'))
                .maxLines,
            1,
          );
          expect(
            tester.getSize(find.byType(SharedProjectAccessBanner)).height,
            lessThanOrEqualTo(64),
          );
          await tester.tap(find.byKey(const Key('frozen_recovery_actions')));
          await tester.pumpAndSettle();
          expect(find.text('Retry Frozen mix recovery'), findsOneWidget);
          final lastAction = find.text('Export audio');
          final menuViewport = find
              .ancestor(
                of: lastAction,
                matching: find.byType(SingleChildScrollView),
              )
              .first;
          expect(
            tester.getRect(lastAction).bottom + 12,
            lessThanOrEqualTo(tester.getRect(menuViewport).bottom + .1),
          );
          expect(tester.takeException(), isNull);
          final output =
              Platform.environment['CLOUD_PUBLICATION_VISUAL_ARTIFACTS'];
          if (output != null) {
            await tester.runAsync(() async {
              final image =
                  await (capture.currentContext!.findRenderObject()
                          as RenderRepaintBoundary)
                      .toImage(pixelRatio: 1);
              final bytes = await image.toByteData(
                format: ui.ImageByteFormat.png,
              );
              await Directory(output).create(recursive: true);
              await File('$output/frozen-recovery-${width.toInt()}-$scale.png')
                  .writeAsBytes(bytes!.buffer.asUint8List());
              image.dispose();
            });
          }
        },
      );
    }
  }
  const statuses = [
    'Unsaved device changes',
    'Saved on this device',
    'Preparing a verified snapshot…',
    'Uploading verified snapshot…',
    'Up to date in cloud',
    'A newer cloud revision is available',
    'Cloud project changed · Device draft kept',
    'Cloud saving is disabled. Your device draft is kept.',
    'Published; local sync metadata needs recovery\nDraft recovery failed; keep this window open and retry recovery.',
    'Access changed · Save a copy to keep editing',
    'Auto cloud saves · Unsaved device changes',
    'Auto cloud saves · Saved on this device',
    'Auto deferred · Saved on this device',
    'Auto cloud saves · Uploading verified snapshot…',
    'Auto cloud saves · Up to date in cloud',
    'Auto paused · Cloud project changed. Your device draft is kept.',
    'Auto retrying · Cloud save could not be confirmed. Retry the same save.',
    'Auto paused · Published; local sync metadata needs recovery',
    'Saved on this device\nChecking access…',
    'Saved on this device\nAccess verified',
    'Saved on this device\nAccess check unavailable · Device work kept · Retry Refresh access',
    'Saved on this device\nAccess could not be verified · Refresh access to retry',
    'View Only · Save a copy to keep editing',
    'Cloud access removed · Save a copy to keep editing',
    'Edit access available · Reopen the project to verify it',
    'View Only · Save a copy to keep editing\nDraft recovery failed; keep this window open and retry recovery.',
  ];
  for (final width in [320.0, 768.0, 1280.0]) {
    testWidgets('role, status and actions remain readable at width $width', (
      tester,
    ) async {
      final font = FontLoader('Pretendard')
        ..addFont(rootBundle.load('assets/fonts/Pretendard-Regular.otf'));
      await font.load();
      final icons = FontLoader('MaterialIcons')
        ..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'));
      await icons.load();
      tester.view.physicalSize = Size(width, 700);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final capture = GlobalKey();
      for (var i = 0; i < statuses.length; i++) {
        final downgraded =
            statuses[i].startsWith('Access changed') ||
            statuses[i].startsWith('View Only') ||
            statuses[i].startsWith('Cloud access removed') ||
            i == 24;
        final busy = i == 2 || i == 3 || statuses[i].contains('Uploading');
        final recovery = statuses[i].contains('needs recovery');
        final draftRecovery = statuses[i].contains('Draft recovery failed');
        await tester.pumpWidget(
          RepaintBoundary(
            key: capture,
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              theme: ThemeData(
                brightness: Brightness.dark,
                fontFamily: 'Pretendard',
              ),
              home: Scaffold(
                backgroundColor: const Color(0xFF172534),
                body: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Center(
                    child: SharedProjectAccessBanner(
                      editor: !downgraded,
                      owner: 'Alexandra · Project Owner',
                      status: statuses[i],
                      actions: SharedProjectActionsMenu(
                        status: statuses[i],
                        onSelected: (_) {},
                        triggerKey: const Key('shared_actions_trigger'),
                        actions: [
                          if (i >= 18)
                            sharedAccessRefreshMenuItem(checking: i == 18),
                          if (!downgraded && i >= 10)
                            ...editorCloudSaveModeItems(
                              mode: CloudSyncMode.auto,
                              enabled: true,
                            ),
                          if (i == 15)
                            const SharedProjectAction(
                              'resolve-cloud',
                              'Resolve cloud conflict',
                            ),
                          if (!downgraded)
                            SharedProjectAction(
                              'cloud',
                              'Save to cloud',
                              enabled: !busy && i != 7,
                            ),
                          if (recovery)
                            const SharedProjectAction(
                              'recover-cloud',
                              'Recover cloud save',
                            ),
                          if (draftRecovery)
                            const SharedProjectAction(
                              'recover',
                              'Retry draft recovery',
                            ),
                          if (busy || recovery)
                            const SharedProjectAction(
                              'cancel-cloud',
                              'Cancel cloud save',
                            ),
                          SharedProjectAction(
                            'copy',
                            'Save a copy',
                            enabled: !busy && !draftRecovery && i != 18,
                          ),
                          SharedProjectAction(
                            'audio',
                            'Export audio',
                            enabled: !busy && !draftRecovery,
                          ),
                          SharedProjectAction(
                            'bundle',
                            'Export project',
                            enabled: !busy && !draftRecovery,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(
          find.text(downgraded ? 'View Only' : 'Edit access'),
          findsOneWidget,
        );
        expect(find.text(statuses[i]), findsNothing);
        final owner = find.text('Owned by Alexandra · Project Owner');
        expect(tester.widget<Text>(owner).maxLines, 1);
        expect(tester.widget<Text>(owner).overflow, TextOverflow.ellipsis);
        expect(
          tester.getSize(find.byType(SharedProjectAccessBanner)).height,
          lessThanOrEqualTo(64),
        );
        final output =
            Platform.environment['CLOUD_PUBLICATION_VISUAL_ARTIFACTS'];
        Future<void> save(String suffix) async {
          if (output == null) return;
          await tester.runAsync(() async {
            final boundary =
                capture.currentContext!.findRenderObject()
                    as RenderRepaintBoundary;
            final image = await boundary.toImage(pixelRatio: 1);
            final bytes = await image.toByteData(
              format: ui.ImageByteFormat.png,
            );
            await Directory(output).create(recursive: true);
            await File('$output/banner-${width.toInt()}-$i$suffix.png')
                .writeAsBytes(bytes!.buffer.asUint8List());
            image.dispose();
          });
        }

        await save('');
        await tester.tap(find.byKey(const Key('shared_actions_trigger')));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.text(statuses[i]), findsOneWidget);
        final menuLabel = tester.renderObject<RenderParagraph>(
          find.descendant(
            of: find.text('Save a copy'),
            matching: find.byType(RichText),
          ),
        );
        expect(menuLabel.text.style!.decoration, TextDecoration.none);
        expect(
          find.text('Save to cloud'),
          downgraded ? findsNothing : findsOneWidget,
        );
        if (draftRecovery) {
          expect(find.text('Retry draft recovery'), findsOneWidget);
        }
        if (i == 15) {
          expect(find.text('Resolve cloud conflict'), findsOneWidget);
        }
        await save('-actions');
        await tester.tapAt(const Offset(1, 1));
        await tester.pumpAndSettle();
      }
    });
  }
}
