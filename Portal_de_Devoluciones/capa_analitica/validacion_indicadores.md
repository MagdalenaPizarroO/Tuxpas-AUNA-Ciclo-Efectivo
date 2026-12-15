# Conciliación de indicadores contra la capa analítica

Cada indicador de `indicadores/` se reescribió como una verificación que usa solo tablas de la capa analítica (`dim/` y `fact/`), y se comparó con el `.csv` validado en Athena. Cuando el CSV no sirve como referencia (inflado o sin archivo), el esperado sale de la extracción de `tablas devoluciones/`, que reproduce los CSV buenos (mismo monto total de 42,644,407.27, mismas 18,556 facturas y mismo importe de 1.17).

Fuente de cada verificación: archivo `validacion_*.sql` indicado, ejecutado completo en Athena. Estado: **OK** = todas sus filas devolvieron `OK` en Athena. **Pendiente** = el archivo está generado y falta ejecutarlo.

Todos los archivos de validación se ejecutaron en Athena y devolvieron OK en todas sus filas. Para alidacion_indicadores.sql hubo una primera ejecución con 4 filas en REVISAR: 2 por un error de los esperados de 3.1 (un carácter de más en mendozao) y 2 por un defecto de dim_fecha, cuya columna echa salía como timestamp. Se corrigieron (CAST(t.d AS DATE)) y la segunda ejecución quedó completa en OK.

> **Revisión de negocio (pendiente de validar en Athena).** El negocio agregó definiciones en los comentarios de `indicadores/`. Cambiaron 0.2, 0.6, 0.15, 1.3, 1.11, 2.7, 2.8 y 3.1, y se agregó 2.1. Los `validacion_*.sql` regenerados usan, para lo que cambió, esperados calculados desde la extracción. La tabla de abajo refleja el estado anterior hasta que se ejecuten los nuevos archivos:
>
> | Indicador | Cambio | Nueva referencia |
> |---|---|---|
> | 0.2 Sede | 12 sedes de OMNI (`dim_sede_omni`) | Extracción |
> | 0.6 Estado de facturación | Etiqueta `estado_negocio` | Extracción (además del CSV por `estado_portal`) |
> | 0.15 Importe reclamado | 9 rangos del negocio | Extracción |
> | 1.3 Ranking por causal | Fuera de alcance | No aplica |
> | 1.11 Adherencia operativa | Administrativos y médicos | CSV para administrativos; extracción para general y por tipo |
> | 2.1 Total devoluciones | Nuevo, igual a 1.1 | Extracción |
> | 2.7 Duración por mes | Mes de llegada de la carta (antes mes de cierre) | Extracción |
> | 2.8 Casos abiertos | Entrada por llegada de la carta (antes creación del caso) | Extracción |
> | 3.1 Por ejecutivo | Asignadas por evento, con reasignaciones | Extracción |
## Resumen

