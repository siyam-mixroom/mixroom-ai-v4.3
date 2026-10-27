import assert from 'node:assert/strict';
import {createHash} from 'node:crypto';
import {readFile} from 'node:fs/promises';
import {test} from 'node:test';
import {Miniflare, convertV4MiniflareOptions} from 'miniflare';
import worker from '../src/index.js';
import installer from '../../downloads-worker/src/index.js';

// Native Node unit tests emulate the Workers primitive; the runtime tests below
// exercise the actual FixedLengthStream implementation without any shim.
globalThis.FixedLengthStream = class extends TransformStream {
  constructor(length) {
    let received = 0;
    super({transform(chunk, controller) {
      received += chunk.byteLength;
      if (received > length) throw new Error('Stream length mismatch');
      controller.enqueue(chunk);
    }, flush() {
      if (received !== length) throw new Error('Stream length mismatch');
    }});
  }
};

const env = {DOWNLOADS_ENABLED: 'true', BACKEND_ORIGIN: 'https://authorization.test',
  AUTHORIZATION_URL: 'https://authorization.test/v1/internal/cloud-project-downloads/authorize',
  STORAGE_ORIGINS: '["https://objects.test"]', GATEWAY_SERVICE_KEY: 'service-secret'};
const manifestPath = '/v1/cloud-projects/groups/group/members/project/downloads';
const contentPath = '/v1/cloud-projects/downloads/content';
const body = 'a verified publication';
const etag = '"opaque-published-etag"';
const md5 = createHash('md5').update(body).digest('base64');
const manifest = {group_id: 'group', project_id: 'project', owner_user_id: 'owner', role: 'viewer',
  revision: 5, size_bytes: body.length, content_md5: md5, etag, expires_at_epoch: 9999999999,
  transfer_token: 'receipt-token', download_path: contentPath};

function request(path = contentPath, method = 'GET', headers = {}) {
  return new Request('https://worker.test' + path, {method,
    headers: {Authorization: 'Bearer app-token', 'X-Mixroom-Download-Token': 'receipt-token', ...headers}});
}

function authorization(data = {}) {
  return {status: 200, upstream_url: 'https://objects.test/winning-object?private-signature=secret',
    upstream_headers: {'If-Match': etag, 'Accept-Encoding': 'identity'},
    response_headers: {'ETag': etag, 'Content-Length': String(body.length), 'Content-Type': 'application/octet-stream',
      'X-Mixroom-Revision': '5', 'X-Mixroom-Content-MD5': md5, 'Content-Disposition': 'attachment; filename="mix.mixroom"'}, ...data};
}

function storage(headers = {}, stream = body, status = 200) {
  return new Response(stream, {status, headers: {'ETag': etag, 'Content-Length': String(body.length), ...headers}});
}

async function withFetch(t, callback, run) {
  const original = globalThis.fetch;
  globalThis.fetch = callback;
  t.after(() => {globalThis.fetch = original;});
  await run();
}

test('manifest whitelists fields and performs gateway-authenticated RPC', async t => {
  await withFetch(t, async (url, options) => {
    assert.equal(url.origin, env.BACKEND_ORIGIN);
    assert.equal(options.headers.Authorization, 'Bearer app-token');
    assert.equal(options.headers['X-Mixroom-Download-Gateway-Key'], 'service-secret');
    assert.equal(options.redirect, 'manual');
    assert.equal(options.cache, 'no-store');
    assert.deepEqual(JSON.parse(options.body), {action: 'initialize', group_id: 'group', project_id: 'project'});
    return Response.json({...manifest, upstream_url: 'must-not-leak', document_key: 'private-key'});
  }, async () => {
    const response = await worker.fetch(request(manifestPath, 'POST'), env);
    assert.equal(response.status, 200);
    assert.deepEqual(await response.json(), manifest);
    assert.equal(response.headers.get('Cache-Control'), 'private, no-store');
  });
});

test('manifest preserves verified Frozen membership and rejects unknown kinds', async t => {
  let kind = 'frozen';
  await withFetch(t, async () => Response.json({...manifest, account_user_id: 'recipient', member_kind: kind, document_key: 'private'}), async () => {
    const response = await worker.fetch(request(manifestPath, 'POST'), env);
    assert.equal(response.status, 200);
    assert.deepEqual(await response.json(), {...manifest, account_user_id: 'recipient', member_kind: 'frozen'});
    kind = 'unknown';
    const rejected = await worker.fetch(request(manifestPath, 'POST'), env);
    assert.equal(rejected.status, 503);
    assert.equal((await rejected.json()).code, 'DEPENDENCY_UNAVAILABLE');
  });
});

