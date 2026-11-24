# Roles y gestión de usuarios — Plan de implementación

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Reemplazar `admin` (booleano) por `role` (`admin | coordinator | viewer`), dar al admin una pantalla `/admin/users` y aplicar el alcance por campus con políticas de Ash.

**Architecture:** `User` gana `role` y `active`; el booleano `admin` se elimina al final, tras migrar todo el código. Las acciones de gestión viven en `ReportesCm.Accounts` (domain) y se autorizan con una política "actor.role == :admin". Campus y Leader reciben políticas que filtran por `campus_ids` del actor.

**Tech Stack:** Elixir 1.18, Phoenix LiveView 1.2, Ash + AshPostgres + AshAuthentication, gettext.

**Spec:** `docs/superpowers/specs/2026-11-24-user-roles-design.md`

**Alcance de este plan:** fases 1 y 2 del spec (rol + pantalla de usuarios + políticas por campus). Las fases 3 (dashboard de métricas para no-admin) y 4 (gestión de líderes por coordinador) llevan su propio plan, porque dependen de decidir qué métricas se muestran.

## Global Constraints

- Claves de rol: `:admin`, `:coordinator`, `:viewer`. Etiquetas por gettext: "Administrador", "Coordinador", "Consulta".
- Nunca `String.to_atom/1` sobre parámetros: el rol llega como string y se valida con `one_of`.
- Siempre debe quedar al menos un admin activo.
- Migraciones reversibles; probar `up` y `down` en copia desechable de la BD antes de aplicar; verificar que no se pierden columnas.
- Un paso a la vez: tras cada tarea correr `mix test`; si falla algo, revertir esa tarea e informar el motivo.
- Al terminar todo: `mix precommit`.
- Plantillas con `<Layouts.app ...>`, `<.input>`, `to_form`, ids únicos en elementos clave.

## Review Focus

- Degradar o desactivar al último admin activo → error, no se aplica.
- Usuario desactivado con sesión abierta → la siguiente petición lo saca (no basta con bloquear el login).
- `coordinator`/`viewer` con `campus_ids: []` → ve nada, nunca todo.
- Rol inválido en el formulario (`"root"`) → error de validación, sin crash.
- Email duplicado al crear → error en el formulario, sin crash.
- Un coordinador que abre `/admin/users`, `/admin/settings` o `/admin/organization` → redirigido.

## File Structure

- Modify `lib/reportes_cm/accounts/user.ex` — atributos `role`, `active`; acciones y políticas de gestión.
- Modify `lib/reportes_cm/accounts.ex` — API de usuarios; `admin?/1`; guardia del último admin.
- Modify `lib/reportes_cm/assistant/scope.ex`, `assistant/prompt.ex`, `reportes_cm_web/live_user_auth.ex`, `components/layouts.ex`, `controllers/auth_controller.ex`, `live/assistant_live.ex` — usar `role`.
- Create `lib/reportes_cm_web/live/admin/users_live.ex` — pantalla de usuarios.
- Modify `lib/reportes_cm_web/router.ex` — ruta `/admin/users`.
- Modify `lib/reportes_cm/setup/campus.ex`, `setup/leader.ex` — políticas por campus.
- Create `priv/repo/migrations/*_add_user_role.exs`, `*_drop_user_admin.exs`.
- Tests en `test/reportes_cm/accounts/` y `test/reportes_cm_web/live/admin/users_live_test.exs`.

---

### Task 1: Tests de caracterización

**Files:**
- Create: `test/reportes_cm/accounts/characterization_test.exs`

**Interfaces:**
- Produces: red de seguridad que las tareas 2–4 deben mantener en verde.

- [ ] **Step 1: Escribir los tests** (usar `AssistantFixtures.seed!/0`; ya expone `admin` y `pastor`):
  - `"admin: true has Scope.campus_cm_ids == :all"`
  - `"a pastor with campus_ids [] sees []"` y `"with campus_ids sees only those cm_ids"`
  - `"ensure_pastor returns {:error, :is_admin} for an admin"`
  - `"ensure_admin! on an existing pastor promotes and resets the password"`
  - `"User columns"`: `Ash.Resource.Info.attributes(User)` contiene exactamente `[:id, :email, :hashed_password, :confirmed_at, :admin, :campus_ids]` (se actualizará en las tareas 2 y 4).
  - LiveView (`ReportesCmWeb.ConnCase`): pastor autenticado en `/admin` redirige a `/`; admin entra a `/admin`.
- [ ] **Step 2:** `mix test test/reportes_cm/accounts/characterization_test.exs` → todo PASS (describen comportamiento actual).
- [ ] **Step 3: Commit** `test: characterize current user access`.

