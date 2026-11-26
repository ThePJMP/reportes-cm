# ReportesCm

**Better information. Better pastoral care.**

ReportesCm brings together weekly ministry reporting, Church Metrics integration, attendance analytics, and an AI-powered conversational assistant in one application.

It helps church leaders spend less time collecting and reconciling reports and more time understanding what is happening across their campuses. Leaders can optionally submit reports through WhatsApp, administrators can review and validate incoming information, and pastors can explore recorded metrics and ministry notes in natural language.

ReportesCm is designed to adapt to each church's existing [Church Metrics](https://churchmetrics.com) configuration, rather than require a particular ministry structure or reporting template.

## At a glance

| For ministry leaders | For administrators | For pastors |
| --- | --- | --- |
| Submit reports from a familiar messaging app. | Configure reporting categories, authorize leaders, and resolve ambiguous reports. | Explore attendance, trends, and recent reports for assigned campuses. |
| Include contextual notes and optional photos. | Keep Church Metrics synchronized and monitor reporting coverage. | Identify potential follow-up opportunities and make informed decisions. |

## How it works

Church Metrics remains the source of truth for published metrics. ReportesCm simplifies the reporting workflow and makes the synchronized information easier to explore.

```mermaid
flowchart TD
    A["Ministry leader"] --> B["Private WhatsApp report"]
    B --> C["Extract, map and validate"]
    C --> D{"Ready to publish?"}
    D -->|Yes| E["Church Metrics"]
    D -->|Needs clarification| F["Admin review"]
    F --> C
    E --> G["Local synchronized records"]
    G --> H["Dashboard and AI assistant"]
    E -->|After publication| I["Formatted WhatsApp group report"]
```

### 1. Reporting without changing how leaders communicate

Authorized leaders send reports privately to a WhatsApp bot using natural language, with optional photos. The application interprets the message, resolves campus names and reporting categories, validates the extracted values, and publishes the results to Church Metrics.

An illustrative report:

> Campus North — Sunday meeting: 24 attendees, 3 first-time guests, and 5 volunteers. The meeting included a welcome for new families.

The exact categories and vocabulary depend on the organization's configuration.

### 2. Validation and administrative review

Reports are mapped against configured campuses, aliases, and categories. Ambiguous reports are routed to a review queue instead of being blindly published. Administrators can resolve unknown terms and improve future mappings. Corrections use the Church Metrics replacement mechanism.

### 3. Shared reporting and analytics

Published reports are forwarded to a designated WhatsApp group, including their photos when provided. Scheduled jobs synchronize Church Metrics data into a local database and deliver a weekly summary, including campuses with no captured attendance report.

The WhatsApp group is an output channel, not a reporting inbox. Without a group, the weekly summary is sent by email to active administrators. WhatsApp is optional: the synchronized Church Metrics data and the assistant work without it.

### 4. Ministry intelligence

Administrators and pastors can use a conversational assistant to explore the synchronized information and recent leader reports. Its goal is to support pastoral judgment, not replace it.

## Key capabilities

| Capability | Description |
| --- | --- |
| WhatsApp reporting (optional) | Private report intake through WAHA; formatted reports and photos sent to a designated group. |
| Configurable mappings | Campus aliases, reporting roles, and Church Metrics category mappings. |
| Leader authorization | Administrators approve leaders and assign one or more campuses. |
| Review inbox | Resolve ambiguous reports and unknown vocabulary before publishing. |
| Church Metrics integration | Publish validated records, synchronize historical metrics, and use replacement semantics for corrections. |
| Attendance analytics | Weekly totals, differences from recent averages, campus trends, and reporting coverage. |
| Weekly summaries | Scheduled summaries for the organization's reporting workflow. |
| Conversational assistant | Read-only, tool-backed access to metrics and recent report text, within the user's campus permissions. |
| Organization settings | English or Spanish interface, configured currency, time zone, integration credentials, and reporting preferences. WhatsApp replies and summaries use the organization's configured language. |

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

Churches use different names for campuses, attendance categories, volunteer roles, and other ministry indicators. ReportesCm uses synchronized Church Metrics metadata and administrator-managed mappings to accommodate these differences.

The current deployment model is one organization per installation. Category-specific analytics and missing-data semantics are areas of ongoing improvement; not every configured category should be assumed to have complete historical coverage.

## Architecture

```mermaid
flowchart TD
    subgraph Intake["Reporting"]
        W["WhatsApp / WAHA"] --> P["Report processing"]
        P --> R["Review and publishing"]
    end
    P --> DB["PostgreSQL / Ash"]
    R --> CM["Church Metrics API"]
    CM --> S["Metadata and history sync"]
    S --> DB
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

### Configure an organization

1. Open `/admin/onboarding`. The onboarding wizard creates the first administrator when none exists, then guides the administrator through Claude, Church Metrics, and, optionally, WhatsApp/WAHA with its webhook. WhatsApp can be skipped.
2. Connect Church Metrics and synchronize the available campuses and categories.
3. Configure campus aliases and role-to-category mappings in `/admin/config`. Reports without the required mappings go to review.
4. Authorize leaders in `/admin/leaders` and assign the campuses they may report for.
5. Choose the WhatsApp output group and review organization and assistant settings.

The wizard saves each step as you advance. Integration keys are write-only in the settings interface.

### Configuration reference

| Configuration | Purpose |
| --- | --- |
| `VAULT_KEY` | Base64-encoded 32-byte encryption key for stored credentials. Required in production; preserve it securely to retain access to encrypted keys. |
| `ANTHROPIC_API_KEY` | Optional environment override for the Anthropic API key configured in the admin UI. |
| `ANTHROPIC_MODEL` | Optional environment override for the configured model. Use a model supported by the current application. |
| `ASSISTANT_MONTHLY_TOKENS` | Global monthly token budget (default 1,000,000). Values set in `/admin/settings` take priority. |
| `ASSISTANT_DAILY_QUESTIONS` | Questions per user per day (default 30). Also configurable in `/admin/settings`. |
| `ASSISTANT_ITERATION_CAP` | Maximum model/tool iterations per question (default 4). |
| `ASSISTANT_QUESTION_INPUT_TOKENS` | Input-token limit per question (default 40,000). |

Public sign-up is closed. As an alternative to onboarding, create the first administrator using the administrative Mix task. Create pastors using the corresponding task and assign their Church Metrics campus IDs:

```bash
ADMIN_PASSWORD=... mix reportes.admin email@example.com
PASTOR_PASSWORD=... mix reportes.pastor email@example.com CM_ID [CM_ID...]
```

Passwords shown here are placeholders; use a secure method to provide actual credentials.

### WhatsApp webhook setup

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

**ReportesCm is built around a simple principle: ministry data should help leaders care for people, not merely count them.**
