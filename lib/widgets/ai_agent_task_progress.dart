import 'package:flutter/material.dart';
import 'package:mixroom/ai_agent/ai_agent_task_plan.dart';

class AiAgentTaskProgress extends StatelessWidget {
  const AiAgentTaskProgress({
    super.key,
    required this.plan,
    required this.onStop,
  });

  final AiAgentTaskPlan plan;
  final VoidCallback onStop;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final foreground = theme.colorScheme.onSurfaceVariant;
    final completed = plan.steps
        .where((step) => step.status == AiAgentTaskStatus.completed)
        .length;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: theme.colorScheme.outlineVariant),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    plan.objective,
                    style: theme.textTheme.titleSmall,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                Text(
                  '$completed/${plan.steps.length}',
                  style: theme.textTheme.labelSmall,
                ),
                IconButton(
                  tooltip: MaterialLocalizations.of(context).cancelButtonLabel,
                  onPressed: onStop,
                  icon: const Icon(Icons.stop_circle_outlined, size: 20),
                ),
              ],
            ),
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 120),
              child: ListView(
                shrinkWrap: true,
                padding: EdgeInsets.zero,
                children: [
                  for (final step in plan.steps)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 3),
                      child: Row(
                        children: [
                          Icon(
                            switch (step.status) {
                              AiAgentTaskStatus.pending =>
                                Icons.radio_button_unchecked,
                              AiAgentTaskStatus.active =>
                                Icons.pending_outlined,
                              AiAgentTaskStatus.completed =>
                                Icons.check_circle_outline,
                              AiAgentTaskStatus.blocked => Icons.block_outlined,
                            },
                            size: 15,
                            color: foreground,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              step.description,
                              style: theme.textTheme.bodySmall,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
