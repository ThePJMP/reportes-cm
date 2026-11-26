# Plan — WhatsApp reports bot → Church Metrics (AI for Church Hackathon 2026)

> Provisional project name: `reportes-cm`.
> Category: **Operations and administration**. Deadline: **Friday Nov 27, 11:59 PM ET**.
> **Historical document.** This is the original hackathon plan, kept for context. It is no longer maintained and parts of it are superseded (for example, WhatsApp is now an optional integration and reports arrive privately from authorized leaders). For the current vision see [PRODUCT.md](PRODUCT.md); for the current state see the [README](../README.md).

## 1. The problem

Every week cell leaders send their report to the network's WhatsApp group
("Los Olivos: 1 supervisor, 2 líderes, 9 jóvenes, 1 invitado"). Someone has to read
each message and enter it by hand in Church Metrics, where the weekly, monthly and
"Breakdown by Week" reports live. That step is slow, falls behind and has errors.

**The solution:** a bot in the group that understands each report with Claude (even in
free text), uploads it to Church Metrics through the API and replies with what it
understood so the leader can confirm or correct it.

## 2. Scope

**In (MVP)**
- **Text** messages from the reports group (WAHA → webhook).
- Extraction with Claude: cell, meeting date and counts per category.
- Writing to Church Metrics: `POST /records.json` with `replaces: true` (a corrected
  report overwrites the previous one).
- The bot replies in the group, quoting the message, with a summary of what it captured,
  or with what it was missing to understand it.
- Admin configuration: keys (Church Metrics, WAHA, Anthropic), WhatsApp connection with
  QR, syncing campuses, categories and service times, and mapping.
- Report inbox: received, captured, to review and failed; the admin can correct and resend.
- "Template" page: the suggested report format for leaders and your Liquid template
  ready to copy (the API does **not** allow creating templates).

**Extra (after the core, before polish)**
- **Group commands:** `/resumen` (weekly totals by category and by group)
  and `/faltan` (groups that have not reported yet). Detected before calling the AI:
  they cost no tokens.
- **Automations (Oban cron, configurable time):**
  - Missing-reports reminder: "Faltan por reportar: SG 94, SG 227 🙏".
  - Weekly closing summary: groups that reported, total per category and
    comparison with the previous week.
- Everything comes from the reports stored in the app (no need to read Church Metrics).
  "Expected groups" = mapped, active campuses.
- **No** dashboards in the app: the weekly and monthly reports already live in
  Church Metrics (Liquid templates).

**Out of the MVP (if time allows, or later)**
- Audio (needs transcription, e.g. Whisper via Groq or OpenAI).
- Several organizations in the same installation (multi-tenant).
- Creating categories or campuses from the app (the API allows it: `POST /categories.json`).

## 3. Church Metrics model (generic, configured in the app)

Nothing is fixed in the code: the app **reads each organization's structure from the
API** and the admin maps it on screen.

- **Sync:** `GET /campuses.json`, `/categories.json` and `/service_times.json`
  (paginated) → local copy. A "Sync" button refreshes it; what was deleted in
  Church Metrics is marked inactive, not deleted.
- **Map categories:** for each Church Metrics category, the admin decides whether it
  goes in the report, what leaders call it ("Jóvenes") and its synonyms
  ("chavos", "jov"). Only active categories form the schema asked of Claude, so
  another church with "Adults / Kids / Visitors" works the same.
- **Map campuses:** aliases as leaders write them, their leaders' phones and a
  default service time.
- **Create missing categories** (optional): `POST /categories.json`.
- A record = one category × one campus × one service time × one date.

**Example configuration (Demo Network):** campus = cell; categories Supervisors,
Leaders, Youth, Guests; total attendance = the sum.

## 4. Technical design

Stack: Phoenix 1.8 + LiveView, Ash + AshPostgres, Oban (jobs with retries), Req,
AshCloak to encrypt keys.

```
WhatsApp (reports group)
   │  message
   ▼
WAHA ──webhook (HMAC)──► POST /webhooks/waha
                               │ stores Report (idempotent by message_id)
                               ▼
                         Oban: ParseReport ──► Claude (tool use, mapping schema)
                               │ validates
                               ▼
                         Oban: PostRecords ──► Church Metrics POST /records.json
                               │
                               ▼
                         WAHA sendText (reply_to) ──► "✅ Los Olivos, jue 20 nov: …"
```

### 4.1 Resources (Ash)
| Resource | Purpose |
|---|---|
| `Settings` (installation, 1 row) | Anthropic key and model; encrypted key, admin only. Church Metrics/WAHA settings live in `Organization`. |
| `Cm.Campus`, `Cm.Category`, `Cm.ServiceTime` | local copy synced from the API (id, name, time zone). |
| `CampusMapping` | campus → aliases as leaders write them ("Olivos", "Célula de Pablo"), their leaders' phones, default service time. |
| `RoleMapping` | per organization: role as leaders write it ("sublíder", "anfitriona") + synonyms → Church Metrics category. Several roles per category. Categories are **not** in the code: they come from each organization's sync. |
| `Report` | original message, sender phone, `message_id` (unique), status (`received` → `parsed` → `posted` / `needs_review` / `failed`), extraction as JSON, error. |
| `ReportRecord` | what was sent to Church Metrics: campus, category, service time, date, value and `cm_record_id`. |

### 4.2 HTTP clients (Req, all tested with `Req.Test`)
- **ChurchMetrics:** `X-Auth-User` / `X-Auth-Key` headers; `GET campuses.json`,
  `categories.json`, `service_times.json` (paginated via the `Link` header);
  `POST records.json`. Respects the 5,000/hour limit and retries 5xx through Oban.