test('workspace manifests preserve verified scope and independent authority without storage details', async t => {
  const scope = {workspace_id: 'class-1', organization_id: 'school-1',
    workspace_can_write: false, can_manage_access: true};
  let data = {...manifest, ...scope, document_key: 'private', upstream_url: 'must-not-leak'};
  await withFetch(t, async () => Response.json(data), async () => {
    const response = await worker.fetch(request(manifestPath, 'POST'), env);
    assert.equal(response.status, 200);
    assert.deepEqual(await response.json(), {...manifest, ...scope});
    for (const changes of [{organization_id: ''}, {workspace_id: '../other'},
      {workspace_can_write: undefined}, {can_manage_access: 'true'}, {access_source: 'link'},
      {link_reference: {locator_id: 'outside'}}]) {
      data = {...manifest, ...scope, ...changes};
      const denied = await worker.fetch(request(manifestPath, 'POST'), env);
      assert.equal(denied.status, 503);
      assert.equal((await denied.json()).code, 'DEPENDENCY_UNAVAILABLE');
    }
  });
});

test('share capability goes only to manifest authorization; content uses its bound transfer token', async t => {
  const share = 'sl1.' + 'a'.repeat(43) + '.' + 'b'.repeat(43);
  const reference = {locator_id: 'cloud_project_share_link#' + 'c'.repeat(64), generation: 1};
  let calls = 0;
  await withFetch(t, async (url, options) => {
    calls++;
    if (url.origin === env.BACKEND_ORIGIN) {
      const input = JSON.parse(options.body);
      if (input.action === 'initialize') {
        assert.equal(options.headers['X-Mixroom-Share-Token'], share);
        return Response.json({...manifest, access_source: 'link', link_reference: reference});
      }
      assert.equal(options.headers['X-Mixroom-Share-Token'], undefined);
      assert.equal(input.transfer_token, 'receipt-token');
      return Response.json(authorization());
    }
    assert.equal(options.headers['X-Mixroom-Share-Token'], undefined);
    assert.equal(options.headers.Authorization, undefined);
    return storage();
  }, async () => {
    const opened = await worker.fetch(request(manifestPath, 'POST', {'X-Mixroom-Share-Token': share}), env);
    assert.deepEqual(await opened.json(), {...manifest, access_source: 'link', link_reference: reference});
    const content = await worker.fetch(request(contentPath, 'GET', {'X-Mixroom-Share-Token': share}), env);
    assert.equal(await content.text(), body);
    assert.equal(calls, 3);
  });
});

test('full transfer keeps integrity metadata and sends no app or gateway credentials to storage', async t => {
  let calls = 0;
  await withFetch(t, async (url, options) => {
    calls++;
    if (url.origin === env.BACKEND_ORIGIN) return Response.json(authorization({upstream_headers: {
      'If-Match': etag, Authorization: 'must-not-forward', 'X-Mixroom-Download-Gateway-Key': 'must-not-forward'}}));
    assert.equal(options.headers['If-Match'], etag);
    assert.equal(options.headers.Authorization, undefined);
    assert.equal(options.headers['X-Mixroom-Download-Gateway-Key'], undefined);
    return storage();
  }, async () => {
    const response = await worker.fetch(request(), env);
    assert.equal(response.status, 200);
    assert.equal(createHash('md5').update(await response.text()).digest('base64'), md5);
    assert.equal(response.headers.get('X-Mixroom-Revision'), '5');
    assert.equal(calls, 2);
  });
});

test('ranges and HEAD are independently authorized and preserve metadata', async t => {
  let authorizations = 0;
  await withFetch(t, async (url, options) => {
    if (url.origin === env.BACKEND_ORIGIN) {
      authorizations++;
      const input = JSON.parse(options.body);
      const partial = input.method === 'GET';
      return Response.json(authorization({status: partial ? 206 : 200,
        upstream_headers: {'If-Match': etag, ...(partial ? {Range: 'bytes=2-4'} : {})},
        response_headers: {ETag: etag, 'Content-Length': partial ? '3' : String(body.length),
          ...(partial ? {'Content-Range': `bytes 2-4/${body.length}`} : {})}}));
    }
    return options.method === 'HEAD' ? storage({}, null) : storage({'Content-Length': '3',
      'Content-Range': `bytes 2-4/${body.length}`}, body.slice(2, 5), 206);
  }, async () => {
    const partial = await worker.fetch(request(contentPath, 'GET', {Range: 'bytes=2-4'}), env);
    assert.equal(partial.status, 206);
    assert.equal(await partial.text(), body.slice(2, 5));
    const head = await worker.fetch(request(contentPath, 'HEAD'), env);
    assert.equal(head.status, 200);
    assert.equal(await head.text(), '');
    assert.equal(authorizations, 2);
  });
});

