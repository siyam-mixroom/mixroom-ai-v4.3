import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:mixroom/helpers/project_comment_anchor_resolver.dart';
import 'package:mixroom/models/project_comments.dart';
import 'package:mixroom/models/project_comment_clip_source.dart';

import 'support/project_comments_fixture.dart';

void main() {
  test('navigation keeps saved time for missing, trimmed and foreign anchors', () {
    final raw = commentThreadJson();
    raw['anchor'] = ClipCommentAnchor.audio(
      clipRef: 'bass', sourceTimeUs: 5000000).toJson();
    (raw['creationContext'] as Map)['clipRef'] = 'bass';
    final thread = ProjectCommentThread.fromJson(raw);
    const clip = CommentClipGeometry(clipRef: 'bass', laneRef: 'lane-1',
      startUs: 10000000, durationUs: 8000000,
      sourceStartUs: 1500000, sourceEndUs: 9500000);
    expect(commentNavigationTime(thread, [clip], canResolve: true), 13500000);
    expect(commentNavigationTime(thread, [], canResolve: true), 4500000);
    expect(commentNavigationTime(thread, [clip], canResolve: false), 4500000);
    const trimmed = CommentClipGeometry(clipRef: 'bass', laneRef: 'lane-1',
      startUs: 10000000, durationUs: 500000,
      sourceStartUs: 1500000, sourceEndUs: 2000000);
    expect(commentNavigationTime(thread, [trimmed], canResolve: true), 4500000);
    expect(commentNavigationTime(commentThread(), [], canResolve: true), 4500000);
  });

  test('AI copy then delete retains split ancestry through save and reopen', () {
    const original = CommentClipGeometry(clipRef: 'bass', laneRef: 'lane-1',
      startUs: 2500000, durationUs: 10000000,
      sourceStartUs: 0, sourceEndUs: 10000000);
    final oldAnchor = original.anchorAt(7500000) as ClipCommentAnchor;
    final split = original.splitSources(2000000);
    final child = CommentClipGeometry(clipRef: 'child', laneRef: 'lane-1',
      startUs: 4500000, durationUs: 8000000,
      sourceStartUs: 2000000, sourceEndUs: 10000000, commentSource: split.right);
    final recentAnchor = child.anchorAt(7500000) as ClipCommentAnchor;
    final copy = CommentClipGeometry(clipRef: 'replacement', laneRef: 'lane-2',
      startUs: 12000000, durationUs: 8000000,
      sourceStartUs: 2000000, sourceEndUs: 10000000,
      commentSource: ProjectCommentClipSource.tryParse(
        jsonDecode(jsonEncode(child.copiedSource().toJson()))));
    expect(resolveCommentClipAnchor(recentAnchor, [copy, child]),
      (index: 1, timeUs: 7500000));
    for (final anchor in [oldAnchor, recentAnchor]) {
      expect(resolveCommentClipAnchor(anchor, [copy]),
        (index: 0, timeUs: 15000000));
    }
    // Two inherited destinations remain ambiguous, never edit an arbitrary copy.
    expect(resolveCommentClipAnchor(oldAnchor, [child, copy]), isNull);
  });

  test('cloud legacy identities survive cache UUIDs, ordering and transcoding', () {
    final source = <dynamic>[
      {'fileName': '音源.wav', 'rowId': 1, 'offset': 2, 'facts': {'b': 2, 'a': 1}},
      {'clipId': 'duplicate', 'fileName': 'midi.wav', 'clipKind': 'midi'},
      {'clipId': 'duplicate', 'fileName': '音源.wav', 'rowId': 2},
    ];
    final downloaded = <dynamic>[
      {'facts': {'a': 1, 'b': 2}, 'offset': 2, 'rowId': 1, 'fileName': '音源.flac'},
      {'clipKind': 'midi', 'fileName': 'midi.flac', 'clipId': 'duplicate'},
      {'rowId': 2, 'fileName': '音源.flac', 'clipId': 'duplicate'},
    ];
    normalizeCommentClipIdentities(source, 'owner-local', cloudProjectId: 'cloud-1');
    normalizeCommentClipIdentities(downloaded, 'viewer-cache', cloudProjectId: 'cloud-1');
    expect(source.map((t) => t['clipId']), downloaded.map((t) => t['clipId']));
    expect(source.map((t) => t['clipId']).toSet(), hasLength(3));
    expect(source[1]['clipId'], 'duplicate');
    final anotherMember = <dynamic>[{'fileName': '音源.wav', 'rowId': 1,
      'offset': 2, 'facts': {'b': 2, 'a': 1}}];
    normalizeCommentClipIdentities(anotherMember, 'owner-local', cloudProjectId: 'frozen-2');
    expect(anotherMember.single['clipId'], isNot(source.first['clipId']));
  });

  CommentClipGeometry geometry({
    int start = 10000000,
    int duration = 4000000,
    int trimStart = 2000000,
    int trimEnd = 6000000,
    bool reverse = false,
    double? midiTempo,
    String id = 'clip',
    ProjectCommentClipSource? source,
  }) => CommentClipGeometry(
    clipRef: id,
    laneRef: 'lane',
    startUs: start,
    durationUs: duration,
    sourceStartUs: trimStart,
    sourceEndUs: trimEnd,
    reversed: reverse,
    midiSourceTempo: midiTempo,
    commentSource: source,
  );

  for (final midi in [false, true]) {
    group(midi ? 'MIDI splits' : 'audio splits', () {
      final tempo = midi ? 120.0 : null;
      CommentClipGeometry original() => geometry(midiTempo: tempo);
      CommentClipGeometry left(
        ProjectCommentClipSource source, {
        int end = 4000000,
      }) => geometry(
        midiTempo: tempo,
        source: source,
        trimEnd: end,
        duration: end - 2000000,
      );
      CommentClipGeometry right(
        ProjectCommentClipSource source, {
        int start = 12000000,
        int trimStart = 4000000,
        int trimEnd = 6000000,
        bool reverse = false,
      }) => geometry(
        id: 'right',
        source: source,
        midiTempo: tempo,
        start: start,
        trimStart: trimStart,
        trimEnd: trimEnd,
        duration: trimEnd - trimStart,
        reverse: reverse,
      );

      test(
        'retained points, internal boundary and original end choose one child',
        () {
          final before = original();
          final split = before.splitSources(4000000);
          final children = [left(split.left), right(split.right)];
          for (final (time, child) in [
            (11000000, 0),
            (12000000, 1),
            (13000000, 1),
            (14000000, 1),
          ]) {
            final anchor = before.anchorAt(time) as ClipCommentAnchor;
            expect(resolveCommentClipAnchor(anchor, children), (
              index: child,
              timeUs: time,
            ));
            expect(anchor.toJson(), before.anchorAt(time)!.toJson());
          }
        },
      );

      test(
        'move, trim, reverse, stretch, deletion and Undo geometry stay exact',
        () {
          final before = original();
          final anchor = before.anchorAt(13000000) as ClipCommentAnchor;
          final split = before.splitSources(4000000);
          final a = left(split.left);
          expect(
            resolveCommentClipAnchor(anchor, [
              a,
              right(split.right, start: 20000000),
            ]),
            (index: 1, timeUs: 21000000),
          );
          expect(
            resolveCommentClipAnchor(anchor, [
              a,
              right(split.right, trimEnd: 4500000),
            ]),
            isNull,
          );
          expect(resolveCommentClipAnchor(anchor, [a]), isNull);
          expect(resolveCommentClipAnchor(anchor, [before]), (
            index: 0,
            timeUs: 13000000,
          ));
          if (!midi) {
            final nearStart = before.anchorAt(12500000) as ClipCommentAnchor;
            expect(
              resolveCommentClipAnchor(nearStart, [
                a,
                right(split.right, reverse: true),
              ]),
              (index: 1, timeUs: 13500000),
            );
          }
          final stretched = CommentClipGeometry(
            clipRef: 'right',
            laneRef: 'moved-row',
            startUs: 20000000,
            durationUs: 4000000,
            sourceStartUs: 4000000,
            sourceEndUs: 6000000,
            midiSourceTempo: tempo,
            commentSource: split.right,
          );
          expect(resolveCommentClipAnchor(anchor, [a, stretched]), (
            index: 1,
            timeUs: 22000000,
          ));
        },
      );

      test('repeated splits retain old and newly posted child anchors after JSON round trip', () {
        final before = original();
        final first = before.splitSources(4000000);
        final parent = right(first.right);
        final old = before.anchorAt(13500000) as ClipCommentAnchor;
        final recent = parent.anchorAt(13500000) as ClipCommentAnchor;
        expect(recent.clipRef, isNot('right'));
        final second = parent.splitSources(5000000);
        ProjectCommentClipSource reload(ProjectCommentClipSource source) =>
            ProjectCommentClipSource.tryParse(
              jsonDecode(jsonEncode(source.toJson())),
            )!;
        final children = [
          left(reload(first.left)),
          right(reload(second.left), trimEnd: 5000000),
          geometry(
            id: 'last',
            source: reload(second.right),
            midiTempo: tempo,
            start: 20000000,
            trimStart: 5000000,
            trimEnd: 6000000,
            duration: 1000000,
          ),
        ];
        expect(resolveCommentClipAnchor(old, children), (
          index: 2,
          timeUs: 20500000,
        ));
        expect(resolveCommentClipAnchor(recent, children), (
          index: 2,
          timeUs: 20500000,
        ));
        final boundary = parent.anchorAt(13000000) as ClipCommentAnchor;
        expect(resolveCommentClipAnchor(boundary, children), (
          index: 2,
          timeUs: 20000000,
        ));
      });

      test('extended children and new comments never steal inherited pins; duplicates stay independent', () {
        final before = original();
        final old = before.anchorAt(13000000) as ClipCommentAnchor;
        final split = before.splitSources(4000000);
        // The left child is re-extended over the right child's source content.
        final extended = left(split.left, end: 6000000);
        final b = right(split.right);
        final newLeft = extended.anchorAt(13000000) as ClipCommentAnchor;
        final newRight = b.anchorAt(13000000) as ClipCommentAnchor;
        final duplicate = geometry(id: 'duplicate', midiTempo: tempo);
        expect(resolveCommentClipAnchor(old, [extended, b, duplicate]), (
          index: 1,
          timeUs: 13000000,
        ));
        expect(resolveCommentClipAnchor(newLeft, [extended, b, duplicate]), (
          index: 0,
          timeUs: 13000000,
        ));
        expect(resolveCommentClipAnchor(newRight, [extended, b, duplicate]), (
          index: 1,
          timeUs: 13000000,
        ));
        expect(resolveCommentClipAnchor(old, [extended, duplicate]), isNull);
      });
    });
  }

  test(
    'MIDI ancestor spans remain beats when source time is rescaled with tempo',
    () {
      final original = geometry(midiTempo: 120);
      final anchor = original.anchorAt(13000000) as ClipCommentAnchor;
      final split = original.splitSources(4000000);
      final slowed = geometry(
        id: 'right',
        source: split.right,
        midiTempo: 60,
        start: 20000000,
        trimStart: 8000000,
        trimEnd: 12000000,
        duration: 4000000,
      );
      expect(resolveCommentClipAnchor(anchor, [slowed]), (
        index: 0,
        timeUs: 22000000,
      ));
    },
  );

  test(
    'ambiguous metadata and mismatched kinds never choose an arbitrary clip',
    () {
      final before = geometry();
      final anchor = before.anchorAt(13000000) as ClipCommentAnchor;
      final split = before.splitSources(4000000);
      final a = geometry(
        id: 'right',
        source: split.right,
        trimStart: 4000000,
        duration: 2000000,
        start: 12000000,
      );
      final b = geometry(
        id: 'forged-duplicate',
        source: split.right,
        trimStart: 4000000,
        duration: 2000000,
        start: 22000000,
      );
      expect(resolveCommentClipAnchor(anchor, [a, b]), isNull);
      expect(
        geometry(
          id: 'right',
          source: split.right,
          midiTempo: 120,
        ).resolve(anchor),
        isNull,
      );
      expect(() => before.splitSources(6000000), throwsArgumentError);
    },
  );

  test(
    'audio anchor follows move and stretch without changing its source point',
    () {
      final anchor = geometry().anchorAt(11000000) as ClipCommentAnchor;
      expect(anchor.sourceTimeUs, 3000000);
      expect(geometry(start: 20000000).resolve(anchor), 21000000);
      expect(
        geometry(start: 20000000, duration: 8000000).resolve(anchor),
        22000000,
      );
      expect(anchor.sourceTimeUs, 3000000);
    },
  );

  test(
    'trimmed-out points are unavailable while retained points remain exact',
    () {
      final anchor = geometry().anchorAt(11000000) as ClipCommentAnchor;
      expect(geometry(trimStart: 4000000).resolve(anchor), isNull);
      expect(
        geometry(trimStart: 3000000, duration: 3000000).resolve(anchor),
        10000000,
      );
      expect(geometry().anchorAt(9999999), isNull);
      expect(geometry().anchorAt(14000001), isNull);
    },
  );

  test('reverse uses the same source point and supports exact clip ends', () {
    final anchor = geometry().anchorAt(11000000) as ClipCommentAnchor;
    expect(geometry(reverse: true).resolve(anchor), 13000000);
    final end = geometry().anchorAt(14000000) as ClipCommentAnchor;
    expect(geometry().resolve(end), 14000000);
    expect(geometry(reverse: true).resolve(end), 10000000);
  });

  test('MIDI anchors retain source beats across a project tempo change', () {
    final anchor =
        geometry(midiTempo: 120).anchorAt(11000000) as ClipCommentAnchor;
    expect(anchor.sourceBeat, 6);
    expect(
      geometry(duration: 8000000, midiTempo: 120).resolve(anchor),
      12000000,
    );
    // Legacy MIDI source times are rescaled with the tempo; beats stay fixed.
    expect(
      geometry(
        duration: 8000000,
        trimStart: 4000000,
        trimEnd: 12000000,
        midiTempo: 60,
      ).resolve(anchor),
      12000000,
    );
  });

  test('wrong clip or source kind never attaches to an unrelated target', () {
    expect(
      geometry().resolve(
        ClipCommentAnchor.audio(clipRef: 'other', sourceTimeUs: 3000000),
      ),
      isNull,
    );
    expect(
      geometry().resolve(
        ClipCommentAnchor.midi(clipRef: 'clip', sourceBeat: 6),
      ),
      isNull,
    );
    expect(geometry(duration: 0).anchorAt(10000000), isNull);
  });

  test(
    'legacy missing and duplicate identities normalize stably and uniquely',
    () {
      final original = <dynamic>[
        {'clipId': 'existing', 'fileName': 'a.wav'},
        {'clipId': 'existing', 'fileName': 'b.wav'},
        {'fileName': 'a.wav'},
      ];
      final second = jsonDecode(jsonEncode(original)) as List<dynamic>;
      normalizeCommentClipIdentities(original, 'source-project');
      normalizeCommentClipIdentities(second, 'source-project');
      expect(original, second);
      expect((original.first as Map)['clipId'], 'existing');
      expect(
        original.map((clip) => (clip as Map)['clipId']).toSet(),
        hasLength(3),
      );
      final before = jsonEncode(original);
      normalizeCommentClipIdentities(original, 'source-project');
      expect(jsonEncode(original), before);
    },
  );
}
