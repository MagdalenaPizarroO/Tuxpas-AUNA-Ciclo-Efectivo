/*
  dim_estado_sap  |  grano: 1 fila por estado SAP de la factura
  Fuente: valores distintos de invoices.omni_last_invoice_status. Partición 2026/11/19/run_06.
  Une con: invoices.omni_last_invoice_status, usando la misma regla de vacíos: COALESCE(NULLIF(TRIM(x), ''), '(vacío)').
  Valores actuales: DEVUELTO, RECIBIDO, ENVIADO, EMITIDO y '(vacío)' (facturas NO EXISTE en OMNI).
  El estado SAP es un atributo de la factura devuelta, no la definición de devolución.
*/
WITH
  stg_invoices AS (
    SELECT
      COALESCE(NULLIF(TRIM(CAST(omni_last_invoice_status AS VARCHAR)), ''), '(vacío)') AS estado_sap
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
  estado_sap,
  CASE estado_sap
    WHEN 'EMITIDO' THEN 1
    WHEN 'ENVIADO' THEN 2
    WHEN 'RECIBIDO' THEN 3
    WHEN 'DEVUELTO' THEN 4
    WHEN '(vacío)' THEN 6
    ELSE 5
  END AS orden
FROM
  stg_invoices
ORDER BY
  orden,
  estado_sap
