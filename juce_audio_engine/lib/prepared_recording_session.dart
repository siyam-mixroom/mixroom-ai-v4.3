/// A single-use writer bound to a verified native input session.
class PreparedRecordingSession {
  const PreparedRecordingSession(
      {required this.token,
      required this.generation,
      required this.path,
      required this.sampleRate,
      required this.bufferFrames,
      required this.channelStart,
      required this.channelCount});

  final String token;
  final int generation;
  final String path;
  final double sampleRate;
  final int bufferFrames;
  final int channelStart;
  final int channelCount;

  static PreparedRecordingSession? fromMap(Map<dynamic, dynamic> map,
      {required String path,
      required int channelStart,
      required int channelCount}) {
    final token = map['token'];
    final generation = map['generation'];
    final rate = map['sampleRate'];
    final frames = map['bufferFrames'];
    if (channelStart < 0 ||
        (channelCount != 1 && channelCount != 2) ||
        map['success'] != true ||
        token is! String ||
        token.isEmpty ||
        generation is! int ||
        generation < 0 ||
        rate is! num ||
        !rate.isFinite ||
        rate <= 1000 ||
        frames is! int ||
        frames <= 0 ||
        map['channelCount'] != channelCount) {
      return null;
    }
    return PreparedRecordingSession(
        token: token,
        generation: generation,
        path: path,
        sampleRate: rate.toDouble(),
        bufferFrames: frames,
        channelStart: channelStart,
        channelCount: channelCount);
  }
}

enum PreparedRecordingTransport { punchIn, startAtPlayhead, startAtLoopStart }

class PreparedRecordingStartResult {
  const PreparedRecordingStartResult(
      {required this.success, required this.diagnosticCode});
  final bool success;
  final String diagnosticCode;
  static const failed = PreparedRecordingStartResult(
      success: false, diagnosticCode: 'actual_state_unavailable');
  factory PreparedRecordingStartResult.fromMap(Map<dynamic, dynamic> map) =>
      PreparedRecordingStartResult(
          success: map['success'] == true,
          diagnosticCode: map['diagnosticCode'] is String
              ? map['diagnosticCode'] as String
              : 'actual_state_unavailable');
}
