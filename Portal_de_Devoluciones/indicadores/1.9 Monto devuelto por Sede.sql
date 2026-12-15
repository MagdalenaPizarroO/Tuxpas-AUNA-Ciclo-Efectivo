/*
1.9 Monto devuelto por Sede

Objetivo:
Medir el monto total de las facturas devueltas en cada sede, con el fin de identificar sucursales con mayores incidencias de devolución y establecer acciones de mejora en los procesos de facturación.

Fórmula:
Monto devuelto por Sede = Suma del importe de las facturas devueltas por cada sede. | Debe mostrar: Ranking de sedes ordenado de mayor a menor monto.

Ejemplo:
Sede 1: 28,000 ; Sede 2: S/. 5,500 ; Sede 3: S/. 6,200 .... Sede 6: S/. 7,300  [Segmentos] Sede 1 ("Delgado"): Monto total sede  - % del monto total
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
  inv AS (
    SELECT
      CAST(id AS VARCHAR) AS id,
      invoice_number_normalized,
      omni_encounter,
      CAST(id_insurance_company AS VARCHAR) AS id_insurance_company,
      CAST(id_site AS VARCHAR) AS id_site,
      omni_attention_type,
      omni_last_invoice_status,
      TRY_CAST (CAST(omni_amount AS VARCHAR) AS DOUBLE) AS monto,
      CAST(
        TRY_CAST (CAST(omni_opening_encounter_date AS VARCHAR) AS TIMESTAMP) AS DATE
      ) AS fecha_apertura,
      CAST(
        TRY_CAST (CAST(omni_closing_encounter_date AS VARCHAR) AS TIMESTAMP) AS DATE
      ) AS fecha_cierre
    FROM
      invoices
    WHERE
      partition_0 = '2026'
      AND partition_1 = '11'
      AND partition_2 = '19'
      AND partition_3 = 'run_06'
  ),
  si AS (
    SELECT
      CAST(id AS VARCHAR) AS id,
      name
    FROM
      sites
    WHERE
      partition_0 = '2026'
      AND partition_1 = '11'
      AND partition_2 = '19'
      AND partition_3 = 'run_06'
  )
SELECT
  RANK() OVER (
    ORDER BY
      SUM(inv.monto) DESC
  ) AS ranking,
  si.name AS sede,
  COUNT(*) AS casos,
  ROUND(SUM(inv.monto), 2) AS monto,
  ROUND(100.0 * SUM(inv.monto) / SUM(SUM(inv.monto)) OVER (), 1) AS pct_monto
FROM
  ic
  JOIN inv ON inv.id = ic.id_invoice
  JOIN si ON si.id = inv.id_site
GROUP BY
  si.name
ORDER BY
  1