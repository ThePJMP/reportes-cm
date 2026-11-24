# ReportesCm

To start your Phoenix server:

* Run `mix setup` to install and setup dependencies
* Start Phoenix endpoint with `mix phx.server` or inside IEx with `iex -S mix phx.server`

Now you can visit [`localhost:4000`](http://localhost:4000) from your browser.

Ready to run in production? Please [check our deployment guides](https://phoenix.hexdocs.pm/deployment.html).

## Learn more

* Official website: https://www.phoenixframework.org/
* Guides: https://phoenix.hexdocs.pm/overview.html
* Docs: https://phoenix.hexdocs.pm
* Forum: https://elixirforum.com/c/phoenix-forum
* Source: https://github.com/phoenixframework/phoenix

## Configuración

* `VAULT_KEY` (base64, 32 bytes): cifra las llaves en BD. Obligatoria en prod; si se pierde, las llaves guardadas no se pueden recuperar.
* Primer administrador (el registro público está cerrado): abre `/admin/onboarding`; mientras no exista ninguno, el paso 0 del asistente lo crea. Alternativa: `ADMIN_PASSWORD=... mix reportes.admin correo@ejemplo.com`.
* Llave y modelo de Anthropic: los sube el admin en `/admin/settings` (BD, cifrados). Opcional: `ANTHROPIC_API_KEY` / `ANTHROPIC_MODEL` por entorno y tienen prioridad. Modelos soportados: `claude-sonnet-5`, `claude-opus-5` (los 5.5 rechazan `tool_choice` forzado).
* Pruebas con la API real: `mix test --only live` (requiere `ANTHROPIC_API_KEY`).

## Cómo reportan los líderes

Los líderes **le escriben al bot por privado** (texto y, si quieren, fotos). El bot interpreta el reporte, lo publica en Church Metrics y manda el reporte ya formateado, con sus fotos, al **grupo de WhatsApp** que el admin elige en el asistente (`report_chat_id`). El grupo es solo de salida: ahí se lee, no se reporta. También recibe el resumen semanal.

La primera vez que alguien escribe, el bot guarda su mensaje (sin gastar IA; máximo 3 por persona, 7 días), adivina el grupo por nombre o alias y, si no lo encuentra, se lo pregunta. En `/admin/leaders` el admin ve «Pidió: GP 042» y al **Autorizar** se le asignan esos campus y sus mensajes retenidos se procesan. Un líder puede tener varios campus; si reporta a uno que no es suyo, el reporte va a revisión.

## Puesta en marcha (admin)

1. `/admin/onboarding`: asistente de 6 pasos (cuenta, Claude, WhatsApp/WAHA, Church Metrics, webhook, listo). Cada paso se guarda al avanzar; las llaves son write-only. `/admin/organization` y `/admin/settings` son los ajustes avanzados.
2. Webhook: el asistente lo registra en WAHA por API (evento `message`, HMAC sha512) y no hace nada si ya está igual. **Cambiar la configuración de la sesión reinicia la sesión de WAHA y requiere una llave con permiso de administración**; con una llave limitada WAHA responde 403 (entonces se configura a mano en el dashboard de WAHA). WAHA necesita una URL pública: en desarrollo un túnel (`cloudflared tunnel --url http://localhost:4000`), cuya URL cambia al reiniciarlo.
3. `/admin/config`: roles → categorías de Church Metrics y alias de campus. Sin roles, todo reporte queda en revisión. `/admin/leaders`: autoriza a quien le escribe al bot por privado y asígnale un campus por defecto. `/admin/review`: los nombres de campus y los roles desconocidos de reportes en revisión aparecen en «Por resolver»: al asignarlos se aprenden y el reporte se reprocesa (solo los `needs_review` sin nada publicado, para no duplicar registros).
