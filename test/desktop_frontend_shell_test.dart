import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_svg/flutter_svg.dart';

import 'support/control_finders.dart';

import 'package:mixroom/helpers/auth_service.dart';
import 'package:mixroom/l10n/l10n.dart';
import 'package:mixroom/providers/locale_provider.dart';
import 'package:mixroom/screens/login.dart';
import 'package:mixroom/widgets/app_shell_figma.dart';
import 'package:mixroom/widgets/auth_figma_shell.dart';
import 'package:mixroom/helpers/platform_capabilities.dart';
import 'package:provider/provider.dart';
import 'package:provider/single_child_widget.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  testWidgets('desktop sign-in keeps native SSO controls and fits', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    PlatformCapabilities.debugResetForCurrentPlatform();
    try {
      await _pumpDesktopApp(
        tester,
        providers: [
          ChangeNotifierProvider<AuthService>(
            create: (_) => AuthService(restoreSessionOnInit: false),
          ),
        ],
        child: const LoginScreen(),
      );

      expect(find.byType(MixroomBrandLockup), findsOneWidget);
      for (final label in [
        'Continue with Google',
        'Continue with Apple',
        'Continue with Kakao',
      ]) {
        expect(
          find.byWidgetPredicate(
            (widget) =>
                widget is MixroomSocialIconButton &&
                widget.semanticLabel == label,
          ),
          findsOneWidget,
        );
      }
      expect(find.text('Or continue with'), findsOneWidget);
      expect(find.text('Create account'), findsOneWidget);

      final background = tester.widget<Image>(
        find
            .descendant(
              of: find.byType(MixroomAuthBackground),
              matching: find.byType(Image),
            )
            .first,
      );
      expect(
        (background.image as AssetImage).assetName,
        kMixroomDesktopAuthBackgroundAsset,
      );
      expect(background.fit, BoxFit.cover);

      expect(tester.takeException(), isNull);
    } finally {
      debugDefaultTargetPlatformOverride = null;
      PlatformCapabilities.debugResetForCurrentPlatform();
    }
  });

  testWidgets('desktop shell titlebar and rail align without home particles', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    try {
      await _pumpDesktopApp(
        tester,
        child: Stack(
          fit: StackFit.expand,
          children: [
            const MixroomShellBackground(),
            const Positioned(
              left: 0,
              right: 0,
              top: 0,
              child: MixroomDesktopTitleBar(),
            ),
            Positioned(
              left: 10,
              top: kMixroomDesktopTitleBarHeight + 12,
              bottom: 18,
              child: MixroomMainSideRail(
                selectedTab: MixroomMainTab.projects,
                onTabSelected: (_) {},
                onAddTap: () {},
              ),
            ),
          ],
        ),
      );

      expect(find.byType(MixroomDesktopTitleBar), findsOneWidget);
      expect(controlWithLabel('Home'), findsOneWidget);
      expect(controlWithLabel('Platform'), findsNothing);
      expect(controlWithLabel('Demos'), findsOneWidget);
      expect(controlWithLabel('Projects'), findsOneWidget);
      expect(controlWithLabel('Account'), findsOneWidget);
      expect(controlWithLabel('New Project'), findsOneWidget);

      final orderedControls = [
        'Home',
        'Demos',
        'Projects',
        'Account',
      ].map((label) => tester.getRect(controlWithLabel(label))).toList();
      for (var i = 1; i < orderedControls.length; i++) {
        expect(
          orderedControls[i].top,
          greaterThan(orderedControls[i - 1].bottom),
        );
        expect(
          orderedControls[i].center.dx,
          closeTo(orderedControls.first.center.dx, 0.1),
        );
      }
      final demoIcon = find.descendant(
        of: controlWithLabel('Demos'),
        matching: find.byType(SvgPicture),
      );
      expect(
        (tester.widget<SvgPicture>(demoIcon).bytesLoader as SvgAssetLoader)
            .assetName,
        kMixroomShellPlatformAsset,
      );
      expect(
        tester.getCenter(demoIcon),
        tester.getCenter(controlWithLabel('Demos')),
      );

      expect(
        tester.getSize(find.byType(MixroomDesktopTitleBar)).height,
        kMixroomDesktopTitleBarHeight,
      );
      expect(
        tester.getSize(find.byType(MixroomMainSideRail)).width,
        kMixroomDesktopRailWidth,
      );

      expect(find.byType(MixroomShellBackground), findsOneWidget);
      final railRect = tester.getRect(find.byType(MixroomMainSideRail));
      expect(railRect.top, greaterThanOrEqualTo(kMixroomDesktopTitleBarHeight));
      expect(railRect.bottom, lessThanOrEqualTo(788));
      final createRect = tester.getRect(controlWithLabel('New Project'));
      expect(createRect.bottom, closeTo(railRect.bottom - 26, 0.1));
      expect(createRect.top, greaterThan(orderedControls.last.bottom));
      expect(
        createRect.center.dx,
        closeTo(orderedControls.first.center.dx, 0.1),
      );

      expect(tester.takeException(), isNull);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('mobile dock retains the platform tab', (tester) async {
    MixroomMainTab? selectedTab;
    await _pumpDesktopApp(
      tester,
      child: MixroomMainBottomDock(
        selectedTab: MixroomMainTab.home,
        onTabSelected: (tab) => selectedTab = tab,
        onAddTap: () {},
      ),
    );

    await tester.tap(find.byType(MixroomShellRoundButton).at(1));

    expect(selectedTab, MixroomMainTab.platform);
    expect(tester.takeException(), isNull);
  });
}

Future<void> _pumpDesktopApp(
  WidgetTester tester, {
  required Widget child,
  List<SingleChildWidget> providers = const [],
}) async {
  await tester.binding.setSurfaceSize(const Size(1360, 788));
  addTearDown(() async {
    await tester.binding.setSurfaceSize(null);
  });

  final localeProvider = LocaleProvider();
  addTearDown(localeProvider.dispose);

  await tester.pumpWidget(
    MultiProvider(
      providers: [
        ChangeNotifierProvider<LocaleProvider>.value(value: localeProvider),
        ...providers,
      ],
      child: Consumer<LocaleProvider>(
        builder: (context, provider, _) {
          return MaterialApp(
            locale: L10n.resolveSupportedLocale(provider.locale),
            supportedLocales: L10n.supportedLocales,
            localizationsDelegates: const <LocalizationsDelegate<dynamic>>[
              GlobalMaterialLocalizations.delegate,
              GlobalWidgetsLocalizations.delegate,
              GlobalCupertinoLocalizations.delegate,
            ],
            home: Scaffold(body: TickerMode(enabled: false, child: child)),
          );
        },
      ),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 100));
}
