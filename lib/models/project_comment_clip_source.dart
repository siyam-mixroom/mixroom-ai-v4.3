/// Optional music metadata for comments on split clips. Coordinates use audio
/// source microseconds or MIDI source beats, never timeline positions.
class ProjectCommentClipSource {
  ProjectCommentClipSource({
    required this.anchorId,
    required this.isMidi,
    required List<ProjectCommentSourceSpan> ancestors,
  }) : ancestors = List.unmodifiable(ancestors);

  final String anchorId;
  final bool isMidi;
  final List<ProjectCommentSourceSpan> ancestors;

  Map<String, Object?> toJson() => {
    'schemaVersion': 1,
    'anchorId': anchorId,
    'unit': isMidi ? 'beats' : 'microseconds',
    'ancestors': ancestors.map((span) => span.toJson()).toList(),
  };

  /// Unknown/damaged optional metadata cannot prevent music from opening.
  static ProjectCommentClipSource? tryParse(Object? raw) {
    if (raw is! Map ||
        raw['schemaVersion'] != 1 ||
        !_validId(raw['anchorId']) ||
        !const ['microseconds', 'beats'].contains(raw['unit']) ||
        raw['ancestors'] is! List) {
      return null;
    }
    final spans = <ProjectCommentSourceSpan>[];
    final ids = <String>{raw['anchorId'] as String};
    for (final value in raw['ancestors'] as List) {
      if (value is! Map ||
          !_validId(value['anchorId']) ||
          !ids.add(value['anchorId'] as String) ||
          value['start'] is! num ||
          value['end'] is! num ||
          value['endInclusive'] is! bool) {
        return null;
      }
      final start = (value['start'] as num).toDouble();
      final end = (value['end'] as num).toDouble();
      if (!start.isFinite ||
          !end.isFinite ||
          start < 0 ||
          end < start ||
          end == start && value['endInclusive'] != true) {
        return null;
      }
      spans.add(
        ProjectCommentSourceSpan(
          anchorId: value['anchorId'] as String,
          start: start,
          end: end,
          endInclusive: value['endInclusive'] as bool,
        ),
      );
    }
    return ProjectCommentClipSource(
      anchorId: raw['anchorId'] as String,
      isMidi: raw['unit'] == 'beats',
      ancestors: spans,
    );
  }

  static bool _validId(Object? value) =>
      value is String &&
      value.isNotEmpty &&
      value.length <= 256 &&
      value.trim() == value &&
      !RegExp(r'[\x00-\x1f\x7f]').hasMatch(value);
}

/// One retained ancestor, restricted to the source content owned by this child.
/// Internal split ends are exclusive; the final source endpoint is inclusive.
class ProjectCommentSourceSpan {
  const ProjectCommentSourceSpan({
    required this.anchorId,
    required this.start,
    required this.end,
    required this.endInclusive,
  });

  final String anchorId;
  final double start, end;
  final bool endInclusive;

  bool contains(double point) =>
      point >= start && (point < end || endInclusive && point == end);

  ProjectCommentSourceSpan? intersect(
    double from,
    double to, {
    required bool includeEnd,
  }) {
    final first = start > from ? start : from;
    final last = end < to ? end : to;
    final inclusive =
        (last != end || endInclusive) && (last != to || includeEnd);
    if (first > last || first == last && !inclusive) return null;
    return ProjectCommentSourceSpan(
      anchorId: anchorId,
      start: first,
      end: last,
      endInclusive: inclusive,
    );
  }

  Map<String, Object?> toJson() => {
    'anchorId': anchorId,
    'start': start,
    'end': end,
    'endInclusive': endInclusive,
  };
}
