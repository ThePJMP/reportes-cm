# Identidad de líderes en la BD — Plan de implementación

**Goal:** que la base de datos garantice que un chat o teléfono pertenece a un solo líder (hoy lo "garantiza" el código con buscar-y-crear, sin unicidad), y que los campus de un líder tengan integridad referencial.

**Diagnóstico (2026-11-24):** `20261123213036_add_leader_multiple_ids` quitó el índice único de `chat_id` al pasar a arreglos. `WahaWebhookController.leader/2` hace `find_by_chat` → `find_by_phone` → `request_leader!` sin protección: dos mensajes simultáneos de una persona nueva crean dos líderes. Búsqueda por `ANY(chat_ids)` = escaneo secuencial. `campus_ids` (uuid[]) sin FK.
Datos dev: 1 líder, 0 duplicados, 0 campus huérfanos. Producción sin medir.

## Global Constraints

- Un paso a la vez; tras cada tarea `mix test`. Si falla, revertir la tarea e informar.
- Migraciones reversibles; probar `up` y `down` en copia desechable de la BD y verificar que no se pierden columnas ni filas.
- Los arreglos viejos NO se eliminan hasta la Fase 3, después de verificar en producción.
- Primero tests de caracterización (Tarea 1). Un commit por tarea.
- `mix precommit` al final.

## Decisión de producto pendiente

Hoy, un chat nuevo cuyo teléfono coincide con un líder existente se fusiona solo (`Leaders.attach`). Propuesta: seguir fusionando si el líder está `:authorized` (comportamiento actual), pero dejar traza en `leader_events` (Fase 4). Alternativa más estricta: quedar `:pending` con sugerencia de fusión. **Decidido (2026-11-25): se mantiene la fusión automática**; se fija con tests y se audita en la Fase 4.

## Fase 1 — Identificadores únicos

### Tarea 1: Tests de caracterización
- Crear `test/reportes_cm/setup/leaders_test.exs` fijando: `find_by_chat`, `find_by_phone` (el más antiguo gana), `attach` (sin repetir), `merge` (mueve ids/phones y borra origen), `authorize` (asigna `requested_campus_ids` si no tiene campus; llama `release_held`).
- Columnas de `Leader`: `[:id, :chat_ids, :name, :notes, :phones, :campus_ids, :requested_campus_ids, :status, :inserted_at, :updated_at, :organization_id]`.
- Test del webhook: mensaje de chat desconocido con teléfono conocido añade el id al líder existente.
- Verde antes de seguir.

### Tarea 2: Recurso `LeaderIdentifier` + migración
- Atributos: `id`, `kind` (`:chat | :phone`), `value` (string), `organization_id`, `leader_id` (FK `on_delete: :delete`).
- Identidad Ash `unique_value` sobre `[:organization_id, :kind, :value]` → índice único.
- Migración: crear tabla + `INSERT ... SELECT` desde `unnest(chat_ids)` y `unnest(phones)`. Antes del insert, detectar duplicados; si existen, abortar con mensaje claro (lista de ids) en vez de elegir uno en silencio.
- Probar up/down en copia; contar filas `sum(cardinality(chat_ids)+cardinality(phones))` = filas nuevas.

### Tarea 3: Lectura desde la tabla nueva
> Orden real: primero la escritura (Tarea 4), después la lectura; si no, los líderes nuevos no aparecen en la tabla.
- `Leaders.find_by_chat/2` y `find_by_phone/2` consultan `LeaderIdentifier` (join a `Leader`). Mismos retornos que hoy.
- Tests de la Tarea 1 siguen verdes sin cambios.

### Tarea 4: Escritura dual
- `Leaders.attach/3` y `merge/2` escriben en tabla y en arreglos (los arreglos siguen como espejo hasta Fase 3).
- `merge`: `UPDATE leader_identifiers SET leader_id = target` en una transacción; luego destruir origen.
- Caso: `merge` con identificador ya existente en target → no falla (ON CONFLICT DO NOTHING).

### Tarea 5: Alta atómica en el webhook
- `Setup.request_leader!` + identificadores en una transacción con `upsert` sobre la identidad única; ante conflicto, releer y devolver el líder existente.
- Test de concurrencia: dos `Task` simultáneas con el mismo chat nuevo → exactamente 1 líder.

### Tarea 6: Política de fusión por teléfono
- Implementar la decisión de producto de arriba. Si queda como hoy, solo añadir test que lo fije.

## Fase 2 — Campus con FK

### Tarea 7: `leader_campuses`
- Tabla `leader_id`, `campus_id` (ambos FK `on_delete: :delete`), `requested` boolean, único `[leader_id, campus_id, requested]`.
- Migración: poblar desde `campus_ids` (`requested: false`) y `requested_campus_ids` (`requested: true`); verificar conteos.
- Cambiar `Leader.edit`, `Leaders.authorize`, `FirstContact.remember`, `Reports.release_held`/resolver (`own_campuses`) y `MappingLive`. Tests de la Tarea 1 como red.
- Coordinar con el plan de roles: las políticas por campus de `Leader` usarán este join.

## Fase 3 — Limpieza (hecha antes del primer despliegue: aún no había producción)

### Tarea 8
- Migración que elimina `chat_ids`, `phones`, `campus_ids`, `requested_campus_ids` de `leaders`. `down` los recrea y repuebla desde las tablas nuevas. Probar up/down en copia.

## Fase 4 — Auditoría

### Tarea 9: `leader_events`
- `leader_id`, `actor_id` (nullable: bot), `action` (`:authorized | :revoked | :merged | :auto_attached`), `inserted_at`.
- Registrar en `authorize`, `revoke`, `merge` y `attach` automático.
- Mostrar el último evento en `/admin/leaders`.

## Review Focus

- Dos mensajes simultáneos del mismo chat nuevo → 1 solo líder.
- Fusionar líderes con identificadores compartidos → sin error ni pérdida.
- Migración con duplicados preexistentes → aborta con lista, sin datos perdidos.
- Borrar un campus → desaparece de `leader_campuses`, no queda id huérfano.
- `down` de cada migración restaura el estado anterior sin perder filas.
