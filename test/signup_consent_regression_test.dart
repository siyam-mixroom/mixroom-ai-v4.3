import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import 'support/control_finders.dart';

import 'package:mixroom/helpers/app_user_service.dart';
import 'package:mixroom/helpers/auth_service.dart';
import 'package:mixroom/helpers/platform_capabilities.dart';
import 'package:mixroom/l10n/l10n.dart';
import 'package:mixroom/models/app_user_models.dart';
import 'package:mixroom/models/auth_user_profile.dart';
import 'package:mixroom/providers/locale_provider.dart';
import 'package:mixroom/screens/auth_gate.dart';
import 'package:mixroom/widgets/auth_figma_shell.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Auth extends AuthService {
  _Auth(this.user) : super(restoreSessionOnInit: false);
  final AuthUserProfile user;
  @override
  bool get isSignedIn => true;
  @override
  bool get hasActiveSessionTokens => true;
  @override
  AuthUserProfile get signedInUser => user;
}

class _AppUser extends AppUserService {
  _AppUser(this.profile);
  AppUserSnapshot profile;
  final stagedNewsletter = <bool>[];
  final completedNewsletter = <bool>[];
  Completer<void>? pending;
  bool fail = false;
  bool loading = false;
  @override
  AppUserSnapshot get current => profile;
  @override
  bool get isLoading => loading;
  @override
  bool get isInitialized => true;
  @override
  bool get supportsRemoteProfileEdits => true;
  @override
  bool get hasPendingSignupProfileSync => false;
  @override
  bool get isResolvingPostSignIn => false;
  @override
  void bindAuth(AuthService auth) {}
  @override
  Future<void> stageSignupConsents({
    required String email,
    String? username,
    String? displayName,
    String? givenName,
    String? familyName,
    String? birthdate,
    String? musicProfile,
    String? bio,
    required bool newsletterOptIn,
    String? localeCode,
    bool syncImmediately = true,
  }) async {
    stagedNewsletter.add(newsletterOptIn);
  }

  @override
  Future<void> completeSignupProfile({
    required String email,
    String? username,
    String? displayName,
    String? givenName,
    String? familyName,
    String? birthdate,
    String? musicProfile,
    String? bio,
    required bool newsletterOptIn,
    String? localeCode,
  }) async {
    completedNewsletter.add(newsletterOptIn);
    if (pending != null) await pending!.future;
    if (fail) throw StateError('Could not save profile. Please retry.');
    // Keep the gate mounted: integration into SignedInShell is covered elsewhere.
  }
}

Finder get _done => find.byWidgetPredicate(
  (widget) => widget is MixroomGlassPillButton && widget.label == 'Done',
);
Finder get _terms => find.byWidgetPredicate(
  (widget) => widget is MixroomAuthConsentRow && widget.richLabel != null,
);
Finder get _newsletter => find.byWidgetPredicate(
  (widget) =>
      widget is MixroomAuthConsentRow &&
      widget.label == 'I agree to receive marketing and promotional material.',
);

Future<_AppUser> _pump(
  WidgetTester tester, {
  AuthProviderType provider = AuthProviderType.google,
  TargetPlatform platform = TargetPlatform.android,
  Size size = const Size(390, 844),
  bool accepted = false,
  bool newsletter = false,
  double scale = 1,
  double keyboard = 0,
}) async {
  SharedPreferences.setMockInitialValues({});
  debugDefaultTargetPlatformOverride = platform;
  PlatformCapabilities.debugResetForCurrentPlatform();
  await tester.binding.setSurfaceSize(size);
  addTearDown(() async {
    debugDefaultTargetPlatformOverride = null;
    PlatformCapabilities.debugResetForCurrentPlatform();
    await tester.binding.setSurfaceSize(null);
  });
  final user = AuthUserProfile(
    userId: 'consent-test',
    email: 'test@example.com',
    displayName: 'Test User',
    provider: provider,
    emailVerified: true,
    createdAt: DateTime.utc(2026, 10, 5),
  );
  final profile = AppUserSnapshot.fromJson({
    ...AppUserSnapshot.fromAuthUser(user).toJson(),
    'username': 'test_user',
    'music_profile': 'producer',
    'newsletter_opt_in': newsletter,
    if (accepted) ...{
      'accepted_terms_version': 'existing',
      'accepted_privacy_version': 'existing',
      'accepted_at': '2026-10-01T00:00:00Z',
    },
  });
  final locale = LocaleProvider();
  final auth = _Auth(user);
  final appUser = _AppUser(profile);
  addTearDown(locale.dispose);
  addTearDown(auth.dispose);
  addTearDown(appUser.dispose);
  await tester.pumpWidget(
    MultiProvider(
      providers: [
        ChangeNotifierProvider<LocaleProvider>.value(value: locale),
        ChangeNotifierProvider<AuthService>.value(value: auth),
        ChangeNotifierProvider<AppUserService>.value(value: appUser),
      ],
      child: MaterialApp(
        locale: const Locale('en'),
        supportedLocales: L10n.supportedLocales,
        localizationsDelegates: const [
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            size: size,
            textScaler: TextScaler.linear(scale),
            viewInsets: EdgeInsets.only(bottom: keyboard),
            disableAnimations: true,
          ),
          child: child!,
        ),
        home: const AuthGate(),
      ),
    ),
  );
  await tester.pumpAndSettle();
  expect(find.byKey(const ValueKey('required_profile')), findsOneWidget);
  return appUser;
}

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

