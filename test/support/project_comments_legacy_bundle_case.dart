// Executed unchanged inside older source trees by the compatibility runner.
// This exercises source contracts with installed dependencies, not released UI.
import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mixroom/helpers/project_manager.dart';
// ignore: depend_on_referenced_packages
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

class _Paths extends PathProviderPlatform {
  _Paths(this.root);
  final String root;
  @override
  Future<String?> getTemporaryPath() async => '$root/tmp';
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const root = String.fromEnvironment('PRO11_BUNDLE_COMPAT_ROOT');
  const reader = String.fromEnvironment('PRO11_BUNDLE_COMPAT_READER');
  test(
    'older reader rejects sidecar, accepts metadata and re-exports music',
    () async {
      final paths = PathProviderPlatform.instance;
      PathProviderPlatform.instance = _Paths('$root/$reader');
      await Directory('$root/$reader/tmp').create(recursive: true);
      ProjectManager.setRootDirectoryForTesting(
        Directory('$root/$reader/library'),
      );
      addTearDown(() {
        PathProviderPlatform.instance = paths;
        ProjectManager.setRootDirectoryForTesting(null);
      });
      for (final name in ['new', 'legacy']) {
        final original = jsonDecode(
          await File('$root/$name-music.json').readAsString(),
        );
        await expectLater(
          ProjectBundleImport.importMixroomBundle(
            bundleFile: File('$root/$name-sidecar.mixroom'),
            audioStrategy: ImportAudioStrategy.keepAsBundled,
          ),
          throwsA(
            isA<Exception>().having(
              (e) => e.toString(),
              'legacy rejection',
              contains('unsupported files'),
            ),
          ),
        );
        final imported = await ProjectBundleImport.importMixroomBundle(
          bundleFile: File('$root/$name-current.mixroom'),
          audioStrategy: ImportAudioStrategy.keepAsBundled,
        );
        final project = await ProjectManager.readProjectJson(imported);
        expect(project['tracks'], original['tracks']);
        expect(project['tempoBpm'], original['tempoBpm']);
        expect(
          await File('${imported.path}/audio/tone.wav').readAsBytes(),
          await File('$root/tone.wav').readAsBytes(),
        );
        expect(await File('${imported.path}/comments.json').exists(), false);
        project['tempoBpm'] = 137;
        await ProjectManager.writeProjectJson(imported, project);
        final exported = File(
          await ProjectBundle.exportMixroomBundle(
            projectDir: imported,
            audioMode: BundleAudioMode.preserveAsIs,
          ),
        );
        final archive = ZipDecoder().decodeBytes(await exported.readAsBytes());
        expect(archive.findFile('comments.json'), isNull);
        final metadata = jsonDecode(
          utf8.decode(archive.findFile('meta.json')!.content),
        );
        expect((metadata as Map).containsKey('projectComments'), false);
        await exported.copy('$root/$reader/$name-older.mixroom');
      }
    },
    skip: root.isEmpty,
  );
}
