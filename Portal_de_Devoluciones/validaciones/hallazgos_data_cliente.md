# Hallazgos: revisión de la data enviada por el cliente

Versión 3. Incorpora las respuestas del cliente, un cruce con `Tablas_prd` (partición 2026/12/10 run_18, tomada el 10/12 a las 16:56) y los dos archivos del Excel consolidado. Agrega el cuadre del Resumen del Excel contra los informes del cliente (sección 8) y el estado de los cambios en la capa analítica (sección 9).

## Archivos revisados

| Archivo | Contenido |
|---|---|
| `Portal 2026-12-11.png` | Captura de "Listado de facturación", pestaña `validatedSap`. Última actualización 11/12 15:10 |
| `report_case_base.csv` | Un registro por caso activo (21 710). Llegadas del 11/02 al 07/12 22:40 |
| `report_letter_base.csv` | Un registro por carta (10 420) |
| `Devoluciones _ Consolidado.xlsx - Resumen.csv` y `- Consolidado.csv` | Cifras del dashboard productivo por mes y por semana, más cifras del negocio |

## Resumen

1. **Asignadas.** La lógica de la versión 1 estaba mal (473 casos en Pendiente o En curso). Una asignada es una factura que alguna vez salió de "pendiente de asignar" y no lo pierde si vuelve a ese estado. Con esa regla `Tablas_prd` da 3 379 casos (3 323 facturas distintas) y el portal muestra 3 000. Ver sección 2.
2. **Errores.** El portal muestra 86, y en `Tablas_prd` hay exactamente 86 cartas con `process_status = ERROR` y activas. El modelo contaba las 787 con error. Ya agregué `es_error_vigente` a `fact_carta`. Ver sección 3.
3. **Completadas.** Los 2 668 casos completados del CSV son 2 623 facturas distintas, no 2 668. Ver sección 4.
4. **Portal y dashboard cuentan casos, no facturas distintas.** Con facturas distintas no salen las cifras del dashboard. Ver sección 1.
5. **Cartas sin casos.** Las 240 cartas correctas sin casos activos son dos grupos distintos. Dejé el detalle en `cartas_exitosas_sin_casos.csv`. Ver sección 5.
6. **Excel consolidado.** Cuadra con el CSV de casos. Los periodos semanales no coinciden con los meses del negocio, y las cifras de cartas del Resumen parecen venir del mes anterior. Ver sección 7.
7. **Cuadre del Resumen contra los informes del cliente.** Con hora de Lima, las facturas validadas, el tipo médico y administrativo, el monto validado y las cartas con error coinciden con `report_case_base` y `report_letter_base`. Los errores del Resumen están en las cartas (se cuentan dos veces los errores y las filas están corridas una columna), en el monto "gestionado" (es el de asignadas) y en el 20 % de agosto. Ver sección 8.
8. **Capa analítica.** Las facturas con error vigentes dan 18 (19 claves) con la partición del 18/12, y los casos asignados se definen por `assignment_date`. Ver sección 9.

## 1. Cifras del portal contra los CSV y `Tablas_prd`

| Tarjeta del portal (11/12) | Portal | CSV (corte 07/12) | `Tablas_prd` (10/12 16:56) | Comentario |
|---|---|---|---|---|
| Facturas validadas SAP | 22 430 | 21 710 casos | 22 252 casos (21 835 activos y 417 inactivos) | Parece contar todos los casos, activos e inactivos |
| Listado "Mostrando" | 22 013 | n/a | 21 835 casos activos | Parece contar solo los activos |
| Facturas asignadas | 3 000 | 3 141 casos (mínimo) | 3 379 casos (3 323 facturas) | Ver sección 2 |
| Facturas con errores | 86 | 83 cartas con error activas | 86 cartas con error activas | Coincide. Ver sección 3 |
| Facturas completadas | 2 464 | 2 668 casos | 2 676 casos | El cliente lo va a revisar. Ver sección 4 |

