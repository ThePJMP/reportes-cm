# Notas para el envío final (27 nov)

El registro solo pide nombre + descripción. El texto completo (About / Problem /
How it uses AI / Safeguards / Built with) se llena al entregar. Borrador en el chat
del 23 nov; ajustarlo a lo que realmente quede construido.

## Ideas tomadas de otros proyectos
- Abrir con una escena concreta (los reportes llegando el domingo en la noche).
- Sección explícita de lo que la IA **no** hace.
- «El modelo propone, el código decide qué es verdad»: Claude extrae conteos en JSON
  con esquema; el código valida enteros, mapea roles a categorías, verifica el total
  del líder y decide si publica o manda a revisión. Claude nunca escribe en Church
  Metrics directamente.
- Llaves solo en el servidor; datos acotados por organización en el servidor.
- Registrar tokens por llamada para poder responder «¿cuánto cuesta por iglesia?».
- Nombrar números verificables (n.º de reportes reales probados, tiempo de respuesta).
