import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

enum DawPetPhase { idle, thinking, working, done, needsInput, failed, stopped }

abstract interface class DawPetSpeech {
  bool get supported;

  /// Completes when speech ends, or returns false if it was stopped/unavailable.
  Future<bool> speak(String text, String language);
  Future<void> stop();
}

class NativeDawPetSpeech implements DawPetSpeech {
  static const channel = MethodChannel('mixroom/daw_pet_speech');

  @override
  bool get supported =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.macOS;

  @override
  Future<bool> speak(String text, String language) async {
    if (!supported) return false;
    try {
      return await channel.invokeMethod<bool>('speak', {
            'text': text,
            'language': language,
          }) ??
          false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  @override
  Future<void> stop() async {
    if (!supported) return;
    try {
      await channel.invokeMethod<void>('stop');
    } on PlatformException {
      // Speech is optional; it must never interrupt the editor's AI workflow.
    } on MissingPluginException {
      // Older native hosts can still display the companion.
    }
  }
}

/// UI-only observer of the real chat flow. It never submits or applies AI work.
class DawPetController extends ChangeNotifier {
  DawPetController({DawPetSpeech? speech, this.speechAllowed})
    : _speech = speech ?? NativeDawPetSpeech();

  final DawPetSpeech _speech;
  final bool Function()? speechAllowed;
  bool enabled = true;
  DawPetPhase phase = DawPetPhase.idle;
  bool readRepliesAloud = false;
  bool speaking = false;
  bool speechUnavailable = false;
  bool _speechSuppressed = false;
  bool _disposed = false;
  int? _flowId;
  bool _flowFailed = false;
  int _speechGeneration = 0;
  String prompt = '';
  String reply = '';
  String language = 'en';

  bool get voiceSupported => _speech.supported;
  bool get busy =>
      phase == DawPetPhase.thinking || phase == DawPetPhase.working;

  Map<String, Object> get settings => {
    'enabled': enabled,
    'readRepliesAloud': readRepliesAloud,
  };

  void restoreSettings(Object? value) {
    final json = value is Map ? value : const {};
    configure(
      enabled: json['enabled'] != false,
      readRepliesAloud: json['readRepliesAloud'] == true,
    );
  }

  void configure({required bool enabled, required bool readRepliesAloud}) {
    if (_disposed) return;
    this.enabled = enabled;
    this.readRepliesAloud = readRepliesAloud;
    if (!enabled || !readRepliesAloud) stopSpeaking();
    notifyListeners();
  }

  void begin(int flowId, String text) {
    if (_disposed) return;
    stopSpeaking();
    _flowId = flowId;
    _flowFailed = false;
    prompt = text;
    reply = '';
    phase = DawPetPhase.thinking;
    speechUnavailable = false;
    notifyListeners();
  }

  void working(int flowId) {
    if (_disposed || _flowId != flowId || !busy) return;
    phase = DawPetPhase.working;
    notifyListeners();
  }

  void fail(int? flowId) {
    if (_disposed || flowId == null || _flowId != flowId) return;
    _flowFailed = true;
    phase = DawPetPhase.failed;
    stopSpeaking();
    notifyListeners();
  }

  void complete(
    int flowId, {
    required String text,
    required String language,
    bool needsInput = false,
    bool failed = false,
  }) {
    if (_disposed || _flowId != flowId) return;
    _flowId = null;
    reply = text.trim();
    this.language = language;
    phase = failed || _flowFailed
        ? DawPetPhase.failed
        : needsInput
        ? DawPetPhase.needsInput
        : DawPetPhase.done;
    notifyListeners();
    if (phase != DawPetPhase.failed && readRepliesAloud) {
      unawaited(readReply());
    }
  }

  /// A flow that exits without delivering a reply is not a successful request.
  void end(int flowId) {
    if (_disposed || _flowId != flowId) return;
    _flowId = null;
    phase = DawPetPhase.failed;
    notifyListeners();
  }

  void cancel(int flowId) {
    if (_disposed || _flowId != flowId) return;
    _flowId = null;
    phase = _flowFailed ? DawPetPhase.failed : DawPetPhase.stopped;
    stopSpeaking();
    notifyListeners();
  }

  void dismiss() {
    if (_disposed || busy) return;
    stopSpeaking();
    phase = DawPetPhase.idle;
    notifyListeners();
  }

  void setSpeechSuppressed(bool value) {
    if (_disposed || _speechSuppressed == value) return;
    _speechSuppressed = value;
    if (value) stopSpeaking();
  }

  Future<void> readReply() async {
    if (_disposed ||
        _speechSuppressed ||
        !enabled ||
        !(speechAllowed?.call() ?? true) ||
        !voiceSupported ||
        busy ||
        reply.isEmpty) {
      return;
    }
    final text = dawPetSpeechText(reply);
    if (text.isEmpty) return;
    final generation = ++_speechGeneration;
    speaking = true;
    speechUnavailable = false;
    notifyListeners();
    bool finished = false;
    try {
      // Platform channel order guarantees stop precedes the replacement speech.
      await _speech.stop();
      if (_disposed || generation != _speechGeneration) return;
      finished = await _speech.speak(text, language);
    } catch (_) {
      // An unavailable system voice must not turn a delivered reply into failure.
    }
    if (_disposed || generation != _speechGeneration) return;
    speaking = false;
    speechUnavailable = !finished;
    notifyListeners();
  }

  void stopSpeaking() {
    ++_speechGeneration;
    final wasSpeaking = speaking;
    speaking = false;
    unawaited(_speech.stop().catchError((Object _) {}));
    if (!_disposed && wasSpeaking) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    stopSpeaking();
    super.dispose();
  }
}

/// Speak prose, not Markdown formatting, code blocks or link destinations.
String dawPetSpeechText(String text) => text
    .replaceAll(RegExp(r'```[\s\S]*?```'), '')
    .replaceAllMapped(RegExp(r'!?\[([^\]]*)\]\([^)]*\)'), (m) => m[1]!)
    .replaceAll(RegExp(r'https?://\S+'), '')
    .replaceAll(RegExp(r'^\s{0,3}(?:#{1,6}\s+|[-*+>]\s+)', multiLine: true), '')
    .replaceAll(RegExp(r'[*_`~]'), '')
    .replaceAll(RegExp(r'\s+'), ' ')
    .trim();