test('revocation prevents storage fetch on subsequent GET, range and HEAD', async t => {
  await withFetch(t, async () => Response.json({code: 'ACCESS_DENIED', error: 'Access removed.'}, {status: 403}), async () => {
    for (const method of ['GET', 'HEAD']) {
      const response = await worker.fetch(request(contentPath, method, {Range: 'bytes=2-'}), env);
      assert.equal(response.status, 403);
      if (method === 'HEAD') assert.equal(await response.text(), '');
      else assert.equal((await response.json()).code, 'ACCESS_DENIED');
    }
  });
});

test('disabled/malformed requests never contact backend or storage', async t => {
  await withFetch(t, () => {throw new Error('Unexpected fetch');}, async () => {
    assert.equal((await worker.fetch(request(), {...env, DOWNLOADS_ENABLED: 'false'})).status, 503);
    assert.equal((await worker.fetch(new Request('https://worker.test' + contentPath), env)).status, 401);
    assert.equal((await worker.fetch(request('/unknown'), env)).status, 404);
    assert.equal((await worker.fetch(request(contentPath + '?token=leak'), env)).status, 404);
    assert.equal((await worker.fetch(request(contentPath, 'POST'), env)).status, 405);
    assert.equal((await worker.fetch(request(), {...env, AUTHORIZATION_URL: 'https://evil.test/authorize'})).status, 503);
  });
});

test('upstream metadata, ignored ranges and encoding mismatches fail closed', async t => {
  let responseHeaders = {};
  await withFetch(t, async url => url.origin === env.BACKEND_ORIGIN ? Response.json(authorization()) : storage(responseHeaders), async () => {
    for (const headers of [{'ETag': '"changed"'}, {'Content-Length': '999'}, {'Content-Range': 'bytes 0-1/2'}, {'Content-Encoding': 'gzip'}]) {
      responseHeaders = headers;
      assert.equal((await worker.fetch(request(), env)).status, 503);
    }
  });
});

test('an ignored range never returns a whole object as partial content', async t => {
  await withFetch(t, async url => url.origin === env.BACKEND_ORIGIN ? Response.json(authorization({status: 206,
    response_headers: {ETag: etag, 'Content-Length': '2', 'Content-Range': `bytes 0-1/${body.length}`}})) : storage(), async () => {
    assert.equal((await worker.fetch(request(contentPath, 'GET', {Range: 'bytes=0-1'}), env)).status, 503);
  });
});

test('redirects and dependency timeouts never follow or leak private endpoints', async t => {
  let failStorage = false;
  let timeout = false;
  await withFetch(t, async (url, options) => {
    assert.equal(options.redirect, 'manual');
    if (url.origin === env.BACKEND_ORIGIN && failStorage) return Response.json(authorization());
    if (timeout) {
      assert.equal(options.signal.aborted, false);
      throw new DOMException('private timeout detail', 'TimeoutError');
    }
    return new Response(null, {status: 302, headers: {Location: 'https://evil.test/private'}});
  }, async () => {
    for (const storageRedirect of [false, true]) {
      failStorage = storageRedirect;
      const response = await worker.fetch(request(), env);
      assert.equal(response.status, 503);
      assert.doesNotMatch(await response.text(), /evil|private/);
    }
    failStorage = false;
    timeout = true;
    assert.equal((await worker.fetch(request(), env)).status, 503);
  });
});

test('untrusted storage origins and request failures never expose upstream URLs', async t => {
  await withFetch(t, async () => Response.json(authorization({upstream_url: 'https://evil.test/private'})), async () => {
    const response = await worker.fetch(request(), env);
    assert.equal(response.status, 503);
    assert.doesNotMatch(await response.text(), /evil|private-signature|service-secret/);
  });
});

test('missing/changed objects return structured failures', async t => {
  let status = 404;
  await withFetch(t, async url => url.origin === env.BACKEND_ORIGIN ? Response.json(authorization()) : new Response('private storage error', {status}), async () => {
    for (const next of [404, 412, 416]) {
      status = next;
      const response = await worker.fetch(request(), env);
      assert.equal(response.status, next);
      assert.doesNotMatch(await response.text(), /private storage error/);
    }
  });
});

test('stream errors propagate without retry or replacing the pinned response', async t => {
  let storageCalls = 0;
  await withFetch(t, async url => {
    if (url.origin === env.BACKEND_ORIGIN) return Response.json(authorization());
    storageCalls++;
    return storage({}, new ReadableStream({pull(controller) {controller.error(new Error('interrupted'));}}));
  }, async () => {
    const response = await worker.fetch(request(), env);
    await assert.rejects(response.text(), /interrupted/);
    assert.equal(storageCalls, 1);
  });
});

