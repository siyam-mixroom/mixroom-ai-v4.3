import 'package:flutter_test/flutter_test.dart';
import 'package:mixroom/screens/audio_editor.dart';

void main() {
  test('plan-limit and missing-asset notices identify the actual issue', () {
    for (final title in [
      'Project exceeds Free track limit',
      'Missing Instrument Plugin',
      'Missing Audio',
    ]) {
      final message = audioEditorProjectOpeningNotice([title]);
      expect(message, contains(title));
      expect(message, contains('Project Settings'));
      expect(message.toLowerCase(), isNot(contains('recovery')));
    }
  });

  test('actual backup recovery retains its specific explanation', () {
    expect(audioEditorProjectOpeningNotice(['Recovered Project Backup']),
        contains('Recovered Project Backup'));
  });

  test('multiple notices use neutral loading wording', () {
    expect(audioEditorProjectOpeningNotice(['Missing Audio', 'Missing Plugin']),
        'Project opened with 2 loading notices. See Project Settings for details.');
    expect(audioEditorProjectOpeningNotice([]), isEmpty);
  });
}
