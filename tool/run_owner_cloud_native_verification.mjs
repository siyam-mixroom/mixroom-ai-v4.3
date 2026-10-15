// Opt-in local macOS verification. Starts only operation-owned services; never
// deploys, reads cloud credentials, or touches the user's project library.
import {spawn, spawnSync} from 'node:child_process';
import {mkdtemp, mkdir, writeFile, readFile, rm, open} from 'node:fs/promises';
import {createServer} from 'node:net';
import {tmpdir} from 'node:os';
import {join, resolve} from 'node:path';
import {fileURLToPath} from 'node:url';
import {createInterface} from 'node:readline';

if (process.platform !== 'darwin' || !process.version.startsWith('v24.')) {
  throw new Error('Requires macOS and Node 24 LTS.');
}
const qaCorrections = process.env.DAW_QA_CORRECTIONS_NATIVE_VERIFICATION === 'true';
const auditCorrections = process.env.DAW_AUDIT_CORRECTIONS_NATIVE_VERIFICATION === 'true';
const frozenRecovery = process.env.DAW_FROZEN_RECOVERY_NATIVE_VERIFICATION === 'true' || auditCorrections;
const sharingCorrections = process.env.DAW_SHARING_CORRECTIONS_NATIVE_VERIFICATION === 'true' || frozenRecovery;
const familySharing = process.env.DAW_FAMILY_SHARING_NATIVE_VERIFICATION === 'true' || sharingCorrections;
const deviceSharing = process.env.DAW_DEVICE_SHARING_NATIVE_VERIFICATION === 'true' || familySharing;
const linkSharing = process.env.DAW_LINK_SHARING_NATIVE_VERIFICATION === 'true' || deviceSharing;
const directAccess = process.env.DAW_DIRECT_ACCESS_NATIVE_VERIFICATION === 'true';
const editorSharing = process.env.DAW_EDITOR_SHARING_NATIVE_VERIFICATION === 'true' || directAccess;
const editorExitPublication = process.env.DAW_EDITOR_EXIT_PUBLICATION_NATIVE_VERIFICATION === 'true';
const editorTimerPublication = process.env.DAW_EDITOR_TIMER_NATIVE_VERIFICATION === 'true';
const editorAutoPublication = process.env.DAW_EDITOR_AUTO_PUBLICATION_NATIVE_VERIFICATION === 'true' || editorExitPublication || editorTimerPublication || (familySharing && !sharingCorrections);
const accessRefresh = process.env.DAW_ACCESS_REFRESH_NATIVE_VERIFICATION === 'true' || editorSharing || linkSharing;
const editorPublication = process.env.DAW_EDITOR_PUBLICATION_NATIVE_VERIFICATION === 'true' || editorAutoPublication || accessRefresh;
const editorOpening = process.env.DAW_EDITOR_OPENING_NATIVE_VERIFICATION === 'true' || editorPublication;
const publication = process.env.DAW_OWNER_PUBLICATION_NATIVE_VERIFICATION === 'true' || editorSharing || linkSharing || qaCorrections;
const viewer = process.env.DAW_VIEWER_NATIVE_VERIFICATION === 'true';
const retainedViewerDisabled = process.env.DAW_RETAINED_VIEWER_DISABLED_NATIVE_VERIFICATION === 'true';
const invitationEmail = process.env.DAW_INVITATION_EMAIL_NATIVE_VERIFICATION === 'true';
const sharingUi = process.env.DAW_SHARING_UI_NATIVE_VERIFICATION === 'true' || invitationEmail || publication;
const recipient = process.env.DAW_RECIPIENT_NATIVE_VERIFICATION === 'true' || sharingUi || retainedViewerDisabled || editorOpening;
const repo = resolve(fileURLToPath(new URL('..', import.meta.url)));
const required = name => {
  const value = process.env[name];
  if (!value) throw new Error(`Set ${name} to an explicit toolchain path.`);
  return resolve(value);
};
const flutter = required('OWNER_NATIVE_FLUTTER');
const python = required('DOWNLOAD_TEST_PYTHON');
const dynamo = required('OWNER_NATIVE_DYNAMODB_HOME');
const workspace = await mkdtemp(join(tmpdir(), 'mixroom_owner_native_'));
const artifacts = await mkdtemp(join(tmpdir(), 'mixroom_owner_native_evidence_'));
console.log(`Native owner verification evidence: ${artifacts}`);
const children = [];
let stopping;
async function stopGroup(child) {
  if (!child.pid) return;
  // Each child owns a separate process group. Flutter and fixture children
  // can outlive their parent on failure; never search for or kill app names.
  const signal = value => {
    try {process.kill(-child.pid, value);}
    catch (error) {if (error.code !== 'ESRCH') throw error;}
  };
  let permissionError;
  try { signal('SIGTERM'); }
  catch (error) {
    if (error.code !== 'EPERM') throw error;
    // macOS may deny a signal while a finished group is being reaped. The
    // authoritative roster below must prove there are no live members.
    permissionError = error;
  }
  for (let attempt = 0; attempt < 100; attempt++) {
    // Inspect only the process group we created. A signal-0 probe can return
    // EPERM on macOS during teardown; terminated/zombie members need no signal.
    const roster = spawnSync('/bin/ps', ['-axo', 'pgid=,stat='], {encoding: 'utf8', timeout: 5000});
    if (roster.error || roster.status !== 0) {
      const error = new Error('Cannot verify owned process-group cleanup.');
      error.code = roster.error?.code || `PROCESS_ROSTER_EXIT_${roster.status}`;
      throw error;
    }
    const members = roster.stdout.split('\n').map(line => line.trim().split(/\s+/))
      .filter(row => Number(row[0]) === child.pid && !row[1].startsWith('Z'));
    if (members.length === 0) return;
    if (permissionError) throw permissionError;
    if (attempt === 50) signal('SIGKILL');
    if (attempt === 99) {
      const error = new Error('Owned process group did not stop.');
      error.code = 'OWNED_PROCESS_GROUP_STILL_RUNNING';
      throw error;
    }
    await new Promise(done => setTimeout(done, 100));
  }
}
async function stop() {
  if (stopping) return stopping;
  stopping = (async () => {
    let failure;
    for (const child of [...children].reverse()) {
      try { await stopGroup(child); }
      catch (error) { failure ??= error; }
    }
    if (failure) throw failure;
    await rm(workspace, {recursive: true, force: true});
  })();
  return stopping;
}
let finalization, finalizing = false, restoreNeeded = false;
let runnerResult = {native_exit: 1, native_report_completed: false, ordinary_build_exit: null};
async function restoreOrdinaryBuild() {
  console.log('Restoring the ordinary macOS debug build.');
  const restore = start(flutter, ['build', 'macos', '--debug', '--no-pub',
    '--target=lib/main.dart', ...(process.env.OWNER_NATIVE_RESTORE_DEFINES
      ? [`--dart-define-from-file=${resolve(process.env.OWNER_NATIVE_RESTORE_DEFINES)}`]
      : [])],
    {env: {...process.env, FLUTTER_SUPPRESS_ANALYTICS: 'true', XDG_CONFIG_HOME: join(workspace, 'flutter-config')}});
  const restoreLog = await open(join(artifacts, 'restore-build.log'), 'w');
  for (const stream of [restore.stdout, restore.stderr]) stream.on('data', data => restoreLog.write(data));
  const restored = await new Promise((done, fail) => {restore.once('exit', done); restore.once('error', fail);});
  await restoreLog.close();
  return restored;
}
async function finalize() {
  if (finalization) return finalization;
  finalizing = true;
  finalization = (async () => {
    for (const child of [...children].reverse()) {
      try { await stopGroup(child); }
      catch (error) { runnerResult.cleanup_error = error.code || error.name; }
    }
    if (restoreNeeded) {
      try { runnerResult.ordinary_build_exit = await restoreOrdinaryBuild(); }
      catch (error) { runnerResult.restore_error = error.name; runnerResult.ordinary_build_exit = 1; }
    }
    try { await stop(); }
    catch (error) { runnerResult.cleanup_error = error.code || error.name; }
    await writeFile(join(artifacts, 'runner-result.json'), JSON.stringify(runnerResult, null, 2));
    process.exitCode = runnerResult.native_exit || runnerResult.ordinary_build_exit ||
      (runnerResult.cleanup_error ? 1 : 0);
  })();
  return finalization;
}
for (const signal of ['SIGINT', 'SIGTERM']) process.once(signal, async () => {
  runnerResult.interrupted = signal;
  await finalize(); process.exit(130);
});
function start(executable, args, options = {}) {
  const child = spawn(executable, args, {cwd: repo, detached: true,
    stdio: ['ignore', 'pipe', 'pipe'], ...options});
  children.push(child);
  return child;
}
async function foregroundOwnedApp(child) {
  if (process.env.OWNER_NATIVE_AUTOMATIC_FOREGROUND === 'false') return 0;
  const executable = join(repo, 'build/macos/Build/Products/Debug/Mixroom.app/Contents/MacOS/Mixroom');
  // Flutter's LaunchServices `open` can fail for this temporary build. Activate
  // only the native process inside our Flutter process group, never an installed
  // app with the same name. This requires no Accessibility or device changes.
  let activations = 0;
  while (child.exitCode === null && child.signalCode === null && !stopping && !finalizing) {
    const processes = spawnSync('/bin/ps', ['-axo', 'pid=,pgid=,comm='], {encoding: 'utf8', timeout: 5000});
    if (processes.status === 0) {
      const match = processes.stdout.split('\n').map(line => line.trim().match(/^(\d+)\s+(\d+)\s+(.+)$/))
        .find(row => row && Number(row[2]) === child.pid && row[3] === executable);
      if (match) {
        const activation = spawnSync('/usr/bin/osascript', ['-l', 'JavaScript', '-e',
          'function run(argv) { ObjC.import("AppKit"); var app = $.NSRunningApplication.runningApplicationWithProcessIdentifier(Number(argv[0])); return app.active ? "active" : app.activateWithOptions(3); }', match[1]],
          {encoding: 'utf8', timeout: 5000});
        if (activation.status === 0 && activation.stdout.trim() === 'true') {
          console.log('Activated the isolated native verification app.');
          activations++;
        }
      }
    }
    await new Promise(done => setTimeout(done, 1000));
  }
  return activations;
}
try {
  if (sharingCorrections || editorTimerPublication || qaCorrections) start('/usr/bin/caffeinate', ['-dims', '-t', '1200']);
  const port = await new Promise(done => {
    const socket = createServer();
    socket.listen(0, '127.0.0.1', () => {
      const port = socket.address().port;
      socket.close(() => done(port));
    });
  });
  const endpoint = `http://127.0.0.1:${port}`;
  const database = start(process.env.OWNER_NATIVE_JAVA || 'java', [
    `-Djava.library.path=${join(dynamo, 'DynamoDBLocal_lib')}`,
    '-jar', join(dynamo, 'DynamoDBLocal.jar'), '-inMemory', '-sharedDb', '-disableTelemetry', '-port', String(port),
  ], {cwd: workspace});
  const databaseLog = await open(join(artifacts, 'dynamodb.log'), 'w');
  database.stdout.on('data', data => databaseLog.write(data));
  database.stderr.on('data', data => databaseLog.write(data));
  for (let attempt = 0; ; attempt++) {
    try {await fetch(endpoint, {signal: AbortSignal.timeout(1000)}); break;}
    catch {
      if (database.exitCode !== null || attempt === 100) throw new Error('DynamoDB Local did not start.');
      await new Promise(done => setTimeout(done, 100));
    }
  }
  const bundles = join(workspace, 'bundles');
  await mkdir(bundles);
  const fixture = start(process.execPath, ['test/app-fixture.js'], {
    cwd: join(repo, 'cloudflare/cloud-project-downloads-worker'),
    env: {...process.env, DOWNLOAD_TEST_PYTHON: python,
      CLOUD_UPLOAD_DYNAMODB_ENDPOINT: endpoint, OWNER_DOWNLOAD_FIXTURE_ROOT: bundles,
      OWNER_DOWNLOAD_OWNER_ONLY: viewer || recipient ? 'false' : 'true',
      OWNER_DOWNLOAD_REAL_INVITATIONS: recipient ? 'true' : 'false',
      OWNER_DOWNLOAD_EDITOR_OPENING: editorOpening ? 'true' : 'false',
      OWNER_DOWNLOAD_EDITOR_PUBLICATION: editorPublication ? 'true' : 'false',
      OWNER_DOWNLOAD_APP_PUBLICATION: publication ? 'true' : 'false',
      OWNER_DOWNLOAD_LINK_SHARING: linkSharing || qaCorrections ? 'true' : 'false',
      OWNER_DOWNLOAD_DEVICE_ONLY: deviceSharing ? 'true' : 'false',
      OWNER_DOWNLOAD_FAMILIES: familySharing ? 'true' : 'false',
      OWNER_DOWNLOAD_REAL_EMAILS: invitationEmail || editorSharing || linkSharing ? 'true' : 'false',
      AWS_ACCESS_KEY_ID: 'localtest', AWS_SECRET_ACCESS_KEY: 'localtest',
      AWS_EC2_METADATA_DISABLED: 'true', PYTHONDONTWRITEBYTECODE: '1'},
  });
  // The ready line contains synthetic bearer tokens. Capture it privately.
  const fixtureLog = await open(join(artifacts, 'fixture.log'), 'w');
  fixture.stderr.on('data', data => fixtureLog.write(data));
  const info = await new Promise((done, fail) => {
    const lines = createInterface({input: fixture.stdout});
    const timer = setTimeout(() => fail(new Error('Local fixture startup timed out.')), 30000);
    lines.once('line', line => {
      clearTimeout(timer); lines.close();
      try {done(JSON.parse(line));} catch {fail(new Error('Invalid local fixture configuration.'));}
    });
    fixture.once('exit', () => {clearTimeout(timer); fail(new Error('Local fixture exited before startup.'));});
    fixture.once('error', fail);
  });
  for (const name of ['gateway', 'backend']) {
    const url = new URL(info[name]);
    if (url.protocol !== 'http:' || !['127.0.0.1', 'localhost'].includes(url.hostname)) {
      throw new Error('Fixture services must use loopback.');
    }
  }
  const config = join(workspace, 'fixture.json');
  await writeFile(config, JSON.stringify({...info, workspace, bundles, artifacts}), {mode: 0o600});
  const sdk = JSON.parse(await readFile(resolve(flutter, '../cache/flutter.version.json'), 'utf8'));
  const version = (executable, args) => {
    const result = spawnSync(executable, args, {encoding: 'utf8', timeout: 10000});
    if (result.error || result.status !== 0) throw new Error(`Cannot read ${executable} version.`);
    return (result.stdout + result.stderr).trim();
  };
  await writeFile(join(artifacts, 'toolchains.json'), JSON.stringify({node: process.version,
    flutter: sdk.frameworkVersion, dart: sdk.dartSdkVersion,
    python: version(python, ['--version']), java: version(process.env.OWNER_NATIVE_JAVA || 'java', ['-version']),
    xcode: version('xcodebuild', ['-version']), macos: version('sw_vers', ['-productVersion']),
    dynamodb_local: (await readFile(join(artifacts, 'dynamodb.log'), 'utf8')).match(/Version:\s*([^\n]+)/)?.[1],
    worker: JSON.parse(await readFile(join(repo, 'cloudflare/cloud-project-downloads-worker/package.json'), 'utf8')).devDependencies}, null, 2));
  const args = ['test', '--no-pub', editorAutoPublication ? '--timeout=30m' : '--timeout=20m', '-d', 'macos',
    'integration_test/owner_cloud_download_macos_test.dart',
    '--dart-define=OWNER_CLOUD_NATIVE_VERIFICATION=true',
    `--dart-define=CLOUD_PROJECT_VIEW_MODE_ENABLED=${!retainedViewerDisabled && (viewer || recipient)}`,
    `--dart-define=DAW_RETAINED_VIEWER_DISABLED_NATIVE_VERIFICATION=${retainedViewerDisabled}`,
    `--dart-define=DAW_RECIPIENT_NATIVE_VERIFICATION=${recipient}`,
    `--dart-define=DAW_SHARING_UI_NATIVE_VERIFICATION=${sharingUi}`,
    `--dart-define=DAW_EDITOR_SHARING_NATIVE_VERIFICATION=${editorSharing}`,
    `--dart-define=DAW_DIRECT_ACCESS_NATIVE_VERIFICATION=${directAccess}`,
    `--dart-define=DAW_LINK_SHARING_NATIVE_VERIFICATION=${linkSharing}`,
    `--dart-define=DAW_DEVICE_SHARING_NATIVE_VERIFICATION=${deviceSharing}`,
    `--dart-define=DAW_FAMILY_SHARING_NATIVE_VERIFICATION=${familySharing}`,
    `--dart-define=DAW_SHARING_CORRECTIONS_NATIVE_VERIFICATION=${sharingCorrections}`,
    `--dart-define=DAW_FROZEN_RECOVERY_NATIVE_VERIFICATION=${frozenRecovery}`,
    `--dart-define=DAW_AUDIT_CORRECTIONS_NATIVE_VERIFICATION=${auditCorrections}`,
    `--dart-define=DAW_QA_CORRECTIONS_NATIVE_VERIFICATION=${qaCorrections}`,
    `--dart-define=CLOUD_PROJECT_LIBRARY_NAVIGATION_ENABLED=${deviceSharing || qaCorrections}`,
    `--dart-define=DAW_EDITOR_OPENING_NATIVE_VERIFICATION=${editorOpening}`,
    `--dart-define=DAW_EDITOR_PUBLICATION_NATIVE_VERIFICATION=${editorPublication}`,
    `--dart-define=DAW_EDITOR_AUTO_PUBLICATION_NATIVE_VERIFICATION=${editorAutoPublication}`,
    `--dart-define=DAW_EDITOR_EXIT_PUBLICATION_NATIVE_VERIFICATION=${editorExitPublication}`,
    `--dart-define=DAW_EDITOR_TIMER_NATIVE_VERIFICATION=${editorTimerPublication}`,
    `--dart-define=DAW_ACCESS_REFRESH_NATIVE_VERIFICATION=${accessRefresh}`,
    `--dart-define=DAW_OWNER_PUBLICATION_NATIVE_VERIFICATION=${publication}`,
    `--dart-define=DAW_INVITATION_EMAIL_NATIVE_VERIFICATION=${invitationEmail}`,
    `--dart-define=OWNER_CLOUD_NATIVE_CONFIG=${config}`,
    '--dart-define=POSTHOG_API_KEY=', '--dart-define=SENTRY_DSN=',
    '--dart-define=APP_ENABLE_PROJECT_SNAPSHOT_TELEMETRY=false',
    '--dart-define=APP_API_BASE_URL=http://127.0.0.1:1',
    '--dart-define=SUBSCRIPTION_API_BASE_URL=http://127.0.0.1:1',
    '--dart-define=LLM_PROXY_API_BASE_URL=http://127.0.0.1:1',
    '--dart-define=LLM_DISABLE_PROXY_IN_DEBUG=true'];
  restoreNeeded = true;
  const app = start(flutter, args, {env: {...process.env, FLUTTER_SUPPRESS_ANALYTICS: 'true',
    XDG_CONFIG_HOME: join(workspace, 'flutter-config')}});
  const foreground = foregroundOwnedApp(app);
  const appLog = await open(join(artifacts, 'native.log'), 'w');
  for (const stream of [app.stdout, app.stderr]) stream.on('data', data => {
    appLog.write(data); process.stdout.write(data);
  });
  let code = await new Promise((done, fail) => {app.once('exit', done); app.once('error', fail);});
  let foregroundActivations = await foreground;
  await appLog.close();
  let nativeRestarts = 0;
  if (frozenRecovery && code === 0 && !stopping && !finalizing) {
    const phase = JSON.parse(await readFile(join(artifacts, 'report.json'), 'utf8'));
    if (phase.restart_requested === true && phase.completed !== true) {
      await writeFile(join(artifacts, 'before-restart-report.json'), JSON.stringify(phase, null, 2));
      await stopGroup(app);
      const restarted = start(flutter, args, {env: {...process.env, FLUTTER_SUPPRESS_ANALYTICS: 'true',
        XDG_CONFIG_HOME: join(workspace, 'flutter-config')}});
      const active = foregroundOwnedApp(restarted);
      const log = await open(join(artifacts, 'native-restart.log'), 'w');
      for (const stream of [restarted.stdout, restarted.stderr]) stream.on('data', data => {
        log.write(data); process.stdout.write(data);
      });
      code = await new Promise((done, fail) => {restarted.once('exit', done); restarted.once('error', fail);});
      foregroundActivations += await active;
      await log.close(); await stopGroup(restarted); nativeRestarts = 1;
    }
  }
  if (finalizing || stopping) throw new Error('Native verification interrupted.');
  // Flutter can exit zero after an interrupted desktop test. A complete journey
  // report is required independently of its process status; never count a stall
  // or early shutdown as native evidence.
  let nativeCompleted = false;
  try {
    nativeCompleted = JSON.parse(await readFile(join(artifacts, 'report.json'), 'utf8')).completed === true;
  } catch { /* Missing/incomplete evidence is a failed native run. */ }
  const nativeExit = code === 0 && nativeCompleted ? 0 : code || 1;
  await stopGroup(app);
  // The integration target is a temporary app build. Restore the ordinary
  // disabled main.dart debug artifact without launching or installing it.
  runnerResult = {native_exit: nativeExit, native_process_exit: code,
    native_report_completed: nativeCompleted, isolated_services: true,
    foreground_activations: foregroundActivations, native_restarts: nativeRestarts};
} catch (error) {
  runnerResult.runner_error = error.name;
  process.exitCode = 1;
} finally {
  await finalize();
}
