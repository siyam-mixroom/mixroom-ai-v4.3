import 'dart:io';

import 'package:mixroom/helpers/cloud_project_asset_index.dart';
import 'package:mixroom/helpers/project_compatibility_service.dart';

// Full content verification remains the default for imports and destructive
// operations. Publication may reuse digests of unchanged local files.
Future<String> cloudProjectAssetsFingerprint(
  Directory directory, {
  bool includeCompatibility = false,
  Directory? audioDirectory,
  bool useCache = false,
  bool recordBaseline = false,
}) async {
  final index = await CloudProjectAssetIndex.read(
    directory,
    includeCompatibility:
        includeCompatibility ||
        await ProjectCompatibilityService.isCurrent(directory),
    audioDirectory: audioDirectory,
  );
  final fingerprint = await index.fingerprint(useCache: useCache);
  if (recordBaseline && includeCompatibility && audioDirectory == null) {
    await index.saveBaseline(fingerprint);
  }
  return fingerprint;
}
