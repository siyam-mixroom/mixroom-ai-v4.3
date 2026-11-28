import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mixroom/ai_agent/ai_agent_task_plan.dart';
import 'package:mixroom/widgets/ai_agent_task_progress.dart';

void main() {
  testWidgets('a resumed plan shows progress and ignores stale revisions', (
    tester,
  ) async {
    final current = AiAgentTaskPlan.fromFrame({
      'revision': 2,
      'objective': 'Arrange the chorus',
      'steps': [
        {'description': 'Choose the key', 'status': 'completed'},
        {'description': 'Write the bass', 'status': 'in_progress'},
        {'description': 'Render the chorus', 'status': 'pending'},
        {'description': 'Check the vocal', 'status': 'blocked'},
      ],
    })!;
    expect(
      AiAgentTaskPlan.fromFrame({
        'revision': 1,
        'objective': 'Old objective',
        'steps': [],
      }, current: current),
      same(current),
    );
    var cancelled = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 320,
              child: AiAgentTaskProgress(
                plan: current,
                onStop: () => cancelled = true,
              ),
            ),
          ),
        ),
      ),
    );
    expect(find.text('Arrange the chorus'), findsOneWidget);
    expect(find.text('1/4'), findsOneWidget);
    for (final icon in [
      Icons.check_circle_outline,
      Icons.pending_outlined,
      Icons.radio_button_unchecked,
      Icons.block_outlined,
    ]) {
      expect(find.byIcon(icon), findsOneWidget);
    }
    await tester.tap(find.byTooltip('Cancel'));
    expect(cancelled, isTrue);
  });
}
