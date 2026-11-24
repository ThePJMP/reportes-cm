# Handoff — implementing the core (branch `feat/nucleo`)

Context: `PLAN.md`. Tests T1–T7 are already written and red; **the job is to make them
pass without changing what they test** (if a test has a real error, fix it and explain
it in the commit). Real reports: `test/fixtures/reportes_reales.md`.

## Decisions made
- One Anthropic key and model per installation, not per organization. They live in the DB
  (`Setup.Settings`, a single row; key encrypted with AshCloak) and an admin sets them from the UI.
  `ANTHROPIC_API_KEY` / `ANTHROPIC_MODEL` are an optional per-environment override (they take priority).
- Admin = `User.admin`. Public sign-up is closed; the first one is created in the
  `/admin/onboarding` wizard (or with `ADMIN_PASSWORD=... mix reportes.admin EMAIL`).
- The organization is identified by `waha_session` (unique).
- Categories at 0 are sent to Church Metrics; the bot's reply does not show them.
- "The model proposes, the code decides": Claude only extracts counts per role;
  `Resolver` (pure) maps, sums, checks the total and decides.
- HTTP always with `Req`; each client reads `req_options` from its config
  (`config/test.exs` already sets the `Req.Test` stubs). No retries in the
  clients: retries belong to Oban.

## Later state (admin UI)
- `/admin/onboarding` (wizard), `/admin/organization`, `/admin/settings`, `/admin` (overview), `/admin/leaders`, `/admin/review`, `/admin/config` (a single LiveView, `MappingLive`, by `live_action`)
  (roles, campus aliases and a "To resolve" inbox that reprocesses `:needs_review` reports).
- `Waha.configure_webhook/3` does not PUT if the webhook already matches; the PUT restarts the session.
- WAHA HTTP errors: `{:http, status, message}`.
- UI language (en/es) is a per-organization setting; code, tests and docs are in English. Leader-facing WhatsApp text, AI prompts and report parsing stay in Spanish.

## Contracts the tests expect

### `ReportesCm.ChurchMetrics.Client` (T1)
- `list(creds, :campuses | :categories | :service_times)` → `{:ok, [map]}`,
  follows `Link rel="next"`. Base `https://churchmetrics.com/api/v1/`, `.json` routes.
- `create_record(creds, map)` → `{:ok, map}`; errors: `{:error, {:http, status, body}}`,
  `{:error, :rate_limited}` (403), `{:error, :unauthorized}` (401).
- `creds = %{email:, api_key:}`.

### Domain `ReportesCm.Setup` (Ash, add to `:ash_domains`)
- `Organization`: name, timezone (IANA), cm_email, cm_api_key, waha_url,
  waha_api_key, waha_session (unique), waha_webhook_secret, report_chat_id
  (OUTPUT group: the bot posts the formatted report with photos and the weekly
  summary there; leaders report to the bot privately).
  Keys encrypted with AshCloak (`ReportesCm.Vault` is still to be created).
- `Campus`: organization_id, cm_id, name, cm_timezone, active, aliases
  `{:array, :string}`, service_time_cm_id. Identity (organization_id, cm_id).
- `Category`: organization_id, cm_id, name, kind, format, active.
- `ServiceTime`: organization_id, cm_id, campus_cm_id, day_of_week,
  time_of_day (string `"HH:MM:SS"`), cm_timezone, active.
- `RoleMapping`: organization_id, key, label, synonyms `{:array, :string}`, category_id.
- Code interface used in tests: `create_organization!`, `upsert_category!`,
  `upsert_service_time!`, `upsert_campus!`, `map_campus!(campus, %{aliases:, service_time_cm_id:})`,
  `create_role_mapping!`.

### `ReportesCm.ChurchMetrics.Sync.run(org)` (T2)
- `{:ok, %{campuses: n, categories: n, service_times: n}}`; upsert by `cm_id`;
  what no longer comes back → `active: false`; does not overwrite `aliases`; a campus with a single
  service time takes it as default. On API error it touches nothing.

