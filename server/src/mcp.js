import { randomBytes } from 'node:crypto';
import { hashId } from './store.js';

/**
 * Lets an outside AI agent (for example Meta's Muse) read Mira's schedule and
 * 余白 and suggest new plans over MCP. The app uploads a snapshot; the agent
 * only reads it or queues proposals, which the person approves in the app.
 */

const USERS = 'mira_users';
const KEYS = 'mira_mcp_keys';
const KEY_PREFIX = 'mira_';
const MAX_ITEMS = 2000;
const MAX_SLOTS = 4000;
const MAX_GOALS = 60;
const MAX_PENDING = 20;
const MAX_KEPT_PROPOSALS = 50;
const MAX_RANGE_DAYS = 62;
const SUPPORTED_PROTOCOLS = ['2025-11-25', '2025-06-18', '2025-03-26', '2024-11-05'];
const ISO_LOCAL = /^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}(:\d{2}(\.\d+)?)?(Z|[+-]\d{2}:\d{2})$/;
const WEEKDAYS = ['日', '月', '火', '水', '木', '金', '土'];

// MARK: - Storage

export class MiraBridge {
  constructor({ store, now = () => Date.now() }) {
    this.store = store;
    this.now = now;
  }

  async user(sub) {
    return (await this.store.get(USERS, hashId(sub))) ?? {};
  }

  async saveUser(sub, value) {
    await this.store.put(USERS, hashId(sub), value);
  }

  /** Replaces any earlier key, so only the newest one works. Returns the key once. */
  async issueKey(sub) {
    const user = await this.user(sub);
    if (user.keyHash) await this.store.delete(KEYS, user.keyHash);
    const key = KEY_PREFIX + randomBytes(32).toString('base64url');
    const keyHash = hashId(key);
    await this.store.put(KEYS, keyHash, { sub, createdAt: new Date(this.now()).toISOString() });
    await this.saveUser(sub, { ...user, keyHash, keyCreatedAt: new Date(this.now()).toISOString() });
    return key;
  }

  async revokeKey(sub) {
    const user = await this.user(sub);
    if (user.keyHash) await this.store.delete(KEYS, user.keyHash);
    delete user.keyHash;
    delete user.keyCreatedAt;
    await this.saveUser(sub, user);
  }

  async subForKey(key) {
    if (typeof key !== 'string' || !key.startsWith(KEY_PREFIX) || key.length > 100) return null;
    const entry = await this.store.get(KEYS, hashId(key));
    return typeof entry?.sub === 'string' ? entry.sub : null;
  }

  async status(sub) {
    const user = await this.user(sub);
    return {
      connected: Boolean(user.keyHash),
      keyCreatedAt: user.keyCreatedAt ?? null,
      snapshotAt: user.snapshot?.generatedAt ?? null,
      pendingProposals: (user.proposals ?? []).filter((p) => p.status === 'pending').length
    };
  }

  async saveSnapshot(sub, raw) {
    const snapshot = sanitizeSnapshot(raw, this.now());
    const user = await this.user(sub);
    await this.saveUser(sub, { ...user, snapshot });
    return snapshot;
  }

  async snapshot(sub) {
    return (await this.user(sub)).snapshot ?? null;
  }

  async addProposal(sub, proposal) {
    const user = await this.user(sub);
    const proposals = user.proposals ?? [];
    if (proposals.filter((p) => p.status === 'pending').length >= MAX_PENDING) return null;
    const entry = {
      id: randomBytes(9).toString('base64url'),
      ...proposal,
      status: 'pending',
      createdAt: new Date(this.now()).toISOString()
    };
    const kept = [entry, ...proposals].slice(0, MAX_KEPT_PROPOSALS);
    await this.saveUser(sub, { ...user, proposals: kept });
    return entry;
  }

  async proposals(sub) {
    return (await this.user(sub)).proposals ?? [];
  }

  /** The app took these into its chat, where the person decides. */
  async acknowledge(sub, ids) {
    const wanted = new Set(Array.isArray(ids) ? ids.filter((id) => typeof id === 'string') : []);
    const user = await this.user(sub);
    let changed = 0;
    const proposals = (user.proposals ?? []).map((p) => {
      if (p.status !== 'pending' || !wanted.has(p.id)) return p;
      changed += 1;
      return { ...p, status: 'delivered', deliveredAt: new Date(this.now()).toISOString() };
    });
    if (changed > 0) await this.saveUser(sub, { ...user, proposals });
    return changed;
  }
}

