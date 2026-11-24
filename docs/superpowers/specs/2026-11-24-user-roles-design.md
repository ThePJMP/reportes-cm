# Gestión de usuarios, roles y alcance por campus

## Por qué
Hoy los usuarios se crean con `mix reportes.admin` y solo existe `admin` (booleano) + `campus_ids`.
Se quiere dar acceso a pastores y a coordinadores que están al frente de varios campus, para que vean
métricas y el sistema les ayude a gestionarlos, sin darles la configuración de la instalación.

## Metas
- Pantalla `/admin/users` para crear, editar rol y campus, y desactivar usuarios.
- Tres roles nombrados por capacidad (no por título eclesial): `admin`, `coordinator`, `viewer`
  (etiquetas gettext: Administrador / Coordinador / Consulta).
- El alcance por campus se aplica en el servidor (políticas de Ash), no pantalla por pantalla.
- Dashboard de métricas filtrado a los campus del usuario no-admin.

## No metas
- Permisos sueltos por usuario (opción B descartada: demasiado flexible para hoy).
- Registro público o auto-alta.
- Cambiar el flujo de login.

## Roles
| | admin | coordinator | viewer |
|---|---|---|---|
| Campus | todos | asignados (varios) | asignados |
| Métricas / dashboard | globales | sus campus + comparativa | su campus |
| Asistente | todo | sus campus | sus campus |
| Líderes y reportes | todos | ver y gestionar los de sus campus | solo ver |
| Mapeos / sinónimos | sí | solo sus campus | no |
| Configuración, organización, onboarding | sí | no | no |
| Usuarios | sí | no | no |

## Enfoque elegido
Rol fijo (`role` enum) + `campus_ids`, con políticas de Ash que filtran por campus (A + C).
Descartado: permisos por casilla (B).

## Restricciones
- Reemplazar `admin` por `role` exige migración reversible, con backfill `admin=true -> :admin`,
  `false -> :viewer`; probar en copia desechable antes de aplicar.
- Hoy casi todo corre con `authorize?: false`; al pasar a políticas hay que revisar cada llamada.
- Escribir tests de caracterización de `Assistant.Scope` y del acceso actual antes de refactorizar.
- Siempre debe quedar al menos un admin activo (no se puede degradar/desactivar al último).
- Idioma: etiquetas por gettext.

## Entrega por fases (cada una usable sola)
1. `role` + migración + `/admin/users` (reemplaza el mix task).
2. Políticas de Ash por campus (Campus, Leader, reportes) y retirada de `authorize?: false` donde aplique.
3. Dashboard de métricas para coordinator/viewer.
4. Gestión de líderes y mapeos para coordinator, en sus campus.

## Para quien construya
Decide el detalle de la desactivación (campo `active` vs. borrar tokens), el diseño de la pantalla
y qué métricas entran en la comparativa entre campus.
