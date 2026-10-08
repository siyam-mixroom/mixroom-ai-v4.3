import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:mixroom/providers/locale_provider.dart';
import 'package:mixroom/l10n/l10n.dart';
import 'package:mixroom/helpers/auth_service.dart';
import 'package:mixroom/helpers/app_user_service.dart';
import 'package:mixroom/widgets/app_shell_figma.dart';
import 'package:mixroom/widgets/auth_figma_shell.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<void> host(WidgetTester tester, Widget child, {bool reduced = false}) =>
    tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(disableAnimations: reduced),
          child: child!,
        ),
        home: Scaffold(body: Center(child: child)),
      ),
    );

void main() {
  for (final reduced in [false, true]) {
    testWidgets('language selection by keyboard updates locale ($reduced)', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({});
      final locale = LocaleProvider();
      await host(
        tester,
        MultiProvider(
          providers: [
            ChangeNotifierProvider.value(value: locale),
            ChangeNotifierProvider(
              create: (_) => AuthService(restoreSessionOnInit: false),
            ),
            ChangeNotifierProvider(create: (_) => AppUserService()),
          ],
          child: const MixroomLocaleSelector(),
        ),
        reduced: reduced,
      );
      final menu = tester.widget<GlassMenu>(find.byType(GlassMenu));
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      final target = menu.items[1] as GlassMenuItem;
      for (var i = 0; i < 6; i++) {
        if (Focus.of(tester.element(find.text(target.title))).hasFocus) break;
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
      }
      expect(
        Focus.of(tester.element(find.text(target.title))).hasFocus,
        isTrue,
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(locale.locale, L10n.supportedLocales[1]);
      expect(menu.controller!.isOpen, isFalse);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('language native menu still selects with a pointer', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final locale = LocaleProvider();
    await host(
      tester,
      MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: locale),
          ChangeNotifierProvider(
            create: (_) => AuthService(restoreSessionOnInit: false),
          ),
          ChangeNotifierProvider(create: (_) => AppUserService()),
        ],
        child: const MixroomLocaleSelector(),
      ),
      reduced: true,
    );
    final menu = tester.widget<GlassMenu>(find.byType(GlassMenu));
    expect(menu.interactionScale, 1);
    expect(menu.stretch, 0);
    await tester.tap(find.byType(GlassMenu));
    await tester.pumpAndSettle();
    final target = menu.items[1] as GlassMenuItem;
    await tester.tap(find.text(target.title));
    await tester.pumpAndSettle();
    expect(locale.locale, L10n.supportedLocales[1]);
    expect(menu.controller!.isOpen, isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets('language trigger opens by keyboard, escapes and reopens', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    await host(
      tester,
      ChangeNotifierProvider(
        create: (_) => LocaleProvider(),
        child: const MixroomLocaleSelector(),
      ),
    );
    final menu = tester.widget<GlassMenu>(find.byType(GlassMenu));
    expect(menu.menuWidth, 204);
    expect(menu.menuHeight, isNull);
    expect(menu.menuBorderRadius, 24);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(menu.controller!.isOpen, isTrue);
    expect(find.byType(GlassMenuItem), findsNWidgets(3));
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(menu.controller!.isOpen, isFalse);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(menu.controller!.isOpen, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(menu.controller!.isOpen, isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets('bottom dock announces tab names, selection and actions', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    MixroomMainTab? chosen;
    await host(
      tester,
      MixroomMainBottomDock(
        selectedTab: MixroomMainTab.home,
        onTabSelected: (tab) => chosen = tab,
        onAddTap: () {},
      ),
    );
    for (final label in ['Home', 'Platform', 'Projects', 'Account']) {
      final node = tester.getSemantics(find.bySemanticsLabel(label));
      expect(
        node,
        matchesSemantics(
          label: label,
          isButton: true,
          isImage: true,
          isSelected: label == 'Home',
          hasSelectedState: true,
          hasEnabledState: true,
          isEnabled: true,
          isFocusable: true,
          hasTapAction: true,
          hasFocusAction: true,
        ),
      );
    }
    await tester.tap(find.bySemanticsLabel('Platform'));
    expect(chosen, MixroomMainTab.platform);
    semantics.dispose();
    await tester.pumpAndSettle();
  });

  testWidgets('auth consent removes geometric motion and still toggles', (
    tester,
  ) async {
    var value = false;
    await host(
      tester,
      StatefulBuilder(
        builder: (context, setState) => SizedBox(
          width: 300,
          child: MixroomAuthConsentRow(
            label: 'Agree',
            value: value,
            onChanged: (next) => setState(() => value = next),
          ),
        ),
      ),
      reduced: true,
    );
    final pointer = await tester.startGesture(
      tester.getCenter(find.text('Agree')),
    );
    await tester.pump();
    expect(tester.widget<AnimatedScale>(find.byType(AnimatedScale)).scale, 1);
    expect(
      tester.widget<AnimatedScale>(find.byType(AnimatedScale)).duration,
      Duration.zero,
    );
    await pointer.up();
    await tester.pump();
    expect(value, isTrue);
    expect(
      tester.widget<AnimatedContainer>(find.byType(AnimatedContainer)).duration,
      Duration.zero,
    );
    await tester.pumpAndSettle();
  });

  testWidgets('auth press retains normal motion and resets when disabled', (
    tester,
  ) async {
    var enabled = true;
    late StateSetter update;
    await host(
      tester,
      StatefulBuilder(
        builder: (context, setState) {
          update = setState;
          return MixroomSecondaryPillButton(
            label: 'Continue',
            width: 160,
            onTap: enabled ? () {} : null,
          );
        },
      ),
    );
    final pointer = await tester.startGesture(
      tester.getCenter(find.text('Continue')),
    );
    await tester.pump();
    expect(
      tester.widget<AnimatedScale>(find.byType(AnimatedScale)).scale,
      0.965,
    );
    update(() => enabled = false);
    await tester.pump();
    expect(tester.widget<AnimatedScale>(find.byType(AnimatedScale)).scale, 1);
    await pointer.up();
    await tester.pumpAndSettle();
  });

  testWidgets('legal inline link supports keyboard and disabled state', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    var calls = 0;
    await host(
      tester,
      MixroomAuthInlineLink(label: 'Privacy policy', onTap: () => calls++),
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(calls, 1);
    expect(
      tester.getSemantics(find.text('Privacy policy')),
      matchesSemantics(
        label: 'Privacy policy',
        isLink: true,
        isFocusable: true,
        isFocused: true,
        hasEnabledState: true,
        isEnabled: true,
        hasTapAction: true,
        hasFocusAction: true,
      ),
    );
    await host(
      tester,
      const MixroomAuthInlineLink(label: 'Privacy policy', onTap: null),
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(calls, 1);
    semantics.dispose();
  });

  testWidgets('busy primary pill cannot activate even with callback supplied', (
    tester,
  ) async {
    var calls = 0;
    await host(
      tester,
      MixroomPillButton(
        label: 'Submit',
        width: 160,
        busy: true,
        onTap: () => calls++,
      ),
    );
    await tester.tap(find.byType(MixroomPillButton));
    await tester.pump(const Duration(milliseconds: 200));
    expect(calls, 0);
    await tester.pumpWidget(const SizedBox());
  });

  for (final reduced in [false, true]) {
    testWidgets('glass auth interactions respect reduced motion $reduced', (
      tester,
    ) async {
      await host(
        tester,
        Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            MixroomAuthBackCircleButton(onTap: () {}),
            MixroomGlassPillButton(label: 'Continue', onTap: () {}, width: 160),
            MixroomSocialIconButton(
              assetPath: kMixroomGoogleSocialAsset,
              semanticLabel: 'Google',
              onTap: () {},
            ),
          ],
        ),
        reduced: reduced,
      );
      final buttons = tester.widgetList<GlassButton>(find.byType(GlassButton));
      expect(buttons.length, 3);
      for (final button in buttons) {
        expect(button.interactionScale, reduced ? 1 : isNull);
        expect(button.stretch, reduced ? 0 : 0.5);
      }
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  }
}
