# Diseño de la capa analítica de Devoluciones

Documento único de diseño para el equipo y el cliente. Cubre el modelo, el diccionario de columnas, el mapeo de los 39 indicadores a tablas y medidas de Power BI, y la guía para implementarlo en Glue (PySpark).

Documentos relacionados: `PLAN.md` (plan aprobado), `README.md` (convenciones y estructura), `PENDIENTES.md` (decisiones abiertas), `validacion_indicadores.md` (conciliación de indicadores).

Estado: el SQL de todas las tablas está escrito y validado en Athena. Falta la implementación en Glue y la conexión con Power BI.

## 1. Alcance y principios

- **Objetivo:** pre-procesar la data raw del Portal de devoluciones (joins, filtros comunes, reglas de negocio) para que Power BI solo haga cálculos simples.
- **Modelo:** estrella. 4 tablas de hechos y 11 dimensiones.
- **Carga:** completa en cada corrida (full refresh), sin históricos. Cada corrida lee toda la data del portal.
- **Partición:** se lee una sola partición de la raw. Hoy está fija en `2026 / 11 / 19 / run_06`. Todas las lecturas filtran las 4 particiones.
- **Fecha de corte:** `fecha_corte` = fecha de la partición (`2026-11-19`). Todo cálculo relativo (antigüedad, rangos) usa `fecha_corte`, nunca la fecha de hoy (confirmado por el negocio en 0.14).
- **Fecha de los filtros:** todos los filtros y ejes de fecha usan la llegada de la carta al portal (`return_letters.created_at`, columna `fecha_devolucion`). Confirmado por el negocio en 0.7, 1.7, 2.3 y 2.7.
- **Casos desactivados:** `fact_caso_devolucion` incluye todos los casos (20,230). Las medidas filtran `es_activo = true` (19,819).
- **Privacidad:** no se leen nombres de personas, correos, asuntos ni ARN. De usuarios solo `user_name`.
- **Fase actual (Athena):** sin permisos para crear tablas ni vistas. Cada tabla es un `.sql` autocontenido con CTEs. Se acepta repetir código. PySpark lo resuelve.

## 2. Modelo

```mermaid
erDiagram
  fact_caso_devolucion }o--|| dim_estado_flujo : current_state_id
  fact_caso_devolucion }o--|| dim_tipo_devolucion : id_reason_type
  fact_caso_devolucion }o--|| dim_aseguradora : id_insurance_company
  fact_caso_devolucion }o--|| dim_sede : id_site
  fact_caso_devolucion }o--|| dim_sede_omni : id_sede_omni
  fact_caso_devolucion }o--|| dim_usuario : id_usuario_asignado
  fact_caso_devolucion }o--|| dim_canal : codigo_canal
  fact_caso_devolucion }o--|| dim_observacion : codigo_observacion
  fact_caso_devolucion }o--|| dim_tipo_atencion : tipo_atencion
  fact_caso_devolucion }o--|| dim_estado_sap : estado_sap
  fact_caso_devolucion }o--|| dim_fecha : fecha_devolucion
  fact_caso_evento }o--|| fact_caso_devolucion : id_caso
  fact_caso_evento }o--|| dim_estado_flujo : to_state_id
  fact_caso_evento }o--|| dim_usuario : id_usuario
  fact_caso_evento }o--|| dim_fecha : fecha_devolucion
  fact_carta }o--|| dim_canal : codigo_canal
  fact_carta }o--|| dim_aseguradora : id_insurance_company
  fact_carta }o--|| dim_fecha : fecha_devolucion
  fact_factura_draft }o--|| fact_carta : id_carta
  fact_factura_draft }o--|| dim_sede : id_site
  fact_factura_draft }o--|| dim_aseguradora : id_insurance_company
  fact_factura_draft }o--|| dim_tipo_devolucion : id_reason_type
  fact_factura_draft }o--|| dim_fecha : fecha_devolucion
```

### Tablas, fuente y grano

| Tabla | Fuente raw | Grano | Filas hoy |
|---|---|---|---|
| `fact_caso_devolucion` | `invoice_cases`, `invoices`, `return_letters`, `case_history`, `workflow_states` | 1 por caso, activo o no | 20,230 (19,819 activos) |
| `fact_caso_evento` | `case_history`, `invoice_cases`, `invoices`, `return_letters`, `workflow_states`, `temp_users` | 1 por transición de estado | 7,898 |
| `fact_carta` | `return_letters`, `invoice_cases`, `insurance_blueprints`, `insurance_companies` | 1 por carta | 9,228 (8,510 activas) |
| `fact_factura_draft` | `invoice_drafts`, `invoices`, `return_letters` | 1 por clave carta + `invoice_number` | 14,454 |
| `dim_estado_flujo` | `workflow_states` | 1 por estado | 8 |
| `dim_aseguradora` | `insurance_companies` | 1 por aseguradora | 16 |
| `dim_sede` | `sites` | 1 por sede (1.9) | 7 |
| `dim_sede_omni` | `invoices.omni_head_quarter`, `sites` | 1 por sede de OMNI (filtro 0.2) | 13 (12 sedes y sin dato) |
| `dim_tipo_devolucion` | `reason_types` | 1 por tipo | 2 |
| `dim_usuario` | `temp_users` | 1 por usuario, más la fila `0 = (sin asignar)` | 70 |
| `dim_canal` | valores de `return_letters.source` | 1 por canal | 2 |
| `dim_observacion` | valores de `invoice_cases.observation` | 1 por observación | 4 |
| `dim_tipo_atencion` | valores de `invoices.omni_attention_type` | 1 por tipo | 4 |
| `dim_estado_sap` | valores de `invoices.omni_last_invoice_status` | 1 por estado | 5 |
| `dim_fecha` | sin tabla (calendario) | 1 por día | 365 |

