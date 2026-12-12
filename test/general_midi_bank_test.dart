import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mixroom/helpers/general_midi_bank.dart';
import 'package:path/path.dart' as p;

import '../tool/check_midi_release_assets.dart';

Uint8List _fixture(int revision, {bool complete = true}) {
  List<int> chunk(String tag, List<int> data) {
    final size = ByteData(4)..setUint32(0, data.length, Endian.little);
    return [
      ...ascii.encode(tag),
      ...size.buffer.asUint8List(),
      ...data,
      if (data.length.isOdd) 0,
    ];
  }

  return Uint8List.fromList(
    chunk('RIFF', [
      ...ascii.encode('sfbk'),
      ...chunk('LIST', [...ascii.encode('INFO'), revision]),
      ...chunk('LIST', ascii.encode('sdta')),
      if (complete) ...chunk('LIST', ascii.encode('pdta')),
    ]),
  );
}

GeneralMidiBankDescriptor _describe(
  Uint8List bytes, {
  int renderer = 1,
  String? digest,
}) => GeneralMidiBankDescriptor(
  id: 'synthetic',
  version: 'test',
  sha256Digest: digest ?? sha256.convert(bytes).toString(),
  size: bytes.length,
  format: GeneralMidiBankFormat.sf2,
  rendererVersion: renderer,
  licenseReference: 'Original test fixture',
  attributionReference: 'Mixroom',
);

