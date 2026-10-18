import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mixroom/helpers/project_comments_store.dart';
import 'package:mixroom/models/project_comments.dart';
import 'package:path/path.dart' as p;

import 'support/project_comments_fixture.dart';

void main() {
  late Directory directory;
  const store = ProjectCommentsStore();
  File file(String name) => File(p.join(directory.path, name));

  Future<ProjectCommentsState> seed() => store.update(
    directory,
    (_) => ProjectCommentsState(document: commentDocument()),
  );

  ProjectCommentsState append(ProjectCommentsState? current, String id) =>
      ProjectCommentsState(
        document: current!.document.withThreads([
          ...current.document.threads,
          commentThread(id: id),
        ]),
        device: current.device,
      );

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('mixroom_comments_test_');
  });

  tearDown(() async {
    await directory.delete(recursive: true);
  });

  test('reading a project without comments performs no writes', () async {
    final result = await store.load(directory);
    expect(result.source, ProjectCommentsLoadSource.missing);
    expect(result.state, isNull);
    expect(await directory.list().toList(), isEmpty);
  });

  test(
    'even the first successful post has a valid recovery snapshot',
    () async {
      final first = await seed();
      await file('comments.json').writeAsString('{broken', flush: true);
      final result = await store.load(directory);
      expect(result.needsRecovery, isTrue);
      expect(result.state!.toJson(), first.toJson());
    },
  );

  test('posting and reopening retains text, context, replies and device drafts', () async {
    final thread = commentThreadJson();
    (thread['messages'] as List).add(
      commentMessageJson(id: 'reply-1', text: '좋아요 👍'),
    );
    final document = ProjectCommentsDocument.fromJson({
      ...commentDocumentJson(),
      'threads': [thread],
    });
    final saved = await store.update(
      directory,
      (_) => ProjectCommentsState(
        document: document,
        device: {
          'draftsByTarget': {'new': 'Not posted yet'},
        },
      ),
    );
    // A new instance represents a later project opening, with no memory cache.
    final loaded = await const ProjectCommentsStore().load(directory);
    expect(loaded.source, ProjectCommentsLoadSource.primary);
    expect(loaded.state!.toJson(), saved.toJson());
    expect(
      loaded.state!.document.threads.single.messages.last.originalText,
      '좋아요 👍',
    );
    expect(
      loaded.state!.document.threads.single.creationContext.timeUs,
      4500000,
    );
    expect(loaded.state!.document.toJson().containsKey('_device'), isFalse);
    expect(
      jsonDecode(await file('comments.json').readAsString()),
      saved.toJson(),
    );
  });

  test(
    'multiple store instances serialize read-modify-write without lost posts',
    () async {
      await seed();
      await Future.wait(
        List.generate(12, (index) {
          return const ProjectCommentsStore().update(
            directory,
            (current) => append(current, 'thread-${index + 2}'),
          );
        }),
      );
      final loaded = await store.load(directory);
      expect(loaded.state!.document.threads, hasLength(13));
      expect(
        loaded.state!.document.threads.map((thread) => thread.id).toSet(),
        hasLength(13),
      );
    },
  );

  test(
    'failed commit leaves primary intact and retry preserves all prior work',
    () async {
      final first = await seed();
      final originalBytes = await file('comments.json').readAsBytes();
      var writeChecks = 0;
      final failing = ProjectCommentsStore(
        requireWrite: () {
          // Begin; backup write/rename; primary temp write; fail before commit.
          if (++writeChecks == 5) {
            throw StateError('Write denied before commit');
          }
        },
      );
      await expectLater(
        failing.update(directory, (current) => append(current, 'thread-2')),
        throwsStateError,
      );
      expect(await file('comments.json').readAsBytes(), originalBytes);
      expect((await store.load(directory)).state!.toJson(), first.toJson());
      expect(await file('comments.json.tmp').exists(), isTrue);

      await store.update(directory, (current) => append(current, 'thread-2'));
      expect(
        (await store.load(directory)).state!.document.threads,
        hasLength(2),
      );
      expect(await file('comments.json.tmp').exists(), isFalse);
    },
  );

  test(
    'bad callback or changed document identity cannot replace saved state',
    () async {
      final first = await seed();
      await expectLater(
        store.update(directory, (_) {
          throw const FormatException('Invalid draft');
        }),
        throwsFormatException,
      );
      await expectLater(
        store.update(
          directory,
          (_) =>
              ProjectCommentsState(document: ProjectCommentsDocument.empty()),
        ),
        throwsStateError,
      );
      expect((await store.load(directory)).state!.toJson(), first.toJson());
    },
  );

  test(
    'corrupt primary offers last valid snapshot and requires explicit recovery',
    () async {
      final first = await seed();
      await store.update(directory, (current) => append(current, 'thread-2'));
      const damaged = '{damaged primary bytes';
      await file('comments.json').writeAsString(damaged, flush: true);

      final loaded = await store.load(directory);
      expect(loaded.needsRecovery, isTrue);
      expect(loaded.state!.toJson(), first.toJson());
      expect(loaded.error, isA<FormatException>());
      var callbackCalled = false;
      await expectLater(
        store.update(directory, (current) {
          callbackCalled = true;
          return append(current, 'thread-3');
        }),
        throwsA(isA<ProjectCommentsRecoveryRequired>()),
      );
      expect(callbackCalled, isFalse);
      expect(await file('comments.json').readAsString(), damaged);

      final restored = await store.restoreRecovery(directory);
      expect(restored.toJson(), first.toJson());
      expect(
        (await store.load(directory)).source,
        ProjectCommentsLoadSource.primary,
      );
      final preserved = await directory
          .list()
          .where(
            (entry) =>
                p.basename(entry.path).startsWith('comments.json.damaged-'),
          )
          .toList();
      expect(preserved, hasLength(1));
      expect(await File(preserved.single.path).readAsString(), damaged);
      await store.update(directory, (current) => append(current, 'thread-3'));
      expect(
        (await store.load(directory)).state!.document.threads,
        hasLength(2),
      );
    },
  );

  test('missing primary with a recovery or flushed temp is never an empty document', () async {
    final first = await seed();
    await store.update(directory, (current) => append(current, 'thread-2'));
    await file('comments.json').delete();
    expect((await store.load(directory)).state!.toJson(), first.toJson());
    expect((await store.load(directory)).needsRecovery, isTrue);

    await file('comments.json.recovery').rename(file('comments.json.tmp').path);
    expect((await store.load(directory)).needsRecovery, isTrue);
    await store.restoreRecovery(directory);
    expect((await store.load(directory)).state!.toJson(), first.toJson());
  });

  test('future schema cannot be replaced by a valid older backup', () async {
    await seed();
    await store.update(directory, (current) => append(current, 'thread-2'));
    final future = jsonEncode({...commentDocumentJson(), 'schemaVersion': 2});
    await file('comments.json').writeAsString(future, flush: true);
    final unsupported = throwsA(isA<UnsupportedProjectCommentsVersion>());
    await expectLater(store.load(directory), unsupported);
    await expectLater(
      store.update(
        directory,
        (_) => ProjectCommentsState(document: commentDocument()),
      ),
      unsupported,
    );
    await expectLater(store.restoreRecovery(directory), unsupported);
    expect(await file('comments.json').readAsString(), future);
  });

  test(
    'restoring a temporary file also restores recovery protection',
    () async {
      final state = ProjectCommentsState(document: commentDocument());
      await file('comments.json.tmp')
          .writeAsString(jsonEncode(state.toJson()), flush: true);
      await store.restoreRecovery(directory);
      expect(
        (await store.load(directory)).source,
        ProjectCommentsLoadSource.primary,
      );

      await file('comments.json').writeAsString('{damaged', flush: true);
      final recovered = await store.load(directory);
      expect(recovered.needsRecovery, isTrue);
      expect(recovered.state!.toJson(), state.toJson());
    },
  );

  test(
    'unrecoverable or oversized data is preserved and never becomes empty',
    () async {
      for (final damaged in [
        '{bad json',
        jsonEncode([]),
        'x' * (ProjectCommentLimits.fileBytes + 1),
      ]) {
        await file('comments.json').writeAsString(damaged, flush: true);
        await expectLater(store.load(directory), throwsFormatException);
        await expectLater(
          store.update(
            directory,
            (_) => ProjectCommentsState(document: commentDocument()),
          ),
          throwsFormatException,
        );
        expect(await file('comments.json').readAsString(), damaged);
      }
    },
  );

  test(
    'comment operations never read or rewrite music, audio, or music recovery',
    () async {
      final music = file('project.json');
      final audio = file('take.wav');
      await music.writeAsString('{intentionally opaque music data}');
      await audio.writeAsBytes([1, 2, 3, 4]);
      final musicBytes = await music.readAsBytes();
      final audioBytes = await audio.readAsBytes();

      await seed();
      await store.update(directory, (current) => append(current, 'thread-2'));
      await store.load(directory);
      expect(await music.readAsBytes(), musicBytes);
      expect(await audio.readAsBytes(), audioBytes);
      expect(
        await Directory(p.join(directory.path, '.mixroom_recovery')).exists(),
        isFalse,
      );
    },
  );

  test(
    'a linked temp cannot redirect writes outside the comment store',
    () async {
      final outside = file('unrelated.json');
      await outside.writeAsString('keep');
      await seed();
      await Link(file('comments.json.tmp').path).create(outside.path);
      await expectLater(
        store.update(directory, (current) => append(current, 'thread-2')),
        throwsFormatException,
      );
      expect(await outside.readAsString(), 'keep');
      expect(
        (await store.load(directory)).state!.document.threads,
        hasLength(1),
      );
    },
  );
}
