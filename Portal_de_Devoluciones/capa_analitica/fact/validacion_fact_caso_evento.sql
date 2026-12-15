-- Validación de fact_caso_evento (Task 5 y reasignaciones de 3.1).
-- Archivo generado: bloque estándar de staging + dim_estado_flujo + fact_caso_devolucion + fact_caso_evento como CTEs + chequeos. Ejecutar completo en Athena.
/*
  BLOQUE DE STAGING ESTÁNDAR - capa analítica de Devoluciones
  -----------------------------------------------------------------
  Se copia al inicio de cada query de dim/ y fact/ (Athena sin permisos para
  crear vistas ni tablas: todo se resuelve con CTEs). Cada query toma solo los
  stg_* que necesita y elimina el resto.

  PARTICIÓN (hardcodeada por ahora): 2026 / 11 / 19 / run_06
    - Todos los stg_* filtran las 4 particiones (partition_0 a partition_3).
    - Para cambiar de partición: buscar y reemplazar los 4 valores en este bloque
      ('2026', '11', '19', 'run_06') y la fecha de la CTE params.
    - En Glue (PySpark) estos valores pasan a ser parámetros del job.

  CONVENCIONES
    - id_* y llaves: VARCHAR (los ids vienen sin tipo estable en la raw).
    - fecha_*: DATE.  ts_*: TIMESTAMP.  es_*: BOOLEAN.
    - Los casts usan TRY_CAST para que un valor inválido dé NULL y no rompa el query.
    - Sin datos personales: no se leen nombres de usuarios, correos ni ARN de blueprints.

  TABLAS RAW NO INCLUIDAS (no las usa ningún indicador del plan):
    case_record, gmail_emails, bedrock_percentage, lambda_errors,
    workflow_rules, workflow_rule_sets, _prisma_migrations.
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
      omni_head_quarter,
      omni_attention_type,
      CAST(omni_invoice_status AS VARCHAR) AS omni_invoice_status,
      omni_last_invoice_status,
      TRY_CAST (CAST(omni_amount AS VARCHAR) AS DOUBLE) AS monto,
      CAST(
        TRY_CAST (CAST(omni_opening_encounter_date AS VARCHAR) AS TIMESTAMP) AS DATE
      ) AS fecha_apertura,
      CAST(
        TRY_CAST (CAST(omni_closing_encounter_date AS VARCHAR) AS TIMESTAMP) AS DATE
      ) AS fecha_cierre,
      CAST(
        TRY_CAST (CAST(omni_insurer_reception_date AS VARCHAR) AS TIMESTAMP) AS DATE
      ) AS fecha_recepcion_aseguradora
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
      AND partition_2 = '19'
      AND partition_3 = 'run_06'
  ),
  stg_case_history AS (
    SELECT
      CAST(id AS VARCHAR) AS id_evento,
      CAST(id_invoice_case AS VARCHAR) AS id_caso,
      CAST(id_workflow_rule AS VARCHAR) AS id_workflow_rule,
      CAST(from_state_id AS VARCHAR) AS from_state_id,
      CAST(to_state_id AS VARCHAR) AS to_state_id,
      CAST(performed_by_user AS VARCHAR) AS performed_by_user,
      LOWER(TRIM(CAST(performed_by_user AS VARCHAR))) AS user_name_norm,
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
      name,
      CAST(is_final_state AS VARCHAR) = 'true' AS es_final,
      CAST(is_init_state AS VARCHAR) = 'true' AS es_inicial,
      CAST(id_reason_type AS VARCHAR) AS id_reason_type
    FROM
      workflow_states
    WHERE
      partition_0 = '2026'
      AND partition_1 = '11'
      AND partition_2 = '19'
      AND partition_3 = 'run_06'
  ),
  stg_reason_types AS (
    SELECT
      CAST(id AS VARCHAR) AS id_reason_type,
      CAST(code AS VARCHAR) AS code,
      description
    FROM
      reason_types
    WHERE
      partition_0 = '2026'
      AND partition_1 = '11'
      AND partition_2 = '19'
      AND partition_3 = 'run_06'
  ),
  stg_insurance_companies AS (
    SELECT
      CAST(id AS VARCHAR) AS id_insurance_company,
      CAST(code AS VARCHAR) AS code,
      name,
      TRY_CAST (CAST(reception_max_days AS VARCHAR) AS INTEGER) AS plazo_dias
    FROM
      insurance_companies
    WHERE
      partition_0 = '2026'
      AND partition_1 = '11'
      AND partition_2 = '19'
      AND partition_3 = 'run_06'
  ),
  stg_insurance_blueprints AS (
    SELECT
      CAST(blueprint_id AS VARCHAR) AS blueprint_id,
      CAST(insurance_company_id AS VARCHAR) AS insurance_company_code,
      blueprint_name,
      display_name
    FROM
      insurance_blueprints
    WHERE
      partition_0 = '2026'
      AND partition_1 = '11'
      AND partition_2 = '19'
      AND partition_3 = 'run_06'
  ),
  stg_sites AS (
    SELECT
      CAST(id AS VARCHAR) AS id_site,
      CAST(code AS VARCHAR) AS code,
      name
    FROM
      sites
    WHERE
      partition_0 = '2026'
      AND partition_1 = '11'
      AND partition_2 = '19'
      AND partition_3 = 'run_06'
  ),
  stg_temp_users AS (
    SELECT
      CAST(id AS VARCHAR) AS id_usuario,
      user_name,
      LOWER(TRIM(CAST(user_name AS VARCHAR))) AS user_name_norm,
      CAST(profiles AS VARCHAR) AS profiles
    FROM
      temp_users
    WHERE
      partition_0 = '2026'
      AND partition_1 = '11'
      AND partition_2 = '19'
      AND partition_3 = 'run_06'
  ),
  stg_invoice_drafts AS (
    SELECT
      CAST(id AS VARCHAR) AS id_draft,
      NULLIF(TRIM(CAST(invoice_number AS VARCHAR)), '') AS invoice_number,
      CAST(id_return_letter AS VARCHAR) AS id_return_letter,
      CAST(process_status AS VARCHAR) AS process_status,
      CAST(id_site AS VARCHAR) AS id_site,
      CAST(id_insurance_company AS VARCHAR) AS id_insurance_company,
      CAST(id_reason_type AS VARCHAR) AS id_reason_type,
      CAST(
        TRY_CAST (CAST(invoice_reception_date AS VARCHAR) AS TIMESTAMP) AS DATE
      ) AS fecha_recepcion_factura,
      CAST(
        TRY_CAST (CAST(iafas_letter_date AS VARCHAR) AS TIMESTAMP) AS DATE
      ) AS fecha_carta,
      TRY_CAST (CAST(created_at AS VARCHAR) AS TIMESTAMP) AS ts_draft
    FROM
      invoice_drafts
    WHERE
      partition_0 = '2026'
      AND partition_1 = '11'
      AND partition_2 = '19'
      AND partition_3 = 'run_06'
  ),
  dim_estado_flujo AS (
WITH
  stg_workflow_states AS (
    SELECT
      CAST(id AS VARCHAR) AS id_estado,
      CAST(code AS VARCHAR) AS code,
      name,
      CAST(is_final_state AS VARCHAR) = 'true' AS es_final,
      CAST(is_init_state AS VARCHAR) = 'true' AS es_inicial,
      CAST(id_reason_type AS VARCHAR) AS id_reason_type
    FROM
      workflow_states
    WHERE
      partition_0 = '2026'
      AND partition_1 = '11'
      AND partition_2 = '19'
      AND partition_3 = 'run_06'
  ),
  base AS (
    SELECT
      id_estado,
      code,
      name,
      id_reason_type,
      es_final,
      es_inicial,
      CASE
        WHEN code LIKE 'ADMIN%' THEN 'Ejecutivo'
        WHEN code LIKE 'BUILDER%' THEN 'Armador'
        WHEN code LIKE 'AUDITOR%' THEN 'Auditor médico'
        ELSE 'Otro'
      END AS rol,
      CASE
        WHEN code LIKE '%PENDING_ASSIGNMENT' THEN 'Sin asignar'
        WHEN code LIKE '%PENDING' THEN 'Pendiente'
        WHEN code LIKE '%IN_PROGRESS' THEN 'En curso'
        WHEN code LIKE '%COMPLETED' THEN 'Completada'
        ELSE 'Otro'
      END AS segmento
    FROM
      stg_workflow_states
  )
  
SELECT
  id_estado,
  code AS codigo_estado,
  name AS estado_portal,
  rol || ' ' || CASE segmento
    WHEN 'Sin asignar' THEN 'pendiente de asignar'
    WHEN 'Pendiente' THEN 'pendiente'
    WHEN 'En curso' THEN 'en proceso'
    WHEN 'Completada' THEN 'completado'
    ELSE ''
  END AS estado_negocio,
  id_reason_type,
  rol,
  segmento,
  CASE segmento
    WHEN 'Sin asignar' THEN 1
    WHEN 'Pendiente' THEN 2
    WHEN 'En curso' THEN 3
    WHEN 'Completada' THEN 4
    ELSE 5
  END AS orden_segmento,
  es_final,
  es_inicial
FROM
  base
ORDER BY
  TRY_CAST (id_estado AS INTEGER)
  ),
  fact_caso_devolucion AS (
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
  fact_caso_evento AS (
WITH
  stg_case_history AS (
    SELECT
      CAST(id AS VARCHAR) AS id_evento,
      CAST(id_invoice_case AS VARCHAR) AS id_caso,
      CAST(id_workflow_rule AS VARCHAR) AS id_workflow_rule,
      CAST(from_state_id AS VARCHAR) AS from_state_id,
      CAST(to_state_id AS VARCHAR) AS to_state_id,
      LOWER(TRIM(CAST(performed_by_user AS VARCHAR))) AS user_name_norm,
      TRY_CAST (CAST("timestamp" AS VARCHAR) AS TIMESTAMP) AS ts_evento
    FROM
      case_history
    WHERE
      partition_0 = '2026'
      AND partition_1 = '11'
      AND partition_2 = '19'
      AND partition_3 = 'run_06'
  ),
  stg_invoice_cases AS (
    SELECT
      CAST(id AS VARCHAR) AS id_caso,
      CAST(id_invoice AS VARCHAR) AS id_invoice,
      CAST(id_return_letter AS VARCHAR) AS id_return_letter,
      CAST(current_state_id AS VARCHAR) AS current_state_id,
      CAST(status AS VARCHAR) = 'true' AS es_activo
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
      TRY_CAST (CAST(omni_amount AS VARCHAR) AS DOUBLE) AS monto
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
      TRY_CAST (CAST(created_at AS VARCHAR) AS TIMESTAMP) AS ts_carta
    FROM
      return_letters
    WHERE
      partition_0 = '2026'
      AND partition_1 = '11'
      AND partition_2 = '19'
      AND partition_3 = 'run_06'
  ),
  stg_workflow_states AS (
    SELECT
      CAST(id AS VARCHAR) AS id_estado,
      CAST(code AS VARCHAR) AS code
    FROM
      workflow_states
    WHERE
      partition_0 = '2026'
      AND partition_1 = '11'
      AND partition_2 = '19'
      AND partition_3 = 'run_06'
  ),
  stg_temp_users AS (
    SELECT
      CAST(id AS VARCHAR) AS id_usuario,
      LOWER(TRIM(CAST(user_name AS VARCHAR))) AS user_name_norm
    FROM
      temp_users
    WHERE
      partition_0 = '2026'
      AND partition_1 = '11'
      AND partition_2 = '19'
      AND partition_3 = 'run_06'
  ),
  eventos AS (
    SELECT
      h.*,
      COALESCE(
        s.code LIKE '%PENDING'
        AND s.code NOT LIKE '%PENDING_ASSIGNMENT',
        FALSE
      ) AS es_asignacion
    FROM
      stg_case_history h
      LEFT JOIN stg_workflow_states s ON s.id_estado = h.to_state_id
  ),
  numerados AS (
    SELECT
      e.*,
      CASE
        WHEN e.es_asignacion THEN ROW_NUMBER() OVER (
          PARTITION BY
            e.id_caso,
            e.es_asignacion
          ORDER BY
            e.ts_evento,
            e.id_evento
        )
      END AS numero_asignacion,
      SUM(CASE WHEN e.es_asignacion THEN 1 ELSE 0 END) OVER (
        PARTITION BY
          e.id_caso
      ) AS n_asignaciones_caso
    FROM
      eventos e
  )
  
SELECT
  n.id_evento,
  n.id_caso,
  n.id_workflow_rule,
  n.from_state_id,
  n.to_state_id,
  n.user_name_norm,
  u.id_usuario,
  u.id_usuario IS NULL AS usuario_sin_match,
  COALESCE(c.es_activo, FALSE) AS es_activo_caso,
  n.es_asignacion,
  n.numero_asignacion,
  n.n_asignaciones_caso,
  COALESCE(n.numero_asignacion > 1, FALSE) AS es_reasignacion,
  COALESCE(n.numero_asignacion = n.n_asignaciones_caso, FALSE) AS es_asignacion_vigente,
  c.id_invoice,
  c.current_state_id,
  CASE
    WHEN sc.code LIKE '%PENDING_ASSIGNMENT' THEN 'Sin asignar'
    WHEN sc.code LIKE '%PENDING' THEN 'Pendiente'
    WHEN sc.code LIKE '%IN_PROGRESS' THEN 'En curso'
    WHEN sc.code LIKE '%COMPLETED' THEN 'Completada'
    ELSE 'Otro'
  END AS segmento_caso,
  i.monto,
  n.ts_evento,
  CAST(n.ts_evento AS DATE) AS fecha_evento,
  CAST(rl.ts_carta AS DATE) AS fecha_devolucion
FROM
  numerados n
  LEFT JOIN stg_temp_users u ON u.user_name_norm = n.user_name_norm
  AND u.id_usuario <> '0'
  LEFT JOIN stg_invoice_cases c ON c.id_caso = n.id_caso
  LEFT JOIN stg_workflow_states sc ON sc.id_estado = c.current_state_id
  LEFT JOIN stg_invoices i ON i.id_invoice = c.id_invoice
  LEFT JOIN stg_return_letters rl ON rl.id_carta = c.id_return_letter
  ),
  checks AS (
    SELECT 'evento: filas' AS chk, '7898' AS esperado, CAST(COUNT(*) AS VARCHAR) FROM fact_caso_evento
    UNION ALL SELECT 'evento: filas = stg_case_history', '0', CAST(ABS(COUNT(*) - (SELECT COUNT(*) FROM stg_case_history)) AS VARCHAR) FROM fact_caso_evento
    UNION ALL SELECT 'evento: id_evento duplicados', '0', CAST(COUNT(*) - COUNT(DISTINCT id_evento) AS VARCHAR) FROM fact_caso_evento
    UNION ALL SELECT 'evento: casos distintos con historial', '3036', CAST(COUNT(DISTINCT id_caso) AS VARCHAR) FROM fact_caso_evento
    UNION ALL SELECT 'evento: eventos sin caso en fact_caso_devolucion', '0', CAST(COUNT(*) AS VARCHAR) FROM fact_caso_evento e LEFT JOIN fact_caso_devolucion f ON f.id_caso = e.id_caso WHERE f.id_caso IS NULL
    UNION ALL SELECT 'evento: es_activo_caso distinto de fact_caso_devolucion.es_activo', '0', CAST(COUNT(*) AS VARCHAR) FROM fact_caso_evento e JOIN fact_caso_devolucion f ON f.id_caso = e.id_caso WHERE e.es_activo_caso <> f.es_activo
    UNION ALL SELECT 'evento: eventos de casos desactivados', '19', CAST(count_if(NOT es_activo_caso) AS VARCHAR) FROM fact_caso_evento
    UNION ALL SELECT 'evento: eventos por regla', '2=3050; 3=2418; 4=2393; 5=24; 6=10; 7=3', array_join(array_agg(id_workflow_rule || '=' || CAST(n AS VARCHAR) ORDER BY TRY_CAST(id_workflow_rule AS INTEGER)), '; ') FROM (SELECT id_workflow_rule, COUNT(*) AS n FROM fact_caso_evento GROUP BY 1)
    UNION ALL SELECT 'evento: transiciones por regla', '2:1>2; 3:2>3; 4:3>4; 5:5>6; 6:6>7; 7:7>8', array_join(array_agg(t ORDER BY TRY_CAST(split_part(t, ':', 1) AS INTEGER)), '; ') FROM (SELECT DISTINCT id_workflow_rule || ':' || from_state_id || '>' || to_state_id AS t FROM fact_caso_evento)
    UNION ALL SELECT 'evento: eventos por mes', '2026-08=688; 2026-09=2821; 2026-10=2933; 2026-11=1456', array_join(array_agg(m || '=' || CAST(n AS VARCHAR) ORDER BY m), '; ') FROM (SELECT date_format(ts_evento, '%Y-%m') AS m, COUNT(*) AS n FROM fact_caso_evento GROUP BY 1)
    UNION ALL SELECT 'evento: completados (regla 4) por mes', '2026-08=192; 2026-09=795; 2026-10=953; 2026-11=453', array_join(array_agg(m || '=' || CAST(n AS VARCHAR) ORDER BY m), '; ') FROM (SELECT date_format(ts_evento, '%Y-%m') AS m, COUNT(*) AS n FROM fact_caso_evento WHERE id_workflow_rule = '4' GROUP BY 1)
    UNION ALL SELECT 'evento: eventos sin match de usuario', '2', CAST(count_if(usuario_sin_match) AS VARCHAR) FROM fact_caso_evento
    UNION ALL SELECT 'evento: usuario_sin_match distinto de id_usuario nulo', '0', CAST(count_if(usuario_sin_match <> (id_usuario IS NULL)) AS VARCHAR) FROM fact_caso_evento
    UNION ALL SELECT 'evento: usuarios sin match', 'bhuaman', COALESCE(array_join(array_sort(array_agg(DISTINCT user_name_norm)), ','), '') FROM fact_caso_evento WHERE usuario_sin_match
    UNION ALL SELECT 'evento: eventos de jcumpa (JCUMPA y jcumpa)', '974', CAST(count_if(user_name_norm = 'jcumpa') AS VARCHAR) FROM fact_caso_evento
    UNION ALL SELECT 'evento: eventos por usuario', 'jcumpa=974; ext_fquispeh=953; ext_epablo=829; amendozao=752; ext_iinga=667; ext_cpoma=653; ext_jdominguezb=617; ext_kquiroz=570; ext_dtenorio=543; ext_aolivares=398; marruea=244; yayvar=174; ext_rzarate=142; cjaicoz=107; ext_rvillanueva=59; ext_fflores=57; ext_nvasquezr=56; janaya=34; ext_mcobenas=24; ext_iarroyo=12; user_executive=7; bhuamanz=6; ext_aalba=6; jcordovac=6; cfarfanp=5; bhuaman=2; kmendezg=1', array_join(array_agg(user_name_norm || '=' || CAST(n AS VARCHAR) ORDER BY n DESC, user_name_norm), '; ') FROM (SELECT user_name_norm, COUNT(*) AS n FROM fact_caso_evento GROUP BY 1)
    UNION ALL SELECT 'evento: asignaciones (regla 2) cuyo usuario = usuario asignado del caso', '2860', CAST(COUNT(*) AS VARCHAR) FROM fact_caso_evento e JOIN fact_caso_devolucion f ON f.id_caso = e.id_caso WHERE e.id_workflow_rule = '2' AND e.id_usuario = f.id_usuario_asignado
    UNION ALL SELECT '2.3 casos distintos con evento a estado final', '2392', CAST(COUNT(DISTINCT e.id_caso) AS VARCHAR) FROM fact_caso_evento e JOIN dim_estado_flujo d ON d.id_estado = e.to_state_id WHERE d.es_final
    UNION ALL SELECT 'asignación: eventos es_asignacion (reglas 2 y 5)', '3074', CAST(count_if(es_asignacion) AS VARCHAR) FROM fact_caso_evento
    UNION ALL SELECT 'asignación: eventos es_asignacion solo en reglas 2 y 5', '0', CAST(count_if(es_asignacion AND id_workflow_rule NOT IN ('2', '5')) AS VARCHAR) FROM fact_caso_evento
    UNION ALL SELECT 'asignación: eventos es_reasignacion', '38', CAST(count_if(es_reasignacion) AS VARCHAR) FROM fact_caso_evento
    UNION ALL SELECT 'asignación: eventos es_asignacion_vigente', '3036', CAST(count_if(es_asignacion_vigente) AS VARCHAR) FROM fact_caso_evento
    UNION ALL SELECT 'asignación: casos con más de una asignación', '38', CAST(COUNT(DISTINCT id_caso) AS VARCHAR) FROM fact_caso_evento WHERE n_asignaciones_caso > 1
    UNION ALL SELECT 'asignación: n_asignaciones del evento = n_asignaciones del caso (discrepancias)', '0', CAST(COUNT(*) AS VARCHAR) FROM (SELECT e.id_caso, MAX(e.n_asignaciones_caso) AS a, MAX(f.n_asignaciones) AS b FROM fact_caso_evento e JOIN fact_caso_devolucion f ON f.id_caso = e.id_caso GROUP BY 1) WHERE a <> b
    UNION ALL SELECT 'asignación: asignaciones vigentes por segmento del caso (casos activos)', 'Completada=2391; En curso=20; Pendiente=429; Sin asignar=177', array_join(array_agg(s || '=' || CAST(n AS VARCHAR) ORDER BY s), '; ') FROM (SELECT segmento_caso AS s, COUNT(*) AS n FROM fact_caso_evento WHERE es_asignacion_vigente AND es_activo_caso GROUP BY 1)
    UNION ALL SELECT 'evento: eventos sin fecha_devolucion', '0', CAST(count_if(fecha_devolucion IS NULL) AS VARCHAR) FROM fact_caso_evento
  )
SELECT
  chk AS verificacion,
  esperado,
  obtenido,
  CASE WHEN esperado = obtenido THEN 'OK' ELSE 'REVISAR' END AS resultado
FROM checks
ORDER BY chk
