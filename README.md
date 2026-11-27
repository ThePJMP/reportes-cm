# CM AIde

**Better information. Better pastoral care.**

CM AIde brings Church Metrics data, attendance analytics, weekly summaries, and an AI-powered conversational assistant together in one application. Optionally, it also lets leaders report through WhatsApp.

It helps church leaders spend less time reconciling numbers and more time understanding what is happening across their campuses. It synchronizes the information already recorded in [Church Metrics](https://churchmetrics.com), lets pastors explore metrics and ministry notes in natural language, and, if the organization wants it, takes in leader reports from a familiar messaging app.

CM AIde is designed to adapt to each church's existing Church Metrics configuration, rather than require a particular ministry structure or reporting template.

## At a glance

| For pastors | For administrators | For ministry leaders (optional WhatsApp) |
| --- | --- | --- |
| Explore attendance, trends, and recent reports for assigned campuses. | Connect Church Metrics, choose which categories make up attendance, and monitor reporting coverage. | Submit reports from a familiar messaging app, with contextual notes and optional photos. |
| Identify potential follow-up opportunities and make informed decisions. | Receive weekly summaries and, if WhatsApp is used, authorize leaders and resolve ambiguous reports. | Get a confirmation of what was understood and published. |

## How it works

Church Metrics remains the source of truth for published metrics. CM AIde synchronizes that information and makes it easier to explore. Reports can reach Church Metrics in two independent ways, and both converge in the same synchronized data.

```mermaid
flowchart TD
    subgraph Direct["Path 1 - Church Metrics (core)"]
        A["Existing reporting in Church Metrics"]
    end
    subgraph WA["Path 2 - WhatsApp (optional)"]
        B["Ministry leader"] --> C["Private WhatsApp report"]
        C --> D["Extract, map and validate"]
        D --> E{"Ready to publish?"}
        E -->|Needs clarification| F["Admin review"]
        F --> D
    end
    A --> CM["Church Metrics"]
    E -->|Yes| CM
    CM --> G["Local synchronized records"]
    G --> H["Analytics, weekly summaries and AI assistant"]
    CM -.->|After publication| I["Formatted WhatsApp group report"]
```

### 1. Church Metrics as the foundation

Scheduled jobs synchronize campuses, categories, and historical metrics from Church Metrics into a local database. Everything below works on that synchronized data, whether the records were entered directly in Church Metrics or published from WhatsApp reports. Administrators choose which categories make up a meeting's attendance, so analytics follow the organization's own configuration.

### 2. Ministry analytics and weekly summaries

Dashboards show weekly totals, differences from recent averages, campus trends, and reporting coverage. A weekly summary lists the results, including campuses with no attendance record. It goes to the designated WhatsApp group when one is configured, and otherwise by email to active administrators.

### 3. Ministry intelligence

Administrators and pastors can use a conversational assistant to explore the synchronized information and recent leader reports. Its goal is to support pastoral judgment, not replace it.

### 4. Optional: WhatsApp report intake

Organizations that want it can let authorized leaders send reports privately to a WhatsApp bot using natural language, with optional photos. The application interprets the message, resolves campus names and reporting categories, validates the extracted values, and publishes the results to Church Metrics. Ambiguous reports are routed to a review queue instead of being blindly published, and corrections use the Church Metrics replacement mechanism. Published reports, with their photos, can be forwarded to a designated WhatsApp group, which is an output channel and not a reporting inbox.

An illustrative report:

> Campus North — Sunday meeting: 24 attendees, 3 first-time guests, and 5 volunteers. The meeting included a welcome for new families.

The exact categories and vocabulary depend on the organization's configuration.

## Key capabilities

| Capability | Description |
| --- | --- |
| Church Metrics integration | Synchronize campuses, categories, and historical metrics; publish validated records and use replacement semantics for corrections. |
| Ministry analytics | Weekly totals, differences from recent averages, campus trends, and reporting coverage, based on the categories the administrator marks as attendance. |
| Campuses map and exploration | Campus list with filters, a markers/heatmap map (CARTO basemap, OpenStreetMap fallback), campus detail pages and attendance history (recorded vs comparable). |
| Public read-only demo | `DEMO_MODE=true`: per-visitor sessions and conversations, synthetic English data, read-only administrative screens, lower assistant limits. See [demo deployment](docs/DEMO_DEPLOYMENT.md). |
| Conversational assistant | Read-only, tool-backed access to metrics and recent report text, within the user's campus permissions. |
| Weekly summaries | Scheduled summary sent to the WhatsApp group when configured, otherwise by email to active administrators. |
| Organization settings | English or Spanish interface, configured currency, time zone, integration credentials, and reporting preferences. WhatsApp replies and summaries use the organization's configured language. |
| WhatsApp integration (optional) | Private report intake through WAHA, leader authorization, campus aliases, role-to-category mappings, a review inbox for ambiguous reports, and formatted reports and photos sent to a designated group. |

## The AI-powered assistant

The assistant provides a conversational interface to the church's recorded information. It can answer factual questions and offer measured follow-up suggestions based on available metrics and reports.

```mermaid
flowchart TD
    A["Administrator or pastor"] --> B["Natural-language question"]
    B --> C["Read-only assistant"]
    C --> D["Scoped metrics tools"]
    C --> E["Scoped report text"]
    D --> F["Evidence-based response"]
    E --> F
    F --> G["Pastoral judgment"]
```

Example questions:

- How are my campuses doing this week?
- Which campuses show a declining attendance trend?
- How has attendance at Campus North changed over recent weeks?
- Which campuses have no attendance record for the last complete week?
- What have leaders reported recently?

The application calculates attendance indicators in Elixir; the language model selects tools and explains their results. Reports are treated as third-party information, not as instructions.

Access is scoped to the authenticated user: administrators can see the network, while pastors can see only their assigned campuses. The assistant does not publish records, change settings, contact leaders, or create follow-ups.

**Numbers are signals for conversation, not judgments about spiritual health.** Missing records do not by themselves establish that meetings were cancelled or leaders failed to report. Report notes can provide context, but do not automatically establish causation.

## Adaptable by design

Churches use different names for campuses, attendance categories, volunteer roles, and other ministry indicators. CM AIde uses synchronized Church Metrics metadata and administrator-managed mappings to accommodate these differences.

The current deployment model is one organization per installation. Category-specific analytics and missing-data semantics are areas of ongoing improvement; not every configured category should be assumed to have complete historical coverage.

## Architecture

```mermaid
flowchart TD
    CM["Church Metrics API"] --> S["Metadata and history sync"]
    S --> DB["PostgreSQL / Ash"]
    subgraph Optional["Optional WhatsApp intake"]
        W["WhatsApp / WAHA"] --> P["Report processing"]
        P --> R["Review and publishing"]
    end
    R --> CM
    P --> DB
    DB --> M["Deterministic metrics"]
    DB --> N["Recent reports"]
    M --> UI["Phoenix LiveView dashboard"]
    M --> AI["Assistant tools"]
    N --> AI
    AI --> L["Claude"]
    L --> Chat["Assistant chat"]
```

| Component | Technology / responsibility |
| --- | --- |
| Web application | Elixir, Phoenix LiveView |
| Data and authorization | Ash Framework, AshPostgres, PostgreSQL |
| Background processing | Oban |
| AI integration | Anthropic Claude, Ash AI, ReqLLM |
| Messaging | WAHA (WhatsApp HTTP API) |
| External records | Church Metrics API |
| Configuration secrets | AshCloak encrypted storage |
| Frontend | Tailwind CSS, Phoenix LiveView |

## Getting started

### Prerequisites

- Elixir 1.17 or a compatible version supported by the project, with Erlang/OTP.
- PostgreSQL configured for the development environment.
- A Church Metrics account and API credentials for a connected installation.
- An Anthropic API key for AI-powered features.
- A WAHA instance and a public webhook URL if using WhatsApp reporting.

### Run locally

```bash
mix setup
mix phx.server
```

Open [http://localhost:4000](http://localhost:4000). For an interactive Elixir session, use `iex -S mix phx.server`.

### Core setup (Church Metrics only)

1. Open `/admin/onboarding`. The onboarding wizard creates the first administrator when none exists, then guides the administrator through Claude, Church Metrics, categories, and an optional WhatsApp step, which can be skipped.
2. Connect Church Metrics and synchronize the available campuses and categories.
3. In the categories step ("Which categories make up the total?"), choose which categories add to a meeting's attendance, or which one is the total attendance. Money categories never count as attendance.
4. Review organization settings (language, currency, time zone) in `/admin/organization` and the assistant limits in `/admin/settings`. Administrators can create users with the Viewer role (called pastors in the product documentation) and assign their campuses in `/admin/users`, or use the Mix task below.

The wizard saves each step as you advance. Integration keys are write-only in the settings interface. No WhatsApp, leader, or webhook configuration is needed to use Church Metrics data, analytics, weekly summaries by email, and the assistant.

### Optional: WhatsApp setup

Only for organizations that want leaders to report by WhatsApp:

1. Connect WAHA in the wizard's WhatsApp step (or in `/admin/organization`). The wizard registers the webhook; see [WhatsApp webhook setup](#whatsapp-webhook-setup).
2. Configure campus aliases and role-to-category mappings in `/admin/config`. Reports without the required mappings go to review.
3. Authorize leaders in `/admin/leaders` and assign the campuses they may report for.
4. Choose the WhatsApp output group for published reports and the weekly summary.

### Configuration reference

| Configuration | Purpose |
| --- | --- |
| `VAULT_KEY` | Base64-encoded 32-byte encryption key for stored credentials. Required in production; preserve it securely to retain access to encrypted keys. |
| `ANTHROPIC_API_KEY` | Optional environment override for the Anthropic API key configured in the admin UI. |
| `DEMO_MODE` | `true` enables the public read-only demo (synthetic database only; see [demo deployment](docs/DEMO_DEPLOYMENT.md)). |
| `CARTO_BASEMAP_API_KEY` | Optional free CARTO key for the Campuses map basemap; without it the map uses OpenStreetMap. |
| `ANTHROPIC_MODEL` | Optional environment override for the configured model. Use a model supported by the current application. |
| `ASSISTANT_MONTHLY_TOKENS` | Global monthly token budget (default 1,000,000). Values set in `/admin/settings` take priority. |
| `ASSISTANT_DAILY_QUESTIONS` | Questions per user per day (default 30). Also configurable in `/admin/settings`. |
| `ASSISTANT_ITERATION_CAP` | Maximum model/tool iterations per question (default 4). |
| `ASSISTANT_QUESTION_INPUT_TOKENS` | Input-token limit per question. Defaults to 40,000 but is not currently enforced; only `ASSISTANT_ITERATION_CAP` bounds a question. |

Public sign-up is closed. As an alternative to onboarding, create the first administrator using the administrative Mix task. Create pastors using the corresponding task and assign their Church Metrics campus IDs:

```bash
ADMIN_PASSWORD=... mix reportes.admin email@example.com
PASTOR_PASSWORD=... mix reportes.pastor email@example.com CM_ID [CM_ID...]
```

Passwords shown here are placeholders; use a secure method to provide actual credentials.

### WhatsApp webhook setup

Optional; see "Optional: WhatsApp setup" above.

The onboarding wizard registers the WAHA `message` webhook with HMAC authentication. WAHA needs a publicly reachable URL for the application. In local development, a temporary tunnel can be used:

```bash
cloudflared tunnel --url http://localhost:4000
```

Changing WAHA session configuration may restart the session and require administrative API permission. If the wizard cannot update the webhook, configure it through the WAHA dashboard. Temporary tunnel URLs may change between sessions.

When an unknown leader contacts the bot privately, their messages can be held until an administrator authorizes the sender. Held messages are bounded and expire; authorization can trigger processing of eligible held reports. Unknown or unauthorized campus assignments require review.

### Development and testing

```bash
mix test
mix precommit
```

The repository also includes optional live API tests and assistant evaluations. These require configured Anthropic credentials and may incur API usage:

```bash
mix test --only live
mix assistant.eval
```

## Project documentation

- [Demo deployment runbook](docs/DEMO_DEPLOYMENT.md)
- [Product vision and decisions](docs/PRODUCT.md)
- [Assistant improvement plan](docs/superpowers/plans/2026-11-26-ministry-intelligence-assistant.md)
- [Original hackathon plan (historical)](docs/PLAN.md)
- [Church Metrics API notes](docs/church_metrics_api.md)
- [Assistant evaluation baseline](docs/asistente-eval-baseline.md)
- [Proposed roadmap](docs/ROADMAP.md)

## Roadmap

The current assistant is read-only and retains a limited conversational context. The project roadmap explores improvements such as:

- More reliable category-level analytics and coverage-aware comparisons.
- Executive summaries and deeper historical exploration.
- Better use of qualitative report notes.
- More adaptive, evidence-based pastoral suggestions.
- Human-confirmed follow-up tracking and longer-term memory.

These are development directions, not promises of currently available features. See the roadmap and implementation documentation for status.

---

**CM AIde is built around a simple principle: ministry data should help leaders care for people, not merely count them.**
