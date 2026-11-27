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

## Container image (Docker / GHCR)

The `Dockerfile` builds a Mix release (Debian bookworm, runs as `nobody`). `.github/workflows/docker.yml`
builds it on pull requests and publishes `ghcr.io/<owner>/<repo>` (lowercase) from `main` (tag `main`, `sha-*`)
and from `v*` tags. The image is the same for the demo; only the environment differs.

- The server listens on port 4000 (override with `PORT`). Terminate TLS in front of it and send
  `X-Forwarded-Proto: https` (production redirects plain HTTP).
- Commands inside the image (`/app/bin/...`):
  - `migrate`: apply database migrations.
  - `seed_demo`: demo initializer, no Mix needed (see below).
  - `server`: start the web server (the image default).

## First deploy (container)

1. Create an empty dedicated Postgres database and set the variables above (`DEMO_MODE=true` included).
2. Run migrations: `docker run --rm --env-file demo.env <image> /app/bin/migrate`.
3. Load the synthetic data: `docker run --rm --env-file demo.env <image> /app/bin/seed_demo`.
   It creates the "Demo Church" organization (English, USD) if none exists, loads 40 New York small groups,
   14 weeks of history and leader notes, and is safe to repeat. It refuses to run without `DEMO_MODE=true`
   or on an organization that has Church Metrics/WAHA settings. No setup wizard is needed.
4. Start the server (default command) and share `https://<PHX_HOST>/demo`.
5. Health check: `GET /sign-in` (does not create visitors; `/demo` creates one per call).

## First deploy (from source, without containers)

1. Create the database, set the variables above, and run migrations (`mix ecto.migrate`).
2. Complete the setup wizard once at `/admin/onboarding` (before enabling `DEMO_MODE`, since demo mode closes it),
   then `mix reportes.demo --demo`. Do not pass `--cm` or `--history`: those write to a real Church Metrics account.
3. Restart with `DEMO_MODE=true` and share `https://<PHX_HOST>/demo`.

## Reset between audiences

`mix reportes.demo --reset --yes` deletes only local demo data, then reload with `--demo` (or `bin/seed_demo` in the image,
after a reset from a one-off `bin/reportes_cm eval` / Mix shell).
Visitor users (`visitor-*@demo.invalid`) can be deleted at any time.

## Not included

No hosting-specific config (compose, Fly, Render, ...); pick the target environment first.
