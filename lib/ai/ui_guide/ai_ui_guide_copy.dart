import 'ai_ui_guide.dart';

class AiUiGuideText {
  const AiUiGuideText(this.title, this.body);

  final String title;
  final String body;
}

const Map<AiUiGuideCaption, Map<String, AiUiGuideText>>
_kCaptions = <AiUiGuideCaption, Map<String, AiUiGuideText>>{
  AiUiGuideCaption.export: {
    'en': AiUiGuideText(
      'Export is here.',
      'Tap Export to save your song as an audio file.',
    ),
    'ko': AiUiGuideText('내보내기는 여기에 있어요.', '내보내기를 눌러 곡을 오디오 파일로 저장하세요.'),
    'ja': AiUiGuideText('エクスポートはここです。', 'エクスポートをタップして、曲をオーディオファイルとして保存します。'),
  },
  AiUiGuideCaption.addButton: {
    'en': AiUiGuideText('Start with +.', 'Tap + to see what you can add.'),
    'ko': AiUiGuideText('+ 버튼에서 시작해요.', '+ 버튼을 눌러 추가할 수 있는 항목을 확인하세요.'),
    'ja': AiUiGuideText('+ から始めます。', '+ をタップすると追加できる項目が表示されます。'),
  },
  AiUiGuideCaption.addAudio: {
    'en': AiUiGuideText(
      'Add an audio track here.',
      'Tap here to bring in an audio file or a recording.',
    ),
    'ko': AiUiGuideText('여기서 오디오 트랙을 추가해요.', '여기를 눌러 오디오 파일이나 녹음을 가져오세요.'),
    'ja': AiUiGuideText('ここでオーディオトラックを追加します。', 'ここをタップして、オーディオファイルや録音を読み込みます。'),
  },
  AiUiGuideCaption.addInstrument: {
    'en': AiUiGuideText(
      'Add an instrument track here.',
      'Tap here to add a track with a ready-to-play sound.',
    ),
    'ko': AiUiGuideText(
      '여기서 악기 트랙을 추가해요.',
      '여기를 눌러 바로 연주할 수 있는 사운드의 트랙을 추가하세요.',
    ),
    'ja': AiUiGuideText('ここで楽器トラックを追加します。', 'ここをタップして、すぐ演奏できる音色のトラックを追加します。'),
  },
  AiUiGuideCaption.addTrackFirst: {
    'en': AiUiGuideText(
      'Add a track first.',
      'Choose audio or an instrument. Then you can ask again.',
    ),
    'ko': AiUiGuideText('먼저 트랙을 추가하세요.', '오디오나 악기를 고른 뒤 다시 물어보세요.'),
    'ja': AiUiGuideText('まずトラックを追加しましょう。', 'オーディオか楽器を選んでから、もう一度聞いてください。'),
  },
  AiUiGuideCaption.rowHeader: {
    'en': AiUiGuideText(
      'Open this track.',
      'Tap the track header to show its controls.',
    ),
    'ko': AiUiGuideText('이 트랙을 열어요.', '트랙 헤더를 눌러 컨트롤을 표시하세요.'),
    'ja': AiUiGuideText('このトラックを開きます。', 'トラックヘッダーをタップしてコントロールを表示します。'),
  },
  AiUiGuideCaption.effectsTab: {
    'en': AiUiGuideText(
      'Go to Effects.',
      'Tap Effects to see the plugins on this track.',
    ),
    'ko': AiUiGuideText('이펙트 탭으로 가요.', '이펙트를 눌러 이 트랙의 플러그인을 확인하세요.'),
    'ja': AiUiGuideText('エフェクトを開きます。', 'エフェクトをタップすると、このトラックのプラグインが表示されます。'),
  },
  AiUiGuideCaption.addEffect: {
    'en': AiUiGuideText(
      'Add an effect here.',
      'Tap Add Effect and pick the sound you want.',
    ),
    'ko': AiUiGuideText('여기서 이펙트를 추가해요.', 'Add Effect를 눌러 원하는 사운드를 고르세요.'),
    'ja': AiUiGuideText('ここでエフェクトを追加します。', 'Add Effect をタップして、使いたい音を選びます。'),
  },
  AiUiGuideCaption.volumeTab: {
    'en': AiUiGuideText(
      'Go to Volume.',
      'Tap Volume to see the level and pan controls.',
    ),
    'ko': AiUiGuideText('볼륨 탭으로 가요.', '볼륨을 눌러 레벨과 팬 컨트롤을 확인하세요.'),
    'ja': AiUiGuideText('ボリュームを開きます。', 'ボリュームをタップすると、レベルとパンが表示されます。'),
  },
  AiUiGuideCaption.mixer: {
    'en': AiUiGuideText(
      'Set the volume here.',
      'Drag Gain to make the track louder or quieter.',
    ),
    'ko': AiUiGuideText('여기서 볼륨을 조절해요.', 'Gain을 드래그해 트랙을 크게 또는 작게 만드세요.'),
    'ja': AiUiGuideText('ここで音量を調整します。', 'Gain をドラッグして、トラックを大きく・小さくします。'),
  },
  AiUiGuideCaption.automationTab: {
    'en': AiUiGuideText(
      'Automation is here.',
      'Use it when a setting should change over time.',
    ),
    'ko': AiUiGuideText('오토메이션은 여기에 있어요.', '설정값이 시간에 따라 바뀌어야 할 때 사용하세요.'),
    'ja': AiUiGuideText('オートメーションはここです。', '設定を時間に合わせて変化させたいときに使います。'),
  },
  AiUiGuideCaption.masterButton: {
    'en': AiUiGuideText(
      'Open the master.',
      'The master controls the whole mix, not one track.',
    ),
    'ko': AiUiGuideText('마스터를 열어요.', '마스터는 한 트랙이 아니라 전체 믹스를 조절해요.'),
    'ja': AiUiGuideText('マスターを開きます。', 'マスターは1トラックではなく、ミックス全体を調整します。'),
  },
  AiUiGuideCaption.masterRack: {
    'en': AiUiGuideText(
      'Master effects are here.',
      'Effects here process the whole mix together.',
    ),
    'ko': AiUiGuideText('마스터 이펙트는 여기에 있어요.', '여기의 이펙트는 전체 믹스를 함께 처리해요.'),
    'ja': AiUiGuideText('マスターエフェクトはここです。', 'ここのエフェクトはミックス全体をまとめて処理します。'),
  },
  AiUiGuideCaption.oneButtonMix: {
    'en': AiUiGuideText(
      'One-Button Mix is here.',
      'Tap it for a quick automatic mix of the whole project.',
    ),
    'ko': AiUiGuideText(
      'One-Button Mix는 여기에 있어요.',
      '누르면 프로젝트 전체를 빠르게 자동 믹스해요.',
    ),
    'ja': AiUiGuideText(
      'One-Button Mix はここです。',
      'タップすると、プロジェクト全体をすばやく自動ミックスします。',
    ),
  },
  AiUiGuideCaption.projectSettings: {
    'en': AiUiGuideText(
      'Project settings are here.',
      'Tap the gear to change this project.',
    ),
    'ko': AiUiGuideText('프로젝트 설정은 여기에 있어요.', '톱니바퀴를 눌러 이 프로젝트를 바꾸세요.'),
    'ja': AiUiGuideText('プロジェクト設定はここです。', '歯車をタップして、このプロジェクトを変更します。'),
  },
  AiUiGuideCaption.tempoAndKey: {
    'en': AiUiGuideText(
      'Tempo and key are here.',
      'Tap to change the BPM, time signature, or key.',
    ),
    'ko': AiUiGuideText('템포와 키는 여기에 있어요.', '눌러 BPM, 박자, 키를 바꾸세요.'),
    'ja': AiUiGuideText('テンポとキーはここです。', 'タップしてBPM、拍子、キーを変更します。'),
  },
  AiUiGuideCaption.playPause: {
    'en': AiUiGuideText('Play is here.', 'Tap to start or pause playback.'),
    'ko': AiUiGuideText('재생은 여기에 있어요.', '눌러 재생하거나 일시정지하세요.'),
    'ja': AiUiGuideText('再生はここです。', 'タップして再生または一時停止します。'),
  },
  AiUiGuideCaption.restart: {
    'en': AiUiGuideText('Restart is here.', 'Tap to jump back to the start.'),
    'ko': AiUiGuideText('처음으로 돌아가기는 여기에 있어요.', '눌러 시작 지점으로 이동하세요.'),
    'ja': AiUiGuideText('最初に戻すはここです。', 'タップして先頭に戻ります。'),
  },
  AiUiGuideCaption.timeline: {
    'en': AiUiGuideText(
      'The timeline is here.',
      'This is where your tracks and clips live.',
    ),
    'ko': AiUiGuideText('타임라인은 여기에 있어요.', '트랙과 클립이 있는 곳이에요.'),
    'ja': AiUiGuideText('タイムラインはここです。', 'トラックとクリップがある場所です。'),
  },
  AiUiGuideCaption.pianoRoll: {
    'en': AiUiGuideText(
      'The piano roll is here.',
      'Edit the notes in this window.',
    ),
    'ko': AiUiGuideText('피아노 롤은 여기에 있어요.', '이 창에서 노트를 편집하세요.'),
    'ja': AiUiGuideText('ピアノロールはここです。', 'この画面でノートを編集します。'),
  },
  AiUiGuideCaption.openMidi: {
    'en': AiUiGuideText(
      'Open a MIDI clip.',
      'Double-tap a MIDI clip on the timeline to edit its notes.',
    ),
    'ko': AiUiGuideText('MIDI 클립을 여세요.', '타임라인의 MIDI 클립을 두 번 눌러 노트를 편집하세요.'),
    'ja': AiUiGuideText('MIDIクリップを開きます。', 'タイムラインのMIDIクリップをダブルタップしてノートを編集します。'),
  },
  AiUiGuideCaption.trackMute: {
    'en': AiUiGuideText('Mute is here.', 'Tap M to silence this track.'),
    'ko': AiUiGuideText('음소거는 여기에 있어요.', 'M을 눌러 이 트랙을 끄세요.'),
    'ja': AiUiGuideText('ミュートはここです。', 'Mをタップしてこのトラックを無音にします。'),
  },
  AiUiGuideCaption.trackSolo: {
    'en': AiUiGuideText('Solo is here.', 'Tap S to hear only this track.'),
    'ko': AiUiGuideText('솔로는 여기에 있어요.', 'S를 눌러 이 트랙만 들으세요.'),
    'ja': AiUiGuideText('ソロはここです。', 'Sをタップしてこのトラックだけを聴きます。'),
  },
  AiUiGuideCaption.trackPan: {
    'en': AiUiGuideText(
      'Pan is here.',
      'Drag Pan to move the track left or right.',
    ),
    'ko': AiUiGuideText('팬은 여기에 있어요.', 'Pan을 드래그해 트랙을 왼쪽이나 오른쪽으로 옮기세요.'),
    'ja': AiUiGuideText('パンはここです。', 'Panをドラッグしてトラックを左右に動かします。'),
  },
  AiUiGuideCaption.masterVolume: {
    'en': AiUiGuideText(
      'Master volume is here.',
      'The slider sets how loud the whole mix is. Pan is the control beside it.',
    ),
    'ko': AiUiGuideText(
      '마스터 볼륨은 여기에 있어요.',
      '슬라이더가 전체 믹스의 크기를 바꿉니다. 옆의 Pan은 좌우를 옮깁니다.',
    ),
    'ja': AiUiGuideText(
      'マスター音量はここです。',
      'スライダーでミックス全体の大きさを変えます。横のPanは左右を動かします。',
    ),
  },
  AiUiGuideCaption.effectParameter: {
    'en': AiUiGuideText('This control is here.', 'Adjust it on the effect.'),
    'ko': AiUiGuideText('이 컨트롤은 여기에 있어요.', '이펙트에서 조절하세요.'),
    'ja': AiUiGuideText('このコントロールはここです。', 'エフェクト上で調整します。'),
  },
  AiUiGuideCaption.record: {
    'en': AiUiGuideText(
      'Record from here.',
      'Tap Record to start recording on the selected track.',
    ),
    'ko': AiUiGuideText('여기서 녹음해요.', '녹음을 눌러 선택한 트랙에 녹음을 시작하세요.'),
    'ja': AiUiGuideText('ここから録音します。', '録音をタップすると、選択中のトラックに録音を始めます。'),
  },
};

const Map<String, Map<String, String>> _kLabels = <String, Map<String, String>>{
  'tap_highlighted': {
    'en': 'Tap the highlighted control.',
    'ko': '강조된 컨트롤을 누르세요.',
    'ja': 'ハイライトされた操作をタップしてください。',
  },
  'got_it': {'en': 'Got it', 'ko': '확인', 'ja': 'OK'},
  'show_me_again': {'en': 'Show me again', 'ko': '다시 보기', 'ja': 'もう一度見る'},
};

String aiUiGuideLanguage(String languageCode) =>
    languageCode == 'ko' || languageCode == 'ja' ? languageCode : 'en';

AiUiGuideText aiUiGuideCaptionText(
  AiUiGuideCaption caption,
  String languageCode,
) {
  final byLanguage = _kCaptions[caption]!;
  return byLanguage[aiUiGuideLanguage(languageCode)] ?? byLanguage['en']!;
}

String aiUiGuideLabel(String key, String languageCode) {
  final byLanguage = _kLabels[key];
  return byLanguage?[aiUiGuideLanguage(languageCode)] ??
      byLanguage?['en'] ??
      key;
}
