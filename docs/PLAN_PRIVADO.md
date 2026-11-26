# Plan: private reports, photos and token savings

Decisions: private chats only (the group is no longer read); authorized leaders (no
"any number" option); photos only to the WhatsApp group, not to Church Metrics; storage
behind a `Storage` module (local volume first, RustFS/S3 later by swapping the adapter).
Each step: tests first, suite green, its own commit.

1. **Characterization** of the current flow (webhook, `receive_message`, quoted reply).
2. **Authorized leaders**: `Leader` resource (phone, name, optional campus) + admin panel.
   The webhook accepts only private chats (`@c.us`/`@lid`) from authorized leaders; others get a notice.
   `report_chat_id` becomes the *destination group*.
3. **Deterministic parser** (no AI) using roles and aliases; Claude only as a fallback.
   Measure coverage over the `ReportFixtures` sample reports.
4. **Publishing to the group**: summary with leader and campus; private confirmation to the leader.
5. **Photos**: detect images, `Storage.put/get`, associate them with the report by time
   window and forward them to the group.
6. **Learning loop**: what Claude resolves and the parser does not is proposed as an
   alias/synonym and the admin approves it in the inbox.
7. **Short conversation**: if something does not add up, the bot asks and the next reply
   is tied to that report. Fallback: guided form with no AI.
8. **Monthly token cap** per organization (when reached, only parser and form).

Still to measure: prompt caching (~2000 token prefix) and `tool_choice` `any`/`auto`
with a cheaper model (`mix test --only live`).

Next feature (later): campus map and a public page to find the nearest group.
Address, postal code and manual coordinates per campus already exist.
