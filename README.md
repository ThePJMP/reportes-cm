# ReportesCm

To start your Phoenix server:

* Run `mix setup` to install and setup dependencies
* Start Phoenix endpoint with `mix phx.server` or inside IEx with `iex -S mix phx.server`

Now you can visit [`localhost:4000`](http://localhost:4000) from your browser.

Ready to run in production? Please [check our deployment guides](https://phoenix.hexdocs.pm/deployment.html).

## Learn more

* Official website: https://www.phoenixframework.org/
* Guides: https://phoenix.hexdocs.pm/overview.html
* Docs: https://phoenix.hexdocs.pm
* Forum: https://elixirforum.com/c/phoenix-forum
* Source: https://github.com/phoenixframework/phoenix

## Configuration

* `VAULT_KEY` (base64, 32 bytes): encrypts the keys stored in the DB. Required in prod; if it is lost, the stored keys cannot be recovered.
* First administrator (public sign-up is closed): open `/admin/onboarding`; while none exists, step 0 of the wizard creates one. Alternative: `ADMIN_PASSWORD=... mix reportes.admin email@example.com`.
* Anthropic key and model: set by the admin in `/admin/settings` (DB, encrypted). Optional: `ANTHROPIC_API_KEY` / `ANTHROPIC_MODEL` per environment, which take priority. Supported models: `claude-sonnet-5`, `claude-opus-5` (the 5.5 models reject forced `tool_choice`).
* Tests against the real API: `mix test --only live` (requires `ANTHROPIC_API_KEY`).
* UI language: English or Spanish, chosen per organization in `/admin/organization`. WhatsApp replies to leaders are in Spanish.

## How leaders report

Leaders **message the bot privately** (text and, optionally, photos). The bot interprets the report, publishes it to Church Metrics and sends the formatted report, with its photos, to the **WhatsApp group** the admin picks in the wizard (`report_chat_id`). The group is output-only: it is read there, not reported to. It also receives the weekly summary.

The first time someone writes, the bot stores their message (no AI spend; at most 3 per person, 7 days), guesses the group by name or alias and, if it cannot find it, asks. In `/admin/leaders` the admin sees "Asked for: GP 042" and on **Authorize** those campuses are assigned and the held messages are processed. A leader can have several campuses; if they report for one that is not theirs, the report goes to review.

## Setup (admin)

1. `/admin/onboarding`: 6-step wizard (account, Claude, WhatsApp/WAHA, Church Metrics, webhook, done). Each step is saved as you advance; keys are write-only. `/admin/organization` and `/admin/settings` hold the advanced settings.
2. Webhook: the wizard registers it in WAHA via API (`message` event, HMAC sha512) and does nothing if it is already the same. **Changing the session configuration restarts the WAHA session and needs a key with admin permission**; with a limited key WAHA answers 403 (then configure it by hand in the WAHA dashboard). WAHA needs a public URL: in development a tunnel (`cloudflared tunnel --url http://localhost:4000`), whose URL changes on restart.
3. `/admin/config`: roles → Church Metrics categories and campus aliases. With no roles, every report goes to review. `/admin/leaders`: authorize whoever messages the bot privately and assign them a default campus. `/admin/review`: campus names and unknown roles from reports under review appear in "To resolve": assigning them teaches the system and the report is reprocessed (only `needs_review` reports with nothing published, to avoid duplicate records).