### `ReportesCm.WhatsApp.Webhook` (T3)
- `verify(raw_body, signature_hex | nil, secret)` → `:ok | {:error, :invalid_signature}` (HMAC sha512).
- `parse(event)` → `{:ok, %Webhook.Message{session, message_id, chat_id, sender, text, received_at}} | :ignore`.
- Route `POST /webhooks/waha` (`:api` pipeline), needs the **raw body** (a body
  reader that stores it in `conn.assigns`). Header `x-webhook-hmac`. 401 if the signature
  fails; 200 for everything else (also when ignored).

### Domain `ReportesCm.Reports`
- `Report`: organization_id, message_id (unique per org), chat_id, sender, text,
  received_at, status (`:received | :parsed | :posted | :needs_review | :ignored | :failed`),
  extraction (map), review (map), input_tokens, output_tokens.
- `ReportRecord`: report_id, campus_cm_id, category_cm_id, service_time_cm_id,
  date, value, status (`:pending | :posted`), cm_record_id.
- `Reports.receive_message(org, %Message{})` → `{:ok, report}`, idempotent by
  message_id; enqueues `Workers.ParseReport` only the first time.

### `ReportesCm.Reports.Mapping` (struct)
`%Mapping{timezone, categories: [%{cm_id, name}], roles: [%{key, label, synonyms, category_cm_id}],
campuses: [%{cm_id, name, aliases, service_time_cm_id, time_of_day, cm_timezone}]}`
— built from each organization's DB.

### `ReportesCm.Reports.Extractor.extract(text, mapping, opts \\ [])` (T4)
- `{:ok, extraction_map, %{input_tokens, output_tokens}}`. Tool `record_report`,
  forced `tool_choice`; `roles` with `properties` = mapping keys and
  `additionalProperties: false`. Per-group fields: group, date (`YYYY-MM-DD` or nil),
  roles, unknown_roles `[%{label, count}]`, total. Root: is_report, is_correction, groups.
- Validation in code → `{:error, :invalid_output}`; no tool_use → `{:error, :no_tool_use}`.

### `ReportesCm.Reports.Resolver.resolve(extraction, mapping, received_at)` (T5)
- `:ignore` or a list of `{:ok, %{campus, date, values: %{category_cm_id => n}, total, correction?}}`
  / `{:needs_review, %{reasons, group, campus, sum, total, unknown_roles}}`.
- Aliases: normalize (lowercase, no accents, no spaces or punctuation); exact equality.
- Unmentioned categories → 0 (except in corrections, which only touch what is mentioned). With a total, it must add up.
- Date: the message's, in the org's zone; if given in the text, only the last 14 days.

### `ReportesCm.Reports.Reply` (T7)
- `captured(resolution, mapping)` and `needs_review(review)` → Spanish text, no phones.

### Workers (T6)
- `ParseReport` (`%{"report_id"}`): extracts + resolves; creates pending `ReportRecord`s
  and enqueues `PublishReport`; or `:needs_review` + reply; or `:ignored`. Claude error
  → `{:error, _}` and the status stays `:received`.
- `PublishReport`: publishes only the pending ones; if all end up `:posted` → report
  `:posted` and replies with `Waha.send_text`. `service_date_time` = date + the service
  time's hour with `Z`; `service_timezone` = Church Metrics zone; `replaces: true`.
- `ReportesCm.WhatsApp.Waha.send_text(org, chat_id, text, reply_to)` →
  `POST {waha_url}/api/sendText` with `X-Api-Key`.

## Suggested order
1. `Setup` + Vault + migrations → T2 needs the DB.
2. `ChurchMetrics.Client` (T1) and `Sync` (T2).
3. `Resolver` and `Reply` (pure, T5 and T7).
4. `AI.Anthropic` + `Extractor` (T4). Then `mix test --only live` with the real key.
5. `Reports` + webhook + workers (T3, T6).
6. `mix precommit`.
