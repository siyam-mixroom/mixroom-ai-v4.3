import assert from 'node:assert/strict';
import {spawn} from 'node:child_process';
import {createHash} from 'node:crypto';
import {createInterface} from 'node:readline';
import {test} from 'node:test';
import {Miniflare, convertV4MiniflareOptions} from 'miniflare';

for (const workspace of [false, true]) {
test(`${workspace ? 'workspace ' : ''}upload → real transactional publication → Workers download → new revision → revocation`,
  {skip: !process.env.CLOUD_UPLOAD_DYNAMODB_ENDPOINT, timeout: 60_000}, async t => {
    const script = new URL('../../../backend/app_api/tests/integration/cloud_download_fixture.py', import.meta.url);
    const child = spawn(process.env.DOWNLOAD_TEST_PYTHON || 'python3', [script.pathname], {
      env: {...process.env, ...(workspace ? {OWNER_DOWNLOAD_WORKSPACE: 'true'} : {}), PYTHONDONTWRITEBYTECODE: '1', AWS_EC2_METADATA_DISABLED: 'true',
        AWS_ACCESS_KEY_ID: 'localtest', AWS_SECRET_ACCESS_KEY: 'localtest', AWS_DEFAULT_REGION: 'us-east-1'},
      stdio: ['ignore', 'pipe', 'pipe'],
    });
    t.after(async () => {
      if (child.exitCode !== null) return;
      const exited = new Promise(resolve => child.once('exit', resolve));
      child.kill();
      await exited;
    });
    let stderr = '';
    child.stderr.on('data', data => {stderr += data;});
    const info = await new Promise((resolve, reject) => {
      const lines = createInterface({input: child.stdout});
      lines.once('line', line => {lines.close(); resolve(JSON.parse(line));});
      child.once('exit', code => reject(new Error(`Fixture exited ${code}: ${stderr}`)));
    });
    const local = `http://127.0.0.1:${info.port}`;
    const env = {DOWNLOADS_ENABLED: 'true', BACKEND_ORIGIN: 'https://authorization.test',
      AUTHORIZATION_URL: 'https://authorization.test/v1/internal/cloud-project-downloads/authorize',
      STORAGE_ORIGINS: '["https://objects.example"]', GATEWAY_SERVICE_KEY: 'service-secret'};
    const runtime = new Miniflare(convertV4MiniflareOptions({modules: true,
      scriptPath: new URL('../src/index.js', import.meta.url).pathname, compatibilityDate: '2026-08-31', bindings: env,
      outboundService: req => {
        const url = new URL(req.url);
        assert.ok(['authorization.test', 'objects.example'].includes(url.hostname));
        return fetch(local + url.pathname + url.search, {method: req.method, headers: Object.fromEntries(req.headers),
          body: req.method === 'POST' ? req.body : undefined, duplex: 'half'});
      }}));
    t.after(() => runtime.dispose());
    const appHeaders = {Authorization: `Bearer ${info.bearers.recipient}`};
    const manifestPath = 'https://worker.test/v1/cloud-projects/groups/cp-1/members/cp-1/downloads';
    const initialResponse = await runtime.dispatchFetch(manifestPath, {method: 'POST', headers: appHeaders});
    assert.equal(initialResponse.status, 200, await initialResponse.clone().text());
    const manifest = await initialResponse.json();
    assert.equal(manifest.role, 'viewer');
    if (workspace) {
      assert.equal(manifest.workspace_id, 'classroom');
      assert.equal(manifest.organization_id, 'school');
      assert.equal(manifest.workspace_can_write, false);
      assert.equal(manifest.can_manage_access, false);
    }
    const content = 'https://worker.test' + manifest.download_path;
    const headers = {...appHeaders, 'X-Mixroom-Download-Token': manifest.transfer_token};
    const head = await runtime.dispatchFetch(content, {method: 'HEAD', headers});
    assert.equal(head.status, 200);
    assert.equal(head.headers.get('Content-Length'), String(manifest.size_bytes));
    assert.equal(await head.text(), '');
    const response = await runtime.dispatchFetch(content, {headers});
    assert.equal(response.status, 200, await response.clone().text());
    const bytes = Buffer.from(await response.arrayBuffer());
    assert.equal(bytes.length, manifest.size_bytes);
    assert.equal(response.headers.get('Content-Length'), String(manifest.size_bytes));
    assert.equal(createHash('md5').update(bytes).digest('base64'), manifest.content_md5);
    assert.doesNotMatch(JSON.stringify(manifest), /objects\.example|document_key|upstream_url|service-secret/);
    assert.equal((await fetch(local + '/control/publish', {method: 'POST'})).status, 200);
    const resumed = await runtime.dispatchFetch(content, {headers: {...headers, Range: 'bytes=1-5'}});
    assert.equal(resumed.status, 206);
    assert.deepEqual(Buffer.from(await resumed.arrayBuffer()), bytes.subarray(1, 6));
    assert.equal(resumed.headers.get('X-Mixroom-Revision'), '5');
    const latest = await runtime.dispatchFetch(manifestPath, {method: 'POST', headers: appHeaders});
    assert.equal((await latest.json()).revision, 6);
    assert.equal((await fetch(local + '/control/revoke', {method: 'POST'})).status, 200);
    for (const method of ['GET', 'HEAD']) {
      const denied = await runtime.dispatchFetch(content, {method, headers: {...headers, Range: 'bytes=5-'}});
      assert.equal(denied.status, 403);
    }
  });

}
