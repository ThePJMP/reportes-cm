# Handoff — implementar el núcleo (rama `feat/nucleo`)

Contexto: `PLAN.md`. Los tests T1–T7 ya están escritos y en rojo; **el trabajo es
hacerlos pasar sin cambiar lo que prueban** (si un test tiene un error real, se
corrige y se explica en el commit). Reportes reales: `test/fixtures/reportes_reales.md`.

## Decisiones tomadas
- Una llave y un modelo de Anthropic por instalación, no por organización. Viven en BD
  (`Setup.Settings`, una fila; llave cifrada con AshCloak) y los sube un admin desde la UI.
  `ANTHROPIC_API_KEY` / `ANTHROPIC_MODEL` son un override opcional por entorno (tienen prioridad).
- Admin = `User.admin`. El registro público está cerrado; el primero se crea en el
  asistente `/admin/onboarding` (o con `ADMIN_PASSWORD=... mix reportes.admin EMAIL`).
- La organización se identifica por `waha_session` (único).
- Categorías en 0 se envían a Church Metrics; la respuesta del bot no las muestra.
- «El modelo propone, el código decide»: Claude solo extrae conteos por rol;
  `Resolver` (puro) mapea, suma, verifica el total y decide.
- HTTP siempre con `Req`; cada cliente lee `req_options` de su config
  (`config/test.exs` ya pone los stubs de `Req.Test`). Sin reintentos en los
  clientes: los reintentos son de Oban.

## Estado posterior (UI de administración)
- `/admin/onboarding` (asistente), `/admin/organization`, `/admin/settings`, `/admin` (resumen), `/admin/leaders`, `/admin/review`, `/admin/config` (un solo LiveView, `MappingLive`, por `live_action`)
  (roles, alias de campus y bandeja «Por resolver» que reprocesa reportes `:needs_review`).
- `Waha.configure_webhook/3` no hace PUT si el webhook ya coincide; el PUT reinicia la sesión.
- Errores HTTP de WAHA: `{:http, status, message}`.

## Contratos que esperan los tests

### `ReportesCm.ChurchMetrics.Client` (T1)
- `list(creds, :campuses | :categories | :service_times)` → `{:ok, [map]}`,
  sigue `Link rel="next"`. Base `https://churchmetrics.com/api/v1/`, rutas `.json`.
- `create_record(creds, map)` → `{:ok, map}`; errores: `{:error, {:http, status, body}}`,
  `{:error, :rate_limited}` (403), `{:error, :unauthorized}` (401).
- `creds = %{email:, api_key:}`.

### Dominio `ReportesCm.Setup` (Ash, agregar a `:ash_domains`)
- `Organization`: name, timezone (IANA), cm_email, cm_api_key, waha_url,
  waha_api_key, waha_session (único), waha_webhook_secret, report_chat_id
  (grupo de SALIDA: el bot publica ahí el reporte formateado con fotos y el resumen
  semanal; los líderes reportan al bot por privado).
  Llaves cifradas con AshCloak (falta crear `ReportesCm.Vault`).
- `Campus`: organization_id, cm_id, name, cm_timezone, active, aliases
  `{:array, :string}`, service_time_cm_id. Identidad (organization_id, cm_id).
- `Category`: organization_id, cm_id, name, kind, format, active.
- `ServiceTime`: organization_id, cm_id, campus_cm_id, day_of_week,
  time_of_day (string `"HH:MM:SS"`), cm_timezone, active.
- `RoleMapping`: organization_id, key, label, synonyms `{:array, :string}`, category_id.
- Code interface usado en tests: `create_organization!`, `upsert_category!`,
  `upsert_service_time!`, `upsert_campus!`, `map_campus!(campus, %{aliases:, service_time_cm_id:})`,
  `create_role_mapping!`.

### `ReportesCm.ChurchMetrics.Sync.run(org)` (T2)
- `{:ok, %{campuses: n, categories: n, service_times: n}}`; upsert por `cm_id`;
  lo que ya no viene → `active: false`; no pisa `aliases`; campus con un solo
  service time lo toma como default. Ante error de API no toca nada.

