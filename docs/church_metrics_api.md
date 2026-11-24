# API de Church Metrics (resumen)

Fuente: https://github.com/TangoGroup/churchmetrics-api (README y `sections/*.md`). Resumen de lo
que importa a este proyecto; ante duda, manda la documentación original.

## General

- Base `https://churchmetrics.com/api/v1/`, solo SSL, todas las URLs terminan en `.json`.
- Auth: cabeceras `X-Auth-User` (correo) y `X-Auth-Key`. Solo cuentas **admin** tienen llave.
- `Content-Type: application/json; charset=utf-8` al hacer POST/PUT; si no, `415`.
- Paginación: 30 por página; `per_page` hasta 100 según la doc (el cliente pide 200 y deduplica por `id`).
  Seguir siempre la cabecera `Link rel="next"`.
- Límite: 5 000 peticiones por hora; al pasarlo, `403`.
- Errores 5xx: reintentar después (lo hace Oban).
- Fechas en ISO 8601. Filtros: `start_time`/`end_time`, `start_week`/`end_week`, `week_reference`.
- Los campos que la API administra se ignoran si se envían.

## Recursos

| Recurso | Endpoints | Lo usamos |
|---|---|---|
| records | GET/POST `/records.json`, GET/PUT/DELETE `/records/ID.json` | sí (`create_record`, `list_records`) |
| campuses | GET/POST `/campuses.json`, PUT `/campuses/ID.json` | sí |
| service_times | GET/POST `/service_times.json`, PUT `/service_times/ID.json` | sí |
| categories | GET `/categories.json` | sí |
| **notes** | GET/POST `/notes.json`, GET/PUT/DELETE `/notes/ID.json` | **no (pendiente)** |
| events, regions, churches, organizations, projections, users, groups | ver `sections/` | no |

## Records

Uno por categoría, campus y horario de servicio. Para crear: `category_id`, `campus_id`,
`service_time_id`, `service_date_time`, `service_timezone`, `value`, `replaces`, `event_id` (opcional).
`replaces: true` sobrescribe el valor anterior. `week_reference` lo calcula CM a partir de
`service_time_id` y `service_date_time`. Crear devuelve `201` con el registro; editar y borrar, `204`.

## Notes

**Una sola nota por campus y horario de servicio** (no una por categoría). Es texto libre opcional.

- `POST /notes.json`: `campus_id`, `service_time_id`, `service_date_time`, `text`, `event_id` (opcional). Devuelve `201` con la nota.
- `GET /notes.json`: filtros `campus_id`, `week_reference`, `event_id`, `start_time`, `end_time`, `start_week`, `end_week`. Paginado.
- `PUT /notes/ID.json`: edita (`text`, etc.); `204`.
- `DELETE /notes/ID.json`: `204`.
- **Verificado con una cuenta de prueba (2026-11-24):**
  - Un segundo `POST` para el mismo campus y horario responde `422` con
    `"A note with a value already exists for this service time. Please update Note with id N"`.
    Hay que hacer `GET` y luego `PUT`, o leer el `id` de ese error.
  - El texto aceptó hasta 20 000 caracteres (sin límite práctico); nos ponemos un tope propio de 500.
  - `PUT /notes/ID.json` con `{text}` responde `204`; `DELETE`, `204`.
  - `service_date_time` se manda como `YYYY-MM-DDTHH:MM:SSZ` más `service_timezone`, igual que los registros.

### Qué implica para este proyecto

- La nota es por **campus + horario + semana**, igual que la clave con la que ya publicamos registros
  (`campus.cm_id`, `service_time_cm_id`, fecha). Un reporte con varios grupos produce varias notas.
- Para no duplicar ni perder notas conviene: buscar con `GET /notes.json?campus_id=…&week_reference=…`,
  `PUT` si existe y `POST` si no. Una corrección del líder actualiza la misma nota.
- Si dos líderes reportan el mismo campus y semana, hay que decidir si se concatenan o gana la última.
