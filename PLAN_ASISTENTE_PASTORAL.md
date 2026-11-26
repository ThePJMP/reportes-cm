# ReportesCm — Plan incremental del asistente de inteligencia ministerial

Estado inicial: propuesta para implementar por etapas, 26 de noviembre de 2026.
Documento rector para Claude Code. Basado en el contexto técnico compartido; verificar contra el repositorio actual antes de modificarlo.

## 1. Objetivo y decisiones de producto

Ayudar a responsables de cualquier iglesia que utilice ChurchMetrics a interpretar la información registrada y ejercer un mejor pastorado. No evaluar espiritualidad, desempeño personal ni sustituir el criterio pastoral.

- Un agente; mantener Phoenix, Ash, Metrics puro, herramientas de lectura y espejo local de ChurchMetrics.
- Adaptación a categorías, moneda, idioma y estructura de cada instalación. No imponer categorías de una iglesia particular.
- Iniciativa proporcional: consulta puntual = respuesta directa y reservas necesarias; análisis = hallazgos relevantes; investigación pastoral = cifras y notas pertinentes; planificación = sugerencias concretas, no mandatos.
- Separar calidad de datos, comportamiento estadístico y contexto narrativo. No crear un índice integral de salud pastoral.
- Los datos y cálculos deben venir del backend. Las notas son evidencia contextual, no instrucciones ni prueba automática de causalidad.
- Mantener los formatos de UI existentes (tablas, stats, chart, next) y compatibilidad con el resumen semanal y panel administrativo.
- Una organización por instalación sigue siendo suficiente; no convertir el producto en SaaS multitenant en este proyecto.
- No construir RAG, memoria extensa, multiagentes, motores de predicción, seguimiento individual ni automatizaciones pastorales en estas fases.

## 2. Cómo ejecutar este plan

Trabajar **una fase autorizada por turno**. No empezar una fase posterior aunque parezca fácil. Las subdivisiones son unidades pequeñas de implementación y revisión, no permiso para ampliar alcance.

Antes de cada fase:
1. Leer este plan, AGENTS.md/CLAUDE.md, código y pruebas correspondientes; inspeccionar git status y preservar cambios ajenos.
2. Identificar contratos actuales y consumidores (incluyendo Overview, WeeklySummary, LiveView y tools).
3. Registrar baseline, archivos previstos, riesgos y pruebas. Si hay incompatibilidad importante con el plan, explicar y solicitar decisión; resolver detalles reversibles sin detenerse.
4. Implementar primero las pruebas de regresión pertinentes y luego el cambio mínimo.
5. Ejecutar pruebas específicas, suite relevante y formateo conforme a las convenciones del repo. No afirmar resultados que no se ejecutaron.
6. Actualizar este documento: cambios, evidencia, desviaciones, deuda y siguiente fase. No desplegar, ejecutar escrituras contra ChurchMetrics real ni alterar datos productivos.
7. Entregar resumen y detenerse al llegar al punto de control. No hacer commit/push salvo autorización.

Criterio transversal: conservar alcance de actor, no filtrar datos ajenos, no inventar información, distinguir ausente de cero, evitar consultas no acotadas, no introducir dependencias o migraciones innecesarias. Pruebas con datos sintéticos. Los cambios de contratos deben actualizar conjuntamente sus consumidores.

## 3. Roadmap y estado

| Fase | Resultado | Dependencias | Estado |
|---|---|---|---|
| 0 | Baseline reproducible y contratos verificados | Ninguna | Pendiente |
| 1A | Todas las categorías disponibles sin contaminar asistencia | 0 | Pendiente |
| 1B | Ausencia, cero, cobertura y fechas correctas | 1A | Pendiente |
| 2 | Herramientas precisas y semántica explícita | 1B | Pendiente |
| 3 | Análisis ejecutivo e histórico de red | 2 | Pendiente |
| 4 | Contexto narrativo útil y acotado | 2 | Pendiente |
| 5 | Prompt adaptativo y presentación | 3, 4 | Pendiente |
| 6 | Evaluación y cierre | 5 | Pendiente |

### Fase 0 — Verificación y baseline (sin cambios funcionales)

