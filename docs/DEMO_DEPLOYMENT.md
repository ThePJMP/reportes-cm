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
runs the CI suite first (`needs`), builds `linux/amd64` on pull requests and manual runs (`workflow_dispatch`, nothing
published), and publishes `ghcr.io/<owner>/<repo>` (lowercase) from `main` as `latest` and the full commit SHA, and
from `v*` tags as the version. Only the publishing job has `packages: write`. The image is the same for the demo;
only the environment differs.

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
   14 weeks of history and leader reports, and is safe to repeat (no duplicates). It refuses to run without
   `DEMO_MODE=true`, with more than one organization, or on any existing organization that is not recognizably the
   synthetic one (named "Demo Church", no Church Metrics/WAHA settings, only "SG NNN" campuses): missing
   credentials alone never qualify a database. No setup wizard is needed.
4. Start the server (default command) and share `https://<PHX_HOST>/demo`.
5. Health check: `GET /health` returns 200 `ok` (503 if the database does not answer). It needs no login, creates no
   session or visitor, and is exempt from the HTTPS redirect. (`/sign-in` is not suitable: it redirects to the setup
   wizard on an empty database; `/demo` creates a visitor per call.)

## EasyPanel

1. **Project > + Service > App**, name it (for example `cm-aide-demo`).
2. **Source > Docker image**: `ghcr.io/<owner>/<repo>:latest` (lowercase). If the package is private, add registry
   credentials (GitHub user + a token with `read:packages`). Prefer pinning the full-SHA tag to redeploy a known build.
3. **Database**: add a Postgres service (**+ Service > Postgres**), dedicated to the demo. Use its internal connection
   string as `DATABASE_URL` (`ecto://USER:PASS@<postgres-service>:5432/<db>`).
4. **Environment** (never commit these values):
   ```
   DEMO_MODE=true
   DATABASE_URL=ecto://...
   SECRET_KEY_BASE=<mix phx.gen.secret>
   TOKEN_SIGNING_SECRET=<mix phx.gen.secret>
   VAULT_KEY=<openssl rand -base64 32>
   PHX_HOST=<demo domain>
   ANTHROPIC_API_KEY=<spend-capped key>
   CARTO_BASEMAP_API_KEY=<optional, restricted to the domain>
   ```
   `PORT` is not needed (default 4000).
5. **Domains**: add the demo domain, proxy port **4000**, HTTPS on (Let's Encrypt). EasyPanel's proxy sends
   `X-Forwarded-Proto`, which the app needs to avoid redirect loops.
6. **Deploy**, then open the service **Console** and run, in order (each is idempotent):
   ```
   /app/bin/migrate
   /app/bin/seed_demo
   ```
   Migrations must finish before the first visitor; run `seed_demo` once after them.
7. **Health check** (service settings): HTTP `GET /health`, port 4000, expect 200.
8. Verify: `https://<PHX_HOST>/health` is `ok`; `https://<PHX_HOST>/demo` lands on `/admin` with 40 campuses.
   Redeploy by changing the tag (or pressing Deploy on `latest`); migrations then need `/app/bin/migrate` again.

## First deploy (from source, without containers)

1. Create the database, set the variables above, and run migrations (`mix ecto.migrate`).
2. Complete the setup wizard once at `/admin/onboarding` (before enabling `DEMO_MODE`, since demo mode closes it),
   then `mix reportes.demo --demo`. Do not pass `--cm` or `--history`: those write to a real Church Metrics account.
3. Restart with `DEMO_MODE=true` and share `https://<PHX_HOST>/demo`.

## Keep the demo data current

The synthetic history is generated relative to the day `seed_demo` runs (14 weeks ending at the last Thursday). If the
demo stays up for weeks the newest weeks are empty, the assistant must look back for data, and answers get slower and
costlier. Re-run `/app/bin/seed_demo` (idempotent: it only adds the missing recent weeks) before each audience or
weekly while the demo is public.

## Reset between audiences

`mix reportes.demo --reset --yes` deletes only local demo data, then reload with `--demo` (or `bin/seed_demo` in the image,
after a reset from a one-off `bin/reportes_cm eval` / Mix shell).
Visitor users (`visitor-*@demo.invalid`) can be deleted at any time.

## Not included

No hosting-specific config (compose, Fly, Render, ...); pick the target environment first.

## Technical debt: temporary `assent` override

`mix.exs` overrides `assent` to `~> 0.3.2` (fix for EEF-CVE-2026-117656, Sign in with Apple) because `ash_authentication` 4.15.x pins `assent < 0.3.0`. Only the password strategy is used, and no OAuth flow is covered by tests. After the hackathon: upgrade `ash_authentication` to a release that allows `assent >= 0.3.2` and remove the `override: true` line and its comment.
