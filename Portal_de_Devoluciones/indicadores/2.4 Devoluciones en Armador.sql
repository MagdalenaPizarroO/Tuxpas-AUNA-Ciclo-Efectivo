/*
Indicador:
2.4 Devoluciones en Armador

Objetivo:
Medir el volumen y monto de las devoluciones gestionadas por el rol Armador, considerando todas las etapas del proceso (Sin asignar, Pendiente, En curso y Completada), con el fin de monitorear la carga de trabajo administrada y dar seguimiento al avance de la gestión de devoluciones.

Fórmula:
Devoluciones Armador = Sin asignar + Pendientes + En curso + Completadas (del rol Armador) | Debe mostrar: Cantidades y monto asociado.

Indicador:
2.4 Devoluciones en Auditoría médica

Objetivo:
Medir el volumen y monto de las devoluciones gestionadas por el rol Auditor, considerando todas las etapas del proceso (Sin asignar, Pendiente, En curso y Completada), con el fin de monitorear la carga de trabajo administrada y dar seguimiento al avance de la gestión de devoluciones.

Fórmula:
Devoluciones Auditor = Sin asignar + Pendientes + En curso + Completadas (del rol Auditor) | Debe mostrar: Cantidades y monto asociado.

Indicador:
2.4 Devoluciones en Facturación

Objetivo:
Medir el volumen y monto de las devoluciones gestionadas por el rol Ejecutivo, considerando todas las etapas del proceso (Sin asignar, Pendiente, En curso y Completada), con el fin de monitorear la carga de trabajo administrada y dar seguimiento al avance de la gestión de devoluciones.

Fórmula:
Devoluciones Ejecutivo = Sin asignar + Pendientes + En curso + Completadas (del rol Ejecutivo de Facturación) | Debe mostrar: Cantidades y monto asociado.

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
  b AS (
    SELECT
      CASE
        WHEN st.code LIKE 'ADMIN%' THEN 'Ejecutivo'
        WHEN st.code LIKE 'BUILDER%' THEN 'Armador'
        WHEN st.code LIKE 'AUDITOR%' THEN 'Auditor médico'
        ELSE 'Otro'
      END AS rol,
      CASE
        WHEN st.code LIKE '%PENDING_ASSIGNMENT' THEN 'Sin asignar'
        WHEN st.code LIKE '%PENDING' THEN 'Pendiente'
        WHEN st.code LIKE '%IN_PROGRESS' THEN 'En curso'
        WHEN st.code LIKE '%COMPLETED' THEN 'Completada'
        ELSE 'Otro'
      END AS segmento,
      inv.monto
    FROM
      ic
      JOIN st ON st.id = ic.current_state_id
      LEFT JOIN inv ON inv.id = ic.id_invoice
  )
SELECT
  rol,
  COUNT(*) AS total,
  count_if (segmento = 'Sin asignar') AS sin_asignar,
  count_if (segmento = 'Pendiente') AS pendientes,
  count_if (segmento = 'En curso') AS en_curso,
  count_if (segmento = 'Completada') AS completadas,
  ROUND(SUM(monto), 2) AS monto_total
FROM
  b
GROUP BY
  1
ORDER BY
  2 DESC