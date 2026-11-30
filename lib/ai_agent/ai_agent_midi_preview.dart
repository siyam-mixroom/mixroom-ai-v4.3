import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:uuid/uuid.dart';

import 'ai_agent_waveform_evaluator.dart';

class AiMidiPreview {
  AiMidiPreview({
    required this.ref,
    required this.run,
    required this.scope,
    required this.source,
    required this.fingerprint,
    required this.sha,
    required this.wave,
    required this.expiration,
  });

  final String ref;
  final String run;
  final String scope;
  final String source;
  final String fingerprint;
  final String sha;
  final File wave;
  final DateTime expiration;
  bool approved = false;
  Timer? cleanup;

  Future<bool> matchesArtifact() async {
    try {
      return (await sha256.bind(wave.openRead()).single).toString() == sha;
    } on FileSystemException {
      return false;
    }
  }
}

/// In-memory capabilities for editor-owned disposable files. A restarted
/// process does not inherit preview grants, even if a journalled question exists.
class AiMidiPreviewStore {
  AiMidiPreviewStore({this.lifetime = const Duration(minutes: 3)});

  final Duration lifetime;
  final _items = <String, AiMidiPreview>{};
  bool _closed = false;

  Future<AiMidiPreview?> retain(
    File render,
    Directory cache, {
    required String run,
    required String scope,
    required String source,
    required String fingerprint,
    required String sha,
  }) async {
    if (_closed || run.isEmpty) return null;
    final room = await AiAgentWaveformEvaluator.createRenderDirectory(cache);
    try {
      final wave = await render.copy('${room.path}/audition.wav');
      if (!_closed) {
        while (_items.length >= 4) {
          discard(_items.keys.first);
        }
        final ref = const Uuid().v4();
        final item = _items[ref] = AiMidiPreview(
          ref: ref,
          run: run,
          scope: scope,
          source: source,
          fingerprint: fingerprint,
          sha: sha,
          wave: wave,
          expiration: DateTime.now().add(lifetime),
        );
        item.cleanup = Timer(lifetime, () => discard(ref));
        return item;
      }
    } on FileSystemException {
      // Unavailable local audio cannot authorize the candidate.
    }
    await _delete(room);
    return null;
  }

  AiMidiPreview? resolve(
    Object? ref, {
    required String run,
    required String scope,
  }) {
    final item = _items[ref];
    if (item == null || item.run != run || item.scope != scope) return null;
    if (!item.expiration.isAfter(DateTime.now())) {
      discard(item.ref);
      return null;
    }
    return item;
  }

  void discardRun(String run, {String? keep}) {
    for (final item in _items.values.toList()) {
      if (item.run == run && item.ref != keep) discard(item.ref);
    }
  }

  void discard(String ref) {
    final item = _items.remove(ref);
    if (item == null) return;
    item.cleanup?.cancel();
    unawaited(_delete(item.wave.parent));
  }

  void clear() {
    for (final ref in _items.keys.toList()) {
      discard(ref);
    }
  }

  void close() {
    _closed = true;
    clear();
  }

  static Future<void> _delete(Directory directory) async {
    try {
      await directory.delete(recursive: true);
    } on FileSystemException {
      // The waveform cache prunes files that survive process termination.
    }
  }
}