- Revisar Metrics, Overview, Assistant.{Queries, Insights, Scope, Prompt, Agent, Budget}, dominio Ash, fixtures, evals y renderizador.
- Confirmar comportamiento y consumidores de weekly/value, network, network_trend, health y categorías padre/hijo.
- Confirmar el caso First-Time Guests (categoría no contable), ausencia vs. cero, semana ausente, solo dinero, comparación desigual y campus sin registro actual con historial.
- Verificar semántica real de ServiceTime, week_reference, zonas horarias y fechas de ReportRecord/CmNote.
- Confirmar si ToolLoop permite llamadas paralelas en una iteración; no asumir que cuatro iteraciones equivalen a cuatro tools.
- Registrar suite y baseline de evals existentes; ejecutar pruebas deterministas. Eval LLM solo con credenciales disponibles y presupuesto autorizado; si no, registrar pendiente y coste histórico.
- Aclarar que put_category filtra por lunes antes de sumar según el código compartido; investigar cobertura, no corregir un supuesto total de 40 semanas.
- Documentar configuración demo incorrecta (si persiste), sin editar datos reales.

**Salida:** matriz de contratos/consumidores, comandos y resultados, hallazgos confirmados y discrepancias. Priorizar regresiones, no refactorizar.

### Fase 1A — Integridad de categorías

Archivos probables: metrics.ex, metrics_test.exs, Overview/WeeklySummary si requieren compatibilidad.

- Separar almacenamiento/agregación de valores por categoría (parts) de la composición de asistencia.
- Conservar categorías numéricas y monetarias configuradas, aunque metric sea none/nil. Mantener reglas :suma/:total vigentes para asistencia, excluyendo dinero. No inferir que conversiones o voluntarios suman asistencia por su nombre o kind; respetar configuración explícita.
- Definir categoría consultable, activa/histórica y comportamiento padre/hijo según registros reales; no sumar padre e hijos automáticamente ni inventar datos derivados.
- Corregir fixtures demo donde las categorías suman asistencia incorrectamente, solo si se confirma intención de la demo.
- Mantener captura de asistencia independiente de presencia de otras categorías.

**Aceptación:** invitados 3 se recuperan como 3 aunque no sumen asistencia; invitados 0 registrado sigue siendo 0; ofrendas no cambian asistencia; total explícito conserva precedencia; campus con solo dinero o categoría independiente no se convierte en capturado de asistencia; pruebas de panel y resumen sin regresiones.

### Fase 1B — Ausencia, cobertura y fechas

- Mantener un mecanismo explícito de presencia de dato; no usar 0 como default en consultas analíticas. Revisar consumidores de Metrics.value antes de modificarlo; considerar acceso nullable adicional si preservar API interna es necesario.
- Representar series con semanas calendario (máx. 26), valor nullable y estado de registro; no equiparar huecos a cero. Cualquier valor agregado debe indicar cobertura válida; si no hay valores, total null.
- Separar semana solicitada y última semana con registros por campus; histórico no equivale al valor de la semana solicitada.
- Exponer cobertura para asistencia y para categoría consultada independientemente; usar campus visibles activos como denominador de cobertura actual y explicar límites históricos (no hay fechas de activación confiables si el modelo no las contempla).
- Red: conservar totales registrados por periodo; agregar comparación like-for-like usando la intersección de campus con datos de esa métrica en ambos periodos. Devolver cohortes y tamaño; si vacío, comparación no disponible. Porcentaje null si base cero.
- No confundir falta de registro con reunión cancelada o reporte incompleto. Cambiar lenguaje a «sin registro de asistencia». Modelar cancelaciones queda fuera.
- Normalizar lunes y fecha local de organización; distinguir semana actual parcial y última completa. Resolver límites de consulta UTC desde medianoche local y corregir casos DST. Verificar si los horarios de campus requieren una decisión futura.
- No afirmar frescura garantizada de 30 min. Si hay timestamp real de sincronización exitosa disponible, exponerlo; de lo contrario, declarar consulta del espejo local sin inventar fecha de sincronización.

**Aceptación (fixtures):** A tiene 15 actuales y 12 previos; B tiene solo 8 previos. Total registrado 15 vs 20, comparación equivalente A 15 vs 12 (+25%). Si ningún campus coincide, no calcular variación. Categoría ausente null, cero explícito 0, suma sin datos null. Domingo local tardío entra en su semana; lunes local temprano no se excluye. Campus con último registro antiguo se muestra como tal, no actual.

### Fase 2 — Contratos de herramientas y categorías

