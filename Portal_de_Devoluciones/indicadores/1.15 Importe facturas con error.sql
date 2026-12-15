/*
1.15 Importe facturas con error

Objetivo:
Mostrar el valor económico asociado a las devoluciones, permitiendo dimensionar el impacto financiero, analizar montos por segmento y priorizar acciones según el riesgo o relevancia económica.

Fórmula:
Importe = Monto asociado al total de facturas con errores

Ejemplo:
S/. 47,735.03


Comentario:
De momento mostramos solo las que sí existen en invoices y marcadas como ERROR en drafts ; mantener visibilidad de las que no tienen monto (no cruza drafts con invoices)

*/

WITH
  d AS (
    SELECT
      CAST(id_return_letter AS VARCHAR) AS id_carta,
      NULLIF(TRIM(CAST(invoice_number AS VARCHAR)), '') AS invoice_number,
      CAST(process_status AS VARCHAR) AS estado
    FROM
      invoice_drafts
    WHERE
      partition_0 = '2026'
      AND partition_1 = '11'
      AND partition_2 = '19'
      AND partition_3 = 'run_06'
  ),
  i AS (
    SELECT
      CAST(invoice_number AS VARCHAR) AS invoice_number,
      MAX(TRY_CAST (CAST(omni_amount AS VARCHAR) AS DOUBLE)) AS monto
    FROM
      invoices
    WHERE
      partition_0 = '2026'
      AND partition_1 = '11'
      AND partition_2 = '19'
      AND partition_3 = 'run_06'
    GROUP BY
      1
  ),
  k AS (
    SELECT
      d.id_carta,
      d.invoice_number,
      count_if (d.estado = 'ERROR') AS n_error,
      count_if (d.estado = 'SUCCESS') AS n_ok,
      MAX(i.invoice_number) IS NOT NULL AS existe_en_invoices,
      MAX(i.monto) AS monto
    FROM
      d
      LEFT JOIN i ON i.invoice_number = d.invoice_number
    GROUP BY
      1,
      2
  )
SELECT
  existe_en_invoices,
  COUNT(*) AS claves_solo_error,
  ROUND(SUM(monto), 2) AS importe_disponible
FROM
  k
WHERE
  n_error > 0
  AND n_ok = 0
GROUP BY
  1
ORDER BY
  1