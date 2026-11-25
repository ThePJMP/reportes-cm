# NYC demo seeds Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Replace the Cancún/Spanish `ReportesCm.Demo` data with 40 English NYC Small Groups ("SG 001 Harlem"), 14 weeks of zone-patterned history in 7 categories, and local leaders/reports/notes the assistant can read.

**Architecture:** Keep `ReportesCm.Demo` as the orchestrator and `mix reportes.demo` as the entry point. Move the data into three pure, deterministic modules (`Demo.Zones`, `Demo.Curves`, `Demo.Stories`) plus one seeding module (`Demo.Reports`). Everything is hash-based (`:erlang.phash2`) so reruns are identical.

**Tech Stack:** Elixir 1.18, Ash/AshPostgres, Oban (not triggered), Req.Test stubs for Church Metrics (CM).

**Spec:** `docs/superpowers/specs/2026-11-25-nyc-demo-seeds-design.md`

## Global Constraints

- Campus names `"SG 001 Harlem"`; aliases `["SG 001", "SG 1"]`; the app term stays "Campus" (memory: campus-term-fixed).
- 40 groups = 2 per each of 20 NYC neighborhoods; `size(:demo) == 40`, `size(:test) == 20` (one per neighborhood, groups 1–20 cover all 20 zones).
- Timezone `America/New_York`; CM zone name `"Eastern Time (US & Canada)"`; Thursday (`day_of_week: 4`) 20:00.
- 14 weekly Thursdays ending at the last past Thursday; 7 categories, exact names: `Attendance`, `Attendance - Kids`, `First-Time Guests`, `Salvations`, `Rededications`, `Contributions`, `Emerging Leaders`. Existing CM categories are never renamed or deleted.
- Contributions are whole USD dollars, ~$10–25 per adult.
- CM limit 5,000 records/hour (plan: 3,920).
- Never use `Process.sleep` in tests; use `start_supervised!`. No `@apply`, no new deps.
- Per the user's CLAUDE.md: characterization tests first, one commit per task, run the full suite after each task and revert the task if it goes red. Finish with `mix precommit`.
- Destructive step (deleting the 100 local "GP" campuses) happens only in Task 8, only after the user confirms the CM demo account was reset.

## Review Focus

- Re-running `seed!` / seeding reports twice creates no duplicate campuses, leaders, reports or records.
- The ghost group has no `Report` and no CM/local record in its silent weeks (not zeros: the assistant must see "no data").
- Seed note texts contain no phone numbers or emails (`recent_reports` returns raw `Report.text`; `Notes.clean` only runs on CM publish).
- CM publish stops cleanly on HTTP 429/other errors and a second run resumes (existing records are skipped via `exists?/1`).
- Old "GP" campuses still present: `decorate!`/`backfill_history` must ignore them (match `"SG "` only).

## File Structure

- Create `lib/reportes_cm/demo/zones.ex` — NYC catalog: `groups/0`.
- Create `lib/reportes_cm/demo/curves.ex` — pure numbers: `value/4`.
- Create `lib/reportes_cm/demo/stories.ex` — note texts: `notes/2`.
- Create `lib/reportes_cm/demo/reports.ex` — local leaders, reports, report records, local cm_records.
- Modify `lib/reportes_cm/demo.ex` — use the modules above; categories; history; reset.
- Modify `lib/mix/tasks/reportes.demo.ex` — flags/docs.
- Modify `test/reportes_cm/demo_test.exs`; create `test/reportes_cm/demo/{zones,curves,stories,reports}_test.exs`.

---

### Task 1: Characterization tests of current `Demo`

**Files:** Test: `test/reportes_cm/demo_test.exs` (add a `describe "characterization (pre-NYC)"` block; it is rewritten in Task 2).

**Interfaces:** Consumes `Demo.seed!/2`, `decorate!/2`, `backfill_history/3`, `size/1`. Produces nothing.

