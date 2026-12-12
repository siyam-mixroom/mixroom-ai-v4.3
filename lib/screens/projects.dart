import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:mixroom/widgets/account_glass_ui.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_chat_core/flutter_chat_core.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:file_picker/file_picker.dart';
import 'package:intl/intl.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:mixroom/helpers/desktop_file_ingress_service.dart';
import 'package:mixroom/helpers/microphone_settings_return.dart';
import 'package:mixroom/helpers/cloud_open_resolver.dart';
import 'package:mixroom/helpers/cloud_project_service.dart';
import 'package:mixroom/helpers/cloud_project_locations.dart';
import 'package:mixroom/helpers/owner_cloud_publication.dart';
import 'package:mixroom/helpers/project_account_mismatch.dart';
import 'package:mixroom/helpers/local_project_source.dart';
import 'package:mixroom/widgets/project_account_mismatch_dialog.dart';
import 'package:mixroom/helpers/cloud_project_family_preparation.dart';
import 'package:mixroom/helpers/project_recent_history.dart';
import 'package:mixroom/helpers/project_library_sync.dart';
import 'package:mixroom/helpers/editor_cloud_auto_save.dart';
import 'package:mixroom/helpers/project_device_storage.dart';
import 'package:mixroom/helpers/project_library_paths.dart';
import 'package:mixroom/helpers/project_name_confirmation.dart';
import 'package:mixroom/models/cloud_owner_upload.dart';
import 'package:uuid/uuid.dart';
import 'package:mixroom/config/app_api_config.dart';
import 'package:mixroom/helpers/cloud_project_share_capabilities.dart';
import 'package:mixroom/helpers/cloud_project_operations.dart';
import 'package:mixroom/widgets/cloud_project_preparation_panel.dart';
import 'package:mixroom/widgets/cloud_project_share_entry.dart';
import 'package:mixroom/widgets/cloud_project_notice_dialog.dart';
import 'package:mixroom/widgets/cloud_project_location_picker.dart';
import 'package:mixroom/widgets/cloud_project_location_help.dart';
import 'package:mixroom/helpers/authenticated_cloud_download.dart';
import 'package:mixroom/helpers/project_comments_cloud_portability.dart';
import 'package:mixroom/helpers/project_comments_portability.dart';
import 'package:mixroom/helpers/cloud_project_cache.dart';
import 'package:mixroom/helpers/daw_project_access.dart';
import 'package:mixroom/helpers/daw_project_copy.dart';
import 'package:mixroom/helpers/shared_cloud_cache_paths.dart';
import 'package:mixroom/helpers/shared_cloud_cache_store.dart';
import 'package:mixroom/helpers/shared_cloud_draft_recovery.dart';
import 'package:mixroom/helpers/shared_cloud_project_open.dart';
import 'package:mixroom/helpers/cloud_sync_preferences.dart';
import 'package:mixroom/helpers/export_save_dialog.dart';
import 'package:mixroom/helpers/open_mixroom_service.dart';
import 'package:mixroom/helpers/project_invitation_destination.dart';
import 'package:mixroom/helpers/auth_service.dart';
import 'package:mixroom/helpers/entitlement_service.dart';
import 'package:mixroom/l10n/l10n.dart';
import 'package:mixroom/models/entitlement_models.dart';
import 'package:mixroom/models/cloud_project_sharing_models.dart';
import 'package:share_plus/share_plus.dart';
import 'package:mixroom/helpers/app_popup.dart';
import 'package:mixroom/helpers/project_compatibility_service.dart';
import 'package:mixroom/helpers/project_family.dart';
import 'package:mixroom/helpers/project_manager.dart';
import 'package:mixroom/helpers/midi_project_safety.dart';
import 'package:mixroom/helpers/project_storage_size.dart';
import 'package:mixroom/helpers/project_file_operations.dart';
import 'package:mixroom/helpers/project_version_store.dart';
import 'package:mixroom/helpers/subscription_limits.dart';
import 'package:mixroom/helpers/track_row_icons.dart';
import 'package:mixroom/screens/audio_editor.dart';
import 'package:mixroom/helpers/editor_background_exit.dart';
import 'package:mixroom/widgets/app_responsive_body.dart';
import 'package:mixroom/widgets/app_shell_figma.dart';
import 'package:mixroom/widgets/editor_window_drag_exclusion.dart';
import 'package:mixroom/widgets/mixroom_glass_menu_host.dart';
import 'package:mixroom/widgets/project_context_menu_region.dart';
import 'package:mixroom/widgets/cloud_project_share_panel.dart';
import 'package:mixroom/widgets/cloud_project_access_panels.dart';
import 'package:path/path.dart' as p;
import 'package:provider/provider.dart';

class _NoSwipeMaterialPageRoute<T> extends EditorBackgroundRoute<T> {
  _NoSwipeMaterialPageRoute({required super.builder});

  @override
  bool get popGestureEnabled => false;
}

class _ProjectLibraryPageScrollPhysics extends PageScrollPhysics {
  const _ProjectLibraryPageScrollPhysics({super.parent});

  @override
  _ProjectLibraryPageScrollPhysics applyTo(ScrollPhysics? ancestor) {
    return _ProjectLibraryPageScrollPhysics(parent: buildParent(ancestor));
  }

  @override
  SpringDescription get spring =>
      const SpringDescription(mass: 1, stiffness: 620, damping: 48);
}

class ProjectsScreen extends StatefulWidget {
  const ProjectsScreen({
    super.key,
    this.scrollToTopSignal = 0,
    this.onUpgradeRequested,
    this.demoOnly = false,
    this.isActive = true,
    this.hideDemoProjects = false,
    this.cloudProjectService,
    this.showBackground = true,
    this.libraryNavigationEnabled = AppApiConfig.cloudProjectLibraryNavigationEnabled,
  });

  final int scrollToTopSignal;
  final VoidCallback? onUpgradeRequested;
  final bool demoOnly;
  final bool isActive;
  final bool hideDemoProjects;
  final CloudProjectService? cloudProjectService;
  final bool showBackground;
  final bool libraryNavigationEnabled;

  @override
  State<ProjectsScreen> createState() => ProjectsScreenState();
}

const double kActionCardHeight = 72;
const double _kProjectLibraryPageHorizontalGutter = 11;
const double _kProjectLibrarySideRailInset = 8;
const Color _kProjectLibraryGlassTint = Color.fromRGBO(244, 244, 244, 0.30);
const Color _kProjectLibraryControlGlassTint = Color.fromRGBO(
  244,
  244,
  244,
  0.20,
);
const Color _kProjectLibrarySelectedGlassTint = Color.fromRGBO(
  244,
  244,
  244,
  0.60,
);
const String _kProjectSelectionTrashAsset =
    'assets/app_shell/project_selection_trash.svg';
const String _kProjectTileSelectedAsset =
    'assets/app_shell/project_tile_selected.svg';
const String _kProjectTileUnselectedAsset =
    'assets/app_shell/project_tile_unselected.svg';
const Color _kProjectLibraryMenuGlassTint = Color.fromRGBO(25, 94, 160, 0.20);
const EdgeInsets _kProjectTilePadding = EdgeInsets.fromLTRB(23, 14, 10, 13);
const String _kProjectMoreAsset = 'assets/app_shell/project_more.svg';

const LiquidGlassSettings _kProjectTileGlassSettings =
    LiquidGlassSettings.figma(
      refraction: 0,
      depth: 20,
      dispersion: 0.5,
      frost: 10,
      lightAngle: -45,
      lightIntensity: 80,
      glassColor: _kProjectLibraryGlassTint,
    );

const String _kProjectSortRecentAsset =
    'assets/app_shell/project_sort_recent.svg';
const String _kProjectSortAlphabeticalAsset =
    'assets/app_shell/project_sort_alphabetical.svg';
const String _kProjectSelectAllAsset =
    'assets/app_shell/project_select_all.svg';
const String _kProjectSelectionCheckAsset =
    'assets/app_shell/project_selection_check.svg';
const String _kProjectSelectionCloseAsset =
    'assets/app_shell/project_selection_close.svg';
const LiquidGlassSettings _kProjectToolsMenuGlassSettings = LiquidGlassSettings(
  glassColor: Color.fromRGBO(244, 244, 244, 0.50),
);

enum _ProjectSortMode { recent, alphabetical }

enum _ProjectLibraryTab {
  yourProjects,
  cloudProjects,
  demoProjects,
  sharedWithMe,
  recent,
  browse,
}

enum _LocalCloudConflictChoice { keepDevice, takeCloud, keepBoth }

enum _FamilyDeleteScope { mix, song }

typedef _LibrarySyncPause = ({
  Object error,
  String condition,
  int? freeBytes,
  int? freeProjects,
});

typedef _PersonalProjectCapacity = ({String plan, int? limit, int? count});

class _LocalCloudStatusPresentation {
  const _LocalCloudStatusPresentation({
    required this.statusLabel,
    required this.icon,
    required this.color,
  });

  final String statusLabel;
  final IconData icon;
  final Color color;
}

class _ProjectListEntry {
  _ProjectListEntry.family(this.family)
    : bundledDemo = null,
      cloudProject = null,
      isBundledDemo = false;

  const _ProjectListEntry.bundledDemo(this.bundledDemo)
    : family = null,
      cloudProject = null,
      isBundledDemo = true;

  const _ProjectListEntry.cloud(this.cloudProject)
    : family = null,
      bundledDemo = null,
      isBundledDemo = false;

  final ProjectFamilyGroup? family;
  final BundledDemoProjectAsset? bundledDemo;
  final CloudProjectAccessItem? cloudProject;
  final bool isBundledDemo;

  bool get isCloudProject => cloudProject != null;
}


class _CloudProjectDeleteBatchResult {
  const _CloudProjectDeleteBatchResult({
    required this.deletedProjectIds,
    required this.failures,
    required this.localCleanupFailureIds,
  });

  final Set<String> deletedProjectIds;
  final Map<String, Object> failures;
  final Set<String> localCleanupFailureIds;
}

class ProjectsScreenState extends State<ProjectsScreen> {
  CloudDownloadOperation? _destinationOperation;
  ProjectInvitationDestination? _destinationOpening;
  ProjectInvitationDestination? _displayedDestination;
  int _destinationAttemptedGeneration = -1;
  bool _destinationBusy = false;

  void _handleProjectDestination() {
    final handoff = ProjectInvitationDestinations.instance;
    final incoming = handoff.pending;
    final active = _destinationOperation;
    if (incoming != null && incoming.identity == _displayedDestination?.identity &&
        active != null && active.auth.sessionGeneration == active.generation &&
        active.auth.signedInUser?.userId == active.accountId) {
      unawaited(handoff.clear(incoming));
      return;
    }
    if (_destinationOpening != null &&
        !identical(handoff.pending, _destinationOpening)) {
      _destinationOperation?.cancel();
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_openProjectDestination());
    });
    // Warm links and cancelled resolutions can arrive while Projects is idle.
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  Future<void> _openProjectDestination() async {
    final handoff = ProjectInvitationDestinations.instance;
    final target = handoff.pending;
    if (!mounted ||
        widget.demoOnly ||
        target == null ||
        _destinationBusy ||
        _destinationAttemptedGeneration == handoff.generation ||
        ModalRoute.of(context)?.isCurrent != true) {
      return;
    }
    final auth = context.read<AuthService>();
    if (!auth.isSignedIn || auth.isBusy) return;
    _destinationBusy = true;
    _destinationOpening = target;
    _destinationAttemptedGeneration = handoff.generation;
    final operation = CloudDownloadOperation(auth);
    _destinationOperation = operation;
    CloudProjectAccessItem? resolvedProject;
    try {
      await handoff.persistence;
      operation.check();
      CloudProjectAccessItem cloud;
      if(target.isShareLink) {
        final resolution=await _cloudProjectService.resolveShareLink(operation:operation,token:target.shareToken!);
        operation.check();
        if(!mounted || !identical(handoff.pending,target))return;
        if(resolution.needsAccess) {
          final attempt=_editRequestAttempts.putIfAbsent(resolution.target.groupId,CloudEditRequestAttempt.new);
          final choice=await showDialog<String>(context:context,barrierColor:Colors.black54,
            builder:(_)=>CloudViewerAccessPanel.noAccess(auth:auth,service:_cloudProjectService,target:resolution.target,
              shareToken:target.shareToken!,attempt:attempt,isCurrent:()=>mounted && identical(handoff.pending,target)));
          operation.check();
          if(!mounted || !identical(handoff.pending,target))return;
          if(choice=='open'){ _destinationAttemptedGeneration=-1; }
          else if(choice=='switch'){ await auth.signOut(); }
          else { await handoff.clear(target); }
          return;
        }
        cloud=resolution.project!;
      } else if (target.isGroup) {
        final group = await _cloudProjectService.resolveProjectGroup(operation: operation, groupId: target.groupId);
        cloud = group.defaultProject;
      } else {
        final token = await CloudProjectShareCapabilities.instance.read(operation, target.groupId, target.projectId, null);
        cloud=await _cloudProjectService.resolveInvitation(operation:operation,groupId:target.groupId,projectId:target.projectId,shareToken:token);
      }
      resolvedProject=cloud;
      operation.check();
      if (!mounted || !identical(handoff.pending, target)) return;
      await _openVerifiedCloudProject(
        cloud,
        local: _localProjectForCloud(cloud),
        openingOperation: operation,
        allowLocalFallback: false,
        rethrowErrors: true,
        beforeNavigation: () async {
          operation.check();
          if (!mounted || !identical(handoff.pending, target)) {
            throw const CloudDownloadException(
              'CANCELLED',
              'Project opening was cancelled.',
            );
          }
          _destinationOpening = null;
          _displayedDestination = target;
          await handoff.clear(target);
        },
      );
    } catch (error) {
      if (!mounted ||
          !identical(handoff.pending, target) ||
          auth.sessionGeneration != operation.generation ||
          auth.signedInUser?.userId != operation.accountId) {
        return;
      }
      final code = error is CloudSharingException
          ? error.code
          : error is CloudDownloadException
          ? error.code
          : '';
      if (code == 'CANCELLED') return;
      if (CloudDownloadException(code, '').deniesAccess) {
        try {
          final store = SharedCloudCacheStore(await ProjectManager.libraryDirectory());
          if (code == 'GROUP_NOT_FOUND' || (target.isGroup && resolvedProject == null)) {
            await store.recordGroupAccessDenied(operation.accountId, target.groupId, requireCurrent: operation.check);
          } else {
            await store.recordAccessDenied(operation.accountId, resolvedProject?.groupId ?? target.groupId,
                resolvedProject?.projectId ?? target.projectId, requireCurrent: operation.check);
          }
        } catch (_) {
          if (mounted && auth.sessionGeneration == operation.generation) {
            _showLibrarySnackBar(context, 'Access changed. Device cache protection needs recovery; its files are kept.', tone: AppPopupTone.warning);
          }
          return;
        }
      }
      if (!mounted || !identical(handoff.pending, target) ||
          auth.sessionGeneration != operation.generation ||
          auth.signedInUser?.userId != operation.accountId) {
        return;
      }

      if (code == 'PROJECT_NOT_FOUND' && !target.isGroup && !target.isShareLink) {
        try {
          final group = await _cloudProjectService.resolveProjectGroup(operation: operation, groupId: target.groupId);
          operation.check();
          if (!mounted || !identical(handoff.pending, target)) return;
          final remaining = await showDialog<bool>(context: context, builder: (context) => CloudProjectNoticeDialog(
              title:  Text(L10n.translate(context, "This mix was deleted")),
              content:  Text(L10n.translate(context, "Other published mixes are available in this song.")),
              actions: [AccountGlassAction(onPressed: () => Navigator.pop(context, false), child:  Text(L10n.translate(context, "Cancel"))),
                AccountGlassAction(primary: true, onPressed: () => Navigator.pop(context, true), child:  Text(L10n.translate(context, "Open remaining mixes")))]));
          operation.check();
          if (!mounted || !identical(handoff.pending, target)) return;
          await handoff.clear(target);
          if (remaining == true) await handoff.accept(ProjectInvitationDestination.group(group.groupId));
          return;
        } on CloudSharingException { /* preserve the terminal missing-member result */ }
      }
      if ([
        'GROUP_NOT_FOUND',
        'PROJECT_NOT_FOUND',
        'INVALID_LINK',
        'LINK_DISABLED',
      ].contains(code)) {
        _destinationOpening = null;
        await handoff.clear(target);
        if (mounted) {
          _showLibrarySnackBar(
            context,
            'This shared project is no longer available.',
            tone: AppPopupTone.error,
          );
        }
        return;
      }
      if (!mounted) return;
      final choice = await showDialog<String>(
        context: context,
        builder: (dialogContext) => CloudProjectNoticeDialog(
          title:  Text(L10n.translate(context, "Could not open shared project")),
          content: Text(
            code == 'ACCESS_DENIED' || code == 'AUTHENTICATION_REQUIRED' ? L10n.translate(context, "This account cannot access the project. Sign in to the invited account or retry.") : error is CloudSharingException || error is CloudDownloadException ? _cleanCloudError(error) : L10n.translate(context, "Could not open this shared project. Please retry."),
          ),
          actions: [
            AccountGlassAction(
              onPressed: () => Navigator.pop(dialogContext, 'cancel'),
              child:  Text(L10n.translate(context, "Cancel")),
            ),
            AccountGlassAction(
              onPressed: () => Navigator.pop(dialogContext, 'switch'),
              child:  Text(L10n.translate(context, "Switch account")),
            ),
            AccountGlassAction(
              onPressed: () => Navigator.pop(dialogContext, 'retry'),
              primary: true,
              child:  Text(L10n.translate(context, "Retry")),
            ),
          ],
        ),
      );
      if (!mounted ||
          !identical(handoff.pending, target) ||
          auth.sessionGeneration != operation.generation) {
        return;
      }
      if (choice == 'cancel') {
        _destinationOpening = null;
        await handoff.clear(target);
      } else if (choice == 'switch') {
        await auth.signOut();
      } else if (choice == 'retry') {
        _destinationAttemptedGeneration = -1;
      }
    } finally {
      operation.dispose();
      _destinationOperation = null;
      _destinationOpening = null;
      _displayedDestination = null;
      _destinationBusy = false;
      if (mounted) _handleProjectDestination();
    }
  }

  void _showLibrarySnackBar(
    BuildContext context,
    String message, {
    AppPopupTone tone = AppPopupTone.info,
    Duration duration = const Duration(seconds: 3),
  }) {
    final sideRail = mixroomUsesSideRailNavigation(context);
    final controlsBottom = sideRail
        ? 28.0
        : mixroomShellDockBottomInset(context) + kMixroomMainDockHeight + 14;
    showAppSnackBar(
      context,
      L10n.cloudProjectMessage(context, message),
      tone: tone,
      duration: duration,
      bottomClearance: controlsBottom + 48,
    );
  }

  static const Key _projectsScreenKey = Key('projects_screen');
  static const Key _renameDialogKey = ValueKey('projects_rename_dialog');
  static const Key _renameFieldKey = ValueKey('projects_rename_field');
  static const Key _renameCancelKey = ValueKey('projects_rename_cancel');
  static const Key _renameSaveKey = ValueKey('projects_rename_save');
  static const Key _deleteDialogKey = ValueKey('projects_delete_dialog');
  static const Key _deleteCancelKey = ValueKey('projects_delete_cancel');
  static const Key _deleteConfirmKey = ValueKey('projects_delete_confirm');
  static const Key _deleteThisMixKey = ValueKey('projects_delete_this_mix');
  static const Key _deleteWholeSongKey = ValueKey('projects_delete_whole_song');
  static String? _cachedAccount;
  static List<ProjectMeta>? _cachedProjects;
  List<ProjectMeta> _unassignedProjects = [];
  Timer? _libraryRetryTimer;
  bool _librarySyncRunning = false;
  bool _localLibraryLoaded = false;
  Timer? _librarySyncCooldown;
  Timer? _projectChangeRefreshTimer;
  bool _projectChangeRefreshPending = false;
  final Map<String, _LibrarySyncPause> _librarySyncPauses = {};
  _PersonalProjectCapacity? _personalProjectLimitPause;
  final Map<String, String> _librarySyncErrors = {};
  static List<BundledDemoProjectAsset>? _cachedBundledDemoProjects;
  List<ProjectMeta> _projects = [];
  final Map<String,String> _recipientDisplayRoles = {};
  final _verifiedRecipientFamilies = <String,String>{};
  final Map<String,String> _recipientOwnerNames = {};
  final Map<String,String> _recipientSaveStates = {};
  List<SharedCloudDraftSnapshot> _orphanedDeviceDrafts = [];
  List<BundledDemoProjectAsset> _bundledDemoProjects = [];
  List<CloudProjectAccessItem> _cloudProjects = [];
  CloudProjectStorageSummary? _cloudStorage;
  bool _loading = true;
  bool _cloudLoading = false;
  bool _cloudSnapshotLoaded = false;
  Timer? _cloudRefreshCooldown;
  static const _cloudRefreshInterval = Duration(minutes: 2);
  bool _libraryPreferencesLoaded = false;
  String _selectedCloudWorkspaceId = '';
  String _projectLocationFilter = CloudProjectLocation.allWorkspaceId;
  bool _filePickerInFlight = false;
  final _verifiedCloudOperations = <CloudDownloadOperation>{};
  late final CloudProjectService _cloudProjectService;
  late final bool _ownsCloudProjectService;
  StreamSubscription<String>? _importSub;
  StreamSubscription<List<DesktopFileDropItem>>? _desktopDropSub;
  Future<void>? _projectRefreshInFlight;
  bool _projectRefreshQueued = false;
  bool _queuedProjectRefreshIncludeCloud = false;
  bool _queuedProjectRefreshShowBlockingLoader = false;
  Set<String> _observedCloudProjectSyncs = const <String>{};
  final Set<String> _settlingCloudProjectSyncs = <String>{};
  Future<void>? _cloudRefreshInFlight;
  String? _loadError;
  String? _cloudError;
  final TextEditingController _searchController = TextEditingController();
  final FocusNode _searchFocusNode = FocusNode(debugLabel: 'projects_search');
  late final PageController _libraryPageController;
  final _libraryTabsScrollController = ScrollController();
  String? _libraryTabsLayout;
  late final Map<_ProjectLibraryTab, ScrollController>
  _libraryScrollControllers;
  _ProjectSortMode _sortMode = _ProjectSortMode.recent;
  final _projectRowOrder = <String, int>{};
  _ProjectLibraryTab _libraryTab = _ProjectLibraryTab.yourProjects;
  _ProjectLibraryTab _browseSource = _ProjectLibraryTab.yourProjects;
  List<RecentProjectReference> _recentProjects = [];
  String? _recentError;
  bool _recentLoaded = false;
  bool get _finalNavigationEnabled => widget.libraryNavigationEnabled && !widget.demoOnly;
  _ProjectLibraryTab get _activeSourceTab => _libraryTab == _ProjectLibraryTab.browse ? _browseSource : _libraryTab;
  List<_ProjectLibraryTab> get _browseSources => [
    _ProjectLibraryTab.yourProjects,
    if (_cloudProjectsFeatureEnabled) _ProjectLibraryTab.cloudProjects,
    if (!widget.hideDemoProjects) _ProjectLibraryTab.demoProjects,
  ];
  int? _libraryPageTarget;
  final Set<String> _selectedProjectPaths = <String>{};
  final Set<String> _selectedBundledDemoAssetPaths = <String>{};
  final Set<String> _selectedCloudProjectIds = <String>{};
  final Set<String> _expandedFamilyIds = <String>{};
  final Set<String> _cloudProjectsInFlight = <String>{};
  final ProjectVersionStore _projectVersionStore = const ProjectVersionStore();
  bool _selectionModePinned = false;
  bool _demoTileView = true;
  String? _selectionAccountUserId;
  AuthService? _sharingAuth;
  int? _sharingGeneration;
  String? _sharingAccount;
  CloudDownloadOperation? _sharedListOperation;
  List<CloudProjectAccessItem> _sharedProjects = [];
  Set<String> _hiddenSharedGroups = {};
  final _sharedGroups = <String, CloudProjectGroupDescriptor>{};
  final _ownedGroups = <String, CloudProjectGroupDescriptor>{};
  bool _ownedGroupsLoaded = false;
  final _expandedCloudGroups = <String>{};
  final _cloudGroupMembers = <String, List<CloudProjectAccessItem>>{};
  final _cloudGroupMemberCursors = <String, String?>{};
  final _cloudGroupMemberErrors = <String, String>{};
  final _cloudGroupMemberOperations = <String, CloudDownloadOperation>{};
  final _cloudGroupMemberLoads = <String, Future<void>>{};
  Timer? _cloudGroupSearchTimer;
  int _cloudGroupSearchGeneration = 0;
  String _cloudGroupSearchQuery = '';
  bool _cloudGroupSearchChecking = false;
  CloudDownloadOperation? _ownedGroupOperation;
  String? _ownedGroupCursor, _ownedGroupError;
  int _ownedEmptyPages = 0;
  bool _ownedPageCheckScheduled = false;

  final _sharedEditRequests = <String,CloudEditRequest?>{};
  final _editRequestAttempts = <String,CloudEditRequestAttempt>{};

  Future<void> _requestSharedEdit(CloudProjectAccessItem cloud) async {
    if (!mounted || cloud.isWorkspaceProject || !_cloudProjectService.editorEntryEnabled) return;
    final auth=context.read<AuthService>();
    final generation=auth.sessionGeneration;
    final attempt=_editRequestAttempts.putIfAbsent(cloud.groupId,()=>CloudEditRequestAttempt());
    await showDialog<void>(context:context,barrierColor:Colors.black54,builder:(_)=>CloudViewerAccessPanel(
      auth:auth,service:_cloudProjectService,project:cloud,attempt:attempt,
      onCopy:_sharedCacheFor(cloud)==null?null:()=>_openVerifiedCloudProject(cloud,initialAction:AudioEditorInitialAction.saveCopy)));
    if(mounted && auth.sessionGeneration==generation)await _refreshSharedProjects();
  }
  String? _sharedCursor, _sharedError;
  bool _sharedLoading = false, _sharedLoaded = false;
  bool _sharedErrorLoadMore = false;
  final _invitationAttempts = <String, CloudViewerInvitationAttempt>{};
  final _removalAttempts = <String, Map<String, CloudViewerRemovalAttempt>>{};

  bool get _sharingEntryEnabled =>
      _cloudProjectsFeatureEnabled && _cloudProjectService.sharingEntryEnabled;

  List<_ProjectLibraryTab> get _visibleLibraryTabs => widget.demoOnly
      ? const [_ProjectLibraryTab.demoProjects]
      : _finalNavigationEnabled ? [
          _ProjectLibraryTab.recent, _ProjectLibraryTab.browse,
          if (_sharingEntryEnabled) _ProjectLibraryTab.sharedWithMe,
        ]
      : [
          _ProjectLibraryTab.yourProjects,
          if (_cloudProjectsFeatureEnabled) _ProjectLibraryTab.cloudProjects,
          if (!widget.hideDemoProjects) _ProjectLibraryTab.demoProjects,
          if (_sharingEntryEnabled) _ProjectLibraryTab.sharedWithMe,
        ];

  void _handleSharingAuthChanged() {
    final auth = _sharingAuth;
    if (auth == null) return;
    if (auth.sessionGeneration == _sharingGeneration &&
        auth.signedInUser?.userId == _sharingAccount) {
      if (!auth.isBusy && auth.isSignedIn &&
          ProjectInvitationDestinations.instance.pending != null) {
        _handleProjectDestination();
      }
      return;
    }
    _sharingGeneration = auth.sessionGeneration;
    _sharingAccount = auth.signedInUser?.userId;
    _clearCloudProjectState();
    // Old requests may still finish, but cannot own the new session's refresh.
    _cloudRefreshInFlight = null;
    _destinationOperation?.cancel();
    _destinationAttemptedGeneration = -1;
    _handleProjectDestination();
    _sharedListOperation?.cancel();
    _sharedListOperation = null;
    _sharedProjects = [];
    _sharedGroups.clear(); _hiddenSharedGroups = {}; _ownedGroups.clear(); _expandedCloudGroups.clear();
    _ownedGroupCursor = _ownedGroupError = null; _ownedEmptyPages = 0; _cloudDeletionAttempts.clear();
    _cloudGroupMembers.clear(); _cloudGroupMemberCursors.clear(); _cloudGroupMemberErrors.clear();
    for (final operation in _cloudGroupMemberOperations.values) { operation.cancel(); }
    _cloudGroupMemberOperations.clear(); _ownedGroupOperation?.cancel();
    _cloudGroupMemberLoads.clear();
    _cloudGroupSearchTimer?.cancel();
    _cloudGroupSearchGeneration++;
    _cloudGroupSearchChecking = false;
    _sharedEditRequests.clear();
    _editRequestAttempts.clear();
    _recipientDisplayRoles.clear(); _verifiedRecipientFamilies.clear();
    _recipientOwnerNames.clear();
    _recipientSaveStates.clear();
    _orphanedDeviceDrafts = [];
    _sharedCursor = _sharedError = null;
    _sharedLoading = _sharedLoaded = false;
    _invitationAttempts.clear();
    _removalAttempts.clear();
    _projects = [];
    _localLibraryLoaded = false;
    _projectRowOrder.clear();
    _cachedProjects = null;
    _cachedBundledDemoProjects = null;
    _recentProjects = [];
    _unassignedProjects = [];
    _librarySyncErrors.clear();
    _librarySyncCooldown?.cancel();
    _librarySyncCooldown = null;
    _librarySyncPauses.clear();
    _personalProjectLimitPause = null;
    _projectChangeRefreshTimer?.cancel();
    _projectChangeRefreshPending = false;
    _settlingCloudProjectSyncs.clear();
    _libraryPreferencesLoaded = false;
    _selectedCloudWorkspaceId = '';
    _projectLocationFilter = CloudProjectLocation.allWorkspaceId;
    unawaited(_loadCloudPreferences());
    _selectedProjectPaths.clear();
    _selectedBundledDemoAssetPaths.clear();
    _selectedCloudProjectIds.clear();
    _recentLoaded = false;
    if (mounted) setState(() {});
    if (_libraryTab == _ProjectLibraryTab.sharedWithMe) {
      unawaited(_refreshSharedProjects());
    }
    unawaited(_refreshRecent());
    if (mounted) unawaited(_refresh(includeCloud: true, showBlockingLoader: false));
  }

  Future<void> _refreshRecent() async {
    if (!_finalNavigationEnabled || !mounted || _loading) return;
    final auth=context.read<AuthService>();
    final generation=auth.sessionGeneration,account=auth.signedInUser?.userId;
    try {
      final history=ProjectRecentHistory(await ProjectManager.libraryDirectory());
      await history.bootstrap(_projects, ownerAccounts: {
        for (final cloud in _cloudProjects)
          if (cloud.ownerUserId == account) cloud.projectId: cloud.ownerUserId,
      });
      final rows=await history.list(account);
      if(mounted && auth.sessionGeneration==generation && auth.signedInUser?.userId==account) {
        setState(() {_recentProjects=rows;_recentError=null;_recentLoaded=true;});
      }
    } catch (_) {
      if(mounted && auth.sessionGeneration==generation) { setState(() {
        _recentProjects=[];_recentLoaded=true;_recentError='Recent history is unavailable. Your projects are available in Browse.';
      }); }
    }
  }

  Future<void> _associateLegacyProjects(
    AuthService auth,
    int generation,
  ) async {
    if (!ProjectManager.accountLibraryEnabled || _unassignedProjects.isEmpty)
      return;
    final account = auth.signedInUser?.userId;
    void check() {
      if (!mounted ||
          auth.sessionGeneration != generation ||
          auth.signedInUser?.userId != account) {
        throw const CloudDownloadException('CANCELLED', 'Account changed.');
      }
    }

    var changed = false;
    for (final project in _unassignedProjects) {
      if (project.cloudProjectId == null) continue;
      if (!_cloudProjects.any(
        (cloud) =>
            cloud.ownerUserId == account &&
            cloud.projectId == project.cloudProjectId,
      ))
        continue;
      await ProjectManager.mergeCloudPublication(project.dir, (source) {
        if ((source['libraryAccountId'] ?? source['cloudAccountId'] ?? '')
            .toString()
            .isEmpty) {
          source['libraryAccountId'] = account;
        }
      }, requireWrite: check);
      changed = true;
    }
    if (changed) {
      final projects = await ProjectManager.listProjects();
      final unassigned = await ProjectManager.listProjects(
        includeUnassigned: true,
      );
      check();
      _projects = projects;
      _unassignedProjects = unassigned;
    }
  }

  Future<void> _resumePendingLibrarySync({bool retryOnly = false}) async {
    if (!_finalNavigationEnabled ||
        (!widget.isActive && !retryOnly) ||
        !ProjectManager.accountLibraryEnabled ||
        widget.demoOnly ||
        !_localLibraryLoaded ||
        _projects.isEmpty ||
        _librarySyncRunning ||
        (_librarySyncCooldown?.isActive ?? false) ||
        !_libraryPreferencesLoaded ||
        _cloudError != null ||
        !mounted ||
        ModalRoute.of(context)?.isCurrent != true)
      return;
    final auth = context.read<AuthService>();
    final entitlement = context.read<EntitlementService>();
    if (!auth.isSignedIn ||
        !entitlement.areCloudProjectsEnabled ||
        !entitlement.canUseCapability(SubscriptionCapability.cloudProjects))
      return;
    final generation = auth.sessionGeneration;
    if (retryOnly &&
        !_projects.any((project) =>
            _librarySyncErrors.containsKey(project.dir.path) &&
            _librarySyncErrors[project.dir.path] != 'Choose a version' &&
            _librarySyncCanResume(project))) {
      return;
    }
    _librarySyncRunning = true;
    try {
      for (final project in List<ProjectMeta>.of(_projects)) {
        if (!mounted ||
            (!widget.isActive && !retryOnly) ||
            auth.sessionGeneration != generation ||
            ModalRoute.of(context)?.isCurrent != true)
          return;
        if (retryOnly &&
            (!_librarySyncErrors.containsKey(project.dir.path) ||
                _librarySyncErrors[project.dir.path] == 'Choose a version')) {
          continue;
        }
        if (!_librarySyncCanResume(project) ||
            SharedCloudCachePaths.isManaged(project.dir) ||
            (projectIsFrozenMix(project) &&
                (project.cloudGroupId ?? '').isEmpty) ||
            _localCloudSyncInFlight(project, _cloudProjectForLocal(project)))
          continue;
        try {
          if (!await hasUnsyncedDeviceChanges(project, auth.signedInUser!.userId,
                  verifyAssetContents: false)) {
            _librarySyncErrors.remove(project.dir.path);
            _librarySyncPauses.remove(project.dir.path);
            continue;
          }
          await _syncSavedProject(project);
        } catch (_) {
          if (mounted && auth.sessionGeneration == generation) {
            setState(() => _librarySyncErrors[project.dir.path] = cloudSavePendingLabel);
          }
        }
      }
    } finally {
      _librarySyncRunning = false;
      if (mounted && auth.sessionGeneration == generation) {
        _librarySyncCooldown?.cancel();
        // Retry saved work independently of cloud listing and the visible tab.
        // Start the delay after the attempt, including slow bundle uploads.
        _librarySyncCooldown = Timer(const Duration(minutes: 2), () {
          if (mounted) unawaited(_resumePendingLibrarySync(retryOnly: true));
        });
        if (_projectChangeRefreshPending) _scheduleProjectChangeRefresh();
        setState(() {});
      }
    }
  }

  void _setBrowseSource(_ProjectLibraryTab source) {
    if(!_browseSources.contains(source)) return;
    _clearSelection();
    setState(() => _browseSource=source);
    _scheduleCloudGroupSearch();
    if(source==_ProjectLibraryTab.cloudProjects) unawaited(_refreshCloudProjectsForUi());
  }

  bool _canPrepareDeviceOriginal(ProjectMeta project) => _sharingEntryEnabled &&
      _cloudProjectService.ownerUploadsEnabled && _signedInUserId.isNotEmpty &&
      !SharedCloudCachePaths.isManaged(project.dir) && !projectIsFrozenMix(project) &&
      project.bundledDemoAssetPath==null && (project.cloudProjectId ?? '').isEmpty &&
      (project.cloudAccountId ?? '').isEmpty && (project.cloudGroupId ?? '').isEmpty;

  Future<void> _shareDeviceOriginal(ProjectMeta project) async {
    if (!_canPrepareDeviceOriginal(project)) return;
    final auth = context.read<AuthService>();
    final generation = auth.sessionGeneration, account = auth.signedInUser!.userId;
    bool current() => mounted && auth.sessionGeneration == generation && auth.signedInUser?.userId == account;
    var local = project;
    var cloudId = personalCloudProjectId(account, project.projectId);
    CloudProjectAccessItem? linked;
    var createOriginal = true;
    var published = false;
    final result = await showDialog<Object>(context: context, barrierDismissible: false,
      barrierColor: Colors.black.withValues(alpha: 0.62),
      builder: (_) => CloudProjectShareEntry(
        auth: auth, isEnabled: () => current() && _sharingEntryEnabled,
        resolve: (operation) async {
          try {
            final resolved = await resolveLocalProjectSource(reference: project, operation: operation);
            operation.check();
            local = resolved.meta;
            final source = resolved.project;
            final mismatch = await projectAccountMismatch(
              directory: local.dir, project: source, accountId: account);
            operation.check();
            if (mismatch != null) {
              if (current()) Navigator.of(context).pop('account-mismatch');
              return null;
            }
            cloudId = (source['cloudProjectId'] ?? source['cloud_project_id'] ?? '').toString();
            createOriginal = cloudId.isEmpty;
            linked = null;
            if (createOriginal) {
              cloudId = personalCloudProjectId(account, local.projectId);
              return null;
            }
            // The first autosave may have linked this device copy while its
            // original menu was open. Continue through the existing Owner flow.
            final snapshot = await _cloudProjectService.listProjects(auth: auth);
            operation.check();
            linked = snapshot.cloudProjects.where((item) => item.projectId == cloudId).firstOrNull;
            if (linked == null || !_canPrepareOwnerCloud(linked!)) {
              throw const CloudDownloadException('ACCESS_DENIED',
                'Cloud access could not be confirmed. Your work is saved on this device.');
            }
            if (!linked!.isGrouped) return null;
            final pending = await CloudProjectFamilyPreparation.hasPending(local.dir, account, cloudId);
            operation.check();
            return pending ? null : linked;
          } on CloudDownloadException catch (error) {
            if (error.code == 'LOCAL_PROJECT_UNAVAILABLE' && current()) {
              unawaited(_refresh(showBlockingLoader: false));
            }
            rethrow; // The Share surface owns the localized error and Retry.
          }
        },
        prepare: (onPrepared) => CloudProjectPreparationPanel(
          auth: auth, service: _cloudProjectService, projectId: cloudId,
          directory: local.dir, title: local.name, createOriginal: createOriginal, startImmediately: true,
          workspaceProject: linked?.isWorkspaceProject == true && linked!.ownerUserId != account ? linked : null,
          onPrepared: (result) { published = true; onPrepared(result); }),
        share: _ownerSharePanel,
      ));
    if (!current()) return;
    if (result == 'account-mismatch') await _offerAccountMismatchCopy(local);
    if (result == 'latest' && linked != null) await _openCloudProject(linked!);
    if (result == 'copy') await _saveOwnerConflictCopy(local);
    if (published && current()) {
      ProjectManager.notifyProjectLibraryChanged();
      unawaited(_refresh(includeCloud: true));
    }
  }

  Future<void> _offerAccountMismatchCopy(ProjectMeta project) async {
    final auth = context.read<AuthService>();
    if (!auth.isSignedIn) return;
    final operation = CloudDownloadOperation(auth);
    try {
      final source = await ProjectManager.readProjectJson(project.dir);
      final mismatch = await projectAccountMismatch(
        directory: project.dir, project: source, accountId: operation.accountId,
      );
      operation.check();
      if (!mounted || mismatch == null) return;
      if (!await showProjectAccountMismatchDialog(context, mismatch: mismatch)) return;
      operation.check();
      final copy = await copyAccountMismatchProject(
        source: project.dir, operation: operation, maxProjects: _localProjectLimit(),
      );
      operation.check();
      await _refresh();
      if (mounted) _showLibrarySnackBar(context,
        L10n.translateWithParams(context, 'Saved a separate copy: {name}',
          {'name': p.basename(copy.path)}), tone: AppPopupTone.success);
    } catch (error) {
      if (mounted && auth.sessionGeneration == operation.generation) {
        _showLibrarySnackBar(context,
          accountMismatchCopyError(error),
          tone: AppPopupTone.warning);
      }
    } finally {
      operation.dispose();
    }
  }

  Future<void> _hideSharedGroup(String groupId) async {
    final auth = context.read<AuthService>();
    final operation = CloudDownloadOperation(auth);
    try {
      await _cloudProjectService.setSharedProjectHidden(operation: operation, groupId: groupId, hidden: true);
      operation.check();
      if (!mounted) return;
      _sharedListOperation?.cancel();
      _sharedListOperation = null;
      setState(() {
        _sharedLoading = false;
        _hiddenSharedGroups = {..._hiddenSharedGroups, groupId};
        _sharedProjects.removeWhere((project) => project.groupId == groupId);
        _sharedGroups.remove(groupId);
      });
    } catch (error) {
      if (mounted && auth.sessionGeneration == operation.generation) {
        _showLibrarySnackBar(context, cloudAccessError(error), tone: AppPopupTone.warning);
      }
    } finally {
      operation.dispose();
    }
  }

  Future<void> _refreshSharedProjects({bool loadMore = false}) async {
    if (!mounted || (loadMore && (_sharedLoading || _sharedCursor == null))) {
      return;
    }
    _sharedListOperation?.cancel();
    final auth = context.read<AuthService>();
    if (!_sharingEntryEnabled || !auth.isSignedIn) {
      setState(() {
        _sharedProjects = [];
        _sharedCursor = null;
        _sharedLoading = false;
        _sharedLoaded = false;
        _sharedError = null;
      });
      return;
    }
    final operation = CloudDownloadOperation(auth);
    _sharedListOperation = operation;
    setState(() {
      _sharedLoading = true;
      _sharedError = null;
    });
    try {
      final page = await _cloudProjectService.listSharedProjects(
        operation: operation,
        cursor: loadMore ? _sharedCursor : null,
        includeMembers: true,
      );
      operation.check();
      if (!mounted ||
          _sharedListOperation != operation ||
          !_sharingEntryEnabled) {
        return;
      }
      final rows = <String, CloudProjectAccessItem>{
        if (loadMore)
          for (final row in _sharedProjects)
            '${row.groupId}/${row.projectId}': row,
        for (final row in page.projects) '${row.groupId}/${row.projectId}': row,
      };
      setState(() {
        _sharedProjects = rows.values.where((row) => !page.hiddenGroupIds.contains(row.groupId)).toList();
        _hiddenSharedGroups = page.hiddenGroupIds;
        _rememberCloudGroups(_sharedGroups, page.groups, replace: !loadMore);
        _sharedGroups.removeWhere((id, _) => _hiddenSharedGroups.contains(id));
        _sharedCursor = page.nextCursor;
        _sharedLoaded = true;
      });
      _scheduleCloudGroupSearch();
      if(_cloudProjectService.editorEntryEnabled){
        await Future.wait(page.projects.where((p)=>p.discoveryRole=='viewer' && !p.isWorkspaceProject).map((cloud)async {
          final requestOperation=CloudDownloadOperation(auth);
          unawaited(operation.aborted.then((_)=>requestOperation.cancel()));
          try {
            final request=await _cloudProjectService.myEditRequest(operation:requestOperation,project:cloud);
            operation.check();requestOperation.check();
            if(mounted && _sharedListOperation==operation)setState(()=>_sharedEditRequests[cloud.groupId]=request);
          } catch (_) { /* Status availability does not hide an authorized Shared row. */ }
          finally{requestOperation.dispose();}
        }));
      }
    } catch (error) {
      if (mounted &&
          _sharedListOperation == operation &&
          auth.sessionGeneration == operation.generation) {
        setState(() {
          _sharedErrorLoadMore = loadMore &&
              !(error is CloudSharingException && error.code == 'INVALID_CURSOR');
          _sharedError = error is CloudSharingException
              ? error.message
              : 'Could not load shared projects. Please retry.';
        });
      }
    } finally {
      operation.dispose();
      if (_sharedListOperation == operation) {
        _sharedListOperation = null;
        if (mounted) setState(() => _sharedLoading = false);
      }
    }
  }

  bool _canPrepareOwnerCloud(CloudProjectAccessItem project) =>
      _sharingEntryEnabled && _cloudProjectService.ownerUploadsEnabled &&
      (project.isWorkspaceProject ? project.canManageAccess : project.ownerUserId == _signedInUserId) && project.status == 'active' &&
      project.isBundleStorage && (!project.isGrouped || {'original', 'frozen'}.contains(project.memberKind));

  Future<void> _shareOwnerProject(CloudProjectAccessItem project) async {
    if (!_sharingEntryEnabled) return;
    final auth = context.read<AuthService>();
    final generation = auth.sessionGeneration;
    final account = auth.signedInUser?.userId;
    bool current() => mounted && auth.sessionGeneration == generation && auth.signedInUser?.userId == account;
    if (project.isWorkspaceProject && project.ownerUserId != account) {
      if (!project.canManageAccess) return;
      final preparationId = const Uuid().v4();
      await showDialog<Object>(context: context, barrierDismissible: false,
        barrierColor: Colors.black.withValues(alpha: 0.62),
        builder: (_) => CloudProjectShareEntry(
          auth: auth, initialProject: project.isGrouped ? project : null,
          isEnabled: () => current() && _sharingEntryEnabled,
          resolve: (operation) => project.isGrouped
            ? _cloudProjectService.resolveInvitation(operation: operation, groupId: project.groupId, projectId: project.projectId)
            : _cloudProjectService.prepareWorkspaceSharing(operation: operation, project: project, operationId: preparationId),
          prepare: (_) => throw StateError('Workspace preparation must return an authoritative project.'),
          share: _ownerSharePanel,
        ));
      if (current()) unawaited(_refresh(includeCloud: true));
      return;
    }
    final candidate = _localProjectForCloud(project);
    final local = candidate?.cloudProjectId == project.projectId && (!projectIsFrozenMix(candidate!) || project.memberKind == 'frozen' && candidate.cloudGroupId == project.groupId) ? candidate : null;
    if (!project.isGrouped && !_canPrepareOwnerCloud(project)) return;
    if (local == null && !project.isGrouped) {
      final open = await showDialog<bool>(context:context,builder:(context) => CloudProjectNoticeDialog(
        title: Text(L10n.translate(context, "Open before preparing")),content: Text(L10n.translate(context, "Open this cloud Original on this device first. Its verified working revision will be used for preparation.")),
        actions:[AccountGlassAction(onPressed:() => Navigator.pop(context,false),child: Text(L10n.translate(context, "Cancel"))),
          AccountGlassAction(primary: true, onPressed:() => Navigator.pop(context,true),child: Text(L10n.translate(context, "Open")))]));
      if (open == true && current()) await _openCloudProject(project);
      return;
    }
    var published = false;
    final result = await showDialog<Object>(context: context, barrierDismissible: false,
      barrierColor: Colors.black.withValues(alpha: 0.62),
      builder: (_) => CloudProjectShareEntry(
        auth: auth, initialProject: project.isGrouped ? project : null,
        isEnabled: () => current() && _sharingEntryEnabled,
        resolve: (operation) async {
          if (!project.isGrouped) return null;
          // Only unfinished first preparation needs a publication flow. Newer
          // device edits and pending saves do not prevent sharing the accepted snapshot.
          final pending = _cloudProjectService.ownerUploadsEnabled && local != null && await CloudProjectFamilyPreparation.hasPending(
            local.dir, operation.accountId, project.projectId);
          operation.check();
          return pending ? null : project;
        },
        prepare: (onPrepared) => CloudProjectPreparationPanel(
          auth: auth, service: _cloudProjectService, projectId: project.projectId,
          directory: local!.dir, title: project.name, startImmediately: true,
          workspaceProject: project.isWorkspaceProject && project.ownerUserId != account ? project : null,
          onPrepared: (accepted) { published = true; onPrepared(accepted); }),
        share: _ownerSharePanel,
      ));
    if (!current()) return;
    if (result == 'latest') await _openCloudProject(project);
    if (result == 'copy' && local != null) await _saveOwnerConflictCopy(local);
    if (published && current()) {
      ProjectManager.notifyProjectLibraryChanged();
      unawaited(_refresh(includeCloud: true));
    }
  }

  Future<void> _saveOwnerConflictCopy(ProjectMeta project) async {
    final auth = context.read<AuthService>();
    final operation = CloudDownloadOperation(auth);
    final access = DawProjectAccessPolicy.local();
    void checkSession() {
      if (auth.sessionGeneration != operation.generation || auth.signedInUser?.userId != operation.accountId) access.dispose();
    }
    auth.addListener(checkSession);
    try {
      operation.check();
      final location = await chooseCreationLocation();
      if (location == null) return;
      operation.check();
      final copy = await saveIndependentDawProjectCopy(source: project.dir, access: access,
        cloudWorkspaceId: location.workspaceId, cloudOrganizationId: location.organizationId,
        maxProjects: _localProjectLimit(), useCompatibleAudio: false,
        commentsSnapshot: await _portableCommentsSnapshot(project.dir, operation, access: access));
      operation.check();
      if (mounted) await _openProject(copy, checkCloud: false);
    } catch (error) {
      if (mounted && auth.sessionGeneration == operation.generation) {
        _showLibrarySnackBar(context, 'The copy could not be opened. Your source work is kept.', tone: AppPopupTone.warning);
      }
    } finally {
      auth.removeListener(checkSession);
      access.dispose();
      operation.dispose();
    }
  }

  Future<void> _resolveOwnerPublicationConflict(ProjectMeta project) async {
    final auth = context.read<AuthService>();
    final generation = auth.sessionGeneration;
    final account = auth.signedInUser?.userId;
    final choice = await showDialog<String>(context: context, builder: (context) => CloudProjectNoticeDialog(
      title:  Text(L10n.translate(context, "Project versions differ")),
      content:  Text(L10n.translate(context, "This project changed on this device and in the cloud. Your device copy is saved. Open the cloud version, or save your changes as a separate project.")),
      actions: [AccountGlassAction(onPressed: () => Navigator.pop(context), child:  Text(L10n.translate(context, "Cancel"))),
        AccountGlassAction(onPressed: () => Navigator.pop(context, 'copy'), child:  Text(L10n.translate(context, "Save a copy"))),
        AccountGlassAction(primary: true, onPressed: () => Navigator.pop(context, 'latest'), child:  Text(L10n.translate(context, "Open latest")))]));
    if (!mounted || auth.sessionGeneration != generation || auth.signedInUser?.userId != account) return;
    if (choice == 'copy') await _saveOwnerConflictCopy(project);
    if (choice == 'latest') await _openProject(project.dir);
  }

  Widget _ownerSharePanel(CloudProjectAccessItem project, [bool hasPluginPlaybackLimitations = false, Future<void>? accessReady]) {
    final auth = context.read<AuthService>();
    return CloudProjectSharePanel(
      auth: auth,
      service: _cloudProjectService,
      project: project,
      hasPluginPlaybackLimitations: hasPluginPlaybackLimitations,
      accessReady: accessReady,
      attempt: _invitationAttempts.putIfAbsent(project.groupId, CloudViewerInvitationAttempt.new),
      removalAttempts: _removalAttempts.putIfAbsent(project.groupId, () => {}),
      isEnabled: () => mounted && _sharingEntryEnabled &&
          _cloudProjectService.canManageProjectAccess(project, _signedInUserId),
    );
  }

  CloudProjectAccessItem? _shareableCloudForLocal(ProjectMeta project) {
    if (!_sharingEntryEnabled ||
        (projectIsFrozenMix(project) && (project.cloudGroupId ?? '').isEmpty) ||
        ((project.cloudAccountId ?? '').isNotEmpty && project.cloudAccountId != _signedInUserId)) {
      return null;
    }
    for (final cloud in _cloudProjects) {
      if (matchesGroupedCloudCache(project, cloud, _signedInUserId) &&
          (_cloudProjectService.canManageProjectAccess(cloud, _signedInUserId) || _canPrepareOwnerCloud(cloud))) {
        return cloud;
      }
    }
    return null;
  }

  String _projectActionKeyToken(String name) =>
      Uri.encodeComponent(name.trim());

  String _friendlyLoadError(Object error) {
    final raw = error.toString().toLowerCase();
    if (raw.contains('path_provider') ||
        raw.contains('getapplicationdocumentspath') ||
        raw.contains('shared_preferences') ||
        raw.contains('channel-error')) {
      return 'Projects are temporarily unavailable on this device. Please try again in a moment.';
    }
    return 'We couldn\'t load your projects right now. Please try again.';
  }

  String _cleanCloudError(Object error) {
    final raw = error.toString();
    final marker = raw.indexOf('): ');
    if (marker >= 0 && marker + 3 < raw.length) {
      return raw.substring(marker + 3).trim();
    }
    return raw.replaceFirst('Exception: ', '').replaceFirst('StateError: ', '');
  }

  bool get _cloudProjectsFeatureEnabled {
    try {
      return context.read<EntitlementService>().areCloudProjectsEnabled;
    } catch (_) {
      return false;
    }
  }

  String get _signedInUserId =>
      context.read<AuthService>().signedInUser?.userId.trim() ?? '';

  bool _canDeleteCloudProject(CloudProjectAccessItem cloud) {
    final userId = _signedInUserId;
    return cloud.canWrite &&
        userId.isNotEmpty &&
        cloud.ownerUserId.trim() == userId;
  }

  void _replaceCloudProjects(List<CloudProjectAccessItem> projects) {
    _cloudProjects = projects;
    final validProjectIds = projects
        .where(_canSelectCloudProject)
        .map((project) => project.projectId)
        .toSet();
    _selectedCloudProjectIds.retainAll(validProjectIds);
  }

  void _clearCloudProjectState() {
    _cloudProjects = <CloudProjectAccessItem>[];
    _selectedCloudProjectIds.clear();
    _cloudStorage = null;
    _cloudError = null;
    _cloudLoading = false;
    _cloudSnapshotLoaded = false;
    _ownedGroupsLoaded = false;
    _cloudRefreshCooldown?.cancel();
    _cloudRefreshCooldown = null;
  }

  @override
  void initState() {
    super.initState();
    ProjectInvitationDestinations.instance.addListener(
      _handleProjectDestination,
    );
    _handleProjectDestination();
    final injectedCloudService =
        widget.cloudProjectService ?? context.read<CloudProjectService?>();
    _ownsCloudProjectService = injectedCloudService == null;
    _cloudProjectService = injectedCloudService ?? CloudProjectService();
    if (widget.demoOnly) {
      _libraryTab = _ProjectLibraryTab.demoProjects;
    } else if (_finalNavigationEnabled) {
      _libraryTab = _ProjectLibraryTab.browse;
    }
    _libraryPageController = PageController(
      initialPage: _visibleLibraryTabs.indexOf(_libraryTab),
    );
    _libraryScrollControllers = {
      for (final tab in _ProjectLibraryTab.values) tab: ScrollController(),
    };
    _searchFocusNode.addListener(() {
      if (!mounted) return;
      setState(() {});
    });
    _searchController.addListener(_handleProjectSearchChanged);
    ProjectManager.projectLibraryRevision.addListener(
      _handleProjectLibraryChanged,
    );
    _observedCloudProjectSyncs = Set<String>.from(
      ProjectManager.cloudProjectSyncInFlight.value,
    );
    ProjectManager.cloudProjectSyncInFlight.addListener(
      _handleCloudProjectSyncActivityChanged,
    );
    final cachedProjects = _cachedProjects;
    final cachedBundledDemoProjects = _cachedBundledDemoProjects;
    if (_cachedAccount ==
            (context.read<AuthService>().signedInUser?.userId ?? '') &&
        cachedProjects != null && cachedBundledDemoProjects != null) {
      _projects = List<ProjectMeta>.from(cachedProjects);
      _bundledDemoProjects = List<BundledDemoProjectAsset>.from(
        cachedBundledDemoProjects,
      );
      _loading = false;
      unawaited(_refresh(includeCloud: _finalNavigationEnabled, showBlockingLoader: false));
    } else {
      _refresh(includeCloud: _finalNavigationEnabled);
    }
    unawaited(_loadCloudPreferences());
    if (_finalNavigationEnabled && ProjectManager.accountLibraryEnabled) {
      _libraryRetryTimer = Timer.periodic(_cloudRefreshInterval, (_) {
        if (mounted && ModalRoute.of(context)?.isCurrent == true) {
          if (widget.isActive) {
            unawaited(_refreshCloudProjectsForUi());
          } else {
            unawaited(_resumePendingLibrarySync(retryOnly: true));
          }
        }
      });
    }

    // Cold start
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final initial = OpenMixroomService.consumeInitialPathOnce();
      // An explicit file open supersedes and consumes an older Settings return.
      await _restoreMicrophoneSettingsProject(allowOpening: initial == null);
      if (initial != null) {
        await _importProjectFromIncomingFile(File(initial));
      }
      final pendingDrops = DesktopFileIngressService.consumePendingBatches();
      for (final items in pendingDrops) {
        await _handleDesktopFinderDrop(items);
      }
    });

    // Warm start
    _importSub = OpenMixroomService.stream.listen((path) async {
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        await _importProjectFromIncomingFile(File(path));
      });
    });
    _desktopDropSub = DesktopFileIngressService.stream.listen((items) async {
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        await _handleDesktopFinderDrop(items);
      });
    });
  }

  Future<void> _restoreMicrophoneSettingsProject({bool allowOpening = true}) async {
    if (!Platform.isIOS || widget.demoOnly || !mounted) return;
    final auth = context.read<AuthService>();
    final accountId = auth.signedInUser?.userId;
    final generation = auth.sessionGeneration;
    if (accountId == null) return;
    try {
      final path = await MicrophoneSettingsReturn.instance
          .consumeAfterRestart(accountId);
      bool anotherOpenPending() =>
          ProjectInvitationDestinations.instance.pending != null ||
          _destinationBusy || _cloudProjectsInFlight.isNotEmpty || _filePickerInFlight;
      if (!allowOpening || path == null || !mounted || anotherOpenPending()) {
        return;
      }
      final directory = Directory(relocateIosLibraryPath(path, await ProjectManager.libraryDirectory()));
      if (!await directory.exists()) return;
      await _refresh(showBlockingLoader: false);
      if (!mounted || auth.sessionGeneration != generation ||
          auth.signedInUser?.userId != accountId ||
          anotherOpenPending() ||
          ModalRoute.of(context)?.isCurrent != true) {
        return;
      }
      await _openProject(directory);
    } catch (error) {
      debugPrint('Could not restore project after microphone Settings: $error');
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final sharingAuth = context.read<AuthService>();
    if (_sharingAuth != sharingAuth) {
      _sharingAuth?.removeListener(_handleSharingAuthChanged);
      _sharingAuth = sharingAuth;
      _sharingGeneration = sharingAuth.sessionGeneration;
      _sharingAccount = sharingAuth.signedInUser?.userId;
      sharingAuth.addListener(_handleSharingAuthChanged);
    }
    final userId =
        context.read<AuthService>().signedInUser?.userId.trim() ?? '';
    final previousUserId = _selectionAccountUserId;
    if (previousUserId != null && previousUserId != userId) {
      _selectedCloudProjectIds.clear();
      if (_activeSourceTab == _ProjectLibraryTab.cloudProjects) {
        _selectionModePinned = false;
      }
    }
    _selectionAccountUserId = userId;
  }

  @override
  void didUpdateWidget(covariant ProjectsScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.isActive && oldWidget.scrollToTopSignal != widget.scrollToTopSignal) {
      _scrollCurrentLibraryTabToTop();
    }
    if (!widget.isActive) {
      _projectChangeRefreshTimer?.cancel();
    } else if (!oldWidget.isActive) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !widget.isActive) return;
        if (_projectChangeRefreshPending) {
          _scheduleProjectChangeRefresh();
        } else {
          unawaited(_refreshCloudProjectsForUi());
        }
      });
    }
  }

  Future<void> _loadCloudPreferences() async {
    final auth = context.read<AuthService>();
    final account = auth.signedInUser?.userId;
    final generation = auth.sessionGeneration;
    final workspaceId = await CloudSyncPreferences.loadDefaultWorkspaceId();
    if (!mounted || auth.sessionGeneration != generation || auth.signedInUser?.userId != account) return;
    setState(() {
      _libraryPreferencesLoaded = true;
      _selectedCloudWorkspaceId = workspaceId;
    });
    if (!_loading) unawaited(_resumePendingLibrarySync());
  }

  Future<void> _setSelectedCloudWorkspace(String workspaceId) async {
    final normalized = workspaceId.trim();
    if (_selectedCloudWorkspaceId == normalized) return;
    setState(() => _selectedCloudWorkspaceId = normalized);
    await CloudSyncPreferences.saveDefaultWorkspaceId(normalized);
    _scheduleCloudGroupSearch();
  }

  @override
  void dispose() {
    ProjectInvitationDestinations.instance.removeListener(
      _handleProjectDestination,
    );
    _destinationOperation?.cancel();
    _libraryRetryTimer?.cancel();
    _cloudRefreshCooldown?.cancel();
    _librarySyncCooldown?.cancel();
    _projectChangeRefreshTimer?.cancel();
    _sharingAuth?.removeListener(_handleSharingAuthChanged);
    _sharedListOperation?.cancel();
    _ownedGroupOperation?.cancel();
    _cloudGroupSearchTimer?.cancel();
    _cloudGroupSearchGeneration++;
    for (final operation in _cloudGroupMemberOperations.values) { operation.cancel(); }
    _importSub?.cancel();
    _desktopDropSub?.cancel();
    ProjectManager.projectLibraryRevision.removeListener(
      _handleProjectLibraryChanged,
    );
    ProjectManager.cloudProjectSyncInFlight.removeListener(
      _handleCloudProjectSyncActivityChanged,
    );
    for (final operation in _verifiedCloudOperations) {
      operation.cancel();
    }
    if (_ownsCloudProjectService) {
      _cloudProjectService.close();
    }
    _libraryPageController.dispose();
    _libraryTabsScrollController.dispose();
    for (final controller in _libraryScrollControllers.values) {
      controller.dispose();
    }
    _searchFocusNode.dispose();
    _searchController.dispose();
    super.dispose();
  }

  void _scrollCurrentLibraryTabToTop() {
    final controller = _libraryScrollControllers[_activeSourceTab];
    if (controller == null || !controller.hasClients) return;
    if (MediaQuery.disableAnimationsOf(context)) {
      controller.jumpTo(0);
      return;
    }
    unawaited(
      controller.animateTo(
        0,
        duration: const Duration(milliseconds: 280),
        curve: Curves.easeOutCubic,
      ),
    );
  }

  void _handleProjectLibraryChanged() {
    if (!mounted) return;
    _scheduleProjectChangeRefresh();
  }

  void _scheduleProjectChangeRefresh() {
    _projectChangeRefreshPending = true;
    if (!widget.isActive) return;
    if (_librarySyncRunning || ProjectManager.cloudProjectSyncInFlight.value.isNotEmpty) return;
    _projectChangeRefreshTimer?.cancel();
    _projectChangeRefreshTimer = Timer(const Duration(milliseconds: 200), () {
      if (!mounted || !widget.isActive) return;
      if (_librarySyncRunning || ProjectManager.cloudProjectSyncInFlight.value.isNotEmpty) return;
      _projectChangeRefreshPending = false;
      unawaited(_finishSettlingCloudProjectSyncs(Set.of(_settlingCloudProjectSyncs)));
    });
  }

  void _handleCloudProjectSyncActivityChanged() {
    if (!mounted) return;
    final current = Set<String>.from(
      ProjectManager.cloudProjectSyncInFlight.value,
    );
    final started = current.difference(_observedCloudProjectSyncs);
    final completed = _observedCloudProjectSyncs.difference(current);
    _observedCloudProjectSyncs = current;
    _settlingCloudProjectSyncs.addAll(completed);
    setState(() => _selectedCloudProjectIds.removeAll(started));
    if (completed.isNotEmpty) {
      _scheduleProjectChangeRefresh();
    }
  }

  Future<void> _finishSettlingCloudProjectSyncs(Set<String> projectIds) async {
    await _refresh(includeCloud: true, showBlockingLoader: false);
    if (!mounted) return;
    _settlingCloudProjectSyncs.removeAll(projectIds);
    setState(() {});
  }

  Future<void> _handleDesktopFinderDrop(List<DesktopFileDropItem> items) async {
    if (!Platform.isMacOS || items.isEmpty) return;
    final mixroomItems = items.where((item) => item.isMixroom).toList();
    if (mixroomItems.isEmpty) return;
    for (final item in mixroomItems) {
      if (!mounted) return;
      await _importProjectFromIncomingFile(File(item.path));
    }
  }

  Future<void> _refresh({
    bool includeCloud = false,
    bool showBlockingLoader = true,
  }) {
    _projectRefreshQueued = true;
    _queuedProjectRefreshIncludeCloud |= includeCloud;
    _queuedProjectRefreshShowBlockingLoader |= showBlockingLoader;

    final active = _projectRefreshInFlight;
    if (active != null) return active;

    final task = _drainProjectRefreshes();
    _projectRefreshInFlight = task;
    return task.whenComplete(() {
      if (identical(_projectRefreshInFlight, task)) {
        _projectRefreshInFlight = null;
      }
    });
  }

  Future<void> _drainProjectRefreshes() async {
    while (mounted && _projectRefreshQueued) {
      final includeCloud = _queuedProjectRefreshIncludeCloud;
      final showBlockingLoader = _queuedProjectRefreshShowBlockingLoader;
      _projectRefreshQueued = false;
      _queuedProjectRefreshIncludeCloud = false;
      _queuedProjectRefreshShowBlockingLoader = false;
      await _refreshOnce(
        includeCloud: includeCloud,
        showBlockingLoader: showBlockingLoader,
      );
    }
  }

  Future<void> _refreshOnce({
    required bool includeCloud,
    required bool showBlockingLoader,
  }) async {
    final shouldShowBlockingLoader =
        showBlockingLoader &&
        _projects.isEmpty &&
        (widget.hideDemoProjects || _bundledDemoProjects.isEmpty);
    if (shouldShowBlockingLoader) {
      setState(() {
        _loading = true;
        _loadError = null;
        _cloudError = null;
      });
    } else {
      setState(() {
        _loadError = null;
        _cloudError = null;
      });
    }
    final displayAuth = context.read<AuthService>();
    final displayAccount = displayAuth.signedInUser?.userId ?? '';
    final displayGeneration = displayAuth.sessionGeneration;
    // The always-mounted library also preloads the Demo tab. Hiding that tab
    // must not populate its shared cache with an artificial empty result.
    final bundledDemoProjectsFuture =
        ProjectManager.listBundledDemoProjectAssets();
    try {
      if (displayAccount.isNotEmpty) {
        try {
          await SharedCloudCacheStore(await ProjectManager.libraryDirectory())
            .recoverDraftReplacements(displayAccount, requireCurrent: () {
              if (!mounted || displayAuth.sessionGeneration != displayGeneration ||
                  displayAuth.signedInUser?.userId != displayAccount) {
                throw const CloudDownloadException('CANCELLED', 'Recovery was cancelled.');
              }
            });
        } catch (error) {
          if (error is CloudDownloadException && error.code == 'CANCELLED') rethrow;
          if (!mounted || displayAuth.sessionGeneration != displayGeneration) return;
          // Recipient failures block shared opening, not unrelated local projects.
          _showLibrarySnackBar(context, 'Shared device recovery needs attention. Its files are kept.', tone: AppPopupTone.warning);
        }
      }
      final projects = await ProjectManager.listProjects();
      if (!mounted || displayAuth.sessionGeneration != displayGeneration ||
          (displayAuth.signedInUser?.userId ?? '') != displayAccount) return;
      _projects = projects;
      _localLibraryLoaded = true;
      // A save can succeed in the editor after a library attempt was deferred.
      // Persisted clean baselines retire the old card message immediately.
      for (final project in projects) {
        if (!_librarySyncErrors.containsKey(project.dir.path) ||
            _librarySyncErrors[project.dir.path] == 'Choose a version') continue;
        try {
          final dirty = await hasUnsyncedDeviceChanges(project, displayAccount,
              verifyAssetContents: false);
          if (!mounted || displayAuth.sessionGeneration != displayGeneration) return;
          if (!dirty) {
            _librarySyncErrors.remove(project.dir.path);
            _librarySyncPauses.remove(project.dir.path);
          }
        } catch (_) { /* A failed check cannot clear a pending save. */ }
      }
      final unassigned = ProjectManager.accountLibraryEnabled
          ? await ProjectManager.listProjects(includeUnassigned: true) : <ProjectMeta>[];
      if (!mounted || displayAuth.sessionGeneration != displayGeneration) return;
      _unassignedProjects = unassigned;
      final displayRoles = <String,String>{};
      final verifiedFamilies = <String,String>{};
      final ownerNames = <String,String>{};
      final saveStates = <String,String>{};
      if (displayAccount.isNotEmpty) {
        final accessStore = SharedCloudCacheStore(await ProjectManager.libraryDirectory());
        for (final project in _projects) {
          if (!SharedCloudCachePaths.belongsToAccount(project.dir, displayAccount)) continue;
          try {
            final record = await accessStore.readFor(project.dir, displayAccount);
            displayRoles[project.dir.path] = record.currentRole;
            verifiedFamilies[project.dir.path] = 'cloud:${record.verified.accountId}:${record.verified.groupId}';
            ownerNames[project.dir.path] = record.ownerDisplayName;
            if (record.isEditor) saveStates[project.dir.path] = await record.hasLocalChanges(verifyAssetContents: false) ? 'Saved on this device' : 'Up to date in cloud';
          }
          catch (error) {
            if (error is CloudDownloadException && error.code == 'CANCELLED') rethrow;
            if (!mounted || displayAuth.sessionGeneration != displayGeneration) return;
            // A damaged retained asset must not blank unrelated library rows.
            saveStates[project.dir.path] = 'Device copy needs recovery';
          }
        }
      }
      if (!mounted) return;
      if (displayAuth.sessionGeneration == displayGeneration && displayAuth.signedInUser?.userId == displayAccount) {
        _recipientDisplayRoles..clear()..addAll(displayRoles);
        _verifiedRecipientFamilies..clear()..addAll(verifiedFamilies);
        _recipientOwnerNames..clear()..addAll(ownerNames);
        _recipientSaveStates..clear()..addAll(saveStates);
        try {
          _orphanedDeviceDrafts = displayAccount.isEmpty ? [] :
            await SharedCloudDraftRecovery.orphaned(await ProjectManager.libraryDirectory(), displayAccount,
              requireCurrent: () {
                if (!mounted || displayAuth.sessionGeneration != displayGeneration ||
                    displayAuth.signedInUser?.userId != displayAccount) {
                  throw const CloudDownloadException('CANCELLED', 'Recovery was cancelled.');
                }
              });
        } catch (error) {
          if (error is CloudDownloadException && error.code == 'CANCELLED') return;
          _orphanedDeviceDrafts = [];
        }
      }

      if (!mounted || displayAuth.sessionGeneration != displayGeneration ||
          (displayAuth.signedInUser?.userId ?? '') != displayAccount) return;
      if (_cachedAccount != displayAccount) {
        _cachedBundledDemoProjects = null;
      }
      _cachedAccount = displayAccount;
      _cachedProjects = List<ProjectMeta>.from(_projects);

      Future<void> refreshDemos() async {
        final demos = await bundledDemoProjectsFuture;
        final dismissed =
            await ProjectManager.listDismissedBundledDemoAssetPaths();
        if (!mounted || displayAuth.sessionGeneration != displayGeneration ||
            (displayAuth.signedInUser?.userId ?? '') != displayAccount) {
          return;
        }
        final imported = _projects
            .map((project) => project.bundledDemoAssetPath)
            .whereType<String>()
            .toSet();
        setState(() {
          _bundledDemoProjects = demos
              .where((demo) =>
                  !imported.contains(demo.assetPath) &&
                  !dismissed.contains(demo.assetPath))
              .toList(growable: false);
          _cachedBundledDemoProjects = List.of(_bundledDemoProjects);
        });
      }

      final demoRefresh = refreshDemos();
      if (widget.hideDemoProjects) {
        // Preloading another tab must not delay local or cloud library state.
        unawaited(demoRefresh.catchError((Object error) {
          debugPrint('Demo project preload failed: $error');
        }));
      } else {
        await demoRefresh;
      }
      if (!mounted) return;
      if (displayAuth.sessionGeneration != displayGeneration ||
          (displayAuth.signedInUser?.userId ?? '') != displayAccount) {
        return;
      }
      _seedCloudProjectsFromEntitlementCache();
      if (mounted) {
        setState(() => _loading = false);
      }
      // Render device history before an optional network refresh. Cloud
      // availability must not keep already-enumerated local projects hidden.
      await _refreshRecent();
      if (!_cloudProjectsFeatureEnabled || widget.demoOnly) {
        _clearCloudProjectState();
        if (_activeSourceTab == _ProjectLibraryTab.cloudProjects) {
          if(_finalNavigationEnabled) { _setBrowseSource(_ProjectLibraryTab.yourProjects); }
          else { _setLibraryTab(_ProjectLibraryTab.yourProjects); }
        }
        if (mounted) {
          setState(() {});
        }
        await _refreshRecent();
        return;
      }
      final hasCloudLinkedLocalProjects = _projects.any(
        (project) => (project.cloudProjectId ?? '').trim().isNotEmpty,
      );
      final signedIn = displayAuth.isSignedIn;
      if (includeCloud ||
          _activeSourceTab == _ProjectLibraryTab.cloudProjects ||
          hasCloudLinkedLocalProjects ||
          (signedIn && _projects.isNotEmpty && _cloudProjects.isEmpty)) {
        await _refreshCloudProjectsSilently(showLoading: !_cloudSnapshotLoaded);
        if (_finalNavigationEnabled && _sharingEntryEnabled) await _refreshOwnedGroups();
      }
      if (!mounted || displayAuth.sessionGeneration != displayGeneration ||
          (displayAuth.signedInUser?.userId ?? '') != displayAccount) {
        return;
      }
      await _persistCloudLinksForLocalMatches();
      await _associateLegacyProjects(displayAuth, displayGeneration);
      await _refreshRecent();
      unawaited(_resumePendingLibrarySync());
      if (mounted) {
        setState(() {});
      }
    } catch (e) {
      if (!mounted || displayAuth.sessionGeneration != displayGeneration ||
          (displayAuth.signedInUser?.userId ?? '') != displayAccount) return;
      _projects = <ProjectMeta>[];
      _bundledDemoProjects = <BundledDemoProjectAsset>[];
      _replaceCloudProjects(const <CloudProjectAccessItem>[]);
      _loadError = _friendlyLoadError(e);
    } finally {
      if (mounted) {
        setState(() => _loading = false);
      }
    }
  }

  void _seedCloudProjectsFromEntitlementCache() {
    if (!_cloudProjectsFeatureEnabled) {
      _clearCloudProjectState();
      return;
    }
    // Entitlement data bootstraps the list; it must not replace a live snapshot.
    if (_cloudSnapshotLoaded) return;
    final snapshot = context.read<EntitlementService>().cloudProjectsAccess;
    if (snapshot == null) return;
    _replaceCloudProjects(snapshot.cloudProjects);
    _cloudStorage = snapshot.storage;
    _cloudSnapshotLoaded = true;
    _cloudError = null;
  }

  Future<void> _refreshCloudProjectsSilently({bool showLoading = true}) async {
    if (_cloudRefreshInFlight != null) {
      await _cloudRefreshInFlight;
      return;
    }
    final completer = Completer<void>();
    _cloudRefreshInFlight = completer.future;
    if (!_cloudProjectsFeatureEnabled) {
      _clearCloudProjectState();
      _cloudRefreshInFlight = null;
      completer.complete();
      return;
    }
    final auth = context.read<AuthService>();
    if (!auth.isSignedIn) {
      _clearCloudProjectState();
      _cloudRefreshInFlight = null;
      completer.complete();
      return;
    }
    final generation = auth.sessionGeneration;
    final account = auth.signedInUser?.userId;
    bool current() => mounted && auth.sessionGeneration == generation &&
        auth.signedInUser?.userId == account;
    if (showLoading) {
      _cloudLoading = true;
    }
    try {
      final snapshot = await _cloudProjectService.listProjects(auth: auth);
      if (!current()) return;
      _replaceCloudProjects(snapshot.cloudProjects);
      _cloudStorage = snapshot.storage;
      _cloudSnapshotLoaded = true;
      _cloudRefreshCooldown?.cancel();
      _cloudRefreshCooldown = Timer(_cloudRefreshInterval, () {});
      _cloudError = null;
    } catch (e) {
      if (current()) _cloudError = _cleanCloudError(e);
    } finally {
      if (showLoading && current()) {
        _cloudLoading = false;
      }
      if (identical(_cloudRefreshInFlight, completer.future)) {
        _cloudRefreshInFlight = null;
      }
      if (!completer.isCompleted) {
        completer.complete();
      }
    }
  }

  Future<void> _persistCloudLinksForLocalMatches() async {
    if (!_cloudProjectsFeatureEnabled) return;
    if (_projects.isEmpty || _cloudProjects.isEmpty) return;
    for (final cloud in _cloudProjects) {
      if (!cloud.isBundleStorage || cloud.isGrouped) continue;
      final local = _localProjectForCloud(cloud);
      if (local == null) continue;
      if (SharedCloudCachePaths.isManaged(local.dir)) {
        continue;
      }
      final currentCloudProjectId = (local.cloudProjectId ?? '').trim();
      if (currentCloudProjectId == cloud.projectId &&
          local.cloudDocumentRevision == cloud.documentRevision) {
        continue;
      }
      try {
        final json = await ProjectManager.readProjectJson(local.dir);
        final jsonCloudProjectId =
            (json['cloudProjectId'] ?? json['cloud_project_id'] ?? '')
                .toString()
                .trim();
        final rawJsonCloudRevision =
            json['cloudDocumentRevision'] ?? json['cloud_document_revision'];
        final jsonCloudRevision = rawJsonCloudRevision is num
            ? rawJsonCloudRevision.toInt()
            : int.tryParse((rawJsonCloudRevision ?? '').toString().trim());
        if (jsonCloudProjectId == cloud.projectId &&
            jsonCloudRevision == cloud.documentRevision) {
          continue;
        }
        // A cloud-list refresh only discovers that a newer revision exists.
        // It must not mark an older local bundle as current without first
        // downloading that bundle. Doing so can make a mobile opener select
        // stale plugin source instead of its compatible audio projection.
        if (jsonCloudProjectId == cloud.projectId &&
            jsonCloudRevision != null &&
            jsonCloudRevision != cloud.documentRevision) {
          continue;
        }
        json['cloudProjectId'] = cloud.projectId;
        json['cloudDocumentRevision'] = cloud.documentRevision;
        json['cloudSyncedAt'] = (cloud.updatedAt ?? DateTime.now())
            .toUtc()
            .toIso8601String();
        await ProjectManager.writeProjectJson(local.dir, json);
      } catch (error) {
        debugPrint('Failed to persist local cloud project link: $error');
      }
    }
  }

  Object? _preparingLocalProjectOpen;

  Future<void> _openProject(
    Directory dir, {
    AudioEditorInitialAction? initialAction,
    bool checkCloud = true,
  }) async {
    if (!mounted || _preparingLocalProjectOpen != null) return;
    final attempt = Object();
    _preparingLocalProjectOpen = attempt;
    try {
      await _openProjectImpl(dir, initialAction: initialAction, checkCloud: checkCloud);
    } finally {
      if (identical(_preparingLocalProjectOpen, attempt)) {
        _preparingLocalProjectOpen = null;
      }
    }
  }

  Future<void> _openProjectImpl(
    Directory dir, {
    AudioEditorInitialAction? initialAction,
    bool checkCloud = true,
  }) async {
    if (SharedCloudCachePaths.isManaged(dir)) {
      await _openCachedRecipient(dir, initialAction: initialAction,
          refresh: checkCloud && initialAction == null);
      return;
    }
    showLoadingDialog(context, message: L10n.translate(context, 'Opening project…'));
    ProjectMeta? meta;
    var savingLocal = false;
    try {
      final recoveryAuth=context.read<AuthService>();
      final recoveryAccount=recoveryAuth.signedInUser?.userId,recoveryGeneration=recoveryAuth.sessionGeneration;
      if (ProjectManager.accountLibraryEnabled) {
        final source = await ProjectManager.readProjectJson(dir);
        if (!mounted || recoveryAuth.sessionGeneration != recoveryGeneration ||
            recoveryAccount == null || recoveryAccount.isEmpty ||
            (source['libraryAccountId'] ?? source['cloudAccountId']) != recoveryAccount) return;
      }
      meta = _projectMetaForDirectory(dir);
      savingLocal = meta != null && _localCloudSaveInFlight(meta);
      // Uploads publish a snapshot. Opening the local working copy must not wait
      // for their network work or try to recover their active publication intent.
      if(!savingLocal && recoveryAuth.isSignedIn && await OwnerCloudPublication.hasCreationIntentFor(dir)) {
        if(!mounted || recoveryAuth.sessionGeneration!=recoveryGeneration || recoveryAuth.signedInUser?.userId!=recoveryAccount) return;
        final json=await ProjectManager.readProjectJson(dir);
        final projectId=personalCloudProjectId(recoveryAccount!,'${json['projectId']}');
        final binding=await OwnerCloudPublication.creationDirectoryFor(recoveryAccount,projectId);
        if(!mounted || recoveryAuth.sessionGeneration!=recoveryGeneration || recoveryAuth.signedInUser?.userId!=recoveryAccount) return;
        if(binding?.absolute.path==dir.absolute.path) {
          try {
            final recovered=await _recoverFirstPublication(recoveryAuth,dir,projectId);
            if(recovered?.metadataRecovered==false) {
              throw const CloudSharingException('INTENT_RECOVERY_REQUIRED','Published; local sync metadata needs recovery. Retry Prepare for sharing.');
            }
          } on CloudSharingException catch(error) {
            if(error.code!='PUBLICATION_IN_PROGRESS') {
              if(mounted) _showLibrarySnackBar(context,error.message,tone:AppPopupTone.warning);
              return;
            }
          }
        }
        if(!mounted) return;
      }
      // A Cloud update that was cut off (crash, kill) leaves repair markers in
      // the folder. Fix them before the editor reads anything.
      try {
        await ProjectBundleImport.recoverInterruptedUpdate(dir);
      } catch (error) {
        debugPrint('Interrupted update recovery failed: $error');
      }
      if(!mounted || recoveryAuth.sessionGeneration!=recoveryGeneration || recoveryAuth.signedInUser?.userId!=recoveryAccount) return;
    } finally {
      if (mounted) Navigator.of(context).pop();
    }
    if (!checkCloud || initialAction != null || savingLocal) {
      await _pushEditor(dir, initialAction: initialAction);
      return;
    }

    final linkedCloudProjectId = (meta?.cloudProjectId ?? '').trim();
    var signedIn = false;
    try {
      signedIn = context.read<AuthService>().isSignedIn;
    } catch (_) {}

    if (meta == null ||
        linkedCloudProjectId.isEmpty ||
        !_cloudProjectsFeatureEnabled ||
        !signedIn) {
      await _pushEditor(dir);
      return;
    }

    await _openLinkedLocalProject(meta);
  }

  Future<OwnerPublicationResult?> _recoverFirstPublication(AuthService auth,Directory directory,String projectId) async {
    final operation=CloudDownloadOperation(auth);
    _verifiedCloudOperations.add(operation);
    try {
      return await OwnerCloudPublication(_cloudProjectService).publish(auth:auth,operation:operation,
        directory:directory,cloudProjectId:projectId,createOriginal:true,recoverOnly:true).timeout(
          kCloudOpenCheckTimeout,onTimeout:(){operation.cancel();throw const CloudSharingException(
            'PUBLICATION_IN_PROGRESS','The cloud save is still recovering. Your local work is kept; retry opening shortly.');});
    } finally {operation.dispose();_verifiedCloudOperations.remove(operation);}
  }

  ProjectMeta? _projectMetaForDirectory(Directory dir) {
    final path = p.normalize(dir.path);
    for (final project in _projects) {
      if (p.normalize(project.dir.path) == path) return project;
    }
    return null;
  }

  Future<void> _pushEditor(
    Directory dir, {
    AudioEditorInitialAction? initialAction,
    bool includeCloud = false,
    CloudDownloadOperation? cloudOperation,
    Future<void> Function()? beforeNavigation,
    VoidCallback? onEditorClosed,
  }) async {
    showLoadingDialog(
      context,
      message: L10n.translate(context,
          initialAction == null ? 'Opening project…' : 'Preparing export…'),
    );
    final openingAuth = context.read<AuthService>();
    final openingAccount = openingAuth.signedInUser?.userId;
    final openingGeneration = openingAuth.sessionGeneration;
    DawProjectAccessContext? sharedAccess;
    final protectedCache = SharedCloudCachePaths.isManaged(dir);
    try {
      if (protectedCache) {
        final auth = context.read<AuthService>();
        final record = await SharedCloudCacheStore(await ProjectManager.libraryDirectory())
            .readFor(dir, auth.signedInUser?.userId ?? '');
        if (!mounted) return;
        cloudOperation?.check();
        sharedAccess = record.context(auth);
      } else {
        final source = await ProjectManager.readProjectJson(dir);
        final workspace = (source['cloudWorkspaceId'] ?? '').toString();
        final group = (source['cloudGroupId'] ?? '').toString();
        final project = (source['cloudProjectId'] ?? '').toString();
        if (workspace.isNotEmpty && group.isNotEmpty && project.isNotEmpty) {
          final operation = cloudOperation ?? CloudDownloadOperation(openingAuth);
          try {
            final descriptor = await _cloudProjectService.resolveInvitation(
              operation: operation, groupId: group, projectId: project);
            final verified = await _cloudProjectService.authorizeDownload(
              project: descriptor, operation: operation);
            operation.check();
            if (verified.effectiveOwnerId != operation.accountId) {
              throw const ProjectAccessDenied('Open this shared workspace project from its current cloud entry.');
            }
            sharedAccess = DawProjectAccessContext.fromAuthorization(
              auth: openingAuth,
              authorization: {
                'owner_user_id': verified.effectiveOwnerId, 'role': verified.role,
                'group_id': verified.groupId, 'project_id': verified.projectId,
                'member_kind': verified.memberKind,
                // Current authority never replaces a retained local working base.
                'revision': source['cloudDocumentRevision'],
                'workspace_id': verified.workspaceId, 'organization_id': verified.organizationId,
                'workspace_can_write': verified.workspaceCanWrite,
              },
              ownerDisplayName: descriptor.ownerProfile.label,
              cacheDirectory: dir, localProjectId: source['projectId'] as String?,
            );
          } finally {
            if (cloudOperation == null) operation.dispose();
          }
        }
      }
    } catch (_) {
      if (mounted) Navigator.of(context).pop();
      rethrow;
    }
    if (!mounted) return;

    // TODO: also an arbitrary delay to hide the blocking UI lag involved in opening the project
    await Future.delayed(const Duration(milliseconds: 300));
    if (!mounted) return;
    try {
      cloudOperation?.check();
      if (sharedAccess != null) {
        final auth = context.read<AuthService>();
        if (auth.sessionGeneration != sharedAccess.sessionGeneration ||
            auth.signedInUser?.userId != sharedAccess.accountId) {
          throw const ProjectAccessDenied('Project session changed.');
        }
      }
    } catch (_) {
      if (Navigator.of(context).canPop()) Navigator.of(context).pop();
      rethrow;
    }

    // Close this operation's loading route before entering the editor. A Viewer
    // can replace that editor with a copy; the old route's completed future must
    // never pop the independently editable replacement.
    if (Navigator.of(context).canPop()) Navigator.of(context).pop();
    if (beforeNavigation != null) await beforeNavigation();
    if (!mounted) return;
    cloudOperation?.check();
    _preparingLocalProjectOpen = null;
    final exitAction = await Navigator.push(
      context,
      _NoSwipeMaterialPageRoute(
        builder: (_) => AudioEditorScreen(
          cloudProjectService: _cloudProjectService,
          mode: 'Pro',
          projectDir: dir,
          projectAccess: sharedAccess,
          requiresSharedAccess: protectedCache,
          initialAction: initialAction,
          onUpgradeRequested: widget.onUpgradeRequested,
        ),
      ),
    );
    if (!mounted) return;

    onEditorClosed?.call();

    await _refresh(includeCloud: includeCloud);
    if (mounted && _libraryTab == _ProjectLibraryTab.sharedWithMe) {
      await _refreshSharedProjects();
    }
    if (mounted && exitAction == AudioEditorExitAction.openLatest && sharedAccess != null) {
      final auth = context.read<AuthService>();
      if (auth.signedInUser?.userId != sharedAccess.accountId || auth.sessionGeneration != sharedAccess.sessionGeneration) { return; }
      final operation = CloudDownloadOperation(auth);
      try {
        final descriptor = await _cloudProjectService.resolveInvitation(operation: operation,
          groupId: sharedAccess.groupId, projectId: sharedAccess.projectId);
        operation.check();
        if (mounted) {
          _cloudProjectsInFlight.remove(sharedAccess.projectId);
          await _openVerifiedCloudProject(descriptor, openingOperation: operation, allowLocalFallback: false, replaceDraft: true);
        }
      } finally { operation.dispose(); }
    } else if (mounted && exitAction == AudioEditorExitAction.openLatest &&
        openingAuth.signedInUser?.userId == openingAccount && openingAuth.sessionGeneration == openingGeneration) {
      final meta = _projectMetaForDirectory(dir);
      final descriptor = meta == null ? null : _cloudProjectForLocal(meta);
      if (descriptor != null && descriptor.ownerUserId == openingAccount) {
        await _openCloudProject(descriptor);
      } else {
        _showLibrarySnackBar(context, 'Refresh Cloud to open the latest version. Your device work is kept.', tone: AppPopupTone.warning);
      }
    } else if (mounted) { _handleProjectDestination(); }
  }

  Future<void> _openCachedRecipient(Directory directory, {
    AudioEditorInitialAction? initialAction, bool refresh = true,
  }) async {
    final auth = context.read<AuthService>();
    CloudDownloadOperation? operation;
    var loading = false;
    try {
      operation = CloudDownloadOperation(auth);
      _verifiedCloudOperations.add(operation);
      showLoadingDialog(
        context,
        message: L10n.translate(context, 'Checking for updates…'),
      );
      loading = true;
      final result = await SharedCloudProjectOpen(_cloudProjectService)
          .openCached(
            auth: auth,
            directory: directory,
            operation: operation,
            maxProjects: _localProjectLimit(),
            refresh: refresh,
            chooseDraft: () async => switch (await _showLocalCloudConflictDialog()) {
              _LocalCloudConflictChoice.keepDevice => SharedDraftChoice.keepDevice,
              _LocalCloudConflictChoice.takeCloud => SharedDraftChoice.takeCloud,
              _LocalCloudConflictChoice.keepBoth => SharedDraftChoice.keepBoth,
              null => SharedDraftChoice.cancel,
            },
          );
      operation.check();
      if (!mounted) return;
      if (Navigator.of(context).canPop()) Navigator.of(context).pop();
      loading = false;
      if ({'GROUP_NOT_FOUND', 'PROJECT_NOT_FOUND'}.contains(result.authorizationOutcome)) {
        try {
          final recent = ProjectRecentHistory(await ProjectManager.libraryDirectory());
          if (result.authorizationOutcome == 'GROUP_NOT_FOUND') {
            await recent.removeGroup(operation.accountId, result.record.verified.groupId);
          } else {
            await recent.removeCloud(operation.accountId, result.record.verified.projectId);
          }
        } on FileSystemException { /* History cannot block protected device inspection. */ }
        operation.check();
        if (!mounted) return;
      }
      if (result.warning != null) {
        _showLibrarySnackBar(
          context,
          result.warning!,
          tone: AppPopupTone.warning,
        );
      }
      await _pushEditor(
        result.record.directory,
        initialAction: initialAction,
        cloudOperation: operation,
      );
    } catch (error) {
      if (mounted && loading && Navigator.of(context).canPop()) {
        Navigator.of(context).pop();
      }
      loading = false;
      if (mounted) {
        _showLibrarySnackBar(
          context,
          _cleanCloudError(error),
          tone: AppPopupTone.error,
        );
      }
    } finally {
      if (operation != null) {
        _verifiedCloudOperations.remove(operation);
        operation.dispose();
      }
    }
  }

  Future<void> _openLinkedLocalProject(ProjectMeta meta) async {
    showLoadingDialog(
      context,
      message: L10n.translate(context, 'Checking for updates…'),
    );
    CloudProjectAccessItem? cloud;
    try {
      final auth = context.read<AuthService>();
      final snapshot = await _cloudProjectService
          .listProjects(auth: auth)
          .timeout(kCloudOpenCheckTimeout);
      if (!mounted) return;
      setState(() {
        _cloudProjects = snapshot.cloudProjects;
        _cloudStorage = snapshot.storage;
        _cloudError = null;
      });
      cloud = _cloudProjectForLocal(meta);
    } catch (error) {
      debugPrint('Cloud update check failed: $error');
      if (mounted && Navigator.of(context).canPop()) {
        Navigator.of(context).pop();
      }
      if (!mounted) return;
      _showLibrarySnackBar(
        context,
        L10n.translate(
          context,
          "Couldn't check for cloud updates. Opened the copy on this device.",
        ),
        tone: AppPopupTone.warning,
      );
      if (!isNetworkUnavailableError(error)) {
        debugPrint('Cloud update check failed with non-network error: $error');
      }
      await _pushEditor(meta.dir);
      return;
    }
    if (mounted && Navigator.of(context).canPop()) {
      Navigator.of(context).pop();
    }
    if (!mounted) return;
    await _applyLocalOpenAction(meta: meta, cloud: cloud);
  }

  Future<void> _applyLocalOpenAction({
    required ProjectMeta meta,
    required CloudProjectAccessItem? cloud,
  }) async {
    if (SharedCloudCachePaths.isManaged(meta.dir)) {
      await _openCachedRecipient(meta.dir);
      return;
    }
    if (_localCloudSaveInFlight(meta, cloud)) {
      await _pushEditor(meta.dir);
      return;
    }
    if ((meta.cloudGroupId ?? '').isNotEmpty &&
        (cloud == null ||
            !_cloudProjectService.usesAuthenticatedDownload(cloud))) {
      await _pushEditor(meta.dir);
      return;
    }
    if (cloud != null && cloud.ownerUserId == _signedInUserId &&
        cloud.familyDisplayName.isNotEmpty && cloud.displayName != meta.name &&
        cloud.documentRevision == meta.cloudDocumentRevision) {
      final operation = CloudDownloadOperation(context.read<AuthService>());
      final release = await CloudProjectOperations.acquire(operation.accountId, cloud.projectId);
      try {
        if (!await OwnerCloudPublication.hasAnyIntent(cloud.projectId)) {
          await refreshOwnerCloudTitle(directory: meta.dir, cloud: cloud, operation: operation);
        }
      } finally {
        release();
        operation.dispose();
      }
      if (!mounted) return;
    }
    switch (resolveLocalOpenAction(project: meta, cloud: cloud)) {
      case LocalOpenAction.openLocal:
        await _pushEditor(meta.dir);
      case LocalOpenAction.updateInPlace:
        await _updateLocalProjectFromCloud(local: meta, cloud: cloud!);
      case LocalOpenAction.askUser:
        final choice = await _showLocalCloudConflictDialog();
        if (!mounted) return;
        switch (choice) {
          case _LocalCloudConflictChoice.keepDevice:
            await _pushEditor(meta.dir);
          case _LocalCloudConflictChoice.takeCloud:
            await _updateLocalProjectFromCloud(local: meta, cloud: cloud!);
          case _LocalCloudConflictChoice.keepBoth:
            await _keepBothLocalAndCloud(local: meta, cloud: cloud!);
          case null:
            return;
        }
    }
  }

  Future<void> _updateLocalProjectFromCloud({
    required ProjectMeta local,
    required CloudProjectAccessItem cloud,
  }) async {
    if (_cloudProjectService.usesAuthenticatedDownload(cloud)) {
      await _openVerifiedCloudProject(cloud, local: local);
      return;
    }
    if (_cloudProjectsInFlight.contains(cloud.projectId)) return;
    setState(() => _cloudProjectsInFlight.add(cloud.projectId));
    showLoadingDialog(
      context,
      message: L10n.translate(context, 'Downloading update…'),
    );
    try {
      await _projectVersionStore.maybeCreateSnapshot(
        projectDir: local.dir,
        reason: ProjectVersionReason.cloudUpdate,
        minInterval: Duration.zero,
      );
      if (!mounted) return;
      final auth = context.read<AuthService>();
      final downloaded = await _cloudProjectService.downloadBundle(
        auth: auth,
        project: cloud,
      );
      await ProjectBundleImport.updateProjectFromMixroomBundle(
        projectDir: local.dir,
        bundleFile: downloaded.file,
        audioStrategy: ImportAudioStrategy.convertFlacToWav48k,
      );
      await _writeCloudLinkMetadata(
        projectDir: local.dir,
        cloud: downloaded.project,
      );
      if (!mounted) return;
      if (Navigator.of(context).canPop()) Navigator.of(context).pop();
      await _pushEditor(local.dir, includeCloud: true);
    } catch (e) {
      if (mounted && Navigator.of(context).canPop()) {
        Navigator.of(context).pop();
      }
      if (!mounted) return;
      _showLibrarySnackBar(
        context,
        '${L10n.translate(context, 'Cloud download failed. Your project was left unchanged')}: ${_cleanCloudError(e)}',
        tone: AppPopupTone.error,
      );
    } finally {
      if (mounted) {
        setState(() => _cloudProjectsInFlight.remove(cloud.projectId));
      } else {
        _cloudProjectsInFlight.remove(cloud.projectId);
      }
    }
  }

  Future<void> _writeCloudLinkMetadata({
    required Directory projectDir,
    required CloudProjectAccessItem cloud,
  }) async {
    if (SharedCloudCachePaths.isManaged(projectDir)) {
      throw const ProjectAccessDenied('Source Version History is available only to the Owner.');
    }
    final json = await ProjectManager.readProjectJson(projectDir);
    json['cloudProjectId'] = cloud.projectId;
    if (cloud.workspaceId.trim().isNotEmpty) {
      json['cloudWorkspaceId'] = cloud.workspaceId.trim();
    } else {
      json.remove('cloudWorkspaceId');
    }
    if (cloud.organizationId.trim().isNotEmpty) {
      json['cloudOrganizationId'] = cloud.organizationId.trim();
    } else {
      json.remove('cloudOrganizationId');
    }
    json['cloudDocumentRevision'] = cloud.documentRevision;
    json['cloudSyncedAt'] = DateTime.now().toUtc().toIso8601String();
    json['cloudChangeFingerprint'] =
        ProjectCompatibilityService.cloudChangeFingerprint(json);
    json.remove('cloudSourceFingerprint');
    await ProjectManager.writeProjectJson(projectDir, json);
    await ProjectCompatibilityService.rebaseForImportedProject(
      projectDir: projectDir,
      sourceProject: json,
    );
  }

  Future<void> _keepBothLocalAndCloud({
    required ProjectMeta local,
    required CloudProjectAccessItem cloud,
  }) async {
    if (cloud.isGrouped) {
      await _keepBothGroupedLocalAndCloud(local: local, cloud: cloud);
      return;
    }
    final canCreate = await ProjectManager.canCreateNew(
      maxProjects: _localProjectLimit(),
    );
    if (!mounted) return;
    if (!canCreate) {
      _showProjectLimitDialog();
      return;
    }
    final suffix = L10n.translate(context, ' (this device)');
    final renamedDir = await ProjectManager.renameProject(
      local.dir,
      '${local.name}$suffix',
    );
    final json = await ProjectManager.readProjectJson(renamedDir);
    ProjectManager.stripCloudSyncMetadata(json);
    final oldFamilyId = (json['familyId'] ?? '').toString().trim();
    final newProjectId = ProjectManager.assignFreshProjectId(json);
    if (oldFamilyId.isEmpty || projectIsFrozenMix(local)) {
      ProjectManager.stripFamilyMetadata(json);
    } else {
      // The local Original keeps its Frozen mixes: move the family onto the
      // fresh id so the copies do not attach to the Cloud download instead.
      json['familyId'] = newProjectId;
      json['mixKind'] = ProjectManager.mixKindOriginal;
      json.remove('forkedFromProjectId');
    }
    await ProjectManager.writeProjectJson(renamedDir, json);
    if (oldFamilyId.isNotEmpty && !projectIsFrozenMix(local)) {
      await ProjectManager.relinkFrozenMixFamily(
        oldFamilyId: oldFamilyId,
        newProjectId: newProjectId,
        projects: await ProjectManager.listProjects(),
      );
    }
    await _refresh();
    if (!mounted) return;
    await _downloadAndOpenNewCloudCopy(cloud);
  }

  Future<void> _keepBothGroupedLocalAndCloud({
    required ProjectMeta local,
    required CloudProjectAccessItem cloud,
  }) async {
    final canCreate = await ProjectManager.canCreateNew(
      maxProjects: _localProjectLimit(),
    );
    if (!mounted) return;
    if (!canCreate) {
      _showProjectLimitDialog();
      return;
    }
    final auth = context.read<AuthService>();
    final operation = CloudDownloadOperation(auth);
    Directory? deviceCopy;
    try {
      // Preserve the source identity/provenance until the independent copy is
      // complete. A copy failure cannot leave the source folder half-renamed.
      deviceCopy = await ProjectFileOperations.exclusive(local.dir, () async {
        operation.check();
        final copy = await ProjectManager.duplicateProject(local.dir,
          commentsSnapshot: await _portableCommentsSnapshot(local.dir, operation));
        operation.check();
        return copy;
      });
      // The cloud-associated Original/Frozen family remains intact. Only the
      // new device copy is independent; it never adopts shared siblings.
      operation.check();
      if (!mounted) return;
      await _refresh(includeCloud: false);
      if (!mounted) return;
      if (_cloudProjectService.usesAuthenticatedDownload(cloud)) {
        await _openVerifiedCloudProject(cloud, local: local, rethrowErrors: true);
      } else {
        await _updateLocalProjectFromCloud(local: local, cloud: cloud);
      }
    } catch (error) {
      if (mounted && auth.sessionGeneration == operation.generation) {
        _showLibrarySnackBar(context, deviceCopy == null
          ? 'The device copy could not be saved. Your source is kept.'
          : 'The device copy was saved. Cloud opening needs Retry; both projects are kept.', tone: AppPopupTone.warning);
      }
    } finally { operation.dispose(); }
  }

  Future<void> _downloadAndOpenNewCloudCopy(
    CloudProjectAccessItem cloud,
  ) async {
    if (_cloudProjectService.usesAuthenticatedDownload(cloud)) {
      await _openVerifiedCloudProject(cloud);
      return;
    }
    final canCreate = await ProjectManager.canCreateNew(
      maxProjects: _localProjectLimit(),
    );
    if (!mounted) return;
    if (!canCreate) {
      _showProjectLimitDialog();
      return;
    }
    if (_cloudProjectsInFlight.contains(cloud.projectId)) return;
    setState(() => _cloudProjectsInFlight.add(cloud.projectId));
    showLoadingDialog(
      context,
      message: L10n.translate(context, 'Downloading from cloud…'),
    );
    try {
      await Future.delayed(const Duration(milliseconds: 200));
      if (!mounted) return;
      final auth = context.read<AuthService>();
      final downloaded = await _cloudProjectService.downloadBundle(
        auth: auth,
        project: cloud,
      );
      final newDir = await ProjectBundleImport.importMixroomBundle(
        bundleFile: downloaded.file,
        audioStrategy: ImportAudioStrategy.convertFlacToWav48k,
        isCloudDownload: true,
      );
      final json = await ProjectManager.readProjectJson(newDir);
      json['name'] = _downloadedCloudProjectDisplayName(
        cloud: cloud,
        resolvedName: (json['name'] ?? cloud.name).toString(),
      );
      await ProjectManager.writeProjectJson(newDir, json);
      await _writeCloudLinkMetadata(
        projectDir: newDir,
        cloud: downloaded.project,
      );
      if (!mounted) return;
      if (Navigator.of(context).canPop()) Navigator.of(context).pop();
      await Navigator.push(
        context,
        _NoSwipeMaterialPageRoute(
          builder: (_) => AudioEditorScreen(
          cloudProjectService: _cloudProjectService,
            mode: 'Pro',
            projectDir: newDir,
            onUpgradeRequested: widget.onUpgradeRequested,
          ),
        ),
      );
      if (!mounted) return;
      await _refresh(includeCloud: true);
    } catch (e) {
      if (mounted && Navigator.of(context).canPop()) {
        Navigator.of(context).pop();
      }
      if (!mounted) return;
      _showLibrarySnackBar(
        context,
        '${L10n.translate(context, 'Cloud download failed')}: ${_cleanCloudError(e)}',
        tone: AppPopupTone.error,
      );
    } finally {
      if (mounted) {
        setState(() => _cloudProjectsInFlight.remove(cloud.projectId));
      } else {
        _cloudProjectsInFlight.remove(cloud.projectId);
      }
    }
  }

  Future<void> _openVerifiedCloudProject(
    CloudProjectAccessItem cloud, {
    ProjectMeta? local,
    AudioEditorInitialAction? initialAction,
    CloudDownloadOperation? openingOperation,
    bool allowLocalFallback = true,
    bool rethrowErrors = false,
    bool replaceDraft = false,
    Future<void> Function()? beforeNavigation,
  }) async {
    if (ProjectManager.cloudProjectSyncInFlight.value.contains(cloud.projectId)) {
      final ownerLocal = local ?? _localProjectForCloud(cloud);
      if (allowLocalFallback && !replaceDraft &&
          cloud.ownerUserId == _signedInUserId && ownerLocal != null &&
          !SharedCloudCachePaths.isManaged(ownerLocal.dir)) {
        if (beforeNavigation != null) await beforeNavigation();
        if (!mounted) return;
        await _openProject(ownerLocal.dir, initialAction: initialAction, checkCloud: false);
        return;
      }
      const message = 'A cloud save is finishing. Your device draft is kept. Try again when it completes.';
      if (rethrowErrors) throw const CloudDownloadException('OPENING_BUSY', message);
      _showLibrarySnackBar(context, message, tone: AppPopupTone.warning);
      return;
    }
    if (_cloudProjectsInFlight.contains(cloud.projectId)) {
      if (rethrowErrors) {
        throw const CloudDownloadException(
          'OPENING_BUSY',
          'This project is already opening. Please retry.',
        );
      }
      return;
    }
    final auth = context.read<AuthService>();
    if (!auth.isSignedIn || (auth.signedInUser?.userId != cloud.ownerUserId &&
        !_cloudProjectService.viewerDownloadsEnabled)) {
      _showLibrarySnackBar(
        context,
        'Sign in to the account that owns this project to download it.',
        tone: AppPopupTone.error,
      );
      return;
    }
    final operation = openingOperation ?? CloudDownloadOperation(auth);
    _verifiedCloudOperations.add(operation);
    setState(() => _cloudProjectsInFlight.add(cloud.projectId));
    showLoadingDialog(
      context,
      message: L10n.translate(context, 'Downloading from cloud…'),
    );
    var loadingOpen = true;
    var openingFinished = false;
    void finishOpening() {
      if (openingFinished) return;
      openingFinished = true;
      if (mounted) {
        setState(() => _cloudProjectsInFlight.remove(cloud.projectId));
      } else {
        _cloudProjectsInFlight.remove(cloud.projectId);
      }
    }
    void closeLoading() {
      if (mounted && loadingOpen && Navigator.of(context).canPop()) {
        Navigator.of(context).pop();
      }
      loadingOpen = false;
    }

    try {
      final recipientLocal = local ?? _localProjectForCloud(cloud);
      final Directory directory;
      if (cloud.ownerUserId != operation.accountId && recipientLocal != null &&
          SharedCloudCachePaths.isManaged(recipientLocal.dir)) {
        final reopened = await SharedCloudProjectOpen(_cloudProjectService).openCached(
          auth: auth, directory: recipientLocal.dir, operation: operation,
          maxProjects: _localProjectLimit(), explicitCloud: true,
          chooseDraft: () async => replaceDraft ? SharedDraftChoice.takeCloud : switch (await _showLocalCloudConflictDialog()) {
            _LocalCloudConflictChoice.keepDevice => SharedDraftChoice.keepDevice,
            _LocalCloudConflictChoice.takeCloud => SharedDraftChoice.takeCloud,
            _LocalCloudConflictChoice.keepBoth => SharedDraftChoice.keepBoth,
            null => SharedDraftChoice.cancel,
          });
        directory = reopened.record.directory;
      } else {
        directory = await VerifiedCloudProjectCache(_cloudProjectService)
          .downloadAndCommit(
            auth: auth,
            cloud: cloud,
            operation: operation,
            local: local,
            maxProjects: _localProjectLimit(),
            audioStrategy: ImportAudioStrategy.convertFlacToWav48k,
            beforeUpdate: (dir) => _projectVersionStore
                .maybeCreateSnapshot(
                  projectDir: dir,
                  reason: ProjectVersionReason.cloudUpdate,
                  minInterval: Duration.zero,
                )
                .then((_) {}),
          );
      }
      operation.check();
      if (!mounted) return;
      closeLoading();
      await _pushEditor(
        directory,
        includeCloud: true,
        cloudOperation: operation,
        initialAction: initialAction,
        beforeNavigation: beforeNavigation,
        onEditorClosed: finishOpening,
      );
    } catch (error) {
      closeLoading();
      if (rethrowErrors) rethrow;
      if (!mounted) return;
      if (error is CloudDownloadException &&
          error.code == 'LOCAL_PROJECT_LIMIT') {
        _showProjectLimitDialog();
      } else if (error is CloudDownloadException &&
          allowLocalFallback &&
          error.code == 'DOWNLOADS_DISABLED' &&
          cloud.ownerUserId == operation.accountId &&
          local != null &&
          auth.sessionGeneration == operation.generation &&
          auth.signedInUser?.userId == operation.accountId &&
          matchesGroupedCloudCache(local, cloud, operation.accountId)) {
        _showLibrarySnackBar(
          context,
          'Cloud downloads are temporarily disabled. Opened the copy on this device.',
          tone: AppPopupTone.warning,
        );
        final localOperation = CloudDownloadOperation(auth);
        _verifiedCloudOperations.add(localOperation);
        try {
          await _pushEditor(local.dir, cloudOperation: localOperation);
        } finally {
          _verifiedCloudOperations.remove(localOperation);
          localOperation.dispose();
        }
      } else {
        _showLibrarySnackBar(
          context,
          _cleanCloudError(error),
          tone: AppPopupTone.error,
        );
      }
    } finally {
      closeLoading();
      _verifiedCloudOperations.remove(operation);
      if (openingOperation == null) operation.dispose();
      finishOpening();
    }
  }

  Future<FilePickerResult?> _pickFilesSafely({
    required FileType type,
    List<String>? allowedExtensions,
    bool withData = false,
  }) async {
    if (_filePickerInFlight) return null;
    _filePickerInFlight = true;
    try {
      // Avoid presenting a native picker during an active Flutter route transition.
      await SchedulerBinding.instance.endOfFrame;
      return await FilePicker.platform.pickFiles(
        type: type,
        allowedExtensions: allowedExtensions,
        withData: withData,
      );
    } on PlatformException catch (e) {
      if (e.code != 'multiple_request') rethrow;
      await SchedulerBinding.instance.endOfFrame;
      try {
        return await FilePicker.platform.pickFiles(
          type: type,
          allowedExtensions: allowedExtensions,
          withData: withData,
        );
      } on PlatformException catch (retryError) {
        if (retryError.code == 'multiple_request') return null;
        rethrow;
      }
    } finally {
      _filePickerInFlight = false;
    }
  }

  Future<void> _renameProject(ProjectMeta? meta, {CloudProjectAccessItem? cloud}) async {
    if (meta != null && SharedCloudCachePaths.isManaged(meta.dir)) {
      _showLibrarySnackBar(context, 'Source Version History is available only to the Owner.', tone: AppPopupTone.warning);
      return;
    }
    if(meta != null && await _blockCreationBindingChange([meta])) return;
    if(!mounted) return;
    final controller = TextEditingController(text: cloud?.displayName ?? meta!.name);
    final focusNode = FocusNode(debugLabel: 'projects_rename');
    var focusScheduled = false;
    var dialogClosing = false;

    void closeWithResult(BuildContext ctx, String? result) {
      if (dialogClosing) return;
      dialogClosing = true;
      focusNode.unfocus();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!ctx.mounted) return;
        Navigator.of(ctx).pop(result);
      });
    }

    try {
      final res = await showMixroomFeedbackDialog<String>(
        context: context,
        barrierColor: Colors.black.withValues(alpha: 0.58),
        builder: (ctx) {
          if (!focusScheduled) {
            focusScheduled = true;
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (!focusNode.canRequestFocus) return;
              focusNode.requestFocus();
            });
          }
          return MediaQuery.removeViewInsets(
            context: ctx,
            removeBottom: true,
            child: Dialog(
              key: _renameDialogKey,
              alignment: Alignment.topCenter,
              backgroundColor: Colors.transparent,
              surfaceTintColor: Colors.transparent,
              shadowColor: Colors.transparent,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(24),
              ),
              clipBehavior: Clip.antiAlias,
              elevation: 0,
              insetPadding: const EdgeInsets.fromLTRB(16, 72, 16, 16),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 430),
                child: SingleChildScrollView(
                  child: MixroomFeedbackSurface(
                    radius: 24,
                    color: kMixroomFeedbackTint,
                    padding: const EdgeInsets.fromLTRB(20, 18, 20, 18),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Container(
                              width: 42,
                              height: 42,
                              decoration: BoxDecoration(
                                color: const Color.fromRGBO(
                                  164,
                                  194,
                                  255,
                                  0.16,
                                ),
                                borderRadius: BorderRadius.circular(16),
                              ),
                              alignment: Alignment.center,
                              child: const Icon(
                                Icons.drive_file_rename_outline_rounded,
                                color: Color(0xFFA4C2FF),
                                size: 20,
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    L10n.translate(ctx, 'Rename Project'),
                                    style: const TextStyle(
                                      fontFamily: 'Pretendard',
                                      color: Color(0xFFF4F4F4),
                                      fontSize: 18,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  const SizedBox(height: 3),
                                  Text(
                                    L10n.translate(
                                      ctx,
                                      'Update the project title shown in your library.',
                                    ),
                                    style: TextStyle(
                                      fontFamily: 'Pretendard',
                                      color: Colors.white.withValues(
                                        alpha: 0.68,
                                      ),
                                      fontSize: 12,
                                      fontWeight: FontWeight.w400,
                                      height: 1.35,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 16),
                        GlassContainer(
                          useOwnLayer: true,
                          quality: GlassQuality.standard,
                          clipBehavior: Clip.antiAlias,
                          shape: const LiquidRoundedRectangle(borderRadius: 18),
                          settings: const LiquidGlassSettings(
                            glassColor: Color.fromRGBO(244, 244, 244, 0.12),
                          ),
                          child: TextField(
                            key: _renameFieldKey,
                            controller: controller,
                            focusNode: focusNode,
                            autofocus: false,
                            maxLength: cloud == null ? null : 256,
                            textInputAction: TextInputAction.done,
                            onSubmitted: (_) {
                              final value = controller.text.trim();
                              if (value.isNotEmpty) {
                                closeWithResult(ctx, value);
                              }
                            },
                            style: const TextStyle(
                              fontFamily: 'Pretendard',
                              color: Color(0xFFF4F4F4),
                              fontSize: 15,
                              fontWeight: FontWeight.w400,
                            ),
                            decoration: InputDecoration(
                              hintText: L10n.translate(ctx, 'Project name'),
                              hintStyle: TextStyle(
                                fontFamily: 'Pretendard',
                                color: Colors.white.withValues(alpha: 0.46),
                                fontSize: 15,
                                fontWeight: FontWeight.w400,
                              ),
                              border: InputBorder.none,
                              contentPadding: const EdgeInsets.symmetric(
                                horizontal: 16,
                                vertical: 14,
                              ),
                              prefixIcon: const Icon(
                                Icons.folder_open_rounded,
                                size: 18,
                                color: Color(0xFFA4C2FF),
                              ),
                              prefixIconConstraints: const BoxConstraints(
                                minWidth: 46,
                                minHeight: 20,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(height: 16),
                        Row(
                          children: [
                            Expanded(
                              child: _ProjectDialogAction(
                                key: _renameCancelKey,
                                onPressed: () => closeWithResult(ctx, null),
                                color: const Color.fromRGBO(
                                  244,
                                  244,
                                  244,
                                  0.12,
                                ),
                                child: Text(L10n.translate(ctx, 'Cancel')),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: _ProjectDialogAction(
                                key: _renameSaveKey,
                                onPressed: () => closeWithResult(
                                  ctx,
                                  controller.text.trim(),
                                ),
                                color: const Color.fromRGBO(0, 149, 255, 0.60),
                                child: Text(L10n.translate(ctx, 'Save')),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          );
        },
      );

      if (res == null) return;
      final newName = res.trim();
      if (newName.isEmpty) return;
      if (cloud != null) {
        await _renameCloudProject(cloud, newName);
        return;
      }
      if (meta == null) return;
      if(await _blockCreationBindingChange([meta])) return;
      if (!mounted) return;

      Future<bool> confirmName(String proposedName) async {
        if (!mounted || !await confirmProjectNameConflict(context, proposedName)) {
          return false;
        }
        if (!mounted) return false;
        final blocked = await _blockCreationBindingChange([meta]);
        return mounted && !blocked;
      }

      try {
        final renamedDir = await OwnerCloudPublication.renameOwnerProject(
                auth: context.read<AuthService>(), directory: meta.dir,
                name: newName, projectId: meta.cloudProjectId ?? '',
                onNameConflict: confirmName);
        if (!projectIsFrozenMix(meta)) {
          await _renameLinkedFrozenMixIfFollowing(
            original: meta,
            oldName: meta.name,
            newName: newName,
          );
        }
        await _restoreCloudScopedDisplayNameIfAllowed(
          original: meta,
          renamedDir: renamedDir,
          requestedName: newName,
        );
        await _refresh();

        if (!mounted) return;
        _showLibrarySnackBar(
          context,
          L10n.translate(context, 'Project renamed'),
          tone: AppPopupTone.success,
        );
      } on ProjectRenameCancelled {
        return;
      } catch (e) {
        if (!mounted) return;
        _showLibrarySnackBar(
          context,
          '${L10n.translate(context, 'Rename failed')}: $e',
          tone: AppPopupTone.error,
        );
      }
    } finally {
      Future<void>.delayed(const Duration(milliseconds: 300), () {
        controller.dispose();
        focusNode.dispose();
      });
    }
  }

  Future<void> _renameCloudProject(
    CloudProjectAccessItem cloud,
    String name,
  ) async {
    final operation = CloudDownloadOperation(context.read<AuthService>());
    final release = await CloudProjectOperations.acquire(
      operation.accountId,
      cloud.projectId,
    );
    try {
      operation.check();
      if (await OwnerCloudPublication.hasAnyIntent(cloud.projectId)) {
        throw const CloudSharingException(
          'INTENT_RECOVERY_REQUIRED',
          'Finish or recover the cloud save before renaming this project. Your work is kept.',
        );
      }
      final renamed = await _cloudProjectService.renameProject(
        operation: operation,
        project: cloud,
        name: name,
      );
      final local = _localProjectForCloud(cloud);
      var deviceUpdateFailed = false;
      if (local != null) {
        try {
          await ProjectManager.mergeCloudPublication(
            local.dir,
            (current) async {
              operation.check();
              if (current['cloudProjectId'] == cloud.projectId &&
                  current['cloudAccountId'] == operation.accountId &&
                  (current['name'] == cloud.name ||
                      current['name'] == cloud.displayName)) {
                current['name'] = renamed.displayName;
                current['cloudPublishedName'] = renamed.displayName;
              }
            },
            requireWrite: operation.check,
            skipIfUnchanged: true,
          );
        } catch (_) {
          operation.check();
          deviceUpdateFailed = true;
        }
      }
      operation.check();
      // The write is complete. Library history must not keep the cloud identity locked.
      release();
      await _refresh(showBlockingLoader: false);
      operation.check();
      _cloudGroupMemberOperations.remove(cloud.groupId)?.cancel();
      _cloudGroupMemberLoads.remove(cloud.groupId);
      _cloudGroupMembers.remove(cloud.groupId);
      await _refreshOwnedGroups();
      operation.check();
      final group = _ownedGroups[cloud.groupId];
      if (group != null && _expandedCloudGroups.contains(cloud.groupId)) {
        await _loadCloudGroupMembers(group);
      }
      await _refreshRecent();
      if (mounted) {
        _showLibrarySnackBar(
          context,
          deviceUpdateFailed
              ? 'Project renamed in cloud. The device title could not be updated.'
              : L10n.translate(context, 'Project renamed'),
          tone: deviceUpdateFailed
              ? AppPopupTone.warning
              : AppPopupTone.success,
        );
      }
    } catch (error) {
      if (mounted) {
        _showLibrarySnackBar(
          context,
          '${L10n.translate(context, 'Rename failed')}: $error',
          tone: AppPopupTone.error,
        );
      }
    } finally {
      release();
      operation.dispose();
    }
  }

  String _projectSelectionKey(ProjectMeta meta) => meta.dir.path;

  bool _isSelected(ProjectMeta meta) =>
      _selectedProjectPaths.contains(_projectSelectionKey(meta));

  bool _isBundledDemoSelected(BundledDemoProjectAsset demo) =>
      _selectedBundledDemoAssetPaths.contains(demo.assetPath);

  bool _isCloudProjectSelected(CloudProjectAccessItem cloud) =>
      _selectedCloudProjectIds.contains(cloud.projectId);

  bool _cloudProjectIsBusy(CloudProjectAccessItem cloud) {
    final local = _localProjectForCloud(cloud);
    if (local != null) {
      return _localCloudSyncInFlight(local, cloud);
    }
    final editorSyncs = ProjectManager.cloudProjectSyncInFlight.value;
    return _cloudProjectsInFlight.contains(cloud.projectId) ||
        editorSyncs.contains(cloud.projectId) ||
        _settlingCloudProjectSyncs.contains(cloud.projectId);
  }

  bool _canSelectCloudProject(CloudProjectAccessItem cloud) =>
      _canDeleteCloudProject(cloud) && !_cloudProjectIsBusy(cloud);

  void _showCloudSelectionUnavailable(CloudProjectAccessItem cloud) {
    final String message;
    if (cloud.isGrouped && cloud.ownerUserId.trim() != _signedInUserId) {
      message = 'Only the project owner can delete this cloud project.';
    } else if (!cloud.canWrite) {
      message = 'This cloud project is read-only. Renew or unlock it to make changes.';
    } else if (cloud.ownerUserId.trim() != _signedInUserId) {
      message = 'Only the project owner can delete this cloud project.';
    } else {
      message = 'Please wait for this cloud project to finish syncing.';
    }
    showAppSnackBar(
      context,
      L10n.translate(context, message),
      tone: AppPopupTone.warning,
    );
  }

  void _toggleCloudProjectSelection(CloudProjectAccessItem cloud) {
    if (!_canSelectCloudProject(cloud)) {
      _showCloudSelectionUnavailable(cloud);
      return;
    }
    setState(() {
      if (!_selectedCloudProjectIds.add(cloud.projectId)) {
        _selectedCloudProjectIds.remove(cloud.projectId);
      }
    });
  }

  int get _selectedEntryCount =>
      _selectedProjectPaths.length +
      _selectedBundledDemoAssetPaths.length +
      _selectedCloudProjectIds.length;

  bool get _selectionMode => _selectionModePinned || _selectedEntryCount > 0;

  List<ProjectFamilyGroup> _visibleProjectGroups() {
    final query = _searchController.text.trim();
    final filtered = groupProjectsByFamily(_projects.where((project) =>
        (_finalNavigationEnabled ? !SharedCloudCachePaths.isManaged(project.dir) :
        !SharedCloudCachePaths.isManaged(project.dir) ||
        SharedCloudCachePaths.belongsToAccount(project.dir, _signedInUserId))).toList(), verifiedCloudGroups: _verifiedRecipientFamilies)
        .where((group) => group.matchesQuery(query))
        .toList();
    switch (_sortMode) {
      case _ProjectSortMode.alphabetical:
        filtered.sort(
          (a, b) => a.displayProject.name.toLowerCase().compareTo(
            b.displayProject.name.toLowerCase(),
          ),
        );
        break;
      case _ProjectSortMode.recent:
        filtered.sort((a, b) => b.sortOpenedAt.compareTo(a.sortOpenedAt));
        break;
    }
    return filtered;
  }

  ProjectFamilyGroup _familyGroupContaining(ProjectMeta meta) {
    for (final group in groupProjectsByFamily(_projects, verifiedCloudGroups: _verifiedRecipientFamilies)) {
      if (group.members.any((member) => member.dir.path == meta.dir.path)) {
        return group;
      }
    }
    return ProjectFamilyGroup(members: <ProjectMeta>[meta]);
  }

  void _toggleFamilyExpansion(ProjectFamilyGroup group) {
    final familyId = group.familyId;
    if (familyId == null || !group.canExpand) return;
    setState(() {
      if (_expandedFamilyIds.contains(familyId)) {
        _expandedFamilyIds.remove(familyId);
      } else {
        _expandedFamilyIds.add(familyId);
      }
    });
  }

  bool _isFamilyExpanded(ProjectFamilyGroup group) {
    final familyId = group.familyId;
    if (familyId == null) return false;
    return _expandedFamilyIds.contains(familyId);
  }

  bool _isFamilySelected(ProjectFamilyGroup group) {
    return group.members.every(_isSelected);
  }

  void _toggleFamilySelection(ProjectFamilyGroup group) {
    setState(() {
      final selected = _isFamilySelected(group);
      for (final member in group.members) {
        final key = _projectSelectionKey(member);
        if (selected) {
          _selectedProjectPaths.remove(key);
        } else {
          _selectedProjectPaths.add(key);
        }
      }
    });
  }

  List<BundledDemoProjectAsset> _visibleBundledDemoProjects() {
    final query = _searchController.text.trim().toLowerCase();
    final filtered = _bundledDemoProjects.where((demo) {
      if (query.isEmpty) return true;
      return demo.name.toLowerCase().contains(query);
    }).toList();
    filtered.sort(
      (a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()),
    );
    return filtered;
  }

  ProjectMeta? _localProjectForCloud(CloudProjectAccessItem cloud) {
    if (cloud.isGrouped) {
      for (final project in _projects) {
        if (matchesGroupedCloudCache(project, cloud, _signedInUserId)) {
          return project;
        }
      }
      return null;
    }
    for (final project in _projects) {
      if (SharedCloudCachePaths.isManaged(project.dir)) {
        continue;
      }
      if ((project.cloudGroupId ?? '').isNotEmpty) continue;
      if ((project.cloudProjectId ?? '').trim() == cloud.projectId) {
        return project;
      }
    }
    for (final project in _projects) {
      if (SharedCloudCachePaths.isManaged(project.dir)) {
        continue;
      }
      if (project.projectId.trim().isNotEmpty &&
          project.projectId == cloud.localProjectId) {
        return project;
      }
      if (project.projectId.trim().isNotEmpty &&
          project.projectId == cloud.projectId) {
        return project;
      }
    }
    return null;
  }

  CloudProjectAccessItem? _cloudProjectForLocal(ProjectMeta meta) {
    if ((meta.cloudGroupId ?? '').isNotEmpty) {
      for (final cloud in _cloudProjects) {
        if (cloud.isGrouped &&
            matchesGroupedCloudCache(meta, cloud, _signedInUserId)) {
          return cloud;
        }
      }
      return null;
    }
    final cloudProjectId = (meta.cloudProjectId ?? '').trim();
    if (cloudProjectId.isNotEmpty) {
      for (final project in _cloudProjects) {
        if (!project.isBundleStorage) continue;
        if (project.isGrouped &&
            !matchesGroupedCloudCache(meta, project, _signedInUserId)) {
          continue;
        }
        if (project.projectId == cloudProjectId) {
          return project;
        }
      }
    }
    for (final project in _cloudProjects) {
      if (!project.isBundleStorage || project.isGrouped) continue;
      if (meta.projectId.trim().isNotEmpty &&
          project.localProjectId == meta.projectId) {
        return project;
      }
      if (meta.projectId.trim().isNotEmpty &&
          project.projectId == meta.projectId) {
        return project;
      }
    }
    return null;
  }

  List<CloudProjectLocation> _availableCloudDestinations(EntitlementService entitlement) =>
      cloudProjectLocations(entitlement, storage: _cloudStorage);

  CloudProjectLocation _destinationForCloudProject(
    CloudProjectAccessItem cloud,
    EntitlementService entitlement,
  ) {
    final workspaceId = cloud.workspaceId.trim();
    if (workspaceId.isEmpty) return const CloudProjectLocation.personal();
    for (final destination in _availableCloudDestinations(entitlement)) {
      if (destination.workspaceId == workspaceId) return destination;
    }
    return CloudProjectLocation.workspace(
      workspaceId: workspaceId,
      organizationId: cloud.organizationId,
      label: 'Shared Cloud',
      localizeLabel: true,
      subtitle: 'Team project space',
      canWrite: cloud.canWrite,
      status: cloud.canWrite ? 'active' : 'locked',
    );
  }

  CloudProjectLocation _selectedCloudDestination(
    EntitlementService entitlement,
  ) {
    final destinations = _availableCloudDestinations(entitlement);
    for (final destination in destinations) {
      if (destination.workspaceId == _selectedCloudWorkspaceId) {
        return destination;
      }
    }
    return destinations.first;
  }

  String _localizedCloudDestinationLabel(CloudProjectLocation destination) {
    if (destination.localizeLabel) {
      return L10n.translate(context, destination.label);
    }
    return destination.label;
  }

  bool _cloudProjectIsInDestination(
    CloudProjectAccessItem project,
    CloudProjectLocation destination,
  ) {
    return project.workspaceId.trim() == destination.workspaceId;
  }

  Future<void> _showCloudLocationSelector(
    List<CloudProjectLocation> destinations, {
    required GlobalKey anchorKey,
    bool forLibrary = false,
  }) async {
    if (!mounted) return;
    final entitlement = context.read<EntitlementService>();
    final options = [if (forLibrary) const CloudProjectLocation.all(), ...destinations];
    final selectedDestination = forLibrary
        ? options.firstWhere((item) => item.workspaceId == _projectLocationFilter,
            orElse: () => const CloudProjectLocation.all())
        : _selectedCloudDestination(entitlement);
    final selected = await _showAnchoredShellMenu<CloudProjectLocation>(
      anchorKey: anchorKey,
      width: 280,
      estimatedHeight: 100.0 +
          math.max(options.length,
              entitlement.isLoadingCloudLocations ? 5 : options.length) * 58.0,
      child: Consumer<EntitlementService>(builder: (context, service, _) {
        final options = [
          if (forLibrary) const CloudProjectLocation.all(),
          ..._availableCloudDestinations(service),
        ];
        return Material(
          color: Colors.transparent,
          child: MixroomShellSurface(
            radius: 22,
            strong: true,
            liquidGlass: true,
            color: _kProjectLibraryMenuGlassTint,
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 10),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(4, 2, 4, 8),
                  child: Text(
                    L10n.translate(context, forLibrary ? 'Location' : 'Cloud Location'),
                    style: const TextStyle(
                      fontFamily: 'Pretendard',
                      color: Colors.white,
                      fontSize: 13,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
                for (final destination in options) ...[
                  Material(
                    color: Colors.transparent,
                    child: InkWell(
                      key: ValueKey('project_location_${destination.workspaceId}'),
                      borderRadius: BorderRadius.circular(14),
                      onTap: () => Navigator.of(context).pop(destination),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 9,
                        ),
                        decoration: BoxDecoration(
                          color:
                              destination.workspaceId ==
                                  selectedDestination.workspaceId
                              ? const Color(0xFFA4C2FF).withValues(alpha: 0.16)
                              : Colors.transparent,
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: Row(
                          children: [
                            Icon(
                              destination.icon,
                              color: const Color(0xFFA4C2FF),
                              size: 18,
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    _localizedCloudDestinationLabel(destination),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontFamily: 'Pretendard',
                                      color: Color(0xFFF4F4F4),
                                      fontSize: 13,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                  if (destination.subtitle.isNotEmpty || _cloudStorageDetailLabel(destination) != null) ...[
                                  const SizedBox(height: 2),
                                  Text(
                                    _cloudStorageDetailLabel(destination) ?? L10n.translate(context, destination.subtitle),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontFamily: 'Pretendard',
                                      color: Colors.white.withValues(alpha: 0.62),
                                      fontSize: 11,
                                    ),
                                  ),
                                  ],
                                ],
                              ),
                            ),
                            if (destination.readOnlyExplanation != null)
                              CloudProjectLocationHelp(location: destination),
                            if (destination.workspaceId ==
                                selectedDestination.workspaceId)
                              const Icon(
                                Icons.check_rounded,
                                color: Colors.white,
                                size: 18,
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  if (destination != options.last) const SizedBox(height: 4),
                ],
                CloudProjectLocationDiscoveryStatus(entitlement: service),
              ],
            ),
          ),
        );
      }),
    );
    if (selected != null) {
      if (forLibrary) {
        _clearSelection();
        setState(() => _projectLocationFilter = selected.workspaceId);
        _scheduleCloudGroupSearch();
      } else {
        await _setSelectedCloudWorkspace(selected.workspaceId);
      }
    }
  }

  String _cloudProjectLocationLabel(CloudProjectAccessItem cloud) {
    final destination = _destinationForCloudProject(
      cloud,
      context.read<EntitlementService>(),
    );
    return _localizedCloudDestinationLabel(destination);
  }

  String _cloudProjectPersonLabel(
    CloudProjectUserSummary profile,
  ) {
    if (profile.hasLabel) return profile.label;
    return L10n.translate(context, 'Unknown member');
  }

  bool _hasCloudReference(ProjectMeta meta) {
    return (meta.cloudProjectId ?? '').trim().isNotEmpty ||
        _cloudProjectForLocal(meta) != null;
  }

  String _workspaceIdForLocalCloudProject(
    ProjectMeta meta, {
    CloudProjectAccessItem? cloud,
  }) {
    return (cloud?.workspaceId ?? meta.cloudWorkspaceId ?? '').trim();
  }

  String _cloudLocationLabelForWorkspaceId(
    String workspaceId, {
    CloudProjectAccessItem? cloud,
  }) {
    final normalized = workspaceId.trim();
    if (normalized.isEmpty) {
      return L10n.translate(context, 'Personal');
    }
    final entitlement = context.read<EntitlementService>();
    for (final destination in _availableCloudDestinations(entitlement)) {
      if (destination.workspaceId == normalized) {
        return _localizedCloudDestinationLabel(destination);
      }
    }
    if (cloud != null) {
      return _localizedCloudDestinationLabel(
        _destinationForCloudProject(cloud, entitlement),
      );
    }
    return L10n.translate(context, 'Shared Cloud');
  }

  String? _localCloudLocationLabel(
    ProjectMeta meta,
    CloudProjectAccessItem? cloud,
  ) {
    if (SharedCloudCachePaths.isManaged(meta.dir)) {
      return L10n.translate(context, 'Shared Cloud');
    }
    return _cloudLocationLabelForWorkspaceId(
      _workspaceIdForLocalCloudProject(meta, cloud: cloud),
      cloud: cloud,
    );
  }

  _LocalCloudStatusPresentation _localCloudStatus(
    ProjectMeta meta,
    CloudProjectAccessItem? cloud, {
    bool syncInProgress = false,
  }) {
    if (SharedCloudCachePaths.isManaged(meta.dir)) {
      return _LocalCloudStatusPresentation(
        statusLabel: _recipientDisplayRoles[meta.dir.path] == 'editor'
            ? 'Edit access\n${syncInProgress ? 'Saving to cloud…' : _recipientSaveStates[meta.dir.path] ?? 'Device sync needs recovery'}'
            : L10n.translate(context, 'View Only'),
        icon: _recipientDisplayRoles[meta.dir.path] == 'editor' ? Icons.edit_outlined : Icons.visibility_outlined,
        color: const Color(0xFFA4C2FF),
      );
    }
    if (syncInProgress) {
      final baseLabel = L10n.translate(context, 'Saving to cloud…');
      return _LocalCloudStatusPresentation(
        statusLabel: baseLabel,
        icon: Icons.sync_rounded,
        color: const Color(0xFFA4C2FF),
      );
    }
    if (!_hasCloudReference(meta) && !_librarySyncErrors.containsKey(meta.dir.path)) {
      return const _LocalCloudStatusPresentation(statusLabel: 'Saved on this device',
          icon: Icons.phone_android_rounded, color: Colors.white70);
    }
    final failure = _librarySyncErrors[meta.dir.path];
    if (failure != null) {
      return _LocalCloudStatusPresentation(statusLabel: failure,
          icon: failure == 'Choose a version' ? Icons.compare_arrows_rounded
              : failure == cloudSavePendingLabel ? Icons.cloud_queue_rounded : Icons.cloud_off_rounded,
          color: failure == cloudSavePendingLabel ? Colors.white70 : const Color(0xFFFFC56E));
    }
    final freshness = resolveProjectCloudFreshness(
      project: meta,
      cloudStatusAvailable: cloud != null,
      latestCloudRevision: cloud?.documentRevision,
    );
    late final String baseLabel;
    late final IconData icon;
    late final Color color;
    switch (freshness) {
      case ProjectCloudFreshness.diverged:
        baseLabel = L10n.translate(context, 'Choose a version');
        icon = Icons.compare_arrows_rounded;
        color = const Color(0xFFFFC56E);
      case ProjectCloudFreshness.cloudAhead:
        baseLabel = L10n.translate(context, 'Cloud update available');
        icon = Icons.cloud_download_rounded;
        color = const Color(0xFFFFC56E);
      case ProjectCloudFreshness.localChanges:
        baseLabel = L10n.translate(context, 'Saved on this device');
        icon = Icons.cloud_off_rounded;
        color = const Color(0xFFFFC56E);
      case ProjectCloudFreshness.linkedUnknown:
        baseLabel = L10n.translate(context, 'Saved on this device');
        icon = Icons.cloud_outlined;
        color = const Color.fromRGBO(244, 244, 244, 0.68);
      case ProjectCloudFreshness.synced:
        baseLabel = L10n.translate(context, 'Saved to cloud');
        icon = Icons.cloud_done_rounded;
        color = const Color(0xFFA4C2FF);
    }
    return _LocalCloudStatusPresentation(
      statusLabel: baseLabel,
      icon: icon,
      color: color,
    );
  }

  bool _cloudScopedDisplayNameAllowed({
    required ProjectMeta original,
    required String requestedName,
  }) {
    final desired = requestedName.trim().toLowerCase();
    if (desired.isEmpty || !_hasCloudReference(original)) return false;
    final originalWorkspaceId = _workspaceIdForLocalCloudProject(
      original,
      cloud: _cloudProjectForLocal(original),
    );
    final originalPath = original.dir.path;
    for (final project in _projects) {
      if (project.dir.path == originalPath) continue;
      if (project.name.trim().toLowerCase() != desired) continue;
      if (!_hasCloudReference(project)) return false;
      final projectWorkspaceId = _workspaceIdForLocalCloudProject(
        project,
        cloud: _cloudProjectForLocal(project),
      );
      if (projectWorkspaceId == originalWorkspaceId) return false;
    }
    return true;
  }

  Future<void> _restoreCloudScopedDisplayNameIfAllowed({
    required ProjectMeta original,
    required Directory renamedDir,
    required String requestedName,
  }) async {
    final trimmed = requestedName.trim();
    if (trimmed.isEmpty) return;
    if (!_cloudScopedDisplayNameAllowed(
      original: original,
      requestedName: trimmed,
    )) {
      return;
    }
    final json = await ProjectManager.readProjectJson(renamedDir);
    json['name'] = trimmed;
    await ProjectManager.writeProjectJson(renamedDir, json);
  }

  String _downloadedCloudProjectDisplayName({
    required CloudProjectAccessItem cloud,
    required String resolvedName,
  }) {
    final desiredName = cloud.name.trim();
    if (desiredName.isEmpty) return resolvedName;
    final desiredLower = desiredName.toLowerCase();
    final cloudWorkspaceId = cloud.workspaceId.trim();
    for (final project in _projects) {
      if (project.name.trim().toLowerCase() != desiredLower) continue;
      if (!_hasCloudReference(project)) return resolvedName;
      final projectWorkspaceId = _workspaceIdForLocalCloudProject(
        project,
        cloud: _cloudProjectForLocal(project),
      );
      if (projectWorkspaceId == cloudWorkspaceId) return resolvedName;
    }
    return desiredName;
  }

  bool _localCloudSaveInFlight(ProjectMeta local, [CloudProjectAccessItem? cloud]) {
    if (SharedCloudCachePaths.isManaged(local.dir)) return false;
    final saving = ProjectManager.cloudProjectSyncInFlight.value;
    return saving.contains(local.projectId) ||
        saving.contains(local.cloudProjectId) ||
        (_signedInUserId.isNotEmpty &&
            saving.contains(personalCloudProjectId(_signedInUserId, local.projectId))) ||
        (cloud != null && saving.contains(cloud.projectId));
  }

  bool _localCloudSyncInFlight(
    ProjectMeta meta,
    CloudProjectAccessItem? cloud,
  ) {
    final projectId = meta.projectId.trim();
    final cloudProjectId = (meta.cloudProjectId ?? '').trim();
    final editorSyncs = ProjectManager.cloudProjectSyncInFlight.value;
    final waitForListing = !SharedCloudCachePaths.isManaged(meta.dir);
    return (projectId.isNotEmpty &&
            (_cloudProjectsInFlight.contains(projectId) ||
                editorSyncs.contains(projectId) ||
                (waitForListing && _settlingCloudProjectSyncs.contains(projectId)))) ||
        (cloudProjectId.isNotEmpty &&
            (_cloudProjectsInFlight.contains(cloudProjectId) ||
                editorSyncs.contains(cloudProjectId) ||
                (waitForListing && _settlingCloudProjectSyncs.contains(cloudProjectId)))) ||
        (cloud != null &&
            (_cloudProjectsInFlight.contains(cloud.projectId) ||
                editorSyncs.contains(cloud.projectId) ||
                (waitForListing && _settlingCloudProjectSyncs.contains(cloud.projectId))));
  }

  List<CloudProjectAccessItem> _visibleCloudProjects() {
    final query = _searchController.text.trim().toLowerCase();
    final entitlement = context.read<EntitlementService>();
    final selectedDestination = _selectedCloudDestination(entitlement);
    final filtered = _cloudProjects.where((project) {
      if (!project.isBundleStorage) return false;
      if (!_cloudProjectIsInDestination(project, selectedDestination)) {
        return false;
      }
      if (query.isEmpty) return true;
      if (_matchesCloudFamilySearch(project, _ownedGroups[project.groupId], query)) return true;
      final frozen = localFrozenMixSibling(
        projects: _projects,
        localProject: _localProjectForCloud(project),
      );
      return frozen != null && frozen.name.toLowerCase().contains(query);
    }).toList();
    int compareLocation(CloudProjectAccessItem a, CloudProjectAccessItem b) {
      final aLabel = _destinationForCloudProject(a, entitlement).label;
      final bLabel = _destinationForCloudProject(b, entitlement).label;
      return aLabel.toLowerCase().compareTo(bLabel.toLowerCase());
    }

    switch (_sortMode) {
      case _ProjectSortMode.alphabetical:
        filtered.sort((a, b) {
          final location = compareLocation(a, b);
          if (location != 0) return location;
          return a.displayName.toLowerCase().compareTo(b.displayName.toLowerCase());
        });
        break;
      case _ProjectSortMode.recent:
        filtered.sort((a, b) {
          final location = compareLocation(a, b);
          if (location != 0) return location;
          final aTime = a.updatedAt ?? DateTime.fromMillisecondsSinceEpoch(0);
          final bTime = b.updatedAt ?? DateTime.fromMillisecondsSinceEpoch(0);
          return bTime.compareTo(aTime);
        });
        break;
    }
    return filtered;
  }

  ProjectMeta? _sharedCacheFor(CloudProjectAccessItem cloud) {
    for (final meta in _projects) {
      if (SharedCloudCachePaths.isManaged(meta.dir) &&
          matchesGroupedCloudCache(meta, cloud, _signedInUserId)) {
        return meta;
      }
    }
    return null;
  }

  Widget _buildSharedProjectsBody(double bottomPadding) {
    final auth = context.watch<AuthService>();
    final query = _searchController.text.trim().toLowerCase();
    final rows = _sharedProjects
        .where(
          (row) =>
              query.isEmpty ||
              _matchesCloudFamilySearch(row, _sharedGroups[row.groupId], query),
        )
        .toList();
    rows.sort(
      (a, b) => _sortMode == _ProjectSortMode.alphabetical
          ? a.name.toLowerCase().compareTo(b.name.toLowerCase())
          : (b.updatedAt ?? DateTime.fromMillisecondsSinceEpoch(0)).compareTo(
              a.updatedAt ?? DateTime.fromMillisecondsSinceEpoch(0),
            ),
    );
    final cachedOnly = _projects.where((project) =>
        _sharedLoaded &&
        SharedCloudCachePaths.belongsToAccount(project.dir, _signedInUserId) &&
        !_hiddenSharedGroups.contains(project.cloudGroupId) &&
        !rows.any((cloud) => cloud.projectId == project.cloudProjectId) &&
        (query.isEmpty || project.name.toLowerCase().contains(query))).toList();
    String? state;
    if (!_sharingEntryEnabled) {
      state = 'Project sharing is temporarily unavailable.';
    } else if (!auth.isSignedIn) {
      state = 'Sign in to see projects shared with you.';
    } else if (rows.isEmpty && cachedOnly.isEmpty &&
        _sharedLoaded &&
        !_sharedLoading &&
        _sharedError == null &&
        (query.isEmpty || !(_cloudGroupSearchChecking || _cloudGroupSearchHasErrors))) {
      state = query.isEmpty
          ? 'No projects shared with you yet.'
          : 'No matching projects.';
    }
    return ListView(
      key: const ValueKey('projects_list_sharedWithMe'),
      controller: _libraryScrollControllers[_ProjectLibraryTab.sharedWithMe],
      padding: EdgeInsets.only(bottom: bottomPadding),
      children: [
        for (final project in cachedOnly)
          Padding(padding: const EdgeInsets.only(bottom: 10),
            child: _buildOnDeviceFamilyTile(group: ProjectFamilyGroup(members: [project]), compact: true)),
        if (query.isNotEmpty) _buildCloudGroupSearchStatus(),
        if (state != null)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 48),
            child: Text(
              L10n.cloudProjectMessage(context, state),
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.white70),
            ),
          ),
        if (_sharedError != null)
          Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              children: [
                Text(
                  L10n.cloudProjectMessage(context, _sharedError!),
                  key: const ValueKey('shared_projects_error'),
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Colors.white70),
                ),
                AccountGlassAction(
                  key: const ValueKey('shared_projects_retry'),
                  onPressed: _sharedLoading
                      ? null
                      : () => _refreshSharedProjects(
                          loadMore: _sharedErrorLoadMore,
                        ),
                  child:  Text(L10n.translate(context, "Retry")),
                ),
              ],
            ),
          ),
        for (final cloud in rows) ...[
          if (_sharedGroups[cloud.groupId] case final group?)
            _buildCloudGroupCard(group)
          else _buildSharedProjectCard(cloud),
          const SizedBox(height: 10),
        ],
        if (_sharedLoading)
          const Padding(
            padding: EdgeInsets.all(24),
            child: Center(child: CircularProgressIndicator(color: Colors.white)),
          ),
        if (_sharedCursor != null && _sharedError == null && !_sharedLoading)
          Center(
            child: AccountGlassAction(
              key: const ValueKey('shared_projects_load_more'),
              onPressed: () => _refreshSharedProjects(loadMore: true),
              child:  Text(L10n.translate(context, "Load more")),
            ),
          ),
      ],
    );
  }

  ProjectMeta? _recentLocalFor(RecentProjectReference row) {
    for(final project in _projects) {
      if(!row.matchesLocal(project)) continue;
      if(row.isCloud && (project.cloudProjectId!=row.cloudProjectId ||
          ((project.cloudAccountId ?? '').isNotEmpty && project.cloudAccountId!=row.accountId) ||
          (row.groupId!=null && project.cloudGroupId!=row.groupId))) { continue; }
      if(SharedCloudCachePaths.isManaged(project.dir) &&
          !SharedCloudCachePaths.belongsToAccount(project.dir, row.accountId ?? '')) { continue; }
      return project;
    }
    return null;
  }

  CloudProjectAccessItem? _recentCloudFor(RecentProjectReference row) {
    for(final cloud in [..._cloudProjects,..._sharedProjects]) {
      if(cloud.projectId==row.cloudProjectId && (row.groupId==null || cloud.groupId==row.groupId)) return cloud;
    }
    return null;
  }

  Future<void> _openRecent(RecentProjectReference row) async {
    final local=_recentLocalFor(row);
    if(local!=null) {
      // Same protected On Device resolver, with its established offline rules.
      await _openProject(local.dir);
      return;
    }
    if(!row.isCloud || !_cloudProjectsFeatureEnabled) return;
    final auth=context.read<AuthService>();
    if(!auth.isSignedIn || auth.signedInUser?.userId!=row.accountId) return;
    final operation=CloudDownloadOperation(auth);
    _verifiedCloudOperations.add(operation);
    try {
      CloudProjectAccessItem? cloud;
      if(row.groupId!=null) {
        final token=await CloudProjectShareCapabilities.instance.read(operation,row.groupId!,row.cloudProjectId!,null);
        cloud=await _cloudProjectService.resolveInvitation(operation:operation,
            groupId:row.groupId!,projectId:row.cloudProjectId!,shareToken:token);
      } else {
        final listing=await _cloudProjectService.listProjects(auth:auth);
        operation.check();
        for(final candidate in listing.cloudProjects) {
          if(candidate.projectId==row.cloudProjectId) cloud=candidate;
        }
        if(cloud==null) { throw const CloudSharingException('PROJECT_UNAVAILABLE','This project is not available in the current cloud listing. Retry shortly; its Recent reference is kept.'); }
      }
      operation.check();
      if(!mounted) return;
      await _openCloudProject(cloud);
    } catch(error) {
      if(error is CloudSharingException && {'PROJECT_NOT_FOUND','PROJECT_DELETED','GROUP_NOT_FOUND'}.contains(error.code)) {
        try {
          final history = ProjectRecentHistory(await ProjectManager.libraryDirectory());
          if (error.code == 'GROUP_NOT_FOUND' && row.groupId != null) {
            await history.removeGroup(row.accountId!, row.groupId!);
          } else { await history.removeCloud(row.accountId!, row.cloudProjectId!); }
        }
        catch(_) { /* Retained device files are independent of history. */ }
        await _refreshRecent();
      }
      if(mounted && auth.sessionGeneration==operation.generation && auth.signedInUser?.userId==operation.accountId) {
        _showLibrarySnackBar(context,cloudAccessError(error),tone:AppPopupTone.warning);
      }
    } finally {
      operation.dispose();_verifiedCloudOperations.remove(operation);
    }
  }

  Widget _buildRecentBody(double bottomPadding) {
    if ((_loading || !_recentLoaded) && _recentProjects.isEmpty &&
        _recentError == null && _loadError == null) {
      return  Center(child: Column(mainAxisSize: MainAxisSize.min, children: [
        CircularProgressIndicator(color: Colors.white),
        SizedBox(height: 12),
        Text(L10n.translate(context, "Loading projects…"), style: TextStyle(fontFamily: 'Pretendard', color: Colors.white70)),
      ]));
    }
    final account=context.watch<AuthService>().signedInUser?.userId;
    final query=_searchController.text.trim().toLowerCase();
    final rows=_recentProjects.where((row) {
      if(row.isCloud && row.accountId!=account) return false;
      final local=_recentLocalFor(row);
      if(local==null && (!row.isCloud || !_cloudProjectsFeatureEnabled)) return false;
      if(widget.hideDemoProjects && row.kind=='demo') return false;
      final name=local?.name ?? _recentCloudFor(row)?.name ?? 'Cloud project';
      return query.isEmpty || name.toLowerCase().contains(query);
    }).toList();
    if(_sortMode==_ProjectSortMode.alphabetical) { rows.sort((a,b) =>
      (_recentLocalFor(a)?.name ?? _recentCloudFor(a)?.name ?? '').toLowerCase().compareTo(
      (_recentLocalFor(b)?.name ?? _recentCloudFor(b)?.name ?? '').toLowerCase())); }
    return ListView(key:const ValueKey('projects_list_recent'),
      controller:_libraryScrollControllers[_ProjectLibraryTab.recent],padding:EdgeInsets.only(bottom:bottomPadding),
      children:[
        if(_recentError!=null || _loadError!=null || rows.isEmpty) Padding(padding:const EdgeInsets.symmetric(vertical:48),
          child:Text(L10n.cloudProjectMessage(context, _recentError ?? _loadError ?? (query.isEmpty ? 'Projects you open on this device appear here.' : 'No matching projects.')),
            textAlign:TextAlign.center,style:const TextStyle(fontFamily:'Pretendard',color:Colors.white70))),
        for(final row in rows) Padding(padding:const EdgeInsets.only(bottom:10),
          child:Builder(builder:(context) {
            final local=_recentLocalFor(row),cloud=_recentCloudFor(row);
            final name=local?.name ?? cloud?.name ?? 'Cloud project';
            final role=local==null ? cloud?.discoveryRole : _recipientDisplayRoles[local.dir.path];
            final recipient = role == 'viewer' || role == 'editor';
            final saveStatus=local==null ? 'Download to open' :
              SharedCloudCachePaths.isManaged(local.dir) ? (_recipientSaveStates[local.dir.path] ?? '') :
              row.isCloud ? _localCloudStatus(local,cloud,syncInProgress:_localCloudSyncInFlight(local,cloud)).statusLabel : 'Saved on this device';
            return ProjectContextMenuRegion(child: Semantics(button:true,label:L10n.translateWithParams(context, "Open recent project {name}", {"name": (name).toString()}),
              child:Material(color:Colors.transparent,child:InkWell(
                key:ValueKey('recent_project_${row.localProjectId}'),borderRadius:BorderRadius.circular(24),
                onTap:() => _openRecent(row),child:_ProjectTileGlassSurface(color:_kProjectLibraryGlassTint,child:
                  Row(children:[Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
                    _ProjectTileHeader(title:name),const SizedBox(height:6),
                    Container(height:1,color:Colors.white.withValues(alpha:0.20)),const SizedBox(height:6),
                    if(recipient) ...[
                      _ProjectOwnershipRow(
                        owner: local == null ? cloud!.ownerProfile.label :
                          _recipientOwnerNames[local.dir.path] ?? L10n.translate(context, 'project owner'),
                        editor: role == 'editor'),
                      const SizedBox(height:8),
                      Container(height:1,color:Colors.white.withValues(alpha:0.20)),
                      const SizedBox(height:8),
                    ],
                    _ProjectTileMetadata(primary: L10n.translateWithParams(context, 'Last opened : {time}', {'time': _formatLastOpened(row.openedAt)}),
                      trailing: recipient ? 'Shared' : null),
                    if (saveStatus.isNotEmpty) ...[
                      const SizedBox(height:4),
                      InkWell(onTap: local == null ? null : _projectCloudRecoveryAction(local),
                        child: Text(L10n.cloudProjectMessage(context, saveStatus),style:const TextStyle(fontFamily:'Pretendard',color:Colors.white70,fontSize:12))),
                    ],
                  ])),if(local!=null) _buildProjectItemMenu(project:local,key:ValueKey('recent_menu_${row.localProjectId}')),
                ]))))));
          })),
      ]);
  }

  Widget _buildLibraryHeader({
    required bool compact,
    required Widget leading,
    required Widget tabs,
    required Widget trailing,
  }) {
    return Row(
      key: const ValueKey('library_header_actions'),
      crossAxisAlignment: compact ? CrossAxisAlignment.start : CrossAxisAlignment.center,
      children: [
        leading,
        SizedBox(width: compact ? 4 : 10),
        Expanded(child: tabs),
        SizedBox(width: compact ? 4 : 10),
        trailing,
      ],
    );
  }

  bool _familyOperationCurrent(CloudDownloadOperation operation) {
    try { operation.check(); return true; } on CloudDownloadException { return false; }
  }

  Future<void> _refreshOwnedGroups({bool loadMore = false}) async {
    if (!_sharingEntryEnabled || !_cloudProjectsFeatureEnabled || !mounted) return;
    if (loadMore && (_ownedGroupOperation != null || _ownedGroupCursor == null)) return;
    _ownedGroupOperation?.cancel();
    final operation = CloudDownloadOperation(context.read<AuthService>());
    setState(() {
      _ownedGroupOperation = operation;
      _ownedGroupError = null;
      if (!loadMore) _ownedEmptyPages = 0;
    });
    try {
      final cursor = loadMore ? _ownedGroupCursor : null;
      final page = await _cloudProjectService.listProjectGroups(operation: operation,
          owned: true, cursor: cursor);
      operation.check();
      if (!mounted || !identical(operation, _ownedGroupOperation)) return;
      if (cursor != null && page.nextCursor == cursor) {
        throw const CloudSharingException('INVALID_RESPONSE', 'Cloud families could not be loaded. Retry.');
      }
      setState(() {
        final previousCount = _ownedGroups.length;
        _rememberCloudGroups(_ownedGroups, page.groups, replace: !loadMore);
        _ownedGroupsLoaded = true;
        // Searching can hide newly fetched groups. Bound that continuation as
        // well as genuinely empty/duplicate index pages.
        _ownedEmptyPages = loadMore && (_ownedGroups.length == previousCount ||
            !_libraryScrollControllers[_activeSourceTab]!.hasClients)
            ? _ownedEmptyPages + 1 : 0;
        _ownedGroupCursor = page.nextCursor;
        _ownedGroupError = null;
        final rows = <String, CloudProjectAccessItem>{
          for (final row in _cloudProjects) row.projectId: row,
          for (final group in _ownedGroups.values) group.defaultProject.projectId: group.defaultProject,
        };
        _cloudProjects = rows.values.where((row) => !_ownedGroups.containsKey(row.groupId) ||
            _ownedGroups[row.groupId]!.defaultProject.projectId == row.projectId).toList();
      });
      _scheduleCloudGroupSearch();
    } catch (error) {
      // A request timeout cancels its transport, but is still an actionable
      // failure for this account. Explicit/session cancellation stays silent.
      final auth = mounted ? context.read<AuthService>() : null;
      if (mounted && auth?.sessionGeneration == operation.generation &&
          auth?.signedInUser?.userId == operation.accountId &&
          !(error is CloudDownloadException && error.code == 'CANCELLED') &&
          identical(operation, _ownedGroupOperation)) {
        setState(() => _ownedGroupError = error is CloudSharingException ? error.message : 'Cloud families could not be loaded. Retry.');
      }
    } finally {
      if (mounted && identical(operation, _ownedGroupOperation)) {
        setState(() => _ownedGroupOperation = null);
      }
      operation.dispose();
    }
  }

  void _queueOwnedGroupPageCheck() {
    if (_ownedPageCheckScheduled || !mounted) return;
    _ownedPageCheckScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _ownedPageCheckScheduled = false;
      if (!mounted || !widget.isActive || !_sharingEntryEnabled || !(_activeSourceTab == _ProjectLibraryTab.cloudProjects ||
            (_finalNavigationEnabled && _activeSourceTab == _ProjectLibraryTab.yourProjects)) ||
          _ownedGroupOperation != null || _ownedGroupError != null ||
          _ownedGroupCursor == null || _ownedEmptyPages >= 3) {
        return;
      }
      final controller = _libraryScrollControllers[_activeSourceTab]!;
      if (!controller.hasClients || controller.position.extentAfter < 300) {
        unawaited(_refreshOwnedGroups(loadMore: true));
      }
    });
  }

  Widget _ownedGroupPageFooter() {
    if (!_sharingEntryEnabled) return const SizedBox.shrink();
    _queueOwnedGroupPageCheck();
    final loading = _ownedGroupOperation != null;
    return Padding(padding: const EdgeInsets.symmetric(vertical: 12), child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (loading) const SizedBox(key: ValueKey('owned_projects_loading'), width: 22, height: 22,
          child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white)),
        if (_ownedGroupError != null) ...[
          Text(L10n.cloudProjectMessage(context, _ownedGroupError!),
            key: const ValueKey('owned_projects_error'), textAlign: TextAlign.center,
            style: const TextStyle(fontFamily: 'Pretendard', color: Colors.white70)),
          const SizedBox(height: 8),
          AccountGlassAction(key: const ValueKey('owned_projects_retry'),
            onPressed: loading ? null : () { _ownedEmptyPages = 0; unawaited(_refreshOwnedGroups(loadMore: _ownedGroupCursor != null)); },
            child: Text(L10n.translate(context, 'Retry'))),
        ] else if (!loading && _ownedGroupCursor != null && _ownedEmptyPages >= 3)
          // Sparse index pages cannot trigger an unbounded background scan.
          AccountGlassAction(key: const ValueKey('owned_projects_load_more'),
            onPressed: () { _ownedEmptyPages = 0; unawaited(_refreshOwnedGroups(loadMore: true)); },
            child: Text(L10n.translate(context, 'Load more'))),
      ],
    ));
  }

  void _rememberCloudGroups(Map<String, CloudProjectGroupDescriptor> target,
      List<CloudProjectGroupDescriptor> groups, {required bool replace}) {
    final previous = Map<String, CloudProjectGroupDescriptor>.from(target);
    if (replace) target.clear();
    for (final group in groups) {
      if (previous[group.groupId]?.groupVersion != group.groupVersion) {
        _cloudGroupMemberOperations.remove(group.groupId)?.cancel();
        _cloudGroupMemberLoads.remove(group.groupId);
        _cloudGroupMembers.remove(group.groupId);
        _cloudGroupMemberCursors.remove(group.groupId);
        _cloudGroupMemberErrors.remove(group.groupId);
      }
      target[group.groupId] = group;
    }
  }

  bool _matchesCloudFamilySearch(CloudProjectAccessItem project,
      CloudProjectGroupDescriptor? group, String query) =>
      project.displayName.toLowerCase().contains(query) ||
      project.ownerProfile.displayName.toLowerCase().contains(query) ||
      project.ownerProfile.username.toLowerCase().contains(query) ||
      (group?.name.toLowerCase().contains(query) ?? false) ||
      (_cloudGroupMembers[project.groupId]?.any((member) => member.displayName.toLowerCase().contains(query)) ?? false);

  Iterable<CloudProjectGroupDescriptor> get _cloudGroupsForSearch {
    if (!_sharingEntryEnabled) return const [];
    if (_activeSourceTab == _ProjectLibraryTab.sharedWithMe) return _sharedGroups.values;
    if (_finalNavigationEnabled && _activeSourceTab == _ProjectLibraryTab.yourProjects) {
      return _ownedGroups.values.where((group) => _matchesProjectLocation(group.defaultProject.workspaceId));
    }
    if (_activeSourceTab != _ProjectLibraryTab.cloudProjects) return const [];
    final destination = _selectedCloudDestination(context.read<EntitlementService>());
    return _ownedGroups.values.where((group) => _cloudProjectIsInDestination(group.defaultProject, destination));
  }

  bool get _cloudGroupSearchHasErrors =>
      _cloudGroupsForSearch.any((group) => _cloudGroupMemberErrors.containsKey(group.groupId));

  void _handleProjectSearchChanged() {
    final query = _searchController.text.trim().toLowerCase();
    if (query == _cloudGroupSearchQuery) return;
    _cloudGroupSearchQuery = query;
    _scheduleCloudGroupSearch();
  }

  void _scheduleCloudGroupSearch() {
    if (!mounted) return;
    final generation = ++_cloudGroupSearchGeneration;
    _cloudGroupSearchTimer?.cancel();
    for (final entry in _cloudGroupMemberOperations.entries) {
      if (!_expandedCloudGroups.contains(entry.key)) entry.value.cancel();
    }
    final query = _searchController.text.trim().toLowerCase();
    final groups = _cloudGroupsForSearch.toList();
    setState(() => _cloudGroupSearchChecking = query.isNotEmpty && groups.isNotEmpty);
    if (!_cloudGroupSearchChecking) return;
    _cloudGroupSearchTimer = Timer(const Duration(milliseconds: 300), () async {
      bool current() => mounted && generation == _cloudGroupSearchGeneration;
      try {
        for (final group in groups) {
          if (!current()) return;
          if (!_cloudGroupMembers.containsKey(group.groupId) || _cloudGroupMemberErrors.containsKey(group.groupId)) {
            await _loadCloudGroupMembers(group);
          }
          final cursors = <String>{};
          while (current() && !_cloudGroupMemberErrors.containsKey(group.groupId)) {
            final cursor = _cloudGroupMemberCursors[group.groupId];
            if (cursor == null) break;
            if (!cursors.add(cursor)) {
              setState(() => _cloudGroupMemberErrors[group.groupId] = 'Mix listing did not advance. Refresh and retry.');
              break;
            }
            await _loadCloudGroupMembers(group, loadMore: true);
          }
          if (current() && !_cloudGroupMemberErrors.containsKey(group.groupId) &&
              (_cloudGroupMembers[group.groupId]?.length ?? 0) < group.publishedMemberCount) {
            setState(() => _cloudGroupMemberErrors[group.groupId] =
                'Mix metadata is still catching up. Refresh or retry search.');
          }
        }
      } finally {
        if (current()) setState(() => _cloudGroupSearchChecking = false);
      }
    });
  }

  Widget _buildCloudGroupSearchStatus() {
    if (_cloudGroupSearchChecking) {
      return  Padding(padding: EdgeInsets.all(8),
          child: Text(L10n.translate(context, "Searching mixes…"), key: ValueKey('cloud_family_search_progress'),
              style: TextStyle(color: Colors.white70)));
    }
    if (!_cloudGroupSearchHasErrors) return const SizedBox.shrink();
    return Column(children: [
       Text(L10n.translate(context, "Some mixes could not be searched. Loaded results are kept."),
          key: ValueKey('cloud_family_search_error'), style: TextStyle(color: Colors.white70)),
      AccountGlassAction(key: const ValueKey('cloud_family_search_retry'),
          onPressed: _scheduleCloudGroupSearch, child:  Text(L10n.translate(context, "Retry search"))),
    ]);
  }

  Future<void> _loadCloudGroupMembers(CloudProjectGroupDescriptor group, {bool loadMore = false}) {
    final pending = _cloudGroupMemberLoads[group.groupId];
    final operation = _cloudGroupMemberOperations[group.groupId];
    if (pending != null && operation != null && _familyOperationCurrent(operation)) return pending;
    late final Future<void> load;
    load = _performCloudGroupMemberLoad(group, loadMore: loadMore).whenComplete(() {
      if (identical(_cloudGroupMemberLoads[group.groupId], load)) _cloudGroupMemberLoads.remove(group.groupId);
    });
    _cloudGroupMemberLoads[group.groupId] = load;
    return load;
  }

  Future<void> _performCloudGroupMemberLoad(CloudProjectGroupDescriptor group, {bool loadMore = false}) async {
    final operation = CloudDownloadOperation(context.read<AuthService>());
    _cloudGroupMemberOperations[group.groupId] = operation;
    setState(() => _cloudGroupMemberErrors.remove(group.groupId));
    try {
      final page = await _cloudProjectService.listProjectMembers(operation: operation,
          groupId: group.groupId, cursor: loadMore ? _cloudGroupMemberCursors[group.groupId] : null);
      operation.check();
      if (!mounted || !identical(operation, _cloudGroupMemberOperations[group.groupId])) return;
      setState(() {
        final rows = <String, CloudProjectAccessItem>{
          if (loadMore) for (final row in _cloudGroupMembers[group.groupId] ?? []) row.projectId: row,
          for (final row in page.members) row.projectId: row,
        };
        _cloudGroupMembers[group.groupId] = rows.values.toList();
        _cloudGroupMemberCursors[group.groupId] = page.nextCursor;
      });
    } catch (error) {
      if (mounted && _familyOperationCurrent(operation) && identical(operation, _cloudGroupMemberOperations[group.groupId])) {
        setState(() => _cloudGroupMemberErrors[group.groupId] = error is CloudSharingException ? error.message : 'Mixes could not be loaded. Retry.');
      }
    } finally {
      if (identical(operation, _cloudGroupMemberOperations[group.groupId])) {
        _cloudGroupMemberOperations.remove(group.groupId);
        if (mounted) setState(() {});
      }
      operation.dispose();
    }
  }

  final _cloudDeletionBusy = <String>{};
  final _cloudDeletionAttempts = <String, ({String operation, String version})>{};
  Future<void> _deleteSharedCloud(CloudProjectGroupDescriptor group, {CloudProjectAccessItem? member}) async {
    final auth = context.read<AuthService>();
    final operation = CloudDownloadOperation(auth);
    final key = '${operation.accountId}/${group.groupId}/${member?.projectId ?? 'group'}';
    if (_cloudDeletionBusy.contains(key)) { operation.dispose(); return; }
    _cloudDeletionBusy.add(key);
    _verifiedCloudOperations.add(operation);
    final version = member?.memberVersion ?? group.groupVersion;
    if (version.isEmpty) { _cloudDeletionBusy.remove(key); _verifiedCloudOperations.remove(operation); operation.dispose(); return; }
    setState(() {});
    try {
      final confirm = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => CloudProjectNoticeDialog(
          title: Row(children: [
            const Icon(Icons.delete_outline_rounded, color: Colors.white, size: 22),
            const SizedBox(width: 12),
            Expanded(child: Text(L10n.translate(dialogContext,
              member == null ? 'Delete project?' : 'Delete this mix?'))),
          ]),
          content: Text([
            L10n.translate(dialogContext,
              'Delete ${member?.name ?? group.name} from your library and cloud across devices?'),
            if (member == null && group.publishedMemberCount > 1)
              L10n.translate(dialogContext, 'This includes all Frozen mixes in this project.'),
          ].join('\n\n')),
          actions: [
            AccountGlassAction(onPressed: () => Navigator.of(dialogContext).pop(false), child: Text(L10n.translate(dialogContext, 'Cancel'))),
            AccountGlassAction(danger: true,
              onPressed: () => Navigator.of(dialogContext).pop(true), child: Text(L10n.translate(dialogContext, 'Delete'))),
          ],
        ),
      );
      operation.check();
      if (!mounted || confirm != true) return;
      final prior = _cloudDeletionAttempts[key];
      final attempt = prior ?? (operation: const Uuid().v4(), version: version);
      _cloudDeletionAttempts[key] = attempt;
      if (member == null) {
        await _cloudProjectService.deleteProjectGroup(operation: operation, group: group,
            operationId: attempt.operation, expectedVersion: attempt.version);
      } else {
        await _cloudProjectService.deleteProjectMember(operation: operation, project: member,
            operationId: attempt.operation, expectedVersion: attempt.version);
      }
      operation.check();
      if (!mounted) return;
      _cloudDeletionAttempts.remove(key);
      if (_finalNavigationEnabled && group.defaultProject.ownerUserId == operation.accountId) {
        for (final local in List<ProjectMeta>.of(_projects)) {
          if (!SharedCloudCachePaths.isManaged(local.dir) && local.cloudGroupId == group.groupId &&
              (member == null || local.cloudProjectId == member.projectId)) {
            operation.check();
            await ProjectManager.deleteProject(local.dir);
          }
        }
        _projects.removeWhere((local) => !SharedCloudCachePaths.isManaged(local.dir) &&
            local.cloudGroupId == group.groupId && (member == null || local.cloudProjectId == member.projectId));
      }
      final recent = ProjectRecentHistory(await ProjectManager.libraryDirectory());
      try {
        if (member == null) {
          await recent.removeGroup(operation.accountId, group.groupId);
        } else {
          await recent.removeCloud(operation.accountId, member.projectId);
        }
      } on FileSystemException {
        if (mounted) {
          _showLibrarySnackBar(context, 'Deleted from cloud; Recent cleanup needs Retry. Device files are kept.', tone: AppPopupTone.warning);
        }
      }
      operation.check();
      if (!mounted) return;
      setState(() {
        _cloudProjects.removeWhere((row) => member == null ? row.groupId == group.groupId : row.projectId == member.projectId);
        _ownedGroups.remove(group.groupId); _cloudGroupMembers.remove(group.groupId);
      });
      await _refreshOwnedGroups();
      await _refreshRecent();
    } on CloudSharingException catch (error) {
      if ({'MEMBER_CHANGED', 'GROUP_CHANGED'}.contains(error.code)) {
        _cloudDeletionAttempts.remove(key);
        await _refreshOwnedGroups();
        if (member != null && mounted) await _loadCloudGroupMembers(group);
      }
      if (mounted && _familyOperationCurrent(operation)) _showLibrarySnackBar(context, error.message, tone: AppPopupTone.error);
    } finally {
      _cloudDeletionBusy.remove(key);
      _verifiedCloudOperations.remove(operation);
      operation.dispose();
      if (mounted) setState(() {});
    }
  }

  Widget _buildCloudGroupCard(CloudProjectGroupDescriptor group) {
    final expanded = _expandedCloudGroups.contains(group.groupId);
    final owner = group.defaultProject.ownerUserId == _signedInUserId;
    final local = owner ? _localProjectForCloud(group.defaultProject) : null;
    final profile = group.defaultProject.ownerProfile;
    final ownerName = profile.displayName.isNotEmpty ? profile.displayName : profile.hasLabel ? profile.label : L10n.translate(context, 'project owner');
    if (group.publishedMemberCount == 1) {
      // Grouping is an authorization/accounting boundary, not a reason to show
      // the same single mix twice. Keep its group actions and exact identity.
      return KeyedSubtree(
        key: ValueKey('cloud_group_${group.groupId}'),
        child: _buildSharedProjectCard(group.defaultProject,
          title: group.name,
          ownerKey: ValueKey('cloud_group_owner_${group.groupId}'),
          showMemberKind: group.defaultProject.memberKind == 'frozen',
          group: owner ? group : null),
      );
    }
    final busy = _cloudGroupMemberOperations.containsKey(group.groupId);
    final error = _cloudGroupMemberErrors[group.groupId];
    final deletingGroup = _cloudDeletionBusy.contains('$_signedInUserId/${group.groupId}/group');
    final saving = ProjectManager.cloudProjectSyncInFlight.value.contains(group.defaultProject.projectId);
    final opening = _cloudProjectsInFlight.contains(group.defaultProject.projectId);
    return ProjectContextMenuRegion(child: Material(color: Colors.transparent, child: InkWell(
      key: ValueKey('cloud_group_${group.groupId}'),
      onTap: () => _openCloudProject(group.defaultProject),
      borderRadius: BorderRadius.circular(24),
      child: _ProjectTileGlassSurface(color: _kProjectLibraryGlassTint, child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(children: [
              Expanded(child: _ProjectTileHeader(title: group.name)),
              if (saving || opening) const Padding(padding: EdgeInsets.all(8),
                child: SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))),
              if (!owner && _libraryTab == _ProjectLibraryTab.sharedWithMe)
                _buildProjectOptionsMenu(key: ValueKey('cloud_group_menu_${group.groupId}'),
                  actions: [(Icons.visibility_off_outlined, 'Remove from view', () => _hideSharedGroup(group.groupId))]),
              if (owner) _buildProjectOptionsMenu(
                key: ValueKey('cloud_group_menu_${group.groupId}'),
                actionKeys: {'Delete Project': ValueKey('cloud_delete_group_${group.groupId}')},
                destructiveLabels: const {'Delete Project'},
                actions: [
                  if (_cloudProjectService.canRenameProject(group.defaultProject, _signedInUserId))
                    (Icons.drive_file_rename_outline_rounded, 'Rename', () => _renameProject(null, cloud: group.defaultProject)),
                  (Icons.info_outline_rounded, 'Project Info', () => _showCloudProjectDetails(group.defaultProject, group: group)),
                  (Icons.people_outline, 'Share project', () => _shareOwnerProject(group.defaultProject)),
                  if (local != null && !SharedCloudCachePaths.isManaged(local.dir))
                    ..._projectFileActions(local),
                  if (!deletingGroup) (Icons.delete_outline_rounded, 'Delete Project', () => _deleteSharedCloud(group)),
                ],
              ),
              IconButton(key: ValueKey('cloud_group_expand_${group.groupId}'),
                tooltip: expanded ? L10n.translate(context, "Collapse mixes") : L10n.translate(context, "Show mixes"),
                icon: Icon(expanded ? Icons.expand_less : Icons.expand_more, color: Colors.white),
                onPressed: () {
                  setState(() {
                    if (expanded) { _expandedCloudGroups.remove(group.groupId); }
                    else { _expandedCloudGroups.add(group.groupId); }
                  });
                  if (!expanded && !_cloudGroupMembers.containsKey(group.groupId)) { unawaited(_loadCloudGroupMembers(group)); }
                  else if (_searchController.text.trim().isEmpty) { _cloudGroupMemberOperations[group.groupId]?.cancel(); }
                }),
            ]),
            Container(height: 1, color: Colors.white.withValues(alpha: .20)),
            const SizedBox(height: 8),
            _ProjectOwnershipRow(
              owner: ownerName,
              ownerKey: ValueKey('cloud_group_owner_${group.groupId}'),
              editor: owner ? null : group.defaultProject.discoveryRole == 'editor',
            ),
            const SizedBox(height: 8),
            Container(height: 1, color: Colors.white.withValues(alpha: .20)),
            const SizedBox(height: 8),
            Text(L10n.translateWithParams(context, "{publishedMemberCount} {value1}{value2}{value3}", {"publishedMemberCount": (group.publishedMemberCount).toString(), "value1": (group.publishedMemberCount == 1 ? L10n.translate(context, "mix") : L10n.translate(context, "mixes")).toString(), "value2": (owner ? L10n.translate(context, " · Owner") : '').toString(), "value3": (saving ? L10n.translate(context, " · Saving to cloud…") : opening ? L10n.translate(context, " · Opening…") : '').toString()}),
              style: const TextStyle(fontFamily: 'Pretendard', color: Colors.white70, fontSize: 12)),
          ]),
        if (expanded) ...[
          for (final member in _cloudGroupMembers[group.groupId] ?? [])
            Padding(padding: const EdgeInsets.only(top: 10),
              child: _buildSharedProjectCard(member, showMemberKind: true,
                nested: true, group: owner ? group : null)),
          if (busy) const Padding(padding: EdgeInsets.all(12), child: Center(child: SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white)))),
          if (error != null) ...[
            const SizedBox(height: 10),
            Text(L10n.cloudProjectMessage(context, error), style: const TextStyle(fontFamily: 'Pretendard', color: Colors.white70, fontSize: 13)),
            AccountGlassAction(onPressed: () => _loadCloudGroupMembers(group), child:  Text(L10n.translate(context, "Retry"))),
          ],
          if (!busy && _cloudGroupMemberCursors[group.groupId] != null)
            AccountGlassAction(onPressed: () => _loadCloudGroupMembers(group, loadMore: true), child:  Text(L10n.translate(context, "Load more mixes"))),
        ],
      ])))));
  }

  Widget _buildSharedProjectCard(
    CloudProjectAccessItem cloud, {
    bool showMemberKind = false,
    bool nested = false,
    String? title,
    Key? ownerKey,
    CloudProjectGroupDescriptor? group,
  }) {
    final cache = _sharedCacheFor(cloud);
    final owned = cloud.ownerUserId == _signedInUserId;
    final ownerLocal = owned ? _localProjectForCloud(cloud) : null;
    final singleOwnerGroup = group != null && group.publishedMemberCount == 1;
    final busy = _cloudProjectsInFlight.contains(cloud.projectId) ||
        ProjectManager.cloudProjectSyncInFlight.value.contains(cloud.projectId);
    final editor = cloud.discoveryRole == 'editor';
    final freshness = owned
        ? ownerLocal == null ? 'Available in cloud'
            : _localCloudStatus(ownerLocal, cloud, syncInProgress: busy).statusLabel
        : cache == null
        ? 'Not on device'
        : cache.cloudDocumentRevision == cloud.documentRevision
        ? editor
              ? 'On device · No newer cloud version'
              : 'On device · Up to date'
        : 'On device · Cloud update available';
    return ProjectContextMenuRegion(child: Material(
      key: ValueKey('shared_project_${cloud.projectId}'),
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(24),
        onTap: () => _openCloudProject(cloud),
        child: _ProjectTileGlassSurface(
          color: nested
              ? const Color.fromRGBO(9, 9, 9, .20)
              : _kProjectLibraryGlassTint,
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _ProjectTileHeader(title: title ?? cloud.displayName,
                      status: busy ? const _ProjectTileStatus(label: 'Saving to cloud…',
                        icon: Icons.sync_rounded, color: Color(0xFFA4C2FF)) : null),
                    if (title != null && title != cloud.displayName) ...[
                      const SizedBox(height: 4),
                      Text(cloud.displayName, maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontFamily: 'Pretendard',
                          color: Colors.white70, fontSize: 12)),
                    ],
                    const SizedBox(height: 6),
                    Container(
                      height: 1,
                      color: Colors.white.withValues(alpha: .20),
                    ),
                    const SizedBox(height: 8),
                    if (!nested) ...[
                      _ProjectOwnershipRow(
                        ownerKey: ownerKey,
                        owner: cloud.ownerProfile.displayName.isNotEmpty
                            ? cloud.ownerProfile.displayName
                            : cloud.ownerProfile.hasLabel ? cloud.ownerProfile.label : L10n.translate(context, 'project owner'),
                        editor: cloud.ownerUserId == _signedInUserId
                            ? null
                            : editor,
                      ),
                      const SizedBox(height: 8),
                      Container(
                        height: 1,
                        color: Colors.white.withValues(alpha: .20),
                      ),
                      const SizedBox(height: 8),
                    ],
                    Wrap(
                      spacing: 12,
                      runSpacing: 4,
                      children: [
                        if (showMemberKind)
                          Text(
                            cloud.memberKind == 'frozen' ? L10n.translate(context, "Frozen mix") : L10n.translate(context, "Original"),
                            style: const TextStyle(
                              fontFamily: 'Pretendard',
                              color: Colors.white70,
                              fontSize: 12,
                            ),
                          ),
                        if (owned && !nested)
                           Text(
                            L10n.translate(context, "Owner"),
                            style: TextStyle(
                              fontFamily: 'Pretendard',
                              color: Colors.white70,
                              fontSize: 12,
                            ),
                          ),
                        Text(
                          L10n.translate(context, freshness),
                          style: const TextStyle(
                            fontFamily: 'Pretendard',
                            color: Colors.white70,
                            fontSize: 12,
                          ),
                        ),
                        if (!editor &&
                            _sharedEditRequests[cloud.groupId]?.pending == true)
                           Text(
                            L10n.translate(context, "Edit access request pending"),
                            style: TextStyle(
                              fontFamily: 'Pretendard',
                              color: Color(0xFFE5D5A1),
                              fontSize: 12,
                            ),
                          ),
                        if (editor && cache != null)
                          Text(
                            L10n.cloudProjectMessage(context, _recipientSaveStates[cache.dir.path] ?? "Open to verify device access"),
                            style: const TextStyle(
                              fontFamily: 'Pretendard',
                              color: Colors.white70,
                              fontSize: 12,
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
                _buildProjectOptionsMenu(
                  key: singleOwnerGroup
                      ? ValueKey('cloud_group_menu_${group.groupId}')
                      : ValueKey('shared_project_menu_${cloud.projectId}'),
                  actionKeys: {
                    if (singleOwnerGroup) 'Delete Project': ValueKey('cloud_delete_group_${group.groupId}'),
                    'Delete this mix': ValueKey(
                      'cloud_delete_member_${cloud.projectId}',
                    ),
                  },
                  destructiveLabels: const {'Delete this mix', 'Delete Project'},
                  actions: [
                    if (_cloudProjectService.canRenameProject(cloud, _signedInUserId))
                      (Icons.drive_file_rename_outline_rounded, 'Rename', () => _renameProject(null, cloud: cloud)),
                    (Icons.info_outline_rounded, 'Project Info', () => _showCloudProjectDetails(cloud, group: singleOwnerGroup ? group : null)),
                    (
                      Icons.folder_open_rounded,
                      'Open',
                      () => _openCloudProject(cloud),
                    ),
                    if (!owned && !nested && _libraryTab == _ProjectLibraryTab.sharedWithMe)
                      (Icons.visibility_off_outlined, 'Remove from view', () => _hideSharedGroup(cloud.groupId)),
                    if (cloud.ownerUserId != _signedInUserId &&
                        !cloud.isWorkspaceProject && !editor &&
                        _cloudProjectService.editorEntryEnabled)
                      (
                        Icons.person_add_alt_1_outlined,
                        'Request Edit Access',
                        () => _requestSharedEdit(cloud),
                      ),
                    if (cloud.ownerUserId == _signedInUserId &&
                        _sharingEntryEnabled &&
                        _cloudProjectService.canManageProjectAccess(
                          cloud,
                          _signedInUserId,
                        ))
                      (
                        Icons.people_outline,
                        'Share project',
                        () => _shareOwnerProject(cloud),
                      ),
                    if (ownerLocal != null && !SharedCloudCachePaths.isManaged(ownerLocal.dir))
                      ..._projectFileActions(ownerLocal),
                    if (cache != null) ...[
                      (
                        Icons.content_copy_rounded,
                        'Save a copy',
                        () => _openVerifiedCloudProject(
                          cloud,
                          initialAction: AudioEditorInitialAction.saveCopy,
                        ),
                      ),
                      (
                        Icons.audio_file_outlined,
                        'Export to Audio',
                        () => _openVerifiedCloudProject(
                          cloud,
                          initialAction: AudioEditorInitialAction.exportMp3,
                        ),
                      ),
                    ],
                    if (group != null &&
                        !_cloudDeletionBusy.contains(
                          '$_signedInUserId/${group.groupId}/group',
                        ) &&
                        !_cloudDeletionBusy.contains(
                          '$_signedInUserId/${group.groupId}/${cloud.projectId}',
                        ))
                      (
                        Icons.delete_outline_rounded,
                        singleOwnerGroup ? 'Delete Project' : 'Delete this mix',
                        () => _deleteSharedCloud(group, member: singleOwnerGroup ? null : cloud),
                      ),
                  ],
                ),
            ],
          ),
        ),
      ),
    ));
  }

  List<_ProjectListEntry> _visibleEntries() {
    return _visibleEntriesForTab(_activeSourceTab);
  }

  bool _matchesProjectLocation(String? workspaceId) =>
      _projectLocationFilter == CloudProjectLocation.allWorkspaceId ||
      !_availableCloudDestinations(context.read<EntitlementService>()).any(
        (location) => location.workspaceId == _projectLocationFilter) ||
      (workspaceId ?? '').trim() == _projectLocationFilter;

  List<_ProjectListEntry> _visibleEntriesForTab(_ProjectLibraryTab tab) {
    switch (tab) {
      case _ProjectLibraryTab.yourProjects:
        if (!_finalNavigationEnabled)
          return _visibleProjectGroups().map(_ProjectListEntry.family).toList();
        final entries = <_ProjectListEntry>[
          for (final group in _visibleProjectGroups())
            if (group.members.any(
              (project) => _cloudProjectForLocal(project) == null && _matchesProjectLocation(project.cloudWorkspaceId),
            ))
              _ProjectListEntry.family(
                ProjectFamilyGroup(
                  members: group.members
                      .where(
                        (project) => _cloudProjectForLocal(project) == null && _matchesProjectLocation(project.cloudWorkspaceId),
                      )
                      .toList(),
                ),
              ),
          for (final cloud in _cloudProjects)
            if (cloud.isBundleStorage &&
                (cloud.ownerUserId == _signedInUserId || cloud.workspaceId.trim().isNotEmpty) &&
                _matchesProjectLocation(cloud.workspaceId) &&
                (_searchController.text.trim().isEmpty ||
                    _matchesCloudFamilySearch(
                      cloud,
                      _ownedGroups[cloud.groupId],
                      _searchController.text.trim().toLowerCase(),
                    )))
              _ProjectListEntry.cloud(cloud),
        ];
        String name(_ProjectListEntry entry) =>
            entry.cloudProject?.displayName ??
            entry.family!.displayProject.name;
        DateTime time(_ProjectListEntry entry) {
          final cloud = entry.cloudProject;
          return (cloud == null ? null : _localProjectForCloud(cloud)?.lastOpenedAt) ??
              entry.family?.sortOpenedAt ?? cloud?.updatedAt ?? DateTime(1970);
        }
        String identity(_ProjectListEntry entry) =>
            entry.cloudProject?.projectId ?? entry.family!.displayProject.projectId;
        for (final entry in entries) {
          _projectRowOrder.putIfAbsent(identity(entry), () => _projectRowOrder.length);
        }
        final times = {
          if (_sortMode == _ProjectSortMode.recent)
            for (final entry in entries) entry: time(entry),
        };
        entries.sort((a, b) {
          final order = _sortMode == _ProjectSortMode.alphabetical
              ? name(a).toLowerCase().compareTo(name(b).toLowerCase())
              : times[b]!.compareTo(times[a]!);
          return order != 0 ? order :
              _projectRowOrder[identity(a)]!.compareTo(_projectRowOrder[identity(b)]!);
        });
        return entries;
      case _ProjectLibraryTab.cloudProjects:
        if (!_cloudProjectsFeatureEnabled) return const <_ProjectListEntry>[];
        return _visibleCloudProjects().map(_ProjectListEntry.cloud).toList();
      case _ProjectLibraryTab.demoProjects:
        return _visibleBundledDemoProjects()
            .map(_ProjectListEntry.bundledDemo)
            .toList();
      case _ProjectLibraryTab.sharedWithMe:
      case _ProjectLibraryTab.recent:
        return const <_ProjectListEntry>[];
      case _ProjectLibraryTab.browse:
        return _visibleEntriesForTab(_browseSource);
    }
  }

  void _toggleSelection(ProjectMeta meta) {
    final key = _projectSelectionKey(meta);
    setState(() {
      if (_selectedProjectPaths.contains(key)) {
        _selectedProjectPaths.remove(key);
      } else {
        _selectedProjectPaths.add(key);
      }
    });
  }

  void _clearSelection() {
    if (!_selectionModePinned && _selectedEntryCount == 0) return;
    setState(() {
      _selectionModePinned = false;
      _selectedProjectPaths.clear();
      _selectedBundledDemoAssetPaths.clear();
      _selectedCloudProjectIds.clear();
    });
  }

  void _toggleSelectionMode() {
    if (_libraryTab == _ProjectLibraryTab.sharedWithMe || _libraryTab == _ProjectLibraryTab.recent) return;
    if (_selectionMode) {
      _clearSelection();
      return;
    }
    setState(() => _selectionModePinned = true);
  }

  String _libraryTabTitle(_ProjectLibraryTab tab, {bool compact = false}) => L10n.translate(context, switch (tab) {
    _ProjectLibraryTab.yourProjects => 'On Device',
    _ProjectLibraryTab.cloudProjects => 'Cloud',
    _ProjectLibraryTab.demoProjects => 'Demo Projects',
    _ProjectLibraryTab.sharedWithMe => compact ? 'Shared' : 'Shared with Me',
    _ProjectLibraryTab.recent => 'Recent',
    _ProjectLibraryTab.browse => 'Browse',
  });

  String? get _creationWorkspaceId =>
      _finalNavigationEnabled &&
          _libraryTab == _ProjectLibraryTab.browse &&
          _projectLocationFilter != CloudProjectLocation.allWorkspaceId
      ? _projectLocationFilter
      : null;

  bool canCreateInLocation(CloudProjectLocation location) =>
      mounted && _availableCloudDestinations(context.read<EntitlementService>()).any(
        (item) => item.workspaceId == location.workspaceId && item.canWrite);

  Future<CloudProjectLocation?> chooseCreationLocation() async {
    final entitlement = context.read<EntitlementService>();
    if (!_cloudProjectsFeatureEnabled ||
        !entitlement.canUseCapability(SubscriptionCapability.cloudProjects)) {
      return const CloudProjectLocation.personal();
    }
    final auth = context.read<AuthService>();
    final generation = auth.sessionGeneration;
    final location = await chooseNewProjectLocation(
      context,
      entitlement,
      preferredWorkspaceId: _creationWorkspaceId,
      locations: _availableCloudDestinations(entitlement),
    );
    if (!mounted || auth.sessionGeneration != generation || location == null) {
      return null;
    }
    if (!canCreateInLocation(location)) {
      _showLibrarySnackBar(context, 'This location is no longer available.');
      return null;
    }
    return location;
  }

  void _setLibraryTab(_ProjectLibraryTab tab, {bool animatePage = true}) {
    final tabs = _visibleLibraryTabs;
    if (!tabs.contains(tab)) tab = tabs.first;
    if (_libraryTab == tab) return;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _libraryTab = tab;
      _selectionModePinned = false;
      _selectedProjectPaths.clear();
      _selectedBundledDemoAssetPaths.clear();
      _selectedCloudProjectIds.clear();
    });
    if (animatePage && _libraryPageController.hasClients) {
      _libraryPageTarget = tabs.indexOf(tab);
      if (MediaQuery.disableAnimationsOf(context)) {
        _libraryPageController.jumpToPage(tabs.indexOf(tab));
      } else {
        unawaited(
          _libraryPageController.animateToPage(
            tabs.indexOf(tab),
            duration: const Duration(milliseconds: 190),
            curve: Curves.easeOutCubic,
          ),
        );
      }
    }
    if (tab == _ProjectLibraryTab.recent) unawaited(_refreshRecent());
    _scheduleCloudGroupSearch();
    if (tab == _ProjectLibraryTab.cloudProjects || tab == _ProjectLibraryTab.browse) {
      unawaited(_refreshCloudProjectsForUi());
    }
    if (tab == _ProjectLibraryTab.sharedWithMe) {
      unawaited(_refreshSharedProjects());
    }
  }

  void _handleLibraryPageChanged(int index) {
    if (_libraryPageTarget != null) {
      if (_libraryPageTarget == index) _libraryPageTarget = null;
      return;
    }
    final tabs = _visibleLibraryTabs;
    if (index < 0 || index >= tabs.length) return;
    _setLibraryTab(tabs[index], animatePage: false);
  }

  Future<void> _refreshCloudProjectsForUi() async {
    if (!mounted || !widget.isActive || widget.demoOnly) return;
    if (!_cloudProjectsFeatureEnabled) {
      setState(() {
        _clearCloudProjectState();
      });
      return;
    }
    if (_cloudError == null && (_cloudRefreshCooldown?.isActive ?? false)) {
      if (_sharingEntryEnabled && !_ownedGroupsLoaded && _ownedGroupOperation == null) {
        await _refreshOwnedGroups();
      }
      unawaited(_resumePendingLibrarySync());
      return;
    }
    final hasCloudSnapshot = _cloudSnapshotLoaded;
    setState(() {
      _cloudError = null;
      if (!hasCloudSnapshot) {
        _cloudLoading = true;
      }
    });
    await _refreshCloudProjectsSilently(showLoading: !hasCloudSnapshot);
    if (_sharingEntryEnabled) await _refreshOwnedGroups();
    if (!mounted) return;
    setState(() {});
    unawaited(_resumePendingLibrarySync());
  }

  void _selectAllVisible() {
    if (_libraryTab == _ProjectLibraryTab.sharedWithMe || _libraryTab == _ProjectLibraryTab.recent) return;
    final visibleEntries = _visibleEntries();
    setState(() {
      _selectedProjectPaths.clear();
      _selectedBundledDemoAssetPaths.clear();
      _selectedCloudProjectIds.clear();
      for (final entry in visibleEntries) {
        if (entry.isBundledDemo) {
          final demo = entry.bundledDemo!;
          _selectedBundledDemoAssetPaths.add(demo.assetPath);
        } else if (entry.isCloudProject) {
          final cloud = entry.cloudProject!;
          if (_canSelectCloudProject(cloud)) {
            _selectedCloudProjectIds.add(cloud.projectId);
          }
        } else {
          for (final project
              in entry.family?.members ?? const <ProjectMeta>[]) {
            _selectedProjectPaths.add(_projectSelectionKey(project));
          }
        }
      }
    });
  }

  void _toggleBundledDemoSelection(BundledDemoProjectAsset demo) {
    final key = demo.assetPath;
    setState(() {
      if (_selectedBundledDemoAssetPaths.contains(key)) {
        _selectedBundledDemoAssetPaths.remove(key);
      } else {
        _selectedBundledDemoAssetPaths.add(key);
      }
    });
  }

  Rect? _anchorRectFor(GlobalKey key) {
    final context = key.currentContext;
    if (context == null) return null;
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.hasSize) return null;
    final overlay = Navigator.of(this.context).overlay?.context
        .findRenderObject();
    if (overlay is! RenderBox) return null;
    final origin = box.localToGlobal(Offset.zero, ancestor: overlay);
    return origin & box.size;
  }

  Rect? _shareSheetOriginForCurrentContext() {
    final overlayContext = Navigator.of(context).overlay?.context;
    final overlayBox = overlayContext?.findRenderObject();
    if (overlayBox is RenderBox && overlayBox.hasSize) {
      final center = overlayBox.size.center(Offset.zero);
      return Rect.fromCenter(center: center, width: 1, height: 1);
    }

    final rootBox = context.findRenderObject();
    if (rootBox is RenderBox && rootBox.hasSize) {
      final center = rootBox.size.center(Offset.zero);
      return Rect.fromCenter(center: center, width: 1, height: 1);
    }

    return null;
  }

  Future<T?> _showAnchoredShellMenu<T>({
    required GlobalKey anchorKey,
    required Widget child,
    required double width,
    required double estimatedHeight,
    bool alignToAnchorLeft = false,
    double horizontalOffset = 0,
    double verticalGap = 10,
    Alignment transitionAlignment = Alignment.topRight,
  }) {
    final anchor = _anchorRectFor(anchorKey);
    if (anchor == null) {
      return Future<T?>.value(null);
    }
    final media = MediaQuery.of(context);
    final screen = media.size;
    final horizontalInset = math.min(12.0, screen.width / 2);
    final menuWidth = math.min(width, screen.width - horizontalInset * 2);
    final viewportBottom =
        screen.height -
        math.max(media.padding.bottom, media.viewInsets.bottom) -
        24;
    final topInset = math.min(
      math.max(24.0, media.padding.top + 12),
      math.max(0.0, viewportBottom - 1),
    );
    final menuHeight = math.min(
      estimatedHeight,
      math.max(1.0, viewportBottom - topInset),
    );
    final preferredLeft = alignToAnchorLeft
        ? anchor.left + horizontalOffset
        : anchor.right - menuWidth + horizontalOffset;
    final left = preferredLeft.clamp(
      horizontalInset,
      screen.width - menuWidth - horizontalInset,
    );
    double top = anchor.bottom + verticalGap;
    final maxTop = math.max(topInset, viewportBottom - menuHeight);
    if (top > maxTop) {
      top = (anchor.top - menuHeight - 10).clamp(topInset, maxTop);
    }
    top = top.clamp(topInset, maxTop);
    final reduceMotion = media.disableAnimations;

    return showGeneralDialog<T>(
      context: context,
      barrierLabel: 'menu',
      barrierDismissible: true,
      barrierColor: Colors.transparent,
      transitionDuration: reduceMotion
          ? Duration.zero
          : GlassDefaults.materializeDuration,
      pageBuilder: (_, __, ___) {
        return Stack(
          children: [
            Positioned(
              left: left,
              top: top,
              width: menuWidth,
              child: ConstrainedBox(
                constraints: BoxConstraints(maxHeight: menuHeight),
                child: SingleChildScrollView(
                  primary: false,
                  physics: const ClampingScrollPhysics(),
                  child: child,
                ),
              ),
            ),
          ],
        );
      },
      transitionBuilder: (_, animation, __, child) {
        if (reduceMotion) return child;
        return GlassMaterializeTransition(
          animation: animation,
          alignment: transitionAlignment,
          child: child,
        );
      },
    );
  }

  Future<bool> _showDeleteProjectsDialog({
    required String message,
    Key? dialogKey,
    Key? cancelKey,
    Key? confirmKey,
  }) async {
    final result = await showMixroomFeedbackDialog<bool>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.58),
      builder: (dialogContext) {
        return Dialog(
          key: dialogKey,
          backgroundColor: Colors.transparent,
          surfaceTintColor: Colors.transparent,
          shadowColor: Colors.transparent,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(24),
          ),
          clipBehavior: Clip.antiAlias,
          elevation: 0,
          insetPadding: const EdgeInsets.symmetric(horizontal: 16),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 430),
            child: SingleChildScrollView(
              child: MixroomFeedbackSurface(
                radius: 24,
                color: kMixroomFeedbackTint,
                padding: const EdgeInsets.fromLTRB(20, 18, 20, 18),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Container(
                          width: 42,
                          height: 42,
                          decoration: BoxDecoration(
                            color: const Color.fromRGBO(255, 119, 119, 0.16),
                            borderRadius: BorderRadius.circular(16),
                          ),
                          alignment: Alignment.center,
                          child: const Icon(
                            Icons.delete_outline_rounded,
                            color: Color(0xFFFF8D8D),
                            size: 20,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                L10n.translate(
                                  dialogContext,
                                  'Delete project?',
                                ),
                                style: const TextStyle(
                                  fontFamily: 'Pretendard',
                                  color: Color(0xFFF4F4F4),
                                  fontSize: 18,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              const SizedBox(height: 3),
                              Text(
                                L10n.translate(
                                  dialogContext,
                                  'This action cannot be undone.',
                                ),
                                style: TextStyle(
                                  fontFamily: 'Pretendard',
                                  color: Colors.white.withValues(alpha: 0.68),
                                  fontSize: 12,
                                  fontWeight: FontWeight.w400,
                                  height: 1.35,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    Text(
                      L10n.cloudProjectMessage(context, message),
                      style: TextStyle(
                        fontFamily: 'Pretendard',
                        color: Colors.white.withValues(alpha: 0.84),
                        fontSize: 14,
                        fontWeight: FontWeight.w400,
                        height: 1.4,
                      ),
                    ),
                    const SizedBox(height: 16),
                    Row(
                      children: [
                        Expanded(
                          child: _ProjectDialogAction(
                            key: cancelKey,
                            onPressed: () =>
                                Navigator.of(dialogContext).pop(false),
                            color: const Color.fromRGBO(244, 244, 244, 0.12),
                            child: Text(
                              L10n.translate(dialogContext, 'Cancel'),
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: _ProjectDialogAction(
                            key: confirmKey,
                            onPressed: () =>
                                Navigator.of(dialogContext).pop(true),
                            color: const Color.fromRGBO(196, 74, 74, 0.60),
                            child: Text(
                              L10n.translate(dialogContext, 'Delete'),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
    return result == true;
  }

  Future<_FamilyDeleteScope?> _showDeleteMixOrSongDialog({
    required String songName,
    required int frozenMixCount,
  }) async {
    final several = frozenMixCount > 1;
    final question = several
        ? L10n.translate(
            context,
            'Delete only this mix, or the original and {count} Frozen mixes?',
          ).replaceAll('{count}', '$frozenMixCount')
        : L10n.translate(
            context,
            'Delete only this mix, or the original and Frozen mix?',
          );
    final wholeSongLabel = several
        ? L10n.translate(
            context,
            'Whole song ({count} projects)',
          ).replaceAll('{count}', '${frozenMixCount + 1}')
        : L10n.translate(context, 'Whole song');
    return showMixroomFeedbackDialog<_FamilyDeleteScope>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.58),
      builder: (dialogContext) {
        return Dialog(
          key: _deleteDialogKey,
          backgroundColor: Colors.transparent,
          surfaceTintColor: Colors.transparent,
          shadowColor: Colors.transparent,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(24),
          ),
          clipBehavior: Clip.antiAlias,
          elevation: 0,
          insetPadding: const EdgeInsets.symmetric(horizontal: 16),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 430),
            child: SingleChildScrollView(
              child: MixroomFeedbackSurface(
                radius: 24,
                color: kMixroomFeedbackTint,
                padding: const EdgeInsets.fromLTRB(20, 18, 20, 18),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Container(
                          width: 42,
                          height: 42,
                          decoration: BoxDecoration(
                            color: const Color.fromRGBO(255, 119, 119, 0.16),
                            borderRadius: BorderRadius.circular(16),
                          ),
                          alignment: Alignment.center,
                          child: const Icon(
                            Icons.delete_outline_rounded,
                            color: Color(0xFFFF8D8D),
                            size: 20,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                L10n.translate(dialogContext, 'Delete song?'),
                                style: const TextStyle(
                                  fontFamily: 'Pretendard',
                                  color: Color(0xFFF4F4F4),
                                  fontSize: 18,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              const SizedBox(height: 3),
                              Text(
                                L10n.translate(
                                  dialogContext,
                                  'This action cannot be undone.',
                                ),
                                style: TextStyle(
                                  fontFamily: 'Pretendard',
                                  color: Colors.white.withValues(alpha: 0.68),
                                  fontSize: 12,
                                  fontWeight: FontWeight.w400,
                                  height: 1.35,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    Text(
                      '“$songName”. $question',
                      style: TextStyle(
                        fontFamily: 'Pretendard',
                        color: Colors.white.withValues(alpha: 0.84),
                        fontSize: 14,
                        fontWeight: FontWeight.w400,
                        height: 1.4,
                      ),
                    ),
                    const SizedBox(height: 16),
                    SizedBox(
                      width: double.infinity,
                      child: _ProjectDialogAction(
                        key: _deleteCancelKey,
                        onPressed: () => Navigator.of(dialogContext).pop(),
                        color: const Color.fromRGBO(244, 244, 244, 0.12),
                        child: Text(L10n.translate(dialogContext, 'Cancel')),
                      ),
                    ),
                    const SizedBox(height: 10),
                    SizedBox(
                      width: double.infinity,
                      child: _ProjectDialogAction(
                        key: _deleteThisMixKey,
                        onPressed: () =>
                            Navigator.of(dialogContext)
                                .pop(_FamilyDeleteScope.mix),
                        color: const Color.fromRGBO(196, 74, 74, 0.40),
                        child: Text(L10n.translate(dialogContext, 'This mix')),
                      ),
                    ),
                    const SizedBox(height: 10),
                    SizedBox(
                      width: double.infinity,
                      child: _ProjectDialogAction(
                        key: _deleteWholeSongKey,
                        onPressed: () =>
                            Navigator.of(dialogContext)
                                .pop(_FamilyDeleteScope.song),
                        color: const Color.fromRGBO(196, 74, 74, 0.60),
                        child: Text(wholeSongLabel),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Future<_LocalCloudConflictChoice?> _showLocalCloudConflictDialog() {
    return showMixroomFeedbackDialog<_LocalCloudConflictChoice>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.58),
      builder: (dialogContext) {
        Widget option({
          required _LocalCloudConflictChoice choice,
          required IconData icon,
          required String title,
          required String subtitle,
        }) {
          return Material(
            color: Colors.transparent,
            child: InkWell(
              onTap: () => Navigator.of(dialogContext).pop(choice),
              borderRadius: BorderRadius.circular(18),
              splashColor: Colors.white.withValues(alpha: 0.12),
              highlightColor: Colors.white.withValues(alpha: 0.08),
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 13,
                ),
                decoration: BoxDecoration(
                  color: const Color.fromRGBO(244, 244, 244, 0.08),
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(
                    color: Colors.white.withValues(alpha: 0.10),
                  ),
                ),
                child: Row(
                  children: [
                    Container(
                      width: 38,
                      height: 38,
                      decoration: BoxDecoration(
                        color: const Color.fromRGBO(112, 139, 166, 0.28),
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Icon(
                        icon,
                        color: const Color(0xFFF4F4F4),
                        size: 19,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            L10n.translate(dialogContext, title),
                            style: const TextStyle(
                              fontFamily: 'Pretendard',
                              color: Color(0xFFF4F4F4),
                              fontSize: 14.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            L10n.translate(dialogContext, subtitle),
                            style: TextStyle(
                              fontFamily: 'Pretendard',
                              color: Colors.white.withValues(alpha: 0.66),
                              fontSize: 12,
                              height: 1.35,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        }

        return Dialog(
          backgroundColor: Colors.transparent,
          surfaceTintColor: Colors.transparent,
          shadowColor: Colors.transparent,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(24),
          ),
          clipBehavior: Clip.antiAlias,
          elevation: 0,
          insetPadding: const EdgeInsets.symmetric(horizontal: 16),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 430),
            child: SingleChildScrollView(
              child: MixroomFeedbackSurface(
                radius: 24,
                color: kMixroomFeedbackTint,
                padding: const EdgeInsets.fromLTRB(20, 18, 20, 18),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      L10n.translate(dialogContext, 'Project versions differ'),
                      style: const TextStyle(
                        fontFamily: 'Pretendard',
                        color: Color(0xFFF4F4F4),
                        fontSize: 18,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 7),
                    Text(
                      L10n.translate(
                        dialogContext,
                        'This project changed on this device and in the cloud.',
                      ),
                      style: TextStyle(
                        fontFamily: 'Pretendard',
                        color: Colors.white.withValues(alpha: 0.70),
                        fontSize: 13,
                        height: 1.35,
                      ),
                    ),
                    const SizedBox(height: 16),
                    option(
                      choice: _LocalCloudConflictChoice.keepDevice,
                      icon: Icons.phone_iphone_rounded,
                      title: 'Keep this device',
                      subtitle: 'Open the copy on this device.',
                    ),
                    const SizedBox(height: 10),
                    option(
                      choice: _LocalCloudConflictChoice.takeCloud,
                      icon: Icons.cloud_download_rounded,
                      title: 'Take the cloud version',
                      subtitle: 'Replace this copy with the cloud version.',
                    ),
                    const SizedBox(height: 10),
                    option(
                      choice: _LocalCloudConflictChoice.keepBoth,
                      icon: Icons.copy_all_rounded,
                      title: 'Keep both',
                      subtitle: 'Save this copy as a second project, then open the cloud version.',
                    ),
                    const SizedBox(height: 14),
                    Align(
                      alignment: Alignment.centerRight,
                      child: SizedBox(
                        width: 160,
                        child: MixroomFeedbackAction(
                          onPressed: () => Navigator.of(dialogContext).pop(),
                          color: kMixroomFeedbackNeutralTint,
                          child: Text(L10n.translate(dialogContext, 'Cancel')),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  bool _isCloudRevisionConflict(Object error) {
    if (error is CloudSharingException && error.code == 'REVISION_CONFLICT') return true;
    if (error is CloudProjectApiException) {
      final detail = '${error.message} ${error.body}'.toLowerCase();
      return detail.contains('revision conflict') ||
          (error.statusCode == 409 && detail.contains('revision'));
    }
    return error.toString().toLowerCase().contains('revision conflict');
  }

  Future<BundleAudioMode?> _chooseProjectBundleAudioMode() {
    return showMixroomFeedbackDialog<BundleAudioMode>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.58),
      builder: (dialogContext) {
        Widget option({
          required BundleAudioMode mode,
          required IconData icon,
          required String title,
          required String subtitle,
        }) {
          return Material(
            color: Colors.transparent,
            child: InkWell(
              onTap: () => Navigator.of(dialogContext).pop(mode),
              borderRadius: BorderRadius.circular(18),
              splashColor: Colors.white.withValues(alpha: 0.12),
              highlightColor: Colors.white.withValues(alpha: 0.08),
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 13,
                ),
                decoration: BoxDecoration(
                  color: const Color.fromRGBO(244, 244, 244, 0.08),
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(
                    color: Colors.white.withValues(alpha: 0.10),
                  ),
                ),
                child: Row(
                  children: [
                    Container(
                      width: 38,
                      height: 38,
                      decoration: BoxDecoration(
                        color: const Color.fromRGBO(112, 139, 166, 0.28),
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Icon(
                        icon,
                        color: const Color(0xFFF4F4F4),
                        size: 19,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            L10n.translate(dialogContext, title),
                            style: const TextStyle(
                              fontFamily: 'Pretendard',
                              color: Color(0xFFF4F4F4),
                              fontSize: 14.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            L10n.translate(dialogContext, subtitle),
                            style: TextStyle(
                              fontFamily: 'Pretendard',
                              color: Colors.white.withValues(alpha: 0.66),
                              fontSize: 12,
                              height: 1.35,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        }

        return Dialog(
          backgroundColor: Colors.transparent,
          surfaceTintColor: Colors.transparent,
          shadowColor: Colors.transparent,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(24),
          ),
          clipBehavior: Clip.antiAlias,
          elevation: 0,
          insetPadding: const EdgeInsets.symmetric(horizontal: 16),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 430),
            child: SingleChildScrollView(
              child: MixroomFeedbackSurface(
                radius: 24,
                color: kMixroomFeedbackTint,
                padding: const EdgeInsets.fromLTRB(20, 18, 20, 18),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      L10n.translate(dialogContext, 'Project bundle format'),
                      style: const TextStyle(
                        fontFamily: 'Pretendard',
                        color: Color(0xFFF4F4F4),
                        fontSize: 18,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 7),
                    Text(
                      L10n.translate(
                        dialogContext,
                        'Choose how audio should be packed into the .mixroom file.',
                      ),
                      style: TextStyle(
                        fontFamily: 'Pretendard',
                        color: Colors.white.withValues(alpha: 0.70),
                        fontSize: 13,
                        height: 1.35,
                      ),
                    ),
                    const SizedBox(height: 16),
                    option(
                      mode: BundleAudioMode.flacLossless,
                      icon: Icons.compress_rounded,
                      title: 'Lossless FLAC',
                      subtitle: 'Smaller file, keeps audio lossless, best for sharing.',
                    ),
                    const SizedBox(height: 10),
                    option(
                      mode: BundleAudioMode.preserveAsIs,
                      icon: Icons.folder_copy_outlined,
                      title: 'Original files',
                      subtitle:
                          'Keeps the current audio formats exactly as stored.',
                    ),
                    const SizedBox(height: 14),
                    Align(
                      alignment: Alignment.centerRight,
                      child: SizedBox(
                        width: 160,
                        child: MixroomFeedbackAction(
                          onPressed: () => Navigator.of(dialogContext).pop(),
                          color: kMixroomFeedbackNeutralTint,
                          child: Text(L10n.translate(dialogContext, 'Cancel')),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Future<void> _deleteSelectedProjects() async {
    final selectedProjects = _projects
        .where((project) => _selectedProjectPaths.contains(project.dir.path))
        .toList();
    final selectedDemos = _bundledDemoProjects
        .where(
          (demo) => _selectedBundledDemoAssetPaths.contains(demo.assetPath),
        )
        .toList();
    final selectedCount = selectedProjects.length + selectedDemos.length;
    if (selectedCount == 0) return;
    final auth = context.read<AuthService>();
    final generation = auth.sessionGeneration;
    final account = _signedInUserId;
    final ok = await _showDeleteProjectsDialog(
      message:
          '$selectedCount ${L10n.translate(context, 'Projects')} ${L10n.translate(context, 'will be permanently deleted.')}',
    );
    if (!ok ||
        auth.sessionGeneration != generation ||
        _signedInUserId != account) {
      return;
    }
    for (final project in selectedProjects) {
      if (auth.sessionGeneration != generation || _signedInUserId != account) {
        break;
      }
      if (SharedCloudCachePaths.isManaged(project.dir) &&
          !SharedCloudCachePaths.belongsToAccount(project.dir, account)) {
        continue;
      }
      if (SharedCloudCachePaths.isManaged(project.dir)) {
        await _removeManagedDevice(project, account, generation);
      } else if(!await _blockCreationBindingChange([project])) { await ProjectManager.deleteProject(project.dir); }
    }
    if (selectedDemos.isNotEmpty) {
      await ProjectManager.dismissBundledDemoAssets(
        selectedDemos.map((demo) => demo.assetPath),
      );
    }
    _clearSelection();
    await _refresh();
  }

  Future<void> _deleteSelectedEntries() async {
    if (_finalNavigationEnabled) {
      final selectedLocals = _projects.where((p) => _selectedProjectPaths.contains(p.dir.path)).toList();
      final locals = <ProjectMeta>[];
      final clouds = [..._selectedCloudProjectsForDeletion()];
      for (final project in selectedLocals) {
        if (!_hasCloudReference(project)) {
          locals.add(project);
          continue;
        }
        final cloud = _cloudProjectForLocal(project);
        if (cloud == null || !_canSelectCloudProject(cloud)) {
          _showLibrarySnackBar(context, 'Connect to the cloud before deleting this project.', tone: AppPopupTone.warning);
          return;
        }
        if (!clouds.any((item) => item.projectId == cloud.projectId)) clouds.add(cloud);
      }
      final auth = context.read<AuthService>();
      final generation = auth.sessionGeneration;
      if (locals.isEmpty && clouds.isEmpty) return;
      if (await _blockCreationBindingChange(selectedLocals) || !mounted) return;
      final confirmed = await _showDeleteProjectsDialog(message:
          L10n.translateWithParams(context, 'Delete {count} projects from your library and cloud across devices?', {'count': '${locals.length + clouds.length}'}));
      if (!confirmed || !mounted || auth.sessionGeneration != generation) return;
      if (clouds.isNotEmpty) await _performCloudProjectDeletes(clouds);
      for (final project in locals) {
        if (auth.sessionGeneration != generation) return;
        if (await _blockCreationBindingChange([project])) continue;
        final removed = await ProjectFileOperations.exclusive(project.dir, () async {
          final current = await ProjectManager.readProjectJson(project.dir);
          if ((current['cloudProjectId'] ?? current['cloud_project_id'] ?? '').toString().isNotEmpty ||
              auth.sessionGeneration != generation) return false;
          await ProjectManager.deleteProject(project.dir);
          return true;
        });
        if (!removed) {
          if (mounted) {
            _showLibrarySnackBar(context, 'Cloud project access changed. Review your selection and try again.', tone: AppPopupTone.warning);
          }
          return;
        }
      }
      if (!mounted) return;
      _clearSelection();
      await _refresh(includeCloud: true);
      return;
    }
    if (_activeSourceTab == _ProjectLibraryTab.cloudProjects) {
      return _deleteSelectedCloudProjects();
    }
    return _deleteSelectedProjects();
  }

  bool _allVisibleProjectsSelected() {
    final visibleEntries = _visibleEntries()
        .where(
          (entry) =>
              !entry.isCloudProject ||
              _canSelectCloudProject(entry.cloudProject!),
        )
        .toList(growable: false);
    return visibleEntries.isNotEmpty &&
        visibleEntries.every((entry) {
          if (entry.isBundledDemo) {
            return _selectedBundledDemoAssetPaths.contains(
              entry.bundledDemo!.assetPath,
            );
          }
          if (entry.isCloudProject) {
            return _selectedCloudProjectIds.contains(
              entry.cloudProject!.projectId,
            );
          }
          final members = entry.family?.members ?? const <ProjectMeta>[];
          if (members.isEmpty) return true;
          return members.every(
            (project) => _selectedProjectPaths.contains(project.dir.path),
          );
        });
  }

  Future<void> _recoverOrphanedDeviceDraft() async {
    final auth = context.read<AuthService>();
    final operation = CloudDownloadOperation(auth);
    _verifiedCloudOperations.add(operation);
    void check() {
      operation.check();
      if (!mounted) throw const CloudDownloadException('CANCELLED', 'Recovery was cancelled.');
    }
    try {
      final snapshots = await SharedCloudDraftRecovery.orphaned(
        await ProjectManager.libraryDirectory(), operation.accountId, requireCurrent: check);
      check();
      if (!mounted) return;
      final selected = await showDialog<SharedCloudDraftSnapshot>(context: context,
        builder: (dialogContext) => CloudProjectNoticeDialog(
          title:  Text(L10n.translate(context, "Recover device drafts")),
          content: SizedBox(width: 420, child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(dialogContext).height * .5),
            child: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                if (snapshots.isEmpty)  Text(L10n.translate(context, "No preserved device drafts are available.")),
                for (final snapshot in snapshots) Padding(padding: const EdgeInsets.only(bottom: 8),
                  child: AccountGlassAction(onPressed: () => Navigator.pop(dialogContext, snapshot),
                    child: Text('${snapshot.name}\n${DateFormat('yyyy.MM.dd HH:mm').format(snapshot.createdAt.toLocal())}',
                      textAlign: TextAlign.center))),
              ])))),
          actions: [AccountGlassAction(onPressed: () => Navigator.pop(dialogContext), child:  Text(L10n.translate(context, "Cancel")))],
        ));
      check();
      if (selected == null) return;
      final copy = await SharedCloudDraftRecovery.recoverCopy(selected.directory,
        accountId: operation.accountId, maxProjects: _localProjectLimit(), requireCurrent: check, commentsOperation: operation);
      check();
      await _pushEditor(copy, cloudOperation: operation);
      if (mounted) await _refresh(includeCloud: false);
    } catch (error) {
      if (mounted && auth.sessionGeneration == operation.generation) {
        _showLibrarySnackBar(context, error is StateError ? error.message.toString() :
          'The device draft could not be recovered. Its files are kept.', tone: AppPopupTone.warning);
      }
    } finally { _verifiedCloudOperations.remove(operation); operation.dispose(); }
  }

  Future<void> _recoverDeviceDraft(ProjectMeta project) async {
    final auth=context.read<AuthService>();
    final operation=CloudDownloadOperation(auth);
    void check() { operation.check(); if(!mounted) throw const CloudDownloadException('CANCELLED','Recovery was cancelled.'); }
    try {
      check();
      final store=SharedCloudCacheStore(await ProjectManager.libraryDirectory());
      final record=await store.readFor(project.dir,operation.accountId);
      final snapshot=await SharedCloudDraftRecovery.latest(record);
      check();
      if (!mounted) return;
      if(snapshot==null) { _showLibrarySnackBar(context,'No private device draft is available.');return; }
      final hasSlot = await ProjectManager.canCreateNew(maxProjects: _localProjectLimit());
      check();
      if (!mounted) return;
      final confirmed=await showAppConfirmDialog(context:context,title:'Recover device draft',
        message: hasSlot
          ? 'Open the most recent preserved device draft as an independent copy? The shared cache and recovery files are kept.'
          : 'Your device project limit is full. Replace this device cache with the recovered independent draft using the same slot? Cloud access is unchanged, and recovery files are kept.',
        confirmLabel: hasSlot ? 'Save a copy' : 'Recover instead of cache');
      check();if(!confirmed)return;
      Directory copy;
      if (hasSlot) {
        copy=await SharedCloudDraftRecovery.recoverCopy(snapshot,accountId:operation.accountId,
          maxProjects:_localProjectLimit(),requireCurrent:check,commentsOperation:operation);
      } else {
        final result=await SharedCloudDraftRecovery.recoverReplacingCache(snapshot,record:record,
          store:store,maxProjects:_localProjectLimit(),requireCurrent:check,commentsOperation:operation);
        copy=result.directory;
        if (result.cleanupPending && mounted) {
          _showLibrarySnackBar(context,'The draft was recovered. Device cache cleanup will retry on reopening.',tone:AppPopupTone.warning);
        }
      }
      check();await _pushEditor(copy,cloudOperation:operation);
      if(mounted) await _refresh();
    } catch(error) {
      if(mounted && auth.sessionGeneration==operation.generation) {
        _showLibrarySnackBar(context,'The device draft could not be recovered. Its files are kept.',tone:AppPopupTone.warning);
      }
    } finally { operation.dispose(); }
  }

  List<(IconData, String, Future<void> Function())> _projectFileActions(ProjectMeta project) => [
    (Icons.content_copy_rounded, 'Duplicate', () => _duplicateProject(project)),
    (Icons.history_rounded, 'Version History', () => _showProjectVersionHistory(project)),
    (Icons.download_rounded, 'Save (.mixroom)', () => _saveProjectBundle(project)),
    (Icons.ios_share_rounded, 'Share (.mixroom)', () => _shareProject(project)),
    (Icons.audio_file_outlined, 'Export to Audio',
      () => _startProjectExport(project, AudioEditorInitialAction.exportMp3)),
  ];

  Widget _buildProjectItemMenu({
    required Key key,
    required ProjectMeta project,
    CloudProjectAccessItem? cloudProject,
  }) {
    if (SharedCloudCachePaths.isManaged(project.dir)) {
      return _buildProjectOptionsMenu(
        key: key,
        destructiveLabels: const {'Remove from Device'},
        actions: [
          (Icons.info_outline_rounded, 'Project Info', () => _showLocalProjectDetails(project)),
          if ((cloudProject ?? _cloudProjectForLocal(project)) case final shared?)
            if (_cloudProjectService.canManageProjectAccess(shared, _signedInUserId))
              (Icons.person_add_alt_1_rounded, 'Share project', () => _shareOwnerProject(shared)),
          (Icons.restore_rounded, 'Recover device draft', () => _recoverDeviceDraft(project)),
          (
            Icons.content_copy_rounded,
            'Save a copy',
            () => _duplicateProject(project),
          ),
          (
            Icons.audio_file_outlined,
            'Export to Audio',
            () => _startProjectExport(
              project,
              AudioEditorInitialAction.exportMp3,
            ),
          ),
          (
            Icons.download_rounded,
            'Save (.mixroom)',
            () => _saveProjectBundle(project),
          ),
        ],
      );
    }
    final cloud = cloudProject ?? _cloudProjectForLocal(project);
    return _buildProjectOptionsMenu(
      key: key,
      destructiveLabels: const {'Delete Project'},
      actions: [
        (Icons.info_outline_rounded, 'Project Info', () => cloudProject == null
            ? _showLocalProjectDetails(project) : _showCloudProjectDetails(cloudProject)),
        if (cloudProject != null)
          (Icons.folder_open_rounded, 'Open', () => _openCloudProject(cloudProject)),
        if (_canPrepareDeviceOriginal(project))
          (Icons.person_add_alt_1_rounded, 'Share project', () => _shareDeviceOriginal(project)),
        if (!_canPrepareDeviceOriginal(project) && _signedInUserId.isNotEmpty &&
            ((project.cloudAccountId ?? '').isNotEmpty && project.cloudAccountId != _signedInUserId ||
             (project.libraryAccountId ?? '').isNotEmpty && project.libraryAccountId != _signedInUserId) &&
            cloud == null)
          (Icons.person_add_alt_1_rounded, 'Share project', () => _offerAccountMismatchCopy(project)),
        if (_shareableCloudForLocal(project) case final cloud?)
          (
            Icons.person_add_alt_1_rounded,
            'Share project',
            () => _shareOwnerProject(cloud),
          ),
        if (cloud == null || _cloudProjectService.canRenameProject(cloud, _signedInUserId))
          (Icons.drive_file_rename_outline_rounded, 'Rename', () => _renameProject(project, cloud: cloud)),
        if (_cloudProjectsFeatureEnabled && _projectNeedsCloudReview(project))
          (Icons.compare_arrows_rounded, 'Choose a version', () => _reviewProjectCloudChanges(project))
        else if (_cloudProjectsFeatureEnabled && _librarySyncErrors[project.dir.path] == cloudSavePendingLabel)
          (Icons.refresh_rounded, 'Retry', () => _syncSavedProject(project)),
        ..._projectFileActions(project),
        if (cloud == null || _canDeleteCloudProject(cloud))
          (Icons.delete_outline_rounded, 'Delete Project', () => cloudProject == null
              ? _deleteProject(project) : _deleteCloudProject(cloudProject)),
      ],
    );
  }

  Widget _buildCloudProjectItemMenu({
    required Key key,
    required CloudProjectAccessItem project,
  }) {
    final local = _localProjectForCloud(project);
    if (local != null) return _buildProjectItemMenu(key: key, project: local, cloudProject: project);
    return _buildProjectOptionsMenu(
      key: key,
      destructiveLabels: const {'Delete Project'},
      actions: [
        if (_cloudProjectService.canRenameProject(project, _signedInUserId))
          (Icons.drive_file_rename_outline_rounded, 'Rename', () => _renameProject(null, cloud: project)),
        if (_sharingEntryEnabled &&
            (_cloudProjectService.canManageProjectAccess(project, _signedInUserId) || _canPrepareOwnerCloud(project)))
          (
            Icons.person_add_alt_1_rounded,
            'Share project',
            () => _shareOwnerProject(project),
          ),
        (
          Icons.info_outline_rounded,
          'Project Info',
          () => _showCloudProjectDetails(project),
        ),
        (
          Icons.cloud_download_rounded,
          'Download & Open',
          () => _openCloudProject(project),
        ),
        if (_canDeleteCloudProject(project))
          (
            Icons.delete_outline_rounded,
            'Delete Project',
            () => _deleteCloudProject(project),
          ),
      ],
    );
  }

  Widget _buildProjectOptionsMenu({
    required Key key,
    required List<(IconData, String, Future<void> Function())> actions,
    Map<String, Key> actionKeys = const {},
    Set<String> destructiveLabels = const {},
  }) {
    final desktop = MediaQuery.sizeOf(context).width >= 700;
    return MixroomGlassMenuHost(
      key: ValueKey<Key>(key),
      builder: (context, controller, reduceMotion) {
        ProjectContextMenuRegion.bind(context, controller);
        return GlassMenu(
          controller: controller,
          interactionScale: reduceMotion ? 1 : 1.02,
          stretch: reduceMotion ? 0 : 0.5,
          key: key,
          menuWidth: desktop ? 240 : 216,
          quality: GlassQuality.standard,
          menuBorderRadius: 24,
          menuAlignment: GlassMenuAlignment.topRight,
          autoAdjustToScreen: true,
          menuPadding: const EdgeInsets.all(12),
          settings: _kProjectToolsMenuGlassSettings,
          triggerBuilder: (context, toggleMenu) =>
              _ProjectMoreButton(onTap: toggleMenu),
          items: [
            for (final action in actions)
              GlassMenuItem(
                key: actionKeys[action.$2],
                isDestructive: destructiveLabels.contains(action.$2),
                title: L10n.translate(context, action.$2),
                icon: Icon(action.$1),
                height: desktop ? 44 : 36,
                iconSize: desktop ? 20 : 18,
                iconColor: destructiveLabels.contains(action.$2) ? const Color(0xFFFF9B9B) : const Color(0xFFF4F4F4),
                titleStyle: TextStyle(
                  fontFamily: 'Pretendard',
                  color: destructiveLabels.contains(action.$2) ? const Color(0xFFFF9B9B) : const Color(0xFFF4F4F4),
                  fontSize: desktop ? 14 : 12,
                  fontWeight: FontWeight.w400,
                ),
                onTap: () => unawaited(action.$3()),
              ),
          ],
        );
      },
    );
  }

  Future<void> _showCloudProjectDetails(CloudProjectAccessItem project, {CloudProjectGroupDescriptor? group}) async {
    final locationLabel = _cloudProjectLocationLabel(project);
    // Older group-list APIs omit the aggregate. A one-mix family's published
    // size is exactly its member bundle size; multiple mixes need the total.
    final publishedSize = group?.publishedBytes ??
        (group == null || group.publishedMemberCount == 1
            ? project.documentSizeBytes
            : null);
    final owner = _cloudProjectPersonLabel(
      project.ownerProfile,
    );
    final editorUserId = project.updatedByUserId.trim().isNotEmpty
        ? project.updatedByUserId
        : project.ownerUserId;
    final editor = _cloudProjectPersonLabel(
      !project.updatedByProfile.hasLabel && editorUserId == project.ownerUserId
          ? project.ownerProfile
          : project.updatedByProfile,
    );
    final createdAt = project.createdAt;
    final updatedAt = project.updatedAt;
    final createdValue = [
      owner,
      if (createdAt != null) _formatProjectDetailsTimestamp(createdAt),
    ].join(' • ');
    final editedValue = [
      editor,
      if (updatedAt != null) _formatProjectDetailsTimestamp(updatedAt),
    ].join(' • ');

    await _showProjectDetails(rows: [
      _CloudProjectDetailRow(
        icon: Icons.folder_open_rounded,
        label: L10n.translate(context, 'Project Name'),
        value: group?.name ?? project.displayName,
        maxValueLines: 8,
      ),
      _CloudProjectDetailRow(
        icon: Icons.person_outline_rounded,
        label: L10n.translate(context, 'Owner'),
        value: owner,
      ),
      _CloudProjectDetailRow(
        icon: Icons.storage_rounded,
        label: L10n.translate(context, 'Workspace'),
        value: locationLabel,
      ),
      _CloudProjectDetailRow(
        icon: project.canWrite
            ? Icons.edit_rounded
            : Icons.lock_rounded,
        label: L10n.translate(context, 'Status'),
        value: L10n.translate(
          context,
          project.isGrouped && project.ownerUserId == _signedInUserId
              ? 'Owner'
              : project.canWrite ? 'Editable' : 'Read-only',
        ),
      ),
      _CloudProjectDetailRow(
        icon: Icons.person_outline_rounded,
        label: L10n.translate(context, 'Created'),
        value: createdValue,
      ),
      _CloudProjectDetailRow(
        icon: Icons.edit_outlined,
        label: L10n.translate(context, 'Last edited'),
        value: editedValue,
      ),
      _CloudProjectDetailRow(
        icon: Icons.data_object_rounded,
        label: L10n.translate(context, 'Project size'),
        value: publishedSize == null ? L10n.translate(context, 'Unavailable')
            : _formatBytes(publishedSize),
      ),
      if (group != null) _CloudProjectDetailRow(
        icon: Icons.layers_outlined,
        label: L10n.translate(context, 'Mixes'),
        value: '${group.publishedMemberCount}',
      ),
      _CloudProjectDetailRow(
        icon: Icons.history_rounded,
        label: L10n.translate(
          context,
          'Number of Revisions',
        ),
        value: '${project.documentRevision}',
      ),
    ]);
  }

  Future<void> _showLocalProjectDetails(ProjectMeta project) async {
    final size = await projectStorageSize(project.dir);
    if (!mounted) return;
    final cloud = _cloudProjectForLocal(project);
    final cachedOwner = _recipientOwnerNames[project.dir.path]?.trim();
    final owner = cloud != null
        ? _cloudProjectPersonLabel(cloud.ownerProfile)
        : cachedOwner != null && cachedOwner.isNotEmpty
            ? cachedOwner
            : L10n.translate(context, SharedCloudCachePaths.isManaged(project.dir)
                ? 'Unknown member' : 'You');
    final document = await ProjectManager.readProjectJson(project.dir);
    if (!mounted) return;
    await _showProjectDetails(rows: [
      if (document['cloudSyncedAt'] is String)
        _CloudProjectDetailRow(icon: Icons.cloud_done_outlined,
          label: L10n.translate(context, 'Last saved to cloud'),
          value: DateTime.tryParse(document['cloudSyncedAt']) == null ? L10n.translate(context, 'Unavailable')
            : _formatProjectDetailsTimestamp(DateTime.parse(document['cloudSyncedAt']))),
      _CloudProjectDetailRow(
        icon: Icons.folder_open_rounded,
        label: L10n.translate(context, 'Project Name'),
        value: project.name,
        maxValueLines: 8,
      ),
      _CloudProjectDetailRow(
        icon: Icons.person_outline_rounded,
        label: L10n.translate(context, 'Owner'),
        value: owner,
      ),
      _CloudProjectDetailRow(
        icon: Icons.calendar_today_outlined,
        label: L10n.translate(context, 'Created'),
        value: _formatProjectDetailsTimestamp(project.createdAt),
      ),
      _CloudProjectDetailRow(
        icon: Icons.history_rounded,
        label: L10n.translate(context, 'Last opened'),
        value: _formatProjectDetailsTimestamp(project.lastOpenedAt),
      ),
      _CloudProjectDetailRow(
        icon: Icons.storage_rounded,
        label: L10n.translate(context, 'Project size'),
        value: size == null ? L10n.translate(context, 'Unavailable') : _formatBytes(size),
      ),
    ]);
  }

  Future<void> _showProjectDetails({required List<Widget> rows}) async {
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black.withValues(alpha: 0.58),
      isScrollControlled: true,
      builder: (sheetContext) {
        final bottomInset = MediaQuery.of(sheetContext).viewInsets.bottom;
        return SafeArea(
          top: false,
          child: Padding(
            padding: EdgeInsets.fromLTRB(16, 0, 16, 18 + bottomInset),
            child: Align(
              alignment: Alignment.bottomCenter,
              child: ConstrainedBox(
                constraints: const BoxConstraints(
                  maxWidth: 520,
                  maxHeight: 640,
                ),
                child: MixroomFeedbackSurface(
                  radius: 24,
                  color: kMixroomFeedbackTint,
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 18),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          const Icon(
                            Icons.info_outline_rounded,
                            color: Color(0xFFA4C2FF),
                            size: 22,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              L10n.translate(context, 'Project Info'),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontFamily: 'Pretendard',
                                color: Colors.white,
                                fontSize: 18,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          MixroomShellRoundButton(
                            size: 34,
                            iconExtent: 18,
                            liquidGlass: true,
                            fillColor: _kProjectLibraryControlGlassTint,
                            icon: const Icon(
                              Icons.close_rounded,
                              color: Colors.white,
                              size: 20,
                            ),
                            onTap: () => Navigator.of(sheetContext).pop(),
                          ),
                        ],
                      ),
                      const SizedBox(height: 14),
                      Flexible(
                        child: SingleChildScrollView(
                          child: Column(children: rows),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Future<void> _renameLinkedFrozenMixIfFollowing({
    required ProjectMeta original,
    required String oldName,
    required String newName,
  }) async {
    // Every Frozen mix that still uses its default name follows the original.
    // Each keeps its own number so "Song Frozen mix 3" becomes
    // "New name Frozen mix 3". Custom-named copies are left alone.
    final frozenMixes = localFrozenMixesOf(
      projects: _projects,
      original: original,
    );
    for (final frozen in frozenMixes) {
      final index = ProjectManager.frozenMixIndexFromName(
        originalName: oldName,
        frozenName: frozen.name,
      );
      if (index == null) continue;
      await ProjectManager.renameProject(
        frozen.dir,
        ProjectManager.frozenMixDisplayName(newName, index: index),
      );
    }
  }

  Future<void> _removeManagedDevice(ProjectMeta meta, String account, int generation) async {
    final auth = context.read<AuthService>();
    final operation = CloudDownloadOperation(auth);
    final waiting = CloudProjectOperations.acquire(account, meta.cloudProjectId ?? '');
    void Function()? release;
    try {
      release = await waiting.timeout(kCloudOpenCheckTimeout, onTimeout: () {
        operation.cancel();
        unawaited(waiting.then((release) => release()));
        throw const CloudDownloadException('OPENING_BUSY', 'A cloud save is finishing. Retry Remove from Device after it completes.');
      });
      operation.check();
      if (auth.sessionGeneration != generation || auth.signedInUser?.userId != account) operation.cancel();
      operation.check();
      final store = SharedCloudCacheStore(await ProjectManager.libraryDirectory());
      await store.recover(meta.dir, account, requireCurrent: operation.check);
      final record = await store.readFor(meta.dir, account);
      if (record.localProjectId != meta.projectId) throw const ProjectAccessDenied('The device cache changed. Confirm removal again.');
      operation.check();
      await ProjectManager.deleteProject(meta.dir);
      await store.removeDeleted(meta.dir, account);
    } finally { release?.call(); operation.dispose(); }
  }

  Future<void> _deleteProject(ProjectMeta meta) async {
    if (SharedCloudCachePaths.isManaged(meta.dir)) {
      if (!SharedCloudCachePaths.belongsToAccount(meta.dir, _signedInUserId)) {
        return;
      }
      final auth = context.read<AuthService>();
      final generation = auth.sessionGeneration;
      final account = _signedInUserId;
      final ok = await _showDeleteProjectsDialog(
        message:
            'Remove “${meta.name}” from this device? The cloud project and access will remain. Existing device recovery snapshots will be kept.',
      );
      if (!ok ||
          !mounted ||
          auth.sessionGeneration != generation ||
          _signedInUserId != account) {
        return;
      }
      await _removeManagedDevice(meta, account, generation);
      await _refresh();
      return;
    }
    if (_finalNavigationEnabled && _hasCloudReference(meta)) {
      final cloud = _cloudProjectForLocal(meta);
      if (cloud == null) {
        _showLibrarySnackBar(context, 'Connect to the cloud before deleting this project.', tone: AppPopupTone.warning);
        return;
      }
      final family = _ownedGroups[cloud.groupId];
      if (family != null) { await _deleteSharedCloud(family, member: cloud); }
      else { await _deleteCloudProject(cloud); }
      return;
    }
    final group = _familyGroupContaining(meta);
    if(await _blockCreationBindingChange(group.members)) return;
    if(!mounted) return;
    // Any member of a song group (the Original or one of its Frozen mixes)
    // gets the same choice: just this mix, or the whole song.
    if (group.canExpand) {
      final scope = await _showDeleteMixOrSongDialog(
        songName: meta.name,
        frozenMixCount: group.members.where(projectIsFrozenMix).length,
      );
      if (scope == null) return;
      if (scope == _FamilyDeleteScope.song) {
        if(await _blockCreationBindingChange(group.members)) return;
        for (final member in group.members) {
          await ProjectManager.deleteProject(member.dir);
        }
        await _refresh();
        return;
      }
    } else {
      final cloudBacked = _hasCloudReference(meta);
      final ok = await _showDeleteProjectsDialog(
        message: cloudBacked
            ? '“${meta.name}” ${L10n.translate(context, 'will be deleted from this device. The cloud copy will remain available.')}'
            : '“${meta.name}” ${L10n.translate(context, 'will be permanently deleted.')}',
        dialogKey: _deleteDialogKey,
        cancelKey: _deleteCancelKey,
        confirmKey: _deleteConfirmKey,
      );
      if (!ok) return;
    }
    if(await _blockCreationBindingChange([meta])) return;
    await ProjectManager.deleteProject(meta.dir);
    await _refresh();
  }

  Future<bool> _blockCreationBindingChange(Iterable<ProjectMeta> projects) async {
    for(final project in projects) {
      if(await OwnerCloudPublication.hasCreationIntentFor(project.dir)) {
        if (!mounted) return true;
        final auth = context.read<AuthService>();
        final account = auth.signedInUser?.userId ?? '';
        final generation = auth.sessionGeneration;
        final foreignSave = account.isNotEmpty &&
            await OwnerCloudPublication.hasCreationIntentFor(
              project.dir, otherThanAccount: account, requireKnownAccount: true);
        if (!mounted || auth.sessionGeneration != generation ||
            auth.signedInUser?.userId != (account.isEmpty ? null : account)) return true;
        if (foreignSave && projects.length == 1) {
          await _offerAccountMismatchCopy(project);
        } else if (foreignSave) {
          _showLibrarySnackBar(context,
            'A cloud save for this project was started under another account and cannot be completed with this account.',
            tone: AppPopupTone.warning);
        } else {
          _showLibrarySnackBar(context,
            'Finish or cancel the cloud save before renaming or removing this project. Your work is kept.',
            tone: AppPopupTone.warning);
        }
        return true;
      }
    }
    if (projects.any((project) =>
        _localCloudSyncInFlight(project, _cloudProjectForLocal(project)))) {
      if (mounted) {
        _showLibrarySnackBar(context,
          'Please wait for this cloud project to finish syncing.',
          tone: AppPopupTone.warning);
      }
      return true;
    }
    return false;
  }

  Future<ProjectCommentsPortableSnapshot?> _portableCommentsSnapshot(
    Directory source, CloudDownloadOperation operation, {DawProjectAccessPolicy? access}
  ) async {
    operation.check();
    final project = await ProjectManager.readProjectJson(source);
    if ((project['cloudProjectId'] ?? project['cloud_project_id'] ?? '').toString().isEmpty) return null;
    return cachedCloudCommentsPortableSnapshot(source: source,
      library: await ProjectManager.libraryDirectory(), project: project, operation: operation, access: access);
  }

  Future<void> _duplicateProject(ProjectMeta meta) async {
    if (SharedCloudCachePaths.isManaged(meta.dir)) {
      await _openProject(meta.dir, initialAction: AudioEditorInitialAction.saveCopy, checkCloud: false);
      return;
    }
    final auth = context.read<AuthService>();
    final operation = auth.isSignedIn ? CloudDownloadOperation(auth) : null;
    try {
      if (operation != null) {
        final source = await ProjectManager.readProjectJson(meta.dir);
        final mismatch = await projectAccountMismatch(
          directory: meta.dir, project: source, accountId: operation.accountId,
        );
        operation.check();
        if (!mounted) return;
        if (mismatch != null) {
          await _offerAccountMismatchCopy(meta);
          return;
        }
      }
      final location = await chooseCreationLocation();
      if (location == null) return;
      operation?.check();
      final snapshot = operation == null ? null : await _portableCommentsSnapshot(meta.dir, operation);
      await ProjectManager.duplicateProject(meta.dir, commentsSnapshot: snapshot,
        cloudWorkspaceId: location.workspaceId, cloudOrganizationId: location.organizationId);
      await _refresh();
      if (!mounted) return;
      _showLibrarySnackBar(
        context,
        L10n.translate(context, 'Project duplicated'),
        tone: AppPopupTone.success,
      );
    } catch (e) {
      if (!mounted) return;
      _showLibrarySnackBar(
        context,
        '${L10n.translate(context, 'Duplicate failed')}: $e',
        tone: AppPopupTone.error,
      );
    } finally {
      operation?.dispose();
    }
  }

  Future<void> _shareProject(ProjectMeta meta) async {
    try {
      final bundlePath = await _exportProjectBundle(meta);
      if (bundlePath == null || !mounted) return;

      final params = ShareParams(
        files: [XFile(bundlePath)],
        sharePositionOrigin: _shareSheetOriginForCurrentContext(),
        // title: meta.name, // shows in some share UIs
        // subject: meta.name, // used by some email clients
      );

      await SharePlus.instance.share(params);
    } catch (e) {
      if (mounted && Navigator.of(context).canPop()) {
        Navigator.of(context).pop();
      }
      if (!mounted) return;
      _showLibrarySnackBar(
        context,
        '${L10n.translate(context, 'Export failed')}: $e',
        tone: AppPopupTone.error,
      );
    }
  }

  Future<void> _saveProjectBundle(ProjectMeta meta) async {
    try {
      final bundlePath = await _exportProjectBundle(meta);
      if (bundlePath == null || !mounted) return;

      final suggestedFileName = ExportSaveDialog.buildSuggestedFileName(
        baseName: meta.name,
        extension: 'mixroom',
      );
      final savedPath = await ExportSaveDialog.saveExportedFile(
        sourceFilePath: bundlePath,
        suggestedFileName: suggestedFileName,
        desktopDialogTitle: L10n.translate(context, 'Save export'),
      );
      if (!mounted || savedPath == null || savedPath.isEmpty) return;

      _showLibrarySnackBar(
        context,
        L10n.translate(context, 'Project bundle saved'),
        tone: AppPopupTone.success,
      );
    } catch (e) {
      if (mounted && Navigator.of(context).canPop()) {
        Navigator.of(context).pop();
      }
      if (!mounted) return;
      _showLibrarySnackBar(
        context,
        '${L10n.translate(context, 'Export failed')}: $e',
        tone: AppPopupTone.error,
      );
    }
  }

  Future<String?> _exportProjectBundle(ProjectMeta meta) async {
    DawProjectAccessPolicy? access;
    final auth = context.read<AuthService>();
    final operation = auth.isSignedIn ? CloudDownloadOperation(auth) : null;
    try {
      if (SharedCloudCachePaths.isManaged(meta.dir)) {
        final auth = context.read<AuthService>();
        final record = await SharedCloudCacheStore(
          await ProjectManager.libraryDirectory(),
        ).readFor(meta.dir, auth.signedInUser?.userId ?? '');
        access = DawProjectAccessPolicy.shared(record.context(auth), auth);
        await access.validateProject(meta.dir);
      }
      MidiProjectBundleMode? midiMode;
      final source = await ProjectManager.readProjectJson(meta.dir);
      if (!mounted) return null;
      if (MidiProjectSafety.protects(source)) {
        midiMode = await showDialog<MidiProjectBundleMode>(
          context: context,
          builder: (dialogContext) => AlertDialog(
            title: const Text('Export MIDI performance'),
            content: const Text(
              'A compatible copy keeps editable notes and uses Mixroom instruments. '
              'A performance copy also retains the original MIDI controls.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(dialogContext).pop(),
                child: const Text('Cancel'),
              ),
              TextButton(
                onPressed: () => Navigator.of(dialogContext).pop(
                  MidiProjectBundleMode.compatibleCopy,
                ),
                child: const Text('Compatible copy'),
              ),
              TextButton(
                onPressed: () => Navigator.of(dialogContext).pop(
                  MidiProjectBundleMode.preserve,
                ),
                child: const Text('Performance copy'),
              ),
            ],
          ),
        );
        if (!mounted || midiMode == null) return null;
      }
      final audioMode = await _chooseProjectBundleAudioMode();
      if (audioMode == null || !mounted) return null;

      showLoadingDialog(context, message: L10n.translate(context, 'Exporting…'));
      await Future.delayed(const Duration(milliseconds: 200));
      if (!mounted) return null;
      try {
        access?.requireCurrentSession();
        final exported = await ProjectBundle.exportMixroomBundle(
          projectDir: meta.dir,
          audioMode: audioMode,
          requireCurrentCompatibility: false,
          independent: access != null || midiMode != null,
          midiMode: midiMode,
          commentsSnapshot: operation == null ? null : await _portableCommentsSnapshot(meta.dir, operation, access: access),
        );
        try {
          access?.requireCurrentSession();
        } catch (_) {
          try { await File(exported).delete(); } catch (_) {}
          rethrow;
        }
        return exported;
      } finally {
        if (mounted && Navigator.of(context).canPop()) {
          Navigator.of(context).pop();
        }
      }
    } finally {
      access?.dispose();
      operation?.dispose();
    }
  }

  _LibrarySyncPause _librarySyncEnvironment(ProjectMeta project, Object error) {
    if (_isCloudRevisionConflict(error)) {
      // Remote edits and storage changes cannot resolve an existing conflict.
      return (
        error: error,
        condition: '${project.cloudProjectId}|${project.cloudDocumentRevision}',
        freeBytes: null,
        freeProjects: null,
      );
    }
    final cloud = _cloudProjectForLocal(project);
    final storage = _cloudStorage;
    final workspaceId = _workspaceIdForLocalCloudProject(project, cloud: cloud);
    CloudProjectStorageLocation? location;
    for (final item
        in storage?.locations ?? const <CloudProjectStorageLocation>[]) {
      if (item.workspaceId == workspaceId) {
        location = item;
        break;
      }
    }
    final raw = error.toString().toLowerCase();
    final quota = raw.contains('quota') || raw.contains('limit');
    int? remaining(int? limit, int? used) =>
        limit == null || used == null ? null : math.max(0, limit - used);
    final personalStorage = workspaceId.isEmpty ? storage : null;
    return (
      error: error,
      condition: [
        workspaceId,
        location?.planCode ??
            context.read<EntitlementService>().currentPlanCode,
        storage != null,
        location != null,
        _availableCloudDestinations(context.read<EntitlementService>())
            .where((item) => item.workspaceId == workspaceId)
            .map((item) => item.canWrite)
            .join(),
        location?.canWrite,
        cloud?.canWrite,
        cloud?.ownerUserId,
      ].join('|'),
      freeBytes: !quota
          ? null
          : remaining(
              location == null ? personalStorage?.limitBytes : location.limitBytes,
              location?.usedBytes ?? personalStorage?.usedBytes,
            ),
      freeProjects: !quota
          ? null
          : remaining(
              location == null ? personalStorage?.projectLimit : location.projectLimit,
              location?.projectCount ?? personalStorage?.projectCount,
            ),
    );
  }

  _PersonalProjectCapacity _personalProjectCapacity() {
    CloudProjectStorageLocation? personal;
    for (final location in _cloudStorage?.locations ?? const <CloudProjectStorageLocation>[]) {
      if (location.workspaceId.isEmpty && location.storageScope == 'personal') {
        personal = location;
        break;
      }
    }
    return (
      plan: personal?.planCode ?? context.read<EntitlementService>().currentPlanCode,
      limit: personal == null ? _cloudStorage?.projectLimit : personal.projectLimit,
      count: personal == null ? _cloudStorage?.projectCount : personal.projectCount,
    );
  }

  bool get _newPersonalProjectLimitReached {
    final current = _personalProjectCapacity();
    if (current.limit != null && current.count != null && current.count! >= current.limit!) return true;
    final paused = _personalProjectLimitPause;
    if (paused == null) return false;
    // An unavailable snapshot cannot undo a confirmed server rejection.
    if (current.count == null) return true;
    return !(current.plan != paused.plan || paused.count == null ||
        current.count! < paused.count! ||
        (paused.limit != null && (current.limit == null || current.limit! > paused.limit!)));
  }

  bool _isCloudProjectLimitError(Object error) {
    if (error is CloudSharingException) return error.code == 'PROJECT_QUOTA_EXCEEDED';
    if (error is! CloudProjectApiException || error.statusCode != 403) return false;
    final raw = error.toString().toLowerCase();
    return raw.contains('project_quota_exceeded') || raw.contains('cloud project limit') ||
        raw.contains('personal project limit');
  }

  bool _librarySyncCanResume(ProjectMeta project) {
    final paused = _librarySyncPauses[project.dir.path];
    if (paused == null) return true;
    if (_isCloudProjectLimitError(paused.error) &&
        (project.cloudProjectId ?? '').isEmpty &&
        _workspaceIdForLocalCloudProject(project).isEmpty) {
      return !_newPersonalProjectLimitReached;
    }
    final current = _librarySyncEnvironment(project, paused.error);
    bool improved(int? before, int? after) =>
        before != null && (after == null || after > before);
    return current.condition != paused.condition ||
        improved(paused.freeBytes, current.freeBytes) ||
        improved(paused.freeProjects, current.freeProjects);
  }

  Future<void> _syncSavedProject(ProjectMeta project) async {
    final auth = context.read<AuthService>();
    final entitlement = context.read<EntitlementService>();
    if (!auth.isSignedIn || !entitlement.areCloudProjectsEnabled ||
        !entitlement.canUseCapability(SubscriptionCapability.cloudProjects) ||
        _localCloudSyncInFlight(project, _cloudProjectForLocal(project))) return;
    final generation = auth.sessionGeneration;
    _librarySyncPauses.remove(project.dir.path);
    var personalCreation = false;
    try {
      await syncLibraryProject(auth: auth, service: _cloudProjectService,
          local: project, cloud: _cloudProjectForLocal(project),
          cloudStatusAvailable: _cloudSnapshotLoaded && _cloudError == null,
          beforePersonalCreation: () {
            if (!mounted) return;
            personalCreation = true;
            if (_newPersonalProjectLimitReached) {
              throw const CloudSharingException('PROJECT_QUOTA_EXCEEDED',
                  'Cloud project limit reached for your current plan.');
            }
            _personalProjectLimitPause = null;
          });
      if (mounted && auth.sessionGeneration == generation) {
        setState(() => _librarySyncErrors.remove(project.dir.path));
      }
    } catch (error) {
      if (!mounted || auth.sessionGeneration != generation) return;
      if (personalCreation && error is CloudProjectApiException && _isCloudProjectLimitError(error)) {
        _personalProjectLimitPause = _personalProjectCapacity();
      }
      final skippedForProjectLimit = personalCreation && error is CloudSharingException &&
          error.code == 'PROJECT_QUOTA_EXCEEDED';
      if (!cloudSaveInterruptedByLocalChanges(error) && !skippedForProjectLimit) {
        final workspaceId = _workspaceIdForLocalCloudProject(project,
            cloud: _cloudProjectForLocal(project));
        debugPrint('Library cloud save failed: $error '
            '[project: ${project.name}; cloud: ${project.cloudProjectId ?? 'new'}; '
            'workspace: ${workspaceId.isEmpty ? 'Personal' : workspaceId}]');
      }
      if (mounted && auth.sessionGeneration == generation) {
        if (cloudAutoSyncFailureIsPermanent(error)) {
          _librarySyncPauses[project.dir.path] = _librarySyncEnvironment(project, error);
        }
        // A failed save has no new cloud revision to wait for before Retry.
        _settlingCloudProjectSyncs.remove(project.cloudProjectId ?? project.projectId);
        setState(() => _librarySyncErrors[project.dir.path] =
            _isCloudRevisionConflict(error) ? 'Choose a version' : cloudLibrarySaveFailureLabel(error));
      }
    }
  }

  bool _projectNeedsCloudReview(ProjectMeta project) {
    final cloud = _cloudProjectForLocal(project);
    return _librarySyncErrors[project.dir.path] == 'Choose a version' ||
        resolveProjectCloudFreshness(project: project,
            cloudStatusAvailable: cloud != null,
            latestCloudRevision: cloud?.documentRevision) == ProjectCloudFreshness.diverged;
  }

  Future<void> _reviewProjectCloudChanges(ProjectMeta project) =>
      (project.cloudGroupId ?? '').isNotEmpty
          ? _resolveOwnerPublicationConflict(project) : _openProject(project.dir);

  VoidCallback? _projectCloudRecoveryAction(ProjectMeta project) {
    if (_projectNeedsCloudReview(project)) {
      return () => unawaited(_reviewProjectCloudChanges(project));
    }
    if (_librarySyncErrors[project.dir.path] == cloudSavePendingLabel) {
      return () => unawaited(_syncSavedProject(project));
    }
    return null;
  }

  Future<void> _openCloudProject(CloudProjectAccessItem cloud) async {
    final local = _localProjectForCloud(cloud);
    if (cloud.ownerUserId == _signedInUserId && local != null &&
        _localCloudSaveInFlight(local, cloud)) {
      await _openProject(local.dir, checkCloud: false);
      return;
    }
    if (cloud.isGrouped && cloud.ownerUserId != _signedInUserId) {
      if (!_cloudProjectService.authenticatedDownloadsEnabled || !_cloudProjectService.viewerDownloadsEnabled) {
        _showLibrarySnackBar(context, 'Viewer downloads are disabled.', tone: AppPopupTone.warning);
        return;
      }
      await _openVerifiedCloudProject(cloud);
      return;
    }
    final auth=context.read<AuthService>();
    if(cloud.ownerUserId==_signedInUserId && auth.isSignedIn) {
      try {
        final binding=await OwnerCloudPublication.creationDirectoryFor(_signedInUserId,cloud.projectId);
        if(binding!=null) {
          final result=await _recoverFirstPublication(auth,binding,cloud.projectId);
          if(result?.metadataRecovered!=true) throw const CloudSharingException('INTENT_RECOVERY_REQUIRED','Published; local sync metadata needs recovery. Retry Prepare for sharing.');
          await _refresh(includeCloud:false);
          if(!mounted) return;
        }
      } catch(error) {
        if(mounted) _showLibrarySnackBar(context,cloudAccessError(error),tone:AppPopupTone.warning);
        return;
      }
    }
    if (!mounted) return;
    if (!_cloudProjectsFeatureEnabled) {
      _showLibrarySnackBar(
        context,
        L10n.translate(context, 'Cloud projects are not available.'),
        tone: AppPopupTone.warning,
      );
      return;
    }
    if (local != null) {
      await _applyLocalOpenAction(meta: local, cloud: cloud);
      return;
    }
    await _downloadAndOpenNewCloudCopy(cloud);
  }

  Future<void> _startProjectExport(
    ProjectMeta meta,
    AudioEditorInitialAction action,
  ) async {
    await _openProject(meta.dir, initialAction: action, checkCloud: false);
  }

  Future<void> _importProjectFromIncomingFile(File bundleFile) async {
    final canCreate = await ProjectManager.canCreateNew(
      maxProjects: _localProjectLimit(),
    );
    if (!mounted) return;

    if (!canCreate) {
      _showProjectLimitDialog();
      return;
    }

    if (_isIncomingAudioFile(bundleFile.path)) {
      await _importAudioFileAsNewProject(bundleFile);
      return;
    }

    await _importProjectFromFile(bundleFile.path);
  }

  bool _isIncomingAudioFile(String path) {
    switch (p.extension(path).toLowerCase()) {
      case '.wav':
      case '.wave':
      case '.mp3':
      case '.m4a':
      case '.aac':
      case '.caf':
      case '.aiff':
      case '.aif':
      case '.flac':
      case '.ogg':
        return true;
      default:
        return false;
    }
  }

  String _safeIncomingAudioFileName(String rawName) {
    final extension = p.extension(rawName).toLowerCase();
    final stem = p
        .basenameWithoutExtension(rawName)
        .trim()
        .replaceAll(RegExp(r'[^A-Za-z0-9._ -]+'), '_');
    final safeStem = stem.isEmpty ? 'recording' : stem;
    return '$safeStem$extension';
  }

  Future<void> _importAudioFileAsNewProject(File audioFile) async {
    if (!await audioFile.exists()) {
      _showLibrarySnackBar(
        context,
        L10n.translate(context, 'File is unavailable.'),
        tone: AppPopupTone.error,
      );
      return;
    }

    final location = await chooseCreationLocation();
    if (location == null) return;
    final auth = context.read<AuthService>();
    final generation = auth.sessionGeneration;
    showLoadingDialog(
      context,
      message: L10n.translate(context, 'Importing recording…'),
    );
    try {
      await Future.delayed(const Duration(milliseconds: 200));
      if (!mounted || auth.sessionGeneration != generation) return;
      final projectName = p.basenameWithoutExtension(audioFile.path).trim();
      final newDir = await ProjectManager.createNewProjectDir(
        name: projectName.isEmpty ? 'Imported Recording' : projectName,
        cloudWorkspaceId: location.workspaceId, cloudOrganizationId: location.organizationId,
      );
      final audioDir = ProjectManager.audioDir(newDir);
      await audioDir.create(recursive: true);
      final safeName = _safeIncomingAudioFileName(p.basename(audioFile.path));
      final dest = File(p.join(audioDir.path, safeName));
      await audioFile.copy(dest.path);
      final json = await ProjectManager.readProjectJson(newDir);
      json['version'] = 6;
      json['rows'] = <Map<String, dynamic>>[
        <String, dynamic>{
          'rowId': -1,
          'name': 'Track 1',
          'iconId': 0,
          'kind': 'audio',
        },
      ];
      json['tracks'] = <Map<String, dynamic>>[
        <String, dynamic>{
          'fileName': safeName,
          'label': p.basenameWithoutExtension(safeName),
          'clipType': 'audio',
          'trimStartMs': 0,
          'trimEndMs': 0,
          'offset': 0.0,
          'crossfade': 0.0,
          'gain': 2.0,
          'normalizeVolume': false,
          'normalizeGain': 1.0,
          'preNormalizeGain': 2.0,
          'pitchSemitones': 0.0,
          'isReversed': false,
          'sourceTempoBpm': 0.0,
          'stretchToProjectTempo': false,
          'tempoStretchPreservePitch': false,
          'tempoWarpMode': 'complex',
          'recordingLatencyMs': 0.0,
          'alignmentOffsetMs': 0.0,
          'rowIndex': 0,
          'rowId': -1,
          'automation': <Map<String, dynamic>>[
            <String, dynamic>{'x': 0.0, 'volume': 1.0},
            <String, dynamic>{'x': 1.0, 'volume': 1.0},
          ],
        },
      ];
      await ProjectManager.writeProjectJson(newDir, json);
      if (!mounted || auth.sessionGeneration != generation) return;
      if (Navigator.of(context).canPop()) Navigator.of(context).pop();
      await Navigator.push(
        context,
        _NoSwipeMaterialPageRoute(
          builder: (_) => AudioEditorScreen(
          cloudProjectService: _cloudProjectService,
            mode: 'Pro',
            projectDir: newDir,
            onUpgradeRequested: widget.onUpgradeRequested,
          ),
        ),
      );
      if (!mounted || auth.sessionGeneration != generation) return;
      await _refresh();
    } catch (error) {
      if (mounted && Navigator.of(context).canPop()) {
        Navigator.of(context).pop();
      }
      if (!mounted || auth.sessionGeneration != generation) return;
      _showLibrarySnackBar(
        context,
        '${L10n.translate(context, 'Import failed')}: $error',
        tone: AppPopupTone.error,
      );
    }
  }

  Future<void> _importProjectFromFile(String path) async {
    try {
      if (!path.toLowerCase().endsWith('.mixroom')) {
        _showLibrarySnackBar(
          context,
          L10n.translate(context, 'Please select a .mixroom project file'),
          tone: AppPopupTone.warning,
        );
        return;
      }
      final location = await chooseCreationLocation();
      if (location == null) return;
      final auth = context.read<AuthService>();
      final generation = auth.sessionGeneration;
      showLoadingDialog(
        context,
        message: L10n.translate(context, 'Importing…'),
      );
      await Future.delayed(const Duration(milliseconds: 200));
      if (!mounted || auth.sessionGeneration != generation) return;

      // If your engine expects WAV only, use convertFlacToWav48k.
      // If you later add FLAC support end-to-end, switch to keepAsBundled.
      final newDir = await ProjectBundleImport.importMixroomBundle(
        bundleFile: File(path),
        cloudWorkspaceId: location.workspaceId, cloudOrganizationId: location.organizationId,
        audioStrategy: ImportAudioStrategy.convertFlacToWav48k,
      );
      if (!mounted || auth.sessionGeneration != generation) return;

      if (Navigator.of(context).canPop()) Navigator.of(context).pop();

      // Open imported project immediately (optional)
      await Navigator.push(
        context,
        _NoSwipeMaterialPageRoute(
          builder: (_) => AudioEditorScreen(
          cloudProjectService: _cloudProjectService,
            mode: 'Pro',
            projectDir: newDir,
            onUpgradeRequested: widget.onUpgradeRequested,
          ),
        ),
      );
      if (!mounted || auth.sessionGeneration != generation) return;

      await _refresh();
    } catch (e) {
      if (mounted && Navigator.of(context).canPop()) {
        Navigator.of(context).pop();
      }
      if (!mounted) return;
      _showLibrarySnackBar(
        context,
        '${L10n.translate(context, 'Import failed')}: $e',
        tone: AppPopupTone.error,
      );
    }
  }

  Future<void> _importBundledDemoAndOpen(BundledDemoProjectAsset demo) async {
    final canCreate = await ProjectManager.canCreateNew(
      maxProjects: _localProjectLimit(),
    );
    if (!mounted) return;

    if (!canCreate) {
      _showProjectLimitDialog();
      return;
    }

    try {
      showLoadingDialog(
        context,
        message: L10n.translate(context, 'Importing…'),
      );
      await Future.delayed(const Duration(milliseconds: 200));
      if (!mounted) return;

      final newDir = await ProjectManager.importBundledDemoProjectAsset(
        assetPath: demo.assetPath,
      );
      if (!mounted) return;

      if (Navigator.of(context).canPop()) Navigator.of(context).pop();

      await Navigator.push(
        context,
        _NoSwipeMaterialPageRoute(
          builder: (_) => AudioEditorScreen(
          cloudProjectService: _cloudProjectService,
            mode: 'Pro',
            projectDir: newDir,
            onUpgradeRequested: widget.onUpgradeRequested,
          ),
        ),
      );
      if (!mounted) return;

      await _refresh();
    } catch (e) {
      if (mounted && Navigator.of(context).canPop()) {
        Navigator.of(context).pop();
      }
      if (!mounted) return;
      _showLibrarySnackBar(
        context,
        '${L10n.translate(context, 'Import failed')}: $e',
        tone: AppPopupTone.error,
      );
    }
  }

  Future<void> _detachLocalProjectFromCloud(
    CloudProjectAccessItem cloud,
  ) async {
    final local = _localProjectForCloud(cloud);
    if (local == null || SharedCloudCachePaths.isManaged(local.dir)) return;
    final json = await ProjectManager.readProjectJson(local.dir);
    final linkedCloudProjectId =
        (json['cloudProjectId'] ?? json['cloud_project_id'] ?? '')
            .toString()
            .trim();
    if (linkedCloudProjectId != cloud.projectId) return;
    if ((json['cloudGroupId'] ?? '').toString().isNotEmpty ||
        await OwnerCloudPublication.hasAnyIntent(linkedCloudProjectId)) {
      return;
    }
    if (_finalNavigationEnabled) {
      await ProjectManager.deleteProject(local.dir);
    } else {
      ProjectManager.stripCloudSyncMetadata(json);
      await ProjectManager.writeProjectJson(local.dir, json);
    }
  }

  Future<_CloudProjectDeleteBatchResult> _performCloudProjectDeletes(
    List<CloudProjectAccessItem> projects,
  ) async {
    final auth = context.read<AuthService>();
    final entitlement = context.read<EntitlementService>();
    final deletionAccountId = auth.signedInUser?.userId;
    final projectIds = projects.map((project) => project.projectId).toSet();
    final deletedProjectIds = <String>{};
    final failures = <String, Object>{};
    final localCleanupFailureIds = <String>{};

    setState(() => _cloudProjectsInFlight.addAll(projectIds));
    showLoadingDialog(
      context,
      message: L10n.translate(context, 'Deleting from cloud…'),
    );
    try {
      for (final project in projects) {
        try {
          if (project.isGrouped) {
            final operation = CloudDownloadOperation(auth);
            try {
              final group = _ownedGroups[project.groupId] ?? await _cloudProjectService.resolveProjectGroup(
                  operation: operation, groupId: project.groupId);
              await _cloudProjectService.deleteProjectGroup(operation: operation, group: group,
                  operationId: const Uuid().v4(), expectedVersion: group.groupVersion);
            } finally { operation.dispose(); }
          } else {
            await _cloudProjectService.deleteProject(auth: auth, projectId: project.projectId);
          }
          deletedProjectIds.add(project.projectId);
          try {
            if (deletionAccountId != null) {
              final recent = ProjectRecentHistory(await ProjectManager.libraryDirectory());
              if (project.isGrouped) {
                await recent.removeGroup(deletionAccountId, project.groupId);
              } else {
                await recent.removeCloud(deletionAccountId, project.projectId);
              }
            }
          } catch (_) { /* History cannot turn a confirmed deletion into failure. */ }
        } catch (error) {
          failures[project.projectId] = error;
          continue;
        }
        try {
          if (_finalNavigationEnabled && project.isGrouped) {
            for (final local in List<ProjectMeta>.of(_projects)) {
              if (!SharedCloudCachePaths.isManaged(local.dir) && local.cloudGroupId == project.groupId) {
                await ProjectManager.deleteProject(local.dir);
              }
            }
          } else {
            await _detachLocalProjectFromCloud(project);
          }
        } catch (error) {
          localCleanupFailureIds.add(project.projectId);
          debugPrint(
            'Failed to detach local copy of deleted cloud project '
            '${project.projectId}: $error',
          );
        }
      }

      try {
        await entitlement.refreshAccountSurface(force: true);
      } catch (error) {
        debugPrint('Failed to refresh cloud account surface: $error');
      }
      await _refresh(includeCloud: true);
    } finally {
      if (mounted) {
        final navigator = Navigator.of(context, rootNavigator: true);
        if (navigator.canPop()) navigator.pop();
        setState(() => _cloudProjectsInFlight.removeAll(projectIds));
      } else {
        _cloudProjectsInFlight.removeAll(projectIds);
      }
    }

    return _CloudProjectDeleteBatchResult(
      deletedProjectIds: deletedProjectIds,
      failures: failures,
      localCleanupFailureIds: localCleanupFailureIds,
    );
  }

  List<CloudProjectAccessItem> _selectedCloudProjectsForDeletion() {
    return _cloudProjects
        .where(
          (project) =>
              _selectedCloudProjectIds.contains(project.projectId) &&
              _canSelectCloudProject(project),
        )
        .toList(growable: false);
  }

  String _translatedCountMessage(
    String key,
    int count, {
    String? singularKey,
  }) => L10n.translate(
    context,
    count == 1 && singularKey != null ? singularKey : key,
  ).replaceAll('{count}', '$count');

  Future<void> _deleteSelectedCloudProjects() async {
    final selectedProjects = _selectedCloudProjectsForDeletion();
    if (selectedProjects.isEmpty) return;
    final confirmationMessage = _translatedCountMessage(
      '{count} projects will be deleted from your library and cloud across devices.',
      selectedProjects.length,
      singularKey: '1 project will be deleted from your library and cloud across devices.',
    );
    final ok = await _showDeleteProjectsDialog(
      message: confirmationMessage,
      dialogKey: _deleteDialogKey,
      cancelKey: _deleteCancelKey,
      confirmKey: _deleteConfirmKey,
    );
    if (!ok || !mounted) return;

    final confirmedIds = selectedProjects
        .map((project) => project.projectId)
        .toSet();
    final currentProjects = _cloudProjects
        .where(
          (project) =>
              confirmedIds.contains(project.projectId) &&
              _canSelectCloudProject(project),
        )
        .toList(growable: false);
    if (currentProjects.length != selectedProjects.length) {
      setState(() {
        _selectedCloudProjectIds.retainAll(
          currentProjects.map((project) => project.projectId).toSet(),
        );
      });
      showAppSnackBar(
        context,
        L10n.translate(
          context,
          'Cloud project access changed. Review your selection and try again.',
        ),
        tone: AppPopupTone.warning,
      );
      return;
    }

    final result = await _performCloudProjectDeletes(currentProjects);
    if (!mounted) return;
    setState(() {
      _selectedCloudProjectIds.removeAll(result.deletedProjectIds);
      final remainingIds = _cloudProjects
          .where(_canSelectCloudProject)
          .map((project) => project.projectId)
          .toSet();
      _selectedCloudProjectIds.retainAll(remainingIds);
      _selectedCloudProjectIds.addAll(
        result.failures.keys.where(remainingIds.contains),
      );
      if (result.failures.isEmpty) {
        _selectionModePinned = false;
      } else {
        _selectionModePinned = true;
      }
    });

    final deletedCount = result.deletedProjectIds.length;
    final failedCount = result.failures.length;
    final cleanupFailureCount = result.localCleanupFailureIds.length;
    final parts = <String>[];
    if (deletedCount > 0) {
      parts.add(
        _translatedCountMessage(
          '{count} cloud projects deleted.',
          deletedCount,
          singularKey: '1 cloud project deleted.',
        ),
      );
    }
    if (failedCount > 0) {
      parts.add(
        _translatedCountMessage(
          '{count} cloud projects could not be deleted.',
          failedCount,
          singularKey: '1 cloud project could not be deleted.',
        ),
      );
    }
    if (cleanupFailureCount > 0) {
      parts.add(
        _translatedCountMessage(
          '{count} local copies could not be unlinked from cloud.',
          cleanupFailureCount,
          singularKey: '1 local copy could not be unlinked from cloud.',
        ),
      );
    }
    showAppSnackBar(
      context,
      parts.join(' '),
      tone: failedCount > 0
          ? AppPopupTone.error
          : cleanupFailureCount > 0
          ? AppPopupTone.warning
          : AppPopupTone.success,
    );
  }

  Future<void> _deleteCloudProject(CloudProjectAccessItem cloud) async {
    if (!_cloudProjectsFeatureEnabled) {
      _showLibrarySnackBar(
        context,
        L10n.translate(context, 'Cloud projects are not available.'),
        tone: AppPopupTone.warning,
      );
      return;
    }
    if (!_canSelectCloudProject(cloud)) {
      _showCloudSelectionUnavailable(cloud);
      return;
    }
    final ok = await _showDeleteProjectsDialog(
      message:
          '“${cloud.name}” ${L10n.translate(context, 'will be deleted from your library and cloud across devices.')}',
    );
    if (!ok || !mounted) return;
    final current = _cloudProjects.where(
      (project) =>
          project.projectId == cloud.projectId &&
          _canSelectCloudProject(project),
    );
    if (current.isEmpty) {
      showAppSnackBar(
        context,
        L10n.translate(
          context,
          'Cloud project access changed. Review your selection and try again.',
        ),
        tone: AppPopupTone.warning,
      );
      return;
    }

    final result = await _performCloudProjectDeletes(<CloudProjectAccessItem>[
      current.first,
    ]);
    if (!mounted) return;
    if (result.failures.isNotEmpty) {
      final error = result.failures.values.first;
      showAppSnackBar(
        context,
        '${L10n.translate(context, 'Cloud delete failed')}: ${_cleanCloudError(error)}',
        tone: AppPopupTone.error,
      );
      return;
    }
    if (result.localCleanupFailureIds.isNotEmpty) {
      showAppSnackBar(
        context,
        _translatedCountMessage(
          '{count} local copies could not be unlinked from cloud.',
          result.localCleanupFailureIds.length,
          singularKey: '1 local copy could not be unlinked from cloud.',
        ),
        tone: AppPopupTone.warning,
      );
      return;
    }
    showAppSnackBar(
      context,
      L10n.translate(context, 'Cloud project deleted'),
      tone: AppPopupTone.success,
    );
  }

  String _formatLastOpened(DateTime dateTime) {
    return DateFormat('yyyy.MM.dd HH:mm').format(dateTime.toLocal());
  }

  String _formatBytes(int bytes) {
    if (bytes >= 1024 * 1024 * 1024) {
      return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(1)} GB';
    }
    if (bytes >= 1024 * 1024) {
      return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    }
    if (bytes >= 1024) {
      return '${(bytes / 1024).toStringAsFixed(1)} KB';
    }
    return '$bytes B';
  }

  String _formatStoragePercentage(int usedBytes, int limitBytes) {
    if (limitBytes <= 0) return '0%';
    final percentage = usedBytes / limitBytes * 100;
    if (percentage < 10) return '${percentage.toStringAsFixed(1)}%';
    return '${percentage.round()}%';
  }

  String _formatLastUpdatedLabel(DateTime dateTime) {
    return L10n.translate(
      context,
      'Last updated: {date}',
    ).replaceAll('{date}', _formatLastOpened(dateTime));
  }

  CloudProjectStorageLocation? _cloudStorageLocationForDestination(
    CloudProjectLocation destination,
  ) {
    final storage = _cloudStorage;
    if (storage == null || storage.locations.isEmpty) return null;
    for (final location in storage.locations) {
      if (location.workspaceId.trim() == destination.workspaceId) {
        return location;
      }
    }
    return null;
  }

  String _cloudStorageTitleLabel() {
    final entitlement = context.read<EntitlementService>();
    final destination = _selectedCloudDestination(entitlement);
    final storage = _cloudStorage;
    final storageLocation = _cloudStorageLocationForDestination(destination);
    final label = _localizedCloudDestinationLabel(destination);
    if (storage == null) return label;
    final limit = storageLocation != null ? storageLocation.limitBytes : destination.isPersonal ? storage.limitBytes : null;
    if (limit == null || limit <= 0) {
      return label;
    }
    final usedBytes = _cloudStorageUsedBytesForDestination(destination);
    final percentage = _formatStoragePercentage(usedBytes, limit);
    return '$label • $percentage';
  }

  String? _cloudStorageDetailLabel([CloudProjectLocation? location]) {
    final entitlement = context.read<EntitlementService>();
    final destination = location ?? _selectedCloudDestination(entitlement);
    final storage = _cloudStorage;
    final storageLocation = _cloudStorageLocationForDestination(destination);
    if (storage == null || destination.workspaceId == CloudProjectLocation.allWorkspaceId) return null;
    final limit = storageLocation != null ? storageLocation.limitBytes : destination.isPersonal ? storage.limitBytes : null;
    final usedBytes = _cloudStorageUsedBytesForDestination(destination);
    final used = _formatBytes(usedBytes);
    final prefix = destination.canWrite
        ? ''
        : '${L10n.translate(context, 'Read-only')} • ';
    if (limit == null || limit <= 0) return '$prefix$used used';
    if (usedBytes >= limit) {
      return '$prefix${L10n.translate(context, 'Storage full')} • $used of ${_formatBytes(limit)} used';
    }
    return '$prefix$used of ${_formatBytes(limit)} used';
  }

  String? _cloudProjectCountDetailLabel([CloudProjectLocation? location]) {
    final entitlement = context.read<EntitlementService>();
    final destination = location ?? _selectedCloudDestination(entitlement);
    if (!destination.isPersonal) return null;
    final storage = _cloudStorage;
    final storageLocation = _cloudStorageLocationForDestination(destination);
    if (storage == null) return null;
    final projectLimit = storageLocation != null ? storageLocation.projectLimit : storage.projectLimit;
    final count = _cloudProjectCountForDestination(destination);
    if (projectLimit == null || projectLimit <= 0) return null;
    final planCode =
        (storageLocation?.planCode.trim().isNotEmpty == true
                ? storageLocation!.planCode
                : entitlement.currentPlanCode)
            .trim()
            .toLowerCase();
    final labelKey = planCode == 'free'
        ? 'Free Cloud Projects: {count} of {limit} used'
        : 'Cloud projects: {count} of {limit} used';
    final cloudCount = L10n.translate(
      context,
      labelKey,
    ).replaceAll('{count}', '$count').replaceAll('{limit}', '$projectLimit');
    final localLimit = _localProjectLimit();
    if (planCode != 'free' || localLimit != SubscriptionLimits.freeLocalProjects) {
      return cloudCount;
    }
    final localCount = L10n.translate(
      context,
      'Free Local Projects: {count} of {limit} used',
    ).replaceAll('{count}', '${_projects.length}').replaceAll('{limit}', '$localLimit');
    return '$cloudCount • $localCount';
  }

  double? _cloudStorageUsageFraction([CloudProjectLocation? location]) {
    final entitlement = context.read<EntitlementService>();
    final destination = location ?? _selectedCloudDestination(entitlement);
    final storage = _cloudStorage;
    final storageLocation = _cloudStorageLocationForDestination(destination);
    final limit = storageLocation != null ? storageLocation.limitBytes : destination.isPersonal ? storage?.limitBytes : null;
    if (storage == null || limit == null || limit <= 0) return null;
    final usedBytes = _cloudStorageUsedBytesForDestination(destination);
    return (usedBytes / limit).clamp(0.0, 1.0);
  }

  Color _cloudStorageUsageColor([CloudProjectLocation? location]) {
    final entitlement = context.read<EntitlementService>();
    final destination = location ?? _selectedCloudDestination(entitlement);
    final storage = _cloudStorage;
    final storageLocation = _cloudStorageLocationForDestination(destination);
    final limit = storageLocation != null ? storageLocation.limitBytes : destination.isPersonal ? storage?.limitBytes : null;
    if (storage == null || limit == null || limit <= 0) {
      return const Color(0xFFA4C2FF);
    }
    final ratio = _cloudStorageUsedBytesForDestination(destination) / limit;
    if (ratio >= 1) return const Color(0xFFFF7878);
    if (ratio >= 0.9) return const Color(0xFFFFC86B);
    return const Color(0xFFA4C2FF);
  }

  int _cloudStorageUsedBytesForDestination(
    CloudProjectLocation destination,
  ) {
    final storageLocation = _cloudStorageLocationForDestination(destination);
    if (storageLocation != null) return storageLocation.usedBytes;
    return _cloudProjects
        .where(
          (project) =>
              project.isBundleStorage &&
              _cloudProjectIsInDestination(project, destination),
        )
        .fold<int>(0, (total, project) => total + project.documentSizeBytes);
  }

  int _cloudProjectCountForDestination(CloudProjectLocation destination) {
    final storageLocation = _cloudStorageLocationForDestination(destination);
    if (storageLocation != null) return storageLocation.projectCount;
    return _cloudProjects
        .where(
          (project) =>
              project.isBundleStorage &&
              _cloudProjectIsInDestination(project, destination),
        )
        .length;
  }

  String _formatProjectVersionReason(ProjectVersionReason reason) {
    return L10n.translate(context, switch (reason) {
      ProjectVersionReason.autosave => 'Autosave',
      ProjectVersionReason.manualSave => 'Manual save',
      ProjectVersionReason.background => 'Background save',
      ProjectVersionReason.cloudUpdate => 'Cloud update',
    });
  }

  String _formatProjectDetailsTimestamp(DateTime value) =>
      DateFormat.yMMMd(L10n.getDeviceLocale(context).toLanguageTag()).add_jm().format(value.toLocal());

  String _formatProjectVersionTimestamp(DateTime value) {
    return DateFormat('MMM d, h:mm a').format(value.toLocal());
  }

  String _formatCurrentProjectTimestamp(ProjectMeta project) {
    return DateFormat('MMM d, h:mm a').format(project.lastOpenedAt.toLocal());
  }

  Future<void> _showProjectVersionHistory(ProjectMeta project) async {
    if (SharedCloudCachePaths.isManaged(project.dir)) {
      _showLibrarySnackBar(context, 'Source Version History is available only to the Owner.', tone: AppPopupTone.warning);
      return;
    }
    final versions = await _projectVersionStore.listVersions(project.dir);
    if (!mounted) return;

    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black.withValues(alpha: 0.58),
      isScrollControlled: true,
      builder: (sheetContext) {
        final bottomInset = MediaQuery.of(sheetContext).viewInsets.bottom;
        return SafeArea(
          top: false,
          child: Padding(
            padding: EdgeInsets.fromLTRB(16, 0, 16, 18 + bottomInset),
            child: Align(
              alignment: Alignment.bottomCenter,
              child: ConstrainedBox(
                constraints: const BoxConstraints(
                  maxWidth: 520,
                  maxHeight: 560,
                ),
                child: MixroomFeedbackSurface(
                  radius: 24,
                  color: kMixroomFeedbackTint,
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 18),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          const Icon(
                            Icons.history_rounded,
                            color: Color(0xFFA4C2FF),
                            size: 22,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              L10n.translate(sheetContext, 'Version History'),
                              style: const TextStyle(
                                fontFamily: 'Pretendard',
                                color: Colors.white,
                                fontSize: 18,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          MixroomShellRoundButton(
                            size: 34,
                            iconExtent: 18,
                            liquidGlass: true,
                            fillColor: _kProjectLibraryControlGlassTint,
                            icon: const Icon(
                              Icons.close_rounded,
                              color: Colors.white,
                              size: 20,
                            ),
                            onTap: () => Navigator.of(sheetContext).pop(),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      Flexible(
                        child: versions.isEmpty
                            ? Padding(
                                padding: const EdgeInsets.symmetric(
                                  vertical: 24,
                                ),
                                child: Text(
                                  L10n.translate(
                                    sheetContext,
                                    'No versions yet.',
                                  ),
                                  textAlign: TextAlign.center,
                                  style: kMixroomFeedbackBodyStyle,
                                ),
                              )
                            : ListView.separated(
                                shrinkWrap: true,
                                itemCount: versions.length + 1,
                                separatorBuilder: (_, __) =>
                                    const SizedBox(height: 8),
                                itemBuilder: (context, index) {
                                  if (index == 0) {
                                    return _ProjectVersionHistoryRow(
                                      title: L10n.translate(
                                        sheetContext,
                                        'Current',
                                      ),
                                      subtitle:
                                          '${L10n.translate(sheetContext, 'Current project')} • ${_formatCurrentProjectTimestamp(project)}',
                                      actionLabel: L10n.translate(
                                        sheetContext,
                                        'Current',
                                      ),
                                      onAction: null,
                                    );
                                  }
                                  final version = versions[index - 1];
                                  return _ProjectVersionHistoryRow(
                                    title: _formatProjectVersionTimestamp(
                                      version.createdAt,
                                    ),
                                    subtitle:
                                        '${_formatProjectVersionReason(version.reason)} • ${_formatBytes(version.sizeBytes)}',
                                    actionLabel: L10n.translate(
                                      sheetContext,
                                      'Restore Copy',
                                    ),
                                    onAction: () {
                                      Navigator.of(sheetContext).pop();
                                      unawaited(
                                        _restoreProjectVersion(
                                          project,
                                          version,
                                        ),
                                      );
                                    },
                                  );
                                },
                              ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Future<void> _restoreProjectVersion(
    ProjectMeta project,
    ProjectVersionEntry version,
  ) async {
    if (!await ProjectManager.canCreateNew(maxProjects: _localProjectLimit())) {
      if (!mounted) return;
      _showProjectLimitDialog();
      return;
    }
    if (!mounted) return;
    showLoadingDialog(
      context,
      message: L10n.translate(context, 'Restoring version…'),
    );
    CloudDownloadOperation? commentsOperation;
    try {
      final auth = context.read<AuthService>();
      if (auth.isSignedIn && _hasCloudReference(project)) {
        commentsOperation = CloudDownloadOperation(auth);
      }
      final snapshot = commentsOperation == null
          ? null
          : await _portableCommentsSnapshot(project.dir, commentsOperation);
      await _projectVersionStore.restoreVersionAsCopy(
        projectDir: project.dir,
        versionId: version.id,
        commentsSnapshot: snapshot,
      );
      if (!mounted) return;
      if (Navigator.of(context).canPop()) {
        Navigator.of(context).pop();
      }
      await _refresh(showBlockingLoader: false);
      if (!mounted) return;
      _showLibrarySnackBar(
        context,
        L10n.translate(context, 'Restored project copy created.'),
      );
    } catch (error) {
      if (!mounted) return;
      if (Navigator.of(context).canPop()) {
        Navigator.of(context).pop();
      }
      _showLibrarySnackBar(
        context,
        '${L10n.translate(context, 'Restore failed')}: $error',
        tone: AppPopupTone.error,
      );
    } finally {
      commentsOperation?.dispose();
    }
  }

  Color? _projectTileOverlayColor(Set<WidgetState> states) {
    if (states.contains(WidgetState.pressed)) {
      return Colors.white.withValues(alpha: 0.14);
    }
    if (states.contains(WidgetState.hovered)) {
      return Colors.white.withValues(alpha: 0.08);
    }
    if (states.contains(WidgetState.focused)) {
      return Colors.white.withValues(alpha: 0.10);
    }
    return Colors.transparent;
  }

  String _familyMemberLabel(ProjectMeta member) {
    if (projectIsFrozenMix(member)) {
      final label = ProjectManager.frozenMixLabel(member.name);
      final translated = L10n.translate(context, 'Frozen mix');
      // Keep the number when the copy is "Frozen mix 2", "Frozen mix 3", ...
      return label.replaceFirst(ProjectManager.frozenMixSuffix, translated);
    }
    return L10n.translate(context, 'Original');
  }

  Widget _buildOnDeviceFamilyTile({
    required ProjectFamilyGroup group,
    required bool compact,
  }) {
    final project = group.displayProject;
    final expandable = group.canExpand;
    final expanded = expandable && _isFamilyExpanded(group);
    final selected = _isFamilySelected(group);
    final cloud = _cloudProjectForLocal(project);
    final cloudLinked =
        cloud != null || (project.cloudProjectId ?? '').trim().isNotEmpty;
    final cloudInFlight = _localCloudSyncInFlight(project, cloud);
    final managed = SharedCloudCachePaths.isManaged(project.dir);
    final recipientRole = _recipientDisplayRoles[project.dir.path];
    final cloudStatus = _localCloudStatus(project, cloud, syncInProgress: cloudInFlight);
    final showLocation = _availableCloudDestinations(context.read<EntitlementService>()).length > 1;
    final cloudLocation = (_finalNavigationEnabled
        ? showLocation || (project.cloudWorkspaceId ?? '').isNotEmpty
        : cloudLinked) ? _localCloudLocationLabel(project, cloud) : null;
    final lastOpenedSubtitle = managed
        ? ''
        : '${L10n.translate(context, 'Last opened')} : ${_formatLastOpened(project.lastOpenedAt)}';
    final tileStatus = managed || cloudStatus.statusLabel == ''
        ? null
        : _ProjectTileStatus(
            label: cloudStatus.statusLabel,
            icon: cloudStatus.icon,
            color: cloudStatus.color.withValues(alpha: 0.88),
            onTap: _projectCloudRecoveryAction(project),
          );
    final accessibilitySubtitle = <String>[
      if (lastOpenedSubtitle.isNotEmpty) lastOpenedSubtitle,
      if (tileStatus != null) L10n.cloudProjectMessage(context, tileStatus.label),
      if (cloudLocation != null && cloudLocation.isNotEmpty) cloudLocation,
    ].join(' • ');
    final keyToken = _projectActionKeyToken(
      '${project.name}_${project.projectId}',
    );
    final reduceMotion = MediaQuery.of(context).disableAnimations;
    final expandDuration = reduceMotion
        ? Duration.zero
        : const Duration(milliseconds: 200);

    void handleTileTap() {
      if (_selectionMode) {
        _toggleFamilySelection(group);
        return;
      }
      if (expandable) {
        _toggleFamilyExpansion(group);
        return;
      }
      _openProject(project.dir);
    }

    return ProjectContextMenuRegion(child: Semantics(
      identifier: 'device_project_${project.projectId}',
      button: true,
      enabled: true,
      label: L10n.translateWithParams(context, "Open project {name}, {accessibilitySubtitle}", {"name": (project.name).toString(), "accessibilitySubtitle": (accessibilitySubtitle).toString()}),
      child: ExcludeSemantics(
        child: Material(
          color: Colors.transparent,
          borderRadius: BorderRadius.circular(24),
          clipBehavior: Clip.none,
          child: InkWell(
            borderRadius: BorderRadius.circular(24),
            onLongPress: () => _toggleFamilySelection(group),
            onTap: handleTileTap,
            splashFactory: InkRipple.splashFactory,
            splashColor: Colors.white.withValues(alpha: 0.12),
            highlightColor: Colors.white.withValues(alpha: 0.04),
            overlayColor: WidgetStateProperty.resolveWith<Color?>(
              _projectTileOverlayColor,
            ),
            child: _ProjectTileGlassSurface(
              padding: _kProjectTilePadding,
              color: selected
                  ? _kProjectLibrarySelectedGlassTint
                  : _kProjectLibraryGlassTint,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            _ProjectTileHeader(
                              title: project.name,
                              status: tileStatus,
                            ),
                            const SizedBox(height: 4),
                            Container(
                              height: 1,
                              color: Colors.white.withValues(alpha: 0.20),
                            ),
                            const SizedBox(height: 4),
                            if (managed) ...[
                              _ProjectOwnershipRow(
                                owner: _recipientOwnerNames[project.dir.path] ?? L10n.translate(context, 'project owner'),
                                editor: recipientRole == 'editor'),
                            ],
                            if (!managed)
                              _ProjectTileMetadata(
                                primary: lastOpenedSubtitle,
                                trailing: cloudLocation,
                                preserveTrailing: _finalNavigationEnabled,
                              ),
                            if (managed && recipientRole == 'editor') ...[
                              const SizedBox(height: 4),
                              Text(cloudInFlight ? L10n.translate(context, "Saving to cloud…") : L10n.cloudProjectMessage(context, _recipientSaveStates[project.dir.path] ?? 'Device sync needs recovery'),
                                style: const TextStyle(fontFamily: 'Pretendard', color: Colors.white70, fontSize: 12)),
                            ],
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      if (_selectionMode)
                        Padding(
                          padding: const EdgeInsets.only(top: 5),
                          child: SizedBox(
                            width: 40,
                            height: 40,
                            child: Center(
                              child: SvgPicture.asset(
                                selected
                                    ? _kProjectTileSelectedAsset
                                    : _kProjectTileUnselectedAsset,
                                width: 23,
                                height: 23,
                              ),
                            ),
                          ),
                        )
                      else
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (expandable)
                              MixroomShellRoundButton(
                                size: 40,
                                iconExtent: 18,
                                liquidGlass: true,
                                fillColor: _kProjectLibraryControlGlassTint,
                                icon: AnimatedRotation(
                                  turns: expanded ? 0.5 : 0,
                                  duration: expandDuration,
                                  child: const Icon(
                                    Icons.expand_more_rounded,
                                    color: Colors.white,
                                    size: 22,
                                  ),
                                ),
                                onTap: () => _toggleFamilyExpansion(group),
                              ),
                            if (!expanded) ...[
                              if (expandable) const SizedBox(width: 6),
                              _buildProjectTrailingActions(
                                context: context,
                                project: project,
                                keyToken: keyToken,
                                compact: compact,
                              ),
                            ],
                          ],
                        ),
                    ],
                  ),
                  AnimatedSize(
                    duration: expandDuration,
                    curve: Curves.easeOutCubic,
                    alignment: Alignment.topCenter,
                    child: expanded
                        ? Column(
                            children: [
                              for (final member in group.members)
                                _buildFamilyMemberRow(
                                  member: member,
                                  compact: compact,
                                ),
                            ],
                          )
                        : const SizedBox.shrink(),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    ));
  }

  Widget _buildFamilyMemberRow({
    required ProjectMeta member,
    required bool compact,
  }) {
    // A Frozen mix is a snapshot, so the time it was made tells copies apart.
    // The original keeps showing when it was last opened.
    final subtitle = projectIsFrozenMix(member)
        ? '${L10n.translate(context, 'Created')} : ${_formatLastOpened(member.createdAt)}'
        : '${L10n.translate(context, 'Last opened')} : ${_formatLastOpened(member.lastOpenedAt)}';
    final keyToken = _projectActionKeyToken(
      '${member.name}_${member.projectId}_member',
    );
    return ProjectContextMenuRegion(child: Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(16),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: ValueKey('device_member_${member.projectId}'),
          onTap: () {
            if (_selectionMode) {
              _toggleSelection(member);
              return;
            }
            _openProject(member.dir);
          },
          splashFactory: InkRipple.splashFactory,
          splashColor: Colors.white.withValues(alpha: 0.12),
          highlightColor: Colors.white.withValues(alpha: 0.04),
          overlayColor: WidgetStateProperty.resolveWith<Color?>(
            _projectTileOverlayColor,
          ),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(8, 8, 0, 8),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _familyMemberLabel(member),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontFamily: 'Pretendard',
                          color: Color(0xFFF4F4F4),
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          height: 20 / 14,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        L10n.cloudProjectMessage(context, subtitle),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontFamily: 'Pretendard',
                          color: Colors.white.withValues(alpha: 0.62),
                          fontSize: 11,
                          height: 17 / 11,
                        ),
                      ),
                    ],
                  ),
                ),
                if (!_selectionMode)
                  _buildProjectTrailingActions(
                    context: context,
                    project: member,
                    keyToken: keyToken,
                    compact: compact,
                  ),
              ],
            ),
          ),
        ),
      ),
    ));
  }

  Widget _buildProjectTrailingActions({
    required BuildContext context,
    required ProjectMeta project,
    required String keyToken,
    required bool compact,
  }) {
    final anchorKey = GlobalObjectKey('project_actions_$keyToken');
    return _buildProjectItemMenu(key: anchorKey, project: project);
  }

  void _showProjectLimitDialog() {
    final limit = _localProjectLimit();
    if (limit == SubscriptionLimits.freeLocalProjects) {
      unawaited(
        showAppUpgradeDialog(
          context: context,
          title: 'Upgrade for more projects',
          message: 'Free includes 10 local projects. Export or delete one, or upgrade for more.',
          icon: Icons.folder_off_outlined,
          onUpgrade: widget.onUpgradeRequested,
        ),
      );
      return;
    }
    showAppMessageDialog(
      context: context,
      title: L10n.translate(context, 'Project limit reached'),
      message: L10n.translate(
        context,
        'Delete a project to create or import a new one.',
      ),
      buttonLabel: L10n.translate(context, 'OK'),
      icon: Icons.folder_off_outlined,
    );
  }

  int _localProjectLimit() {
    final entitlementService = context.read<EntitlementService>();
    return SubscriptionLimits.localProjectLimitForService(
      isEnforcementEnabled: entitlementService.isEnforcementEnabled,
      entitlement: entitlementService.entitlement,
    );
  }

  Widget _buildCloudStoragePanel({bool locationsOnly = false}) {
    final entitlement = context.read<EntitlementService>();
    final destinations = _availableCloudDestinations(entitlement);
    final personalOnly = !entitlement.isLoadingCloudLocations &&
        !entitlement.hasCloudLocationError &&
        destinations.length == 1 &&
        _projects.every((project) => (project.cloudWorkspaceId ?? '').isEmpty) &&
        _cloudProjects.every((project) => project.workspaceId.isEmpty);
    final selectedDestination = locationsOnly && personalOnly
        ? destinations.single
        : locationsOnly
        ? [const CloudProjectLocation.all(), ...destinations].firstWhere(
            (item) => item.workspaceId == _projectLocationFilter,
            orElse: () => const CloudProjectLocation.all())
        : _selectedCloudDestination(entitlement);
    final locationSelectorKey = GlobalObjectKey(
      locationsOnly ? 'library_location_selector' : 'cloud_location_selector_${selectedDestination.workspaceId}',
    );
    final storageDetails = <String>[
      if (_cloudStorageDetailLabel() != null) _cloudStorageDetailLabel()!,
      if (_cloudProjectCountDetailLabel() != null)
        _cloudProjectCountDetailLabel()!,
    ].join(' • ');
    Widget buildLocationControl() {
      if (locationsOnly && personalOnly) {
        return Row(
          children: [
            const Icon(Icons.person_rounded, color: Color(0xFFA4C2FF), size: 16),
            const SizedBox(width: 8),
            Text(
              _localizedCloudDestinationLabel(selectedDestination),
              style: const TextStyle(
                fontFamily: 'Pretendard',
                fontSize: 12,
                color: Colors.white,
              ),
            ),
          ],
        );
      }
      return Row(
        children: [
          const Icon(Icons.storage_rounded, color: Color(0xFFA4C2FF), size: 16),
          const SizedBox(width: 8),
          Text(
            L10n.translate(context, locationsOnly ? 'Location' : 'Cloud Location'),
            style: TextStyle(
              fontFamily: 'Pretendard',
              color: Colors.white.withValues(alpha: 0.78),
              fontSize: 12,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Material(
              key: locationSelectorKey,
              color: Colors.transparent,
              child: InkWell(
                borderRadius: BorderRadius.circular(12),
                onTap: () => unawaited(
                  _showCloudLocationSelector(
                    destinations,
                    anchorKey: locationSelectorKey,
                    forLibrary: locationsOnly,
                  ),
                ),
                child: Container(
                  height: 34,
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: Colors.white.withValues(alpha: 0.10),
                    ),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          _localizedCloudDestinationLabel(selectedDestination),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontFamily: 'Pretendard',
                            color: Colors.white,
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Icon(
                        Icons.keyboard_arrow_down_rounded,
                        color: Colors.white.withValues(alpha: 0.72),
                        size: 18,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          if (selectedDestination.readOnlyExplanation != null)
            Padding(
              padding: const EdgeInsets.only(left: 4),
              child: CloudProjectLocationHelp(location: selectedDestination),
            ),
        ],
      );
    }

    if (locationsOnly) {
      final usage =
          selectedDestination.workspaceId == CloudProjectLocation.allWorkspaceId
          ? null
          : _cloudStorageDetailLabel(selectedDestination);
      final fraction = _cloudStorageUsageFraction(selectedDestination);
      final count = _cloudProjectCountDetailLabel(selectedDestination);
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          buildLocationControl(),
          CloudProjectLocationDiscoveryStatus(entitlement: entitlement),
          if (usage != null) ...[
            const SizedBox(height: 7),
            Text(
              [usage, if (count != null) count].join(' • '),
              key: const ValueKey('library_storage_usage'),
              style: const TextStyle(
                fontFamily: 'Pretendard',
                fontSize: 11,
                color: Colors.white70,
              ),
            ),
            if (fraction != null) ...[
              const SizedBox(height: 6),
              ClipRRect(
                borderRadius: BorderRadius.circular(99),
                child: LinearProgressIndicator(
                  value: fraction,
                  minHeight: 4,
                  backgroundColor: Colors.white.withValues(alpha: 0.18),
                  valueColor: AlwaysStoppedAnimation(
                    _cloudStorageUsageColor(selectedDestination),
                  ),
                ),
              ),
            ],
          ],
        ],
      );
    }
    return MixroomShellSurface(
      radius: 20,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      liquidGlass: true,
      color: _kProjectLibraryControlGlassTint,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              const Icon(
                Icons.cloud_queue_rounded,
                color: Color(0xFFA4C2FF),
                size: 18,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _cloudStorageTitleLabel(),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontFamily: 'Pretendard',
                        color: Color(0xFFF4F4F4),
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    if (storageDetails.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(
                        storageDetails,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontFamily: 'Pretendard',
                          color: Colors.white.withValues(alpha: 0.72),
                          fontSize: 11,
                        ),
                      ),
                    ],
                    if (_cloudStorageUsageFraction() != null) ...[
                      const SizedBox(height: 9),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(99),
                        child: SizedBox(
                          height: 5,
                          child: LinearProgressIndicator(
                            value: _cloudStorageUsageFraction()!,
                            minHeight: 5,
                            backgroundColor: Colors.white.withValues(
                              alpha: 0.18,
                            ),
                            valueColor: AlwaysStoppedAnimation<Color>(
                              _cloudStorageUsageColor(),
                            ),
                          ),
                        ),
                      ),
                    ],
                    if ((_cloudError ?? '').isNotEmpty) ...[
                      const SizedBox(height: 3),
                      Text(
                        L10n.cloudProjectMessage(context, _cloudError!),
                        // Recovery instructions must remain readable on phones
                        // and at larger text scales, not end in an ellipsis.
                        softWrap: true,
                        style: TextStyle(
                          fontFamily: 'Pretendard',
                          color: Colors.white.withValues(alpha: 0.68),
                          fontSize: 11,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              SizedBox(
                width: 36,
                height: 36,
                child: Center(
                  child: _cloudLoading
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : IconButton(
                          onPressed: _refresh,
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints.tightFor(
                            width: 36,
                            height: 36,
                          ),
                          icon: const Icon(
                            Icons.refresh_rounded,
                            color: Colors.white,
                            size: 20,
                          ),
                          tooltip: L10n.translate(context, 'Refresh'),
                        ),
                ),
              ),
            ],
          ),
          if (destinations.length > 1) ...[
            const SizedBox(height: 10),
            buildLocationControl(),
          ],
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) => _buildLibrary(context, constraints.maxWidth),
  );

  Widget _buildLibrary(BuildContext context, double availableWidth) {
    context.watch<AuthService>();
    final entitlement = context.watch<EntitlementService>();
    final cloudProjectsEnabled = entitlement.areCloudProjectsEnabled;
    final visibleLibraryTabs = _visibleLibraryTabs;
    final compactTabLabels = _finalNavigationEnabled && availableWidth < 600;
    final selectedLibraryTab = visibleLibraryTabs.contains(_libraryTab)
        ? _libraryTab
        : visibleLibraryTabs.first;
    if (selectedLibraryTab != _libraryTab) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _setLibraryTab(selectedLibraryTab);
      });
    }
    final canCreate = _projects.length < _localProjectLimit();
    final hasSearchQuery = _searchController.text.trim().isNotEmpty;
    final searchFocused = _searchFocusNode.hasFocus;
    final reduceSelectionMotion = MediaQuery.disableAnimationsOf(context);
    final showSearchClear = searchFocused || hasSearchQuery;
    final keyboardInset = MediaQuery.viewInsetsOf(context).bottom;
    final useSideRail = mixroomUsesSideRailNavigation(context);
    final useDesktopProjectToolsSizing =
        Platform.isMacOS || Platform.isWindows || Platform.isLinux;
    final projectToolsMenuWidth = useDesktopProjectToolsSizing ? 216.0 : 194.0;
    final projectToolsMenuRadius = useDesktopProjectToolsSizing ? 28.0 : 24.0;
    final projectToolsItemHeight = useDesktopProjectToolsSizing ? 38.0 : 32.0;
    final projectToolsIconSize = useDesktopProjectToolsSizing ? 18.0 : 16.0;
    final projectToolsTextStyle = TextStyle(
      fontFamily: 'Pretendard',
      color: const Color(0xFFF4F4F4),
      fontSize: useDesktopProjectToolsSizing ? 14 : 12,
      fontWeight: FontWeight.w400,
      height: useDesktopProjectToolsSizing ? 18 / 14 : 15 / 12,
    );
    final dockOverlayBottom = useSideRail
        ? 0.0
        : mixroomShellDockBottomInset(context) + kMixroomMainDockHeight;
    final floatingControlsBottom = dockOverlayBottom + (useSideRail ? 28 : 14);
    final searchLineHeight = 22.0 * math.max(1.0, MediaQuery.textScalerOf(context).scale(15) / 15);
    final floatingControlsHeight = searchLineHeight + 26;
    const floatingControlsGap = 16.0;
    final pageMaxWidth = useSideRail ? 940.0 : 980.0;
    final pageHorizontalPadding = useSideRail
        ? _kProjectLibrarySideRailInset
        : 16.0;
    var minimumSegmentWidth = 130.0;
    for (final tab in visibleLibraryTabs) {
      final text = TextPainter(text: TextSpan(text: _libraryTabTitle(tab),
        style: const TextStyle(fontFamily: 'Pretendard', fontSize: 14, fontWeight: FontWeight.w600)),
        textScaler: MediaQuery.textScalerOf(context), textDirection: Directionality.of(context))..layout();
      minimumSegmentWidth = math.max(minimumSegmentWidth, text.width + 28);
      text.dispose();
    }
    final headerWidth = math.min(pageMaxWidth, availableWidth - MediaQuery.paddingOf(context).horizontal) -
        2 * (pageHorizontalPadding + _kProjectLibraryPageHorizontalGutter);
    final compactLibraryHeader = _finalNavigationEnabled &&
        (availableWidth < 600 || visibleLibraryTabs.length * minimumSegmentWidth > headerWidth - 116);
    final pageTopPadding = useSideRail ? 14.0 : 14.0;
    final searchBarBottom = searchFocused && keyboardInset > 0
        ? keyboardInset + 14
        : floatingControlsBottom;
    final libraryPageCount = visibleLibraryTabs.length;
    return Scaffold(
      key: _projectsScreenKey,
      resizeToAvoidBottomInset: false,
      backgroundColor: Colors.transparent,
      body: Stack(
        children: [
          if (widget.showBackground)
            const Positioned.fill(child: MixroomFigmaHomeBackground()),
          SafeArea(
            bottom: false,
            child: AppResponsiveBody(
              maxWidth: pageMaxWidth,
              expandToHeight: true,
              padding: EdgeInsets.fromLTRB(
                pageHorizontalPadding,
                pageTopPadding,
                pageHorizontalPadding,
                widget.demoOnly ? 0 : floatingControlsBottom,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (widget.demoOnly)
                    Row(
                      children: [
                        Semantics(
                          button: true,
                          label: _demoTileView ? L10n.translate(context, "Show demo projects as a list") : L10n.translate(context, "Show demo project thumbnails"),
                          child: MixroomShellRoundButton(
                            key: const ValueKey('demo_view_toggle'),
                            size: 44,
                            liquidGlass: true,
                            fillColor: _kProjectLibraryControlGlassTint,
                            icon: AnimatedSwitcher(
                              duration: reduceSelectionMotion
                                  ? Duration.zero
                                  : const Duration(milliseconds: 180),
                              child: Icon(
                                _demoTileView
                                    ? Icons.view_list_rounded
                                    : Icons.grid_view_rounded,
                                key: ValueKey<bool>(_demoTileView),
                                color: const Color(0xFFF4F4F4),
                                size: 23,
                              ),
                            ),
                            onTap: () {
                              setState(() {
                                _demoTileView = !_demoTileView;
                                if (_demoTileView) {
                                  _selectionModePinned = false;
                                  _selectedBundledDemoAssetPaths.clear();
                                }
                              });
                            },
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                L10n.translate(context, 'Demo Projects'),
                                textAlign: TextAlign.center,
                                style: const TextStyle(
                                  fontFamily: 'Pretendard',
                                  color: Color(0xFFF4F4F4),
                                  fontSize: 21,
                                  fontWeight: FontWeight.w700,
                                  height: 25 / 21,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                L10n.translate(
                                  context,
                                  'Prepared by Mixroom for you',
                                ),
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  fontFamily: 'Pretendard',
                                  color: Colors.white.withValues(alpha: 0.58),
                                  fontSize: 12,
                                  fontWeight: FontWeight.w400,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 10),
                        const SizedBox(width: 44, height: 44),
                      ],
                    )
                  else
                    Padding(
                      padding: EdgeInsets.symmetric(
                        horizontal: compactLibraryHeader ? 0 : _kProjectLibraryPageHorizontalGutter,
                      ),
                      // The toolbar (including the morphing sort menu) is app
                      // content, not native titlebar drag space.
                      child: EditorWindowDragExclusion(
                        child: _buildLibraryHeader(
                          compact: compactLibraryHeader,
                          leading: MixroomGlassMenuHost(
                            builder: (context, controller, reduceMotion) => GlassMenu(
                              controller: controller,
                              interactionScale: reduceMotion ? 1 : 1.02,
                              stretch: reduceMotion ? 0 : 0.5,
                              menuWidth: projectToolsMenuWidth,
                              menuBorderRadius: projectToolsMenuRadius,
                              menuAlignment: GlassMenuAlignment.topLeft,
                              autoAdjustToScreen: true,
                              menuPadding: const EdgeInsets.all(12),
                              settings: _kProjectToolsMenuGlassSettings,
                              triggerBuilder: (context, toggleMenu) => Semantics(
                                button: true,
                                label: L10n.translate(context, 'Project options'),
                                child: MixroomShellRoundButton(
                                  key: const ValueKey('project-tools-button'),
                                  assetPath: kMixroomShellFilterAsset,
                                  size: 48,
                                  icon: SvgPicture.asset(
                                    kMixroomShellFilterAsset,
                                    width: 18,
                                    height: 12,
                                  ),
                                  liquidGlass: true,
                                  fillColor: _kProjectLibraryControlGlassTint,
                                  onTap: toggleMenu,
                                ),
                              ),
                              items: [
                                GlassMenuItem(
                                  key: const ValueKey('project-sort-recent'),
                                  title: L10n.translate(context, 'Sort by recent'),
                                  icon: SvgPicture.asset(
                                    _kProjectSortRecentAsset,
                                    width: projectToolsIconSize,
                                    height: projectToolsIconSize,
                                  ),
                                  height: projectToolsItemHeight,
                                  iconSize: projectToolsIconSize,
                                  iconColor: const Color(0xFFF4F4F4),
                                  titleStyle: projectToolsTextStyle,
                                  onTap: () => setState(() => _sortMode = _ProjectSortMode.recent),
                                ),
                                GlassMenuItem(
                                  key: const ValueKey('project-sort-alphabetical'),
                                  title: L10n.translate(context, 'Sort alphabetically'),
                                  icon: SvgPicture.asset(
                                    _kProjectSortAlphabeticalAsset,
                                    width: projectToolsIconSize,
                                    height: projectToolsIconSize * 17.2308 / 16,
                                  ),
                                  height: projectToolsItemHeight,
                                  iconSize: projectToolsIconSize,
                                  iconColor: const Color(0xFFF4F4F4),
                                  titleStyle: projectToolsTextStyle,
                                  onTap: () =>
                                      setState(() => _sortMode = _ProjectSortMode.alphabetical),
                                ),
                                if (_libraryTab != _ProjectLibraryTab.sharedWithMe &&
                                    _libraryTab != _ProjectLibraryTab.recent)
                                  GlassMenuItem(
                                    key: const ValueKey('project-select-all'),
                                    title: L10n.translate(
                                      context,
                                      _allVisibleProjectsSelected() ? 'Clear selection' : 'Select all',
                                    ),
                                    icon: SvgPicture.asset(
                                      _kProjectSelectAllAsset,
                                      width: projectToolsIconSize,
                                      height: projectToolsIconSize,
                                    ),
                                    height: projectToolsItemHeight,
                                    iconSize: projectToolsIconSize,
                                    iconColor: const Color(0xFFF4F4F4),
                                    titleStyle: projectToolsTextStyle,
                                    onTap: _allVisibleProjectsSelected()
                                        ? _clearSelection
                                        : _selectAllVisible,
                                  ),
                              ],
                            ),
                          ),
                          tabs: LayoutBuilder(
                            builder: (context, constraints) {
                              final control = MixroomShellSegmentedControl<int>(
                                value: selectedLibraryTab.index,
                                options: visibleLibraryTabs.map((tab) => tab.index).toList(),
                                labelBuilder: (value) =>
                                    _libraryTabTitle(_ProjectLibraryTab.values[value], compact: compactTabLabels),
                                onChanged: (value) => _setLibraryTab(_ProjectLibraryTab.values[value]),
                                liquidGlass: true,
                                fitLabels: _finalNavigationEnabled,
                              );
                              if (_finalNavigationEnabled) {
                                return SizedBox(
                                  key: const ValueKey('library_navigation_tabs'),
                                  width: constraints.maxWidth,
                                  child: control,
                                );
                              }
                              final stripWidth = _finalNavigationEnabled || _sharingEntryEnabled
                                  ? math.max(constraints.maxWidth, visibleLibraryTabs.length * minimumSegmentWidth)
                                  : constraints.maxWidth;
                              final layout = '$selectedLibraryTab/$stripWidth/${constraints.maxWidth}';
                              if (_libraryTabsLayout != layout) {
                                _libraryTabsLayout = layout;
                                WidgetsBinding.instance.addPostFrameCallback((_) {
                                  if (!mounted ||
                                      !_libraryTabsScrollController.hasClients ||
                                      _libraryTabsLayout != layout) {
                                    return;
                                  }
                                  final center =
                                      (visibleLibraryTabs.indexOf(selectedLibraryTab) + .5) *
                                      stripWidth /
                                      visibleLibraryTabs.length;
                                  _libraryTabsScrollController.jumpTo(
                                    (center - constraints.maxWidth / 2).clamp(
                                      0.0,
                                      _libraryTabsScrollController.position.maxScrollExtent,
                                    ),
                                  );
                                });
                              }
                              return ClipRRect(
                                key: const ValueKey('library_navigation_tabs'),
                                borderRadius: BorderRadius.circular(24),
                                child: SingleChildScrollView(
                                  controller: _libraryTabsScrollController,
                                  scrollDirection: Axis.horizontal,
                                  child: SizedBox(width: stripWidth, child: control),
                                ),
                              );
                            },
                          ),
                          trailing:
                              (_libraryTab == _ProjectLibraryTab.sharedWithMe ||
                                  _libraryTab == _ProjectLibraryTab.recent)
                              ? MixroomShellRoundButton(
                                  key: ValueKey(
                                    _libraryTab == _ProjectLibraryTab.recent
                                        ? 'recent_projects_refresh'
                                        : 'shared_projects_refresh',
                                  ),
                                  liquidGlass: true,
                                  fillColor: _kProjectLibraryControlGlassTint,
                                  icon: const Icon(Icons.refresh_rounded, color: Colors.white),
                                  onTap: _libraryTab == _ProjectLibraryTab.recent
                                      ? () => _refresh()
                                      : _sharedLoading
                                      ? null
                                      : () => _refreshSharedProjects(),
                                )
                              : TooltipVisibility(
                                  visible: false,
                                  child: Semantics(
                                    tooltip: L10n.translate(
                                      context,
                                      _selectionMode ? 'Cancel' : 'Select',
                                    ),
                                    child: Tooltip(
                                      message: L10n.translate(
                                        context,
                                        _selectionMode ? 'Cancel' : 'Select',
                                      ),
                                      child: TweenAnimationBuilder<Color?>(
                                        tween: ColorTween(
                                          end: _selectionMode
                                              ? const Color.fromRGBO(244, 244, 244, 0.60)
                                              : const Color.fromRGBO(244, 244, 244, 0.20),
                                        ),
                                        duration: reduceSelectionMotion
                                            ? Duration.zero
                                            : const Duration(milliseconds: 180),
                                        curve: Curves.easeOutCubic,
                                        builder: (context, fillColor, _) => DecoratedBox(
                                          position: DecorationPosition.foreground,
                                          decoration: BoxDecoration(
                                            shape: BoxShape.circle,
                                            border: Border.all(
                                              color: _selectionMode
                                                  ? const Color.fromRGBO(244, 244, 244, 0.22)
                                                  : Colors.transparent,
                                              width: 0.8,
                                            ),
                                          ),
                                          child: MixroomShellRoundButton(
                                            key: ValueKey(
                                              _selectionMode
                                                  ? 'projects_selection_cancel'
                                                  : 'projects_selection_toggle',
                                            ),
                                            size: 48,
                                            active: _selectionMode,
                                            liquidGlass: true,
                                            fillColor: fillColor,
                                            icon: AnimatedSwitcher(
                                              duration: reduceSelectionMotion
                                                  ? Duration.zero
                                                  : const Duration(milliseconds: 180),
                                              switchInCurve: Curves.easeOutCubic,
                                              switchOutCurve: Curves.easeInCubic,
                                              transitionBuilder: (child, animation) => FadeTransition(
                                                opacity: animation,
                                                child: ScaleTransition(
                                                  scale: Tween<double>(
                                                    begin: 0.88,
                                                    end: 1,
                                                  ).animate(animation),
                                                  child: child,
                                                ),
                                              ),
                                              child: _selectionMode
                                                  ? Transform.rotate(
                                                      key: const ValueKey('project-selection-cancel'),
                                                      angle: 0.7853981633974483,
                                                      child: SvgPicture.asset(
                                                        _kProjectSelectionCloseAsset,
                                                        width: 21.7993,
                                                        height: 21.7993,
                                                      ),
                                                    )
                                                  : SvgPicture.asset(
                                                      _kProjectSelectionCheckAsset,
                                                      key: const ValueKey('project-selection-enter'),
                                                      width: 20,
                                                      height: 15,
                                                    ),
                                            ),
                                            onTap: _toggleSelectionMode,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                        ),
                      ),
                    ),
                  AnimatedSwitcher(
                    duration: reduceSelectionMotion
                        ? Duration.zero
                        : const Duration(milliseconds: 200),
                    switchInCurve: Curves.easeOutCubic,
                    switchOutCurve: Curves.easeInCubic,
                    transitionBuilder: (child, animation) => SizeTransition(
                      sizeFactor: animation,
                      alignment: Alignment.topCenter,
                      child: FadeTransition(opacity: animation, child: child),
                    ),
                    child: _selectionMode
                        ? Padding(
                            key: const ValueKey('project-selection-actions'),
                            padding: const EdgeInsets.only(top: 20),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal:
                                    _kProjectLibraryPageHorizontalGutter,
                              ),
                              child: Row(
                                children: [
                                  Expanded(
                                    child: MixroomShellSurface(
                                      radius: 24,
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 23,
                                        vertical: 13,
                                      ),
                                      liquidGlass: true,
                                      color: _kProjectLibraryControlGlassTint,
                                      child: Text(
                                        L10n.translateWithParams(context, '{count} Projects', {'count': _selectedEntryCount.toString()}),
                                        style: const TextStyle(
                                          fontFamily: 'Pretendard',
                                          color: Color(0xFFF4F4F4),
                                          fontSize: 15,
                                          fontWeight: FontWeight.w400,
                                          height: 22 / 15,
                                        ),
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                  TooltipVisibility(visible: false, child: Semantics(tooltip: L10n.translate(context, 'Delete'), child: Tooltip(
                                    message: L10n.translate(context, 'Delete'),
                                    child: MixroomShellRoundButton(
                                      key: const ValueKey(
                                        'projects_selection_delete',
                                      ),
                                      assetPath: _kProjectSelectionTrashAsset,
                                      iconExtent: 18,
                                      liquidGlass: true,
                                      fillColor:
                                          _kProjectLibraryControlGlassTint,
                                      onTap: _selectedEntryCount == 0
                                          ? null
                                          : _deleteSelectedEntries,
                                    ),
                                  ))),
                                ],
                              ),
                            ),
                          )
                        : const SizedBox.shrink(
                            key: ValueKey('project-selection-actions-hidden'),
                          ),
                  ),
                  Expanded(
                    child: PageView.builder(
                      controller: _libraryPageController,
                      physics: widget.demoOnly || (!_finalNavigationEnabled && !cloudProjectsEnabled)
                          ? const NeverScrollableScrollPhysics()
                          : cloudProjectsEnabled || _finalNavigationEnabled
                          ? const _ProjectLibraryPageScrollPhysics()
                          : const NeverScrollableScrollPhysics(),
                      itemCount: libraryPageCount,
                      onPageChanged: _handleLibraryPageChanged,
                      itemBuilder: (context, pageIndex) {
                        final pageTab = visibleLibraryTabs[pageIndex];
                        final tab = pageTab == _ProjectLibraryTab.browse ? _browseSource : pageTab;
                        final visibleEntries = _visibleEntriesForTab(tab);
                        Widget tabBody = tab == _ProjectLibraryTab.recent
                            ? _buildRecentBody(floatingControlsHeight + floatingControlsGap)
                            : tab == _ProjectLibraryTab.sharedWithMe
                            ? _buildSharedProjectsBody(
                                floatingControlsHeight + floatingControlsGap,
                              )
                            : _loading
                            ? const Center(child: CircularProgressIndicator())
                            : (_loadError ?? '').trim().isNotEmpty
                            ? Center(
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 24,
                                  ),
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      const Icon(
                                        Icons.folder_off_rounded,
                                        color: Colors.white54,
                                        size: 36,
                                      ),
                                      const SizedBox(height: 12),
                                      Text(
                                        L10n.translate(
                                          context,
                                          'Could not load projects.',
                                        ),
                                        style: const TextStyle(
                                          color: Colors.white,
                                          fontSize: 16,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                      const SizedBox(height: 8),
                                      Text(
                                        L10n.translate(context, _loadError!),
                                        textAlign: TextAlign.center,
                                        style: const TextStyle(
                                          color: Colors.white70,
                                          fontSize: 13,
                                        ),
                                      ),
                                      const SizedBox(height: 14),
                                      ElevatedButton(
                                        onPressed: _refresh,
                                        child: Text(
                                          L10n.translate(context, 'Retry'),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              )
                            : visibleEntries.isEmpty
                            ? Center(
                                child: Text(
                                  L10n.translate(
                                    context,
                                    hasSearchQuery
                                        ? tab == _ProjectLibraryTab.cloudProjects && _cloudGroupSearchChecking
                                          ? 'Searching mixes…'
                                          : tab == _ProjectLibraryTab.cloudProjects && _cloudGroupSearchHasErrors
                                          ? 'Some mixes could not be searched.' : 'No matching projects.'
                                        : tab == _ProjectLibraryTab.yourProjects
                                        ? 'No saved projects yet.'
                                        : tab ==
                                              _ProjectLibraryTab.cloudProjects
                                        ? 'No cloud projects yet.'
                                        : 'No demo projects available.',
                                  ),
                                  style: const TextStyle(color: Colors.white70),
                                ),
                              )
                            : LayoutBuilder(
                                builder: (context, constraints) {
                                  final useCompactProjectMenus =
                                      constraints.maxWidth < 520;
                                  // Non-overlapping tiles can reuse one blur
                                  // input; floating controls stay outside.
                                  return BackdropGroup(child: ListView.separated(
                                    padding: EdgeInsets.only(
                                      bottom:
                                          floatingControlsHeight +
                                          floatingControlsGap,
                                    ),
                                    key: ValueKey<String>(
                                      'projects_list_${tab.name}',
                                    ),
                                    controller: _libraryScrollControllers[tab],
                                    itemCount: visibleEntries.length + (_sharingEntryEnabled && (tab == _ProjectLibraryTab.cloudProjects || (_finalNavigationEnabled && tab == _ProjectLibraryTab.yourProjects)) ? 1 : 0),
                                    separatorBuilder: (_, __) =>
                                        const SizedBox(height: 10),
                                    itemBuilder: (_, i) {
                                      if (i == visibleEntries.length) return _ownedGroupPageFooter();
                                      final entry = visibleEntries[i];
                                      if (entry.isBundledDemo) {
                                        final demo = entry.bundledDemo!;
                                        final selected = _isBundledDemoSelected(
                                          demo,
                                        );
                                        if (widget.demoOnly && _demoTileView) {
                                          return _DemoProjectTile(
                                            demo: demo,
                                            onTap: () =>
                                                _importBundledDemoAndOpen(demo),
                                          );
                                        }
                                        return Semantics(
                                          button: true,
                                          enabled: true,
                                          label:
                                              L10n.translateWithParams(context, "Open demo project {name}", {"name": (demo.name).toString()}),
                                          child: ExcludeSemantics(
                                            child: Material(
                                              color: Colors.transparent,
                                              borderRadius:
                                                  BorderRadius.circular(24),
                                              clipBehavior: Clip.none,
                                              child: InkWell(
                                                borderRadius:
                                                    BorderRadius.circular(24),
                                                onLongPress: () =>
                                                    _toggleBundledDemoSelection(
                                                      demo,
                                                    ),
                                                onTap: () {
                                                  if (_selectionMode) {
                                                    _toggleBundledDemoSelection(
                                                      demo,
                                                    );
                                                    return;
                                                  }
                                                  _importBundledDemoAndOpen(
                                                    demo,
                                                  );
                                                },
                                                splashFactory:
                                                    InkRipple.splashFactory,
                                                splashColor: Colors.white
                                                    .withValues(alpha: 0.12),
                                                highlightColor: Colors.white
                                                    .withValues(alpha: 0.04),
                                                overlayColor:
                                                    WidgetStateProperty.resolveWith<
                                                      Color?
                                                    >((states) {
                                                      if (states.contains(
                                                        WidgetState.pressed,
                                                      )) {
                                                        return Colors.white
                                                            .withValues(
                                                              alpha: 0.14,
                                                            );
                                                      }
                                                      if (states.contains(
                                                        WidgetState.hovered,
                                                      )) {
                                                        return Colors.white
                                                            .withValues(
                                                              alpha: 0.08,
                                                            );
                                                      }
                                                      if (states.contains(
                                                        WidgetState.focused,
                                                      )) {
                                                        return Colors.white
                                                            .withValues(
                                                              alpha: 0.10,
                                                            );
                                                      }
                                                      return Colors.transparent;
                                                    }),
                                                child: _ProjectTileGlassSurface(
                                                  padding: _kProjectTilePadding,
                                                  color: selected
                                                      ? _kProjectLibrarySelectedGlassTint
                                                      : _kProjectLibraryGlassTint,
                                                  child: Row(
                                                    crossAxisAlignment:
                                                        CrossAxisAlignment
                                                            .start,
                                                    children: [
                                                      Expanded(
                                                        child: Column(
                                                          crossAxisAlignment:
                                                              CrossAxisAlignment
                                                                  .start,
                                                          children: [
                                                            Text(
                                                              demo.name,
                                                              maxLines: 1,
                                                              overflow:
                                                                  TextOverflow
                                                                      .ellipsis,
                                                              style: const TextStyle(
                                                                fontFamily: 'Pretendard',
                                                                color: Color(
                                                                  0xFFF4F4F4,
                                                                ),
                                                                fontSize: 15,
                                                                fontWeight:
                                                                    FontWeight
                                                                        .w600,
                                                                height: 22 / 15,
                                                              ),
                                                            ),
                                                            const SizedBox(
                                                              height: 4,
                                                            ),
                                                            Container(
                                                              height: 1,
                                                              color: Colors
                                                                  .white
                                                                  .withValues(
                                                                    alpha: 0.20,
                                                                  ),
                                                            ),
                                                            const SizedBox(
                                                              height: 4,
                                                            ),
                                                            Text(
                                                              L10n.translate(
                                                                context,
                                                                'Tap to import demo project',
                                                              ),
                                                              style: TextStyle(
                                                                fontFamily: 'Pretendard',
                                                                color: Colors
                                                                    .white
                                                                    .withValues(
                                                                      alpha:
                                                                          0.80,
                                                                    ),
                                                                fontSize: 12,
                                                                height: 22 / 12,
                                                              ),
                                                            ),
                                                          ],
                                                        ),
                                                      ),
                                                      const SizedBox(width: 8),
                                                      if (_selectionMode)
                                                        Padding(
                                                          padding:
                                                              const EdgeInsets.only(
                                                                top: 5,
                                                              ),
                                                          child: SizedBox(
                                                            width: 40,
                                                            height: 40,
                                                            child: Center(
                                                              child: SvgPicture.asset(
                                                                selected
                                                                    ? _kProjectTileSelectedAsset
                                                                    : _kProjectTileUnselectedAsset,
                                                                width: 23,
                                                                height: 23,
                                                              ),
                                                            ),
                                                          ),
                                                        )
                                                      else
                                                        MixroomShellRoundButton(
                                                          size: 40,
                                                          iconExtent: 18,
                                                          liquidGlass: true,
                                                          fillColor:
                                                              _kProjectLibraryControlGlassTint,
                                                          icon: const Icon(
                                                            Icons
                                                                .file_download_outlined,
                                                            color: Colors.white,
                                                            size: 20,
                                                          ),
                                                          onTap: () =>
                                                              _importBundledDemoAndOpen(
                                                                demo,
                                                              ),
                                                        ),
                                                    ],
                                                  ),
                                                ),
                                              ),
                                            ),
                                          ),
                                        );
                                      }

                                      if (entry.isCloudProject) {
                                        final cloud = entry.cloudProject!;
                                        final local = _localProjectForCloud(
                                          cloud,
                                        );
                                        final selectable =
                                            _canSelectCloudProject(cloud);
                                        final selected =
                                            _isCloudProjectSelected(cloud);
                                        final frozenMix = localFrozenMixSibling(
                                          projects: _projects,
                                          localProject: local,
                                        );
                                        final inFlight = _cloudProjectIsBusy(
                                          cloud,
                                        );
                                        final canOpen = !inFlight ||
                                            (cloud.ownerUserId == _signedInUserId &&
                                                local != null &&
                                                _localCloudSaveInFlight(local, cloud) &&
                                                !_cloudProjectsInFlight.contains(cloud.projectId));
                                        final localCloudStatus = local == null
                                            ? null
                                            : _localCloudStatus(
                                                local,
                                                cloud,
                                                syncInProgress: inFlight,
                                              );
                                        final family = _ownedGroups[cloud.groupId];
                                        if (family != null) {
                                          return _buildCloudGroupCard(family);
                                        }
                                        final updated = cloud.updatedAt;
                                        final anchorKey = GlobalObjectKey(
                                          'cloud_project_actions_${cloud.projectId}',
                                        );
                                        final availabilityLabel = local != null
                                            ? L10n.translate(
                                                context,
                                                'On this device',
                                              )
                                            : L10n.translate(
                                                context,
                                                'Download to open',
                                              );
                                        final locationLabel =
                                            _cloudProjectLocationLabel(cloud);
                                        final updatedLabel = updated == null
                                            ? null
                                            : _formatLastUpdatedLabel(updated);
                                        final primaryDetailLine =
                                            updatedLabel ?? availabilityLabel;
                                        final tileStatus = !cloud.canWrite &&
                                            !(_cloudProjectService.ownerUploadsEnabled && cloud.isGrouped && cloud.ownerUserId == _signedInUserId)
                                            ? _ProjectTileStatus(
                                                label: L10n.translate(
                                                  context,
                                                  cloud.isGrouped && cloud.ownerUserId == _signedInUserId
                                                      ? 'Cloud updates paused'
                                                      : 'Read-only',
                                                ),
                                                icon: Icons.lock_rounded,
                                                color: Colors.white.withValues(
                                                  alpha: 0.72,
                                                ),
                                              )
                                            : localCloudStatus != null
                                            ? _ProjectTileStatus(
                                                label: localCloudStatus
                                                    .statusLabel,
                                                icon: localCloudStatus.icon,
                                                color: localCloudStatus.color
                                                    .withValues(alpha: 0.88),
                                                onTap: _projectCloudRecoveryAction(local!),
                                              )
                                            : _ProjectTileStatus(
                                                label: availabilityLabel,
                                                icon: Icons
                                                    .cloud_download_rounded,
                                                color: const Color.fromRGBO(
                                                  164,
                                                  194,
                                                  255,
                                                  0.88,
                                                ),
                                              );
                                        final metadataSummary = <String>[
                                          primaryDetailLine,
                                          L10n.cloudProjectMessage(context, tileStatus.label),
                                          locationLabel,
                                        ].join(' • ');
                                        return ProjectContextMenuRegion(child: Semantics(
                                          key: ValueKey(
                                            'cloud_project_card_${cloud.projectId}',
                                          ),
                                          button: true,
                                          selected: _selectionMode
                                              ? selected
                                              : null,
                                          enabled: _selectionMode || canOpen,
                                          label:
                                              L10n.translateWithParams(context, "Open cloud project {name}, {metadataSummary}", {"name": (cloud.name).toString(), "metadataSummary": (metadataSummary).toString()}),
                                          child: ExcludeSemantics(
                                            child: Material(
                                              color: Colors.transparent,
                                              borderRadius:
                                                  BorderRadius.circular(24),
                                              clipBehavior: Clip.none,
                                              child: InkWell(
                                                borderRadius:
                                                    BorderRadius.circular(24),
                                                onLongPress: () =>
                                                    _toggleCloudProjectSelection(
                                                      cloud,
                                                    ),
                                                onTap:
                                                    !canOpen && !_selectionMode
                                                    ? null
                                                    : () {
                                                        if (_selectionMode) {
                                                          _toggleCloudProjectSelection(
                                                            cloud,
                                                          );
                                                        } else {
                                                          _openCloudProject(
                                                            cloud,
                                                          );
                                                        }
                                                      },
                                                splashFactory:
                                                    InkRipple.splashFactory,
                                                splashColor: Colors.white
                                                    .withValues(alpha: 0.12),
                                                highlightColor: Colors.white
                                                    .withValues(alpha: 0.04),
                                                child: _ProjectTileGlassSurface(
                                                  padding: _kProjectTilePadding,
                                                  color: selected
                                                      ? _kProjectLibrarySelectedGlassTint
                                                      : _kProjectLibraryGlassTint,
                                                  child: Row(
                                                    crossAxisAlignment:
                                                        CrossAxisAlignment
                                                            .start,
                                                    children: [
                                                      Expanded(
                                                        child: Column(
                                                          crossAxisAlignment:
                                                              CrossAxisAlignment
                                                                  .start,
                                                          children: [
                                                            _ProjectTileHeader(
                                                              title: cloud.displayName,
                                                              status:
                                                                  tileStatus,
                                                            ),
                                                            const SizedBox(
                                                              height: 4,
                                                            ),
                                                            Container(
                                                              height: 1,
                                                              color: Colors
                                                                  .white
                                                                  .withValues(
                                                                    alpha: 0.20,
                                                                  ),
                                                            ),
                                                            const SizedBox(
                                                              height: 4,
                                                            ),
                                                            Column(
                                                              crossAxisAlignment:
                                                                  CrossAxisAlignment
                                                                      .start,
                                                              children: [
                                                                _ProjectTileMetadata(
                                                                  primary:
                                                                      primaryDetailLine,
                                                                  trailing:
                                                                      locationLabel,
                                                                  preserveTrailing: _finalNavigationEnabled && _availableCloudDestinations(context.read<EntitlementService>()).length > 1,
                                                                ),
                                                                if (frozenMix !=
                                                                    null) ...[
                                                                  const SizedBox(
                                                                    height: 8,
                                                                  ),
                                                                  Material(
                                                                    color: Colors
                                                                        .transparent,
                                                                    borderRadius:
                                                                        BorderRadius.circular(
                                                                          14,
                                                                        ),
                                                                    clipBehavior:
                                                                        Clip.antiAlias,
                                                                    child: InkWell(
                                                                      onTap: () => _openProject(
                                                                        frozenMix
                                                                            .dir,
                                                                      ),
                                                                      splashFactory:
                                                                          InkRipple
                                                                              .splashFactory,
                                                                      splashColor: Colors
                                                                          .white
                                                                          .withValues(
                                                                            alpha:
                                                                                0.12,
                                                                          ),
                                                                      child: Padding(
                                                                        padding: const EdgeInsets.symmetric(
                                                                          vertical:
                                                                              6,
                                                                        ),
                                                                        child: Row(
                                                                          children: [
                                                                            Expanded(
                                                                              child: Text(
                                                                                L10n.translate(
                                                                                  context,
                                                                                  'Frozen mix',
                                                                                ),
                                                                                maxLines: 1,
                                                                                overflow: TextOverflow.ellipsis,
                                                                                style: TextStyle(
                                                                                  fontFamily: 'Pretendard',
                                                                                  color: Colors.white.withValues(alpha: 0.86),
                                                                                  fontSize: 12,
                                                                                  fontWeight: FontWeight.w600,
                                                                                  height: 18 / 12,
                                                                                ),
                                                                              ),
                                                                            ),
                                                                            Icon(
                                                                              Icons.chevron_right_rounded,
                                                                              size: 18,
                                                                              color: Colors.white.withValues(
                                                                                alpha: 0.64,
                                                                              ),
                                                                            ),
                                                                          ],
                                                                        ),
                                                                      ),
                                                                    ),
                                                                  ),
                                                                ],
                                                              ],
                                                            ),
                                                          ],
                                                        ),
                                                      ),
                                                      const SizedBox(width: 8),
                                                      if (_selectionMode &&
                                                          !inFlight)
                                                        Padding(
                                                          padding:
                                                              const EdgeInsets.only(
                                                                top: 5,
                                                              ),
                                                          child: SizedBox(
                                                            width: 40,
                                                            height: 40,
                                                            child: Center(
                                                              child: selectable
                                                                  ? SvgPicture.asset(
                                                                      selected
                                                                          ? _kProjectTileSelectedAsset
                                                                          : _kProjectTileUnselectedAsset,
                                                                      width: 23,
                                                                      height:
                                                                          23,
                                                                    )
                                                                  : Icon(
                                                                      Icons
                                                                          .lock_rounded,
                                                                      color: Colors
                                                                          .white
                                                                          .withValues(
                                                                            alpha:
                                                                                0.46,
                                                                          ),
                                                                      size: 22,
                                                                    ),
                                                            ),
                                                          ),
                                                        )
                                                      else
                                                        _buildCloudProjectItemMenu(
                                                          key: anchorKey,
                                                          project: cloud,
                                                        ),
                                                    ],
                                                  ),
                                                ),
                                              ),
                                            ),
                                          ),
                                        ));
                                      }

                                      final family = entry.family;
                                      if (family != null) {
                                        return _buildOnDeviceFamilyTile(
                                          group: family,
                                          compact: useCompactProjectMenus,
                                        );
                                      }
                                      return const SizedBox.shrink();
                                    },
                                  ));
                                },
                              );
                        if ((tab == _ProjectLibraryTab.cloudProjects || (_finalNavigationEnabled && tab == _ProjectLibraryTab.yourProjects)) && !_loading && _loadError == null) {
                          if (visibleEntries.isEmpty && (_ownedGroupCursor != null || _ownedGroupError != null || _ownedGroupOperation != null)) {
                            tabBody = Center(child: _ownedGroupPageFooter());
                          }
                          tabBody = NotificationListener<ScrollNotification>(
                            onNotification: (notification) {
                              if (notification.depth == 0) _queueOwnedGroupPageCheck();
                              return false;
                            }, child: tabBody);
                        }
                        return Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: _kProjectLibraryPageHorizontalGutter,
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              if (_finalNavigationEnabled && _cloudError != null)
                                AccountGlassAction(onPressed: () => _refresh(includeCloud: true),
                                  child: Text(L10n.translate(context, 'Could not load cloud projects. Retry'))),
                              if (_finalNavigationEnabled && tab == _ProjectLibraryTab.yourProjects &&
                                  _cloudProjectsFeatureEnabled) ...[
                                const SizedBox(height: 6),
                                _buildCloudStoragePanel(locationsOnly: true),
                                const SizedBox(height: 10),
                              ] else if (tab == _ProjectLibraryTab.cloudProjects) ...[
                                const SizedBox(height: 6),
                                _buildCloudStoragePanel(),
                                if (hasSearchQuery) _buildCloudGroupSearchStatus(),
                                const SizedBox(height: 10),
                              ] else
                                const SizedBox(height: 20),
                              if (tab == _ProjectLibraryTab.yourProjects && _orphanedDeviceDrafts.isNotEmpty)
                                Padding(padding: const EdgeInsets.only(bottom: 12),
                                  child: AccountGlassAction(onPressed: _recoverOrphanedDeviceDraft,
                                    child:  Text(L10n.translate(context, "Recover device drafts")))),
                              Expanded(child: tabBody),
                            ],
                          ),
                        );
                      },
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (!widget.demoOnly)
            Positioned(
              left: 27,
              right: 85,
              bottom: searchBarBottom,
              child: MixroomShellSurface(
                radius: 24,
                liquidGlass: true,
                color: _kProjectLibraryGlassTint,
                padding: const EdgeInsets.symmetric(
                  horizontal: 23,
                  vertical: 13,
                ),
                child: SizedBox(
                  height: searchLineHeight,
                  child: Row(
                    children: [
                      AnimatedSwitcher(
                        duration: reduceSelectionMotion
                            ? Duration.zero
                            : const Duration(milliseconds: 140),
                        switchInCurve: Curves.easeOutCubic,
                        switchOutCurve: Curves.easeInCubic,
                        transitionBuilder: (child, animation) {
                          return FadeTransition(
                            opacity: animation,
                            child: child,
                          );
                        },
                        child: showSearchClear
                            ? Padding(
                                key: const ValueKey('search-clear-visible'),
                                padding: const EdgeInsets.only(right: 8),
                                child: Material(
                                  color: Colors.transparent,
                                  borderRadius: BorderRadius.circular(999),
                                  clipBehavior: Clip.antiAlias,
                                  child: InkWell(
                                    onTap: () {
                                      if (hasSearchQuery) {
                                        _searchController.clear();
                                        setState(() {});
                                      } else {
                                        _searchFocusNode.unfocus();
                                      }
                                    },
                                    borderRadius: BorderRadius.circular(999),
                                    splashFactory: InkRipple.splashFactory,
                                    splashColor: Colors.white.withValues(
                                      alpha: 0.12,
                                    ),
                                    overlayColor:
                                        WidgetStateProperty.resolveWith<Color?>(
                                          (states) {
                                            if (states.contains(
                                              WidgetState.pressed,
                                            )) {
                                              return Colors.white.withValues(
                                                alpha: 0.14,
                                              );
                                            }
                                            if (states.contains(
                                              WidgetState.hovered,
                                            )) {
                                              return Colors.white.withValues(
                                                alpha: 0.08,
                                              );
                                            }
                                            if (states.contains(
                                              WidgetState.focused,
                                            )) {
                                              return Colors.white.withValues(
                                                alpha: 0.10,
                                              );
                                            }
                                            return Colors.transparent;
                                          },
                                        ),
                                    child: SizedBox(
                                      width: 20,
                                      height: 20,
                                      child: Icon(
                                        Icons.close_rounded,
                                        size: 16,
                                        color: Colors.white.withValues(
                                          alpha: 0.86,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              )
                            : const SizedBox.shrink(
                                key: ValueKey('search-icon-hidden'),
                              ),
                      ),
                      Expanded(
                        child: TextField(
                          key: const ValueKey('project_library_search_field'),
                          controller: _searchController,
                          focusNode: _searchFocusNode,
                          scrollPadding: const EdgeInsets.only(bottom: 120),
                          style: const TextStyle(
                            fontFamily: 'Pretendard',
                            color: Color(0xFFF4F4F4),
                            fontSize: 15,
                            height: 22 / 15,
                            fontWeight: FontWeight.w400,
                          ),
                          decoration: InputDecoration(
                            border: InputBorder.none,
                            isCollapsed: true,
                            hintText: L10n.translate(context, 'Search'),
                            hintStyle: TextStyle(
                              fontFamily: 'Pretendard',
                              color: Colors.white.withValues(alpha: 0.68),
                              fontSize: 15,
                              height: 22 / 15,
                              fontWeight: FontWeight.w400,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          if (!widget.demoOnly)
            Positioned(
              right: 27,
              bottom: floatingControlsBottom + (floatingControlsHeight - 48) / 2,
              child: MixroomShellRoundButton(
                assetPath: kMixroomShellImportAsset,
                iconExtent: 20,
                liquidGlass: true,
                fillColor: _kProjectLibraryControlGlassTint,
                onTap: () async {
                  if (!canCreate) {
                    _showProjectLimitDialog();
                    return;
                  }
                  final res = await _pickFilesSafely(
                    type: FileType.custom,
                    allowedExtensions: const <String>['mixroom'],
                    withData: false,
                  );
                  if (res == null || res.files.isEmpty) return;
                  final path = res.files.single.path;
                  if (path == null) return;
                  _importProjectFromFile(path);
                },
              ),
            ),
        ],
      ),
    );
  }
}

class _ProjectTileStatus {
  const _ProjectTileStatus({
    required this.label,
    required this.icon,
    required this.color,
    this.onTap,
  });

  final String label;
  final IconData icon;
  final Color color;
  final VoidCallback? onTap;
}

class _SharedProjectRoleBadge extends StatelessWidget {
  const _SharedProjectRoleBadge({required this.editor});
  final bool editor;
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 3),
    decoration: BoxDecoration(
      borderRadius: BorderRadius.circular(18),
      color: editor
          ? const Color.fromRGBO(43, 255, 0, .20)
          : const Color.fromRGBO(255, 128, 131, .50),
    ),
    child: Text(
      editor ? L10n.translate(context, "Can Edit") : L10n.translate(context, "View Only"),
      style: const TextStyle(
        fontFamily: 'Pretendard',
        color: Color(0xFFF4F4F4),
        fontSize: 12,
        height: 14 / 12,
        fontWeight: FontWeight.w600,
      ),
    ),
  );
}

/// Figma's owner/permission row, shared by device, Recent and cloud cards.
class _ProjectOwnershipRow extends StatelessWidget {
  const _ProjectOwnershipRow({required this.owner, this.editor, this.ownerKey});
  final String owner;
  final bool? editor;
  final Key? ownerKey;

  @override
  Widget build(BuildContext context) {
    final name = Tooltip(
      message: L10n.translateWithParams(context, "Owned by {owner}", {"owner": (owner).toString()}),
      child: Text(
        L10n.translateWithParams(context, "Owned by {owner}", {"owner": (owner).toString()}),
        key: ownerKey,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(
          fontFamily: 'Pretendard',
          color: Color(0xFFF4F4F4),
          fontSize: 12,
          height: 18 / 12,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
    if (editor == null) return name;
    final badge = _SharedProjectRoleBadge(editor: editor!);
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth <
            MediaQuery.textScalerOf(context).scale(180)) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              name,
              const SizedBox(height: 6),
              Align(alignment: Alignment.centerRight, child: badge),
            ],
          );
        }
        return Row(
          children: [
            Expanded(child: name),
            const SizedBox(width: 12),
            badge,
          ],
        );
      },
    );
  }
}

class _ProjectTileHeader extends StatelessWidget {
  const _ProjectTileHeader({required this.title, this.status});

  final String title;
  final _ProjectTileStatus? status;

  @override
  Widget build(BuildContext context) {
    final reduceMotion =
        MediaQuery.maybeOf(context)?.disableAnimations ?? false;
    final name = Text(
      title,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: const TextStyle(
        fontFamily: 'Pretendard',
        color: Color(0xFFF4F4F4),
        fontSize: 15,
        fontWeight: FontWeight.w600,
        height: 22 / 15,
      ),
    );
    final value = status;
    final statusView = value == null || value.label.isEmpty
        ? null
        : AnimatedSwitcher(
            duration: reduceMotion
                ? Duration.zero
                : const Duration(milliseconds: 160),
            switchInCurve: Curves.easeOutCubic,
            switchOutCurve: Curves.easeInCubic,
            transitionBuilder: (child, animation) =>
                FadeTransition(opacity: animation, child: child),
            child: _ProjectTileStatusView(
              key: ValueKey('${value.icon.codePoint}:${value.label}'),
              status: value,
            ),
          );
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth < 360 && statusView != null) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [name, const SizedBox(height: 2), statusView],
          );
        }
        return Row(
          children: [
            Expanded(child: name),
            if (statusView != null) ...[const SizedBox(width: 10), statusView],
          ],
        );
      },
    );
  }
}

class _ProjectTileStatusView extends StatelessWidget {
  const _ProjectTileStatusView({super.key, required this.status});

  final _ProjectTileStatus status;

  @override
  Widget build(BuildContext context) {
    final view = InkWell(
      onTap: status.onTap,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 180),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (status.icon == Icons.sync_rounded)
              SizedBox.square(
                dimension: 14,
                child: CircularProgressIndicator(
                  strokeWidth: 1.6,
                  color: status.color,
                ),
              )
            else
              Icon(status.icon, size: 14, color: status.color),
            const SizedBox(width: 4),
            Flexible(
              child: Text(
                L10n.cloudProjectMessage(context, status.label),
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontFamily: 'Pretendard',
                  color: status.color,
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                  height: 22 / 12,
                ),
              ),
            ),
            if (status.onTap != null)
              Icon(Icons.chevron_right_rounded, size: 14, color: status.color),
          ],
        ),
      ),
    );
    return status.icon == Icons.compare_arrows_rounded
        ? Tooltip(
            message: L10n.translate(context, 'This project changed on this device and in the cloud.'),
            child: view,
          )
        : view;
  }
}

class _ProjectTileMetadata extends StatelessWidget {
  const _ProjectTileMetadata({required this.primary, this.trailing, this.preserveTrailing = false});

  final String primary;
  final String? trailing;
  final bool preserveTrailing;

  @override
  Widget build(BuildContext context) {
    final trailingLabel = trailing?.trim() ?? '';
    final primaryStyle = TextStyle(
      fontFamily: 'Pretendard',
      color: Colors.white.withValues(alpha: 0.80),
      fontSize: 12,
      height: 22 / 12,
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        if (preserveTrailing && trailingLabel.isNotEmpty && constraints.maxWidth < 300) {
          return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(L10n.cloudProjectMessage(context, primary), maxLines: 2,
              overflow: TextOverflow.ellipsis, style: primaryStyle),
            Text(L10n.cloudProjectMessage(context, trailingLabel), maxLines: 1,
              overflow: TextOverflow.ellipsis, style: primaryStyle.copyWith(
                color: Colors.white.withValues(alpha: 0.62), fontWeight: FontWeight.w500)),
          ]);
        }
        final showTrailing =
            trailingLabel.isNotEmpty && constraints.maxWidth >= 300;
        final proportionalWidth = constraints.maxWidth * 0.34;
        final trailingWidth = proportionalWidth < 112
            ? proportionalWidth
            : 112.0;
        return Row(
          children: [
            Expanded(
              child: Text(
                L10n.cloudProjectMessage(context, primary),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: primaryStyle,
              ),
            ),
            if (showTrailing) ...[
              const SizedBox(width: 12),
              ConstrainedBox(
                constraints: BoxConstraints(maxWidth: trailingWidth),
                child: Text(
                  L10n.cloudProjectMessage(context, trailingLabel),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.end,
                  style: primaryStyle.copyWith(
                    color: Colors.white.withValues(alpha: 0.62),
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
            ],
          ],
        );
      },
    );
  }
}

class _ProjectTileGlassSurface extends StatelessWidget {
  const _ProjectTileGlassSurface({
    required this.child,
    required this.color,
    this.padding = _kProjectTilePadding,
  });

  final Widget child;
  final Color color;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(24),
        boxShadow: const <BoxShadow>[
          BoxShadow(
            color: Color.fromRGBO(0, 0, 0, 0.18),
            blurRadius: 12,
            offset: Offset(0, 3),
          ),
        ],
      ),
      // Clip the entire glass layer, not just its child/shape, so its backdrop
      // and shader cannot leave a rectangular halo on the brighter artwork.
      child: ClipRRect(
        borderRadius: BorderRadius.circular(24),
        child: GlassContainer(
          padding: padding,
          useOwnLayer: true,
          quality: GlassQuality.standard,
          clipBehavior: Clip.antiAlias,
          shape: const LiquidRoundedRectangle(borderRadius: 24),
          settings: _kProjectTileGlassSettings.copyWith(glassColor: color),
          child: child,
        ),
      ),
    );
  }
}

class _ProjectDialogAction extends MixroomFeedbackAction {
  const _ProjectDialogAction({
    super.key,
    required super.onPressed,
    required super.color,
    required super.child,
  });
}

class _ProjectMoreButton extends StatelessWidget {
  const _ProjectMoreButton({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: TooltipVisibility(visible: false, child: MergeSemantics(child: Semantics(tooltip: L10n.translate(context, 'Project options'), child: IconButton(tooltip: L10n.translate(context, 'Project options'), onPressed: onTap, padding: EdgeInsets.zero, constraints: const BoxConstraints.tightFor(width: 40, height: 40), style: ButtonStyle(minimumSize: const WidgetStatePropertyAll<Size>(Size(40, 40)), maximumSize: const WidgetStatePropertyAll<Size>(Size(40, 40)), padding: const WidgetStatePropertyAll<EdgeInsetsGeometry>(EdgeInsets.zero), backgroundColor: const WidgetStatePropertyAll<Color>(Colors.transparent), overlayColor: WidgetStateProperty.resolveWith<Color?>((states) {if (states.contains(WidgetState.pressed)) {return Colors.white.withValues(alpha: 0.10);} if (states.contains(WidgetState.hovered) || states.contains(WidgetState.focused)) {return Colors.white.withValues(alpha: 0.06);} return Colors.transparent;}), shape: WidgetStatePropertyAll<OutlinedBorder>(RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)))), icon: SvgPicture.asset(_kProjectMoreAsset, width: 18, height: 4))))),
    );
  }
}

class _DemoProjectTile extends StatelessWidget {
  const _DemoProjectTile({required this.demo, required this.onTap});

  final BundledDemoProjectAsset demo;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: L10n.translateWithParams(context, "Open demo project {name}", {"name": (demo.name).toString()}),
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(24),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          splashFactory: InkRipple.splashFactory,
          splashColor: Colors.white.withValues(alpha: 0.12),
          child: MixroomShellSurface(
            radius: 24,
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
            liquidGlass: true,
            color: _kProjectLibraryGlassTint,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  demo.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontFamily: 'Pretendard',
                    color: Color(0xFFF4F4F4),
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                    height: 22 / 16,
                  ),
                ),
                const SizedBox(height: 12),
                FutureBuilder<BundledDemoProjectPreview?>(
                  future: ProjectManager.readBundledDemoProjectPreview(
                    demo.assetPath,
                  ),
                  builder: (context, snapshot) {
                    final preview = snapshot.data;
                    if (preview == null) {
                      return const SizedBox(
                        height: 116,
                        child: Center(
                          child: CircularProgressIndicator(strokeWidth: 2),
                        ),
                      );
                    }
                    return _DemoProjectTimelinePreview(preview: preview);
                  },
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _DemoProjectTimelinePreview extends StatelessWidget {
  const _DemoProjectTimelinePreview({required this.preview});

  final BundledDemoProjectPreview preview;

  @override
  Widget build(BuildContext context) {
    final populatedRowIds = preview.clips.map((clip) => clip.rowId).toSet();
    final rows = preview.rows
        .where((row) => populatedRowIds.contains(row.rowId))
        .take(4)
        .toList(growable: false);
    final visibleRows = rows.isEmpty
        ? preview.rows.take(4).toList(growable: false)
        : rows;
    final maxSeconds = preview.clips.fold<double>(
      1,
      (value, clip) => (clip.offsetSeconds + clip.durationSeconds) > value
          ? clip.offsetSeconds + clip.durationSeconds
          : value,
    );
    return ClipRRect(
      borderRadius: BorderRadius.circular(14),
      child: Container(
        height: (visibleRows.length * 29).clamp(87, 116).toDouble(),
        color: const Color(0xFF73797D).withValues(alpha: 0.88),
        child: Column(
          children: [
            for (var index = 0; index < visibleRows.length; index++)
              Expanded(
                child: Builder(
                  builder: (context) {
                    final row = visibleRows[index];
                    final clips = preview.clips
                        .where(
                          (clip) =>
                              clip.rowId == row.rowId ||
                              (clip.rowId == 0 && clip.rowIndex == index),
                        )
                        .toList(growable: false);
                    final hasProjectColor = row.color != 0;
                    final projectColor = hasProjectColor
                        ? Color(row.color).withValues(alpha: 1)
                        : const Color(0xFF6A7A89);
                    final headerColor = hasProjectColor
                        ? Color.lerp(
                            projectColor,
                            const Color(0xFF0B365D),
                            0.62,
                          )!
                        : row.kind == 'instrument'
                        ? const Color(0xFF146B6C)
                        : const Color(0xFF123F6A);
                    return Row(
                      children: [
                        Tooltip(
                          message: row.name,
                          child: Container(
                            width: 38,
                            color: headerColor,
                            alignment: Alignment.center,
                            child: Transform.translate(
                              offset: Offset(
                                row.iconId == 28
                                    ? 2.5
                                    : trackRowEmojiForId(row.iconId) == null
                                    ? 0
                                    : 1,
                                row.iconId == 28 ? 1.5 : 0,
                              ),
                              child: SizedBox.square(
                                dimension: 22,
                                child: Center(
                                  child: buildTrackRowIcon(
                                    row.iconId,
                                    color: const Color(0xFFF4F4F4),
                                    size: 17,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                        Expanded(
                          child: CustomPaint(
                            painter: _DemoTimelineRowPainter(
                              clips: clips,
                              maxSeconds: maxSeconds,
                              color: projectColor,
                            ),
                            child: const SizedBox.expand(),
                          ),
                        ),
                      ],
                    );
                  },
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _DemoTimelineRowPainter extends CustomPainter {
  const _DemoTimelineRowPainter({
    required this.clips,
    required this.maxSeconds,
    required this.color,
  });

  final List<BundledDemoProjectPreviewClip> clips;
  final double maxSeconds;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final gridPaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.17)
      ..strokeWidth = 1;
    for (var i = 1; i < 6; i++) {
      final x = size.width * i / 6;
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), gridPaint);
    }
    canvas.drawLine(
      Offset(0, size.height - 0.5),
      Offset(size.width, size.height - 0.5),
      gridPaint,
    );

    for (final clip in clips) {
      final left = (clip.offsetSeconds / maxSeconds * size.width).clamp(
        0.0,
        size.width - 2,
      );
      final width = (clip.durationSeconds / maxSeconds * size.width).clamp(
        8.0,
        size.width - left,
      );
      final rect = Rect.fromLTWH(left + 1, 2.5, width - 2, size.height - 5);
      final radius = Radius.circular((size.height - 5) / 2);
      canvas.drawRRect(
        RRect.fromRectAndRadius(rect, radius),
        Paint()..color = color.withValues(alpha: 0.62),
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(rect, radius),
        Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.4,
      );
      final waveform = Paint()
        ..color = Colors.white.withValues(alpha: 0.90)
        ..strokeWidth = 1;
      final centerY = rect.center.dy;
      final peaks = clip.waveformPeaks;
      // Keep waveform density consistent as demo cards widen.
      final sampleCount = math.max(4, (rect.width / 3).floor());
      for (var i = 0; i < sampleCount && peaks.isNotEmpty; i++) {
        final x = rect.left + rect.width * (i + 0.5) / sampleCount;
        final position = i * (peaks.length - 1) / (sampleCount - 1);
        final lower = position.floor();
        final upper = math.min(lower + 1, peaks.length - 1);
        final peak =
            peaks[lower] + (peaks[upper] - peaks[lower]) * (position - lower);
        final height = 1.5 + peak * (rect.height * 0.70);
        canvas.drawLine(
          Offset(x, centerY - height / 2),
          Offset(x, centerY + height / 2),
          waveform,
        );
      }
    }
  }

  @override
  bool shouldRepaint(covariant _DemoTimelineRowPainter oldDelegate) {
    return oldDelegate.clips != clips ||
        oldDelegate.maxSeconds != maxSeconds ||
        oldDelegate.color != color;
  }
}

class _ProjectVersionHistoryRow extends StatelessWidget {
  const _ProjectVersionHistoryRow({
    required this.title,
    required this.subtitle,
    required this.actionLabel,
    required this.onAction,
  });

  final String title;
  final String subtitle;
  final String actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final enabled = onAction != null;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: enabled ? 0.08 : 0.12),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: Colors.white.withValues(alpha: enabled ? 0.08 : 0.14),
        ),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  title,
                  style: const TextStyle(
                    fontFamily: 'Pretendard',
                    color: Color(0xFFF4F4F4),
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 3),
                Text(L10n.cloudProjectMessage(context, subtitle), style: kMixroomFeedbackBodyStyle),
              ],
            ),
          ),
          const SizedBox(width: 10),
          if (enabled)
            SizedBox(
              width: 124,
              child: MixroomFeedbackAction(
                onPressed: onAction!,
                child: Text(L10n.translate(context, actionLabel)),
              ),
            )
          else
            Text(L10n.cloudProjectMessage(context, actionLabel), style: kMixroomFeedbackBodyStyle),
        ],
      ),
    );
  }
}

class _CloudProjectDetailRow extends StatelessWidget {
  const _CloudProjectDetailRow({
    required this.icon,
    required this.label,
    required this.value,
    this.maxValueLines = 2,
  });

  final IconData icon;
  final String label;
  final String value;
  final int maxValueLines;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.07),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
      ),
      child: Row(
        children: [
          Icon(icon, color: const Color(0xFFA4C2FF), size: 18),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(label, style: kMixroomFeedbackBodyStyle),
                const SizedBox(height: 3),
                Text(
                  value,
                  style: const TextStyle(
                    fontFamily: 'Pretendard',
                    color: Color(0xFFF4F4F4),
                    fontSize: 14,
                    height: 1.4,
                    fontWeight: FontWeight.w400,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

Future<void> showLoadingDialog(
  BuildContext context, {
  String message = 'Loading…',
}) async {
  return showMixroomFeedbackDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (dialogContext) => Center(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 320),
          child: SingleChildScrollView(
            child: MixroomFeedbackSurface(
              padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 18),
              child: Semantics(
                liveRegion: true,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const SizedBox(
                      width: 24,
                      height: 24,
                      child: CircularProgressIndicator(
                        strokeWidth: 2.8,
                        color: Color(0xFFF4F4F4),
                      ),
                    ),
                    const SizedBox(width: 14),
                    Flexible(
                      child: Text(
                        L10n.translate(dialogContext, message),
                        style: kMixroomFeedbackBodyStyle,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}
