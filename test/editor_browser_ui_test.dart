import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:mixroom/widgets/popup_glass_material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:mixroom/widgets/editor_browser_ui.dart';
import 'package:mixroom/widgets/editor_popup_ui.dart';
import 'package:mixroom/widgets/sample_browser_panel.dart';

Widget harness(
  Widget child, {
  double scale = 1,
  bool reduced = false,
  TargetPlatform platform = TargetPlatform.android,
}) => MaterialApp(
  theme: ThemeData(platform: platform),
  builder: (context, child) => MediaQuery(
    data: MediaQuery.of(context).copyWith(
      textScaler: TextScaler.linear(scale),
      disableAnimations: reduced,
      highContrast: true,
    ),
    child: child!,
  ),
  home: Scaffold(body: Center(child: child)),
);

void main() {
  for (final platform in [TargetPlatform.iOS, TargetPlatform.android]) {
    testWidgets('browser targets stay aligned and touch sized on $platform', (
      tester,
    ) async {
      var calls = 0;
      await tester.pumpWidget(
        harness(
          Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              EditorBrowserIconButton(
                label: 'Close',
                icon: Icons.close,
                onTap: () => calls++,
                width: 30,
                height: 30,
                iconSize: 16,
              ),
              EditorBrowserChoice(
                label: 'All',
                icon: Icons.music_note,
                selected: true,
                onTap: () => calls++,
                height: 36,
              ),
            ],
          ),
          platform: platform,
        ),
      );
      for (final type in [EditorBrowserIconButton, EditorBrowserChoice]) {
        final target = find.byType(type);
        final button = find.descendant(
          of: target,
          matching: find.byType(GlassButton),
        );
        expect(tester.getSize(target).height, 44);
        expect(tester.getRect(target), tester.getRect(button));
        await tester.tapAt(tester.getRect(button).topLeft + const Offset(3, 3));
        await tester.pumpAndSettle();
      }
      expect(calls, 2);
      expect(tester.widget<Icon>(find.byIcon(Icons.close)).size, 16);
      expect(tester.takeException(), isNull);
    });
  }
  testWidgets('instrument controls retain pre-branch visual dimensions', (
    tester,
  ) async {
    final controller = TextEditingController();
    final focus = FocusNode();
    await tester.pumpWidget(
      harness(
        SizedBox(
          width: 400,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              EditorBrowserIconButton(
                label: 'Close',
                icon: Icons.close,
                onTap: () {},
                width: 30,
                height: 30,
                iconSize: 16,
              ),
              EditorInstrumentSearchField(
                controller: controller,
                focusNode: focus,
                hint: 'Search instruments',
                clearLabel: 'Clear search',
                hasSearch: false,
                onChanged: (_) {},
                onClear: () {},
              ),
              EditorBrowserChoice(
                label: 'Keys',
                icon: Icons.piano,
                selected: true,
                onTap: () {},
                height: 36,
                fontSize: 11.1,
                iconSize: 12.4,
                horizontalPadding: 10,
                gap: 5,
                fontWeight: FontWeight.w700,
                textHeight: 1,
              ),
              EditorInstrumentPickerRow(
                name: 'Upright Piano',
                categoryLabel: 'Keys',
                icon: Icons.piano_outlined,
                isLocked: false,
                onTap: () {},
              ),
            ],
          ),
        ),
        platform: TargetPlatform.macOS,
      ),
    );
    expect(
      tester.getSize(find.byType(EditorBrowserIconButton)),
      const Size(30, 30),
    );
    expect(tester.getSize(find.byType(EditorInstrumentSearchField)).height, 34);
    expect(tester.getSize(find.byType(EditorBrowserChoice)).height, 36);
    expect(tester.getSize(find.byType(EditorInstrumentPickerRow)).height, 48);
    expect(tester.widget<Icon>(find.byIcon(Icons.piano_outlined)).size, 17);
    expect(
      tester.widget<Text>(find.text('Upright Piano')).style!.fontSize,
      13.6,
    );
    final category = find.descendant(
      of: find.byType(EditorInstrumentPickerRow),
      matching: find.text('Keys'),
    );
    expect(tester.widget<Text>(category).style!.fontSize, 11);
    expect(
      tester.widget<TextField>(find.byType(TextField)).style!.fontSize,
      12.5,
    );
    // No always-visible circular backplate was present on the original icons.
    expect(
      find.descendant(
        of: find.byType(EditorBrowserIconButton),
        matching: find.byType(AnimatedContainer),
      ),
      findsNothing,
    );
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    controller.dispose();
    focus.dispose();
  });
  testWidgets(
    'short dialog keeps footer reachable without clipping enlarged rows',
    (tester) async {
      var cancel = 0;
      await tester.pumpWidget(
        harness(
          SizedBox(
            width: 272,
            height: 160,
            child: EditorBrowserDialogViewport(
              child: Column(
                children: [
                  const Text(
                    'Choose Instrument',
                    style: EditorBrowserStyle.title,
                  ),
                  const SizedBox(height: 10),
                  Expanded(
                    child: ListView(
                      children: [
                        EditorInstrumentPickerRow(
                          name: 'Long instrument name',
                          categoryLabel: 'Keys',
                          icon: Icons.piano,
                          isLocked: false,
                          onTap: () {},
                        ),
                      ],
                    ),
                  ),
                  EditorPopupButton(
                    onPressed: () => cancel++,
                    child: const Text('Cancel'),
                  ),
                ],
              ),
            ),
          ),
          scale: 2,
        ),
      );
      await tester.ensureVisible(find.text('Cancel'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(cancel, 1);
      expect(tester.takeException(), isNull);
    },
  );
  for (final scale in [1.0, 2.0]) {
    testWidgets(
      'instrument row wraps at $scale and locked action remains usable',
      (tester) async {
        var calls = 0;
        const name =
            'A very long hosted instrument name that must remain readable';
        await tester.pumpWidget(
          harness(
            SizedBox(
              width: 272,
              child: EditorInstrumentPickerRow(
                name: name,
                categoryLabel: 'Upgrade plan',
                icon: Icons.piano,
                isLocked: true,
                onTap: () => calls++,
              ),
            ),
            scale: scale,
          ),
        );
        expect(tester.takeException(), isNull);
        expect(tester.widget<Text>(find.text(name)).maxLines, isNull);
        expect(find.byIcon(Icons.lock_rounded), findsOneWidget);
        final button = tester.widget<GlassButton>(find.byType(GlassButton));
        expect(button.quality, GlassQuality.standard);
        expect(button.style, GlassButtonStyle.transparent);
        expect(
          tester.getSize(find.byType(EditorInstrumentPickerRow)).height,
          greaterThanOrEqualTo(48),
        );
        await tester.tap(find.text(name));
        await tester.pumpAndSettle();
        expect(calls, 1);
      },
    );
  }

  testWidgets('choices share selection, keyboard and reduced-motion feedback', (
    tester,
  ) async {
    var calls = 0;
    await tester.pumpWidget(
      harness(
        EditorBrowserChoice(
          label: 'Keys',
          icon: Icons.piano,
          selected: true,
          onTap: () => calls++,
        ),
        reduced: true,
      ),
    );
    expect(tester.getSize(find.byType(EditorBrowserChoice)).height, 44);
    expect(
      IconTheme.of(tester.element(find.byIcon(Icons.piano))).color,
      EditorPopupStyle.selectedForeground,
    );
    final button = tester.widget<GlassButton>(find.byType(GlassButton));
    expect(button.interactionScale, 1);
    expect(button.stretch, 0);
    await tester.tap(find.text('Keys'));
    await tester.pump();
    expect(calls, 1);
    Focus.of(tester.element(find.byIcon(Icons.piano))).requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(calls, 2);
  });

  testWidgets('disabled header action does not fire and keeps 44px target', (
    tester,
  ) async {
    await tester.pumpWidget(
      harness(
        const EditorBrowserIconButton(
          label: 'Refresh',
          icon: Icons.refresh,
          onTap: null,
        ),
      ),
    );
    expect(
      tester.getSize(find.byType(EditorBrowserIconButton)),
      const Size(44, 44),
    );
    expect(
      tester.widget<GlassButton>(find.byType(GlassButton)).enabled,
      isFalse,
    );
    await tester.tap(find.byIcon(Icons.refresh));
    expect(tester.takeException(), isNull);
  });

  testWidgets('search editing and clear preserve controller and callbacks', (
    tester,
  ) async {
    final controller = TextEditingController(text: 'piano');
    final focus = FocusNode();
    var changes = 0, clears = 0;
    await tester.pumpWidget(
      harness(
        SizedBox(
          width: 272,
          child: EditorInstrumentSearchField(
            controller: controller,
            focusNode: focus,
            hint: 'Search instruments',
            clearLabel: 'Clear search',
            hasSearch: true,
            onChanged: (_) => changes++,
            onClear: () {
              clears++;
              controller.clear();
            },
          ),
        ),
        scale: 2,
      ),
    );
    await tester.enterText(find.byType(TextField), 'bass');
    expect(changes, 1);
    expect(controller.text, 'bass');
    await tester.tap(find.byIcon(Icons.close_rounded));
    await tester.pump();
    expect(clears, 1);
    expect(controller.text, isEmpty);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    controller.dispose();
    focus.dispose();
  });

  testWidgets('compact browser retains all header and file callbacks at 200%', (
    tester,
  ) async {
    final root = (await tester.runAsync(
      () => Directory.systemTemp.createTemp('browser_ui_'),
    ))!;
    addTearDown(() => tester.runAsync(() => root.delete(recursive: true)));
    final sample = File('${root.path}/kick.wav');
    var add = 0,
        close = 0,
        expand = 0,
        audition = 0,
        insert = 0,
        reads = 0,
        remove = 0;
    await tester.pumpWidget(
      harness(
        SizedBox(
          width: 344,
          height: 540,
          child: SampleBrowserPanel(
            rootFolders: [root.path],
            auditioningPath: null,
            onAuditionTap: (_) async {
              audition++;
            },
            onInsertSample: (_) async {
              insert++;
            },
            onAddFolder: () async {
              add++;
            },
            onRemoveFolder: (path) {
              expect(path, root.path);
              remove++;
            },
            resolveDuration: (_) async => const Duration(seconds: 3),
            onClose: () => close++,
            expanded: false,
            onExpandedChanged: (_) => expand++,
            previewPositionStream: const Stream<Duration>.empty(),
            previewDurationStream: const Stream<Duration?>.empty(),
            previewPlaying: false,
            onPreviewSeek: (_) async {},
            directoryReader: (_) async {
              reads++;
              return [sample];
            },
          ),
        ),
        scale: 2,
        reduced: true,
      ),
    );
    await tester.pump();
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(find.text('kick.wav'), findsOneWidget);
    await tester.tap(find.byIcon(Icons.create_new_folder_outlined));
    await tester.tap(find.byIcon(Icons.fullscreen_outlined));
    await tester.tap(find.byIcon(Icons.refresh));
    await tester.pump();
    await tester.pump();
    expect(add, 1);
    expect(expand, 1);
    expect(reads, 2);
    await tester.tap(find.text('kick.wav'));
    await tester.pump();
    expect(audition, 1);
    await tester.tap(find.byIcon(Icons.add_circle_outline));
    await tester.pump();
    expect(insert, 1);
    final filters = find
        .byWidgetPredicate(
          (widget) =>
              widget is ListView && widget.scrollDirection == Axis.horizontal,
        )
        .last;
    final filterScroll = find.descendant(
      of: filters,
      matching: find.byType(Scrollable),
    );
    await tester.scrollUntilVisible(
      find.text('FX'),
      160,
      scrollable: filterScroll,
    );
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('FX'));
    await tester.pump();
    // The preview persists even while its file is filtered out of the tree.
    expect(find.text('kick.wav'), findsOneWidget);
    expect(find.text('No files found.'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('All'),
      -160,
      scrollable: filterScroll,
    );
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('All'));
    await tester.pump();
    expect(find.text('kick.wav'), findsNWidgets(2));
    // Arrow navigation is still owned by the browser, not by the new styling.
    await tester.tap(find.text('kick.wav').first);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    expect(audition, 3);
    await tester.tap(find.byIcon(Icons.close));
    await tester.pump();
    expect(close, 1);
    expect(tester.takeException(), isNull);
    expect(
      tester.widget<GlassContainer>(find.byType(GlassContainer)).quality,
      PopupGlassMaterial.quality,
    );
    // Optical surfaces are not repeated for every file or category row.
    expect(find.byType(GlassContainer), findsOneWidget);
    // User-folder long-press menu remains available through the library chip.
    await tester.ensureVisible(find.text(root.path.split('/').last));
    await tester.pump(const Duration(milliseconds: 300));
    final hold = await tester.startGesture(
      tester.getCenter(find.text(root.path.split('/').last)),
    );
    await tester.pump(const Duration(milliseconds: 220));
    await hold.up();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Remove "${root.path.split('/').last}"'), findsOneWidget);
    await tester.tap(find.byIcon(Icons.folder_delete_outlined));
    await tester.pump(const Duration(milliseconds: 300));
    expect(remove, 1);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
