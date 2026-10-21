import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mixroom/helpers/audio_project_persistence.dart';
import 'package:mixroom/helpers/microphone_settings_return.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test(
    'permission restart returns to the project with its saved edits, once',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'mic-settings-return-',
      );
      addTearDown(() => directory.delete(recursive: true));
      final persistence = JsonAudioProjectPersistence();
      final autosave = AutosaveCoordinator(
        performSave: () => persistence.saveProjectState(
          projectDir: directory,
          projectState: {
            'name': 'Current mix',
            'tempo': 123,
            'tracks': [
              {'fileName': 'vocal.wav'},
            ],
          },
          mode: AudioProjectSaveMode.autosave,
        ),
      );
      addTearDown(autosave.dispose);
      autosave.markDirty();
      await autosave.flush();
      final first = MicrophoneSettingsReturn(processToken: 'first');
      await first.remember(accountId: 'owner', projectPath: directory.path);

      final relaunched = MicrophoneSettingsReturn(processToken: 'relaunched');
      final path = await relaunched.consumeAfterRestart('owner');
      expect(path, directory.path);
      final saved = await persistence.loadProjectState(Directory(path!));
      expect(saved.projectState['tempo'], 123);
      expect(saved.projectState['tracks'], [
        {'fileName': 'vocal.wav'},
      ]);
      expect(await relaunched.consumeAfterRestart('owner'), isNull);
    },
  );

  test(
    'a surviving process does not open a second editor or consume the handoff',
    () async {
      final first = MicrophoneSettingsReturn(processToken: 'first');
      await first.remember(
        accountId: 'owner',
        projectPath: '/projects/current',
      );
      expect(await first.consumeAfterRestart('owner'), isNull);
      expect(
        await MicrophoneSettingsReturn(processToken: 'next')
            .consumeAfterRestart('owner'),
        '/projects/current',
      );
    },
  );

  test(
    'a cancelled Settings handoff does not reopen the project',
    () async {
      final first = MicrophoneSettingsReturn(processToken: 'first');
      final token = await first.remember(
        accountId: 'owner',
        projectPath: '/projects/current',
      );
      await first.cancel(token);
      expect(
        await MicrophoneSettingsReturn(processToken: 'next')
            .consumeAfterRestart('owner'),
        isNull,
      );
    },
  );

  test(
    'late cleanup cannot cancel a newer Settings visit to the same project',
    () async {
      final first = MicrophoneSettingsReturn(processToken: 'first');
      final old = await first.remember(
        accountId: 'owner',
        projectPath: '/projects/current',
      );
      await first.remember(
        accountId: 'owner',
        projectPath: '/projects/current',
      );
      await first.cancel(old);
      expect(
        await MicrophoneSettingsReturn(processToken: 'next')
            .consumeAfterRestart('owner'),
        '/projects/current',
      );
    },
  );

  test('a different signed-in account cannot restore the project', () async {
    await MicrophoneSettingsReturn(processToken: 'first')
        .remember(accountId: 'owner', projectPath: '/projects/current');
    final relaunched = MicrophoneSettingsReturn(processToken: 'next');
    expect(await relaunched.consumeAfterRestart('other'), isNull);
    expect(await relaunched.consumeAfterRestart('owner'), isNull);
  });

  for (final invalid in <Object>['{broken', true, '{}', 'null']) {
    test('malformed handoff is discarded: $invalid', () async {
      SharedPreferences.setMockInitialValues({
        MicrophoneSettingsReturn.preferenceKey: invalid,
      });
      expect(
        await MicrophoneSettingsReturn(processToken: 'next')
            .consumeAfterRestart('owner'),
        isNull,
      );
      expect(
        (await SharedPreferences.getInstance()).containsKey(
          MicrophoneSettingsReturn.preferenceKey,
        ),
        isFalse,
      );
    });
  }
}
