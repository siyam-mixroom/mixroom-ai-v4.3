import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'android_recording_input_v2.dart';
import 'audio_route_coordinator_v2.dart';
import 'audio_route_snapshot_provider_v2.dart';
import 'audio_route_v2.dart';
import 'ios_recording_input_v2.dart';
import 'prepared_recording_session.dart';

enum JuceMutationResult {
  success,
  invalidInput,
  missingMedia,
  resourceExhausted,
  internalFailure;

  static JuceMutationResult fromWire(Object? value) {
    // Platform bridges return an integer enum. Reject coercible or malformed
    // values so an unsupported/old bridge cannot be mistaken for success.
    if (value is! int ||
        value < 0 ||
        value >= JuceMutationResult.values.length) {
      return JuceMutationResult.internalFailure;
    }
    return JuceMutationResult.values[value];
  }

  bool get succeeded => this == JuceMutationResult.success;
}

class JuceEngineCapabilities {
  final bool externalPluginHosting;
  final List<String> supportedPluginFormats;
  final bool nativePluginEditor;

  const JuceEngineCapabilities({
    required this.externalPluginHosting,
    required this.supportedPluginFormats,
    required this.nativePluginEditor,
  });

  static const JuceEngineCapabilities none = JuceEngineCapabilities(
    externalPluginHosting: false,
    supportedPluginFormats: <String>[],
    nativePluginEditor: false,
  );

  factory JuceEngineCapabilities.fromMap(Map<String, dynamic> map) {
    final rawFormats = map['supportedPluginFormats'];
    final formats = <String>[];
    if (rawFormats is List) {
      for (final item in rawFormats) {
        final value = item?.toString().trim() ?? '';
        if (value.isNotEmpty) formats.add(value);
      }
    }
    return JuceEngineCapabilities(
      externalPluginHosting: map['externalPluginHosting'] == true,
      supportedPluginFormats: formats,
      nativePluginEditor: map['nativePluginEditor'] == true,
    );
  }

  Map<String, dynamic> toMap() {
    return <String, dynamic>{
      'externalPluginHosting': externalPluginHosting,
      'supportedPluginFormats': supportedPluginFormats,
      'nativePluginEditor': nativePluginEditor,
    };
  }
}

class MethodChannelAudioRouteAdapterV2 implements AudioRouteAdapterV2 {
  const MethodChannelAudioRouteAdapterV2({this.platformOverride});

  final TargetPlatform? platformOverride;

  @override
  Stream<AudioRouteChangeEventV2> get events =>
      JuceAudioEngine.audioRouteChangeEventsV2;

  @override
  Future<AudioRouteSnapshotV2> startMonitoring() {
    return JuceAudioEngine.startAudioRouteMonitoringV2(
      platformOverride: platformOverride,
    );
  }

  @override
  Future<AudioRouteTransitionResultV2> applyPlaybackRoute(
    int generation, {
    String? outputDeviceName,
    String? inputDeviceName,
    String? inputDeviceUID,
    bool updateInputPreference = false,
    int? preferredSampleRateHz,
    int? preferredBufferFrames,
    bool updateHardwarePreferences = false,
  }) {
    return JuceAudioEngine.applyAudioRouteConfigurationV2(
      generation,
      outputDeviceName: outputDeviceName,
      inputDeviceName: inputDeviceName,
      inputDeviceUID: inputDeviceUID,
      updateInputPreference: updateInputPreference,
      preferredSampleRateHz: preferredSampleRateHz,
      preferredBufferFrames: preferredBufferFrames,
      updateHardwarePreferences: updateHardwarePreferences,
      platformOverride: platformOverride,
    );
  }

  @override
  Future<AudioRouteTransitionResultV2> applyIntent(
      AudioRouteIntentV2 intent, int generation,
      {AudioRouteIntentOperationV2 operation =
          AudioRouteIntentOperationV2.standard,
      int? recordingChannelStart,
      int? recordingChannelCount,
      int? monitoringTargetRow}) {
    return JuceAudioEngine.setAudioRouteIntentV2(
      intent,
      generation: generation,
      operation: operation,
      recordingChannelStart: recordingChannelStart,
      recordingChannelCount: recordingChannelCount,
      monitoringTargetRow: monitoringTargetRow,
      platformOverride: platformOverride,
    );
  }

  @override
  Future<void> stopMonitoring() {
    return JuceAudioEngine.stopAudioRouteMonitoringV2(
      platformOverride: platformOverride,
    );
  }
}

class JuceEngineDiagnostics {
  const JuceEngineDiagnostics({
    required this.sampleRate,
    required this.bufferSize,
    required this.cpuUsage,
    required this.pluginsScanned,
    required this.knownPluginCount,
    required this.pluginScanFailureCount,
    required this.pluginScanFailures,
    required this.rowCount,
    required this.clipCount,
    required this.inputDeviceName,
    required this.outputDeviceName,
    required this.inputChannelCount,
    required this.outputChannelCount,
    this.realtimeCallbackCount = 0,
    this.realtimeCallbackLastMs = 0.0,
    this.realtimeCallbackMaxMs = 0.0,
    this.realtimeCallbackAvgMs = 0.0,
    this.realtimeCallbackBudgetMs = 0.0,
    this.realtimeCallbackOverBudgetCount = 0,
    this.realtimeCallbackMaxSamples = 0,
    this.realtimeGraphRebuildCommittedCount = 0,
    this.realtimeGraphRebuildImmediateCount = 0,
    this.realtimeGraphRebuildDeferredCount = 0,
    this.realtimeGraphRebuildBatchCommitCount = 0,
    this.realtimeGraphRebuildProjectLoadCommitCount = 0,
  });

  final double sampleRate;
  final int bufferSize;
  final double cpuUsage;
  final bool pluginsScanned;
  final int knownPluginCount;
  final int pluginScanFailureCount;
  final List<String> pluginScanFailures;
  final int rowCount;
  final int clipCount;
  final String inputDeviceName;
  final String outputDeviceName;
  final int inputChannelCount;
  final int outputChannelCount;
  final int realtimeCallbackCount;
  final double realtimeCallbackLastMs;
  final double realtimeCallbackMaxMs;
  final double realtimeCallbackAvgMs;
  final double realtimeCallbackBudgetMs;
  final int realtimeCallbackOverBudgetCount;
  final int realtimeCallbackMaxSamples;
  final int realtimeGraphRebuildCommittedCount;
  final int realtimeGraphRebuildImmediateCount;
  final int realtimeGraphRebuildDeferredCount;
  final int realtimeGraphRebuildBatchCommitCount;
  final int realtimeGraphRebuildProjectLoadCommitCount;

  factory JuceEngineDiagnostics.fromMap(Map<String, dynamic> map) {
    return JuceEngineDiagnostics(
      sampleRate: (map['sampleRate'] as num?)?.toDouble() ?? 0.0,
      bufferSize: (map['bufferSize'] as num?)?.toInt() ?? 0,
      cpuUsage: (map['cpuUsage'] as num?)?.toDouble() ?? 0.0,
      pluginsScanned: map['pluginsScanned'] == true,
      knownPluginCount: (map['knownPluginCount'] as num?)?.toInt() ?? 0,
      pluginScanFailureCount:
          (map['pluginScanFailureCount'] as num?)?.toInt() ?? 0,
      pluginScanFailures:
          ((map['pluginScanFailures'] as List?) ?? const <Object?>[])
              .whereType<String>()
              .map((value) => value.trim())
              .where((value) => value.isNotEmpty)
              .toList(growable: false),
      rowCount: (map['rowCount'] as num?)?.toInt() ?? 0,
      clipCount: (map['clipCount'] as num?)?.toInt() ?? 0,
      inputDeviceName: map['inputDeviceName']?.toString() ?? '',
      outputDeviceName: map['outputDeviceName']?.toString() ?? '',
      inputChannelCount: (map['inputChannelCount'] as num?)?.toInt() ?? 0,
      outputChannelCount: (map['outputChannelCount'] as num?)?.toInt() ?? 0,
      realtimeCallbackCount:
          (map['realtimeCallbackCount'] as num?)?.toInt() ?? 0,
      realtimeCallbackLastMs:
          (map['realtimeCallbackLastMs'] as num?)?.toDouble() ?? 0.0,
      realtimeCallbackMaxMs:
          (map['realtimeCallbackMaxMs'] as num?)?.toDouble() ?? 0.0,
      realtimeCallbackAvgMs:
          (map['realtimeCallbackAvgMs'] as num?)?.toDouble() ?? 0.0,
      realtimeCallbackBudgetMs:
          (map['realtimeCallbackBudgetMs'] as num?)?.toDouble() ?? 0.0,
      realtimeCallbackOverBudgetCount:
          (map['realtimeCallbackOverBudgetCount'] as num?)?.toInt() ?? 0,
      realtimeCallbackMaxSamples:
          (map['realtimeCallbackMaxSamples'] as num?)?.toInt() ?? 0,
      realtimeGraphRebuildCommittedCount:
          (map['realtimeGraphRebuildCommittedCount'] as num?)?.toInt() ?? 0,
      realtimeGraphRebuildImmediateCount:
          (map['realtimeGraphRebuildImmediateCount'] as num?)?.toInt() ?? 0,
      realtimeGraphRebuildDeferredCount:
          (map['realtimeGraphRebuildDeferredCount'] as num?)?.toInt() ?? 0,
      realtimeGraphRebuildBatchCommitCount:
          (map['realtimeGraphRebuildBatchCommitCount'] as num?)?.toInt() ?? 0,
      realtimeGraphRebuildProjectLoadCommitCount:
          (map['realtimeGraphRebuildProjectLoadCommitCount'] as num?)
                  ?.toInt() ??
              0,
    );
  }
}

class RecordingCaptureResult {
  const RecordingCaptureResult({
    required this.success,
    required this.diagnosticCode,
    required this.attemptedSamples,
    required this.acceptedSamples,
    required this.droppedSamples,
    required this.invalidBlockCount,
    required this.actualSampleRate,
    required this.channelCount,
    this.timelineStartMs,
    this.recordingLatencyMs = 0.0,
  });

  final bool success;
  final String diagnosticCode;
  final int attemptedSamples;
  final int acceptedSamples;
  final int droppedSamples;
  final int invalidBlockCount;
  final double actualSampleRate;
  final int channelCount;

  /// Signed timeline position of the first captured sample, already compensated.
  final double? timelineStartMs;
  final double recordingLatencyMs;

  factory RecordingCaptureResult.fromMap(Map<String, dynamic> map) {
    return RecordingCaptureResult(
      success: map['success'] == true,
      diagnosticCode:
          map['diagnosticCode']?.toString() ?? 'writer_finalize_failed',
      attemptedSamples: (map['attemptedSamples'] as num?)?.toInt() ?? 0,
      acceptedSamples: (map['acceptedSamples'] as num?)?.toInt() ?? 0,
      droppedSamples: (map['droppedSamples'] as num?)?.toInt() ?? 0,
      invalidBlockCount: (map['invalidBlockCount'] as num?)?.toInt() ?? 0,
      actualSampleRate: (map['actualSampleRate'] as num?)?.toDouble() ?? 0.0,
      channelCount: (map['channelCount'] as num?)?.toInt() ?? 0,
      timelineStartMs: (map['timelineStartMs'] as num?)?.toDouble(),
      recordingLatencyMs:
          (map['recordingLatencyMs'] as num?)?.toDouble() ?? 0.0,
    );
  }

  static const failed = RecordingCaptureResult(
    success: false,
    diagnosticCode: 'writer_finalize_failed',
    attemptedSamples: 0,
    acceptedSamples: 0,
    droppedSamples: 0,
    invalidBlockCount: 0,
    actualSampleRate: 0.0,
    channelCount: 0,
  );
}

enum AudioRouteKind {
  unknown,
  speaker,
  earpiece,
  wired,
  usb,
  bluetoothOutput,
  bluetoothHeadsetMic,
}

AudioRouteKind _audioRouteKindFromString(String value) {
  switch (value) {
    case 'speaker':
      return AudioRouteKind.speaker;
    case 'earpiece':
      return AudioRouteKind.earpiece;
    case 'wired':
      return AudioRouteKind.wired;
    case 'usb':
      return AudioRouteKind.usb;
    case 'bluetoothOutput':
      return AudioRouteKind.bluetoothOutput;
    case 'bluetoothHeadsetMic':
      return AudioRouteKind.bluetoothHeadsetMic;
    default:
      return AudioRouteKind.unknown;
  }
}

class AudioRouteInfo {
  const AudioRouteInfo({
    required this.outputRouteKind,
    required this.outputRouteName,
    required this.inputDeviceName,
    required this.inputIsBluetoothHeadset,
  });

  final AudioRouteKind outputRouteKind;
  final String outputRouteName;
  final String inputDeviceName;
  final bool inputIsBluetoothHeadset;

  bool get isBluetoothOutput =>
      outputRouteKind == AudioRouteKind.bluetoothOutput;

  factory AudioRouteInfo.fromMap(Map<String, dynamic> map) {
    return AudioRouteInfo(
      outputRouteKind: _audioRouteKindFromString(
        map['outputRouteKind']?.toString() ?? '',
      ),
      outputRouteName: map['outputRouteName']?.toString() ?? '',
      inputDeviceName: map['inputDeviceName']?.toString() ?? '',
      inputIsBluetoothHeadset: map['inputIsBluetoothHeadset'] == true,
    );
  }

  static const unknown = AudioRouteInfo(
    outputRouteKind: AudioRouteKind.unknown,
    outputRouteName: '',
    inputDeviceName: '',
    inputIsBluetoothHeadset: false,
  );
}

class AudioInputDeviceInfo {
  const AudioInputDeviceInfo({
    this.uid = '',
    this.channelCount = 0,
    this.channelNames = const [],
    this.clockDomain,
    required this.name,
    required this.isBluetoothInput,
    required this.isBuiltIn,
    required this.isDefault,
    required this.transport,
  });

  final String uid;
  final int channelCount;
  final List<String> channelNames;
  final int? clockDomain;
  final String name;
  final bool isBluetoothInput;
  final bool isBuiltIn;
  final bool isDefault;
  final String transport;

  factory AudioInputDeviceInfo.fromMap(Map<String, dynamic> map) {
    return AudioInputDeviceInfo(
      uid: map['uid']?.toString() ?? '',
      channelCount: (map['channelCount'] as num?)?.toInt() ?? 0,
      channelNames: map['channelNames'] is List
          ? List.unmodifiable((map['channelNames'] as List)
              .map((name) => name is String ? name : ''))
          : const [],
      clockDomain: (map['clockDomain'] as num?)?.toInt(),
      name: map['name']?.toString() ?? '',
      isBluetoothInput: map['isBluetoothInput'] == true,
      isBuiltIn: map['isBuiltIn'] == true,
      isDefault: map['isDefault'] == true,
      transport: map['transport']?.toString() ?? 'unknown',
    );
  }
}

class JuceAudioEngine {
  static const _ch = MethodChannel('juce_audio_engine');

  /// Local Standard MIDI File processing. The platform worker owns JUCE I/O
  /// and receives only bytes explicitly selected by the editor.
  static Future<Uint8List?> processStandardMidiFile(
    Uint8List bytes, {
    required bool importing,
    bool includePerformance = false,
  }) =>
      _ch.invokeMethod<Uint8List>('processStandardMidiFile', {
        'bytes': bytes,
        'importing': importing,
        if (includePerformance) 'includePerformance': true,
      });

  static Future<Uint8List?> renderGeneralMidiPreview({
    required String input,
    required String bank,
    required String output,
    required double projectBpm,
    bool reuseBank = false,
  }) =>
      _ch.invokeMethod<Uint8List>('renderGeneralMidiPreview', {
        'input': input,
        'bank': bank,
        'output': output,
        'projectBpm': projectBpm,
        if (reuseBank) 'reuseBank': true,
      });

  static Future<void> releaseGeneralMidiPreviewBank(String bank) =>
      _ch.invokeMethod<void>('releaseGeneralMidiPreviewBank', {'bank': bank});

  static const _eventCh = EventChannel('juce_audio_engine/events');
  static const AudioRouteSnapshotProviderV2 _audioRouteSnapshotProviderV2 =
      MethodChannelAudioRouteSnapshotProviderV2();
  static AudioRouteSnapshotV2? _v2StartupSnapshot;
  static AudioPlaybackStartupResultV2? _lastPlaybackStartupResultV2;
  static bool _v2BluetoothCommunicationQualityReduced = false;

