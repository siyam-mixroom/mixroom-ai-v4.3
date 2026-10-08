import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:mixroom/helpers/app_user_service.dart';
import 'package:mixroom/helpers/auth_service.dart';
import 'package:mixroom/helpers/platform_capabilities.dart';
import 'package:mixroom/l10n/l10n.dart';
import 'package:mixroom/models/auth_user_profile.dart';
import 'package:mixroom/providers/locale_provider.dart';
import 'package:mixroom/screens/login.dart';
import 'package:mixroom/widgets/app_shell_figma.dart';
import 'package:mixroom/widgets/auth_figma_shell.dart';
import 'package:mixroom/widgets/email_verification_sheet.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Auth extends AuthService {
  _Auth() : super(restoreSessionOnInit: false);
  bool busy = false;
  bool activeSession = false;
  bool pendingVerification = false;
  AuthSocialAccountConflictException? conflict;
  int signIns = 0;
  int googleSignIns = 0;
  int confirmations = 0;
  int signupResends = 0;
  int accountResends = 0;
  String? confirmedEmail;
  String? confirmedCode;
  String? confirmedPassword;

  @override
  bool get isBusy => busy;
  @override
  bool get hasActiveSessionTokens => activeSession;
  @override
  bool get hasPendingEmailVerification => pendingVerification;
  @override
  AuthUserProfile? get currentUser => pendingVerification
      ? AuthUserProfile(
          userId: 'auth-glass-test',
          email: 'test@example.invalid',
          displayName: 'Test',
          provider: AuthProviderType.email,
          emailVerified: false,
          createdAt: DateTime.utc(2026),
        )
      : null;

  @override
  Future<void> signInWithEmail({
    required String email,
    required String password,
  }) async {
    signIns++;
  }

  @override
  Future<void> signInWithGoogle() async {
    googleSignIns++;
    if (conflict != null && googleSignIns == 1) throw conflict!;
  }

  @override
  Future<void> confirmEmailSignUp({
    required String email,
    required String code,
    String? passwordToSignIn,
  }) async {
    confirmations++;
    confirmedEmail = email;
    confirmedCode = code;
    confirmedPassword = passwordToSignIn;
  }

  @override
  Future<void> resendSignUpCode({
    required String email,
    String? localeCode,
  }) async {
    signupResends++;
  }

  @override
  Future<void> resendEmailVerification({String? localeCode}) async {
    accountResends++;
  }
}

Future<_Auth> _host(
  WidgetTester tester, {
  TargetPlatform platform = TargetPlatform.iOS,
  Size size = const Size(390, 844),
  double scale = 1,
  double keyboard = 0,
  bool reduced = false,
  _Auth? auth,
  bool verification = false,
}) async {
  SharedPreferences.setMockInitialValues({});
  debugDefaultTargetPlatformOverride = platform;
  PlatformCapabilities.debugResetForCurrentPlatform();
  await tester.binding.setSurfaceSize(size);
  final service = auth ?? _Auth();
  final locale = LocaleProvider();
  final appUser = AppUserService();
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox.shrink());
    service.dispose();
    locale.dispose();
    appUser.dispose();
    await tester.binding.setSurfaceSize(null);
    debugDefaultTargetPlatformOverride = null;
    PlatformCapabilities.debugResetForCurrentPlatform();
  });
  await tester.pumpWidget(
    MultiProvider(
      providers: [
        ChangeNotifierProvider<AuthService>.value(value: service),
        ChangeNotifierProvider<LocaleProvider>.value(value: locale),
        ChangeNotifierProvider<AppUserService>.value(value: appUser),
      ],
      child: MaterialApp(
        theme: ThemeData(fontFamily: 'Pretendard'),
        locale: const Locale('en'),
        supportedLocales: L10n.supportedLocales,
        localizationsDelegates: const [
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            textScaler: TextScaler.linear(scale),
            viewInsets: EdgeInsets.only(bottom: keyboard),
            disableAnimations: reduced,
          ),
          child: child!,
        ),
        home: verification
            ? Scaffold(
                body: Builder(
                  builder: (context) => TextButton(
                    onPressed: () => showEmailVerificationSheet(
                      context,
                      auth: service,
                      initialEmail: 'test@example.invalid',
                    ),
                    child: const Text('Open verification'),
                  ),
                ),
              )
            : const LoginScreen(),
      ),
    ),
  );
  await tester.pumpAndSettle();
  if (verification) {
    await tester.tap(find.text('Open verification'));
    await tester.pumpAndSettle();
  }
  return service;
}

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Finder _signIn() => find.byWidgetPredicate(
  (widget) => widget is MixroomGlassPillButton && widget.label == 'Sign In',
);
Finder _verificationAction() => find.descendant(
  of: find.byType(EmailVerificationSheet),
  matching: find.byType(GlassButton),
);

