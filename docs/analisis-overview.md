# Análisis del overview (`/admin`): producto, datos y pastoreo

Hoy: una tarjeta con "campuses con números" y "asistencia total". Este análisis fija qué debe
contener antes de construirlo.

## 1. Product owner

**Quién y para qué.** Un admin o pastor general abre el overview el lunes o martes. Su trabajo:
"¿cómo va la red esta semana y a quién debo atender hoy?" en menos de 30 segundos.

Tres preguntas, en este orden:
1. ¿Cómo estamos? (una cifra y su cambio)
2. ¿Dónde actúo? (lista corta y accionable)
3. ¿Qué más puedo preguntar? (el asistente es el núcleo del producto y hoy no aparece aquí)

**Recortes.**
- Sin una tarjeta por categoría: no es genérico (cada cuenta de CM tiene categorías distintas) y repite
  lo que ya está en el asistente y en Campuses.
- Sin mapa ni "ranking completo": ya existen en otras vistas.
- La franja de configuración solo aparece si algo falta (categorías sin clasificar, historial fallido).

**Prioridad.** (1) cifra principal + cobertura, (2) qué atender, (3) entrada al asistente con preguntas
sugeridas, (4) gráfica de 12 semanas, (5) franja de configuración. Éxito: el admin hace algo desde esta
pantalla (abre un campus o pregunta al asistente) en vez de salirse.

## 2. Analista de datos

Riesgos de lectura que la pantalla debe evitar:

- **Denominadores distintos.** "87 de 100 campuses con datos" esta semana contra 95 la anterior hace que
  el total baje sin que baje la asistencia. La comparación principal debe ser **homogénea**: solo
  campuses con captura en ambas semanas. Mostrar la cobertura junto a la cifra.
- **Cero contra sin dato.** Ya se distingue "semana capturada" de "sin captura"; la pantalla debe
  conservarlo. Y "capturada" no debe contarse por categorías de dinero (pendiente en `Metrics`).
- **Ruido en campuses chicos.** Un cambio de 3 a 5 es +67 %. Reusar el umbral que ya existe
  (`strong?`: >= 20 % **y** >= 3 personas) para listar cambios.
- **Sin historia suficiente no es "estable".** La salud necesita >= 6 semanas. Los campuses con
  `no_history` o `incomplete` van aparte ("pocos datos"), no mezclados con los estables.
- **Estacionalidad.** Navidad, Semana Santa y vacaciones mueven todo a la vez. Comparar también contra
  el promedio de las últimas 4 semanas, no solo contra la anterior.
- **Gráfica de red.** Sumar las 12 semanas con el mismo conjunto de campuses (los que tienen captura
  en la semana), o dejar visible la cobertura de cada semana. Si no, la línea engaña.
- **Genérico.** Todo se calcula sobre el total que el admin definió en Categorías; sin nombres fijos.

## 3. Pastor

- **Personas, no solo cifras.** Cada fila lleva el nombre del campus y, cuando exista, de quien lo
  lidera; la acción natural es llamarle o escribirle, no "revisar un indicador".
- **Empezar por lo bueno.** Un bloque "Para celebrar" (campuses que crecen) antes que los problemas.
  Cuida el ánimo del equipo y es información real.
- **Lenguaje de cuidado.** No "en deterioro" ni "vigilancia": "Para acompañar", con la razón en palabras
  ("4 semanas bajando, 18 % menos que su promedio"). Nada de ranking de los peores.
- **Pocas acciones.** Máximo 5 campuses por lista; el pastor no revisa 100 filas.
- **Ritmo semanal.** Pensado para el lunes: qué pasó el fin de semana y a quién contactar esta semana.
- **Falta de reporte = pregunta, no acusación.** "Sin reporte esta semana", con el campus enlazado.

## 4. Propuesta resultante

De arriba a abajo:
1. Frase y cifra: "La red reunió N personas, X % más que la semana pasada (en los N campuses que
   reportaron ambas semanas)". Cobertura al lado.
2. Para celebrar (hasta 3) y Para acompañar (hasta 5, con la razón) y Sin reporte.
3. Pregúntale al asistente: caja con 3 preguntas sugeridas ("¿Quién bajó más este mes?").
4. Línea de las últimas 12 semanas, homogénea, pequeña.
5. Franja de configuración, solo si falta algo.
6. WhatsApp, si está activo: lo que ya hay.

## 5. Decisiones abiertas

- ¿La lista "Para celebrar" por porcentaje, por personas, o ambos? (recomendado: personas con mínimo de
  tamaño, para no premiar campuses chicos).
- ¿Una categoría "destacada" que el admin elija (por ejemplo decisiones o bautismos) para mostrarla
  junto al total? Útil para el pastor, pero es otra configuración; dejarlo para después.
