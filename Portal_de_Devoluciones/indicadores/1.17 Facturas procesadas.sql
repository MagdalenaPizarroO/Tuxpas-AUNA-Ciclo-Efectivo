/*
1.17 Facturas procesadas

Objetivo:
Permitir medir el volumen efectivo de facturas gestionadas y procesadas, facilitando el análisis del desempeño operativo y la productividad del proceso.

Fórmula:
Facturas procesadas = Número total de facturas validadas (derivadas a bandeja de "Facturas validadas SAP")

Ejemplo:
6.547

Comentario:
Monto total siempre campo omni_amount
*/
WITH
  inv AS (
    SELECT
      CAST(omni_invoice_status AS VARCHAR) AS estado_cobranza,
      TRY_CAST (CAST(omni_amount AS VARCHAR) AS DOUBLE) AS monto
    FROM
      invoices
    WHERE
      partition_0 = '2026'
      AND partition_1 = '11'
      AND partition_2 = '19'
      AND partition_3 = 'run_06'
  )
SELECT
  COUNT(*) AS filas_invoices,
  count_if (estado_cobranza <> 'NO EXISTE') AS facturas_con_datos_omni,
  ROUND(
    SUM(
      CASE
        WHEN estado_cobranza <> 'NO EXISTE' THEN monto
      END
    ),
    2
  ) AS importe
FROM
  inv