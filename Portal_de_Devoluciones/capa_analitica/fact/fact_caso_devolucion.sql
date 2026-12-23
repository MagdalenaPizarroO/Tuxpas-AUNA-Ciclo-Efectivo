/*
  fact_caso_devolucion  |  grano: 1 fila por caso de devolución (invoice_cases), activo o no
  Fuente: invoice_cases + invoices + return_letters + case_history + workflow_states.
  Partición 2026/11/19/run_06. Filas esperadas: 20,230 (19,819 con es_activo = true, 411 desactivados).

  Las medidas de Power BI deben filtrar es_activo = true (los queries validados de indicadores/ filtran status = true).
  Guarda llaves, hechos y columnas derivadas. Los nombres vienen de las dimensiones (dim/).
  No guarda reason_text ni causal: el indicador 1.3 queda fuera hasta que el Portal agregue un campo de causal.

  Llaves hacia dimensiones:
    current_state_id      -> dim_estado_flujo.id_estado
    id_reason_type        -> dim_tipo_devolucion.id_reason_type
    id_insurance_company  -> dim_aseguradora.id_insurance_company
    id_site               -> dim_sede.id_site
    id_sede_omni          -> dim_sede_omni.id_sede_omni  (filtro 0.2: las 12 sedes de invoices.omni_head_quarter)
    id_usuario_asignado   -> dim_usuario.id_usuario  ('0' = sin asignar)
    codigo_canal          -> dim_canal.codigo_canal
    codigo_observacion    -> dim_observacion.codigo_observacion
    tipo_atencion         -> dim_tipo_atencion.tipo_atencion
    estado_sap            -> dim_estado_sap.estado_sap
    id_return_letter      -> fact_carta.id_carta  (no relacionar en Power BI, ver DISENO.md)
    id_caso               -> fact_caso_evento.id_caso
    fecha_devolucion      -> dim_fecha (fecha de todos los filtros del tablero)

  Reglas:
    - LEFT JOIN a invoices y return_letters: ningún caso se pierde (hoy 0 huérfanos).
    - monto = invoices.omni_amount (siempre este campo). Una factura con varios casos repite su monto en cada caso
      (PENDIENTES.md #8). Para contar facturas usar COUNT(DISTINCT id_invoice).
    - sin_monto = true cuando la factura no tiene importe (facturas NO EXISTE en OMNI).
    - tiene_datos_omni = omni_invoice_status distinto de 'NO EXISTE' (regla de 1.17).
    - fecha_devolucion = fecha de llegada de la carta al portal (return_letters.created_at). Es la fecha de todos los
      filtros del tablero y de 0.7, 1.7, 1.8, 2.3 y 2.7 (confirmado por el negocio).
    - fecha_carta = fecha de la carta de la aseguradora (invoice_cases.iafas_letter_date).
    - fecha_ref_apertura: en HOSP es la fecha de alta/cierre (o la de apertura si falta); en el resto, la de apertura (0.14).
    - Vacíos: tipo_atencion '(sin dato)', estado_sap '(vacío)', codigo_canal y codigo_observacion '(sin dato)',
      id_sede_omni '(sin dato)'. Se mantienen todos los casos aunque no tengan tipo de atención (0.4).
    - es_reingreso / es_duplicado: observation REENTRY / DUPLICATED. Se mantienen todas las observaciones y se filtran
      río abajo (0.9 y 1.7).

  Reglas de tiempos, con la lógica de 2.8 y 2.3, calculadas con case_history:
    - es_asignado   = invoice_cases.assignment_date con valor. Una asignada es un caso que alguna vez salio de "pendiente de
      asignar" y no lo pierde si vuelve a ese estado (case_history no registra la vuelta). Regla confirmada por el cliente.
      El 10/12 daba 3,379 casos; el portal mostraba 3,000 (brecha sin explicar).
    - ts_asignado   = primer evento hacia un estado ...PENDING (sin contar PENDING_ASSIGNMENT).
    - ts_inicio     = primer evento hacia un estado ...IN_PROGRESS.
    - ts_completado = último evento hacia un estado final (es_final).
    - dias_gestion  = días (con decimales) desde ts_devolucion hasta ts_completado. Nulo si no está completado (2.3 y 2.7).
    - n_asignaciones = eventos hacia ...PENDING (reglas 2 y 5). es_reasignado = más de una asignación (3.1).
    - fecha_corte   = fecha de la partición (params). Todo cálculo relativo usa fecha_corte, nunca CURRENT_DATE
      (el negocio lo confirmó en 0.14: "fecha actual (fecha partición)").
    - dias_desde_carta / dias_desde_apertura = días entre fecha_devolucion / fecha_ref_apertura y fecha_corte.
    - rango_antiguedad_carta (0.12): '<= 30 días', '> 30 días'.
    - rango_antiguedad_apertura (0.14): '<= 180 días', '> 180 días', '(sin fecha)'. El query 0.14 original dejaba los
      casos sin fecha en '> 180 días'; aquí se separan.
    - rango_importe (0.15, rangos del negocio sobre omni_amount; el límite superior es inclusivo):
      '(sin monto)', 'a. hasta 250', 'b. 250 a 500', 'c. 500 a 1,000', 'd. 1,000 a 5,000', 'e. 5,000 a 10,000',
      'f. 10,000 a 20,000', 'g. 20,000 a 30,000', 'h. 30,000 a 50,000', 'i. más de 50,000'.

  Flags para medidas (usar con es_activo = true):
    - es_completado: el estado actual es de segmento Completada (2.2).
    - es_gestionado: el estado actual es Completada o En curso (1.11).
    - es_base_adherencia: caso dentro de fecha, de cualquier tipo (1.11). Adherencia = es_gestionado / es_base_adherencia.
      Para ver solo administrativos o solo médicos, filtrar por dim_tipo_devolucion.
*/
WITH
  params AS (
    SELECT
      DATE '2026-11-19' AS fecha_corte
  ),
  stg_invoice_cases AS (
    SELECT
      CAST(id AS VARCHAR) AS id_caso,
      CAST(id_invoice AS VARCHAR) AS id_invoice,
      CAST(id_return_letter AS VARCHAR) AS id_return_letter,
      CAST(id_reason_type AS VARCHAR) AS id_reason_type,
      CAST(current_state_id AS VARCHAR) AS current_state_id,
      CAST(observation AS VARCHAR) AS observation,
      CAST(is_out_of_date AS VARCHAR) = 'true' AS fuera_de_fecha,
      COALESCE(NULLIF(CAST(assigned_user_id AS VARCHAR), ''), '0') AS assigned_user_id,
      TRY_CAST (CAST(created_at AS VARCHAR) AS TIMESTAMP) AS ts_caso,
      CAST(
        TRY_CAST (CAST(assignment_date AS VARCHAR) AS TIMESTAMP) AS DATE
      ) AS fecha_asignacion,
      CAST(
        TRY_CAST (CAST(invoice_reception_date AS VARCHAR) AS TIMESTAMP) AS DATE
      ) AS fecha_recepcion_factura,
      CAST(reception_date_source AS VARCHAR) AS origen_fecha_recepcion,
      CAST(
        TRY_CAST (CAST(iafas_letter_date AS VARCHAR) AS TIMESTAMP) AS DATE
      ) AS fecha_carta,
      CAST(status AS VARCHAR) = 'true' AS es_activo,
      CAST(deactivation_reason AS VARCHAR) AS motivo_baja,
      CAST(
        TRY_CAST (CAST(deactivated_at AS VARCHAR) AS TIMESTAMP) AS DATE
      ) AS fecha_baja
    FROM
      invoice_cases
    WHERE
      partition_0 = '2026'
      AND partition_1 = '11'
      AND partition_2 = '19'
      AND partition_3 = 'run_06'
  ),
  stg_invoices AS (
    SELECT
      CAST(id AS VARCHAR) AS id_invoice,
      CAST(invoice_number AS VARCHAR) AS invoice_number,
      invoice_number_normalized,
      omni_encounter,
      CAST(id_insurance_company AS VARCHAR) AS id_insurance_company,
      CAST(id_site AS VARCHAR) AS id_site,
      CAST(omni_head_quarter_id AS VARCHAR) AS omni_head_quarter_id,
      omni_attention_type,
      CAST(omni_invoice_status AS VARCHAR) AS omni_invoice_status,
      omni_last_invoice_status,
      TRY_CAST (CAST(omni_amount AS VARCHAR) AS DOUBLE) AS monto,
      CAST(
        TRY_CAST (CAST(omni_opening_encounter_date AS VARCHAR) AS TIMESTAMP) AS DATE
      ) AS fecha_apertura,
      CAST(
        TRY_CAST (CAST(omni_closing_encounter_date AS VARCHAR) AS TIMESTAMP) AS DATE
      ) AS fecha_cierre
    FROM
      invoices
    WHERE
      partition_0 = '2026'
      AND partition_1 = '11'
      AND partition_2 = '19'
      AND partition_3 = 'run_06'
  ),
  stg_return_letters AS (
    SELECT
      CAST(id AS VARCHAR) AS id_carta,
      CAST(source AS VARCHAR) AS source,
      TRY_CAST (CAST(created_at AS VARCHAR) AS TIMESTAMP) AS ts_carta
    FROM
      return_letters
    WHERE
      partition_0 = '2026'
      AND partition_1 = '11'
      AND partition_2 = '19'
      AND partition_3 = 'run_06'
  ),
  stg_case_history AS (
    SELECT
      CAST(id_invoice_case AS VARCHAR) AS id_caso,
      CAST(to_state_id AS VARCHAR) AS to_state_id,
      TRY_CAST (CAST("timestamp" AS VARCHAR) AS TIMESTAMP) AS ts_evento
    FROM
      case_history
    WHERE
      partition_0 = '2026'
      AND partition_1 = '11'
      AND partition_2 = '19'
      AND partition_3 = 'run_06'
  ),
  stg_workflow_states AS (
    SELECT
      CAST(id AS VARCHAR) AS id_estado,
      CAST(code AS VARCHAR) AS code,
      CAST(is_final_state AS VARCHAR) = 'true' AS es_final
    FROM
      workflow_states
    WHERE
      partition_0 = '2026'
      AND partition_1 = '11'
      AND partition_2 = '19'
      AND partition_3 = 'run_06'
  ),
  eventos AS (
    SELECT
      h.id_caso,
      MIN(
        CASE
          WHEN s.code LIKE '%PENDING'
          AND s.code NOT LIKE '%PENDING_ASSIGNMENT' THEN h.ts_evento
        END
      ) AS ts_asignado,
      MIN(
        CASE
          WHEN s.code LIKE '%IN_PROGRESS' THEN h.ts_evento
        END
      ) AS ts_inicio,
      MAX(
        CASE
          WHEN s.es_final THEN h.ts_evento
        END
      ) AS ts_completado,
      count_if (
        s.code LIKE '%PENDING'
        AND s.code NOT LIKE '%PENDING_ASSIGNMENT'
      ) AS n_asignaciones
    FROM
      stg_case_history h
      JOIN stg_workflow_states s ON s.id_estado = h.to_state_id
    GROUP BY
      h.id_caso
  ),
  base AS (
    SELECT
      ic.*,
      i.invoice_number_normalized,
      i.omni_encounter,
      i.id_insurance_company,
      i.id_site,
      COALESCE(NULLIF(TRIM(i.omni_head_quarter_id), ''), '(sin dato)') AS id_sede_omni,
      i.monto,
      i.fecha_apertura,
      i.fecha_cierre,
      COALESCE(NULLIF(TRIM(CAST(i.omni_attention_type AS VARCHAR)), ''), '(sin dato)') AS tipo_atencion,
      COALESCE(NULLIF(TRIM(CAST(i.omni_last_invoice_status AS VARCHAR)), ''), '(vacío)') AS estado_sap,
      COALESCE(i.omni_invoice_status <> 'NO EXISTE', FALSE) AS tiene_datos_omni,
      COALESCE(NULLIF(TRIM(rl.source), ''), '(sin dato)') AS codigo_canal,
      rl.ts_carta AS ts_devolucion,
      e.ts_asignado,
      e.ts_inicio,
      e.ts_completado,
      COALESCE(e.n_asignaciones, 0) AS n_asignaciones,
      st.code AS code_estado,
      p.fecha_corte
    FROM
      stg_invoice_cases ic
      CROSS JOIN params p
      LEFT JOIN stg_invoices i ON i.id_invoice = ic.id_invoice
      LEFT JOIN stg_return_letters rl ON rl.id_carta = ic.id_return_letter
      LEFT JOIN eventos e ON e.id_caso = ic.id_caso
      LEFT JOIN stg_workflow_states st ON st.id_estado = ic.current_state_id
  ),
  calc AS (
    SELECT
      b.*,
      CAST(b.ts_devolucion AS DATE) AS fecha_devolucion,
      CASE
        WHEN b.tipo_atencion = 'HOSP' THEN COALESCE(b.fecha_cierre, b.fecha_apertura)
        ELSE b.fecha_apertura
      END AS fecha_ref_apertura
    FROM
      base b
  )
  -- === CONSULTA FINAL ===
