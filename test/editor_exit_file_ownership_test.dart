import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mixroom/helpers/project_file_operations.dart';
import 'package:mixroom/helpers/project_manager.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root, directory;
  setUp(() async {
    root = await Directory.systemTemp.createTemp('pro178-ownership-');
    ProjectManager.setRootDirectoryForTesting(root);
    directory = await Directory('${root.path}/Original').create();
    await File('${directory.path}/project.json').writeAsString(
      jsonEncode({'projectId': 'one', 'name': 'Original', 'tempoBpm': 120}),
    );
  });
  tearDown(() async {
    ProjectManager.setRootDirectoryForTesting(null);
    await root.delete(recursive: true);
  });

  test(
    'Rename waits for the outgoing checkpoint and retains its latest edit',
    () async {
      final saved = Completer<void>();
      ProjectFileOperations.retainBackgroundSave(directory, saved.future);
      var renamed = false;
      final rename = ProjectManager.renameProject(directory, 'Renamed').then((
        dir,
      ) {
        renamed = true;
        return dir;
      });
      await Future<void>.delayed(Duration.zero);
      expect(renamed, false);
      // The existing writer must remain able to complete its own checkpoint.
      await ProjectManager.writeProjectJson(directory, {
        'projectId': 'one',
        'name': 'Original',
        'tempoBpm': 143,
      });
      saved.complete();
      final target = await rename;
      expect((await ProjectManager.readProjectJson(target))['tempoBpm'], 143);
    },
  );

  test(
    'Delete waits until the background save releases its directory',
    () async {
      final saved = Completer<void>();
      ProjectFileOperations.retainBackgroundSave(directory, saved.future);
      var deleted = false;
      final remove = ProjectManager.deleteProject(directory).then((_) {
        deleted = true;
      });
      await Future<void>.delayed(Duration.zero);
      expect(deleted, false);
      expect(await directory.exists(), true);
      saved.complete();
      await remove;
      expect(await directory.exists(), false);
    },
  );

  test(
    'Duplicate reads the completed checkpoint instead of the older primary',
    () async {
      final saved = Completer<void>();
      ProjectFileOperations.retainBackgroundSave(directory, saved.future);
      var copied = false;
      final copy = ProjectManager.duplicateProject(directory).then((dir) {
        copied = true;
        return dir;
      });
      await Future<void>.delayed(Duration.zero);
      expect(copied, false);
      await ProjectManager.writeProjectJson(directory, {
        'projectId': 'one',
        'name': 'Original',
        'tempoBpm': 147,
      });
      saved.complete();
      expect(
        (await ProjectManager.readProjectJson(await copy))['tempoBpm'],
        147,
      );
    },
  );
}
