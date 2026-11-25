# Plan: WhatsApp opcional (estado)

Hecho: regla `Organization.whatsapp?/1`, asistente sin `recent_reports`, menú/rutas, dashboard con red CM,
roles unificados, responsables de campus, README.

Pendiente, en este orden:
1. Wizard: Cuenta → Claude → Church Metrics → WhatsApp (opcional) → Webhook (opcional) → Listo. (hecho)
2. Vista "Categorías y alias" fuera de `/admin/config`, visible sin WhatsApp.
3. Sugerencias del asistente: categoría/alias que no reconoce → `SynonymSuggestion` (`category_key` nulo; el admin elige la categoría y aprueba). Guardar solo el término, no la pregunta.
4. Resumen semanal sin WhatsApp (correo a admins).
5. Migración `20261125030000` en la BD de desarrollo; `Queries.context/2` sin Organización.
