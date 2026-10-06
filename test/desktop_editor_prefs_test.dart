import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:mixroom/helpers/desktop_editor_prefs.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  group('DesktopPluginPrefs', () {
    test('round-trips cached plugin catalog', () {
      const prefs = DesktopPluginPrefs(
        favoritePluginIds: <String>{'hosted:vst3:/plugin-a.vst3'},
        hiddenPluginIds: <String>{'hosted:vst3:/plugin-b.vst3'},
        scanPaths: <String>['/Library/Audio/Plug-Ins/VST3'],
        cachedPlugins: <Map<String, dynamic>>[
          <String, dynamic>{
            'id': 'hosted:vst3:/plugin-a.vst3',
            'name': 'Plugin A',
            'format': 'VST3',
            'manufacturer': 'Acme',
            'category': 'effect',
            'isInstrument': false,
            'favorite': true,
            'hidden': false,
          },
          <String, dynamic>{
            'id': 'audiounit:instrument',
            'name': 'Instrument',
            'format': 'AudioUnit',
            'category': 'instrument',
            'isInstrument': true,
          },
        ],
        lastRescanAtMs: 1234,
      );

      final restored = DesktopPluginPrefs.fromJson(prefs.toJson());

      expect(restored.favoritePluginIds, prefs.favoritePluginIds);
      expect(restored.hiddenPluginIds, prefs.hiddenPluginIds);
      expect(restored.scanPaths, prefs.scanPaths);
      expect(restored.lastRescanAtMs, 1234);
      expect(restored.cachedPlugins, hasLength(2));
      expect(restored.cachedPlugins.first['name'], 'Plugin A');
      expect(restored.cachedPlugins.last['isInstrument'], isTrue);
    });

    test('drops malformed cached plugin entries', () {
      final restored = DesktopPluginPrefs.fromJson(
        <String, dynamic>{
          'favoritePluginIds': <String>[],
          'hiddenPluginIds': <String>[],
          'scanPaths': <String>[],
          'cachedPlugins': <Object?>[
            <String, dynamic>{'id': 'valid', 'name': 'Valid'},
            <String, dynamic>{'id': 'missing-name'},
            <String, dynamic>{'name': 'Missing ID'},
          ],
        },
      );

      expect(restored.cachedPlugins, hasLength(1));
      expect(restored.cachedPlugins.single['id'], 'valid');
    });
  });

  group('device plugin catalog', () {
    DesktopPluginPrefs catalog({
      required List<Map<String, dynamic>> plugins,
      Set<String> favorites = const <String>{},
      List<String> scanPaths = const <String>[],
      int? lastRescanAtMs,
    }) {
      return DesktopPluginPrefs(
        favoritePluginIds: favorites,
        hiddenPluginIds: const <String>{},
        scanPaths: scanPaths,
        cachedPlugins: plugins,
        lastRescanAtMs: lastRescanAtMs,
      );
    }

    Map<String, dynamic> plugin(String id, String name) {
      return <String, dynamic>{'id': id, 'name': name, 'format': 'VST3'};
    }

    test('the same scan is shared by every account', () async {
      await DesktopEditorPrefs.savePluginPrefs(
        'user-a',
        catalog(
          plugins: <Map<String, dynamic>>[
            plugin('a', 'Plugin A'),
            plugin('b', 'Plugin B'),
          ],
          favorites: <String>{'a'},
          scanPaths: <String>['/Library/Audio/Plug-Ins/VST3'],
          lastRescanAtMs: 50,
        ),
      );
      await DesktopEditorPrefs.savePluginPrefs(
        'user-b',
        catalog(
          plugins: const <Map<String, dynamic>>[],
          favorites: <String>{'b'},
        ),
      );

      final accountA = await DesktopEditorPrefs.loadPluginPrefs('user-a');
      final accountB = await DesktopEditorPrefs.loadPluginPrefs('user-b');

      expect(accountA.cachedPlugins, hasLength(2));
      expect(accountB.cachedPlugins, hasLength(2));
      expect(accountA.favoritePluginIds, <String>{'a'});
      expect(accountB.favoritePluginIds, <String>{'b'});
      expect(accountB.scanPaths, <String>['/Library/Audio/Plug-Ins/VST3']);
    });

    test('an empty save does not wipe a stored list', () async {
      await DesktopEditorPrefs.savePluginPrefs(
        'user-a',
        catalog(
          plugins: <Map<String, dynamic>>[
            plugin('a', 'Plugin A'),
            plugin('b', 'Plugin B'),
          ],
          favorites: <String>{'a'},
        ),
      );

      await DesktopEditorPrefs.savePluginPrefs(
        'user-a',
        catalog(
          plugins: const <Map<String, dynamic>>[],
          favorites: <String>{'kept'},
        ),
      );

      final loaded = await DesktopEditorPrefs.loadPluginPrefs('user-a');
      expect(loaded.cachedPlugins, hasLength(2));
      expect(loaded.favoritePluginIds, <String>{'kept'});
    });

    test('an empty finished scan does not beat an older plugin list', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'mixroom.desktop.plugins.v1.user-a': jsonEncode(<String, dynamic>{
          'favoritePluginIds': <String>[],
          'hiddenPluginIds': <String>[],
          'scanPaths': <String>[],
          'cachedPlugins': const <Object>[],
          'lastRescanAtMs': 10,
        }),
        'mixroom.desktop.plugins.v1.user-b': jsonEncode(<String, dynamic>{
          'favoritePluginIds': <String>[],
          'hiddenPluginIds': <String>[],
          'scanPaths': <String>[],
          'cachedPlugins': <Map<String, dynamic>>[
            plugin('au', 'Vital'),
            plugin('vst3', 'Vital'),
          ],
        }),
      });

      final loaded = await DesktopEditorPrefs.loadPluginPrefs('user-a');
      expect(loaded.cachedPlugins, hasLength(2));
      expect(
        loaded.cachedPlugins.map((plugin) => plugin['id']),
        containsAll(<String>['au', 'vst3']),
      );
    });

    test('hidden plug-ins stay on the account that hid them', () async {
      await DesktopEditorPrefs.savePluginPrefs(
        'user-a',
        DesktopPluginPrefs(
          favoritePluginIds: const <String>{},
          hiddenPluginIds: const <String>{'secret'},
          scanPaths: const <String>[],
          cachedPlugins: <Map<String, dynamic>>[plugin('secret', 'Secret')],
          lastRescanAtMs: 12,
        ),
      );
      await DesktopEditorPrefs.savePluginPrefs(
        'user-b',
        catalog(plugins: const <Map<String, dynamic>>[]),
      );

      final accountA = await DesktopEditorPrefs.loadPluginPrefs('user-a');
      final accountB = await DesktopEditorPrefs.loadPluginPrefs('user-b');
      expect(accountA.hiddenPluginIds, <String>{'secret'});
      expect(accountB.hiddenPluginIds, isEmpty);
      expect(accountA.cachedPlugins, hasLength(1));
      expect(accountB.cachedPlugins, hasLength(1));
    });

    test('a real empty rescan can replace the stored list', () async {
      await DesktopEditorPrefs.savePluginPrefs(
        'user-a',
        catalog(
          plugins: <Map<String, dynamic>>[plugin('a', 'Plugin A')],
          lastRescanAtMs: 20,
        ),
      );

      await DesktopEditorPrefs.savePluginPrefs(
        'user-a',
        catalog(
          plugins: const <Map<String, dynamic>>[],
          lastRescanAtMs: 30,
        ),
        allowEmptyCatalog: true,
      );

      final loaded = await DesktopEditorPrefs.loadPluginPrefs('user-a');
      expect(loaded.cachedPlugins, isEmpty);
      expect(loaded.lastRescanAtMs, 30);
    });

    test('an older account list is copied onto the device', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'mixroom.desktop.plugins.v1.user-a': jsonEncode(<String, dynamic>{
          'favoritePluginIds': <String>['a'],
          'hiddenPluginIds': <String>[],
          'scanPaths': <String>['/Library/Audio/Plug-Ins/VST3'],
          'cachedPlugins': <Map<String, dynamic>>[
            plugin('a', 'Plugin A'),
            plugin('b', 'Plugin B'),
          ],
          'lastRescanAtMs': 80,
        }),
        'mixroom.desktop.plugins.v1.user-b': jsonEncode(<String, dynamic>{
          'favoritePluginIds': <String>[],
          'hiddenPluginIds': <String>[],
          'scanPaths': <String>[],
          'cachedPlugins': <Map<String, dynamic>>[plugin('c', 'Plugin C')],
        }),
      });

      final loaded = await DesktopEditorPrefs.loadPluginPrefs('user-c');
      expect(loaded.cachedPlugins, hasLength(2));
      expect(loaded.favoritePluginIds, isEmpty);
      expect(loaded.scanPaths, <String>['/Library/Audio/Plug-Ins/VST3']);
      expect(loaded.lastRescanAtMs, 80);

      final otherAccount = await DesktopEditorPrefs.loadPluginPrefs('user-d');
      expect(otherAccount.cachedPlugins, hasLength(2));
    });
  });

  group('plugin scan save', () {
    final shown = <Map<String, dynamic>>[
      <String, dynamic>{'id': 'au-1', 'name': 'Filter'},
    ];
    final engine = <Map<String, dynamic>>[
      <String, dynamic>{'id': 'vst3-1', 'name': 'Vital'},
    ];

    test('an engine list replaces the list shown during the scan', () {
      expect(
        resolveScannedPluginCatalog(
          enginePlugins: engine,
          shownPlugins: shown,
          progressReportedPlugins: true,
          lookedAtCandidates: true,
        ),
        engine,
      );
    });

    test('an empty engine reply keeps plug-ins the scan already showed', () {
      expect(
        resolveScannedPluginCatalog(
          enginePlugins: const <Map<String, dynamic>>[],
          shownPlugins: shown,
          progressReportedPlugins: true,
          lookedAtCandidates: true,
        ),
        shown,
      );
      expect(
        shouldRecordPluginRescan(
          forceRescan: true,
          savedPlugins: true,
          lookedAtCandidates: true,
          progressReportedPlugins: true,
        ),
        isTrue,
      );
    });

    test('a failed call does not wipe a saved list', () {
      expect(
        resolveScannedPluginCatalog(
          enginePlugins: const <Map<String, dynamic>>[],
          shownPlugins: shown,
          progressReportedPlugins: false,
          lookedAtCandidates: false,
        ),
        shown,
      );
      expect(
        shouldRecordPluginRescan(
          forceRescan: true,
          savedPlugins: true,
          lookedAtCandidates: false,
          progressReportedPlugins: false,
        ),
        isTrue,
      );
    });

    test('a finished scan that found nothing clears the list', () {
      expect(
        resolveScannedPluginCatalog(
          enginePlugins: const <Map<String, dynamic>>[],
          shownPlugins: shown,
          progressReportedPlugins: false,
          lookedAtCandidates: true,
        ),
        isEmpty,
      );
      expect(
        shouldRecordPluginRescan(
          forceRescan: true,
          savedPlugins: false,
          lookedAtCandidates: true,
          progressReportedPlugins: false,
        ),
        isTrue,
      );
    });
  });
}