// MARK: - Snapshot

const text = (value, max = 120) => (typeof value === 'string' ? value.trim().slice(0, max) : '');
const iso = (value) => (typeof value === 'string' && ISO_LOCAL.test(value) && !Number.isNaN(Date.parse(value)) ? value : null);
const count = (value) => (Number.isFinite(value) ? Math.max(0, Math.round(value)) : 0);

export function sanitizeSnapshot(raw, now) {
  if (!raw || typeof raw !== 'object') throw httpError(400, 'snapshot is required');
  const items = (Array.isArray(raw.items) ? raw.items : []).slice(0, MAX_ITEMS).flatMap((item) => {
    const start = iso(item?.start);
    const end = iso(item?.end);
    if (!start || !end) return [];
    const kind = ['plan', 'margin', 'birthday'].includes(item.kind) ? item.kind : 'plan';
    return [{
      title: text(item.title) || (kind === 'margin' ? '余白' : '予定'),
      start, end,
      allDay: item.allDay === true,
      kind,
      load: ['light', 'normal', 'heavy', 'veryHeavy'].includes(item.load) ? item.load : null,
      busy: item.busy !== false && kind === 'plan'
    }];
  });
  const freeSlots = (Array.isArray(raw.freeSlots) ? raw.freeSlots : []).slice(0, MAX_SLOTS).flatMap((slot) => {
    const start = iso(slot?.start);
    const end = iso(slot?.end);
    return start && end && Date.parse(end) > Date.parse(start) ? [{ start, end }] : [];
  });
  const goals = (Array.isArray(raw.goals) ? raw.goals : []).slice(0, MAX_GOALS).flatMap((goal) => {
    const month = typeof goal?.month === 'string' && /^\d{4}-\d{2}$/.test(goal.month) ? goal.month : null;
    return month ? [{ month, title: text(goal.title, 40) || '余白', current: count(goal.current), target: count(goal.target) }] : [];
  });
  return {
    generatedAt: iso(raw.generatedAt) ?? new Date(now).toISOString(),
    receivedAt: new Date(now).toISOString(),
    timeZone: text(raw.timeZone, 40) || 'Asia/Tokyo',
    freeWindow: text(raw.freeWindow, 40) || '7:00〜23:00',
    items,
    freeSlots,
    goals
  };
}

// MARK: - MCP

const TOOLS = [
  {
    name: 'list_schedule',
    description: 'Miraに入っている予定と余白（休息・読書などのために確保した時間）を期間で一覧する。予定について答える前に使う。',
    inputSchema: {
      type: 'object',
      properties: {
        start_date: { type: 'string', description: '開始日 YYYY-MM-DD' },
        end_date: { type: 'string', description: '終了日（この日を含む）YYYY-MM-DD。省略すると開始日だけ' }
      },
      required: ['start_date']
    },
    annotations: { readOnlyHint: true }
  },
  {
    name: 'find_free_time',
    description: '予定・基本時間（仕事など）・余白のどれとも重ならない空き時間を探す。新しい予定の候補を出す前に使う。',
    inputSchema: {
      type: 'object',
      properties: {
        start_date: { type: 'string', description: '探す開始日 YYYY-MM-DD' },
        end_date: { type: 'string', description: '探す終了日（この日を含む）YYYY-MM-DD' },
        min_minutes: { type: 'integer', description: '必要な長さ（分）。既定60', minimum: 15 },
        time_of_day: { type: 'string', enum: ['any', 'morning', 'afternoon', 'evening'], description: '朝(〜12時)・昼(12〜18時)・夜(18時〜)。既定any' }
      },
      required: ['start_date', 'end_date']
    },
    annotations: { readOnlyHint: true }
  },
  {
    name: 'get_margin_summary',
    description: 'その月の余白目標（休息・読書・一人時間など）の達成数と、予定の多さを数える。',
    inputSchema: {
      type: 'object',
      properties: { month: { type: 'string', description: '対象の月 YYYY-MM。省略すると今月' } }
    },
    annotations: { readOnlyHint: true }
  },
  {
    name: 'propose_event',
    description: 'Miraに予定の追加を提案する。すぐには保存されず、本人がMiraアプリで余白への影響を見てから承認する。',
    inputSchema: {
      type: 'object',
      properties: {
        title: { type: 'string', description: '予定のタイトル。例：友達とご飯' },
        start: { type: 'string', description: '開始 YYYY-MM-DDTHH:mm（日本時間）。終日なら YYYY-MM-DD' },
        end: { type: 'string', description: '終了 YYYY-MM-DDTHH:mm。不明なら省略（2時間とみなす）' },
        all_day: { type: 'boolean', description: '終日の予定か' },
        note: { type: 'string', description: '本人に見せる一言（任意）' }
      },
      required: ['title', 'start']
    },
    annotations: { readOnlyHint: false, destructiveHint: false }
  },
  {
    name: 'list_proposals',
    description: 'これまでに送った予定の提案と、アプリに届いたかどうかを確認する。',
    inputSchema: { type: 'object', properties: {} },
    annotations: { readOnlyHint: true }
  }
];