Archivos: `dim/dim_*.sql` y `fact/fact_*.sql`. Cada uno tiene en su encabezado las reglas de negocio y las llaves.

## 3. Diccionario de columnas

Tipos: `VARCHAR`, `BOOLEAN`, `DATE`, `TIMESTAMP`, `BIGINT`, `DOUBLE`. Las llaves son siempre `VARCHAR`.

### 3.1 `fact_caso_devolucion`

| Columna | Tipo | Descripción |
|---|---|---|
| `id_caso` | VARCHAR | Llave del caso (`invoice_cases.id`) |
| `id_invoice` | VARCHAR | Factura del caso. Una factura puede tener varios casos |
| `id_return_letter` | VARCHAR | Carta del caso (`fact_carta.id_carta`) |
| `id_reason_type` | VARCHAR | Tipo de devolución (1 Médico, 2 Administrativo) |
| `current_state_id` | VARCHAR | Estado actual en el portal (`dim_estado_flujo.id_estado`) |
| `id_usuario_asignado` | VARCHAR | Usuario asignado (`dim_usuario.id_usuario`). `'0'` = sin asignar |
| `id_insurance_company` | VARCHAR | Aseguradora de la factura |
| `id_site` | VARCHAR | Sede de la factura (`dim_sede`, 7 sedes) |
| `id_sede_omni` | VARCHAR | Sede de OMNI de la factura (`invoices.omni_head_quarter_id`, `dim_sede_omni`, filtro 0.2). `(sin dato)` si viene vacía |
| `codigo_canal` | VARCHAR | Canal de la carta (`MAIL`, `DRIVE`) |
| `codigo_observacion` | VARCHAR | Observación del caso (`NO_OBS`, `REENTRY`, `DUPLICATED`, `INDETERMINATE`) |
| `es_reingreso`, `es_duplicado` | BOOLEAN | Observación `REENTRY` o `DUPLICATED`. Se mantienen todas las observaciones y se filtran con estos flags (0.9 y 1.7) |
| `tipo_atencion` | VARCHAR | `CEX`, `URG`, `HOSP` o `(sin dato)` |
| `estado_sap` | VARCHAR | Último estado SAP de la factura, o `(vacío)` |
| `es_activo` | BOOLEAN | El caso no fue desactivado. Las medidas filtran `true` |
| `motivo_baja` | VARCHAR | Motivo de desactivación (hoy `DEACTIVATED_BY_USER`) |
| `fecha_baja` | DATE | Fecha de desactivación |
| `fuera_de_fecha` | BOOLEAN | Fuera de plazo de recepción (`is_out_of_date`) |
| `ts_caso`, `fecha_caso` | TIMESTAMP, DATE | Creación del caso |
| `ts_devolucion`, `fecha_devolucion` | TIMESTAMP, DATE | Llegada de la carta al portal (`return_letters.created_at`). Es la fecha de todos los filtros del tablero |
| `fecha_asignacion` | DATE | Fecha de asignación del caso |
| `fecha_recepcion_factura` | DATE | Recepción de la factura por la aseguradora |
| `origen_fecha_recepcion` | VARCHAR | Origen de esa fecha (`IA_LETTER`, `SAP`, `MANUAL`) |
| `fecha_carta` | DATE | Fecha de la carta de la aseguradora (`iafas_letter_date`) |
| `fecha_apertura`, `fecha_cierre` | DATE | Apertura y cierre de la atención |
| `fecha_ref_apertura` | DATE | Cierre en HOSP (o apertura si falta); apertura en el resto |
| `ts_asignado` | TIMESTAMP | Primer paso a un estado Pendiente (desde `case_history`) |
| `ts_inicio` | TIMESTAMP | Primer paso a un estado En proceso |
| `ts_completado` | TIMESTAMP | Último paso a un estado final |
| `n_asignaciones` | BIGINT | Asignaciones del caso en `case_history` (pasos a un estado Pendiente) |
| `es_reasignado` | BOOLEAN | El caso tuvo más de una asignación (3.1) |
| `fecha_corte` | DATE | Fecha de la partición. Base de todo cálculo relativo |
| `dias_gestion` | DOUBLE | Días de `ts_devolucion` a `ts_completado`. Nulo si no está completado |
| `dias_desde_carta` | BIGINT | Días de `fecha_devolucion` a `fecha_corte` |
| `dias_desde_apertura` | BIGINT | Días de `fecha_ref_apertura` a `fecha_corte` |
| `rango_antiguedad_carta` | VARCHAR | `<= 30 días`, `> 30 días` |
| `rango_antiguedad_apertura` | VARCHAR | `<= 180 días`, `> 180 días`, `(sin fecha)` |
| `rango_importe` | VARCHAR | Rangos del negocio sobre `omni_amount` (0.15): `(sin monto)`, `a. hasta 250`, `b. 250 a 500`, `c. 500 a 1,000`, `d. 1,000 a 5,000`, `e. 5,000 a 10,000`, `f. 10,000 a 20,000`, `g. 20,000 a 30,000`, `h. 30,000 a 50,000`, `i. más de 50,000`. El límite superior es inclusivo |
| `invoice_number_normalized` | VARCHAR | Número de factura normalizado (buscador) |
| `omni_encounter` | VARCHAR | Encounter de la factura (buscador) |
| `monto` | DOUBLE | Importe de la factura. Se repite si la factura tiene varios casos |
| `sin_monto` | BOOLEAN | La factura no tiene importe |
| `tiene_datos_omni` | BOOLEAN | `omni_invoice_status` distinto de `NO EXISTE` |
| `es_completado` | BOOLEAN | El estado actual es de segmento Completada |
| `es_gestionado` | BOOLEAN | El estado actual es Completada o En curso |
| `es_base_adherencia` | BOOLEAN | Caso dentro de fecha, administrativo o médico (1.11). Para ver un solo tipo, filtrar por `dim_tipo_devolucion` |