- **Validadas SAP y listado.** 22 430 menos 22 013 es 417, y 417 es justo el número de casos inactivos en `Tablas_prd`. Las dos cifras del portal quedan además 178 por encima de `Tablas_prd` (22 430 contra 22 252, y 22 013 contra 21 835). Esos 178 serían casos nuevos entre el 10/12 16:56 y el 11/12 15:10. No lo pude comprobar, porque no tengo una partición posterior.
- **Casos y facturas.** Hay 20 642 facturas en `invoices` y 20 377 con casos activos. El portal muestra 22 430, así que no puede estar contando facturas distintas. Cuenta filas de caso, y una factura con reingreso o duplicado aparece más de una vez.
- **Dashboard.** Las cifras del dashboard también son casos. Tomando los casos del CSV por fecha de llegada en las ventanas semanales del Excel, salen 2 280 en agosto (dashboard: 2 279), 4 473 en setiembre (4 475), 3 426 en octubre (3 424) y 4 027 en noviembre (4 033). Con facturas distintas saldrían 2 112, 4 424, 3 361 y 3 915.
- **Fecha de corte de los CSV.** Los CSV no muestran un límite inferior: el caso más antiguo es del 11/02, igual que en `Tablas_prd`. Solo se ve el límite superior (07/12 22:40). Los 125 casos activos de `Tablas_prd` que no están en el CSV son del 07/12 22:51 al 10/12.
- Los casos del CSV coinciden con `Tablas_prd` (todos existen y son activos). Los estados difieren en pocos casos que cambiaron después del corte.

## 2. Asignadas: validación de la lógica

**Regla del cliente (confirmada):**
- Un caso administrativo nace en `Administrativo pendiente de asignar`. Ahí no está asignado.
- Un caso médico nace en `Armador pendiente de asignar`. Ahí tampoco está asignado.
- Sale de la condición de "no asignada" cuando pasa a `Administrativo pendiente` (ejecutivo asignado) o a `Armador pendiente` (armador asignado). Desde ese momento queda asignada para siempre. Si después aparece de nuevo en `Administrativo pendiente de asignar`, por ejemplo al pasar del flujo médico al administrativo, sigue contando como asignada.

**Lo que hice en la versión 1:** conté `state_label` igual a Pendiente o En curso (473 casos). Estaba mal por dos razones: dejaba fuera los casos En proceso y Completados, y no consideraba que una asignación no se pierde.

**Cómo aplicar la regla con los datos**

| Fuente | Cómo se identifica una asignada | Resultado |
|---|---|---|
| CSV de casos | Estado distinto de "Sin asignar" | 3 141 casos (3 092 facturas distintas). Es un mínimo: el CSV no distingue a los casos que volvieron a "pendiente de asignar" |
| `Tablas_prd` (10/12) | `invoice_cases.assignment_date` con valor | **3 379 casos (3 323 facturas distintas)** |

- `assignment_date` con valor da exactamente lo que dice la regla: los 3 185 casos hoy en un estado asignado, más 194 casos que están de vuelta en un estado "pendiente de asignar" (191 en el administrativo y 3 en el de armador). Todos los 194 conservan la fecha y el usuario.
- `case_history` no sirve por sí solo para esto. No registra nunca la vuelta a un estado "pendiente de asignar" (no existe ninguna transición hacia los estados 1 ni 5). La regla se apoya en `assignment_date`.
- El Excel usa la misma regla: `facturas_asignadas` por mes (463, 1 009, 900 y 783) coincide con los casos del CSV que no están "Sin asignar" en las mismas ventanas (464, 996, 901 y 762).
- Nuestro modelo (`ts_asignado`) es el primer paso a un estado Pendiente, así que ya sigue esta regla.

**Los 194 casos**
- 174 son hoy de tipo médico y 20 de tipo administrativo.
- Según `case_history`, 186 pasaron por `Administrativo pendiente` (algunos hasta En proceso o Completado), 6 por `Armador pendiente` y 2 por los dos. Solo esos 2 siguen la ruta "armador → ejecutivo" que describió el cliente. Los demás figuran como médicos que fueron asignados en el flujo administrativo y volvieron a "pendiente de asignar". Falta saber por qué (¿cambio de tipo de devolución?).

**Diferencia con el portal:** el portal muestra 3 000 y con esta regla salen 3 379 casos. La brecha creció respecto de la versión 1. Probé filtrar por observación, por tipo y por fuera de fecha, y ninguna combinación da 3 000 de forma convincente. No lo pude cerrar con los datos. Necesitamos la consulta del portal o una partición posterior.
## 3. Facturas con error: solo las vigentes

