-- Validación de fact_caso_devolucion (Tasks 4 y 6 y cambios de negocio).
-- Archivo generado: bloque estándar de staging + 9 dimensiones + fact_caso_devolucion como CTEs + chequeos. Ejecutar completo en Athena.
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
  dim_aseguradora AS (
WITH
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
  )
  
SELECT
  id_insurance_company,
  code AS codigo_aseguradora,
  name AS aseguradora,
  plazo_dias
FROM
  stg_insurance_companies
ORDER BY
  TRY_CAST (id_insurance_company AS INTEGER)
  ),
  dim_sede AS (
WITH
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
  )
  
SELECT
  id_site,
  code AS codigo_sede,
  name AS sede
FROM
  stg_sites
ORDER BY
  TRY_CAST (id_site AS INTEGER)
  ),
  dim_sede_omni AS (
WITH
  stg_invoices AS (
    SELECT
      COALESCE(NULLIF(TRIM(CAST(omni_head_quarter_id AS VARCHAR)), ''), '(sin dato)') AS id_sede_omni,
      NULLIF(TRIM(CAST(omni_head_quarter AS VARCHAR)), '') AS sede_omni,
      NULLIF(CAST(id_site AS VARCHAR), '') AS id_site
    FROM
      invoices
    WHERE
      partition_0 = '2026'
      AND partition_1 = '11'
      AND partition_2 = '19'
      AND partition_3 = 'run_06'
  ),
  stg_sites AS (
    SELECT
      CAST(id AS VARCHAR) AS id_site,
      name
    FROM
      sites
    WHERE
      partition_0 = '2026'
      AND partition_1 = '11'
      AND partition_2 = '19'
      AND partition_3 = 'run_06'
  ),
  agrupado AS (
    SELECT
      id_sede_omni,
      MAX(sede_omni) AS sede_omni,
      CASE
        WHEN id_sede_omni = '(sin dato)' THEN NULL
        ELSE MAX(id_site)
      END AS id_site
    FROM
      stg_invoices
    GROUP BY
      id_sede_omni
  )
  
SELECT
  a.id_sede_omni,
  COALESCE(a.sede_omni, '(sin dato)') AS sede_omni,
  a.id_site,
  s.name AS sede,
  CASE
    WHEN a.id_sede_omni = '(sin dato)' THEN 2
    ELSE 1
  END AS orden
FROM
  agrupado a
  LEFT JOIN stg_sites s ON s.id_site = a.id_site
ORDER BY
  orden,
  sede_omni
  ),
  dim_tipo_devolucion AS (
WITH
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
  )
  
SELECT
  id_reason_type,
  code AS codigo_tipo_devolucion,
  description AS tipo_devolucion
FROM
  stg_reason_types
