// Copied into an isolated release-source tree by the opt-in host command.
// This is not evidence of executing the signed released app or its login UI.
import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';
import 'package:mixroom/helpers/auth_service.dart';
import 'package:mixroom/helpers/cloud_project_service.dart';
import 'package:mixroom/helpers/project_manager.dart';
// Existing path_provider platform seam; dependency versions are reused.
// ignore: depend_on_referenced_packages
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

class _Network extends HttpOverrides {}
class _Paths extends PathProviderPlatform {
  _Paths(this.root);
  final String root;
  @override Future<String?> getTemporaryPath() async => '$root/tmp';
  @override Future<String?> getApplicationDocumentsPath() async => '$root/docs';
}
class _Session extends AuthService {
  _Session(this.bearer) : super(restoreSessionOnInit: false);
  final String bearer;
  @override Future<http.Response> authorizedRequest(
      Future<http.Response> Function(String) send,
      {bool expireSessionOnAuthFailure = false}) => send(bearer);
}
class _Routing extends http.BaseClient {
  _Routing(this.backend, this.client);
  final Uri backend;
  final http.Client client;
  final requests = <String>[];
  @override Future<http.StreamedResponse> send(http.BaseRequest request) async {
    if (!['api.release.test', 'objects.example'].contains(request.url.host)) {
      throw StateError('Unexpected release contract origin');
    }
    requests.add('${request.method} ${request.url.path}');
    final mapped = http.StreamedRequest(request.method, backend.resolve(request.url.path +
        (request.url.hasQuery ? '?${request.url.query}' : '')))
      ..headers.addAll(request.headers)..contentLength = request.contentLength;
    final response = client.send(mapped);
    await request.finalize().pipe(mapped.sink);
    return response;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('release-source personal contract survives explicit sharing without fallback', () async {
    final config = jsonDecode(await File(const String.fromEnvironment('RELEASE_CONTRACT_CONFIG')).readAsString());
    final root = config['workspace'] as String;
    PathProviderPlatform.instance = _Paths(root);
    final client = IOClient(_Network().createHttpClient(null));
    addTearDown(client.close);
    final routing = _Routing(Uri.parse(config['backend']), client);
    final service = CloudProjectService(httpClient: routing);
    final owner = _Session(config['bearers']['owner']);
    final recipient = _Session(config['bearers']['recipient']);
    addTearDown(owner.dispose); addTearDown(recipient.dispose);
    final bundle = File('$root/bundles/release.mixroom');
    await bundle.writeAsBytes(utf8.encode('release contract bytes'));
    final first = await service.uploadBundle(auth: owner, bundleFile: bundle,
      projectId: 'local-original', cloudProjectId: 'cp-1', name: 'Owner local work', expectedRevision: 4);
    expect(first.project.projectId, 'cp-1');
    final listed = await service.listProjects(auth: owner);
    expect(listed.cloudProjects.single.projectId, 'cp-1');
    expect(listed.cloudProjects.single.canWrite, true);
    final downloaded = await service.downloadBundle(auth: owner, project: listed.cloudProjects.single);
    expect(await downloaded.file.readAsBytes(), await bundle.readAsBytes());
    final publish = await client.post(Uri.parse('${config['backend']}/control/publish'),
        body: jsonEncode({'bundle_path': bundle.path, 'operation_id': 'release-explicit-preparation'}));
    expect(publish.statusCode, 200);
    final shared = await service.listProjects(auth: owner);
    expect(shared.cloudProjects.single.projectId, 'cp-1');
    expect(shared.cloudProjects.single.canWrite, false);
    final before = routing.requests.length;
    await expectLater(service.uploadBundle(auth: owner, bundleFile: bundle,
      projectId: 'local-original', cloudProjectId: 'cp-1', name: 'Preserved draft'),
      throwsA(isA<CloudProjectApiException>().having((e) => e.message, 'actionable update', contains('Update Mixroom'))));
    expect(routing.requests.skip(before).toList(), ['POST /v1/cloud-projects/me']);
    final retained = await service.downloadBundle(auth: owner, project: shared.cloudProjects.single);
    expect(await retained.file.readAsBytes(), await bundle.readAsBytes());
    final invite = await client.post(Uri.parse('${config['backend']}/v1/cloud-projects/groups/cp-1/grants'),
      headers: {'Authorization': 'Bearer ${config['bearers']['owner']}'},
      body: jsonEncode({'operation_id': 'release-viewer-invitation', 'recipient': 'recipient', 'role': 'viewer'}));
    expect(invite.statusCode, 200);
    expect((await service.listProjects(auth: recipient)).cloudProjects, isEmpty);
    final wrongAccountRequests = routing.requests.length;
    await expectLater(service.uploadBundle(auth: recipient, bundleFile: bundle,
      projectId: 'local-original', cloudProjectId: 'cp-1', name: 'Retained account-switched work'),
      throwsA(isA<CloudProjectApiException>().having((e) => e.message, 'no foreign fallback', contains('Update Mixroom'))));
    expect(routing.requests.skip(wrongAccountRequests).toList(), ['POST /v1/cloud-projects/me']);
    await expectLater(service.downloadBundle(auth: recipient, project: shared.cloudProjects.single),
      throwsA(isA<CloudProjectApiException>()));
    await expectLater(service.deleteProject(auth: owner, projectId: 'cp-1'),
      throwsA(isA<CloudProjectApiException>().having((e) => e.message, 'protected deletion', contains('Update Mixroom'))));
    final library = Directory('$root/library');
    ProjectManager.setRootDirectoryForTesting(library);
    addTearDown(() => ProjectManager.setRootDirectoryForTesting(null));
    for (final path in ['Owner', 'Independent copy', '.shared_cloud_cache_v1/${List.filled(64, 'a').join()}/cache']) {
      final dir = Directory('${library.path}/$path'); await dir.create(recursive: true);
      await File('${dir.path}/project.json').writeAsString(jsonEncode({
        'projectId': path, 'name': path, 'tempoBpm': 126,
        'createdAt': DateTime.utc(2026).millisecondsSinceEpoch,
        if (path == 'Owner') 'cloudProjectId': 'cp-1',
      }));
    }
    expect((await ProjectManager.listProjects()).map((p) => p.name).toSet(), {'Owner', 'Independent copy'});
    final local = Directory('${library.path}/Owner');
    final json = await ProjectManager.readProjectJson(local);
    await ProjectManager.writeProjectJson(local, {...json, 'tempoBpm': 132});
    expect((await ProjectManager.readProjectJson(local))['tempoBpm'], 132);
    await File('${config['evidence']}/old-local-project.json').writeAsBytes(
      await File('${local.path}/project.json').readAsBytes());
    expect((await service.listProjects(auth: owner)).cloudProjects.single.projectId, 'cp-1');
  });
}
