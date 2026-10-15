// Local app journey only. Production Worker contains no routing bypasses.
import {spawn} from 'node:child_process';
import {createInterface} from 'node:readline';
import {Miniflare, convertV4MiniflareOptions} from 'miniflare';
const child = spawn(process.env.DOWNLOAD_TEST_PYTHON || 'python3',
  [new URL('../../../backend/app_api/tests/integration/cloud_download_fixture.py', import.meta.url).pathname], {
    env: {...process.env, PYTHONDONTWRITEBYTECODE: '1', AWS_EC2_METADATA_DISABLED: 'true',
      AWS_ACCESS_KEY_ID: 'localtest', AWS_SECRET_ACCESS_KEY: 'localtest', AWS_DEFAULT_REGION: 'us-east-1'},
    stdio: ['ignore', 'pipe', 'pipe'],
  });
// Miniflare installs an immediate process-exit signal hook. Our own child must
// not survive that hook, startup failure, or normal fixture teardown.
process.once('exit', () => {
  if (child.exitCode === null && child.signalCode === null) child.kill('SIGKILL');
});
child.stderr.pipe(process.stderr);
const info = await new Promise((resolve, reject) => {
  const lines = createInterface({input: child.stdout});
  lines.once('line', line => {lines.close(); resolve(JSON.parse(line));});
  child.once('exit', code => reject(new Error(`Backend fixture exited ${code}`)));
});
const local = `http://127.0.0.1:${info.port}`;
const runtime = new Miniflare(convertV4MiniflareOptions({modules: true,
  scriptPath: new URL('../src/index.js', import.meta.url).pathname,
  compatibilityDate: '2026-08-31', bindings: {DOWNLOADS_ENABLED: 'true',
    BACKEND_ORIGIN: 'https://authorization.test',
    AUTHORIZATION_URL: 'https://authorization.test/v1/internal/cloud-project-downloads/authorize',
    STORAGE_ORIGINS: '["https://objects.example"]', GATEWAY_SERVICE_KEY: 'service-secret'},
  outboundService: request => {
    const url = new URL(request.url);
    if (!['authorization.test', 'objects.example'].includes(url.hostname)) throw new Error('Invalid fixture origin');
    return fetch(local + url.pathname + url.search, {method: request.method,
      headers: Object.fromEntries(request.headers), body: request.method === 'POST' ? request.body : undefined,
      duplex: 'half'});
  },
}));
const gateway = await runtime.ready;
process.stdout.write(JSON.stringify({gateway: String(gateway), backend: local, bearers: info.bearers}) + '\n');
let stopping = false;
async function stop() {
  if (stopping) return;
  stopping = true;
  const exited = child.exitCode !== null || child.signalCode !== null
    ? Promise.resolve() : new Promise(resolve => child.once('exit', resolve));
  // Stop our backend first; a runtime-disposal error must not orphan it.
  child.kill();
  try {
    await runtime.dispose();
  } finally {
    const force = setTimeout(() => child.kill('SIGKILL'), 5000);
    await exited;
    clearTimeout(force);
    process.exit(0);
  }
}
process.prependOnceListener('SIGTERM', stop);
process.prependOnceListener('SIGINT', stop);
