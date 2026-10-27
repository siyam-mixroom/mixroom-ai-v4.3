const CONTENT_PATH = '/v1/cloud-projects/downloads/content';
const MANIFEST_PATH = /^\/v1\/cloud-projects\/groups\/([^/]+)\/members\/([^/]+)\/downloads$/;
const PRIVATE_HEADERS = {'Cache-Control': 'private, no-store', 'X-Content-Type-Options': 'nosniff'};

class GatewayError extends Error {
  constructor(status, code, message, headers = {}) {
    super(message);
    Object.assign(this, {status, code, headers});
  }
}

function configuredUrl(value, allowedOrigins) {
  const url = new URL(value);
  if (url.protocol !== 'https:' || url.username || url.password || url.hash || !allowedOrigins.includes(url.origin)) {
    throw new GatewayError(503, 'DOWNLOAD_UNAVAILABLE', 'Cloud download routing is unavailable.');
  }
  return url;
}

function errorResponse(status, code, message, headers = {}) {
  return Response.json({code, error: message}, {status, headers: {...PRIVATE_HEADERS, ...headers}});
}

async function authorize(request, env, body) {
  if (!env.GATEWAY_SERVICE_KEY) {
    throw new GatewayError(503, 'DOWNLOAD_UNAVAILABLE', 'Cloud downloads are unavailable.');
  }
  const backend = configuredUrl(env.AUTHORIZATION_URL, [env.BACKEND_ORIGIN]);
  if (backend.pathname !== '/v1/internal/cloud-project-downloads/authorize' &&
      !backend.pathname.endsWith('/v1/internal/cloud-project-downloads/authorize')) {
    throw new GatewayError(503, 'DOWNLOAD_UNAVAILABLE', 'Cloud download routing is unavailable.');
  }
  const response = await fetch(backend, {
    method: 'POST', redirect: 'manual', cache: 'no-store',
    signal: AbortSignal.timeout(10_000),
    headers: {'Authorization': request.headers.get('Authorization'), 'Content-Type': 'application/json',
      'X-Mixroom-Download-Gateway-Key': env.GATEWAY_SERVICE_KEY,
      ...(body.action === 'initialize' && request.headers.has('X-Mixroom-Share-Token') ?
        {'X-Mixroom-Share-Token': request.headers.get('X-Mixroom-Share-Token')} : {})},
    body: JSON.stringify(body), cf: {cacheEverything: false},
  });
  if (response.status >= 300 && response.status < 400) {
    await response.body?.cancel();
    throw new GatewayError(503, 'DOWNLOAD_UNAVAILABLE', 'The authorization service redirected the request.');
  }
  // The authorization response is a small manifest, never file content.
  const data = await response.json();
  if (!response.ok) {
    throw new GatewayError(response.status, data.code || 'DOWNLOAD_UNAVAILABLE',
      data.error || 'Cloud downloads are unavailable.',
      response.headers.has('Content-Range') ? {'Content-Range': response.headers.get('Content-Range')} : {});
  }
  return data;
}

async function deliver(request, env) {
  const transfer = request.headers.get('X-Mixroom-Download-Token');
  if (!transfer || transfer.length > 8192) {
    throw new GatewayError(403, 'INVALID_TRANSFER', 'A cloud transfer token is required.');
  }
  const data = await authorize(request, env, {
    action: 'read', transfer_token: transfer, method: request.method,
    range: request.headers.get('Range'), if_match: request.headers.get('If-Match'),
    if_range: request.headers.get('If-Range'),
  });
  const origins = JSON.parse(env.STORAGE_ORIGINS || '[]');
  const upstream = configuredUrl(data.upstream_url, origins);
  const storageHeaders = {'If-Match': data.upstream_headers['If-Match'], 'Accept-Encoding': 'identity'};
  if (data.upstream_headers.Range) storageHeaders.Range = data.upstream_headers.Range;
  const response = await fetch(upstream, {
    method: request.method, redirect: 'manual', cache: 'no-store',
    headers: storageHeaders, cf: {cacheEverything: false},
  });
  if (response.status === 404 || response.status === 412 || response.status === 416) {
    await response.body?.cancel();
    throw new GatewayError(response.status, response.status === 404 ? 'OBJECT_NOT_FOUND' :
      response.status === 412 ? 'OBJECT_PRECONDITION_FAILED' : 'INVALID_RANGE', 'The published object is unavailable. Start a new download.');
  }
  const expected = new Headers();
  const sourceHeaders = new Headers(data.response_headers);
  for (const name of ['Content-Type', 'Content-Length', 'Content-Range', 'Content-Disposition',
    'ETag', 'Accept-Ranges', 'X-Mixroom-Revision', 'X-Mixroom-Content-MD5']) {
    if (sourceHeaders.has(name)) expected.set(name, sourceHeaders.get(name));
  }
  for (const [name, value] of Object.entries(PRIVATE_HEADERS)) expected.set(name, value);
  expected.set('Content-Encoding', 'identity');
  const valid = [200, 206].includes(data.status) && response.status === data.status &&
    response.headers.get('ETag') === expected.get('ETag') &&
    response.headers.get('Content-Length') === expected.get('Content-Length') &&
    response.headers.get('Content-Range') === expected.get('Content-Range') &&
    (!response.headers.get('Content-Encoding') || response.headers.get('Content-Encoding') === 'identity');
  if (!valid) {
    await response.body?.cancel();
    throw new GatewayError(503, 'OBJECT_METADATA_MISMATCH', 'The published object metadata did not match. Please retry.');
  }
  if (request.method === 'HEAD') await response.body?.cancel();
  if (request.method === 'HEAD') return new Response(null, {status: data.status, headers: expected});
  // Workers preserves Content-Length only for a fixed-length body. This stream
  // also fails on short/long bodies without buffering or retrying the transfer.
  const stream = new FixedLengthStream(Number(expected.get('Content-Length')));
  response.body.pipeTo(stream.writable).catch(() => {
    console.log(JSON.stringify({event: 'cloud_project_download',
      request_id: (request.headers.get('cf-ray') || '').slice(0, 128),
      status: data.status, outcome_code: 'STREAM_FAILED'}));
  });
  return new Response(stream.readable, {status: data.status, headers: expected, encodeBody: 'manual'});
}

