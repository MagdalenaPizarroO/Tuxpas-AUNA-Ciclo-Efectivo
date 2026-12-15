# Capa analítica de Devoluciones

Modelo estrella que pre-procesa la data raw del Portal de devoluciones para consumirla desde Power BI. Plan completo en `PLAN.md`. Decisiones abiertas en `PENDIENTES.md`.

## Estructura

```
capa_analitica/
  PLAN.md            plan aprobado
  DISENO.md          diseño final: modelo, diccionario, mapeo indicador-medida, guía de Glue
  PENDIENTES.md      decisiones por definir con el cliente y tareas del equipo
  validacion_indicadores.md / .sql   conciliación de los 39 indicadores
  staging/           bloque de CTEs stg_* (se copia al inicio de cada query)
  dim/               una dimensión por archivo .sql autocontenido
  fact/              una tabla de hechos por archivo .sql autocontenido
```

## Reglas de trabajo (fase Athena)

1. **Solo CTEs.** No hay permisos para crear tablas ni vistas. No usar `CREATE TABLE`, `CTAS` ni `CREATE VIEW`.
2. **Un archivo `.sql` por tabla**, autocontenido: corre tal cual en Athena. Si necesita una dimensión u otro stg_*, la incluye como CTE.
3. **Se acepta repetir código.** El bloque `staging/stg_bloque_estandar.sql` se copia al inicio de cada query y se eliminan los `stg_*` que no se usan. PySpark resolverá la repetición.
4. **Todas las lecturas filtran las 4 particiones** (`partition_0` a `partition_3`).
5. **Sin datos personales.** No se leen nombres de personas, correos, asuntos ni ARN de blueprints. De usuarios solo se usa `user_name`.

## Partición y fecha de corte

- Partición fija por ahora: `2026 / 11 / 19 / run_06`. Está escrita como literal en cada `stg_*`, para que Athena pode particiones.
- `fecha_corte` se define en la CTE `params` (hoy `2026-11-19`). Todo cálculo relativo (antigüedad, rangos) usa `fecha_corte`, nunca `CURRENT_DATE`.
- Para cambiar de partición: buscar y reemplazar `'2026'`, `'11'`, `'19'`, `'run_06'` y la fecha de `params`.

## Convenciones de nombres

| Elemento | Convención | Ejemplo |
|---|---|---|
| Tablas | `dim_` o `fact_`, snake_case, español | `fact_caso_devolucion` |
| Staging | `stg_` + nombre de la tabla raw | `stg_invoice_cases` |
| Llaves | `id_` + entidad, tipo VARCHAR | `id_caso`, `id_invoice` |
| Fechas | `fecha_` (DATE) | `fecha_carta` |
| Timestamps | `ts_` (TIMESTAMP) | `ts_completado` |
| Banderas | `es_` o `tiene_` (BOOLEAN) | `es_activo`, `tiene_importe` |
| Importes | `monto` (DOUBLE, soles) | `monto` |
| Usuarios | llave `user_name_norm` = `lower(trim(user_name))` | `jcumpa` |

Casts: `TRY_CAST` siempre, para que un dato inválido dé NULL y no rompa el query.

## Staging disponible (`staging/stg_bloque_estandar.sql`)

| CTE | Tabla raw | Filas esperadas |
|---|---|---|
| `params` | n/a | 1 (`fecha_corte`) |
| `stg_invoice_cases` | `invoice_cases` | 20,230 (19,819 activos) |
| `stg_invoices` | `invoices` | 18,820 |
| `stg_return_letters` | `return_letters` | 9,228 |
| `stg_case_history` | `case_history` | 7,898 |
| `stg_workflow_states` | `workflow_states` | 8 |
| `stg_reason_types` | `reason_types` | 2 |
| `stg_insurance_companies` | `insurance_companies` | 16 |
| `stg_insurance_blueprints` | `insurance_blueprints` | 16 |
| `stg_sites` | `sites` | 7 |
| `stg_temp_users` | `temp_users` | 70 |
| `stg_invoice_drafts` | `invoice_drafts` | 14,547 |

Diferencias de nombres respecto de los queries de `indicadores/`: `fecha_caso` pasa a `ts_caso` (es TIMESTAMP), `es_activo` ya no se filtra en el staging (el filtro `status = true` se aplica en las medidas), `activa` pasa a `es_activa`.

Validación: ejecutar `staging/validacion_staging.sql` completo en Athena. Devuelve una fila por tabla con `OK` o `REVISAR`. Si se cambia el bloque estándar, regenerar ese archivo (es el bloque más el query de conteos).

## Equivalencia con PySpark (Glue)