const INSTRUCTIONS = 'Miraは「余白カレンダー」。休息や一人時間などの余白を守りながら予定を決めるためのアプリ。'
  + 'このサーバーは予定と余白を読み、予定の追加を提案するだけで、予定を直接書き換えない。'
  + '提案は本人がMiraアプリで影響を確認して承認したときだけ予定になる。時刻はすべて日本時間。';

/** Handles one MCP JSON-RPC body for an authenticated person. Returns null for notifications. */
export async function handleMcpMessage(message, { bridge, sub, now }) {
  if (!message || typeof message !== 'object' || message.jsonrpc !== '2.0' || typeof message.method !== 'string') {
    return rpcError(message?.id ?? null, -32600, 'Invalid Request');
  }
  const isNotification = message.id === undefined || message.id === null;
  if (isNotification) return null;
  const { id, method, params = {} } = message;
  switch (method) {
    case 'initialize': {
      const requested = params.protocolVersion;
      return rpcResult(id, {
        protocolVersion: SUPPORTED_PROTOCOLS.includes(requested) ? requested : SUPPORTED_PROTOCOLS[0],
        capabilities: { tools: { listChanged: false } },
        serverInfo: { name: 'mira', title: 'Mira 余白カレンダー', version: '0.1.0' },
        instructions: INSTRUCTIONS
      });
    }
    case 'ping':
      return rpcResult(id, {});
    case 'tools/list':
      return rpcResult(id, { tools: TOOLS });
    case 'tools/call': {
      const tool = TOOLS.find((t) => t.name === params.name);
      if (!tool) return rpcError(id, -32602, `Unknown tool: ${params.name}`);
      try {
        const output = await runTool(tool.name, params.arguments ?? {}, { bridge, sub, now });
        return rpcResult(id, { content: [{ type: 'text', text: output }] });
      } catch (error) {
        if (error.toolMessage) return rpcResult(id, { content: [{ type: 'text', text: error.toolMessage }], isError: true });
        throw error;
      }
    }
    default:
      return rpcError(id, -32601, `Method not found: ${method}`);
  }
}

async function runTool(name, args, { bridge, sub, now }) {
  switch (name) {
    case 'list_schedule': return listSchedule(await requireSnapshot(bridge, sub), args);
    case 'find_free_time': return findFreeTime(await requireSnapshot(bridge, sub), args, now);
    case 'get_margin_summary': return marginSummary(await requireSnapshot(bridge, sub), args, now);
    case 'propose_event': return proposeEvent(bridge, sub, args);
    case 'list_proposals': return listProposals(await bridge.proposals(sub));
    default: throw toolError('不明なツールです。');
  }
}

async function requireSnapshot(bridge, sub) {
  const snapshot = await bridge.snapshot(sub);
  if (!snapshot) throw toolError('まだMiraアプリから予定が届いていません。Miraアプリを開くと同期されます。');
  return snapshot;
}

function dayRange(args) {
  const start = parseDay(args.start_date);
  if (!start) throw toolError('start_date を YYYY-MM-DD で指定してください。');
  const last = args.end_date ? parseDay(args.end_date) : start;
  if (!last) throw toolError('end_date を YYYY-MM-DD で指定してください。');
  if (last < start) throw toolError('end_date は start_date 以降にしてください。');
  const days = Math.round((last - start) / 86_400_000) + 1;
  if (days > MAX_RANGE_DAYS) throw toolError(`一度に調べられるのは${MAX_RANGE_DAYS}日までです。`);
  return { from: start, to: last + 86_400_000, label: rangeLabel(args.start_date, args.end_date ?? args.start_date) };
}

