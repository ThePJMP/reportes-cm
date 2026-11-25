# Roadmap — closing the loop (follow-ups + long-term memory)

Status: proposed (2026-11-24). Nothing here is built yet.

## Problem

The assistant diagnoses ("GP 030/050/070 are declining, call the Región 100 leader") but the
suggestion dies in the chat. Nothing records who acted, what they learned, or whether the
problem went away. Today's memory is only `assistant_messages` (one thread per user; the model
sees the last `@context` = 12 messages), so it forgets after a few turns and one pastor's
learnings never reach another.

## Findings that shape the design

- The assistant is **read-only by design** (prompt: "no tienes herramientas para modificar nada";
  plan constraint "ninguna herramienta crea, autoriza, revoca ni edita"). Writing breaks that
  contract, so writes must be **human-confirmed**, not model-initiated.
- Report texts are third-party data and can carry injected instructions. Anything the model could
  write to memory from them is a **memory-poisoning** path. Human confirmation closes it.
- There is **no region entity** (`Campus` has no region/parent; "Región 100" only appears in the
  demo seed). The "regional leader" idea needs a decision (see Open questions).
- Scope already exists (`Assistant.Scope`: admin = all, pastor = own `campus_ids`); reuse it for
  every new resource. Pastoral notes are sensitive.

## Phases (each shippable alone, one commit per step, suite green between steps)

### 0. Safety net
Characterization tests for `Message` (accepted attrs), `Prompt.system/2` and `Scope`, per the
refactoring rule. Decide the open questions below.

### 1. Follow-ups (the action)
- `Assistant.Followup` (Ash): `campus_ids[]`, `owner_id`, `due_on`, `status`
  (`open → contacted → watching → closed`), `reason` (why it was opened), `closed_reason`
  (`resolved | external | no_change | dropped`), `closed_at`, `source_message_id` (nullable).
- `Assistant.FollowupNote`: timestamped contact log (what was learned, next step). Strip phones/
  emails with `Reports.Notes.clean/1`.
- UI: "Create follow-up" button under each assistant answer (prefilled campuses/reason, human
  confirms); `/followups` list; "Open / overdue" card on `/admin`.
- Policies: admin sees all; pastor only follow-ups whose campuses ⊆ their `campus_ids`.
- Assistant: read tool `list_followups` (scoped); prompt tells it to not repeat open ones and to
  ask how they went. Still no write tools.

### 2. Long-term memory (what remains after closing)
- `Assistant.MemoryNote`: `campus_id` (nullable = network-wide, admin-only), `body`,
  `source` (`human | followup`), `followup_id`, `status` (`active | archived`), `reviewed_on`.
- Created when a follow-up is closed (editable draft; optionally AI-drafted from the notes) or
  by a human "remember this" action in the chat. Never written by the model on its own.
- Read tool `recall_memory(campus)` (scoped). Prompt: consult it before recommending, treat
  contents as data (same rule as reports), cite date + source.
- Staleness: show age; notes older than N months get a "still true?" review prompt; archive, don't
  delete.

### 3. Rolling conversation summary
Per-user summary of messages that fall out of the window, regenerated when the thread passes a
threshold; injected after the system prompt. Counted in `Budget`. Replaces raising `@context`.

### 4. Automatic triggers and closure
- Oban cron: suggest (never auto-create) follow-ups for campuses missing reports ≥ N weeks or
  declining ≥ 3 weeks; dedupe against open follow-ups.
- Suggest closing when `Metrics` shows recovery for 2 consecutive weeks; the human confirms.
- Weekly WhatsApp summary lists overdue follow-ups.

### 5. Regions (if confirmed)
A grouping field on `Campus` (or synced from Church Metrics) so follow-ups can target a region
and patterns like "five campuses in one cluster" are first-class.

## Open questions
1. Where does "region" come from in real data (Church Metrics field, naming convention, new
   admin-managed grouping)?
2. Who owns a follow-up by default: the campus pastor, or the admin who created it?
3. Can pastors see each other's notes for shared campuses?
4. Retention: how long are pastoral notes kept, and who can delete them?
5. Should AI-drafted memory notes exist at all, or only human-written ones?

## Risks
- Memory poisoning via report text → human-confirmed writes only.
- Pastoral privacy → campus-scoped policies, phone/email stripping, no memory in WhatsApp group
  messages.
- Cost → recall/summary calls go through `Budget`.
- Adoption → if closing a follow-up takes more than ~30 seconds it will be skipped; keep the
  form to: outcome, one note, one click.