| Athena (fase actual) | Glue ETL (fase madura) |
|---|---|
| Literales de partición en cada `stg_*` | Parámetros del job (`--partition_0` a `--partition_3`), aplicados como filtro de lectura |
| CTE `params.fecha_corte` | Se calcula desde los parámetros de partición |
| Bloque `stg_*` copiado en cada query | Un módulo de staging compartido: cada tabla raw se lee y se castea una vez |
| Dimensiones como CTEs dentro de cada fact | Cada dimensión se escribe como tabla en S3 y los facts la leen |
| `TRY_CAST(... AS ...)` | `col.cast(...)` (devuelve NULL si el valor es inválido) |
| `count_if(cond)` | `F.sum(F.when(cond, 1).otherwise(0))` |
| `date_diff('day', a, b)` | `F.datediff(b, a)` |
| `date_trunc('month', x)` / `date_format(x, '%Y-%m')` | `F.date_trunc('month', x)` / `F.date_format(x, 'yyyy-MM')` |
| `regexp_extract(x, patrón, 1)` | `F.regexp_extract(x, patrón, 1)` |
| `GROUP BY ROLLUP` | No se usa en la capa. Los totales los calcula Power BI |
| Resultado de cada query | Tabla en S3 (Parquet), sobrescrita en cada corrida (full refresh) |

## Dimensiones de catálogo (`dim/`)

| Archivo | Grano | Llave de unión | Columnas de negocio |
|---|---|---|---|
| `dim_estado_flujo.sql` | 1 por estado del flujo (8) | `id_estado` | `estado_portal`, `estado_negocio` (filtro 0.6), `rol`, `segmento`, `orden_segmento`, `es_final`, `es_inicial` |
| `dim_aseguradora.sql` | 1 por aseguradora (16) | `id_insurance_company` | `aseguradora`, `codigo_aseguradora`, `plazo_dias` |
| `dim_sede.sql` | 1 por sede (7) | `id_site` | `sede`, `codigo_sede` |
| `dim_sede_omni.sql` | 1 por sede de OMNI (12 y "(sin dato)") | `id_sede_omni` | `sede_omni`, `id_site`, `sede` (filtro 0.2) |
| `dim_tipo_devolucion.sql` | 1 por tipo (2) | `id_reason_type` | `tipo_devolucion`, `codigo_tipo_devolucion` |
| `dim_canal.sql` | 1 por canal de la carta | `codigo_canal` (`MAIL`, `DRIVE`) | `canal_origen`, `orden` |
| `dim_observacion.sql` | 1 por observación del caso | `codigo_observacion` | `observacion`, `orden` |
| `dim_tipo_atencion.sql` | 1 por tipo de atención | `tipo_atencion` | `orden` |
| `dim_estado_sap.sql` | 1 por estado SAP | `estado_sap` | `orden` |
| `dim_fecha.sql` | 1 por día calendario (2026-01-01 a 2026-12-31, 365 días) | `fecha` | `anio`, `trimestre`, `mes_nombre`, `anio_mes`, `anio_mes_orden`, `dia_semana_nombre`, `es_fecha_corte`, `es_futuro`, `dias_desde_corte`, `meses_desde_corte` |
| `dim_usuario.sql` | 1 por usuario (70) más la fila `0 = (sin asignar)` | `id_usuario` (casos) y `user_name_norm` (eventos) | `perfiles`, `es_exe_admin`, `es_supervisor`, `es_builder`, `es_auditor`, `n_perfiles`, `perfil_principal` |

Reglas de valores vacíos (los facts deben aplicar la misma expresión para unir):
- Tipo de atención: `COALESCE(NULLIF(TRIM(omni_attention_type), ''), '(sin dato)')`.
- Estado SAP: `COALESCE(NULLIF(TRIM(omni_last_invoice_status), ''), '(vacío)')`.
- Canal y observación: `COALESCE(NULLIF(TRIM(x), ''), '(sin dato)')`.

`dim_canal`, `dim_observacion`, `dim_tipo_atencion` y `dim_estado_sap` salen de los valores distintos de los datos. Un valor nuevo aparece solo, con su código como etiqueta y al final del orden.

Validación: `dim/validacion_dimensiones.sql` es un archivo generado (bloque de staging + las 8 dimensiones como CTEs + chequeos). Si se cambia una dimensión, hay que regenerarlo. Devuelve una fila por verificación con `OK` o `REVISAR`: conteos de filas, segmentos y roles por estado, integridad (ningún caso, factura o carta queda sin dimensión) y los filtros 0.1 a 0.5, 0.8 y 0.9 contra los CSV de `indicadores/`.

