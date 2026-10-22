import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mixroom/helpers/project_comments_controller.dart';
import 'package:mixroom/helpers/project_comments_store.dart';
import 'package:mixroom/models/project_comments.dart';

import 'support/project_comments_fixture.dart';

void main() {
  late Directory directory;
  final controllers = <ProjectCommentsController>[];
  ProjectCommentsController create({
    String author = 'local-author-1',
    ProjectCommentsStore store = const ProjectCommentsStore(),
  }) {
    final controller = ProjectCommentsController(
      directory: directory,
      authorRef: author,
      authorDisplaySnapshot: const {'displayName': '민수'},
      originalLanguage: 'ko',
      store: store,
      enabled: true,
    );
    controllers.add(controller);
    return controller;
  }

  void place(ProjectCommentsController controller) {
    final thread = commentThread();
    controller.beginDraft(thread.anchor, thread.creationContext);
  }

  setUp(() async {
    directory = await Directory.systemTemp.createTemp(
      'mixroom_comment_controller_',
    );
  });
  tearDown(() async {
    for (final controller in controllers) {
      await controller.flushDrafts();
      controller.dispose();
    }
    controllers.clear();
    await directory.delete(recursive: true);
  });

  test('local owner can delete historical messages and whole threads without editing attribution', () async {
    final root = ProjectCommentThread.fromJson({
      ...commentThreadJson(),
      'messages': [
        commentMessageJson(id: 'root'),
        commentMessageJson(id: 'reply', text: 'Surviving reply'),
      ],
    });
    final historical = ProjectCommentThread.fromJson({
      ...root.toJson(),
      'messages': root.messages
          .map((m) => {...m.toJson(), 'provenance': 'imported'})
          .toList(),
    });
    await const ProjectCommentsStore().update(
      directory,
      (_) => ProjectCommentsState(
        document: ProjectCommentsDocument(
          documentId: commentDocumentId,
          threads: [historical],
        ),
      ),
    );
    final c = create();
    await c.load();
    final thread = c.threads.single;
    expect(c.canEditMessage(thread, thread.messages.first), false);
    expect(
      await c.editMessage(thread.id, thread.messages.first.id, 'Reattribute'),
      false,
    );
    expect(c.canEditMessage(thread, thread.messages.first, delete: true), true);
    expect(
      await c.editMessage(
        thread.id,
        thread.messages.first.id,
        '',
        delete: true,
      ),
      true,
    );
    expect(c.threads.single.messages.first.isDeleted, true);
    expect(
      c.threads.single.messages.last.originalText,
      root.messages.last.originalText,
    );
    expect(await c.deleteThread(thread.id), true);
    expect(c.threads, isEmpty);
    final reopened = create();
    await reopened.load();
    expect(reopened.document.threads.single.isDeleted, true);
    expect(
      reopened.document.threads.single.messages.every(
        (m) => m.isDeleted && m.originalText.isEmpty,
      ),
      true,
    );
  });

  for (final text in ['', '  \n ']) {
    test('abandoned empty placement is not retained: ${text.length}', () async {
      final c = create();
      await c.load();
      place(c);
      c.composer.text = text;
      c.closeSurface();
      expect(c.draftPinVisible, false);
      expect(c.pendingAnchor, isNull);
      expect(c.pendingContext, isNull);
      await c.flushDrafts();
      final reopened = create();
      await reopened.load();
      expect(reopened.pendingAnchor, isNull);
      expect(reopened.draftPinVisible, false);
      expect(reopened.threads, isEmpty);
    });
  }

  test('written draft retains its target but shows no pin until resumed', () async {
    final c = create();
    await c.load();
    place(c);
    final anchor = c.pendingAnchor;
    c.composer.text = 'Keep my unsent note 한국어';
    c.closeSurface();
    expect(c.pendingAnchor, anchor);
    expect(c.draftPinVisible, false);
    await c.flushDrafts();
    final reopened = create();
    await reopened.load();
    expect(reopened.composer.text, c.composer.text);
    expect(reopened.pendingAnchor!.toJson(), anchor!.toJson());
    expect(reopened.draftPinVisible, false);
    reopened.resumeDraft();
    expect(reopened.draftPinVisible, true);
  });

  test('an older saved empty placement does not reopen as a comment pin', () async {
    final thread = commentThread();
    await const ProjectCommentsStore().update(directory, (_) => ProjectCommentsState(
      document: ProjectCommentsDocument.empty(),
      device: {'draftsByAuthor': {'local-author-1': {'new': {
        'text': '', 'anchor': thread.anchor.toJson(),
        'context': thread.creationContext.toJson(),
      }}}},
    ));
    final c = create();
    await c.load();
    expect(c.pendingAnchor, isNull);
    expect(c.draftPinVisible, false);
    expect(c.threads, isEmpty);
  });

  test(
    'opening and closing an unused controller creates no comment file',
    () async {
      final controller = create();
      await controller.load();
      await controller.flushDrafts();
      expect(await directory.list().toList(), isEmpty);
    },
  );

  test(
    'offline post, reply, resolve, reopen and edit survive a new controller',
    () async {
      final controller = create();
      await controller.load();
      place(controller);
      controller.composer.text = '드럼을 조금 더 크게 🎵';
      expect(await controller.post(), isTrue);
      final thread = controller.threads.single;
      expect(controller.selectedThreadId, thread.id);
      controller.replyComposer.text = '좋아요';
      expect(await controller.post(reply: true), isTrue);
      expect(await controller.setResolved(thread.id, true), isTrue);
      controller.replyComposer.text = '잠깐만요';
      expect(await controller.post(reply: true), isFalse);
      expect(await controller.setResolved(thread.id, false), isTrue);
      expect(
        await controller.editMessage(
          thread.id,
          thread.messages.first.id,
          'Updated',
        ),
        isTrue,
      );
      await controller.flushDrafts();

      final reopened = create();
      await reopened.load();
      final restored = reopened.threads.single;
      expect(restored.messages.map((m) => m.originalText), ['Updated', '좋아요']);
      expect(
        restored.creationContext.toJson(),
        thread.creationContext.toJson(),
      );
      expect(restored.anchor.toJson(), thread.anchor.toJson());
      expect(restored.status, ProjectCommentStatus.open);
    },
  );

  test(
    'toggle and list changes keep root and per-thread reply drafts separate',
    () async {
      final controller = create();
      await controller.load();
      place(controller);
      controller.composer.text = 'First';
      await controller.post();
      final firstId = controller.threads.single.id;
      controller.replyComposer.text = 'Reply draft';
      place(controller);
      controller.composer.text = 'New thread draft';
      controller.showList();
      controller.setEnabled(false);
      await controller.flushDrafts();

      final reopened = create();
      await reopened.load();
      expect(reopened.composer.text, 'New thread draft');
      expect(reopened.pendingAnchor, isNotNull);
      reopened.openThread(firstId);
      expect(reopened.replyComposer.text, 'Reply draft');
      expect(reopened.composer.text, 'New thread draft');
    },
  );

  test('list and conversation keep independent drafts through switching and restart', () async {
    final c = create();
    await c.load();
    for (final text in ['First discussion', 'Second discussion']) {
      place(c);
      c.composer.text = text;
      expect(await c.post(), true);
    }
    final first = c.threads.first.id, second = c.threads.last.id;
    final discussion = c.document.toJson();
    place(c);
    c.composer.text = 'Private new comment';
    c.showList();
    c.openThread(first);
    expect(c.surface, CommentSurface.listAndThread);
    c.replyComposer.text = 'First private reply';
    c.openThread(second);
    expect(c.isListOpen && c.isThreadOpen, true);
    expect(c.replyComposer.text, isEmpty);
    c.replyComposer.text = 'Second private reply';
    c.closeThread(keepList: true);
    expect(c.surface, CommentSurface.list);
    c.openThread(first);
    expect(c.replyComposer.text, 'First private reply');
    c.closeThread();
    expect(c.surface, CommentSurface.none);
    c.openThread(second);
    expect(c.surface, CommentSurface.thread);
    expect(c.replyComposer.text, 'Second private reply');
    c.closeThread(keepList: true);
    expect(c.surface, CommentSurface.none, reason: 'Do not invent a list behind a pin');
    c.showList();
    c.openThread(first);
    c.setEnabled(false);
    expect(c.surface, CommentSurface.none);
    await c.flushDrafts();
    expect(c.document.toJson(), discussion);

    final reopened = create();
    await reopened.load();
    expect(reopened.surface, CommentSurface.none);
    expect(reopened.composer.text, 'Private new comment');
    reopened.openThread(first);
    expect(reopened.replyComposer.text, 'First private reply');
    reopened.openThread(second);
    expect(reopened.replyComposer.text, 'Second private reply');
  });

  test('finishing a local reply preserves a later selection and its identical draft', () async {
    final c = create();
    await c.load();
    for (final text in ['First', 'Second']) {
      place(c);
      c.composer.text = text;
      expect(await c.post(), true);
    }
    final first = c.threads.first.id, second = c.threads.last.id;
    c.showList();
    c.openThread(second);
    c.replyComposer.text = 'Same text, separate draft';
    c.openThread(first);
    c.replyComposer.text = 'Same text, separate draft';
    final posting = c.post(reply: true);
    expect(c.posting, true);
    c.openThread(second);
    expect(await posting, true);
    expect(c.selectedThreadId, second);
    expect(c.surface, CommentSurface.listAndThread);
    expect(c.replyComposer.text, 'Same text, separate draft');
    expect(c.threads.first.messages.last.originalText, 'Same text, separate draft');
    expect(c.threads.last.messages, hasLength(1));
    c.openThread(first);
    expect(c.replyComposer.text, isEmpty);
    c.replyComposer.text = 'Save while closing';
    final closing = c.post(reply: true);
    c.closeThread(keepList: true);
    expect(await closing, true);
    expect(c.surface, CommentSurface.list);
    await c.flushDrafts();
    final reopened = create();
    await reopened.load();
    reopened.openThread(second);
    expect(reopened.replyComposer.text, 'Same text, separate draft');
  });

  test(
    'another local author cannot adopt reply drafts or edit a message',
    () async {
      final controller = create();
      await controller.load();
      place(controller);
      controller.composer.text = 'Posted';
      await controller.post();
      final thread = controller.threads.single;
      controller.replyComposer.text = 'Private draft';
      await controller.flushDrafts();
      final other = create(author: 'another-author');
      await other.load();
      other.openThread(thread.id);
      expect(other.replyComposer.text, isEmpty);
      expect(
        await other.editMessage(
          thread.id,
          thread.messages.first.id,
          'Overwrite',
        ),
        isFalse,
      );
      expect(other.threads.single.messages.first.originalText, 'Posted');
    },
  );

  test(
    'failed save and validation retain the unsent draft for retry',
    () async {
      var deny = false;
      final controller = create(
        store: ProjectCommentsStore(
          requireWrite: () {
            if (deny) throw const FileSystemException('No space left');
          },
        ),
      );
      await controller.load();
      place(controller);
      controller.composer.text = 'Keep this draft';
      deny = true;
      expect(await controller.post(), isFalse);
      expect(controller.threads, isEmpty);
      expect(controller.composer.text, 'Keep this draft');
      deny = false;
      expect(await controller.post(), isTrue);
      expect(
        controller.threads.single.messages.single.originalText,
        'Keep this draft',
      );
      expect(controller.composer.text, isEmpty);
      place(controller);
      controller.composer.text = '🎵' * 4001;
      expect(await controller.post(), isFalse);
      expect(controller.composer.text.runes.length, 4001);
    },
  );

  test(
    'IME composition and double submission do not post duplicate comments',
    () async {
      final controller = create();
      await controller.load();
      place(controller);
      controller.composer.value = const TextEditingValue(
        text: '한',
        selection: TextSelection.collapsed(offset: 1),
        composing: TextRange(start: 0, end: 1),
      );
      expect(await controller.post(), isFalse);
      controller.composer.value = const TextEditingValue(text: '한국어');
      final first = controller.post();
      final second = controller.post();
      expect(await first, isTrue);
      expect(await second, isFalse);
      expect(controller.threads, hasLength(1));
    },
  );

  test('moving a local attachment persists without rewriting creation facts or attribution', () async {
    final controller = create();
    await controller.load();
    place(controller);
    controller.composer.text = 'Move this comment';
    await controller.post();
    final before = controller.threads.single;
    final target = ClipCommentAnchor.audio(clipRef: 'new-clip', sourceTimeUs: 2000000);
    expect(controller.canMoveThread(before), isTrue);
    expect(await controller.moveThread(before.id, target), isTrue);
    final reopened = create();
    await reopened.load();
    final moved = reopened.threads.single;
    expect(moved.anchor.toJson(), target.toJson());
    expect(moved.toJson()['anchor'], before.toJson()['anchor']);
    expect(moved.creationContext.toJson(), before.creationContext.toJson());
    expect(moved.messages.single.toJson(), before.messages.single.toJson());
    expect(moved.version, before.version + 1);
    final other = create(author: 'someone-else');
    await other.load();
    expect(other.canMoveThread(other.threads.single), isFalse);
    expect(await other.moveThread(before.id, TimelineCommentAnchor(timeUs: 0)), isFalse);
  });

  test('deleting a root retains replies and the original context', () async {
    final controller = create();
    await controller.load();
    place(controller);
    controller.composer.text = 'Root';
    await controller.post();
    controller.replyComposer.text = 'Reply';
    await controller.post(reply: true);
    final thread = controller.threads.single;
    expect(
      await controller.editMessage(
        thread.id,
        thread.messages.first.id,
        '',
        delete: true,
      ),
      isTrue,
    );
    expect(controller.threads.single.messages.first.isDeleted, isTrue);
    expect(controller.threads.single.messages.last.originalText, 'Reply');
    expect(
      controller.threads.single.creationContext.toJson(),
      thread.creationContext.toJson(),
    );
  });

  test(
    'a draft flush during posting cannot resurrect the submitted text',
    () async {
      final controller = create();
      await controller.load();
      place(controller);
      controller.composer.text = 'Post once';
      final posting = controller.post();
      final leaving = controller.flushDrafts();
      expect(await posting, isTrue);
      await leaving;
      await controller.flushDrafts();
      final reopened = create();
      await reopened.load();
      expect(reopened.threads, hasLength(1));
      expect(reopened.composer.text, isEmpty);
    },
  );
}
