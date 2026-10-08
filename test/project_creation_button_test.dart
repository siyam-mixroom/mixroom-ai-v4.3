import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import 'support/control_finders.dart';

import 'package:mixroom/l10n/l10n.dart';
import 'package:mixroom/widgets/app_shell_figma.dart';

void main() {
  testWidgets('Android dock shares only its five non-overlapping captures', (
    tester,
  ) async {
    await tester.runAsync(LightweightLiquidGlass.preWarm);
    final selected = <MixroomMainTab>[];
    var add = 0;
    await _pumpApp(
      tester,
      MixroomMainBottomDock(
        selectedTab: MixroomMainTab.projects,
        onTabSelected: selected.add,
        onAddTap: () => add++,
      ),
    );
    await tester.pumpAndSettle();
    final captures = <BackdropFilterLayer>[];
    void visit(Layer layer) {
      if (layer is BackdropFilterLayer) captures.add(layer);
      if (layer is ContainerLayer) {
        for (Layer? child = layer.firstChild;
            child != null;
            child = child.nextSibling) {
          visit(child);
        }
      }
    }
    visit(tester.binding.renderViews.first.debugLayer!);
    final grouped = captures.where((layer) => layer.backdropKey != null).toList();
    expect(captures, hasLength(6));
    expect(grouped, hasLength(5));
    expect(grouped.map((layer) => layer.backdropKey).toSet(), hasLength(1));
    expect(find.byType(LiquidGlassLayer), findsNothing);
    final controls = find.byType(MixroomShellRoundButton);
    expect(controls, findsNWidgets(5));
    for (var i = 0; i < 5; i++) {
      expect(tester.getSize(controls.at(i)), Size(i == 2 ? 76 : 48, 48));
      await tester.tap(controls.at(i));
    }
    expect(selected, [
      MixroomMainTab.home,
      MixroomMainTab.platform,
      MixroomMainTab.projects,
      MixroomMainTab.account,
    ]);
    expect(add, 1);
    expect(tester.takeException(), isNull);
  });
  testWidgets('mobile Add Project remains enabled while idle', (tester) async {
    var addTaps = 0;
    await _pumpApp(
      tester,
      MixroomMainBottomDock(
        selectedTab: MixroomMainTab.projects,
        onTabSelected: (_) {},
        onAddTap: () => addTaps++,
      ),
    );

    await tester.tap(
      find.byKey(const ValueKey('mixroom-create-project-button')),
    );

    expect(addTaps, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('mobile Add Project is disabled while creation is in progress', (
    tester,
  ) async {
    var addTaps = 0;
    await _pumpApp(
      tester,
      MixroomMainBottomDock(
        selectedTab: MixroomMainTab.projects,
        onTabSelected: (_) {},
        onAddTap: () => addTaps++,
        creatingProject: true,
      ),
    );

    final addButton = find.byKey(
      const ValueKey('mixroom-create-project-button'),
    );
    expect(addButton, findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(tester.widget<MixroomShellRoundButton>(addButton).active, isTrue);

    for (var i = 0; i < 10; i++) {
      await tester.tap(addButton);
    }

    expect(addTaps, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('desktop Add Project remains enabled while idle', (tester) async {
    var addTaps = 0;
    await _pumpApp(
      tester,
      MixroomMainSideRail(
        selectedTab: MixroomMainTab.projects,
        onTabSelected: (_) {},
        onAddTap: () => addTaps++,
      ),
    );

    await tester.tap(controlWithLabel('New Project'));

    expect(addTaps, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('desktop Add Project is disabled while creation is in progress', (
    tester,
  ) async {
    var addTaps = 0;
    await _pumpApp(
      tester,
      MixroomMainSideRail(
        selectedTab: MixroomMainTab.projects,
        onTabSelected: (_) {},
        onAddTap: () => addTaps++,
        creatingProject: true,
      ),
    );

    final addButton = controlWithLabel('Creating project…');
    expect(addButton, findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);

    for (var i = 0; i < 10; i++) {
      await tester.tap(addButton);
    }

    expect(addTaps, 0);
    expect(tester.takeException(), isNull);
  });
}

Future<void> _pumpApp(WidgetTester tester, Widget child) async {
  await tester.binding.setSurfaceSize(const Size(1360, 788));
  addTearDown(() async {
    await tester.binding.setSurfaceSize(null);
  });

  await tester.pumpWidget(
    MaterialApp(
      supportedLocales: L10n.supportedLocales,
      localizationsDelegates: const <LocalizationsDelegate<dynamic>>[
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      home: Scaffold(body: child),
    ),
  );
}
