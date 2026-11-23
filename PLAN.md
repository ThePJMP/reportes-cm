# Plan — Bot de reportes por WhatsApp → Church Metrics (AI for Church Hackathon 2026)

> Nombre provisional del proyecto: `reportes-cm`.
> Categoría: **Operaciones y administración**. Entrega: **viernes 27 nov, 11:59 PM ET**.

## 1. El problema

Cada semana los líderes de célula mandan su reporte al grupo de WhatsApp de la red
(«Los Olivos: 1 supervisor, 2 líderes, 9 jóvenes, 1 invitado»). Alguien tiene que
leer cada mensaje y capturarlo a mano en Church Metrics, donde viven los reportes
semanal, mensual y «Desglose x Semana». Ese paso es lento, se atrasa y tiene errores.

**La solución:** un bot que está en el grupo, entiende cada reporte con Claude (aunque
venga en texto libre), lo sube a Church Metrics por API y responde con lo que entendió
para que el líder lo confirme o lo corrija.

## 2. Alcance

**Entra (MVP)**
- Mensajes de **texto** del grupo de reportes (WAHA → webhook).
- Extracción con Claude: célula, fecha de la reunión y conteos por categoría.
- Escritura en Church Metrics: `POST /records.json` con `replaces: true` (un reporte
  corregido sobrescribe el anterior).
- El bot responde en el grupo, citando el mensaje, con el resumen de lo que capturó, o
  con lo que le faltó para entenderlo.
- Configuración para un admin: llaves (Church Metrics, WAHA, Anthropic), conexión de
  WhatsApp con QR, sincronización de campuses, categorías y service times, y mapeo.
- Bandeja de reportes: recibidos, capturados, por revisar y con error; el admin puede
  corregir y reenviar.
- Página «Plantilla»: el formato sugerido de reporte para líderes y tu plantilla Liquid
  lista para copiar (la API **no** permite crear plantillas).

**Extra (después del núcleo, antes del pulido)**
- **Comandos en el grupo:** `/resumen` (totales de la semana por categoría y por grupo)
  y `/faltan` (grupos que todavía no reportan). Se detectan antes de llamar a la IA:
  no cuestan tokens.
- **Automatizaciones (Oban cron, hora configurable):**
  - Recordatorio de faltantes: «Faltan por reportar: CJ 94, CJ 227 🙏».
  - Resumen semanal al cierre: grupos que reportaron, total por categoría y
    comparación con la semana anterior.
- Todo sale de los reportes guardados en la app (no hace falta leer Church Metrics).
  «Grupos esperados» = campuses mapeados y activos.
- **No** se hacen dashboards en la app: los reportes semanal y mensual ya viven en
  Church Metrics (plantillas Liquid).

**Fuera del MVP (si sobra tiempo, o después)**
- Audios (requieren transcripción, p. ej. Whisper vía Groq u OpenAI).
- Varias organizaciones en la misma instalación (multi-tenant).
- Crear categorías o campuses desde la app (la API lo permite: `POST /categories.json`).

## 3. Modelo de Church Metrics (genérico, se configura en la app)

Nada está fijo en el código: la app **lee la estructura de cada organización desde la
API** y el admin la mapea en pantalla.

- **Sincronizar:** `GET /campuses.json`, `/categories.json` y `/service_times.json`
  (paginados) → copia local. Un botón «Sincronizar» la refresca; lo que se borró en
  Church Metrics queda marcado como inactivo, no se borra.
- **Mapear categorías:** por cada categoría de Church Metrics, el admin decide si
  entra en el reporte, cómo la llaman los líderes («Jóvenes») y sus sinónimos
  («chavos», «jov»). Solo las categorías activas forman el esquema que se le pide a
  Claude, así que otra iglesia con «Adultos / Niños / Visitas» funciona igual.
- **Mapear campuses:** alias como los escriben los líderes, teléfonos de sus líderes
  y service time por defecto.
- **Crear categorías que falten** (opcional): `POST /categories.json`.
- Un registro = una categoría × un campus × un service time × una fecha.

**Configuración de ejemplo (Red Neftalí):** campus = célula; categorías Supervisores,
Líderes, Jóvenes, Invitados; asistencia total = la suma.

## 4. Diseño técnico

Stack: Phoenix 1.8 + LiveView, Ash + AshPostgres, Oban (jobs con reintentos), Req,
AshCloak para cifrar las llaves.

