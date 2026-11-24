# Asistente conversacional con ash_ai — análisis

Estado: análisis, nada implementado. Lo marcado (*no verificado*) viene de mi conocimiento
de ash_ai, no de leer su código ni probarlo aquí.

## Hallazgos del código que condicionan todo

1. **Casi no hay políticas.** Solo `Settings`, `User` y `Token` tienen `Ash.Policy.Authorizer`.
   `Campus`, `Leader`, `Report`, `CmRecord`, `Category`, etc. no tienen, y el código las lee
   con `authorize?: false` (p. ej. `AdminSummary`). ash_ai ejecuta las herramientas con un
   actor y respeta políticas; sin políticas, "exponer una acción" = darle al LLM lectura
   total. Hay que escribir políticas antes de exponer nada.
2. **Las métricas no son acciones Ash.** `Metrics` son funciones puras sobre `CmRecord`. Para
   que sean herramientas hay que envolverlas en acciones genéricas (`action :x, :map`).
   El modelo no debe calcular salud/tendencia: debe llamar a `Metrics`, que ya tiene los
   umbrales del reporte de Church Metrics.
3. **Hay datos personales sensibles.** `Report` trae texto libre de líderes y `chat_ids`
   de WhatsApp; `Leader` trae nombres y chats. Lo que se exponga viaja a Anthropic.
4. **Ya existe un patrón de privacidad**: el `Extractor` envía solo el texto y los nombres
   del mapeo. El asistente debe conservar esa regla (solo agregados por defecto).

## Los dos agentes

| | Pastoral | Datos |
|---|---|---|
| Pregunta típica | "¿Cómo va el campus Norte? ¿A quién debería llamar?" | "Asistencia de las últimas 12 semanas por campus", "¿cuál cae más?" |
| Salida | Lenguaje cálido, prioridades de cuidado, sin cifras crudas innecesarias | Números exactos, tablas, ventanas y supuestos explícitos |
| Herramientas | Salud por campus, campus con caída sostenida, semanas sin reporte, líderes sin reportar | Serie semanal por campus/categoría, red en una semana, comparación de periodos |
| Datos personales | Nombre del líder sí (rol de cuidado), nunca el texto crudo de reportes | Nunca; solo agregados |
| Modelo sugerido | Sonnet (conversación) | Sonnet o menor; el trabajo duro lo hace `Metrics` |

Diseño recomendado: **un solo punto de entrada (router) y dos conjuntos de herramientas**,
no dos chats separados. El router decide si la pregunta es de cuidado o de cifras, y el
agente pastoral puede pedir al de datos (como herramienta) las cifras que necesite. Así el
agente de datos es la única fuente de números y el pastoral no los inventa.

## Cómo encaja ash_ai (*no verificado*)

- Herramientas: bloque `tools` en el dominio apuntando a acciones concretas; ash_ai las
  expone al LLM con el esquema de la acción y pasa el actor.
- Chat: se monta sobre LangChain; hay que persistir conversaciones (recurso `Conversation`
  y `Message`) y mostrarlo en un LiveView.
- Conflicto con el código actual: `AI.Anthropic` es un cliente propio con llave en BD,
  modelos validados, caché de prompt y sin reintentos (los hace Oban). El asistente
  interactivo necesita streaming y bucle de herramientas; la opción de menor riesgo es
  **dejar el extractor como está** y usar ash_ai/LangChain solo para el asistente
  (dos caminos de IA en el proyecto, a propósito).
- Hay que verificar que LangChain permita usar la llave guardada en `Setup.Settings`
  (hoy es write-only y viene de la BD).

## Seguridad (lo más importante)

- Solo lectura. Ninguna herramienta que cree, autorice, revoque o edite (`authorize_leader`,
  `revoke_leader`, etc. quedan fuera).
- Actor = usuario admin autenticado; políticas explícitas por recurso; no `authorize?: false`.
- Límite de filas y de ventana por herramienta (como ya hace "Consultas acotadas").
- Registrar cada llamada de herramienta (quién preguntó, qué herramienta, argumentos).
- Control de costo: tope de iteraciones del bucle de herramientas y de tokens por mensaje.
- Prompt injection: el texto de reportes es contenido de terceros; no se le entrega al
  asistente (o se entrega marcado como dato, nunca como instrucción).

## Plan por fases

1. **Políticas** en los recursos de lectura (`Campus`, `CmRecord`, `Category`, `Leader`).
   Sin esto, no seguir. Pruebas de que un no-admin no lee nada.
2. **Acciones genéricas de lectura** que envuelven `Metrics` (salud por campus, serie
   semanal, red en una semana, campus en caída sostenida). Pruebas con datos del `Demo`.
3. **Agente de datos** solo con esas herramientas, en `iex` (`AshAi.iex_chat`, *no
   verificado*) para validar respuestas contra `Metrics` directamente.
4. **Agente pastoral** como capa encima, con la regla de no ver texto de reportes.
5. **LiveView** admin con conversaciones persistidas, streaming y tope de costo.

## Decisiones que necesito de ti

- ¿Quién usa el asistente: solo admin, o también pastores/líderes de campus? (Cambia todo
  el modelo de políticas: un pastor de campus solo debe ver su campus.)
- ¿Puede el agente pastoral ver el texto de los reportes o solo métricas?
- ¿Aceptas dos caminos de IA (extractor propio + asistente con ash_ai)?
- ¿Presupuesto mensual de tokens para el asistente?

## Veredicto

Ahora sí tiene sentido adoptar ash_ai, pero el trabajo real no es ash_ai: es la fase 1
(políticas) y la fase 2 (acciones sobre `Metrics`). ash_ai es la parte pequeña.