### 3.2 `fact_caso_evento`

| Columna | Tipo | Descripción |
|---|---|---|
| `id_evento` | VARCHAR | Llave del evento (`case_history.id`) |
| `id_caso` | VARCHAR | Caso (`fact_caso_devolucion.id_caso`) |
| `id_workflow_rule` | VARCHAR | Regla de la transición (2 a 4 administrativas, 5 a 7 médicas) |
| `from_state_id`, `to_state_id` | VARCHAR | Estado de origen y de destino (`dim_estado_flujo`) |
| `user_name_norm` | VARCHAR | Usuario que ejecutó la transición, en minúsculas |
| `id_usuario` | VARCHAR | `dim_usuario.id_usuario`. Nulo si el usuario no existe en `temp_users` |
| `usuario_sin_match` | BOOLEAN | El usuario no existe en `temp_users` (hoy `bhuaman`, 2 eventos) |
| `es_activo_caso` | BOOLEAN | El caso del evento sigue activo |
| `es_asignacion` | BOOLEAN | El evento lleva el caso a un estado Pendiente (reglas 2 y 5): es una asignación al usuario del evento |
| `numero_asignacion`, `n_asignaciones_caso` | BIGINT | Orden de la asignación dentro del caso y total de asignaciones del caso |
| `es_reasignacion` | BOOLEAN | No es la primera asignación del caso (3.1) |
| `es_asignacion_vigente` | BOOLEAN | Es la última asignación del caso. Pendientes, En curso y Completadas de 3.1 se atribuyen solo a esta |
| `id_invoice`, `current_state_id`, `segmento_caso`, `monto` | VARCHAR y DOUBLE | Datos del caso, para calcular 3.1 solo con esta tabla |
| `ts_evento`, `fecha_evento` | TIMESTAMP, DATE | Momento de la transición |
| `fecha_devolucion` | DATE | Llegada de la carta del caso al portal (fecha de los filtros) |

### 3.3 `fact_carta`

| Columna | Tipo | Descripción |
|---|---|---|
| `id_carta` | VARCHAR | Llave de la carta |
| `codigo_canal` | VARCHAR | `MAIL` o `DRIVE` |
| `es_activa` | BOOLEAN | Carta activa (`state`) |
| `process_stage`, `process_status`, `process_error` | VARCHAR | Procesamiento de la carta |
| `es_error`, `es_exitosa` | BOOLEAN | `process_status` ERROR o SUCCESS. `es_error` es el histórico de errores |
| `es_error_vigente` | BOOLEAN | ERROR y carta activa: errores sin corregir, lo que muestra el portal |
| `tipo_error` | VARCHAR | `process_error` de las cartas con error |
| `n_casos`, `n_casos_activos` | BIGINT | Casos de la carta (todos, y solo activos) |
| `tiene_casos` | BOOLEAN | La carta generó al menos un caso |
| `id_insurance_company` | VARCHAR | Aseguradora (por blueprint, o directa en cartas DRIVE) |
| `origen_aseguradora` | VARCHAR | `BLUEPRINT`, `CARGA` o `SIN DATO` |
| `letter_number` | VARCHAR | Número de carta |
| `ts_carta`, `fecha_devolucion` | TIMESTAMP, DATE | Llegada de la carta al portal |

### 3.4 `fact_factura_draft`

| Columna | Tipo | Descripción |
|---|---|---|
| `clave_draft` | VARCHAR | Llave: carta + `invoice_number` |
| `id_carta` | VARCHAR | Carta (`fact_carta.id_carta`) |
| `invoice_number` | VARCHAR | Número de factura leído de la carta. Nulo en 54 claves |
| `sin_numero_factura` | BOOLEAN | El draft no tiene número de factura |
| `n_drafts`, `n_error`, `n_ok` | BIGINT | Drafts de la clave, con ERROR y con SUCCESS |
| `solo_error` | BOOLEAN | Al menos un ERROR y ningún SUCCESS. Es la "factura con error" |
| `existe_en_invoices` | BOOLEAN | El número existe en `invoices` (ya fue recuperada) |
| `monto` | DOUBLE | `MAX(omni_amount)` por número. Nulo si no existe o no tiene importe |
| `tiene_importe` | BOOLEAN | La clave tiene importe |
| `es_primera_aparicion_numero` | BOOLEAN | Clave más antigua de cada número, dentro de su grupo. Sirve para contar facturas únicas |
| `id_site`, `id_insurance_company`, `id_reason_type` | VARCHAR | Sede (completada con `invoices` si falta), aseguradora y tipo |
| `ts_primer_draft` | TIMESTAMP | Primer draft de la clave |
| `fecha_devolucion` | DATE | Llegada de la carta al portal |