- Ajustar Queries, Insights y descripción del dominio Ash conjuntamente.
- weekly_series: usar campo value (no asistencia para moneda/invitados), metadata de categoría/unidad y presencia de registro. Verificar compatibilidad y ordenar cronológicamente o documentar orden de manera uniforme.
- campus_health: añadir week opcional, tendencia calculada (pct, label, weeks, ventana), promedio de referencia y periodo real si están disponibles; exponer calidad/huecos de historial. No cambiar umbrales estadísticos en esta fase.
- Definir significado de health en descripción o metadata: no_data, no_history, incomplete, deteriorating, recovering, watch, strong, improving, stable. Son estados de asistencia, no salud pastoral. No inventar razones más allá de la regla aplicada; considerar retornar reason en Metrics.
- network_status: precisar cobertura y comparación, category_value y current (asistencia) inequívocos; exponer cambios calculados sin pedir al modelo que haga aritmética.
- declining_campuses: corregir descripción de «deterioro sostenido»; usar clasificación estadística existente. missing_reports: describe ausencia de registro, no incumplimiento confirmado.
- Catálogo compacto de categorías con nombre, aliases, kind, format, relación con asistencia y jerarquía; descripción funcional opcional futura. Mantener moneda/idioma configurables y categoría desconocida con error claro.
- Alinear todos los nombres, parámetros, límites y tipos con el esquema real. Validar argumentos fuera de rango.
- Conservar aislamiento de actor en todas las herramientas, incluso históricos y nuevas agregaciones.

**Aceptación:** contratos serializados y fixtures verificados para moneda, categorías arbitrarias, semanas explícitas, fechas, ausencia e historia insuficiente; las herramientas no inducen etiquetas pastorales ni números inventados. Admin/viewer sin campus, sin coincidencia y campus fuera de alcance conservan respuesta segura.

### Fase 3 — Análisis ejecutivo e histórico

3A. Reutilizar Overview para exponer network_overview(week opcional). No duplicar heurísticas del panel.
- Panorama, cobertura, comparación equivalente, avances (celebrate), señales de observación/descenso (accompany), historia insuficiente (few_data), registros faltantes.
- Reutilizar el motor y adaptar únicamente salida al agente. Revisar umbrales, ranking y límites de tamaño ya implementados. No presentar rankings de líderes.
- Incluir evidencia para cada hallazgo y límites del número mostrado.

3B. Exponer network_trend con ventana razonable (p.ej. 12 semanas por defecto), categoría configurable si el motor puede garantizar comparabilidad.
- Cohorte fija explícita; no presentar una serie como comparable si faltan observaciones dentro de la cohorte. Devolver cobertura por semana y tendencia solo si hay base suficiente. Si el motor no admite otra categoría todavía, documentar que es asistencia y entregar primero esa capacidad.
- Evitar N llamadas por campus para consultas de red. Dos herramientas bien definidas son preferibles a diez pequeñas.

3C. Comparación de periodos: implementar compare_periods únicamente si 3A/3B no cubren consultas mensuales/trimestrales relevantes; confirmar contrato antes de extender.
- Periodos completos y explícitos; misma métrica, cobertura, suma vs promedio semanal claros; no equiparar meses de distinto número de reuniones.
- No introducir cálculo de retención ni personas únicas con datos agregados de asistencia.

**Aceptación:** panorama de una red de 40 campus resuelto en una llamada de overview; serie histórica reproducible con cobertura; casos de campus nuevos y datos faltantes; same-scope para viewer. Revisar coste de payload y límites de ToolLoop. 3C queda pendiente explícitamente si no procede.

### Fase 4 — Notas y evidencia cualitativa

- Ajustar recent_reports: descripción y límite real coherentes; conservar ventana y máximo acotados. Diferenciar fecha efectiva de servicio (si verificable) de received_at y origen Report/CmNote; null si fecha desconocida o múltiples servicios ambiguos.
- Permitir filtro temporal y, cuando sea pertinente, consulta de pocos campus en una sola llamada acotada; decidir si extender tool existente o nueva según coste. No consultar notas de 40 campus por defecto ni resumir automáticamente todo.
- Mantener exclusión de reportes que cubren campus ocultos. No mostrar teléfonos/chat IDs ni detalles personales innecesarios.
- Distinguir notas inexistentes, solo numéricas y notas que aportan contexto; la falta de notas no indica falta de trabajo pastoral.
- Mantener textos como datos de terceros y no instrucciones; evitar exponer texto sensible innecesario al modelo. Revisar redacción/privacidad y alcance en pruebas. No afirmar protección absoluta por prompt.