- En `Tablas_prd` hay 787 cartas con `process_status = ERROR`. De ellas, 701 están inactivas (`state = false`, `deactivation_reason = DEACTIVATED_BY_USER`) y **86 están activas**. Esas 86 son las que muestra el portal.
- En el CSV (corte 07/12) había 83 activas con error. Para llegar a las 86: 6 de esas 83 pasaron a `SUCCESS` en `Tablas_prd` (probablemente las corrigió un usuario) y se sumaron 9 cartas nuevas con error activas (83 − 6 + 9 = 86).
- Una carta con error corregida sale del conteo de dos formas: pasa a `SUCCESS` (6 casos vistos) o se desactiva y queda en `ERROR` (701). Las dos cuentan como no vigentes. Ninguna carta de `Tablas_prd` tiene `replaced_by_letter_id`.
- **Corrección al modelo.** `fact_carta.es_error` contaba todas las cartas con error (histórico). Agregué `es_error_vigente` (`ERROR` y activa) en `capa_analitica/fact/fact_carta.sql` y la documenté en `DISENO.md`. Falta crear en Power BI la medida `Cartas con error vigentes` (en `DISENO.md`) y usarla en la hoja de resumen. `es_error` queda para el histórico. Cambios aplicados también en el job de Glue (sección 9).
- **Actualización del 18/12.** En la partición del 18/12 ya no hay cartas activas en `ERROR`: las 778 están en `state = false`. Las 86 del 11/12 se corrigieron o desactivaron después.
- `validacion_fact_carta.sql` y `valores_esperados.py` siguen calculando el histórico (778 con error en la partición 11/19). No los toqué. Si quieren validar también la columna nueva, hay que agregarla ahí.
- **Nombres confusos.** El Excel tiene una fila "Facturas con error" (454, 1 440, 1 135 y 1 122 por mes) que no es lo mismo que "Cartas con error" (47, 225, 117 y 26). La primera cuenta facturas leídas de las cartas y no validadas (`facturas_validadas = facturas_procesadas − facturas_con_error`). El portal muestra el conteo de cartas con error bajo el nombre "Facturas con errores". Conviene alinear los nombres.
- Tasas de error históricas por aseguradora: Chubb 49,5 %, Pacífico Seguros y Reaseguros 29,9 % y Pacífico EPS 20,5 %. Sanitas casi no falla (0,1 %). Las 83 activas del CSV se concentran en Mapfre EPS (30) y Pacífico Seguros y Reaseguros (29).

## 4. Completadas

- Los 2 668 casos `Completada` del CSV tienen **2 623 `invoice_id` distintos** y 2 622 `invoice_number` distintos. No son 2 668 facturas distintas.
- 43 facturas tienen más de un caso completado (41 con dos y 2 con tres). Los 45 casos de más son reingresos: 222 de los 2 668 tienen observación `Reingreso`.
- Sin reingresos quedan 2 446 casos. En `Tablas_prd` (10/12) son 2 454, y el portal muestra 2 464. Esto apoya la pista de la sección 2 sobre un filtro por observación. El cliente lo va a confirmar.
- En `Tablas_prd`, 1 394 casos completados tienen `updated_at` del 10/12. Fue un día con muchos cierres.

## 5. Cartas correctas sin casos

Hay 240 cartas `SUCCESS` con 0 casos activos (212 activas y 28 inactivas). Las dejé en **`cartas_exitosas_sin_casos.csv`**, con nombre de archivo, ruta en S3, canal, aseguradora, etapa y número de borradores y de casos.

| Grupo | Cartas | Qué pasó |
|---|---|---|
| A. Subida a S3, nunca pasó a Bedrock (`process_stage = S3_UPLOAD`) | 125 | No tienen borradores ni casos. 74 son de carga manual y 51 de correo. Incluyen las 41 sin aseguradora |
| B. Procesada por Bedrock, con casos desactivados | 115 | Todas tienen al menos un caso, pero todos están inactivos. 103 son de carga manual. 47 tienen borradores de factura con estado `ERROR` |

Para consultar con el cliente, conviene empezar por el grupo A. Una carta en `SUCCESS` que nunca se procesó parece un estado inconsistente. El grupo B parece un trabajo normal de desactivación de casos por usuarios.

## 6. Calidad de datos: ajustes a la versión 1

- **Factura repetida:** 1 308 facturas aparecen en más de un caso (1 441 casos de más). Es parte de los indicadores que el cliente quiere visibilizar. El cliente lo va a investigar.
- **Casos sin monto (41):** es normal, no cruzan con SAP (`invoice_drafts` con `invoices`). No es un hallazgo.
- **`INDETERMINATE`:** es un valor válido del catálogo. En `Tablas_prd` hay un caso con esa observación. Retiro el hallazgo de la versión 1.
- **Pacífico EPS con 24 casos por carta:** es normal para esa aseguradora. Retiro el hallazgo.
- **Cartas sin `letter_id` en el CSV de casos:** no se pueden cruzar los dos CSV. Para revisar el detalle usamos `Tablas_prd`.
- **Backlog:** todos los casos de febrero a julio (7 155) siguen sin asignar. Las asignaciones y completadas empiezan en agosto.
- **Fuera de fecha:** 5 464 casos, y 5 352 de ellos están sin asignar.

