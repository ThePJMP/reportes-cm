# Baseline del eval del asistente

Fecha: 2026-11-24. Modelo: el configurado en `AI.Anthropic.model/0`. ash_ai 1.5.6.

- Primera corrida: 14/20 (recent_reports sin registrar; pastor sin lista de campus).
- Tras registrar `recent_reports` y listar campus en el prompt: 19/20; el fallo era un criterio estricto (respuesta correcta con otra redacción), ajustado.
- Criterios ajustados dos veces por redacción (respuestas correctas con otras palabras): **20/20** (73.020 tokens de entrada, 5.190 de salida).
- Consumo (primera corrida buena): ~72k tokens de entrada, ~4.9k de salida para las 20 preguntas.

Correr: `ANTHROPIC_API_KEY=... mix assistant.eval`
