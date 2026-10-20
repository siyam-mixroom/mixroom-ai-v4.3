import 'dart:io';

/// Bytes occupied by this device copy, including saved versions and media.
/// Links are excluded so a project cannot include files outside its directory.
Future<int?> projectStorageSize(Directory directory) async {
  try {
    var bytes = 0;
    await for (final entry in directory.list(recursive: true, followLinks: false)) {
      if (entry is File) bytes += await entry.length();
    }
    return bytes;
  } on FileSystemException {
    return null;
  }
}
