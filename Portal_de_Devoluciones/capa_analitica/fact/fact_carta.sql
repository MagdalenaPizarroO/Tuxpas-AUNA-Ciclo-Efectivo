/*
  fact_carta  |  grano: 1 fila por carta de devolución (return_letters)
  Fuente: return_letters + invoice_cases (conteo de casos) + insurance_blueprints + insurance_companies.
  Partición 2026/11/19/run_06. Filas esperadas: 9,228 (8,510 activas).

  Llaves hacia dimensiones y hechos:
    id_carta              <- fact_caso_devolucion.id_return_letter
    codigo_canal          -> dim_canal.codigo_canal
    id_insurance_company  -> dim_aseguradora.id_insurance_company  (NULL en 41 cartas sin dato)
    fecha_devolucion      -> dim_fecha (Task 9)

  Reglas:
    - Cuentan TODAS las cartas (activas o no). Para el total de cartas del tablero usar es_activa cuando corresponda
      (1.12 muestra ambos: 9,228 en total y 8,510 activas).
    - es_exitosa = process_status 'SUCCESS' (1.16: 8,450). es_error = 'ERROR' (778, 1.13): historico de todos los errores que ingresaron.
    - es_error_vigente = 'ERROR' y es_activa: cartas con error que siguen sin corregir. Es lo que muestra el portal (tarjeta
      "Facturas con errores"). Una carta con error corregida por el usuario se desactiva (state = false, deactivation_reason =
      DEACTIVATED_BY_USER) o pasa a SUCCESS, y deja de contar aqui. Con la particion 2026/12/10/run_18: 86 vigentes de 787 con error.
    - tipo_error: process_error de las cartas con error; '(sin tipo de error)' si viniera vacío (1.13).
    - n_casos / tiene_casos: cuentan todos los casos de la carta, activos o no (como 1.16). n_casos_activos solo los activos.
      Las cartas con error no generan casos. 125 cartas SUCCESS (etapa S3_UPLOAD) tampoco tienen casos.
    - id_insurance_company: se obtiene del blueprint de lectura (return_letters.id_insurance_blueprint se une con
      insurance_blueprints.blueprint_id, y su insurance_company_id es el CÓDIGO de la aseguradora, no el id).
      Si la carta no tiene blueprint, se usa return_letters.id_insurance_company (solo cartas DRIVE).
      origen_aseguradora indica cuál se usó: 'BLUEPRINT', 'CARGA' o 'SIN DATO'.
      Hoy el blueprint coincide con el id directo en las 3,211 cartas que tienen ambos.
    - La unión entre código de blueprint y de aseguradora se hace como número (TRY_CAST a INTEGER) para tolerar '06' y 6.
    - fecha_devolucion = return_letters.created_at (llegada de la carta al portal, PENDIENTES.md #15).
*/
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
  -- === CONSULTA FINAL ===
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
