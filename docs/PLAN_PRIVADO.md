# Plan: reportes por privado, fotos y ahorro de tokens

Decisiones: solo chats privados (el grupo deja de leerse); líderes autorizados (sin opción
"cualquier número"); fotos solo al grupo de WhatsApp, no a Church Metrics; storage detrás
de un módulo `Storage` (volumen local primero, RustFS/S3 después cambiando el adaptador).
Cada paso: tests primero, suite en verde, commit propio.

1. **Caracterización** del flujo actual (webhook, `receive_message`, respuesta citada).
2. **Líderes autorizados**: recurso `Leader` (teléfono, nombre, campus opcional) + panel admin.
   El webhook acepta solo privados (`@c.us`/`@lid`) de autorizados; a los demás, aviso.
   `report_chat_id` pasa a ser el *grupo destino*.
3. **Parser determinista** (sin IA) usando roles y alias; Claude solo como respaldo.
   Medir cobertura sobre `test/fixtures/reportes_reales.md`.
4. **Publicación en el grupo**: resumen con líder y campus; confirmación privada al líder.
5. **Fotos**: detectar imágenes, `Storage.put/get`, asociarlas al reporte por ventana de
   tiempo y reenviarlas al grupo.
6. **Bucle de aprendizaje**: lo que Claude resuelve y el parser no, se propone como
   alias/sinónimo y el admin lo aprueba en la bandeja.
7. **Conversación corta**: si algo no cuadra, el bot pregunta y la siguiente respuesta
   se liga a ese reporte. Respaldo: formulario guiado sin IA.
8. **Tope mensual de tokens** por organización (al llegar, solo parser y formulario).

Pendiente de medir: prompt caching (~2000 tokens de prefijo) y `tool_choice` `any`/`auto`
con un modelo más barato (`mix test --only live`).

Siguiente feature (después): mapa de campus y página pública para encontrar el grupo
más cercano. Ya existen dirección, CP y coordenadas manuales por campus.
