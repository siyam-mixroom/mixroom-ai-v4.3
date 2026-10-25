import 'package:flutter/material.dart';
import 'package:mixroom/helpers/app_popup.dart';
import 'package:mixroom/helpers/auth_service.dart';
import 'package:mixroom/helpers/cloud_project_service.dart';
import 'package:mixroom/helpers/project_device_storage.dart';
import 'package:mixroom/helpers/project_manager.dart';
import 'package:mixroom/helpers/project_storage_size.dart';
import 'package:mixroom/l10n/l10n.dart';
import 'package:mixroom/widgets/account_glass_ui.dart';
import 'package:mixroom/widgets/app_responsive_body.dart';
import 'package:mixroom/widgets/app_shell_figma.dart';
import 'package:provider/provider.dart';

class ProjectStorageScreen extends StatefulWidget {
  const ProjectStorageScreen({super.key});

  @override
  State<ProjectStorageScreen> createState() => _ProjectStorageScreenState();
}

class _ProjectStorageScreenState extends State<ProjectStorageScreen> {
  late Future<List<({ProjectMeta project, int size, bool removable})>>
  _projects;
  bool _busy = false;
  String? _account;

  @override
  void initState() {
    super.initState();
    _account = context.read<AuthService>().signedInUser?.userId;
    _projects = _load();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final account = context.watch<AuthService>().signedInUser?.userId;
    if (_account != account) {
      _account = account;
      _projects = _load();
    }
  }

  Future<List<({ProjectMeta project, int size, bool removable})>>
  _load() async {
    final account = context.read<AuthService>().signedInUser?.userId ?? '';
    final rows = <({ProjectMeta project, int size, bool removable})>[];
    for (final project in await ProjectManager.listProjects()) {
      var removable = false;
      try {
        removable = !await hasUnsyncedDeviceChanges(
          project,
          account,
          requireVerifiedAssets: true,
          verifyAssetContents: false,
        );
      } catch (_) {
        /* Unverified copies stay on the device. */
      }
      rows.add((
        project: project,
        size: await projectStorageSize(project.dir) ?? 0,
        removable: removable,
      ));
    }
    return rows;
  }

  Future<void> _remove(ProjectMeta project) async {
    final auth = context.read<AuthService>();
    final generation = auth.sessionGeneration;
    final confirmed = await showAppConfirmDialog(
      context: context,
      title: 'Remove from Device',
      message: L10n.translateWithParams(
        context,
        'Local files and history for “{name}” will be removed. The cloud copy stays in your library. Download it again to open it.',
        {'name': project.name},
      ),
      confirmLabel: 'Remove from Device',
      cancelLabel: 'Cancel',
    );
    if (!confirmed || !mounted || auth.sessionGeneration != generation) return;
    setState(() => _busy = true);
    final service = CloudProjectService();
    try {
      await removeProjectFromDevice(
        auth: auth,
        service: service,
        project: project,
      );
      if (mounted) setState(() => _projects = _load());
    } catch (error) {
      if (mounted && auth.sessionGeneration == generation) {
        showAppSnackBar(
          context,
          error is StateError
              ? error.message.toString()
              : 'Could not remove this project. Its files are kept.',
          tone: AppPopupTone.warning,
        );
      }
    } finally {
      service.close();
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final account = context.watch<AuthService>().signedInUser?.userId;
    return Scaffold(
      backgroundColor: const Color(0xFF06080D),
      body: Stack(
        children: [
          const Positioned.fill(child: MixroomShellBackground()),
          SafeArea(
            child: AppResponsiveBody(
              maxWidth: 920,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 27),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 16),
                      child: Row(
                        children: [
                          MixroomShellRoundButton(
                            size: 48,
                            liquidGlass: true,
                            fillColor: kAccountGlassTint,
                            icon: const Icon(
                              Icons.arrow_back_ios_new_rounded,
                              color: Colors.white,
                              size: 20,
                            ),
                            onTap: () => Navigator.of(context).maybePop(),
                          ),
                          const SizedBox(width: 16),
                          Text(
                            L10n.translate(context, 'Storage'),
                            style: const TextStyle(
                              fontFamily: 'Pretendard',
                              color: Colors.white,
                              fontSize: 18,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Text(
                      L10n.translate(
                        context,
                        'Free up device space. Your projects stay in the cloud.',
                      ),
                      style: kAccountBodyStyle,
                    ),
                    const SizedBox(height: 16),
                    Expanded(
                      child: account == null
                          ? const SizedBox.shrink()
                          : FutureBuilder(
                              future: _projects,
                              builder: (context, snapshot) {
                                if (snapshot.hasError) {
                                  return Center(
                                    child: TextButton(
                                      onPressed: () =>
                                          setState(() => _projects = _load()),
                                      child: Text(
                                        L10n.translate(context, 'Retry'),
                                      ),
                                    ),
                                  );
                                }
                                if (snapshot.connectionState !=
                                        ConnectionState.done ||
                                    !snapshot.hasData) {
                                  return const Center(
                                    child: CircularProgressIndicator(),
                                  );
                                }
                                final rows = snapshot.data!;
                                if (rows.isEmpty) {
                                  return Center(
                                    child: Text(
                                      L10n.translate(
                                        context,
                                        'No projects on this device.',
                                      ),
                                      style: kAccountBodyStyle,
                                    ),
                                  );
                                }
                                return ListView.separated(
                                  itemCount: rows.length,
                                  separatorBuilder: (_, _) =>
                                      const SizedBox(height: 12),
                                  itemBuilder: (context, index) {
                                    final row = rows[index];
                                    return AccountGlassSurface(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.stretch,
                                        children: [
                                          Text(
                                            row.project.name,
                                            style: kAccountValueStyle,
                                          ),
                                          const SizedBox(height: 5),
                                          Text(
                                            '${(row.size / (1024 * 1024)).toStringAsFixed(1)} MB',
                                            style: kAccountLabelStyle,
                                          ),
                                          const SizedBox(height: 8),
                                          if (row.removable)
                                            AccountGlassAction(
                                              onPressed: _busy
                                                  ? null
                                                  : () => _remove(row.project),
                                              child: Text(
                                                L10n.translate(
                                                  context,
                                                  'Remove from Device',
                                                ),
                                              ),
                                            )
                                          else
                                            Text(
                                              L10n.translate(
                                                context,
                                                'Sync before removing from this device.',
                                              ),
                                              style: kAccountBodyStyle,
                                            ),
                                        ],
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
        ],
      ),
    );
  }
}
