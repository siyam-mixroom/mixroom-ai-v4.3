import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mixroom/ai/v3/ai_v3_execution_failure_message.dart';
import 'package:mixroom/helpers/project_comments_store.dart';
import 'package:mixroom/l10n/l10n.dart';
import 'package:mixroom/l10n/project_comment_translations.dart';

void main() {
  test('comment resources have matching keys and interpolation parameters', () {
    expect(
      projectCommentJapanese.keys.toSet(),
      projectCommentKorean.keys.toSet(),
    );
    Set<String> parameters(String value) =>
        RegExp(r'\{[^{}]+\}')
            .allMatches(value)
            .map((match) => match[0]!)
            .toSet();
    for (final catalog in [projectCommentKorean, projectCommentJapanese]) {
      for (final entry in catalog.entries) {
        expect(entry.value.trim(), isNotEmpty, reason: entry.key);
        expect(
          parameters(entry.value),
          parameters(entry.key),
          reason: entry.key,
        );
      }
    }
  });

  for (final language in ['en', 'ko', 'ja']) {
    testWidgets('comment resources and operation errors use $language l10n', (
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
            builder: (value) {
              context = value;
              return const SizedBox();
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      final catalog = switch (language) {
        'ko' => projectCommentKorean,
        'ja' => projectCommentJapanese,
        _ => {for (final key in projectCommentKorean.keys) key: key},
      };
      for (final entry in catalog.entries) {
        expect(
          L10n.translate(context, entry.key),
          entry.value,
          reason: '$language: ${entry.key}',
        );
      }
      // These are the real shared executor's rollback outcomes, rather than
      // a second list of UI strings that could drift from runtime behavior.
      for (final code in [
        'v3_transport_recording_active',
        'v3_audio_to_midi_source_unreadable',
        'v3_audio_to_midi_no_stable_notes',
        'v3_clip_missing',
        'v3_mix_failed',
        'v3_effect_failed',
        'v3_group_failed',
        'v3_transport_failed',
        'unknown_failure',
      ]) {
        final message = aiV3RolledBackFailureMessage(StateError(code));
        expect(catalog, contains(message), reason: '$language: $code');
        expect(L10n.translate(context, message), catalog[message]);
      }
      const history =
          'Open this project to review its complete local comment history before exporting or copying.';
      final translated = catalog[history]!;
      for (final error in [
        StateError(history),
        const FormatException(history),
      ]) {
        expect(L10n.cloudProjectMessage(context, '$error'), translated);
        final prefix = L10n.translate(context, 'Duplicate failed');
        expect(
          L10n.cloudProjectMessage(context, '$prefix: $error'),
          '$prefix: $translated',
        );
      }
      final recovery = const ProjectCommentsRecoveryRequired().toString();
      expect(
        L10n.cloudProjectMessage(context, 'Mix 민수: $recovery'),
        'Mix 민수: ${catalog[recovery]}',
      );
      const unknown = 'Bad state: Private project name 한국어 日本語';
      expect(L10n.cloudProjectMessage(context, unknown), unknown);
      expect(
        L10n.cloudProjectMessage(context, 'Private project name 한국어 日本語'),
        'Private project name 한국어 日本語',
      );
    });
  }
}
