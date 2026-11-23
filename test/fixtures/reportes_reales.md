# Reportes reales (Red Neftalí) — fixtures para T4/T5

Fuente: grupo de reportes, compartidos por Pablo el 23 nov 2026. Los nombres de
personas ya venían cambiados o no aparecen. Sin fecha en el texto: la fecha sale
del momento del mensaje.

## Mapeo rol → categoría (Red Neftalí, confirmado por Pablo)
| Rol en el reporte | Categoría |
|---|---|
| supervisor, supervisora, pastor, pastora | Supervisores |
| líder, sublíder | Líderes |
| jóvenes, apoyo, anfitrión, anfitriona | Jóvenes |
| invitado/a | Invitados |

**Categorías que no aparecen en el mensaje:** si el «Total» cuadra con la suma, se
registran en 0 (el líder no las mencionó porque no hubo). Sin total, o si no cuadra,
no se envían y el reporte va a revisión.

Cada caso tiene el texto tal cual y lo que se espera extraer (conteos crudos por rol,
antes del mapeo a categorías de Church Metrics). `total` es el total que escribió
el líder y sirve de verificación.

## 1
```
Buenas noches.

Reporte de asistencia de Grupo 221

2 líderes 
1 supervisora 
10 jóvenes
1 invitado (amigo de Marco)

Total 14 jóvenes
```
Esperado: grupo «Grupo 221» · líder 2, supervisor 1, joven 10, invitado 1 · total 14 ✔
→ Supervisores 1, Líderes 2, Jóvenes 10, Invitados 1

## 2
```
Reporte de Grupo Haciendas
1 supervisor
1 lider
1 sub lider 
1 apoyo
4 jóvenes
Total: 8 personas
```
Esperado: «Grupo Haciendas» · supervisor 1, líder 1, sublíder 1, apoyo 1, joven 4 · total 8 ✔
→ Supervisores 1, Líderes 2, Jóvenes 5

## 3
```
Buenas noches 
Reporte de CJ. Chichén Itza 

1 líder
1 pastora
1 anfitriona 
4 invitandos

Total 7 personas 
Y 1 🐕
```
Esperado: «CJ Chichén Itzá» · líder 1, pastor 1, anfitrión 1, invitado 4 · total 7 ✔
(el perro no cuenta; «invitandos» = invitados)
→ Supervisores 1, Líderes 1, Jóvenes 1, Invitados 4

## 4
```
Buenas noches, comparto el Reporte de CJ65 🏡

2 liderer
1 Apoyo 
5 jóvenes 

Total 8 personas 

(Se nos olvidó tomar la foto)
```
Esperado: «CJ 65» · líder 2, apoyo 1, joven 5 · total 8 ✔ («liderer» = líderes)
→ Líderes 2, Jóvenes 6

## 5
```
Reporte de Asistencia CJ 518

2 líderes
6 jóvenes
3 invitados

11 en total
```
Esperado: «CJ 518» · líder 2, joven 6, invitado 3 · total 11 ✔
→ Líderes 2, Jóvenes 6, Invitados 3

## 6
```
Buenas noches, reporte de asistencia de Cj227;
2 líderes
2 jovenes
Total 4 personas
```
Esperado: «CJ 227» · líder 2, joven 2 · total 4 ✔
→ Líderes 2, Jóvenes 2

## 7
```
Buenas noches CJ 94
2 líderes
2 jóvenes 

Total: 4 personas
```
Esperado: «CJ 94» · líder 2, joven 2 · total 4 ✔
→ Líderes 2, Jóvenes 2

## 8
```
Buenas noches,  reporte de HCJ 232:

● 1 líder
● 1 sublíder 
● 8 jóvenes 

■ TOTAL 10  jóvenes
```
Esperado: «HCJ 232» · líder 1, sublíder 1, joven 8 · total 10 ✔
→ Líderes 2, Jóvenes 8

## Casos que faltan (inventados para probar los bordes)
- Corrección: «Perdón, en CJ 518 eran 7 jóvenes» → reemplaza solo jóvenes.
- Total que no cuadra: suma 9, «Total 10» → `needs_review`.
- Dos grupos en un mensaje → dos reportes.
- Mensaje que no es reporte («Bendiciones a todos 🙏») → se ignora sin responder.
- Foto con el reporte en el pie de foto (caption) → se procesa el caption.