### 3.5 Dimensiones

| Tabla | Llave | Columnas de negocio |
|---|---|---|
| `dim_estado_flujo` | `id_estado` | `codigo_estado`, `estado_portal`, `estado_negocio` (rol y segmento, por ejemplo "Ejecutivo pendiente de asignar", filtro 0.6), `id_reason_type`, `rol` (Ejecutivo, Armador, Auditor médico), `segmento` (Sin asignar, Pendiente, En curso, Completada), `orden_segmento`, `es_final`, `es_inicial` |
| `dim_aseguradora` | `id_insurance_company` | `codigo_aseguradora`, `aseguradora`, `plazo_dias` |
| `dim_sede` | `id_site` | `codigo_sede`, `sede` |
| `dim_sede_omni` | `id_sede_omni` | `sede_omni` (nombre de OMNI), `id_site` y `sede` (sede de `dim_sede` a la que pertenece), `orden` |
| `dim_tipo_devolucion` | `id_reason_type` | `codigo_tipo_devolucion`, `tipo_devolucion` |
| `dim_usuario` | `id_usuario` (y `user_name_norm`) | `perfiles`, `es_exe_admin`, `es_supervisor`, `es_builder`, `es_auditor`, `n_perfiles`, `perfil_principal` |
| `dim_canal` | `codigo_canal` | `canal_origen` (Correo, Carga manual), `orden` |
| `dim_observacion` | `codigo_observacion` | `observacion`, `orden` |
| `dim_tipo_atencion` | `tipo_atencion` | `orden` |
| `dim_estado_sap` | `estado_sap` | `orden` |
| `dim_fecha` | `fecha` (DATE) | `anio`, `trimestre`, `mes_num`, `mes_nombre`, `anio_mes`, `anio_mes_orden`, `inicio_mes`, `dia_mes`, `dia_semana_num`, `dia_semana_nombre`, `es_fin_de_semana`, `semana_iso`, `es_fecha_corte`, `es_futuro`, `dias_desde_corte`, `meses_desde_corte` |

## 4. Relaciones sugeridas en Power BI

Todas son de varios a uno, de la tabla de hechos a la dimensión, con filtro en un solo sentido (de la dimensión al hecho).

| Hecho | Columna | Dimensión | Relación |
|---|---|---|---|
| `fact_caso_devolucion` | `current_state_id` | `dim_estado_flujo[id_estado]` | Activa |
| | `id_reason_type` | `dim_tipo_devolucion[id_reason_type]` | Activa |
| | `id_insurance_company` | `dim_aseguradora[id_insurance_company]` | Activa |
| | `id_site` | `dim_sede[id_site]` | Activa |
| | `id_sede_omni` | `dim_sede_omni[id_sede_omni]` | Activa |
| | `id_usuario_asignado` | `dim_usuario[id_usuario]` | Activa |
| | `codigo_canal` | `dim_canal[codigo_canal]` | Activa |
| | `codigo_observacion` | `dim_observacion[codigo_observacion]` | Activa |
| | `tipo_atencion` | `dim_tipo_atencion[tipo_atencion]` | Activa |
| | `estado_sap` | `dim_estado_sap[estado_sap]` | Activa |
| | `fecha_devolucion` | `dim_fecha[fecha]` | Activa (fecha de todos los filtros y ejes) |
| | `fecha_caso` | `dim_fecha[fecha]` | Inactiva (`USERELATIONSHIP`) |
| `fact_caso_evento` | `id_caso` | `fact_caso_devolucion[id_caso]` | Activa |
| | `to_state_id` | `dim_estado_flujo[id_estado]` | Activa |
| | `from_state_id` | `dim_estado_flujo[id_estado]` | Inactiva |
| | `id_usuario` | `dim_usuario[id_usuario]` | Activa |
| | `fecha_devolucion` | `dim_fecha[fecha]` | Activa (fecha de los filtros) |
| | `fecha_evento` | `dim_fecha[fecha]` | Inactiva |
| `fact_carta` | `codigo_canal` | `dim_canal[codigo_canal]` | Activa |
| | `id_insurance_company` | `dim_aseguradora[id_insurance_company]` | Activa |
| | `fecha_devolucion` | `dim_fecha[fecha]` | Activa |
| `fact_factura_draft` | `id_carta` | `fact_carta[id_carta]` | Activa |
| | `id_site` | `dim_sede[id_site]` | Activa |
| | `id_insurance_company` | `dim_aseguradora[id_insurance_company]` | Activa |
| | `id_reason_type` | `dim_tipo_devolucion[id_reason_type]` | Activa |
| | `fecha_devolucion` | `dim_fecha[fecha]` | Activa |

Puntos de atención:
- **Caminos ambiguos:** `dim_canal`, `dim_aseguradora`, `dim_sede` y `dim_fecha` se relacionan con varios hechos, y además `fact_caso_devolucion` puede relacionarse con `fact_carta` por `id_return_letter`. Para evitar ambigüedad, no relacionar `fact_caso_devolucion` con `fact_carta`, o dejar esa relación inactiva. Cada visual debe usar medidas de un solo hecho.
- **2.7 y 2.8:** el eje es el mes de llegada de la carta (`fecha_devolucion`), según la regla del negocio. Si se quisiera ver por mes de cierre, crear `fecha_completado = DATE(ts_completado)` con una relación inactiva.
- **Etiquetas:** `fuera_de_fecha` es booleano. Para mostrar "Fuera de fecha" y "Dentro de fecha" crear una columna calculada en Power BI.

