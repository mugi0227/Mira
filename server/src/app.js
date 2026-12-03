import { DEFAULT_MODEL, readCalendarImage } from './gemini.js';
import { issueSession, verifyAppleIdentityToken, verifySession } from './auth.js';
import { MiraBridge, handleMcpMessage } from './mcp.js';
import { createStore } from './store.js';

const MAX_BODY_BYTES = 10 * 1024 * 1024;
const ALLOWED_MIME = new Set(['image/jpeg', 'image/png', 'image/heic', 'image/webp']);

/**
 * Accounts come from the ACCOUNTS env var, e.g.
 * {"001234.abcd...": {"premium": true, "profile": "mira"}}
 * keyed by the Sign in with Apple user id.
 */
export function parseAccounts(text) {
  if (!text) return {};
  try {
    const value = JSON.parse(text);
    return value && typeof value === 'object' ? value : {};
  } catch {
    return {};
  }
}

export function createApp({
  env,
  fetchImpl = fetch,
  verifyApple = verifyAppleIdentityToken,
  now = () => Date.now(),
  store = createStore(env, { fetchImpl })
}) {
  const secret = new TextEncoder().encode(env.SESSION_SECRET ?? '');
  if (secret.length < 32) throw new Error('SESSION_SECRET must be at least 32 bytes');
  if (!env.GEMINI_API_KEY) throw new Error('GEMINI_API_KEY is required');
  const bundleId = env.APPLE_BUNDLE_ID ?? 'jp.mugi.mira';
  const accounts = parseAccounts(env.ACCOUNTS);
  const dailyLimit = Number(env.DAILY_IMPORT_LIMIT ?? 40);
  const model = env.GEMINI_MODEL || DEFAULT_MODEL;
  const usage = new Map();
  const bridge = new MiraBridge({ store, now });

  const accountFor = (sub) => {
    const entry = accounts[sub] ?? {};
    return { userId: sub, premium: entry.premium === true, profile: entry.profile ?? 'standard' };
  };

  // Per-instance daily count; Cloud Run with max-instances=1 makes it exact.
  const takeQuota = (sub) => {
    const day = new Date(now()).toISOString().slice(0, 10);
    const key = `${sub}:${day}`;
    const used = usage.get(key) ?? 0;
    if (used >= dailyLimit) return false;
    usage.set(key, used + 1);
    return true;
  };

  async function authenticate(request) {
    const header = request.headers.authorization ?? '';
    const token = header.startsWith('Bearer ') ? header.slice(7) : '';
    if (!token) return null;
    try {
      return await verifySession(token, { secret, now: now() });
    } catch {
      return null;
    }
  }

  return async function handle(request, response) {
    const send = (status, body) => {
      response.writeHead(status, { 'Content-Type': 'application/json; charset=utf-8', 'Cache-Control': 'no-store' });
      response.end(JSON.stringify(body));
    };
    try {
      const url = new URL(request.url, 'http://localhost');
      if (request.method === 'GET' && url.pathname === '/healthz') return send(200, { ok: true });

      // MCP for outside agents such as Meta's Muse. Uses its own key, not the app session.
      if (url.pathname === '/mcp') return await handleMcp(request, response, send);

      if (request.method === 'POST' && url.pathname === '/v1/session') {
        const body = await readJSON(request);
        if (typeof body.identityToken !== 'string') return send(400, { error: 'identityToken is required' });
        let sub;
        try {
          sub = await verifyApple(body.identityToken, { bundleId });
        } catch {
          return send(401, { error: 'Apple sign-in could not be verified' });
        }
        const sessionToken = await issueSession(sub, { secret, now: now() });
        return send(200, { sessionToken, account: accountFor(sub) });
      }

      const sub = await authenticate(request);
      if (!sub) return send(401, { error: 'sign in again' });

      if (request.method === 'GET' && url.pathname === '/v1/account') {
        return send(200, { account: accountFor(sub) });
      }

      if (request.method === 'POST' && url.pathname === '/v1/calendar-import') {
        if (!accountFor(sub).premium) return send(403, { error: 'premium is required' });
        const body = await readJSON(request);
        const mimeType = body.mimeType ?? 'image/jpeg';
        if (typeof body.imageBase64 !== 'string' || body.imageBase64.length === 0) {
          return send(400, { error: 'imageBase64 is required' });
        }
        if (!ALLOWED_MIME.has(mimeType)) return send(400, { error: 'unsupported image type' });
        const today = /^\d{4}-\d{2}-\d{2}$/.test(body.today ?? '') ? body.today : new Date(now()).toISOString().slice(0, 10);
        if (!takeQuota(sub)) return send(429, { error: 'daily limit reached' });
        const result = await readCalendarImage({
          fetchImpl, apiKey: env.GEMINI_API_KEY, model, imageBase64: body.imageBase64, mimeType, today
        });
        return send(200, result);
      }

      if (url.pathname.startsWith('/v1/mcp/')) {
        if (!accountFor(sub).premium) return send(403, { error: 'premium is required' });
        return await handleBridge(request, url, sub, send);
      }

      return send(404, { error: 'not found' });
    } catch (error) {
      const status = Number.isInteger(error.status) ? error.status : 500;
      // Never echo provider details or credentials back to the client.
      if (error.publicMessage) return send(status, { error: error.publicMessage });
      return send(status, { error: status === 413 ? 'image too large' : 'could not read the calendar' });
    }
  };

  /** The app's side of the MCP bridge: key, snapshot upload, and proposals. */
  async function handleBridge(request, url, sub, send) {
    const route = `${request.method} ${url.pathname}`;
    switch (route) {
      case 'GET /v1/mcp/status':
        return send(200, await bridge.status(sub));
      case 'POST /v1/mcp/key': {
        const key = await bridge.issueKey(sub);
        return send(200, { key, endpoint: endpointFor(request) });
      }
      case 'DELETE /v1/mcp/key':
        await bridge.revokeKey(sub);
        return send(200, { ok: true });
      case 'PUT /v1/mcp/snapshot': {
        const snapshot = await bridge.saveSnapshot(sub, await readJSON(request));
        return send(200, { ok: true, items: snapshot.items.length, receivedAt: snapshot.receivedAt });
      }
      case 'GET /v1/mcp/proposals': {
        const pending = (await bridge.proposals(sub)).filter((p) => p.status === 'pending');
        return send(200, { proposals: pending });
      }
      case 'POST /v1/mcp/proposals/ack': {
        const body = await readJSON(request);
        return send(200, { acknowledged: await bridge.acknowledge(sub, body.ids) });
      }
      default:
        return send(404, { error: 'not found' });
    }
  }

  async function handleMcp(request, response, send) {
    if (request.method !== 'POST') {
      response.writeHead(405, { Allow: 'POST', 'Content-Type': 'application/json' });
      return response.end(JSON.stringify({ error: 'use POST' }));
    }
    const header = request.headers.authorization ?? '';
    const key = header.startsWith('Bearer ') ? header.slice(7).trim() : '';
    const sub = await bridge.subForKey(key);
    if (!sub) {
      response.writeHead(401, { 'WWW-Authenticate': 'Bearer', 'Content-Type': 'application/json' });
      return response.end(JSON.stringify({ error: 'a valid Mira MCP key is required' }));
    }
    let body;
    try {
      body = await readJSON(request);
    } catch (error) {
      if (error.status === 413) throw error;
      return send(400, { jsonrpc: '2.0', id: null, error: { code: -32700, message: 'Parse error' } });
    }
    const context = { bridge, sub, now };
    const messages = Array.isArray(body) ? body : [body];
    const replies = (await Promise.all(messages.map((m) => handleMcpMessage(m, context)))).filter(Boolean);
    if (replies.length === 0) {
      response.writeHead(202);
      return response.end();
    }
    return send(200, Array.isArray(body) ? replies : replies[0]);
  }
}

function endpointFor(request) {
  const host = request.headers['x-forwarded-host'] ?? request.headers.host ?? 'localhost';
  return `https://${host}/mcp`;
}

async function readJSON(request) {
  let size = 0;
  const chunks = [];
  for await (const chunk of request) {
    size += chunk.length;
    if (size > MAX_BODY_BYTES) {
      const error = new Error('too large');
      error.status = 413;
      throw error;
    }
    chunks.push(chunk);
  }
  try {
    return JSON.parse(Buffer.concat(chunks).toString('utf8') || '{}');
  } catch {
    const error = new Error('bad json');
    error.status = 400;
    throw error;
  }
}