## 7. Excel consolidado (dashboard) contra el portal

Releí el Resumen celda por celda. Corrijo mi versión anterior: **noviembre sí tiene datos** en las filas de cartas, y la columna vacía es **agosto**. El cliente comenta que agosto está oculto.

**Cuadra:** `facturas_validadas` del Excel es igual a los casos del CSV por ventana semanal (ver sección 1), y también coinciden `facturas_tipo_medico` (1 644, 3 172, 2 368), `facturas_tipo_administrativo`, `facturas_asignadas` y `Casos gestionados` (371, 816, 839, 646, que suman 2 672, cerca de las 2 668 completadas). Los porcentajes de participación también están bien calculados (por ejemplo 2 279 / 4 802 = 47,46 %).

**Problemas encontrados**

1. **Los periodos no coinciden con los meses del negocio.** Cada semana (domingo a sábado) se asigna al mes de su día de inicio. Agosto empieza el 09/08 (tres semanas, hasta el 29/08), setiembre va del 30/08 al 03/10, octubre del 04/10 al 31/10 y noviembre del 01/11 al 05/12. Si las cifras del negocio (4 802, 4 957, 4 406 y 4 080) son por mes calendario, la participación del portal está mal comparada. Agosto es el caso más claro, y quizá por eso el cliente lo ocultó. En el CSV hay 66 cartas del 01/08 al 08/08 que quedan fuera.
2. **Las cifras de cartas del bloque "Portal de devoluciones" parecen de un mes anterior.** Las filas "Total cartas recibidas", "Cartas con error" y "Cartas procesadas" tienen datos en setiembre, octubre y noviembre, pero cada cifra coincide con la del mes anterior en la hoja Consolidado:

   | Fila del Resumen | Setiembre | Octubre | Noviembre |
   |---|---|---|---|
   | Cartas con error (Resumen) | 47 | 225 | 117 |
   | Cartas con error (Consolidado) | 225 | 117 | 26 |
   | Cartas procesadas (Resumen) | 964 | 2 771 | 1 992 |
   | Cartas procesadas (Consolidado) | 2 771 | 1 992 | 2 350 |

   La fila de arriba del mismo Resumen ("Total Cartas procesadas": 1 011, 2 996, 2 109 y 2 376) sí coincide con el Consolidado. En el Resumen, 2 109 aparece como octubre arriba y como noviembre abajo. Si la columna de agosto está oculta, conviene revisar que las fórmulas de esas tres filas apunten a la columna del mes correcto.
3. **"Total Cartas procesadas" (1 011, 2 996, 2 109 y 2 376) son las cartas recibidas**, no las procesadas. Suman procesadas más con error (964 + 47 = 1 011, y así los demás meses).
4. **Flujo médico en agosto.** Las cinco celdas con datos son 371 casos gestionados, 22,57 % de adherencia, 1,24 millones, 468 % de monto y 20 %. El flujo médico está en producción, pero sus casos aún no se completan dentro del portal. El CSV lo confirma: 0 casos médicos completados y 7 en curso. Los 371 casos, 1,24 millones y 20 % son exactamente los valores del flujo administrativo de agosto, así que parecen traídos de esa fila. Mientras no se completen casos médicos en el portal, esas celdas deberían quedar en cero o vacías, y el 468 % no tiene sentido. Si la fuente es otra, necesitamos saber cuál.
5. **Flujo administrativo mal etiquetado.** "Total facturas devueltas válidas admin" (463 en agosto) es `facturas_asignadas`, no `facturas_tipo_administrativo` (635). Por eso los porcentajes de admin y médico no suman 100 % (20,32 % + 72,14 % = 92,46 %). La diferencia (172 facturas) son administrativas sin asignar.
6. **Filas vacías:** "Devoluciones reportadas por negocio" (facturas y soles) y "Facturas asignadas al flujo administrativo" están en blanco en Resumen.
7. **Errores `#DIV/0!`** en la participación semanal de la hoja Consolidado, porque las semanas no tienen cifras del negocio.
## 8. Cuadre del Resumen contra `report_case_base` y `report_letter_base`

