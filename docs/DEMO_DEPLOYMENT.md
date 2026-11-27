# CM AIde demo: deployment and access

The demo is the normal app with `DEMO_MODE=true`, pointed at a database that holds **only synthetic data**.
Never enable it against a real organization's database.

## Required environment

| Variable | Notes |
|---|---|
| `DEMO_MODE=true` | Read-only visitors, no sync/WhatsApp, lower assistant limits |
| `DATABASE_URL` | A dedicated, disposable Postgres database |
| `SECRET_KEY_BASE`, `TOKEN_SIGNING_SECRET` | `mix phx.gen.secret` |
| `VAULT_KEY` | `openssl rand -base64 32` |
| `PHX_HOST`, `PORT` | Public host name |
| `ANTHROPIC_API_KEY` | Needed for the assistant. Use a key with a spend cap |

Optional: `ANTHROPIC_MODEL`.

## Demo behavior (enforced in the backend)

- `GET /demo` creates an ephemeral viewer per browser session, so conversations are never shared.
- Config, users, review, leaders and onboarding pages redirect to `/admin`. Write events are rejected.
- Outbound calls to Church Metrics and WhatsApp are refused, the WhatsApp webhook is a 404, and no cron jobs run.
- Assistant limits: 8 questions per visitor per day, 300,000 tokens per month across all visitors
  (`ReportesCm.Assistant.Budget`; env config can override).

## First deploy

1. Create the database, set the variables above, and run migrations (`mix ecto.migrate`, or the release equivalent).
2. Complete the setup wizard once at `/admin/onboarding` (before enabling `DEMO_MODE`, since demo mode closes it).
3. Load the synthetic English dataset: `mix reportes.demo --demo` (40 New York small groups, 14 weeks of history, leader notes).
   Do not pass `--cm` or `--history`: those write to a real Church Metrics account.
4. Restart with `DEMO_MODE=true`.
5. Share `https://<PHX_HOST>/demo`.

## Reset between audiences

`mix reportes.demo --reset --yes` deletes only local demo data, then reload with `--demo`.
Visitor users (`visitor-*@demo.invalid`) can be deleted at any time.

## Not included

No Dockerfile or hosting-specific config exists in the repo yet.
