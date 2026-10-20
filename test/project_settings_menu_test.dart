import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mixroom/widgets/editor_popup_ui.dart';
import 'package:mixroom/widgets/project_settings_menu.dart';

Widget harness(
  Widget child, {
  double height = 428,
  double scale = 1,
  Locale locale = const Locale('en'),
}) => MaterialApp(
  locale: locale,
  supportedLocales: const [Locale('en'), Locale('ko'), Locale('ja')],
  localizationsDelegates: GlobalMaterialLocalizations.delegates,
  builder: (context, child) => MediaQuery(
    data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
    child: child!,
  ),
  home: Scaffold(
    body: Center(
      child: SizedBox(
        width: 232,
        height: height,
        child: EditorPopupScrollView(child: child),
      ),
    ),
  ),
);

const closeButton = Text('Close settings');

void main() {
  testWidgets('groups show only their controls and return to the root', (
    tester,
  ) async {
    var navigations = 0;
    var changes = 0;
    var enabled = false;
    await tester.pumpWidget(
      harness(
        StatefulBuilder(
          builder: (context, setPanelState) => ProjectSettingsMenu(
            showSharing: true,
            onNavigate: () => navigations++,
            footer: closeButton,
            builder: (section) => section == ProjectSettingsSection.audio
                ? Switch(
                    key: const Key('audio_toggle'),
                    value: enabled,
                    onChanged: (value) => setPanelState(() {
                      enabled = value;
                      changes++;
                    }),
                  )
                : Text('Controls for ${section.name}'),
          ),
        ),
      ),
    );
    for (final section in ProjectSettingsSection.values.skip(1)) {
      final entry = find.byKey(ValueKey('project_settings_${section.name}'));
      await tester.ensureVisible(entry);
      await tester.tap(entry);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('project_settings_audio')), findsNothing);
      expect(find.text(section.label), findsOneWidget);
      expect(find.text('Controls for project'), findsNothing);
      expect(find.text('Close settings'), findsOneWidget);
      if (section == ProjectSettingsSection.audio) {
        await tester.tap(find.byKey(const Key('audio_toggle')));
        await tester.pumpAndSettle();
        expect(enabled, isTrue);
        expect(changes, 1);
        expect(find.text('Audio'), findsOneWidget);
      } else {
        expect(find.text('Controls for ${section.name}'), findsOneWidget);
      }
      await tester.tap(find.byKey(const Key('project_settings_back')));
      await tester.pumpAndSettle();
      expect(find.text('Controls for project'), findsOneWidget);
    }
    expect(navigations, 10);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'navigation commits the draft, releases focus and resets scroll',
    (tester) async {
      final focus = FocusNode();
      addTearDown(focus.dispose);
      var draft = 'Original';
      var committed = '';
      await tester.pumpWidget(
        harness(
          ProjectSettingsMenu(
            showSharing: false,
            onNavigate: () => committed = draft,
            footer: closeButton,
            builder: (section) => section == ProjectSettingsSection.project
                ? TextFormField(
                    focusNode: focus,
                    initialValue: draft,
                    onChanged: (value) => draft = value,
                  )
                : const SizedBox(height: 600, child: Text('Audio controls')),
          ),
          height: 220,
        ),
      );
      await tester.enterText(find.byType(TextFormField), 'New project');
      expect(focus.hasFocus, isTrue);
      // Keyboard activation must commit too, without a pointer's onTapOutside.
      final entry = find.byKey(const ValueKey('project_settings_audio'));
      final button = tester.widget<TextButton>(entry);
      button.onPressed!();
      await tester.pumpAndSettle();
      expect(committed, 'New project');
      expect(focus.hasFocus, isFalse);
      final scroll = tester.state<ScrollableState>(find.byType(Scrollable));
      expect(scroll.position.pixels, 0);
      await tester.drag(
        find.byType(SingleChildScrollView),
        const Offset(0, -300),
      );
      await tester.pumpAndSettle();
      expect(scroll.position.pixels, greaterThan(0));
      await tester.ensureVisible(
        find.byKey(const Key('project_settings_back')),
      );
      await tester.tap(find.byKey(const Key('project_settings_back')));
      await tester.pumpAndSettle();
      expect(scroll.position.pixels, 0);
      expect(find.text('New project'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('project_settings_sharing')),
        findsNothing,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'localized groups fit narrow menus and remain keyboard accessible',
    (tester) async {
      for (final locale in const [Locale('en'), Locale('ko'), Locale('ja')]) {
        for (final scale in [1.0, 2.0]) {
          await tester.pumpWidget(
            harness(
              ProjectSettingsMenu(
                key: ValueKey('$locale-$scale'),
                showSharing: true,
                onNavigate: () {},
                footer: closeButton,
                builder: (_) => const SizedBox(height: 50),
              ),
              locale: locale,
              scale: scale,
              height: 220,
            ),
          );
          await tester.pumpAndSettle();
          final audio = find.byKey(const ValueKey('project_settings_audio'));
          await tester.ensureVisible(audio);
          await tester.tap(audio);
          await tester.pumpAndSettle();
          final back = find.byKey(const Key('project_settings_back'));
          expect(back, findsOneWidget);
          FocusManager.instance.primaryFocus?.unfocus();
          await tester.sendKeyEvent(LogicalKeyboardKey.tab);
          await tester.sendKeyEvent(LogicalKeyboardKey.enter);
          await tester.pumpAndSettle();
          expect(
            find.byKey(const ValueKey('project_settings_audio')),
            findsOneWidget,
          );
          final help = find.byKey(const ValueKey('project_settings_help'));
          await tester.ensureVisible(help);
          await tester.tap(help);
          await tester.pumpAndSettle();
          expect(back, findsOneWidget);
          expect(tester.takeException(), isNull);
        }
      }
    },
  );
}