void main() {
  late Directory directory;
  late GeneralMidiBankStore store;
  final first = _fixture(1);
  final second = _fixture(2);
  final bank = _describe(first);
  final newer = _describe(second);

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('mixroom-bank-test-');
    store = GeneralMidiBankStore(directory);
  });

  tearDown(() => directory.delete(recursive: true));

  test('all 128 standard programs and the drum kit have unique stable picker identities', () {
    final patches = ComposerGmPatch.palette;
    expect(
      patches.take(128).map((p) => p.program),
      List.generate(128, (i) => i),
    );
    expect(patches.map((p) => p.id).toSet(), hasLength(129));
    expect(patches.take(128).map((p) => p.family).toSet(), hasLength(16));
    expect(patches.last.drums, isTrue);
    expect(patches.last.family, 'Drum Kits');
    expect(patches[40].name, 'Violin');
    for (final patch in patches) {
      expect(ComposerGmPatch.resolve(patch.id), same(patch));
      expect(patch.lowKey, inInclusiveRange(0, patch.highKey));
      expect(patch.highKey, lessThanOrEqualTo(127));
    }
    expect(ComposerGmPatch.resolve('mixroom.gm.unknown.40'), isNull);
  });

  test(
    'release packaging requires the authorized bank and exact notice',
    () async {
      expect(GeneralMidiBankDescriptor.approvedForRelease, isEmpty);
      final assets = Directory(p.join(directory.path, releaseAssetDirectory));
      await assets.create(recursive: true);
      final binary = File(p.join(assets.path, 'original-test.sf2'));
      final noticeFile = File(p.join(assets.path, 'NOTICE.txt'));
      final notice = utf8.encode('Original synthetic fixture for Mixroom QA.');
      await binary.writeAsBytes(first);
      await noticeFile.writeAsBytes(notice);
      final fixture = GeneralMidiBankDescriptor(
        id: bank.id,
        version: bank.version,
        sha256Digest: bank.sha256Digest,
        size: bank.size,
        format: bank.format,
        rendererVersion: bank.rendererVersion,
        licenseReference: bank.licenseReference,
        attributionReference: bank.attributionReference,
        releaseAsset: '$releaseAssetDirectory/original-test.sf2',
        releaseNoticeAsset: '$releaseAssetDirectory/NOTICE.txt',
        releaseNoticeSha256: sha256.convert(notice).toString(),
      );
      await checkMidiReleaseAssets(
        directory,
        [fixture],
        bundledPaths: {'$releaseAssetDirectory/'},
      );
      await expectLater(
        checkMidiReleaseAssets(directory, [fixture], bundledPaths: {}),
        throwsFormatException,
      );
      await expectLater(
        checkMidiReleaseAssets(directory, []),
        throwsFormatException,
      );
      await noticeFile.writeAsString('Different notice');
      await expectLater(
        checkMidiReleaseAssets(directory, [fixture]),
        throwsFormatException,
      );
    },
  );

  test(
    'shares installation and reopens an exact installed bank offline',
    () async {
      var opens = 0;
      Stream<List<int>> source() async* {
        opens++;
        yield first.sublist(0, 24);
        yield first.sublist(24);
      }

      final one = store.obtain(bank, openSource: source);
      final two = store.obtain(bank, openSource: source);
      expect(identical(one, two), isTrue);
      final installed = await one;
      expect(await installed.readAsBytes(), first);
      expect(opens, 1);
      final offline = await GeneralMidiBankStore(directory).obtain(
        bank,
        openSource: () => throw StateError('offline source was opened'),
      );
      expect(offline.path, installed.path);
      expect(await offline.readAsBytes(), first);
    },
  );

  test(
    'corrupt, truncated and interrupted updates retain previous version',
    () async {
      final installed = await store.obtain(
        bank,
        openSource: () => Stream.value(first),
      );
      final currentReader = await installed.open();
      addTearDown(currentReader.close);

      for (final source in <Stream<List<int>> Function()>[
        () => Stream.value(first),
        () => Stream.value(second.sublist(0, second.length - 1)),
        () => Stream.value([...second, 0]),
        () async* {
          yield second.sublist(0, 24);
          throw const FileSystemException('test source interrupted');
        },
        () => Stream.error(
          FileSystemException(
            'write failed',
            '',
            OSError('No space left on device', 28),
          ),
        ),
      ]) {
        await expectLater(
          store.obtain(newer, openSource: source),
          throwsA(anyOf(isA<FormatException>(), isA<FileSystemException>())),
        );
        expect((await directory.list().toList()).map((entry) => entry.path), [
          installed.path,
        ]);
        expect(await installed.readAsBytes(), first);
      }

      final replacement = await store.obtain(
        newer,
        openSource: () => Stream.value(second),
      );
      expect(replacement.path, isNot(installed.path));
      expect(await currentReader.read(first.length), first);
      expect(await replacement.readAsBytes(), second);
    },
  );

  test(
    'rejects an unsupported descriptor and a structurally invalid RIFF',
    () async {
      final invalid = _fixture(3, complete: false);
      expect(
        () => store.obtain(
          _describe(first, renderer: 2),
          openSource: () => throw StateError('unsupported descriptor read'),
        ),
        throwsFormatException,
      );
      await expectLater(
        store.obtain(
          _describe(invalid),
          openSource: () => Stream.value(invalid),
        ),
        throwsFormatException,
      );
      expect(await directory.list().isEmpty, isTrue);
    },
  );

  test(
    'reinstalls a modified file instead of returning a cached path',
    () async {
      final installed = await store.obtain(
        bank,
        openSource: () => Stream.value(first),
      );
      await installed.writeAsBytes([0], flush: true);
      await expectLater(
        store.obtain(
          bank,
          openSource: () => Stream.error(const FileSystemException('offline')),
        ),
        throwsA(isA<FileSystemException>()),
      );
      final recovered = await store.obtain(
        bank,
        openSource: () => Stream.value(first),
      );
      expect(await recovered.readAsBytes(), first);
    },
  );

  test(
    'a failed destination write is retryable after the obstruction is gone',
    () async {
      final blocked = File(p.join(directory.path, 'blocked'));
      await blocked.writeAsString('existing file');
      final blockedStore = GeneralMidiBankStore(Directory(blocked.path));
      await expectLater(
        blockedStore.obtain(bank, openSource: () => Stream.value(first)),
        throwsA(isA<FileSystemException>()),
      );
      expect(await blocked.readAsString(), 'existing file');
      await blocked.delete();
      final recovered = await blockedStore.obtain(
        bank,
        openSource: () => Stream.value(first),
      );
      expect(await recovered.readAsBytes(), first);
    },
  );
}
