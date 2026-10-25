import 'package:shared_preferences/shared_preferences.dart';
import 'package:mixroom/helpers/project_manager.dart';

class CloudSyncPreferences {
  CloudSyncPreferences._();

  static const String _defaultWorkspaceKey =
      'mixroom.cloud_sync.default_workspace_id.v1';

  static String _accountKey(String key) {
    final account = ProjectManager.libraryAccountId;
    return account == null ? key : '$key.$account';
  }

  static Future<String> loadDefaultWorkspaceId() async {
    final key = _accountKey(_defaultWorkspaceKey);
    final prefs = await SharedPreferences.getInstance();
    return (prefs.getString(key) ?? '').trim();
  }

  static Future<void> saveDefaultWorkspaceId(String workspaceId) async {
    final key = _accountKey(_defaultWorkspaceKey);
    final prefs = await SharedPreferences.getInstance();
    final trimmed = workspaceId.trim();
    if (trimmed.isEmpty) {
      await prefs.remove(key);
    } else {
      await prefs.setString(key, trimmed);
    }
  }
}
