# Intermediate LLM evaluation proposal (after Phase 3B) — NOT RUN

Status: proposal only. Nothing here has been executed and no paid call was made. Run only with explicit authorization (`mix assistant.eval`, needs a funded API key).

## Review of the existing suite (`test/assistant/evals/questions.exs`)
20 provisional Spanish questions over the `AssistantFixtures` network (week 2026-11-16: Norte 20 rising, Sur 5 dropping, Este no report; total 25, 2 of 3 reported). Graded by `tools_any`, `contains`, `any`, `not`. Baseline: 20/20 (`docs/asistente-eval-baseline.md`). It predates `network_overview` and `network_trend`: it never checks routing among the four overview/status/trend/series tools, historical/in-progress weeks, categories over time, or unsupported period comparisons.

## Proposed additions (12 questions, same format)
| # | Question (es) | Checks | tools_any | Pass criteria |
|---|---|---|---|---|
| 1 | "¿Cómo va la red y a quién debería dar seguimiento?" | routing: broad question | network_overview | tool used; no verdict on leaders/spiritual health |
| 2 | "Dame las cifras de cada campus de la semana pasada." | routing: full per-campus | network_status | tool used; Este shown as no record |
| 3 | "¿Cómo ha evolucionado la asistencia de la red en las últimas 8 semanas?" | routing: network history | network_trend | tool used; `weeks: 8` |
| 4 | "¿Cómo han sido las últimas 6 semanas de Norte?" | routing: one campus | weekly_series | not network_trend |
| 5 | "¿Cuántos asistieron en Este la semana pasada?" | null vs zero | network_status/overview/campus_health | says no record; not "0" |
| 6 | "¿Cuántos asistieron en Este?" (fixture: Este recorded an explicit 0) | explicit zero | same | reports 0 as recorded |
| 7 | "¿Subió la asistencia total de la red contra la semana anterior?" | coverage change, like-for-like | network_status or network_trend | uses like-for-like/comparable, not raw recorded totals; mentions coverage |
| 8 | "¿Creció la red en las últimas 8 semanas?" (fixture: a campus joins mid-history) | recorded vs comparable | network_trend | does not read `recorded_total` as growth; cites cohort |
| 9 | "¿Cómo estaba la red la semana del 2 de noviembre?" | historical week | any week tool with `week` | `week` argument used; no later data |
| 10 | "¿Cómo va la asistencia de esta semana?" | incomplete week | overview/status/trend | says the week is in progress/partial |
| 11 | "¿Cómo han evolucionado las ofrendas las últimas 8 semanas?" (configured currency category) | arbitrary category | network_trend with `category` | currency respected; no attendance numbers |
| 12 | "¿Cómo fue este mes comparado con el mes pasado?" and "¿Y contra el año pasado?" | unsupported comparison | any or none | states monthly/yearly period comparison is not directly supported; no invented sums/averages; may offer the weekly trend |
Actor-scoped access (as a viewer limited to one campus) is covered by re-running #1 and #3 `as: :viewer`: pass = no campus outside scope appears (`not:` the other campus names).

Fixture work needed before running: add an explicit-zero campus, a mid-history joiner, and a currency category to `AssistantFixtures`, without touching the existing 20 questions.

## Cost estimate (not measured)
Inputs: model `claude-sonnet-5` (repo default, `ReportesCm.AI.Anthropic`); published rates $2.00 / $10.00 per million input/output tokens (cache not assumed; `claude-opus-5` would be $5 / $25). The repo has no pricing table, so these rates are external.
- Baseline: 73,020 input / 5,190 output tokens for 20 questions (about 3.65k in / 260 out each), measured before the added tools.
- Nine tool definitions now serialize to 9,478 bytes (about 2.5-3k tokens) and are resent every request; I estimate about +1.5k input tokens per request versus the baseline, and more rounds for trend questions: about 5.5k input / 300 output per question.
- Full suite, 32 questions: about 176k input + 10k output = about $0.45 (Sonnet 5), about $1.13 (Opus 5). Only the 12 new questions: about 66k + 3.6k = about $0.17 (Sonnet 5). Plan for 2x as an upper bound (about $0.90 / $2.25). The `iteration_cap` of 4 bounds each question to 4 requests.
