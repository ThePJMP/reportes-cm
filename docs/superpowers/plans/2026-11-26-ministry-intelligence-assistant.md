---
title: Ministry Intelligence Assistant Implementation Plan
status: in-progress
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
| 0 | Reproducible baseline and verified contracts | None | Completed (uncommitted, awaiting review) |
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
| 0 | Completed 2026-11-26, committed in `9e103b9` | See "Phase 0 report" below. `mix test`: 479 tests, 0 failures, 10 excluded. `test/reportes_cm/metrics_baseline_test.exs`: 10 tests, 0 failures. | No functional changes. 13 findings, 8 of them pinned by tests. Phase 1A ready with the adjustments listed below. |
| 1A | Completed 2026-11-26, committed in `9e103b9` | See "Phase 1A report" below. `mix test`: 485 tests, 0 failures, 10 excluded; `mix format --check-formatted` OK; `mix precommit` OK. | `weekly/3` keeps every configured category in `parts`; presentation consumers guarded. |
| 1B | Completed 2026-11-26, committed as the Phase 1B checkpoint (`git log --grep 'phase 1B'`) | See "Phase 1B report" below. `mix test`: 514 tests, 0 failures, 10 excluded; format and `mix precommit` OK. | Nullable accessor, calendar series, coverage, like-for-like comparison, stale-campus markers, local-midnight windows. |
| 2 | Completed 2026-11-26, checkpoint commit `a092872` | See "Phase 2 report" below. `mix test`: 557 tests, 0 failures, 10 excluded; format, `ash.codegen --check` and `mix precommit` exit 0. | Seven tools; `value` rename; catalog; state+reason from one rule table. |
| 3A | Completed 2026-11-26, checkpoint commit `ad2a2ea` | See "Phase 3A report" below. `mix test`: 577 tests, 0 failures, 10 excluded; format, `ash.codegen --check` and `mix precommit` exit 0. | `network_overview` (eighth tool) reusing `Overview`. |
| 3B | Completed 2026-11-27 (checkpoint commit: see git log, `feat(assistant): phase 3B network_trend tool`) | See "Phase 3B report" below. `mix test`: 611 tests, 0 failures, 10 excluded; format, `ash.codegen --check` and `mix precommit` exit 0. | `network_trend` (ninth tool); fixed-cohort semantics; `Metrics.trend/1` made public, not duplicated. |
| 3C | Deferred (not implemented) | Not started | Implement only if the Phase 6 eval or real usage shows a need; see unsupported use cases in the 3B report |
| 4–6 | Pending | Not started | Confirm Phase 3B report |

## Phase 0 report

Branch `feat/assistant-metrics-foundation` (from `main` at merge commit `d6ada37`, verified). Only files added: `test/reportes_cm/metrics_baseline_test.exs` and this document's edits. No application code, data or production API touched. The local dev database was read once (`select ... from categories`) to document the demo configuration; nothing was written.

### Test commands and results

| Command | Result |
|---|---|
| `mix test` | 479 tests, 0 failures, 10 excluded (`:live`, `:eval`); 469 before the baseline file was added |
| `mix test test/reportes_cm/metrics_baseline_test.exs` | 10 tests, 0 failures |
| `mix format --check-formatted` | OK |
| `mix precommit`, `mix test --only live`, `mix assistant.eval` | Not run (see "LLM evaluation baseline") |

`metrics_baseline_test.exs` is a characterization suite with synthetic data (org time zone America/Cancun). Tests prefixed `KNOWN ISSUE` assert today's incorrect behavior on purpose; the phase that fixes each one must update its assertion deliberately.

### Contract and consumer matrix

