import { createHash } from 'node:crypto';

/** Stable document id that never puts a raw Apple user id or key into a path. */
export function hashId(value) {
  return createHash('sha256').update(String(value)).digest('hex');
}

/** Keeps everything in this process. Fine for tests and local runs; lost on restart. */
export class MemoryStore {
  constructor() {
    this.docs = new Map();
  }

  async get(collection, id) {
    const value = this.docs.get(`${collection}/${id}`);
    return value === undefined ? null : structuredClone(value);
  }

  async put(collection, id, value) {
    this.docs.set(`${collection}/${id}`, structuredClone(value));
  }

  async delete(collection, id) {
    this.docs.delete(`${collection}/${id}`);
  }
}

const METADATA = 'http://metadata.google.internal/computeMetadata/v1';

/**
 * Firestore through its REST API with the Cloud Run service account, so the
 * server needs no extra dependency. Each document holds one JSON string.
 */
export class FirestoreStore {
  constructor({ projectId, fetchImpl = fetch, now = () => Date.now() }) {
    this.projectId = projectId;
    this.fetchImpl = fetchImpl;
    this.now = now;
    this.token = null;
  }

  async accessToken() {
    if (this.token && this.token.expiresAt > this.now() + 60_000) return this.token.value;
    const response = await this.fetchImpl(`${METADATA}/instance/service-accounts/default/token`, {
      headers: { 'Metadata-Flavor': 'Google' }
    });
    if (!response.ok) throw new Error(`metadata token ${response.status}`);
    const body = await response.json();
    this.token = { value: body.access_token, expiresAt: this.now() + Number(body.expires_in ?? 300) * 1000 };
    return this.token.value;
  }

  async projectIdValue() {
    if (this.projectId) return this.projectId;
    const response = await this.fetchImpl(`${METADATA}/project/project-id`, { headers: { 'Metadata-Flavor': 'Google' } });
    if (!response.ok) throw new Error(`metadata project ${response.status}`);
    this.projectId = (await response.text()).trim();
    return this.projectId;
  }

  async url(collection, id) {
    const project = await this.projectIdValue();
    return `https://firestore.googleapis.com/v1/projects/${encodeURIComponent(project)}/databases/(default)/documents/${encodeURIComponent(collection)}/${encodeURIComponent(id)}`;
  }

  async request(method, collection, id, body) {
    const response = await this.fetchImpl(await this.url(collection, id), {
      method,
      headers: { Authorization: `Bearer ${await this.accessToken()}`, 'Content-Type': 'application/json' },
      body: body === undefined ? undefined : JSON.stringify(body)
    });
    return response;
  }

  async get(collection, id) {
    const response = await this.request('GET', collection, id);
    if (response.status === 404) return null;
    if (!response.ok) throw new Error(`firestore get ${response.status}`);
    const doc = await response.json();
    const text = doc?.fields?.data?.stringValue;
    return typeof text === 'string' ? JSON.parse(text) : null;
  }

  async put(collection, id, value) {
    const response = await this.request('PATCH', collection, id, {
      fields: { data: { stringValue: JSON.stringify(value) } }
    });
    if (!response.ok) throw new Error(`firestore put ${response.status}`);
  }

  async delete(collection, id) {
    const response = await this.request('DELETE', collection, id);
    if (!response.ok && response.status !== 404) throw new Error(`firestore delete ${response.status}`);
  }
}

export function createStore(env, { fetchImpl = fetch } = {}) {
  if (env.MIRA_STORE === 'firestore') {
    return new FirestoreStore({ projectId: env.GOOGLE_CLOUD_PROJECT, fetchImpl });
  }
  return new MemoryStore();
}