void _testWidgets(
  String description,
  Future<void> Function(WidgetTester) body,
) {
  testWidgets(description, (tester) async {
    try {
      await body(tester);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      debugDefaultTargetPlatformOverride = null;
      PlatformCapabilities.debugResetForCurrentPlatform();
    }
  });
}

void main() {
  for (final layout in [
    (TargetPlatform.macOS, const Size(1180, 720)),
    (TargetPlatform.iOS, const Size(1024, 768)),
  ]) {
    _testWidgets(
      'music-profile menu preserves selection and keyboard dismissal: $layout',
      (tester) async {
        final appUser = await _pump(
          tester,
          platform: layout.$1,
          size: layout.$2,
        );
        final menuFinder = find.byWidgetPredicate(
          (widget) => widget is GlassMenu && widget.menuWidth == 348,
        );
        final trigger = find.descendant(
          of: menuFinder,
          matching: find.byType(InkWell),
        );
        await tester.ensureVisible(menuFinder);
        await tester.pumpAndSettle();
        expect(trigger, findsOneWidget);
        final focus = Focus.of(
          tester.element(
            find.descendant(of: trigger, matching: find.text('Producer')),
          ),
        );
        focus.requestFocus();
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        expect(find.byType(GlassMenuItem), findsWidgets);
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(find.byType(GlassMenuItem), findsNothing);
        expect(focus.hasFocus, isTrue);
        await _tap(tester, menuFinder);
        expect(find.byType(GlassMenuItem), findsWidgets);
        await _tap(
          tester,
          find.byWidgetPredicate(
            (widget) => widget is GlassMenuItem && widget.title == 'Artist',
          ),
        );
        expect(find.byType(GlassMenuItem), findsNothing);
        expect(find.text('Artist'), findsOneWidget);
        expect(appUser.stagedNewsletter, isEmpty);
        expect(appUser.completedNewsletter, isEmpty);
        appUser.loading = true;
        appUser.notifyListeners();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(tester.widget<InkWell>(trigger).onTap, isNull);
        appUser.loading = false;
        appUser.notifyListeners();
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      },
    );
  }
  for (final provider in AuthProviderType.values) {
    for (final platform in [
      TargetPlatform.android,
      TargetPlatform.iOS,
      TargetPlatform.macOS,
    ]) {
      _testWidgets('$provider on $platform requires explicit consent', (
        tester,
      ) async {
        final appUser = await _pump(
          tester,
          provider: provider,
          platform: platform,
          size: platform == TargetPlatform.macOS
              ? const Size(1180, 720)
              : const Size(390, 844),
        );
        expect(_terms, findsOneWidget);
        expect(tester.widget<MixroomAuthConsentRow>(_terms).value, isFalse);
        expect(
          tester.widget<MixroomAuthConsentRow>(_newsletter).value,
          isFalse,
        );
        if (platform == TargetPlatform.macOS) {
          final back = tester.getRect(find.byType(MixroomAuthBackCircleButton));
          final language = tester.getRect(controlWithLabel('Language'));
          expect(back.top, mixroomAuthCornerControlTopInset());
          expect(back.center.dy, language.center.dy);
        }
        await _tap(tester, _done);
        expect(
          find.text('Please agree to the Terms of Service and Privacy Policy.'),
          findsOneWidget,
        );
        expect(appUser.stagedNewsletter, isEmpty);
        expect(appUser.completedNewsletter, isEmpty);
        await _tap(tester, _terms);
        await _tap(tester, _done);
        expect(appUser.stagedNewsletter, [false]);
        expect(appUser.completedNewsletter, [false]);
        expect(tester.takeException(), isNull);
      });
    }
  }
  for (final newsletter in [false, true]) {
    _testWidgets(
      'accepted email account preserves newsletter=$newsletter without duplicate consent',
      (tester) async {
        final appUser = await _pump(
          tester,
          provider: AuthProviderType.email,
          accepted: true,
          newsletter: newsletter,
        );
        expect(_terms, findsNothing);
        expect(_newsletter, findsNothing);
        await _tap(tester, _done);
        expect(appUser.stagedNewsletter, [newsletter]);
        expect(appUser.completedNewsletter, [newsletter]);
      },
    );
  }
  for (final layout in [
    (TargetPlatform.android, const Size(390, 844)),
    (TargetPlatform.iOS, const Size(1024, 768)),
    (TargetPlatform.macOS, const Size(1180, 720)),
  ]) {
    _testWidgets(
      'username generator is restored below profile fields: $layout',
      (tester) async {
        final appUser = await _pump(
          tester,
          platform: layout.$1,
          size: layout.$2,
        );
        final generate = find.ancestor(
          of: find.text('Generate username'),
          matching: find.byWidgetPredicate((widget) => widget is TextButton),
        );
        expect(generate, findsOneWidget);
        final fields = find.byType(MixroomGlassTextFieldRow);
        final username = tester.widget<MixroomGlassTextFieldRow>(fields.first);
        final birthday = tester.widget<MixroomGlassTextFieldRow>(fields.at(1));
        final originalBirthday = birthday.controller.text;
        expect(
          tester.getRect(generate).top,
          greaterThan(tester.getRect(fields.at(1)).bottom),
        );
        expect(
          tester.getRect(generate).right,
          closeTo(
            tester.getRect(find.byType(MixroomGlassPanel).first).right,
            1,
          ),
        );
        await _tap(tester, generate);
        expect(
          username.controller.text,
          matches(RegExp(r'^mixroom-user\d{9}$')),
        );
        expect(birthday.controller.text, originalBirthday);
        expect(appUser.stagedNewsletter, isEmpty);
        expect(appUser.completedNewsletter, isEmpty);
        appUser.loading = true;
        appUser.notifyListeners();
        // Busy state contains an indeterminate spinner; inspect the settled
        // transition without waiting for that deliberately continuous animation.
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
        expect(tester.widget<TextButton>(generate).onPressed, isNull);
        appUser.loading = false;
        appUser.notifyListeners();
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      },
    );
  }
  _testWidgets(
    'consent supports keyboard and newsletter remains optional after retry',
    (tester) async {
      final appUser = await _pump(tester);
      appUser.fail = true;
      await _tap(tester, _newsletter);
      await _tap(tester, _terms);
      await _tap(tester, _done);
      expect(
        find.text('Could not save profile. Please retry.'),
        findsOneWidget,
      );
      expect(appUser.completedNewsletter, [true]);
      appUser.fail = false;
      await _tap(tester, _newsletter);
      await tester.ensureVisible(_done);
      await tester.pumpAndSettle();
      final focus = tester
          .widget<Focus>(
            find.descendant(of: _done, matching: find.byType(Focus)).last,
          )
          .focusNode!;
      focus.requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(appUser.completedNewsletter, [true, false]);
    },
  );
  _testWidgets('in-flight completion disables repeat submission', (
    tester,
  ) async {
    final appUser = await _pump(tester);
    await _tap(tester, _terms);
    appUser.pending = Completer<void>();
    await tester.ensureVisible(_done);
    await tester.pumpAndSettle();
    final submit = tester.widget<MixroomGlassPillButton>(_done).onTap!;
    submit();
    submit();
    await tester.pump();
    expect(appUser.completedNewsletter, [false]);
    expect(tester.widget<MixroomGlassPillButton>(_done).onTap, isNull);
    appUser.pending!.complete();
    await tester.pumpAndSettle();
  });
  _testWidgets('invalid profile cannot be staged even after consent', (
    tester,
  ) async {
    final appUser = await _pump(tester);
    await _tap(tester, _terms);
    await tester.enterText(find.byType(TextField).first, 'invalid username!');
    await _tap(tester, _done);
    expect(appUser.stagedNewsletter, isEmpty);
    expect(appUser.completedNewsletter, isEmpty);
    expect(tester.takeException(), isNull);
  });
  for (final size in [const Size(320, 568), const Size(1024, 768)]) {
    _testWidgets(
      'consent and Done remain reachable at 200% with keyboard: $size',
      (tester) async {
        await _pump(
          tester,
          platform: TargetPlatform.iOS,
          size: size,
          scale: 2,
          keyboard: 240,
        );
        await _tap(tester, _terms);
        await tester.ensureVisible(_done);
        await tester.pumpAndSettle();
        expect(
          tester.getRect(_done).bottom,
          lessThanOrEqualTo(size.height - 240),
        );
        expect(tester.takeException(), isNull);
      },
    );
  }
}
