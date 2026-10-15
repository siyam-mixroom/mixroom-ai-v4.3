// Host-runner failure checks only. The synthetic CLI does not run Flutter/JUCE
// and cannot establish any positive native playback/build evidence.
import assert from 'node:assert/strict';
import {spawn} from 'node:child_process';
import {mkdtemp, mkdir, readFile, writeFile, rm} from 'node:fs/promises';
import {tmpdir} from 'node:os';
import {join, resolve} from 'node:path';
import test from 'node:test';

for (const failure of ['incomplete-report', 'missing-report', 'exception-after-build', 'handled-signal']) {
  test(`native runner rejects exit zero with ${failure}`, {timeout: 60000}, async () => {
    assert.equal(process.platform, 'darwin', 'Run this opt-in host check on macOS.');
    assert.ok(process.env.OWNER_NATIVE_DYNAMODB_HOME);
    assert.ok(process.env.DOWNLOAD_TEST_PYTHON);
    const root = await mkdtemp(join(tmpdir(), 'mixroom-native-runner-failure-'));
    let artifacts;
    try {
      const bin = join(root, 'bin');
      await mkdir(join(bin, 'cache'), {recursive: true});
      await writeFile(join(bin, 'cache/flutter.version.json'), JSON.stringify({frameworkVersion: 'failure-test', dartSdkVersion: 'failure-test'}));
      const flutter = join(bin, 'flutter');
      await writeFile(flutter, `#!${process.execPath}
import {readFileSync, writeFileSync, appendFileSync} from 'node:fs';
import {join} from 'node:path';
if (process.argv[2] === 'test') {
  const arg = process.argv.find(v => v.startsWith('--dart-define=OWNER_CLOUD_NATIVE_CONFIG='));
  const config = JSON.parse(readFileSync(arg.split('=').slice(2).join('='), 'utf8'));
  ${failure === 'exception-after-build' ? "writeFileSync(join(config.artifacts, 'report.json'), 'invalid JSON');" : ''}
  ${failure === 'handled-signal' ? "process.kill(process.ppid, 'SIGTERM'); setInterval(() => {}, 1000);" : ''}
  ${failure === 'incomplete-report' ? "writeFileSync(join(config.artifacts, 'report.json'), JSON.stringify({completed: false, steps: []}));" : ''}
} else if (process.argv[2] === 'build') {
  appendFileSync(${JSON.stringify(join(root, 'restore-called'))}, JSON.stringify(process.argv.slice(2)));
} else process.exitCode = 2;
`, {mode: 0o700});
      const child = spawn(process.execPath, ['tool/run_owner_cloud_native_verification.mjs'], {
        cwd: resolve('.'), env: {...process.env, OWNER_NATIVE_FLUTTER: flutter,
          DAW_VIEWER_NATIVE_VERIFICATION: 'false', DAW_RECIPIENT_NATIVE_VERIFICATION: 'false',
          OWNER_NATIVE_AUTOMATIC_FOREGROUND: 'false',
          DAW_FROZEN_RECOVERY_NATIVE_VERIFICATION: failure === 'exception-after-build' ? 'true' : 'false'},
        stdio: ['ignore', 'pipe', 'pipe'],
      });
      let output = '';
      for (const stream of [child.stdout, child.stderr]) stream.on('data', data => {output += data;});
      const exit = await new Promise((done, fail) => {child.once('exit', done); child.once('error', fail);});
      artifacts = output.match(/Native owner verification evidence: ([^\n]+)/)?.[1];
      assert.ok(artifacts, output);
      const result = JSON.parse(await readFile(join(artifacts, 'runner-result.json'), 'utf8'));
      assert.equal(exit, failure === 'handled-signal' ? 130 : 1, output);
      if (failure === 'incomplete-report' || failure === 'missing-report') assert.equal(result.native_process_exit, 0);
      assert.equal(result.native_report_completed, false);
      assert.equal(result.native_exit, 1);
      assert.equal(result.ordinary_build_exit, 0);
      assert.equal(result.cleanup_error, undefined);
      const restoredArgs = JSON.parse(await readFile(join(root, 'restore-called'), 'utf8'));
      assert.deepEqual(restoredArgs, ['build', 'macos', '--debug', '--no-pub', '--target=lib/main.dart']);
    } finally {
      await rm(root, {recursive: true, force: true});
      if (artifacts) await rm(artifacts, {recursive: true, force: true});
    }
  });
}