  static bool get v2BluetoothCommunicationQualityReduced =>
      _v2BluetoothCommunicationQualityReduced;
  static AudioPlaybackStartupResultV2? get lastPlaybackStartupResultV2 =>
      _lastPlaybackStartupResultV2;
  static Future<void>? _shutdownInFlight;

  static final Stream<Map<String, dynamic>> _events = _eventCh
      .receiveBroadcastStream()
      .cast<Map<dynamic, dynamic>>()
      .map((e) => Map<String, dynamic>.from(e))
      .asBroadcastStream();

  static Stream<Map<String, dynamic>> get eventsStream => _events;

  static Stream<Map<String, dynamic>> get pluginScanProgressEvents =>
      _events.where((event) => event['event'] == 'pluginScanProgress');

  static Stream<AudioRouteChangeEventV2> get audioRouteChangeEventsV2 => _events
      .where((event) => event['event'] == 'audioRouteChangedV2')
      .map(AudioRouteChangeEventV2.fromMap);

  // -------------------------------
  // Helpers
  // -------------------------------
  static void _logError(String method, Object error) {
    debugPrint('JuceAudioEngine.$method failed: $error');
  }

  // -------------------------------
  // Platform version (for tests)
  // -------------------------------
  Future<String?> getPlatformVersion() async {
    try {
      return await _ch.invokeMethod<String>('getPlatformVersion');
    } on PlatformException catch (e) {
      _logError('getPlatformVersion', e);
      return null;
    }
  }

  // -------------------------------
  // Core controls
  // -------------------------------
  static Future<bool> initialise() async {
    _lastPlaybackStartupResultV2 = null;
    final shutdown = _shutdownInFlight;
    if (shutdown != null) await shutdown;
    try {
      await _ch.invokeMethod('initialise');
      return true;
    } on MissingPluginException catch (e) {
      _logError('initialise', e);
      return false;
    } on PlatformException catch (e) {
      _logError('initialise', e);
      return false;
    }
  }

  static Future<bool> initialiseForImplementation(
    BluetoothImplementationV2 implementation,
  ) async {
    if (implementation == BluetoothImplementationV2.v2) {
      final result = await initialisePlaybackV2();
      _v2StartupSnapshot = result.success ? result.snapshot : null;
      _v2BluetoothCommunicationQualityReduced =
          result.success && result.bluetoothCommunicationQualityReduced;
      return result.success;
    }
    return initialise();
  }

  static Future<AudioPlaybackStartupResultV2> initialisePlaybackV2({
    TargetPlatform? platformOverride,
  }) async {
    final shutdown = _shutdownInFlight;
    if (shutdown != null) await shutdown;
    _v2BluetoothCommunicationQualityReduced = false;
    final platform = platformOverride ?? defaultTargetPlatform;
    if (kIsWeb ||
        (platform != TargetPlatform.macOS &&
            platform != TargetPlatform.android &&
            platform != TargetPlatform.iOS)) {
      _v2StartupSnapshot = null;
      return _unavailablePlaybackStartupV2();
    }
    try {
      final raw = await _ch.invokeMethod<Map<dynamic, dynamic>>(
        'initialisePlaybackV2',
      );
      if (raw == null) {
        _v2StartupSnapshot = null;
        return _unavailablePlaybackStartupV2();
      }
      final result = AudioPlaybackStartupResultV2.fromMap(
        Map<String, dynamic>.from(raw),
      );
      _v2StartupSnapshot = result.success ? result.snapshot : null;
      _v2BluetoothCommunicationQualityReduced =
          result.success && result.bluetoothCommunicationQualityReduced;
      return _rememberPlaybackStartupResultV2(result);
    } on MissingPluginException {
      _v2StartupSnapshot = null;
      _v2BluetoothCommunicationQualityReduced = false;
      return _unavailablePlaybackStartupV2();
    } on PlatformException catch (error) {
      _v2StartupSnapshot = null;
      return _unavailablePlaybackStartupV2(
        error.code.isEmpty ? 'actual_state_unavailable' : error.code,
      );
    } on Object {
      _v2StartupSnapshot = null;
      return _unavailablePlaybackStartupV2();
    }
  }

  /// `phone_call`, `app_call`, `other_audio`, or `none`.
  /// `none` means it is worth trying to open the device.
  static Future<String> currentAudioHoldReason() async {
    if (kIsWeb) return 'none';
    try {
      final reason = await _ch.invokeMethod<String>('currentAudioHoldReason');
      if (reason == 'phone_call' ||
          reason == 'app_call' ||
          reason == 'other_audio') {
        return reason!;
      }
      return 'none';
    } on Object {
      return 'none';
    }
  }

  /// Opens the output that was left closed when a call owned the session.
  static Future<bool> resumeDeferredPlaybackV2() async {
    if (kIsWeb) return false;
    try {
      return await _ch.invokeMethod<bool>('resumeDeferredPlaybackV2') == true;
    } on Object {
      return false;
    }
  }

  static AudioPlaybackStartupResultV2 _unavailablePlaybackStartupV2([
    String diagnosticCode = 'actual_state_unavailable',
  ]) {
    return _rememberPlaybackStartupResultV2(
      AudioPlaybackStartupResultV2(
        success: false,
        diagnosticCode: diagnosticCode,
        snapshot: AudioRouteSnapshotV2.fromMap(<String, dynamic>{
          'captureConsistency': 'unavailable',
          'unavailableReasons': const <String, String>{
            'startup': 'nativeV2PlaybackUnavailable',
          },
        }),
      ),
    );
  }

  static AudioPlaybackStartupResultV2 _rememberPlaybackStartupResultV2(
    AudioPlaybackStartupResultV2 result,
  ) {
    _lastPlaybackStartupResultV2 = result;
    return result;
  }

  static Future<AudioRouteSnapshotV2> startAudioRouteMonitoringV2({
    TargetPlatform? platformOverride,
  }) async {
    final platform = platformOverride ?? defaultTargetPlatform;
    if (kIsWeb ||
        (platform != TargetPlatform.macOS &&
            platform != TargetPlatform.android &&
            platform != TargetPlatform.iOS)) {
      return _unavailableRouteSnapshotV2('platformMonitoringUnavailable');
    }
    try {
      final raw = await _ch.invokeMethod<Map<dynamic, dynamic>>(
        'startAudioRouteMonitoringV2',
      );
      if (raw == null) {
        return _unavailableRouteSnapshotV2('nativeMonitoringUnavailable');
      }
      return AudioRouteSnapshotV2.fromMap(Map<String, dynamic>.from(raw));
    } on MissingPluginException {
      return _unavailableRouteSnapshotV2('nativeMonitoringUnavailable');
    } on PlatformException catch (error) {
      return _unavailableRouteSnapshotV2(
        error.code.isEmpty ? 'nativeMonitoringUnavailable' : error.code,
      );
    }
  }

  /// On macOS and iOS, a sample rate of zero follows the current output clock.
  /// Positive values request an explicit supported rate at the native boundary.
  static Future<AudioRouteTransitionResultV2> applyAudioRouteConfigurationV2(
    int generation, {
    String? outputDeviceName,
    String? inputDeviceName,
    String? inputDeviceUID,
    bool updateInputPreference = false,
    int? preferredSampleRateHz,
    int? preferredBufferFrames,
    bool updateHardwarePreferences = false,
    TargetPlatform? platformOverride,
  }) async {
    final platform = platformOverride ?? defaultTargetPlatform;
    if (kIsWeb ||
        (platform != TargetPlatform.macOS &&
            platform != TargetPlatform.android &&
            platform != TargetPlatform.iOS)) {
      return _unavailableRouteTransitionV2(generation);
    }
    try {
      final normalizedInputName = inputDeviceName?.trim() ?? '';
      final normalizedInputUID = inputDeviceUID?.trim() ?? '';
      final followsSystemInput =
          normalizedInputName.isEmpty && normalizedInputUID.isEmpty;
      final arguments = <String, Object>{
        'generation': generation,
        'intent': 'playbackOnly',
        'desiredInputChannels': 0,
        'followSystemOutput': outputDeviceName?.trim().isNotEmpty != true,
        'allowBuiltInFallback': true,
        if (outputDeviceName?.trim().isNotEmpty == true)
          'outputDeviceName': outputDeviceName!.trim(),
        if (updateInputPreference) 'updateInputPreference': true,
        if (updateInputPreference) 'followSystemInput': followsSystemInput,
        if (updateInputPreference && normalizedInputName.isNotEmpty)
          'inputDeviceName': normalizedInputName,
        if (updateInputPreference && normalizedInputUID.isNotEmpty)
          'inputDeviceUID': normalizedInputUID,
        if (updateHardwarePreferences) 'updateHardwarePreferences': true,
        if (updateHardwarePreferences && preferredSampleRateHz != null)
          'preferredSampleRateHz': preferredSampleRateHz,
        if (updateHardwarePreferences && preferredBufferFrames != null)
          'preferredBufferFrames': preferredBufferFrames,
      };
      final raw = await _ch.invokeMethod<Map<dynamic, dynamic>>(
        'applyAudioRouteConfigurationV2',
        arguments,
      );
      if (raw == null) return _unavailableRouteTransitionV2(generation);
      return AudioRouteTransitionResultV2.fromMap(
        Map<String, dynamic>.from(raw),
      );
    } on MissingPluginException {
      return _unavailableRouteTransitionV2(generation);
    } on PlatformException catch (error) {
      return _unavailableRouteTransitionV2(
        generation,
        error.code.isEmpty ? 'actual_state_unavailable' : error.code,
      );
    }
  }

  static Future<AudioRouteTransitionResultV2> setAudioRouteIntentV2(
    AudioRouteIntentV2 intent, {
    required int generation,
    AudioRouteIntentOperationV2 operation =
        AudioRouteIntentOperationV2.standard,
    int? recordingChannelStart,
    int? recordingChannelCount,
    int? monitoringTargetRow,
    TargetPlatform? platformOverride,
  }) async {
    final platform = platformOverride ?? defaultTargetPlatform;
    if (kIsWeb ||
        (platform != TargetPlatform.macOS &&
            platform != TargetPlatform.android &&
            platform != TargetPlatform.iOS)) {
      return _unavailableRouteTransitionV2(
        generation,
        'recording_route_unsupported',
      );
    }
    try {
      final raw = await _ch.invokeMethod<Map<dynamic, dynamic>>(
        'setAudioRouteIntentV2',
        <String, Object>{
          'generation': generation,
          'intent': intent.name,
          if (operation != AudioRouteIntentOperationV2.standard)
            'intentOperation': operation.name,
          if (recordingChannelStart != null)
            'recordingChannelStart': recordingChannelStart,
          if (recordingChannelCount != null)
            'recordingChannelCount': recordingChannelCount,
          if (monitoringTargetRow != null)
            'monitoringTargetRow': monitoringTargetRow,
        },
      );
      if (raw == null) return _unavailableRouteTransitionV2(generation);
      return AudioRouteTransitionResultV2.fromMap(
        Map<String, dynamic>.from(raw),
      );
    } on MissingPluginException {
      return _unavailableRouteTransitionV2(generation);
    } on PlatformException catch (error) {
      return _unavailableRouteTransitionV2(
        generation,
        error.code.isEmpty ? 'actual_state_unavailable' : error.code,
      );
    }
  }

  static Future<void> stopAudioRouteMonitoringV2({
    TargetPlatform? platformOverride,
  }) async {
    final platform = platformOverride ?? defaultTargetPlatform;
    if (kIsWeb ||
        (platform != TargetPlatform.macOS &&
            platform != TargetPlatform.android &&
            platform != TargetPlatform.iOS)) {
      return;
    }
    try {
      await _ch.invokeMethod<void>('stopAudioRouteMonitoringV2');
    } on MissingPluginException {
      return;
    } on PlatformException catch (error) {
      _logError('stopAudioRouteMonitoringV2', error);
    }
  }

  static Future<void> abortRecordingV2({
    TargetPlatform? platformOverride,
    bool restorePlayback = true,
    bool cancelOnly = false,
  }) async {
    final platform = platformOverride ?? defaultTargetPlatform;
    if (kIsWeb ||
        (platform != TargetPlatform.macOS &&
            platform != TargetPlatform.android &&
            platform != TargetPlatform.iOS)) {
      return;
    }
    try {
      await _ch.invokeMethod<void>('abortRecordingV2', <String, dynamic>{
        'restorePlayback': restorePlayback,
        'cancelOnly': cancelOnly,
      });
    } on MissingPluginException {
      return;
    } on PlatformException catch (error) {
      _logError('abortRecordingV2', error);
    }
  }

  static AudioRouteSnapshotV2 _unavailableRouteSnapshotV2(String reason) {
    return AudioRouteSnapshotV2.fromMap(<String, dynamic>{
      'captureConsistency': 'unavailable',
      'unavailableReasons': <String, String>{'coordinator': reason},
    });
  }

  static AudioRouteTransitionResultV2 _unavailableRouteTransitionV2(
    int generation, [
    String diagnosticCode = 'actual_state_unavailable',
  ]) {
    return AudioRouteTransitionResultV2(
      status: AudioRouteTransitionStatusV2.failure,
      generation: generation,
      transitionId: 0,
      diagnosticCode: diagnosticCode,
      elapsedMs: 0,
      transportWasPlaying: false,
      snapshot: _unavailableRouteSnapshotV2('nativeApplyUnavailable'),
    );
  }

  static void acceptVerifiedAudioRouteTransitionV2(
    AudioRouteTransitionResultV2 result,
  ) {
    if (result.succeeded) {
      _v2StartupSnapshot = result.snapshot;
      _v2BluetoothCommunicationQualityReduced =
          result.bluetoothCommunicationQualityReduced;
    }
  }

  static Future<bool> validatePlaybackV2(
      {TargetPlatform? platformOverride}) async {
    final platform = platformOverride ?? defaultTargetPlatform;
    if (!kIsWeb && platform == TargetPlatform.android) {
      try {
        final code = await _ch.invokeMethod<String>('validatePlaybackV2');
        return code == 'ok';
      } on MissingPluginException {
        return false;
      } on PlatformException catch (error) {
        _logError('validatePlaybackV2', error);
        return false;
      }
    }
    final startup = _v2StartupSnapshot;
    if (startup == null || startup.outputs.length != 1) return false;
    final current = await getAudioRouteSnapshotV2();
    final expectedInputChannels =
        startup.intent == AudioRouteIntentV2.playbackOnly
            ? 0
            : startup.juce.activeInputChannels ?? 0;
    if (current.implementation != BluetoothImplementationV2.v2 ||
        current.captureConsistency != AudioRouteCaptureConsistencyV2.stable ||
        current.juce.deviceOpen != true ||
        (platform == TargetPlatform.iOS &&
            current.juce.audioCallbackAttached != true) ||
        (platform == TargetPlatform.iOS &&
            (current.session.category !=
                    (expectedInputChannels == 0
                        ? 'AVAudioSessionCategoryPlayback'
                        : 'AVAudioSessionCategoryPlayAndRecord') ||
                current.session.mode != 'AVAudioSessionModeDefault')) ||
        (platform == TargetPlatform.iOS &&
            current.session.inputChannelCount != expectedInputChannels) ||
        current.juce.activeInputChannels != expectedInputChannels ||
        (current.juce.activeOutputChannels ?? 0) <= 0 ||
        (current.juce.sampleRateHz ?? 0) <= 0 ||
        (current.juce.bufferFrames ?? 0) <= 0 ||
        current.outputs.length != 1) {
      return false;
    }
    if ((platform == TargetPlatform.macOS || platform == TargetPlatform.iOS) &&
        expectedInputChannels > 0) {
      if (startup.inputs.length != 1 ||
          current.intent == AudioRouteIntentV2.playbackOnly ||
          current.inputs.length != 1 ||
          current.inputs.single.uid.isEmpty ||
          startup.inputs.single.uid.isEmpty ||
          startup.inputs.single.uid != current.inputs.single.uid ||
          (platform == TargetPlatform.iOS
              ? startup.inputs.single.nativePortType !=
                      current.inputs.single.nativePortType ||
                  startup.inputs.single.normalizedKind !=
                      current.inputs.single.normalizedKind
              : current.inputs.single.normalizedKind !=
                  AudioRouteKindV2.builtIn)) {
        return false;
      }
    }
    final expected = startup.outputs.single;
    final actual = current.outputs.single;
    if (platform == TargetPlatform.iOS) {
      final identityMatches = expected.uid.isNotEmpty &&
          actual.uid.isNotEmpty &&
          expected.nativePortType.isNotEmpty &&
          actual.nativePortType.isNotEmpty &&
          expected.uid == actual.uid &&
          expected.nativePortType == actual.nativePortType &&
          expected.normalizedKind == actual.normalizedKind;
      if (!identityMatches || expectedInputChannels > 0) return identityMatches;
      try {
        return await _ch.invokeMethod<String>('validatePlaybackV2') == 'ok';
      } on MissingPluginException {
        return false;
      } on PlatformException {
        return false;
      }
    }
    if (expected.uid.isNotEmpty && actual.uid.isNotEmpty) {
      return expected.uid == actual.uid;
    }
    return expected.name.isNotEmpty && expected.name == actual.name;
  }

