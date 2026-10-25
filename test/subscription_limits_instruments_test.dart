import 'package:flutter_test/flutter_test.dart';
import 'package:mixroom/helpers/subscription_limits.dart';
import 'package:mixroom/models/entitlement_models.dart';

void main() {
  test('both bundled guitars are available on the free plan', () {
    const guitarIds = <String>[
      'sfz.guitar.steel_acoustic',
      'sfz.guitar.clean_electric',
    ];

    for (final id in guitarIds) {
      expect(SubscriptionLimits.freeBuiltInInstrumentIds, contains(id));
      expect(
        SubscriptionLimits.canUseInstrument(null, id),
        isTrue,
        reason: '$id must be usable without a paid entitlement.',
      );
    }
  });

  test('the three bundled drum kits are available on the free plan', () {
    for (final id in <String>[
      'sfz.virtuosity.mixroom_drum_kit',
      'sfz.lmms.electronic_drum_kit',
      'sfz.fischer.tr_808',
    ]) {
      expect(SubscriptionLimits.freeBuiltInInstrumentIds, contains(id));
      expect(SubscriptionLimits.canUseInstrument(null, id), isTrue);
    }

    for (final legacyId in <String>[
      'sfz.vsco.mixroom_acoustic_drum_kit',
      'sfz.vsco_2_ce_1_1_0_mixroomacousticdrumkit',
      'sfz.vsco.mixroom_drum_starter',
      'sfz.vsco.mixroom_dry_drum_kit',
      'sfz.vsco_2_ce_1_1_0_mixroomdrumstarter',
      'sfz.vsco_2_ce_1_1_0_mixroomdrydrumkit',
    ]) {
      expect(SubscriptionLimits.canUseInstrument(null, legacyId), isTrue);
    }
  });

  test('only Free has a product-defined row creation limit', () {
    final paid = EntitlementSnapshot.fromJson(<String, dynamic>{
      'plan_code': 'producer',
      'status': 'active',
    }, fallbackUserId: 'paid-user');

    expect(SubscriptionLimits.rowCreationLimitFor(null), 5);
    expect(SubscriptionLimits.rowCreationLimitFor(paid), isNull);
  });

  for (final plan in ['studio', 'education']) {
    test(
      'effective $plan access unlocks the DAW even with a Free personal plan',
      () {
        final effective = EntitlementSnapshot.fromJson({
          'plan_code': plan,
          'status': 'active',
          'access_sources': [
            {
              'source_type': 'personal',
              'plan_code': 'free',
              'status': 'active',
            },
            {
              'source_type': 'organization',
              'plan_code': plan,
              'status': 'active',
            },
          ],
        }, fallbackUserId: 'member');
        expect(
          SubscriptionLimits.localProjectLimitFor(effective),
          SubscriptionLimits.paidLocalProjects,
        );
        expect(SubscriptionLimits.rowCreationLimitFor(effective), isNull);
        expect(SubscriptionLimits.canUseAllPlugins(effective), isTrue);
        expect(
          SubscriptionLimits.canUseInstrument(effective, 'premium-instrument'),
          isTrue,
        );
        expect(
          effective.hasCapability(SubscriptionCapability.cloudProjects),
          isTrue,
        );
      },
    );
  }

  test('Free admits rows one through five and rejects row six', () {
    for (var currentRows = 0; currentRows < 5; currentRows++) {
      expect(
        SubscriptionLimits.canCreateRows(
          currentRows: currentRows,
          count: 1,
          creationLimit: 5,
        ),
        isTrue,
      );
    }
    expect(
      SubscriptionLimits.canCreateRows(
        currentRows: 5,
        count: 1,
        creationLimit: 5,
      ),
      isFalse,
    );
    expect(
      SubscriptionLimits.canCreateRows(
        currentRows: 20,
        count: 0,
        creationLimit: 5,
      ),
      isTrue,
      reason: 'Oversized Free projects must remain editable.',
    );
  });

  test('paid capacity admits row 101 without a product limit', () {
    expect(
      SubscriptionLimits.canCreateRows(
        currentRows: 100,
        count: 1,
        creationLimit: null,
      ),
      isTrue,
    );
  });

  test('enforcement off uses the paid local project limit', () {
    expect(
      SubscriptionLimits.localProjectLimitForService(
        isEnforcementEnabled: false,
        entitlement: null,
      ),
      SubscriptionLimits.paidLocalProjects,
    );
    expect(
      SubscriptionLimits.localProjectLimitForService(
        isEnforcementEnabled: true,
        entitlement: null,
      ),
      SubscriptionLimits.freeLocalProjects,
    );
  });
}