- [ ] **Step 1:** Add tests locking current behavior, then run green against unchanged code:
  - `seed!(org, 5)` creates campuses whose `aliases == ["GP 001","GP 1"]` (n=1), a service time with `day_of_week: 4`, `time_of_day` 20:00, `cm_timezone "America/Cancun"`.
  - A seeded campus has all of: `address, city, postal_code, latitude, longitude, host_name, host_phone ("998"+7 digits), notes == "Dato de prueba"`; coordinates identical across two `seed!` runs.
  - `seed!` on an org that already has categories returns `categories_and_roles: false` and does not alter them; on an empty org creates 4 with `kind: "Attendance"`, `format: "number"`.
  - `backfill_history(org, 8, ~D[2026-11-23])` with one campus `n=3` (rem 3 → alternating ±2): the 8 values of one category alternate between two levels differing by 4 (±noise ≤ 2) — assert `abs(a - b) <= 8` and record count == 8; for `n=4` assert last value ≥ first value.
  - Idempotent: running `backfill_history` twice with the stub returning 422 `"A record … already exists"` still returns `{:ok, 0}` on the second pass.
- [ ] **Step 2:** `mix test test/reportes_cm/demo_test.exs` → all PASS (these characterize existing code; if one fails, fix the test, not the code).
- [ ] **Step 3:** Commit `test: characterize current Demo seeds`.

### Task 2: `Demo.Zones` and the SG/NYC rename

**Files:** Create `lib/reportes_cm/demo/zones.ex`, `test/reportes_cm/demo/zones_test.exs`; modify `lib/reportes_cm/demo.ex`, `test/reportes_cm/demo_test.exs`.

**Interfaces:**
- Produces `ReportesCm.Demo.Zones.groups() :: [group]` where `group = %{n: pos_integer, code: "001", name: "SG 001 Harlem", zone: "Harlem", borough: String.t(), aliases: [String.t()], profile: atom, lat: float, lon: float, postal_code: String.t(), address: String.t(), host_name: String.t(), host_phone: String.t()}`, ordered so groups 1–20 are one per zone and 21–40 the second per zone.
- `profile ∈ [:growing, :declining, :closed, :burnout, :ghost, :spike, :newborn, :steady, :strong]` (zone-level profile; see Task 3 for meaning). Assignment: Astoria→`:growing` (both groups), Bay Ridge→`:declining`, Flushing→`:closed`, Harlem→`:burnout` for group 15 and `:strong` for its twin; `SG 019 St. George`→`:ghost`; one group `:spike` (Jackson Heights twin), one `:newborn` (Williamsburg twin); the rest `:steady`.
- Keeps `Demo.size/1` (`:test`→20, `:demo`→40).

- [ ] **Step 1:** Write `zones_test.exs`: `length(groups()) == 40`; 20 distinct zones, each exactly twice; groups 1–20 hold 20 distinct zones; `Enum.find(&(&1.n == 3)).name == "SG 003 Astoria"`; names unique; every lat in 40.55..40.92 and lon in -74.26..-73.70; the four boroughs besides Manhattan each have ≥2 zones; profiles contain each of `:growing, :declining, :closed, :burnout, :ghost, :spike, :newborn`; the example groups from the spec (Astoria growing, Bay Ridge declining, Flushing closed, Harlem burnout, St. George ghost) hold. Run → FAIL.
- [ ] **Step 2:** Implement `Zones.groups/0` with 20 real neighborhoods (≥3 in Brooklyn, ≥3 in Queens, ≥1 Bronx, ≥1 Staten Island, Manhattan the rest; include Harlem, Astoria, Flushing, Bay Ridge, St. George, Jackson Heights, Corona, Williamsburg, Bushwick), real-ish coordinates and ZIPs, jitter as in the current `jitter/2`, English host names (`@first_names`/`@last_names` replaced with common English names), `host_phone` `"917"+7 digits` via hash. Compute once (`@groups`) at compile time.
- [ ] **Step 3:** In `demo.ex` replace `@zones`, `group/1`, `host/1`, `jitter/2` with `Zones.groups/0`; set `@timezone "America/New_York"`, `@cm_timezone "Eastern Time (US & Canada)"`, `details.city "New York"`, `address "<zone>, New York, NY"`, `notes "Demo data"`; names/alias/regex use `"SG "` (`group_number/1`, `backfill_history` pattern, `decorate!`, `create_in_cm` slugs `"SG001"`). Update moduledoc to English/NYC.
- [ ] **Step 4:** Update `demo_test.exs`: Task 1 characterization assertions become the NYC equivalents (SG names/aliases, `city == "New York"`, `size(:demo) == 40`, `size(:test) == 20`, parser finds `"Report SG 042"` and `"SG 7"`, `create_in_cm` creates 39 + 1 existing, description `"SG 002 Harlem"`). Run `mix test` → PASS.
- [ ] **Step 5:** Commit `feat(demo): NYC Small Groups instead of Cancún GP`.

