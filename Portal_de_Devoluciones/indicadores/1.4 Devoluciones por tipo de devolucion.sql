/*
1.4 Devoluciones por tipo de devolucion.
Segmentar la cantidad de devoluciones recibidas por tipo Administrativo y Médico, mostrando cantidades y montos asociados. Además debe poder identificar aquellos devoluciones de tipo mixto (flag de indicador "Mixto" que el usuario registra con la llegada de los casos médicos.

Fórmula:
Total devoluciones = Devoluciones Médicas + Devoluciones Administrativas | Debe mostrar: Cantidad por tipo y Monto total asociado por tipo. Considerando flag para devoluciones "Mixtas"

Ejemplo:
6,320 | S/ 204,500  [Segmentos] Devoluciones Médicas: Cantidad de casos - % del total.

Cómo identificar caso mixto:
En la UI del Portal de Devoluciones, existe una opción: hasAdminObservations (boolean). Falta encontrarlo en la data que tenemos en AWS para aplicar la lógica. Este flag se encuentra en los casos marcados como médicos. Si el flag viene True, se considera un caso mixto.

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
  COUNT(*) AS casos,
  ROUND(100.0 * COUNT(*) / SUM(COUNT(*)) OVER (), 1) AS pct_casos,
  ROUND(SUM(inv.monto), 2) AS monto
FROM
  ic
  JOIN inv ON inv.id = ic.id_invoice
  JOIN rt ON rt.id = ic.id_reason_type
GROUP BY
  1
ORDER BY
  2 DESC