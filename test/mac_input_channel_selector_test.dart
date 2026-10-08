import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mixroom/helpers/mac_input_channel_policy.dart';
import 'package:mixroom/widgets/mac_input_channel_selector.dart';
import 'package:mixroom/widgets/editor_popup_ui.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

Widget ui({
  int capacity = 2,
  MacInputChannelOption selection = const MacInputChannelOption(0, 1),
  bool enabled = true,
  String? status,
  ValueChanged<MacInputChannelOption>? onChanged,
}) => MaterialApp(
  home: Scaffold(
    body: MacInputChannelSelector(
      capacity: capacity,
      names: const [],
      selection: selection,
      enabled: enabled,
      status: status,
      decoration: const InputDecoration(labelText: 'Input Channel'),
      onChanged: onChanged ?? (_) {},
    ),
  ),
);
void main() {
  testWidgets(
    'cached channels stay in place while refresh disables selection',
    (tester) async {
      var callbacks = 0;
      for (final capacity in [1, 2]) {
        await tester.pumpWidget(
          ui(capacity: capacity, onChanged: (_) => callbacks++),
        );
        final original = tester.getRect(find.byType(MacInputChannelSelector));
        final displayedLabel = capacity == 1 ? 'Input 1 (Mono)' : 'Input 1';
        for (final refreshing in [true, false]) {
          await tester.pumpWidget(
            ui(
              capacity: capacity,
              enabled: !refreshing,
              onChanged: (_) => callbacks++,
            ),
          );
          expect(find.text(displayedLabel), findsWidgets);
          expect(find.text('Loading input channels…'), findsNothing);
          expect(
            tester.getRect(find.byType(MacInputChannelSelector)),
            original,
          );
          if (refreshing && capacity > 1) {
            await tester.tap(
              find.byType(EditorPopupDropdown<MacInputChannelOption>),
            );
            await tester.pumpAndSettle();
            expect(
              find.byType(PopupMenuItem<MacInputChannelOption>),
              findsNothing,
            );
            expect(callbacks, 0);
          }
        }
      }
    },
  );

  testWidgets('mono remains visible without a useless dropdown', (
    tester,
  ) async {
    await tester.pumpWidget(ui(capacity: 1));
    expect(find.text('Input 1 (Mono)'), findsOneWidget);
    expect(
      find.byType(EditorPopupDropdown<MacInputChannelOption>),
      findsNothing,
    );
  });
  testWidgets(
    'saved unavailable stereo requires explicit replacement even on mono',
    (tester) async {
      MacInputChannelOption? chosen;
      await tester.pumpWidget(
        ui(
          capacity: 1,
          selection: const MacInputChannelOption(4, 2),
          onChanged: (o) => chosen = o,
        ),
      );
      expect(find.text('Inputs 5–6 — Unavailable'), findsWidgets);
      expect(chosen, isNull);
      await tester.tap(find.byType(EditorPopupDropdown<MacInputChannelOption>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Input 1').last);
      await tester.pumpAndSettle();
      expect(chosen, const MacInputChannelOption(0, 1));
    },
  );
  testWidgets(
    'track changes display the new saved selection and capture disables edits',
    (tester) async {
      await tester.pumpWidget(
        ui(capacity: 4, selection: const MacInputChannelOption(0, 2)),
      );
      await tester.pumpWidget(
        ui(
          capacity: 4,
          selection: const MacInputChannelOption(2, 2),
          enabled: false,
        ),
      );
      final field = tester.widget<EditorPopupDropdown<MacInputChannelOption>>(
        find.byType(EditorPopupDropdown<MacInputChannelOption>),
      );
      expect(field.initialValue, const MacInputChannelOption(2, 2));
      expect(
        tester.widget<GlassButton>(find.byType(GlassButton)).enabled,
        false,
      );
    },
  );
  testWidgets('loading missing and failed metadata offer no invented inputs', (
    tester,
  ) async {
    for (final status in [
      'Loading input channels…',
      'No input device available',
      'Input channel information unavailable',
    ]) {
      await tester.pumpWidget(ui(status: status));
      expect(find.text(status), findsOneWidget);
      expect(
        find.byType(EditorPopupDropdown<MacInputChannelOption>),
        findsNothing,
      );
    }
  });
}
