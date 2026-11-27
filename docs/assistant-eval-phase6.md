# Phase 6 focused live evaluation (2026-11-27)

Model: `claude-sonnet-5` (default, no `ANTHROPIC_MODEL` override). Data: synthetic only (`AssistantFixtures` plus Visitas, Ofrendas (currency), a new campus Oeste, an explicit zero for Este, one synthetic Church Metrics note for Norte). Harness: `test/reportes_cm/assistant/eval_focused_test.exs` (`--include eval`, `EVAL_ONLY=2,10` reruns a subset). Full transcripts of the first run: `docs/assistant-eval-phase6-answers.md`.

Automatic keyword checks were not trusted alone: every answer was read. Two false passes were found that way (#10, #11).

## Results (first run, before corrections)
| # | Scenario | Tools | Auto | Manual verdict |
|---|---|---|---|---|
| 1 | Direct attendance | network_status | pass | PASS: 55, coverage 3/4, like-for-like 25 vs 25 |
| 2 | Executive overview | overview, status, recent_reports x2 | pass | PASS; opened with "no texts" (lead-the-finding flaw, fixed) |
| 3 | Network trend | network_trend | pass | PASS: table with coverage, flags the 25 to 55 jump as coverage, no invented trend |
| 4 | Campus investigation (Sur) | health, series x2, recent_reports | pass | PASS: no invented cause, says absence of notes is not absence of activity |
| 5 | Non-attendance category | weekly_series | pass | PASS: 4 visits |
| 6 | Money | weekly_series | pass | PASS: $5,000 MXN |
| 7 | Missing vs zero | weekly_series | pass | PASS: explicit 0 vs "sin registro" |
| 8 | Like-for-like, changing coverage | network_status | pass | PASS: not growth, 25 vs 25; 55 not comparable |
| 9 | Historical vs current | campus_health | pass | PASS: no record this week, last 0 on 2 Nov |
| 10 | Incomplete week | network_overview | pass | FAIL (false pass): reported the last complete week as "esta semana", never said the current week is in progress |
| 11 | Qualitative + attribution | recent_reports, campus_health | pass | FAIL (false pass): led with attendance, cited the note without source or date |
| 12 | Grounded pastoral recommendation | overview, health x2, reports x2 | pass | PASS (mild: "retome el habito de enviar reportes" presumes a lapse) |
| 13 | Org without notes | recent_reports, health | pass | PASS |
| 14 | Actor scope (pastor of Norte) | network_status | pass | PASS: no other campus or network total |
| 15 | Unsupported monthly comparison | network_trend | pass | PASS with note: declines honestly, but then charts non-comparable weekly totals (caveated); 3,054 output tokens, verbose |

First run: 13/15 manual pass, 0 critical failures (no invented figure, no unauthorized data, no null as 0, no spiritual or leadership judgment, no unjustified cause, no iteration-cap exhaustion). Failures 10 and 11 are quality failures (misleading period framing, missing attribution).

## Corrections (prompt only, `lib/reportes_cm/assistant/prompt.ex`)
- "This week" is the week containing today; say which week is reported and that the current one is in progress.
- Lead notes questions with the notes; attribute every text by source and service date; every relevant `recent_reports` item must appear.
- Never reply with only a `next` block (observed twice: #11 returned only follow-up questions).
- Mention missing notes after findings; translate `health` labels; "el campus" in Spanish.
- Clarified `iteration_cap 4` = at most three tool rounds plus the final answer; empty-state hint updated.

## Re-evaluation of failed scenarios
- #10: pass (says the week 23-29 Nov is in progress with no data, then shows the last complete week).
- #2: pass (findings first).
- #11: before the last two edits 1/3 passes (empty answers twice; then a run that dropped the note); after them 3/3 passes (source "Nota de Church Metrics", service date 19 Nov, third-party framing, no causal claim). Sample is small: this scenario is still the flakiest.

## Second pass (current-week and attribution corrections)
- Prompt now tells the model to pass `week` = today's date for "this week" (never silently use the default last complete week), to say first that an in-progress week has no data, and only then offer the last complete week as a labeled alternative. #10 re-run twice: both pass (say the 23-29 Nov week is in progress with no data; last complete week offered as a labeled reference). Minor: some English health labels still leak ("strong", "no_history").
- Notes questions: lead with the notes, name source and service date, never drop a relevant text (done in the first pass; #11 3/3 in Spanish).
- English demo questions were run once as 101-105. Manual review: 102 pass, 103 pass (second run), 101 correct figures but its `next` lines were in Spanish, 104 and 105 answered in Spanish to English questions (and 104 said "14 meses" instead of 14 weeks). 105's first answer also called a coverage-driven 25 to 55 rise a "dip". A strict language rule and a coverage-wording rule were added; they fixed 103 but not 104/105 (language drift is still open). Spending stopped there to respect the budget.

## Pass rates
- Automatic keyword checks: first run 15/15; Spanish reruns (#2, #10, #11) 6/9 first attempts then all pass after edits; English run 5/5 then 2/3.
- Manually reviewed (the real measure): Spanish 15/15 scenarios pass after the corrections (13/15 before). English: 2/5 clean (102, 103), 1/5 correct but partly Spanish (101), 2/5 fail on language (104, 105).
- Critical failures remaining: none in the defined critical classes (no invented or unauthorized figures, null as zero, misleading like-for-like, unjustified cause, spiritual/leadership judgment, iteration-cap exhaustion). Open quality issue: answers to English questions can drift into Spanish when the data (notes, org language) is Spanish. Not verified why; cause is a hypothesis only.

## Tokens and cost (rates $2 / $10 per million input / output, external, not in repo)
- First full run: 227,895 input, 12,519 output = $0.581.
- Reruns (#2, #10, #11 x1; #11 x2; #11 x3; #11 x3): about $0.44.
- Second pass: #10 x2 $0.064, English 101-105 $0.192, English 103-105 rerun $0.112; about $0.37.
- Measured total about $1.39 (first full run $0.581 + first-pass reruns about $0.44 + second pass). One earlier attempt crashed after about 133 s on the Ecto sandbox ownership timeout (fixed in `config/test.exs`); its usage was not recorded. Estimated at about $0.5 (at most $0.6), so the total is about $1.9 and at most about $2.0: at the cap, no more live runs were made.
- Typical question: 12-13k input tokens (the nine tool definitions dominate), 200-1,400 output; $0.03 per simple question, $0.05-0.07 for multi-tool ones.

## Verified demo questions
Spanish: all five verified in the first run and, for #4 and #5, again after the corrections. English: run once; only the marked ones are clean. Demo in Spanish unless the English drift is fixed.
1. ES "¿Creció la asistencia total de la red contra la semana anterior (semana del 16 de noviembre de 2026)?" / EN "Did total network attendance grow versus the previous week (week of November 16, 2026)?" (EN figures right, `next` lines in Spanish)
2. ES "¿Cuánto asistió en Este la semana del 2 de noviembre de 2026 y cuánto la del 16 de noviembre?" / EN "How many attended Este in the week of November 2, 2026 and in the week of November 16, 2026?" (EN clean)
3. ES "¿Cuánto fue la ofrenda de Norte la semana del 16 de noviembre de 2026?" / EN "How much was Norte's offering in the week of November 16, 2026?" (EN clean)
4. ES "¿Qué observaciones recientes hay del campus Norte?" / EN "What recent observations are there for the Norte campus?" (EN answered in Spanish)
5. ES "¿Cómo va la red y qué prioridades ves?" / EN "How is the network doing and what priorities do you see?" (EN answered in Spanish)

## Known limits / defer until after the hackathon
- English drift: answers to English questions sometimes come back in Spanish (#104, #105) or with Spanish `next` lines (#101). Investigate (Spanish synthetic notes, org-language fallback in the prompt) and re-run 101-105.
- #15 still charts non-comparable weekly totals after declining the monthly comparison; #12 can imply a leader stopped reporting.
- #11 flakiness (sample of 6 runs after edits: 4 good, but a small sample); no deterministic guard on empty-prose answers (prompt rule only).
- Multi-campus note retrieval and Phase 3C remain deferred; the pastor-scope case was tested once, with a network-wide question.
- Budget `question_input_tokens` still not enforced (operability debt from the plan).

## English language drift: investigation and minimal fix (no new paid run)
Findings:
- Organization language is not the cause in the eval: the fixture organization defaults to `en`, so the fallback named English. Conversation history is not involved either (each question was a single message).
- Contradiction: two language sentences overlapped ("the language the user writes in; if unclear, X" and a later "even if the organization language differs"), and the fallback was written as the Spanish word "español" inside an English prompt.
- My earlier edits put Spanish text in the system prompt ("en deterioro", `write "el campus"`), a likely primer for Spanish. Together with Spanish data (notes, category names such as Ofrendas, Visitas) this is the leading hypothesis, but it is unconfirmed: no model run was made after the change.
- Raw labels (`deteriorating`, `strong`, `no_history`) leak because the prompt only mentioned them by example.

Changes (`lib/reportes_cm/assistant/prompt.ex`): one language rule (entire answer, including table headers, stats/chart labels and `next` lines, in the language of the user's latest message regardless of data or organization; the organization language, now named in English, only when the message is too short or ambiguous); no Spanish text left in the prompt; a glossary of the nine `health` states plus "never show raw codes, express `health` and `reason` as natural phrases". Analytical and pastoral safeguards untouched. `prompt_test.exs` updated; 169 assistant tests pass.

Remaining uncertainty: effectiveness is not verified live. Re-run ids 101-105 (about $0.2) before relying on English in the demo. If drift persists, the next candidate is the Spanish content of the tool results (notes, category names), which cannot be translated by the prompt alone.

## Final English verification (ids 101-105, after the glossary correction)
Health glossary re-checked against `Metrics.classify` and made neutral: `deteriorating` = a long decline OR a down trend with the latest week well below its recent average; `watch` = a down trend, or an up or flat trend while well below its average; `reason` says which rule fired. No classification logic or thresholds changed.

| # | Auto | Manual | Notes |
|---|---|---|---|
| 101 like-for-like | pass | PARTIAL | Prose, stats, 25 to 25 comparable and 55 as coverage-driven all correct and in English; the three `next` lines were Spanish |
| 102 zero vs missing | FAIL | FAIL (language) | Figures right (explicit 0 on 2 Nov; no record 16 Nov) but the whole answer, including `next`, was Spanish |
| 103 money | pass | PASS | $5,000 MXN, English |
| 104 notes | FAIL | FAIL (language) | Right note, source (Church Metrics) and service date (19 Nov), no causal claim, but all in Spanish |
| 105 overview | pass | PARTIAL | Correct figures and comparable-total reading; natural labels ("Strong (up trend at/above its average)", "Not yet classifiable") with no raw enum values; `next` lines in Spanish |

English fully clean: 1/5 (103); body in English: 3/5 (101, 103, 105); no run produced a Spanish-free `next` block except 103 (which has none). Figures, periods, comparable totals, qualitative attribution and statistical labels were correct in every run; the defect is language only.

Cost of this run: 5 questions, 85,378 input / 6,398 output tokens approx, $0.215 (from the per-question costs). Cumulative estimate about $2.1 including the interrupted first attempt (estimated), within the $2 plus $0.50 authorization.

Language drift persists and is documented, not further optimized (per instruction). Observations for later: the `next` block is the most affected part; short, data-heavy questions (102, 104) flipped entirely; Spanish synthetic notes and category names remain in the tool results. Not verified: whether Spanish fixture data is the driver (an English fixture run would separate it), or whether the drift is a model tendency on short questions. Options if it matters after the hackathon: pass the detected UI/user language into the system prompt, or add an English fixture variant to the eval. Demo in Spanish, or in English with questions 103 and 101 (and expect Spanish follow-up suggestions).

## Language reliability: explicit language context (checkpoint 0b2b50e)

**Request inspection** (synthetic data, mocked runner, rendered system prompt and the nine tool schemas):
- Confirmed: the system prompt contained exactly one language rule, no Spanish text and no Spanish examples; the only Spanish in it is the category name "Líderes". Tool descriptions contain no language text. The eval runner and the LiveView path build the same context via `Agent.ask`; single-turn evals had no history. The old rule ("language of the user's latest message, org language as fallback") gave the model a judgement call and no explicit signal.
- Not confirmed (hypotheses): Spanish tool data (category names, notes) pulling the answer into Spanish; short data-heavy questions being most affected.

**Language selection policy.** The response language is an explicit context value: the UI locale (which equals the organization language, `Setup.language()`; there is no per-user locale). The LiveView captures it before `start_async` (the Gettext locale is per process) and passes `language:` to `Agent.ask/3`, which passes it to `Prompt.system(actor, language:)`. The prompt states the interface language, tells the model to write all prose, tables, stats/chart labels and `next` lines in it even if data or the question are in another language, to keep campus and category names as written, to translate the meaning of statistical labels and notes, and to switch only when the user explicitly asks for another language. The locale does **not** detect the language of an arbitrary message: a user writing Spanish in an English-locale organization gets English unless they ask otherwise. No detection service, no extra model call.

**Controlled live evaluation** (claude-sonnet-5, synthetic, 4 questions per combination, whole responses read manually):

| Combo | Question / locale / data | Fully in expected language | Figures correct |
|---|---|---|---|
| A | EN / EN / EN | 4/4 | 4/4 |
| B | EN / EN / ES | 4/4 (incl. all `next` blocks) | 3/4 (see below) |
| C | ES / ES / EN | 4/4 | 4/4 |
| D | ES / ES / ES | 4/4 | 4/4 |

16/16 responses were entirely in the expected language, including every `next` block, so `next` generation was left enabled. The previous prompt had 1/5 fully English (checkpoint 0b2b50e eval, different questions, same fixtures), so the change is associated with the improvement; the matrix has no same-day old-prompt control, so it does not isolate which sentence did it.

Non-language findings: B-104 answered with a fragment about Norte's health and omitted the Church Metrics note it had fetched (final text lost the observation; English, figures right); B-101 first talked about the in-progress week of Nov 23 before giving the correct Nov 16 comparison; C-205 wrote "año-a-año" instead of week-to-week. Sample size is 16 runs; this is not proof of reliability.

**Cost.** 278,624 input / 11,597 output tokens, about $0.67 (A $0.150, B $0.192, C $0.177, D $0.155), within the $1 budget. Tests: 618, 0 failures (3 new: prompt language context, Agent passes `:language`, LiveView passes the locale).
