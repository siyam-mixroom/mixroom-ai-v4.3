import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mixroom/helpers/project_bundle_archive.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory root;
  late Directory staging;
  late Map<String, String> paths;

  setUp(() {
    root = Directory.systemTemp.createTempSync('bundle-archive-test-');
    staging = Directory(p.join(root.path, 'staging'))..createSync();
    paths = {
      'staging': staging.path,
      'output': p.join(root.path, 'project.mixroom'),
      'compatibility': 'compatibility',
    };
  });
  tearDown(() => root.deleteSync(recursive: true));

  void write(String path, List<int> bytes) {
    final file = File(p.join(staging.path, path));
    file.parent.createSync(recursive: true);
    file.writeAsBytesSync(bytes);
  }

  test(
    'preserves media, undo sources, compatibility and embedded comments',
    () {
      final random = Random(198);
      final files = <String, List<int>>{
        'project.json': utf8.encode(
          '{"tracks":[], "undoHistory":{"kept":true}}',
        ),
        'meta.json': utf8.encode(
          '{"bundleVersion":2,"audioMode":"preserveAsIs"}',
        ),
        'audio/한국어.wav': List.generate(
          3 * 1024 * 1024 + 17,
          (_) => random.nextInt(256),
        ),
        'audio/deleted-but-undoable.flac': [1, 4, 9, 16],
        'audio/empty.wav': [],
        'audio/takes/nested.wav': [2, 3, 5, 7],
        for (final extension in ['flac', 'mp3', 'm4a', 'aac', 'ogg', 'MP3'])
          'audio/takes/${extension == 'MP3' ? 'uppercase' : extension}-encoded.$extension': List.generate(
            128 * 1024 + 17,
            (_) => random.nextInt(256),
          ),
        'compatibility/projection.json': utf8.encode('{"version":2}'),
        'compatibility/audio/portable.wav': List.filled(100000, 7),
      };
      files.forEach(write);
      final comments = {'schemaVersion': 1, 'text': 'English ↔ 한국어 🎵'};
      write('comments.json', utf8.encode(jsonEncode(comments)));
      write('ignored.txt', [99]);
      final result = writeProjectBundleArchive(paths);
      final zip = ZipDecoder().decodeBytes(File(result).readAsBytesSync());
      expect(zip.files.map((entry) => entry.name).toSet(), files.keys.toSet());
      for (final entry in zip.files) {
        final expected = entry.name == 'meta.json'
            ? utf8.encode(
                jsonEncode({
                  ...jsonDecode(utf8.decode(files['meta.json']!)) as Map,
                  'projectComments': comments,
                }),
              )
            : files[entry.name]!;
        expect(entry.content, orderedEquals(expected), reason: entry.name);
        expect(entry.size, expected.length, reason: entry.name);
        expect(entry.crc32, getCrc32(expected), reason: entry.name);
        final storedAudio = {'.flac', '.mp3', '.m4a', '.aac', '.ogg'}
            .contains(p.extension(entry.name).toLowerCase());
        expect(
          entry.compression,
          storedAudio ? CompressionType.none : CompressionType.deflate,
        );
      }
      expect(
        File(p.join(staging.path, 'meta.json')).readAsBytesSync(),
        files['meta.json'],
      );
      expect(root.listSync().whereType<Directory>().length, 1);
    },
  );

  test('failed packaging cleans temporary files and allows a clean retry', () {
    write('project.json', utf8.encode('{"version":2}'));
    // Fail after writing the first entry, as an I/O failure would.
    expect(
      () => writeProjectBundleArchive(paths),
      throwsA(isA<FileSystemException>()),
    );
    expect(File(paths['output']!).existsSync(), isFalse);
    expect(root.listSync().whereType<Directory>().length, 1);
    write('meta.json', utf8.encode('{"bundleVersion":2}'));
    final result = writeProjectBundleArchive(paths);
    final archive = ZipDecoder().decodeBytes(File(result).readAsBytesSync());
    expect(archive.files.map((entry) => entry.name), [
      'project.json',
      'meta.json',
    ]);
  });
}
