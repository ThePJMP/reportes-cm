# NYC demo seeds (English, Small Groups) — design

## Intent
Demo data to test the assistant: realistic NYC Small Groups, with per-zone behavior patterns and leader notes, so the assistant can surface pastoral insights. Today's `ReportesCm.Demo` is Spanish/Cancún, has no reports or notes, and its trends depend on group number, not zone.

## Goals
- 40 campuses named "SG 001 Harlem" (alias "SG 001", "SG 1"): 2 per each of 20 NYC neighborhoods across the 5 boroughs, real-ish coordinates/ZIPs, `America/New_York`, Thursday 20:00.
- Written to Church Metrics (demo account, which the user is resetting) and synced; also local `Report`/`ReportRecord`/`Leader` rows so `recent_reports` returns notes with leader names.
- 14 weeks of history, 7 categories: Attendance, Attendance - Kids, First-Time Guests, Salvations, Rededications, Contributions (USD), Emerging Leaders. Only new categories are added; existing ones are never renamed or deleted.
- Realistic numbers: typical group 10–16 adults, 2–5 kids; salvations rare (~4–8 network-wide per week); contributions ~$10–25 per adult (typical $150–400, large $500–900), occasional zero week, holiday dips.
- Zone patterns: Astoria growing/open; Bay Ridge slow 4-week decline (tired leader); Flushing stable but 0 guests (closed); Harlem strong group, single exhausted leader; one "ghost" group silent 3 weeks; one event spike (3× attendance, several salvations); one new group with short history.
- Notes: short informal English, invented first names, no phones/emails, some weeks with none, some neutral, some alert-toned.

## Volume and realism (added)
- 14 weeks of history (Aug 20 – Nov 19 2026 (last Thursday before today): summer tail, September bump; Thanksgiving not included): 40 × 14 × 7 = 3,920 CM records, under the 5,000/h limit; publishing is resumable (existing records are skipped).
- ~70% of group-weeks have a report; ~25% of those have 2 (e.g. a correction or a follow-up) → ~550 reports. Multi-week storylines (a sick relative, a job loss, a couple wanting baptism, a host moving) recur across weeks in the same group.
- Mess: a few typos, a number corrected the next day, a report with no note, a couple of `needs_review` statuses, one note in Spanish from a bilingual group (Corona/Jackson Heights).
- Leaders: 1 per group + 6 co-leaders, 5 zone supervisors; chat ids are fake.

## Non-goals
- No new Campus terminology: "Campus" stays everywhere; "SG" only in names.
- No CM deletion (API has none); no WhatsApp/parser flow for notes (inserted directly, `extraction` written by hand).

## Constraints
- CM limit 5,000 records/hour: 40 × 14 × 7 = 3,920 (fewer with silent weeks).
- Org must be USD / `America/New_York` / `en` (currently MXN / Cancún / es in the DB — user to save).
- Per user's CLAUDE.md: characterization tests of `Demo` first, small committed steps, revert on red.

## Approaches
1. **Extend `ReportesCm.Demo` in place** (chosen): keep `mix reportes.demo` flags (`--cm`, `--history`), replace zones/names/history/values, add `Report`/`Leader` seeding. Smallest diff, keeps existing tests' shape.
2. New seed script under `priv/repo/seeds.exs`: splits the logic from the mix task and duplicates CM publishing code.
3. Local-only inserts: easiest, but the user wants it in CM too.

## Left to the builder
Exact neighborhood list/coordinates, note texts, per-group numeric curves (deterministic, hash-based like today), leader names and chat ids.
