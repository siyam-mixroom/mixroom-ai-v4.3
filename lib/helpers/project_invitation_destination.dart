import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:mixroom/core/security/sensitive_storage.dart';
import 'package:mixroom/models/cloud_project_sharing_models.dart';

bool _validDestinationId(String value) =>
    value.isNotEmpty &&
    value == value.trim() &&
    value.length <= 256 &&
    !RegExp(r'[\x00-\x1f\x7f/\\?#]').hasMatch(value);

class ProjectInvitationDestination {
  const ProjectInvitationDestination(this.groupId, this.projectId)
    : shareToken = null, isGroup = false;
  const ProjectInvitationDestination.group(this.groupId)
    : projectId = '', shareToken = null, isGroup = true;
  const ProjectInvitationDestination.share(String token)
    : shareToken = token,
      groupId = '',
      projectId = '', isGroup = false;
  final String groupId, projectId;
  final String? shareToken;
  final bool isGroup;
  bool get isShareLink => shareToken != null;
  String get identity => isShareLink
      ? jsonEncode(['share', shareToken])
      : jsonEncode([groupId, projectId]);
  Uri get uri => isShareLink
      ? Uri(scheme: 'mixroom', host: 'share', pathSegments: [shareToken!])
      : Uri(
          scheme: 'mixroom',
          host: 'projects',
          pathSegments: isGroup ? [groupId] : [groupId, 'members', projectId],
        );
}

/// Classification precedes education acceptance. A destination is not access.
class IncomingMixroomUrl {
  const IncomingMixroomUrl._({this.project, this.educationToken});
  final ProjectInvitationDestination? project;
  final String? educationToken;

  static IncomingMixroomUrl? parse(String input) {
    if (input.length > 4096) return null;
    try {
      final uri = Uri.tryParse(input);
      if (uri == null ||
          uri.scheme != 'mixroom' ||
          uri.userInfo.isNotEmpty ||
          uri.hasPort ||
          uri.hasFragment) {
        return null;
      }
      final segments = uri.pathSegments;
      if (uri.host == 'projects' && !uri.hasQuery && segments.length == 1 &&
          _validDestinationId(segments[0])) {
        return IncomingMixroomUrl._(project: ProjectInvitationDestination.group(segments[0]));
      }
      if (uri.host == 'share' &&
          !uri.hasQuery &&
          segments.length == 1 &&
          validCloudShareToken(segments[0])) {
        return IncomingMixroomUrl._(
          project: ProjectInvitationDestination.share(segments[0]),
        );
      }
      if (uri.host == 'projects' &&
          !uri.hasQuery &&
          segments.length == 3 &&
          segments[1] == 'members' &&
          _validDestinationId(segments[0]) &&
          _validDestinationId(segments[2])) {
        return IncomingMixroomUrl._(
          project: ProjectInvitationDestination(segments[0], segments[2]),
        );
      }
      if (uri.host == 'education' &&
          segments.length == 2 &&
          segments[0] == 'invites' &&
          RegExp(r'^[A-Za-z0-9_-]{1,256}$').hasMatch(segments[1]) &&
          uri.queryParametersAll.entries.every(
            (e) => e.key == 'lang' && e.value.length == 1,
          )) {
        return IncomingMixroomUrl._(educationToken: segments[1]);
      }
    } on FormatException {
      return null;
    }
    return null;
  }
}

/// One credential-free handoff, outside the source/cache registry.
class ProjectInvitationDestinations extends ChangeNotifier {
  ProjectInvitationDestinations({this.now = DateTime.now});
  static final instance = ProjectInvitationDestinations();
  static const preferenceKey = 'cloud_project_invitation_destination_v1';
  static const sharePreferenceKey = 'cloud_project_share_destination_v1';
  final DateTime Function() now;
  ProjectInvitationDestination? _pending;
  int? _retainedAt;
  ProjectInvitationDestination? get pending =>
      _retainedAt != null &&
          now().millisecondsSinceEpoch - _retainedAt! <
              const Duration(hours: 24).inMilliseconds
      ? _pending
      : null;
  int generation = 0;
  bool _initialized = false;
  Future<void>? _writes;
  Future<void> get persistence => _writes ?? Future<void>.value();

