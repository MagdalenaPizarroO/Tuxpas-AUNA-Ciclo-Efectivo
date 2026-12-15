/*
  dim_canal  |  grano: 1 fila por canal de origen de la carta
  Fuente: valores distintos de return_letters.source. Partición 2026/11/19/run_06.
  Une con: return_letters.source (fact_carta y fact_caso_devolucion vía la carta).
  Etiquetas (de 0.5 y 1.6): MAIL = Correo, DRIVE = Carga manual. Otro valor conserva su código.
  Si source viene vacío, el código es '(sin dato)'.
*/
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
  -- === CONSULTA FINAL ===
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