### Task 3: `Demo.Curves` (numbers with zone personality)

**Files:** Create `lib/reportes_cm/demo/curves.ex`, `test/reportes_cm/demo/curves_test.exs`.

**Interfaces:**
- Produces `Curves.value(group, key, week, weeks) :: non_neg_integer | nil` with `key ∈ [:attendance, :kids, :guests, :salvations, :rededications, :contributions, :leaders]`, `week` 0-based oldest→newest (`0..weeks-1`), `weeks` normally 14. `nil` means no report that week (only the ghost group's last 3 weeks and the newborn's first 9 weeks → every key `nil`).
- `Curves.keys/0 :: [atom]` and `Curves.category_name(key) :: String.t()` (the exact names from Global Constraints).
- Consumes `group.n` and `group.profile` from `Zones`.

- [ ] **Step 1:** Tests (all with `weeks = 14`, loops over `0..13`):
  - `:steady` attendance in 10..16 every week; kids 2..5; contributions between `8*att` and `26*att` (so typically $150–400).
  - `:growing` week 13 attendance − week 0 ≥ 5; sum of `:guests` over weeks ≥ 12.
  - `:declining` attendance falls ≥ 4 between week 9 and week 13; `:guests` all 0.
  - `:closed` `:guests` all 0 and attendance spread (max−min) ≤ 3.
  - `:burnout` and `:strong` attendance ≥ 18; `:leaders` all 0 for `:burnout`; contributions ≥ 400 for `:strong`.
  - `:ghost` weeks 11,12,13 all keys `nil`; weeks 0..10 non-nil.
  - `:newborn` weeks 0..8 `nil`, weeks 9..13 attendance rising from 6 to ≥ 8.
  - `:spike` has exactly one week with attendance ≥ 2.5× its median and ≥ 2 salvations that week.
  - Network salvations per week (sum over 40 groups, non-nil) average between 3 and 9; rededications total ≤ 25 over 14 weeks.
  - Determinism: two calls with same args equal.
  - Seasonal: network attendance mean for weeks 0–1 (late Aug) < mean for weeks 3–5 (Sept) by ≥ 3%.
  - Run → FAIL.
- [ ] **Step 2:** Implement with `:erlang.phash2({n, key, week}, m)` noise (±2 on attendance, kids ±1), per-profile slope from the spec table, a seasonal multiplier by week (low 0–1, bump 3–5), contributions = `attendance * per_head` with `per_head` in 10..25 derived from `n` (strong zones higher) and a ~1 in 25 chance of a `0` week; salvations/rededications/guests as rare-event hashes. Guarantee `nil` rules above.
- [ ] **Step 3:** `mix test test/reportes_cm/demo/curves_test.exs` → PASS; full `mix test` green.
- [ ] **Step 4:** Commit `feat(demo): per-profile weekly curves`.

### Task 4: Categories (7, English)

**Files:** Modify `lib/reportes_cm/demo.ex`, `test/reportes_cm/demo_test.exs`.

**Interfaces:**
- Consumes `Curves.keys/0`, `Curves.category_name/1`.
- Produces `Demo.ensure_categories_in_cm(creds) :: :ok | {:error, term}` — lists CM categories, creates only the missing names via `Client.create(creds, :categories, %{name:, kind:, format:})` (`kind: "Other"`, `format: "number"`, except `Contributions` already exists; `Salvations` kind `"Salvations"`).
- `seed_categories_and_roles!/1` (local, only when the org has none) now creates the 7 with cm_ids 9001–9007, `format "currency"` for Contributions, and English synonyms (e.g. Attendance: `["adults","attendance","people"]`, Guests: `["first timers","first-time guests","visitors","new"]`, Leaders: `["emerging leaders","leaders in training","apprentices"]`).

