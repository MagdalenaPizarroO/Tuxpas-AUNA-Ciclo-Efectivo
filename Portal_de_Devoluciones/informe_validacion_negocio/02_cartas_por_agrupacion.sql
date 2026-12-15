/*
  INFORME DE VALIDACIÓN PARA NEGOCIO - 02 Cartas por agrupación
  Base: todas las cartas recibidas por el portal (correo y carga manual), activas o no.
  Partición: 2026 / 11 / 27 / run_06. Fecha de corte: 2026-11-27.
  Lógica: la misma de la capa analítica validada (capa_analitica/dim y capa_analitica/fact), embebida como CTEs.
  Montos en soles, campo omni_amount, como DECIMAL(18,2) para que el CSV no salga en notación científica.
  Fecha de los filtros y de los meses: llegada de la carta al portal (return_letters.created_at).
  Agrupaciones: Total, Canal de origen, Estado de procesamiento, Tipo de error (solo cartas con error), Aseguradora, Mes de llegada.
  Columnas:
    cartas                    cartas recibidas
    cartas_activas            cartas no desactivadas
    cartas_con_error          cartas que no se pudieron procesar (bandeja de facturas con errores)
    cartas_exitosas           cartas procesadas sin error
    cartas_procesadas         cartas exitosas que generaron casos
    casos_activos_generados   casos activos creados a partir de las cartas
  La aseguradora de la carta sale de la plantilla de lectura (blueprint); "(sin dato)" si la carta no la tiene.
*/
WITH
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
  base AS (
    SELECT
      f.es_activa,
      f.es_error,
      f.es_exitosa,
      f.tiene_casos,
      f.n_casos_activos,
      f.process_status,
      f.tipo_error,
      f.fecha_devolucion,
      COALESCE(c.canal_origen, f.codigo_canal) AS canal_origen,
      COALESCE(a.aseguradora, '(sin dato)') AS aseguradora_nombre
    FROM
      fact_carta f
      LEFT JOIN dim_canal c ON c.codigo_canal = f.codigo_canal
      LEFT JOIN dim_aseguradora a ON a.id_insurance_company = f.id_insurance_company
  ),
  largo AS (
    SELECT
      b.es_activa,
      b.es_error,
      b.es_exitosa,
      b.tiene_casos,
      b.n_casos_activos,
      g.orden,
      g.agrupacion,
      g.valor
    FROM
      base b
      CROSS JOIN UNNEST (
        ARRAY[1, 2, 3, 4, 5, 6],
        ARRAY[
          CAST('Total' AS VARCHAR),
          CAST('Canal de origen' AS VARCHAR),
          CAST('Estado de procesamiento' AS VARCHAR),
          CAST('Tipo de error' AS VARCHAR),
          CAST('Aseguradora' AS VARCHAR),
          CAST('Mes de llegada de la carta' AS VARCHAR)
        ],
        ARRAY[
          CAST('Total' AS VARCHAR),
          CAST(b.canal_origen AS VARCHAR),
          CAST(b.process_status AS VARCHAR),
          CAST(CASE WHEN b.es_error THEN b.tipo_error END AS VARCHAR),
          CAST(b.aseguradora_nombre AS VARCHAR),
          CAST(date_format(b.fecha_devolucion, '%Y-%m') AS VARCHAR)
        ]
      ) AS g (orden, agrupacion, valor)
    WHERE
      g.valor IS NOT NULL
  )
SELECT
  orden,
  agrupacion,
  valor,
  COUNT(*) AS cartas,
  count_if (es_activa) AS cartas_activas,
  count_if (es_error) AS cartas_con_error,
  count_if (es_exitosa) AS cartas_exitosas,
  count_if (es_exitosa AND tiene_casos) AS cartas_procesadas,
  SUM(n_casos_activos) AS casos_activos_generados
FROM
  largo
GROUP BY
  orden,
  agrupacion,
  valor
ORDER BY
  orden,
  CASE
    WHEN agrupacion = 'Mes de llegada de la carta' THEN valor
  END,
  cartas DESC,
  valor
