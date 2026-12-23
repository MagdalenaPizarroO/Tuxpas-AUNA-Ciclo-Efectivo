# Reunión con el cliente: migración del tablero "4. Devoluciones" a AWS

Fecha: \_**\_ / \_\_** / 2026 Asistentes: **********************\_\_**********************

**Dónde estamos.** El tablero migrado ya lee de AWS (esquema `auna-dl-prd-analytics-portaldev`) y conserva su lógica: no se cambió ningún cálculo. Las cuatro tablas de origen (`1_Devo_Fisicas`, `2_Devo_Digitales`, `3_Envio_AMedica`, `5_CI_Devoluciones`) y `data_encuentros_devo` salen de AWS. Comparado con producción, los totales coinciden; las diferencias que quedan se explican abajo.

Detalle completo: `migracion_tablero_devoluciones.md` (sección "Pendientes con el cliente").

---

## A. Decisiones que necesitamos del cliente

| #   | Tema                                                     | Qué se observó                                                                                                                                                                                                                                                                                                                                                                                                                   | Qué se pregunta                                                                    | Decisión del cliente |
| --- | -------------------------------------------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ---------------------------------------------------------------------------------- | -------------------- |
| 1   | Zona horaria de las fechas                               | El portal guarda las fechas en UTC y el tablero de producción las muestra en hora de Perú. Coinciden en el 79.7% de los casos, y en el 99.8% al restar 5 horas. Los cortes por día pueden diferir en un día                                                                                                                                                                                                                      | ¿Qué fecha se usa: UTC o hora de Perú?                                             | debemos utilizar la hora de peru. Que la capa analytics haga el ajuste a UTC-5 por favor|
| 3   | Filtros de la página 1 que no filtran                    | Seis visuales filtran `Estado_SAP = DEVUELTO` y `Estado_Enc` sobre una tabla sin relación con la cartera, así que no cambian ningún número (`Importe_CI` 111,382,965.07 y `Encuentros_CI` 118,891, con y sin filtro). Se replican tal cual                                                                                                                                                                                       | ¿Se quita el filtro o debe funcionar de verdad? (si funciona, los números cambian) | cliente va a revisar nuevamente el tablero para validar si esos filtros van o se pueden quitar; por ahora no nos preocupamos|
| 4   | Archivo de auditoría médica                              | PRD lee `BASE_GENERAL.csv`; AWS lee la hoja `BASE GENERAL` del xlsx. Mismo contenido (69,003 de 69,016 filas idénticas). El CSV trae el importe redondeado a 2 decimales; el xlsx, el valor completo                                                                                                                                                                                                                             | ¿Qué archivo se subirá al SFTP: CSV o xlsx? (con CSV hay que cambiar la ingesta)   |  van a subir el CSV por lo que debemos actualizar la ingesta|
| 5   | Devoluciones digitales: portal o Excel                   | Coinciden en la gran mayoría, pero hay casos con diferencias importantes: 7 encuentros con tipo de devolución distinto (Médico/Administrativo), 1,374 con `Estado_SAP` distinto, 177 con fecha de recepción de factura distinta (el portal trae una posterior en 151 de 152), y 107 encuentros solo en el Excel (casi todos de diciembre). Archivo para revisar en el portal: `diferencias_2_devo_digitales_portal_vs_excel.csv` | ¿Qué fuente tiene el dato correcto? ¿Se acepta el portal como fuente?              |  tendremos una reunión el lunes, ahi validaremos en el origen cuál es el dato correcto; por ahora seguimos como está|
| 7   | Reglas del tablero que parecen errores                   | Se replican tal cual (por ejemplo, un importe de la hoja física que viene como fecha se convierte en año + mes/100; etiquetas de rangos repetidas o saltadas). Lista en `Hallazgos_Tablero_PRD.md` §10.3                                                                                                                                                                                                                         | ¿Se mantienen o se corrigen? (corregir cambia las cifras históricas)               |   mantener lógica original por ahora;|
| 9   | `data_encuentros_devo` (segmentador "Tipo de Mecanismo") | El tablero del 22-dic sigue usándola. En AWS se reconstruye como `fact_encuentros_devo`. Idéntica al sandbox en tipo de episodio, fechas e importe; el estado SAP difiere en 0.8% de las llaves (SAP más reciente en AWS) y 1 mecanismo. La lista de encuentros sale de `fact_devolucion_fisico_digital` en lugar del CSV manual                                                                                                 | ¿Aceptan el estado SAP más reciente y que se elimine el CSV manual?                |  vamos a seguir utilizando nuestra fact y no se compartirá el csv por SFTP|

---

## B. Para informar (sin decisión)

| #   | Tema                         | Resultado                                                                                                                                                                  |
| --- | ---------------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| 2   | `data_encuentros_devo`       | Resuelto: ya se construye en AWS (`fact_encuentros_devo`) y alimenta `Tipo_episodio`, `Estado_SAP`, `Fecha_Data`, `Fecha_Data_Cierre`, `Fecha_Dev_SAP` y `Tipo_mencanismo` |
| 6   | Unión de físicas y digitales | `fact_devolucion_fisico_digital` ya trae la unión calculada con Spark. Hoy el tablero sigue haciendo la unión en Power BI; migrar a esa tabla es una tarea posterior       |
| 8   | Estado SAP de la cartera     | `data_encuentros_ci` (sandbox) contra el SAP de producción de AWS: sin diferencias en las 118,891 filas (8,670 con `EST_RECIBIDO` y 8,606 con `EST_DEVUELTO`)              |

**Otros hechos útiles**

- Casos del Excel que no están en el portal: 110, con importe 274,849.33 (108 son de diciembre). Parece que la carga del portal en stage es más antigua que el Excel; se actualiza antes de la entrega final.
- Dos encuentros digitales cambian de Administrativo (Excel) a Médico (portal) en la página 1: `01-0F770-0681587-29107882` ($803.83) y `01-0F774-0394321-29538296` ($698.43). El total no cambia.
- Datos de pacientes: solo llega a AWS `datos_paciente` de `3_Envio_AMedica`, porque lo muestran dos tablas de la página 2.

---

## C. Acuerdos y próximos pasos

| #   | Acuerdo / tarea | Responsable | Fecha |
| --- | --------------- | ----------- | ----- |
|     |                 |             |       |
|     |                 |             |       |
|     |                 |             |       |
|     |                 |             |       |
|     |                 |             |       |

## D. Notas de la reunión