### `ReportesCm.WhatsApp.Webhook` (T3)
- `verify(raw_body, signature_hex | nil, secret)` → `:ok | {:error, :invalid_signature}` (HMAC sha512).
- `parse(event)` → `{:ok, %Webhook.Message{session, message_id, chat_id, sender, text, received_at}} | :ignore`.
- Ruta `POST /webhooks/waha` (pipeline `:api`), necesita el **cuerpo crudo** (body
  reader que lo guarde en `conn.assigns`). Header `x-webhook-hmac`. 401 si la firma
  falla; 200 en todo lo demás (también si se ignora).

### Dominio `ReportesCm.Reports`
- `Report`: organization_id, message_id (único por org), chat_id, sender, text,
  received_at, status (`:received | :parsed | :posted | :needs_review | :ignored | :failed`),
  extraction (map), review (map), input_tokens, output_tokens.
- `ReportRecord`: report_id, campus_cm_id, category_cm_id, service_time_cm_id,
  date, value, status (`:pending | :posted`), cm_record_id.
- `Reports.receive_message(org, %Message{})` → `{:ok, report}`, idempotente por
  message_id; encola `Workers.ParseReport` solo la primera vez.

### `ReportesCm.Reports.Mapping` (struct)
`%Mapping{timezone, categories: [%{cm_id, name}], roles: [%{key, label, synonyms, category_cm_id}],
campuses: [%{cm_id, name, aliases, service_time_cm_id, time_of_day, cm_timezone}]}`
— se arma desde la BD de cada organización.

### `ReportesCm.Reports.Extractor.extract(text, mapping, opts \\ [])` (T4)
- `{:ok, extraction_map, %{input_tokens, output_tokens}}`. Tool `record_report`,
  `tool_choice` forzado; `roles` con `properties` = claves del mapeo y
  `additionalProperties: false`. Campos por grupo: group, date (`YYYY-MM-DD` o nil),
  roles, unknown_roles `[%{label, count}]`, total. Raíz: is_report, is_correction, groups.
- Validación en código → `{:error, :invalid_output}`; sin tool_use → `{:error, :no_tool_use}`.

### `ReportesCm.Reports.Resolver.resolve(extraction, mapping, received_at)` (T5)
- `:ignore` o lista de `{:ok, %{campus, date, values: %{category_cm_id => n}, total, correction?}}`
  / `{:needs_review, %{reasons, group, campus, sum, total, unknown_roles}}`.
- Alias: normalizar (minúsculas, sin acentos, sin espacios ni puntuación); igualdad exacta.
- Categorías no mencionadas → 0 (salvo en correcciones, que solo tocan lo mencionado). Con total, debe cuadrar.
- Fecha: la del mensaje en la zona de la org; si viene en el texto, solo últimos 14 días.

### `ReportesCm.Reports.Reply` (T7)
- `captured(resolution, mapping)` y `needs_review(review)` → texto en español, sin teléfonos.

### Workers (T6)
- `ParseReport` (`%{"report_id"}`): extrae + resuelve; crea `ReportRecord` pendientes
  y encola `PublishReport`; o `:needs_review` + respuesta; o `:ignored`. Error de
  Claude → `{:error, _}` y el status sigue `:received`.
- `PublishReport`: publica solo los pendientes; si todos quedan `:posted` → reporte
  `:posted` y responde con `Waha.send_text`. `service_date_time` = fecha + hora del
  service time con `Z`; `service_timezone` = zona de Church Metrics; `replaces: true`.
- `ReportesCm.WhatsApp.Waha.send_text(org, chat_id, text, reply_to)` →
  `POST {waha_url}/api/sendText` con `X-Api-Key`.

## Orden sugerido
1. `Setup` + Vault + migraciones → T2 necesita la BD.
2. `ChurchMetrics.Client` (T1) y `Sync` (T2).
3. `Resolver` y `Reply` (puros, T5 y T7).
4. `AI.Anthropic` + `Extractor` (T4). Luego `mix test --only live` con la llave real.
5. `Reports` + webhook + workers (T3, T6).
6. `mix precommit`.
