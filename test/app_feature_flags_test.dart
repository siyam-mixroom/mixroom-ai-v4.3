import 'package:flutter_test/flutter_test.dart';
import 'package:mixroom/models/app_feature_flags.dart';

void main() {
  test('remote subscription enforcement false overrides fallback default', () {
    const fallback = AppFeatureFlags(
      flags: <String, bool>{
        AppFeatureFlagKeys.subscriptionEnforcementEnabled: true,
      },
      updatedAt: null,
      source: 'test',
    );

    final flags = AppFeatureFlags.fromJson(<String, dynamic>{
      'flags': <String, dynamic>{
        AppFeatureFlagKeys.subscriptionEnforcementEnabled: false,
      },
    }, fallback: fallback);

    expect(flags.subscriptionEnforcementEnabled, isFalse);
  });

  test('creation needs explicit current remote proof', () {
    const fresh = Duration(seconds: 2);
    final defaults = AppFeatureFlags.defaults();
    final enabled = AppFeatureFlags.fromJson({
      'source': 'remote',
      'flags': {'general_midi_creation_enabled': true},
    });
    expect(defaults.allowsGeneralMidiCreation(fresh), isFalse);
    expect(enabled.allowsGeneralMidiCreation(null), isFalse);
    expect(
      enabled.allowsGeneralMidiCreation(const Duration(minutes: 5)),
      isFalse,
    );
    expect(enabled.allowsGeneralMidiCreation(fresh), isTrue);
    final absent = AppFeatureFlags.fromJson({
      'source': 'remote',
      'flags': <String, bool>{},
    }, fallback: enabled);
    expect(absent.allowsGeneralMidiCreation(fresh), isFalse);
    final malformed = AppFeatureFlags.fromJson({
      'flags': {'general_midi_creation_enabled': 'true'},
    }, fallback: enabled);
    expect(malformed.allowsGeneralMidiCreation(fresh), isFalse);
  });
}
