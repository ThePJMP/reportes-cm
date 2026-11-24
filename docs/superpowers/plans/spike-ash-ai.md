# Spike ash_ai (Task 1) — resultado 2026-11-24

**Decisión: adoptar `ash_ai` (0.8.2).** Probado en rama desechable contra Anthropic real.

- Compila con Ash 3.37.7 y ash_postgres 2.16.0, sin conflictos de deps.
- **Corrección al análisis previo:** `ash_ai` 0.8 usa `req_llm` (1.31), no LangChain.
- `AshAi.ToolLoop.run/2` y `stream/2`: opciones `actor`, `tools` (nombres), `otp_app`, `model`, `req_llm_opts`, `max_iterations`.
- Modelo: `"anthropic:claude-sonnet-5"` y `"anthropic:claude-opus-5"` resuelven (`ReqLLM.model!/1`).
- Llave: `req_llm_opts: [api_key: key]` con la llave de `Setup.Settings` — funciona por parámetro.
- Actor: llega a la acción genérica (`ctx.actor`).
- Uso: `Result.usage` trae `input_tokens`/`output_tokens` sumados por iteración.
- Herramienta llamada con args `%{"input" => %{...}}`; 2 iteraciones para una llamada + respuesta.
- No verificado: caché de prompt de Anthropic vía req_llm (irrelevante para el chat; el extractor no migra).