Future<_Auth> _conflict(
  WidgetTester tester, {
  AuthProviderType existing = AuthProviderType.email,
  bool verification = true,
  bool reset = true,
  double scale = 1,
  double keyboard = 0,
}) async {
  final auth = _Auth()
    ..pendingVerification = verification
    ..conflict = AuthSocialAccountConflictException(
      email: 'test@example.invalid',
      provider: AuthProviderType.google,
      existingProvider: existing,
      verificationRequired: verification,
      passwordResetAvailable: reset,
      message: 'Use your existing account.',
    );
  await _host(tester, auth: auth, scale: scale, keyboard: keyboard);
  await _tap(
    tester,
    find.byWidgetPredicate(
      (widget) =>
          widget is MixroomSocialIconButton &&
          widget.semanticLabel == 'Continue with Google',
    ),
  );
  expect(find.text('Account already exists'), findsOneWidget);
  return auth;
}

void _testWidgets(String description, WidgetTesterCallback body) {
  testWidgets(description, (tester) async {
    try {
      await body(tester);
    } finally {
      debugDefaultTargetPlatformOverride = null;
      PlatformCapabilities.debugResetForCurrentPlatform();
    }
  });
}

void main() {
  for (final layout in [
    (TargetPlatform.iOS, const Size(390, 844), 'iPhone'),
    (TargetPlatform.android, const Size(390, 844), 'Android phone'),
    (TargetPlatform.iOS, const Size(768, 1024), 'portrait tablet'),
    (TargetPlatform.iOS, const Size(1024, 768), 'landscape tablet'),
    (TargetPlatform.macOS, const Size(1360, 788), 'desktop'),
  ]) {
    _testWidgets(
      '${layout.$3} Sign In uses the shared glass at its original size',
      (tester) async {
        await _host(tester, platform: layout.$1, size: layout.$2);
        final signIn = _signIn();
        expect(signIn, findsOneWidget);
        expect(find.byType(MixroomPillButton), findsNothing);
        final glass = tester.widget<GlassButton>(
          find.descendant(of: signIn, matching: find.byType(GlassButton)),
        );
        expect(glass.quality, GlassQuality.standard);
        expect(glass.settings?.glassColor, kMixroomAuthButtonGlassTint);
        expect(glass.enabled, isTrue);
        expect(tester.getSize(signIn), const Size(124, 48));
        expect(tester.takeException(), isNull);
      },
    );
  }

  _testWidgets(
    'Sign In preserves validation, callbacks and busy restrictions',
    (tester) async {
      final auth = await _host(tester);
      await _tap(tester, _signIn());
      expect(auth.signIns, 0);
      expect(
        find.text('Please enter a valid email or username.'),
        findsOneWidget,
      );
      final fields = find.descendant(
        of: find.byType(MixroomSignInFieldsCard),
        matching: find.byType(TextField),
      );
      await tester.enterText(fields.at(0), 'test@example.invalid');
      await tester.enterText(fields.at(1), 'test-password');
      await _tap(tester, _signIn());
      expect(auth.signIns, 1);
      auth.busy = true;
      auth.notifyListeners();
      await tester.pump();
      final busyButton = find.byWidgetPredicate(
        (widget) => widget is MixroomGlassPillButton && widget.busy,
      );
      final glass = tester.widget<GlassButton>(
        find.descendant(of: busyButton, matching: find.byType(GlassButton)),
      );
      expect(glass.enabled, isFalse);
      glass.onTap();
      await tester.pump();
      expect(auth.signIns, 1);
      auth.busy = false;
      auth.notifyListeners();
      await tester.pumpAndSettle();
    },
  );

  _testWidgets(
    'verification uses shared glass, validates and preserves visibility',
    (tester) async {
      final auth = await _host(tester, verification: true);
      expect(find.byType(MixroomFeedbackSurface), findsOneWidget);
      final surface = tester.widget<MixroomFeedbackSurface>(
        find.byType(MixroomFeedbackSurface),
      );
      expect(surface.color, kMixroomFeedbackTint);
      final action = tester.widget<GlassButton>(_verificationAction());
      expect(action.quality, GlassQuality.standard);
      expect(action.settings?.glassColor, kMixroomFeedbackPrimaryTint);
      expect(tester.getSize(_verificationAction()).height, 50);
      final fields = find.byType(TextField);
      expect(fields, findsNWidgets(3));
      expect(tester.widget<TextField>(fields.last).obscureText, isTrue);
      await tester.tap(find.byIcon(Icons.visibility_off_rounded));
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(fields.last).obscureText, isFalse);
      await _tap(tester, find.text('Verify Email'));
      expect(auth.confirmations, 0);
      expect(find.text('Enter the verification code.'), findsOneWidget);
      await tester.enterText(fields.at(1), '123456');
      await _tap(tester, find.text('Verify Email'));
      expect(auth.confirmations, 0);
      expect(
        find.textContaining('Enter your password so Mixroom'),
        findsOneWidget,
      );
      await _tap(tester, find.text('Cancel'));
      expect(find.byType(EmailVerificationSheet), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  _testWidgets(
    'verification forwards credentials once and dismisses on success',
    (tester) async {
      final auth = await _host(tester, verification: true);
      final fields = find.byType(TextField);
      await tester.enterText(fields.at(1), '123456');
      await tester.enterText(fields.at(2), 'test-password');
      await _tap(tester, find.text('Verify Email'));
      expect(auth.confirmations, 1);
      expect(auth.confirmedEmail, 'test@example.invalid');
      expect(auth.confirmedCode, '123456');
      expect(auth.confirmedPassword, 'test-password');
      expect(find.byType(EmailVerificationSheet), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  _testWidgets(
    'verification disables busy actions and respects reduced motion',
    (tester) async {
      final auth = await _host(tester, verification: true, reduced: true);
      auth.busy = true;
      auth.notifyListeners();
      await tester.pump();
      final action = tester.widget<GlassButton>(_verificationAction());
      expect(action.enabled, isFalse);
      expect(action.interactionScale, 1);
      expect(action.stretch, 0);
      action.onTap();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      for (final label in ['Cancel', 'Resend code']) {
        final textButton = tester.widget<TextButton>(
          find.widgetWithText(TextButton, label),
        );
        expect(textButton.onPressed, isNull);
        expect(
          textButton.style!.foregroundColor!.resolve({WidgetState.disabled}),
          const Color(0x61F4F4F4),
        );
      }
      expect(auth.confirmations, 0);
      expect(auth.signupResends, 0);
      expect(auth.accountResends, 0);
      auth.busy = false;
      auth.notifyListeners();
      await tester.pumpAndSettle();
      await _tap(tester, find.text('Cancel'));
    },
  );

  for (final pending in [false, true]) {
    _testWidgets('verification retains resend routing (pending=$pending)', (
      tester,
    ) async {
      final auth = _Auth()..pendingVerification = pending;
      await _host(tester, auth: auth, verification: true);
      await _tap(tester, find.text('Resend code'));
      expect(auth.accountResends, pending ? 1 : 0);
      expect(auth.signupResends, pending ? 0 : 1);
      await _tap(tester, find.text('Cancel'));
    });
  }

  _testWidgets('existing-session verification retains its two-field flow', (
    tester,
  ) async {
    final auth = _Auth()..activeSession = true;
    await _host(tester, auth: auth, verification: true);
    expect(find.byType(TextField), findsNWidgets(2));
    await tester.enterText(find.byType(TextField).last, '123456');
    await _tap(tester, find.text('Verify Email'));
    expect(auth.confirmations, 1);
    expect(auth.confirmedPassword, isEmpty);
  });

  _testWidgets('verification scrolls above keyboard at 200% text', (
    tester,
  ) async {
    await _host(
      tester,
      verification: true,
      scale: 2,
      keyboard: 260,
      size: const Size(390, 700),
    );
    await _tap(tester, find.text('Verify Email'));
    expect(find.text('Enter the verification code.'), findsOneWidget);
    await _tap(tester, find.text('Cancel'));
    expect(find.byType(EmailVerificationSheet), findsNothing);
    expect(tester.takeException(), isNull);
  });

  _testWidgets(
    'conflict uses shared glass and retains all conditional actions',
    (tester) async {
      final auth = await _conflict(tester);
      expect(find.byType(MixroomFeedbackSurface), findsOneWidget);
      expect(find.byType(MixroomFeedbackAction), findsNWidgets(3));
      expect(find.text('Verify Email'), findsOneWidget);
      expect(find.text('Forgot Password'), findsOneWidget);
      await _tap(tester, find.text('Use Email Sign-In'));
      expect(find.text('Account already exists'), findsNothing);
      final card = tester.widget<MixroomSignInFieldsCard>(
        find.byType(MixroomSignInFieldsCard),
      );
      expect(card.emailController.text, 'test@example.invalid');
      expect(card.passwordController.text, isEmpty);
      expect(auth.googleSignIns, 1);
      expect(auth.signIns, 0);
      expect(tester.takeException(), isNull);
    },
  );

  _testWidgets('conflict Verify Email opens the verification sheet', (
    tester,
  ) async {
    await _conflict(tester);
    await _tap(tester, find.text('Verify Email'));
    expect(find.text('Account already exists'), findsNothing);
    expect(find.byType(EmailVerificationSheet), findsOneWidget);
    await _tap(tester, find.text('Cancel'));
    expect(tester.takeException(), isNull);
  });

  _testWidgets('conflict password reset opens the existing reset workflow', (
    tester,
  ) async {
    await _conflict(tester);
    await _tap(tester, find.text('Forgot Password'));
    expect(find.text('Account already exists'), findsNothing);
    expect(find.text('Reset your password'), findsOneWidget);
    expect(find.text('Send Reset Code'), findsOneWidget);
    await _tap(tester, find.text('Cancel'));
    expect(tester.takeException(), isNull);
  });

  _testWidgets(
    'provider-specific conflict retains its original provider action',
    (tester) async {
      final auth = await _conflict(
        tester,
        existing: AuthProviderType.google,
        verification: false,
        reset: false,
      );
      expect(find.byType(MixroomFeedbackAction), findsOneWidget);
      expect(find.text('Verify Email'), findsNothing);
      expect(find.text('Forgot Password'), findsNothing);
      await _tap(tester, find.text('Use Google Sign-In'));
      expect(auth.googleSignIns, 2);
      expect(find.text('Account already exists'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  _testWidgets('conflict Close remains reachable at 200% with keyboard', (
    tester,
  ) async {
    final auth = await _conflict(tester, scale: 2, keyboard: 260);
    await _tap(tester, find.text('Close'));
    expect(find.text('Account already exists'), findsNothing);
    expect(auth.googleSignIns, 1);
    expect(tester.takeException(), isNull);
  });
}
