/*
1.10 Ranking de Aseguradoras por cantidad de devoluciones y monto devuelto

Objetivo:
Monitorear a las aseguradoras que registran mayor cantidad de devoluciones y monto devuelto asociado por cada aseguradora para identificar patrones, causas recurrentes y oportunidades de mejora en la gestión documental y de facturación.

Fórmula:
Monto devuelto por Aseguradora = Suma del importe de las facturas devueltas por cada aseguradora | Debe mostrar: Ranking de aseguradoras ordenado de mayor a menor monto.   Monto de tarea completada

Ejemplo:
Aseguradora 1: 28,000 ; Aseguradora 2: S/. 5,500 ; Aseguradora 3: S/. 6,200 .... Aseguradora 6: S/. 7,300  [Segmentos] Aseguradora 1 ("Rimac"): Monto total Aseguradora  - % del monto total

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
  ins AS (
    SELECT
      CAST(id AS VARCHAR) AS id,
      name,
      TRY_CAST (CAST(reception_max_days AS VARCHAR) AS INTEGER) AS plazo
    FROM
      insurance_companies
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
  ) AS ranking_monto,
  RANK() OVER (
    ORDER BY
      COUNT(*) DESC
  ) AS ranking_casos,
  ins.name AS aseguradora,
  COUNT(*) AS casos,
  ROUND(SUM(inv.monto), 2) AS monto
FROM
  ic
  JOIN inv ON inv.id = ic.id_invoice
  JOIN ins ON ins.id = inv.id_insurance_company
GROUP BY
  ins.name
ORDER BY
  1