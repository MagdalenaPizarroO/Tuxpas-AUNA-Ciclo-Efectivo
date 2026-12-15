/*
  INFORME DE VALIDACIÓN PARA NEGOCIO - 00 Resumen general
  Una fila por cifra clave: casos, facturas, montos, cartas y facturas con error.
  Partición: 2026 / 11 / 27 / run_06. Fecha de corte: 2026-11-27.
  Lógica: la misma de la capa analítica validada (capa_analitica/dim y capa_analitica/fact), embebida como CTEs.
  Montos en soles, campo omni_amount, como DECIMAL(18,2) para que el CSV no salga en notación científica.
  Fecha de los filtros y de los meses: llegada de la carta al portal (return_letters.created_at).
  Columnas: orden, indicador, valor (texto, para mezclar cantidades, montos y fechas en una sola tabla).
*/
WITH
  fact_caso_devolucion AS (
WITH
  params AS (
    SELECT
      DATE '2026-11-27' AS fecha_corte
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
      AND partition_2 = '27'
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
      AND partition_2 = '27'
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
      AND partition_2 = '27'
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
      AND partition_2 = '27'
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
      AND partition_2 = '27'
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
  ),
  fact_carta AS (
WITH
  stg_return_letters AS (
    SELECT
      CAST(id AS VARCHAR) AS id_carta,
      NULLIF(CAST(id_insurance_company AS VARCHAR), '') AS id_insurance_company,
      CAST(source AS VARCHAR) AS source,
      CAST(process_stage AS VARCHAR) AS process_stage,
      CAST(process_status AS VARCHAR) AS process_status,
      NULLIF(CAST(process_error AS VARCHAR), '') AS process_error,
      CAST(state AS VARCHAR) = 'true' AS es_activa,
      CAST(id_insurance_blueprint AS VARCHAR) AS id_insurance_blueprint,
      CAST(letter_number AS VARCHAR) AS letter_number,
      TRY_CAST (CAST(created_at AS VARCHAR) AS TIMESTAMP) AS ts_carta
    FROM
      return_letters
    WHERE
      partition_0 = '2026'
      AND partition_1 = '11'
      AND partition_2 = '27'
      AND partition_3 = 'run_06'
  ),
  stg_invoice_cases AS (
    SELECT
      CAST(id_return_letter AS VARCHAR) AS id_return_letter,
      CAST(status AS VARCHAR) = 'true' AS es_activo
    FROM
      invoice_cases
    WHERE
      partition_0 = '2026'
      AND partition_1 = '11'
      AND partition_2 = '27'
      AND partition_3 = 'run_06'
  ),
  stg_insurance_blueprints AS (
    SELECT
      CAST(blueprint_id AS VARCHAR) AS blueprint_id,
      CAST(insurance_company_id AS VARCHAR) AS insurance_company_code
    FROM
      insurance_blueprints
    WHERE
      partition_0 = '2026'
      AND partition_1 = '11'
      AND partition_2 = '27'
      AND partition_3 = 'run_06'
  ),
  stg_insurance_companies AS (
    SELECT
      CAST(id AS VARCHAR) AS id_insurance_company,
      CAST(code AS VARCHAR) AS code
    FROM
      insurance_companies
    WHERE
      partition_0 = '2026'
      AND partition_1 = '11'
      AND partition_2 = '27'
      AND partition_3 = 'run_06'
  ),
  casos_por_carta AS (
    SELECT
      id_return_letter AS id_carta,
      COUNT(*) AS n_casos,
      count_if (es_activo) AS n_casos_activos
    FROM
      stg_invoice_cases
    GROUP BY
      id_return_letter
  ),
  aseguradora_por_blueprint AS (
    SELECT
      b.blueprint_id,
      c.id_insurance_company
    FROM
      stg_insurance_blueprints b
      JOIN stg_insurance_companies c ON TRY_CAST (c.code AS INTEGER) = TRY_CAST (b.insurance_company_code AS INTEGER)
  )
  
SELECT
  rl.id_carta,
  COALESCE(NULLIF(TRIM(rl.source), ''), '(sin dato)') AS codigo_canal,
  rl.es_activa,
  rl.process_stage,
  rl.process_status,
  rl.process_error,
  COALESCE(rl.process_status = 'ERROR', FALSE) AS es_error,
  COALESCE(rl.process_status = 'SUCCESS', FALSE) AS es_exitosa,
  CASE
    WHEN rl.process_status = 'ERROR' THEN COALESCE(rl.process_error, '(sin tipo de error)')
  END AS tipo_error,
  COALESCE(cc.n_casos, 0) AS n_casos,
  COALESCE(cc.n_casos_activos, 0) AS n_casos_activos,
  COALESCE(cc.n_casos, 0) > 0 AS tiene_casos,
  COALESCE(ab.id_insurance_company, rl.id_insurance_company) AS id_insurance_company,
  CASE
    WHEN ab.id_insurance_company IS NOT NULL THEN 'BLUEPRINT'
    WHEN rl.id_insurance_company IS NOT NULL THEN 'CARGA'
    ELSE 'SIN DATO'
  END AS origen_aseguradora,
  rl.letter_number,
  rl.ts_carta,
  CAST(rl.ts_carta AS DATE) AS fecha_devolucion
FROM
  stg_return_letters rl
  LEFT JOIN casos_por_carta cc ON cc.id_carta = rl.id_carta
  LEFT JOIN aseguradora_por_blueprint ab ON ab.blueprint_id = rl.id_insurance_blueprint
  ),
  fact_factura_draft AS (
WITH
  stg_invoice_drafts AS (
    SELECT
      CAST(id AS VARCHAR) AS id_draft,
      NULLIF(TRIM(CAST(invoice_number AS VARCHAR)), '') AS invoice_number,
      CAST(id_return_letter AS VARCHAR) AS id_return_letter,
      CAST(process_status AS VARCHAR) AS process_status,
      NULLIF(CAST(id_site AS VARCHAR), '') AS id_site,
      NULLIF(CAST(id_insurance_company AS VARCHAR), '') AS id_insurance_company,
      NULLIF(CAST(id_reason_type AS VARCHAR), '') AS id_reason_type,
      TRY_CAST (CAST(created_at AS VARCHAR) AS TIMESTAMP) AS ts_draft
    FROM
      invoice_drafts
    WHERE
      partition_0 = '2026'
      AND partition_1 = '11'
      AND partition_2 = '27'
      AND partition_3 = 'run_06'
  ),
  stg_invoices AS (
    SELECT
      CAST(invoice_number AS VARCHAR) AS invoice_number,
      NULLIF(CAST(id_site AS VARCHAR), '') AS id_site,
      TRY_CAST (CAST(omni_amount AS VARCHAR) AS DOUBLE) AS monto
    FROM
      invoices
    WHERE
      partition_0 = '2026'
      AND partition_1 = '11'
      AND partition_2 = '27'
      AND partition_3 = 'run_06'
  ),
  stg_return_letters AS (
    SELECT
      CAST(id AS VARCHAR) AS id_carta,
      TRY_CAST (CAST(created_at AS VARCHAR) AS TIMESTAMP) AS ts_carta
    FROM
      return_letters
    WHERE
      partition_0 = '2026'
      AND partition_1 = '11'
      AND partition_2 = '27'
      AND partition_3 = 'run_06'
  ),
  invoices_por_numero AS (
    SELECT
      invoice_number,
      MAX(monto) AS monto,
      MAX(id_site) AS id_site
    FROM
      stg_invoices
    GROUP BY
      invoice_number
  ),
  claves AS (
    SELECT
      id_return_letter AS id_carta,
      invoice_number,
      COUNT(*) AS n_drafts,
      count_if (process_status = 'ERROR') AS n_error,
      count_if (process_status = 'SUCCESS') AS n_ok,
      MIN(ts_draft) AS ts_primer_draft,
      MAX(id_site) AS id_site,
      MAX(id_insurance_company) AS id_insurance_company,
      MAX(id_reason_type) AS id_reason_type
    FROM
      stg_invoice_drafts
    GROUP BY
      id_return_letter,
      invoice_number
  ),
  detalle AS (
    SELECT
      c.id_carta,
      c.invoice_number,
      c.invoice_number IS NULL AS sin_numero_factura,
      c.n_drafts,
      c.n_error,
      c.n_ok,
      c.n_error > 0
      AND c.n_ok = 0 AS solo_error,
      i.invoice_number IS NOT NULL AS existe_en_invoices,
      i.monto,
      i.monto IS NOT NULL AS tiene_importe,
      COALESCE(c.id_site, i.id_site) AS id_site,
      c.id_insurance_company,
      c.id_reason_type,
      c.ts_primer_draft,
      CAST(rl.ts_carta AS DATE) AS fecha_devolucion
    FROM
      claves c
      LEFT JOIN invoices_por_numero i ON i.invoice_number = c.invoice_number
      LEFT JOIN stg_return_letters rl ON rl.id_carta = c.id_carta
  )
  
SELECT
  id_carta || '|' || COALESCE(invoice_number, '') AS clave_draft,
  id_carta,
  invoice_number,
  sin_numero_factura,
  n_drafts,
  n_error,
  n_ok,
  solo_error,
  existe_en_invoices,
  monto,
  tiene_importe,
  CASE
    WHEN invoice_number IS NULL THEN FALSE
    ELSE ROW_NUMBER() OVER (
      PARTITION BY
        invoice_number,
        solo_error
      ORDER BY
        ts_primer_draft,
        id_carta
    ) = 1
  END AS es_primera_aparicion_numero,
  id_site,
  id_insurance_company,
  id_reason_type,
  ts_primer_draft,
  fecha_devolucion
FROM
  detalle
  )
SELECT
  orden,
  indicador,
  valor
FROM
  (
    SELECT 1 AS orden, 'Fecha de corte (partición)' AS indicador, CAST(MAX(fecha_corte) AS VARCHAR) AS valor FROM fact_caso_devolucion
    UNION ALL SELECT 2, 'Casos de devolución (todos)', CAST(COUNT(*) AS VARCHAR) FROM fact_caso_devolucion
    UNION ALL SELECT 3, 'Casos activos (base de todos los totales)', CAST(count_if(es_activo) AS VARCHAR) FROM fact_caso_devolucion
    UNION ALL SELECT 4, 'Casos desactivados por usuario (no se incluyen en los totales)', CAST(count_if(NOT es_activo) AS VARCHAR) FROM fact_caso_devolucion
    UNION ALL SELECT 5, 'Facturas distintas (casos activos)', CAST(COUNT(DISTINCT id_invoice) AS VARCHAR) FROM fact_caso_devolucion WHERE es_activo
    UNION ALL SELECT 6, 'Monto total S/, suma por caso (casos activos)', format('%.2f', SUM(monto)) FROM fact_caso_devolucion WHERE es_activo
    UNION ALL SELECT 7, 'Monto total S/, contando cada factura una sola vez (casos activos)', format('%.2f', SUM(m)) FROM (SELECT id_invoice, MAX(monto) AS m FROM fact_caso_devolucion WHERE es_activo GROUP BY id_invoice)
    UNION ALL SELECT 8, 'Casos activos sin monto (factura sin importe en OMNI)', CAST(count_if(sin_monto) AS VARCHAR) FROM fact_caso_devolucion WHERE es_activo
    UNION ALL SELECT 9, 'Primera fecha de llegada de carta (casos activos)', CAST(MIN(fecha_devolucion) AS VARCHAR) FROM fact_caso_devolucion WHERE es_activo
    UNION ALL SELECT 10, 'Última fecha de llegada de carta (casos activos)', CAST(MAX(fecha_devolucion) AS VARCHAR) FROM fact_caso_devolucion WHERE es_activo
    UNION ALL SELECT 11, 'Cartas recibidas (todas)', CAST(COUNT(*) AS VARCHAR) FROM fact_carta
    UNION ALL SELECT 12, 'Cartas activas', CAST(count_if(es_activa) AS VARCHAR) FROM fact_carta
    UNION ALL SELECT 13, 'Cartas con error', CAST(count_if(es_error) AS VARCHAR) FROM fact_carta
    UNION ALL SELECT 14, 'Cartas procesadas (exitosas y con casos)', CAST(count_if(es_exitosa AND tiene_casos) AS VARCHAR) FROM fact_carta
    UNION ALL SELECT 15, 'Facturas con error: registros (carta y número de factura)', CAST(count_if(solo_error) AS VARCHAR) FROM fact_factura_draft
    UNION ALL SELECT 16, 'Facturas con error: facturas únicas (por número)', CAST(count_if(solo_error AND es_primera_aparicion_numero) AS VARCHAR) FROM fact_factura_draft
    UNION ALL SELECT 17, 'Facturas con error: registros sin número de factura', CAST(count_if(solo_error AND sin_numero_factura) AS VARCHAR) FROM fact_factura_draft
    UNION ALL SELECT 18, 'Facturas con error: importe S/ (facturas únicas que existen en invoices)', format('%.2f', COALESCE(SUM(CASE WHEN solo_error AND es_primera_aparicion_numero AND existe_en_invoices THEN monto END), 0)) FROM fact_factura_draft
    UNION ALL SELECT 19, 'Facturas con error: facturas únicas sin importe', CAST(count_if(solo_error AND es_primera_aparicion_numero AND NOT tiene_importe) AS VARCHAR) FROM fact_factura_draft
  )
ORDER BY
  orden