| Indicador | Capa que lo cubre | Referencia | Validado en | Estado |
|---|---|---|---|---|
| 0.1 Aseguradora | `fact_caso_devolucion` + `dim_aseguradora` | CSV | `dim/validacion_dimensiones.sql` | OK |
| 0.2 Sede | `fact_caso_devolucion` + `dim_sede` | CSV | `dim/validacion_dimensiones.sql` | OK |
| 0.3 Tipo de devolución | `fact_caso_devolucion` + `dim_tipo_devolucion` | CSV | `dim/validacion_dimensiones.sql` | OK |
| 0.4 Tipo de atención | `fact_caso_devolucion` + `dim_tipo_atencion` | CSV | `dim/validacion_dimensiones.sql` | OK |
| 0.5 Canal de origen | `fact_caso_devolucion` + `dim_canal` | CSV | `dim/validacion_dimensiones.sql` | OK |
| 0.6 Estado de facturación (estado del portal) | `fact_caso_devolucion` + `dim_estado_flujo` | CSV | `validacion_indicadores.sql` | OK |
| 0.7 Fecha desde y hasta | `fact_caso_devolucion.fecha_devolucion` | CSV | `fact/validacion_fact_caso_devolucion_t6.sql` | OK |
| 0.8 Estado SAP | `fact_caso_devolucion` + `dim_estado_sap` | CSV | `dim/validacion_dimensiones.sql` | OK |
| 0.9 Observación | `fact_caso_devolucion` + `dim_observacion` | CSV | `dim/validacion_dimensiones.sql` | OK |
| 0.10 Control de fecha | `fact_caso_devolucion.fuera_de_fecha` | CSV (casos y sin fecha de recepción) | `fact/validacion_fact_caso_devolucion.sql` | OK (ver nota 1) |
| 0.11 Buscador por | `fact_caso_devolucion.invoice_number_normalized`, `omni_encounter` | CSV | `validacion_indicadores.sql` | OK |
| 0.12 Fecha de recepción de devolución | `rango_antiguedad_carta`, `dias_desde_carta` | CSV al corte 2026-11-23 | `fact/validacion_fact_caso_devolucion_t6.sql` | OK (ver nota 2) |
| 0.14 Fecha de apertura | `rango_antiguedad_apertura`, `fecha_ref_apertura` | CSV al corte 2026-11-23 | `fact/validacion_fact_caso_devolucion_t6.sql` | OK (ver notas 2 y 3) |
| 0.15 Importe reclamado | `rango_importe` | CSV (solo casos, ver nota 4) | `fact/validacion_fact_caso_devolucion_t6.sql` | OK |
| 1.1 Total de devoluciones | `fact_caso_devolucion` + `dim_estado_flujo` | CSV | `fact/validacion_fact_caso_devolucion.sql` | OK |
| 1.2 Devoluciones por aseguradora | `fact_caso_devolucion` + `dim_aseguradora` | CSV | `fact/validacion_fact_caso_devolucion.sql` | OK |
| 1.3 Ranking por causal | `fact_caso_devolucion.causal` | Sin CSV (ver nota 5) | `fact/validacion_fact_caso_devolucion.sql` | Parcial |
| 1.4 Por tipo de devolución | `fact_caso_devolucion` + `dim_tipo_devolucion` | CSV | `fact/validacion_fact_caso_devolucion.sql` | OK |
| 1.5 Por tipo de atención | `fact_caso_devolucion` + `dim_tipo_atencion` | Extracción (CSV inflado, ver nota 6) | `fact/validacion_fact_caso_devolucion.sql` | OK |
| 1.6 Por canal de origen | `fact_caso_devolucion` + `dim_canal` | CSV (solo casos, ver nota 4) | `fact/validacion_fact_caso_devolucion.sql` | OK |
| 1.7 Facturas devueltas por mes | `fact_caso_devolucion.fecha_devolucion` | CSV | `validacion_indicadores.sql` | OK |
| 1.8 Monto devuelto por periodo | `fact_caso_devolucion.monto` | CSV | `validacion_indicadores.sql` | OK |
| 1.9 Monto devuelto por sede | `fact_caso_devolucion` + `dim_sede` | CSV | `fact/validacion_fact_caso_devolucion.sql` | OK |
| 1.10 Ranking de aseguradoras | `fact_caso_devolucion` + `dim_aseguradora` | CSV | `validacion_indicadores.sql` | OK |
| 1.11 Adherencia operativa | `es_base_adherencia`, `es_gestionado` | CSV | `fact/validacion_fact_caso_devolucion_t6.sql` | OK |
| 1.12 Total de cartas | `fact_carta` | CSV | `fact/validacion_fact_carta.sql` | OK |
| 1.13 Cartas con error | `fact_carta.tipo_error` | CSV | `fact/validacion_fact_carta.sql` | OK |
| 1.14 Facturas con errores | `fact_factura_draft.solo_error` | Extracción (el query estaba vacío) | `fact/validacion_fact_factura_draft.sql` | OK |
| 1.15 Importe facturas con error | `fact_factura_draft.monto`, `tiene_importe` | Extracción (sin CSV) | `fact/validacion_fact_factura_draft.sql` | OK |
| 1.16 Cartas procesadas | `fact_carta.es_exitosa`, `tiene_casos` | CSV | `fact/validacion_fact_carta.sql` | OK |
| 1.17 Facturas procesadas | `fact_caso_devolucion.tiene_datos_omni` | CSV | `fact/validacion_fact_caso_devolucion.sql` | OK |
| 2.2 % Cumplimiento | `es_completado` + `dim_estado_flujo` | CSV | `fact/validacion_fact_caso_devolucion_t6.sql` | OK |
| 2.3 Duración promedio | `dias_gestion`, `ts_completado` | CSV | `fact/validacion_fact_caso_devolucion_t6.sql` | OK |
| 2.4 Devoluciones en Armador (por rol) | `fact_caso_devolucion` + `dim_estado_flujo.rol` | CSV | `validacion_indicadores.sql` | OK |
| 2.7 Duración promedio por mes de cierre | `dias_gestion`, `ts_completado` | CSV | `fact/validacion_fact_caso_devolucion_t6.sql` | OK |
| 2.8 Evolución de casos abiertos | `ts_asignado`, `ts_inicio`, `ts_completado`, `ts_caso` | CSV | `fact/validacion_fact_caso_devolucion_t6.sql` | OK |
| 3.1 Devoluciones por ejecutivo | `fact_caso_devolucion` + `dim_usuario` | Extracción (CSV inflado, ver nota 6) | `validacion_indicadores.sql` | OK |
| 3.2 Devoluciones por rol (perfil) | `fact_caso_devolucion` + `dim_usuario` | Extracción (sin CSV) | `validacion_indicadores.sql` | OK |