  static Future<void> shutdown() {
    final existing = _shutdownInFlight;
    if (existing != null) return existing;
    final shutdown = _performShutdown();
    _shutdownInFlight = shutdown;
    unawaited(
      shutdown.then<void>(
        (_) {
          if (identical(_shutdownInFlight, shutdown)) {
            _shutdownInFlight = null;
          }
        },
        onError: (Object _, StackTrace __) {
          if (identical(_shutdownInFlight, shutdown)) {
            _shutdownInFlight = null;
          }
        },
      ),
    );
    return shutdown;
  }

  static Future<void> _performShutdown() async {
    try {
      await _ch.invokeMethod('shutdown');
    } on MissingPluginException catch (e) {
      _logError('shutdown', e);
    } on PlatformException catch (e) {
      _logError('shutdown', e);
    } finally {
      _v2StartupSnapshot = null;
      _v2BluetoothCommunicationQualityReduced = false;
    }
  }

  static Future<String?> renderPitchLabAudio({
    required String sourcePath,
    required String outPath,
    required double trimStartMs,
    required double trimEndMs,
    required double sourceTimelineDurationMs,
    required double outputDurationMs,
    required List<Map<String, double>> suppressedRanges,
    required List<Map<String, double>> segments,
  }) async {
    try {
      return await _ch.invokeMethod<String>('renderPitchLabAudio', {
        'sourcePath': sourcePath,
        'outPath': outPath,
        'trimStartMs': trimStartMs,
        'trimEndMs': trimEndMs,
        'sourceTimelineDurationMs': sourceTimelineDurationMs,
        'outputDurationMs': outputDurationMs,
        'suppressedRanges': suppressedRanges,
        'segments': segments,
      });
    } on PlatformException catch (e) {
      _logError('renderPitchLabAudio', e);
      return null;
    } on MissingPluginException catch (e) {
      _logError('renderPitchLabAudio', e);
      return null;
    }
  }

  // DEPRECATED – prefer loadClip()
  static Future<void> loadTrack(int index, String path) async {
    try {
      await _ch.invokeMethod('loadTrack', {'index': index, 'path': path});
    } on PlatformException catch (e) {
      _logError('loadTrack', e);
    }
  }

  static Future<bool> play() async {
    try {
      final res = await _ch.invokeMethod<bool>('play');
      return res ?? false;
    } on PlatformException catch (e) {
      _logError('play', e);
      return false;
    }
  }

  static Future<void> pause() async {
    try {
      await _ch.invokeMethod('pause');
    } on PlatformException catch (e) {
      _logError('pause', e);
    }
  }

  /// Bypass (freeze) or un-bypass (resume) a single track.
  static Future<void> bypassTrack(int track, bool shouldBypass) async {
    try {
      await _ch.invokeMethod('bypassTrack', {
        'track': track,
        'bypass': shouldBypass,
      });
    } on PlatformException catch (e) {
      debugPrint('bypassTrack failed: $e');
    }
  }

  // -------------------------------
  // Track / clip management (legacy)
  // -------------------------------
  static Future<void> removeTrack(int track) async {
    try {
      await _ch.invokeMethod('removeTrack', {'track': track});
    } on PlatformException catch (e) {
      _logError('removeTrack', e);
    }
  }

  static Future<void> seek(int track, double position) async {
    try {
      await _ch.invokeMethod('seek', {
        'track': track,
        'position': position,
      });
    } on PlatformException catch (e) {
      _logError('seek', e);
    }
  }

  static Future<void> setTransportSeconds(double timeSeconds) async {
    try {
      await _ch
          .invokeMethod('setTransportSeconds', {'timeSeconds': timeSeconds});
    } on PlatformException catch (e) {
      _logError('setTransportSeconds', e);
    }
  }

  static Future<double> getTransportSeconds() async {
    try {
      final t = await _ch.invokeMethod<double>('getTransportSeconds');
      return t ?? 0.0;
    } on PlatformException catch (e) {
      _logError('getTransportSeconds', e);
      return 0.0;
    }
  }

  static Future<void> seekTransport(double timeSeconds) async {
    try {
      await _ch.invokeMethod('seekTransport', {'timeSeconds': timeSeconds});
    } on PlatformException catch (e) {
      _logError('seekTransport', e);
    }
  }

  static Future<void> setLoopRegion({
    required bool enabled,
    required double startSeconds,
    required double endSeconds,
  }) async {
    try {
      await _ch.invokeMethod('setLoopRegion', {
        'enabled': enabled,
        'startSeconds': startSeconds,
        'endSeconds': endSeconds,
      });
    } on PlatformException catch (e) {
      _logError('setLoopRegion', e);
    }
  }

  static Future<double> getCurrentPosition(int track) async {
    try {
      final pos = await _ch.invokeMethod<double>(
        'getCurrentPosition',
        {'track': track},
      );
      return pos ?? 0.0;
    } on PlatformException catch (e) {
      _logError('getCurrentPosition', e);
      return 0.0;
    }
  }

  static Future<double> getTrackDuration(int track) async {
    try {
      final dur = await _ch.invokeMethod<double>(
        'getTrackDuration',
        {'track': track},
      );
      return dur ?? 0.0;
    } on PlatformException catch (e) {
      _logError('getTrackDuration', e);
      return 0.0;
    }
  }

  // -------------------------------
  // Effects management (clip-level)
  // -------------------------------
  static Future<void> insertEffect(int track, String path) async {
    try {
      await _ch.invokeMethod('insertEffect', {'track': track, 'path': path});
    } on PlatformException catch (e) {
      _logError('insertEffect', e);
    }
  }

  static Future<void> removeEffect(int track, int effect) async {
    try {
      await _ch.invokeMethod('removeEffect', {
        'track': track,
        'effect': effect,
      });
    } on PlatformException catch (e) {
      _logError('removeEffect', e);
    }
  }

  static Future<void> reorderEffects(
    int track,
    int from,
    int to,
  ) async {
    try {
      await _ch.invokeMethod('reorderEffects', {
        'track': track,
        'from': from,
        'to': to,
      });
    } on PlatformException catch (e) {
      _logError('reorderEffects', e);
    }
  }

  static Future<List<String>> getTrackEffects(int track) async {
    final list = await _ch.invokeListMethod<String>(
      'getTrackEffects',
      {'track': track},
    );
    return list ?? <String>[];
  }

  static Future<List<Map<String, dynamic>>> getPluginParameters(
    int trackIndex,
    int effectIndex,
  ) async {
    try {
      final rawList = await _ch.invokeMethod<List<dynamic>>(
        'getPluginParameters',
        {'track': trackIndex, 'effect': effectIndex},
      );
      if (rawList == null) return [];

      return rawList.map((item) {
        return Map<String, dynamic>.from(item as Map);
      }).toList();
    } on MissingPluginException catch (e) {
      _logError('getPluginParameters', e);
      return <Map<String, dynamic>>[];
    } on PlatformException catch (e) {
      _logError('getPluginParameters', e);
      return <Map<String, dynamic>>[];
    }
  }

  static Future<List<Map<String, dynamic>>> getTrackPluginParameters(
    int row,
    int effectIndex, {
    bool forceIndividualRow = false,
  }) async {
    try {
      final rawList = await _ch.invokeMethod<List<dynamic>>(
        'getTrackPluginParameters',
        {
          'row': row,
          'effect': effectIndex,
          if (forceIndividualRow) 'forceIndividualRow': true,
        },
      );
      if (rawList == null) return [];

      return rawList.map((item) {
        return Map<String, dynamic>.from(item as Map);
      }).toList();
    } on MissingPluginException catch (e) {
      _logError('getTrackPluginParameters', e);
      return <Map<String, dynamic>>[];
    } on PlatformException catch (e) {
      _logError('getTrackPluginParameters', e);
      return <Map<String, dynamic>>[];
    }
  }

  static Future<List<Map<String, dynamic>>> getMasterPluginParameters(
    int effectIndex,
  ) async {
    try {
      final rawList = await _ch.invokeMethod<List<dynamic>>(
        'getMasterPluginParameters',
        {'effect': effectIndex},
      );
      if (rawList == null) return [];

      return rawList.map((item) {
        return Map<String, dynamic>.from(item as Map);
      }).toList();
    } on MissingPluginException catch (e) {
      _logError('getMasterPluginParameters', e);
      return <Map<String, dynamic>>[];
    } on PlatformException catch (e) {
      _logError('getMasterPluginParameters', e);
      return <Map<String, dynamic>>[];
    }
  }

  // DEPRECATED – use setTrackEffect / setMasterEffect for new graph
  static Future<void> setEffect(
      int track, int pluginIndex, String paramId, dynamic value) async {
    try {
      await _ch.invokeMethod('setEffect', {
        'track': track,
        'pluginIndex': pluginIndex,
        'paramId': paramId,
        'value': value,
      });
    } on PlatformException catch (e) {
      _logError('setEffect', e);
    }
  }

  static Future<void> bypassPlugin(
      int track, int effect, bool shouldBypass) async {
    try {
      await _ch.invokeMethod('bypassPlugin', {
        'track': track,
        'effect': effect,
        'bypass': shouldBypass,
      });
    } on PlatformException catch (e) {
      _logError('bypassPlugin', e);
    }
  }

  static Future<bool> getPluginBypassState(int track, int effect) async {
    try {
      final res = await _ch.invokeMethod('getPluginBypassState', {
        'track': track,
        'effect': effect,
      });
      return res;
    } on PlatformException catch (e) {
      _logError('getPluginBypassState', e);
    }
    return false;
  }

  static Future<void> setTrackVolume(int track, double volume) async {
    try {
      await _ch.invokeMethod('setTrackVolume', {
        'track': track,
        'volume': volume,
      });
    } on PlatformException catch (e) {
      _logError('setTrackVolume', e);
    }
  }

  // -------------------------------
  // Plugin scanning & export
  // -------------------------------
  static Map<String, dynamic>? _normalizeScannedPlugin(Map rawItem) {
    if (rawItem.keys.any((key) => key is! String)) return null;
    final raw = Map<String, dynamic>.from(rawItem);
    final rawId = raw['id']?.toString().trim() ?? '';
    final rawPath = raw['path']?.toString().trim() ?? '';
    final rawName = raw['name']?.toString().trim() ?? '';
    final id =
        rawId.isNotEmpty ? rawId : (rawPath.isNotEmpty ? rawPath : rawName);
    if (id.isEmpty) return null;

    final out = <String, dynamic>{
      'id': id,
      'name': rawName.isNotEmpty ? rawName : id,
    };
    final format = raw['format']?.toString().trim() ?? '';
    if (format.isNotEmpty) out['format'] = format;
    final manufacturer = raw['manufacturer']?.toString().trim() ?? '';
    if (manufacturer.isNotEmpty) out['manufacturer'] = manufacturer;
    final category = raw['category']?.toString().trim() ?? '';
    if (category.isNotEmpty) out['category'] = category;
    if (raw['isInstrument'] is bool) {
      out['isInstrument'] = raw['isInstrument'] == true;
    }
    if (raw['quarantined'] is bool) {
      out['quarantined'] = raw['quarantined'] == true;
    }
    return out;
  }

  static Map<String, dynamic>? normalizeScannedPlugin(Map rawItem) =>
      _normalizeScannedPlugin(rawItem);

  static JuceEngineCapabilities _fallbackEngineCapabilities() {
    if (kIsWeb) return JuceEngineCapabilities.none;
    switch (defaultTargetPlatform) {
      case TargetPlatform.macOS:
        return const JuceEngineCapabilities(
          externalPluginHosting: true,
          supportedPluginFormats: <String>['AU', 'VST3'],
          nativePluginEditor: true,
        );
      case TargetPlatform.windows:
        return const JuceEngineCapabilities(
          externalPluginHosting: true,
          supportedPluginFormats: <String>['VST3'],
          nativePluginEditor: false,
        );
      case TargetPlatform.iOS:
        return const JuceEngineCapabilities(
          externalPluginHosting: false,
          supportedPluginFormats: <String>['AUv3'],
          nativePluginEditor: false,
        );
      case TargetPlatform.android:
      case TargetPlatform.linux:
      case TargetPlatform.fuchsia:
        return JuceEngineCapabilities.none;
    }
  }

  static Future<JuceEngineCapabilities> getEngineCapabilities() async {
    try {
      final raw = await _ch
          .invokeMethod<Map<dynamic, dynamic>>('getEngineCapabilities');
      if (raw == null) return _fallbackEngineCapabilities();
      return JuceEngineCapabilities.fromMap(Map<String, dynamic>.from(raw));
    } on MissingPluginException {
      return _fallbackEngineCapabilities();
    } on PlatformException catch (e) {
      _logError('getEngineCapabilities', e);
      return _fallbackEngineCapabilities();
    }
  }

  static Future<List<Map<String, dynamic>>> scanPlugins({
    List<String>? searchPaths,
  }) async {
    try {
      final result = await _ch.invokeMethod<Object?>('scanPlugins', {
        if (searchPaths != null) 'searchPaths': searchPaths,
      });
      final normalized = <Map<String, dynamic>>[];
      if (result == null) return normalized;
      if (result is! List) {
        _logError('scanPlugins', 'Expected a plugin list.');
        return normalized;
      }
      for (final item in result) {
        if (item is! Map) continue;
        final plugin = _normalizeScannedPlugin(item);
        if (plugin != null) normalized.add(plugin);
      }
      return normalized;
    } on MissingPluginException catch (e) {
      _logError('scanPlugins', e);
      return <Map<String, dynamic>>[];
    } on PlatformException catch (e) {
      _logError('scanPlugins', e);
      return <Map<String, dynamic>>[];
    }
  }

  static Future<List<Map<String, dynamic>>> rescanPlugins({
    List<String>? searchPaths,
  }) async {
    try {
      final result = await _ch.invokeMethod<Object?>('rescanPlugins', {
        if (searchPaths != null) 'searchPaths': searchPaths,
      });
      final normalized = <Map<String, dynamic>>[];
      if (result == null) return normalized;
      if (result is! List) {
        _logError('rescanPlugins', 'Expected a plugin list.');
        return normalized;
      }
      for (final item in result) {
        if (item is! Map) continue;
        final plugin = _normalizeScannedPlugin(item);
        if (plugin != null) normalized.add(plugin);
      }
      return normalized;
    } on MissingPluginException catch (e) {
      _logError('rescanPlugins', e);
      return <Map<String, dynamic>>[];
    } on PlatformException catch (e) {
      _logError('rescanPlugins', e);
      return <Map<String, dynamic>>[];
    }
  }

  static Future<void> cancelPluginScan() async {
    try {
      await _ch.invokeMethod<void>('cancelPluginScan');
    } on MissingPluginException {
      return;
    } on PlatformException catch (e) {
      _logError('cancelPluginScan', e);
    }
  }

  static Future<List<Map<String, dynamic>>> getQuarantinedPlugins() async {
    try {
      final result =
          await _ch.invokeMethod<List<dynamic>>('getQuarantinedPlugins');
      if (result == null) return <Map<String, dynamic>>[];
      return result
          .whereType<Map>()
          .map((item) => Map<String, dynamic>.from(item))
          .toList(growable: false);
    } on MissingPluginException catch (e) {
      _logError('getQuarantinedPlugins', e);
      return <Map<String, dynamic>>[];
    } on PlatformException catch (e) {
      _logError('getQuarantinedPlugins', e);
      return <Map<String, dynamic>>[];
    }
  }

