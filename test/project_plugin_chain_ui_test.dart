import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mixroom/helpers/app_popup.dart';
import 'package:mixroom/helpers/project_plugin_recovery.dart';
import 'package:mixroom/models/models.dart';
import 'package:mixroom/widgets/unavailable_effect_tile.dart';

import 'editor_fx_controls_test.dart' as fx;

Future<void> capture(WidgetTester tester, GlobalKey key, String name) async {
  final directory = Platform.environment['PRO224_VISUAL_ARTIFACTS'];
  if (directory == null) return;
  await tester.runAsync(() async {
    final image =
        await (key.currentContext!.findRenderObject() as RenderRepaintBoundary)
            .toImage(pixelRatio: 1);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    await Directory(directory).create(recursive: true);
    await File('$directory/$name.png')
        .writeAsBytes(bytes!.buffer.asUint8List());
    image.dispose();
  });
}

void main() {
  setUpAll(() async {
    if (Platform.environment['PRO224_VISUAL_ARTIFACTS'] == null) return;
    await (FontLoader(
      'Pretendard',
    )..addFont(rootBundle.load('assets/fonts/Pretendard-Regular.otf'))).load();
    await (FontLoader(
      'MaterialIcons',
    )..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'))).load();
  });
  for (final (master, device) in [
    (false, false),
    (false, true),
    (true, false),
  ]) {
    final label = master
        ? 'master'
        : device
        ? 'row-device'
        : 'row';
    testWidgets('$label missing entry is inert, removable and in chain order', (
      tester,
    ) async {
      final meters = MeterBus(numRows: 1);
      final calls = <String>[];
      final missing = EffectSnapshot(
        'vst3:absent',
        false,
        {},
        displayName: 'Missing Delay',
        stateBase64: 'preserved',
      );
      final loaded = EffectSnapshot('Gain', false, {});
      var slots = [
        ProjectEffectSlot(missing, null),
        ProjectEffectSlot(loaded, 0),
      ];
      final key = GlobalKey();
      late VoidCallback refreshChain;
      await tester.pumpWidget(
        RepaintBoundary(
          key: key,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: ThemeData.dark().copyWith(
              platform: TargetPlatform.macOS,
              textTheme: ThemeData.dark().textTheme.apply(
                fontFamily: 'Pretendard',
              ),
            ),
            home: Scaffold(
              body: Center(
                child: SizedBox(
                  width: 310,
                  height: 500,
                  child: fx.effects(
                    master: master,
                    deviceLayout: device,
                    meters: meters,
                    calls: calls,
                    effectNames: ['Gain'],
                    projectSlots: () async => slots,
                    registerChainRefresh: (refresh) => refreshChain = refresh,
                    removeUnavailable: (effect) async {
                      expect(identical(effect, missing), isTrue);
                      calls.add('remove-missing');
                      slots = [ProjectEffectSlot(loaded, 0)];
                    },
                    reorderProjectSlots: (from, to) async {
                      calls.add('reorder:$from:$to');
                    },
                    getParams: (index) async {
                      calls.add('params:$index');
                      return [];
                    },
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(UnavailableEffectTile), findsOneWidget);
      if (!device) {
        expect(
          tester.getTopLeft(find.text('Missing Delay')).dy,
          lessThan(tester.getTopLeft(find.text('Gain').first).dy),
        );
      } else {
        expect(
          tester.getTopLeft(find.text('Missing Delay')).dx,
          lessThan(tester.getTopLeft(find.text('Gain').first).dx),
        );
      }
      await tester.tap(find.text('Missing Delay'));
      await tester.pumpAndSettle();
      expect(calls, isEmpty);
      await capture(tester, key, label);

      // Reordering uses full displayed positions, including missing slots.
      final list = tester.widget<ReorderableListView>(
        find.byType(ReorderableListView).first,
      );
      list.onReorder!(1, 0);
      await tester.pumpAndSettle();
      expect(calls, ['reorder:1:0']);
      calls.clear();

      final remove = find.descendant(
        of: find.byType(UnavailableEffectTile),
        matching: find.byType(IconButton),
      );
      await tester.tap(remove);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete').last);
      await tester.pumpAndSettle();
      expect(calls, ['remove-missing']);
      expect(find.byType(UnavailableEffectTile), findsNothing);
      expect(find.text('Gain'), findsWidgets);
      slots = [ProjectEffectSlot(missing, null), ProjectEffectSlot(loaded, 0)];
      refreshChain();
      await tester.pumpAndSettle();
      expect(find.byType(UnavailableEffectTile), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      meters.dispose();
    });
  }

  testWidgets(
    'plugin notice action has a button surface and remains functional',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final key = GlobalKey();
      late BuildContext host;
      var opened = false;
      await tester.pumpWidget(
        RepaintBoundary(
          key: key,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: ThemeData.dark().copyWith(
              textTheme: ThemeData.dark().textTheme.apply(
                fontFamily: 'Pretendard',
              ),
            ),
            home: Scaffold(
              body: Builder(
                builder: (context) {
                  host = context;
                  return const SizedBox.expand();
                },
              ),
            ),
          ),
        ),
      );
      ScaffoldMessenger.of(host).showSnackBar(
        buildAppSnackBar(
          content: const Text(
            'Some plugins are unavailable. Their instruments are '
            'silent and effects are skipped. Your notes and settings are kept. '
            'See Project Settings for details.',
          ),
          action: SnackBarAction(
            label: 'Details',
            onPressed: () => opened = true,
          ),
        ),
      );
      await tester.pumpAndSettle();
      final action = find.widgetWithText(TextButton, 'Details');
      final buttonContext = tester.element(action);
      final style = TextButtonTheme.of(buttonContext).style!;
      expect(style.shape!.resolve({}), isA<StadiumBorder>());
      expect(style.minimumSize!.resolve({}), const Size(80, 44));
      await capture(tester, key, 'notice-phone');
      await tester.tap(action);
      await tester.pumpAndSettle();
      expect(opened, isTrue);
      expect(find.byType(SnackBar), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
}
