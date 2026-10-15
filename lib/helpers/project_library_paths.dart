import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

// iOS may move an app's data container when installing an update. Only the
// sandbox prefix may change: retain the exact Documents/library-relative path.
final _iosLibrary = RegExp(
  r'^(?:/private)?/var/mobile/Containers/Data/Application/'
  r'[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}'
  r'/Documents/mixroom_projects(?=/|$)',
);

// Simulator installs can also replace the application container. Require the
// same user and simulated device; only the application UUID may differ.
final _simulatorLibrary = RegExp(
  r'^(/Users/[^/]+/Library/Developer/CoreSimulator/Devices/'
  r'[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}'
  r'/data/Containers/Data/Application/)'
  r'[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}'
  r'/Documents/mixroom_projects(?=/|$)',
);

String relocateIosLibraryPath(String stored, Directory library) {
  final current = p.normalize(library.absolute.path);
  var currentMatch = _iosLibrary.firstMatch(current);
  var previousMatch = _iosLibrary.firstMatch(stored);
  if (currentMatch == null) {
    currentMatch = _simulatorLibrary.firstMatch(current);
    previousMatch = _simulatorLibrary.firstMatch(stored);
    if (currentMatch?.group(1) != previousMatch?.group(1)) return stored;
  }
  if (currentMatch == null ||
      currentMatch.end != current.length ||
      previousMatch == null ||
      p.normalize(stored) != stored) {
    return stored;
  }
  final relocated = '$current${stored.substring(previousMatch.end)}';
  return p.isWithin(current, relocated) ? relocated : stored;
}

/// Resolve retained bookkeeping paths, never project content or permissions.
/// All existing identity, account, revision and filesystem checks still run.
dynamic decodeProjectLibraryMetadata(String source, Directory library) {
  dynamic visit(dynamic value) {
    if (value is List) return value.map(visit).toList();
    if (value is Map) {
      return <String, dynamic>{
        for (final entry in value.entries)
          entry.key as String:
              {'directory', 'bundle', 'target'}.contains(entry.key) &&
                  entry.value is String
              ? relocateIosLibraryPath(entry.value as String, library)
              : visit(entry.value),
      };
    }
    return value;
  }

  return visit(jsonDecode(source));
}
