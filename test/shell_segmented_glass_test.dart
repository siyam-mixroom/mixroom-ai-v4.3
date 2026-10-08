import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:mixroom/widgets/app_shell_figma.dart';

void main() {
  testWidgets(
    'local-only library keeps its glass geometry without a callback',
    (tester) async {
      var changes = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 280,
                child: MixroomShellSegmentedControl<int>(
                  value: 0,
                  options: const [0],
                  labelBuilder: (_) => 'On Device',
                  onChanged: (_) => changes++,
                  liquidGlass: true,
                ),
              ),
            ),
          ),
        ),
      );
      expect(tester.takeException(), isNull);
      expect(
        tester.getSize(find.byType(MixroomShellSegmentedControl<int>)),
        const Size(280, 48),
      );
      expect(find.byType(GlassSegmentedControl), findsNothing);
      expect(
        tester.widget<GlassContainer>(find.byType(GlassContainer)).quality,
        GlassQuality.standard,
      );
      await tester.tap(find.text('On Device'));
      expect(changes, 0);
    },
  );

  testWidgets('segmented bar has a glass body and native drag indicator', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 480,
              child: MixroomShellSegmentedControl<int>(
                value: 0,
                options: const [0, 1, 2],
                labelBuilder: (value) => ['On Device', 'Cloud', 'Demo'][value],
                onChanged: (_) {},
                liquidGlass: true,
              ),
            ),
          ),
        ),
      ),
    );
    expect(tester.takeException(), isNull);
    expect(
      tester.getSize(find.byType(MixroomShellSegmentedControl<int>)),
      const Size(480, 48),
    );
    final body = tester.widget<GlassContainer>(find.byType(GlassContainer));
    expect(body.quality, GlassQuality.standard);
    final control = tester.widget<GlassSegmentedControl>(
      find.byType(GlassSegmentedControl),
    );
    expect(control.backgroundColor, Colors.transparent);
    expect(control.indicatorPinchStrength, 0.4);
    expect(
      control.indicatorExpansion,
      const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
    );
  });

  testWidgets('single option can wrap at large text without clipping', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(2)),
          child: child!,
        ),
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 120,
              child: MixroomShellSegmentedControl<int>(
                value: 0,
                options: const [0],
                labelBuilder: (_) => '기기 내 프로젝트',
                onChanged: (_) {},
                liquidGlass: true,
              ),
            ),
          ),
        ),
      ),
    );
    final text = tester.getRect(find.text('기기 내 프로젝트'));
    final pill = tester.getRect(find.byType(MixroomShellSegmentedControl<int>));
    expect(pill.contains(text.topLeft), isTrue);
    expect(pill.bottom, greaterThanOrEqualTo(text.bottom));
    expect(tester.takeException(), isNull);
  });
}
