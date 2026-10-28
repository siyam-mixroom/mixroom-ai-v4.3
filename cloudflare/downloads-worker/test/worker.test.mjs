import {test} from 'node:test';
import assert from 'node:assert/strict';
import worker from '../src/index.js';

function env() {
  return {DOWNLOADS: {
    head: async key => key === 'windows/Mixroom-Setup.exe' ? object() : null,
    get: async key => key === 'windows/Mixroom-Setup.exe' ? {...object(), body: 'MZ'} : null,
  }};
}

function object() {
  return {size: 2, httpEtag: '"example"', writeHttpMetadata() {}};
}

test('serves the stable Windows installer with a short cache', async () => {
  const response = await worker.fetch(new Request('https://example.com/windows/Mixroom-Setup.exe'), env());
  assert.equal(response.status, 200);
  assert.equal(response.headers.get('content-type'), 'application/vnd.microsoft.portable-executable');
  assert.equal(response.headers.get('content-length'), '2');
  assert.match(response.headers.get('cache-control'), /max-age=300/);
  assert.equal(await response.text(), 'MZ');
});

test('supports HEAD and rejects other namespaces and methods', async () => {
  const head = await worker.fetch(new Request('https://example.com/windows/Mixroom-Setup.exe', {method: 'HEAD'}), env());
  assert.equal(head.status, 200);
  assert.equal(head.headers.get('content-length'), '2');
  assert.equal((await worker.fetch(new Request('https://example.com/private/file'), env())).status, 404);
  assert.equal((await worker.fetch(new Request('https://example.com/windows/file', {method: 'POST'}), env())).status, 405);
});
