import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mixroom/helpers/app_popup.dart';
import 'package:mixroom/l10n/l10n.dart';
import 'package:mixroom/widgets/app_shell_figma.dart';
import 'package:mixroom/widgets/editor_popup_ui.dart';
import 'package:mixroom/widgets/shared_project_access_banner.dart';

Future<void> capture(WidgetTester tester, GlobalKey key, String name) async {
  final output = Platform.environment['SHARED_ACCESS_PLACEMENT_ARTIFACTS'];
  if (output == null) return;
  await tester.runAsync(() async {
    final image =
        await (key.currentContext!.findRenderObject() as RenderRepaintBoundary)
            .toImage(pixelRatio: 1);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    await Directory(output).create(recursive: true);
    await File('$output/$name.png').writeAsBytes(bytes!.buffer.asUint8List());
    image.dispose();
  });
}

Future<void> loadFonts({String locale = 'en'}) async {
  if (locale == 'ja' &&
      Platform.isMacOS &&
      Platform.environment['SHARED_ACCESS_PLACEMENT_ARTIFACTS'] != null) {
    // Widget tests do not perform the installed app's platform font fallback.
    final fonts = Directory('/System/Library/Fonts')
        .listSync()
        .whereType<File>()
        .where(
          (file) => file.path.endsWith('W3.ttc') && file.path.contains('角'),
        );
    if (fonts.isNotEmpty) {
      await (FontLoader('Pretendard')..addFont(
            Future.value(ByteData.sublistView(fonts.first.readAsBytesSync())),
          ))
          .load();
    }
  } else {
    await (FontLoader('Pretendard')
          ..addFont(rootBundle.load('assets/fonts/Pretendard-Regular.otf'))
          ..addFont(rootBundle.load('assets/fonts/Pretendard-SemiBold.otf'))
          ..addFont(rootBundle.load('assets/fonts/Pretendard-Bold.otf')))
        .load();
  }
  await (FontLoader(
    'MaterialIcons',
  )..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'))).load();
}

void main() {
  for (final width in [320.0, 768.0, 1280.0]) {
    for (final scale in [1.0, 2.0]) {
      testWidgets('Viewer AI-slot dock clears notices at $width / $scale', (
        tester,
      ) async {
        tester.view.physicalSize = Size(width, 800);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        await loadFonts();
        final key = GlobalKey();
        late BuildContext host;
        late StateSetter rebuild;
        final scaler = TextScaler.linear(scale);
        await tester.pumpWidget(
          RepaintBoundary(
            key: key,
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              theme: ThemeData(
                brightness: Brightness.dark,
                fontFamily: 'Pretendard',
                snackBarTheme: kAppSnackBarTheme.copyWith(
                  insetPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                ),
              ),
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context).copyWith(textScaler: scaler),
                child: child!,
              ),
              home: StatefulBuilder(
                builder: (context, setState) {
                  host = context;
                  rebuild = setState;
                  return Scaffold(
                    backgroundColor: const Color(0xFF172534),
                    extendBody: true,
                    resizeToAvoidBottomInset: false,
                    body: const SizedBox.expand(),
                    bottomNavigationBar: Padding(
                      padding: const EdgeInsets.fromLTRB(16, 10, 16, 98),
                      child: Center(
                        heightFactor: 1,
                        child: SharedProjectAccessBanner(
                          editor: false,
                          owner: '@long-owner-name',
                          status: 'Access verified',
                          actions: SharedProjectActionsMenu(
                            onSelected: (_) {},
                            actions: const [
                              SharedProjectAction('copy', 'Save a copy'),
                              SharedProjectAction(
                                'refresh-access',
                                'Refresh access',
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final banner = find.byType(SharedProjectAccessBanner);
        final initial = tester.getRect(banner);
        expect(
          tester.widget<Scaffold>(find.byType(Scaffold)).floatingActionButton,
          isNull,
        );
        showAppSnackBar(
          host,
          'Opening shared project. Your access has been verified.',
          duration: const Duration(minutes: 1),
        );
        await tester.pumpAndSettle();
        expect(
          tester.getRect(find.byType(MixroomFeedbackSurface)).bottom,
          lessThanOrEqualTo(initial.top - 10),
        );
        final messenger = ScaffoldMessenger.of(host);
        messenger.removeCurrentSnackBar();
        messenger.showSnackBar(
          buildAppSnackBar(
            content: const Text(
              'A newer cloud revision is available. Reopen to update.',
            ),
            duration: const Duration(minutes: 1),
          ),
        );
        await tester.pumpAndSettle();
        expect(
          tester.getRect(find.byType(MixroomFeedbackSurface)).bottom,
          lessThanOrEqualTo(initial.top - 10),
        );
        for (var i = 0; i < 3; i++) {
          rebuild(() {});
          await tester.pump(const Duration(milliseconds: 200));
          expect(tester.getRect(banner), initial);
          expect(
            find.ancestor(
              of: banner,
              matching: find.byType(RotationTransition),
            ),
            findsNothing,
          );
        }
        expect(find.text('View Only'), findsOneWidget);
        expect(tester.takeException(), isNull);
        await capture(tester, key, 'viewer-${width.toInt()}-${scale.toInt()}x');
      });
    }
  }

  for (final width in [320.0, 768.0, 1280.0]) {
    for (final locale in ['en', 'ko', 'ja']) {
      testWidgets('Editor settings first section wraps at $width / $locale', (
        tester,
      ) async {
        tester.view.physicalSize = Size(width, 800);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        await loadFonts(locale: locale);
        final key = GlobalKey();
        final chosen = <String>[];
        late BuildContext host;
        await tester.pumpWidget(
          RepaintBoundary(
            key: key,
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              locale: Locale(locale),
              supportedLocales: L10n.supportedLocales,
              localizationsDelegates: GlobalMaterialLocalizations.delegates,
              theme: ThemeData(
                brightness: Brightness.dark,
                fontFamily: 'Pretendard',
              ),
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context)
                    .copyWith(textScaler: const TextScaler.linear(1.6)),
                child: child!,
              ),
              home: Builder(
                builder: (context) {
                  host = context;
                  return Scaffold(
                    backgroundColor: const Color(0xFF172534),
                    body: Align(
                      alignment: Alignment.topCenter,
                      child: Padding(
                        padding: const EdgeInsets.only(top: 32),
                        child: SizedBox(
                          width: width < 600 ? 232 : 340,
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxHeight: 428),
                            child: EditorPopupSurface(
                              child: EditorPopupScrollView(
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    Text(
                                      L10n.translate(
                                        context,
                                        'Project Settings',
                                      ),
                                      textAlign: TextAlign.center,
                                    ),
                                    const SizedBox(height: 10),
                                    SharedProjectEditorSettings(
                                      owner: '@long-owner-name',
                                      status: 'Published; local sync metadata needs recovery',
                                      actions: SharedProjectActionsMenu(
                                        triggerKey: const Key('editor_actions'),
                                        status: 'Published; local sync metadata needs recovery',
                                        onSelected: chosen.add,
                                        actions: const [
                                          SharedProjectAction(
                                            'auto',
                                            'Auto cloud saves',
                                            selected: true,
                                          ),
                                          SharedProjectAction(
                                            'manual',
                                            'Manual cloud saves',
                                          ),
                                          SharedProjectAction(
                                            'cloud',
                                            'Save to cloud',
                                            enabled: false,
                                          ),
                                          SharedProjectAction(
                                            'recover-cloud',
                                            'Recover cloud save',
                                          ),
                                          SharedProjectAction(
                                            'refresh-access',
                                            'Refresh access',
                                          ),
                                          SharedProjectAction(
                                            'copy',
                                            'Save a copy',
                                          ),
                                        ],
                                      ),
                                    ),
                                    const SizedBox(height: 12),
                                    const Divider(color: Colors.white24),
                                    Text(
                                      L10n.translate(context, 'Project Name'),
                                    ),
                                    const SizedBox(height: 80),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final section = tester.getRect(
          find.byType(SharedProjectEditorSettings),
        );
        expect(
          section.bottom,
          lessThanOrEqualTo(
            tester
                .getTopLeft(find.text(L10n.translate(host, 'Project Name')))
                .dy,
          ),
        );
        expect(find.text(L10n.translate(host, 'Edit access')), findsOneWidget);
        expect(
          tester.widget<Scaffold>(find.byType(Scaffold)).floatingActionButton,
          isNull,
        );
        expect(tester.takeException(), isNull);
        await capture(tester, key, 'editor-${width.toInt()}-$locale');
        await tester.tap(find.byKey(const Key('editor_actions')));
        await tester.pumpAndSettle();
        final save = find.byKey(const ValueKey('shared_action_cloud'));
        await tester.ensureVisible(save);
        await tester.tap(save);
        await tester.pumpAndSettle();
        expect(
          chosen,
          isEmpty,
          reason: 'Blocked publication remains disabled in Settings',
        );
        final recover = find.text(L10n.translate(host, 'Recover cloud save'));
        await tester.ensureVisible(recover);
        await tester.tap(recover);
        await tester.pumpAndSettle();
        expect(chosen, ['recover-cloud']);
        expect(tester.takeException(), isNull);
      });
    }
  }
}
