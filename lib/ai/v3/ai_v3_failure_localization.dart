import 'package:mixroom/l10n/project_comment_translations.dart';

enum AiV3ReplyLanguage { english, korean, japanese }

final RegExp _hangul = RegExp(
  r'[\u1100-\u11FF\u3130-\u318F\uA960-\uA97F\uAC00-\uD7AF\uD7B0-\uD7FF]',
);
final RegExp _kana = RegExp(
  r'[\u3040-\u309F\u30A0-\u30FF\u31F0-\u31FF\uFF66-\uFF9F]',
);

/// The current prompt is the only language authority for client-written
/// failure replies, matching the server reply rule: older chat turns and the
/// device locale are ignored, and prompts without Hangul or kana use English.
AiV3ReplyLanguage aiV3ReplyLanguageForPrompt(String? prompt) {
  if (prompt == null || prompt.isEmpty) return AiV3ReplyLanguage.english;
  final hangul = _hangul.allMatches(prompt).length;
  final kana = _kana.allMatches(prompt).length;
  if (hangul == 0 && kana == 0) return AiV3ReplyLanguage.english;
  return hangul >= kana ? AiV3ReplyLanguage.korean : AiV3ReplyLanguage.japanese;
}

/// Returns [english] in the language of [prompt]. Text without a stored
/// translation, such as debug-only messages naming effect controls, stays
/// English.
String aiV3LocalizedFailureText(String english, {required String? prompt}) {
  return switch (aiV3ReplyLanguageForPrompt(prompt)) {
    AiV3ReplyLanguage.english => english,
    AiV3ReplyLanguage.korean =>
      aiV3FailureKorean[english] ?? projectCommentKorean[english] ?? english,
    AiV3ReplyLanguage.japanese =>
      aiV3FailureJapanese[english] ??
          projectCommentJapanese[english] ??
          english,
  };
}

