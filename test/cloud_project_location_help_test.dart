import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mixroom/helpers/cloud_project_locations.dart';
import 'package:mixroom/helpers/entitlement_service.dart';
import 'package:mixroom/l10n/cloud_project_translations.dart';
import 'package:mixroom/models/entitlement_models.dart';
import 'package:mixroom/widgets/cloud_project_location_help.dart';

void main() {
  test(
    'read-only reasons respect organization access behind an active workspace',
    () {
      for (final plan in ['studio', 'education']) {
        for (final status in ['active', 'locked', 'suspended']) {
          for (final expired in [false, true]) {
            final organization = OrganizationAccessItem.fromJson({
              'organization_id': 'org',
              'plan_code': plan,
              'status': status,
              'can_write': false,
              'access_expired': expired,
            });
            final service = _LocationsService(organization);
            final location = cloudProjectLocations(service).last;
            expect(location.canWrite, false);
            expect(
              location.readOnlyExplanation,
              expired
                  ? CloudProjectLocation.expiredAccessMessage
                  : status == 'active'
                  ? CloudProjectLocation.viewOnlyAccessMessage
                  : CloudProjectLocation.pausedAccessMessage,
            );
            expect(
              OrganizationAccessItem.fromJson(organization.toJson())
                  .accessExpired,
              expired,
            );
            service.dispose();
          }
        }
      }
    },
  );

  test('storage fallback recognizes a locked organization and writable spaces need no help', () {
    final service = _LocationsService(null);
    final locations = cloudProjectLocations(
      service,
      storage: CloudProjectStorageSummary.fromJson({
        'locations': [
          {
            'workspace_id': 'studio',
            'workspace_status': 'active',
            'organization_status': 'locked',
            'can_write': false,
          },
        ],
      }),
    );
    expect(
      locations.last.readOnlyExplanation,
      CloudProjectLocation.pausedAccessMessage,
    );
    expect(const CloudProjectLocation.all().readOnlyExplanation, isNull);
    expect(const CloudProjectLocation.personal().readOnlyExplanation, isNull);
    expect(
      const CloudProjectLocation.workspace(
        workspaceId: 'w',
        organizationId: 'o',
        label: 'Studio',
        subtitle: '',
        canWrite: true,
        status: 'active',
      ).readOnlyExplanation,
      isNull,
    );
    service.dispose();
  });

  for (final locale in ['en', 'ko', 'ja']) {
    testWidgets(
      'read-only help supports tap and hover in $locale without selecting the row',
      (tester) async {
        var selections = 0;
        const location = CloudProjectLocation.workspace(
          workspaceId: 'w',
          organizationId: 'o',
          label: 'Studio',
          subtitle: '',
          canWrite: false,
          status: 'locked',
        );
        await tester.pumpWidget(
          MaterialApp(
            locale: Locale(locale),
            supportedLocales: const [Locale('en'), Locale('ko'), Locale('ja')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            home: Scaffold(
              body: Center(
                child: InkWell(
                  onTap: () => selections++,
                  child: const CloudProjectLocationHelp(location: location),
                ),
              ),
            ),
          ),
        );
        final message =
            cloudProjectTranslations[locale]![CloudProjectLocation
                .pausedAccessMessage]!;
        final help = find.byKey(const ValueKey('location_access_help_w'));
        await tester.tap(help);
        await tester.pumpAndSettle();
        expect(find.text(message), findsOneWidget);
        expect(selections, 0);
        Tooltip.dismissAllToolTips();
        await tester.pumpAndSettle();
        final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
        await mouse.addPointer(location: Offset.zero);
        await mouse.moveTo(tester.getCenter(help));
        await tester.pump(const Duration(milliseconds: 400));
        await tester.pumpAndSettle();
        expect(find.text(message), findsOneWidget);
        expect(selections, 0);
        await mouse.removePointer();
        await tester.pumpWidget(const SizedBox.shrink());
        expect(tester.takeException(), isNull);
      },
    );
  }
}

class _LocationsService extends EntitlementService {
  _LocationsService(this.organization);
  final OrganizationAccessItem? organization;

  @override
  List<OrganizationAccessItem> get effectiveOrganizations => [
    if (organization != null) organization!,
  ];

  @override
  List<WorkspaceAccessItem> get effectiveWorkspaces => [
    if (organization != null)
      WorkspaceAccessItem.fromJson({
        'workspace_id': 'w',
        'organization_id': 'org',
        'status': 'active',
        'can_write': true,
      }),
  ];
}
