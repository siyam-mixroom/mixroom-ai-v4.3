import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mixroom/helpers/project_library_paths.dart';
import 'package:mixroom/helpers/project_recent_history.dart';
import 'package:mixroom/helpers/shared_cloud_cache_store.dart';
import 'package:mixroom/helpers/shared_cloud_cache_paths.dart';

void main() {
  for (final failCopy in [false, true]) {
    test(
      'cross-volume migration preserves the library, copy failure=$failCopy',
      () async {
        final root = await Directory.systemTemp.createTemp(
          'library-migration-',
        );
        addTearDown(() => root.delete(recursive: true));
        final legacy = await Directory('${root.path}/Documents/projects')
            .create(recursive: true);
        final target = Directory('${root.path}/Support/projects');
        final audio = File('${legacy.path}/Song/audio/take.wav');
        await audio.parent.create(recursive: true);
        await audio.writeAsBytes([0, 255, 7, 10]);
        await File('${legacy.path}/Song/.history')
            .writeAsString('undo history');
        await File('${legacy.path}/export.mixroom')
            .writeAsString('user export');
        final source = _CrossVolumeDirectory(legacy, failCopy: failCopy);
        if (failCopy) {
          await expectLater(
            openPrivateProjectLibrary(source, target),
            throwsA(isA<FileSystemException>()),
          );
          expect(await audio.readAsBytes(), [0, 255, 7, 10]);
          expect(await target.exists(), false);
          expect(await target.parent.list().toList(), isEmpty);
        }
        await openPrivateProjectLibrary(_CrossVolumeDirectory(legacy), target);
        expect(await File('${target.path}/Song/audio/take.wav').readAsBytes(), [
          0,
          255,
          7,
          10,
        ]);
        expect(
          await File('${target.path}/Song/.history').readAsString(),
          'undo history',
        );
        expect(
          await File('${legacy.path}/export.mixroom').readAsString(),
          'user export',
        );
        expect(await Directory('${legacy.path}/Song').exists(), false);
        expect(
          relocateIosLibraryPath('${legacy.path}/Song', target),
          '${target.path}/Song',
        );
        await openPrivateProjectLibrary(legacy, target);
      },
    );
  }

  const old =
      '/var/mobile/Containers/Data/Application/11111111-1111-1111-1111-111111111111/Documents/mixroom_projects';
  const current =
      '/var/mobile/Containers/Data/Application/22222222-2222-2222-2222-222222222222/Documents/mixroom_projects';
  final library = Directory(current);
  final relative =
      '.shared_cloud_cache_v1/${SharedCloudCachePaths.accountRoot(Directory('/library'), 'recipient').path.split('/').last}/Song';

  test(
    'Recent survives an iOS update without changing identity or recency',
    () {
      final row = RecentProjectReference.parse({
        'kind': 'shared',
        'local_project_id': 'local',
        'directory': '$old/$relative',
        'opened_at': '2026-10-14T01:00:00Z',
        'account_id': 'recipient',
        'cloud_project_id': 'project',
        'group_id': 'group',
      }, library);
      expect(row.directory, '$current/$relative');
      expect(row.accountId, 'recipient');
      expect(row.cloudProjectId, 'project');
      expect(row.openedAt, DateTime.utc(2026, 10, 14, 1));
    },
  );

  test('current and pending cache provenance retain restrictive access', () {
    final record = {
      'account': 'recipient',
      'owner': 'owner',
      'group': 'group',
      'project': 'project',
      'role': 'editor',
      'revision': 7,
      'size': 10,
      'md5': base64Encode(List.filled(16, 0)),
      'etag': 'opaque',
      'directory': '$old/$relative',
      'local_id': 'local',
      'fingerprint': 'baseline',
      'verified_at': '2026-10-14T01:00:00Z',
      'record_version': 2,
      'access_role': 'none',
      'access_verified_at': '2026-10-14T02:00:00Z',
      'baseline_title': 'Song',
      'assets_fingerprint': 'a' * 64,
    };
    final raw = decodeProjectLibraryMetadata(
      jsonEncode({
        'current': record,
        'pending': {...record, 'revision': 8},
        'pending_kind': 'publication',
      }),
      library,
    ) as Map;
    for (final key in ['current', 'pending']) {
      final parsed = SharedCloudCacheRecord.parse(raw[key]);
      expect(parsed.directory.path, '$current/$relative');
      expect(parsed.currentRole, 'none');
      expect(parsed.localProjectId, 'local');
      expect(parsed.verified.effectiveOwnerId, 'owner');
      expect(parsed.verified.revision, key == 'current' ? 7 : 8);
    }
    expect(raw['pending_kind'], 'publication');
    expect(record['directory'], '$old/$relative');
  });

  test('retained upload bytes, family members and private recovery keep their suffixes', () {
    final before = {
      'operation_id': 'unchanged',
      'base_revision': 7,
      'receipt': {'revision': 8},
      'directory': '$old/$relative',
      'bundle': '$old/.cloud-publications/account/operation/project.mixroom',
      'members': [
        {'directory': '$old/Frozen'},
      ],
      'target': '$old/Independent copy',
      'name': '$old/Title is not a path',
    };
    final result =
        decodeProjectLibraryMetadata(jsonEncode(before), library) as Map;
    expect(result['directory'], '$current/$relative');
    expect(
      result['bundle'],
      '$current/.cloud-publications/account/operation/project.mixroom',
    );
    expect(result['members'][0]['directory'], '$current/Frozen');
    expect(result['target'], '$current/Independent copy');
    expect(result['operation_id'], before['operation_id']);
    expect(result['base_revision'], before['base_revision']);
    expect(result['receipt'], before['receipt']);
    expect(result['receipt'], isA<Map<String, dynamic>>());
    expect(result['name'], before['name']);
    expect(decodeProjectLibraryMetadata(jsonEncode(result), library), result);
  });

  for (final invalid in [
    '$old/../outside',
    '$old/Song/../../outside',
    '$old//Song',
    '${old}Other/Song',
    '/elsewhere/Documents/mixroom_projects/Song',
    "${old.replaceFirst('11111111-', 'invalid-')}/Song",
  ]) {
    test('does not reinterpret an untrusted path: $invalid', () {
      expect(relocateIosLibraryPath(invalid, library), invalid);
    });
  }
  test('desktop and Android paths remain unchanged', () {
    for (final root in [
      '/Users/user/Documents/mixroom_projects',
      '/data/user/0/app/files/mixroom_projects',
    ]) {
      expect(relocateIosLibraryPath('$old/Song', Directory(root)), '$old/Song');
    }
  });
  test('private-var aliases resolve only inside the same library suffix', () {
    expect(
      relocateIosLibraryPath('/private$old/Song', library),
      '$current/Song',
    );
    expect(
      relocateIosLibraryPath('$old/Song', Directory('/private$current')),
      '/private$current/Song',
    );
  });

  const simulatorPrefix =
      '/Users/test/Library/Developer/CoreSimulator/Devices/'
      'AAAAAAAA-AAAA-AAAA-AAAA-AAAAAAAAAAAA/data/Containers/Data/Application';
  const simulatorOld =
      '$simulatorPrefix/11111111-1111-1111-1111-111111111111/Documents/mixroom_projects';
  const simulatorCurrent =
      '$simulatorPrefix/22222222-2222-2222-2222-222222222222/Documents/mixroom_projects';

  test('simulator update relocates retained paths within the same device', () {
    final metadata = decodeProjectLibraryMetadata(
      jsonEncode({
        'directory': '$simulatorOld/$relative',
        'access_role': 'none',
        'revision': 7,
        'bundle': '$simulatorOld/.cloud-publications/operation/project.mixroom',
      }),
      Directory(simulatorCurrent),
    ) as Map;
    expect(metadata['directory'], '$simulatorCurrent/$relative');
    expect(metadata['access_role'], 'none');
    expect(metadata['revision'], 7);
    expect(
      metadata['bundle'],
      '$simulatorCurrent/.cloud-publications/operation/project.mixroom',
    );
  });

  test('simulator relocation rejects another device, user or environment', () {
    for (final stored in [
      simulatorOld.replaceFirst('AAAAAAAA-', 'BBBBBBBB-'),
      simulatorOld.replaceFirst('/Users/test/', '/Users/other/'),
      old,
    ]) {
      expect(
        relocateIosLibraryPath('$stored/Song', Directory(simulatorCurrent)),
        '$stored/Song',
      );
    }
    expect(
      relocateIosLibraryPath('$simulatorOld/Song', library),
      '$simulatorOld/Song',
    );
  });

  test('simulator relocation retains existing path-traversal restrictions', () {
    for (final stored in [
      '$simulatorOld/../outside',
      '$simulatorOld//Song',
      '${simulatorOld}Other/Song',
    ]) {
      expect(
        relocateIosLibraryPath(stored, Directory(simulatorCurrent)),
        stored,
      );
    }
  });
}

class _CrossVolumeDirectory implements Directory {
  _CrossVolumeDirectory(this.directory, {this.failCopy = false});
  final Directory directory;
  final bool failCopy;
  @override
  String get path => directory.path;
  @override
  Directory get absolute => directory.absolute;
  @override
  Future<bool> exists() => directory.exists();
  @override
  Future<Directory> create({bool recursive = false}) => directory.create(recursive: recursive);
  @override
  Future<Directory> rename(String newPath) async => throw FileSystemException(
    'Cross-device move',
    path,
    OSError('EXDEV', Platform.isWindows ? 17 : 18),
  );
  @override
  Stream<FileSystemEntity> list({
    bool recursive = false,
    bool followLinks = true,
  }) => directory
      .list(recursive: recursive, followLinks: followLinks)
      .map(
        (entry) => failCopy && entry is File && entry.path.endsWith('take.wav')
            ? _UnreadableFile(entry.path)
            : entry,
      );
  @override
  Future<FileSystemEntity> delete({bool recursive = false}) =>
      directory.delete(recursive: recursive);
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _UnreadableFile implements File {
  _UnreadableFile(this.path);
  @override
  final String path;
  @override
  Future<File> copy(String newPath) async =>
      throw FileSystemException('Cannot copy', path);
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
