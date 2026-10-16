import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/services.dart';
import 'package:mixroom/helpers/desktop_editor_prefs.dart';
import 'package:mixroom/helpers/sample_browser_roots.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('persistent folder access', () {
    const channel = MethodChannel('mixroom/sample_browser_access');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    tearDown(() => messenger.setMockMethodCallHandler(channel, null));

    test('legacy path-only records do not require a native bookmark', () async {
      const entry = SampleBrowserRootAccess(path: '/samples');
      expect(await SampleBrowserAccess.restore(entry), same(entry));
    });

    test(
      'invalid, denied, unavailable, and malformed restores are failures',
      () async {
        const entry = SampleBrowserRootAccess(
          path: '/samples',
          persistentToken: 'old',
        );
        for (final code in ['bad_token', 'access_denied', 'restore_failed']) {
          messenger.setMockMethodCallHandler(
            channel,
            (_) async => throw PlatformException(code: code),
          );
          expect(await SampleBrowserAccess.restore(entry), isNull);
        }
        messenger.setMockMethodCallHandler(channel, (_) async => null);
        expect(await SampleBrowserAccess.restore(entry), isNull);
        messenger.setMockMethodCallHandler(channel, null);
        expect(await SampleBrowserAccess.restore(entry), isNull);
      },
    );

    test(
      'restored paths retain tokens when native response omits them',
      () async {
        messenger.setMockMethodCallHandler(
          channel,
          (_) async => {'path': '/moved'},
        );
        final restored = await SampleBrowserAccess.restore(
          const SampleBrowserRootAccess(path: '/old', persistentToken: 'saved'),
        );
        expect(restored!.path, '/moved');
        expect(restored.persistentToken, 'saved');
      },
    );

    test(
      'replacement removes the obsolete path and deduplicates the new path',
      () {
        final next = replaceSampleBrowserRootAccess(
          const [
            SampleBrowserRootAccess(path: '/old', persistentToken: 'old'),
            SampleBrowserRootAccess(path: '/keep', persistentToken: 'shared'),
            SampleBrowserRootAccess(
              path: '/moved',
              persistentToken: 'duplicate',
            ),
          ],
          originalPath: '/old',
          replacement: const SampleBrowserRootAccess(
            path: '/moved',
            persistentToken: 'renewed',
          ),
        );
        expect(next.map((e) => e.path), ['/moved', '/keep']);
        expect(next.first.persistentToken, 'renewed');
        expect(next.last.persistentToken, 'shared');
      },
    );

    test('path-only reselection preserves an existing token', () {
      final next = replaceSampleBrowserRootAccess(
        const [
          SampleBrowserRootAccess(path: '/samples', persistentToken: 'saved'),
        ],
        originalPath: '/samples',
        replacement: const SampleBrowserRootAccess(path: '/samples'),
      );
      expect(next.single.persistentToken, 'saved');
    });

    test(
      'mobile and desktop access records remain isolated per account',
      () async {
        SharedPreferences.setMockInitialValues({
          'mobile_sample_browser_roots_v1:legacy': ['/legacy'],
          'mixroom.desktop.sample_roots.v1.legacy': ['/legacy'],
        });
        const access = [
          SampleBrowserRootAccess(path: '/samples', persistentToken: 'saved'),
        ];
        await MobileSampleBrowserPrefs.saveSampleBrowserAccess('a', access);
        await DesktopEditorPrefs.saveSampleBrowserAccess('a', access);
        expect(
          (await MobileSampleBrowserPrefs.loadSampleBrowserAccess('a'))
              .single
              .persistentToken,
          'saved',
        );
        expect(
          (await DesktopEditorPrefs.loadSampleBrowserAccess('a'))
              .single
              .persistentToken,
          'saved',
        );
        expect(
          await MobileSampleBrowserPrefs.loadSampleBrowserAccess('b'),
          isEmpty,
        );
        expect(await DesktopEditorPrefs.loadSampleBrowserAccess('b'), isEmpty);
        expect(
          (await MobileSampleBrowserPrefs.loadSampleBrowserAccess('legacy'))
              .single
              .path,
          '/legacy',
        );
        expect(
          (await DesktopEditorPrefs.loadSampleBrowserAccess('legacy'))
              .single
              .path,
          '/legacy',
        );
      },
    );
  });

  group('SampleBrowserRootDefaults', () {
    test('orders computed roots before persisted user roots', () {
      final roots = SampleBrowserRootDefaults.orderedRoots(
        bundledRoots: const <String>[
          '/packs/drums',
          '/packs/drums',
          '/packs/keys',
        ],
        projectAudioRoot: '/projects/song/audio',
        userDropRoot: '/documents/Mixroom Samples',
        userRoots: const <String>[
          '/documents/Mixroom Samples',
          '/samples/user',
          '/projects/song/audio',
        ],
      );

      expect(roots, const <String>[
        '/packs/drums',
        '/packs/keys',
        '/projects/song/audio',
        '/documents/Mixroom Samples',
        '/samples/user',
      ]);
    });

    test('marks project audio and app sample folder as fixed roots', () {
      final fixed = SampleBrowserRootDefaults.fixedRoots(
        projectAudioRoot: '/projects/song/audio',
        userDropRoot: '/documents/Mixroom Samples',
      );

      expect(
        fixed,
        containsAll(<String>[
          '/projects/song/audio',
          '/documents/Mixroom Samples',
        ]),
      );
    });

    test('persists only user-added roots', () {
      final persistable = SampleBrowserRootDefaults.persistableUserRoots(
        roots: const <String>[
          '/packs/drums',
          '/projects/song/audio',
          '/samples/user',
          '/samples/user',
          '/documents/Mixroom Samples',
          '/samples/second',
        ],
        nonPersistedRoots: const <String>[
          '/packs/drums',
          '/projects/song/audio',
          '/documents/Mixroom Samples',
        ],
      );

      expect(persistable, const <String>['/samples/user', '/samples/second']);
    });

    test('detects Android shared storage roots', () {
      expect(
        SampleBrowserRootDefaults.isAndroidSharedStoragePath(
          '/storage/emulated/0/Music',
        ),
        isTrue,
      );
      expect(
        SampleBrowserRootDefaults.isAndroidSharedStoragePath(
          '/sdcard/Download',
        ),
        isTrue,
      );
      expect(
        SampleBrowserRootDefaults.isAndroidSharedStoragePath(
          '/storage/ABCD-1234',
        ),
        isTrue,
      );
      expect(
        SampleBrowserRootDefaults.isAndroidSharedStoragePath(
          '/data/user/0/com.mixroom.mixroomapp/app_flutter/project/audio',
        ),
        isFalse,
      );
    });
  });

  group('MobileSampleBrowserPrefs', () {
    setUp(() {
      SharedPreferences.setMockInitialValues(<String, Object>{});
    });

    test('round-trips roots per user', () async {
      await MobileSampleBrowserPrefs.saveSampleBrowserRoots(
        'user-a',
        const <String>['/samples/user', '/samples/user', '  /samples/second  '],
      );
      await MobileSampleBrowserPrefs.saveSampleBrowserRoots(
        'user-b',
        const <String>['/samples/other'],
      );

      expect(
        await MobileSampleBrowserPrefs.loadSampleBrowserRoots('user-a'),
        const <String>['/samples/user', '/samples/second'],
      );
      expect(
        await MobileSampleBrowserPrefs.loadSampleBrowserRoots('user-b'),
        const <String>['/samples/other'],
      );
    });
  });
}