export default {
  async fetch(request, env) {
    let response;
    let outcome = 'AUTHORIZED';
    try {
      if (env.DOWNLOADS_ENABLED !== 'true') {
        throw new GatewayError(503, 'DOWNLOADS_DISABLED', 'Authenticated cloud downloads are not enabled.');
      }
      const url = new URL(request.url);
      const manifest = MANIFEST_PATH.exec(url.pathname);
      if (url.search || (!manifest && url.pathname !== CONTENT_PATH)) {
        throw new GatewayError(404, 'NOT_FOUND', 'Not found.');
      }
      const allowed = manifest ? ['POST'] : ['GET', 'HEAD'];
      if (!allowed.includes(request.method)) {
        throw new GatewayError(405, 'METHOD_NOT_ALLOWED', 'Unsupported method.', {Allow: allowed.join(', ')});
      }
      if (!/^Bearer\s+\S+$/i.test(request.headers.get('Authorization') || '')) {
        throw new GatewayError(401, 'AUTHENTICATION_REQUIRED', 'Sign in to download this project.');
      }
      if (manifest) {
        const data = await authorize(request, env, {action: 'initialize',
          group_id: decodeURIComponent(manifest[1]), project_id: decodeURIComponent(manifest[2])});
        // Explicitly whitelist fields; private RPC additions cannot leak URLs.
        const fields = ['group_id', 'project_id', 'owner_user_id', 'role', 'revision', 'size_bytes',
          'content_md5', 'etag', 'expires_at_epoch', 'transfer_token'];
        const result = Object.fromEntries(fields.map(key => [key, data[key]]));
        if (data.workspace_id || data.organization_id) {
          const validId = value => typeof value === 'string' && /^[A-Za-z0-9_-]{1,256}$/.test(value);
          if (!validId(data.workspace_id) || !validId(data.organization_id) ||
              typeof data.workspace_can_write !== 'boolean' || typeof data.can_manage_access !== 'boolean' ||
              data.access_source === 'link' || data.link_reference != null) {
            throw new GatewayError(503, 'DEPENDENCY_UNAVAILABLE', 'The workspace publication scope is unavailable.');
          }
          Object.assign(result, {workspace_id: data.workspace_id, organization_id: data.organization_id,
            workspace_can_write: data.workspace_can_write, can_manage_access: data.can_manage_access});
        }
        if (data.member_kind !== undefined) {
          if (!['original', 'frozen'].includes(data.member_kind)) {
            throw new GatewayError(503, 'DEPENDENCY_UNAVAILABLE', 'The published member type is unavailable.');
          }
          result.member_kind = data.member_kind;
        }
        if (data.account_user_id !== undefined) {
          if (typeof data.account_user_id !== 'string' || !data.account_user_id ||
              data.account_user_id.length > 256 || /[\x00-\x20\x7f]/.test(data.account_user_id)) {
            throw new GatewayError(503, 'DEPENDENCY_UNAVAILABLE', 'The authenticated account is unavailable.');
          }
          result.account_user_id = data.account_user_id;
        }
        for (const field of ['access_source', 'link_reference']) {
          if (data[field] !== undefined) result[field] = data[field];
        }
        result.download_path = CONTENT_PATH;
        response = Response.json(result, {headers: PRIVATE_HEADERS});
      } else {
        response = await deliver(request, env);
      }
    } catch (error) {
      outcome = error instanceof GatewayError ? error.code : 'DOWNLOAD_UNAVAILABLE';
      response = error instanceof GatewayError ? errorResponse(error.status, error.code, error.message, error.headers) :
        errorResponse(503, 'DOWNLOAD_UNAVAILABLE', 'Cloud downloads are unavailable. Please retry.');
    }
    console.log(JSON.stringify({event: 'cloud_project_download', request_id: (request.headers.get('cf-ray') || '').slice(0, 128),
      status: response.status, outcome_code: outcome}));
    // HEAD responses always omit the body, including authorization failures.
    return request.method === 'HEAD' ? new Response(null, response) : response;
  },
};
