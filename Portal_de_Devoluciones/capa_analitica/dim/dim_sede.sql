/*
  dim_sede  |  grano: 1 fila por sede (sites)
  Fuente: sites. Partición 2026/11/19/run_06.
  Une con: invoices.id_site.
  codigo_sede coincide con la sociedad (0comp_code) del extracto SAP BW.
*/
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
  -- === CONSULTA FINAL ===
SELECT
  id_site,
  code AS codigo_sede,
  name AS sede
FROM
  stg_sites
ORDER BY
  TRY_CAST (id_site AS INTEGER)
