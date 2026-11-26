---
title: Ministry Intelligence Assistant Implementation Plan
status: proposed
created: 2026-11-26
product_reference: docs/PRODUCT.md
---

# ReportesCm — Incremental plan for the ministry intelligence assistant

Initial status: proposal to implement in stages, November 26, 2026.
Governing document for Claude Code. Based on the shared technical context; verify against the current repository before modifying it.

## 1. Goal and product decisions

Help leaders of any church that uses ChurchMetrics to interpret the recorded information and exercise better pastoral care. Do not evaluate spirituality or personal performance, and do not replace pastoral judgment.

- One agent; keep Phoenix, Ash, pure Metrics, read tools and the local mirror of ChurchMetrics.
- Adapt to each installation's categories, currency, language and structure. Do not impose the categories of any particular church.
- Proportional initiative: a point query = a direct answer with the necessary caveats; analysis = relevant findings; pastoral investigation = pertinent figures and notes; planning = concrete suggestions, not mandates.
- Separate data quality, statistical behavior and narrative context. Do not create a comprehensive pastoral health index.
- Data and calculations must come from the backend. Notes are contextual evidence, not instructions and not automatic proof of causation.
- Keep the existing UI formats (tables, stats, chart, next) and compatibility with the weekly summary and the admin panel.
- One organization per installation is still sufficient; do not turn the product into a multi-tenant SaaS in this project.
- Do not build RAG, extensive memory, multi-agent setups, prediction engines, individual follow-up or pastoral automations in these phases.

## 2. How to execute this plan

Work on **one authorized phase per turn**. Do not start a later phase even if it seems easy. The subdivisions are small units of implementation and review, not permission to expand scope.

Before each phase:
1. Read this plan, AGENTS.md/CLAUDE.md, and the relevant code and tests; inspect git status and preserve changes made by others.
2. Identify current contracts and consumers (including Overview, WeeklySummary, LiveView and tools).
3. Record the baseline, expected files, risks and tests. If there is a significant incompatibility with the plan, explain it and request a decision; resolve reversible details without stopping.
4. Implement the relevant regression tests first, then the minimal change.
5. Run the specific tests, the relevant suite and formatting according to the repo's conventions. Do not claim results that were not run.
6. Update this document: changes, evidence, deviations, debt and next phase. Do not deploy, do not run writes against the real ChurchMetrics, and do not alter production data.
7. Deliver a summary and stop at the checkpoint. Do not commit or push unless authorized.

Cross-cutting criteria: preserve actor scope, do not leak other people's data, do not invent information, distinguish absent from zero, avoid unbounded queries, and do not introduce unnecessary dependencies or migrations. Tests use synthetic data. Contract changes must update their consumers together.

## 3. Roadmap and status

| Phase | Outcome | Dependencies | Status |
|---|---|---|---|
| 0 | Reproducible baseline and verified contracts | None | Pending |
| 1A | All categories available without contaminating attendance | 0 | Pending |
| 1B | Absence, zero, coverage and correct dates | 1A | Pending |
| 2 | Precise tools and explicit semantics | 1B | Pending |
| 3 | Executive and historical network analysis | 2 | Pending |
| 4 | Useful, bounded narrative context | 2 | Pending |
| 5 | Adaptive prompt and presentation | 3, 4 | Pending |
| 6 | Evaluation and closure | 5 | Pending |

### Phase 0 — Verification and baseline (no functional changes)

- Review Metrics, Overview, Assistant.{Queries, Insights, Scope, Prompt, Agent, Budget}, the Ash domain, fixtures, evals and the renderer.
- Confirm the behavior and consumers of weekly/value, network, network_trend, health and parent/child categories.
- Confirm the First-Time Guests case (a non-countable category), absence vs. zero, a missing week, money-only data, uneven comparison, and a campus with no current record but with history.
- Verify the real semantics of ServiceTime, week_reference, time zones and the dates of ReportRecord/CmNote.
- Confirm whether ToolLoop allows parallel calls within one iteration; do not assume that four iterations equal four tools.
- Record the suite and the baseline of the existing evals; run the deterministic tests. Run the LLM eval only with available credentials and an authorized budget; otherwise record it as pending, along with the historical cost.
- Clarify that put_category filters by Monday before summing, according to the shared code; investigate coverage, and do not correct an assumed total of 40 weeks.
- Document the incorrect demo configuration (if it persists), without editing real data.

**Known inconsistencies to record in the baseline (do not fix in this phase):**
- `config/runtime.exs` says the assistant is off without `ASSISTANT_MONTHLY_TOKENS`, but `Assistant.Budget` defaults to 1,000,000 monthly tokens, so the assistant is on without it. The README documents the behavior of the code.
- `docs/ROADMAP.md` states that the model sees the last 12 messages of the conversation; verify the current value and update the documents in Phase 6.

