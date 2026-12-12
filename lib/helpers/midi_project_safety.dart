import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:collection/collection.dart';
import 'package:mixroom/helpers/general_midi_bank.dart';
import 'package:mixroom/helpers/midi_performance_import.dart';

enum MidiProjectBundleMode { preserve, compatibleCopy }

class MidiProjectSafety {
  static const revisionKey = 'midiPerformanceRevision';
  static const sourceClipKey = 'midiPerformanceSourceClipId';

  static bool protects(Map project) =>
      project[MidiPerformanceImport.projectKey] != null ||
      project.containsKey(revisionKey) ||
      _hasGmInstruments(project['rows']) ||
      _hasGmInstruments(project['tracks']);

  static bool _hasGmInstruments(Object? entries) =>
      entries is List &&
      entries.whereType<Map>().any((entry) => _isGmId(entry['instrumentId']));

  static bool _isGmId(Object? id) =>
      id is String && id.startsWith('mixroom.gm.');

  /// Commits made through the editor compare the loaded revision under the
  /// existing project lock. The revision survives undoing the last import.
  static int? advanceEditorRevision(Map state, Map? current) {
    final protectedCurrent = current != null && protects(current);
    if (!protects(state) && !protectedCurrent) return null;
    final expected = state[revisionKey];
    final actual = current?[revisionKey];
    if ((protectedCurrent && !state.containsKey(revisionKey)) ||
        expected != actual ||
        (current?[MidiPerformanceImport.projectKey] != null &&
            !state.containsKey(MidiPerformanceImport.projectKey)) ||
        (actual != null && (actual is! int || actual <= 0))) {
      throw StateError('MIDI project changed. Reopen it before saving.');
    }
    return ((actual as int?) ?? 0) + 1;
  }

  static void guardMetadataWrite(Map state, Map current) {
    if (!protects(current)) return;
    const equality = DeepCollectionEquality();
    if (state[revisionKey] != current[revisionKey] ||
        !equality.equals(
          state[MidiPerformanceImport.projectKey],
          current[MidiPerformanceImport.projectKey],
        ) ||
        !equality.equals(state['undoHistory'], current['undoHistory']) ||
        !equality.equals(state['tracks'], current['tracks']) ||
        (_hasGmInstruments(current['rows']) &&
            !equality.equals(state['rows'], current['rows']))) {
      throw StateError('This write would discard a MIDI performance revision.');
    }
  }

  /// Applies only to detached, independently imported bundle state.
  static void makeCompatibleCopy(Map<String, dynamic> project) {
    project.remove(MidiPerformanceImport.projectKey);
    project.remove(revisionKey);
    project.remove('undoHistory');
    for (final key in ['rows', 'tracks']) {
      final entries = project[key];
      if (entries is! List) continue;
      project[key] = [
        for (final entry in entries)
          if (entry is Map)
            _compatibleInstrument(entry, removeSource: key == 'tracks')
          else
            entry,
      ];
    }
  }

  static Map<String, dynamic> _compatibleInstrument(
    Map entry, {
    required bool removeSource,
  }) {
    final copy = Map<String, dynamic>.from(entry);
    if (removeSource) copy.remove(sourceClipKey);
    final id = copy['instrumentId'];
    if (!_isGmId(id)) return copy;
    final patch = ComposerGmPatch.resolve(id as String);
    if (patch == null) {
      throw StateError('This General MIDI sound needs a performance copy.');
    }
    final (stockId, name) = switch (patch.category) {
      'drum' => ('sfz.virtuosity.mixroom_drum_kit', 'Mixroom Drum Kit'),
      'guitar' => ('sfz.guitar.steel_acoustic', 'Steel Acoustic Guitar'),
      'bass' => ('mixroom.mellow_sub', 'Mellow Sub'),
      'strings' || 'pad' => ('mixroom.soft_pad', 'Soft Pad'),
      _ => ('sfz.vsco.upright_piano', 'Upright Piano'),
    };
    copy['instrumentId'] = stockId;
    copy['instrumentName'] = name;
    copy['instrumentParams'] = <String, double>{};
    return copy;
  }
}

/// Only MIDI import compounds can use the compressed undo representation.
/// This keeps large note sets with their source archive in one atomic command.
class MidiImportUndoPayload {
  static const _type = 'compressedMidiImportV1';
  static const _maxExpandedBytes = 8 * 1024 * 1024;

  static Map<String, dynamic>? pack(
    Map<String, dynamic> command,
    List<int> encoded, {
    required int byteLimit,
  }) {
    if (encoded.length <= byteLimit) return command;
    if (encoded.length > _maxExpandedBytes || !_isMidiImport(command)) {
      return null;
    }
    final packed = <String, dynamic>{
      'type': _type,
      'data': base64Encode(gzip.encode(encoded)),
    };
    return utf8.encode(jsonEncode(packed)).length <= byteLimit ? packed : null;
  }

  static Map<String, dynamic>? unpack(
    Map<String, dynamic> command, {
    required int byteLimit,
  }) {
    if (command['type'] != _type) return command;
    final data = command['data'];
    if (data is! String || data.length > byteLimit) return null;
    try {
      final output = _LimitedMidiUndoOutput(_maxExpandedBytes);
      gzip.decoder.startChunkedConversion(output)
        ..add(base64Decode(data))
        ..close();
      final expanded = jsonDecode(utf8.decode(output.bytes.takeBytes()));
      return expanded is Map<String, dynamic> && _isMidiImport(expanded)
          ? expanded
          : null;
    } on FormatException {
      return null;
    }
  }

  static bool _isMidiImport(Map command) {
    final actions = command['actions'];
    return command['type'] == 'compound' &&
        actions is List &&
        actions.any(
          (action) =>
              action is Map && action['type'] == 'testMidiPerformanceImport',
        );
  }
}

class _LimitedMidiUndoOutput extends ByteConversionSink {
  _LimitedMidiUndoOutput(this.limit);
  final int limit;
  final bytes = BytesBuilder(copy: false);

  @override
  void add(List<int> chunk) {
    if (chunk.length > limit - bytes.length) {
      throw const FormatException('MIDI undo command exceeds its byte limit.');
    }
    bytes.add(chunk);
  }

  @override
  void addSlice(List<int> chunk, int start, int end, bool isLast) {
    add(chunk.sublist(start, end));
    if (isLast) close();
  }

  @override
  void close() {}
}
