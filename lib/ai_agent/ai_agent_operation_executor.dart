import 'ai_agent_contract.g.dart';
import 'ai_agent_journal.dart';
import 'ai_agent_protocol.dart';

typedef AiAgentQueryHandler = Future<Object> Function(
  String name,
  Map<String, dynamic> args,
);
typedef AiAgentBatchHandler = Future<Map<String, dynamic>> Function(
  Map<String, dynamic> frame,
);

/// Dispatches an authorized frame to the editor and records mutation receipts.
class AiAgentOperationExecutor {
  const AiAgentOperationExecutor({
    required this.onQuery,
    required this.onBatch,
    required this.journal,
    required this.stateDigestProvider,
  });

  final AiAgentQueryHandler onQuery;
  final AiAgentBatchHandler onBatch;
  final AiAgentJournal? journal;
  final String Function()? stateDigestProvider;

  Future<Map<String, dynamic>> answerBatch(
    Map<String, dynamic> frame, {
    required String scope,
    required bool Function() stopped,
    required bool Function() expired,
  }) async {
    final batchId = frame['batch_id'] as String;
    Map<String, dynamic> refused() => aiAgentCommandResult(
      batchId: batchId,
      ok: false,
      stateDigest: '',
      rolledBack: true,
      userDeclined: true,
      errorCode: 'user_declined',
      errorMessage: 'The request was stopped.',
    );
    try {
      Future<Map<String, dynamic>> apply() {
        if (stopped()) return Future.value(refused());
        if (expired()) {
          return Future.value(
            aiAgentCommandResult(
              batchId: batchId,
              ok: false,
              stateDigest: '',
              rolledBack: true,
              errorCode: 'stale_state',
              errorMessage: 'This edit expired before it could be applied.',
            ),
          );
        }
        return onBatch(frame);
      }

      final localJournal = journal;
      if (localJournal == null) return await apply();
      final result = await localJournal.execute(scope, batchId, apply);
      if (result != null) {
        if (result['duplicate'] != true || result['ok'] != true) return result;
        final verifiedDigest = stateDigestProvider?.call();
        if (verifiedDigest == null ||
            result['state_digest'] == verifiedDigest) {
          return result;
        }
      }
    } catch (_) {
      // A local failure after starting the edit cannot prove rollback.
    }
    return aiAgentCommandResult(
      batchId: batchId,
      ok: false,
      stateDigest: '',
      errorCode: 'unknown_outcome',
      errorMessage: 'The DAW could not verify this edit. Check the project before retrying.',
    );
  }

  Future<Map<String, dynamic>> answerQuery(
    Map<String, dynamic> frame, {
    required bool stopped,
  }) async {
    final response = <String, dynamic>{
      'type': 'query.result',
      'v': aiAgentWireVersion,
      'query_id': frame['query_id'],
    };
    try {
      if (stopped) {
        throw const AiAgentQueryException('The request was stopped.');
      }
      final args = frame['args'] is Map
          ? Map<String, dynamic>.from(frame['args'] as Map)
          : const <String, dynamic>{};
      final name = frame['name']?.toString() ?? '';
      final result = await onQuery(name, name == 'analysis.midi_trial'
          ? {...args, '_run_id': frame['run_id']}
          : args);
      return {...response, 'ok': true, 'result': result};
    } catch (error, trace) {
      assert(() {
        if (const bool.fromEnvironment('AI_AGENT_NATIVE_E2E')) {
          // Native fixtures use disposable projects and can report query type
          // errors without exposing the request payload.
          print('Native fixture query ${frame['name']}: ${error.runtimeType}\n$trace');
        }
        return true;
      }());
      return {
        ...response,
        'ok': false,
        'error': <String, Object>{
          'code': error is AiAgentQueryException ? error.code : 'query_failed',
          'message': error is AiAgentQueryException
              ? error.message
              : 'The project could not answer that.',
          'retryable': false,
        },
      };
    }
  }
}
