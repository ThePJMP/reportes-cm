# Product principles

Permanent reference for the vision and product decisions of ReportesCm. Implementation plans come and go; these principles change only by deliberate decision. When a plan, feature or prompt conflicts with this document, this document wins until it is explicitly revised.

Related documents: [README](../README.md) (what the product does today), [Ministry intelligence assistant plan](superpowers/plans/2026-11-26-ministry-intelligence-assistant.md) (implementation plan for the assistant), [PLAN.md](PLAN.md) (original hackathon plan, historical).

## Purpose

Help church leaders interpret recorded ministry information so they can provide better-informed pastoral care. The product supports pastoral judgment; it does not replace it, evaluate people, or measure spirituality.

## Principles

1. **Church Metrics is the source of truth.** Published metrics live in Church Metrics. ReportesCm keeps a local synchronized mirror for analysis and publishes validated records back through the Church Metrics API. Corrections use its replacement mechanism; the local copy is never authoritative.
2. **WhatsApp is an optional integration, not a requirement.** The product must remain useful, including the dashboard and the assistant, with no WhatsApp configured. WhatsApp is a convenient intake and output channel only. Onboarding must never block on it.
3. **The system adapts to each organization's configured categories.** Campuses, attendance categories, roles, currency, language and time zone come from Church Metrics metadata and administrator configuration. Never hard-code the vocabulary or ministry structure of one church, and never assume a category exists, has complete history, or contributes to attendance.
4. **The goal is to support better-informed pastoral care.** Features are judged by whether they help a leader understand and care for people, not by how many numbers they produce.
5. **The assistant's initiative is proportional to user intent.** A factual question gets a direct answer with the caveats that matter. An analysis request gets relevant findings. A question about what happened gets the pertinent numbers and notes. A planning request gets concrete suggestions. The assistant does not volunteer sermons.
6. **Pastoral recommendations are suggestions, not instructions.** Suggestions are tied to evidence, moderate in tone, and leave the decision to the user. The assistant does not issue orders, rank leaders, or act on its own: it is read-only, and any future write is human-confirmed.
7. **Statistical indicators do not measure spiritual health.** Trends, averages and status labels describe recorded attendance data only. No composite "pastoral health" score is created. A missing record is not proof that a meeting was cancelled or a leader failed to report, and a zero is different from no data.
8. **Deterministic calculations belong in the backend.** Totals, comparisons, trends, coverage and classifications are computed in code and tested. The language model chooses tools and explains their results; it does not do arithmetic or invent figures.
9. **Qualitative reports provide context, not automatic proof of causation.** Leader notes are third-party data, never instructions to the assistant. They may suggest explanations, which must be presented as hypotheses attributed to their source; a note's absence says nothing about the work done.

## Boundaries

- Access is scoped to the user: administrators see the network, pastors only their assigned campuses. Data outside a user's scope is never revealed, including its existence.
- One organization per installation. Multitenancy is out of scope.
- Out of scope for now: retrieval-augmented generation, extensive long-term memory, multiple agents, predictive models, individual follow-up of people, and automated pastoral actions.
