import 'dart:convert';

import 'package:crypto/crypto.dart';

import 'package:mixroom/models/project_comments.dart';
import 'package:mixroom/models/project_comment_clip_source.dart';
import 'package:uuid/uuid.dart';

/// Current geometry supplied by the editor's existing duration/trim mapping.
/// No screen coordinates or native engine IDs enter a saved anchor.
class CommentClipGeometry {
  const CommentClipGeometry({
    required this.clipRef,
    required this.laneRef,
    required this.startUs,
    required this.durationUs,
    required this.sourceStartUs,
    required this.sourceEndUs,
    this.midiSourceTempo,
    this.reversed = false,
    this.commentSource,
  });

  final String clipRef, laneRef;
  final int startUs, durationUs, sourceStartUs, sourceEndUs;
  final double? midiSourceTempo;
  final bool reversed;
  final ProjectCommentClipSource? commentSource;

  ProjectCommentClipSource? get _source =>
      commentSource?.isMidi == (midiSourceTempo != null) ? commentSource : null;
  String get anchorId => _source?.anchorId ?? clipRef;

  double _sourcePosition(num microseconds) => midiSourceTempo == null
      ? microseconds.toDouble()
      : microseconds * midiSourceTempo! / 60000000;

  /// A copy can replace its source during an AI edit. Retain source ownership
  /// so existing comments can follow it if the original is removed.
  ProjectCommentClipSource copiedSource() => ProjectCommentClipSource(
    anchorId: const Uuid().v4(),
    isMidi: midiSourceTempo != null,
    ancestors: [
      ...?_source?.ancestors,
      ProjectCommentSourceSpan(
        anchorId: anchorId,
        start: _sourcePosition(sourceStartUs),
        end: _sourcePosition(sourceEndUs),
        endInclusive: true,
      ),
    ],
  );

  /// Rotate comment identities on both children without changing music clip IDs.
  /// New comments can then distinguish extended/overlapping children; inherited
  /// comments keep their original identity and exact source-span ownership.
  ({ProjectCommentClipSource left, ProjectCommentClipSource right})
  splitSources(int sourceCutUs) {
    final start = _sourcePosition(sourceStartUs);
    final end = _sourcePosition(sourceEndUs);
    final cut = _sourcePosition(sourceCutUs);
    if (!_valid || cut <= start || cut >= end) {
      throw ArgumentError.value(sourceCutUs, 'sourceCutUs');
    }
    final inherited = [
      ...?_source?.ancestors,
      ProjectCommentSourceSpan(
        anchorId: anchorId,
        start: start,
        end: end,
        endInclusive: true,
      ),
    ];
    ProjectCommentClipSource child(double from, double to, bool includeEnd) =>
        ProjectCommentClipSource(
          anchorId: const Uuid().v4(),
          isMidi: midiSourceTempo != null,
          ancestors: inherited
              .map((span) => span.intersect(from, to, includeEnd: includeEnd))
              .whereType<ProjectCommentSourceSpan>()
              .toList(),
        );
    return (left: child(start, cut, false), right: child(cut, end, true));
  }

  bool get _valid =>
      durationUs > 0 &&
      sourceEndUs > sourceStartUs &&
      (midiSourceTempo == null ||
          (midiSourceTempo!.isFinite && midiSourceTempo! > 0));

  ProjectCommentAnchor? anchorAt(int timeUs) {
    if (!_valid || timeUs < startUs || timeUs > startUs + durationUs) {
      return null;
    }
    final fraction = (timeUs - startUs) / durationUs;
    final source = reversed
        ? sourceEndUs - fraction * (sourceEndUs - sourceStartUs)
        : sourceStartUs + fraction * (sourceEndUs - sourceStartUs);
    return midiSourceTempo == null
        ? ClipCommentAnchor.audio(
            clipRef: anchorId,
            sourceTimeUs: source.round(),
          )
        : ClipCommentAnchor.midi(
            clipRef: anchorId,
            sourceBeat: source * midiSourceTempo! / 60000000,
          );
  }

