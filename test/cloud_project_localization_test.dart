import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mixroom/l10n/cloud_project_translations.dart';
import 'package:mixroom/l10n/l10n.dart';

void main() {
  test(
    'sharing translations cover supported locales and preserve placeholders',
    () {
      expect(
        cloudProjectTranslations.keys.toSet(),
        L10n.supportedLocales.map((l) => l.languageCode).toSet(),
      );
      final english = cloudProjectTranslations['en']!;
      Set<String> parameters(String value) =>
          RegExp(r'\{[^{}]+\}').allMatches(value).map((m) => m[0]!).toSet();
      for (final language in ['ko', 'ja']) {
        final messages = cloudProjectTranslations[language]!;
        expect(messages.keys.toSet(), english.keys.toSet());
        for (final key in english.keys) {
          expect(messages[key]!.trim(), isNotEmpty, reason: '$language: $key');
          expect(
            parameters(messages[key]!),
            parameters(english[key]!),
            reason: '$language: $key',
          );
        }
      }
    },
  );

  for (final language in ['ko', 'ja']) {
    testWidgets(
      'dynamic sharing status uses $language without translating names',
      (tester) async {
        late BuildContext context;
        await tester.pumpWidget(
          MaterialApp(
            locale: Locale(language),
            supportedLocales: L10n.supportedLocales,
            localizationsDelegates: const [
              GlobalMaterialLocalizations.delegate,
              GlobalWidgetsLocalizations.delegate,
              GlobalCupertinoLocalizations.delegate,
            ],
            home: Builder(
              builder: (c) {
                context = c;
                return const SizedBox();
              },
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(L10n.translate(context, 'View Only'), isNot('View Only'));
        for (final message in ['Preparing to share…', 'Preparing audio for sharing…',
          'Devices without this project’s plugins need compatible audio for playback.']) {
          expect(L10n.cloudProjectMessage(context, message), isNot(message));
        }
        const storageMessage = 'Sharing preparation could not be recorded on this device. Check available storage, then retry. Your local work and any completed publications are kept.';
        expect(L10n.cloudProjectMessage(context, storageMessage),
          cloudProjectTranslations[language]![storageMessage]);
        expect(L10n.cloudProjectMessage(context, storageMessage), isNot(storageMessage));
        expect(
          L10n.translateWithParams(context, 'Owned by {name}', {
            'name': 'Nariman & Samuel',
          }),
          contains('Nariman & Samuel'),
        );
        expect(
          L10n.cloudProjectMessage(context, 'Publishing mix 2 of 3…'),
          isNot('Publishing mix 2 of 3…'),
        );
        expect(
          L10n.cloudProjectMessage(context, 'Uploading… Retry in 5s.'),
          isNot(contains('Retry in')),
        );
        expect(
          L10n.cloudProjectMessage(context, 'Nariman’s custom project'),
          'Nariman’s custom project',
        );
      },
    );
  }
}
