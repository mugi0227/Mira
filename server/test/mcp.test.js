import assert from 'node:assert/strict';
import { createServer } from 'node:http';
import { after, before, describe, it } from 'node:test';
import { createApp } from '../src/app.js';
import { FirestoreStore } from '../src/store.js';

const env = {
  SESSION_SECRET: 'y'.repeat(40),
  GEMINI_API_KEY: 'server-only-key',
  ACCOUNTS: JSON.stringify({ 'mira-sub': { premium: true, profile: 'mira' } })
};
// 2026-12-03 10:00 in Japan.
const NOW = Date.parse('2026-12-03T10:00:00+09:00');
const fakeApple = async (token) => {
  if (token === 'apple-mira') return 'mira-sub';
  if (token === 'apple-free') return 'free-sub';
  throw new Error('bad');
};

let server;
let base;
before(async () => {
  server = createServer(createApp({ env, verifyApple: fakeApple, now: () => NOW }));
  await new Promise((resolve) => server.listen(0, resolve));
  base = `http://127.0.0.1:${server.address().port}`;
});
after(() => server.close());

const call = (method, path, body, token) => fetch(base + path, {
  method,
  headers: { 'Content-Type': 'application/json', ...(token ? { Authorization: `Bearer ${token}` } : {}) },
  body: body === undefined ? undefined : JSON.stringify(body)
});

async function session(identityToken) {
  const response = await call('POST', '/v1/session', { identityToken });
  return (await response.json()).sessionToken;
}

let rpcId = 0;
async function rpc(key, method, params) {
  const response = await call('POST', '/mcp', { jsonrpc: '2.0', id: ++rpcId, method, params }, key);
  return { status: response.status, body: response.status === 200 ? await response.json() : null };
}

async function tool(key, name, args = {}) {
  const { body } = await rpc(key, 'tools/call', { name, arguments: args });
  return { text: body.result.content[0].text, isError: body.result.isError === true };
}

const snapshot = {
  generatedAt: '2026-12-03T09:55:00+09:00',
  timeZone: 'Asia/Tokyo',
  items: [
    { title: '歯医者', start: '2026-12-05T10:00:00+09:00', end: '2026-12-05T11:00:00+09:00', kind: 'plan', load: 'normal' },
    { title: '休息', start: '2026-12-05T14:00:00+09:00', end: '2026-12-05T16:00:00+09:00', kind: 'margin' },
    { title: '飲み会', start: '2026-12-12T19:00:00+09:00', end: '2026-12-12T22:00:00+09:00', kind: 'plan', load: 'heavy' },
    { title: 'bad', start: 'tomorrow', end: 'later', kind: 'plan' }
  ],
  freeSlots: [
    { start: '2026-12-05T07:00:00+09:00', end: '2026-12-05T10:00:00+09:00' },
    { start: '2026-12-05T11:00:00+09:00', end: '2026-12-05T14:00:00+09:00' },
    { start: '2026-12-05T16:00:00+09:00', end: '2026-12-05T23:00:00+09:00' }
  ],
  goals: [
    { month: '2026-12', title: '休息', current: 3, target: 4 },
    { month: '2026-12', title: '読書', current: 2, target: 2 }
  ]
};