### Task 2: `role` y `active` (aditivo, sin romper `admin`)

**Files:**
- Modify: `lib/reportes_cm/accounts/user.ex`
- Create: migración generada con `mix ash.codegen add_user_role` (revisarla a mano)
- Test: `test/reportes_cm/accounts/role_test.exs`

**Interfaces:**
- Produces: `User.role :: :admin | :coordinator | :viewer` (default `:viewer`, `allow_nil? false`, constraint `one_of`); `User.active :: boolean` (default `true`).

- [ ] **Step 1: Test que falla** — `"backfill: admin true -> :admin, false -> :viewer"` (insertar con SQL/`Ash.Seed`, ejecutar la lógica de backfill); `"role rejects unknown values"`; `"new users are active"`.
- [ ] **Step 2:** correr, ver FAIL.
- [ ] **Step 3:** añadir los atributos (`public? false`, como `admin`). La migración hace `add :role, :text, null: false, default: "viewer"`, `add :active, :boolean, null: false, default: true` y un `execute` que hace `UPDATE users SET role = 'admin' WHERE admin`. El `down` quita las dos columnas y **no** toca `admin`.
- [ ] **Step 4: Dry-run** en copia desechable: `createdb reportes_cm_dryrun`, `pg_dump` de dev hacia esa copia, aplicar `up`, comparar columnas de `users` antes/después (solo se añaden `role` y `active`), `down`, comprobar que vuelve igual. Borrar la copia.
- [ ] **Step 5:** `mix ecto.migrate`; `mix test` completo → PASS. Commit `feat: add role and active to users`.

### Task 3: Pasar el código de `admin` a `role`

**Files:** `accounts.ex`, `accounts/user.ex`, `assistant/scope.ex`, `assistant/prompt.ex`, `live_user_auth.ex`, `components/layouts.ex`, `auth_controller.ex`, `assistant_live.ex`, fixtures y tests que usan `.admin`.

**Interfaces:**
- Produces: `Accounts.admin?(user | nil) :: boolean` (`role == :admin`); `Accounts.ensure_user(email, password, role, campus_ids) :: {:ok, User.t()} | {:error, :is_admin}`; `ensure_admin!/2` y `ensure_pastor/3` se mantienen como envoltorios (`:viewer` para pastor).
- `Accounts.admin_exists?/0` pasa a filtrar `role == :admin and active == true`.

- [ ] **Step 1:** `grep -rn "admin: \|\.admin\|%{admin" lib test` y listar cada punto; confirmar con LSP references para `admin_exists?`.
- [ ] **Step 2:** reemplazar cada uso por `Accounts.admin?/1` o por patrón `%{role: :admin}`. `Scope.campus_cm_ids(%{role: :admin})` → `:all`. `ensure_admin!` y `ensure_pastor` escriben `role` **y** `admin` (la columna sigue hasta la tarea 4).
- [ ] **Step 3:** actualizar la lista de atributos del test de caracterización (añadir `:role`, `:active`).
- [ ] **Step 4:** `mix test` completo → PASS. Commit `refactor: read role instead of admin flag`.

### Task 4: Eliminar la columna `admin`

**Files:** `accounts/user.ex`, `accounts.ex`, nueva migración `drop_user_admin`.

- [ ] **Step 1:** quitar el atributo y las escrituras a `admin` en `accounts.ex`; actualizar el test de columnas (sin `:admin`).
- [ ] **Step 2:** migración: `up` hace `remove :admin`; `down` hace `add :admin, :boolean, null: false, default: false` y `UPDATE users SET admin = (role = 'admin')`. Dry-run en copia desechable: `up`, `down`, comprobar que los admin vuelven con `admin = true` y que `role` no cambia.
- [ ] **Step 3:** `mix ecto.migrate`, `mix test` → PASS. Commit `refactor: drop users.admin`.

### Task 5: API de gestión de usuarios con guardia del último admin

**Files:** `accounts/user.ex` (acciones `:admin_create`, `:admin_update`), `accounts.ex`; Test: `test/reportes_cm/accounts/manage_test.exs`

**Interfaces:**
- `Accounts.list_users(actor) :: [User.t()]`
- `Accounts.create_user(actor, %{"email", "password", "role", "campus_ids"}) :: {:ok, User.t()} | {:error, Ash.Error.t()}`
- `Accounts.update_user(actor, user, %{"role", "campus_ids", "active"}) :: {:ok, User.t()} | {:error, Ash.Error.t()}`
- Solo actor con `role: :admin` puede llamarlas (política `actor_attribute_equals(:role, :admin)`); cualquier otro → `Ash.Error.Forbidden`.