  static Future<bool> isPluginQuarantined(String pluginId) async {
    final trimmed = pluginId.trim();
    if (trimmed.isEmpty) return false;
    try {
      final result = await _ch.invokeMethod<bool>('isPluginQuarantined', {
        'pluginId': trimmed,
      });
      return result == true;
    } on MissingPluginException catch (e) {
      _logError('isPluginQuarantined', e);
      return false;
    } on PlatformException catch (e) {
      _logError('isPluginQuarantined', e);
      return false;
    }
  }

  static Future<void> clearPluginQuarantine(String pluginId) async {
    final trimmed = pluginId.trim();
    if (trimmed.isEmpty) return;
    try {
      await _ch.invokeMethod<void>('clearPluginQuarantine', {
        'pluginId': trimmed,
      });
    } on MissingPluginException catch (e) {
      _logError('clearPluginQuarantine', e);
    } on PlatformException catch (e) {
      _logError('clearPluginQuarantine', e);
    }
  }

  static Future<void> clearAllPluginQuarantines() async {
    try {
      await _ch.invokeMethod<void>('clearAllPluginQuarantines');
    } on MissingPluginException catch (e) {
      _logError('clearAllPluginQuarantines', e);
    } on PlatformException catch (e) {
      _logError('clearAllPluginQuarantines', e);
    }
  }

  static Future<JuceEngineDiagnostics> getEngineDiagnostics() async {
    try {
      final raw = await _ch.invokeMethod<Map<dynamic, dynamic>>(
        'getEngineDiagnostics',
      );
      if (raw == null) {
        return const JuceEngineDiagnostics(
          sampleRate: 0.0,
          bufferSize: 0,
          cpuUsage: 0.0,
          pluginsScanned: false,
          knownPluginCount: 0,
          pluginScanFailureCount: 0,
          pluginScanFailures: <String>[],
          rowCount: 0,
          clipCount: 0,
          inputDeviceName: '',
          outputDeviceName: '',
          inputChannelCount: 0,
          outputChannelCount: 0,
        );
      }
      return JuceEngineDiagnostics.fromMap(Map<String, dynamic>.from(raw));
    } on MissingPluginException catch (e) {
      _logError('getEngineDiagnostics', e);
      return const JuceEngineDiagnostics(
        sampleRate: 0.0,
        bufferSize: 0,
        cpuUsage: 0.0,
        pluginsScanned: false,
        knownPluginCount: 0,
        pluginScanFailureCount: 0,
        pluginScanFailures: <String>[],
        rowCount: 0,
        clipCount: 0,
        inputDeviceName: '',
        outputDeviceName: '',
        inputChannelCount: 0,
        outputChannelCount: 0,
      );
    } on PlatformException catch (e) {
      _logError('getEngineDiagnostics', e);
      return const JuceEngineDiagnostics(
        sampleRate: 0.0,
        bufferSize: 0,
        cpuUsage: 0.0,
        pluginsScanned: false,
        knownPluginCount: 0,
        pluginScanFailureCount: 0,
        pluginScanFailures: <String>[],
        rowCount: 0,
        clipCount: 0,
        inputDeviceName: '',
        outputDeviceName: '',
        inputChannelCount: 0,
        outputChannelCount: 0,
      );
    }
  }

  static Future<void> resetRealtimePerformanceStats() async {
    try {
      await _ch.invokeMethod<void>('resetRealtimePerformanceStats');
    } on MissingPluginException catch (e) {
      _logError('resetRealtimePerformanceStats', e);
    } on PlatformException catch (e) {
      _logError('resetRealtimePerformanceStats', e);
    }
  }

  static Future<Map<String, dynamic>> runEngineStressTest({
    int clipCount = 256,
    int blockCount = 1024,
    int blockSize = 512,
    double sampleRate = 48000.0,
  }) async {
    try {
      final raw = await _ch.invokeMethod<Map<dynamic, dynamic>>(
        'runEngineStressTest',
        <String, dynamic>{
          'clipCount': clipCount,
          'blockCount': blockCount,
          'blockSize': blockSize,
          'sampleRate': sampleRate,
        },
      );
      return raw == null ? <String, dynamic>{} : Map<String, dynamic>.from(raw);
    } on MissingPluginException catch (e) {
      _logError('runEngineStressTest', e);
      return <String, dynamic>{};
    } on PlatformException catch (e) {
      _logError('runEngineStressTest', e);
      return <String, dynamic>{};
    }
  }

  static Future<String> exportMix(
    String outPath, {
    String format = 'wav',
    int sampleRate = 44100,
    int wavBitDepth = 16,
    bool wavDithering = true,
    int mp3BitrateKbps = 192,
    String? clipSnapshotJson,
    List<int>? audibleClipIds,
    bool dryClipRender = false,
    bool bypassMasterProcessing = false,
    bool bypassGroupProcessing = false,
    bool preserveRealtimePlayback = false,
    double timelineStartSeconds = 0.0,
    double? analysisDurationSeconds,
    bool analysisWithProjectHistory = false,
    int? isolatedRowGainId,
    double? isolatedRowGainUi,
    bool wholeSongMasterAnalysis = false,
    double? isolatedMasterGainUi,
    int? renderBudgetMs,
  }) async {
    try {
      final result = await _ch.invokeMethod<String>(
        'exportMix',
        {
          'outPath': outPath,
          'format': format,
          'sampleRate': sampleRate,
          'wavBitDepth': wavBitDepth,
          'wavDithering': wavDithering,
          'mp3BitrateKbps': mp3BitrateKbps,
          'dryClipRender': dryClipRender,
          'bypassMasterProcessing': bypassMasterProcessing,
          'bypassGroupProcessing': bypassGroupProcessing,
          'preserveRealtimePlayback': preserveRealtimePlayback,
          'timelineStartSeconds': timelineStartSeconds,
          if (analysisDurationSeconds != null)
            'analysisDurationSeconds': analysisDurationSeconds,
          if (analysisWithProjectHistory) 'analysisWithProjectHistory': true,
          if (wholeSongMasterAnalysis) 'wholeSongMasterAnalysis': true,
          if (isolatedMasterGainUi != null)
            'isolatedMasterGainUi': isolatedMasterGainUi,
          if (renderBudgetMs != null) 'renderBudgetMs': renderBudgetMs,
          if (isolatedRowGainId != null && isolatedRowGainUi != null) ...{
            'isolatedRowGainId': isolatedRowGainId,
            'isolatedRowGainUi': isolatedRowGainUi,
          },
          if (clipSnapshotJson != null && clipSnapshotJson.isNotEmpty)
            'clipSnapshotJson': clipSnapshotJson,
          if (audibleClipIds != null) 'audibleClipIds': audibleClipIds,
        },
      );
      return result ?? '';
    } on PlatformException catch (e) {
      _logError('exportMix', e);
      return '';
    }
  }

  static Future<double> getExportProgress() async {
    try {
      final progress = await _ch.invokeMethod<double>('getExportProgress');
      return (progress ?? 0.0).clamp(0.0, 1.0);
    } on PlatformException catch (e) {
      _logError('getExportProgress', e);
      return 0.0;
    }
  }

  static Future<String> exportTrack(
    int track,
    String outPath, {
    String format = 'wav',
    int sampleRate = 44100,
    int wavBitDepth = 16,
    bool wavDithering = true,
    int mp3BitrateKbps = 192,
  }) async {
    try {
      final result = await _ch.invokeMethod<String>(
        'exportTrack',
        {
          'track': track,
          'outPath': outPath,
          'format': format,
          'sampleRate': sampleRate,
          'wavBitDepth': wavBitDepth,
          'wavDithering': wavDithering,
          'mp3BitrateKbps': mp3BitrateKbps,
        },
      );
      return result ?? '';
    } on PlatformException catch (e) {
      _logError('exportTrack', e);
      return '';
    }
  }

  static Future<String> renderInstrumentClip({
    required String outPath,
    required String instrumentId,
    required String instrumentName,
    required double bpm,
    required List<Map<String, dynamic>> notes,
    required Map<String, double> params,
  }) async {
    try {
      final result = await _ch.invokeMethod<String>(
        'renderInstrumentClip',
        {
          'outPath': outPath,
          'instrumentId': instrumentId,
          'instrumentName': instrumentName,
          'bpm': bpm,
          'notes': notes,
          'params': params,
        },
      );
      return result ?? '';
    } on PlatformException catch (e) {
      _logError('renderInstrumentClip', e);
      return '';
    }
  }

  // -------------------------------
  // Video audio lane
  // -------------------------------
  static Future<void> loadVideoAudio(String path) async {
    try {
      await _ch.invokeMethod('loadVideoAudio', {'path': path});
    } on PlatformException catch (e) {
      _logError('loadVideoAudio', e);
    }
  }

  static Future<void> unloadVideoAudio() async {
    try {
      await _ch.invokeMethod('unloadVideoAudio');
    } on PlatformException catch (e) {
      _logError('unloadVideoAudio', e);
    }
  }

  static Future<void> setVideoAudioGain(double gain0to3) async {
    try {
      await _ch.invokeMethod('setVideoAudioGain', {'gain': gain0to3});
    } on PlatformException catch (e) {
      _logError('setVideoAudioGain', e);
    }
  }

  static Future<void> seekVideoAudio(double seconds) async {
    try {
      await _ch.invokeMethod('seekVideoAudio', {'seconds': seconds});
    } on PlatformException catch (e) {
      _logError('seekVideoAudio', e);
    }
  }

  static Future<bool> supportsLiveMidiClipPlayback() async {
    try {
      final supported =
          await _ch.invokeMethod<bool>('supportsLiveMidiClipPlayback');
      return supported ?? false;
    } on PlatformException catch (e) {
      _logError('supportsLiveMidiClipPlayback', e);
      return false;
    }
  }

  static Future<bool> loadMidiClip(
    int clipIndex,
    int rowId, {
    required String instrumentId,
    required String instrumentName,
    required List<Map<String, dynamic>> notes,
    required Map<String, double> params,
    required double sourceTempoBpm,
    double startSec = 0.0,
    double lengthSec = 0.0,
    double inFileOffsetSec = 0.0,
    int loadRequestId = 0,
    String? preparedAudioPath,
    ({Uint8List events, String bankPath, String bankKey})? generalMidi,
  }) async {
    try {
      final ok = await _ch.invokeMethod<bool>('loadMidiClip', {
        'clip': clipIndex,
        'rowId': rowId,
        'row': rowId, // backward compatibility
        'instrumentId': instrumentId,
        'instrumentName': instrumentName,
        'notes': notes,
        'params': params,
        'sourceTempoBpm': sourceTempoBpm,
        'startSec': startSec,
        'lengthSec': lengthSec,
        'inFileOffsetSec': inFileOffsetSec,
        'loadRequestId': loadRequestId,
        if (preparedAudioPath != null) 'preparedAudioPath': preparedAudioPath,
        if (generalMidi != null) ...{
          'generalMidi': generalMidi.events,
          'generalMidiBank': generalMidi.bankPath,
          'generalMidiBankKey': generalMidi.bankKey,
        },
      });
      return ok ?? false;
    } on PlatformException catch (e) {
      _logError('loadMidiClip', e);
      return false;
    }
  }

