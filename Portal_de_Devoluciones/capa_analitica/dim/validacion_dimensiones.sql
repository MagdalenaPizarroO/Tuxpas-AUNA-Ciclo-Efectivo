-- Validación de dimensiones (Task 2 y cambios de negocio).
-- Archivo generado: bloque estándar de staging + 9 dimensiones de dim/ como CTEs + chequeos. Ejecutar completo en Athena.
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
  ic_act AS (
    SELECT * FROM stg_invoice_cases WHERE es_activo
  ),
  dist AS (
    SELECT '0.1 Aseguradora' AS chk, da.aseguradora AS etiqueta, COUNT(*) AS n
    FROM ic_act JOIN stg_invoices i ON i.id_invoice = ic_act.id_invoice
      JOIN dim_aseguradora da ON da.id_insurance_company = i.id_insurance_company
    GROUP BY da.aseguradora
    UNION ALL
    SELECT '0.2 Sede', ds.sede, COUNT(*)
    FROM ic_act JOIN stg_invoices i ON i.id_invoice = ic_act.id_invoice
      JOIN dim_sede ds ON ds.id_site = i.id_site
    GROUP BY ds.sede
    UNION ALL
    SELECT '0.2 Sede OMNI', dso.sede_omni, COUNT(*)
    FROM ic_act JOIN stg_invoices i ON i.id_invoice = ic_act.id_invoice
      JOIN dim_sede_omni dso ON dso.id_sede_omni = COALESCE(NULLIF(TRIM(i.omni_head_quarter_id), ''), '(sin dato)')
    GROUP BY dso.sede_omni
    UNION ALL
    SELECT '0.3 Tipo de devolucion', dt.tipo_devolucion, COUNT(*)
    FROM ic_act JOIN dim_tipo_devolucion dt ON dt.id_reason_type = ic_act.id_reason_type
    GROUP BY dt.tipo_devolucion
    UNION ALL
    SELECT '0.4 Tipo de atencion', dta.tipo_atencion, COUNT(*)
    FROM ic_act JOIN stg_invoices i ON i.id_invoice = ic_act.id_invoice
      JOIN dim_tipo_atencion dta ON dta.tipo_atencion = COALESCE(NULLIF(TRIM(CAST(i.omni_attention_type AS VARCHAR)), ''), '(sin dato)')
    GROUP BY dta.tipo_atencion
    UNION ALL
    SELECT '0.5 Canal de origen', dc.canal_origen, COUNT(*)
    FROM ic_act JOIN stg_return_letters rl ON rl.id_carta = ic_act.id_return_letter
      JOIN dim_canal dc ON dc.codigo_canal = COALESCE(NULLIF(TRIM(rl.source), ''), '(sin dato)')
    GROUP BY dc.canal_origen
    UNION ALL
    SELECT '0.6 Estado de facturación', def.estado_negocio, COUNT(*)
    FROM ic_act JOIN dim_estado_flujo def ON def.id_estado = ic_act.current_state_id
    GROUP BY def.estado_negocio
    UNION ALL
    SELECT '0.8 Estado SAP', dsap.estado_sap, COUNT(*)
    FROM ic_act JOIN stg_invoices i ON i.id_invoice = ic_act.id_invoice
      JOIN dim_estado_sap dsap ON dsap.estado_sap = COALESCE(NULLIF(TRIM(CAST(i.omni_last_invoice_status AS VARCHAR)), ''), '(vacío)')
    GROUP BY dsap.estado_sap
    UNION ALL
    SELECT '0.9 Observacion', dob.observacion, COUNT(*)
    FROM ic_act JOIN dim_observacion dob ON dob.codigo_observacion = COALESCE(NULLIF(TRIM(ic_act.observation), ''), '(sin dato)')
    GROUP BY dob.observacion
  ),
  e AS (
    SELECT
      COUNT(*) AS n,
      array_join(array_agg(id_estado ORDER BY TRY_CAST(id_estado AS INTEGER)) FILTER (WHERE segmento = 'Sin asignar'), ',') AS sin_asignar,
      array_join(array_agg(id_estado ORDER BY TRY_CAST(id_estado AS INTEGER)) FILTER (WHERE segmento = 'Pendiente'), ',') AS pendiente,
      array_join(array_agg(id_estado ORDER BY TRY_CAST(id_estado AS INTEGER)) FILTER (WHERE segmento = 'En curso'), ',') AS en_curso,
      array_join(array_agg(id_estado ORDER BY TRY_CAST(id_estado AS INTEGER)) FILTER (WHERE segmento = 'Completada'), ',') AS completada,
      array_join(array_agg(id_estado ORDER BY TRY_CAST(id_estado AS INTEGER)) FILTER (WHERE rol = 'Ejecutivo'), ',') AS ejecutivo,
      array_join(array_agg(id_estado ORDER BY TRY_CAST(id_estado AS INTEGER)) FILTER (WHERE rol = 'Armador'), ',') AS armador,
      array_join(array_agg(id_estado ORDER BY TRY_CAST(id_estado AS INTEGER)) FILTER (WHERE rol = 'Auditor médico'), ',') AS auditor,
      array_join(array_agg(id_estado || '=' || estado_negocio ORDER BY TRY_CAST(id_estado AS INTEGER)), '; ') AS negocio
    FROM dim_estado_flujo
  ),
  checks AS (
    SELECT 'dim_estado_flujo: filas' AS chk, '8' AS esperado, CAST(n AS VARCHAR) FROM e
    UNION ALL SELECT 'dim_estado_flujo: segmento Sin asignar (ids)', '1,5,8', sin_asignar FROM e
    UNION ALL SELECT 'dim_estado_flujo: segmento Pendiente (ids)', '2,6', pendiente FROM e
    UNION ALL SELECT 'dim_estado_flujo: segmento En curso (ids)', '3,7', en_curso FROM e
    UNION ALL SELECT 'dim_estado_flujo: segmento Completada (ids)', '4', completada FROM e
    UNION ALL SELECT 'dim_estado_flujo: rol Ejecutivo (ids)', '1,2,3,4', ejecutivo FROM e
    UNION ALL SELECT 'dim_estado_flujo: rol Armador (ids)', '5,6,7', armador FROM e
    UNION ALL SELECT 'dim_estado_flujo: rol Auditor médico (ids)', '8', auditor FROM e
    UNION ALL SELECT 'dim_estado_flujo: estado_negocio por estado (0.6)', '1=Ejecutivo pendiente de asignar; 2=Ejecutivo pendiente; 3=Ejecutivo en proceso; 4=Ejecutivo completado; 5=Armador pendiente de asignar; 6=Armador pendiente; 7=Armador en proceso; 8=Auditor médico pendiente de asignar', negocio FROM e
    UNION ALL SELECT 'dim_aseguradora: filas', '16', CAST(COUNT(*) AS VARCHAR) FROM dim_aseguradora
    UNION ALL SELECT 'dim_sede: filas', '7', CAST(COUNT(*) AS VARCHAR) FROM dim_sede
    UNION ALL SELECT 'dim_sede_omni: filas (12 sedes de OMNI + sin dato)', '13', CAST(COUNT(*) AS VARCHAR) FROM dim_sede_omni
    UNION ALL SELECT 'dim_sede_omni: sedes de OMNI sin la fila sin dato (0.2)', '12', CAST(count_if(id_sede_omni <> '(sin dato)') AS VARCHAR) FROM dim_sede_omni
    UNION ALL SELECT 'dim_sede_omni: sede de dim_sede a la que pertenece cada sede de OMNI', '(sin dato)=(null); C.Mirafl: Las Dalias=Miraflores; C.Servimédicos=Servimedicos; C.Sipan=GSP Trujillo; Clinica Camino Real=GSP Trujillo; Clinica Delgado=Delgado; Clinica Valle Sur=Vallesur; Of: Bellavista (207)=Bellavista; Sede OC C.Delgado=Oncocenter; Sede OC C.Oncosalud=Oncocenter; Sede OC Corpac=Oncocenter; Sede OC San Borja=Oncocenter; Sede OC San Isidro=Oncocenter', array_join(array_sort(array_agg(sede_omni || '=' || COALESCE(sede, '(null)'))), '; ') FROM dim_sede_omni
    UNION ALL SELECT 'dim_tipo_devolucion: filas', '2', CAST(COUNT(*) AS VARCHAR) FROM dim_tipo_devolucion
    UNION ALL SELECT 'dim_canal: valores', 'Carga manual,Correo', array_join(array_sort(array_agg(canal_origen)), ',') FROM dim_canal
    UNION ALL SELECT 'dim_observacion: filas', '4', CAST(COUNT(*) AS VARCHAR) FROM dim_observacion
    UNION ALL SELECT 'dim_tipo_atencion: valores', '(sin dato),CEX,HOSP,URG', array_join(array_sort(array_agg(tipo_atencion)), ',') FROM dim_tipo_atencion
    UNION ALL SELECT 'dim_estado_sap: valores', '(vacío),DEVUELTO,EMITIDO,ENVIADO,RECIBIDO', array_join(array_sort(array_agg(estado_sap)), ',') FROM dim_estado_sap
    UNION ALL SELECT 'integridad: casos sin estado en dim_estado_flujo', '0', CAST(COUNT(*) AS VARCHAR) FROM stg_invoice_cases ic LEFT JOIN dim_estado_flujo d ON d.id_estado = ic.current_state_id WHERE d.id_estado IS NULL
    UNION ALL SELECT 'integridad: casos sin tipo en dim_tipo_devolucion', '0', CAST(COUNT(*) AS VARCHAR) FROM stg_invoice_cases ic LEFT JOIN dim_tipo_devolucion d ON d.id_reason_type = ic.id_reason_type WHERE d.id_reason_type IS NULL
    UNION ALL SELECT 'integridad: casos sin observación en dim_observacion', '0', CAST(COUNT(*) AS VARCHAR) FROM stg_invoice_cases ic LEFT JOIN dim_observacion d ON d.codigo_observacion = COALESCE(NULLIF(TRIM(ic.observation), ''), '(sin dato)') WHERE d.codigo_observacion IS NULL
    UNION ALL SELECT 'integridad: facturas sin aseguradora en dim_aseguradora', '0', CAST(COUNT(*) AS VARCHAR) FROM stg_invoices i LEFT JOIN dim_aseguradora d ON d.id_insurance_company = i.id_insurance_company WHERE d.id_insurance_company IS NULL
    UNION ALL SELECT 'integridad: facturas sin sede en dim_sede', '0', CAST(COUNT(*) AS VARCHAR) FROM stg_invoices i LEFT JOIN dim_sede d ON d.id_site = i.id_site WHERE d.id_site IS NULL
    UNION ALL SELECT 'integridad: facturas sin sede de OMNI en dim_sede_omni', '0', CAST(COUNT(*) AS VARCHAR) FROM stg_invoices i LEFT JOIN dim_sede_omni d ON d.id_sede_omni = COALESCE(NULLIF(TRIM(i.omni_head_quarter_id), ''), '(sin dato)') WHERE d.id_sede_omni IS NULL
    UNION ALL SELECT 'integridad: facturas sin tipo de atención en dim_tipo_atencion', '0', CAST(COUNT(*) AS VARCHAR) FROM stg_invoices i LEFT JOIN dim_tipo_atencion d ON d.tipo_atencion = COALESCE(NULLIF(TRIM(CAST(i.omni_attention_type AS VARCHAR)), ''), '(sin dato)') WHERE d.tipo_atencion IS NULL
    UNION ALL SELECT 'integridad: facturas sin estado SAP en dim_estado_sap', '0', CAST(COUNT(*) AS VARCHAR) FROM stg_invoices i LEFT JOIN dim_estado_sap d ON d.estado_sap = COALESCE(NULLIF(TRIM(CAST(i.omni_last_invoice_status AS VARCHAR)), ''), '(vacío)') WHERE d.estado_sap IS NULL
    UNION ALL SELECT 'integridad: cartas sin canal en dim_canal', '0', CAST(COUNT(*) AS VARCHAR) FROM stg_return_letters rl LEFT JOIN dim_canal d ON d.codigo_canal = COALESCE(NULLIF(TRIM(rl.source), ''), '(sin dato)') WHERE d.codigo_canal IS NULL
    UNION ALL SELECT 'filtro 0.1 Aseguradora (casos activos)', 'Pacífico EPS=10340; Rimac EPS=2851; Pacífico Seguros y Reaseguros=2830; Sanitas Perú EPS=1318; Mapfre EPS=1063; Rimac Seguros=806; Mapfre Seguros=485; Interseguro=81; Chubb Seguros=42; Serv Agua Potab y Alcant de Lima-Sedapal=2; Servicios Industriales de la Marina S.a=1', array_join(array_agg(etiqueta || '=' || CAST(n AS VARCHAR) ORDER BY n DESC, etiqueta), '; ') FROM dist WHERE chk = '0.1 Aseguradora'
    UNION ALL SELECT 'filtro 0.2 Sede (casos activos)', 'Delgado=9332; Vallesur=6543; GSP Trujillo=1420; Bellavista=1126; Miraflores=761; Oncocenter=486; Servimedicos=151', array_join(array_agg(etiqueta || '=' || CAST(n AS VARCHAR) ORDER BY n DESC, etiqueta), '; ') FROM dist WHERE chk = '0.2 Sede'
    UNION ALL SELECT 'filtro 0.2 Sede OMNI (casos activos)', 'Clinica Delgado=9319; Clinica Valle Sur=6531; C.Sipan=1358; Of: Bellavista (207)=1120; C.Mirafl: Las Dalias=760; Sede OC Corpac=417; C.Servimédicos=149; Clinica Camino Real=61; (sin dato)=37; Sede OC C.Oncosalud=32; Sede OC San Borja=22; Sede OC San Isidro=11; Sede OC C.Delgado=2', array_join(array_agg(etiqueta || '=' || CAST(n AS VARCHAR) ORDER BY n DESC, etiqueta), '; ') FROM dist WHERE chk = '0.2 Sede OMNI'
    UNION ALL SELECT 'filtro 0.3 Tipo de devolucion (casos activos)', 'Médico=14972; Administrativo=4847', array_join(array_agg(etiqueta || '=' || CAST(n AS VARCHAR) ORDER BY n DESC, etiqueta), '; ') FROM dist WHERE chk = '0.3 Tipo de devolucion'
    UNION ALL SELECT 'filtro 0.4 Tipo de atencion (casos activos)', 'CEX=12130; URG=6003; HOSP=1649; (sin dato)=37', array_join(array_agg(etiqueta || '=' || CAST(n AS VARCHAR) ORDER BY n DESC, etiqueta), '; ') FROM dist WHERE chk = '0.4 Tipo de atencion'
    UNION ALL SELECT 'filtro 0.5 Canal de origen (casos activos)', 'Correo=15890; Carga manual=3929', array_join(array_agg(etiqueta || '=' || CAST(n AS VARCHAR) ORDER BY n DESC, etiqueta), '; ') FROM dist WHERE chk = '0.5 Canal de origen'
    UNION ALL SELECT 'filtro 0.6 Estado de facturación (casos activos)', 'Armador pendiente de asignar=8740; Ejecutivo pendiente de asignar=8237; Ejecutivo completado=2391; Ejecutivo pendiente=423; Ejecutivo en proceso=13; Armador en proceso=7; Armador pendiente=6; Auditor médico pendiente de asignar=2', array_join(array_agg(etiqueta || '=' || CAST(n AS VARCHAR) ORDER BY n DESC, etiqueta), '; ') FROM dist WHERE chk = '0.6 Estado de facturación'
    UNION ALL SELECT 'filtro 0.8 Estado SAP (casos activos)', 'RECIBIDO=10830; DEVUELTO=8924; (vacío)=37; ENVIADO=23; EMITIDO=5', array_join(array_agg(etiqueta || '=' || CAST(n AS VARCHAR) ORDER BY n DESC, etiqueta), '; ') FROM dist WHERE chk = '0.8 Estado SAP'
    UNION ALL SELECT 'filtro 0.9 Observacion (casos activos)', 'Sin observación=18528; Reingreso=861; Duplicado=429; INDETERMINATE=1', array_join(array_agg(etiqueta || '=' || CAST(n AS VARCHAR) ORDER BY n DESC, etiqueta), '; ') FROM dist WHERE chk = '0.9 Observacion'
  )
SELECT
  chk AS verificacion,
  esperado,
  obtenido,
  CASE WHEN esperado = obtenido THEN 'OK' ELSE 'REVISAR' END AS resultado
FROM checks
ORDER BY chk
