import 'package:flutter/foundation.dart';
import 'package:mixroom/ai/v3/ai_v3_contract.dart';
import 'package:shared_preferences/shared_preferences.dart';

class AiUiGuidePreferences {
  static const String enabledKey = 'mixroom.ai_ui_guide.enabled.v1';

  const AiUiGuidePreferences._();

  /// The last known value, so the editor can read it without waiting.
  static final ValueNotifier<bool> enabled = ValueNotifier<bool>(true);

  /// The server only offers `ui_guide` to the model when this is advertised.
  static List<String> get advertisedCapabilities =>
      enabled.value ? const <String>[aiV3UiGuideCapability] : const <String>[];

  static Future<bool> isEnabled() async {
    final prefs = await SharedPreferences.getInstance();
    final value = prefs.getBool(enabledKey) ?? true;
    enabled.value = value;
    return value;
  }

  static Future<void> setEnabled(bool value) async {
    enabled.value = value;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(enabledKey, value);
  }
}
