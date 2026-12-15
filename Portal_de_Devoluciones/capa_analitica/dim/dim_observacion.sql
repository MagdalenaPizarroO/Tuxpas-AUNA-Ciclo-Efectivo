/*
  dim_observacion  |  grano: 1 fila por valor de observación del caso
  Fuente: valores distintos de invoice_cases.observation. Partición 2026/11/19/run_06.
  Une con: invoice_cases.observation.
  Etiquetas (de 0.9): NO_OBS = Sin observación, REENTRY = Reingreso, DUPLICATED = Duplicado.
  Otro valor (hoy INDETERMINATE, 1 caso) conserva su código, igual que en 0.9.
*/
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
  -- === CONSULTA FINAL ===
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
