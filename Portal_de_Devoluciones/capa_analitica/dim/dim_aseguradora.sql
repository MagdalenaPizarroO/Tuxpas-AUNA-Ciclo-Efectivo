/*
  dim_aseguradora  |  grano: 1 fila por aseguradora (insurance_companies)
  Fuente: insurance_companies. Partición 2026/11/19/run_06.
  Une con: invoices.id_insurance_company (fact_caso_devolucion, fact_factura_draft, fact_carta).
  plazo_dias = reception_max_days: plazo para la regla de "fuera de fecha" (15 o 20 días calendario).
*/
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
  -- === CONSULTA FINAL ===
SELECT
  id_insurance_company,
  code AS codigo_aseguradora,
  name AS aseguradora,
  plazo_dias
FROM
  stg_insurance_companies
ORDER BY
  TRY_CAST (id_insurance_company AS INTEGER)