describe('MCP bridge', () => {
  let token;
  let key;

  it('refuses MCP without a key', async () => {
    const { status } = await rpc('', 'tools/list');
    assert.equal(status, 401);
    const wrong = await rpc('mira_not-a-real-key', 'tools/list');
    assert.equal(wrong.status, 401);
  });

  it('keeps the bridge to premium accounts', async () => {
    const free = await session('apple-free');
    const response = await call('POST', '/v1/mcp/key', undefined, free);
    assert.equal(response.status, 403);
  });

  it('issues a key once and points at the MCP endpoint', async () => {
    token = await session('apple-mira');
    const response = await call('POST', '/v1/mcp/key', undefined, token);
    assert.equal(response.status, 200);
    const body = await response.json();
    assert.match(body.key, /^mira_[A-Za-z0-9_-]{40,}$/);
    assert.match(body.endpoint, /\/mcp$/);
    key = body.key;
  });

  it('answers initialize and lists the tools', async () => {
    const init = await rpc(key, 'initialize', { protocolVersion: '2025-06-18', capabilities: {}, clientInfo: { name: 'test', version: '1' } });
    assert.equal(init.body.result.protocolVersion, '2025-06-18');
    assert.ok(init.body.result.capabilities.tools);
    const notification = await call('POST', '/mcp', { jsonrpc: '2.0', method: 'notifications/initialized' }, key);
    assert.equal(notification.status, 202);
    const list = await rpc(key, 'tools/list');
    assert.deepEqual(list.body.result.tools.map((t) => t.name),
      ['list_schedule', 'find_free_time', 'get_margin_summary', 'propose_event', 'list_proposals']);
  });

  it('says so when the app has not synced yet', async () => {
    const result = await tool(key, 'list_schedule', { start_date: '2026-12-05' });
    assert.equal(result.isError, true);
    assert.match(result.text, /まだMiraアプリから予定が届いていません/);
  });

  it('stores the snapshot from the app and drops malformed items', async () => {
    const response = await call('PUT', '/v1/mcp/snapshot', snapshot, token);
    assert.equal(response.status, 200);
    assert.equal((await response.json()).items, 3);
  });

  it('lists plans and 余白 in Japan time', async () => {
    const result = await tool(key, 'list_schedule', { start_date: '2026-12-05', end_date: '2026-12-05' });
    assert.match(result.text, /12\/5\(土\) 10:00–11:00 \[予定\] 歯医者（負荷：ふつう）/);
    assert.match(result.text, /12\/5\(土\) 14:00–16:00 \[余白\] 休息/);
    assert.doesNotMatch(result.text, /飲み会/);
  });

  it('finds free time by length and time of day', async () => {
    const result = await tool(key, 'find_free_time', { start_date: '2026-12-05', end_date: '2026-12-05', min_minutes: 120, time_of_day: 'afternoon' });
    assert.match(result.text, /12\/5\(土\) 12:00–14:00（120分）/);
    assert.match(result.text, /12\/5\(土\) 16:00–18:00（120分）/);
    assert.doesNotMatch(result.text, /- 12\/5\(土\) 7:00/);
  });

  it('counts the month', async () => {
    const result = await tool(key, 'get_margin_summary', { month: '2026-12' });
    assert.match(result.text, /予定：2件（重め1件）/);
    assert.match(result.text, /確保した余白：1枠/);
    assert.match(result.text, /休息：3／4/);
    assert.match(result.text, /読書：2／2（達成）/);
  });

  it('rejects ranges that are too long', async () => {
    const result = await tool(key, 'list_schedule', { start_date: '2026-12-01', end_date: '2027-06-01' });
    assert.equal(result.isError, true);
  });

  it('queues proposals for the app without saving them', async () => {
    const result = await tool(key, 'propose_event', { title: '友達とご飯', start: '2026-12-05T18:00', note: 'Muse経由' });
    assert.match(result.text, /まだ予定には入っていません/);
    assert.match(result.text, /12\/5\(土\) 18:00–20:00/);

    const pending = await call('GET', '/v1/mcp/proposals', undefined, token);
    const { proposals } = await pending.json();
    assert.equal(proposals.length, 1);
    assert.equal(proposals[0].title, '友達とご飯');
    assert.equal(proposals[0].start, '2026-12-05T18:00:00+09:00');
    assert.equal(proposals[0].end, '2026-12-05T20:00:00+09:00');

    const ack = await call('POST', '/v1/mcp/proposals/ack', { ids: [proposals[0].id] }, token);
    assert.equal((await ack.json()).acknowledged, 1);
    const after = await (await call('GET', '/v1/mcp/proposals', undefined, token)).json();
    assert.equal(after.proposals.length, 0);

    const status = await tool(key, 'list_proposals');
    assert.match(status.text, /友達とご飯.*アプリで本人の確認待ち/);
  });

  it('rejects a proposal with a bad time', async () => {
    const result = await tool(key, 'propose_event', { title: 'x', start: '来週' });
    assert.equal(result.isError, true);
  });

  it('stops the old key when a new one is issued, and on revoke', async () => {
    const response = await call('POST', '/v1/mcp/key', undefined, token);
    const { key: newKey } = await response.json();
    assert.equal((await rpc(key, 'tools/list')).status, 401);
    assert.equal((await rpc(newKey, 'tools/list')).status, 200);
    await call('DELETE', '/v1/mcp/key', undefined, token);
    assert.equal((await rpc(newKey, 'tools/list')).status, 401);
  });

  it('only accepts POST on /mcp', async () => {
    const response = await fetch(`${base}/mcp`);
    assert.equal(response.status, 405);
  });
});

describe('FirestoreStore', () => {
  it('stores each document as one JSON string with the service account token', async () => {
    const calls = [];
    const docs = new Map();
    const fakeFetch = async (url, init = {}) => {
      calls.push({ url, init });
      if (url.includes('metadata.google.internal')) {
        return new Response(JSON.stringify({ access_token: 'tok', expires_in: 3600 }), { status: 200 });
      }
      if (init.method === 'PATCH') {
        docs.set(url, JSON.parse(init.body));
        return new Response('{}', { status: 200 });
      }
      if (init.method === 'DELETE') {
        docs.delete(url);
        return new Response('{}', { status: 200 });
      }
      return docs.has(url) ? new Response(JSON.stringify(docs.get(url)), { status: 200 }) : new Response('{}', { status: 404 });
    };
    const store = new FirestoreStore({ projectId: 'demo', fetchImpl: fakeFetch });
    assert.equal(await store.get('mira_users', 'abc'), null);
    await store.put('mira_users', 'abc', { hello: '余白' });
    assert.deepEqual(await store.get('mira_users', 'abc'), { hello: '余白' });
    await store.delete('mira_users', 'abc');
    assert.equal(await store.get('mira_users', 'abc'), null);
    const firestoreCall = calls.find((c) => c.url.startsWith('https://firestore.googleapis.com/v1/projects/demo/'));
    assert.equal(firestoreCall.init.headers.Authorization, 'Bearer tok');
    assert.equal(calls.filter((c) => c.url.includes('metadata')).length, 1);
  });
});