  Future<void> initialize() async {
    if (_initialized) return;
    final startingGeneration = generation;
    final preferences = await SharedPreferences.getInstance();
    _initialized = true;
    final candidates = [
      preferences.get(preferenceKey),
      await SensitiveStorage.instance.read(sharePreferenceKey),
    ];
    if (generation != startingGeneration) return;
    final currentTime = now().millisecondsSinceEpoch;
    ProjectInvitationDestination? selected;
    int? selectedTime;
    for (final entry in candidates.asMap().entries) {
      final raw = entry.value;
      if (raw == null) continue;
      try {
        if (raw is! String) throw const FormatException();
        final data = jsonDecode(raw);
        if (data is! Map ||
            data['time'] is! int ||
            data['time'] > currentTime ||
            currentTime - data['time'] >=
                const Duration(hours: 24).inMilliseconds) {
          throw const FormatException();
        }
        ProjectInvitationDestination candidate;
        if (data['version'] == 1 &&
            data['group_id'] is String &&
            data['project_id'] is String &&
            _validDestinationId(data['group_id']) &&
            _validDestinationId(data['project_id'])) {
          candidate = ProjectInvitationDestination(
            data['group_id'],
            data['project_id'],
          );
        } else if (data['version'] == 3 && data['kind'] == 'group' &&
            data['group_id'] is String && _validDestinationId(data['group_id'])) {
          candidate = ProjectInvitationDestination.group(data['group_id']);
        } else if (data['version'] == 2 &&
            data['kind'] == 'share' &&
            validCloudShareToken(data['token'])) {
          candidate = ProjectInvitationDestination.share(data['token']);
        } else {
          throw const FormatException();
        }
        if (selectedTime == null || data['time'] > selectedTime) {
          selected = candidate;
          selectedTime = data['time'];
        }
      } on FormatException {
        if (entry.key == 0) {
          await preferences.remove(preferenceKey);
        } else {
          await SensitiveStorage.instance.delete(sharePreferenceKey);
        }
      }
    }
    if (selected != null && generation == startingGeneration) {
      _pending = selected;
      _retainedAt = selectedTime;
      generation++;
      notifyListeners();
    }
  }

  Future<void> accept(ProjectInvitationDestination destination) async {
    if (destination.isShareLink
        ? !validCloudShareToken(destination.shareToken)
        : !_validDestinationId(destination.groupId) ||
              !destination.isGroup && !_validDestinationId(destination.projectId)) {
      throw const FormatException('Invalid project destination.');
    }
    if (pending?.identity == destination.identity) return;
    _pending = destination;
    _retainedAt = now().millisecondsSinceEpoch;
    generation++;
    final retained = _persist(
      jsonEncode({
        'version': destination.isShareLink ? 2 : destination.isGroup ? 3 : 1,
        if (destination.isGroup) 'kind': 'group',
        if (destination.isShareLink) 'kind': 'share',
        if (destination.isShareLink) 'token': destination.shareToken,
        if (!destination.isShareLink) 'group_id': destination.groupId,
        if (!destination.isShareLink && !destination.isGroup) 'project_id': destination.projectId,
        'time': _retainedAt,
      }),
    );
    notifyListeners();
    await retained;
  }

  Future<void> clear(ProjectInvitationDestination expected) async {
    if (!identical(pending, expected)) return;
    _pending = null;
    _retainedAt = null;
    generation++;
    final removed = _persist(null);
    notifyListeners();
    await removed;
  }

  Future<void> _persist(String? value) {
    Future<void> write() async {
      final preferences = await SharedPreferences.getInstance();
      final share = value != null && (jsonDecode(value) as Map)['version'] == 2;
      if (share) {
        await SensitiveStorage.instance.write(sharePreferenceKey, value);
      } else {
        await SensitiveStorage.instance.delete(sharePreferenceKey);
      }
      final saved = value == null || share
          ? await preferences.remove(preferenceKey)
          : await preferences.setString(preferenceKey, value);
      if (!saved) throw StateError('Could not retain the project destination.');
    }

    final next = (_writes ?? Future<void>.value()).then(
      (_) => write(),
      onError: (Object _, StackTrace __) => write(),
    );
    _writes = next;
    // Retain only in-flight work. A completed future must not outlive the
    // event loop that performed an earlier screen's storage operation.
    next.then((_) {
      if (identical(_writes, next)) _writes = null;
    }, onError: (Object _, StackTrace __) {
      if (identical(_writes, next)) _writes = null;
    });
    return next;
  }
}
