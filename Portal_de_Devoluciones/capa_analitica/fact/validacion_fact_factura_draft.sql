-- Validación de fact_factura_draft (Task 8).
-- Archivo generado: bloque estándar de staging + dim_sede + dim_aseguradora + fact_factura_draft como CTEs + chequeos. Ejecutar completo en Athena.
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
      AND partition_2 = '19'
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
  ),
  checks AS (
    SELECT 'draft: filas (claves carta + factura)' AS chk, '14454' AS esperado, CAST(COUNT(*) AS VARCHAR) AS obtenido FROM fact_factura_draft
    UNION ALL SELECT 'draft: clave_draft duplicada', '0', CAST(COUNT(*) - COUNT(DISTINCT clave_draft) AS VARCHAR) FROM fact_factura_draft
    UNION ALL SELECT 'draft: suma de drafts', '14547', CAST(SUM(n_drafts) AS VARCHAR) FROM fact_factura_draft
    UNION ALL SELECT 'draft: suma de drafts = stg_invoice_drafts', CAST((SELECT COUNT(*) FROM stg_invoice_drafts) AS VARCHAR), CAST(SUM(n_drafts) AS VARCHAR) FROM fact_factura_draft
    UNION ALL SELECT 'draft: cartas distintas', '3980', CAST(COUNT(DISTINCT id_carta) AS VARCHAR) FROM fact_factura_draft
    UNION ALL SELECT 'draft: drafts ERROR', '7132', CAST(SUM(n_error) AS VARCHAR) FROM fact_factura_draft
    UNION ALL SELECT 'draft: drafts SUCCESS', '7415', CAST(SUM(n_ok) AS VARCHAR) FROM fact_factura_draft
    UNION ALL SELECT 'draft: claves solo_error', '7051', CAST(count_if(solo_error) AS VARCHAR) FROM fact_factura_draft
    UNION ALL SELECT 'draft: claves con ERROR y SUCCESS', '2', CAST(count_if(n_error > 0 AND n_ok > 0) AS VARCHAR) FROM fact_factura_draft
    UNION ALL SELECT 'draft: claves solo SUCCESS', '7401', CAST(count_if(n_error = 0 AND n_ok > 0) AS VARCHAR) FROM fact_factura_draft
    UNION ALL SELECT 'draft: claves sin número de factura', '54', CAST(count_if(sin_numero_factura) AS VARCHAR) FROM fact_factura_draft
    UNION ALL SELECT 'draft: claves sin número que son solo_error', '54', CAST(count_if(sin_numero_factura AND solo_error) AS VARCHAR) FROM fact_factura_draft
    UNION ALL SELECT '1.15 solo_error con número', '6997', CAST(count_if(solo_error AND NOT sin_numero_factura) AS VARCHAR) FROM fact_factura_draft
    UNION ALL SELECT '1.15 solo_error que existen en invoices', '5075', CAST(count_if(solo_error AND existe_en_invoices) AS VARCHAR) FROM fact_factura_draft
    UNION ALL SELECT '1.15 solo_error con número que no existen en invoices', '1922', CAST(count_if(solo_error AND NOT sin_numero_factura AND NOT existe_en_invoices) AS VARCHAR) FROM fact_factura_draft
    UNION ALL SELECT '1.15 solo_error con importe', '5061', CAST(count_if(solo_error AND tiene_importe) AS VARCHAR) FROM fact_factura_draft
    UNION ALL SELECT '1.15 solo_error sin importe (incluye sin número y sin match)', '1990', CAST(count_if(solo_error AND NOT tiene_importe) AS VARCHAR) FROM fact_factura_draft
    UNION ALL SELECT '1.15 importe de solo_error por clave (con repetidos)', '13269134.69', CASE WHEN abs(SUM(CASE WHEN solo_error THEN monto END) - 13269134.69) < 0.05 THEN '13269134.69' ELSE format('%.2f', SUM(CASE WHEN solo_error THEN monto END)) END FROM fact_factura_draft
    UNION ALL SELECT 'únicas: facturas solo_error por número distinto', '6535', CAST(count_if(solo_error AND es_primera_aparicion_numero) AS VARCHAR) FROM fact_factura_draft
    UNION ALL SELECT 'únicas: números solo_error repetidos en más de una carta', '303', CAST(COUNT(*) AS VARCHAR) FROM (SELECT invoice_number FROM fact_factura_draft WHERE solo_error AND NOT sin_numero_factura GROUP BY invoice_number HAVING COUNT(*) > 1)
    UNION ALL SELECT 'únicas: números solo_error que existen en invoices', '4807', CAST(count_if(solo_error AND es_primera_aparicion_numero AND existe_en_invoices) AS VARCHAR) FROM fact_factura_draft
    UNION ALL SELECT 'únicas: números solo_error sin match en invoices', '1728', CAST(count_if(solo_error AND es_primera_aparicion_numero AND NOT existe_en_invoices) AS VARCHAR) FROM fact_factura_draft
    UNION ALL SELECT 'únicas: números solo_error con importe', '4796', CAST(count_if(solo_error AND es_primera_aparicion_numero AND tiene_importe) AS VARCHAR) FROM fact_factura_draft
    UNION ALL SELECT 'únicas: importe de solo_error por número distinto', '12656014.33', CASE WHEN abs(SUM(CASE WHEN solo_error AND es_primera_aparicion_numero THEN monto END) - 12656014.33) < 0.05 THEN '12656014.33' ELSE format('%.2f', SUM(CASE WHEN solo_error AND es_primera_aparicion_numero THEN monto END)) END FROM fact_factura_draft
    UNION ALL SELECT 'únicas: claves sin número marcadas como primera aparición', '0', CAST(count_if(sin_numero_factura AND es_primera_aparicion_numero) AS VARCHAR) FROM fact_factura_draft
    UNION ALL SELECT 'draft: claves sin sede tras completar con invoices', '205', CAST(count_if(id_site IS NULL) AS VARCHAR) FROM fact_factura_draft
    UNION ALL SELECT 'draft: claves sin aseguradora', '0', CAST(count_if(id_insurance_company IS NULL) AS VARCHAR) FROM fact_factura_draft
    UNION ALL SELECT 'draft: claves sin fecha_devolucion', '0', CAST(count_if(fecha_devolucion IS NULL) AS VARCHAR) FROM fact_factura_draft
    UNION ALL SELECT 'integridad: claves con sede sin match en dim_sede', '0', CAST(COUNT(*) AS VARCHAR) FROM fact_factura_draft f LEFT JOIN dim_sede d ON d.id_site = f.id_site WHERE f.id_site IS NOT NULL AND d.id_site IS NULL
    UNION ALL SELECT 'integridad: claves con aseguradora sin match en dim_aseguradora', '0', CAST(COUNT(*) AS VARCHAR) FROM fact_factura_draft f LEFT JOIN dim_aseguradora d ON d.id_insurance_company = f.id_insurance_company WHERE f.id_insurance_company IS NOT NULL AND d.id_insurance_company IS NULL
    UNION ALL SELECT 'integridad: claves con carta inexistente en return_letters', '0', CAST(COUNT(*) AS VARCHAR) FROM fact_factura_draft f LEFT JOIN stg_return_letters rl ON rl.id_carta = f.id_carta WHERE rl.id_carta IS NULL
  )
SELECT
  chk AS verificacion,
  esperado,
  obtenido,
  CASE WHEN esperado = obtenido THEN 'OK' ELSE 'REVISAR' END AS resultado
FROM checks
ORDER BY chk
