import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mixroom/helpers/auth_service.dart';
import 'package:mixroom/helpers/platform_capabilities.dart';
import 'package:mixroom/l10n/l10n.dart';
import 'package:mixroom/providers/locale_provider.dart';
import 'package:mixroom/screens/login.dart';
import 'package:mixroom/widgets/auth_figma_shell.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('desktop credentials panel is centered like the Figma frame', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    PlatformCapabilities.debugResetForCurrentPlatform();
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await tester.binding.setSurfaceSize(const Size(1387, 969));

    final localeProvider = LocaleProvider();
    final authService = AuthService(restoreSessionOnInit: false);
    addTearDown(() async {
      await tester.binding.setSurfaceSize(null);
      localeProvider.dispose();
      authService.dispose();
      debugDefaultTargetPlatformOverride = null;
      PlatformCapabilities.debugResetForCurrentPlatform();
    });

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<LocaleProvider>.value(value: localeProvider),
          ChangeNotifierProvider<AuthService>.value(value: authService),
        ],
        child: MaterialApp(
          theme: ThemeData(fontFamily: 'Pretendard'),
          locale: const Locale('en'),
          supportedLocales: L10n.supportedLocales,
          localizationsDelegates: const <LocalizationsDelegate<dynamic>>[
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          home: const MediaQuery(
            data: MediaQueryData(size: Size(1387, 969)),
            child: LoginScreen(),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    final screenCenter = tester.getCenter(find.byType(LoginScreen));
    final credentialsCenter = tester.getCenter(
      find.byType(MixroomSignInFieldsCard),
    );
    expect(credentialsCenter.dx, closeTo(screenCenter.dx, 1));
    expect(credentialsCenter.dy - 22, closeTo(screenCenter.dy, 1));

    final scrollView = tester.widget<SingleChildScrollView>(
      find.byType(SingleChildScrollView),
    );
    expect(scrollView.physics, isA<ClampingScrollPhysics>());
    final scrollable = tester.state<ScrollableState>(
      find
          .descendant(
            of: find.byType(SingleChildScrollView),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    expect(scrollable.position.maxScrollExtent, 0);

    final signInButton = find.ancestor(
      of: find.text('Sign In'),
      matching: find.byType(MixroomGlassPillButton),
    );
    final forgotPassword = find.text('Forgot password?');
    final orContinue = find.text('Or continue with');
    final socialButtons = find.byType(MixroomSocialIconButton);
    final signInRect = tester.getRect(signInButton);
    final forgotPasswordRect = tester.getRect(forgotPassword);
    final orContinueRect = tester.getRect(orContinue);
    final firstSocialRect = tester.getRect(socialButtons.first);
    expect(
      <double>[
        signInRect.top - forgotPasswordRect.center.dy,
        orContinueRect.center.dy - signInRect.bottom,
        firstSocialRect.top - orContinueRect.center.dy,
      ],
      <double>[37, 37, 17],
    );

    // The normal full-size screen has no scroll range. A compact window gains
    // only the extent its measured content needs, and validation increases
    // that range so the lower actions remain reachable.
    await tester.binding.setSurfaceSize(const Size(1180, 720));
    await tester.pump();
    final compactExtent = scrollable.position.maxScrollExtent;
    expect(compactExtent, greaterThan(0));

    tester.widget<MixroomGlassPillButton>(signInButton).onTap!();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 220));
    expect(
      find.text('Please enter a valid email or username.'),
      findsOneWidget,
    );
    expect(scrollable.position.maxScrollExtent, greaterThan(compactExtent));

    scrollable.position.jumpTo(scrollable.position.maxScrollExtent);
    await tester.pump();
    final createAccountButton = find.byWidgetPredicate(
      (widget) =>
          widget is MixroomGlassPillButton && widget.label == 'Create account',
    );
    final viewportBottom = tester.getRect(find.byType(LoginScreen)).bottom;
    final createAccountBottom = tester.getRect(createAccountButton).bottom;
    expect(viewportBottom - createAccountBottom, closeTo(36, 1));

    expect(tester.takeException(), isNull);
    debugDefaultTargetPlatformOverride = null;
    PlatformCapabilities.debugResetForCurrentPlatform();
  });
}