test('short and oversized bodies fail the transfer without a second fetch', async t => {
  let bytes = 'short';
  await withFetch(t, async url => url.origin === env.BACKEND_ORIGIN ? Response.json(authorization()) : storage({}, bytes), async () => {
    for (const value of ['short', body + 'too-long']) {
      bytes = value;
      const response = await worker.fetch(request(), env);
      await assert.rejects(response.arrayBuffer(), /length mismatch/);
    }
  });
});

test('local Workers runtime streams over 200 MB with bounded chunks', async t => {
  const size = 256 * 1024 * 1024;
  const chunk = new Uint8Array(64 * 1024);
  let produced = 0;
  const runtime = new Miniflare(convertV4MiniflareOptions({modules: true, scriptPath: new URL('../src/index.js', import.meta.url).pathname,
    compatibilityDate: '2026-08-31', bindings: env, outboundService: async req => {
      if (new URL(req.url).origin === env.BACKEND_ORIGIN) {
        return Response.json(authorization({response_headers: {ETag: etag, 'Content-Length': String(size)}}));
      }
      return storage({'Content-Length': String(size)}, new ReadableStream({pull(controller) {
        if (produced === size) {controller.close(); return;}
        produced += chunk.length;
        controller.enqueue(chunk);
      }}));
    }}));
  t.after(() => runtime.dispose());
  const input = request();
  const response = await runtime.dispatchFetch(input.url, {headers: Object.fromEntries(input.headers)});
  assert.equal(response.status, 200);
  assert.equal(response.headers.get('Content-Length'), String(size));
  let received = 0;
  for await (const bytes of response.body) received += bytes.length;
  assert.equal(received, size);
  assert.equal(produced, size);
});

test('checked-in deployment is disabled and public installer configuration remains isolated', async () => {
  const config = JSON.parse(await readFile(new URL('../wrangler.jsonc', import.meta.url), 'utf8'));
  assert.equal(config.workers_dev, false);
  assert.equal(config.preview_urls, false);
  assert.deepEqual(config.routes, []);
  assert.equal(config.vars.DOWNLOADS_ENABLED, 'false');
  assert.equal(config.r2_buckets, undefined);
  const publicConfig = JSON.parse(await readFile(new URL('../../downloads-worker/wrangler.jsonc', import.meta.url), 'utf8'));
  assert.equal(publicConfig.r2_buckets[0].bucket_name, 'mixroom-downloads-prod');
});

test('existing public installer GET and HEAD still use their original bucket contract', async () => {
  const object = {size: 3, httpEtag: '"installer"', body: 'dmg', writeHttpMetadata(headers) {headers.set('Content-Type', 'application/octet-stream');}};
  const calls = [];
  const publicEnv = {DOWNLOADS: {async get(key) {calls.push(key); return object;}, async head(key) {calls.push(key); return object;}}};
  for (const method of ['GET', 'HEAD']) {
    const response = await installer.fetch(new Request('https://downloads.test/mac/Mixroom.dmg', {method}), publicEnv);
    assert.equal(response.status, 200);
    assert.equal(response.headers.get('Content-Length'), '3');
    assert.equal(response.headers.get('Cache-Control'), 'public, max-age=300, must-revalidate');
    assert.equal(await response.text(), method === 'GET' ? 'dmg' : '');
  }
  assert.deepEqual(calls, ['mac/Mixroom.dmg', 'mac/Mixroom.dmg']);
});

test('actual Workers runtime fails a prematurely closed storage stream', {timeout: 10_000}, async t => {
  const size = 16 * 1024;
  const runtime = new Miniflare(convertV4MiniflareOptions({modules: true,
    scriptPath: new URL('../src/index.js', import.meta.url).pathname,
    compatibilityDate: '2026-08-31', bindings: env, outboundService: async req => {
      if (new URL(req.url).origin === env.BACKEND_ORIGIN) {
        return Response.json(authorization({response_headers: {ETag: etag, 'Content-Length': String(size)}}));
      }
      // The fixture's HTTP bridge must close the connection after the short
      // body, as a real truncated origin does; keep-alive would wait for bytes.
      return storage({'Content-Length': String(size), Connection: 'close'}, new ReadableStream({start(controller) {
        controller.enqueue(new Uint8Array(16));
        controller.close();
      }}));
    }}));
  t.after(() => runtime.dispose());
  const input = request();
  await assert.rejects(async () => {
    const response = await runtime.dispatchFetch(input.url, {headers: Object.fromEntries(input.headers)});
    await response.arrayBuffer();
  });
});
