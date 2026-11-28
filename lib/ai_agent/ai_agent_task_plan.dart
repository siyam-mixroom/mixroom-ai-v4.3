enum AiAgentTaskStatus { pending, active, completed, blocked }

class AiAgentTaskPlan {
  const AiAgentTaskPlan(this.revision, this.objective, this.steps);

  final int revision;
  final String objective;
  final List<({String description, AiAgentTaskStatus status})> steps;

  static AiAgentTaskPlan? fromFrame(Object? data, {AiAgentTaskPlan? current}) {
    if (data is! Map ||
        data['revision'] is! int ||
        data['objective'] is! String ||
        data['steps'] is! List)
      return current;
    final revision = data['revision'] as int;
    if (revision <= (current?.revision ?? 0)) return current;
    final steps = <({String description, AiAgentTaskStatus status})>[];
    for (final step in (data['steps'] as List).whereType<Map>()) {
      final description = step['description'];
      final status = switch (step['status']) {
        'pending' => AiAgentTaskStatus.pending,
        'in_progress' => AiAgentTaskStatus.active,
        'completed' => AiAgentTaskStatus.completed,
        'blocked' => AiAgentTaskStatus.blocked,
        _ => null,
      };
      if (description is! String || status == null) return current;
      steps.add((description: description, status: status));
    }
    if (steps.isEmpty) return current;
    return AiAgentTaskPlan(
      revision,
      data['objective'] as String,
      List.unmodifiable(steps),
    );
  }
}