ORDER BY
  TRY_CAST (id_reason_type AS INTEGER)
  ),
  dim_canal AS (
WITH
  stg_return_letters AS (
    SELECT
      COALESCE(NULLIF(TRIM(CAST(source AS VARCHAR)), ''), '(sin dato)') AS source
    FROM
      return_letters
    WHERE
      partition_0 = '2026'
      AND partition_1 = '11'
      AND partition_2 = '19'
      AND partition_3 = 'run_06'
  )
  
SELECT DISTINCT
  source AS codigo_canal,
  CASE source
    WHEN 'MAIL' THEN 'Correo'
    WHEN 'DRIVE' THEN 'Carga manual'
    ELSE source
  END AS canal_origen,
  CASE source
    WHEN 'MAIL' THEN 1
    WHEN 'DRIVE' THEN 2
    ELSE 3
  END AS orden
FROM
  stg_return_letters
ORDER BY
  orden
  ),
  dim_observacion AS (
WITH
  stg_invoice_cases AS (
    SELECT
      COALESCE(NULLIF(TRIM(CAST(observation AS VARCHAR)), ''), '(sin dato)') AS observation
    FROM
      invoice_cases
    WHERE
      partition_0 = '2026'
      AND partition_1 = '11'
      AND partition_2 = '19'
      AND partition_3 = 'run_06'
  )
  
SELECT DISTINCT
  observation AS codigo_observacion,
  CASE observation
    WHEN 'NO_OBS' THEN 'Sin observación'
    WHEN 'REENTRY' THEN 'Reingreso'
    WHEN 'DUPLICATED' THEN 'Duplicado'
    ELSE observation
  END AS observacion,
  CASE observation
    WHEN 'NO_OBS' THEN 1
    WHEN 'REENTRY' THEN 2
    WHEN 'DUPLICATED' THEN 3
    ELSE 4
  END AS orden
FROM
  stg_invoice_cases
ORDER BY
  orden,
  codigo_observacion
  ),
  dim_tipo_atencion AS (
WITH
  stg_invoices AS (
    SELECT
      COALESCE(NULLIF(TRIM(CAST(omni_attention_type AS VARCHAR)), ''), '(sin dato)') AS tipo_atencion
    FROM
      invoices
    WHERE
      partition_0 = '2026'
      AND partition_1 = '11'
      AND partition_2 = '19'
      AND partition_3 = 'run_06'
  )
  
SELECT DISTINCT
  tipo_atencion,
  CASE tipo_atencion
    WHEN 'CEX' THEN 1
    WHEN 'URG' THEN 2
    WHEN 'HOSP' THEN 3
    WHEN '(sin dato)' THEN 5
    ELSE 4
  END AS orden
FROM
  stg_invoices
ORDER BY
  orden,
  tipo_atencion
  ),
  dim_estado_sap AS (
WITH
  stg_invoices AS (
    SELECT
      COALESCE(NULLIF(TRIM(CAST(omni_last_invoice_status AS VARCHAR)), ''), '(vacío)') AS estado_sap
    FROM
      invoices
    WHERE
      partition_0 = '2026'
      AND partition_1 = '11'
      AND partition_2 = '19'
      AND partition_3 = 'run_06'
  )
  
SELECT DISTINCT
  estado_sap,
  CASE estado_sap
    WHEN 'EMITIDO' THEN 1
    WHEN 'ENVIADO' THEN 2
    WHEN 'RECIBIDO' THEN 3
    WHEN 'DEVUELTO' THEN 4
    WHEN '(vacío)' THEN 6
    ELSE 5
  END AS orden
FROM
  stg_invoices
ORDER BY
  orden,
  estado_sap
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
  meses AS (
    SELECT
      CAST(date_add('month', -n, date_trunc('month', (SELECT fecha_corte FROM params))) AS TIMESTAMP) AS mes_inicio,
      CAST(date_add('month', 1 - n, date_trunc('month', (SELECT fecha_corte FROM params))) AS TIMESTAMP) AS corte
    FROM UNNEST(sequence(0, 5)) AS t (n)
  ),
  r28 AS (
    SELECT
      date_format(m.mes_inicio, '%Y-%m') AS mes,
      COUNT(*) AS abiertos,
      count_if(COALESCE(f.ts_inicio < m.corte, FALSE)) AS en_curso,
      count_if(NOT COALESCE(f.ts_inicio < m.corte, FALSE) AND COALESCE(f.ts_asignado < m.corte, FALSE)) AS pendientes,
      count_if(NOT COALESCE(f.ts_inicio < m.corte, FALSE) AND NOT COALESCE(f.ts_asignado < m.corte, FALSE)) AS sin_asignar
    FROM meses m
    CROSS JOIN fact_caso_devolucion f
    WHERE f.es_activo AND f.ts_devolucion < m.corte AND (f.ts_completado IS NULL OR f.ts_completado >= m.corte)
    GROUP BY m.mes_inicio
  ),
  ref_r11 AS (
    SELECT * FROM (VALUES
      ('Armador pendiente de asignar', CAST(8740 AS BIGINT), CAST(8365 AS BIGINT), CAST(19768057.69 AS DOUBLE)),
      ('Administrativo pendiente de asignar', CAST(8237 AS BIGINT), CAST(7760 AS BIGINT), CAST(17991088.58 AS DOUBLE)),
      ('Administrativo completado', CAST(2391 AS BIGINT), CAST(2359 AS BIGINT), CAST(3979760.21 AS DOUBLE)),
      ('Administrativo pendiente', CAST(423 AS BIGINT), CAST(423 AS BIGINT), CAST(868259.03 AS DOUBLE)),
      ('Administrativo en proceso', CAST(13 AS BIGINT), CAST(13 AS BIGINT), CAST(18356.72 AS DOUBLE)),
      ('Armador en proceso', CAST(7 AS BIGINT), CAST(7 AS BIGINT), CAST(8037.3 AS DOUBLE)),
      ('Armador pendiente', CAST(6 AS BIGINT), CAST(6 AS BIGINT), CAST(5700.77 AS DOUBLE)),
      ('Auditor de asignar', CAST(2 AS BIGINT), CAST(2 AS BIGINT), CAST(5146.97 AS DOUBLE))
    ) AS t (label, casos, facturas, monto)
  ),
  obt_r11 AS (
    SELECT d.estado_portal AS label, COUNT(*) AS casos, COUNT(DISTINCT f.id_invoice) AS facturas, SUM(f.monto) AS monto FROM fact_caso_devolucion f JOIN dim_estado_flujo d ON d.id_estado = f.current_state_id WHERE f.es_activo GROUP BY 1
  ),
  ref_r12 AS (
    SELECT * FROM (VALUES
      ('Pacífico EPS', CAST(10340 AS BIGINT), CAST(NULL AS BIGINT), CAST(19206951.93 AS DOUBLE)),
      ('Pacífico Seguros y Reaseguros', CAST(2830 AS BIGINT), CAST(NULL AS BIGINT), CAST(5789540.18 AS DOUBLE)),
      ('Mapfre EPS', CAST(1063 AS BIGINT), CAST(NULL AS BIGINT), CAST(4666179.33 AS DOUBLE)),
      ('Rimac Seguros', CAST(806 AS BIGINT), CAST(NULL AS BIGINT), CAST(4339825.05 AS DOUBLE)),
      ('Rimac EPS', CAST(2851 AS BIGINT), CAST(NULL AS BIGINT), CAST(4128423.55 AS DOUBLE)),
      ('Mapfre Seguros', CAST(485 AS BIGINT), CAST(NULL AS BIGINT), CAST(1995404.75 AS DOUBLE)),
      ('Sanitas Perú EPS', CAST(1318 AS BIGINT), CAST(NULL AS BIGINT), CAST(1975090.54 AS DOUBLE)),
      ('Interseguro', CAST(81 AS BIGINT), CAST(NULL AS BIGINT), CAST(471198.51 AS DOUBLE)),
      ('Chubb Seguros', CAST(42 AS BIGINT), CAST(NULL AS BIGINT), CAST(71793.43 AS DOUBLE)),
      ('Serv Agua Potab y Alcant de Lima-Sedapal', CAST(2 AS BIGINT), CAST(NULL AS BIGINT), CAST(NULL AS DOUBLE)),
      ('Servicios Industriales de la Marina S.a', CAST(1 AS BIGINT), CAST(NULL AS BIGINT), CAST(NULL AS DOUBLE))
    ) AS t (label, casos, facturas, monto)
  ),
  obt_r12 AS (
    SELECT d.aseguradora AS label, COUNT(*) AS casos, COUNT(DISTINCT f.id_invoice) AS facturas, SUM(f.monto) AS monto FROM fact_caso_devolucion f JOIN dim_aseguradora d ON d.id_insurance_company = f.id_insurance_company WHERE f.es_activo GROUP BY 1
  ),
  ref_r14 AS (
    SELECT * FROM (VALUES
      ('Médico', CAST(14972 AS BIGINT), CAST(NULL AS BIGINT), CAST(31945206.51 AS DOUBLE)),
      ('Administrativo', CAST(4847 AS BIGINT), CAST(NULL AS BIGINT), CAST(10699200.76 AS DOUBLE))
    ) AS t (label, casos, facturas, monto)
  ),
  obt_r14 AS (
    SELECT d.tipo_devolucion AS label, COUNT(*) AS casos, COUNT(DISTINCT f.id_invoice) AS facturas, SUM(f.monto) AS monto FROM fact_caso_devolucion f JOIN dim_tipo_devolucion d ON d.id_reason_type = f.id_reason_type WHERE f.es_activo GROUP BY 1
  ),
  ref_r19 AS (
    SELECT * FROM (VALUES
      ('Delgado', CAST(9332 AS BIGINT), CAST(NULL AS BIGINT), CAST(20299897.31 AS DOUBLE)),
      ('Vallesur', CAST(6543 AS BIGINT), CAST(NULL AS BIGINT), CAST(8958555.42 AS DOUBLE)),
      ('GSP Trujillo', CAST(1420 AS BIGINT), CAST(NULL AS BIGINT), CAST(5139085.97 AS DOUBLE)),
      ('Miraflores', CAST(761 AS BIGINT), CAST(NULL AS BIGINT), CAST(4453351.24 AS DOUBLE)),
      ('Oncocenter', CAST(486 AS BIGINT), CAST(NULL AS BIGINT), CAST(1913530.57 AS DOUBLE)),
      ('Bellavista', CAST(1126 AS BIGINT), CAST(NULL AS BIGINT), CAST(1790716.11 AS DOUBLE)),
      ('Servimedicos', CAST(151 AS BIGINT), CAST(NULL AS BIGINT), CAST(89270.65 AS DOUBLE))
    ) AS t (label, casos, facturas, monto)
  ),
  obt_r19 AS (
    SELECT d.sede AS label, COUNT(*) AS casos, COUNT(DISTINCT f.id_invoice) AS facturas, SUM(f.monto) AS monto FROM fact_caso_devolucion f JOIN dim_sede d ON d.id_site = f.id_site WHERE f.es_activo GROUP BY 1
  ),
  ref_rat AS (
    SELECT * FROM (VALUES
      ('URG', CAST(6003 AS BIGINT), CAST(NULL AS BIGINT), CAST(8447441.1599999741 AS DOUBLE)),
      ('CEX', CAST(12130 AS BIGINT), CAST(NULL AS BIGINT), CAST(12118332.250000123 AS DOUBLE)),
      ('HOSP', CAST(1649 AS BIGINT), CAST(NULL AS BIGINT), CAST(22078633.860000033 AS DOUBLE)),
      ('(sin dato)', CAST(37 AS BIGINT), CAST(NULL AS BIGINT), CAST(NULL AS DOUBLE))
    ) AS t (label, casos, facturas, monto)
  ),
  obt_rat AS (
    SELECT d.tipo_atencion AS label, COUNT(*) AS casos, COUNT(DISTINCT f.id_invoice) AS facturas, SUM(f.monto) AS monto FROM fact_caso_devolucion f JOIN dim_tipo_atencion d ON d.tipo_atencion = f.tipo_atencion WHERE f.es_activo GROUP BY 1
  ),
  ref_rcan AS (
    SELECT * FROM (VALUES
      ('Correo', CAST(15890 AS BIGINT), CAST(NULL AS BIGINT), CAST(NULL AS DOUBLE)),
      ('Carga manual', CAST(3929 AS BIGINT), CAST(NULL AS BIGINT), CAST(NULL AS DOUBLE))
    ) AS t (label, casos, facturas, monto)
  ),
  obt_rcan AS (
    SELECT d.canal_origen AS label, COUNT(*) AS casos, COUNT(DISTINCT f.id_invoice) AS facturas, SUM(f.monto) AS monto FROM fact_caso_devolucion f JOIN dim_canal d ON d.codigo_canal = f.codigo_canal WHERE f.es_activo GROUP BY 1
  ),
  ref_rsap AS (
    SELECT * FROM (VALUES
      ('RECIBIDO', CAST(10830 AS BIGINT), CAST(NULL AS BIGINT), CAST(NULL AS DOUBLE)),
      ('DEVUELTO', CAST(8924 AS BIGINT), CAST(NULL AS BIGINT), CAST(NULL AS DOUBLE)),
      ('(vacío)', CAST(37 AS BIGINT), CAST(NULL AS BIGINT), CAST(NULL AS DOUBLE)),
      ('ENVIADO', CAST(23 AS BIGINT), CAST(NULL AS BIGINT), CAST(NULL AS DOUBLE)),
      ('EMITIDO', CAST(5 AS BIGINT), CAST(NULL AS BIGINT), CAST(NULL AS DOUBLE))
    ) AS t (label, casos, facturas, monto)
  ),
  obt_rsap AS (
    SELECT d.estado_sap AS label, COUNT(*) AS casos, COUNT(DISTINCT f.id_invoice) AS facturas, SUM(f.monto) AS monto FROM fact_caso_devolucion f JOIN dim_estado_sap d ON d.estado_sap = f.estado_sap WHERE f.es_activo GROUP BY 1
  ),
  ref_robs AS (
    SELECT * FROM (VALUES
      ('Sin observación', CAST(18528 AS BIGINT), CAST(NULL AS BIGINT), CAST(NULL AS DOUBLE)),
      ('Reingreso', CAST(861 AS BIGINT), CAST(NULL AS BIGINT), CAST(NULL AS DOUBLE)),
      ('Duplicado', CAST(429 AS BIGINT), CAST(NULL AS BIGINT), CAST(NULL AS DOUBLE)),
      ('INDETERMINATE', CAST(1 AS BIGINT), CAST(NULL AS BIGINT), CAST(NULL AS DOUBLE))
    ) AS t (label, casos, facturas, monto)
  ),
  obt_robs AS (
    SELECT d.observacion AS label, COUNT(*) AS casos, COUNT(DISTINCT f.id_invoice) AS facturas, SUM(f.monto) AS monto FROM fact_caso_devolucion f JOIN dim_observacion d ON d.codigo_observacion = f.codigo_observacion WHERE f.es_activo GROUP BY 1
  ),
  ref_rctl AS (
    SELECT * FROM (VALUES
      ('Dentro de fecha', CAST(15230 AS BIGINT), CAST(NULL AS BIGINT), CAST(NULL AS DOUBLE)),
      ('Fuera de fecha', CAST(4589 AS BIGINT), CAST(NULL AS BIGINT), CAST(NULL AS DOUBLE))
    ) AS t (label, casos, facturas, monto)
  ),
  obt_rctl AS (
    SELECT CASE WHEN f.fuera_de_fecha THEN 'Fuera de fecha' ELSE 'Dentro de fecha' END AS label, COUNT(*) AS casos, COUNT(DISTINCT f.id_invoice) AS facturas, SUM(f.monto) AS monto FROM fact_caso_devolucion f WHERE f.es_activo GROUP BY 1
  ),
  ref_rsomni AS (
    SELECT * FROM (VALUES
      ('Clinica Delgado', CAST(9319 AS BIGINT), CAST(NULL AS BIGINT), CAST(NULL AS DOUBLE)),
      ('Sede OC Corpac', CAST(417 AS BIGINT), CAST(NULL AS BIGINT), CAST(NULL AS DOUBLE)),
      ('C.Servimédicos', CAST(149 AS BIGINT), CAST(NULL AS BIGINT), CAST(NULL AS DOUBLE)),
      ('Clinica Valle Sur', CAST(6531 AS BIGINT), CAST(NULL AS BIGINT), CAST(NULL AS DOUBLE)),
      ('C.Mirafl: Las Dalias', CAST(760 AS BIGINT), CAST(NULL AS BIGINT), CAST(NULL AS DOUBLE)),
      ('C.Sipan', CAST(1358 AS BIGINT), CAST(NULL AS BIGINT), CAST(NULL AS DOUBLE)),
      ('Of: Bellavista (207)', CAST(1120 AS BIGINT), CAST(NULL AS BIGINT), CAST(NULL AS DOUBLE)),
      ('Clinica Camino Real', CAST(61 AS BIGINT), CAST(NULL AS BIGINT), CAST(NULL AS DOUBLE)),
      ('Sede OC C.Oncosalud', CAST(32 AS BIGINT), CAST(NULL AS BIGINT), CAST(NULL AS DOUBLE)),
      ('Sede OC San Borja', CAST(22 AS BIGINT), CAST(NULL AS BIGINT), CAST(NULL AS DOUBLE)),
      ('(sin dato)', CAST(37 AS BIGINT), CAST(NULL AS BIGINT), CAST(NULL AS DOUBLE)),
      ('Sede OC San Isidro', CAST(11 AS BIGINT), CAST(NULL AS BIGINT), CAST(NULL AS DOUBLE)),
      ('Sede OC C.Delgado', CAST(2 AS BIGINT), CAST(NULL AS BIGINT), CAST(NULL AS DOUBLE))
    ) AS t (label, casos, facturas, monto)
  ),
  obt_rsomni AS (
    SELECT d.sede_omni AS label, COUNT(*) AS casos, COUNT(DISTINCT f.id_invoice) AS facturas, SUM(f.monto) AS monto FROM fact_caso_devolucion f JOIN dim_sede_omni d ON d.id_sede_omni = f.id_sede_omni WHERE f.es_activo GROUP BY 1
  ),
  ref_rimp AS (
    SELECT * FROM (VALUES
      ('d. 1,000 a 5,000', CAST(7783 AS BIGINT), CAST(NULL AS BIGINT), CAST(13592482.75000002 AS DOUBLE)),
      ('c. 500 a 1,000', CAST(6961 AS BIGINT), CAST(NULL AS BIGINT), CAST(5294639.279999977 AS DOUBLE)),
      ('a. hasta 250', CAST(2010 AS BIGINT), CAST(NULL AS BIGINT), CAST(258923.73999999973 AS DOUBLE)),
      ('e. 5,000 a 10,000', CAST(572 AS BIGINT), CAST(NULL AS BIGINT), CAST(4168518.9299999964 AS DOUBLE)),
      ('f. 10,000 a 20,000', CAST(449 AS BIGINT), CAST(NULL AS BIGINT), CAST(6235379.859999992 AS DOUBLE)),
      ('g. 20,000 a 30,000', CAST(166 AS BIGINT), CAST(NULL AS BIGINT), CAST(3992186.3499999992 AS DOUBLE)),
      ('b. 250 a 500', CAST(1696 AS BIGINT), CAST(NULL AS BIGINT), CAST(616001.81000000041 AS DOUBLE)),
      ('i. más de 50,000', CAST(56 AS BIGINT), CAST(NULL AS BIGINT), CAST(5039353.9699999988 AS DOUBLE)),
      ('h. 30,000 a 50,000', CAST(89 AS BIGINT), CAST(NULL AS BIGINT), CAST(3446920.58 AS DOUBLE)),
      ('(sin monto)', CAST(37 AS BIGINT), CAST(NULL AS BIGINT), CAST(NULL AS DOUBLE))
    ) AS t (label, casos, facturas, monto)
  ),
  obt_rimp AS (
    SELECT f.rango_importe AS label, COUNT(*) AS casos, COUNT(DISTINCT f.id_invoice) AS facturas, SUM(f.monto) AS monto FROM fact_caso_devolucion f WHERE f.es_activo GROUP BY 1
  ),
  checks AS (
    SELECT 'fact: filas' AS chk, '20230' AS esperado, CAST(COUNT(*) AS VARCHAR) FROM fact_caso_devolucion
    UNION ALL SELECT 'fact: filas = stg_invoice_cases', '0', CAST(ABS(COUNT(*) - (SELECT COUNT(*) FROM stg_invoice_cases)) AS VARCHAR) FROM fact_caso_devolucion
    UNION ALL SELECT 'fact: casos activos', '19819', CAST(count_if(es_activo) AS VARCHAR) FROM fact_caso_devolucion
    UNION ALL SELECT 'fact: casos desactivados', '411', CAST(count_if(NOT es_activo) AS VARCHAR) FROM fact_caso_devolucion
    UNION ALL SELECT 'fact: desactivados con motivo DEACTIVATED_BY_USER', '411', CAST(count_if(NOT es_activo AND motivo_baja = 'DEACTIVATED_BY_USER') AS VARCHAR) FROM fact_caso_devolucion
    UNION ALL SELECT 'fact: id_caso duplicados', '0', CAST(COUNT(*) - COUNT(DISTINCT id_caso) AS VARCHAR) FROM fact_caso_devolucion
    UNION ALL SELECT 'fact: casos sin carta (ts_devolucion nulo)', '0', CAST(count_if(ts_devolucion IS NULL) AS VARCHAR) FROM fact_caso_devolucion
    UNION ALL SELECT 'fact: casos sin factura en invoices', '0', CAST(COUNT(*) AS VARCHAR) FROM fact_caso_devolucion f LEFT JOIN stg_invoices i ON i.id_invoice = f.id_invoice WHERE i.id_invoice IS NULL
    UNION ALL SELECT 'fact: fecha_corte única', '2026-11-19', COALESCE(array_join(array_sort(array_agg(DISTINCT CAST(fecha_corte AS VARCHAR))), ','), '') FROM fact_caso_devolucion
    UNION ALL SELECT '1.1 y 2.1 total de facturas distintas (casos activos)', '18556', CAST(COUNT(DISTINCT id_invoice) AS VARCHAR) FROM fact_caso_devolucion WHERE es_activo
    UNION ALL SELECT '1.1 y 2.1 monto total (casos activos)', '42644407.27', CASE WHEN abs(SUM(monto) - 42644407.27) < 0.05 THEN '42644407.27' ELSE format('%.2f', SUM(monto)) END FROM fact_caso_devolucion WHERE es_activo
    UNION ALL SELECT '1.17 facturas distintas (todos los casos)', '18820', CAST(COUNT(DISTINCT id_invoice) AS VARCHAR) FROM fact_caso_devolucion
    UNION ALL SELECT '1.17 facturas con datos OMNI', '18764', CAST(COUNT(DISTINCT id_invoice) FILTER (WHERE tiene_datos_omni) AS VARCHAR) FROM fact_caso_devolucion
    UNION ALL SELECT '1.17 importe de facturas con datos OMNI', '40228830.45', CASE WHEN abs(SUM(m) - 40228830.45) < 0.05 THEN '40228830.45' ELSE format('%.2f', SUM(m)) END FROM (SELECT id_invoice, MAX(monto) AS m FROM fact_caso_devolucion WHERE tiene_datos_omni GROUP BY id_invoice)
    UNION ALL SELECT '0.10 casos activos dentro de fecha sin fecha de recepción', '1393', CAST(count_if(NOT fuera_de_fecha AND fecha_recepcion_factura IS NULL) AS VARCHAR) FROM fact_caso_devolucion WHERE es_activo
    UNION ALL SELECT '0.10 casos activos fuera de fecha sin fecha de recepción', '723', CAST(count_if(fuera_de_fecha AND fecha_recepcion_factura IS NULL) AS VARCHAR) FROM fact_caso_devolucion WHERE es_activo
    UNION ALL SELECT '0.14 fecha_ref_apertura en HOSP = cierre o apertura (discrepancias)', '0', CAST(count_if(NOT (fecha_ref_apertura IS NOT DISTINCT FROM COALESCE(fecha_cierre, fecha_apertura))) AS VARCHAR) FROM fact_caso_devolucion WHERE tipo_atencion = 'HOSP'
    UNION ALL SELECT '0.14 fecha_ref_apertura fuera de HOSP = apertura (discrepancias)', '0', CAST(count_if(NOT (fecha_ref_apertura IS NOT DISTINCT FROM fecha_apertura)) AS VARCHAR) FROM fact_caso_devolucion WHERE tipo_atencion <> 'HOSP'
    UNION ALL SELECT '1.1 casos, facturas y monto por estado del portal (casos activos) (diferencias)', '0', COALESCE(array_join(array_sort(array_agg(COALESCE(r.label, o.label))), ', '), '0') FROM ref_r11 r FULL OUTER JOIN obt_r11 o ON o.label = r.label WHERE r.label IS NULL OR o.label IS NULL OR (r.casos IS NOT NULL AND o.casos <> r.casos) OR (r.facturas IS NOT NULL AND o.facturas <> r.facturas) OR (r.monto IS NOT NULL AND (o.monto IS NULL OR abs(o.monto - r.monto) > 0.05))
    UNION ALL SELECT '1.2 casos y monto por aseguradora (casos activos) (diferencias)', '0', COALESCE(array_join(array_sort(array_agg(COALESCE(r.label, o.label))), ', '), '0') FROM ref_r12 r FULL OUTER JOIN obt_r12 o ON o.label = r.label WHERE r.label IS NULL OR o.label IS NULL OR (r.casos IS NOT NULL AND o.casos <> r.casos) OR (r.facturas IS NOT NULL AND o.facturas <> r.facturas) OR (r.monto IS NOT NULL AND (o.monto IS NULL OR abs(o.monto - r.monto) > 0.05))
    UNION ALL SELECT '1.4 casos y monto por tipo de devolución (casos activos) (diferencias)', '0', COALESCE(array_join(array_sort(array_agg(COALESCE(r.label, o.label))), ', '), '0') FROM ref_r14 r FULL OUTER JOIN obt_r14 o ON o.label = r.label WHERE r.label IS NULL OR o.label IS NULL OR (r.casos IS NOT NULL AND o.casos <> r.casos) OR (r.facturas IS NOT NULL AND o.facturas <> r.facturas) OR (r.monto IS NOT NULL AND (o.monto IS NULL OR abs(o.monto - r.monto) > 0.05))
    UNION ALL SELECT '1.9 casos y monto por sede (casos activos) (diferencias)', '0', COALESCE(array_join(array_sort(array_agg(COALESCE(r.label, o.label))), ', '), '0') FROM ref_r19 r FULL OUTER JOIN obt_r19 o ON o.label = r.label WHERE r.label IS NULL OR o.label IS NULL OR (r.casos IS NOT NULL AND o.casos <> r.casos) OR (r.facturas IS NOT NULL AND o.facturas <> r.facturas) OR (r.monto IS NOT NULL AND (o.monto IS NULL OR abs(o.monto - r.monto) > 0.05))
    UNION ALL SELECT '1.5 casos y monto por tipo de atención (casos activos; esperado de la extracción, el CSV de 1.5 está inflado) (diferencias)', '0', COALESCE(array_join(array_sort(array_agg(COALESCE(r.label, o.label))), ', '), '0') FROM ref_rat r FULL OUTER JOIN obt_rat o ON o.label = r.label WHERE r.label IS NULL OR o.label IS NULL OR (r.casos IS NOT NULL AND o.casos <> r.casos) OR (r.facturas IS NOT NULL AND o.facturas <> r.facturas) OR (r.monto IS NOT NULL AND (o.monto IS NULL OR abs(o.monto - r.monto) > 0.05))
    UNION ALL SELECT '0.5 y 1.6 casos por canal de origen (casos activos) (diferencias)', '0', COALESCE(array_join(array_sort(array_agg(COALESCE(r.label, o.label))), ', '), '0') FROM ref_rcan r FULL OUTER JOIN obt_rcan o ON o.label = r.label WHERE r.label IS NULL OR o.label IS NULL OR (r.casos IS NOT NULL AND o.casos <> r.casos) OR (r.facturas IS NOT NULL AND o.facturas <> r.facturas) OR (r.monto IS NOT NULL AND (o.monto IS NULL OR abs(o.monto - r.monto) > 0.05))
    UNION ALL SELECT '0.8 casos por estado SAP (casos activos) (diferencias)', '0', COALESCE(array_join(array_sort(array_agg(COALESCE(r.label, o.label))), ', '), '0') FROM ref_rsap r FULL OUTER JOIN obt_rsap o ON o.label = r.label WHERE r.label IS NULL OR o.label IS NULL OR (r.casos IS NOT NULL AND o.casos <> r.casos) OR (r.facturas IS NOT NULL AND o.facturas <> r.facturas) OR (r.monto IS NOT NULL AND (o.monto IS NULL OR abs(o.monto - r.monto) > 0.05))
    UNION ALL SELECT '0.9 casos por observación (casos activos) (diferencias)', '0', COALESCE(array_join(array_sort(array_agg(COALESCE(r.label, o.label))), ', '), '0') FROM ref_robs r FULL OUTER JOIN obt_robs o ON o.label = r.label WHERE r.label IS NULL OR o.label IS NULL OR (r.casos IS NOT NULL AND o.casos <> r.casos) OR (r.facturas IS NOT NULL AND o.facturas <> r.facturas) OR (r.monto IS NOT NULL AND (o.monto IS NULL OR abs(o.monto - r.monto) > 0.05))
    UNION ALL SELECT '0.10 casos por control de fecha (casos activos) (diferencias)', '0', COALESCE(array_join(array_sort(array_agg(COALESCE(r.label, o.label))), ', '), '0') FROM ref_rctl r FULL OUTER JOIN obt_rctl o ON o.label = r.label WHERE r.label IS NULL OR o.label IS NULL OR (r.casos IS NOT NULL AND o.casos <> r.casos) OR (r.facturas IS NOT NULL AND o.facturas <> r.facturas) OR (r.monto IS NOT NULL AND (o.monto IS NULL OR abs(o.monto - r.monto) > 0.05))
    UNION ALL SELECT '0.2 casos por sede de OMNI (casos activos) (diferencias)', '0', COALESCE(array_join(array_sort(array_agg(COALESCE(r.label, o.label))), ', '), '0') FROM ref_rsomni r FULL OUTER JOIN obt_rsomni o ON o.label = r.label WHERE r.label IS NULL OR o.label IS NULL OR (r.casos IS NOT NULL AND o.casos <> r.casos) OR (r.facturas IS NOT NULL AND o.facturas <> r.facturas) OR (r.monto IS NOT NULL AND (o.monto IS NULL OR abs(o.monto - r.monto) > 0.05))
    UNION ALL SELECT '0.15 casos y monto por rango de importe (rangos del negocio, casos activos) (diferencias)', '0', COALESCE(array_join(array_sort(array_agg(COALESCE(r.label, o.label))), ', '), '0') FROM ref_rimp r FULL OUTER JOIN obt_rimp o ON o.label = r.label WHERE r.label IS NULL OR o.label IS NULL OR (r.casos IS NOT NULL AND o.casos <> r.casos) OR (r.facturas IS NOT NULL AND o.facturas <> r.facturas) OR (r.monto IS NOT NULL AND (o.monto IS NULL OR abs(o.monto - r.monto) > 0.05))
    UNION ALL SELECT '0.7 fecha desde, fecha hasta, casos y facturas (casos activos)', '2026-02-11|2026-11-19|19819|18556', CAST(MIN(fecha_devolucion) AS VARCHAR) || '|' || CAST(MAX(fecha_devolucion) AS VARCHAR) || '|' || CAST(COUNT(*) AS VARCHAR) || '|' || CAST(COUNT(DISTINCT id_invoice) AS VARCHAR) FROM fact_caso_devolucion WHERE es_activo
    UNION ALL SELECT '2.3 casos completados (casos activos)', '2392', CAST(count_if(ts_completado IS NOT NULL) AS VARCHAR) FROM fact_caso_devolucion WHERE es_activo
    UNION ALL SELECT '2.3 días promedio de gestión', '7.0', format('%.1f', ROUND(AVG(dias_gestion), 1)) FROM fact_caso_devolucion WHERE es_activo AND ts_completado IS NOT NULL
    UNION ALL SELECT '2.3 días mediana de gestión', '4.1', format('%.1f', ROUND(approx_percentile(dias_gestion, 0.5), 1)) FROM fact_caso_devolucion WHERE es_activo AND ts_completado IS NOT NULL
    UNION ALL SELECT 'fact: dias_gestion nulo solo si no hay ts_completado (discrepancias)', '0', CAST(count_if((dias_gestion IS NULL) <> (ts_completado IS NULL)) AS VARCHAR) FROM fact_caso_devolucion
    UNION ALL SELECT '2.7 casos completados y días promedio por mes de llegada de la carta (extracción)', '2026-08=392|13.3; 2026-09=719|8.5; 2026-10=916|4.9; 2026-11=365|2.2', array_join(array_agg(m || '=' || CAST(n AS VARCHAR) || '|' || format('%.1f', ROUND(d, 1)) ORDER BY m), '; ') FROM (SELECT date_format(fecha_devolucion, '%Y-%m') AS m, COUNT(*) AS n, AVG(dias_gestion) AS d FROM fact_caso_devolucion WHERE es_activo AND ts_completado IS NOT NULL GROUP BY 1)
    UNION ALL SELECT '2.8 casos abiertos por mes de llegada de la carta (abiertos|en curso|pendientes|sin asignar)', '2026-06=6849|0|0|6849; 2026-07=7155|0|0|7155; 2026-08=9514|1|110|9403; 2026-09=12827|20|452|12355; 2026-10=15634|28|507|15099; 2026-11=17427|35|590|16802', array_join(array_agg(mes || '=' || CAST(abiertos AS VARCHAR) || '|' || CAST(en_curso AS VARCHAR) || '|' || CAST(pendientes AS VARCHAR) || '|' || CAST(sin_asignar AS VARCHAR) ORDER BY mes), '; ') FROM r28
    UNION ALL SELECT '1.11 adherencia administrativa por mes de llegada (CSV: base|gestionadas|%)', '2026-02=535|0|0.0; 2026-03=62|0|0.0; 2026-04=79|0|0.0; 2026-05=115|0|0.0; 2026-06=48|0|0.0; 2026-07=16|0|0.0; 2026-08=467|364|77.9; 2026-09=910|703|77.3; 2026-10=1039|905|87.1; 2026-11=575|366|63.7; TOTAL=3846|2338|60.8', array_join(array_agg(p || '=' || CAST(t AS VARCHAR) || '|' || CAST(g AS VARCHAR) || '|' || format('%.1f', ROUND(100.0 * g / t, 1)) ORDER BY p), '; ') FROM (SELECT date_format(fecha_devolucion, '%Y-%m') AS p, COUNT(*) AS t, count_if(es_gestionado) AS g FROM fact_caso_devolucion WHERE es_activo AND es_base_adherencia AND id_reason_type = '2' GROUP BY 1 UNION ALL SELECT 'TOTAL', COUNT(*), count_if(es_gestionado) FROM fact_caso_devolucion WHERE es_activo AND es_base_adherencia AND id_reason_type = '2')
    UNION ALL SELECT '1.11 adherencia general (administrativos y médicos) por mes de llegada (base|gestionadas|%)', '2026-02=932|0|0.0; 2026-03=1314|0|0.0; 2026-04=1146|0|0.0; 2026-05=578|0|0.0; 2026-06=375|0|0.0; 2026-07=135|0|0.0; 2026-08=2082|364|17.5; 2026-09=3568|709|19.9; 2026-10=3268|906|27.7; 2026-11=1832|366|20.0; TOTAL=15230|2345|15.4', array_join(array_agg(p || '=' || CAST(t AS VARCHAR) || '|' || CAST(g AS VARCHAR) || '|' || format('%.1f', ROUND(100.0 * g / t, 1)) ORDER BY p), '; ') FROM (SELECT date_format(fecha_devolucion, '%Y-%m') AS p, COUNT(*) AS t, count_if(es_gestionado) AS g FROM fact_caso_devolucion WHERE es_activo AND es_base_adherencia GROUP BY 1 UNION ALL SELECT 'TOTAL', COUNT(*), count_if(es_gestionado) FROM fact_caso_devolucion WHERE es_activo AND es_base_adherencia)
    UNION ALL SELECT '1.11 adherencia total por tipo (base|gestionadas|%)', 'Administrativo=3846|2338|60.8; Médico=11384|7|0.1', array_join(array_agg(t || '=' || CAST(n AS VARCHAR) || '|' || CAST(g AS VARCHAR) || '|' || format('%.1f', ROUND(100.0 * g / n, 1)) ORDER BY t), '; ') FROM (SELECT CASE WHEN id_reason_type = '2' THEN 'Administrativo' ELSE 'Médico' END AS t, COUNT(*) AS n, count_if(es_gestionado) AS g FROM fact_caso_devolucion WHERE es_activo AND es_base_adherencia GROUP BY 1)
    UNION ALL SELECT '2.2 cumplimiento: total|completadas|pendientes|%', 'Administrativo=4847|2391|436|49.3; Médico=14972|0|13|0.0; TOTAL=19819|2391|449|12.1', array_join(array_agg(t || '=' || CAST(n AS VARCHAR) || '|' || CAST(c AS VARCHAR) || '|' || CAST(p AS VARCHAR) || '|' || format('%.1f', ROUND(100.0 * c / n, 1)) ORDER BY t), '; ') FROM (SELECT CASE WHEN f.id_reason_type = '1' THEN 'Médico' ELSE 'Administrativo' END AS t, COUNT(*) AS n, count_if(d.segmento = 'Completada') AS c, count_if(d.segmento IN ('Pendiente', 'En curso')) AS p FROM fact_caso_devolucion f JOIN dim_estado_flujo d ON d.id_estado = f.current_state_id WHERE f.es_activo GROUP BY 1 UNION ALL SELECT 'TOTAL', COUNT(*), count_if(d.segmento = 'Completada'), count_if(d.segmento IN ('Pendiente', 'En curso')) FROM fact_caso_devolucion f JOIN dim_estado_flujo d ON d.id_estado = f.current_state_id WHERE f.es_activo)
    UNION ALL SELECT '0.12 casos <= 30 días reproduciendo el corte del CSV (2026-11-23)', '3135', CAST(count_if(dias_desde_carta + date_diff('day', fecha_corte, DATE '2026-11-23') <= 30) AS VARCHAR) FROM fact_caso_devolucion WHERE es_activo
    UNION ALL SELECT '0.14 casos <= 180 días reproduciendo el corte del CSV (2026-11-23)', '11710', CAST(count_if(dias_desde_apertura + date_diff('day', fecha_corte, DATE '2026-11-23') <= 180) AS VARCHAR) FROM fact_caso_devolucion WHERE es_activo
    UNION ALL SELECT '0.12 rango_antiguedad_carta al corte 2026-11-19 (casos activos)', '<= 30 días=3868; > 30 días=15951', array_join(array_agg(rango_antiguedad_carta || '=' || CAST(n AS VARCHAR) ORDER BY rango_antiguedad_carta), '; ') FROM (SELECT rango_antiguedad_carta, COUNT(*) AS n FROM fact_caso_devolucion WHERE es_activo GROUP BY 1)
    UNION ALL SELECT '0.14 rango_antiguedad_apertura al corte 2026-11-19 (casos activos)', '(sin fecha)=37; <= 180 días=11828; > 180 días=7954', array_join(array_agg(rango_antiguedad_apertura || '=' || CAST(n AS VARCHAR) ORDER BY rango_antiguedad_apertura), '; ') FROM (SELECT rango_antiguedad_apertura, COUNT(*) AS n FROM fact_caso_devolucion WHERE es_activo GROUP BY 1)
    UNION ALL SELECT 'flags: es_completado (casos activos)', '2391', CAST(count_if(es_completado) AS VARCHAR) FROM fact_caso_devolucion WHERE es_activo
    UNION ALL SELECT 'flags: es_gestionado (casos activos)', '2411', CAST(count_if(es_gestionado) AS VARCHAR) FROM fact_caso_devolucion WHERE es_activo
    UNION ALL SELECT 'flags: es_base_adherencia = dentro de fecha, ambos tipos (casos activos)', '15230', CAST(count_if(es_base_adherencia) AS VARCHAR) FROM fact_caso_devolucion WHERE es_activo
    UNION ALL SELECT 'flags: es_reingreso (casos activos)', '861', CAST(count_if(es_reingreso) AS VARCHAR) FROM fact_caso_devolucion WHERE es_activo
    UNION ALL SELECT 'flags: es_duplicado (casos activos)', '429', CAST(count_if(es_duplicado) AS VARCHAR) FROM fact_caso_devolucion WHERE es_activo
    UNION ALL SELECT 'reasignación: casos por n_asignaciones (todos los casos)', '0=17194; 1=2998; 2=38', array_join(array_agg(CAST(n_asignaciones AS VARCHAR) || '=' || CAST(c AS VARCHAR) ORDER BY CAST(n_asignaciones AS VARCHAR)), '; ') FROM (SELECT n_asignaciones, COUNT(*) AS c FROM fact_caso_devolucion GROUP BY 1)
    UNION ALL SELECT 'reasignación: casos con es_reasignado (todos los casos)', '38', CAST(count_if(es_reasignado) AS VARCHAR) FROM fact_caso_devolucion
    UNION ALL SELECT 'reasignación: casos con es_reasignado (casos activos)', '38', CAST(count_if(es_reasignado) AS VARCHAR) FROM fact_caso_devolucion WHERE es_activo
    UNION ALL SELECT 'sede OMNI: id_sede_omni por caso (casos activos)', '9001=9319; 4001=6531; 5004=1358; 6201=1120; 5001=760; 2001=417; 5003=149; 3001=61; (sin dato)=37; 2013=32; 2015=22; 2007=11; 2014=2', array_join(array_agg(id_sede_omni || '=' || CAST(n AS VARCHAR) ORDER BY n DESC, id_sede_omni), '; ') FROM (SELECT id_sede_omni, COUNT(*) AS n FROM fact_caso_devolucion WHERE es_activo GROUP BY 1)
    UNION ALL SELECT 'integridad: casos sin sede de OMNI en dim_sede_omni', '0', CAST(COUNT(*) AS VARCHAR) FROM fact_caso_devolucion f LEFT JOIN dim_sede_omni d ON d.id_sede_omni = f.id_sede_omni WHERE d.id_sede_omni IS NULL
  )
SELECT
  chk AS verificacion,
  esperado,
  obtenido,
  CASE WHEN esperado = obtenido THEN 'OK' ELSE 'REVISAR' END AS resultado
FROM checks
ORDER BY chk