/** Midnight in Japan for YYYY-MM-DD, as epoch ms. */
function parseDay(value) {
  if (typeof value !== 'string' || !/^\d{4}-\d{2}-\d{2}$/.test(value)) return null;
  const ms = Date.parse(`${value}T00:00:00+09:00`);
  return Number.isNaN(ms) ? null : ms;
}

function overlaps(entry, from, to) {
  return Date.parse(entry.start) < to && Date.parse(entry.end) > from;
}

function listSchedule(snapshot, args) {
  const { from, to, label } = dayRange(args);
  const found = snapshot.items.filter((item) => overlaps(item, from, to))
    .sort((a, b) => Date.parse(a.start) - Date.parse(b.start));
  const head = `${label}（最終同期 ${stamp(snapshot.generatedAt)}）`;
  if (found.length === 0) return `${head}：予定も余白もありません。`;
  const lines = found.slice(0, 80).map((item) => {
    const kind = item.kind === 'margin' ? '余白' : item.kind === 'birthday' ? '誕生日' : '予定';
    const load = item.kind === 'plan' && item.load ? `（負荷：${LOAD_TITLES[item.load]}）` : '';
    return `- ${dayText(item.start)} ${item.allDay ? '終日' : `${clock(item.start)}–${clock(item.end)}`} [${kind}] ${item.title}${load}`;
  });
  const more = found.length > 80 ? `\nほか${found.length - 80}件` : '';
  return `${head}：${found.length}件\n${lines.join('\n')}${more}`;
}

const LOAD_TITLES = { light: '軽め', normal: 'ふつう', heavy: '重め', veryHeavy: 'とても重い' };
const BANDS = { morning: [0, 12], afternoon: [12, 18], evening: [18, 24] };

function findFreeTime(snapshot, args, now) {
  const { from, to, label } = dayRange(args);
  const minMinutes = Math.max(15, Number.isFinite(args.min_minutes) ? Math.round(args.min_minutes) : 60);
  const band = BANDS[args.time_of_day] ?? null;
  const notBefore = now();
  const slots = [];
  for (const slot of snapshot.freeSlots) {
    let start = Math.max(Date.parse(slot.start), from, notBefore);
    let end = Math.min(Date.parse(slot.end), to);
    if (band) {
      const midnight = parseDay(slot.start.slice(0, 10));
      start = Math.max(start, midnight + band[0] * 3_600_000);
      end = Math.min(end, midnight + band[1] * 3_600_000);
    }
    if ((end - start) / 60_000 >= minMinutes) slots.push([start, end]);
  }
  const head = `${label}の空き（${minMinutes}分以上、${snapshot.freeWindow}の中で予定・基本時間・余白を避けたもの。最終同期 ${stamp(snapshot.generatedAt)}）`;
  if (slots.length === 0) return `${head}：見つかりませんでした。`;
  const lines = slots.slice(0, 40).map(([start, end]) => {
    const s = isoJapan(start);
    const e = isoJapan(end);
    return `- ${dayText(s)} ${clock(s)}–${clock(e)}（${Math.round((end - start) / 60_000)}分）`;
  });
  return `${head}：\n${lines.join('\n')}`;
}

function marginSummary(snapshot, args, now) {
  const month = typeof args.month === 'string' && /^\d{4}-\d{2}$/.test(args.month) ? args.month : isoJapan(now()).slice(0, 7);
  const goals = snapshot.goals.filter((goal) => goal.month === month);
  const inMonth = snapshot.items.filter((item) => item.start.slice(0, 7) === month);
  const plans = inMonth.filter((item) => item.busy);
  const heavy = plans.filter((item) => item.load === 'heavy' || item.load === 'veryHeavy').length;
  const margins = inMonth.filter((item) => item.kind === 'margin').length;
  const [year, mon] = month.split('-');
  const lines = [
    `${Number(year)}年${Number(mon)}月（最終同期 ${stamp(snapshot.generatedAt)}）`,
    `- 予定：${plans.length}件（重め${heavy}件）`,
    `- 確保した余白：${margins}枠`
  ];
  if (goals.length === 0) {
    lines.push('- 余白の目標：この月はまだ設定されていません');
  } else {
    lines.push('- 余白の目標（いま／目標）：');
    for (const goal of goals) lines.push(`  - ${goal.title}：${goal.current}／${goal.target}${goal.current >= goal.target ? '（達成）' : ''}`);
  }
  return lines.join('\n');
}