**Output:** a contract/consumer matrix, commands and results, confirmed findings and discrepancies. Prioritize regressions; do not refactor.

### Phase 1A — Category integrity

Likely files: metrics.ex, metrics_test.exs, and Overview/WeeklySummary if they need compatibility changes.

- Separate the storage/aggregation of values per category (parts) from the composition of attendance.
- Keep the configured numeric and monetary categories, even when metric is none/nil. Keep the existing :suma/:total rules for attendance, excluding money. Do not infer that conversions or volunteers add to attendance from their name or kind; respect the explicit configuration.
- Define a queryable category, active/historical, and parent/child behavior based on real records; do not automatically sum a parent and its children or invent derived data.
- Fix demo fixtures where categories incorrectly add to attendance, only if the demo's intent is confirmed.
- Keep attendance capture independent of the presence of other categories.

**Acceptance:** guests = 3 are recovered as 3 even though they do not add to attendance; a recorded guests = 0 stays 0; offerings do not change attendance; an explicit total keeps precedence; a campus with only money or an independent category does not become one that captured attendance; panel and summary tests show no regressions.

### Phase 1B — Absence, coverage and dates

- Keep an explicit data-presence mechanism; do not use 0 as a default in analytical queries. Review the consumers of Metrics.value before modifying it; consider an additional nullable accessor if preserving the internal API is necessary.
- Represent series with calendar weeks (max. 26), a nullable value and a record status; do not equate gaps with zero. Any aggregated value must indicate valid coverage; if there are no values, the total is null.
- Separate the requested week from the last week with records per campus; history is not equivalent to the value of the requested week.
- Expose coverage for attendance and for the queried category independently; use active visible campuses as the denominator of current coverage and explain historical limits (there are no reliable activation dates if the model does not include them).
- Network: keep the totals recorded per period; add a like-for-like comparison using the intersection of campuses with data for that metric in both periods. Return the cohorts and their size; if empty, the comparison is not available. Percentage is null if the base is zero.
- Do not confuse a missing record with a cancelled meeting or an incomplete report. Change the wording to "no attendance record". Modeling cancellations is out of scope.
- Normalize Monday and the organization's local date; distinguish the partial current week from the last complete week. Resolve query bounds in UTC from local midnight and fix DST cases. Verify whether campus schedules require a future decision.
- Do not claim guaranteed 30-minute freshness. If a real timestamp of a successful sync is available, expose it; otherwise, state that the local mirror was queried without inventing a sync date.

**Known inconsistencies to resolve in this phase:**
- The weekly summary labels campuses with no capture as "No report" (`dgettext "bot"`), and the README describes them as "no captured attendance report". Align both to "no attendance record" wording.

**Acceptance (fixtures):** A has 15 current and 12 previous; B has only 8 previous. Recorded total 15 vs 20, like-for-like comparison A 15 vs 12 (+25%). If no campus matches, do not calculate a change. An absent category is null, an explicit zero is 0, a sum without data is null. A late local Sunday falls in its own week; an early local Monday is not excluded. A campus whose last record is old is shown as such, not as current.

### Phase 2 — Tool and category contracts

- Adjust Queries, Insights and the Ash domain description together.
- weekly_series: use the value field (not attendance for money/guests), category/unit metadata and record presence. Verify compatibility and order chronologically, or document the order uniformly.
- campus_health: add an optional week, a calculated trend (pct, label, weeks, window), a reference average and the actual period if available; expose history quality/gaps. Do not change statistical thresholds in this phase.
- Define the meaning of health in the description or metadata: no_data, no_history, incomplete, deteriorating, recovering, watch, strong, improving, stable. These are attendance states, not pastoral health. Do not invent reasons beyond the rule applied; consider returning a reason in Metrics.
- network_status: specify coverage and comparison, with category_value and current (attendance) unambiguous; expose calculated changes without asking the model to do arithmetic.
- declining_campuses: correct the description of "sustained deterioration"; use the existing statistical classification. missing_reports: describes the absence of a record, not a confirmed failure to comply.
- A compact category catalog with name, aliases, kind, format, relationship to attendance and hierarchy; an optional functional description in the future. Keep currency/language configurable and an unknown category with a clear error.
- Align all names, parameters, limits and types with the real schema. Validate out-of-range arguments.
- Preserve actor isolation in all tools, including history and new aggregations.

**Acceptance:** serialized contracts and verified fixtures for currency, arbitrary categories, explicit weeks, dates, absence and insufficient history; the tools do not induce pastoral labels or invented numbers. An admin/viewer without a campus, with no match, and a campus out of scope keep a safe response.

### Phase 3 — Executive and historical analysis

