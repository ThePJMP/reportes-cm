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

Optional: `ANTHROPIC_MODEL`, `CARTO_BASEMAP_API_KEY`.

### Map basemap (`CARTO_BASEMAP_API_KEY`)

The Campuses map uses CARTO Positron (Dark Matter in dark mode), which requires a free key: request one at <https://carto.com/basemaps/apikey/>. Set it as an environment variable on the host; never commit it. Without it the map falls back to OpenStreetMap Standard.

- The key is sent to the browser in the tile URLs (unavoidable for raster tiles): in the CARTO dashboard, restrict it to the demo's host name.
- Check CARTO's basemap terms and monthly tile limits (free tier differs between commercial and non-commercial use) before going public: <https://carto.com/basemaps/>.
- OpenStreetMap's own tile server has a usage policy that discourages heavy use; the fallback is meant for development and small demos.

## Demo behavior (enforced in the backend)

- `GET /demo` creates an ephemeral viewer per browser session, so conversations are never shared.
- Configuration (names, organization, AI and limits) and Users are visible read-only: sanitized sample data (never stored credentials, the real organization or other visitors), a read-only notice, disabled controls, and every event refused in the backend. Review, leaders and onboarding redirect to `/admin`.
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
