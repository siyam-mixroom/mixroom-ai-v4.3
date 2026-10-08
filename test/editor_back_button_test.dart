import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/control_finders.dart';

import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:mixroom/widgets/editor_back_button.dart';
import 'package:mixroom/widgets/editor_toolbar_ui.dart';

class _TrafficLightTestRoute extends PageRouteBuilder<void> {
  _TrafficLightTestRoute()
    : super(
        transitionDuration: const Duration(milliseconds: 300),
        reverseTransitionDuration: const Duration(milliseconds: 300),
        pageBuilder: (_, _, _) => const Scaffold(
          body: EditorMacWindowControls(centerFromTop: 36, vertical: true),
        ),
      );

  void beginCancelledExit() => controller!.reverse();
  void cancelExit() => controller!.forward();
}

void main() {
  for (final reducedMotion in [false, true]) {
    testWidgets(
      'native layout follows navigation start, not disposal (reduced=$reducedMotion)',
      (tester) async {
        const channel = MethodChannel('mixroom/editor_window_controls');
        final calls = <MethodCall>[];
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          channel,
          (call) async {
            calls.add(call);
            return false;
          },
        );
        addTearDown(
          () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
            channel,
            null,
          ),
        );
        final navigator = GlobalKey<NavigatorState>();
        await tester.pumpWidget(
          MaterialApp(
            navigatorKey: navigator,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(disableAnimations: reducedMotion),
              child: child!,
            ),
            home: const Scaffold(body: Text('Projects')),
          ),
        );
        for (var cycle = 0; cycle < 2; cycle++) {
          navigator.currentState!.push(_TrafficLightTestRoute());
          await tester.pump();
          expect(calls.last.arguments['centerFromTop'], 36);
          expect(calls.last.arguments['vertical'], true);
          expect(calls.last.arguments['reduceMotion'], reducedMotion);
          await tester.pumpAndSettle();
          final beforeExit = calls.length;
          navigator.currentState!.pop();
          await tester.pump(const Duration(milliseconds: 20));
          expect(
            find.byType(EditorMacWindowControls),
            findsOneWidget,
            reason: 'The page is still animating out; native layout must already be restored.',
          );
          expect(calls.last.arguments['centerFromTop'], isNull);
          expect(calls.length, beforeExit + 1);
          await tester.pumpAndSettle();
          expect(find.byType(EditorMacWindowControls), findsNothing);
          expect(
            calls.length,
            beforeExit + 1,
            reason: 'Disposal must not replay the transition.',
          );
        }
        await tester.pumpWidget(const SizedBox());
        expect(tester.takeException(), isNull);
      },
    );
  }
  testWidgets(
    'cancelled exit reapplies editor layout; dialogs do not restore chrome',
    (tester) async {
      const channel = MethodChannel('mixroom/editor_window_controls');
      final calls = <MethodCall>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        call,
      ) async {
        calls.add(call);
        return false;
      });
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          channel,
          null,
        ),
      );
      final navigator = GlobalKey<NavigatorState>();
      await tester.pumpWidget(
        MaterialApp(
          navigatorKey: navigator,
          home: const Scaffold(body: Text('Projects')),
        ),
      );
      final route = _TrafficLightTestRoute();
      navigator.currentState!.push(route);
      await tester.pumpAndSettle();
      final beforeDialog = calls.length;
      final context = tester.element(find.byType(EditorMacWindowControls));
      showDialog<void>(
        context: context,
        builder: (_) => const AlertDialog(title: Text('Settings')),
      );
      await tester.pumpAndSettle();
      expect(
        calls
            .skip(beforeDialog)
            .every((c) => c.arguments['centerFromTop'] == 36),
        isTrue,
      );
      navigator.currentState!.pop();
      await tester.pumpAndSettle();
      route.beginCancelledExit();
      await tester.pump(const Duration(milliseconds: 20));
      expect(calls.last.arguments['centerFromTop'], isNull);
      route.cancelExit();
      await tester.pump(const Duration(milliseconds: 20));
      expect(calls.last.arguments['centerFromTop'], 36);
      expect(calls.last.arguments['vertical'], true);
      await tester.pumpAndSettle();
      await tester.pumpWidget(const SizedBox());
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'mac project tile stays fixed beside the inset native button column',
    (tester) async {
      const channel = MethodChannel('mixroom/editor_window_controls');
      final calls = <MethodCall>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        call,
      ) async {
        calls.add(call);
        return false;
      });
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          channel,
          null,
        ),
      );
      const backKey = ValueKey('back');
      const settingsKey = ValueKey('settings');
      const nextGroupKey = ValueKey('next-group');
      var backCalls = 0;
      var settingsCalls = 0;
      const shift = EditorToolbarStyle.macProjectHeaderLeftShift;
      await tester.pumpWidget(
        MaterialApp(
          home: Align(
            alignment: Alignment.topLeft,
            child: Padding(
              padding: const EdgeInsets.only(left: 12 - shift, top: 12),
              child: Row(
                children: [
                  EditorLeadingHeader(
                    width: 260,
                    height: 48,
                    centerFromTop: 36,
                    showNativeControls: true,
                    verticalNativeControls: true,
                    headerBuilder: (width) => EditorProjectHeader(
                      title: 'Untitled Project #164',
                      backLabel: 'Back',
                      settingsLabel: 'Project Settings',
                      onBack: () => backCalls++,
                      onSettings: () => settingsCalls++,
                      width: width,
                      height: 48,
                      macOS: true,
                      backKey: backKey,
                      settingsKey: settingsKey,
                    ),
                  ),
                  const SizedBox(width: 10 + shift),
                  const SizedBox(key: nextGroupKey, width: 292, height: 48),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      final tile = tester.getRect(find.byType(EditorProjectHeader));
      expect(tile, const Rect.fromLTWH(38, 12, 224, 48));
      const nativeControlsRight = 9.0 + 14.0;
      expect(tile.left - nativeControlsRight, 15);
      expect(272 - tile.right, 10);
      expect(tester.getTopLeft(find.byKey(nextGroupKey)).dx, 282);
      expect(calls.last.arguments['leftInset'], 9);
      expect(calls.last.arguments['centerFromTop'], 36);
      for (final key in [backKey, settingsKey]) {
        expect(tester.getSize(find.byKey(key)), const Size(48, 48));
      }
      // The entire shifted action area remains clickable, including its left edge.
      await tester.tapAt(
        tester.getTopLeft(find.byKey(backKey)) + const Offset(2, 24),
      );
      await tester.pump();
      await tester.tap(find.byKey(settingsKey));
      await tester.pump();
      expect(backCalls, 1);
      expect(settingsCalls, 1);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );
  testWidgets('replacing a native slot does not reset its new owner', (
    tester,
  ) async {
    const channel = MethodChannel('mixroom/editor_window_controls');
    final calls = <MethodCall>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      call,
    ) async {
      calls.add(call);
      return false;
    });
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        null,
      ),
    );
    Widget host({required bool old, required bool replacement}) => MaterialApp(
      home: Column(
        children: [
          if (old)
            const EditorMacWindowControls(
              key: ValueKey('old'),
              centerFromTop: 36,
              height: 48,
            ),
          if (replacement)
            const EditorMacWindowControls(
              key: ValueKey('new'),
              centerFromTop: 36,
              height: 48,
              vertical: true,
            ),
        ],
      ),
    );
    await tester.pumpWidget(host(old: true, replacement: false));
    await tester.pumpWidget(host(old: true, replacement: true));
    final count = calls.length;
    await tester.pumpWidget(host(old: false, replacement: true));
    expect(calls.length, count);
    expect(calls.last.arguments['vertical'], true);
    await tester.pumpWidget(const SizedBox());
    expect(calls.last.arguments['centerFromTop'], isNull);
  });
  testWidgets('enlarged text updates the common row and native center', (
    tester,
  ) async {
    const channel = MethodChannel('mixroom/editor_window_controls');
    final calls = <MethodCall>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      call,
    ) async {
      calls.add(call);
      return false;
    });
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        null,
      ),
    );
    Widget host(double scale) {
      final height = EditorToolbarStyle.surfaceHeight(
        TextScaler.linear(scale),
        macOS: true,
      );
      return MaterialApp(
        home: Align(
          alignment: Alignment.topLeft,
          child: Padding(
            padding: const EdgeInsets.only(top: 12),
            child: EditorLeadingHeader(
              width: 260,
              height: height,
              showNativeControls: true,
              centerFromTop: 12 + height / 2,
              headerBuilder: (width) => const Center(child: Text('Project')),
            ),
          ),
        ),
      );
    }

    await tester.pumpWidget(host(1));
    await tester.pump();
    expect(calls.last.arguments['centerFromTop'], 36);
    expect(tester.getSize(find.byType(EditorLeadingHeader)).height, 48);
    await tester.pumpWidget(host(2));
    await tester.pump();
    expect(calls.last.arguments['centerFromTop'], 49.5);
    expect(tester.getSize(find.byType(EditorLeadingHeader)).height, 75);
    expect(tester.getCenter(find.byType(EditorMacWindowControls)).dy, 49.5);
    await tester.pumpWidget(const SizedBox());
    expect(calls.last.arguments['centerFromTop'], isNull);
  });
  testWidgets(
    'vertical native slot updates orientation, collapses in fullscreen and restores',
    (tester) async {
      const channel = MethodChannel('mixroom/editor_window_controls');
      final calls = <MethodCall>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        call,
      ) async {
        calls.add(call);
        return false;
      });
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          channel,
          null,
        ),
      );
      Widget host(bool vertical) => MaterialApp(
        home: Center(
          child: EditorMacWindowControls(centerFromTop: 36, vertical: vertical),
        ),
      );
      await tester.pumpWidget(host(false));
      await tester.pump();
      expect(tester.getSize(find.byType(EditorMacWindowControls)).width, 72);
      await tester.pumpWidget(host(true));
      await tester.pump();
      expect(calls.last.arguments['vertical'], true);
      expect(calls.last.arguments['centerFromTop'], 36);
      expect(calls.last.arguments['leftInset'], 9);
      expect(tester.getSize(find.byType(EditorMacWindowControls)).width, 36);
      final callsBeforeReload = calls.length;
      final reload = tester.binding.reassembleApplication();
      await tester.pump();
      await reload;
      expect(calls.length, greaterThan(callsBeforeReload));
      expect(calls.last.arguments['leftInset'], 9);
      for (final fullscreen in [true, false]) {
        await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
          channel.name,
          const StandardMethodCodec().encodeMethodCall(
            MethodCall('fullscreenChanged', fullscreen),
          ),
          (_) {},
        );
        await tester.pump();
        expect(
          tester.getSize(find.byType(EditorMacWindowControls)).width,
          fullscreen ? 0 : 36,
        );
      }
      await tester.pumpWidget(const SizedBox());
      expect(calls.last.arguments['centerFromTop'], isNull);
    },
  );
  testWidgets(
    'leading header stays inside the rail through fullscreen changes',
    (tester) async {
      const channel = MethodChannel('mixroom/editor_window_controls');
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        (_) async => false,
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          channel,
          null,
        ),
      );
      const projectKey = ValueKey('project-header');
      await tester.pumpWidget(
        MaterialApp(
          home: Align(
            alignment: Alignment.topLeft,
            child: Padding(
              padding: const EdgeInsets.only(left: 12),
              child: EditorLeadingHeader(
                width: 260,
                centerFromTop: 36,
                showNativeControls: true,
                headerBuilder: (width) => SizedBox(
                  key: projectKey,
                  width: width,
                  height: 48,
                  child: const Text('Untitled Project #164'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(tester.getSize(find.byKey(projectKey)), const Size(188, 48));
      expect(tester.getTopLeft(find.byKey(projectKey)).dx, 84);
      expect(tester.getBottomRight(find.byKey(projectKey)).dx, 272);
      await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
        channel.name,
        const StandardMethodCodec().encodeMethodCall(
          const MethodCall('fullscreenChanged', true),
        ),
        (_) {},
      );
      await tester.pump();
      expect(tester.getSize(find.byKey(projectKey)), const Size(260, 48));
      expect(tester.getTopLeft(find.byKey(projectKey)).dx, 12);
      expect(tester.getBottomRight(find.byKey(projectKey)).dx, 272);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('compact desktop Back keeps a 44px hit area around 36px glass', (
    tester,
  ) async {
    var taps = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: EditorBackButton(
              label: 'Back',
              onTap: () => taps++,
              visualSize: 36,
              hitSize: 44,
            ),
          ),
        ),
      ),
    );
    expect(tester.getSize(find.byType(EditorBackButton)), const Size(44, 44));
    final glass = tester.widget<GlassButton>(find.byType(GlassButton));
    expect(glass.width, 36);
    expect(glass.height, 36);
    await tester.tapAt(
      tester.getTopLeft(find.byType(EditorBackButton)) + const Offset(1, 22),
    );
    await tester.pumpAndSettle();
    expect(taps, 1);
    await tester.tap(find.byType(GlassButton));
    await tester.pumpAndSettle();
    expect(taps, 2);
  });
  testWidgets('Back is a 48px Standard glass circle with Figma tint and icon', (
    tester,
  ) async {
    var taps = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: EditorBackButton(label: 'Back', onTap: () => taps++),
          ),
        ),
      ),
    );
    final button = tester.widget<GlassButton>(find.byType(GlassButton));
    expect(button.quality, GlassQuality.standard);
    expect(
      button.settings!.glassColor,
      const Color.fromRGBO(244, 244, 244, .20),
    );
    expect(button.shape, isA<LiquidOval>());
    expect(tester.getSize(find.byType(EditorBackButton)), const Size(48, 48));
    expect(tester.getSize(find.byType(SvgPicture)), const Size(10, 18));
    expect(
      tester.getCenter(find.byType(SvgPicture)).dx,
      closeTo(tester.getCenter(find.byType(GlassButton)).dx - 1, .001),
    );
    expect(
      tester.getCenter(find.byType(SvgPicture)).dy,
      closeTo(tester.getCenter(find.byType(GlassButton)).dy, .001),
    );
    expect(controlWithLabel('Back'), findsOneWidget);
    await tester.tap(find.byType(GlassButton));
    await tester.pumpAndSettle();
    expect(taps, 1);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(taps, 2);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Back disables stretch and scaling with reduced motion', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(disableAnimations: true),
          child: Scaffold(
            body: EditorBackButton(label: 'Back', onTap: () {}),
          ),
        ),
      ),
    );
    final button = tester.widget<GlassButton>(find.byType(GlassButton));
    expect(button.interactionScale, 1);
    expect(button.stretch, 0);
  });

  testWidgets('native slot updates positioning and restores on exit', (
    tester,
  ) async {
    const channel = MethodChannel('mixroom/editor_window_controls');
    final calls = <MethodCall>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      call,
    ) async {
      calls.add(call);
      return null;
    });
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        null,
      ),
    );
    Widget host(double center) => MaterialApp(
      home: Center(child: EditorMacWindowControls(centerFromTop: center)),
    );
    await tester.pumpWidget(host(39));
    expect(
      tester.getSize(find.byType(EditorMacWindowControls)),
      const Size(72, 48),
    );
    expect(calls.last.arguments['centerFromTop'], 39);
    await tester.pumpWidget(host(34));
    expect(calls.last.arguments['centerFromTop'], 34);
    await tester.pumpWidget(const SizedBox());
    expect(calls.last.arguments['centerFromTop'], isNull);
    expect(calls.every((call) => call.method == 'position'), isTrue);
  });

  testWidgets('fullscreen removes the slot and exit restores it before Back', (
    tester,
  ) async {
    const channel = MethodChannel('mixroom/editor_window_controls');
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      channel,
      (_) async => false,
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        null,
      ),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Align(
          alignment: Alignment.topLeft,
          child: Row(
            children: [
              const EditorMacWindowControls(centerFromTop: 36),
              EditorBackButton(label: 'Back', onTap: () {}),
            ],
          ),
        ),
      ),
    );
    await tester.pump();
    expect(tester.getTopLeft(find.byType(EditorBackButton)).dx, 72);

    Future<void> fullscreenChanged(bool fullscreen) async {
      await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
        channel.name,
        const StandardMethodCodec().encodeMethodCall(
          MethodCall('fullscreenChanged', fullscreen),
        ),
        (_) {},
      );
      await tester.pump();
    }

    await fullscreenChanged(true);
    expect(
      tester.getSize(find.byType(EditorMacWindowControls)),
      const Size(0, 48),
    );
    expect(tester.getTopLeft(find.byType(EditorBackButton)).dx, 0);
    await fullscreenChanged(false);
    expect(tester.getTopLeft(find.byType(EditorBackButton)).dx, 72);
    await tester.pumpWidget(const SizedBox());
    await fullscreenChanged(true);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'opening the editor in fullscreen does not reserve chrome space',
    (tester) async {
      const channel = MethodChannel('mixroom/editor_window_controls');
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        (_) async => true,
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          channel,
          null,
        ),
      );
      await tester.pumpWidget(
        const MaterialApp(
          home: Center(child: EditorMacWindowControls(centerFromTop: 36)),
        ),
      );
      await tester.pump();
      expect(
        tester.getSize(find.byType(EditorMacWindowControls)),
        const Size(0, 48),
      );
      await tester.pumpWidget(const SizedBox());
    },
  );
}
