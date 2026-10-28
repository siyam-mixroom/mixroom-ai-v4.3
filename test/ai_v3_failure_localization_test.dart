import 'package:flutter_test/flutter_test.dart';
import 'package:mixroom/ai/v3/ai_v3_execution_failure_message.dart';
import 'package:mixroom/ai/v3/ai_v3_failure_localization.dart';

void main() {
  group('AI V3 failure reply language', () {
    test('follows Hangul and kana in the current prompt only', () {
      final cases = <String?, AiV3ReplyLanguage>{
        '선택한 클립을 위 트랙으로 옮겨 줘': AiV3ReplyLanguage.korean,
        'Audio 1 볼륨 올려': AiV3ReplyLanguage.korean,
        '選択したクリップを上のトラックに移動して': AiV3ReplyLanguage.japanese,
        'ボーカル': AiV3ReplyLanguage.japanese,
        'Move the selected clip up a track.': AiV3ReplyLanguage.english,
        '音量': AiV3ReplyLanguage.english,
        'ok': AiV3ReplyLanguage.english,
        '   ': AiV3ReplyLanguage.english,
        'BPM 120': AiV3ReplyLanguage.english,
        '': AiV3ReplyLanguage.english,
        null: AiV3ReplyLanguage.english,
        '아ア': AiV3ReplyLanguage.korean,
        '아アイウエ': AiV3ReplyLanguage.japanese,
        '이 클립 BPM 에 맞게 수정해봐 앵커는 알아서 잡아': AiV3ReplyLanguage.korean,
        '보컬을 분리해 첫 2마디에만 적용': AiV3ReplyLanguage.korean,
        '\u110b\u1175': AiV3ReplyLanguage.korean,
        '\uFF7A\uFF9E': AiV3ReplyLanguage.japanese,
      };
      for (final entry in cases.entries) {
        expect(
          aiV3ReplyLanguageForPrompt(entry.key),
          entry.value,
          reason: '${entry.key}',
        );
      }
    });

    test('rolled-back clip failures follow the prompt language', () {
      final english = aiV3RolledBackFailureMessage(
        StateError('v3_clip_missing'),
      );
      expect(
        english,
        'I couldn’t finish a requested track or clip change, so I restored the project. Check that the target is still available and try again.',
      );
      expect(
        aiV3LocalizedFailureText(english, prompt: '선택한 클립을 위로 옮겨 줘'),
        '요청한 트랙 또는 클립 변경을 완료하지 못해 프로젝트를 복원했습니다. 대상이 여전히 있는지 확인한 후 다시 시도하세요.',
      );
      expect(
        aiV3LocalizedFailureText(english, prompt: 'クリップを上に移動して'),
        'リクエストされたトラックまたはクリップの変更を完了できなかったため、プロジェクトを復元しました。対象がまだ存在することを確認して再試行してください。',
      );
      expect(
        aiV3LocalizedFailureText(english, prompt: 'Move the clip up.'),
        english,
      );
    });

    test('incomplete rollback text follows the prompt language', () {
      const english =
          'The changes failed and could not be fully rolled back. Review the project state.';
      expect(
        aiV3LocalizedFailureText(english, prompt: '클립 옮겨 줘'),
        '변경에 실패했고 완전히 되돌리지 못했습니다. 프로젝트 상태를 확인하세요.',
      );
    });

    test('text without a translation stays English', () {
      const debugOnly =
          'Distortion is not available for this project or plan. Nothing was changed. Choose an available built-in effect.';
      expect(
        aiV3LocalizedFailureText(debugOnly, prompt: '디스토션 추가해 줘'),
        debugOnly,
      );
      expect(aiV3LocalizedFailureText(debugOnly, prompt: '歪みを追加して'), debugOnly);
    });

    test('Korean and Japanese catalogs cover the same sentences', () {
      final hangul = RegExp(r'[\uAC00-\uD7AF]');
      final kana = RegExp(r'[\u3040-\u30FF]');
      expect(aiV3FailureJapanese.keys.toSet(), aiV3FailureKorean.keys.toSet());
      for (final entry in aiV3FailureKorean.entries) {
        expect(entry.value.trim(), isNotEmpty, reason: entry.key);
        expect(hangul.hasMatch(entry.value), isTrue, reason: entry.key);
        expect(kana.hasMatch(entry.value), isFalse, reason: entry.key);
      }
      for (final entry in aiV3FailureJapanese.entries) {
        expect(entry.value.trim(), isNotEmpty, reason: entry.key);
        expect(hangul.hasMatch(entry.value), isFalse, reason: entry.key);
        expect(kana.hasMatch(entry.value), isTrue, reason: entry.key);
      }
    });

    test('every rolled-back failure family follows the prompt', () {
      const causes = <String>[
        'v3_transport_recording_active',
        'v3_audio_to_midi_source_unreadable',
        'v3_audio_to_midi_no_stable_notes',
        'v3_clip_missing',
        'v3_mix_failed',
        'v3_effect_failed',
        'v3_group_failed',
        'v3_transport_failed',
        'unknown_failure',
      ];
      for (final cause in causes) {
        final english = aiV3RolledBackFailureMessage(StateError(cause));
        final korean = aiV3LocalizedFailureText(english, prompt: '다시 해 줘');
        final japanese = aiV3LocalizedFailureText(english, prompt: 'もう一度やって');
        expect(korean, isNot(english), reason: cause);
        expect(japanese, isNot(english), reason: cause);
        expect(korean, isNot(japanese), reason: cause);
        expect(
          aiV3LocalizedFailureText(english, prompt: 'try again'),
          english,
          reason: cause,
        );
        expect(
          aiV3LocalizedFailureText(english, prompt: null),
          english,
          reason: cause,
        );
      }
    });
  });
}
