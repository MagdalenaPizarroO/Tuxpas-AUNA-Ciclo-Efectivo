-- Validación de dim_usuario (Task 3).
-- Archivo generado: bloque estándar de staging + dim_usuario como CTE + chequeos. Ejecutar completo en Athena.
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
  )
,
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
  )
,
  ic_asig AS (
    SELECT * FROM stg_invoice_cases WHERE assigned_user_id <> '0'
  ),
  hist AS (
    SELECT DISTINCT h.user_name_norm
    FROM stg_case_history h
    LEFT JOIN dim_usuario d ON d.user_name_norm = h.user_name_norm
    WHERE d.id_usuario IS NULL
  ),
  por_usuario AS (
    SELECT d.user_name_norm AS etiqueta, COUNT(*) AS n
    FROM stg_invoice_cases ic
    JOIN dim_usuario d ON d.id_usuario = ic.assigned_user_id
    WHERE ic.es_activo AND ic.assigned_user_id <> '0'
    GROUP BY d.user_name_norm
  ),
  checks AS (
    SELECT 'dim_usuario: filas' AS chk, '70' AS esperado, CAST(COUNT(*) AS VARCHAR) AS obtenido FROM dim_usuario
    UNION ALL SELECT 'dim_usuario: llaves duplicadas en user_name_norm', '0',
      CAST(COUNT(*) - COUNT(DISTINCT user_name_norm) AS VARCHAR) FROM dim_usuario
    UNION ALL SELECT 'dim_usuario: es_exe_admin', '45', CAST(count_if(es_exe_admin) AS VARCHAR) FROM dim_usuario
    UNION ALL SELECT 'dim_usuario: es_supervisor', '20', CAST(count_if(es_supervisor) AS VARCHAR) FROM dim_usuario
    UNION ALL SELECT 'dim_usuario: es_builder', '3', CAST(count_if(es_builder) AS VARCHAR) FROM dim_usuario
    UNION ALL SELECT 'dim_usuario: es_auditor', '1', CAST(count_if(es_auditor) AS VARCHAR) FROM dim_usuario
    UNION ALL SELECT 'dim_usuario: usuarios con más de un perfil', '2', CAST(count_if(n_perfiles > 1) AS VARCHAR) FROM dim_usuario
    UNION ALL SELECT 'dim_usuario: perfil_principal Sin perfil', '2', CAST(count_if(perfil_principal = 'Sin perfil') AS VARCHAR) FROM dim_usuario
    UNION ALL SELECT 'dim_usuario: fila Sin asignar (id 0)', '1', CAST(count_if(id_usuario = '0' AND perfil_principal = 'Sin asignar') AS VARCHAR) FROM dim_usuario
    UNION ALL SELECT 'normalización: usuarios distintos en historial (sin normalizar)', '28', CAST(COUNT(DISTINCT performed_by_user) AS VARCHAR) FROM stg_case_history
    UNION ALL SELECT 'normalización: usuarios distintos en historial (normalizados)', '27', CAST(COUNT(DISTINCT user_name_norm) AS VARCHAR) FROM stg_case_history
    UNION ALL SELECT 'historial: usuarios sin match en dim_usuario', 'bhuaman', COALESCE(array_join(array_sort(array_agg(user_name_norm)), ','), '') FROM hist
    UNION ALL SELECT 'historial: eventos sin match en dim_usuario', '2', CAST(COUNT(*) AS VARCHAR)
      FROM stg_case_history h LEFT JOIN dim_usuario d ON d.user_name_norm = h.user_name_norm WHERE d.id_usuario IS NULL
    UNION ALL SELECT 'asignados: usuarios distintos (todos los casos)', '25', CAST(COUNT(DISTINCT assigned_user_id) AS VARCHAR) FROM ic_asig
    UNION ALL SELECT 'asignados: casos sin match en dim_usuario', '0', CAST(COUNT(*) AS VARCHAR)
      FROM ic_asig ic LEFT JOIN dim_usuario d ON d.id_usuario = ic.assigned_user_id WHERE d.id_usuario IS NULL
    UNION ALL SELECT 'asignados: usuarios distintos con es_exe_admin', '25', CAST(COUNT(DISTINCT ic.assigned_user_id) AS VARCHAR)
      FROM ic_asig ic JOIN dim_usuario d ON d.id_usuario = ic.assigned_user_id WHERE d.es_exe_admin
    UNION ALL SELECT '3.2 por perfil: casos activos asignados con es_exe_admin', '2852', CAST(COUNT(*) AS VARCHAR)
      FROM stg_invoice_cases ic JOIN dim_usuario d ON d.id_usuario = ic.assigned_user_id WHERE ic.es_activo AND ic.assigned_user_id <> '0' AND d.es_exe_admin
    UNION ALL SELECT '3.2 por perfil: casos activos asignados sin es_exe_admin', '0', CAST(COUNT(*) AS VARCHAR)
      FROM stg_invoice_cases ic JOIN dim_usuario d ON d.id_usuario = ic.assigned_user_id WHERE ic.es_activo AND ic.assigned_user_id <> '0' AND NOT d.es_exe_admin
    UNION ALL SELECT '3.1 asignadas por usuario (casos activos)', 'ext_fquispeh=340; jcumpa=334; ext_epablo=313; amendozao=294; ext_iinga=237; ext_dtenorio=236; ext_jdominguezb=225; ext_cpoma=190; ext_kquiroz=190; ext_aolivares=137; marruea=98; yayvar=71; ext_rzarate=46; cjaicoz=36; ext_fflores=29; ext_rvillanueva=24; ext_nvasquezr=20; janaya=9; ext_mcobenas=8; ext_iarroyo=4; user_executive=3; bhuamanz=2; cfarfanp=2; ext_aalba=2; jcordovac=2',
      array_join(array_agg(etiqueta || '=' || CAST(n AS VARCHAR) ORDER BY n DESC, etiqueta), '; ') FROM por_usuario
  )
SELECT
  chk AS verificacion,
  esperado,
  obtenido,
  CASE WHEN esperado = obtenido THEN 'OK' ELSE 'REVISAR' END AS resultado
FROM checks
ORDER BY chk