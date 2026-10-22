import 'dart:async';

import 'package:flutter/material.dart';
import 'package:mixroom/models/auth_user_profile.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mixroom/helpers/auth_service.dart';
import 'package:mixroom/l10n/l10n.dart';
import 'package:mixroom/providers/locale_provider.dart';
import 'package:mixroom/screens/login.dart';
import 'package:mixroom/widgets/app_shell_figma.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _ResetAuth extends AuthService {
  _ResetAuth() : super(restoreSessionOnInit: false);
  int requests = 0;
  int confirmations = 0;
  bool busy = false;
  int signOuts = 0;
  int generation = 0;
  @override
  int get sessionGeneration => generation;
  AuthUserProfile? user;
  Completer<void>? confirmation;
  @override
  AuthUserProfile? get signedInUser => user;
  @override
  Future<void> signOut() async {
    signOuts++;
    user = null;
  }

  @override
  bool get isBusy => busy;
  @override
  Future<void> requestPasswordReset({
    required String email,
    String? localeCode,
  }) async {
    requests++;
  }

  @override
  Future<void> confirmPasswordReset({
    required String email,
    required String code,
    required String newPassword,
  }) async {
    confirmations++;
    await confirmation?.future;
  }
}

void main() {
  Future<_ResetAuth> open(
    WidgetTester tester, {
    double scale = 1,
    double keyboard = 0,
    bool reducedMotion = false,
  }) async {
    SharedPreferences.setMockInitialValues({});
    await tester.binding.setSurfaceSize(const Size(402, 700));
    final auth = _ResetAuth();
    final locale = LocaleProvider();
    addTearDown(() async {
      await tester.binding.setSurfaceSize(null);
      auth.dispose();
      locale.dispose();
    });
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<AuthService>.value(value: auth),
          ChangeNotifierProvider<LocaleProvider>.value(value: locale),
        ],
        child: MaterialApp(
          theme: ThemeData(fontFamily: 'Pretendard'),
          supportedLocales: L10n.supportedLocales,
          localizationsDelegates: const [
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(
              disableAnimations: reducedMotion,
              textScaler: TextScaler.linear(scale),
              viewInsets: EdgeInsets.only(bottom: keyboard),
            ),
            child: child!,
          ),
          home: const LoginScreen(),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 200));
    await tester.ensureVisible(find.text('Forgot password?'));
    await tester.tap(find.text('Forgot password?'));
    await tester.pumpAndSettle();
    return auth;
  }

  for (final outcome in ['open', 'dismissed', 'account switched']) {
    final dismiss = outcome == 'dismissed';
    testWidgets(
      'social password setup signs out after success after $outcome',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        final auth = _ResetAuth()
          ..user = AuthUserProfile(
            userId: 'social-owner',
            email: 'owner@example.com',
            displayName: 'Owner',
            provider: AuthProviderType.google,
            emailVerified: true,
            createdAt: DateTime(2026),
          );
        final locale = LocaleProvider();
        addTearDown(auth.dispose);
        addTearDown(locale.dispose);
        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider<AuthService>.value(value: auth),
              ChangeNotifierProvider<LocaleProvider>.value(value: locale),
            ],
            child: MaterialApp(
              home: Scaffold(
                body: Builder(
                  builder: (context) => TextButton(
                    onPressed: () => showSetPasswordSheet(
                      context,
                      auth: auth,
                      email: 'owner@example.com',
                    ),
                    child: const Text('Set password'),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('Set password'));
        await tester.pumpAndSettle();
        expect(
          tester.widget<TextField>(find.byType(TextField).first).readOnly,
          isTrue,
        );
        await tester.tap(find.text('Send Reset Code'));
        await tester.pumpAndSettle();
        final fields = find.byType(TextField);
        await tester.enterText(fields.at(1), '654321');
        await tester.enterText(fields.at(2), 'CorrectHorseBatteryStaple1!');
        await tester.enterText(fields.at(3), 'CorrectHorseBatteryStaple1!');
        auth.confirmation = Completer<void>();
        await tester.ensureVisible(find.text('Update Password'));
        await tester.tap(find.text('Update Password'));
        await tester.pump();
        expect(auth.confirmations, 1);
        if (dismiss) {
          await tester.tapAt(const Offset(10, 10));
          await tester.pumpAndSettle();
        }
        if (outcome == 'account switched') {
          auth.generation++;
          auth.user = auth.user!.copyWith(
            userId: 'different-owner',
            email: 'different@example.com',
          );
        }
        auth.confirmation!.complete();
        await tester.pumpAndSettle();
        expect(auth.signOuts, outcome == 'account switched' ? 0 : 1);
        if (outcome == 'account switched') {
          expect(auth.user!.userId, 'different-owner');
          expect(find.byType(TextField), findsNWidgets(4));
          await tester.pumpWidget(const SizedBox.shrink());
        } else {
          expect(find.byType(TextField), findsNothing);
        }
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('auth layout suppresses movement for reduced motion', (
    tester,
  ) async {
    await open(tester, reducedMotion: true, keyboard: 200);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    final login = find.byType(LoginScreen);
    for (final padding in tester.widgetList<AnimatedPadding>(
      find.descendant(of: login, matching: find.byType(AnimatedPadding)),
    )) {
      expect(padding.duration, Duration.zero);
    }
    for (final size in tester.widgetList<AnimatedSize>(
      find.descendant(of: login, matching: find.byType(AnimatedSize)),
    )) {
      expect(size.duration, Duration.zero);
    }
    await tester.ensureVisible(find.text('Create account'));
    await tester.tap(find.text('Create account'));
    await tester.pumpAndSettle();
    expect(find.text('Next'), findsOneWidget);
    for (final switcher in tester.widgetList<AnimatedSwitcher>(
      find.descendant(of: login, matching: find.byType(AnimatedSwitcher)),
    )) {
      expect(switcher.duration, Duration.zero);
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'reset uses shared glass, validates locally, and Cancel dismisses',
    (tester) async {
      final auth = await open(tester);
      expect(find.byType(MixroomFeedbackSurface), findsOneWidget);
      await tester.tap(find.text('Send Reset Code'));
      await tester.pumpAndSettle();
      expect(auth.requests, 0);
      expect(find.text('Enter a valid email address.'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(find.text('Reset your password'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('reset secondary actions use feedback foreground in both steps', (
    tester,
  ) async {
    final auth = await open(tester);
    void checkAction(String label, {bool disabled = false}) {
      final button = tester.widget<TextButton>(
        find.widgetWithText(TextButton, label),
      );
      expect(
        button.style?.foregroundColor?.resolve({
          if (disabled) WidgetState.disabled,
        }),
        disabled ? const Color(0x61F4F4F4) : const Color(0xFFF4F4F4),
      );
    }

    checkAction('Cancel');
    final sheet = find.byType(MixroomFeedbackSurface);
    await tester.enterText(
      find.descendant(of: sheet, matching: find.byType(TextField)).first,
      'preview@example.invalid',
    );
    await tester.tap(find.text('Send Reset Code'));
    await tester.pumpAndSettle();
    expect(auth.requests, 1);
    checkAction('Cancel');
    checkAction('Resend code');
    auth.busy = true;
    auth.notifyListeners();
    await tester.pump();
    checkAction('Cancel', disabled: true);
    checkAction('Resend code', disabled: true);
    auth.busy = false;
    auth.notifyListeners();
    await tester.pump();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
  });

  testWidgets(
    'busy reset cannot submit again through pointer or keyboard callbacks',
    (tester) async {
      final auth = await open(tester);
      auth.busy = true;
      auth.notifyListeners();
      await tester.pump();
      final action = tester.widget<MixroomFeedbackAction>(
        find.byType(MixroomFeedbackAction),
      );
      action.onPressed();
      await tester.pump();
      expect(auth.requests, 0);
      expect(auth.confirmations, 0);
      final cancel = tester.widget<TextButton>(
        find.widgetWithText(TextButton, 'Cancel'),
      );
      expect(cancel.onPressed, isNull);
      auth.busy = false;
      auth.notifyListeners();
      await tester.pump();
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
    },
  );

  testWidgets(
    'confirmation fields and final actions stay reachable at 200% with keyboard',
    (tester) async {
      final auth = await open(tester, scale: 2, keyboard: 260);
      final sheet = find.byType(MixroomFeedbackSurface);
      await tester.enterText(
        find.descendant(of: sheet, matching: find.byType(TextField)).first,
        'preview@example.invalid',
      );
      await tester.ensureVisible(find.text('Send Reset Code'));
      await tester.tap(find.text('Send Reset Code'));
      await tester.pumpAndSettle();
      expect(auth.requests, 1);
      expect(
        find.descendant(of: sheet, matching: find.byType(TextField)),
        findsNWidgets(4),
      );
      await tester.ensureVisible(find.text('Update Password'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Update Password'));
      await tester.pumpAndSettle();
      expect(auth.confirmations, 0);
      await tester.ensureVisible(find.text('Cancel'));
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(find.text('Enter verification code'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
}
