# Diseño: acceso, alcance y responsables de campus

Contexto: con WhatsApp opcional, "quién es responsable de un campus" y "qué ve cada usuario"
dejan de poder apoyarse en `Leader`. Este documento fija el modelo antes de tocar código.

## 1. Diagnóstico (estado actual)

Tres conceptos distintos están mezclados bajo la palabra "líder / pastor / coordinador":

| Concepto | Dónde vive hoy | Pregunta que responde |
|---|---|---|
| Capacidad (qué puede hacer) | `User.role` ∈ admin, coordinator, viewer | ¿Puede administrar? ¿Usar el asistente? |
| Alcance (qué campuses ve) | `User.campus_ids` (array uuid) | ¿De qué campuses puede ver datos? |
| Identidad de canal | `Leader` + `LeaderIdentifier` + `LeaderCampus` (WhatsApp) | ¿Este chat puede reportar, y para qué campus? |

Hallazgos:
1. `coordinator` y `viewer` no se distinguen en el código. `Assistant.Scope.campus_cm_ids/1`
   solo separa `admin` de "todos los demás". Es un rol sin función (solo etiqueta y badge).
2. El alcance de un no-admin se lee en tres sitios por separado:
   `assistant/scope.ex` (cm_ids), `setup/campus.ex:59` (política Ash `id in ^actor(:campus_ids)`)
   y `assistant/prompt.ex:48` (nombres para el prompt). Agregar "grupos de campuses" hoy exigiría
   tocar los tres y es fácil que uno quede fuera (fuga de datos entre campuses).
3. "Responsable de un campus" tiene dos fuentes sin relación: `LeaderCampus` (WhatsApp) y
   `User.campus_ids` (web). `campuses_live` solo lee la primera (líneas ~171-194, 541-548 y el
   filtro `no_leader`); sin WhatsApp muestra "Sin líderes" para todos los campuses.
4. Rol y alcance están acoplados en `admin` (= alcance `:all`). Está bien mientras admin sea el
   único con alcance total.

## 2. Principios del rediseño

- **Capacidad ≠ alcance.** El rol dice qué acciones; el alcance dice sobre qué campuses. Nunca
  codificar alcance en el rol (no "rol por grupo").
- **Un solo punto de verdad para el alcance.** Una función/cálculo que devuelve los campuses
  visibles de un usuario; scope del asistente, política de `Campus` y prompt la usan todos.
- **El canal no es la persona.** `Leader` es una identidad de WhatsApp. Si existe WhatsApp, vive
  en su módulo; no se usa para responder preguntas del núcleo.
- **No construir grupos todavía**, pero que agregarlos sea aditivo (una tabla nueva y un cambio en
  el punto único de alcance), no una reescritura.

## 3. Modelo propuesto

### 3.1 Roles (capacidad)
- `admin`: todo, alcance total.
- `coordinator`: usa el asistente y ve los datos de su alcance (puede ser varios campuses; en el
  futuro, un grupo). Es el rol "líder/pastor" con más de un campus.
- `viewer`: DECISIÓN PENDIENTE (ver §6). Hoy es idéntico a coordinator.

Regla: dos roles solo existen si difieren en capacidad. Si `coordinator` y `viewer` no van a
diferir, se unifica en uno (migración de datos: update de enum, sin cambio de columnas).

### 3.2 Alcance (un solo punto)
`ReportesCm.Accounts.Scope.campus_ids(user)` → `:all | [campus_id]`. Todos los consumidores lo
usan. Hoy devuelve `:all` para admin y `user.campus_ids` para el resto.
- La política de `Campus` (expresión Ash) no puede llamar funciones: mientras `campus_ids` sea una
  columna, sigue usando `actor(:campus_ids)`. Cuando lleguen los grupos, `campus_ids` efectivo se
  vuelve un cálculo de `User` (unión de directos + grupos) y la política pasa a
  `actor(:visible_campus_ids)`. Es un cambio en un lugar.

### 3.3 Grupos de campuses (futuro, no ahora)
`CampusGroup(name)` + tabla de unión `campus_group_campuses`, y `User` con `group_ids`.
Alcance efectivo = campuses directos ∪ campuses de sus grupos. Un grupo tiene dueño en la
organización, no en un usuario. Se añade sin tocar roles.

### 3.4 Responsables de campus
Dos fuentes legítimas, mostradas juntas y etiquetadas:
- **Usuarios con acceso** (siempre): usuarios activos no admin cuyo alcance incluye el campus.
- **Líderes de WhatsApp** (solo `whatsapp?`): `Leader` autorizado con ese campus.
"Sin responsable" (filtro `no_leader` de `campuses_live`) = ninguna de las dos fuentes lo cubre.
No se unifican `Leader` y `User`: el reportero por chat no necesita cuenta web, y forzarla
rompe el flujo de primer contacto. Una vinculación opcional `Leader.user_id` queda para después.

## 4. Impacto en código (cuando se implemente)

| Cambio | Archivos |
|---|---|
| Punto único de alcance | nuevo `accounts/scope.ex`; `assistant/scope.ex` y `assistant/prompt.ex` lo usan; `Scope` actual del asistente se queda con la parte cm_ids |
| Responsables de campus | `campuses_live.ex` (carga y render de "Líderes", filtro `no_leader`) |
| Rol sin función | `user.ex` (constraint del enum), `users_live.ex` (@roles), `accounts.ex:46`, gettext |
| Pruebas | caracterización del alcance (admin/viewer/coordinator, inactivo, sin campuses) antes de cambiar |

Sin migraciones de esquema salvo, si se decide unificar roles, un `UPDATE users SET role=...`
(dry-run en copia, reversible).

## 5. Riesgos
- Fuga entre campuses si un consumidor del alcance se queda fuera del punto único (por eso las
  pruebas de caracterización van primero, incluida la política de `Campus`).
- Cambiar el significado de `no_leader` cambia lo que ve el admin en el filtro de campuses.

## 6. Decisiones abiertas (usuario)
1. ¿Qué distingue `coordinator` de `viewer`? Original: coordinator = asistente + grupo de campuses.
   ¿Y viewer? Si no hay diferencia de capacidad, unificar.
2. ¿Grupos ahora o después? Propuesta: después, con el punto único de alcance ya listo.
