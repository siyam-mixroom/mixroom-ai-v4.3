import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mixroom/ai/ai_library_scanner.dart';

void main() {
  const extensions = <String>{'.wav', '.mp3'};

  test(
    'reads nested audio, filters, sorts, and does not follow links',
    () async {
      final root = await Directory.systemTemp.createTemp('ai_library_scan_');
      addTearDown(() => root.delete(recursive: true));
      final nested = await Directory('${root.path}/kit').create();
      await File('${root.path}/z.MP3').writeAsString('audio');
      await File('${nested.path}/a.wav').writeAsString('audio');
      await File('${root.path}/notes.txt').writeAsString('text');
      if (!Platform.isWindows) {
        await Link('${root.path}/linked.wav').create('${nested.path}/a.wav');
      }
      final result = await scanAiLibraryAudioRoot(
        root.path,
        audioExtensions: extensions,
      );
      expect(result.available, isTrue);
      expect(result.entries, ['kit/a.wav', 'z.MP3']);
    },
  );

  test('distinguishes a readable empty folder from a missing folder', () async {
    final root = await Directory.systemTemp.createTemp('ai_library_empty_');
    addTearDown(() => root.delete(recursive: true));
    final empty = await scanAiLibraryAudioRoot(
      root.path,
      audioExtensions: extensions,
    );
    final missing = await scanAiLibraryAudioRoot(
      '${root.path}/missing',
      audioExtensions: extensions,
    );
    expect(empty.available, isTrue);
    expect(empty.entries, isEmpty);
    expect(missing.available, isFalse);
    expect(missing.entries, isEmpty);
  });

  test('contains filesystem failures during existence checks', () async {
    final result = await scanAiLibraryAudioRoot(
      '/samples',
      audioExtensions: extensions,
      directoryExists: (_) async => throw const FileSystemException('denied'),
    );
    expect(result.available, isFalse);
    expect(result.entries, isEmpty);
  });

  test(
    'contains both synchronous listing failures and stream failures',
    () async {
      for (final reader in <Stream<FileSystemEntity> Function(Directory)>[
        (_) => throw const FileSystemException('revoked'),
        (_) => Stream<FileSystemEntity>.error(
          const FileSystemException('disappeared'),
        ),
        (_) async* {
          yield File('/samples/kick.wav');
          throw const FileSystemException('unreadable descendant');
        },
      ]) {
        final result = await scanAiLibraryAudioRoot(
          '/samples',
          audioExtensions: extensions,
          directoryExists: (_) async => true,
          listDirectory: reader,
        );
        expect(result.available, isFalse);
        expect(
          result.entries,
          isEmpty,
          reason: 'Discard partial root contents',
        );
      }
    },
  );

  test(
    'a broken root does not prevent later healthy roots from scanning',
    () async {
      final results = <AiLibraryRootScanResult>[];
      for (final root in ['/before', '/broken', '/after']) {
        results.add(
          await scanAiLibraryAudioRoot(
            root,
            audioExtensions: extensions,
            directoryExists: (_) async => true,
            listDirectory: (directory) => directory.path == '/broken'
                ? Stream.error(const FileSystemException('denied'))
                : Stream.value(File('${directory.path}/kick.wav')),
          ),
        );
      }
      expect(results.map((r) => r.available), [true, false, true]);
      expect(results.first.entries, ['kick.wav']);
      expect(results.last.entries, ['kick.wav']);
    },
  );

  test('does not suppress programming errors', () async {
    await expectLater(
      scanAiLibraryAudioRoot(
        '/samples',
        audioExtensions: extensions,
        directoryExists: (_) async => throw StateError('bug'),
      ),
      throwsStateError,
    );
  });
}
