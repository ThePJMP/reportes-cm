# Plan: WhatsApp opcional (estado)

Hecho: regla `Organization.whatsapp?/1`, asistente sin `recent_reports`, menú/rutas, dashboard con red CM,
roles unificados, responsables de campus, README.

Pendiente, en este orden:
1. Wizard: Cuenta → Claude → Church Metrics → WhatsApp (opcional) → Webhook (opcional) → Listo. (hecho)
2. Vista "Categorías y alias" (`/admin/config`, ya visible sin WhatsApp; renombrada). (hecho)
3. Sugerencias del asistente: categoría/alias que no reconoce → `SynonymSuggestion` (`category_key` nulo; el admin elige la categoría y aprueba, en la misma vista). Solo el término, no la pregunta. (hecho)
4. Resumen semanal sin WhatsApp (hecho): sin `report_chat_id` se envía por correo a los admins activos
   (mismo texto, sin marcas de WhatsApp). Usuarios con campuses: fuera de alcance por decisión.
5. (hecho) Migraciones `20261125030000` (coordinator → viewer) y `20261125035342` (`category_key` nulo) en la BD de
   desarrollo (`mix ecto.migrate`; ambas solo verificadas en la BD de pruebas); `Queries.context/2` sin Organización.
6. (hecho) Importación de historial: hoy se encola al guardar Church Metrics (últimas 26 semanas). Si falla, solo se ve
   en el paso final del onboarding; mostrarlo también en el panel admin con `SyncHistory.status/0`.
7. Alias de campus sugeridos por el asistente (hecho; el admin aprueba en `/admin/config`).
8. Paso "Categorías" del wizard (hecho): el admin elige qué categorías forman el total de una reunión; sin
   preselección por nombre (cada cuenta de CM es distinta). "Campuses con números" ya no cuenta semanas solo de dinero. Pendiente aparte: el núcleo
   usa el concepto "asistencia"; una cuenta sin cifra de asistencia necesitaría una métrica principal configurable.
9. Overview (hecho, ver `docs/analisis-overview.md`): cifra con comparación homogénea, para celebrar, para
   acompañar, sin reporte, aviso de categorías sin clasificar y entrada al asistente. Gráfica de 12 semanas
   (mismo conjunto de campuses, cobertura visible) y preguntas sugeridas clicables en el asistente: hechas.
