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
    testWidgets('dynamic sharing status uses $language without translating names', (
      tester,
    ) async {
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
      for (final message in [
        'Some plugins are unavailable. Their instruments are silent and effects are skipped. Your notes and settings are kept. See Project Settings for details.',
        'Original opened with unavailable plugins disabled. Rendered audio is available for the full sound.',
        'Details',
        'Plugin audio',
        'Open Original',
        'Listen to rendered audio',
        'Edit the Original with unavailable plugins disabled.',
        'Play the rendered audio. Editing requires a separate copy.',
        'Comments could not be saved. Try again.',
        'Rendered audio is out of date. Prepare it again on a device with the plugins.',
        'Could not open this audio view. Try again.',
        'Prepare audio on a device with all of this project’s plugins.',
        'Some instruments remain unavailable. Saved settings are kept.',
        'This instrument is unavailable on this device. Its MIDI notes and plugin settings are kept; it will stay silent until you choose an available instrument.',
        'This plugin is unavailable on this device. Its settings are kept; audio passes through without it.',
        'Project Recovery',
        'Instrument unavailable',
        'Retry Desktop Plugin Restore',
      ]) {
        expect(
          L10n.translate(context, message),
          cloudProjectTranslations[language]![message],
        );
        expect(L10n.translate(context, message), isNot(message));
      }
      const pluginName = 'Open Original';
      expect(
        L10n.translateWithParams(
          context,
          'This row was stemmed to audio because this device does not have: {plugins}.',
          {'plugins': pluginName},
        ),
        contains(pluginName),
      );
      for (final prefix in ['Instrument', 'Master FX']) {
        expect(
          L10n.projectRecoveryMessage(context, '$prefix: $pluginName'),
          L10n.translateWithParams(context, '$prefix: {name}', {
            'name': pluginName,
          }),
        );
      }
      expect(
        L10n.projectRecoveryMessage(context, 'Row 2 FX: $pluginName'),
        L10n.translateWithParams(context, 'Row {row} FX: {name}', {
          'row': '2',
          'name': pluginName,
        }),
      );
      expect(
        L10n.projectRecoveryMessage(context, 'Row 2 FX Missing Plugin'),
        L10n.translateWithParams(context, 'Row {row} FX Missing Plugin', {
          'row': '2',
        }),
      );
      const reason =
          'This plugin is unavailable on this device. Its settings are kept; audio passes through without it.';
      expect(
        L10n.projectRecoveryMessage(
          context,
          '$pluginName (vst3:vendor.plugin)\n$reason',
        ),
        '$pluginName (vst3:vendor.plugin)\n${L10n.translate(context, reason)}',
      );
      expect(
        L10n.projectRecoveryMessage(
          context,
          'Project opened with 3 loading notices. See Project Settings for details.',
        ),
        L10n.translateWithParams(
          context,
          'Project opened with {count} loading notices. See Project Settings for details.',
          {'count': '3'},
        ),
      );
      expect(
        L10n.projectRecoveryMessage(context, pluginName),
        L10n.translate(context, pluginName),
      );
      expect(
        L10n.projectRecoveryMessage(context, 'Acme Custom Synth'),
        'Acme Custom Synth',
      );
      for (final message in [
        'Preparing to share…',
        'Preparing audio for sharing…',
        'On devices missing plugins, the affected instruments are silent and effects are skipped. Prepare audio to share the full sound.',
      ]) {
        expect(L10n.cloudProjectMessage(context, message), isNot(message));
      }
      const storageMessage =
          'Sharing preparation could not be recorded on this device. Check available storage, then retry. Your local work and any completed publications are kept.';
      expect(
        L10n.cloudProjectMessage(context, storageMessage),
        cloudProjectTranslations[language]![storageMessage],
      );
      expect(
        L10n.cloudProjectMessage(context, storageMessage),
        isNot(storageMessage),
      );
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
    });
  }
}
