/*
2.2 % Cumplimiento

Objetivo:
Medir el porcentaje de devoluciones completadas respecto al total de devoluciones gestionadas en el período seleccionado, proporcionando visibilidad de la cantidad y el monto de devoluciones Completadas y Pendientes (Pendiente + En curso) para dar seguimiento al avance de la gestión.

Fórmula:
%Cumplimiento = (Devoluciones completadas / Total devoluciones) x 100 | Debe mostrar: Porcentaje de cumplimiento, Cantidad y monto segmentados en Pendientes (Pendiente + En curso) y Completadas.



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
  st AS (
    SELECT
      CAST(id AS VARCHAR) AS id,
      CAST(code AS VARCHAR) AS code,
      name,
      CAST(is_final_state AS VARCHAR) = 'true' AS es_final
    FROM
      workflow_states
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
  ),
  b AS (
    SELECT
      rt.description AS tipo,
      CASE
        WHEN st.code LIKE '%PENDING_ASSIGNMENT' THEN 'Sin asignar'
        WHEN st.code LIKE '%PENDING' THEN 'Pendiente'
        WHEN st.code LIKE '%IN_PROGRESS' THEN 'En curso'
        WHEN st.code LIKE '%COMPLETED' THEN 'Completada'
        ELSE 'Otro'
      END AS segmento
    FROM
      ic
      JOIN st ON st.id = ic.current_state_id
      JOIN rt ON rt.id = ic.id_reason_type
  )
SELECT
  CASE
    WHEN GROUPING(tipo) = 1 THEN 'TOTAL'
    ELSE tipo
  END AS tipo,
  COUNT(*) AS total_devoluciones,
  count_if (segmento = 'Completada') AS completadas,
  count_if (segmento IN ('Pendiente', 'En curso')) AS pendientes,
  ROUND(100.0 * count_if (segmento = 'Completada') / COUNT(*), 1) AS cumplimiento_pct
FROM
  b
GROUP BY
  ROLLUP (tipo)
ORDER BY
  2 DESC