SELECT
  id_caso,
  id_invoice,
  id_return_letter,
  id_reason_type,
  current_state_id,
  assigned_user_id AS id_usuario_asignado,
  id_insurance_company,
  id_site,
  id_sede_omni,
  codigo_canal,
  COALESCE(NULLIF(TRIM(observation), ''), '(sin dato)') AS codigo_observacion,
  COALESCE(observation = 'REENTRY', FALSE) AS es_reingreso,
  COALESCE(observation = 'DUPLICATED', FALSE) AS es_duplicado,
  tipo_atencion,
  estado_sap,
  es_activo,
  motivo_baja,
  fecha_baja,
  COALESCE(fuera_de_fecha, FALSE) AS fuera_de_fecha,
  ts_caso,
  CAST(ts_caso AS DATE) AS fecha_caso,
  ts_devolucion,
  fecha_devolucion,
  fecha_asignacion,
  fecha_asignacion IS NOT NULL AS es_asignado,
  fecha_recepcion_factura,
  origen_fecha_recepcion,
  fecha_carta,
  fecha_apertura,
  fecha_cierre,
  fecha_ref_apertura,
  ts_asignado,
  ts_inicio,
  ts_completado,
  n_asignaciones,
  n_asignaciones > 1 AS es_reasignado,
  fecha_corte,
  CASE
    WHEN ts_completado IS NOT NULL THEN date_diff ('second', ts_devolucion, ts_completado) / 86400.0
  END AS dias_gestion,
  date_diff ('day', fecha_devolucion, fecha_corte) AS dias_desde_carta,
  date_diff ('day', fecha_ref_apertura, fecha_corte) AS dias_desde_apertura,
  CASE
    WHEN fecha_devolucion IS NULL THEN '(sin fecha)'
    WHEN date_diff ('day', fecha_devolucion, fecha_corte) <= 30 THEN '<= 30 días'
    ELSE '> 30 días'
  END AS rango_antiguedad_carta,
  CASE
    WHEN fecha_ref_apertura IS NULL THEN '(sin fecha)'
    WHEN date_diff ('day', fecha_ref_apertura, fecha_corte) <= 180 THEN '<= 180 días'
    ELSE '> 180 días'
  END AS rango_antiguedad_apertura,
  CASE
    WHEN monto IS NULL THEN '(sin monto)'
    WHEN monto <= 250 THEN 'a. hasta 250'
    WHEN monto <= 500 THEN 'b. 250 a 500'
    WHEN monto <= 1000 THEN 'c. 500 a 1,000'
    WHEN monto <= 5000 THEN 'd. 1,000 a 5,000'
    WHEN monto <= 10000 THEN 'e. 5,000 a 10,000'
    WHEN monto <= 20000 THEN 'f. 10,000 a 20,000'
    WHEN monto <= 30000 THEN 'g. 20,000 a 30,000'
    WHEN monto <= 50000 THEN 'h. 30,000 a 50,000'
    ELSE 'i. más de 50,000'
  END AS rango_importe,
  invoice_number_normalized,
  omni_encounter,
  monto,
  monto IS NULL AS sin_monto,
  tiene_datos_omni,
  COALESCE(code_estado LIKE '%COMPLETED', FALSE) AS es_completado,
  COALESCE(
    code_estado LIKE '%COMPLETED'
    OR code_estado LIKE '%IN_PROGRESS',
    FALSE
  ) AS es_gestionado,
  NOT COALESCE(fuera_de_fecha, FALSE) AS es_base_adherencia
FROM
  calc