## 5. Mapeo de indicadores a tablas y medidas

### 5.1 Medidas base (sugeridas, validar en Power BI)

```dax
Casos = CALCULATE ( COUNTROWS ( fact_caso_devolucion ), fact_caso_devolucion[es_activo] = TRUE () )
Facturas distintas = CALCULATE ( DISTINCTCOUNT ( fact_caso_devolucion[id_invoice] ), fact_caso_devolucion[es_activo] = TRUE () )
Monto = CALCULATE ( SUM ( fact_caso_devolucion[monto] ), fact_caso_devolucion[es_activo] = TRUE () )
Completadas = CALCULATE ( [Casos], fact_caso_devolucion[es_completado] = TRUE () )
Pendientes = CALCULATE ( [Casos], dim_estado_flujo[segmento] IN { "Pendiente", "En curso" } )
% Cumplimiento = DIVIDE ( [Completadas], [Casos] )
Base adherencia = CALCULATE ( [Casos], fact_caso_devolucion[es_base_adherencia] = TRUE () )  -- dentro de fecha, ambos tipos
Gestionadas = CALCULATE ( [Base adherencia], fact_caso_devolucion[es_gestionado] = TRUE () )
% Adherencia = DIVIDE ( [Gestionadas], [Base adherencia] )
Días promedio de gestión = CALCULATE ( AVERAGE ( fact_caso_devolucion[dias_gestion] ), fact_caso_devolucion[es_activo] = TRUE (), NOT ISBLANK ( fact_caso_devolucion[ts_completado] ) )
Mediana de gestión = CALCULATE ( MEDIAN ( fact_caso_devolucion[dias_gestion] ), fact_caso_devolucion[es_activo] = TRUE (), NOT ISBLANK ( fact_caso_devolucion[ts_completado] ) )
Cartas = COUNTROWS ( fact_carta )
Cartas con error = CALCULATE ( COUNTROWS ( fact_carta ), fact_carta[es_error] = TRUE () )
Cartas con error vigentes = CALCULATE ( COUNTROWS ( fact_carta ), fact_carta[es_error_vigente] = TRUE () )
Facturas con error (únicas) = CALCULATE ( COUNTROWS ( fact_factura_draft ), fact_factura_draft[solo_error] = TRUE (), fact_factura_draft[es_primera_aparicion_numero] = TRUE () )
Facturas con error sin número = CALCULATE ( COUNTROWS ( fact_factura_draft ), fact_factura_draft[solo_error] = TRUE (), fact_factura_draft[sin_numero_factura] = TRUE () )
Importe facturas con error = CALCULATE ( SUM ( fact_factura_draft[monto] ), fact_factura_draft[solo_error] = TRUE (), fact_factura_draft[es_primera_aparicion_numero] = TRUE (), fact_factura_draft[existe_en_invoices] = TRUE () )
Facturas con error sin importe = CALCULATE ( COUNTROWS ( fact_factura_draft ), fact_factura_draft[solo_error] = TRUE (), fact_factura_draft[es_primera_aparicion_numero] = TRUE (), fact_factura_draft[tiene_importe] = FALSE () )
Asignaciones = CALCULATE ( COUNTROWS ( fact_caso_evento ), fact_caso_evento[es_asignacion] = TRUE (), fact_caso_evento[es_activo_caso] = TRUE () )
Reasignaciones = CALCULATE ( [Asignaciones], fact_caso_evento[es_reasignacion] = TRUE () )
Completadas del ejecutivo = CALCULATE ( [Asignaciones], fact_caso_evento[es_asignacion_vigente] = TRUE (), fact_caso_evento[segmento_caso] = "Completada" )
% Productividad = DIVIDE ( [Completadas del ejecutivo], [Asignaciones] )
Usuarios sin match = CALCULATE ( DISTINCTCOUNT ( fact_caso_evento[user_name_norm] ), fact_caso_evento[usuario_sin_match] = TRUE () )
```

Casos abiertos al cierre de un mes (2.8), con `dim_fecha` en el eje. La entrada del caso es la llegada de la carta (`ts_devolucion`). Solo se quita el filtro de `dim_fecha`, para contar también los casos que llegaron en meses anteriores; los demás slicers siguen aplicando:

```dax
Casos abiertos =
VAR Corte = EOMONTH ( MAX ( dim_fecha[fecha] ), 0 ) + 1
RETURN
    CALCULATE (
        [Casos],
        REMOVEFILTERS ( dim_fecha ),
        NOT ISBLANK ( fact_caso_devolucion[ts_devolucion] ) && fact_caso_devolucion[ts_devolucion] < Corte,
        ISBLANK ( fact_caso_devolucion[ts_completado] ) || fact_caso_devolucion[ts_completado] >= Corte
    )
```

No usar `FILTER ( ALL ( fact_caso_devolucion ), ... )`: `ALL` sobre la tabla de hechos también quita los filtros que llegan desde sus dimensiones (aseguradora, sede, tipo, etc.), y los slicers dejarían de afectar la medida. El `NOT ISBLANK` es necesario porque en DAX un vacío comparado con una fecha vale 0.

Segmento del caso al cierre del mes (lógica del `.sql` original de 2.8: En curso si ya pasó a En proceso, Pendiente si ya estaba asignado, Sin asignar en otro caso):

