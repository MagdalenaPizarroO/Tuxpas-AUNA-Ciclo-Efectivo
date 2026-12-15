/*
  INFORME DE VALIDACIÓN PARA NEGOCIO - 01 Devoluciones por agrupación
  Base: casos de devolución activos (los desactivados por usuario no se incluyen).
  Partición: 2026 / 11 / 27 / run_06. Fecha de corte: 2026-11-27.
  Lógica: la misma de la capa analítica validada (capa_analitica/dim y capa_analitica/fact), embebida como CTEs.
  Montos en soles, campo omni_amount, como DECIMAL(18,2) para que el CSV no salga en notación científica.
  Fecha de los filtros y de los meses: llegada de la carta al portal (return_letters.created_at).
  Formato largo: una fila por agrupación y valor. Filtrar la columna "agrupacion" en Excel para ver cada corte.
  Agrupaciones: Total, Tipo de devolución, Estado, Tipo y estado, Estado del portal, Rol, Sede, Sede OMNI, Aseguradora,
  Tipo de atención, Canal de origen, Observación, Estado SAP, Control de fecha, Rango de importe, Mes de llegada,
  Mes de llegada y tipo.
  Columnas:
    casos, pct_casos              cantidad de casos y % dentro de la agrupación
    facturas_distintas            facturas distintas (una factura puede tener varios casos)
    monto, pct_monto              suma de omni_amount por caso (como el tablero) y % dentro de la agrupación
    monto_facturas_distintas      suma de omni_amount contando cada factura una sola vez
    casos_sin_monto               casos cuya factura no tiene importe en OMNI
*/
WITH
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
      AND partition_2 = '27'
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
      AND partition_2 = '27'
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
      AND partition_2 = '27'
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
      AND partition_2 = '27'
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
      AND partition_2 = '27'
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
      AND partition_2 = '27'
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
      AND partition_2 = '27'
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
      AND partition_2 = '27'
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
  base AS (
    SELECT
      f.id_invoice,
      f.monto,
      t.tipo_devolucion,
      e.segmento,
      e.estado_negocio,
      e.rol,
      s.sede,
      so.sede_omni,
      a.aseguradora,
      f.tipo_atencion,
      c.canal_origen,
      o.observacion,
      f.estado_sap,
      CASE
        WHEN f.fuera_de_fecha THEN 'Fuera de fecha'
        ELSE 'Dentro de fecha'
      END AS control_fecha,
      f.rango_importe,
      date_format (f.fecha_devolucion, '%Y-%m') AS mes
    FROM
      fact_caso_devolucion f
      LEFT JOIN dim_tipo_devolucion t ON t.id_reason_type = f.id_reason_type
      LEFT JOIN dim_estado_flujo e ON e.id_estado = f.current_state_id
      LEFT JOIN dim_sede s ON s.id_site = f.id_site
      LEFT JOIN dim_sede_omni so ON so.id_sede_omni = f.id_sede_omni
      LEFT JOIN dim_aseguradora a ON a.id_insurance_company = f.id_insurance_company
      LEFT JOIN dim_canal c ON c.codigo_canal = f.codigo_canal
      LEFT JOIN dim_observacion o ON o.codigo_observacion = f.codigo_observacion
    WHERE
      f.es_activo
  ),
  largo AS (
    SELECT
      b.id_invoice,
      b.monto,
      g.orden,
      g.agrupacion,
      COALESCE(g.valor, '(sin dato)') AS valor
    FROM
      base b
      CROSS JOIN UNNEST (
        ARRAY[1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17],
        ARRAY[
          CAST('Total' AS VARCHAR),
          CAST('Tipo de devolución' AS VARCHAR),
          CAST('Estado' AS VARCHAR),
          CAST('Tipo y estado' AS VARCHAR),
          CAST('Estado del portal' AS VARCHAR),
          CAST('Rol' AS VARCHAR),
          CAST('Sede' AS VARCHAR),
          CAST('Sede OMNI' AS VARCHAR),
          CAST('Aseguradora' AS VARCHAR),
          CAST('Tipo de atención' AS VARCHAR),
          CAST('Canal de origen' AS VARCHAR),
          CAST('Observación' AS VARCHAR),
          CAST('Estado SAP' AS VARCHAR),
          CAST('Control de fecha' AS VARCHAR),
          CAST('Rango de importe' AS VARCHAR),
          CAST('Mes de llegada de la carta' AS VARCHAR),
          CAST('Mes de llegada y tipo' AS VARCHAR)
        ],
        ARRAY[
          CAST('Total' AS VARCHAR),
          CAST(b.tipo_devolucion AS VARCHAR),
          CAST(b.segmento AS VARCHAR),
          CAST(b.tipo_devolucion || ' | ' || b.segmento AS VARCHAR),
          CAST(b.estado_negocio AS VARCHAR),
          CAST(b.rol AS VARCHAR),
          CAST(b.sede AS VARCHAR),
          CAST(b.sede_omni AS VARCHAR),
          CAST(b.aseguradora AS VARCHAR),
          CAST(b.tipo_atencion AS VARCHAR),
          CAST(b.canal_origen AS VARCHAR),
          CAST(b.observacion AS VARCHAR),
          CAST(b.estado_sap AS VARCHAR),
          CAST(b.control_fecha AS VARCHAR),
          CAST(b.rango_importe AS VARCHAR),
          CAST(b.mes AS VARCHAR),
          CAST(b.mes || ' | ' || b.tipo_devolucion AS VARCHAR)
        ]
      ) AS g (orden, agrupacion, valor)
  ),
  agg_casos AS (
    SELECT
      orden,
      agrupacion,
      valor,
      COUNT(*) AS casos,
      SUM(monto) AS monto,
      count_if (monto IS NULL) AS casos_sin_monto
    FROM
      largo
    GROUP BY
      orden,
      agrupacion,
      valor
  ),
  agg_facturas AS (
    SELECT
      orden,
      agrupacion,
      valor,
      COUNT(*) AS facturas_distintas,
      SUM(monto_factura) AS monto_facturas_distintas
    FROM
      (
        SELECT
          orden,
          agrupacion,
          valor,
          id_invoice,
          MAX(monto) AS monto_factura
        FROM
          largo
        GROUP BY
          orden,
          agrupacion,
          valor,
          id_invoice
      )
    GROUP BY
      orden,
      agrupacion,
      valor
  )
SELECT
  c.orden,
  c.agrupacion,
  c.valor,
  c.casos,
  CAST(ROUND(100.0 * c.casos / SUM(c.casos) OVER (PARTITION BY c.agrupacion), 1) AS DECIMAL(5, 1)) AS pct_casos,
  f.facturas_distintas,
  CAST(ROUND(c.monto, 2) AS DECIMAL(18, 2)) AS monto,
  CAST(ROUND(100.0 * c.monto / SUM(c.monto) OVER (PARTITION BY c.agrupacion), 1) AS DECIMAL(5, 1)) AS pct_monto,
  CAST(ROUND(f.monto_facturas_distintas, 2) AS DECIMAL(18, 2)) AS monto_facturas_distintas,
  c.casos_sin_monto
FROM
  agg_casos c
  JOIN agg_facturas f ON f.orden = c.orden
  AND f.agrupacion = c.agrupacion
  AND f.valor = c.valor
ORDER BY
  c.orden,
  CASE
    WHEN c.agrupacion IN ('Mes de llegada de la carta', 'Mes de llegada y tipo', 'Rango de importe') THEN c.valor
  END,
  c.casos DESC,
  c.valor
