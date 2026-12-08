import 'dart:io';

import 'package:mixroom/helpers/general_midi_bank.dart';
import 'package:path/path.dart' as p;

const releaseAssetDirectory = 'assets/general_midi';

/// A built Flutter asset directory retains paths relative to its project root.
/// Run against the project first and then against the signed candidate bundle.
Future<void> checkMidiReleaseAssets(
  Directory root,
  Iterable<GeneralMidiBankDescriptor> approved, {
  Set<String>? bundledPaths,
}) async {
  if (!await root.exists()) {
    throw FileSystemException('Asset directory is unavailable.', root.path);
  }
  final registered = <String>{};
  final scratch = await Directory.systemTemp.createTemp('mixroom-gm-release-');
  try {
    final store = GeneralMidiBankStore(scratch);
    for (final bank in approved) {
      final asset = bank.releaseAsset;
      final notice = bank.releaseNoticeAsset;
      if (asset == null ||
          notice == null ||
          bank.licenseReference.trim().isEmpty ||
          bank.attributionReference.trim().isEmpty ||
          !asset.endsWith('.${bank.format.name}') ||
          !registered.add(asset) ||
          !registered.add(notice)) {
        throw const FormatException(
          'Incomplete or duplicate release bank metadata.',
        );
      }
      for (final path in [asset, notice]) {
        if (!path.startsWith('$releaseAssetDirectory/') ||
            p.posix.normalize(path) != path ||
            path.contains('\\') ||
            bundledPaths != null &&
                !bundledPaths.contains(path) &&
                !bundledPaths.contains('${p.posix.dirname(path)}/')) {
          throw FormatException('Missing release asset declaration for $path.');
        }
      }
      final bankFile = File(p.join(root.path, asset));
      final noticeFile = File(p.join(root.path, notice));
      if (await noticeFile.length() > 256 * 1024) {
        throw const FormatException(
          'The General MIDI notice exceeds its size limit.',
        );
      }
      bank.verifyReleaseNotice(await noticeFile.readAsBytes());
      await store.obtain(bank, openSource: bankFile.openRead);
    }
    final directory = Directory(p.join(root.path, releaseAssetDirectory));
    if (await directory.exists()) {
      await for (final item in directory.list(
        recursive: true,
        followLinks: false,
      )) {
        if (item is Directory) continue;
        final asset = p.split(p.relative(item.path, from: root.path)).join('/');
        if (item is Link || !registered.contains(asset)) {
          throw FormatException(
            'Unexpected General MIDI release asset $asset.',
          );
        }
      }
    }
  } finally {
    await scratch.delete(recursive: true);
  }
}

Future<void> main(List<String> args) async {
  if (args.length > 1) {
    stderr.writeln(
      'Usage: dart run tool/check_midi_release_assets.dart [flutter_assets_directory]',
    );
    exitCode = 64;
    return;
  }
  try {
    final yaml = await File('pubspec.yaml').readAsLines();
    final declared = {
      for (final line in yaml)
        if (line.trimLeft().startsWith('- $releaseAssetDirectory/'))
          line.trim().substring(2).split(' #').first.trim(),
    };
    await checkMidiReleaseAssets(
      Directory.current,
      GeneralMidiBankDescriptor.approvedForRelease,
      bundledPaths: declared,
    );
    if (args.isNotEmpty) {
      if (!await File(p.join(args.single, 'AssetManifest.bin')).exists()) {
        throw const FormatException('Pass a built Flutter asset directory.');
      }
      await checkMidiReleaseAssets(
        Directory(args.single),
        GeneralMidiBankDescriptor.approvedForRelease,
      );
    }
    stdout.writeln('General MIDI release assets and notices verified.');
  } catch (error) {
    stderr.writeln(error);
    exitCode = 1;
  }
}