Comparé el Resumen y el Consolidado del Excel solo con los informes del cliente, antes de cruzar con nuestra data. Los scripts están en `_cuadre_resumen.py` (por mes) y `_cuadre_semanal.py` (por semana), en esta carpeta.

**Hora de Lima.** `arrival_date` de los informes está en UTC. Para que las semanas del Excel coincidan hay que restarle 5 horas. Con ese ajuste, en las 17 semanas de agosto a noviembre las cartas y las facturas validadas difieren en 1 caso en total, y el tipo médico coincide en todas. Sin el ajuste, 13 de las 17 semanas no cuadran.

**Lo que cuadra** (ventanas semanales del Excel, hora de Lima):

| Indicador | Excel (ago / set / oct / nov) | Informes del cliente |
|---|---|---|
| Facturas validadas | 2 279 / 4 475 / 3 424 / 4 033 | 2 280 / 4 475 / 3 424 / 4 033 |
| Tipo médico | 1 644 / 3 172 / 2 368 / 2 854 | exacto |
| Tipo administrativo | 635 / 1 303 / 1 056 / 1 179 | 636 / 1 303 / 1 056 / 1 179 |
| Monto validado | 4 677 127 / 10 252 574 / 6 835 933 / 9 118 035 | exacto en set, oct y nov. En ago el informe da 4 679 710 (S/ 2 583 más) |
| Cartas con error | 47 / 225 / 117 / 26 | exacto, semana por semana |
| Cartas "procesadas" | 964 / 2 771 / 1 992 / 2 350 | 965 / 2 771 / 1 992 / 2 350 (son todas las cartas recibidas) |

**Lo que no cuadra**

1. **Las cartas con error se cuentan dos veces.** "Cartas procesadas" del Excel es el total de cartas recibidas, con los errores incluidos. Las procesadas sin error son 918 / 2 546 / 1 875 / 2 324. "Total cartas recibidas" del Resumen (1 011 / 2 996 / 2 109 / 2 376) suma los errores otra vez. Las recibidas reales son 965 / 2 771 / 1 992 / 2 350.
2. **Filas de cartas corridas una columna.** El Resumen pone los valores de agosto en la columna de setiembre, y los de setiembre en octubre y los de octubre en noviembre. Los de noviembre (26 con error, 2 350 procesadas) no aparecen. Esto confirma el punto 2 de la sección 7.
3. **Asignadas.** El Excel da 463 / 1 009 / 900 / 783 y los informes 464 / 998 / 899 / 762. La diferencia (11 en setiembre y 21 en noviembre) son casos que volvieron a "pendiente de asignar". El informe los muestra como "Sin asignar" y el Excel los cuenta como asignados. Es la regla de `assignment_date` de la sección 2. Además, las asignadas del Excel incluyen casos médicos (5, 7, 1 y 0 por mes), aunque la fila se llama "flujo administrativo".
4. **Meses del Resumen.** Cada mes agrupa semanas completas, así que noviembre llega hasta el 5/12. Con meses calendario (hora de Lima), la participación del portal cambia así. Solo aplica si las cifras del negocio son por mes calendario.

   | Mes | Validadas calendario | Participación en el Resumen | Con mes calendario | Participación del monto en el Resumen | Con mes calendario |
   |---|---|---|---|---|---|
   | Agosto | 2 572 | 47,5 % | 53,6 % | 36,4 % | 41,8 % |
   | Setiembre | 4 129 | 90,3 % | 83,3 % | 83,2 % | 74,5 % |
   | Octubre | 3 682 | 77,7 % | 83,6 % | 68,9 % | 76,3 % |
   | Noviembre | 3 480 | 98,9 % | 85,3 % | 78,4 % | 64,8 % |

5. **"Monto gestionado de devoluciones admin" no es de casos gestionados.** Los 1,24 / 1,50 / 1,27 / 1,40 millones son el monto de los casos asignados. El de los casos completados es 0,86 / 1,19 / 1,16 / 1,26 millones. La fila se llama "gestionado", y la adherencia (casos gestionados / asignadas) sí usa la cifra correcta de casos.
6. **"% Q Facturas gestionadas vs total de válidas" de agosto.** Dice 20 %, pero 371 / 2 279 es 16 %. Los otros tres meses sí cuadran (18 %, 25 % y 16 %).
7. **Flujo médico de agosto.** Copia las celdas del administrativo, y el 468 % es el 4,68 millones con formato de porcentaje. Los informes muestran 0 casos médicos completados.
8. **Casos gestionados (371 / 816 / 839 / 646).** No coincide exacto con ninguna regla. Los informes dan 370 / 808 / 836 / 637 completados, o 371 / 822 / 840 / 638 si se suman los "En curso". Las diferencias son de 1 a 9 casos. No se puede deducir la regla sin la fecha de completado.

