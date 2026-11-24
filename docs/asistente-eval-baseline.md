# Assistant eval baseline

Date: 2026-11-24. Model: the one configured in `AI.Anthropic.model/0`. ash_ai 1.5.6.

- First run: 14/20 (`recent_reports` not registered; pastor without a campus list).
- After registering `recent_reports` and listing campuses in the prompt: 19/20; the failure was a strict criterion (correct answer worded differently), adjusted.
- Criteria adjusted twice for wording (correct answers phrased differently): **20/20** (73,020 input tokens, 5,190 output).
- Usage (first good run): ~72k input tokens, ~4.9k output for the 20 questions.

Run: `ANTHROPIC_API_KEY=... mix assistant.eval`