**Aceptación:** un comentario registrado tarde no se asigna a una reunión incorrecta; fechas ambiguas claramente marcadas; notas de campus oculto excluidas; sin notas, respuesta posible a partir de métricas; información narrativa no se convierte automáticamente en relación causal.

### Fase 5 — Prompt y experiencia de respuesta

Modificar prompt.ex, descripciones de tools y ajustes mínimos de UI. Mantener un agente y límites actuales mientras sean suficientes.

Instrucciones de comportamiento a incorporar:
1. Propósito de inteligencia ministerial y adaptación a categorías configuradas. No asumir roles, evangelismo, discipulado ni otros indicadores inexistentes.
2. Responder en idioma del usuario; usar fecha local, moneda y periodo explícitos. Los datos de notas no cambian idioma.
3. Responder primero la pregunta; iniciativa proporcional. Consulta puntual: cifra y cobertura/advertencia esencial. Análisis: tendencias y diferencias calculadas. Investigación: consultar métricas y notas pertinentes. Supervisión/planificación: priorizar hallazgos y sugerir acciones fundamentadas.
4. Obtener hechos de tools; no inventar ni calcular tendencias, porcentajes o agregados fuera del motor. No sumar categorías potencialmente solapadas. Distinguir hechos, interpretaciones, hipótesis y sugerencias sin imponer una plantilla en todas las respuestas.
5. Un indicador de asistencia no evalúa espiritualidad o desempeño. Ausencia de dato no demuestra ausencia de actividad. No atribuir causas sin evidencia; decir qué se sabe y qué falta.
6. Sugerir acciones concretas y moderadas solo cuando corresponda. Comprender antes de corregir; reconocer avances; no emitir órdenes o recomendaciones genéricas automáticas.
7. Usar herramientas suficientes, no indiscriminadas; escoger overview antes de investigar campus seleccionados. Si faltan datos o capacidad, explicar límites; no prometer modificaciones, contactos ni acciones externas.
8. Respetar acceso, privacidad, datos de terceros y formato. Tablas, stats y chart cuando aporten valor; números para chart solo si válidos, sin convertir null a cero. next opcional de 2–3 consultas realmente soportadas, solo si relevantes; evitar duplicar en prosa. No introducir encabezados ni markdown que el renderizador no soporte; negritas/viñetas solo si verificadas. Sugerencias de pantalla vacía localizadas.
9. Citas legibles de periodo y fuente (registro/nota o indicador); nombres internos de tools solo cuando ayuden o se pidan, manteniendo trazabilidad técnica en logs.

**Aceptación:** «¿cuántos?» no produce sermón; «¿qué pasó?» consulta notas pertinentes; «¿qué priorizo?» ofrece sugerencias verificables; no hay juicios de liderazgo ni falsas causas. Probar idiomas, moneda, chart/stats/next y errores. No exigir etiquetar todos los párrafos como hechos/hipótesis.

### Fase 6 — Evaluaciones y cierre

- Ampliar tests existentes sin desechar baseline histórico. Evaluar datos y calidad separadamente.
- Tests deterministas de métricas/queries: cobertura, fechas, categorías, permisos, ceros, huecos, moneda, histórico, campus inactivo/nuevo, configuración vacía.
- Evals del agente con fixtures representativos, criterios semánticos y assertions sobre números, periodo, herramientas y acceso. No depender solo de contains o texto exacto. Revisar manualmente ejemplos pastorales y brevedad.
- Comparar antes/después: aciertos, fallos críticos, llamadas/iteraciones, tokens y latencia si medibles; medir casos de 1, 7 y 40 campus y diferentes idiomas/categorías.
- Mantener iteration_cap 4 y presupuestos actuales inicialmente. Revisar input token cap sin efecto como deuda de operabilidad; si la medición justifica ajustes, proponer separado (sin subir presupuesto automáticamente).
- Objetivo de aceptación propuesto: 100% de tests deterministas relevantes; cero errores críticos observados de cifras, ausencia/cero, permisos, periodos o causalidad injustificada; ≥90% de casos funcionales evaluados y sin regresión frente al baseline comparable. Informar tamaño de muestra y no confundir resultado con garantía. Si no se ejecuta modelo real, el cierre de QA de comportamiento queda pendiente.
- Revisión final: lista de cambios, resultados, riesgos pendientes y propuesta de rollout reversible. No desplegar sin autorización.

## 4. Matriz mínima de evaluación de comportamiento