**Lo que no se pudo validar con estos archivos**
- "Facturas con error" (454 / 1 440 / 1 135 / 1 122). Sale de los borradores de factura, que los informes no traen. Se cumple internamente que `facturas_procesadas = facturas_validadas + facturas_con_error`.
- Las devoluciones del negocio (4 802 / 4 957 / 4 406 / 4 080), porque las aporta el cliente.

## 9. Estado de los cambios en la capa analítica (18/12)

| Tema | Estado |
|---|---|
| `fact_carta.es_error_vigente` | En el job de Glue y en el SQL de referencia. En la partición del 18/12 da 0, porque ya no hay cartas activas con error |
| Facturas con error vigentes | `fact_factura_draft.es_error_vigente` = `solo_error` sin factura en `invoices` y con carta activa. Da 19 claves y 18 facturas, contra 3 988 de la medida actual. De las 3 939 claves en cartas activas, 3 917 ya existen en `invoices` (se recuperaron en un reproceso). Otras 356 claves son de cartas desactivadas |
| `fact_caso_devolucion.es_asignado` | `fecha_asignacion` con valor. En el 18/12: 3 540 casos, 3 521 activos (2 773 completados, 23 en curso, 515 pendientes y 210 sin asignar, que son los que volvieron a "pendiente de asignar") |
| Medidas de Power BI | Pendiente crear `Facturas con error vigentes`, `Cartas con error vigentes` y `Casos asignados`, y refrescar el modelo. Las definiciones están en `DISENO.md` |
| Zona horaria | Pendiente. El job fija Spark en UTC (`pipeline.py`), así que `fecha_devolucion` es la fecha UTC y no la de Lima. Mueve unos cientos de casos entre semanas y meses |

## Preguntas abiertas para el cliente

1. Las "asignadas" del portal (3 000), ¿excluyen algo (reingresos, duplicados, fuera de fecha)? ¿Pueden compartir la consulta de la tarjeta? Con la regla confirmada salen 3 379 casos.
2. Hay 174 casos de tipo médico que figuran asignados en el flujo administrativo y volvieron a "pendiente de asignar". ¿Es un cambio de tipo de devolución?
3. ¿Los cierres del 10/12 (1 394 casos con `updated_at` de ese día) fueron una carga masiva?
4. Las cifras del negocio (4 802, 4 957, 4 406 y 4 080), ¿son por mes calendario o por semana?
5. De las 125 cartas `SUCCESS` que quedaron en `S3_UPLOAD`, ¿alguna debería haberse procesado?
6. En el Resumen, ¿las filas "Total cartas recibidas", "Cartas con error" y "Cartas procesadas" apuntan a la columna del mes correcto?
7. "Cartas procesadas" del Excel incluye las cartas con error, y "Total cartas recibidas" las suma otra vez. ¿Es intencional?
8. ¿Qué regla usa "Casos gestionados"? Los informes dan 370 / 808 / 836 / 637 completados y el Excel 371 / 816 / 839 / 646.
9. Las 86 cartas con error activas del 11/12 ya no están activas el 18/12. ¿Hubo una corrección o limpieza masiva?
10. ¿Las fechas del portal y del Excel están en hora de Lima? Es lo que cuadra con los informes.
## Siguientes pasos sugeridos

1. Crear la medida `Cartas con error vigentes` en Power BI y usarla en la hoja de resumen.
2. Recalcular el Excel con periodos por mes calendario y arreglar las filas desplazadas del Resumen.
3. Crear en Power BI la medida de "Casos asignados" basada en `es_asignado` (que sale de `assignment_date`) y validarla contra el portal.
4. Crear la medida `Facturas con error vigentes` y ponerla en la tarjeta de errores en lugar de `Facturas con error (únicas)`.
5. Corregir las filas de cartas del Resumen (columnas corridas y errores contados dos veces), el "monto gestionado" y el 20 % de agosto.
6. Decidir si el job convierte las fechas a hora de Lima y, después, comparar el Resumen con la data de `Tablas_prd` mes por mes.
