# Conversational assistant with ash_ai — analysis

Status: analysis, nothing implemented. Items marked (*unverified*) come from my knowledge
of ash_ai, not from reading its code or testing it here.

## Findings in the code that condition everything

1. **There are almost no policies.** Only `Settings`, `User` and `Token` have an
   `Ash.Policy.Authorizer`. `Campus`, `Leader`, `Report`, `CmRecord`, `Category`, etc. do not,
   and the code reads them with `authorize?: false` (e.g. `AdminSummary`). ash_ai runs tools
   with an actor and respects policies; without policies, "exposing an action" = giving the
   LLM full read access. Policies must be written before exposing anything.
2. **Metrics are not Ash actions.** `Metrics` are pure functions over `CmRecord`. To make
   them tools they must be wrapped in generic actions (`action :x, :map`).
   The model must not compute health/trend: it must call `Metrics`, which already has the
   thresholds from Church Metrics' report.
3. **There is sensitive personal data.** `Report` holds leaders' free text and WhatsApp
   `chat_ids`; `Leader` holds names and chats. Whatever is exposed travels to Anthropic.
4. **A privacy pattern already exists**: the `Extractor` sends only the text and the
   mapping names. The assistant must keep that rule (aggregates only by default).

## The two agents

| | Pastoral | Data |
|---|---|---|
| Typical question | "How is the Norte campus doing? Whom should I call?" | "Attendance for the last 12 weeks by campus", "which one is dropping most?" |
| Output | Warm language, care priorities, no unnecessary raw figures | Exact numbers, tables, explicit windows and assumptions |
| Tools | Health per campus, campuses with sustained decline, weeks without reports, leaders not reporting | Weekly series per campus/category, network in a week, period comparison |
| Personal data | Leader name yes (care role), never the raw report text | Never; aggregates only |
| Suggested model | Sonnet (conversation) | Sonnet or smaller; `Metrics` does the hard work |

Recommended design: **a single entry point (router) and two tool sets**, not two separate
chats. The router decides whether the question is about care or figures, and the pastoral
agent can ask the data one (as a tool) for the figures it needs. That way the data agent
is the only source of numbers and the pastoral one does not invent them.

## How ash_ai fits (*unverified*)

- Tools: a `tools` block in the domain pointing at specific actions; ash_ai exposes them
  to the LLM with the action's schema and passes the actor.
- Chat: built on LangChain; conversations must be persisted (`Conversation` and `Message`
  resources) and shown in a LiveView.
- Conflict with the current code: `AI.Anthropic` is a custom client with the key in the DB,
  validated models, prompt caching and no retries (Oban does them). The interactive
  assistant needs streaming and a tool loop; the lowest-risk option is to
  **leave the extractor as is** and use ash_ai/LangChain only for the assistant
  (two AI paths in the project, on purpose).
- Verify that LangChain can use the key stored in `Setup.Settings`
  (today it is write-only and comes from the DB).

## Security (the most important)

- Read-only. No tool that creates, authorizes, revokes or edits (`authorize_leader`,
  `revoke_leader`, etc. are out).
- Actor = authenticated admin user; explicit policies per resource; no `authorize?: false`.
- Row and window limits per tool (as "bounded queries" already does).
- Log every tool call (who asked, which tool, arguments).
- Cost control: cap on tool-loop iterations and on tokens per message.
- Prompt injection: report text is third-party content; it is not given to the
  assistant (or it is given marked as data, never as instruction).

## Phased plan

1. **Policies** on the read resources (`Campus`, `CmRecord`, `Category`, `Leader`).
   Without this, do not continue. Tests that a non-admin reads nothing.
2. **Generic read actions** wrapping `Metrics` (health per campus, weekly series,
   network in a week, campuses in sustained decline). Tests with `Demo` data.
3. **Data agent** with only those tools, in `iex` (`AshAi.iex_chat`, *unverified*) to
   validate answers against `Metrics` directly.
4. **Pastoral agent** as a layer on top, with the rule of not seeing report text.
5. Admin **LiveView** with persisted conversations, streaming and a cost cap.

## Decisions I need from you

- Who uses the assistant: admin only, or also campus pastors/leaders? (It changes the
  whole policy model: a campus pastor should only see their campus.)
- Can the pastoral agent see report text or only metrics?
- Do you accept two AI paths (own extractor + ash_ai assistant)?
- Monthly token budget for the assistant?

## Verdict

Adopting ash_ai now makes sense, but the real work is not ash_ai: it is phase 1
(policies) and phase 2 (actions over `Metrics`). ash_ai is the small part.