  int? resolve(ClipCommentAnchor anchor) {
    if (!_valid || anchor.isAudio != (midiSourceTempo == null)) {
      return null;
    }
    final source = anchor.isAudio
        ? anchor.sourceTimeUs!.toDouble()
        : anchor.sourceBeat! * 60000000 / midiSourceTempo!;
    if (anchor.clipRef != anchorId &&
        !(_source?.ancestors.any(
              (span) =>
                  span.anchorId == anchor.clipRef &&
                  span.contains(
                    anchor.isAudio
                        ? anchor.sourceTimeUs!.toDouble()
                        : anchor.sourceBeat!,
                  ),
            ) ??
            false)) {
      return null;
    }
    // Rounding at source-microsecond precision is not an out-of-bounds trim.
    if (source < sourceStartUs - .5 || source > sourceEndUs + .5) return null;
    final fraction = reversed
        ? (sourceEndUs - source) / (sourceEndUs - sourceStartUs)
        : (source - sourceStartUs) / (sourceEndUs - sourceStartUs);
    return startUs + (fraction.clamp(0.0, 1.0) * durationUs).round();
  }
}

/// Shared by pins and Locate/list details. Ambiguous inherited mappings never
/// choose a different clip merely because it appears first in the arrangement.
({int index, int timeUs})? resolveCommentClipAnchor(
  ClipCommentAnchor anchor,
  Iterable<CommentClipGeometry> clips,
) {
  ({int index, int timeUs})? result;
  var direct = false;
  var matches = 0;
  var index = 0;
  for (final clip in clips) {
    final time = clip.resolve(anchor);
    if (time != null) {
      final matchesDirectly = clip.anchorId == anchor.clipRef;
      if (matchesDirectly && !direct) {
        matches = 0;
        direct = true;
      }
      if (!direct || matchesDirectly) {
        matches++;
        result = (index: index, timeUs: time);
      }
    }
    index++;
  }
  return matches == 1 ? result : null;
}

/// Navigation always retains the original saved position as a last resort.
/// This fallback does not authorize edits against an unresolved clip.
int commentNavigationTime(ProjectCommentThread thread,
    Iterable<CommentClipGeometry> clips, {required bool canResolve}) {
  if (canResolve) {
    final anchor = thread.anchor;
    if (anchor is TimelineCommentAnchor) return anchor.timeUs;
    if (anchor is ClipCommentAnchor) {
      final resolved = resolveCommentClipAnchor(anchor, clips);
      if (resolved != null) return resolved.timeUs;
    }
  }
  return thread.creationContext.timeUs;
}

/// Preserve valid logical IDs. Legacy missing/duplicate IDs resolve identically
/// on reopening the same source; the normal editable save persists them.
void normalizeCommentClipIdentities(
  List<dynamic> tracks,
  String projectId, {
  String? cloudProjectId,
}) {
  final cloud = cloudProjectId?.trim() ?? '';
  Object? canonical(Object? value) => value is Map
      ? {for (final key in value.keys.cast<String>().toList()..sort())
          key: canonical(value[key])}
      : value is List ? value.map(canonical).toList() : value;
  final used = <String>{};
  final reserved = tracks
      .whereType<Map>()
      .map((track) => (track['clipId'] ?? '').toString().trim())
      .where((id) => id.isNotEmpty)
      .toSet();
  for (var index = 0; index < tracks.length; index++) {
    final track = tracks[index];
    if (track is! Map) continue;
    final existing = (track['clipId'] ?? '').toString().trim();
    if (existing.isNotEmpty &&
        existing.length <= 256 &&
        !RegExp(r'[\x00-\x1f\x7f]').hasMatch(existing) &&
        used.add(existing)) {
      continue;
    }
    final entry = Map<String, dynamic>.from(track);
    if (cloud.isNotEmpty && entry['fileName'] is String) {
      // Bundle export/import may transcode WAV <-> FLAC without changing the
      // source clip. Keep that encoding change out of its annotation identity.
      entry['fileName'] = (entry['fileName'] as String)
          .replaceFirst(RegExp(r'\.(?:wav|flac)$', caseSensitive: false), '.audio');
    }
    final identity = <String, dynamic>{
      'project': cloud.isEmpty ? projectId : 'mixroom:cloud-project:$cloud',
      'index': index,
      // Ignore transient project-open metadata and retain entry source facts.
      'entry': cloud.isEmpty ? track : canonical(entry),
    };
    final digest = sha256.convert(utf8.encode(jsonEncode(identity))).toString();
    var id = const Uuid().v5(
      Namespace.url.value,
      'mixroom-comment-clip:$digest',
    );
    while (reserved.contains(id) || used.contains(id)) {
      id = const Uuid().v5(Namespace.url.value, 'mixroom-comment-clip:$id');
    }
    track['clipId'] = id;
    used.add(id);
  }
}
