-- Validación del staging (Task 1): conteos contra modelo_datos_devoluciones.md
-- Archivo generado = stg_bloque_estandar.sql + query de conteos. Ejecutar completo en Athena.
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
  esperado AS (
    SELECT
      *
    FROM
      (
        VALUES
          ('stg_invoice_cases', 20230),
          ('stg_invoice_cases (es_activo)', 19819),
          ('stg_invoices', 18820),
          ('stg_return_letters', 9228),
          ('stg_case_history', 7898),
          ('stg_workflow_states', 8),
          ('stg_reason_types', 2),
          ('stg_insurance_companies', 16),
          ('stg_insurance_blueprints', 16),
          ('stg_sites', 7),
          ('stg_temp_users', 70),
          ('stg_invoice_drafts', 14547)
      ) AS t (tabla, filas_esperadas)
  ),
  obtenido AS (
    SELECT 'stg_invoice_cases' AS tabla, COUNT(*) AS filas FROM stg_invoice_cases
    UNION ALL SELECT 'stg_invoice_cases (es_activo)', count_if (es_activo) FROM stg_invoice_cases
    UNION ALL SELECT 'stg_invoices', COUNT(*) FROM stg_invoices
    UNION ALL SELECT 'stg_return_letters', COUNT(*) FROM stg_return_letters
    UNION ALL SELECT 'stg_case_history', COUNT(*) FROM stg_case_history
    UNION ALL SELECT 'stg_workflow_states', COUNT(*) FROM stg_workflow_states
    UNION ALL SELECT 'stg_reason_types', COUNT(*) FROM stg_reason_types
    UNION ALL SELECT 'stg_insurance_companies', COUNT(*) FROM stg_insurance_companies
    UNION ALL SELECT 'stg_insurance_blueprints', COUNT(*) FROM stg_insurance_blueprints
    UNION ALL SELECT 'stg_sites', COUNT(*) FROM stg_sites
    UNION ALL SELECT 'stg_temp_users', COUNT(*) FROM stg_temp_users
    UNION ALL SELECT 'stg_invoice_drafts', COUNT(*) FROM stg_invoice_drafts
  )
SELECT
  e.tabla,
  e.filas_esperadas,
  o.filas AS filas_obtenidas,
  CASE
    WHEN e.filas_esperadas = o.filas THEN 'OK'
    ELSE 'REVISAR'
  END AS resultado
FROM
  esperado e
  JOIN obtenido o ON o.tabla = e.tabla
ORDER BY
  e.tabla
