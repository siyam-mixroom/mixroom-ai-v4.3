import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:mixroom/widgets/editor_piano_ui.dart';
import 'package:mixroom/widgets/editor_popup_ui.dart';

Widget harness(Widget child, {bool reducedMotion = false, double scale = 1}) =>
    MaterialApp(
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
          disableAnimations: reducedMotion,
          highContrast: true,
          textScaler: TextScaler.linear(scale),
        ),
        child: child!,
      ),
      home: Scaffold(body: Center(child: child)),
    );

void main() {
  test(
    'sequencer separates note state, beat accents and playback without glows',
    () {
      BoxDecoration pad({
        bool on = false,
        bool beat = false,
        bool bar = false,
        bool playing = false,
        bool selected = true,
      }) => PianoRollSequencerStyle.step(
        on: on,
        selectedLane: selected,
        strongBeat: beat,
        barStart: bar,
        playing: playing,
      );
      expect(pad(on: true).color, EditorPopupStyle.selected);
      expect(pad(on: true, beat: true).color, pad(on: true).color);
      expect(pad(on: true, selected: false).color!.a, closeTo(.60, .005));
      expect(pad().color!.a, lessThan(pad(beat: true).color!.a));
      expect(pad(beat: true).color!.a, lessThan(pad(bar: true).color!.a));
      for (final on in [false, true]) {
        final decoration = pad(on: on, playing: true);
        expect(
          (decoration.border! as Border).top.color,
          PianoRollSequencerStyle.playback,
        );
        expect((decoration.border! as Border).top.width, 2);
        expect(decoration.boxShadow, isNull);
        expect(decoration.gradient, isNull);
        expect(decoration.borderRadius, BorderRadius.circular(7));
      }
      expect(
        PianoRollSequencerStyle.activeDot,
        EditorPopupStyle.selectedForeground,
      );
      final lane = PianoRollSequencerStyle.lane(selected: true);
      expect(lane.color, EditorPopupStyle.selected);
      expect(lane.border!.dimensions, const EdgeInsets.all(1));
      expect((lane.border! as Border).top.color, Colors.transparent);
    },
  );
  test('instrument groups retain original insets without visible rims', () {
    final decoration = PianoRollInstrumentStyle.group(radius: 18);
    expect(decoration.borderRadius, BorderRadius.circular(18));
    expect(decoration.border!.dimensions, const EdgeInsets.all(1));
    expect((decoration.border! as Border).top.color, Colors.transparent);
    expect(decoration.gradient, isNull);
    expect(decoration.boxShadow, isNull);
  });
  testWidgets('preserves compact sizes without adding optical layers or rims', (
    tester,
  ) async {
    for (final size in [22.0, 28.0, 30.0]) {
      await tester.pumpWidget(
        harness(
          PianoRollControl(
            label: 'Zoom',
            width: size,
            height: size,
            onTap: () {},
            child: const Icon(Icons.zoom_in, size: 17),
          ),
        ),
      );
      expect(tester.getSize(find.byType(PianoRollControl)), Size(size, size));
      final button = tester.widget<GlassButton>(find.byType(GlassButton));
      expect(button.quality, GlassQuality.standard);
      expect(button.style, GlassButtonStyle.transparent);
      expect(find.byType(GlassContainer), findsNothing);
      final fill = tester.widget<AnimatedContainer>(
        find.byType(AnimatedContainer),
      );
      expect((fill.decoration! as BoxDecoration).border, isNull);
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('selection, pointer, keyboard and disabled callbacks', (
    tester,
  ) async {
    var calls = 0;
    final semantics = tester.ensureSemantics();
    await tester.pumpWidget(
      harness(
        PianoRollControl(
          label: 'Follow playhead',
          width: 28,
          selected: true,
          onTap: () => calls++,
          child: const Icon(Icons.lock, size: 17),
        ),
      ),
    );
    expect(
      IconTheme.of(tester.element(find.byIcon(Icons.lock))).color,
      EditorPopupStyle.selectedForeground,
    );
    final fill = tester.widget<AnimatedContainer>(
      find.byType(AnimatedContainer),
    );
    expect(
      (fill.decoration! as BoxDecoration).color,
      EditorPopupStyle.selected,
    );
    expect(
      tester.getSemantics(find.byType(GlassButton)),
      matchesSemantics(
        label: 'Follow playhead',
        isButton: true,
        hasEnabledState: true,
        isEnabled: true,
        isFocusable: true,
        isSelected: true,
        hasSelectedState: true,
        hasTapAction: true,
      ),
    );
    await tester.tap(find.byType(GlassButton));
    await tester.pumpAndSettle();
    expect(calls, 1);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(calls, 2);
    await tester.pumpWidget(
      harness(
        const PianoRollControl(
          label: 'Disabled',
          width: 30,
          height: 30,
          onTap: null,
          child: Icon(Icons.delete),
        ),
      ),
    );
    expect(
      tester.widget<GlassButton>(find.byType(GlassButton)).enabled,
      isFalse,
    );
    // The library already dims disabled controls. A second opacity wrapper
    // would make unavailable actions nearly unreadable on the dark shell.
    expect(find.byType(Opacity), findsOneWidget);
    expect(tester.widget<Opacity>(find.byType(Opacity)).opacity, .5);
    await tester.tap(find.byType(GlassButton));
    await tester.pumpAndSettle();
    expect(calls, 2);
    expect(tester.takeException(), isNull);
    semantics.dispose();
  });

  testWidgets('reduced motion stops press movement and selection animation', (
    tester,
  ) async {
    await tester.pumpWidget(
      harness(
        PianoRollControl(
          label: 'Fill',
          height: 26,
          minWidth: 34,
          padding: const EdgeInsets.symmetric(horizontal: 7),
          onTap: () {},
          child: const Text('1/4', style: TextStyle(fontSize: 10.5)),
        ),
        reducedMotion: true,
        scale: 2,
      ),
    );
    final button = tester.widget<GlassButton>(find.byType(GlassButton));
    expect(button.stretch, 0);
    expect(button.interactionScale, 1);
    expect(
      tester.widget<AnimatedContainer>(find.byType(AnimatedContainer)).duration,
      Duration.zero,
    );
    expect(tester.getSize(find.byType(PianoRollControl)).height, 26);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'multiline menu rows grow at 200 percent text without glass nesting',
    (tester) async {
      await tester.pumpWidget(
        harness(
          SizedBox(
            width: 230,
            child: PianoRollControl(
              label: 'Quantize notes',
              width: double.infinity,
              height: null,
              filled: false,
              onTap: () {},
              padding: const EdgeInsets.symmetric(vertical: 10),
              child: const Text(
                'Quantize notes using the current grid resolution.',
                style: TextStyle(fontSize: 12.4),
              ),
            ),
          ),
          scale: 2,
        ),
      );
      expect(
        tester.getSize(find.byType(PianoRollControl)).height,
        greaterThan(44),
      );
      expect(find.byType(GlassContainer), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
}