const aiV3FailureKorean = <String, String>{
  'I couldn’t apply every requested setting, so nothing was changed. Describe the sound you want instead, or ask me to add the effect with its default settings.': '요청한 설정을 모두 적용할 수 없어 변경된 사항은 없습니다. 원하는 소리를 설명하거나, 기본 설정으로 이펙트를 추가해 달라고 요청하세요.',
  'Two requested settings conflict, so nothing was changed. Describe the result you want and I’ll choose one consistent setting.':
      '요청한 두 설정이 서로 충돌하여 변경된 사항은 없습니다. 원하는 결과를 설명해 주시면 일관된 설정 하나를 선택하겠습니다.',
  'That effect isn’t available in this project, so nothing was changed. Ask for a similar sound and I’ll use an available effect.': '이 프로젝트에서는 해당 이펙트를 사용할 수 없어 변경된 사항은 없습니다. 비슷한 소리를 요청하시면 사용 가능한 이펙트를 사용하겠습니다.',
  'That row cannot be used as a reference because it has no usable analyzed audio. Choose a different audio reference.':
      '해당 트랙에는 사용할 수 있는 분석된 오디오가 없어 레퍼런스로 사용할 수 없습니다. 다른 오디오 레퍼런스를 선택하세요.',
  'The processing target and reference must be different rows. Choose a separate reference row.':
      '처리 대상과 레퍼런스는 서로 다른 트랙이어야 합니다. 별도의 레퍼런스 트랙을 선택하세요.',
  'Reference matching is not available for the master target yet. Choose a row or group target instead.':
      '마스터 대상에는 아직 레퍼런스 매칭을 사용할 수 없습니다. 대신 트랙 또는 그룹을 대상으로 선택하세요.',
  'There is no playable audio or MIDI material to mix. Add material to the project, then try again.':
      '믹스할 수 있는 재생 가능한 오디오나 MIDI 소재가 없습니다. 프로젝트에 소재를 추가한 후 다시 시도하세요.',
  'Other clips are configured to follow project tempo. Choose whether those clips should remain unchanged before stretching this clip.':
      '다른 클립이 프로젝트 템포를 따르도록 설정되어 있습니다. 이 클립을 스트레치하기 전에 해당 클립을 그대로 둘지 선택하세요.',
  'I could not detect a reliable tempo from that clip. Choose a clearer rhythmic audio clip or provide its source BPM manually.': '해당 클립에서 신뢰할 수 있는 템포를 감지하지 못했습니다. 리듬이 더 뚜렷한 오디오 클립을 선택하거나 원본 BPM을 직접 입력하세요.',
  'I could not detect a clear audible boundary in that clip. Choose a clearer audio clip or make the trim or alignment manually.':
      '해당 클립에서 뚜렷한 소리의 경계를 감지하지 못했습니다. 더 선명한 오디오 클립을 선택하거나 트림 또는 정렬을 직접 하세요.',
  'That first sound cannot reach the requested position without moving the clip before the project start. Choose a later position or trim the leading silence first.': '클립을 프로젝트 시작점보다 앞으로 옮기지 않고는 첫 소리를 요청한 위치에 맞출 수 없습니다. 더 뒤의 위치를 선택하거나 앞부분의 무음을 먼저 잘라 내세요.',
  'This project has reached its row limit. Delete an existing row before creating another one.':
      '이 프로젝트는 트랙 수 한도에 도달했습니다. 새 트랙을 만들기 전에 기존 트랙을 삭제하세요.',
  'That instrument is not available in the current project. Choose one of the available instruments.':
      '현재 프로젝트에서는 해당 악기를 사용할 수 없습니다. 사용 가능한 악기 중 하나를 선택하세요.',
  'The plan tries to create the same destination row more than once. Use one MIDI or sample command to create that destination row.':
      '변경 계획이 같은 대상 트랙을 두 번 이상 만들려고 합니다. 해당 대상 트랙은 하나의 MIDI 또는 샘플 명령으로 만드세요.',
  'The project must keep at least one row, so the final remaining row cannot be deleted.':
      '프로젝트에는 트랙이 최소 하나 있어야 하므로 마지막으로 남은 트랙은 삭제할 수 없습니다.',
  'Those rows already form a group. Ask to change that existing group instead of creating another group from the same rows.':
      '해당 트랙들은 이미 하나의 그룹입니다. 같은 트랙으로 새 그룹을 만드는 대신 기존 그룹을 변경해 달라고 요청하세요.',
  'That row is not currently a member of the specified group. Choose a current group member.':
      '해당 트랙은 현재 지정한 그룹에 속해 있지 않습니다. 현재 그룹에 속한 트랙을 선택하세요.',
  'Playback controls cannot be changed while recording. Stop recording first, then try again.':
      '녹음 중에는 재생 설정을 변경할 수 없습니다. 먼저 녹음을 중지한 후 다시 시도하세요.',
  'Phone-recording cleanup is not available with the current effects and service access.':
      '현재 이펙트와 서비스 접근 권한으로는 휴대폰 녹음 정리를 사용할 수 없습니다.',
  'That row has no audio clips to clean. Choose a row containing an audio recording.':
      '해당 트랙에는 정리할 오디오 클립이 없습니다. 오디오 녹음이 있는 트랙을 선택하세요.',
  'Phone-recording cleanup and another effect or mix change target the same row. Apply the cleanup first, then make the other sound change.': '휴대폰 녹음 정리와 다른 이펙트 또는 믹스 변경이 같은 트랙을 대상으로 합니다. 먼저 정리를 적용한 후 다른 소리 변경을 하세요.',
  'One planned change is not supported in the current project. Nothing was changed. Try a more specific request or make that change separately.': '계획된 변경 중 하나는 현재 프로젝트에서 지원되지 않습니다. 변경된 사항은 없습니다. 더 구체적으로 요청하거나 해당 변경을 따로 진행하세요.',
  'Samples need an audio track, but the plan chose an instrument track. Nothing was changed. Ask again and name an audio track, or ask for a new track.':
      '샘플은 오디오 트랙에 넣어야 하는데, 변경 계획이 악기 트랙을 선택했습니다. 변경된 사항은 없습니다. 오디오 트랙 이름을 지정해 다시 요청하거나 새 트랙을 요청하세요.',
  'MIDI notes need an instrument track, but the plan chose an audio track. Nothing was changed. Ask again and name an instrument track, or ask for a new one.':
      'MIDI 노트는 악기 트랙에 넣어야 하는데, 변경 계획이 오디오 트랙을 선택했습니다. 변경된 사항은 없습니다. 악기 트랙 이름을 지정해 다시 요청하거나 새 트랙을 요청하세요.',
  'I couldn’t build a change that fits this project. Nothing was changed. Try rewording the request, or name the track you want me to use.':
      '이 프로젝트에 맞는 변경을 만들지 못했습니다. 변경된 사항은 없습니다. 요청을 다르게 표현하거나 사용할 트랙 이름을 지정해 주세요.',
};