```
WhatsApp (grupo de reportes)
   │  mensaje
   ▼
WAHA ──webhook (HMAC)──► POST /webhooks/waha
                               │ guarda Report (idempotente por message_id)
                               ▼
                         Oban: ParseReport ──► Claude (tool use, esquema del mapeo)
                               │ valida
                               ▼
                         Oban: PostRecords ──► Church Metrics POST /records.json
                               │
                               ▼
                         WAHA sendText (reply_to) ──► «✅ Los Olivos, jue 20 nov: …»
```

### 4.1 Recursos (Ash)
| Recurso | Para qué |
|---|---|
| `Settings` | correo y llave de Church Metrics, URL/llave/sesión de WAHA, `chat_id` del grupo, llave de Anthropic, zona horaria. Llaves cifradas. |
| `Cm.Campus`, `Cm.Category`, `Cm.ServiceTime` | copia local sincronizada desde la API (id, nombre, zona horaria). |
| `CampusMapping` | campus → alias como lo escriben los líderes («Olivos», «Célula de Pablo»), teléfonos de sus líderes, service time por defecto. |
| `RoleMapping` | por organización: rol como lo escriben los líderes («sublíder», «anfitriona») + sinónimos → categoría de Church Metrics. Varios roles por categoría. Las categorías **no** están en el código: salen de la sincronización de cada organización. |
| `Report` | mensaje original, teléfono del remitente, `message_id` (único), estado (`received` → `parsed` → `posted` / `needs_review` / `failed`), extracción en JSON, error. |
| `ReportRecord` | lo que se mandó a Church Metrics: campus, categoría, service time, fecha, valor y `cm_record_id`. |

### 4.2 Clientes HTTP (Req, todos probados con `Req.Test`)
- **ChurchMetrics:** headers `X-Auth-User` / `X-Auth-Key`; `GET campuses.json`,
  `categories.json`, `service_times.json` (paginados por el header `Link`);
  `POST records.json`. Respeta el límite de 5,000 por hora y reintenta los 5xx con Oban.
- **WAHA:** crear e iniciar la sesión con un webhook con HMAC, obtener el QR,
  `sendText` con `reply_to`. (Validar los endpoints exactos con la versión de WAHA
  que instales.)
- **Anthropic:** el mismo cliente que hicimos para sg-admin, pero con **tool use** para
  obtener JSON con esquema: `{campus_key, meeting_date, counts: {categoría: entero}, confidence, issues}`.

### 4.3 Cómo se resuelve un reporte
1. **Filtro:** solo eventos `message` del `chat_id` configurado, que no sean del propio
   bot y de tipo texto. Lo demás se ignora.
2. **Célula:** primero por el **teléfono del remitente** (mapeo); si no, por el alias
   en el texto. Si no se identifica → `needs_review` y el bot pide «empieza tu reporte
   con el nombre de tu célula».
3. **Fecha:** la que diga el mensaje; si no dice, la reunión más reciente de ese campus
   según su service time. Se rechazan fechas futuras o de más de 14 días atrás.
4. **Conteos:** enteros ≥ 0 por rol, sumados por categoría según `RoleMapping`. Si
   el «Total» del mensaje cuadra con la suma, las categorías no mencionadas van en 0;
   si no hay total o no cuadra → `needs_review`.
5. **Publicar:** un `POST` por categoría con `replaces: true`. Si alguno falla, se
   reintenta solo ese.
6. **Responder** en el grupo citando el mensaje original.

### 4.3b Lo que enseñaron los reportes reales (`test/fixtures/reportes_reales.md`)
- **El grupo siempre viene en el texto** («Grupo 221», «CJ65», «Cj227», «HCJ 232»,
  «CJ. Chichén Itza»). Los alias se normalizan (mayúsculas, espacios, puntos y
  acentos) antes de compararlos.
- **Hay más roles que categorías:** supervisor/a, líder, sublíder, apoyo, pastor/a,
  anfitrión/a, jóvenes, invitados. El mapeo es **rol → categoría**, con varios roles
  por categoría y variantes de género.
- **Errores de dedo** («liderer», «invitandos», «jovenes»): Claude los resuelve y el
  mapeo de sinónimos ayuda.
- **El total es una verificación gratis:** todos traen «Total N». Si la suma no cuadra
  → `needs_review`. El total **no** se manda como registro.
- **Se ignora lo que no es persona** (🐕) y los nombres entre paréntesis.
- **No traen fecha:** se usa la fecha local del mensaje (se mandan la misma noche).
- **A veces va con foto:** se procesa el texto del pie de foto (caption).

