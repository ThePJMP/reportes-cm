# Church Metrics API (summary)

Source: https://github.com/TangoGroup/churchmetrics-api (README and `sections/*.md`). A summary of
what matters to this project; when in doubt, the original documentation rules.

## General

- Base `https://churchmetrics.com/api/v1/`, SSL only, every URL ends in `.json`.
- Auth: `X-Auth-User` (email) and `X-Auth-Key` headers. Only **admin** accounts have a key.
- `Content-Type: application/json; charset=utf-8` on POST/PUT; otherwise `415`.
- Pagination: 30 per page; `per_page` up to 100 per the docs (the client asks for 200 and deduplicates by `id`).
  Always follow the `Link rel="next"` header.
- Limit: 5,000 requests per hour; past it, `403`.
- 5xx errors: retry later (Oban does it).
- Dates in ISO 8601. Filters: `start_time`/`end_time`, `start_week`/`end_week`, `week_reference`.
- Fields the API manages are ignored if sent.

## Resources

| Resource | Endpoints | Used by us |
|---|---|---|
| records | GET/POST `/records.json`, GET/PUT/DELETE `/records/ID.json` | yes (`create_record`, `list_records`) |
| campuses | GET/POST `/campuses.json`, PUT `/campuses/ID.json` | yes |
| service_times | GET/POST `/service_times.json`, PUT `/service_times/ID.json` | yes |
| categories | GET `/categories.json` | yes |
| **notes** | GET/POST `/notes.json`, GET/PUT/DELETE `/notes/ID.json` | **no (pending)** |
| events, regions, churches, organizations, projections, users, groups | see `sections/` | no |

## Records

One per category, campus and service time. To create: `category_id`, `campus_id`,
`service_time_id`, `service_date_time`, `service_timezone`, `value`, `replaces`, `event_id` (optional).
`replaces: true` overwrites the previous value. `week_reference` is computed by CM from
`service_time_id` and `service_date_time`. Create returns `201` with the record; edit and delete, `204`.

## Notes

**A single note per campus and service time** (not one per category). Optional free text.

- `POST /notes.json`: `campus_id`, `service_time_id`, `service_date_time`, `text`, `event_id` (optional). Returns `201` with the note.
- `GET /notes.json`: filters `campus_id`, `week_reference`, `event_id`, `start_time`, `end_time`, `start_week`, `end_week`. Paginated.
- `PUT /notes/ID.json`: edits (`text`, etc.); `204`.
- `DELETE /notes/ID.json`: `204`.
- **Verified with a test account (2026-11-24):**
  - A second `POST` for the same campus and time answers `422` with
    `"A note with a value already exists for this service time. Please update Note with id N"`.
    You must `GET` and then `PUT`, or read the `id` from that error.
  - The text accepted up to 20,000 characters (no practical limit); we set our own cap of 500.
  - `PUT /notes/ID.json` with `{text}` answers `204`; `DELETE`, `204`.
  - `service_date_time` is sent as `YYYY-MM-DDTHH:MM:SSZ` plus `service_timezone`, like records.

### What this means for the project

- The note is per **campus + time + week**, the same key we already publish records with
  (`campus.cm_id`, `service_time_cm_id`, date). A report with several groups produces several notes.
- To avoid duplicating or losing notes: look up with `GET /notes.json?campus_id=…&week_reference=…`,
  `PUT` if one exists and `POST` if not. A leader's correction updates the same note.
- If two leaders report the same campus and week, decide whether to concatenate or let the last one win.