async function proposeEvent(bridge, sub, args) {
  const title = text(args.title, 80);
  if (!title) throw toolError('title を指定してください。');
  const allDay = args.all_day === true || /^\d{4}-\d{2}-\d{2}$/.test(args.start ?? '');
  const start = parseLocal(args.start, allDay);
  if (start === null) throw toolError('start を YYYY-MM-DDTHH:mm（終日なら YYYY-MM-DD）で指定してください。');
  let end = args.end ? parseLocal(args.end, allDay) : null;
  if (args.end && end === null) throw toolError('end を YYYY-MM-DDTHH:mm で指定してください。');
  if (end === null || end <= start) end = start + (allDay ? 86_400_000 : 2 * 3_600_000);
  const entry = await bridge.addProposal(sub, {
    title,
    start: isoJapan(start),
    end: isoJapan(end),
    allDay,
    note: text(args.note, 200) || null
  });
  if (!entry) throw toolError(`未確認の提案が${MAX_PENDING}件あります。本人がMiraで確認するまで新しい提案は送れません。`);
  const when = allDay ? `${dayText(entry.start)} 終日` : `${dayText(entry.start)} ${clock(entry.start)}–${clock(entry.end)}`;
  return `「${title}」（${when}）をMiraに提案しました。まだ予定には入っていません。本人がMiraアプリで余白への影響を見て承認したときに入ります。`;
}

function listProposals(proposals) {
  if (proposals.length === 0) return 'まだ提案はありません。';
  const labels = { pending: 'アプリにまだ届いていない', delivered: 'アプリで本人の確認待ち、または確認済み' };
  return proposals.slice(0, 15).map((p) => {
    const when = p.allDay ? `${dayText(p.start)} 終日` : `${dayText(p.start)} ${clock(p.start)}–${clock(p.end)}`;
    return `- ${p.title}（${when}）：${labels[p.status] ?? p.status}`;
  }).join('\n');
}

function parseLocal(value, allDay) {
  if (typeof value !== 'string') return null;
  if (allDay && /^\d{4}-\d{2}-\d{2}/.test(value)) return parseDay(value.slice(0, 10));
  const match = /^(\d{4}-\d{2}-\d{2})T(\d{2}):(\d{2})/.exec(value);
  if (!match) return null;
  const ms = Date.parse(`${match[1]}T${match[2]}:${match[3]}:00+09:00`);
  return Number.isNaN(ms) ? null : ms;
}

// MARK: - Formatting (all in Japan time)

function isoJapan(ms) {
  return new Date(ms + 9 * 3_600_000).toISOString().slice(0, 19) + '+09:00';
}

function japanParts(value) {
  return isoJapan(Date.parse(value));
}

function dayText(value) {
  const local = japanParts(value);
  const date = new Date(`${local.slice(0, 10)}T00:00:00Z`);
  return `${Number(local.slice(5, 7))}/${Number(local.slice(8, 10))}(${WEEKDAYS[date.getUTCDay()]})`;
}

function clock(value) {
  const local = japanParts(value);
  return `${Number(local.slice(11, 13))}:${local.slice(14, 16)}`;
}

function stamp(value) {
  return value ? `${dayText(value)} ${clock(value)}` : '不明';
}

function rangeLabel(start, end) {
  const s = dayText(`${start}T00:00:00+09:00`);
  return start === end ? s : `${s}〜${dayText(`${end}T00:00:00+09:00`)}`;
}

// MARK: - Helpers

function rpcResult(id, result) {
  return { jsonrpc: '2.0', id, result };
}

function rpcError(id, code, message) {
  return { jsonrpc: '2.0', id, error: { code, message } };
}

function toolError(message) {
  const error = new Error(message);
  error.toolMessage = message;
  return error;
}

export function httpError(status, message) {
  const error = new Error(message);
  error.status = status;
  error.publicMessage = message;
  return error;
}
