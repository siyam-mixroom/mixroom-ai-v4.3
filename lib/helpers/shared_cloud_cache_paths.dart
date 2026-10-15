import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

/// Location classifies a cache as protected; it never grants permission.
class SharedCloudCachePaths {
  static const containerName = '.shared_cloud_cache_v1';
  static final _accountPattern = RegExp(r'^[a-f0-9]{64}$');

  static Directory container(Directory library) =>
      Directory(p.join(library.path, containerName));

  static Directory accountRoot(Directory library, String account) => Directory(
    p.join(
      container(library).path,
      sha256.convert(utf8.encode(account)).toString(),
    ),
  );

  static bool isManaged(Directory directory) {
    final parts = p.split(p.normalize(directory.absolute.path));
    return parts.length >= 3 &&
        parts[parts.length - 3] == containerName &&
        _accountPattern.hasMatch(parts[parts.length - 2]);
  }

  static bool belongsToAccount(Directory directory, String account) =>
      account.isNotEmpty &&
      isManaged(directory) &&
      p.basename(directory.parent.path) ==
          sha256.convert(utf8.encode(account)).toString();

  static Future<List<Directory>> projectDirectories(
    Directory library, {
    bool synchronousIo = false,
  }) async {
    final root = container(library);
    if (!(synchronousIo ? root.existsSync() : await root.exists())) return [];
    final projects = <Directory>[];
    final accounts = synchronousIo
        ? root.listSync(followLinks: false)
        : await root.list(followLinks: false).toList();
    for (final account in accounts) {
      if (account is! Directory ||
          !_accountPattern.hasMatch(p.basename(account.path))) {
        continue;
      }
      final children = synchronousIo
          ? account.listSync(followLinks: false)
          : await account.list(followLinks: false).toList();
      for (final project in children) {
        if (project is Directory) projects.add(project);
      }
    }
    return projects;
  }
}
