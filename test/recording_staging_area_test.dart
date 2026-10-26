import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mixroom/helpers/recording_staging_area.dart';

void main() {
  test(
    'prepared files stay outside projects and are removed with their lease',
    () async {
      final root = await Directory.systemTemp.createTemp('pro39-staging-test-');
      addTearDown(() => root.delete(recursive: true));
      final area = await RecordingStagingArea.create(
        'editor',
        baseDirectory: root,
      );
      final wav = File('${area.directory.path}/unused.wav');
      await wav.writeAsBytes([82, 73, 70, 70]);
      expect(await wav.exists(), isTrue);
      await area.dispose();
      expect(await area.directory.exists(), isFalse);
    },
  );

  test(
    'startup cleans an orphan while preserving another editor in this process',
    () async {
      final root = await Directory.systemTemp.createTemp('pro39-orphan-test-');
      addTearDown(() => root.delete(recursive: true));
      final orphan = await Directory('${root.path}/999999999_old-editor')
          .create();
      await File('${orphan.path}/unused.wav').writeAsBytes([0]);
      final first = await RecordingStagingArea.create(
        'first',
        baseDirectory: root,
      );
      final second = await RecordingStagingArea.create(
        'second',
        baseDirectory: root,
      );
      expect(await orphan.exists(), isFalse);
      expect(await first.directory.exists(), isTrue);
      await second.dispose();
      expect(await first.directory.exists(), isTrue);
      await first.dispose();
    },
  );
}
