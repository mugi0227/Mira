// Asks Gemini to read a calendar screenshot and answer with schema-shaped JSON.
// Keep the prompt and schema in step with GeminiCalendarExtractor.swift.

export const DEFAULT_MODEL = 'gemini-4-neon';

export const RESPONSE_SCHEMA = {
  type: 'OBJECT',
  properties: {
    events: {
      type: 'ARRAY',
      items: {
        type: 'OBJECT',
        properties: {
          title: { type: 'STRING' },
          date: { type: 'STRING', description: 'yyyy-MM-dd' },
          endDate: { type: 'STRING', description: 'yyyy-MM-dd, multi-day only' },
          startTime: { type: 'STRING', description: 'HH:mm or empty' },
          endTime: { type: 'STRING', description: 'HH:mm or empty' },
          allDay: { type: 'BOOLEAN' },
          kind: {
            type: 'STRING',
            enum: ['event', 'memo', 'margin', 'birthday'],
            description: 'event=time-occupying plan, memo=non-occupying note/reminder/deadline, margin=intentional rest or self-time, birthday=birthday'
          },
          marginKind: {
            type: 'STRING',
            enum: ['rest', 'reading', 'personalProject', 'importantPeople', 'custom'],
            description: 'Only when kind is margin'
          },
          isImportantTime: {
            type: 'BOOLEAN',
            description: 'True only when kind is event and clearly time with important people (partner, family, close friend)'
          },
          confidence: { type: 'NUMBER' }
        },
        required: ['title', 'date', 'allDay', 'kind']
      }
    }
  },
  required: ['events']
};

export function prompt(today) {
  return [
    'これはカレンダー画面のスクリーンショット、またはPC画面を撮った写真です（斜め・ちらつき模様があっても読んでください）。',
    '画面に表示されている予定を、すべて抜き出してJSONで返してください。',
    `- まず画面上部の年月を読み、各日付を yyyy-MM-dd に直す。前後の月のグレーの日付も正しい年月にする。年が書かれていなければ ${today} に近い年。`,
    '- 時刻が書かれていれば startTime（HH:mm）。終了時刻があれば endTime。時刻がなければ allDay を true。',
    '- 何日にもまたがる帯は、始まりの日を date、終わりの日を endDate にする。',
    '- title は画面の文字どおり。時刻の文字は title に含めない。途中で切れていれば見えている分だけにし、推測で補わない。',
    '- 各項目を Mira のカレンダー種別（kind）に分類する：',
    '  - "event": 実際に時間を使う通常の予定（仕事・バイト・会議・通院・美容院・食事・遊び・ライブ・旅行・試験など）。',
    '  - "memo": 時間を占有しないメモ・リマインダー・お知らせ（発売日・配信/公開/受付/予約開始・抽選/当選発表・締切/提出/支払期限・宝くじ・ゴミ出し・記念日・競馬のレース名やイベント開催日だけの記載など。時刻が書いてあっても本人の拘束時間でなければ memo にする）。',
    '  - "margin": 休息や自分時間のために意図的に確保した余白予定（休息・休み・何もしない・リフレッシュ・読書・映画鑑賞・個人開発・やりたいことなど）。kind が "margin" のときは marginKind も選ぶ（"rest"=何もしない・休息 / "reading"=読書・映像 / "personalProject"=やりたいこと / "importantPeople"=大切な人との時間 / "custom"=自分の余白）。',
    '  - "birthday": 誰かの誕生日（allDay は true）。',
    '- kind が "event" で、恋人・家族・親友など大切な人との時間と明確にわかる場合は isImportantTime を true にする（それ以外は false）。',
    '- 読み取りや分類に自信がない予定は confidence を 0.5 以下にする。',
    '- 予定がない日や、カレンダー以外の部分（ブラウザ、タスクバー、広告）は無視する。'
  ].join('\n');
}

export function requestBody({ imageBase64, mimeType, today }) {
  return {
    contents: [{
      role: 'user',
      parts: [
        { text: prompt(today) },
        { inlineData: { mimeType, data: imageBase64 } }
      ]
    }],
    generationConfig: {
      responseMimeType: 'application/json',
      responseSchema: RESPONSE_SCHEMA,
      temperature: 0
    }
  };
}

/** Returns `{ events: [...] }` or throws an Error with `status`. */
export async function readCalendarImage({ fetchImpl, apiKey, model, imageBase64, mimeType, today }) {
  const url = `https://generativelanguage.googleapis.com/v1beta/models/${encodeURIComponent(model)}:generateContent`;
  const response = await fetchImpl(url, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json', 'x-goog-api-key': apiKey },
    body: JSON.stringify(requestBody({ imageBase64, mimeType, today }))
  });
  const payload = await response.json().catch(() => ({}));
  if (!response.ok) {
    const error = new Error(payload?.error?.message ?? `Gemini returned ${response.status}`);
    error.status = 502;
    throw error;
  }
  const text = (payload?.candidates?.[0]?.content?.parts ?? []).map((part) => part.text ?? '').join('');
  let parsed;
  try {
    parsed = JSON.parse(text);
  } catch {
    const error = new Error('Gemini did not return JSON');
    error.status = 502;
    throw error;
  }
  return { events: Array.isArray(parsed?.events) ? parsed.events : [] };
}