Validación de `dim_usuario`: `dim/validacion_dim_usuario.sql` (generado, mismo esquema que el de dimensiones). Los esperados por usuario salen de la extracción de `tablas devoluciones/`, no del CSV de 3.1 (ver PENDIENTES.md #18).

## Tablas de hechos (`fact/`)

| Archivo | Grano | Estado |
|---|---|---|
| `fact_caso_devolucion.sql` | 1 por caso de `invoice_cases`, activo o no (20,230) | Tasks 4 y 6 y revisión de negocio: tiempos, `fecha_corte`, rangos (importe con los 9 rangos del negocio), flags de medidas, `es_reingreso`, `es_duplicado`, `n_asignaciones`, `es_reasignado` e `id_sede_omni`. Sin `reason_text` ni `causal` |
| `fact_caso_evento.sql` | 1 por transición de `case_history` (7,898; 3,036 casos) | Task 5 y revisión de negocio. Llaves: `id_caso`, `from_state_id`, `to_state_id`, `id_usuario` (nulo si el usuario no existe en `temp_users`). Marca asignaciones y reasignaciones para 3.1 y lleva `fecha_devolucion` del caso |
| `fact_carta.sql` | 1 por carta de `return_letters` (9,228; 8,510 activas) | Task 7. Canal, estado de procesamiento, tipo de error, `n_casos`, `tiene_casos` y aseguradora resuelta por blueprint |
| `fact_factura_draft.sql` | 1 por clave carta + `invoice_number` de `invoice_drafts` (14,454; 14,547 drafts) | Task 8. Facturas con error (`solo_error`), importe cuando existe en `invoices` y flag para contar números únicos |

`fact_caso_devolucion` solo guarda llaves y hechos. Los nombres salen de las dimensiones (relaciones en Power BI). Las medidas deben filtrar `es_activo = true`. Detalle de llaves y reglas en el comentario del propio `.sql`.

Validación: `fact/validacion_fact_caso_devolucion.sql` (generado). Compara contra los CSV validados de 1.1, 1.2, 1.4, 1.9, 0.5, 0.8, 0.9 y 0.10, y contra la extracción para 1.5 (su CSV está inflado). También verifica conteos, facturas distintas, monto total, 1.17 y reglas de `fecha_ref_apertura` y `causal`. Los CSV de 0.12, 0.14 y 0.15 no se usan en la Task 4: dependen de `CURRENT_DATE` o de rangos que llegan en la Task 6.

Validación de `fact_caso_evento`: `fact/validacion_fact_caso_evento.sql` (generado). Verifica conteos, eventos por regla, transición y mes, completados por mes (192, 795, 953 y 453), usuarios sin match, que `JCUMPA` y `jcumpa` sumen juntos, y 2,860 asignaciones cuyo usuario coincide con el asignado del caso. Los esperados salen de la extracción de `tablas devoluciones/`. Nota: `stg_case_history` del bloque estándar ahora incluye `id_evento`.

### Task 6: tiempos, rangos, fecha de corte y flags

Columnas nuevas de `fact_caso_devolucion`: `ts_asignado`, `ts_inicio`, `ts_completado` (de `case_history`, lógica de 2.8 y 2.3), `dias_gestion`, `fecha_corte`, `dias_desde_carta`, `dias_desde_apertura`, `rango_antiguedad_carta`, `rango_antiguedad_apertura`, `rango_importe`, `es_completado`, `es_gestionado` y `es_base_adherencia`.

- Todo cálculo relativo usa `fecha_corte` (hoy `2026-11-19`, de la CTE `params`), nunca `CURRENT_DATE`. Power BI puede aplicar filtros de último mes o 3 meses sobre `fecha_devolucion` y `ts_completado`.
- Medidas sugeridas (siempre con `es_activo = true`): adherencia = `COUNT(es_gestionado)` sobre `es_base_adherencia`; % cumplimiento = `COUNT(es_completado) / COUNT(*)`; productividad por ejecutivo = `COUNT(es_completado)` sobre asignadas, con `dim_usuario`.
- Los CSV de 0.12 y 0.14 corresponden a un corte al 2026-11-23 (día de ejecución). La validación los reproduce sumando la diferencia de días al corte de la partición.

Validación: `fact/validacion_fact_caso_devolucion.sql` (generado). Consolida las verificaciones de las Tasks 4 y 6 con los cambios de negocio. `validacion_fact_caso_devolucion_t6.sql` se eliminó.

### Task 7: `fact_carta`

- `id_insurance_company` sale del blueprint de lectura (`return_letters.id_insurance_blueprint` = `insurance_blueprints.blueprint_id`, y `insurance_company_id` es el código de la aseguradora). Si no hay blueprint, se usa el id directo de la carta (solo cartas DRIVE). `origen_aseguradora` registra cuál se usó. 41 cartas quedan sin aseguradora (PENDIENTES.md #22).
- `n_casos` y `tiene_casos` cuentan todos los casos de la carta, como 1.16. Las 778 cartas con error no generan casos.
- Medidas sugeridas: total de cartas = `COUNT(id_carta)` (con `es_activa` para las activas); cartas con error = `COUNT` con `es_error`; cartas procesadas = `es_exitosa` y `tiene_casos`.

Validación: `fact/validacion_fact_carta.sql` (generado). Reproduce 1.12, 1.13 y 1.16 contra los CSV, más conteos (8,325 cartas con casos, 903 sin casos, 125 SUCCESS sin casos), suma de casos (20,230 y 19,819) y la aseguradora por carta.

### Task 8: `fact_factura_draft` (indicadores 1.14 y 1.15)

- Grano: clave carta + `invoice_number`. `solo_error` = al menos un draft ERROR y ningún SUCCESS (7,051 claves). Son las "facturas con error". Incluye las ya recuperadas (existen en `invoices`) y las no recuperadas; `existe_en_invoices` las separa.
- Importe: `MAX(omni_amount)` por `invoice_number`, cruzado tal cual con `invoices`. `tiene_importe = false` en 1,990 de las 7,051: 1,922 no existen en `invoices`, 14 existen sin importe y 54 no tienen número. Estas claves deben verse en el tablero.
- Facturas únicas: 303 números aparecen en más de una carta. Medidas sugeridas, siempre con `solo_error`:
  - Claves con error: `COUNT(clave_draft)`.
  - Facturas con error únicas: `COUNT` con `es_primera_aparicion_numero = true` (6,535).
  - Importe sin duplicar: `SUM(monto)` con `es_primera_aparicion_numero = true` (S/ 12,656,014.33). Sumar por clave da S/ 13,269,134.69, que repite los números de varias cartas.
- Las 54 claves sin número se conservan, no cruzan con `invoices` y nunca son "primera aparición".

Validación: `fact/validacion_fact_factura_draft.sql` (generado, 31 verificaciones). Los esperados salen de la extracción, porque no hay CSV de 1.14 ni de 1.15.

## Task 9: `dim_fecha` y conciliación de indicadores

- `dim/dim_fecha.sql`: calendario que sale de los datos y de `fecha_corte`. Las columnas relativas (`dias_desde_corte`, `meses_desde_corte`, `es_futuro`) permiten a Power BI filtrar último mes o últimos 3 meses. Relaciones sugeridas: activa con `fact_caso_devolucion.fecha_devolucion`; inactivas con `fecha_caso`, la fecha de `ts_completado` y `fact_caso_evento.fecha_evento`.
- `validacion_indicadores.sql` (generado): reescribe 0.6, 0.11, 1.7, 1.8, 1.10, 2.4, 3.1 y 3.2 sobre la capa, y valida `dim_fecha`.
- `validacion_indicadores.md`: tabla de conciliación de los 38 indicadores, con la referencia usada y las diferencias explicadas.
- Se corrigieron en `indicadores/` los SQL de `0.7`, `1.5` y `3.1`: ahora filtran las 4 particiones.

## Revisión de negocio (comentarios en `indicadores/`)

El negocio agregó definiciones en los comentarios de los SQL de `indicadores/` (sin cambiar su lógica). Cambios aplicados en la capa:

- **0.15:** 9 rangos de importe sobre `omni_amount` (hasta 250, 250 a 500, 500 a 1,000, 1,000 a 5,000, 5,000 a 10,000, 10,000 a 20,000, 20,000 a 30,000, 30,000 a 50,000 y más de 50,000).
- **1.3:** el ranking por causal queda fuera hasta que el Portal agregue un campo. Se quitaron `reason_text` y `causal` del staging y del hecho.
- **Fecha de los filtros:** siempre `return_letters.created_at` (`fecha_devolucion`). 2.7 y 2.8 ahora usan el mes de llegada de la carta. `fact_caso_evento` lleva `fecha_devolucion`.
- **0.14:** los rangos se miden contra la fecha de corte de la partición.
- **1.11:** la adherencia incluye administrativos y médicos (`es_base_adherencia` = dentro de fecha). La vista administrativa sigue disponible filtrando por tipo.
- **0.9 y 1.7:** `es_reingreso` y `es_duplicado` para filtrar río abajo.
- **0.6:** `dim_estado_flujo.estado_negocio` (por ejemplo, "Ejecutivo pendiente de asignar").
- **0.2:** `dim_sede_omni` con las 12 sedes de `invoices.omni_head_quarter`. `dim_sede` se mantiene para 1.9.
- **3.1:** "Asignadas" cuenta eventos de asignación (`fact_caso_evento.es_asignacion`), con `es_reasignacion` y `es_asignacion_vigente`.
- **2.1:** indicador nuevo, igual a 1.1.

Se regeneraron todos los `validacion_*.sql` que embeben tablas modificadas: staging, dimensiones, `fact_caso_devolucion`, `fact_caso_evento` e indicadores. `validacion_dim_usuario.sql`, `validacion_fact_carta.sql` y `validacion_fact_factura_draft.sql` no cambian.