### 4.4 Privacidad y seguridad
- A Claude solo va el **texto del reporte** y los nombres de células y categorías. Si el
  líder escribe nombres de personas, el prompt pide devolver solo números.
- Las llaves se guardan cifradas y nunca se muestran completas en la interfaz.
- El webhook se verifica con HMAC; sin firma válida → `401`.
- **WhatsApp:** WAHA usa WhatsApp Web (no oficial). Usa un **número dedicado** para el
  bot, nunca uno personal.

## 5. Tests (antes del código)
| # | Qué prueba |
|---|---|
| T1 | Cliente de Church Metrics: headers, `.json`, paginación por `Link`, `POST records` con el payload correcto, 4xx/5xx/415 |
| T2 | Sincronización: crea y actualiza campuses, categorías y service times sin duplicar |
| T3 | Webhook: HMAC válido/inválido, ignora otros chats, mensajes del bot y no-texto; idempotente por `message_id` |
| T4 | Extracción: con respuestas fijas de Claude (`Req.Test`) para **reportes reales anonimizados** (formatos distintos) produce el JSON esperado |
| T5 | Resolución: célula por teléfono > alias; fecha por defecto, futura o vieja; categorías faltantes; valores inválidos |
| T6 | Publicación: un registro por categoría, `replaces: true`, `service_date_time` en la zona del campus; reintenta solo el que falló |
| T7 | Respuesta en el grupo: resumen correcto, y mensaje de ayuda en `needs_review` |
| T8 | Configuración (LiveView): guardar llaves (enmascaradas), mapear campus y categorías, conexión con QR |
| T9 | Bandeja: corregir un reporte `needs_review` y publicarlo |
| T10 | Comandos y cron: `/resumen` suma por categoría y grupo; `/faltan` lista campuses activos sin reporte en la semana; el recordatorio no se manda si ya reportaron todos |

## 6. Calendario
| Día | Trabajo |
|---|---|
| Lun 23 | Plan ✔, crear el repo y el esqueleto (Phoenix + Ash + Oban), conseguir los datos de abajo |
| Mar 24 | Tests T1–T7; cliente de Church Metrics + sincronización + mapeo |
| Mié 25 | Webhook, extracción con Claude, publicación y respuesta (T1–T7 en verde) |
| Jue 26 | Configuración y bandeja (T8–T9), comandos `/resumen` y `/faltan` + recordatorio (T10), deploy, WAHA con número dedicado, prueba real |
| Vie 27 | Video (≤ 5 min), descripción y envío **temprano** |

**Si nos atrasamos, se recorta en este orden:** resumen semanal automático → QR desde la app (configurar WAHA a
mano) → bandeja editable (solo lectura) → sincronización desde la UI (mix task).

## 7. Lo que necesito de ti
1. **5–10 reportes reales** del grupo, con los nombres cambiados. Son la base de T4.
2. La lista de **categorías** y **campuses** de tu Church Metrics, o la salida de
   `GET /categories.json` y `GET /campuses.json` (sin la llave).
3. Tus plantillas Liquid (semanal, mensual, «Desglose x Semana») para la página de plantilla.
4. Dónde vas a hacer el deploy (¿el mismo servidor de sg-admin con Docker?) y dónde
   corre WAHA.

## 7b. Demo pública (link para jueces y testers)
- **Cuenta demo** (usuario y contraseña en la descripción del proyecto) conectada a
  una organización de prueba en Church Metrics.
- **Simulador:** pegar un reporte «como si fuera WhatsApp» → se ve la extracción de
  Claude y los registros que se enviarían o se enviaron. Funciona aunque WAHA falle.
- **Grupo demo de WhatsApp** con link de invitación, atendido por el número bot.
- **Pantalla de conexión WhatsApp** (la real, contra la API de WAHA): estado de la
  sesión, número enmascarado y el flujo de QR. En la cuenta demo, «Conectar otro
  número» está deshabilitado con la nota «En tu iglesia, aquí escaneas el QR de tu
  número dedicado»; el video muestra el flujo completo con el número bot.
- WAHA tiene sesiones ilimitadas gratis desde 2026.6.1: el diseño ya es una sesión
  por organización.
- El webhook descarta al instante, **sin guardarlo**, todo lo que no venga del grupo
  configurado.

## 8. Para el demo
Un líder manda su reporte en texto libre al grupo → en segundos el bot responde
«✅ capturado» → en Church Metrics aparece en el reporte semanal. Después un reporte
ambiguo: el bot pide aclaración, el líder corrige y se sobrescribe.
