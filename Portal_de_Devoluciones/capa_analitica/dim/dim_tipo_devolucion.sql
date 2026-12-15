/*
  dim_tipo_devolucion  |  grano: 1 fila por tipo de devolución (reason_types)
  Fuente: reason_types. Partición 2026/11/19/run_06.
  Une con: invoice_cases.id_reason_type. 1 = Médico (MEDICAL), 2 = Administrativo (ADMIN).
  No existe la bandera Mixto en los datos (ver PENDIENTES.md).
*/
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
  -- === CONSULTA FINAL ===
SELECT
  id_reason_type,
  code AS codigo_tipo_devolucion,
  description AS tipo_devolucion
FROM
  stg_reason_types
ORDER BY
  TRY_CAST (id_reason_type AS INTEGER)
