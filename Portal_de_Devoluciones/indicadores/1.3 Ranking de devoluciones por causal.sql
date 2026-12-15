/*
Se agregará un campo con info sobre causal para no tener que utilizar la descripcion de reason_types; por ahora, no podremos obtener este indicador hasta que se modifique a nivel de Portal de Devoluciones.
*/
WITH
  ic AS (
    SELECT
      CAST(id AS VARCHAR) AS id_caso,
      CAST(id_invoice AS VARCHAR) AS id_invoice,
      CAST(id_return_letter AS VARCHAR) AS id_return_letter,
      CAST(id_reason_type AS VARCHAR) AS id_reason_type,
      CAST(current_state_id AS VARCHAR) AS current_state_id,
      CAST(observation AS VARCHAR) AS observation,
      CAST(is_out_of_date AS VARCHAR) = 'true' AS fuera_de_fecha,
      COALESCE(NULLIF(CAST(assigned_user_id AS VARCHAR), ''), '0') AS assigned_user_id,
      reason_text,
      TRY_CAST (CAST(created_at AS VARCHAR) AS TIMESTAMP) AS fecha_caso,
      CAST(
        TRY_CAST (CAST(invoice_reception_date AS VARCHAR) AS TIMESTAMP) AS DATE
      ) AS fecha_recepcion_factura,
      CAST(
        TRY_CAST (CAST(iafas_letter_date AS VARCHAR) AS TIMESTAMP) AS DATE
      ) AS fecha_carta
    FROM
      invoice_cases
    WHERE
      partition_0 = '2026'
      AND partition_1 = '11'
      AND partition_2 = '19'
      AND partition_3 = 'run_06'
      AND CAST(status AS VARCHAR) = 'true'
  ),
  rt AS (
    SELECT
      CAST(id AS VARCHAR) AS id,
      description
    FROM
      reason_types
    WHERE
      partition_0 = '2026'
      AND partition_1 = '11'
      AND partition_2 = '19'
      AND partition_3 = 'run_06'
  )
SELECT
  rt.description AS tipo_devolucion,
  CASE
    WHEN regexp_like (ic.reason_text, '^\s*\d+\s*\.') THEN regexp_extract (ic.reason_text, '^\s*(\d+)\s*\.', 1)
    ELSE LOWER(substr (TRIM(ic.reason_text), 1, 60))
  END AS causal,
  COUNT(*) AS casos,
  ROUND(100.0 * COUNT(*) / SUM(COUNT(*)) OVER (), 2) AS pct_participacion
FROM
  ic
  JOIN rt ON rt.id = ic.id_reason_type
GROUP BY
  1,
  2
ORDER BY
  3 DESC
LIMIT
  15