`dim_fecha` (Task 9) se valida en `validacion_indicadores.sql`: 365 días sin huecos, fecha de corte única y cobertura de todas las fechas de los hechos.

## Notas y diferencias explicadas

1. **0.10:** el query original devuelve además `regla_indica_fuera` (cuántos casos cumplen `fecha_carta - fecha_recepcion > plazo`). Es un diagnóstico de la regla de `is_out_of_date`, no un indicador del tablero. No se migra a la capa. La bandera `fuera_de_fecha` viene de `invoice_cases.is_out_of_date`.
2. **0.12 y 0.14:** dependen de `CURRENT_DATE`. Los CSV actuales corresponden a un corte al 2026-11-23. La capa usa `fecha_corte` = 2026-11-19, así que los conteos de la capa son otros (carta <= 30 días: 3,868; apertura <= 180 días: 11,828). La validación reproduce los CSV sumando la diferencia de días al corte (PENDIENTES #20).
3. **0.14:** el query original dejaba los 37 casos sin fecha de apertura en "> 180 días". La capa los separa como "(sin fecha)" (PENDIENTES #21).
4. **0.15 y 1.6:** los montos del CSV vienen con separadores de miles mezclados, así que solo se comparan los casos (PENDIENTES #19).
5. **1.3:** no existe CSV. Se verificó que el regex de causal numérico reproduce los mismos 3,880 casos y 103 causales de la extracción. El ranking final se arma en Power BI sobre `causal`.
6. **1.5 y 3.1:** sus CSV estaban inflados porque los queries no filtraban `partition_3` (1.5 sumaba 79,341 casos frente a 19,819; 3.1 mostraba a `jcumpa` con 5,568 casos frente a 334). En esta tarea se corrigieron los SQL de `0.7`, `1.5` y `3.1` agregando `partition_3 = 'run_06'`. Los CSV de 1.5 y 3.1 deben volver a exportarse (PENDIENTES #18 y #19).
7. **Casos por fecha de devolución:** 1.7, 1.8 y 1.11 agrupan por el mes de `return_letters.created_at` (`fecha_devolucion`), no por la fecha de creación del caso.
