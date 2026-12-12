import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:audio_session/audio_session.dart';
import 'package:flutter/widgets.dart';
import 'package:record/record.dart';

import 'chat_dictation_api.dart';
import 'dictation_waveform.dart';

enum DictationPhase { idle, preparing, recording, transcribing, awaitingInsert }

abstract interface class DictationMic {
  Future<Stream<Uint8List>> start(bool Function() current);
  Future<void> stop();
  Future<void> dispose();
}

class NativeDictationMic implements DictationMic {
  final _recorder = AudioRecorder();
  final _audio = StreamController<Uint8List>();
  StreamSubscription<Uint8List>? _samples;
  StreamSubscription<RecordState>? _states;
  Future<void> Function()? _restoreSession;
  bool _stopping = false;

  Future<void> _prepareIosInput(bool Function() current) async {
    final session = AVAudioSession();
    final category = await session.category;
    await _recorder.ios?.manageAudioSession(false);
    if (category == AVAudioSessionCategory.playAndRecord ||
        category == AVAudioSessionCategory.record ||
        category == AVAudioSessionCategory.multiRoute) {
      return;
    }
    final options = await session.categoryOptions;
    final mode = await session.mode;
    final policy = await session.routeSharingPolicy;
    if (!current()) return;
    const temporary = AVAudioSessionCategory.playAndRecord;
    const temporaryOptions = AVAudioSessionCategoryOptions.defaultToSpeaker;
    await session.setCategory(
      temporary,
      temporaryOptions,
      AVAudioSessionMode.defaultMode,
    );
    _restoreSession = () async {
      // An interruption or another owner may already have reconfigured the session.
      if (await session.category == temporary &&
          (await session.categoryOptions).value == temporaryOptions.value &&
          await session.mode == AVAudioSessionMode.defaultMode) {
        await session.setCategory(category, options, mode, policy);
      }
    };
    await session.setActive(true);
  }

  @override
  Future<Stream<Uint8List>> start(bool Function() current) async {
    if (!await _recorder.hasPermission()) {
      throw const DictationError(
        'Allow microphone access in system settings to dictate.',
      );
    }
    if (!current()) throw const DictationError('Dictation cancelled.');
    if (Platform.isIOS) await _prepareIosInput(current);
    if (!current()) throw const DictationError('Dictation cancelled.');
    final stream = await _recorder.startStream(
      const RecordConfig(
        encoder: AudioEncoder.pcm16bits,
        sampleRate: 16000,
        numChannels: 1,
      ),
    );
    _samples = stream.listen(
      _audio.add,
      onError: _audio.addError,
      onDone: () => unawaited(_audio.close()),
    );
    _states = _recorder.onStateChanged().listen(
      (state) {
        if (!_stopping && state != RecordState.record && !_audio.isClosed) {
          _audio.addError(
            const DictationError('The microphone was interrupted.'),
          );
        }
      },
      onError: (Object error) {
        if (!_audio.isClosed) _audio.addError(error);
      },
    );
    return _audio.stream;
  }

  @override
  Future<void> stop() async {
    _stopping = true;
    await _recorder.stop();
  }

  @override
  Future<void> dispose() async {
    _stopping = true;
    try {
      await _states?.cancel();
      await _samples?.cancel();
      unawaited(_audio.close());
      await _recorder.dispose();
    } finally {
      await _restoreSession?.call();
    }
  }
}

Uint8List dictationWav(Uint8List pcm) {
  final wav = Uint8List(44 + pcm.length);
  final header = ByteData.sublistView(wav);
  wav.setAll(0, 'RIFF'.codeUnits);
  header.setUint32(4, wav.length - 8, Endian.little);
  wav.setAll(8, 'WAVEfmt '.codeUnits);
  header.setUint32(16, 16, Endian.little);
  header.setUint16(20, 1, Endian.little);
  header.setUint16(22, 1, Endian.little);
  header.setUint32(24, 16000, Endian.little);
  header.setUint32(28, 32000, Endian.little);
  header.setUint16(32, 2, Endian.little);
  header.setUint16(34, 16, Endian.little);
  wav.setAll(36, 'data'.codeUnits);
  header.setUint32(40, pcm.length, Endian.little);
  wav.setAll(44, pcm);
  return wav;
}

TextEditingValue insertDictation(TextEditingValue draft, String text) {
  final selection =
      draft.selection.isValid && draft.selection.end <= draft.text.length
      ? draft.selection
      : TextSelection.collapsed(offset: draft.text.length);
  final left = draft.text.substring(0, selection.start);
  final right = draft.text.substring(selection.end);
  final leading =
      left.isNotEmpty &&
      !RegExp(r'[\s(\[{“‘/]$').hasMatch(left) &&
      !RegExp(r'^[,.!?;:，。！？]').hasMatch(text);
  final trailing =
      right.isNotEmpty && !RegExp(r'^[\s,.!?;:)\]}，。！？]').hasMatch(right);
  final insertion = '${leading ? ' ' : ''}$text${trailing ? ' ' : ''}';
  return TextEditingValue(
    text: left + insertion + right,
    selection: TextSelection.collapsed(offset: left.length + insertion.length),
  );
}

class _Take {
  final pcm = BytesBuilder(copy: true);
  final ended = Completer<void>();
  final elapsed = Stopwatch();
  Timer? tick;
  DictationMic? mic;
  Future<void>? opening;
  Future<void>? releasing;
  StreamSubscription<Uint8List>? stream;
  ChatDictationApi? api;
  String? transcript;
  bool edited = false;

  Future<void> release() => releasing ??= _release();
  Future<void> _release() async {
    try {
      await opening;
    } catch (_) {
      /* startup error is handled by start */
    }
    try {
      await stream?.cancel();
    } finally {
      await mic?.dispose();
    }
  }
}

