import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final delegate = File('ios/Runner/AppDelegate.swift').readAsStringSync();
  final editor = File('lib/screens/audio_editor.dart').readAsStringSync();

  test('implicit engine binds custom channels using its own registry', () {
    final startup = delegate.substring(
      delegate.indexOf('func didInitializeImplicitFlutterEngine('),
      delegate.indexOf(
        'override func application(',
        delegate.indexOf('func didInitializeImplicitFlutterEngine('),
      ),
    );
    expect(startup, contains('register(with: engineBridge.pluginRegistry)'));
    expect(
      startup,
      contains('bindChannelsIfNeeded(registry: engineBridge.pluginRegistry)'),
    );
    expect(startup, isNot(contains('bindChannelsIfNeeded()')));
  });

  test('all custom channels share one guarded registration', () {
    final binding = delegate.substring(
      delegate.indexOf('private func bindChannelsIfNeeded('),
      delegate.indexOf('private func openSavedExport('),
    );
    expect(binding, contains('registry: FlutterPluginRegistry? = nil'));
    expect(binding, contains('(registry ?? self).registrar('));
    expect(
      binding.indexOf('if channelsInitialized { return }'),
      lessThan(binding.indexOf('.registrar(')),
    );
    expect(binding, contains('let messenger = registrar.messenger()'));
    expect(
      RegExp(r'binaryMessenger: messenger').allMatches(binding),
      hasLength(5),
    );
    for (final channel in [
      'channelName',
      '"mixroom/haptics"',
      '"mixroom/edge_gestures"',
      '"mixroom/saved_exports"',
      '"mixroom/sample_browser_access"',
    ]) {
      expect(binding, contains('name: $channel'));
    }
    expect(binding.trim(), endsWith('channelsInitialized = true\n  }'));
    // Incoming files/invites can still retry registration before engine startup.
    expect(
      delegate,
      contains(
        'private func deliverPath(_ path: String) {\n'
        '    bindChannelsIfNeeded()',
      ),
    );
    expect(
      delegate,
      contains(
        'private func deliverURL(_ url: String) {\n'
        '    bindChannelsIfNeeded()',
      ),
    );
  });

  test(
    'editor still enables edge priority on entry and restores it on exit',
    () {
      expect(editor, contains('_setIOSSystemGestureDeferral(true)'));
      expect(editor, contains('_setIOSSystemGestureDeferral(false)'));
      expect(
        delegate,
        contains(
          'EdgeDeferringFlutterViewController.defersSystemEdges = enabled',
        ),
      );
      expect(
        delegate,
        contains(
          'currentEdgeDeferringFlutterViewController()?.refreshSystemGestureDeferral()',
        ),
      );
    },
  );
}
