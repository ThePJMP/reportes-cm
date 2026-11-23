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
* Primer administrador (el registro público está cerrado): `ADMIN_PASSWORD=... mix reportes.admin correo@ejemplo.com`.
* Llave y modelo de Anthropic: los sube el admin en `/admin/settings` (BD, cifrados). Opcional: `ANTHROPIC_API_KEY` / `ANTHROPIC_MODEL` por entorno y tienen prioridad. Modelos soportados: `claude-sonnet-5`, `claude-opus-5` (los 5.5 rechazan `tool_choice` forzado).
* Pruebas con la API real: `mix test --only live` (requiere `ANTHROPIC_API_KEY`).
