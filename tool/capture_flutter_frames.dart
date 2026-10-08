// Read-only profile-build diagnostics. Does not change application settings.
// Standalone tooling uses vm_service supplied transitively by Flutter's test SDK.
// ignore_for_file: depend_on_referenced_packages
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:vm_service/vm_service.dart';
import 'package:vm_service/vm_service_io.dart';

Future<void> main(List<String> args) async {
  if (args.length < 3) {
    throw ArgumentError('Usage: <VM websocket> <seconds> <output.json>');
  }
  final service = await vmServiceConnectUri(args[0]);
  final frames = <Map<String, dynamic>>[];
  final sub = service.onExtensionEvent.listen((event) {
    if (event.extensionKind == 'Flutter.Frame') {
      frames.add(Map<String, dynamic>.from(event.extensionData!.data));
    }
  });
  await service.streamListen('Extension');
  final vm = await service.getVM();
  final isolate = vm.isolates!.firstWhere((i) => i.name == 'main');
  final glass = <Object>[];
  Future<Object?> valueOf(dynamic value) async {
    if (value is! InstanceRef) return value.toString();
    if (value.valueAsString != null) return value.valueAsString;
    if ([
      'GlassQuality',
      'AdaptivePhase',
      'GlassQualityChangeReason',
    ].contains(value.classRef?.name)) {
      final obj = await service.getObject(isolate.id!, value.id!) as Instance;
      return {
        for (final field in obj.fields ?? <BoundField>[])
          field.decl!.name!: (field.value as InstanceRef).valueAsString,
      };
    }
    return value.classRef?.name;
  }

  try {
    final allocations = await service.getAllocationProfile(isolate.id!);
    for (final member in allocations.members ?? <ClassHeapStats>[]) {
      if (member.classRef?.name != 'GlassQualityAdapter') continue;
      final instances = await service.getInstances(
        isolate.id!,
        member.classRef!.id!,
        4,
      );
      for (final ref in instances.instances ?? <ObjRef>[]) {
        final object =
            await service.getObject(isolate.id!, ref.id!) as Instance;
        final fields = <String, Object?>{};
        for (final field in object.fields ?? <BoundField>[]) {
          fields[field.decl!.name!] = await valueOf(field.value);
        }
        glass.add(fields);
      }
    }
  } catch (e) {
    glass.add({'inspectionUnavailable': e.toString()});
  }
  if (args.length > 3) {
    const adb = '/Users/freedom764/Library/Android/sdk/platform-tools/adb';
    Future<void> input(List<String> command) async {
      final result = await Process.run(adb, [
        '-s',
        'R3CW10N7ZHJ',
        'shell',
        'input',
        ...command,
      ]);
      if (result.exitCode != 0) throw StateError('${result.stderr}');
    }

    final x = {
      'home': '190',
      'demos': '425',
      'library': '1000',
      'account': '1250',
    }[args[3]];
    if (x == null) throw ArgumentError('Unknown page ${args[3]}');
    await input(['tap', x, '2880']);
    await Future<void>.delayed(const Duration(seconds: 3));
    frames.clear();
    stdout.writeln('SCROLLING ${args[3]}');
    for (var i = 0; i < 14; i++) {
      final down = i % 8 < 4;
      await input([
        'swipe',
        '720',
        down ? '2200' : '850',
        '720',
        down ? '850' : '2200',
        '650',
      ]);
      await Future<void>.delayed(const Duration(milliseconds: 150));
    }
    await Future<void>.delayed(const Duration(seconds: 1));
  } else {
    stdout.writeln('READY: capturing ${args[1]} seconds');
    await Future<void>.delayed(Duration(seconds: int.parse(args[1])));
  }
  await sub.cancel();
  await service.dispose();
  Map<String, Object?> stats(String key) {
    final samples =
        frames.map((f) => (f[key] as num).toDouble() / 1000).toList()..sort();
    double? percentile(double p) =>
        samples.isEmpty ? null : samples[((samples.length - 1) * p).round()];
    return {
      'p50Ms': percentile(.5),
      'p95Ms': percentile(.95),
      'maxMs': samples.isEmpty ? null : samples.last,
      'over8_33Ms': samples.where((v) => v > 1000 / 120).length,
      'over16_67Ms': samples.where((v) => v > 1000 / 60).length,
    };
  }

  final result = {
    'capturedUtc': DateTime.now().toUtc().toIso8601String(),
    'frameCount': frames.length,
    'build': stats('build'),
    'raster': stats('raster'),
    'elapsed': stats('elapsed'),
    'vsyncOverhead': stats('vsyncOverhead'),
    'glassAdapter': glass,
    'frames': frames,
  };
  await File(args[2])
      .writeAsString(const JsonEncoder.withIndent('  ').convert(result));
  stdout.writeln(jsonEncode({...result}..remove('frames')));
}