```dax
Abiertos en curso =
VAR Corte = EOMONTH ( MAX ( dim_fecha[fecha] ), 0 ) + 1
RETURN
    CALCULATE (
        [Casos abiertos],
        NOT ISBLANK ( fact_caso_devolucion[ts_inicio] ) && fact_caso_devolucion[ts_inicio] < Corte
    )

Abiertos pendientes =
VAR Corte = EOMONTH ( MAX ( dim_fecha[fecha] ), 0 ) + 1
RETURN
    CALCULATE (
        [Casos abiertos],
        ISBLANK ( fact_caso_devolucion[ts_inicio] ) || fact_caso_devolucion[ts_inicio] >= Corte,
        NOT ISBLANK ( fact_caso_devolucion[ts_asignado] ) && fact_caso_devolucion[ts_asignado] < Corte
    )

Abiertos sin asignar = [Casos abiertos] - [Abiertos en curso] - [Abiertos pendientes]
```

### 5.2 Indicadores

| Indicador | Tabla y columnas | Medida o uso |
|---|---|---|
| 0.1 Aseguradora | `dim_aseguradora[aseguradora]` | Segmentador. Mide `[Casos]`. Hoy muestra las 16 aseguradoras; el criterio de "habilitadas" está pendiente (PENDIENTES #27) |
| 0.2 Sede | `dim_sede_omni[sede_omni]` | Segmentador con las 12 sedes de OMNI (más "(sin dato)") |
| 0.3 Tipo de devolución | `dim_tipo_devolucion[tipo_devolucion]` | Segmentador |
| 0.4 Tipo de atención | `dim_tipo_atencion[tipo_atencion]` | Segmentador. Incluye "(sin dato)" para no perder casos |
| 0.5 Canal de origen | `dim_canal[canal_origen]` | Segmentador |
| 0.6 Estado de facturación | `dim_estado_flujo[estado_negocio]` | Segmentador multiselección ("Ejecutivo pendiente de asignar", "Ejecutivo completado", etc.). Mide `[Casos]` |
| 0.7 Fecha desde y hasta | `dim_fecha[fecha]` con relación a `fecha_devolucion` | Segmentador de fechas para todo el tablero (llegada de la carta) |
| 0.8 Estado SAP | `dim_estado_sap[estado_sap]` | Segmentador |
| 0.9 Observación | `dim_observacion[observacion]`, `es_duplicado`, `es_reingreso` | Segmentador. Se mantienen todas las observaciones y se pueden excluir duplicados |
| 0.10 Control de fecha | `fact_caso_devolucion[fuera_de_fecha]` | Segmentador (con columna calculada de etiquetas) |
| 0.11 Buscador por | `invoice_number_normalized`, `omni_encounter` | Segmentador con búsqueda y tabla de detalle |
| 0.12 Fecha de recepción de devolución | `rango_antiguedad_carta` | Segmentador (<= 30 días, > 30 días contra la fecha de corte) |
| 0.14 Fecha de apertura | `rango_antiguedad_apertura` | Segmentador (<= 180 días, > 180 días contra la fecha de corte; HOSP usa la fecha de alta) |
| 0.15 Importe reclamado | `rango_importe` | Segmentador con los 9 rangos del negocio. Mide `[Casos]` y `[Monto]` |
| 1.1 Total de devoluciones | `fact_caso_devolucion`, `dim_estado_flujo`, `dim_tipo_devolucion` | `[Casos]`, `[Facturas distintas]`, `[Monto]` por segmento, con % del total, agrupable por tipo |
| 2.1 Total devoluciones | Igual que 1.1 | Las mismas medidas de 1.1 |
| 1.2 Total por aseguradora | `dim_aseguradora` | `[Casos]`, `[Monto]` y % del monto |
| 1.3 Ranking por causal | Fuera de alcance | El negocio lo quitó hasta que el Portal agregue un campo de causal. La capa ya no guarda `reason_text` ni `causal` |
| 1.4 Por tipo de devolución | `dim_tipo_devolucion` | `[Casos]`, `[Monto]`, %. El flag "Mixto" (`hasAdminObservations`) no está en los datos (PENDIENTES #12) |
| 1.5 Por tipo de atención | `dim_tipo_atencion` | `[Casos]`, `[Monto]`, % |
| 1.6 Por canal de origen | `dim_canal` | `[Casos]`, `[Monto]`, % |
| 1.7 Facturas devueltas por mes | `dim_fecha[anio_mes]`, `dim_tipo_devolucion`, `es_reingreso`, `es_duplicado` | `[Facturas distintas]` y `[Casos]` por mes de llegada, filtrable por reingresos |
| 1.8 Monto devuelto por periodo | `dim_fecha[anio_mes]`, `dim_tipo_devolucion` | `[Monto]` por mes |
| 1.9 Monto devuelto por sede | `dim_sede` | `[Monto]` con ranking |
| 1.10 Ranking de aseguradoras | `dim_aseguradora` | `RANKX` sobre `[Monto]` y `[Casos]` |
| 1.11 Adherencia operativa | `es_base_adherencia`, `es_gestionado`, `dim_tipo_devolucion`, `dim_fecha` | `[% Adherencia]` general y por tipo (administrativo y médico), por semana o mes. Excluye fuera de fecha |
| 1.12 Total de cartas | `fact_carta`, `dim_canal` | `[Cartas]`, con `es_activa` para las activas |
| 1.13 Cartas con error | `fact_carta[tipo_error]` | `[Cartas con error]` por tipo de error |
| 1.14 Facturas con errores | `fact_factura_draft` | `[Facturas con error (únicas)]` y `[Facturas con error sin número]` |
| 1.15 Importe facturas con error | `fact_factura_draft[monto]` | `[Importe facturas con error]` (solo las que existen en `invoices`) y `[Facturas con error sin importe]` |
| 1.16 Cartas procesadas | `fact_carta[es_exitosa]`, `[tiene_casos]` | `COUNTROWS` con `es_exitosa` y con `tiene_casos` |
| 1.17 Facturas procesadas | `fact_caso_devolucion[tiene_datos_omni]` | `DISTINCTCOUNT(id_invoice)` con `tiene_datos_omni` |
| 2.2 % Cumplimiento | `es_completado`, `dim_estado_flujo` | `[% Cumplimiento]`, `[Completadas]`, `[Pendientes]` por tipo |
| 2.3 Duración promedio | `dias_gestion` | `[Días promedio de gestión]`, `[Mediana de gestión]` |
| 2.4 Devoluciones en Armador | `dim_estado_flujo[rol]`, `[segmento]` | `[Casos]` y `[Monto]` por rol y segmento |
| 2.7 Duración promedio por mes | `dias_gestion`, `fecha_devolucion` | `[Días promedio de gestión]` por mes de llegada de la carta, últimos 6 meses con `dim_fecha[meses_desde_corte]` |
| 2.8 Evolución de casos abiertos | `ts_devolucion`, `ts_asignado`, `ts_inicio`, `ts_completado` | `[Casos abiertos]` por mes (y por segmento), últimos 6 meses |
| 3.1 Devoluciones por ejecutivo | `fact_caso_evento` (`es_asignacion`, `es_reasignacion`, `es_asignacion_vigente`, `segmento_caso`, `monto`, `usuario_sin_match`) | `[Asignaciones]`, `[Reasignaciones]`, pendientes, en curso y `[Completadas del ejecutivo]`, montos, `[% Productividad]` y % avance. `[Usuarios sin match]` muestra casos como `bhuaman` |
| 3.2 Devoluciones por rol (perfil) | `dim_usuario[es_*]`, `[perfil_principal]` | `[Casos]` y `[Completadas]` por perfil. Tramador y Responsable de Envío llegan en 2027 |

## 6. Guía para Glue (PySpark)

Los `.sql` de este repositorio son la especificación. Cada query se traduce a un job o a un paso de un job.

### 6.1 Parámetros del job

Implementado en `ciclo_efectivo_devoluciones_cdk/` (ver su README). Los valores por defecto salen del `.env`; la Step Function reemplaza la partición en cada ejecución.

| Parámetro | Ejemplo | Uso |
|---|---|---|
| `--partition_0` a `--partition_3` | `2026`, `11`, `27`, `run_06` | Partición de origen. La fecha de corte se calcula a partir de ella |
| `--source_mode` | `s3` | `s3` lee Parquet desde S3 (QA, sin base raw en el catálogo) o `catalog` lee tablas del Glue Catalog |
| `--source_root` | `s3://bucket-raw/prefijo` | Raíz del origen (modo `s3`) |
| `--source_path_template` | `{tabla}/{p0}/{p1}/{p2}/{p3}/` | Ruta de cada tabla bajo la raíz (modo `s3`) |
| `--source_database` | `NONE` | Base del catálogo de origen (modo `catalog`) |
| `--analytics_database` | `devoluciones_qa_analytics` | Base del Glue Catalog donde se registran las tablas |
| `--analytics_path` | `s3://bucket-analytics/prefijo` | Ruta de destino; cada tabla va en `{ruta}/{tabla}/` |
### 6.2 Orden de ejecución

1. **Staging:** leer cada tabla raw con el filtro de partición, castear tipos con `cast` (NULL si el valor es inválido) y renombrar columnas. Es el módulo equivalente al bloque `stg_*`.
2. **Dimensiones:** `dim_estado_flujo`, `dim_aseguradora`, `dim_sede`, `dim_tipo_devolucion`, `dim_usuario`, `dim_canal`, `dim_observacion`, `dim_tipo_atencion`, `dim_estado_sap`, `dim_fecha`. Se escriben en S3 una vez.
3. **Hechos:** `fact_caso_devolucion`, `fact_caso_evento`, `fact_carta`, `fact_factura_draft`. Leen el staging y las dimensiones ya calculadas.
4. **Escritura:** Parquet con modo `overwrite`, una carpeta por tabla. Sin particionar (el volumen es bajo). El formato final (Parquet, Iceberg o Delta Lake) está por definir con el cliente (PENDIENTES #4).

### 6.3 Orquestación (a demanda)

Una Step Function, desplegada con CDK, que se ejecuta a mano (consola o `aws stepfunctions start-execution`):

```
Step Function (a demanda)
  1. Lambda "resolver partición"  -> partition_0..3, fecha_corte
  2. Glue job(s) con esos parámetros
  3. Si falla algún paso -> aviso por SNS
```

Entrada de la ejecución (todo opcional):

```json
{
  "partition_0": "2026",
  "partition_1": "11",
  "partition_2": "27",
  "partition_3": "run_06",
  "solo_si_es_nueva": false
}
```

Lógica del Lambda:
- **Con partición en la entrada:** valida que exista en el Glue Catalog para las 12 tablas raw que usa la capa. Si falta en alguna, falla con un mensaje que nombra las tablas.
- **Sin partición:** lista las particiones registradas de las 12 tablas, las ordena por año, mes, día y el número de `run_NN` como número (así `run_18` va después de `run_06`), y elige la más nueva que exista en las 12.
- **Salida:** los cuatro valores de partición y `fecha_corte` (año-mes-día de la partición), que pasan como `--partition_0` a `--partition_3` y `--fecha_corte` al job.
- **`solo_si_es_nueva`:** si es `true` y la partición es la misma de la última corrida exitosa, termina sin ejecutar Glue. La última partición procesada se guarda al final de la corrida (por ejemplo, en un parámetro de SSM Parameter Store). Por defecto es `false`, porque una ejecución manual debe correr.
- **Permisos mínimos:** `glue:GetPartitions` sobre las tablas raw y lectura y escritura del parámetro de SSM.

Para automatizarlo más adelante solo se agrega un gatillo: el evento de EventBridge "Glue Crawler State Change" con estado `Succeeded`, o un horario, con `solo_si_es_nueva = true`. El resto del flujo no cambia.

### 6.4 Esqueleto de ejemplo

```python
import sys
from awsglue.utils import getResolvedOptions
from pyspark.context import SparkContext
from awsglue.context import GlueContext
from pyspark.sql import functions as F

args = getResolvedOptions(sys.argv, [
    "partition_0", "partition_1", "partition_2", "partition_3",
    "fecha_corte", "database_raw", "output_path",
])
glue = GlueContext(SparkContext.getOrCreate())
spark = glue.spark_session

def leer_raw(tabla: str):
    pred = (
        f"partition_0 = '{args['partition_0']}' AND partition_1 = '{args['partition_1']}' "
        f"AND partition_2 = '{args['partition_2']}' AND partition_3 = '{args['partition_3']}'"
    )
    return glue.create_dynamic_frame.from_catalog(
        database=args["database_raw"], table_name=tabla, push_down_predicate=pred
    ).toDF()

# Staging (equivalente a stg_workflow_states)
stg_workflow_states = leer_raw("workflow_states").select(
    F.col("id").cast("string").alias("id_estado"),
    F.col("code").cast("string").alias("code"),
    F.col("name"),
    (F.col("is_final_state").cast("string") == "true").alias("es_final"),
    (F.col("is_init_state").cast("string") == "true").alias("es_inicial"),
    F.col("id_reason_type").cast("string").alias("id_reason_type"),
)

# dim_estado_flujo: segmento y rol por código de estado (el orden de los when importa)
code = F.col("code")
dim_estado_flujo = stg_workflow_states.select(
    "id_estado", "es_final", "es_inicial", "id_reason_type",
    code.alias("codigo_estado"),
    F.col("name").alias("estado_portal"),
    F.when(code.startswith("ADMIN"), "Ejecutivo")
     .when(code.startswith("BUILDER"), "Armador")
     .when(code.startswith("AUDITOR"), "Auditor médico")
     .otherwise("Otro").alias("rol"),
    F.when(code.endswith("PENDING_ASSIGNMENT"), "Sin asignar")
     .when(code.endswith("PENDING"), "Pendiente")
     .when(code.endswith("IN_PROGRESS"), "En curso")
     .when(code.endswith("COMPLETED"), "Completada")
     .otherwise("Otro").alias("segmento"),
)
dim_estado_flujo.write.mode("overwrite").parquet(f"{args['output_path']}/dim_estado_flujo/")
```

Equivalencias de funciones (Athena a PySpark): `TRY_CAST` a `col.cast(...)`, `count_if(x)` a `F.sum(F.when(x, 1).otherwise(0))`, `date_diff('day', a, b)` a `F.datediff(b, a)`, `date_diff('second', a, b)` a `F.unix_timestamp(b) - F.unix_timestamp(a)`, `regexp_extract` y `regexp_like` a `F.regexp_extract` y `col.rlike`, `array_agg(...) FILTER` a `F.collect_list` con `F.when`, `ROW_NUMBER() OVER` a `Window` con `F.row_number()`.

### 6.5 Cómo comprobar la implementación

- Cada `validacion_*.sql` define los conteos y resultados esperados. En Glue, replicar esas verificaciones sobre las tablas escritas (por ejemplo, con Athena sobre el bucket de salida o con un job de pruebas).
- Conteos de referencia: 20,230 casos (19,819 activos), 7,898 eventos, 9,228 cartas, 14,454 claves de drafts.
- Volver a exportar los CSV de 1.5 y 3.1, que estaban inflados (PENDIENTES #18 y #19).

## 7. Pendientes con el cliente

La lista completa y su estado están en `PENDIENTES.md`. Resumen de lo que debe definirse antes de poner la capa en producción:

- **Infraestructura:** base de datos y rutas S3, parámetro de partición, programación y orquestación, permisos para crear tablas, conexión de Power BI.
- **Negocio:** definición de "Mixto" (no existe en los datos), reglas del flujo médico (sin estado final), 6,220 casos médicos antiguos en estado administrativo, fecha de "recepción de la devolución", qué cuenta como "total de devoluciones", rangos de antigüedad medidos contra la fecha de corte o la de hoy, definición de factura con error y su importe.
- **Calidad de datos:** 41 cartas sin aseguradora, 205 claves de drafts sin sede, 1,990 facturas con error sin importe, usuario `bhuaman` sin match, monto repetido cuando una factura tiene varios casos.