- [ ] **Step 1: Tests que fallan:** coordinator recibe Forbidden en las tres; rol `"root"` → error de validación; email duplicado → error; degradar al único admin → `{:error, _}`; desactivar al único admin → `{:error, _}`; con dos admins, desactivar uno funciona.
- [ ] **Step 2:** `mix test test/reportes_cm/accounts/manage_test.exs` → FAIL.
- [ ] **Step 3:** implementar. La contraseña se hashea con `AshAuthentication.Strategy.Password.HashPasswordChange` (mínimo 8). La guardia es una `validate` en `:admin_update` que cuenta otros admins activos.
- [ ] **Step 4:** PASS; `mix test` completo. Commit `feat: admin user management API`.

### Task 6: Desactivado = sin acceso

**Files:** `accounts/user.ex` (`sign_in_with_password`, `get_by_subject`)

- [ ] **Step 1: Tests:** usuario `active: false` no puede iniciar sesión; con un token válido ya emitido, `get_by_subject` no lo devuelve (la sesión abierta cae).
- [ ] **Step 2:** ver FAIL; añadir `prepare` con filtro `active == true` en ambas lecturas, antes de `SignInPreparation`/`FilterBySubject`.
- [ ] **Step 3:** PASS. Commit `feat: deactivated users lose access`.

### Task 7: Pantalla `/admin/users`

**Files:** Create `live/admin/users_live.ex`; Modify `router.ex`, `components/layouts.ex` (enlace de navegación solo admin); Test: `test/reportes_cm_web/live/admin/users_live_test.exs`

**Interfaces:**
- `ReportesCmWeb.Admin.UsersLive`, `on_mount {LiveUserAuth, :live_admin_required}`; consume `Accounts.list_users/1`, `create_user/2`, `update_user/3`, y `Campus` para el selector.
- Ids: `#users-table`, `#new-user-form`, `#user-<id>-role`, `#user-<id>-toggle-active`, `#user-<id>-campuses`.

- [ ] **Step 1: Tests (LiveViewTest):** admin ve `#users-table`; crea un usuario y aparece su fila; cambia rol y campus; desactiva; el intento de desactivar al último admin muestra error; coordinator en `/admin/users` es redirigido.
- [ ] **Step 2:** FAIL. **Step 3:** implementar con `to_form`, streams para la lista, etiquetas por gettext; los campus se eligen por casillas. Ejecutar `mix gettext.extract --merge` para las cadenas nuevas.
- [ ] **Step 4:** PASS; revisar la pantalla en el navegador. Commit `feat: /admin/users`.

### Task 8: Políticas por campus en Campus y Leader

**Files:** `setup/campus.ex`, `setup/leader.ex`; Test: `test/reportes_cm/setup/campus_policy_test.exs`

**Interfaces:**
- Con actor admin: ve todos. Con actor coordinator/viewer: Campus filtrado por `id in actor.campus_ids`; Leader filtrado por solapamiento de `campus_ids`. `campus_ids: []` → nada.
- Con `authorize?: false` el comportamiento actual no cambia.

- [ ] **Step 1: Tests:** admin lee todo; coordinator con dos campus lee exactamente esos; viewer con `[]` lee `[]`; escritura (`edit_leader`, `authorize`) permitida a admin y negada a viewer.
- [ ] **Step 2:** FAIL. **Step 3:** añadir `policies` con `bypass actor_attribute_equals(:role, :admin)` y la política por filtro; si el filtro por arreglo no se expresa con `expr`, resolverlo con un `Ash.Policy.FilterCheck` propio en `lib/reportes_cm/accounts/checks/`.
- [ ] **Step 4:** `mix test` completo (los llamadores existentes usan `authorize?: false` y deben seguir en verde). Revisar con grep los `authorize?: false` en lecturas de pantallas de usuario no-admin y listar cuáles quedan para la fase 3. Commit `feat: campus-scoped policies`.

### Task 9: Cierre

- [ ] `mix precommit` sin errores; actualizar la docstring de `mix reportes.admin` (sigue siendo la vía de arranque del primer admin). Commit final.

---

## Self-review

- Cobertura del spec, fase 1 y 2: roles (T2–4), pantalla (T7), desactivar (T5–6), último admin (T5), políticas (T8). Fases 3 y 4 quedan fuera por diseño.
- Nombres consistentes: `admin?/1`, `ensure_user/4`, `create_user/2`, `update_user/3`, `UsersLive`.
- Riesgo conocido: T8 depende de cómo exprese Ash la intersección de arreglos; la salida de emergencia es un `FilterCheck` propio.
