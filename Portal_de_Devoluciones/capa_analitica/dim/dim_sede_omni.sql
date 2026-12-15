/*
  dim_sede_omni  |  grano: 1 fila por sede de OMNI (invoices.omni_head_quarter)
  Fuente: invoices (omni_head_quarter_id y omni_head_quarter) + sites. Partición 2026/11/19/run_06.
  Filas esperadas: 13 (12 sedes de OMNI + '(sin dato)').
  Une con: fact_caso_devolucion.id_sede_omni -> id_sede_omni.

  Es la lista del filtro 0.2 Sede, que debe mostrar los 12 valores de invoices.omni_head_quarter.
  dim_sede (7 sedes de sites) se mantiene para 1.9. Cada sede de OMNI pertenece a una sola sede de dim_sede:
  por ejemplo, Oncocenter agrupa 5 sedes de OMNI (Corpac, C.Oncosalud, San Borja, San Isidro y C.Delgado) y
  GSP Trujillo agrupa C.Sipan y Clinica Camino Real.

  Reglas:
    - id_sede_omni = omni_head_quarter_id; '(sin dato)' cuando viene vacío (hoy 56 facturas, las NO EXISTE en OMNI).
    - id_site / sede: la sede de dim_sede a la que pertenece. Nulo en '(sin dato)', porque esas facturas
      tienen sedes distintas en id_site.
*/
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
  -- === CONSULTA FINAL ===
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