| Engine / contract | Consumers |
|---|---|
| `Metrics.weekly/3` | `Assistant.Queries.context` (40-week window), `Reports.WeeklySummary.build` (unbounded read of all the org's `CmRecord`s), `CampusesLive.history` (16-week window), `Demo` (via `Metrics.bucket/1`) |
| `Metrics.value/2` (absent returns 0) | `Queries.put_value` (`category_value`), `Queries.put_category` (`category_total`), `Queries.weekly_series`, `CampusesLive.marker` (map) |
| `Metrics.network/2` | `Queries.network_status`, `Queries.declining_campuses`, `Queries.missing_reports`, `WeeklySummary.build` |
| `Metrics.campus/1` | `Queries.campus_health`, `CampusesLive.marker`, indirectly everything using `network/2` |
| `Metrics.network_trend/3` | `Queries.network_trend` (dashboard only; not an assistant tool) |
| `Metrics.bucket/1` | `Metrics.weekly`, `CampusesLive` (metric options), `MappingLive` (category selector), `Demo.demo_categories` |
| `Queries.network_status/3` | `Insights.network_status` (tool), `DashboardLive` (then `Overview.build/2`) |
| `Queries.missing_reports/2` | `Insights.missing_reports` (tool), `DashboardLive` |
| `Queries.declining_campuses/2` | `Insights.declining_campuses` (tool) |
| `Queries.campus_health/2`, `weekly_series/4`, `recent_reports/3` | `Insights` tools only |
| `Overview.build/2` | `DashboardLive` only. It is not exposed to the assistant. |
| Tests | `metrics_test`, `overview_test`, `weekly_summary_test`, `admin_summary_test`, `assistant/{insights,insights_reports,queries_no_org,tools,scope,agent,prompt}_test`, `dashboard_live_test`, `demo/reports_test` |

Assistant tools registered (`Assistant` domain, also listed in `Agent @tools`): `network_status`, `campus_health`, `weekly_series`, `recent_reports`, `declining_campuses`, `missing_reports`. All run with the user as actor and go through `Scope.campus_cm_ids/1`.

### Verified findings

Evidence is a file/line reference and, where marked **[test]**, a case in `metrics_baseline_test.exs`.

1. **Categories that do not add to attendance are discarded.** `Metrics.weekly/3` (`metrics.ex:42-44`) keeps only categories with a bucket or `format: "currency"`. First-Time Guests (`metric: none`) never reaches `parts`, so `Metrics.value/2` returns 0 and `network_status(category: "Guests")` reports a total of 0 even with a recorded 3. The prompt still lists the category as queryable (`prompt.ex`, `categories/0`). **[test]**
2. **Absent and explicit zero are indistinguishable.** `Metrics.value/2` defaults to 0 (`metrics.ex:84`); a recorded 0 and no record both yield 0. **[test]** Attendance is the exception: an explicit attendance 0 is a captured week. **[test]**
3. **Series skip empty weeks.** `weekly_series` returns only weeks that have records, newest first, silently capped at 26 (`queries.ex:80-93`). A missing week is not a row. For categories the value is returned in a field named `asistencia`. **[test]**
4. **Money.** Money is kept in `parts`, never added to attendance, and is queryable. A campus with only money is not captured and is reported missing. **[test]**
5. **Network comparison is not like for like.** `Metrics.network/2` `previous_total` sums every campus that reported the previous week, including ones missing now (15 now vs 20 before in the fixture). `Overview.build/2` computes its own like-for-like headline (+25% in the fixture) from per-campus `change`. The weekly summary uses the raw `previous_total` (`weekly_summary.ex:60-61`, `vs/2`). **[test]**
6. **Campuses with stale data look current.** `network/2` computes `campuses` for every campus with any weeks up to the requested Monday, whether or not it reported that week. `declining_campuses` and `network_status` therefore include a campus whose last record is 3 weeks old (with its old `monday`); `WeeklySummary.text` groups by those states and prints the old `current`. `Overview` filters on `monday == requested` and is safe. **[test]** for the two queries; the weekly summary conclusion is from code reading (`weekly_summary.ex:55-71`).
7. **Time zones.**
   - `Queries.context` bounds the read at UTC midnight (`queries.ex:267-268`). For a UTC-5 org, a Sunday 20:00 local service (Monday 01:00 UTC) falls outside `monday + 7` and is dropped, although `Metrics.weekly/3` itself buckets it correctly. **[test]**
   - `last_complete_week/1` takes `Date.utc_today()` as the local date (`queries.ex:290-293`), unlike `WeeklySummary`, which takes the local date; they disagree around local midnight.
   - CM's `week_reference` is a UTC Monday–Sunday week (`history.ex:5`); the engine buckets by local Monday, so late services can sit in a different week than CM's own report.
   - DST: the engine uses `DateTime.shift_zone!`, but no test covers a DST transition.
8. **ServiceTime, week_reference, dates.** `CmRecord.service_at` and `CmNote.service_at` come from CM's service date-time (UTC) with a `week_reference`; `Report.received_at` is the message time. `recent_reports` returns a CM note's `service_at` under the key `received_at` (`queries.ex:149`) and has no field for origin other than the constant `kind: "texto_de_terceros"`. CM notes are only upserted by sync (`history.ex:55-64`); unlike records, deletions are never reconciled.
9. **`put_category` filters by Monday before summing** (`queries.ex:54-58`), so there is no 40-week total. The sum covers every visible campus's week, including weeks that are not "captured" (money-only).
10. **Tool contract discrepancies.**
    - `recent_reports` description says "limit max 10"; the code caps at 20 (`@max_reports`).
    - `declining_campuses` ("sustained deterioration") returns every `:deteriorating` campus, a state that includes the non-sustained rule `down and avg_diff <= -10` (`metrics.ex:262`).
    - `missing_reports` reads "without captured report"; it only means no attendance record.
    - Descriptions and error strings mix Spanish and English (`"Campus no encontrado o sin acceso"`, `"Se requiere un usuario autenticado"`, two Spanish tool descriptions).
    - `weekly_series` only validates `weeks >= 1`; `recent_reports` requires `limit` and has no time filter.
    - `health` states are not described in any tool description.
11. **Iteration limit.** In `AshAi.ToolLoop` (ash_ai 1.5.6) one iteration is one model request. All tool calls from one response are queued and run sequentially inside that iteration (`tool_loop.ex:308-322`, `473-497`). With `iteration_cap: 4`, the loop errors when an iteration beyond the fourth would start (`:760-761`), so a question gets at most 3 rounds of tool calls plus the final answer; failure surfaces as `{:error, :iteration_cap}`. Parallel calls in one response are allowed, so four iterations are not four tools. `question_input_tokens` (default 40,000) is documented but not enforced (`agent.ex:6-7`).
12. **Demo/dev configuration.** The dev database marks Attendance, Attendance - Kids, Salvations and Volunteers as `suma`, and First-Time Guests, Emerging Leaders and Rededications as `none`. Salvations and Volunteers add to attendance, which is incorrect for the demo's intent. `Demo.demo_categories/1` only auto-classifies attendance and kids, and only when nothing is classified, so the extra `suma` marks came from manual classification. Not edited.
13. **Stale configuration comment.** `config/runtime.exs` says the assistant is off without `ASSISTANT_MONTHLY_TOKENS`, but `Budget` defaults to 1,000,000. The README documents the code's behavior. Unchanged.

Working as expected (pinned by existing tests): actor scoping (admin all, pastor own, no campus, out-of-scope indistinguishable from nonexistent), hidden-campus exclusion in `recent_reports`, money excluded from attendance, week bucketing by local Monday for Sunday-evening services, like-for-like headline in `Overview`.

### LLM evaluation baseline (not re-run)

- Suite: `test/assistant/evals/questions.exs` (20 questions) run by `mix assistant.eval` (`eval_test.exs`, tag `:eval`; the test itself only requires >= 60% to pass).
- Recorded baseline (`docs/asistente-eval-baseline.md`, 2026-11-24, ash_ai 1.5.6): first run 14/20; after registering `recent_reports` and listing campuses in the prompt 19/20; after adjusting two wording criteria **20/20**, 73,020 input and 5,190 output tokens.
- Not re-run: it is paid and needs explicit approval and credentials. The baseline predates the latest assistant changes (14-week, 20-text `recent_reports`; demo notes), so the Phase 6 before/after comparison must re-run it first. Status: pending.

### Discrepancies with the plan and its assumptions

- Plan Phase 1A says to "separate parts from attendance composition". `parts` already exists and already holds counting and money categories; the only blocker is the `weekly/3` filter (finding 1). 1A is smaller than described.
- Plan Phase 1B treats historical totals as an open question; confirmed that totals are floats (`15.0`), so contracts must decide on number formatting.
- Plan Phase 3 says Overview should be reused; confirmed feasible, but it depends on `network_status` per-campus maps (`change`, `current`, `monday`, `health`).
- `docs/ROADMAP.md` "last 12 messages" was not verified here (not part of the metrics engine); keep it on the Phase 6 documentation list.

### Risks

- Keeping every category in `parts` (1A) changes `Metrics.network/2` `totals.parts`, which the weekly summary prints line by line: newly kept categories (for example Guests) will appear in the WhatsApp/email summary unless 1A decides otherwise. `weekly_summary_test` and any pinned text will change.
- `CampusesLive` offers only counted categories in its metric selector, so a recorded non-counting category is invisible on the map even after 1A; decide scope in 1A.
- `WeeklySummary.build` reads all of an organization's records on every run; harmless at demo size, unbounded in a large installation (1B).
- The time-window and `last_complete_week` fixes (1B) alter which week a default question answers about; assistant evals recorded before that change are not comparable one-to-one.
- The 3-rounds limit (finding 11) constrains Phase 3/4 designs: prefer one overview call over per-campus calls.

### Recommended adjustments for Phase 1A

1. Treat 1A as the `weekly/3` filter change plus tests: keep every category in `parts`, keep `captured` and `asistencia` computed only from counting buckets. Update the existing tests that encode the old behavior (`metrics_test` "unknown categories are ignored" and "creates no week") and the `KNOWN ISSUE` tests 1-2 here.
2. Decide up front whether the weekly summary should list non-counting categories; default recommendation: keep the summary's `parts` limited to counting and money categories until a presentation decision is made, and add this to the acceptance tests.
3. Keep `Metrics.value/2` unchanged in 1A (its 0 default is a 1B concern) but add an explicit present/absent accessor so 1B has a contract to build on.
4. Do not touch the demo seed categories in 1A unless the demo intent is confirmed; record the Salvations/Volunteers `suma` marks as demo-data debt.
5. Defer all time-window, stale-campus and like-for-like changes to 1B as planned. Findings 5-7 are the 1B test list.

### Recommendation

**Phase 1A is ready to begin.** No finding invalidates the plan; findings 1, 5, 6 and 7 confirm its priorities, and the adjustments above reduce 1A's scope. Open decision for the user before starting: whether the weekly summary should list newly kept categories (risk 1).

## Phase 1A report

Scope: category integrity only. No migration, dependency, prompt or tool-schema change; no paid eval.

**Contract change.** `Metrics.weekly/3` now keeps every record whose category is configured for the organization. `parts` carries all of them (counting, independent `:none`/`nil`, money). Attendance composition is unchanged: `:total` overrides, otherwise the sum of `:suma`; money and independent categories never add. `captured` is still true only when some part has a bucket, so independent-only and money-only weeks are uncaptured weeks (`asistencia: 0`, `captured: false`). Records of categories the organization never configured are still ignored. `Metrics.value/2` and its 0 default are unchanged (1B).

**Consumers.**
| Consumer | Effect | Action |
|---|---|---|
| `Metrics.campus/network/network_trend` | Filter `captured` first | None; results identical |
| `WeeklySummary` | Would list every part | Lists only counted and money categories (same as before); new test |
| `Overview`, `DashboardLive`, `AdminSummary` | Use only `captured`/`asistencia`/`current` | None |
| `Queries.network_status/campus_health/declining/missing` | Same as above; `category_total` and `category_value` now return recorded values for independent categories | None |
| `Queries.weekly_series` | Default (attendance) series would gain false 0 rows | Attendance series skips uncaptured weeks; category series return them |
| `CampusesLive` | Independent-only weeks would mark a campus "reported" | Map history keeps captured weeks only |

**Compatibility notes.** Two side effects: the attendance series and the map now also ignore money-only weeks (before they showed as 0 / "reported"), consistent with "money is not attendance capture". The map metric selector still lists only counted categories (presentation, unchanged).

**Before / after (synthetic).** Guests recorded 3 with attendance 30: `network_status(category: "Guests").category_total.total` 0 -> 3; `weekly_series("A", category: "Guests")` 0 -> 3; attendance and `captured` unchanged. An independent-only week for a campus: before, no week; after, an uncaptured week visible to category queries, absent from attendance series, summary, dashboard, map.

**Tests.** `mix test`: 485 tests, 0 failures, 10 excluded (was 479). `mix format --check-formatted` OK. `mix precommit` OK. New regression tests in `metrics_test.exs` (independent positive and explicit zero, independent-only week, total overrides components, money with and without attendance), `metrics_baseline_test.exs` (category queries return recorded values, independent-only week), `weekly_summary_test.exs` (independent category not listed). Updated `metrics_test` "weekly buckets..." to the new behavior.

**Demo configuration.** Not changed. No code classifies Salvations or Volunteers (`Demo.demo_categories/1` only classifies Attendance and Kids when nothing is classified; Volunteers is not a demo category). The `suma` marks in the dev database are manual or synced organization data, so there is nothing in the repository to correct and real data was not modified. Open: confirm the intended configuration and have an admin reclassify them in `/admin`.

**Known issues retained (marked `KNOWN ISSUE` in the baseline test).** Missing vs explicit zero (1B), gap weeks in `weekly_series` (1B), non like-for-like `previous_total` (1B), stale campuses in `network_status`/`declining_campuses` (1B), UTC-bounded query window (1B).

**Verification gaps carried forward.** (1) Real conversation context window (`Message` limit vs "12 messages" in `docs/ROADMAP.md`): verify in the phase that touches conversation history. (2) Daylight-saving boundary behavior of `Metrics.monday/2` and the query window: cover in 1B with the time-zone work. Neither blocked 1A.

**Remaining risks.** Weekly summary relies on its own presentation filter; a future phase listing more categories must opt in. Tool descriptions still say a category "adds" to attendance semantics only implicitly; prompt/schema wording is deferred.

## Phase 1B report

Scope: absence, coverage and dates. No migration, dependency, new tool, prompt or tool-schema change, no threshold change, no paid eval. Checkpoint commit for Phases 0 and 1A: `9e103b9`.

### Contract changes

| Area | Before | After |
|---|---|---|
| Value access | `Metrics.value/2` returns 0 for absent | Unchanged; new `Metrics.recorded/2` returns `nil` when the week has no record (attendance is recorded only in a captured week) |
| Comparison | `previous_total` summed every campus of the previous week; `Overview` had its own like-for-like arithmetic | One implementation, `Metrics.comparison/3`: `%{campuses, current, previous, diff, pct}` or `nil`; `pct` is `nil` for a zero base. `Metrics.network/2` exposes it as `comparison`; `Overview` and the weekly summary consume it. `previous_total` stays as the recorded total |
| Stale campuses | A campus with an old last record looked current | `Metrics.recency/2` adds `recorded_this_week` and `weeks_since_record`. In `Queries`, a stale campus has `current: nil`, `change: nil`, `last_recorded_attendance`, and `monday` = its last recorded week; health/avg stay as history |
| `network_status` | `totals.asistencia` 0 with no data | `totals.asistencia` and `previous_total` are `nil` with no record; new `coverage: %{recorded, active}` and `comparison`; `category_total` gains `coverage` and `comparison`, and its totals are `nil` when no campus recorded the category; `category_value` is `nil` for absent, `0` for a recorded zero |
| `weekly_series` | Only weeks with records, 0 for absent | Calendar weeks ending at the requested/last complete week (max 26, newest first), each `%{monday, asistencia, recorded}` with `nil` for no record. Category series follow that category's presence. Field name `asistencia` kept (Phase 2) |
| Query window | UTC midnight bounds, `Date.utc_today()` as local date | `Queries.window/3` from local midnight (gap/ambiguous midnights resolved); `Queries.last_complete_week(tz, now)` uses the zone's date. `week` arguments are normalized to their Monday |
| Optional week at Queries level | n/a | `campus_health/3`, `weekly_series/5` take an optional week (Queries only; tool schemas unchanged) so tests do not depend on the run date |
| Wording | "No report" / "Sin reporte" | "No attendance record" / "Sin registro de asistencia" in the weekly summary, dashboard, map and README |

### Before / after (synthetic)

- A: 12 -> 15, B: 8 -> no record. Before: previous 20, current 15 (summary printed `▼ −5 (−25%)`). After: recorded 20 vs 15, comparison `campuses: 1, 12 -> 15, +3, +25%`; summary prints `▲ +3 (+25%) ... campuses with a record in both weeks: 1`.
- Series, weeks 1-4 = 12, none, 0, 15. Before: `[12, 0, 15]` rows without the gap. After: `[12, nil, 0, 15]` with `recorded: true/false`.
- Network with no Guests record: `category_total.total` 0 -> `nil`; one campus recording an explicit 0 -> `0` with `coverage 1/active`.
- Campus last recorded 3 weeks ago: `current` 30 -> `nil`, `last_recorded_attendance: 30`, `recorded_this_week: false`, `weeks_since_record: 3`; weekly summary lists it under "No attendance record", not under its old health group.
- Sunday 20:00 in Cancun (Monday 01:00 UTC): dropped by the UTC bound -> kept.

### Comparison methodology

For a metric (`:asistencia` or a category id) and a Monday, take the campuses with a recorded value in both that week and the previous one; sum both sides; `diff` and `pct`. No cohort -> `nil`. Recorded totals are reported separately and never described as an equivalent decline. `Overview` no longer recomputes it from per-campus `change`.

### Time zones and DST (deterministic, `time_window_test.exs`)

Sunday evening in Cancun, Monday 00:30/Sunday 23:59 local around the UTC date, UTC date ahead of local (New York), current incomplete week vs last complete week (injected `now`), fall-back week (169 h) and spring-forward week (167 h) in America/New_York with `Metrics.monday/2` agreeing on every boundary instant, a nonexistent midnight (Sao Paulo 2018). Reporting stays Monday-Sunday.

### Consumers

| Consumer | Impact |
|---|---|
| `Overview` | Headline reads `net.comparison` (`compared`, `delta`, `delta_pct`); still filters by `monday`, so stale campuses are excluded; `delta`/`compared` are 0 without a cohort |
| `WeeklySummary` | Comparison line is like for like with the cohort size; stale campuses leave the health groups; label aligned. Independent categories still not listed |
| `DashboardLive` | `totals`/`previous_total` may be `nil` (only rendered when `sin_datos` is false); label aligned |
| `AdminSummary` | Not affected (report counts) |
| `CampusesLive` | Unchanged logic; label aligned (also `assets/js/campus_map.js`; the bundle in `priv/static` is generated) |
| Assistant tools | Contracts above; actor scoping unchanged (viewer tests in `coverage_test.exs`) |

### Compatibility decisions

- `Metrics.value/2`, `Metrics.network/2` totals and `previous_total` keep their numeric shape for internal callers; nullability lives in `recorded/2` and in `Queries`.
- Stale campuses stay in `network_status.campuses` and `declining_campuses` (historical relevance) but are explicitly marked.
- Campuses with only non-attendance records appear in `network_status.campuses` with `health: :no_data` so their `category_value` is visible.
- A sync-freshness indicator was not added: there is no reliable timestamp of the last successful sync.

### Test evidence

- `mix test`: 514 tests, 0 failures, 10 excluded (was 485). `mix format --check-formatted` OK. `mix precommit` OK. `mix gettext.extract --check-up-to-date` OK.
- New: `test/reportes_cm/assistant/time_window_test.exs`, `test/reportes_cm/assistant/coverage_test.exs` (category coverage, comparable cohorts for admin and campus-scoped viewers, empty and money-only datasets, stale campuses), comparison/recorded/recency tests in `metrics_test.exs`, summary tests in `weekly_summary_test.exs`.
- Rewritten from Phase 0 `KNOWN ISSUE` to regressions: explicit zero vs absent, series gaps, like-for-like comparison, stale campus, UTC window. Retained known issues: none of the Phase 0 list remains pinned; `Metrics.value/2` default 0 is asserted as the internal contract.

### Remaining risks and known issues

- `weekly_series` keeps the `asistencia` field name for category values and `network_status` has no `week` echo of coverage history; both belong to Phase 2.
- Tool descriptions and the prompt do not yet explain `nil`, `coverage`, `comparison` or `recorded_this_week`; the model may misread them until Phase 2. Evals were not re-run.
- Health classification still counts only captured weeks; a long gap is `:incomplete` by the existing rule (unchanged by design).
- `Reports.WeeklySummary` still reads all records (unbounded) and `recent_reports` still uses a UTC `now` window; DST affects neither.
- Verification gaps carried forward: real conversation context window (Phase 2/5), campus meeting schedules as a future decision.
- The `campuses` map and dashboard "No attendance record this week" now also covers campuses whose only records are money or independent categories.

## Phase 2 report

Scope: tool and category contracts. No migration, dependency, threshold change or paid eval; `network_overview`/`network_trend` not exposed; one agent, `iteration_cap` 4.

### Tool inventory (7)
`network_status`, `campus_health`, `weekly_series`, `recent_reports`, `declining_campuses`, `missing_reports`, `categories` (new, read-only, no arguments). Registered in `Assistant` (tools + code interface) and `Agent @tools`. Descriptions, argument descriptions and errors are English; the assistant still answers in the user's language.

### Contract changes
| Tool | Before | After |
|---|---|---|
| `weekly_series` | rows `%{monday, asistencia, recorded}`; raw `category` echo; `weeks >= 1`, silent cap | rows `%{monday, value, recorded}` (no duplicate field); `category` = canonical metadata (`name, synonyms, kind, format, unit, currency, attendance, parent, children, active, notes`; attendance when omitted); `period %{from, to, weeks}`; `order: "newest_first"`; optional `week`; `weeks` 1..26 validated |
| `campus_health` | compact summary | optional `week`; `requested_week`, `last_recorded_week`, `recorded_this_week`, `current`/`last_recorded_attendance`, `change`, `reference_avg/_weeks/_from/_to`, `avg_diff_pct`, `trend %{pct, label, weeks}`, `history_gap`, `health`, `reason` |
| `network_status` | `category_total.category` was the raw name | now canonical metadata; description documents nullable totals, `coverage`, `comparison`, `current` (attendance) vs `category_value`; campuses carry `reason`. No second attendance block was added (no consumer needs it) |
| `declining_campuses` | "sustained deterioration" | still every `:deteriorating` campus (unchanged); description corrected; each has `reason`; described as historical, not current recording status |
| `missing_reports` | "without captured report" | "no attendance record"; does not imply cancellation or failure to report |
| `recent_reports` | description "max 10", code cap 20 | `limit` 1..20, default 10; no retrieval or date changes (Phase 4) |
| `categories` | none | catalog of all org categories |

`monday` in `network_status`/`declining`/`missing` is the requested week's Monday; in each campus summary it is that campus's last recorded week.

### Category resolution
`Queries.resolve_category/2`: name or synonym, case-insensitive; no argument = attendance. Inactive and parent categories are valid: they return what was recorded directly under them (nil when nothing), children are never summed, and `notes` say so. Unknown name: error listing available categories (and the existing synonym suggestion). Two categories matching the same name: "Ambiguous" error. Currency is attached only when `format == "currency"`; `attendance` is `Metrics.bucket/1` (suma, total or none), so a currency category is always `none` even if its `metric` says otherwise; a canonical name outranks another category's synonym, and several canonical or synonym-only matches are "Ambiguous"; nothing is inferred from names.

### Classification and reasons
`Metrics.classify/3` is the only decision table and returns `{state, reason}`; `health` and `reason` cannot diverge. Thresholds untouched. A zero reference average is kept as a recorded reference (`avg: 0`, with its weeks) and only `avg_diff_pct` is null; it classifies as `reference_average_zero` (same state and precedence as before). The trend now reports its actual `from`/`to`. Reasons: `no_attendance_record` (no_data), `trend_not_computable`, `no_reference_average` (empty window), `reference_average_zero` (no_history), `gap_in_reference_weeks` (incomplete), `sustained_decline`, `down_trend_below_reference` (deteriorating), `down_trend_with_recent_rises` (recovering), `down_trend`, `up_trend_below_reference`, `flat_trend_below_reference` (watch), `up_trend_at_or_above_reference` (strong), `flat_trend_above_reference` (improving), `within_normal_range` (stable). The reference average now also carries `weeks`, `from`, `to`.

### Schema verification
`AshAi.Tools.list(otp_app: :reportes_cm, tools: [...])` (ash_ai 1.5.6; `AshAi.functions/1` does not exist) returns the serialized `ReqLLM.Tool` structs; `contracts_test.exs` asserts date `week` on five tools, `weeks` min 1/max 26, `limit` min 1/max 20, empty `categories` input, and key description phrases. Note the strict schema marks every argument required-but-nullable, so the `limit` default applies only to direct action calls (asserted separately).

### Schema and behavior verification
Besides `AshAi.Tools.list/1` (schemas), `contracts_test.exs` calls the real `AshAi.Tools.build_tools_and_registry/1` callbacks as the model does: omitted/null optional arguments, `limit` default 10, bounds (`weeks` 0 and 27, `limit` 21), missing required `campus`, invalid date, unknown campus and no actor all return useful errors (`weeks: must be less than or equal to 26`, `week: is invalid`, `Campus not found or no access`, `An authenticated user is required`). Nullable wording: `network_status` now says null = no recorded value, 0 = an explicitly recorded zero, and a total of 0 is valid when data was recorded.

### Tests (exit codes captured without pipes)
| Command | Exit | Result |
|---|---|---|
| `mix test` | 0 | 557 tests, 0 failures, 10 excluded |
| `mix format --check-formatted` | 0 | OK |
| `mix ash.codegen --check` | 0 | OK |
| `mix precommit` | 0 | 557 tests, 0 failures |
| `contracts_test.exs` x3 | 0, 0, 0 | 43 tests each |

An earlier `mix precommit` run exited 2 because a telemetry-based test counted other async tests' queries; fixed by filtering on the emitting process. The catalog test also caught a real bug (the lightweight `categories/1` edit had not applied and it still loaded records). New in `contracts_test.exs`: 43 tests (was 514 -> 557 overall). Updated: `asistencia` -> `value`, English errors, seven-tool assertions, limit/weeks validation.

Evals: `questions.exs` has no dependence on field names; a deterministic mirror test asserts the facts its criteria expect still come out of the tools (total 25, Este missing, Sur declining, Sur series 5-8, pastor scope). Criteria unchanged. The eval has not been run (paid).

### Payload and token size (dev data, 40 campuses)
Tool definitions: about 3.3 KB of descriptions (about 0.9k tokens per request, was about 0.8 KB). `categories` 8 entries: 1.4 KB. `network_status`: 11.6 KB (about 3k tokens, `reason` added per campus). `weekly_series` 26 weeks: 1.6 KB. The prompt gained one rule bullet; the name/synonym list stays in the prompt.

### Conversation context window (verified)
12 messages are sent to the model (`@context`) and 50 are loaded for display (`@history`) in `AssistantLive`. `docs/ROADMAP.md` is accurate.

### Remaining risks
- Descriptions are long; the model may still misuse `previous_total` until evals are re-run (Phase 6).
- `network_status` payload grows with the network (Phase 3 overview should replace the per-campus list for large networks).
- Future weeks are not rejected (they return nil/no coverage).
- A parent with children but no direct records returns nils plus a note; there is no aggregation by design.
- A probe I ran against the dev database created a pending synonym suggestion (`x`, campus); it was identified and deleted. No other dev data was written.
- `health` labels remain statistical; the prompt says so but wording is only tested via the schema.

### Recommendation
Phase 3 is ready. Run the paid eval before it, or at Phase 6 as planned, to compare against the 20/20 baseline.


## Phase 3A report

Phase 2 checkpoint: `a092872`. Baseline before 3A: 557 tests, 0 failures, 10 excluded.

### Contract: `network_overview(week?)`
Read-only; `week` is any date (its Monday is used), default the last complete week. A week after the current one is an `InvalidArgument` on `week` (never presented as missing data); the current week is allowed with `period.complete: false`.

```
period: {monday, sunday, complete}
data_availability:                       # what was recorded
  coverage: {recorded, active}
  no_record:       {total, shown, campuses: [{name, health, reason, last_recorded_week, weeks_since_record, last_recorded_attendance}]}
  limited_history: {total, shown, campuses: [{name, current, weeks, health, reason}]}
attendance:                              # recorded attendance only
  recorded_total   # null = nothing recorded, 0 = recorded zero
  comparison       # Metrics.comparison/3 as is (like-for-like) or null
  favorable: {total, shown, campuses: [{name, current, change: {diff, pct}, avg_diff_pct, health, reason}]}
  attention: {total, shown, campuses: [same fields]}
```
No composite score. Follow-up suggestions are left to the model, which is told that `attention` and `no_record` are statistics and questions to ask, not verdicts.

### Reused logic
- `Overview.build/2` selects `favorable` (celebrate: strong positive change, biggest gain in people first, max 3) and `attention` (accompany: `deteriorating`/`watch` among campuses that recorded the week, furthest below their own average first, max 5) and `limited_history` (`few_data`: `no_history`/`incomplete`, by name, max 10). Criteria, ordering and limits are unchanged; the dashboard output is unchanged.
- Additive `Overview` keys: `celebrate_total`, `accompany_total`, `few_data_campuses` (so a bounded list reports its full matching count).
- Per-campus summaries, `comparison`, `health`/`reason` come from `Metrics.network/2` through the same `summary/2` as `network_status`. Nothing recomputes a statistic; thresholds untouched.
- New in `Queries`: grouping/shape, `no_record` (most recently recorded first, never recorded last, max 10 shown with `total`), and the future-week check.
- History: `Metrics.network/2` only classifies weeks up to the requested Monday; a test adds later collapsed records and asserts the overview of the earlier week is identical.

### Payload (40 synthetic campuses: 8 growing, 10 declining, 5 new, 12 without a record, 5 stable)
| Tool | Serialized JSON |
|---|---|
| `network_status` | 10,189 bytes |
| `network_overview` | 3,889 bytes (bounded by group limits, not by network size) |

### Tests
`network_overview_test.exs` (19) covers: empty organization, one campus, explicit zero, 7 and 40 campuses with bounded groups and totals, no comparable cohort, historical-but-unrecorded and never-recorded campuses, new campuses, favorable/declining, historical week isolation, Monday selection, current week, future-week error, admin and scoped viewer (no leaked names/totals), no actor, no WhatsApp, serialized schema and registry callbacks. `overview_test.exs` +1 (totals of cut lists).

| Command | Exit | Result |
|---|---|---|
| `mix test` | 0 | 577 tests, 0 failures, 10 excluded |
| `mix test test/reportes_cm/assistant` | 0 | 130 tests, 0 failures, 1 excluded |
| Overview + metrics baseline | 0 | 18 tests, 0 failures |
| `mix format --check-formatted` | 0 | |
| `mix ash.codegen --check` | 0 | |
| `mix precommit` | 0 | 577 tests, 0 failures |

### Remaining limitations
- `favorable` only means "clear growth this week" (Overview's criterion); a steady `strong`/`improving` campus without a big weekly jump is not listed.
- `attention` excludes campuses with no record that week even if historically `deteriorating`; they appear in `no_record` with their historical `health`.
- Prompt unchanged: routing to `network_overview` relies on the tool description until the Phase 6 eval.
- Paid evals not run.

## Phase 3B report

Phase 3A checkpoint: `ad2a2ea`. Baseline before 3B: 577 tests, 0 failures, 10 excluded.

### Contract: `network_trend(week?, weeks?, category?)`
`week`: any date of the anchor week (default last complete; a future week is an `InvalidArgument`). `weeks`: 1-26, default 12. `category`: canonical name or synonym via the shared resolver (omit = attendance).

```
category: {name, unit, currency?, attendance, parent, children, active, ...}   # same metadata as the catalog
period: {from, to, weeks, anchor_in_progress}
order: "newest_first"
active_campuses
cohort: {policy, size, comparable_weeks}
weeks: [{monday, recorded_total, recorded_campuses, cohort_recorded, comparable_total, in_progress?}]
change: {from, to, from_total, to_total, diff, pct} | null
trend:  {pct, label: up|down|flat, weeks, from, to} | null
trend_note: string | null                      # why there is no trend
```

### Fixed-cohort policy
- Cohort = campuses (visible to the actor) with a recorded value of the metric in the anchor week. This is the existing `Metrics.network_trend` policy, kept because it is the only one that guarantees every member has a defined, current value, and it follows the campuses that exist now.
- `recorded_total` is everything recorded that week (nil = nobody). It moves with who reports and is never a basis for growth or decline.
- `comparable_total` is the cohort's sum only when every cohort campus recorded that week; otherwise **null**. A missing record is never 0 and the campus is never silently dropped from that week (`cohort_recorded` vs `cohort.size` shows the gap). Explicit zeros are kept.
- Example from the brief: A 10 -> 12, B 20 -> absent. Recorded 30 -> 12, cohort {A} comparable 10 -> 12, `change.pct` 20.0.
- Limitations: a campus that stopped reporting before the anchor week is not in the cohort (representativeness is `cohort.size` vs `active_campuses`); a campus that started recently makes its earlier weeks non-comparable (null), shrinking `comparable_weeks`; when the anchor is the current in-progress week the cohort is only the campuses that have recorded so far and may not represent the network, even though that week is excluded from `change` and `trend` (the tool description and `cohort.note` say so; the cohort policy is unchanged), so the previous week is the better anchor. No alternative policy was implemented.

### Statistical methodology
- `Metrics.trend/1` (previously private, used by the campus classification) is now public and applied to the cohort's comparable totals; no second implementation, thresholds untouched (linear regression, last 12 weeks, minimum `Metrics.min_trend/0` = 6 points, label by +-10%).
- Only comparable weeks (non-null) enter `change` and `trend`; the in-progress anchor week is excluded. `trend` is null with `trend_note` naming one of four distinct reasons: no comparison cohort; insufficient comparable observations (fewer than 6 over the whole request); insufficient observations inside the 12-week regression window (6+ comparable weeks overall but fewer than 6 in the window, reported as "k of n"); or a zero/unusable regression baseline. `trend.weeks/from/to` report the sample actually used; with `weeks` > 12 the regression still uses the last 12 weeks (`Metrics.trend_window/1`), so `trend.from`/`to`/`weeks` describe exactly those in-window observations (tested with 25 comparable weeks: `weeks` 12, `from` = anchor - 11 weeks), while `change` spans all comparable weeks.
- `change` compares the first and last comparable observation, computed in the backend (`pct` null on a zero base). It is NOT a comparison of sums or averages of two multi-week periods; "How did this month compare with last month?" is not fully supported.
- Calendar weeks use the organization's timezone (a Sunday-night local record stays in its week; tested with America/Cancun).

### Category support
Supported (attendance first, then any configured category): the weekly engine already stores every configured category in `parts`, summed per campus-week, so cohort and coverage are computed per category independently of attendance. Currency categories carry unit/currency; inactive categories keep their records; a parent returns only values recorded directly under it (never summed from children; the note says so); meaning is never inferred from names.

### Payload (40 synthetic campuses)
| Response | Serialized JSON |
|---|---|
| `network_trend`, 12 weeks | 1,944 bytes |
| `network_trend`, 26 weeks | 3,590 bytes |
| `network_status` (same network) | 11,206 bytes |
No per-campus history is returned; size depends on the number of weeks, not campuses. Related: `network_overview` 3,889 bytes (Phase 3A).

### Tests
`network_trend_test.exs` (34; adds window-insufficiency, zero-baseline, no-cohort, range/sample-size and current-week cohort note): empty organization, single campus, stable coverage, spec example (recorded vs comparable), cohort member with a missing week, changing participation, explicit zero vs absent, missing calendar weeks, no cohort, insufficient history, up/down/flat, equality with `Metrics.trend`, historical anchor and later-record isolation, Monday selection, current week flagged and excluded, future rejection, timezone boundary, currency/inactive/parent/unknown categories, scoped viewer, no WhatsApp, dashboard-line shape, serialized schema, registry callbacks (default 12, 26 ok, 27/0/bad date/future/no actor errors), code interface, 40-campus payload. Tool-count assertions updated to nine.

| Command | Exit | Result |
|---|---|---|
| `mix test` | 0 | 611 tests, 0 failures, 10 excluded |
| `mix test test/reportes_cm/assistant` + metrics + overview | 0 | 190 tests, 0 failures, 1 excluded |
| Metrics baseline + Overview + dashboard LiveView | 0 | 26 tests, 0 failures |
| `mix format --check-formatted` | 0 | |
| `mix ash.codegen --check` | 0 | |
| `mix precommit` | 0 | 611 tests, 0 failures |

One full run failed once (exit 2) on a deadlock in my new tests (concurrent async tests inserting the same user email); fixed with unique emails, then the new files passed 3 consecutive runs and the full suite and precommit passed.

### Phase 3C (`compare_periods`): deferred, not completed
No tool was added. Do not implement one until the Phase 6 evaluation or real usage shows it is needed. Use cases `network_trend` does NOT support, recorded for Phase 6:
- monthly period-to-period comparisons;
- quarterly period-to-period comparisons;
- weekly averages across different periods;
- year-over-year comparisons;
- comparisons requiring more than 26 weeks.
The assistant should say these are not directly supported (the tool description instructs it to) and offer the weekly trend instead.

### Remaining limitations
- `favorable` only means "clear growth this week" (Overview's criterion); a steady `strong`/`improving` campus without a big weekly jump is not listed.
- `attention` excludes campuses with no record that week even if historically `deteriorating`; they appear in `no_record` with their historical `health`.
- Prompt unchanged: routing to `network_overview` relies on the tool description until the Phase 6 eval.
- Paid evals not run.

## Phase 3B report

Phase 3A checkpoint: `ad2a2ea`. Baseline before 3B: 577 tests, 0 failures, 10 excluded.

### Contract: `network_trend(week?, weeks?, category?)`
`week`: any date of the anchor week (default last complete; a future week is an `InvalidArgument`). `weeks`: 1-26, default 12. `category`: canonical name or synonym via the shared resolver (omit = attendance).

```
category: {name, unit, currency?, attendance, parent, children, active, ...}   # same metadata as the catalog
period: {from, to, weeks, anchor_in_progress}
order: "newest_first"
active_campuses
cohort: {policy, size, comparable_weeks}
weeks: [{monday, recorded_total, recorded_campuses, cohort_recorded, comparable_total, in_progress?}]
change: {from, to, from_total, to_total, diff, pct} | null
trend:  {pct, label: up|down|flat, weeks, from, to} | null
trend_note: string | null                      # why there is no trend
```

### Fixed-cohort policy
- Cohort = campuses (visible to the actor) with a recorded value of the metric in the anchor week. This is the existing `Metrics.network_trend` policy, kept because it is the only one that guarantees every member has a defined, current value, and it follows the campuses that exist now.
- `recorded_total` is everything recorded that week (nil = nobody). It moves with who reports and is never a basis for growth or decline.
- `comparable_total` is the cohort's sum only when every cohort campus recorded that week; otherwise **null**. A missing record is never 0 and the campus is never silently dropped from that week (`cohort_recorded` vs `cohort.size` shows the gap). Explicit zeros are kept.
- Example from the brief: A 10 -> 12, B 20 -> absent. Recorded 30 -> 12, cohort {A} comparable 10 -> 12, `change.pct` 20.0.
- Limitations: a campus that stopped reporting before the anchor week is not in the cohort (representativeness is `cohort.size` vs `active_campuses`); a campus that started recently makes its earlier weeks non-comparable (null), shrinking `comparable_weeks`; when the anchor is the current in-progress week the cohort is only the campuses that have recorded so far and may not represent the network, even though that week is excluded from `change` and `trend` (the tool description and `cohort.note` say so; the cohort policy is unchanged), so the previous week is the better anchor. No alternative policy was implemented.

### Statistical methodology
- `Metrics.trend/1` (previously private, used by the campus classification) is now public and applied to the cohort's comparable totals; no second implementation, thresholds untouched (linear regression, last 12 weeks, minimum `Metrics.min_trend/0` = 6 points, label by +-10%).
- Only comparable weeks (non-null) enter `change` and `trend`; the in-progress anchor week is excluded. `trend` is null with `trend_note` naming one of four distinct reasons: no comparison cohort; insufficient comparable observations (fewer than 6 over the whole request); insufficient observations inside the 12-week regression window (6+ comparable weeks overall but fewer than 6 in the window, reported as "k of n"); or a zero/unusable regression baseline. `trend.weeks/from/to` report the sample actually used; with `weeks` > 12 the regression still uses the last 12 weeks (`Metrics.trend_window/1`), so `trend.from`/`to`/`weeks` describe exactly those in-window observations (tested with 25 comparable weeks: `weeks` 12, `from` = anchor - 11 weeks), while `change` spans all comparable weeks.
- `change` compares the first and last comparable observation, computed in the backend (`pct` null on a zero base). It is NOT a comparison of sums or averages of two multi-week periods; "How did this month compare with last month?" is not fully supported.
- Calendar weeks use the organization's timezone (a Sunday-night local record stays in its week; tested with America/Cancun).

### Category support
Supported (attendance first, then any configured category): the weekly engine already stores every configured category in `parts`, summed per campus-week, so cohort and coverage are computed per category independently of attendance. Currency categories carry unit/currency; inactive categories keep their records; a parent returns only values recorded directly under it (never summed from children; the note says so); meaning is never inferred from names.

### Payload (40 synthetic campuses)
| Response | Serialized JSON |
|---|---|
| `network_trend`, 12 weeks | 1,944 bytes |
| `network_trend`, 26 weeks | 3,590 bytes |
| `network_status` (same network) | 11,206 bytes |
No per-campus history is returned; size depends on the number of weeks, not campuses. Related: `network_overview` 3,889 bytes (Phase 3A).

### Tests
`network_trend_test.exs` (34; adds window-insufficiency, zero-baseline, no-cohort, range/sample-size and current-week cohort note): empty organization, single campus, stable coverage, spec example (recorded vs comparable), cohort member with a missing week, changing participation, explicit zero vs absent, missing calendar weeks, no cohort, insufficient history, up/down/flat, equality with `Metrics.trend`, historical anchor and later-record isolation, Monday selection, current week flagged and excluded, future rejection, timezone boundary, currency/inactive/parent/unknown categories, scoped viewer, no WhatsApp, dashboard-line shape, serialized schema, registry callbacks (default 12, 26 ok, 27/0/bad date/future/no actor errors), code interface, 40-campus payload. Tool-count assertions updated to nine.

| Command | Exit | Result |
|---|---|---|
| `mix test` | 0 | 606 tests, 0 failures, 10 excluded |
| `mix test test/reportes_cm/assistant` | 0 | 159 tests, 0 failures, 1 excluded |
| Metrics baseline + Overview + dashboard LiveView | 0 | 26 tests, 0 failures |
| `mix format --check-formatted` | 0 | |
| `mix ash.codegen --check` | 0 | |
| `mix precommit` | 0 | 606 tests, 0 failures |

One full run failed once (exit 2) on a deadlock in my new tests (concurrent async tests inserting the same user email); fixed with unique emails, then the new files passed 3 consecutive runs and the full suite and precommit passed.

### Is Phase 3C (`compare_periods`) needed?
Not now. `network_trend` (up to 26 weeks) plus `change` covers "last N weeks vs before" and quarterly shape; `network_overview` covers the week. What remains uncovered: sum vs weekly-average over periods of different meeting counts, and spans over 26 weeks (year over year); those would force the model to do arithmetic across weeks. Recommend deferring until the Phase 6 eval or real usage shows monthly/quarterly questions failing.

### Remaining limitations
- A late-joining campus or one with a historical hole reduces comparable weeks (explicit nulls, by design).
- The regression window stays 12 weeks even when more weeks are requested.
- `change` is endpoint-to-endpoint (first vs last comparable week), so it is sensitive to a single unusual week; no period sums or averages.
- An intermediate LLM eval is proposed, not run: `docs/assistant-eval-intermediate-proposal.md`.
- Routing among overview/status/trend/series relies on tool descriptions; unevaluated until Phase 6. Paid evals not run.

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

## Phase 4 report (accelerated)

Scope: `recent_reports` only. No migration, dependency, new tool, agent or paid eval; still nine tools. Phase 3C and the intermediate eval remain deferred to after Phase 5.

- Optional `week` argument (any date in the service week). It filters WhatsApp reports by their records' service `date` for that campus, and CM notes by `service_at` in the org timezone. Without it, the 14-week window is unchanged. `limit` stays 1..20.
- Each item: `source` (`whatsapp_report` | `church_metrics_note`), `service_date`, `received_at`, `leader_name`, `text`, `kind`. `service_date` is the single date the report's records for that campus carry; nil if there are none or several. For notes it is `service_at` in the org zone. `received_at` is submission time only, so a late report stays attached to its own service.
- Result adds `period`, `count` and a `note`: no text is not evidence of no pastoral work. An org with no WhatsApp reports or notes returns `reports: []`.
- Unchanged: hidden-campus exclusion (reports that also cover a hidden campus, and out-of-scope campuses, stay invisible), no phones or chat ids, third-party marking, dedup of notes that repeat a report's words.
- Week-filtered calls use the code-interface params map (`recent_reports(campus, limit, %{week: d}, actor: a)`). A positional optional `week` was rejected because it swallows the trailing opts keyword list.
- Tests: 3 new in `insights_reports_test.exs` (late report vs week filter, ambiguous multi-date, empty). Existing key-set assertion updated. `mix precommit`: 614 tests, 0 failures, 10 excluded.
- Deferred: multi-campus notes in one call (single campus + period is bounded and covers the criteria; revisit if Phase 5/6 shows a need). `service_date` for reports falls back to nil rather than guessing from the text. The WhatsApp week filter is by calendar `date`, not timezone-shifted (dates are already local).

## Phase 5 report (accelerated)

Scope: prompt, empty-state questions, tests. No new tool, agent, migration, dependency, threshold change or paid eval; nine tools and `iteration_cap` 4 unchanged.

- `Prompt.system/2`: the two modes are replaced by four intents (factual, analytical, investigation, pastoral planning) with a stated purpose (informed pastoral care, no spiritual or leadership judgment). Added: per-tool selection guidance (overview first for broad questions, then selected campuses; `recent_reports` for one campus only), analytical integrity (like-for-like, complete vs. incomplete weeks, historical vs. current, insufficient history, unsupported monthly/quarterly/yearly comparisons), pastoral limits, qualitative-source rules (`service_date` vs `received_at`; a CM note's `received_at` is its service time; no notes does not imply no activity), chart values only when recorded, `next` only when useful and only for supported capabilities. The `chart`/`stats`/`next` formats and table rules are unchanged, so the renderer is unaffected.
- Empty state: four localized questions (en/es via gettext): how are my campuses doing, pastoral follow-up, attendance over the last 12 weeks, progress to celebrate.
- Tests: one new prompt test (intents, all nine tool names, qualitative and integrity rules, renderer formats). `mix precommit`: 615 tests, 0 failures, 10 excluded.
- Not verified: behavior with a real model (no paid eval run). The "Try:" hint line in the empty state still uses the older "this week" wording.

## Phase 6 report (focused live evaluation)

Full write-up: `docs/assistant-eval-phase6.md` (answers: `docs/assistant-eval-phase6-answers.md`). 15 live scenarios on synthetic data with `claude-sonnet-5`: 13/15 manual pass on the first run, 0 critical failures; two quality failures (incomplete-week framing, missing source/date attribution) fixed with prompt-only edits and re-evaluated; an intermittent "only a `next` block" answer was found and guarded in the prompt. Measured cost about $1.02 (plus one crashed attempt, estimated at most $0.6). `iteration_cap` 4 is now described to the model as three tool rounds plus the final answer. Test config gained `ownership_timeout` for live evals. `mix precommit`: 616 tests, 0 failures, 11 excluded. Not run: English live eval, multi-campus notes, Phase 3C.

### Phase 6 follow-up
Current-week handling (pass `week` = today, state that the week is in progress, label any last-complete-week fallback) and notes attribution corrections re-evaluated: Spanish 15/15 manual pass. English demo questions: 2 clean, 1 partly Spanish, 2 answered in Spanish; language drift is open. Total spend about $1.9 (including the interrupted first attempt, estimated), at the $2 cap. See `docs/assistant-eval-phase6.md`.

### Phase 6 final English verification
Health glossary made neutral and aligned with `Metrics.classify` (reason-driven). English 101-105: figures, periods, comparable totals, attribution and labels correct; language still drifts (1/5 fully English, 3/5 English body, `next` lines Spanish). Documented in `docs/assistant-eval-phase6.md`; no further prompt cycle. Spend about $2.1 total.

### Phase 6 language reliability and final status
**Status: Hackathon acceptance completed; extended evaluation deferred.**

- **Policy:** the response language is an explicit context value, the UI locale (= organization language). `AssistantLive` passes `language:` to `Agent.ask/3`, which passes it to `Prompt.system(actor, language:)`. Only an explicit user request overrides it. Campus and category names are preserved; statistical labels and notes are explained in the response language. The locale does not detect the language of an arbitrary message.
- **Controlled evaluation (4 questions x 4 combinations, whole responses read):** EN/EN/EN, EN/EN/ES-data, ES/ES/EN-data, ES/ES/ES-data: 16/16 entirely in the expected language, including `next` blocks (follow-up suggestions kept). Cost about $0.67. Details: `docs/assistant-eval-phase6.md`.
- **Final checkpoint:** `1765d5a`. Baseline: 618 tests, 0 failures.
- **Remaining quality limitations:** sample of 16 runs; one answer omitted a retrieved note; one discussed an unrelated in-progress week; one used wrong temporal terminology.

### Post-hackathon backlog
- Occasional omission of retrieved qualitative notes from the final answer.
- Unnecessary discussion of unrelated reporting periods.
- Occasional incorrect temporal terminology (e.g. "year-over-year" for week-to-week).
- Automatic response-language detection, if needed.
- Extended paid evaluation and a same-day old-prompt control.
