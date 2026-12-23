-- Validación de fact_carta (Task 7).
-- Archivo generado: bloque estándar de staging + dim_aseguradora + fact_carta como CTEs + chequeos. Ejecutar completo en Athena.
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
      reason_text,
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
      AND partition_2 = '19'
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
      AND partition_2 = '19'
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
      AND partition_2 = '19'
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
      AND partition_2 = '19'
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
COALESCE(rl.process_status = 'ERROR' AND rl.es_activa, FALSE) AS es_error_vigente,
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
  checks AS (
    SELECT 'carta: filas' AS chk, '9228' AS esperado, CAST(COUNT(*) AS VARCHAR) AS obtenido FROM fact_carta
    UNION ALL SELECT 'carta: filas = stg_return_letters', CAST((SELECT COUNT(*) FROM stg_return_letters) AS VARCHAR), CAST(COUNT(*) AS VARCHAR) FROM fact_carta
    UNION ALL SELECT 'carta: id_carta duplicados', '0', CAST(COUNT(*) - COUNT(DISTINCT id_carta) AS VARCHAR) FROM fact_carta
    UNION ALL SELECT '1.12 cartas y cartas activas por canal (cartas|activas)', 'DRIVE=4012|3765; MAIL=5216|4745; TOTAL=9228|8510', array_join(array_agg(c || '=' || CAST(n AS VARCHAR) || '|' || CAST(a AS VARCHAR) ORDER BY c), '; ') FROM (SELECT codigo_canal AS c, COUNT(*) AS n, count_if(es_activa) AS a FROM fact_carta GROUP BY 1 UNION ALL SELECT 'TOTAL', COUNT(*), count_if(es_activa) FROM fact_carta)
    UNION ALL SELECT '1.13 cartas con error por tipo de error', 'BEDROCK_EMPTY_LETTER=2; BEDROCK_INVOICES_LOW_CONFIDENCE=589; BEDROCK_MAX_LIMIT_PAGES=187', array_join(array_agg(tipo_error || '=' || CAST(n AS VARCHAR) ORDER BY tipo_error), '; ') FROM (SELECT tipo_error, COUNT(*) AS n FROM fact_carta WHERE es_error GROUP BY 1)
    UNION ALL SELECT '1.13 total de cartas con error', '778', CAST(count_if(es_error) AS VARCHAR) FROM fact_carta
    UNION ALL SELECT '1.16 cartas SUCCESS', '8450', CAST(count_if(es_exitosa) AS VARCHAR) FROM fact_carta
    UNION ALL SELECT '1.16 cartas SUCCESS con casos', '8325', CAST(count_if(es_exitosa AND tiene_casos) AS VARCHAR) FROM fact_carta
    UNION ALL SELECT 'carta: cartas con error que generan casos', '0', CAST(count_if(es_error AND tiene_casos) AS VARCHAR) FROM fact_carta
    UNION ALL SELECT 'carta: cartas SUCCESS sin casos', '125', CAST(count_if(es_exitosa AND NOT tiene_casos) AS VARCHAR) FROM fact_carta
    UNION ALL SELECT 'carta: cartas sin casos (total)', '903', CAST(count_if(NOT tiene_casos) AS VARCHAR) FROM fact_carta
    UNION ALL SELECT 'carta: cartas con casos activos', '8215', CAST(count_if(n_casos_activos > 0) AS VARCHAR) FROM fact_carta
    UNION ALL SELECT 'carta: suma de casos (todos)', '20230', CAST(SUM(n_casos) AS VARCHAR) FROM fact_carta
    UNION ALL SELECT 'carta: suma de casos activos', '19819', CAST(SUM(n_casos_activos) AS VARCHAR) FROM fact_carta
    UNION ALL SELECT 'carta: máximo de casos por carta', '69', CAST(MAX(n_casos) AS VARCHAR) FROM fact_carta
    UNION ALL SELECT 'carta: casos con carta inexistente en fact_carta', '0', CAST(COUNT(*) AS VARCHAR) FROM stg_invoice_cases ic LEFT JOIN fact_carta f ON f.id_carta = ic.id_return_letter WHERE f.id_carta IS NULL
    UNION ALL SELECT 'carta: origen de la aseguradora', 'BLUEPRINT=9187; SIN DATO=41', array_join(array_agg(o || '=' || CAST(n AS VARCHAR) ORDER BY o), '; ') FROM (SELECT origen_aseguradora AS o, COUNT(*) AS n FROM fact_carta GROUP BY 1)
    UNION ALL SELECT 'carta: cartas con id de aseguradora directo', '3211', CAST(count_if(id_insurance_company IS NOT NULL) AS VARCHAR) FROM stg_return_letters
    UNION ALL SELECT 'carta: id directo distinto del id por blueprint (discrepancias)', '0', CAST(COUNT(*) AS VARCHAR) FROM stg_return_letters rl JOIN fact_carta f ON f.id_carta = rl.id_carta WHERE rl.id_insurance_company IS NOT NULL AND rl.id_insurance_company <> f.id_insurance_company
    UNION ALL SELECT 'carta: cartas por aseguradora', '1=3009; 2=683; 3=1453; 4=919; 5=1105; 6=510; 7=1320; 8=87; 13=3; 14=91; 15=3; 16=4; (sin dato)=41', array_join(array_agg(a || '=' || CAST(n AS VARCHAR) ORDER BY o), '; ') FROM (SELECT COALESCE(id_insurance_company, '(sin dato)') AS a, COALESCE(TRY_CAST(id_insurance_company AS INTEGER), 9999) AS o, COUNT(*) AS n FROM fact_carta GROUP BY 1, 2)
    UNION ALL SELECT 'integridad: cartas con aseguradora sin match en dim_aseguradora', '0', CAST(COUNT(*) AS VARCHAR) FROM fact_carta f LEFT JOIN dim_aseguradora d ON d.id_insurance_company = f.id_insurance_company WHERE f.id_insurance_company IS NOT NULL AND d.id_insurance_company IS NULL
    UNION ALL SELECT 'carta: cartas activas', '8510', CAST(count_if(es_activa) AS VARCHAR) FROM fact_carta
UNION ALL SELECT 'carta: cartas con error vigentes (ERROR y activa)', '88', CAST(count_if(es_error_vigente) AS VARCHAR) FROM fact_carta
  )
SELECT
  chk AS verificacion,
  esperado,
  obtenido,
  CASE WHEN esperado = obtenido THEN 'OK' ELSE 'REVISAR' END AS resultado
FROM checks
ORDER BY chk