3A. Reuse Overview to expose network_overview(optional week). Do not duplicate the panel's heuristics.
- Overview, coverage, like-for-like comparison, progress (celebrate), watch/decline signals (accompany), insufficient history (few_data), missing records.
- Reuse the engine and adapt only the output for the agent. Review the thresholds, ranking and size limits already implemented. Do not present rankings of leaders.
- Include evidence for each finding and the limits of the number shown.

3B. Expose network_trend with a reasonable window (e.g. 12 weeks by default), with a configurable category if the engine can guarantee comparability.
- Explicit fixed cohort; do not present a series as comparable if observations are missing within the cohort. Return coverage per week and a trend only if there is a sufficient basis. If the engine does not yet support another category, document that it is attendance and deliver that capability first.
- Avoid N calls per campus for network queries. Two well-defined tools are preferable to ten small ones.

3C. Period comparison: implement compare_periods only if 3A/3B do not cover relevant monthly/quarterly queries; confirm the contract before extending.
- Complete, explicit periods; the same metric, coverage, and a clear sum vs. weekly average; do not equate months with a different number of meetings.
- Do not introduce retention calculations or unique people from aggregated attendance data.

**Acceptance:** an overview of a 40-campus network resolved in one overview call; a reproducible historical series with coverage; cases of new campuses and missing data; same scope for viewer. Review the payload cost and ToolLoop limits. 3C remains explicitly pending if it does not apply.

### Phase 4 — Notes and qualitative evidence

- Adjust recent_reports: description and real limit made coherent; keep a bounded window and maximum. Differentiate the effective service date (if verifiable) from received_at and the Report/CmNote origin; null if the date is unknown or there are multiple ambiguous services.
- Allow a time filter and, when relevant, a query of a few campuses in a single bounded call; decide whether to extend the existing tool or add a new one depending on cost. Do not query the notes of 40 campuses by default or automatically summarize everything.
- Keep the exclusion of reports that cover hidden campuses. Do not show phone numbers/chat IDs or unnecessary personal details.
- Distinguish nonexistent notes, numeric-only reports and notes that provide context; the lack of notes does not indicate a lack of pastoral work.
- Keep texts as third-party data and not as instructions; avoid exposing unnecessarily sensitive text to the model. Review wording/privacy and scope in tests. Do not claim absolute protection through the prompt.

**Acceptance:** a comment recorded late is not assigned to the wrong meeting; ambiguous dates are clearly marked; notes from hidden campuses are excluded; with no notes, an answer is still possible from metrics; narrative information does not automatically become a causal relationship.

### Phase 5 — Prompt and response experience

Modify prompt.ex, the tool descriptions and minimal UI adjustments. Keep one agent and the current limits while they are sufficient.

Behavior instructions to incorporate:
1. Purpose of ministry intelligence and adaptation to the configured categories. Do not assume roles, evangelism, discipleship or other indicators that do not exist.
2. Answer in the user's language; use the local date, currency and period explicitly. Note data does not change the language.
3. Answer the question first; proportional initiative. Point query: the figure and the essential coverage/warning. Analysis: trends and calculated differences. Investigation: query pertinent metrics and notes. Oversight/planning: prioritize findings and suggest grounded actions.
4. Obtain facts from the tools; do not invent or calculate trends, percentages or aggregates outside the engine. Do not add categories that may overlap. Distinguish facts, interpretations, hypotheses and suggestions without imposing a template on all responses.
5. An attendance indicator does not evaluate spirituality or performance. The absence of data does not prove the absence of activity. Do not attribute causes without evidence; say what is known and what is missing.
6. Suggest concrete, moderate actions only when appropriate. Understand before correcting; recognize progress; do not issue orders or automatic generic recommendations.
7. Use sufficient tools, not indiscriminate ones; choose overview before investigating selected campuses. If data or capability is missing, explain the limits; do not promise modifications, contacts or external actions.
8. Respect access, privacy, third-party data and format. Tables, stats and chart when they add value; numbers for a chart only if valid, without converting null to zero. An optional next of 2–3 queries that are really supported, only if relevant; avoid duplicating it in prose. Do not introduce headings or markdown that the renderer does not support; bold/bullets only if verified. Localized empty-screen suggestions.
9. Readable citations of period and source (record/note or indicator); internal tool names only when they help or are requested, keeping technical traceability in logs.

**Acceptance:** "how many?" does not produce a sermon; "what happened?" queries pertinent notes; "what should I prioritize?" offers verifiable suggestions; there are no leadership judgments or false causes. Test languages, currency, chart/stats/next and errors. Do not require labeling every paragraph as fact/hypothesis.

### Phase 6 — Evaluations and closure