const aiV3FailureJapanese = <String, String>{
  'I couldn’t apply every requested setting, so nothing was changed. Describe the sound you want instead, or ask me to add the effect with its default settings.': 'リクエストされた設定をすべて適用できなかったため、変更はありません。代わりに目的の音を説明するか、デフォルト設定でエフェクトを追加するよう依頼してください。',
  'Two requested settings conflict, so nothing was changed. Describe the result you want and I’ll choose one consistent setting.':
      'リクエストされた2つの設定が矛盾しているため、変更はありません。目的の結果を説明していただければ、一貫した設定を1つ選びます。',
  'That effect isn’t available in this project, so nothing was changed. Ask for a similar sound and I’ll use an available effect.':
      'このプロジェクトではそのエフェクトを使用できないため、変更はありません。似た音をリクエストしていただければ、使用可能なエフェクトを使います。',
  'That row cannot be used as a reference because it has no usable analyzed audio. Choose a different audio reference.':
      'そのトラックには使用可能な解析済みの音声がないため、リファレンスとして使用できません。別の音声リファレンスを選択してください。',
  'The processing target and reference must be different rows. Choose a separate reference row.':
      '処理対象とリファレンスは別々のトラックである必要があります。別のリファレンストラックを選択してください。',
  'Reference matching is not available for the master target yet. Choose a row or group target instead.':
      'マスターを対象としたリファレンスマッチングはまだ利用できません。代わりにトラックまたはグループを対象に選択してください。',
  'There is no playable audio or MIDI material to mix. Add material to the project, then try again.':
      'ミックスできる再生可能な音声やMIDI素材がありません。プロジェクトに素材を追加してから再試行してください。',
  'Other clips are configured to follow project tempo. Choose whether those clips should remain unchanged before stretching this clip.': '他のクリップがプロジェクトのテンポに従うよう設定されています。このクリップをストレッチする前に、それらのクリップをそのままにするかどうか選択してください。',
  'I could not detect a reliable tempo from that clip. Choose a clearer rhythmic audio clip or provide its source BPM manually.':
      'そのクリップから信頼できるテンポを検出できませんでした。リズムがより明瞭な音声クリップを選ぶか、元のBPMを手動で入力してください。',
  'I could not detect a clear audible boundary in that clip. Choose a clearer audio clip or make the trim or alignment manually.':
      'そのクリップで明確な音の境界を検出できませんでした。より明瞭な音声クリップを選ぶか、トリムや位置合わせを手動で行ってください。',
  'That first sound cannot reach the requested position without moving the clip before the project start. Choose a later position or trim the leading silence first.': 'クリップをプロジェクトの開始位置より前に移動しない限り、最初の音を指定の位置に合わせることはできません。より後ろの位置を選ぶか、先に冒頭の無音をトリムしてください。',
  'This project has reached its row limit. Delete an existing row before creating another one.':
      'このプロジェクトはトラック数の上限に達しました。新しいトラックを作成する前に、既存のトラックを削除してください。',
  'That instrument is not available in the current project. Choose one of the available instruments.':
      'その音源は現在のプロジェクトでは使用できません。使用可能な音源から選択してください。',
  'The plan tries to create the same destination row more than once. Use one MIDI or sample command to create that destination row.':
      '変更プランが同じ出力先トラックを複数回作成しようとしています。その出力先トラックは1つのMIDIまたはサンプルのコマンドで作成してください。',
  'The project must keep at least one row, so the final remaining row cannot be deleted.':
      'プロジェクトには少なくとも1つのトラックが必要なため、最後に残ったトラックは削除できません。',
  'Those rows already form a group. Ask to change that existing group instead of creating another group from the same rows.':
      'それらのトラックはすでにグループになっています。同じトラックで新しいグループを作る代わりに、既存のグループの変更を依頼してください。',
  'That row is not currently a member of the specified group. Choose a current group member.':
      'そのトラックは現在、指定されたグループに属していません。現在のグループのメンバーを選択してください。',
  'Playback controls cannot be changed while recording. Stop recording first, then try again.':
      '録音中は再生設定を変更できません。先に録音を停止してから再試行してください。',
  'Phone-recording cleanup is not available with the current effects and service access.':
      '現在のエフェクトとサービスへのアクセス状況では、スマートフォン録音のクリーンアップは利用できません。',
  'That row has no audio clips to clean. Choose a row containing an audio recording.':
      'そのトラックにはクリーンアップする音声クリップがありません。音声の録音を含むトラックを選択してください。',
  'Phone-recording cleanup and another effect or mix change target the same row. Apply the cleanup first, then make the other sound change.': 'スマートフォン録音のクリーンアップと、別のエフェクトまたはミックスの変更が同じトラックを対象にしています。先にクリーンアップを適用してから、別の音の変更を行ってください。',
  'One planned change is not supported in the current project. Nothing was changed. Try a more specific request or make that change separately.': '計画された変更の1つは、現在のプロジェクトではサポートされていません。変更はありません。より具体的にリクエストするか、その変更を個別に行ってください。',
  'Samples need an audio track, but the plan chose an instrument track. Nothing was changed. Ask again and name an audio track, or ask for a new track.':
      'サンプルはオーディオトラックに配置する必要がありますが、変更プランが音源トラックを選択しました。変更はありません。オーディオトラックを指定してもう一度依頼するか、新しいトラックを依頼してください。',
  'MIDI notes need an instrument track, but the plan chose an audio track. Nothing was changed. Ask again and name an instrument track, or ask for a new one.':
      'MIDIノートは音源トラックに配置する必要がありますが、変更プランがオーディオトラックを選択しました。変更はありません。音源トラックを指定してもう一度依頼するか、新しいトラックを依頼してください。',
  'I couldn’t build a change that fits this project. Nothing was changed. Try rewording the request, or name the track you want me to use.':
      'このプロジェクトに合う変更を作成できませんでした。変更はありません。リクエストの言い方を変えるか、使用するトラックを指定してください。',
};
