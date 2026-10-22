import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mixroom/helpers/audio_file_analysis.dart';
import 'package:mixroom/helpers/authenticated_cloud_download.dart';
import 'package:mixroom/helpers/cloud_project_import_context.dart';
import 'package:mixroom/helpers/project_compatibility_service.dart';
import 'package:mixroom/helpers/project_manager.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/cloud_bundle_fixture.dart';
import 'support/cloud_download_fixture.dart';
import 'support/fake_ffmpeg_kit.dart';

class _Paths extends PathProviderPlatform {
  _Paths(this.root);
  final Directory root;
  @override
  Future<String?> getTemporaryPath() async => root.path;
  @override
  Future<String?> getApplicationDocumentsPath() async => root.path;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  // Optionally exercise bytes produced by the native renderer, without storing
  // installed-plugin output or private project state in the repository.
  const nativeRender = String.fromEnvironment('COMPATIBILITY_RENDER_WAV');
  for (final role in ['viewer', 'editor']) {
    test('$role keeps audible frozen PCM through import and cached update', () async {
      final root = await Directory.systemTemp.createTemp('compatible_pcm_');
      final originalPaths = PathProviderPlatform.instance;
      PathProviderPlatform.instance = _Paths(root);
      SharedPreferences.setMockInitialValues({});
      final ffmpeg = FakeFfmpegKit(
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger,
      )..install();
      final auth = downloadAuth();
      final operation = CloudDownloadOperation(auth);
      try {
        final source = await ProjectManager.createNewProjectDir(name: 'Synth');
        final json = await ProjectManager.readProjectJson(source);
        json['rows'] = [
          {
            'rowId': 1,
            'kind': 'instrument',
            'name': 'External synth',
            'instrumentId': '/test/synth.vst3',
            'instrumentName': 'External synth',
          },
        ];
        json['tracks'] = [
          {
            'clipId': 'midi-1',
            'clipType': 'midi',
            'rowIndex': 0,
            'rowId': 1,
            'fileName': 'unrendered-midi.wav',
            'instrumentId': '/test/synth.vst3',
            'instrumentOrigin': 'third_party',
            'instrumentName': 'External synth',
            'offset': 1.5,
            'trimStartMs': 0,
            'trimEndMs': 1000,
            'gain': 2.0,
            'sourceTempoBpm': 120.0,
            'midiNotes': [
              {
                'pitch': 60,
                'startBeat': 0.0,
                'lengthBeats': 2.0,
                'velocity': 0.8,
              },
            ],
          },
        ];
        await ProjectManager.writeProjectJson(source, json);
        const relative = 'compatibility/audio/frozen_row_0.wav';
        final audio = File(p.join(source.path, relative));
        await audio.parent.create(recursive: true);
        final initialBytes = nativeRender.isEmpty
            ? cloudToneWav(duration: const Duration(seconds: 1))
            : await File(nativeRender).readAsBytes();

        Future<File> prepare(Uint8List bytes, int revision) async {
          await audio.writeAsBytes(bytes, flush: true);
          final dependencies = ProjectCompatibilityService.inspect(json)
              .dependencies;
          expect(dependencies, isNotEmpty);
          await ProjectCompatibilityService.writeCompatibleCopy(
            projectDir: source,
            sourceProject: json,
            artifacts: [
              for (final dep in dependencies)
                ProjectCompatibilityArtifact(
                  dependencyKey: dep.key,
                  fileName: relative,
                  fingerprint: ProjectCompatibilityService.artifactFingerprint(
                    json,
                    dep,
                  ),
                  replacementRows: const [0],
                  trackJson: const {
                    'clipId': 'frozen-0',
                    'clipType': 'audio',
                    'rowIndex': 0,
                    'rowId': 1,
                    'fileName': relative,
                    'offset': 1.5,
                    'trimStartMs': 0,
                    'gain': 2.0,
                  },
                ),
            ],
          );
          return File(
            await ProjectBundle.exportMixroomBundle(
              projectDir: source,
              audioMode: BundleAudioMode.preserveAsIs,
              outputDirectory: await Directory(
                p.join(root.path, 'bundle_$revision'),
              ).create(recursive: true),
            ),
          );
        }

        CloudProjectImportContext context(File bundle, int revision) =>
            CloudProjectImportContext(
              operation: operation,
              verified: VerifiedCloudDownload(
                accountId: operation.accountId,
                ownerId: 'creator',
                groupId: 'group',
                projectId: 'project',
                role: role,
                revision: revision,
                sizeBytes: bundle.lengthSync(),
                contentMd5: base64Encode(
                  md5.convert(bundle.readAsBytesSync()).bytes,
                ),
                etag: 'revision-$revision',
              ),
            );

        Future<void> verify(Directory imported, Uint8List expected) async {
          final canonical = await ProjectManager.readProjectJson(imported);
          expect((canonical['tracks'] as List).single['clipType'], 'midi');
          expect(canonical['cloudDocumentRevision'], isPositive);
          expect(await ProjectCompatibilityService.isCurrent(imported), isTrue);
          final opened = await ProjectCompatibilityService.resolveForOpen(
            projectDir: imported,
            sourceProject: canonical,
            canHostExternalPlugins: false,
            hasPlugin: (_) => false,
          );
          expect(opened.usingCompatibleAudio, isTrue);
          expect(opened.playableOnThisDevice, isTrue);
          final track = (opened.projectState['tracks'] as List).single as Map;
          expect(track['clipType'], 'audio');
          expect(track['offset'], 1.5);
          expect(track['midiNotes'], isEmpty);
          final bytes = await File(
            p.join(imported.path, track['fileName'] as String),
          ).readAsBytes();
          expect(sha256.convert(bytes), sha256.convert(expected));
          final samples = AudioFileAnalysis.parseWavBytes(bytes)
              .decodeNormalizedChannels()
              .expand((channel) => channel)
              .toList();
          expect(samples, isNotEmpty);
          expect(samples.every((sample) => sample.isFinite), isTrue);
          final rmsSquared =
              samples.fold<double>(0, (sum, sample) => sum + sample * sample) /
              samples.length;
          expect(rmsSquared, greaterThan(0.000001));
        }

        final first = await prepare(initialBytes, 1);
        final imported = await ProjectBundleImport.importMixroomBundle(
          bundleFile: first,
          audioStrategy: ImportAudioStrategy.keepAsBundled,
          cloudContext: context(first, 1),
          managedCacheRoot: Directory(p.join(root.path, 'cache')),
        );
        await verify(imported, initialBytes);
        // A shorter replacement must replace cached audio, never reuse the old
        // stem or retain its trailing samples.
        final nextBytes = cloudToneWav(
          duration: const Duration(milliseconds: 100),
          frequencyHz: 880,
        );
        final second = await prepare(nextBytes, 2);
        await ProjectBundleImport.updateProjectFromMixroomBundle(
          projectDir: imported,
          bundleFile: second,
          audioStrategy: ImportAudioStrategy.keepAsBundled,
          cloudContext: context(second, 2),
        );
        await verify(imported, nextBytes);
        expect(
          (await ProjectManager.readProjectJson(
            imported,
          ))['cloudDocumentRevision'],
          2,
        );
      } finally {
        auth.dispose();
        ffmpeg.uninstall();
        PathProviderPlatform.instance = originalPaths;
        await root.delete(recursive: true);
      }
    });
  }
}
