// Run with: dart run tool/test_project_bundle_memory.dart [input MiB] [extension]
// Process isolation keeps Flutter/test-runner allocations out of the peak.
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:mixroom/helpers/project_bundle_archive.dart';

void main(List<String> args) {
  final root = Directory.systemTemp.createTempSync('bundle-memory-test-');
  try {
    final staging = Directory('${root.path}/staging')..createSync();
    Directory('${staging.path}/audio').createSync();
    File('${staging.path}/project.json').writeAsStringSync('{}');
    File('${staging.path}/meta.json').writeAsStringSync('{}');
    final random = Random(198);
    // A chunk larger than deflate's window avoids an unrealistically tiny ZIP.
    final chunk = Uint8List.fromList(
      List.generate(64 * 1024, (_) => random.nextInt(256)),
    );
    final inputMiB = args.isEmpty ? 128 : int.parse(args.first);
    final extension = args.length > 1 ? args[1] : 'wav';
    final media = File('${staging.path}/audio/fixture.$extension');
    final handle = media.openSync(mode: FileMode.write);
    try {
      for (var i = 0; i < inputMiB * 16; i++) {
        handle.writeFromSync(chunk);
      }
    } finally {
      handle.closeSync();
    }
    final before = ProcessInfo.currentRss;
    final clock = Stopwatch()..start();
    final result = writeProjectBundleArchive({
      'staging': staging.path,
      'output': '${root.path}/fixture.mixroom',
      'compatibility': 'compatibility',
    });
    final peakGrowth = ProcessInfo.maxRss - before;
    stdout.writeln(
      jsonEncode({
        'inputMiB': inputMiB,
        'extension': extension,
        'zipBytes': File(result).lengthSync(),
        'rssBeforeBytes': before,
        'peakRssBytes': ProcessInfo.maxRss,
        'peakGrowthBytes': peakGrowth,
        'elapsedMs': clock.elapsedMilliseconds,
      }),
    );
    if (peakGrowth > 96 * 1024 * 1024) {
      throw StateError('Bundle compression exceeded the 96 MiB memory budget');
    }
  } finally {
    root.deleteSync(recursive: true);
  }
}
