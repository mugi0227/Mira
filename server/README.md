# Mira import server

Reads calendar screenshots with Gemini for signed-in, premium Mira accounts.
The Gemini key lives only here (Secret Manager); the app never sees it.

## Endpoints

| Method | Path | Auth | Purpose |
|---|---|---|---|
| POST | `/v1/session` | Sign in with Apple identity token in body | Verifies the token with Apple's public keys and returns a 30-day session token plus the account (`premium`, `profile`) |
| GET | `/v1/account` | `Bearer <session>` | Current account |
| POST | `/v1/calendar-import` | `Bearer <session>`, premium only | `{ imageBase64, mimeType, today }` → `{ events: [...] }` |
| GET | `/healthz` | — | Liveness |
| GET | `/v1/mcp/status` | `Bearer <session>`, premium | Whether an MCP key exists, last snapshot time, pending proposals |
| POST | `/v1/mcp/key` | `Bearer <session>`, premium | Issues a new MCP key (replaces the old one) → `{ key, endpoint }`, shown once |
| DELETE | `/v1/mcp/key` | `Bearer <session>`, premium | Stops the MCP key |
| PUT | `/v1/mcp/snapshot` | `Bearer <session>`, premium | The app uploads its schedule, 余白, free time and goal progress |
| GET | `/v1/mcp/proposals` | `Bearer <session>`, premium | Proposals from the agent that the app has not taken yet |
| POST | `/v1/mcp/proposals/ack` | `Bearer <session>`, premium | `{ ids }` the app put into its chat |
| POST | `/mcp` | `Bearer <MCP key>` | MCP (streamable HTTP, JSON responses) for an outside agent such as Meta's Muse |

Accounts are listed in `ACCOUNTS` by Sign in with Apple user id (`sub`):

```json
{"001234.abcdef0123456789.0123": {"premium": true, "profile": "mira"}}
```

The app shows a person's user id under Settings → アカウント after they sign in, so it can be copied here.

## MCP bridge (Muse and other agents)

`/mcp` speaks the Model Context Protocol over HTTP POST (JSON-RPC, JSON responses, no SSE).
An agent connects with the URL and the key as a Bearer token. Tools:

| Tool | What it does |
|---|---|
| `list_schedule` | Plans and 余白 for a date range (Japan time) |
| `find_free_time` | Free stretches between 7:00 and 23:00 that avoid plans, base hours and 余白 |
| `get_margin_summary` | A month's 余白 goals (current / target) and how busy it is |
| `propose_event` | Queues a new plan. Nothing is saved: the app shows it as a chat card with Mira's impact check, and the person decides |
| `list_proposals` | Whether past proposals reached the app |

The agent never writes to the calendar. The app uploads a snapshot (about a week back and three months ahead)
whenever the calendar changes and the person has turned sharing on in Settings → Museとつなぐ.
Event titles leave the device for this; nothing is logged.

Keys are random, stored only as SHA-256 hashes, and a new key stops the old one.

### Storage

Set `MIRA_STORE=firestore` on Cloud Run so keys, snapshots and proposals survive restarts and scale-to-zero.
Without it everything is kept in memory and is lost whenever the instance stops.

```bash
gcloud services enable firestore.googleapis.com
gcloud firestore databases create --location=asia-northeast1
# Let the Cloud Run service account read and write Firestore.
gcloud projects add-iam-policy-binding PROJECT_ID \
  --member=serviceAccount:PROJECT_NUMBER-compute@developer.gserviceaccount.com \
  --role=roles/datastore.user
gcloud run services update mira-import --region asia-northeast1 --update-env-vars MIRA_STORE=firestore
```

The server reaches Firestore through its REST API with the service account's token, so no extra package is needed.

## Configuration

| Variable | Required | Notes |
|---|---|---|
| `GEMINI_API_KEY` | yes | From Secret Manager |
| `SESSION_SECRET` | yes | ≥ 32 random bytes, from Secret Manager |
| `ACCOUNTS` | no | JSON above |
| `GEMINI_MODEL` | no | Default `gemini-3.8-flash` |
| `APPLE_BUNDLE_ID` | no | Default `jp.mugi.mira` |
| `DAILY_IMPORT_LIMIT` | no | Images per account per day, default 40 |
| `MIRA_STORE` | no | `firestore` to keep MCP keys, snapshots and proposals in Firestore; default in memory |
| `GOOGLE_CLOUD_PROJECT` | no | Firestore project; read from the metadata server when unset |

## Deploy to Cloud Run

```bash
gcloud services enable run.googleapis.com secretmanager.googleapis.com cloudbuild.googleapis.com
printf '%s' 'YOUR_GEMINI_KEY' | gcloud secrets create mira-gemini-key --data-file=-
openssl rand -base64 48 | tr -d '\n' | gcloud secrets create mira-session-secret --data-file=-

gcloud run deploy mira-import \
  --source . \
  --region asia-northeast1 \
  --allow-unauthenticated \
  --max-instances 1 \
  --memory 512Mi \
  --set-secrets GEMINI_API_KEY=mira-gemini-key:latest,SESSION_SECRET=mira-session-secret:latest \
  --set-env-vars 'ACCOUNTS={"MIRA_SUB":{"premium":true,"profile":"mira"}}'
```

`--allow-unauthenticated` only opens the door to the service; every endpoint
except `/healthz` and `/v1/session` requires a session, and importing also
requires a premium account. `--max-instances 1` keeps the daily limit exact
and caps cost.

## Test

```bash
npm ci
npm test
```