- [ ] **Step 1:** Tests: local seed creates exactly the 7 names; `ensure_categories_in_cm` with a stub listing `["Attendance","Contributions"]` POSTs exactly the other 5 and nothing already present; the parser maps `"3 first timers"` to the Guests category. Run → FAIL.
- [ ] **Step 2:** Implement both. `create_in_cm/2` calls `ensure_categories_in_cm/1` first.
- [ ] **Step 3:** Tests PASS; full suite green. Commit `feat(demo): seven English categories`.

### Task 5: History from `Curves` (CM and local)

**Files:** Modify `lib/reportes_cm/demo.ex`, `test/reportes_cm/demo_test.exs`.

**Interfaces:**
- Consumes `Curves.value/4`, `Curves.keys/0`, `Curves.category_name/1`.
- `backfill_history(org, weeks \\ 14, today \\ Date.utc_today()) :: {:ok, count} | {:error, term}` — same signature; replaces `history_value/4`, `classified_categories/1` and the `rem(n, 4)` trends; resolves org categories by **name** (skips keys whose category is missing), skips `nil` values, and returns `{:ok, n}` where `n` counts only newly created.
- New `seed_history!(org, weeks \\ 14, today \\ Date.utc_today()) :: non_neg_integer` — writes `ReportesCm.Reports.CmRecord` rows locally (upsert, fake `cm_id` ≥ 5_000_000 unique per `{campus, category, date}`) for the same values, so local mode has history.

- [ ] **Step 1:** Tests: with 2 SG campuses and the 7 categories, `backfill_history` posts `campus × categories × 14` minus nils (assert the ghost campus posts nothing for its last 3 Thursdays); dates are Thursdays from `2026-08-20` to `2026-11-19` for `today ~D[2026-11-25]`; `seed_history!` twice yields the same row count (idempotent); a 429 stub response returns `{:error, {:http, 429, _}}` and a rerun with a 422-"already exists" stub returns `{:ok, 0}`. Run → FAIL.
- [ ] **Step 2:** Implement; update the Task 1 characterization tests that referenced the old trends (they are replaced by the above).
- [ ] **Step 3:** Suite green; commit `feat(demo): 14-week history driven by zone curves`.

### Task 6: `Demo.Stories` (note texts)

**Files:** Create `lib/reportes_cm/demo/stories.ex`, `test/reportes_cm/demo/stories_test.exs`.

**Interfaces:**
- Produces `Stories.notes(group, week) :: [String.t()]` — 0, 1 or 2 texts for that group-week (`[]` = no report that week, deterministic; ~70% of non-silent group-weeks have ≥1, ~25% of those have 2). Returns `[]` whenever `Curves.value(group, :attendance, week, 14)` is `nil`.
- Produces `Stories.leader_names/0`-free: leader naming lives in Task 7.

- [ ] **Step 1:** Tests: ghost group has `[]` for weeks 11–13 and its week 10 note mentions skipping (`~r/skip/i`); no text matches `~r/\d{3}[-\s]?\d{3}[-\s]?\d{4}|@/` (no phones/emails); across all groups/weeks total notes between 450 and 650; every text ≤ 500 chars; Bay Ridge (`:declining`) has ≥ 1 note matching `~r/tired|work|exhausted/i` in weeks 9–13; Astoria has a note matching `~r/new|split|space/i` in weeks 8–13; Harlem burnout has one matching `~r/pace|tired|burn/i`; at least one Corona group note contains Spanish (`~r/gracias|hermanos|oraci/i`); a multi-week story exists: some group has the same first name in notes on ≥ 3 different weeks.
- [ ] **Step 2:** Implement: a compile-time map `profile → [story]` where a story is a list of `{week_offset, text}` entries (40 stories total reused with variations by group `n`, first names from a list chosen by hash), plus ~30 neutral one-liners (`"Good night, same faithful group."`) and ~6 with typos; writes no personal data.
- [ ] **Step 3:** Tests PASS; suite green. Commit `feat(demo): leader note stories`.

### Task 7: `Demo.Reports` (leaders, reports, records)

**Files:** Create `lib/reportes_cm/demo/reports.ex`, `test/reportes_cm/demo/reports_test.exs`; modify `lib/reportes_cm/demo.ex` (`seed!/2` calls it).

