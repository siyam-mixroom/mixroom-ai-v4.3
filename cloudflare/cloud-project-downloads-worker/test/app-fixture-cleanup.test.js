// The local fixture must stop its own backend when a Dart consumer tears down.
import assert from 'node:assert/strict';
import {spawn, spawnSync} from 'node:child_process';
import {createInterface} from 'node:readline';
import test from 'node:test';

test('app fixture SIGTERM stops its owned backend child', {timeout: 30000}, async () => {
  assert.ok(process.env.CLOUD_UPLOAD_DYNAMODB_ENDPOINT, 'Run with actual DynamoDB Local');
  const fixture = spawn(process.execPath, ['test/app-fixture.js'], {
    env: {...process.env, OWNER_DOWNLOAD_OWNER_ONLY: 'true'}, stdio: ['ignore', 'pipe', 'pipe'],
  });
  let backendPid;
  const errors = [];
  fixture.stderr.on('data', data => errors.push(data.toString()));
  const exit = new Promise(resolve => fixture.once('exit', resolve));
  try {
    const lines = createInterface({input: fixture.stdout});
    await new Promise((resolve, reject) => {
      lines.once('line', () => {lines.close(); resolve();}); // Never print synthetic credentials.
      fixture.once('error', reject);
      fixture.once('exit', code => reject(new Error(`Fixture startup failed ${code}`)));
    });
    const processes = spawnSync('/bin/ps', ['-axo', 'pid=,ppid=,comm='], {encoding: 'utf8'});
    assert.equal(processes.status, 0);
    const child = processes.stdout.split('\n').map(line => line.trim().match(/^(\d+)\s+(\d+)\s+(.+)$/))
      .find(row => row && Number(row[2]) === fixture.pid && /Python|python/.test(row[3]));
    assert.ok(child, 'The fixture must own its actual Python backend');
    backendPid = Number(child[1]);
    fixture.kill('SIGTERM');
    const code = await exit;
    assert.ok(code === 0 || code === 143, 'Fixture or Miniflare signal teardown must complete');
    let alive = true;
    for (let attempt = 0; attempt < 100 && alive; attempt++) {
      try {process.kill(backendPid, 0);} catch (error) {assert.equal(error.code, 'ESRCH'); alive = false;}
      if (alive) await new Promise(resolve => setTimeout(resolve, 20));
    }
    assert.equal(alive, false, 'No backend child may outlive the fixture');
  } finally {
    fixture.kill('SIGKILL');
    if (backendPid) {try {process.kill(backendPid, 'SIGTERM');} catch (error) {if (error.code !== 'ESRCH') throw error;}}
  }
});