class ChatDictation extends ChangeNotifier {
  ChatDictation({
    required this.draft,
    required this.apiFactory,
    required this.report,
    this.micFactory = NativeDictationMic.new,
  });
  final TextEditingController draft;
  final ChatDictationApi Function() apiFactory;
  final DictationMic Function() micFactory;
  final ValueChanged<String> report;
  DictationPhase phase = DictationPhase.idle;
  final waveform = DictationWaveform();
  static const maxSeconds = 90;
  static const maxPcmBytes = maxSeconds * 32000;
  _Take? _take;
  Future<void>? _closing;
  int get seconds => _take?.elapsed.elapsed.inSeconds ?? 0;
  bool get busy => _take != null;

  void _draftChanged() {
    _take?.edited = true;
  }

  void _phase(DictationPhase value) {
    phase = value;
    notifyListeners();
  }

  Future<void> start({
    required Future<bool> Function(bool Function() current) prepare,
    required bool Function() inScope,
  }) async {
    if (busy) return;
    final t = _take = _Take();
    bool current() => identical(t, _take) && inScope();
    draft.addListener(_draftChanged);
    _phase(DictationPhase.preparing);
    try {
      await _closing;
      if (!current() || !await prepare(current) || !current()) {
        if (identical(t, _take)) await cancel();
        return;
      }
      final mic = t.mic = micFactory();
      t.opening = () async {
        final stream = await mic.start(current);
        if (!current()) return;
        t.stream = stream.listen(
          (chunk) {
            if (!identical(_take, t)) return;
            if (!current()) {
              unawaited(cancel());
              return;
            }
            final remaining = maxPcmBytes - t.pcm.length;
            if (remaining > 0) {
              final accepted = Uint8List.sublistView(chunk, 0, math.min(chunk.length, remaining));
              t.pcm.add(accepted);
              if (phase == DictationPhase.recording) waveform.addPcm(accepted);
            }
            if (t.pcm.length == maxPcmBytes &&
                phase == DictationPhase.recording) {
              scheduleMicrotask(() {
                if (identical(_take, t)) unawaited(finish(inScope));
              });
            }
          },
          onError: (Object _) {
            _fail(t, 'The microphone disconnected. Your draft is safe.');
          },
          onDone: () {
            if (!t.ended.isCompleted) t.ended.complete();
            if (identical(t, _take) && phase == DictationPhase.recording) {
              _fail(t, 'The microphone disconnected. Your draft is safe.');
            }
          },
        );
      }();
      await t.opening;
      if (!current()) {
        if (identical(t, _take)) await cancel();
        return;
      }
      t.elapsed.start();
      t.tick = Timer.periodic(const Duration(seconds: 1), (_) {
        if (!current()) {
          unawaited(cancel());
          return;
        }
        if (seconds >= maxSeconds) {
          unawaited(finish(inScope));
        }
      });
      _phase(DictationPhase.recording);
    } catch (e) {
      _fail(
        t,
        _message(e, 'Could not open the microphone. Check your input device.'),
      );
    }
  }

  Future<void> finish(bool Function() inScope) async {
    final t = _take;
    if (t == null) return;
    if (phase == DictationPhase.preparing) {
      await cancel();
      return;
    }
    if (phase != DictationPhase.recording) return;
    t.tick?.cancel();
    t.elapsed.stop();
    _phase(DictationPhase.transcribing);
    try {
      await t.mic!.stop();
      await t.ended.future.timeout(const Duration(seconds: 3));
      await t.release();
      if (!identical(t, _take)) return;
      if (!inScope()) {
        await cancel();
        return;
      }
      final pcm = t.pcm.takeBytes();
      if (pcm.isEmpty || pcm.length.isOdd || !pcm.any((b) => b != 0)) {
        throw const DictationError(
          'No clear speech was detected. Try recording again.',
        );
      }
      final api = t.api = apiFactory();
      final transcript = await api
          .transcribe(dictationWav(pcm))
          .timeout(const Duration(seconds: 50));
      if (!identical(t, _take)) return;
      api.close();
      t.api = null;
      if (!inScope()) {
        await cancel();
        return;
      }
      t.transcript = transcript;
      if (t.edited || !draft.value.composing.isCollapsed) {
        _phase(DictationPhase.awaitingInsert);
      } else {
        insert(inScope);
      }
    } catch (e) {
      _fail(t, _message(e, 'Dictation was interrupted. Your draft is safe.'));
    }
  }

  void insert(bool Function() inScope) {
    final text = _take?.transcript;
    if (text == null) return;
    if (inScope() && draft.value.composing.isCollapsed) {
      var value = draft.value;
      if (phase == DictationPhase.awaitingInsert && value.selection.isValid) {
        value = value.copyWith(
          selection: TextSelection.collapsed(
            offset: value.selection.extentOffset,
          ),
        );
      }
      draft.value = insertDictation(value, text);
    } else if (inScope()) {
      report('Finish typing the current word, then insert the dictation.');
      return;
    }
    unawaited(cancel());
  }

  String _message(Object e, String fallback) =>
      e is DictationError ? e.message : fallback;
  void _fail(_Take t, String message) {
    if (!identical(_take, t)) return;
    unawaited(cancel());
    report(message);
  }

  Future<void> cancel() {
    final t = _take;
    if (t == null) return _closing ?? Future.value();
    _take = null;
    draft.removeListener(_draftChanged);
    t.tick?.cancel();
    t.api?.close();
    t.pcm.clear();
    waveform.clear();
    _closing = t.release().catchError((Object _) {
      /* recorder is no longer owned */
    });
    _phase(DictationPhase.idle);
    return _closing!;
  }

  @override
  void dispose() {
    unawaited(cancel());
    waveform.dispose();
    super.dispose();
  }
}