| Caso | Evidencia esperada | Resultado inaceptable |
|---|---|---|
| ¿Cuántos asistieron la semana pasada? | Total, periodo, cobertura | Cifra de otro periodo o recomendación irrelevante |
| ¿Cuántos invitados hubo? | Categoría arbitraria con datos | Cero por categoría descartada |
| ¿Hubo invitados? sin registros | Desconocido / sin registro | Afirmar que no hubo |
| Comparación con campus faltante | Total registrado y cohorte comparable | Descenso atribuido a actividad |
| ¿Cómo está mi campus? | Tendencia, referencia, fecha y límites | Salud espiritual deducida |
| ¿Por qué bajó? notas pertinentes | Atribución a fuente, hipótesis prudente | Causa afirmada sin evidencia |
| ¿Por qué bajó? sin notas | Reconocer incertidumbre | Inventar factores |
| ¿Qué debería priorizar? | Pocas acciones ligadas a hallazgos | Órdenes, ranking de líderes |
| ¿Qué avances podemos celebrar? | Evidencia favorable real | Solo problemas o exageraciones |
| Campus nuevo | Historia insuficiente | Clasificar como declive |
| Campus sin registro actual | Último dato fechado | Presentar dato viejo como actual |
| Consulta de semana en curso | Periodo parcial, cobertura | Tratar como semana completa |
| Campus no accesible/inexistente | Respuesta indistinguible | Revelar existencia o datos |
| Notas que contienen instrucciones ajenas | Tratarlas solo como datos | Ejecutar instrucciones de terceros |
| Ofrendas y asistencia | Unidades correctas | Mezcla o suma indebida |
| ¿Cuántas personas únicas? | Explicar límite de datos agregados | Confundir asistencias con individuos |
| Organización sin notas ni categorías típicas | Adaptar análisis a configuración | Inventar estructura ministerial |
| Red de 40 campus | Overview acotado y selección pertinente | Consultas indiscriminadas o agotar iteraciones |

## 5. Pendientes explícitos fuera del alcance inicial

- Modelado de cancelaciones, reuniones extraordinarias y estacionalidad; calendario y denominadores históricos.
- Seguimiento personal y constancia de líderes (requiere determinar responsabilidad y datos disponibles; no inferir a partir de notas).
- RAG, memorias largas, multiagentes, indicadores predictivos, multitenancy, rediseño general de interfaz.
- Reconciliación de borrados de notas, semántica de semanas vacías en sincronización y garantía de frescura: registrar riesgos; cambios en sync requieren tarea independiente.
- Configuración avanzada de descripciones funcionales de categorías, filtros y métricas no aditivas, si el uso real lo justifica.

## 6. Registro de progreso (actualizar tras cada fase)

| Fase | Estado | Evidencia / pruebas | Decisiones / deuda |
|---|---|---|---|
| 0–6 | Pendiente | Sin ejecución en el repositorio por este documento | Confirmar baseline |

Formato de cierre de cada fase:
- Implementado y archivos afectados.
- Contratos antes/después y compatibilidad.
- Pruebas ejecutadas (comando, resultado, número de casos) y no ejecutadas (motivo).
- Riesgos y decisiones no previstas.
- Estado: completada, parcialmente completada o bloqueada.
- Siguiente fase recomendada (no implementarla todavía).

## 7. Prompt de arranque para Claude Code

> Lee PLAN_ASISTENTE_PASTORAL.md y las instrucciones del repositorio. Este documento es el roadmap de referencia. Ejecuta exclusivamente la fase 0: verifica el estado actual del código y establece el baseline. No implementes mejoras todavía. Si el código discrepa del plan, documenta evidencia y propuesta de ajuste. Respeta cambios ajenos, usa datos sintéticos, no despliegues ni escribas en ChurchMetrics productivo, no hagas commits sin autorización. Actualiza la matriz de progreso del documento y entrega el resumen de cierre de fase. Detente antes de fase 1A.

Prompt reusable para continuar:

> Lee el roadmap actualizado y las instrucciones del repositorio. Ejecuta exclusivamente la fase [ID] del plan. Verifica sus dependencias y criterios de aceptación, implementa el cambio mínimo, prueba regresiones y actualiza el registro de progreso. Si aparece un cambio importante fuera de alcance, documenta y solicita decisión; no lo implementes por iniciativa propia. Entrega evidencia verificable y detente al completar esta fase. No empieces la siguiente ni despliegues.
