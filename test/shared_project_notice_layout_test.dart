import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mixroom/helpers/app_popup.dart';
import 'package:mixroom/widgets/app_shell_figma.dart';
import 'package:mixroom/widgets/shared_project_access_banner.dart';

void main() {
  for (final width in [320.0, 768.0, 1360.0]) {
    for (final editor in [false, true]) {
      testWidgets('opening notice clears access banner: $width, editor=$editor', (
        tester,
      ) async {
        tester.view.physicalSize = Size(width, 800);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        await (FontLoader('Pretendard')
              ..addFont(rootBundle.load('assets/fonts/Pretendard-Regular.otf')))
            .load();
        await (FontLoader(
          'MaterialIcons',
        )..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'))).load();
        late BuildContext host;
        final capture = GlobalKey();
        Widget page({required bool shared}) => Scaffold(
          resizeToAvoidBottomInset: false,
          backgroundColor: const Color(0xFF172534),
          floatingActionButtonLocation: const SharedProjectAccessBannerLocation(
            bottomInset: 128,
          ),
          floatingActionButton: shared
              ? SizedBox(
                  width: width < 352 ? width - 32 : 320,
                  child: SharedProjectAccessBanner(
                    editor: editor,
                    owner: '@mixroomqatest3',
                    status: 'Access verified',
                    actions: IconButton(
                      onPressed: () {},
                      icon: const Icon(Icons.more_horiz),
                    ),
                  ),
                )
              : null,
          body: Builder(
            builder: (context) {
              host = context;
              return const SizedBox.expand();
            },
          ),
        );
        await tester.pumpWidget(
          RepaintBoundary(
            key: capture,
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              theme: ThemeData(
                brightness: Brightness.dark,
                fontFamily: 'Pretendard',
                snackBarTheme: kAppSnackBarTheme,
              ),
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context)
                    .copyWith(textScaler: const TextScaler.linear(1.6)),
                child: child!,
              ),
              home: page(shared: false),
            ),
          ),
        );
        // A Projects notice can still be showing when the email target opens.
        showAppSnackBar(
          host,
          'Opening shared project. Your access has been verified.',
          duration: const Duration(minutes: 1),
        );
        await tester.pumpAndSettle();
        Navigator.of(host)
            .push(MaterialPageRoute<void>(builder: (_) => page(shared: true)));
        await tester.pumpAndSettle();
        void expectClearance() {
          final notice = tester.getRect(find.byType(MixroomFeedbackSurface));
          final banner = tester.getRect(find.byType(SharedProjectAccessBanner));
          expect(notice.bottom, lessThanOrEqualTo(banner.top - 12));
          expect(notice.top, greaterThanOrEqualTo(0));
          expect(banner.bottom, closeTo(800 - 128, 1));
          expect(
            find.text(editor ? 'Edit access' : 'View Only'),
            findsOneWidget,
          );
          expect(tester.takeException(), isNull);
        }

        expectClearance();
        // Direct/queued notices must respect the banner too, not just the helper.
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
        expectClearance();
        final output = Platform.environment['SHARED_NOTICE_VISUAL_ARTIFACTS'];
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
            await File(
              '$output/notice-${width.toInt()}-${editor ? 'editor' : 'viewer'}.png',
            ).writeAsBytes(bytes!.buffer.asUint8List());
            image.dispose();
          });
        }
      });
    }
  }

  testWidgets('access banner does not spin or shrink on editor rebuilds', (
    tester,
  ) async {
    late StateSetter rebuild;
    var bottomInset = 128.0;
    await tester.pumpWidget(
      MaterialApp(
        home: StatefulBuilder(
          builder: (context, setState) {
            rebuild = setState;
            return Scaffold(
              floatingActionButtonAnimator:
                  FloatingActionButtonAnimator.noAnimation,
              floatingActionButtonLocation: SharedProjectAccessBannerLocation(
                bottomInset: bottomInset,
              ),
              floatingActionButton: const SizedBox(
                width: 320,
                child: SharedProjectAccessBanner(
                  editor: false,
                  owner: '@owner',
                  status: '',
                  actions: Icon(Icons.more_horiz),
                ),
              ),
              body: const SizedBox.expand(),
            );
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    final banner = find.byType(SharedProjectAccessBanner);
    final initial = tester.getRect(banner);
    for (final inset in [128.0, 128.0, 160.0, 128.0]) {
      rebuild(() => bottomInset = inset);
      await tester.pump();
      for (final elapsed in [16, 80, 160]) {
        await tester.pump(Duration(milliseconds: elapsed));
        for (final rotation in tester.widgetList<RotationTransition>(
          find.ancestor(of: banner, matching: find.byType(RotationTransition)),
        )) {
          expect(rotation.turns.value, 1);
        }
        for (final scale in tester.widgetList<ScaleTransition>(
          find.ancestor(of: banner, matching: find.byType(ScaleTransition)),
        )) {
          expect(scale.scale.value, 1);
        }
        final rect = tester.getRect(banner);
        expect(rect.size, initial.size);
        expect(rect.left, initial.left);
        expect(rect.bottom, closeTo(initial.bottom - (inset - 128), .01));
      }
    }
    expect(
      SharedProjectAccessBannerLocation(bottomInset: 128),
      SharedProjectAccessBannerLocation(bottomInset: 128),
    );
    expect(tester.takeException(), isNull);
  });
}
