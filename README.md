# ReportesCm

Analysis of a network of church campuses, built around a conversational assistant. Admins and
pastors explore the attendance and giving numbers mirrored from
[Church Metrics](https://churchmetrics.com) (CM), which is the source of truth.

**WhatsApp is optional.** Connect it and leaders can also send their report to a bot in free
text; Claude extracts the counts, the code validates and maps them, and the result is published
to CM and echoed to a WhatsApp group. Skip it and the system works from CM alone. WhatsApp counts
as on when the organization has a WAHA URL and session (`Organization.whatsapp?/1`); the wizard,
menu and assistant all follow that one rule.

## What it does

- **Church Metrics mirror (always on):** a daily sync keeps the CM history locally; the assistant,
  the weekly summary and the dashboards read from it.
- **Report intake (WhatsApp → Church Metrics, optional):** private messages (text and photos) from
  authorized leaders, parsed by Claude, mapped to campuses and categories, published with
  `replaces: true` so corrections overwrite. Anything ambiguous goes to a review queue.
- **Admin console** (`/admin`): onboarding wizard, campuses, users and roles, organization and
  settings. With WhatsApp on it also has leaders and their campuses, campus/role mapping and the
  review inbox that teaches the system (`/admin/leaders`, `/admin/review`; hidden and redirected
  to `/admin` otherwise).
- **Automations (Oban cron):** a weekly summary on the day the admin configures (it lists the campuses with no report); today it is delivered to the WhatsApp group only, so without WhatsApp it is not sent, a daily sync of the Church Metrics history, and a daily purge of held messages from people never authorized (7 days). There is no separate missing-report reminder yet.
- **Assistant** (`/assistant`): chat for admins (whole network) and pastors (their campuses
  only). A single read-only agent with tools for network status, campus health, weekly series,
  recent reports (only with WhatsApp: it reads the leaders' message texts), declining campuses
  and missing reports. Figures come from tools, never from the
  model; report texts are treated as data, not instructions (rules in the system prompt). It is
  limited to **1,000,000 tokens per month** by default (change it in `/admin/settings` or with `ASSISTANT_MONTHLY_TOKENS`);
  a per-user daily question limit also applies. Chat history is kept per user. Pastors have no
  sign-up: create them with `PASTOR_PASSWORD=... mix reportes.pastor email CM_ID [CM_ID...]`.
- **Not built yet:** follow-up tracking and long-term memory. See [`docs/ROADMAP.md`](docs/ROADMAP.md).

## Stack

Elixir, Phoenix LiveView, Ash (Postgres), Oban, `ash_ai` + `req_llm` (Anthropic), WAHA
(WhatsApp), Church Metrics API. Docs: [`PLAN.md`](PLAN.md), [`docs/`](docs/).

## Development

* Run `mix setup`, then `mix phx.server` (or `iex -S mix phx.server`) and visit
  [`localhost:4000`](http://localhost:4000).
* Run `mix precommit` before committing.

## Configuration

* `VAULT_KEY` (base64, 32 bytes): encrypts the keys stored in the DB. Required in prod; if it is lost, the stored keys cannot be recovered.
* First administrator (public sign-up is closed): open `/admin/onboarding`; while none exists, step 0 of the wizard creates one. Alternative: `ADMIN_PASSWORD=... mix reportes.admin email@example.com`.
* Anthropic key and model: set by the admin in `/admin/settings` (DB, encrypted). Optional: `ANTHROPIC_API_KEY` / `ANTHROPIC_MODEL` per environment, which take priority. Supported models: `claude-sonnet-5`, `claude-opus-5` (the 5.5 models reject forced `tool_choice`).
* Tests against the real API: `mix test --only live` (requires `ANTHROPIC_API_KEY`).
* UI language: English or Spanish, chosen per organization in `/admin/organization`. WhatsApp replies to leaders are in Spanish.

## How leaders report (only with WhatsApp)

Leaders **message the bot privately** (text and, optionally, photos). The bot interprets the report, publishes it to Church Metrics and sends the formatted report, with its photos, to the **WhatsApp group** the admin picks in the wizard (`report_chat_id`). The group is output-only: it is read there, not reported to. It also receives the weekly summary.

The first time someone writes, the bot stores their message (no AI spend; at most 3 per person, 7 days), guesses the group by name or alias and, if it cannot find it, asks. In `/admin/leaders` the admin sees "Asked for: GP 042" and on **Authorize** those campuses are assigned and the held messages are processed. A leader can have several campuses; if they report for one that is not theirs, the report goes to review.

## Setup (admin)

1. `/admin/onboarding`: wizard with account, Claude and Church Metrics, then **Categories** (the admin picks which of the account's categories make up a meeting's total; nothing is preselected by name, so it fits any Church Metrics account), then WhatsApp (**optional**: "Continue without WhatsApp" or connect it, webhook included), then done. The organization time zone is taken from the browser. WhatsApp can also be connected later from the final summary. Each step is saved as you advance; keys are write-only. `/admin/organization` and `/admin/settings` hold the advanced settings.
2. WhatsApp only. Webhook: saving the WhatsApp step registers it in WAHA via API using the app URL (`PHX_HOST`; skipped on `localhost`) (`message` event, HMAC sha512) and does nothing if it is already the same. **Changing the session configuration restarts the WAHA session and needs a key with admin permission**; with a limited key WAHA answers 403 (then configure it by hand in the WAHA dashboard). WAHA needs a public URL: in development a tunnel (`cloudflared tunnel --url http://localhost:4000`), whose URL changes on restart.
3. WhatsApp only. `/admin/config`: roles → Church Metrics categories and campus aliases. With no roles, every report goes to review. `/admin/leaders`: authorize whoever messages the bot privately and assign them a default campus. `/admin/review`: campus names and unknown roles from reports under review appear in "To resolve": assigning them teaches the system and the report is reprocessed (only `needs_review` reports with nothing published, to avoid duplicate records).

### Names the assistant did not recognize

If someone asks the assistant about a category it cannot match, only the term is saved as a suggestion (never the question). The admin sees it in **Configuration → Categories and aliases**, picks the category it means and approves: it becomes a synonym of that category. This works without WhatsApp; leader-written names the parser missed land in the same list.
