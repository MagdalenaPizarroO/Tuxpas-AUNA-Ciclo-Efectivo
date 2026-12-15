-- Validación integral de indicadores sobre la capa analítica (Task 9 y cambios de negocio).
-- Archivo generado: bloque estándar de staging + dimensiones + fact_caso_devolucion y fact_caso_evento como CTEs + chequeos. Ejecutar completo en Athena.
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
  dim_usuario AS (
WITH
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
  perfiles AS (
    SELECT
      id_usuario,
      user_name_norm,
      profiles,
      transform (
        filter (
          split (COALESCE(profiles, ''), ','),
          x -> TRIM(x) <> ''
        ),
        x -> TRIM(x)
      ) AS lista
    FROM
      stg_temp_users
    WHERE
      id_usuario <> '0'
  ),
  flags AS (
    SELECT
      id_usuario,
      user_name_norm,
      profiles AS perfiles,
      cardinality (lista) AS n_perfiles,
      contains (lista, 'invoice-return:exe-admin') AS es_exe_admin,
      contains (lista, 'invoice-return:supervisor') AS es_supervisor,
      contains (lista, 'invoice-return:builder') AS es_builder,
      contains (lista, 'invoice-return:auditor') AS es_auditor
    FROM
      perfiles
  )
  
SELECT
  id_usuario,
  user_name_norm,
  perfiles,
  es_exe_admin,
  es_supervisor,
  es_builder,
  es_auditor,
  n_perfiles,
  CASE
    WHEN es_supervisor THEN 'Supervisor'
    WHEN es_auditor THEN 'Auditor médico'
    WHEN es_builder THEN 'Armador'
    WHEN es_exe_admin THEN 'Ejecutivo'
    ELSE 'Sin perfil'
  END AS perfil_principal
FROM
  flags
UNION ALL
SELECT
  '0',
  '(sin asignar)',
  CAST(NULL AS VARCHAR),
  FALSE,
  FALSE,
  FALSE,
  FALSE,
  CAST(0 AS BIGINT),
  'Sin asignar'
ORDER BY
  TRY_CAST (id_usuario AS INTEGER)
  ),
  dim_fecha AS (
WITH
  params AS (
    SELECT
      DATE '2026-11-19' AS fecha_corte
  ),
  stg_invoice_cases AS (
    SELECT
      CAST(
        TRY_CAST (CAST(created_at AS VARCHAR) AS TIMESTAMP) AS DATE
      ) AS fecha
    FROM
      invoice_cases
    WHERE
      partition_0 = '2026'
      AND partition_1 = '11'
      AND partition_2 = '19'
      AND partition_3 = 'run_06'
  ),
  stg_return_letters AS (
    SELECT
      CAST(
        TRY_CAST (CAST(created_at AS VARCHAR) AS TIMESTAMP) AS DATE
      ) AS fecha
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
      CAST(
        TRY_CAST (CAST("timestamp" AS VARCHAR) AS TIMESTAMP) AS DATE
      ) AS fecha
    FROM
      case_history
    WHERE
      partition_0 = '2026'
      AND partition_1 = '11'
      AND partition_2 = '19'
      AND partition_3 = 'run_06'
  ),
  fechas_datos AS (
    SELECT fecha FROM stg_invoice_cases
    UNION ALL
    SELECT fecha FROM stg_return_letters
    UNION ALL
    SELECT fecha FROM stg_case_history
  ),
  rango AS (
    SELECT
      date_trunc ('year', MIN(d.fecha)) AS desde,
      date_add (
        'day',
        -1,
        date_add (
          'year',
          1,
          date_trunc ('year', GREATEST(MAX(d.fecha), MAX(p.fecha_corte)))
        )
      ) AS hasta,
      MAX(p.fecha_corte) AS fecha_corte
    FROM
      fechas_datos d
      CROSS JOIN params p
  ),
  dias AS (
    SELECT
      CAST(t.d AS DATE) AS fecha,
      r.fecha_corte
    FROM
      rango r
      CROSS JOIN UNNEST (sequence (r.desde, r.hasta, INTERVAL '1' DAY)) AS t (d)
  )
  
SELECT
  fecha,
  year (fecha) AS anio,
  quarter (fecha) AS trimestre,
  month (fecha) AS mes_num,
  CASE month (fecha)
    WHEN 1 THEN 'Enero'
    WHEN 2 THEN 'Febrero'
    WHEN 3 THEN 'Marzo'
    WHEN 4 THEN 'Abril'
    WHEN 5 THEN 'Mayo'
    WHEN 6 THEN 'Junio'
    WHEN 7 THEN 'Julio'
    WHEN 8 THEN 'Agosto'
    WHEN 9 THEN 'Septiembre'
    WHEN 10 THEN 'Octubre'
    WHEN 11 THEN 'Noviembre'
    ELSE 'Diciembre'
  END AS mes_nombre,
  date_format (fecha, '%Y-%m') AS anio_mes,
  year (fecha) * 100 + month (fecha) AS anio_mes_orden,
  date_trunc ('month', fecha) AS inicio_mes,
  day (fecha) AS dia_mes,
  day_of_week (fecha) AS dia_semana_num,
  CASE day_of_week (fecha)
    WHEN 1 THEN 'Lunes'
    WHEN 2 THEN 'Martes'
    WHEN 3 THEN 'Miércoles'
    WHEN 4 THEN 'Jueves'
    WHEN 5 THEN 'Viernes'
    WHEN 6 THEN 'Sábado'
    ELSE 'Domingo'
  END AS dia_semana_nombre,
  day_of_week (fecha) >= 6 AS es_fin_de_semana,
  week (fecha) AS semana_iso,
  fecha = fecha_corte AS es_fecha_corte,
  fecha > fecha_corte AS es_futuro,
  date_diff ('day', fecha, fecha_corte) AS dias_desde_corte,
  date_diff (
    'month',
    date_trunc ('month', fecha),
    date_trunc ('month', fecha_corte)
  ) AS meses_desde_corte
FROM
  dias
ORDER BY
  fecha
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
  ref_r02 AS (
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
  obt_r02 AS (
    SELECT d.sede_omni AS label, COUNT(*) AS casos, COUNT(DISTINCT f.id_invoice) AS facturas, SUM(f.monto) AS monto FROM fact_caso_devolucion f JOIN dim_sede_omni d ON d.id_sede_omni = f.id_sede_omni WHERE f.es_activo GROUP BY 1
  ),
  ref_r06 AS (
    SELECT * FROM (VALUES
      ('Armador pendiente de asignar', CAST(8740 AS BIGINT), CAST(NULL AS BIGINT), CAST(NULL AS DOUBLE)),
      ('Administrativo pendiente de asignar', CAST(8237 AS BIGINT), CAST(NULL AS BIGINT), CAST(NULL AS DOUBLE)),
      ('Administrativo completado', CAST(2391 AS BIGINT), CAST(NULL AS BIGINT), CAST(NULL AS DOUBLE)),
      ('Administrativo pendiente', CAST(423 AS BIGINT), CAST(NULL AS BIGINT), CAST(NULL AS DOUBLE)),
      ('Administrativo en proceso', CAST(13 AS BIGINT), CAST(NULL AS BIGINT), CAST(NULL AS DOUBLE)),
      ('Armador en proceso', CAST(7 AS BIGINT), CAST(NULL AS BIGINT), CAST(NULL AS DOUBLE)),
      ('Armador pendiente', CAST(6 AS BIGINT), CAST(NULL AS BIGINT), CAST(NULL AS DOUBLE)),
      ('Auditor de asignar', CAST(2 AS BIGINT), CAST(NULL AS BIGINT), CAST(NULL AS DOUBLE))
    ) AS t (label, casos, facturas, monto)
  ),
  obt_r06 AS (
    SELECT d.estado_portal AS label, COUNT(*) AS casos, COUNT(DISTINCT f.id_invoice) AS facturas, SUM(f.monto) AS monto FROM fact_caso_devolucion f JOIN dim_estado_flujo d ON d.id_estado = f.current_state_id WHERE f.es_activo GROUP BY 1
  ),
  ref_r06n AS (
    SELECT * FROM (VALUES
      ('Armador pendiente de asignar', CAST(8740 AS BIGINT), CAST(NULL AS BIGINT), CAST(NULL AS DOUBLE)),
      ('Ejecutivo pendiente de asignar', CAST(8237 AS BIGINT), CAST(NULL AS BIGINT), CAST(NULL AS DOUBLE)),
      ('Ejecutivo completado', CAST(2391 AS BIGINT), CAST(NULL AS BIGINT), CAST(NULL AS DOUBLE)),
      ('Ejecutivo pendiente', CAST(423 AS BIGINT), CAST(NULL AS BIGINT), CAST(NULL AS DOUBLE)),
      ('Ejecutivo en proceso', CAST(13 AS BIGINT), CAST(NULL AS BIGINT), CAST(NULL AS DOUBLE)),
      ('Auditor médico pendiente de asignar', CAST(2 AS BIGINT), CAST(NULL AS BIGINT), CAST(NULL AS DOUBLE)),
      ('Armador pendiente', CAST(6 AS BIGINT), CAST(NULL AS BIGINT), CAST(NULL AS DOUBLE)),
      ('Armador en proceso', CAST(7 AS BIGINT), CAST(NULL AS BIGINT), CAST(NULL AS DOUBLE))
    ) AS t (label, casos, facturas, monto)
  ),
  obt_r06n AS (
    SELECT d.estado_negocio AS label, COUNT(*) AS casos, COUNT(DISTINCT f.id_invoice) AS facturas, SUM(f.monto) AS monto FROM fact_caso_devolucion f JOIN dim_estado_flujo d ON d.id_estado = f.current_state_id WHERE f.es_activo GROUP BY 1
  ),
  ref_r17 AS (
    SELECT * FROM (VALUES
      ('2026-02|Administrativo', CAST(631 AS BIGINT), CAST(631 AS BIGINT), CAST(NULL AS DOUBLE)),
      ('2026-02|Médico', CAST(633 AS BIGINT), CAST(613 AS BIGINT), CAST(NULL AS DOUBLE)),
      ('2026-03|Administrativo', CAST(72 AS BIGINT), CAST(72 AS BIGINT), CAST(NULL AS DOUBLE)),
      ('2026-03|Médico', CAST(1840 AS BIGINT), CAST(1832 AS BIGINT), CAST(NULL AS DOUBLE)),
      ('2026-04|Administrativo', CAST(99 AS BIGINT), CAST(99 AS BIGINT), CAST(NULL AS DOUBLE)),
      ('2026-04|Médico', CAST(1565 AS BIGINT), CAST(1523 AS BIGINT), CAST(NULL AS DOUBLE)),
      ('2026-05|Administrativo', CAST(192 AS BIGINT), CAST(192 AS BIGINT), CAST(NULL AS DOUBLE)),
      ('2026-05|Médico', CAST(1227 AS BIGINT), CAST(1222 AS BIGINT), CAST(NULL AS DOUBLE)),
      ('2026-06|Administrativo', CAST(72 AS BIGINT), CAST(72 AS BIGINT), CAST(NULL AS DOUBLE)),
      ('2026-06|Médico', CAST(518 AS BIGINT), CAST(517 AS BIGINT), CAST(NULL AS DOUBLE)),
      ('2026-07|Administrativo', CAST(31 AS BIGINT), CAST(31 AS BIGINT), CAST(NULL AS DOUBLE)),
      ('2026-07|Médico', CAST(275 AS BIGINT), CAST(274 AS BIGINT), CAST(NULL AS DOUBLE)),
      ('2026-08|Administrativo', CAST(705 AS BIGINT), CAST(677 AS BIGINT), CAST(NULL AS DOUBLE)),
      ('2026-08|Médico', CAST(1845 AS BIGINT), CAST(1713 AS BIGINT), CAST(NULL AS DOUBLE)),
      ('2026-09|Administrativo', CAST(1190 AS BIGINT), CAST(1177 AS BIGINT), CAST(NULL AS DOUBLE)),
      ('2026-09|Médico', CAST(2918 AS BIGINT), CAST(2914 AS BIGINT), CAST(NULL AS DOUBLE)),
      ('2026-10|Administrativo', CAST(1159 AS BIGINT), CAST(1135 AS BIGINT), CAST(NULL AS DOUBLE)),
      ('2026-10|Médico', CAST(2601 AS BIGINT), CAST(2570 AS BIGINT), CAST(NULL AS DOUBLE)),
      ('2026-11|Administrativo', CAST(696 AS BIGINT), CAST(695 AS BIGINT), CAST(NULL AS DOUBLE)),
      ('2026-11|Médico', CAST(1550 AS BIGINT), CAST(1547 AS BIGINT), CAST(NULL AS DOUBLE))
    ) AS t (label, casos, facturas, monto)
  ),
  obt_r17 AS (
    SELECT date_format(f.fecha_devolucion, '%Y-%m') || '|' || t.tipo_devolucion AS label, COUNT(*) AS casos, COUNT(DISTINCT f.id_invoice) AS facturas, SUM(f.monto) AS monto FROM fact_caso_devolucion f JOIN dim_tipo_devolucion t ON t.id_reason_type = f.id_reason_type WHERE f.es_activo GROUP BY 1
  ),
  ref_r18 AS (
    SELECT * FROM (VALUES
      ('2026-02|Administrativo', CAST(NULL AS BIGINT), CAST(NULL AS BIGINT), CAST(1422477.18 AS DOUBLE)),
      ('2026-02|Médico', CAST(NULL AS BIGINT), CAST(NULL AS BIGINT), CAST(1142854.06 AS DOUBLE)),
      ('2026-03|Administrativo', CAST(NULL AS BIGINT), CAST(NULL AS BIGINT), CAST(334542.5 AS DOUBLE)),
      ('2026-03|Médico', CAST(NULL AS BIGINT), CAST(NULL AS BIGINT), CAST(4401529.35 AS DOUBLE)),
      ('2026-04|Administrativo', CAST(NULL AS BIGINT), CAST(NULL AS BIGINT), CAST(824098.36 AS DOUBLE)),
      ('2026-04|Médico', CAST(NULL AS BIGINT), CAST(NULL AS BIGINT), CAST(2788978.34 AS DOUBLE)),
      ('2026-05|Administrativo', CAST(NULL AS BIGINT), CAST(NULL AS BIGINT), CAST(1022250.73 AS DOUBLE)),
      ('2026-05|Médico', CAST(NULL AS BIGINT), CAST(NULL AS BIGINT), CAST(1834235.5 AS DOUBLE)),
      ('2026-06|Administrativo', CAST(NULL AS BIGINT), CAST(NULL AS BIGINT), CAST(131240.72 AS DOUBLE)),
      ('2026-06|Médico', CAST(NULL AS BIGINT), CAST(NULL AS BIGINT), CAST(1106228.19 AS DOUBLE)),
      ('2026-07|Administrativo', CAST(NULL AS BIGINT), CAST(NULL AS BIGINT), CAST(48686.89 AS DOUBLE)),
      ('2026-07|Médico', CAST(NULL AS BIGINT), CAST(NULL AS BIGINT), CAST(630151.18 AS DOUBLE)),
      ('2026-08|Administrativo', CAST(NULL AS BIGINT), CAST(NULL AS BIGINT), CAST(1854480.88 AS DOUBLE)),
      ('2026-08|Médico', CAST(NULL AS BIGINT), CAST(NULL AS BIGINT), CAST(3411019.12 AS DOUBLE)),
      ('2026-09|Administrativo', CAST(NULL AS BIGINT), CAST(NULL AS BIGINT), CAST(1795735.43 AS DOUBLE)),
      ('2026-09|Médico', CAST(NULL AS BIGINT), CAST(NULL AS BIGINT), CAST(7372808.58 AS DOUBLE)),
      ('2026-10|Administrativo', CAST(NULL AS BIGINT), CAST(NULL AS BIGINT), CAST(2028855.09 AS DOUBLE)),
      ('2026-10|Médico', CAST(NULL AS BIGINT), CAST(NULL AS BIGINT), CAST(5712955.4 AS DOUBLE)),
      ('2026-11|Administrativo', CAST(NULL AS BIGINT), CAST(NULL AS BIGINT), CAST(1236832.98 AS DOUBLE)),
      ('2026-11|Médico', CAST(NULL AS BIGINT), CAST(NULL AS BIGINT), CAST(3544446.79 AS DOUBLE))
    ) AS t (label, casos, facturas, monto)
  ),
  obt_r18 AS (
    SELECT date_format(f.fecha_devolucion, '%Y-%m') || '|' || t.tipo_devolucion AS label, COUNT(*) AS casos, COUNT(DISTINCT f.id_invoice) AS facturas, SUM(f.monto) AS monto FROM fact_caso_devolucion f JOIN dim_tipo_devolucion t ON t.id_reason_type = f.id_reason_type WHERE f.es_activo GROUP BY 1
  ),
  ref_r24 AS (
    SELECT * FROM (VALUES
      ('Ejecutivo', CAST(NULL AS BIGINT), CAST(NULL AS BIGINT), CAST(22857464.54 AS DOUBLE)),
      ('Armador', CAST(NULL AS BIGINT), CAST(NULL AS BIGINT), CAST(19781795.76 AS DOUBLE)),
      ('Auditor médico', CAST(NULL AS BIGINT), CAST(NULL AS BIGINT), CAST(5146.97 AS DOUBLE))
    ) AS t (label, casos, facturas, monto)
  ),
  obt_r24 AS (
    SELECT d.rol AS label, COUNT(*) AS casos, COUNT(DISTINCT f.id_invoice) AS facturas, SUM(f.monto) AS monto FROM fact_caso_devolucion f JOIN dim_estado_flujo d ON d.id_estado = f.current_state_id WHERE f.es_activo GROUP BY 1
  ),
  ref_r31 AS (
    SELECT * FROM (VALUES
      ('ext_iinga', CAST(NULL AS BIGINT), CAST(NULL AS BIGINT), CAST(176386.06999999998 AS DOUBLE)),
      ('amendozao', CAST(NULL AS BIGINT), CAST(NULL AS BIGINT), CAST(845645.69999999949 AS DOUBLE)),
      ('yayvar', CAST(NULL AS BIGINT), CAST(NULL AS BIGINT), CAST(68801.219999999987 AS DOUBLE)),
      ('ext_nvasquezr', CAST(NULL AS BIGINT), CAST(NULL AS BIGINT), CAST(60660.560000000005 AS DOUBLE)),
      ('ext_cpoma', CAST(NULL AS BIGINT), CAST(NULL AS BIGINT), CAST(485787.21999999956 AS DOUBLE)),
      ('kmendezg', CAST(NULL AS BIGINT), CAST(NULL AS BIGINT), CAST(557.72 AS DOUBLE)),
      ('ext_iarroyo', CAST(NULL AS BIGINT), CAST(NULL AS BIGINT), CAST(225.13 AS DOUBLE)),
      ('bhuaman', CAST(NULL AS BIGINT), CAST(NULL AS BIGINT), CAST(960.31999999999994 AS DOUBLE)),
      ('bhuamanz', CAST(NULL AS BIGINT), CAST(NULL AS BIGINT), CAST(14852.869999999999 AS DOUBLE)),
      ('ext_aalba', CAST(NULL AS BIGINT), CAST(NULL AS BIGINT), CAST(2312.1 AS DOUBLE)),
      ('ext_fflores', CAST(NULL AS BIGINT), CAST(NULL AS BIGINT), CAST(42567.30999999999 AS DOUBLE)),
      ('ext_epablo', CAST(NULL AS BIGINT), CAST(NULL AS BIGINT), CAST(235011.53999999992 AS DOUBLE)),
      ('ext_kquiroz', CAST(NULL AS BIGINT), CAST(NULL AS BIGINT), CAST(125142.84 AS DOUBLE)),
      ('ext_jdominguezb', CAST(NULL AS BIGINT), CAST(NULL AS BIGINT), CAST(199359.98999999996 AS DOUBLE)),
      ('jcumpa', CAST(NULL AS BIGINT), CAST(NULL AS BIGINT), CAST(982923.33999999962 AS DOUBLE)),
      ('ext_aolivares', CAST(NULL AS BIGINT), CAST(NULL AS BIGINT), CAST(459108.12999999971 AS DOUBLE)),
      ('cfarfanp', CAST(NULL AS BIGINT), CAST(NULL AS BIGINT), CAST(3836.78 AS DOUBLE)),
      ('marruea', CAST(NULL AS BIGINT), CAST(NULL AS BIGINT), CAST(442600.94000000024 AS DOUBLE)),
      ('ext_rvillanueva', CAST(NULL AS BIGINT), CAST(NULL AS BIGINT), CAST(115781.6 AS DOUBLE)),
      ('janaya', CAST(NULL AS BIGINT), CAST(NULL AS BIGINT), CAST(22224.639999999996 AS DOUBLE)),
      ('ext_mcobenas', CAST(NULL AS BIGINT), CAST(NULL AS BIGINT), CAST(55706.189999999995 AS DOUBLE)),
      ('ext_fquispeh', CAST(NULL AS BIGINT), CAST(NULL AS BIGINT), CAST(258019.39999999967 AS DOUBLE)),
      ('ext_rzarate', CAST(NULL AS BIGINT), CAST(NULL AS BIGINT), CAST(75864.95 AS DOUBLE)),
      ('cjaicoz', CAST(NULL AS BIGINT), CAST(NULL AS BIGINT), CAST(271100.44000000012 AS DOUBLE)),
      ('ext_dtenorio', CAST(NULL AS BIGINT), CAST(NULL AS BIGINT), CAST(241183.90000000005 AS DOUBLE)),
      ('jcordovac', CAST(NULL AS BIGINT), CAST(NULL AS BIGINT), CAST(6775.4699999999993 AS DOUBLE)),
      ('user_executive', CAST(NULL AS BIGINT), CAST(NULL AS BIGINT), CAST(15667.02 AS DOUBLE))
    ) AS t (label, casos, facturas, monto)
  ),
  obt_r31 AS (
    SELECT e.user_name_norm AS label, COUNT(*) AS casos, COUNT(DISTINCT e.id_invoice) AS facturas, SUM(e.monto) AS monto FROM fact_caso_evento e WHERE e.es_asignacion AND e.es_activo_caso GROUP BY 1
  ),
  checks AS (
    SELECT '0.11 buscador por factura o encounter (casos activos)' AS chk, '8914|01-0F770-0624457|28653821|NO_OBS|4000.44; 9160|01-0F770-0624457|28653821|DUPLICATED|4000.44' AS esperado, COALESCE(array_join(array_sort(array_agg(f.id_caso || '|' || f.invoice_number_normalized || '|' || CAST(f.omni_encounter AS VARCHAR) || '|' || f.codigo_observacion || '|' || format('%.2f', f.monto))), '; '), '') FROM fact_caso_devolucion f WHERE f.es_activo AND (f.invoice_number_normalized = '01-0F770-0624457' OR CAST(f.omni_encounter AS VARCHAR) = '28653821')
    UNION ALL SELECT '1.10 ranking de aseguradoras (rank monto|rank casos|casos)', 'Chubb Seguros=9|9|42; Interseguro=8|8|81; Mapfre EPS=3|5|1063; Mapfre Seguros=6|7|485; Pacífico EPS=1|1|10340; Pacífico Seguros y Reaseguros=2|3|2830; Rimac EPS=5|2|2851; Rimac Seguros=4|6|806; Sanitas Perú EPS=7|4|1318; Serv Agua Potab y Alcant de Lima-Sedapal=10|10|2; Servicios Industriales de la Marina S.a=10|11|1', array_join(array_agg(aseguradora || '=' || CAST(rm AS VARCHAR) || '|' || CAST(rc AS VARCHAR) || '|' || CAST(casos AS VARCHAR) ORDER BY aseguradora), '; ') FROM (SELECT aseguradora, casos, RANK() OVER (ORDER BY monto DESC) AS rm, RANK() OVER (ORDER BY casos DESC) AS rc FROM (SELECT a.aseguradora, COUNT(*) AS casos, SUM(f.monto) AS monto FROM fact_caso_devolucion f JOIN dim_aseguradora a ON a.id_insurance_company = f.id_insurance_company WHERE f.es_activo GROUP BY 1))
    UNION ALL SELECT '2.1 igual a 1.1: casos|facturas|monto (casos activos)', '19819|18556|42644407.27', CAST(COUNT(*) AS VARCHAR) || '|' || CAST(COUNT(DISTINCT id_invoice) AS VARCHAR) || '|' || format('%.2f', SUM(monto)) FROM fact_caso_devolucion WHERE es_activo
    UNION ALL SELECT '2.4 casos por rol y segmento (total|sin asignar|pendientes|en curso|completadas)', 'Armador=8753|8740|6|7|0; Auditor médico=2|2|0|0|0; Ejecutivo=11064|8237|423|13|2391', array_join(array_agg(rol || '=' || CAST(t AS VARCHAR) || '|' || CAST(sa AS VARCHAR) || '|' || CAST(p AS VARCHAR) || '|' || CAST(ec AS VARCHAR) || '|' || CAST(c AS VARCHAR) ORDER BY rol), '; ') FROM (SELECT d.rol, COUNT(*) AS t, count_if(d.segmento = 'Sin asignar') AS sa, count_if(d.segmento = 'Pendiente') AS p, count_if(d.segmento = 'En curso') AS ec, count_if(d.segmento = 'Completada') AS c FROM fact_caso_devolucion f JOIN dim_estado_flujo d ON d.id_estado = f.current_state_id WHERE f.es_activo GROUP BY 1)
    UNION ALL SELECT '3.1 por ejecutivo, por eventos de asignación (asignadas|reasignadas|pendientes|en curso|completadas|productividad %|avance %)', 'amendozao=300|3|62|2|224|74.7|75.3; bhuaman=2|0|1|0|1|50.0|50.0; bhuamanz=2|0|0|0|1|50.0|50.0; cfarfanp=2|0|0|1|1|50.0|100.0; cjaicoz=39|0|2|0|34|87.2|87.2; ext_aalba=2|0|0|0|2|100.0|100.0; ext_aolivares=147|0|12|0|125|85.0|85.0; ext_cpoma=255|0|0|0|190|74.5|74.5; ext_dtenorio=244|0|85|3|148|60.7|61.9; ext_epablo=318|3|56|1|255|80.2|80.5; ext_fflores=29|0|13|0|14|48.3|48.3; ext_fquispeh=366|2|47|0|293|80.1|80.1; ext_iarroyo=4|0|0|0|4|100.0|100.0; ext_iinga=241|1|24|0|213|88.4|88.4; ext_jdominguezb=231|0|35|0|190|82.3|82.3; ext_kquiroz=190|0|0|0|188|98.9|98.9; ext_mcobenas=12|0|2|0|6|50.0|50.0; ext_nvasquezr=21|0|1|3|16|76.2|90.5; ext_rvillanueva=25|0|7|0|17|68.0|68.0; ext_rzarate=54|27|2|0|44|81.5|81.5; janaya=14|0|0|3|6|42.9|64.3; jcordovac=2|0|0|0|2|100.0|100.0; jcumpa=353|1|20|7|305|86.4|88.4; kmendezg=1|0|0|0|1|100.0|100.0; marruea=126|1|40|0|58|46.0|46.0; user_executive=3|0|1|0|2|66.7|66.7; yayvar=72|0|19|0|51|70.8|70.8', array_join(array_agg(u || '=' || CAST(n AS VARCHAR) || '|' || CAST(re AS VARCHAR) || '|' || CAST(p AS VARCHAR) || '|' || CAST(ec AS VARCHAR) || '|' || CAST(c AS VARCHAR) || '|' || format('%.1f', ROUND(100.0 * c / n, 1)) || '|' || format('%.1f', ROUND(100.0 * (ec + c) / n, 1)) ORDER BY u), '; ') FROM (SELECT user_name_norm AS u, COUNT(*) AS n, count_if(es_reasignacion) AS re, count_if(es_asignacion_vigente AND segmento_caso = 'Pendiente') AS p, count_if(es_asignacion_vigente AND segmento_caso = 'En curso') AS ec, count_if(es_asignacion_vigente AND segmento_caso = 'Completada') AS c FROM fact_caso_evento WHERE es_asignacion AND es_activo_caso GROUP BY 1)
    UNION ALL SELECT '3.1 total de asignaciones (eventos de casos activos)', '3055', CAST(COUNT(*) AS VARCHAR) FROM fact_caso_evento WHERE es_asignacion AND es_activo_caso
    UNION ALL SELECT '3.1 usuarios con asignaciones sin match en temp_users (levantar la mano)', 'bhuaman', COALESCE(array_join(array_sort(array_agg(DISTINCT user_name_norm)), ','), '') FROM fact_caso_evento WHERE es_asignacion AND es_activo_caso AND usuario_sin_match
    UNION ALL SELECT '3.1 casos activos con usuario asignado hoy (referencia, no es el criterio de asignadas)', '2852', CAST(count_if(id_usuario_asignado <> '0') AS VARCHAR) FROM fact_caso_devolucion WHERE es_activo
    UNION ALL SELECT '3.2 por perfil de usuario (usuarios|asignadas|completadas)', 'invoice-return:exe-admin=25|2852|2391', array_join(array_agg(COALESCE(perfiles, '(sin perfil)') || '=' || CAST(u AS VARCHAR) || '|' || CAST(n AS VARCHAR) || '|' || CAST(c AS VARCHAR) ORDER BY COALESCE(perfiles, '(sin perfil)')), '; ') FROM (SELECT us.perfiles, COUNT(DISTINCT us.user_name_norm) AS u, COUNT(*) AS n, count_if(d.segmento = 'Completada') AS c FROM fact_caso_devolucion f JOIN dim_usuario us ON us.id_usuario = f.id_usuario_asignado JOIN dim_estado_flujo d ON d.id_estado = f.current_state_id WHERE f.es_activo AND f.id_usuario_asignado <> '0' GROUP BY 1)
    UNION ALL SELECT '3.2 por flag: casos activos asignados a es_exe_admin', '2852', CAST(count_if(us.es_exe_admin) AS VARCHAR) FROM fact_caso_devolucion f JOIN dim_usuario us ON us.id_usuario = f.id_usuario_asignado WHERE f.es_activo AND f.id_usuario_asignado <> '0'
    UNION ALL SELECT 'dim_fecha: filas', '365', CAST(COUNT(*) AS VARCHAR) FROM dim_fecha
    UNION ALL SELECT 'dim_fecha: sin huecos (filas = días entre mínima y máxima + 1)', 'OK', CASE WHEN COUNT(*) = date_diff('day', MIN(fecha), MAX(fecha)) + 1 THEN 'OK' ELSE 'REVISAR' END FROM dim_fecha
    UNION ALL SELECT 'dim_fecha: fechas duplicadas', '0', CAST(COUNT(*) - COUNT(DISTINCT fecha) AS VARCHAR) FROM dim_fecha
    UNION ALL SELECT 'dim_fecha: fecha mínima y máxima', '2026-01-01|2026-12-31', CAST(MIN(fecha) AS VARCHAR) || '|' || CAST(MAX(fecha) AS VARCHAR) FROM dim_fecha
    UNION ALL SELECT 'dim_fecha: es_fecha_corte', '2026-11-19', COALESCE(array_join(array_agg(CAST(fecha AS VARCHAR)), ','), '') FROM dim_fecha WHERE es_fecha_corte
    UNION ALL SELECT 'dim_fecha: fechas futuras (posteriores al corte)', '42', CAST(count_if(es_futuro) AS VARCHAR) FROM dim_fecha
    UNION ALL SELECT 'dim_fecha: meses distintos', '12', CAST(COUNT(DISTINCT anio_mes) AS VARCHAR) FROM dim_fecha
    UNION ALL SELECT 'dim_fecha: 2026-11-19 (mes, día de la semana, dias_desde_corte)', 'Noviembre|Jueves|0', mes_nombre || '|' || dia_semana_nombre || '|' || CAST(dias_desde_corte AS VARCHAR) FROM dim_fecha WHERE fecha = DATE '2026-11-19'
    UNION ALL SELECT 'dim_fecha: 2026-10-15 (meses_desde_corte, dias_desde_corte)', '1|35', CAST(meses_desde_corte AS VARCHAR) || '|' || CAST(dias_desde_corte AS VARCHAR) FROM dim_fecha WHERE fecha = DATE '2026-10-15'
    UNION ALL SELECT 'dim_fecha: cobertura de fact_caso_devolucion.fecha_devolucion', '0', CAST(COUNT(*) AS VARCHAR) FROM fact_caso_devolucion f LEFT JOIN dim_fecha d ON d.fecha = f.fecha_devolucion WHERE f.fecha_devolucion IS NOT NULL AND d.fecha IS NULL
    UNION ALL SELECT 'dim_fecha: cobertura de fact_caso_devolucion.fecha_caso', '0', CAST(COUNT(*) AS VARCHAR) FROM fact_caso_devolucion f LEFT JOIN dim_fecha d ON d.fecha = f.fecha_caso WHERE f.fecha_caso IS NOT NULL AND d.fecha IS NULL
    UNION ALL SELECT 'dim_fecha: cobertura de la fecha de ts_completado', '0', CAST(COUNT(*) AS VARCHAR) FROM fact_caso_devolucion f LEFT JOIN dim_fecha d ON d.fecha = CAST(f.ts_completado AS DATE) WHERE f.ts_completado IS NOT NULL AND d.fecha IS NULL
    UNION ALL SELECT 'dim_fecha: cobertura de fact_caso_evento.fecha_evento', '0', CAST(COUNT(*) AS VARCHAR) FROM fact_caso_evento e LEFT JOIN dim_fecha d ON d.fecha = e.fecha_evento WHERE e.fecha_evento IS NOT NULL AND d.fecha IS NULL
    UNION ALL SELECT 'dim_fecha: cobertura de fact_caso_evento.fecha_devolucion', '0', CAST(COUNT(*) AS VARCHAR) FROM fact_caso_evento e LEFT JOIN dim_fecha d ON d.fecha = e.fecha_devolucion WHERE e.fecha_devolucion IS NOT NULL AND d.fecha IS NULL
    UNION ALL SELECT '0.2 casos por sede de OMNI (casos activos) (diferencias)', '0', COALESCE(array_join(array_sort(array_agg(COALESCE(r.label, o.label))), ', '), '0') FROM ref_r02 r FULL OUTER JOIN obt_r02 o ON o.label = r.label WHERE r.label IS NULL OR o.label IS NULL OR (r.casos IS NOT NULL AND o.casos <> r.casos) OR (r.facturas IS NOT NULL AND o.facturas <> r.facturas) OR (r.monto IS NOT NULL AND (o.monto IS NULL OR abs(o.monto - r.monto) > 0.05))
    UNION ALL SELECT '0.6 casos por estado del portal (casos activos) (diferencias)', '0', COALESCE(array_join(array_sort(array_agg(COALESCE(r.label, o.label))), ', '), '0') FROM ref_r06 r FULL OUTER JOIN obt_r06 o ON o.label = r.label WHERE r.label IS NULL OR o.label IS NULL OR (r.casos IS NOT NULL AND o.casos <> r.casos) OR (r.facturas IS NOT NULL AND o.facturas <> r.facturas) OR (r.monto IS NOT NULL AND (o.monto IS NULL OR abs(o.monto - r.monto) > 0.05))
    UNION ALL SELECT '0.6 casos por estado de negocio, ej. Ejecutivo pendiente de asignar (casos activos) (diferencias)', '0', COALESCE(array_join(array_sort(array_agg(COALESCE(r.label, o.label))), ', '), '0') FROM ref_r06n r FULL OUTER JOIN obt_r06n o ON o.label = r.label WHERE r.label IS NULL OR o.label IS NULL OR (r.casos IS NOT NULL AND o.casos <> r.casos) OR (r.facturas IS NOT NULL AND o.facturas <> r.facturas) OR (r.monto IS NOT NULL AND (o.monto IS NULL OR abs(o.monto - r.monto) > 0.05))
    UNION ALL SELECT '1.7 casos y facturas distintas por mes de llegada y tipo (casos activos) (diferencias)', '0', COALESCE(array_join(array_sort(array_agg(COALESCE(r.label, o.label))), ', '), '0') FROM ref_r17 r FULL OUTER JOIN obt_r17 o ON o.label = r.label WHERE r.label IS NULL OR o.label IS NULL OR (r.casos IS NOT NULL AND o.casos <> r.casos) OR (r.facturas IS NOT NULL AND o.facturas <> r.facturas) OR (r.monto IS NOT NULL AND (o.monto IS NULL OR abs(o.monto - r.monto) > 0.05))
    UNION ALL SELECT '1.8 monto por mes de llegada y tipo (casos activos) (diferencias)', '0', COALESCE(array_join(array_sort(array_agg(COALESCE(r.label, o.label))), ', '), '0') FROM ref_r18 r FULL OUTER JOIN obt_r18 o ON o.label = r.label WHERE r.label IS NULL OR o.label IS NULL OR (r.casos IS NOT NULL AND o.casos <> r.casos) OR (r.facturas IS NOT NULL AND o.facturas <> r.facturas) OR (r.monto IS NOT NULL AND (o.monto IS NULL OR abs(o.monto - r.monto) > 0.05))
    UNION ALL SELECT '2.4 monto por rol del estado (casos activos) (diferencias)', '0', COALESCE(array_join(array_sort(array_agg(COALESCE(r.label, o.label))), ', '), '0') FROM ref_r24 r FULL OUTER JOIN obt_r24 o ON o.label = r.label WHERE r.label IS NULL OR o.label IS NULL OR (r.casos IS NOT NULL AND o.casos <> r.casos) OR (r.facturas IS NOT NULL AND o.facturas <> r.facturas) OR (r.monto IS NOT NULL AND (o.monto IS NULL OR abs(o.monto - r.monto) > 0.05))
    UNION ALL SELECT '3.1 monto de las asignaciones por ejecutivo (eventos de casos activos; esperado de la extracción) (diferencias)', '0', COALESCE(array_join(array_sort(array_agg(COALESCE(r.label, o.label))), ', '), '0') FROM ref_r31 r FULL OUTER JOIN obt_r31 o ON o.label = r.label WHERE r.label IS NULL OR o.label IS NULL OR (r.casos IS NOT NULL AND o.casos <> r.casos) OR (r.facturas IS NOT NULL AND o.facturas <> r.facturas) OR (r.monto IS NOT NULL AND (o.monto IS NULL OR abs(o.monto - r.monto) > 0.05))
  )
SELECT
  chk AS verificacion,
  esperado,
  obtenido,
  CASE WHEN esperado = obtenido THEN 'OK' ELSE 'REVISAR' END AS resultado
FROM checks
ORDER BY chk