- **WAHA:** create and start the session with an HMAC webhook, get the QR,
  `sendText` with `reply_to`. (Validate the exact endpoints against the WAHA version
  you install.)
- **Anthropic:** the same client we built for sg-admin, but with **tool use** to
  get schema'd JSON: `{campus_key, meeting_date, counts: {category: integer}, confidence, issues}`.

### 4.3 How a report is resolved
1. **Filter:** only `message` events from the configured `chat_id`, not from the bot
   itself and of text type. Everything else is ignored.
2. **Cell:** first by the **sender's phone** (mapping); otherwise by the alias in the
   text. If not identified → `needs_review` and the bot asks "empieza tu reporte con el
   nombre de tu célula".
3. **Date:** the one in the message; if absent, the campus's most recent meeting
   per its service time. Future dates or those more than 14 days back are rejected.
4. **Counts:** integers ≥ 0 per role, summed per category per `RoleMapping`. If the
   message's "Total" matches the sum, unmentioned categories go in as 0;
   if there is no total or it does not match → `needs_review`.
5. **Publish:** one `POST` per category with `replaces: true`. If one fails, only that
   one is retried.
6. **Reply** in the group quoting the original message.

### 4.3b What the sample reports taught us
- **The group always comes in the text** ("SG 221", "SG65", "Sg227", "HSG 232",
  "SG. Maple"). Aliases are normalized (case, spaces, dots and accents)
  before comparing.
- **There are more roles than categories:** supervisor, leader, sub-leader, support, pastor,
  host, youth, guests. The mapping is **role → category**, with several roles
  per category and gender variants.
- **Typos** ("liderer", "invitandos", "jovenes"): Claude resolves them and the synonym
  mapping helps.
- **The total is a free check:** all reports carry "Total N". If the sum does not match
  → `needs_review`. The total is **not** sent as a record.
- **Non-people are ignored** (🐕) as are names in parentheses.
- **No date:** the message's local date is used (they are sent the same night).
- **Sometimes with a photo:** the caption text is processed.

### 4.4 Privacy and security
- Only the **report text** and cell and category names go to Claude. If the leader
  writes people's names, the prompt asks to return only numbers.
- Keys are stored encrypted and never shown in full in the interface.
- The webhook is verified with HMAC; without a valid signature → `401`.
- **WhatsApp:** WAHA uses WhatsApp Web (unofficial). Use a **dedicated number** for the
  bot, never a personal one.

## 5. Tests (before the code)
| # | What it tests |
|---|---|
| T1 | Church Metrics client: headers, `.json`, `Link` pagination, `POST records` with the right payload, 4xx/5xx/415 |
| T2 | Sync: creates and updates campuses, categories and service times without duplicating |
| T3 | Webhook: valid/invalid HMAC, ignores other chats, bot messages and non-text; idempotent by `message_id` |
| T4 | Extraction: with fixed Claude responses (`Req.Test`) for **invented sample reports** (different formats) produces the expected JSON |
| T5 | Resolution: cell by phone > alias; default, future or old date; missing categories; invalid values |
| T6 | Publishing: one record per category, `replaces: true`, `service_date_time` in the campus zone; retries only the one that failed |
| T7 | Group reply: correct summary, and a help message on `needs_review` |
| T8 | Configuration (LiveView): save keys (masked), map campuses and categories, connect with QR |
| T9 | Inbox: correct a `needs_review` report and publish it |
| T10 | Commands and cron: `/resumen` sums per category and group; `/faltan` lists active campuses with no report this week; the reminder is not sent if everyone reported |

## 6. Schedule
| Day | Work |
|---|---|
| Mon 23 | Plan ✔, create the repo and skeleton (Phoenix + Ash + Oban), get the data below |
| Tue 24 | Tests T1–T7; Church Metrics client + sync + mapping |
| Wed 25 | Webhook, Claude extraction, publishing and reply (T1–T7 green) |
| Thu 26 | Configuration and inbox (T8–T9), `/resumen` and `/faltan` commands + reminder (T10), deploy, WAHA with a dedicated number, real test |
| Fri 27 | Video (≤ 5 min), description and **early** submission |

**If we fall behind, cut in this order:** automatic weekly summary → QR from the app
(configure WAHA by hand) → editable inbox (read-only) → sync from the UI (mix task).

## 7. What I need from you
1. **5–10 sample reports** with invented names. They are the basis of T4.
2. The list of **categories** and **campuses** in your Church Metrics, or the output of
   `GET /categories.json` and `GET /campuses.json` (without the key).
3. Your Liquid templates (weekly, monthly, "Breakdown by Week") for the template page.
4. Where you will deploy (the same sg-admin server with Docker?) and where WAHA runs.

## 7b. Public demo (link for judges and testers)
- **Demo account** (user and password in the project description) connected to a test
  organization in Church Metrics.
- **Simulator:** paste a report "as if it were WhatsApp" → shows Claude's extraction
  and the records that would be or were sent. Works even if WAHA fails.
- **Demo WhatsApp group** with an invite link, served by the bot number.
- **WhatsApp connection screen** (the real one, against the WAHA API): session
  status, masked number and the QR flow. In the demo account, "Connect another number"
  is disabled with the note "In your church, scan the QR of your dedicated number here";
  the video shows the full flow with the bot number.
- WAHA has unlimited sessions for free since 2026.6.1: the design is already one
  session per organization.
- The webhook instantly discards, **without storing it**, anything not coming from the
  configured group.

## 8. For the demo
A leader sends their report in free text to the group → within seconds the bot replies
"✅ capturado" → in Church Metrics it shows up in the weekly report. Then an ambiguous
report: the bot asks for clarification, the leader corrects it and it is overwritten.
