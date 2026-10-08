import 'package:flutter/material.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:mixroom/widgets/editor_popup_ui.dart';
import 'package:mixroom/widgets/app_shell_figma.dart';
import 'package:mixroom/widgets/popup_glass_material.dart';

Widget harness(Widget child, {bool reducedMotion = false, double scale = 1}) =>
    MaterialApp(
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
          disableAnimations: reducedMotion,
          textScaler: TextScaler.linear(scale),
        ),
        child: child!,
      ),
      home: Scaffold(body: child),
    );

void main() {
  testWidgets('blocking glass dialog does not gain Escape dismissal', (
    tester,
  ) async {
    await tester.pumpWidget(
      harness(
        Builder(
          builder: (context) => TextButton(
            onPressed: () => showEditorGlassDialog<void>(
              context: context,
              barrierDismissible: false,
              builder: (context) => Dialog(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const TextField(autofocus: true),
                    TextButton(
                      onPressed: () => Navigator.pop(context),
                      child: const Text('Close'),
                    ),
                  ],
                ),
              ),
            ),
            child: const Text('Open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsOneWidget);
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsNothing);
  });

  testWidgets(
    'glass dialog dismisses with Escape while search has focus',
    (tester) async {
      var completed = false;
      await tester.pumpWidget(
        harness(
          Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                await showEditorGlassDialog<void>(
                  context: context,
                  builder: (_) =>
                      const Dialog(child: TextField(autofocus: true)),
                );
                completed = true;
              },
              child: const Text('Open search dialog'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open search dialog'));
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byType(TextField), findsNothing);
      expect(completed, isTrue);
      expect(tester.takeException(), isNull);
    },
    variant: TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.macOS,
    }),
  );

  testWidgets(
    'all meter choices fit narrow popovers without shrinking targets',
    (tester) async {
      var callbacks = 0;
      for (final width in [200.0, 260.0, 264.0, 300.0]) {
        for (final scale in [1.0, 2.0]) {
          await tester.pumpWidget(
            harness(
              Center(
                child: SizedBox(
                  width: width,
                  child: EditorTimeSignatureChoices(
                    children: [
                      for (final label in [
                        '2/4',
                        '3/4',
                        '4/4',
                        '5/4',
                        '6/8',
                        '7/8',
                      ])
                        EditorTimeSignatureChoice(
                          label: label,
                          semanticLabel: 'Time Signature $label',
                          selected: label == '4/4',
                          onPressed: () => callbacks++,
                        ),
                    ],
                  ),
                ),
              ),
              scale: scale,
              reducedMotion: true,
            ),
          );
          await tester.pumpAndSettle();
          final bounds = tester.getRect(
            find.byType(EditorTimeSignatureChoices),
          );
          for (final label in ['2/4', '3/4', '4/4', '5/4', '6/8', '7/8']) {
            final target = find.widgetWithText(
              EditorTimeSignatureChoice,
              label,
            );
            final rect = tester.getRect(target);
            expect(rect.size, const Size(48, 44));
            expect(rect.left, greaterThanOrEqualTo(bounds.left));
            expect(rect.right, lessThanOrEqualTo(bounds.right));
            expect(rect.bottom, lessThanOrEqualTo(bounds.bottom));
          }
          expect(bounds.height, width < 288 ? 94 : 44);
          final before = callbacks;
          await tester.tap(find.text('6/8'));
          await tester.pumpAndSettle();
          expect(callbacks, before + 1);
          expect(tester.takeException(), isNull);
        }
      }
    },
  );

  testWidgets(
    'Settings scrolls inside one edge scrollbar without covering content',
    (tester) async {
      await tester.pumpWidget(
        harness(
          Center(
            child: SizedBox(
              width: 340,
              height: 200,
              child: EditorPopupSurface(
                child: EditorPopupScrollView(
                  child: Column(
                    children: [
                      for (var i = 0; i < 12; i++)
                        SizedBox(
                          height: 48,
                          width: double.infinity,
                          child: TextField(
                            decoration: InputDecoration(
                              labelText: 'Setting $i',
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(Scrollbar), findsOneWidget);
      final bar = tester.widget<Scrollbar>(find.byType(Scrollbar));
      expect(bar.thickness, 4);
      expect(bar.thumbVisibility, isTrue);
      final config = ScrollbarTheme.of(tester.element(find.byType(Scrollbar)));
      expect(config.crossAxisMargin, 4);
      expect(config.mainAxisMargin, 14);
      final viewport = tester.getRect(find.byType(EditorPopupScrollView));
      final field = tester.getRect(find.byType(TextField).first);
      expect(viewport.right - field.right, 14);
      expect(viewport.left - field.left, -14);
      expect(14, greaterThan(config.crossAxisMargin! + bar.thickness!));
      final position = tester
          .state<ScrollableState>(find.byType(Scrollable).first)
          .position;
      await tester.drag(
        find.byType(SingleChildScrollView),
        const Offset(0, -220),
      );
      await tester.pumpAndSettle();
      expect(position.pixels, greaterThan(0));
      await Scrollable.ensureVisible(
        tester.element(find.byType(TextField).last),
      );
      await tester.pumpAndSettle();
      expect(
        tester.getRect(find.byType(TextField).last).bottom,
        lessThanOrEqualTo(viewport.bottom),
      );
      await tester.pumpWidget(const SizedBox.shrink());
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'meter choices center labels and use consistent white-fill blue-text selection',
    (tester) async {
      var selected = '4/4';
      var callbacks = 0;
      for (final scale in [1.0, 2.0]) {
        await tester.pumpWidget(
          harness(
            StatefulBuilder(
              builder: (context, setState) => Row(
                children: [
                  for (final label in ['2/4', '3/4', '4/4', '5/4', '6/8'])
                    EditorTimeSignatureChoice(
                      label: label,
                      semanticLabel: 'Time Signature $label',
                      selected: selected == label,
                      onPressed: () {
                        callbacks++;
                        setState(() => selected = label);
                      },
                    ),
                ],
              ),
            ),
            reducedMotion: true,
            scale: scale,
          ),
        );
        for (final choice in tester.widgetList<EditorTimeSignatureChoice>(
          find.byType(EditorTimeSignatureChoice),
        )) {
          final target = find.widgetWithText(
            EditorTimeSignatureChoice,
            choice.label,
          );
          final rect = tester.getRect(target);
          expect(rect.size, const Size(48, 44));
          expect(
            (tester.getCenter(find.text(choice.label)) - rect.center).distance,
            closeTo(0, .001),
          );
          final button = tester.widget<GlassButton>(
            find.descendant(of: target, matching: find.byType(GlassButton)),
          );
          expect(button.quality, GlassQuality.standard);
          expect(button.stretch, 0);
          expect(button.interactionScale, 1);
          expect(
            button.settings!.glassColor,
            choice.selected
                ? EditorTimeSignatureChoice.selectedTint
                : kMixroomFeedbackNeutralTint,
          );
          if (choice.selected) {
            expect(
              button.settings!.glassColor,
              const Color.fromRGBO(244, 244, 244, .80),
            );
            expect(
              tester.widget<Text>(find.text(choice.label)).style!.color,
              const Color(0xFF195EA0),
            );
          }
        }
        final before = callbacks;
        await tester.tap(find.text('6/8'));
        await tester.pumpAndSettle();
        expect(selected, '6/8');
        expect(callbacks, before + 1);
        expect(tester.takeException(), isNull);
      }
      // The same library target remains keyboard-activatable.
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      final before = callbacks;
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(callbacks, before + 1);
    },
  );

  testWidgets(
    'channel selector follows regenerated channel options without callbacks',
    (tester) async {
      Widget host() {
        final mono = _ChannelOption('Mono 1');
        final stereo = _ChannelOption('Stereo 1+2');
        return harness(
          SizedBox(
            width: 320,
            child: EditorPopupDropdown<_ChannelOption>(
              key: const ValueKey('same-channel-route'),
              initialValue: stereo,
              items: [
                DropdownMenuItem(value: mono, child: Text(mono.label)),
                DropdownMenuItem(value: stereo, child: Text(stereo.label)),
              ],
              onChanged: (_) =>
                  fail('A rebuild must not emit a selection callback'),
            ),
          ),
        );
      }

      await tester.pumpWidget(host());
      expect(find.text('Stereo 1+2'), findsOneWidget);
      await tester.pumpWidget(host());
      await tester.pumpAndSettle();
      expect(find.text('Stereo 1+2'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
  for (final reducedMotion in [false, true]) {
    for (final selection in [null, 'Piano']) {
      testWidgets(
        'dialog resources survive closing: result=$selection reducedMotion=$reducedMotion',
        (tester) async {
          var disposed = false;
          String? result;
          await tester.pumpWidget(
            harness(
              Builder(
                builder: (context) => TextButton(
                  onPressed: () async {
                    final search = TextEditingController();
                    final focus = FocusNode();
                    final picker = FixedExtentScrollController();
                    try {
                      result = await showEditorGlassDialog<String>(
                        context: context,
                        builder: (context) => Dialog(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              TextField(
                                controller: search,
                                focusNode: focus,
                                autofocus: true,
                              ),
                              SizedBox(
                                height: 100,
                                child: CupertinoPicker(
                                  scrollController: picker,
                                  itemExtent: 32,
                                  onSelectedItemChanged: (_) {},
                                  children: const [
                                    Text('No key'),
                                    Text('C major'),
                                  ],
                                ),
                              ),
                              TextButton(
                                onPressed: () =>
                                    Navigator.pop(context, selection),
                                child: const Text('Close picker'),
                              ),
                            ],
                          ),
                        ),
                      );
                    } finally {
                      search.dispose();
                      focus.dispose();
                      picker.dispose();
                      disposed = true;
                    }
                  },
                  child: const Text('Open picker'),
                ),
              ),
              reducedMotion: reducedMotion,
            ),
          );
          await tester.tap(find.text('Open picker'));
          await tester.pumpAndSettle();
          await tester.enterText(find.byType(TextField), 'Piano');
          await tester.tap(find.text('Close picker'));
          await tester.pump(const Duration(milliseconds: 20));
          if (!reducedMotion) expect(disposed, isFalse);
          expect(tester.takeException(), isNull);
          await tester.pumpAndSettle();
          expect(disposed, isTrue);
          expect(result, selection);
          expect(find.byType(CupertinoPicker), findsNothing);
          expect(tester.takeException(), isNull);
        },
      );
    }
  }

  testWidgets('numeric dialog validates, clamps and cancels without commits', (
    tester,
  ) async {
    final results = <double?>[];
    await tester.pumpWidget(
      harness(
        Builder(
          builder: (context) => TextButton(
            onPressed: () async => results.add(
              await showEditorGlassDialog<double>(
                context: context,
                builder: (_) => const EditorNumericInputDialog(
                  title: 'Set gain',
                  initialValue: 0,
                  min: -60,
                  max: 6,
                  suffix: 'dB',
                ),
              ),
            ),
            child: const Text('Open numeric'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open numeric'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'NaN');
    await tester.tap(find.text('Apply'));
    await tester.pumpAndSettle();
    expect(results, isEmpty);
    expect(find.text('Enter a valid number.'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(results, [null]);
    await tester.tap(find.text('Open numeric'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '99');
    await tester.tap(find.text('Apply'));
    await tester.pumpAndSettle();
    expect(results, [null, 6]);
    await tester.tap(find.text('Open numeric'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '-6,5');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(results, [null, 6, -6.5]);
    expect(tester.takeException(), isNull);
  });
  testWidgets('popup and menu use one platform-appropriate glass surface', (
    tester,
  ) async {
    for (final menu in [false, true]) {
      await tester.pumpWidget(
        harness(
          EditorPopupSurface(
            menu: menu,
            child: const SizedBox(width: 200, height: 100),
          ),
        ),
      );
      final glass = tester.widget<GlassContainer>(find.byType(GlassContainer));
      expect(glass.quality, PopupGlassMaterial.quality);
      expect(
        glass.settings!.glassColor,
        menu ? EditorPopupStyle.menuTint : EditorPopupStyle.panelTint,
      );
      expect(glass.settings!.backerColor, EditorPopupStyle.backer);
      expect(
        glass.settings!.blur,
        const LiquidGlassSettings().blur,
      );
      expect(glass.settings!.thickness, const LiquidGlassSettings().thickness);
      expect(glass.shape, const LiquidRoundedRectangle(borderRadius: 24));
      expect(find.byType(GlassContainer), findsOneWidget);
    }
  });

  testWidgets(
    'native anchored menu keeps callbacks, dismissal and disabled entries',
    (tester) async {
      String? result;
      var callbackCount = 0;
      await tester.pumpWidget(
        harness(
          Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                result = await showEditorGlassMenu<String>(
                  context: context,
                  position: const RelativeRect.fromLTRB(100, 100, 500, 400),
                  constraints: const BoxConstraints.tightFor(width: 180),
                  items: [
                    const PopupMenuItem(
                      value: 'disabled',
                      enabled: false,
                      height: 44,
                      child: Text('Disabled'),
                    ),
                    PopupMenuItem(
                      value: 'select',
                      height: 44,
                      onTap: () => callbackCount++,
                      child: const Text('Select'),
                    ),
                  ],
                );
              },
              child: const Text('Open'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      expect(
        tester.getRect(find.text('Select')).left,
        greaterThanOrEqualTo(100),
      );
      expect(
        tester.widget<GlassContainer>(find.byType(GlassContainer)).quality,
        PopupGlassMaterial.quality,
      );
      await tester.tap(find.text('Disabled'));
      await tester.pumpAndSettle();
      expect(result, isNull);
      expect(find.text('Select'), findsOneWidget);
      await tester.tap(find.text('Select'));
      await tester.pumpAndSettle();
      expect(result, 'select');
      expect(callbackCount, 1);
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.text('Select'), findsNothing);
      expect(result, isNull);
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(result, 'select');
      expect(callbackCount, 2);
    },
  );

  testWidgets(
    'glass dialog preserves keyboard action and disabled state at 200% text',
    (tester) async {
      var count = 0;
      final focus = FocusNode();
      await tester.pumpWidget(
        harness(
          Builder(
            builder: (context) => TextButton(
              onPressed: () => showEditorGlassDialog<void>(
                context: context,
                builder: (context) => EditorGlassAlertDialog(
                  title: const Text('Set a value'),
                  content: const Text(
                    'Available range remains unchanged. A longer explanation wraps clearly.',
                  ),
                  actions: [
                    const FilledButton(
                      onPressed: null,
                      child: Text('Disabled'),
                    ),
                    FilledButton(
                      focusNode: focus,
                      onPressed: () {
                        count++;
                        Navigator.pop(context);
                      },
                      child: const Text('Done'),
                    ),
                  ],
                ),
              ),
              child: const Text('Open'),
            ),
          ),
          scale: 2,
        ),
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      final buttons = tester
          .widgetList<GlassButton>(find.byType(GlassButton))
          .toList();
      expect(buttons.map((button) => button.enabled), [false, true]);
      focus.requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(count, 1);
      expect(find.text('Done'), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      focus.dispose();
    },
  );

  testWidgets('popup materializes once and reduced motion removes movement', (
    tester,
  ) async {
    for (final reduced in [false, true]) {
      await tester.pumpWidget(
        harness(
          EditorPopupReveal(
            key: ValueKey(reduced),
            child: const EditorPopupSurface(child: Text('Popup')),
          ),
          reducedMotion: reduced,
        ),
      );
      expect(
        find.byType(GlassMaterializeTransition),
        reduced ? findsNothing : findsOneWidget,
      );
      expect(find.byType(AnimatedSlide), findsNothing);
      await tester.pumpAndSettle();
      expect(find.text('Popup'), findsOneWidget);
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets(
    'compact anchored reveal avoids scale and blur and finishes in 160ms',
    (tester) async {
      var builds = 0;
      var taps = 0;
      await tester.pumpWidget(
        harness(
          Center(
            child: EditorPopupReveal(
              compactMotion: true,
              child: Builder(
                builder: (context) {
                  builds++;
                  return EditorPopupSurface(
                    child: EditorPopupButton(
                      onPressed: () => taps++,
                      child: const Text('Tempo action'),
                    ),
                  );
                },
              ),
            ),
          ),
        ),
      );
      var transition = tester.widget<GlassMaterializeTransition>(
        find.byType(GlassMaterializeTransition),
      );
      expect(transition.scaleFrom, 1);
      expect(transition.contentSigma, 0);
      expect(transition.animation.value, 0);
      expect(transition.child, isA<RepaintBoundary>());
      await tester.pump(const Duration(milliseconds: 80));
      expect(transition.animation.value, closeTo(.5, .01));
      await tester.tap(find.text('Tempo action'));
      expect(taps, 1);
      await tester.pump(const Duration(milliseconds: 80));
      transition = tester.widget<GlassMaterializeTransition>(
        find.byType(GlassMaterializeTransition),
      );
      expect(transition.animation.value, 1);
      expect(builds, 1);
      expect(find.byType(AnimatedScale), findsNothing);
      expect(find.byType(AnimatedSlide), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'panel refresh does not restart reveal and Close works mid-animation',
    (tester) async {
      late StateSetter refreshPanel;
      var open = true;
      var revision = 0;
      var staticBuilds = 0;
      var closeCalls = 0;
      await tester.pumpWidget(
        harness(
          StatefulBuilder(
            builder: (context, refreshEditor) => open
                ? EditorPopupReveal(
                    compactMotion: true,
                    child: Builder(
                      builder: (context) {
                        staticBuilds++;
                        return EditorPopupSurface(
                          child: StatefulBuilder(
                            builder: (context, setPanelState) {
                              refreshPanel = setPanelState;
                              return Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text('Device revision $revision'),
                                  EditorPopupButton(
                                    onPressed: () {
                                      closeCalls++;
                                      refreshEditor(() => open = false);
                                    },
                                    child: const Text('Close settings'),
                                  ),
                                ],
                              );
                            },
                          ),
                        );
                      },
                    ),
                  )
                : const Text('Editor'),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 80));
      final animation = tester
          .widget<GlassMaterializeTransition>(
            find.byType(GlassMaterializeTransition),
          )
          .animation;
      refreshPanel(() => revision++);
      await tester.pump();
      expect(animation.value, closeTo(.5, .01));
      expect(staticBuilds, 1);
      expect(find.text('Device revision 1'), findsOneWidget);
      await tester.tap(find.text('Close settings'));
      await tester.pump();
      expect(closeCalls, 1);
      expect(find.byType(EditorPopupReveal), findsNothing);
      expect(find.text('Editor'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('compact reveal respects reduced motion and restarts on reopen', (
    tester,
  ) async {
    await tester.pumpWidget(
      harness(
        const EditorPopupReveal(compactMotion: true, child: Text('Settings')),
        reducedMotion: true,
      ),
    );
    expect(find.byType(GlassMaterializeTransition), findsNothing);
    expect(find.text('Settings'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpWidget(
      harness(
        const EditorPopupReveal(compactMotion: true, child: Text('Settings')),
      ),
    );
    final transition = tester.widget<GlassMaterializeTransition>(
      find.byType(GlassMaterializeTransition),
    );
    expect(transition.animation.value, 0);
    await tester.pumpAndSettle();
    expect(transition.animation.value, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'selected and primary actions preserve focus, hit size and reduced motion',
    (tester) async {
      var count = 0;
      await tester.pumpWidget(
        harness(
          Row(
            children: [
              EditorPopupButton(
                onPressed: () => count++,
                selected: true,
                child: const Text('4/4'),
              ),
              EditorPopupButton(
                onPressed: () {},
                primary: true,
                child: const Text('Apply'),
              ),
            ],
          ),
          reducedMotion: true,
        ),
      );
      final buttons = tester
          .widgetList<GlassButton>(find.byType(GlassButton))
          .toList();
      expect(buttons.first.settings!.glassColor, EditorPopupStyle.selected);
      expect(buttons.last.settings!.glassColor, kMixroomFeedbackPrimaryTint);
      for (final button in buttons) {
        expect(button.quality, GlassQuality.standard);
        expect(button.stretch, 0);
        expect(button.interactionScale, 1);
      }
      expect(
        tester.getSize(find.byType(EditorPopupButton).first).height,
        greaterThanOrEqualTo(44),
      );
      await tester.tap(find.text('4/4'));
      await tester.pumpAndSettle();
      expect(count, 1);
    },
  );

  testWidgets(
    'device selector retains choices, selected builder, disabled items and refresh keys',
    (tester) async {
      String? selected;
      var callbackCount = 0;
      Widget dropdown(
        int revision, {
        bool enabled = true,
        String initialValue = 'a',
      }) => harness(
        Padding(
          padding: const EdgeInsets.all(20),
          child: EditorPopupDropdown<String>(
            key: ValueKey(revision),
            initialValue: initialValue,
            decoration: const InputDecoration(labelText: 'Input Device'),
            selectedItemBuilder: (_) => const [
              Text('Current A'),
              Text('Current B'),
              Text('Current C'),
            ],
            items: const [
              DropdownMenuItem(value: 'a', child: Text('Device A')),
              DropdownMenuItem(
                value: 'b',
                enabled: false,
                child: Text('Device B'),
              ),
              DropdownMenuItem(value: 'c', child: Text('Device C')),
            ],
            onChanged: enabled
                ? (value) {
                    selected = value;
                    callbackCount++;
                  }
                : null,
          ),
        ),
      );
      await tester.pumpWidget(dropdown(0));
      await tester.pumpAndSettle();
      expect(find.text('Current A'), findsOneWidget);
      await tester.tap(find.text('Current A'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Device B'));
      await tester.pumpAndSettle();
      expect(callbackCount, 0);
      expect(find.text('Device C'), findsOneWidget);
      await tester.tap(find.text('Device C'));
      await tester.pumpAndSettle();
      expect(selected, 'c');
      expect(callbackCount, 1);
      expect(find.text('Current C'), findsOneWidget);
      await tester.pumpWidget(dropdown(0, initialValue: 'b'));
      await tester.pumpAndSettle();
      expect(find.text('Current B'), findsOneWidget);
      expect(callbackCount, 1);
      await tester.pumpWidget(dropdown(1));
      await tester.pumpAndSettle();
      final cachedFieldRect = tester.getRect(
        find.byType(EditorPopupDropdown<String>),
      );
      await tester.pumpWidget(dropdown(1, enabled: false));
      await tester.pumpAndSettle();
      expect(find.text('Current A'), findsOneWidget);
      expect(
        tester.getRect(find.byType(EditorPopupDropdown<String>)),
        cachedFieldRect,
      );
      await tester.tap(find.text('Current A'));
      await tester.pumpAndSettle();
      expect(find.text('Device C'), findsNothing);
      expect(callbackCount, 1);
      await tester.pumpWidget(dropdown(1));
      await tester.pumpAndSettle();
      expect(find.text('Current A'), findsOneWidget);
      expect(
        tester.getRect(find.byType(EditorPopupDropdown<String>)),
        cachedFieldRect,
      );
      expect(tester.takeException(), isNull);
    },
  );
}

class _ChannelOption {
  _ChannelOption(this.label);
  final String label;
}
