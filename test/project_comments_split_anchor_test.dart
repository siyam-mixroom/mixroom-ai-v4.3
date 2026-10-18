import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mixroom/helpers/project_comment_anchor_resolver.dart';
import 'package:mixroom/models/models.dart';
import 'package:mixroom/models/project_comment_clip_source.dart';
import 'package:mixroom/models/project_comments.dart';
import 'package:mixroom/screens/audio_editor.dart';

class _Admission extends EditorUndoAction {
  _Admission(this.add, this.remove, {this.admitted = true, this.fail = false});
  final void Function() add, remove;
  final bool admitted, fail;
  bool present = false;
  @override
  String get description => 'Right child admission';
  @override
  bool get didChange => present;
  @override
  Future<void> redo() async {
    if (fail) throw StateError('admission failed');
    if (!admitted) return;
    add();
    present = true;
  }

  @override
  Future<void> undo() async {
    remove();
    present = false;
  }
}

void main() {
  Future<AudioTrack> clip() => AudioTrack.create(
    file: File('/tmp/source.wav'),
    originalFile: File('/tmp/source.wav'),
    audioDuration: const Duration(seconds: 10),
    trimEnd: const Duration(seconds: 10),
    clipId: 'original',
    label: 'Source',
  );
  CommentClipGeometry geometry(AudioTrack clip) => CommentClipGeometry(
    clipRef: clip.clipId,
    laneRef: 'row',
    startUs: (clip.offset * 1000000).round(),
    durationUs: (clip.trimEnd - clip.trimStart).inMicroseconds,
    sourceStartUs: clip.trimStart.inMicroseconds,
    sourceEndUs: clip.trimEnd.inMicroseconds,
    commentSource: clip.commentSource,
  );

  test(
    'cut Undo/Redo restores identities and original metadata with the music',
    () async {
      final source = await clip();
      final tracks = [source];
      final original = geometry(source);
      final anchor = original.anchorAt(7000000) as ClipCommentAnchor;
      final sources = original.splitSources(5000000);
      final child = await clip();
      child.clipId = 'right';
      child.trimStart = const Duration(seconds: 5);
      child.offset = 5;
      child.commentSource = sources.right;
      final trim = TrimClipAction(
        tracks: tracks,
        originalIndex: 0,
        oldTrimStart: Duration.zero,
        oldTrimEnd: const Duration(seconds: 10),
        oldOffset: 0,
        newTrimStart: Duration.zero,
        newTrimEnd: const Duration(seconds: 5),
        newOffset: null,
        updatesCommentSource: true,
        oldCommentSource: null,
        newCommentSource: sources.left,
        onChange: () {},
      );
      final cut = CutClipAction(
        trimLeft: trim,
        pasteRight: _Admission(
          () => tracks.add(child),
          () => tracks.remove(child),
        ),
      );
      final manager = EditorUndoManager();
      await manager.execute(cut);
      expect(source.clipId, 'original');
      expect(resolveCommentClipAnchor(anchor, tracks.map(geometry)), (
        index: 1,
        timeUs: 7000000,
      ));
      final saved = jsonDecode(
        jsonEncode(tracks.map((t) => t.toJson('source.wav')).toList()),
      ) as List;
      expect(
        ProjectCommentClipSource.tryParse(saved.last['commentSource'])!
            .toJson(),
        sources.right.toJson(),
      );
      final command = trim.toPersistedUndoCommand();
      expect(command['updatesCommentSource'], true);
      expect(command['oldCommentSource'], isNull);
      expect(
        ProjectCommentClipSource.tryParse(command['newCommentSource'])!
            .toJson(),
        sources.left.toJson(),
      );
      await manager.undo();
      expect(tracks, [source]);
      expect(source.commentSource, isNull);
      expect(source.trimEnd, const Duration(seconds: 10));
      expect(resolveCommentClipAnchor(anchor, tracks.map(geometry)), (
        index: 0,
        timeUs: 7000000,
      ));
      await manager.redo();
      expect(source.commentSource!.toJson(), sources.left.toJson());
      expect(resolveCommentClipAnchor(anchor, tracks.map(geometry)), (
        index: 1,
        timeUs: 7000000,
      ));
      manager.dispose();
    },
  );

  test(
    'MIDI cut history retains fractional trim endpoints on persisted Undo',
    () async {
      final source = await clip();
      source.clipKind = ClipKind.midi;
      source.trimStart = const Duration(microseconds: 1234567);
      source.trimEnd = const Duration(microseconds: 9876543);
      final action = TrimClipAction(
        tracks: [source],
        originalIndex: 0,
        oldTrimStart: source.trimStart,
        oldTrimEnd: source.trimEnd,
        oldOffset: 0,
        newTrimStart: source.trimStart,
        newTrimEnd: const Duration(seconds: 5),
        newOffset: null,
        onChange: () {},
      );
      final command = action.toPersistedUndoCommand();
      expect(command['isMidi'], true);
      expect(
        clipTrimFromMilliseconds(
          command['oldTrimStartMs'] as num,
          isMidi: true,
        ),
        source.trimStart,
      );
      expect(
        clipTrimFromMilliseconds(command['oldTrimEndMs'] as num, isMidi: true),
        source.trimEnd,
      );
      expect(command['newTrimEndMs'], 5000);
    },
  );

  for (final midi in [false, true]) {
    test(
      'cut rolls back a child installed before admission completion fails ($midi)',
      () async {
        final source = await clip();
        final child = await clip();
        child.clipId = 'right';
        final tracks = [source];
        Future<void> install({
          required AudioTrack clip,
          required int row,
          required double timeMs,
          Duration? trimStartRequested,
          Duration? trimEndRequested,
        }) async {
          tracks.add(child);
          throw StateError('post-admission failure');
        }

        final EditorUndoAction paste = midi
            ? PasteMidiClipAction(
                pasteMidiClip: install,
                tracks: tracks,
                clip: source,
                row: 0,
                timeMs: 5000,
              )
            : PasteAudioClipAction(
                pasteClip: install,
                tracks: tracks,
                clip: source,
                row: 0,
                timeMs: 5000,
              );
        final trim = TrimClipAction(
          tracks: tracks,
          originalIndex: 0,
          oldTrimStart: Duration.zero,
          oldTrimEnd: source.trimEnd,
          oldOffset: 0,
          newTrimStart: Duration.zero,
          newTrimEnd: const Duration(seconds: 5),
          newOffset: null,
          onChange: () => fail('Source must remain untouched'),
        );
        final manager = EditorUndoManager();
        await expectLater(
          manager.execute(CutClipAction(trimLeft: trim, pasteRight: paste)),
          throwsStateError,
        );
        expect(tracks, [source]);
        expect(source.trimEnd, const Duration(seconds: 10));
        expect(source.commentSource, isNull);
        expect(manager.canUndo, false);
        manager.dispose();
      },
    );
  }

  for (final throwsError in [false, true]) {
    test(
      'failed right admission leaves source and undo history intact ($throwsError)',
      () async {
        final source = await clip();
        final tracks = [source];
        final trim = TrimClipAction(
          tracks: tracks,
          originalIndex: 0,
          oldTrimStart: Duration.zero,
          oldTrimEnd: source.trimEnd,
          oldOffset: 0,
          newTrimStart: Duration.zero,
          newTrimEnd: const Duration(seconds: 5),
          newOffset: null,
          updatesCommentSource: true,
          newCommentSource: geometry(source).splitSources(5000000).left,
          onChange: () => fail('Trim must not run without the right child'),
        );
        final manager = EditorUndoManager();
        final future = manager.execute(
          CutClipAction(
            trimLeft: trim,
            pasteRight: _Admission(
              () => fail('No child admitted'),
              () {},
              admitted: false,
              fail: throwsError,
            ),
          ),
        );
        if (throwsError) {
          await expectLater(future, throwsStateError);
        } else {
          await future;
        }
        expect(source.trimEnd, const Duration(seconds: 10));
        expect(source.commentSource, isNull);
        expect(manager.canUndo, false);
        manager.dispose();
      },
    );
  }

  test(
    'a failing left update rolls back child admission and comment metadata',
    () async {
      final source = await clip();
      final tracks = [source];
      var rightPresent = false;
      final trim = TrimClipAction(
        tracks: tracks,
        originalIndex: 0,
        oldTrimStart: Duration.zero,
        oldTrimEnd: source.trimEnd,
        oldOffset: 0,
        newTrimStart: Duration.zero,
        newTrimEnd: const Duration(seconds: 5),
        newOffset: null,
        updatesCommentSource: true,
        newCommentSource: geometry(source).splitSources(5000000).left,
        onChange: () {
          if (source.commentSource != null) throw StateError('update failed');
        },
      );
      final manager = EditorUndoManager();
      await expectLater(
        manager.execute(
          CutClipAction(
            trimLeft: trim,
            pasteRight: _Admission(
              () => rightPresent = true,
              () => rightPresent = false,
            ),
          ),
        ),
        throwsStateError,
      );
      expect(source.trimEnd, const Duration(seconds: 10));
      expect(source.commentSource, isNull);
      expect(rightPresent, false);
      expect(manager.canUndo, false);
      manager.dispose();
    },
  );

  test('ordinary clips keep their old JSON and optional bad metadata cannot break music', () async {
    final source = await clip();
    expect(source.toJson('source.wav').containsKey('commentSource'), false);
    final valid = geometry(source).splitSources(5000000).right.toJson();
    for (final raw in [
      null,
      [],
      {},
      {...valid, 'schemaVersion': 2},
      {...valid, 'anchorId': ''},
      {...valid, 'unit': 'timeline'},
      {
        ...valid,
        'ancestors': [
          {'anchorId': 'old', 'start': -1, 'end': 2, 'endInclusive': true},
        ],
      },
      {
        ...valid,
        'ancestors': [
          {
            'anchorId': valid['anchorId'],
            'start': 0,
            'end': 2,
            'endInclusive': true,
          },
        ],
      },
      {
        ...valid,
        'ancestors': [
          {'anchorId': 'old', 'start': 3, 'end': 2, 'endInclusive': true},
        ],
      },
      {
        ...valid,
        'ancestors': [
          {
            'anchorId': 'old',
            'start': double.nan,
            'end': 2,
            'endInclusive': true,
          },
        ],
      },
    ]) {
      expect(ProjectCommentClipSource.tryParse(raw), isNull);
    }
    expect(
      ProjectCommentClipSource.tryParse(jsonDecode(jsonEncode(valid)))!
          .toJson(),
      valid,
    );
  });
}