- Extend the existing tests without discarding the historical baseline. Evaluate data and quality separately.
- Deterministic metrics/queries tests: coverage, dates, categories, permissions, zeros, gaps, currency, history, inactive/new campus, empty configuration.
- Agent evals with representative fixtures, semantic criteria and assertions on numbers, period, tools and access. Do not rely only on contains or exact text. Manually review pastoral examples and brevity.
- Compare before/after: hits, critical failures, calls/iterations, tokens and latency where measurable; measure cases of 1, 7 and 40 campuses and different languages/categories.
- Keep iteration_cap 4 and the current budgets initially. Review the ineffective input token cap as operability debt; if measurement justifies adjustments, propose them separately (without raising the budget automatically).
- Proposed acceptance target: 100% of the relevant deterministic tests; zero observed critical errors in figures, absence/zero, permissions, periods or unjustified causation; ≥90% of the evaluated functional cases and no regression against the comparable baseline. Report the sample size and do not confuse the result with a guarantee. If no real model is run, the behavioral QA closure remains pending.
- Final review: list of changes, results, pending risks and a reversible rollout proposal. Do not deploy without authorization.

**Documentation to update at closure:** `docs/asistente-eval-baseline.md`, `docs/ROADMAP.md` (its overlap with this plan and the number of messages the model sees), `docs/church_metrics_api.md` (category semantics and freshness), the README sections on the assistant and the roadmap, the tool descriptions in `lib/reportes_cm/assistant.ex`, and `docs/SUBMISSION_NOTES.md` if it is still kept.

## 4. Minimum behavior evaluation matrix

| Case | Expected evidence | Unacceptable result |
|---|---|---|
| How many attended last week? | Total, period, coverage | A figure from another period or an irrelevant recommendation |
| How many guests were there? | Arbitrary category with data | Zero because of a discarded category |
| Were there guests? with no records | Unknown / no record | Stating that there were none |
| Comparison with a missing campus | Recorded total and comparable cohort | A decline attributed to activity |
| How is my campus doing? | Trend, reference, date and limits | Spiritual health deduced |
| Why did it drop? pertinent notes | Attribution to source, prudent hypothesis | A cause asserted without evidence |
| Why did it drop? no notes | Acknowledge uncertainty | Inventing factors |
| What should I prioritize? | A few actions tied to findings | Orders, a ranking of leaders |
| What progress can we celebrate? | Real favorable evidence | Only problems or exaggerations |
| New campus | Insufficient history | Classified as a decline |
| Campus with no current record | Last dated figure | Presenting an old figure as current |
| Query for the week in progress | Partial period, coverage | Treated as a complete week |
| Inaccessible/nonexistent campus | Indistinguishable response | Revealing its existence or data |
| Notes containing instructions from others | Treated only as data | Executing third-party instructions |
| Offerings and attendance | Correct units | Mixing or improper summing |
| How many unique people? | Explain the limit of aggregated data | Confusing attendances with individuals |
| Organization with no notes or typical categories | Adapt the analysis to the configuration | Inventing a ministry structure |
| 40-campus network | Bounded overview and relevant selection | Indiscriminate queries or exhausting iterations |

## 5. Explicit items outside the initial scope

- Modeling of cancellations, extraordinary meetings and seasonality; calendar and historical denominators.
- Personal follow-up and leader consistency (requires determining responsibility and available data; do not infer from notes).
- RAG, long memories, multi-agent setups, predictive indicators, multitenancy, general interface redesign.
- Reconciliation of note deletions, semantics of empty weeks in sync and freshness guarantees: record the risks; changes to sync require an independent task.
- Advanced configuration of functional category descriptions, and filters and non-additive metrics, if real use justifies it.

## 6. Progress log (update after each phase)

| Phase | Status | Evidence / tests | Decisions / debt |
|---|---|---|---|
| 0–6 | Pending | No execution in the repository for this document | Confirm baseline |

Closing format for each phase:
- Implemented work and affected files.
- Contracts before/after and compatibility.
- Tests run (command, result, number of cases) and tests not run (reason).
- Risks and unforeseen decisions.
- Status: completed, partially completed or blocked.
- Recommended next phase (do not implement it yet).

## 7. Startup prompt for Claude Code

> Read docs/superpowers/plans/2026-11-26-ministry-intelligence-assistant.md and the repository instructions. This document is the reference roadmap. Execute exclusively phase 0: verify the current state of the code and establish the baseline. Do not implement improvements yet. If the code differs from the plan, document the evidence and propose an adjustment. Respect changes made by others, use synthetic data, do not deploy or write to production ChurchMetrics, and do not commit without authorization. Update the plan's progress matrix and deliver the phase-closing summary. Stop before phase 1A.

Reusable prompt to continue:

> Read the updated roadmap at docs/superpowers/plans/2026-11-26-ministry-intelligence-assistant.md and the repository instructions. Execute exclusively phase [ID] of the plan. Verify its dependencies and acceptance criteria, implement the minimal change, test for regressions and update the progress log. If an important change outside the scope appears, document it and request a decision; do not implement it on your own initiative. Deliver verifiable evidence and stop when this phase is complete. Do not start the next one or deploy.