**Interfaces:**
- Consumes `Zones.groups/0`, `Stories.notes/2`, `Curves.value/4`, synced/seeded `Campus` and `Category` rows, `Setup.request_leader!/2` + `Setup.authorize_leader!/2`, `Report` actions `:hold` then `:update` (status `:posted`, `extraction`), `ReportRecord :create` and `:mark_posted`, `LeaderCampus :add`.
- Produces `Demo.Reports.seed!(org, weeks \\ 14, today \\ Date.utc_today()) :: %{leaders: n, reports: n, records: n}`, idempotent (reports keyed by `message_id "demo-<code>-<date>-<k>"`; leaders by chat id `"1212555<code>@c.us"`).
- Report rows: `chat_id` = the leader's chat id, `sender` same, `text` = story note (for group-weeks with no note, a bare numbers message such as `"SG 007: 13 adults, 3 kids"`), `received_at` the Thursday 22:00 local converted to UTC; status `:posted`, except two deterministic reports left `:needs_review`; one report per ~12 group-weeks followed next day by a second report whose numbers differ by 1–2 (the correction). `ReportRecord`s for each non-nil category value, `status :posted` with fake `cm_record_id`.
- People: 1 leader per group (English names, hash-picked), 6 co-leaders (linked to 6 groups via `LeaderCampus`), 5 zone supervisors (linked to the 4 groups of their boroughs' zones is out of scope: link each supervisor to the groups of 2 neighboring zones).

- [ ] **Step 1:** Tests (use `Demo.seed!(org, 20)`, `Reports.seed!(org, 14, ~D[2026-11-25])` after `seed_history!`): total reports within 450–650; leader count 40+6+5; `Queries.recent_reports/3` (actor admin) for `"SG 011 Bay Ridge"` returns ≥ 3 reports with non-nil `leader_name`; the ghost campus returns no report received after its week 10; running `seed!` twice leaves counts unchanged; exactly two `:needs_review` reports; no `Oban.Job` rows inserted (`Repo.aggregate(Oban.Job, :count) == 0`). Run → FAIL.
- [ ] **Step 2:** Implement per Interfaces; build `message_id`s deterministically; wrap each group-week in the idempotency check. Wire `Demo.seed!/2` to call `Reports.seed!/3` and `seed_history!/3` after campuses/categories.
- [ ] **Step 3:** Tests PASS; suite green. Commit `feat(demo): leaders, reports and notes the assistant can read`.

### Task 8: Mix task, reset, and the live CM run

**Files:** Modify `lib/mix/tasks/reportes.demo.ex`, `lib/reportes_cm/demo.ex`, `test/reportes_cm/demo_test.exs`.

**Interfaces:**
- Produces `Demo.reset_local!(org) :: %{campuses: n}` — destroys this org's campuses, service times, cm_records, reports, report records, leaders and their identifiers/links (every demo-era row; categories untouched), in one transaction.
- Mix flags: existing `--demo`, `--cm`, `--history`, `--yes`; add `--reset` (requires `--yes`, prints counts first).

- [ ] **Step 1:** Test `reset_local!`: after `seed!` + reports it leaves 0 campuses/leaders/reports/cm_records and keeps categories; a second org's rows are untouched. FAIL → implement → PASS. Update task docs/`@shortdoc` to NYC/English.
- [ ] **Step 2:** `mix precommit`; fix findings. Commit `feat(demo): reset task and NYC docs`.
- [ ] **Step 3 (gate — ask the user first):** Confirm the CM demo account was reset and Settings are `USD` / `en` / `America/New_York` (currently MXN / es / America/Cancun in the dev DB). Then run in order, reading each output: `mix reportes.demo --reset --yes` → `mix reportes.demo --demo --cm` (dry run) → `mix reportes.demo --demo --cm --yes` → `mix reportes.demo --demo --history --yes` → `mix reportes.demo --demo` (local campuses/leaders/reports). Expected: 40 campuses, ~3,920 records, ~550 reports; the Campuses page shows "SG 0xx" names.
- [ ] **Step 4:** Ask the assistant 3 questions from the spec's list (growing/declining zones, who needs follow-up, what do Bay Ridge leaders say) and report results to the user.

### Task 9: Spec correction

- [ ] Edit the spec: the history window ends at the last past Thursday (Nov 19, since Nov 26 is in the future), so Thanksgiving week is not included; seasonality = late-summer low, September bump. Commit `docs: align NYC seeds spec with history window`.
