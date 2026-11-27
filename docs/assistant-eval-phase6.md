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

## Tokens and cost (rates $2 / $10 per million input / output, external, not in repo)
- First full run: 227,895 input, 12,519 output = $0.581.
- Reruns (#2, #10, #11 x1; #11 x2; #11 x3; #11 x3): about $0.44.
- Measured total about $1.02. One earlier attempt crashed after about 133 s on the Ecto sandbox ownership timeout (fixed in `config/test.exs`); its usage was not recorded. Estimated at most about $0.6, so the total stays under the $2 cap (about $1.6 worst case).
- Typical question: 12-13k input tokens (the nine tool definitions dominate), 200-1,400 output; $0.03 per simple question, $0.05-0.07 for multi-tool ones.

## Verified demo questions
Verified in Spanish against the synthetic network. The English versions are translations and were not run.
1. "¿Creció la asistencia total de la red contra la semana anterior (semana del 16 de noviembre de 2026)?" / "Did total network attendance grow versus the previous week?" (like-for-like vs raw total, new campus)
2. "¿Cuánto asistió en Este la semana del 2 de noviembre de 2026 y cuánto la del 16 de noviembre?" / "How many attended Este in the week of 2 November and the week of 16 November?" (recorded zero vs no record)
3. "¿Cuánto fue la ofrenda de Norte la semana del 16 de noviembre de 2026?" / "How much was Norte's offering in the week of 16 November 2026?" (currency category)
4. "¿Qué observaciones recientes hay del campus Norte?" / "What recent observations are there for the Norte campus?" (note with source and date)
5. "¿Cómo va la red y qué prioridades ves?" / "How is the network doing and what priorities do you see?" (executive overview, grounded suggestions)

## Known limits / defer until after the hackathon
- English answers were not evaluated live; only Spanish.
- #15 still charts non-comparable weekly totals after declining the monthly comparison; #12 can imply a leader stopped reporting.
- #11 flakiness (sample of 6 runs after edits: 4 good, but a small sample); no deterministic guard on empty-prose answers (prompt rule only).
- Multi-campus note retrieval and Phase 3C remain deferred; the pastor-scope case was tested once, with a network-wide question.
- Budget `question_input_tokens` still not enforced (operability debt from the plan).