  static Future<bool> cancelMidiClipLoad({
    required int clipIndex,
    required int loadRequestId,
  }) async {
    if (clipIndex < 0 || loadRequestId <= 0) return false;
    try {
      final ok = await _ch.invokeMethod<bool>('cancelMidiClipLoad', {
        'clip': clipIndex,
        'loadRequestId': loadRequestId,
      });
      return ok ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException catch (e) {
      _logError('cancelMidiClipLoad', e);
      return false;
    }
  }

  static Future<bool> updateMidiClipEvents(
    int clipIndex, {
    required String instrumentId,
    required String instrumentName,
    required List<Map<String, dynamic>> notes,
    required Map<String, double> params,
    required double sourceTempoBpm,
  }) async {
    try {
      final ok = await _ch.invokeMethod<bool>('updateMidiClipEvents', {
        'clip': clipIndex,
        'instrumentId': instrumentId,
        'instrumentName': instrumentName,
        'notes': notes,
        'params': params,
        'sourceTempoBpm': sourceTempoBpm,
      });
      return ok ?? false;
    } on PlatformException catch (e) {
      _logError('updateMidiClipEvents', e);
      return false;
    }
  }

  static Future<bool> setLiveMidiInputTargetClip(int clipIndex) async {
    try {
      final ok = await _ch.invokeMethod<bool>('setLiveMidiInputTargetClip', {
        'clip': clipIndex,
      });
      return ok ?? false;
    } on PlatformException catch (e) {
      _logError('setLiveMidiInputTargetClip', e);
      return false;
    }
  }

  static Future<bool> armLiveMidiInstrumentRow({
    required int rowId,
    required String instrumentId,
    required String instrumentName,
    Map<String, double> instrumentParams = const <String, double>{},
    String hostedInstrumentStateBase64 = '',
    String? generalMidiBankPath,
  }) async {
    try {
      final ok = await _ch.invokeMethod<bool>('armLiveMidiInstrumentRow', {
        'rowId': rowId,
        'instrumentId': instrumentId,
        'instrumentName': instrumentName,
        'params': instrumentParams,
        'pluginStateBase64': hostedInstrumentStateBase64,
        if (generalMidiBankPath != null) 'generalMidiBank': generalMidiBankPath,
      });
      return ok ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException catch (e) {
      _logError('armLiveMidiInstrumentRow', e);
      return false;
    }
  }

  static Future<bool> disarmLiveMidiInstrumentRow() async {
    try {
      final ok = await _ch.invokeMethod<bool>('disarmLiveMidiInstrumentRow');
      return ok ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException catch (e) {
      _logError('disarmLiveMidiInstrumentRow', e);
      return false;
    }
  }

  static Future<bool> openLiveMidiInstrumentRowEditor(int rowId) async {
    try {
      final ok = await _ch.invokeMethod<bool>(
        'openLiveMidiInstrumentRowEditor',
        {'rowId': rowId},
      );
      return ok ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException catch (e) {
      _logError('openLiveMidiInstrumentRowEditor', e);
      return false;
    }
  }

  static Future<bool> setDesktopKeyboardMidiForwardingEnabled(
      bool enabled) async {
    try {
      final ok = await _ch.invokeMethod<bool>(
        'setDesktopKeyboardMidiForwardingEnabled',
        {'enabled': enabled},
      );
      return ok ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException catch (e) {
      _logError('setDesktopKeyboardMidiForwardingEnabled', e);
      return false;
    }
  }

  static Future<bool> sendLiveMidiInputEvent({
    required bool noteOn,
    required int channel,
    required int pitch,
    required double velocity,
  }) async {
    try {
      final ok = await _ch.invokeMethod<bool>('sendLiveMidiInputEvent', {
        'noteOn': noteOn,
        'channel': channel.clamp(1, 16),
        'pitch': pitch.clamp(0, 127),
        'velocity': velocity.clamp(0.0, 1.0),
      });
      return ok ?? false;
    } on PlatformException catch (e) {
      _logError('sendLiveMidiInputEvent', e);
      return false;
    }
  }

  static Future<bool> playPreviewMidiNote(
    int clipIndex, {
    required int pitch,
    required double velocity,
    int durationMs = 220,
  }) async {
    try {
      final ok = await _ch.invokeMethod<bool>('playPreviewMidiNote', {
        'clip': clipIndex,
        'pitch': pitch,
        'velocity': velocity.clamp(0.0, 1.0),
        'durationMs': durationMs,
      });
      return ok ?? false;
    } on PlatformException catch (e) {
      _logError('playPreviewMidiNote', e);
      return false;
    }
  }

  static Future<bool> openMidiClipPluginEditor(int clipIndex) async {
    try {
      final opened = await _ch.invokeMethod<bool>('openMidiClipPluginEditor', {
        'clip': clipIndex,
      });
      return opened ?? false;
    } on MissingPluginException catch (e) {
      _logError('openMidiClipPluginEditor', e);
      return false;
    } on PlatformException catch (e) {
      _logError('openMidiClipPluginEditor', e);
      return false;
    }
  }

  static Future<void> setMidiClipPluginParameter(
    int clipIndex,
    String paramId,
    double normalizedValue,
  ) async {
    try {
      await _ch.invokeMethod('setMidiClipPluginParameter', {
        'clip': clipIndex,
        'paramId': paramId,
        'value': normalizedValue.clamp(0.0, 1.0),
      });
    } on PlatformException catch (e) {
      _logError('setMidiClipPluginParameter', e);
    }
  }

  static Future<void> setMidiClipPluginAutomationPoints(
    int clipIndex,
    String paramId,
    List<Map<String, dynamic>> points,
  ) async {
    try {
      await _ch.invokeMethod('setMidiClipPluginAutomationPoints', {
        'clip': clipIndex,
        'paramId': paramId,
        'points': points,
      });
    } on PlatformException catch (e) {
      _logError('setMidiClipPluginAutomationPoints', e);
    }
  }

  static Future<void> clearMidiClipPluginAutomation(int clipIndex) async {
    try {
      await _ch.invokeMethod('clearMidiClipPluginAutomation', {
        'clip': clipIndex,
      });
    } on PlatformException catch (e) {
      _logError('clearMidiClipPluginAutomation', e);
    }
  }

  static Future<String> getMidiClipPluginState(int clipIndex) async {
    try {
      final state = await _ch.invokeMethod<String>('getMidiClipPluginState', {
        'clip': clipIndex,
      });
      return state ?? '';
    } on MissingPluginException catch (e) {
      _logError('getMidiClipPluginState', e);
      return '';
    } on PlatformException catch (e) {
      _logError('getMidiClipPluginState', e);
      return '';
    }
  }

  static Future<bool> setMidiClipPluginState(
    int clipIndex, {
    required String stateBase64,
  }) async {
    try {
      final applied = await _ch.invokeMethod<bool>('setMidiClipPluginState', {
        'clip': clipIndex,
        'stateBase64': stateBase64,
      });
      return applied ?? false;
    } on MissingPluginException catch (e) {
      _logError('setMidiClipPluginState', e);
      return false;
    } on PlatformException catch (e) {
      _logError('setMidiClipPluginState', e);
      return false;
    }
  }

  static Future<List<Map<String, dynamic>>> consumeLiveMidiInputEvents() async {
    try {
      final raw = await _ch.invokeMethod<List<dynamic>>(
        'consumeLiveMidiInputEvents',
      );
      if (raw == null) return <Map<String, dynamic>>[];
      return raw
          .map((e) => Map<String, dynamic>.from(e as Map<dynamic, dynamic>))
          .toList();
    } on PlatformException catch (e) {
      _logError('consumeLiveMidiInputEvents', e);
      return <Map<String, dynamic>>[];
    }
  }

  static Future<List<Map<String, String>>>
      getConnectedMidiInputDevices() async {
    try {
      final raw = await _ch.invokeMethod<List<dynamic>>(
        'getConnectedMidiInputDevices',
      );
      if (raw == null) return <Map<String, String>>[];
      return raw
          .map((entry) {
            final map =
                Map<String, dynamic>.from(entry as Map<dynamic, dynamic>);
            final id = (map['id'] as String?)?.trim() ?? '';
            final name = (map['name'] as String?)?.trim() ?? id;
            return <String, String>{
              'id': id,
              'name': name,
            };
          })
          .where((entry) => (entry['id'] ?? '').isNotEmpty)
          .toList();
    } on PlatformException catch (e) {
      _logError('getConnectedMidiInputDevices', e);
      return <Map<String, String>>[];
    }
  }

  static Future<void> beginProjectClipLoad() async {
    try {
      await _ch.invokeMethod('beginProjectClipLoad');
    } on PlatformException catch (e) {
      _logError('beginProjectClipLoad', e);
    }
  }

  static Future<void> endProjectClipLoad() async {
    try {
      await _ch.invokeMethod('endProjectClipLoad');
    } on PlatformException catch (e) {
      _logError('endProjectClipLoad', e);
    }
  }

  static Future<JuceMutationResult> endProjectClipLoadDetailed() async {
    try {
      final raw = await _ch.invokeMethod<Object?>('endProjectClipLoadDetailed');
      return JuceMutationResult.fromWire(raw);
    } on MissingPluginException {
      // Do not invoke the legacy void finalizer and assume it succeeded. A
      // caller requiring verified publication must fail closed instead.
      return JuceMutationResult.internalFailure;
    } on PlatformException catch (e) {
      _logError('endProjectClipLoadDetailed', e);
      return JuceMutationResult.internalFailure;
    }
  }

  static Future<void> beginGraphMutationBatch() async {
    try {
      await _ch.invokeMethod('beginGraphMutationBatch');
    } on MissingPluginException {
      return;
    } on PlatformException catch (e) {
      _logError('beginGraphMutationBatch', e);
    }
  }

  static Future<void> endGraphMutationBatch() async {
    try {
      await _ch.invokeMethod('endGraphMutationBatch');
    } on MissingPluginException {
      return;
    } on PlatformException catch (e) {
      _logError('endGraphMutationBatch', e);
    }
  }

  static Future<String?> getBundledInstrumentRootPath() async {
    try {
      return await _ch.invokeMethod<String>('getBundledInstrumentRootPath');
    } on PlatformException catch (e) {
      _logError('getBundledInstrumentRootPath', e);
      return null;
    }
  }

  static Future<List<String>> mountBundledSamplePacks() async {
    try {
      final raw =
          await _ch.invokeMethod<List<dynamic>>('mountBundledSamplePacks');
      if (raw == null) return const <String>[];
      return raw
          .map((entry) => entry?.toString().trim() ?? '')
          .where((entry) => entry.isNotEmpty)
          .toList(growable: false);
    } on PlatformException catch (e) {
      _logError('mountBundledSamplePacks', e);
      return const <String>[];
    }
  }

  // ===============================
  // NEW CLIP-LEVEL API
  // ===============================
  static Future<bool> loadClip(
    int clipIndex,
    int rowId,
    String path, {
    double startSec = 0.0,
    double lengthSec = 0.0,
    double inFileOffsetSec = 0.0,
  }) async {
    try {
      final ok = await _ch.invokeMethod<bool>('loadClip', {
        'clip': clipIndex,
        'rowId': rowId,
        'row': rowId, // backward compatibility
        'path': path,
        'startSec': startSec,
        'lengthSec': lengthSec,
        'inFileOffsetSec': inFileOffsetSec,
      });
      return ok ?? false;
    } on PlatformException catch (e) {
      _logError('loadClip', e);
      return false;
    }
  }

  static Future<JuceMutationResult> loadClipDetailed(
    int clipIndex,
    int rowId,
    String path, {
    double startSec = 0.0,
    double lengthSec = 0.0,
    double inFileOffsetSec = 0.0,
  }) async {
    try {
      final raw = await _ch.invokeMethod<Object?>('loadClipDetailed', {
        'clip': clipIndex,
        'rowId': rowId,
        'row': rowId,
        'path': path,
        'startSec': startSec,
        'lengthSec': lengthSec,
        'inFileOffsetSec': inFileOffsetSec,
      });
      return JuceMutationResult.fromWire(raw);
    } on MissingPluginException {
      // Avoid a legacy mutation with no detailed admission result. Callers can
      // use loadClip directly when legacy best-effort behavior is intended.
      return JuceMutationResult.internalFailure;
    } on PlatformException catch (e) {
      _logError('loadClipDetailed', e);
      return JuceMutationResult.internalFailure;
    }
  }

  static Future<void> unloadClip(int clipIndex) async {
    try {
      await _ch.invokeMethod('unloadClip', {'clip': clipIndex});
    } on PlatformException catch (e) {
      _logError('unloadClip', e);
    }
  }

  /// Removes one live clip and requires an acknowledgement from the native
  /// engine. Missing or malformed bridge support fails closed.
  static Future<JuceMutationResult> unloadClipDetailed(int clipIndex) {
    if (clipIndex < 0) {
      return Future<JuceMutationResult>.value(JuceMutationResult.invalidInput);
    }
    return unloadClipsDetailed(<int>[clipIndex]);
  }

  /// Removes every distinct live clip and succeeds only when native confirms
  /// the complete batch. Callers must not recycle IDs after any other result.
  static Future<JuceMutationResult> unloadClipsDetailed(
    Iterable<int> clipIndices,
  ) async {
    final clips = clipIndices.toSet().toList(growable: false);
    if (clips.any((clip) => clip < 0)) {
      return JuceMutationResult.invalidInput;
    }
    if (clips.isEmpty) return JuceMutationResult.success;
    try {
      final raw = await _ch.invokeMethod<Object?>('unloadClips', {
        'clips': clips,
      });
      return raw is int && raw == clips.length
          ? JuceMutationResult.success
          : JuceMutationResult.internalFailure;
    } on MissingPluginException {
      return JuceMutationResult.internalFailure;
    } on PlatformException catch (e) {
      _logError('unloadClipsDetailed', e);
      return JuceMutationResult.internalFailure;
    }
  }

  static Future<int> unloadClips(Iterable<int> clipIndices) async {
    final clips = clipIndices.where((clip) => clip >= 0).toSet().toList();
    if (clips.isEmpty) return 0;
    try {
      final removed = await _ch.invokeMethod<int>('unloadClips', {
        'clips': clips,
      });
      return removed ?? 0;
    } on MissingPluginException {
      for (final clip in clips) {
        await unloadClip(clip);
      }
      return clips.length;
    } on PlatformException catch (e) {
      _logError('unloadClips', e);
      for (final clip in clips) {
        await unloadClip(clip);
      }
      return clips.length;
    }
  }

  static Future<void> setClipGain(int clipIndex, double gain0to3) async {
    try {
      await _ch.invokeMethod('setClipGain', {
        'clip': clipIndex,
        'gain': gain0to3,
      });
    } on PlatformException catch (e) {
      _logError('setClipGain', e);
    }
  }

  static Future<void> setClipExtraGainLinear(
      int clipIndex, double gainLinear) async {
    try {
      await _ch.invokeMethod('setClipExtraGainLinear', {
        'clip': clipIndex,
        'gain': gainLinear,
      });
    } on PlatformException catch (e) {
      _logError('setClipExtraGainLinear', e);
    }
  }

  static Future<void> setClipPan(int clipIndex, double panMinus1To1) async {
    try {
      await _ch.invokeMethod('setClipPan', {
        'clip': clipIndex,
        'pan': panMinus1To1,
      });
    } on PlatformException catch (e) {
      _logError('setClipPan', e);
    }
  }

  static Future<void> setClipPitch(int clipIndex, double semitones) async {
    try {
      await _ch.invokeMethod('setClipPitch', {
        'clip': clipIndex,
        'semitones': semitones,
      });
    } on PlatformException catch (e) {
      _logError('setClipPitch', e);
    }
  }

  static Future<void> setClipReversed(int clipIndex, bool reversed) async {
    try {
      await _ch.invokeMethod('setClipReversed', {
        'clip': clipIndex,
        'reversed': reversed,
      });
    } on PlatformException catch (e) {
      _logError('setClipReversed', e);
    }
  }

  static Future<void> setClipStretchOptions(
    int clipIndex, {
    required double tempoRatio,
    required bool preservePitch,
  }) async {
    try {
      await _ch.invokeMethod('setClipStretchOptions', {
        'clip': clipIndex,
        'tempoRatio': tempoRatio,
        'preservePitch': preservePitch,
      });
    } on PlatformException catch (e) {
      _logError('setClipStretchOptions', e);
    }
  }

  static Future<void> muteClip(int clipIndex, bool mute) async {
    try {
      await _ch.invokeMethod('muteClip', {
        'clip': clipIndex,
        'mute': mute,
      });
    } on PlatformException catch (e) {
      _logError('muteClip', e);
    }
  }

  static Future<void> moveClipToRow(int clipIndex, int newRowId) async {
    try {
      await _ch.invokeMethod('moveClipToRow', {
        'clip': clipIndex,
        'rowId': newRowId,
        'row': newRowId, // backward compatibility
      });
    } on PlatformException catch (e) {
      _logError('moveClipToRow', e);
    }
  }

  static Future<void> setClipTime(
    int clipIndex, {
    required double startSec,
    required double lengthSec,
    double inFileOffsetSec = 0.0,
  }) async {
    try {
      await _ch.invokeMethod('setClipTime', {
        'clip': clipIndex,
        'startSec': startSec,
        'lengthSec': lengthSec,
        'inFileOffsetSec': inFileOffsetSec,
      });
    } on PlatformException catch (e) {
      _logError('setClipTime', e);
    }
  }

  static Future<int> updateClipTimelineBatch(
    List<Map<String, dynamic>> updates,
  ) async {
    if (updates.isEmpty) return 0;
    try {
      final applied = await _ch.invokeMethod<int>('updateClipTimelineBatch', {
        'updates': updates,
      });
      return applied ?? 0;
    } on PlatformException catch (e) {
      _logError('updateClipTimelineBatch', e);
      return 0;
    }
  }

  static Future<void> setClipFades(
    int clipIndex, {
    required double fadeInSec,
    required double fadeOutSec,
    int fadeCurve = 0,
  }) async {
    try {
      await _ch.invokeMethod('setClipFades', {
        'clip': clipIndex,
        'fadeInSec': fadeInSec,
        'fadeOutSec': fadeOutSec,
        'fadeCurve': fadeCurve,
      });
    } on PlatformException catch (e) {
      _logError('setClipFades', e);
    }
  }

  static Future<int> updateClipFadesBatch(
    List<Map<String, dynamic>> updates,
  ) async {
    if (updates.isEmpty) return 0;
    try {
      final applied = await _ch.invokeMethod<int>('updateClipFadesBatch', {
        'updates': updates,
      });
      return applied ?? 0;
    } on MissingPluginException {
      for (final update in updates) {
        await setClipFades(
          (update['clip'] as num).toInt(),
          fadeInSec: (update['fadeInSec'] as num?)?.toDouble() ?? 0.0,
          fadeOutSec: (update['fadeOutSec'] as num?)?.toDouble() ?? 0.0,
          fadeCurve: (update['fadeCurve'] as num?)?.toInt() ?? 0,
        );
      }
      return updates.length;
    } on PlatformException catch (e) {
      _logError('updateClipFadesBatch', e);
      for (final update in updates) {
        await setClipFades(
          (update['clip'] as num).toInt(),
          fadeInSec: (update['fadeInSec'] as num?)?.toDouble() ?? 0.0,
          fadeOutSec: (update['fadeOutSec'] as num?)?.toDouble() ?? 0.0,
          fadeCurve: (update['fadeCurve'] as num?)?.toInt() ?? 0,
        );
      }
      return updates.length;
    }
  }

  static Future<int> addRow(
    String name, {
    int iconId = 0,
    int? preferredRowId,
  }) async {
    try {
      final id = await _ch.invokeMethod<int>('addRow', {
        'name': name,
        'iconId': iconId,
        if (preferredRowId != null) 'preferredRowId': preferredRowId,
      });
      return id ?? -1;
    } on PlatformException catch (e) {
      _logError('addRow', e);
      return -1;
    }
  }

  static Future<int> insertRowAbove(
    int referenceRowId,
    String name, {
    int iconId = 0,
    int? preferredRowId,
  }) async {
    try {
      final id = await _ch.invokeMethod<int>('insertRowAbove', {
        'referenceRowId': referenceRowId,
        'name': name,
        'iconId': iconId,
        if (preferredRowId != null) 'preferredRowId': preferredRowId,
      });
      return id ?? -1;
    } on PlatformException catch (e) {
      _logError('insertRowAbove', e);
      return -1;
    }
  }

  static Future<int> insertRowBelow(
    int referenceRowId,
    String name, {
    int iconId = 0,
    int? preferredRowId,
  }) async {
    try {
      final id = await _ch.invokeMethod<int>('insertRowBelow', {
        'referenceRowId': referenceRowId,
        'name': name,
        'iconId': iconId,
        if (preferredRowId != null) 'preferredRowId': preferredRowId,
      });
      return id ?? -1;
    } on PlatformException catch (e) {
      _logError('insertRowBelow', e);
      return -1;
    }
  }

  static Future<bool> removeRow(int rowId) async {
    try {
      final ok = await _ch.invokeMethod<bool>('removeRow', {'rowId': rowId});
      return ok ?? false;
    } on PlatformException catch (e) {
      _logError('removeRow', e);
      return false;
    }
  }

  static Future<bool> moveRowOrder(int fromIndex, int toIndex) async {
    try {
      final ok = await _ch.invokeMethod<bool>('moveRowOrder', {
        'from': fromIndex,
        'to': toIndex,
      });
      return ok ?? false;
    } on PlatformException catch (e) {
      _logError('moveRowOrder', e);
      return false;
    }
  }

  static Future<bool> renameRow(int rowId, String name) async {
    try {
      final ok = await _ch.invokeMethod<bool>('renameRow', {
        'rowId': rowId,
        'name': name,
      });
      return ok ?? false;
    } on PlatformException catch (e) {
      _logError('renameRow', e);
      return false;
    }
  }

  static Future<bool> setRowIcon(int rowId, int iconId) async {
    try {
      final ok = await _ch.invokeMethod<bool>('setRowIcon', {
        'rowId': rowId,
        'iconId': iconId,
      });
      return ok ?? false;
    } on PlatformException catch (e) {
      _logError('setRowIcon', e);
      return false;
    }
  }

  static Future<List<Map<String, dynamic>>> getRows() async {
    try {
      final raw = await _ch.invokeMethod<List<dynamic>>('getRows');
      if (raw == null) return <Map<String, dynamic>>[];
      return raw.map((e) => Map<String, dynamic>.from(e as Map)).toList();
    } on PlatformException catch (e) {
      _logError('getRows', e);
      return <Map<String, dynamic>>[];
    }
  }

  // ===============================
  // NEW ROW (TRACK BUS) API
  // ===============================
  static Future<bool> insertTrackEffect(
    int row,
    String path, {
    bool forceIndividualRow = false,
  }) async {
    try {
      final ok = await _ch.invokeMethod<bool>('insertTrackEffect', {
        'row': row,
        'path': path,
        if (forceIndividualRow) 'forceIndividualRow': true,
      });
      return ok ?? false;
    } on MissingPluginException catch (e) {
      _logError('insertTrackEffect', e);
      return false;
    } on PlatformException catch (e) {
      _logError('insertTrackEffect', e);
      return false;
    }
  }

  static Future<void> removeTrackEffect(
    int row,
    int effectIndex, {
    bool forceIndividualRow = false,
  }) async {
    try {
      await _ch.invokeMethod('removeTrackEffect', {
        'row': row,
        'effect': effectIndex,
        if (forceIndividualRow) 'forceIndividualRow': true,
      });
    } on MissingPluginException catch (e) {
      _logError('removeTrackEffect', e);
    } on PlatformException catch (e) {
      _logError('removeTrackEffect', e);
    }
  }

  static Future<void> reorderTrackEffects(
    int row,
    int from,
    int to, {
    bool forceIndividualRow = false,
  }) async {
    try {
      await _ch.invokeMethod('reorderTrackEffects', {
        'row': row,
        'from': from,
        'to': to,
        if (forceIndividualRow) 'forceIndividualRow': true,
      });
    } on MissingPluginException catch (e) {
      _logError('reorderTrackEffects', e);
    } on PlatformException catch (e) {
      _logError('reorderTrackEffects', e);
    }
  }

  static Future<List<String>> getTrackEffectsForRow(
    int row, {
    bool forceIndividualRow = false,
  }) async {
    try {
      final list = await _ch.invokeListMethod<String>(
        'getTrackEffectsForRow',
        {
          'row': row,
          if (forceIndividualRow) 'forceIndividualRow': true,
        },
      );
      return list ?? <String>[];
    } on MissingPluginException catch (e) {
      _logError('getTrackEffectsForRow', e);
      return <String>[];
    } on PlatformException catch (e) {
      _logError('getTrackEffectsForRow', e);
      return <String>[];
    }
  }

  static Future<List<String>> getTrackEffectIdsForRow(
    int row, {
    bool forceIndividualRow = false,
    bool modelIdentity = false,
  }) async {
    try {
      final list = await _ch.invokeListMethod<String>(
        'getTrackEffectIdsForRow',
        {
          'row': row,
          if (modelIdentity) 'modelIdentity': true,
          if (forceIndividualRow) 'forceIndividualRow': true,
        },
      );
      return list ?? <String>[];
    } on MissingPluginException catch (e) {
      _logError('getTrackEffectIdsForRow', e);
      return <String>[];
    } on PlatformException catch (e) {
      _logError('getTrackEffectIdsForRow', e);
      return <String>[];
    }
  }

  static Future<List<String>> getTrackEffectInstanceIdsForRow(
    int row, {
    bool forceIndividualRow = false,
  }) async {
    try {
      final list = await _ch.invokeListMethod<String>(
        'getTrackEffectInstanceIdsForRow',
        {
          'row': row,
          if (forceIndividualRow) 'forceIndividualRow': true,
        },
      );
      return list ?? <String>[];
    } on MissingPluginException catch (e) {
      _logError('getTrackEffectInstanceIdsForRow', e);
      return <String>[];
    } on PlatformException catch (e) {
      _logError('getTrackEffectInstanceIdsForRow', e);
      return <String>[];
    }
  }

  static Future<String> getTrackEffectState(
    int row,
    int effectIndex, {
    bool forceIndividualRow = false,
  }) async {
    try {
      final state = await _ch.invokeMethod<String>('getTrackEffectState', {
        'row': row,
        'effect': effectIndex,
        if (forceIndividualRow) 'forceIndividualRow': true,
      });
      return (state ?? '').trim();
    } on MissingPluginException catch (e) {
      _logError('getTrackEffectState', e);
      return '';
    } on PlatformException catch (e) {
      _logError('getTrackEffectState', e);
      return '';
    }
  }

  static Future<bool> setTrackEffectState(
    int row,
    int effectIndex, {
    required String stateBase64,
    bool forceIndividualRow = false,
  }) async {
    try {
      final applied = await _ch.invokeMethod<bool>('setTrackEffectState', {
        'row': row,
        'effect': effectIndex,
        'stateBase64': stateBase64,
        if (forceIndividualRow) 'forceIndividualRow': true,
      });
      return applied ?? false;
    } on MissingPluginException catch (e) {
      _logError('setTrackEffectState', e);
      return false;
    } on PlatformException catch (e) {
      _logError('setTrackEffectState', e);
      return false;
    }
  }

  static Future<bool> openTrackPluginEditor(int row, int effectIndex) async {
    try {
      final opened = await _ch.invokeMethod<bool>('openTrackPluginEditor', {
        'row': row,
        'effect': effectIndex,
      });
      return opened ?? false;
    } on MissingPluginException catch (e) {
      _logError('openTrackPluginEditor', e);
      return false;
    } on PlatformException catch (e) {
      _logError('openTrackPluginEditor', e);
      return false;
    }
  }

  static Future<void> setTrackEffect(
    int row,
    int effectIndex,
    String paramId,
    dynamic value, {
    bool forceIndividualRow = false,
  }) async {
    try {
      await _ch.invokeMethod('setTrackEffect', {
        'row': row,
        'effect': effectIndex,
        'paramId': paramId,
        'value': value,
        if (forceIndividualRow) 'forceIndividualRow': true,
      });
    } on MissingPluginException catch (e) {
      _logError('setTrackEffect', e);
    } on PlatformException catch (e) {
      _logError('setTrackEffect', e);
    }
  }

  static Future<void> bypassRowEffect(
    int row,
    int effectIndex,
    bool bypass, {
    bool forceIndividualRow = false,
  }) async {
    try {
      await _ch.invokeMethod('bypassRowEffect', {
        'row': row,
        'effect': effectIndex,
        'bypass': bypass,
        if (forceIndividualRow) 'forceIndividualRow': true,
      });
    } on MissingPluginException catch (e) {
      _logError('bypassRowEffect', e);
    } on PlatformException catch (e) {
      _logError('bypassRowEffect', e);
    }
  }

  static Future<bool> getRowEffectBypassState(
    int row,
    int effectIndex, {
    bool forceIndividualRow = false,
  }) async {
    try {
      final res = await _ch.invokeMethod<bool>(
        'getRowEffectBypassState',
        {
          'row': row,
          'effect': effectIndex,
          if (forceIndividualRow) 'forceIndividualRow': true,
        },
      );
      return res ?? false;
    } on MissingPluginException catch (e) {
      _logError('getRowEffectBypassState', e);
      return false;
    } on PlatformException catch (e) {
      _logError('getRowEffectBypassState', e);
      return false;
    }
  }

  /// points: `List<Map<String, double>>` with keys like
  /// `{ "timeSeconds": double, "value": double }`
  static Future<void> setTrackAutomationPoints(
      int row, List<Map<String, dynamic>> points) async {
    try {
      await _ch.invokeMethod('setTrackAutomationPoints', {
        'row': row,
        'points': points,
      });
    } on PlatformException catch (e) {
      _logError('setTrackAutomationPoints', e);
    }
  }

  static Future<void> setTrackEffectAutomationPoints(
    int row,
    int effectIndex,
    String paramId,
    double minValue,
    double maxValue,
    List<Map<String, dynamic>> points,
  ) async {
    try {
      await _ch.invokeMethod('setTrackEffectAutomationPoints', {
        'row': row,
        'effect': effectIndex,
        'paramId': paramId,
        'min': minValue,
        'max': maxValue,
        'points': points,
      });
    } on PlatformException catch (e) {
      _logError('setTrackEffectAutomationPoints', e);
    }
  }

  static Future<void> clearTrackEffectAutomationForRow(int row) async {
    try {
      await _ch.invokeMethod('clearTrackEffectAutomationForRow', {
        'row': row,
      });
    } on PlatformException catch (e) {
      _logError('clearTrackEffectAutomationForRow', e);
    }
  }

  static Future<void> setRowGainAutomationPoints(
    int row,
    List<Map<String, dynamic>> points,
  ) async {
    try {
      await _ch.invokeMethod('setRowGainAutomationPoints', {
        'row': row,
        'points': points,
      });
    } on PlatformException catch (e) {
      _logError('setRowGainAutomationPoints', e);
    }
  }

  static Future<void> setRowPanAutomationPoints(
    int row,
    List<Map<String, dynamic>> points,
  ) async {
    try {
      await _ch.invokeMethod('setRowPanAutomationPoints', {
        'row': row,
        'points': points,
      });
    } on PlatformException catch (e) {
      _logError('setRowPanAutomationPoints', e);
    }
  }

  static Future<void> configureTrackGroups(
    List<Map<String, dynamic>> groups,
  ) async {
    try {
      await _ch.invokeMethod('configureTrackGroups', {'groups': groups});
    } on MissingPluginException {
      return;
    } on PlatformException catch (e) {
      _logError('configureTrackGroups', e);
    }
  }

  static Future<void> assignRowToGroup(int row, String? groupId) async {
    try {
      await _ch.invokeMethod('assignRowToGroup', {
        'row': row,
        'groupId': groupId ?? '',
      });
    } on MissingPluginException {
      return;
    } on PlatformException catch (e) {
      _logError('assignRowToGroup', e);
    }
  }

  static Future<void> setTrackGroupMixState({
    required String groupId,
    double? gain,
    double? pan,
    bool? muted,
    bool? soloed,
  }) async {
    try {
      await _ch.invokeMethod('setTrackGroupMixState', {
        'groupId': groupId,
        if (gain != null) 'gain': gain,
        if (pan != null) 'pan': pan,
        if (muted != null) 'muted': muted,
        if (soloed != null) 'soloed': soloed,
      });
    } on MissingPluginException {
      return;
    } on PlatformException catch (e) {
      _logError('setTrackGroupMixState', e);
    }
  }

  static Future<void> setTrackGroupEffects(
    String groupId,
    List<Map<String, dynamic>> effects,
  ) async {
    try {
      await _ch.invokeMethod('setTrackGroupEffects', {
        'groupId': groupId,
        'effects': effects,
      });
    } on MissingPluginException {
      return;
    } on PlatformException catch (e) {
      _logError('setTrackGroupEffects', e);
    }
  }

  static Future<void> setRowGain(int row, double gain0to3) async {
    try {
      await _ch.invokeMethod('setRowGain', {
        'row': row,
        'gain': gain0to3,
      });
    } on PlatformException catch (e) {
      _logError('setRowGain', e);
    }
  }

  static Future<void> muteRow(int row, bool mute) async {
    try {
      await _ch.invokeMethod('muteRow', {
        'row': row,
        'mute': mute,
      });
    } on PlatformException catch (e) {
      _logError('muteRow', e);
    }
  }

  static Future<bool> isRowMuted(int row) async {
    try {
      final res = await _ch.invokeMethod<bool>(
        'isRowMuted',
        {'row': row},
      );
      return res ?? false;
    } on PlatformException catch (e) {
      _logError('isRowMuted', e);
      return false;
    }
  }

  static Future<void> setRowPan(int row, double panMinus1To1) async {
    try {
      await _ch.invokeMethod('setRowPan', {
        'row': row,
        'pan': panMinus1To1,
      });
    } on PlatformException catch (e) {
      _logError('setRowPan', e);
    }
  }

  // ===============================
  // MASTER BUS API
  // ===============================
  static Future<bool> insertMasterEffect(String path) async {
    try {
      final ok =
          await _ch.invokeMethod<bool>('insertMasterEffect', {'path': path});
      return ok ?? false;
    } on MissingPluginException catch (e) {
      _logError('insertMasterEffect', e);
      return false;
    } on PlatformException catch (e) {
      _logError('insertMasterEffect', e);
      return false;
    }
  }

  static Future<void> removeMasterEffect(int effectIndex) async {
    try {
      await _ch.invokeMethod('removeMasterEffect', {
        'effect': effectIndex,
      });
    } on MissingPluginException catch (e) {
      _logError('removeMasterEffect', e);
    } on PlatformException catch (e) {
      _logError('removeMasterEffect', e);
    }
  }

  static Future<void> reorderMasterEffects(int from, int to) async {
    try {
      await _ch.invokeMethod('reorderMasterEffects', {
        'from': from,
        'to': to,
      });
    } on MissingPluginException catch (e) {
      _logError('reorderMasterEffects', e);
    } on PlatformException catch (e) {
      _logError('reorderMasterEffects', e);
    }
  }

  static Future<List<String>> getMasterEffects() async {
    try {
      final list = await _ch.invokeListMethod<String>('getMasterEffects');
      return list ?? <String>[];
    } on MissingPluginException catch (e) {
      _logError('getMasterEffects', e);
      return <String>[];
    } on PlatformException catch (e) {
      _logError('getMasterEffects', e);
      return <String>[];
    }
  }

  static Future<List<String>> getMasterEffectInstanceIds() async {
    try {
      final list =
          await _ch.invokeListMethod<String>('getMasterEffectInstanceIds');
      return list ?? <String>[];
    } on MissingPluginException catch (e) {
      _logError('getMasterEffectInstanceIds', e);
      return <String>[];
    } on PlatformException catch (e) {
      _logError('getMasterEffectInstanceIds', e);
      return <String>[];
    }
  }

  static Future<List<String>> getMasterEffectIds(
      {bool modelIdentity = false}) async {
    try {
      final list = await _ch.invokeListMethod<String>(
          'getMasterEffectIds', {if (modelIdentity) 'modelIdentity': true});
      return list ?? <String>[];
    } on MissingPluginException catch (e) {
      _logError('getMasterEffectIds', e);
      return <String>[];
    } on PlatformException catch (e) {
      _logError('getMasterEffectIds', e);
      return <String>[];
    }
  }

  static Future<String> getMasterEffectState(int effectIndex) async {
    try {
      final state = await _ch.invokeMethod<String>('getMasterEffectState', {
        'effect': effectIndex,
      });
      return (state ?? '').trim();
    } on MissingPluginException catch (e) {
      _logError('getMasterEffectState', e);
      return '';
    } on PlatformException catch (e) {
      _logError('getMasterEffectState', e);
      return '';
    }
  }

  static Future<bool> setMasterEffectState(
    int effectIndex, {
    required String stateBase64,
  }) async {
    try {
      final applied = await _ch.invokeMethod<bool>('setMasterEffectState', {
        'effect': effectIndex,
        'stateBase64': stateBase64,
      });
      return applied ?? false;
    } on MissingPluginException catch (e) {
      _logError('setMasterEffectState', e);
      return false;
    } on PlatformException catch (e) {
      _logError('setMasterEffectState', e);
      return false;
    }
  }

  static Future<bool> openMasterPluginEditor(int effectIndex) async {
    try {
      final opened = await _ch.invokeMethod<bool>('openMasterPluginEditor', {
        'effect': effectIndex,
      });
      return opened ?? false;
    } on MissingPluginException catch (e) {
      _logError('openMasterPluginEditor', e);
      return false;
    } on PlatformException catch (e) {
      _logError('openMasterPluginEditor', e);
      return false;
    }
  }

  static Future<void> setHostedPluginWindowsDetached(bool detached) async {
    try {
      await _ch.invokeMethod(
        'setHostedPluginWindowsDetached',
        {'detached': detached},
      );
    } on MissingPluginException catch (e) {
      _logError('setHostedPluginWindowsDetached', e);
    } on PlatformException catch (e) {
      _logError('setHostedPluginWindowsDetached', e);
    }
  }

  /// Close interactive editors while keeping their processors/graph alive.
  /// Failures propagate so shared-access recovery cannot claim quiescence.
  static Future<void> closeHostedPluginEditors() =>
      _ch.invokeMethod<void>('closeHostedPluginEditors');

  static Future<void> setMasterEffect(
      int effectIndex, String paramId, dynamic value) async {
    try {
      await _ch.invokeMethod('setMasterEffect', {
        'effect': effectIndex,
        'paramId': paramId,
        'value': value,
      });
    } on MissingPluginException catch (e) {
      _logError('setMasterEffect', e);
    } on PlatformException catch (e) {
      _logError('setMasterEffect', e);
    }
  }

  static Future<void> bypassMasterEffect(int effectIndex, bool bypass) async {
    try {
      await _ch.invokeMethod('bypassMasterEffect', {
        'effect': effectIndex,
        'bypass': bypass,
      });
    } on MissingPluginException catch (e) {
      _logError('bypassMasterEffect', e);
    } on PlatformException catch (e) {
      _logError('bypassMasterEffect', e);
    }
  }

  static Future<bool> getMasterEffectBypassState(int effectIndex) async {
    try {
      final res = await _ch.invokeMethod<bool>(
        'getMasterEffectBypassState',
        {'effect': effectIndex},
      );
      return res ?? false;
    } on MissingPluginException catch (e) {
      _logError('getMasterEffectBypassState', e);
      return false;
    } on PlatformException catch (e) {
      _logError('getMasterEffectBypassState', e);
      return false;
    }
  }

  static Future<void> setMasterGain(double gain0to3) async {
    try {
      await _ch.invokeMethod('setMasterGain', {'gain': gain0to3});
    } on PlatformException catch (e) {
      _logError('setMasterGain', e);
    }
  }

  static Future<void> muteMaster(bool mute) async {
    try {
      await _ch.invokeMethod('muteMaster', {'mute': mute});
    } on PlatformException catch (e) {
      _logError('muteMaster', e);
    }
  }

  static Future<void> setMasterPan(double panMinus1To1) async {
    try {
      await _ch.invokeMethod('setMasterPan', {'pan': panMinus1To1});
    } on PlatformException catch (e) {
      _logError('setMasterPan', e);
    }
  }

  static Future<void> setMasterGainAutomationPoints(
    List<Map<String, dynamic>> points,
  ) async {
    try {
      await _ch.invokeMethod('setMasterGainAutomationPoints', {
        'points': points,
      });
    } on PlatformException catch (e) {
      _logError('setMasterGainAutomationPoints', e);
    }
  }

  static Future<void> setMasterPanAutomationPoints(
    List<Map<String, dynamic>> points,
  ) async {
    try {
      await _ch.invokeMethod('setMasterPanAutomationPoints', {
        'points': points,
      });
    } on PlatformException catch (e) {
      _logError('setMasterPanAutomationPoints', e);
    }
  }

  static Future<void> setMasterEffectAutomationPoints(
    int effectIndex,
    String paramId,
    double minValue,
    double maxValue,
    List<Map<String, dynamic>> points,
  ) async {
    try {
      await _ch.invokeMethod('setMasterEffectAutomationPoints', {
        'effect': effectIndex,
        'paramId': paramId,
        'min': minValue,
        'max': maxValue,
        'points': points,
      });
    } on PlatformException catch (e) {
      _logError('setMasterEffectAutomationPoints', e);
    }
  }

  static Future<void> clearMasterEffectAutomation() async {
    try {
      await _ch.invokeMethod('clearMasterEffectAutomation');
    } on PlatformException catch (e) {
      _logError('clearMasterEffectAutomation', e);
    }
  }

  // ===============================
  // TRANSPORT / DEBUG
  // ===============================
  static Future<void> setAutomationTransport(double timeSeconds) async {
    try {
      await _ch.invokeMethod('setAutomationTransport', {
        'timeSeconds': timeSeconds,
      });
    } on PlatformException catch (e) {
      _logError('setAutomationTransport', e);
    }
  }

  static Future<void> debugPrintGraph(String title) async {
    try {
      await _ch.invokeMethod('debugPrintGraph', {'title': title});
    } on PlatformException catch (e) {
      _logError('debugPrintGraph', e);
    }
  }

  static Future<void> debugPrintGraphStructure() async {
    try {
      await _ch.invokeMethod('debugPrintGraphStructure');
    } on PlatformException catch (e) {
      _logError('debugPrintGraphStructure', e);
    }
  }

  static Future<void> setMetronomeEnabled(bool enabled) async {
    try {
      await _ch.invokeMethod('setMetronomeEnabled', {
        'enabled': enabled,
      });
    } on PlatformException catch (e) {
      _logError('setMetronomeEnabled', e);
    }
  }

  static Future<void> setMetronomeVolume(double volume0to1) async {
    try {
      await _ch.invokeMethod('setMetronomeVolume', {
        'volume': volume0to1,
      });
    } on PlatformException catch (e) {
      _logError('setMetronomeVolume', e);
    }
  }

  static Future<void> setMetronomeBpm(double bpm) async {
    try {
      await _ch.invokeMethod('setMetronomeBpm', {
        'bpm': bpm,
      });
    } on PlatformException catch (e) {
      _logError('setMetronomeBpm', e);
    }
  }

  static Future<void> setMetronomeTimeSignature({
    required int numerator,
    required int denominator,
  }) async {
    try {
      await _ch.invokeMethod('setMetronomeTimeSignature', {
        'numerator': numerator,
        'denominator': denominator,
      });
    } on MissingPluginException catch (e) {
      _logError('setMetronomeTimeSignature', e);
    } on PlatformException catch (e) {
      _logError('setMetronomeTimeSignature', e);
    }
  }

  static Future<void> setMetronomeTransportMs(double ms) async {
    try {
      await _ch.invokeMethod('setMetronomeTransportMs', {
        'ms': ms,
      });
    } on PlatformException catch (e) {
      _logError('setMetronomeTransportMs', e);
    }
  }

  static Future<Float32List> decodeAudioMono16k(String path) async {
    final List<dynamic> raw = await _ch.invokeMethod(
      'decodeAudioMono16k',
      {'path': path},
    );

    return Float32List.fromList(
      raw.map((e) => (e as num).toDouble()).toList(),
    );
  }

  static Future<Float32List> decodeAudioMono16kForAnalysis(
    String path, {
    int maxOutputSamples = 480000,
  }) async {
    if (defaultTargetPlatform != TargetPlatform.android) {
      return decodeAudioMono16k(path);
    }

    final List<dynamic> raw = await _ch.invokeMethod(
      'decodeAudioMono16kForAnalysis',
      {
        'path': path,
        'maxOutputSamples': maxOutputSamples,
      },
    );

    return Float32List.fromList(
      raw.map((e) => (e as num).toDouble()).toList(growable: false),
    );
  }

  static Future<Map<String, double>> analyzeAudioStereo16k(String path) async {
    try {
      final raw = await _ch.invokeMapMethod<String, dynamic>(
        'analyzeAudioStereo16k',
        {'path': path},
      );
      if (raw == null) return const {};
      return raw.map((k, v) {
        if (v is num) return MapEntry(k, v.toDouble());
        return MapEntry(k, 0.0);
      });
    } on MissingPluginException {
      return const {};
    } on PlatformException catch (e) {
      _logError('analyzeAudioStereo16k', e);
      return const {};
    } catch (_) {
      return const {};
    }
  }

  static Future<Map<String, dynamic>> analyzeAudioForPrompt(
    String path, {
    double trimStartMs = 0.0,
    double? trimEndMs,
  }) async {
    try {
      final raw = await _ch.invokeMapMethod<String, dynamic>(
        'analyzeAudioForPrompt',
        {
          'path': path,
          'trimStartMs': trimStartMs,
          if (trimEndMs != null) 'trimEndMs': trimEndMs,
        },
      );
      return raw == null
          ? const <String, dynamic>{}
          : Map<String, dynamic>.from(raw);
    } on MissingPluginException {
      return const <String, dynamic>{};
    } on PlatformException catch (e) {
      _logError('analyzeAudioForPrompt', e);
      return const <String, dynamic>{};
    } catch (_) {
      return const <String, dynamic>{};
    }
  }

  static Future<List<String>> getInputDevices() async {
    try {
      final res = await _ch.invokeMethod<List>('getInputDevices');
      return (res ?? []).cast<String>();
    } on PlatformException catch (e) {
      _logError('getInputDevices', e);
      return [];
    }
  }

  static Future<List<String>> getOutputDevices() async {
    try {
      final res = await _ch.invokeMethod<List>('getOutputDevices');
      return (res ?? []).cast<String>();
    } on PlatformException catch (e) {
      _logError('getOutputDevices', e);
      return [];
    }
  }

  static Future<AndroidRecordingInputV2?>
      getAndroidRecordingInputConfigurationV2() async {
    final result = await _ch.invokeMapMethod<String, dynamic>(
        'getAndroidRecordingInputConfigurationV2');
    return result == null ? null : AndroidRecordingInputV2.fromMap(result);
  }

  static Future<IOSRecordingInputV2?>
      getIOSRecordingInputConfigurationV2() async {
    final result = await _ch.invokeMapMethod<String, dynamic>(
      'getIOSRecordingInputConfigurationV2',
    );
    return result == null ? null : IOSRecordingInputV2.fromMap(result);
  }

  static Future<List<AudioInputDeviceInfo>> getInputDeviceInfos(
      {bool throwOnError = false}) async {
    try {
      final res = await _ch.invokeMethod<List>('getInputDeviceInfos');
      return (res ?? const [])
          .whereType<Map>()
          .map((map) => AudioInputDeviceInfo.fromMap(
                Map<String, dynamic>.from(map),
              ))
          .where((info) => info.name.trim().isNotEmpty)
          .toList(growable: false);
    } on MissingPluginException {
      if (throwOnError) rethrow;
      return const [];
    } on PlatformException catch (e) {
      _logError('getInputDeviceInfos', e);
      if (throwOnError) rethrow;
      return const [];
    }
  }

  static Future<bool> selectInputDevice(String name) async {
    try {
      final res = await _ch.invokeMethod<bool>('selectInputDevice', {
        'name': name,
      });
      return res ?? false;
    } on PlatformException catch (e) {
      _logError('selectInputDevice', e);
      return false;
    }
  }

  static Future<bool> selectOutputDevice(String name) async {
    try {
      final res = await _ch.invokeMethod<bool>('selectOutputDevice', {
        'name': name,
      });
      return res ?? false;
    } on PlatformException catch (e) {
      _logError('selectOutputDevice', e);
      return false;
    }
  }

  static Future<int> getNumInputChannels() async {
    try {
      final res = await _ch.invokeMethod<int>('getNumInputChannels');
      return res ?? 0;
    } on PlatformException catch (e) {
      _logError('getNumInputChannels', e);
      return 0;
    }
  }

  static Future<bool> prepareRecordingInputs(
    int desiredInputChannels, {
    String reason = 'dart',
  }) async {
    try {
      final res = await _ch.invokeMethod<bool>('prepareRecordingInputs', {
        'desiredInputChannels': desiredInputChannels,
        'reason': reason,
      });
      return res ?? false;
    } on PlatformException catch (e) {
      _logError('prepareRecordingInputs', e);
      return false;
    }
  }

  static Future<bool> configureAudioDevice({
    required int sampleRate,
    required int bufferSize,
    int desiredInputChannels = -1,
    String reason = 'dart',
  }) async {
    try {
      final res = await _ch.invokeMethod<bool>('configureAudioDevice', {
        'sampleRate': sampleRate,
        'bufferSize': bufferSize,
        'desiredInputChannels': desiredInputChannels,
        'reason': reason,
      });
      return res ?? false;
    } on PlatformException catch (e) {
      _logError('configureAudioDevice', e);
      return false;
    } on MissingPluginException catch (_) {
      return false;
    }
  }

  static Future<void> setMidiInputChannelFilter(int channel) async {
    try {
      await _ch.invokeMethod<void>('setMidiInputChannelFilter', {
        'channel': channel.clamp(0, 16).toInt(),
      });
    } on PlatformException catch (e) {
      _logError('setMidiInputChannelFilter', e);
    } on MissingPluginException catch (_) {}
  }

  static Future<int> getMidiInputChannelFilter() async {
    try {
      final res = await _ch.invokeMethod<int>('getMidiInputChannelFilter');
      return (res ?? 0).clamp(0, 16).toInt();
    } on PlatformException catch (e) {
      _logError('getMidiInputChannelFilter', e);
      return 0;
    } on MissingPluginException catch (_) {
      return 0;
    }
  }

  static Future<bool> preparePlaybackRoute({
    String reason = 'dart',
  }) async {
    try {
      final res = await _ch.invokeMethod<bool>('preparePlaybackRoute', {
        'reason': reason,
      });
      return res ?? false;
    } on PlatformException catch (e) {
      _logError('preparePlaybackRoute', e);
      return false;
    }
  }

  static Future<bool> preparePlaybackGraph({
    String reason = 'dart',
  }) async {
    try {
      final res = await _ch.invokeMethod<bool>('preparePlaybackGraph', {
        'reason': reason,
      });
      return res ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException catch (e) {
      _logError('preparePlaybackGraph', e);
      return false;
    }
  }

  static Future<void> refreshAudioRoute({
    String reason = 'dart',
  }) async {
    try {
      await _ch.invokeMethod('refreshAudioRoute', {
        'reason': reason,
      });
    } on PlatformException catch (e) {
      _logError('refreshAudioRoute', e);
    }
  }

  static Future<double> getRecordingPeak() async {
    try {
      final res = await _ch.invokeMethod<double>('getRecordingPeak');
      return res ?? 0.0;
    } on PlatformException catch (e) {
      _logError('getRecordingPeak', e);
      return 0;
    }
  }

  static Future<String> getCurrentDeviceName() async {
    try {
      final res = await _ch.invokeMethod<String>('getCurrentDeviceName');
      return res ?? '';
    } on PlatformException catch (e) {
      _logError('getCurrentDeviceName', e);
      return '';
    }
  }

  static Future<String> getCurrentOutputDeviceName() async {
    try {
      final res = await _ch.invokeMethod<String>('getCurrentOutputDeviceName');
      return res ?? '';
    } on PlatformException catch (e) {
      _logError('getCurrentOutputDeviceName', e);
      return '';
    }
  }

  static Future<AudioRouteInfo> getAudioRouteInfo() async {
    try {
      final res =
          await _ch.invokeMapMethod<String, dynamic>('getAudioRouteInfo');
      if (res == null) return AudioRouteInfo.unknown;
      return AudioRouteInfo.fromMap(Map<String, dynamic>.from(res));
    } on MissingPluginException {
      return AudioRouteInfo.unknown;
    } on PlatformException catch (e) {
      _logError('getAudioRouteInfo', e);
      return AudioRouteInfo.unknown;
    }
  }

  static Future<AudioRouteSnapshotV2> getAudioRouteSnapshotV2() {
    return _audioRouteSnapshotProviderV2.readSnapshot();
  }

  static Future<void> setLiveInputMonitoringEnabled(bool enabled) async {
    try {
      await _ch.invokeMethod('setLiveInputMonitoringEnabled', {
        'enabled': enabled,
      });
    } on MissingPluginException {
      return;
    } on PlatformException catch (e) {
      _logError('setLiveInputMonitoringEnabled', e);
    }
  }

  static Future<void> setRowMonitorTarget({
    required int row,
    String inputDeviceName = '',
    int channelStart = 0,
    int channelCount = 1,
  }) async {
    try {
      await _ch.invokeMethod('setRowMonitorTarget', {
        'row': row,
        'inputDeviceName': inputDeviceName,
        'channelStart': channelStart,
        'channelCount': channelCount,
      });
    } on MissingPluginException {
      return;
    } on PlatformException catch (e) {
      _logError('setRowMonitorTarget', e);
    }
  }

  static Future<void> setClipWarpOptions({
    required int clipIndex,
    required String clipId,
    required String warpMode,
    required bool preservePitch,
    double? sourceTempoBpm,
    double? targetTempoBpm,
  }) async {
    try {
      await _ch.invokeMethod('setClipWarpOptions', {
        'clipIndex': clipIndex,
        'clipId': clipId,
        'warpMode': warpMode,
        'preservePitch': preservePitch,
        if (sourceTempoBpm != null) 'sourceTempoBpm': sourceTempoBpm,
        if (targetTempoBpm != null) 'targetTempoBpm': targetTempoBpm,
      });
    } on MissingPluginException {
      return;
    } on PlatformException catch (e) {
      _logError('setClipWarpOptions', e);
    }
  }

  static Future<String> renderEnhancedAudioCache({
    required String inputPath,
    required String outputPath,
    required String preset,
    Map<String, dynamic> options = const <String, dynamic>{},
  }) async {
    try {
      final res = await _ch.invokeMethod<String>('renderEnhancedAudioCache', {
        'inputPath': inputPath,
        'outputPath': outputPath,
        'preset': preset,
        'options': options,
      });
      return res ?? '';
    } on MissingPluginException {
      return '';
    } on PlatformException catch (e) {
      _logError('renderEnhancedAudioCache', e);
      return '';
    }
  }

  static Future<bool> preferNonBluetoothRecordingInput() async {
    try {
      final res =
          await _ch.invokeMethod<bool>('preferNonBluetoothRecordingInput');
      return res ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException catch (e) {
      _logError('preferNonBluetoothRecordingInput', e);
      return false;
    }
  }

  static Future<bool> startRecording(
    String path,
    int channelStart,
    int channelCount,
  ) async {
    try {
      final res = await _ch.invokeMethod<bool>('startRecording', {
        'path': path,
        'channelStart': channelStart,
        'channelCount': channelCount,
      });
      return res ?? false;
    } on PlatformException catch (e) {
      _logError('startRecording', e);
      return false;
    }
  }

  static Future<bool> hasRetainedRecordingInput() async =>
      await _ch.invokeMethod<bool>('hasRetainedRecordingInput') == true;

  static Future<bool> isWindowsMicrophoneAccessAllowed() async =>
      await _ch.invokeMethod<bool>('isWindowsMicrophoneAccessAllowed') == true;

  static Future<bool> isNonBluetoothRecordingRoute() async {
    try {
      return await _ch.invokeMethod<bool>('isNonBluetoothRecordingRoute') ==
          true;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  static Future<PreparedRecordingSession?> prepareRecordingSession({
    required String path,
    required int generation,
    required int channelStart,
    required int channelCount,
  }) async {
    final raw = await _ch.invokeMethod<Object?>('prepareRecordingSession', {
      'path': path,
      'generation': generation,
      'channelStart': channelStart,
      'channelCount': channelCount,
    });
    final session = raw is Map
        ? PreparedRecordingSession.fromMap(
            raw,
            path: path,
            channelStart: channelStart,
            channelCount: channelCount,
          )
        : null;
    if (session == null && raw is Map && raw['token'] is String) {
      await _ch.invokeMethod<void>('releasePreparedRecording', {
        'token': raw['token'],
      });
    }
    if (session == null &&
        raw is Map &&
        raw['diagnosticCode'] == 'writer_prepare_failed') {
      throw PlatformException(
        code: 'writer_prepare_failed',
        message: 'Could not prepare temporary recording storage.',
      );
    }
    return session;
  }

  static Future<PreparedRecordingStartResult> activatePreparedRecording(
    PreparedRecordingSession session, {
    required String takeId,
    required PreparedRecordingTransport transport,
    required double positionSeconds,
  }) async {
    final raw = await _ch.invokeMethod<Object?>('activatePreparedRecording', {
      'token': session.token,
      'generation': session.generation,
      'takeId': takeId,
      'transportMode': transport.index,
      'positionSeconds': positionSeconds,
    });
    return raw is Map
        ? PreparedRecordingStartResult.fromMap(raw)
        : PreparedRecordingStartResult.failed;
  }

  static Future<void> releasePreparedRecording(
    PreparedRecordingSession session,
  ) =>
      _ch.invokeMethod<void>('releasePreparedRecording', {
        'token': session.token,
      });

  static Future<Map<String, dynamic>> getPreparedRecordingTiming() async =>
      Map<String, dynamic>.from(
        await _ch.invokeMethod<Map>('getPreparedRecordingTiming') ?? const {},
      );

  static Future<RecordingCaptureResult> stopRecording() async {
    try {
      final raw = await _ch.invokeMethod<Object?>('stopRecording');
      if (raw is Map) {
        return RecordingCaptureResult.fromMap(Map<String, dynamic>.from(raw));
      }
      return RecordingCaptureResult.failed;
    } on PlatformException catch (e) {
      _logError('stopRecording', e);
      return RecordingCaptureResult.failed;
    }
  }

  static Future<RecordingCaptureResult>
      stopRecordingWithoutPlaybackRestore() async {
    try {
      final raw = await _ch.invokeMethod<Object?>(
        'stopRecordingWithoutPlaybackRestore',
      );
      if (raw is Map) {
        return RecordingCaptureResult.fromMap(Map<String, dynamic>.from(raw));
      }
      return RecordingCaptureResult.failed;
    } on MissingPluginException {
      return stopRecording();
    } on PlatformException catch (e) {
      _logError('stopRecordingWithoutPlaybackRestore', e);
      return RecordingCaptureResult.failed;
    }
  }

  static Future<void> restoreBluetoothPlaybackAfterRecordingStop() async {
    try {
      await _ch.invokeMethod('restoreBluetoothPlaybackAfterRecordingStop');
    } on MissingPluginException {
      return;
    } on PlatformException catch (e) {
      _logError('restoreBluetoothPlaybackAfterRecordingStop', e);
    }
  }

  static Future<bool> isRecording() async {
    try {
      final res = await _ch.invokeMethod<bool>('isRecording');
      return res ?? false;
    } on PlatformException catch (e) {
      _logError('isRecording', e);
      return false;
    }
  }

  // ===============================
  // MASTER METER
  // ===============================
  static Future<void> setMasterMeterEnabled(bool enabled) async {
    try {
      await _ch.invokeMethod('setMasterMeterEnabled', {'enabled': enabled});
    } on PlatformException catch (e) {
      _logError('setMasterMeterEnabled', e);
    }
  }

  // returns [peakL, peakR, rmsL, rmsR]
  static Future<List<double>> getMasterMeterValues() async {
    try {
      final raw = await _ch.invokeMethod<List<dynamic>>('getMasterMeterValues');
      if (raw == null) return [0, 0, 0, 0];
      return raw.map((e) => (e as num).toDouble()).toList();
    } on PlatformException catch (e) {
      _logError('getMasterMeterValues', e);
      return [0, 0, 0, 0];
    }
  }

  static Future<bool> getMasterClipLatched() async {
    try {
      final v = await _ch.invokeMethod<bool>('getMasterClipLatched');
      return v ?? false;
    } on PlatformException catch (e) {
      _logError('getMasterClipLatched', e);
      return false;
    }
  }

  static Future<void> clearMasterClipLatched() async {
    try {
      await _ch.invokeMethod('clearMasterClipLatched');
    } on PlatformException catch (e) {
      _logError('clearMasterClipLatched', e);
    }
  }

// ===============================
// ROW METERS
// ===============================
  static Future<void> setRowMetersEnabled(bool enabled) async {
    try {
      await _ch.invokeMethod('setRowMetersEnabled', {'enabled': enabled});
    } on PlatformException catch (e) {
      _logError('setRowMetersEnabled', e);
    }
  }

// returns [peakL, peakR, rmsL, rmsR]
  static Future<List<double>> getRowMeterValues(int row) async {
    try {
      final raw = await _ch
          .invokeMethod<List<dynamic>>('getRowMeterValues', {'row': row});
      if (raw == null) return [0, 0, 0, 0];
      return raw.map((e) => (e as num).toDouble()).toList();
    } on PlatformException catch (e) {
      _logError('getRowMeterValues', e);
      return [0, 0, 0, 0];
    }
  }

  static Future<List<double>> getAllMeterValues() async {
    final dynamic res = await _ch.invokeMethod('getAllMeterValues');

    // Native should return List<num> (NSNumber in iOS)
    if (res is List) {
      return res.map((e) => (e as num).toDouble()).toList(growable: false);
    }

    return const <double>[];
  }

// ===============================
// COMPRESSOR METER STRIPS
// returns [inRmsL, inRmsR, grDb, outRmsL, outRmsR]
// ===============================
  static Future<List<double>> getClipCompressorMeter(
      int clip, int effect) async {
    try {
      final raw = await _ch.invokeMethod<List<dynamic>>(
        'getClipCompressorMeter',
        {'clip': clip, 'effect': effect},
      );
      if (raw == null) return [0, 0, 0, 0, 0];
      return raw.map((e) => (e as num).toDouble()).toList();
    } on PlatformException catch (e) {
      _logError('getClipCompressorMeter', e);
      return [0, 0, 0, 0, 0];
    }
  }

  static Future<List<double>> getRowCompressorMeter(int row, int effect) async {
    try {
      final raw = await _ch.invokeMethod<List<dynamic>>(
        'getRowCompressorMeter',
        {'row': row, 'effect': effect},
      );
      if (raw == null) return [0, 0, 0, 0, 0];
      return raw.map((e) => (e as num).toDouble()).toList();
    } on PlatformException catch (e) {
      _logError('getRowCompressorMeter', e);
      return [0, 0, 0, 0, 0];
    }
  }

  static Future<List<double>> getMasterCompressorMeter(int effect) async {
    try {
      final raw = await _ch.invokeMethod<List<dynamic>>(
        'getMasterCompressorMeter',
        {'effect': effect},
      );
      if (raw == null) return [0, 0, 0, 0, 0];
      return raw.map((e) => (e as num).toDouble()).toList();
    } on PlatformException catch (e) {
      _logError('getMasterCompressorMeter', e);
      return [0, 0, 0, 0, 0];
    }
  }

  static Future<double> getHostSampleRate() async {
    try {
      final sr = await _ch.invokeMethod<double>('getHostSampleRate');
      if (sr == null || sr <= 1000.0) return 44100.0;
      return sr;
    } on PlatformException catch (e) {
      _logError('getHostSampleRate', e);
      return 44100.0;
    }
  }

  static Future<List<double>> getRecentMasterWaveform({
    int sampleCount = 2048,
  }) async {
    try {
      final raw = await _ch.invokeMethod<List<dynamic>>(
        'getRecentMasterWaveform',
        {'sampleCount': sampleCount},
      );
      if (raw == null) return const <double>[];
      return raw.map((e) => (e as num).toDouble()).toList(growable: false);
    } on PlatformException catch (e) {
      _logError('getRecentMasterWaveform', e);
      return const <double>[];
    }
  }

  /// Returns interleaved post-master samples: L0, R0, L1, R1, ...
  static Future<List<double>> getRecentMasterStereoWaveform({
    int sampleCount = 2048,
  }) async {
    try {
      final raw = await _ch.invokeMethod<List<dynamic>>(
        'getRecentMasterStereoWaveform',
        {'sampleCount': sampleCount},
      );
      if (raw == null) return const <double>[];
      return raw.map((e) => (e as num).toDouble()).toList(growable: false);
    } on PlatformException catch (e) {
      _logError('getRecentMasterStereoWaveform', e);
      return const <double>[];
    }
  }

  static Future<List<double>> getRowEqWaveform(
    int row,
    int effect, {
    int sampleCount = 1024,
  }) async {
    try {
      final raw = await _ch.invokeMethod<List<dynamic>>(
        'getRowEqWaveform',
        {'row': row, 'effect': effect, 'sampleCount': sampleCount},
      );
      if (raw == null) return const <double>[];
      return raw.map((e) => (e as num).toDouble()).toList(growable: false);
    } on PlatformException catch (e) {
      _logError('getRowEqWaveform', e);
      return const <double>[];
    }
  }

  static Future<List<double>> getMasterEqWaveform(
    int effect, {
    int sampleCount = 1024,
  }) async {
    try {
      final raw = await _ch.invokeMethod<List<dynamic>>(
        'getMasterEqWaveform',
        {'effect': effect, 'sampleCount': sampleCount},
      );
      if (raw == null) return const <double>[];
      return raw.map((e) => (e as num).toDouble()).toList(growable: false);
    } on PlatformException catch (e) {
      _logError('getMasterEqWaveform', e);
      return const <double>[];
    }
  }

  static Future<List<double>> getRowStereoScope(
    int row,
    int effect, {
    int pointCount = 256,
  }) async {
    try {
      final raw = await _ch.invokeMethod<List<dynamic>>(
        'getRowStereoScope',
        {'row': row, 'effect': effect, 'pointCount': pointCount},
      );
      if (raw == null) return const <double>[];
      return raw.map((e) => (e as num).toDouble()).toList(growable: false);
    } on PlatformException catch (e) {
      _logError('getRowStereoScope', e);
      return const <double>[];
    }
  }

  static Future<List<double>> getMasterStereoScope(
    int effect, {
    int pointCount = 256,
  }) async {
    try {
      final raw = await _ch.invokeMethod<List<dynamic>>(
        'getMasterStereoScope',
        {'effect': effect, 'pointCount': pointCount},
      );
      if (raw == null) return const <double>[];
      return raw.map((e) => (e as num).toDouble()).toList(growable: false);
    } on PlatformException catch (e) {
      _logError('getMasterStereoScope', e);
      return const <double>[];
    }
  }

  static Future<List<double>> getRowShaperPreview(
    int row,
    int effect, {
    int pointCount = 192,
  }) async {
    try {
      final raw = await _ch.invokeMethod<List<dynamic>>(
        'getRowShaperPreview',
        {'row': row, 'effect': effect, 'pointCount': pointCount},
      );
      if (raw == null) return const <double>[];
      return raw.map((e) => (e as num).toDouble()).toList(growable: false);
    } on PlatformException catch (e) {
      _logError('getRowShaperPreview', e);
      return const <double>[];
    }
  }

  static Future<List<double>> getMasterShaperPreview(
    int effect, {
    int pointCount = 192,
  }) async {
    try {
      final raw = await _ch.invokeMethod<List<dynamic>>(
        'getMasterShaperPreview',
        {'effect': effect, 'pointCount': pointCount},
      );
      if (raw == null) return const <double>[];
      return raw.map((e) => (e as num).toDouble()).toList(growable: false);
    } on PlatformException catch (e) {
      _logError('getMasterShaperPreview', e);
      return const <double>[];
    }
  }

  static Future<List<double>> getRowDynamicSoftenerFrame(
    int row,
    int effect,
  ) async {
    try {
      final raw = await _ch.invokeMethod<List<dynamic>>(
        'getRowDynamicSoftenerFrame',
        {'row': row, 'effect': effect},
      );
      if (raw == null) return const <double>[];
      return raw.map((e) => (e as num).toDouble()).toList(growable: false);
    } on PlatformException catch (e) {
      _logError('getRowDynamicSoftenerFrame', e);
      return const <double>[];
    }
  }

  static Future<List<double>> getMasterDynamicSoftenerFrame(
    int effect,
  ) async {
    try {
      final raw = await _ch.invokeMethod<List<dynamic>>(
        'getMasterDynamicSoftenerFrame',
        {'effect': effect},
      );
      if (raw == null) return const <double>[];
      return raw.map((e) => (e as num).toDouble()).toList(growable: false);
    } on PlatformException catch (e) {
      _logError('getMasterDynamicSoftenerFrame', e);
      return const <double>[];
    }
  }

  static Future<List<double>> getRowTransientShaperVisual(
    int row,
    int effect, {
    int pointCount = 192,
  }) async {
    try {
      final raw = await _ch.invokeMethod<List<dynamic>>(
        'getRowTransientShaperVisual',
        {'row': row, 'effect': effect, 'pointCount': pointCount},
      );
      if (raw == null) return const <double>[];
      return raw.map((e) => (e as num).toDouble()).toList(growable: false);
    } on PlatformException catch (e) {
      _logError('getRowTransientShaperVisual', e);
      return const <double>[];
    }
  }

  static Future<List<double>> getMasterTransientShaperVisual(
    int effect, {
    int pointCount = 192,
  }) async {
    try {
      final raw = await _ch.invokeMethod<List<dynamic>>(
        'getMasterTransientShaperVisual',
        {'effect': effect, 'pointCount': pointCount},
      );
      if (raw == null) return const <double>[];
      return raw.map((e) => (e as num).toDouble()).toList(growable: false);
    } on PlatformException catch (e) {
      _logError('getMasterTransientShaperVisual', e);
      return const <double>[];
    }
  }
}
