import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:mixroom/helpers/app_user_service.dart';
import 'package:mixroom/helpers/auth_service.dart';
import 'package:mixroom/l10n/l10n.dart';
import 'package:mixroom/screens/legal_privacy_center.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/cloud_download_fixture.dart';
import 'support/project_comment_visual_fonts.dart';

class _LocalProfile extends AppUserService {
  _LocalProfile()
    : super(
        httpClient: MockClient(
          (_) async =>
              throw StateError('Privacy UI must not make a network request.'),
        ),
      );
  @override
  bool get supportsRemoteProfileEdits => false;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    await loadProjectCommentVisualFallbacks();
    final font = FontLoader('Pretendard');
    for (final weight in ['Regular', 'SemiBold', 'Bold']) {
      font.addFont(rootBundle.load('assets/fonts/Pretendard-$weight.otf'));
    }
    await font.load();
    await (FontLoader(
      'MaterialIcons',
    )..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'))).load();
  });
  for (final layout in [(320.0, 'ko', 1.3), (320.0, 'ja', 1.3),
    (1387.0, 'en', 1.0), (1387.0, 'ko', 1.0), (1387.0, 'ja', 1.0)]) {
    testWidgets(
      'comment-training setting stays off and readable at ${layout.$1} ${layout.$2}',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        final auth = downloadAuth();
        final profile = _LocalProfile();
        final captureKey = GlobalKey();
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = Size(layout.$1, 969);
        addTearDown(tester.view.reset);
        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider<AuthService>.value(value: auth),
              ChangeNotifierProvider<AppUserService>.value(value: profile),
            ],
            child: MaterialApp(
              locale: Locale(layout.$2),
              supportedLocales: L10n.supportedLocales,
              localizationsDelegates: const [
                GlobalMaterialLocalizations.delegate,
                GlobalWidgetsLocalizations.delegate,
                GlobalCupertinoLocalizations.delegate,
              ],
              theme: ThemeData(
                fontFamily: 'Pretendard',
                fontFamilyFallback: projectCommentVisualFallbacks,
                brightness: Brightness.dark,
              ),
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context)
                    .copyWith(textScaler: TextScaler.linear(layout.$3)),
                child: RepaintBoundary(key: captureKey, child: child!),
              ),
              home: const LegalPrivacyCenterScreen(),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final context = tester.element(find.byType(LegalPrivacyCenterScreen));
        final title = find.text(
          L10n.translate(context, 'Share my comments for AI training'),
        );
        await tester.scrollUntilVisible(title, 240);
        await tester.pumpAndSettle();
        final row = find.ancestor(of: title, matching: find.byType(Row)).first;
        final toggle = find.descendant(of: row, matching: find.byType(Switch));
        await tester.ensureVisible(toggle);
        await tester.pumpAndSettle();
        expect(tester.widget<Switch>(toggle).value, false);
        expect(title.hitTestable(), findsOneWidget);
        expect(toggle.hitTestable(), findsOneWidget);
        expect(tester.getRect(row).right, lessThanOrEqualTo(layout.$1));
        expect(tester.takeException(), isNull);
        const output = String.fromEnvironment('PRO11_VISUAL_EVIDENCE');
        if (output.isNotEmpty) {
          await tester.runAsync(() async {
            final boundary =
                captureKey.currentContext!.findRenderObject()
                    as RenderRepaintBoundary;
            final picture = await boundary.toImage(pixelRatio: 1);
            final bytes = await picture.toByteData(
              format: ui.ImageByteFormat.png,
            );
            picture.dispose();
            await Directory(output).create(recursive: true);
            await File(
              '$output/comment-training-${layout.$1.toInt()}-${layout.$2}.png',
            ).writeAsBytes(bytes!.buffer.asUint8List());
          });
        }
        await tester.pumpWidget(const SizedBox.shrink());
        profile.dispose();
        auth.dispose();
      },
    );
  }
}
