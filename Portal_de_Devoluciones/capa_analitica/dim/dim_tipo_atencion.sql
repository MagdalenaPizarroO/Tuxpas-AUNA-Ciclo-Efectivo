/*
  dim_tipo_atencion  |  grano: 1 fila por tipo de atención de la factura
  Fuente: valores distintos de invoices.omni_attention_type. Partición 2026/11/19/run_06.
  Une con: invoices.omni_attention_type, usando la misma regla de vacíos: COALESCE(NULLIF(TRIM(x), ''), '(sin dato)').
  Valores actuales: CEX, URG, HOSP y '(sin dato)' (facturas NO EXISTE en OMNI).
*/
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
  -- === CONSULTA FINAL ===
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
