/*
Indicador:
3.1 Devoluciones por Ejecutivo (con opción de filtro)

Objetivo:
Identificar la distribución de devoluciones por Ejecutivo y analizar el desempeño. Debe permitir filtrar los registros

Fórmula:
Listado de Ejecutivos (con opción de filtro)

Comentario:
normalizar (JCUMPA y jcumpa).
levantar la mano en casos como bhuaman no existe en temp_users para visibilizar y corregir cuando corresponda


Indicador:
3.1 Asignadas

Objetivo:
Identificar la cantidad total de asignaciones realizadas al Ejecutivo en un periodo de tiempo

Fórmula:
Número total de casos asignados al Ejecutivo


Indicador:
3.1 Monto asignadas

Objetivo:
Identificar el monto asociado a la cantidad total de asignaciones realizadas al Ejecutivo en un periodo de tiempo

Fórmula:
Monto asociado a los casos asignados


Indicador:
3.1 Pendientes

Objetivo:
Identificar la cantidad total de casos pendientes de gestión por parte del Ejecutivo en un periodo de tiempo

Fórmula:
Número total de casos pendientes asociados al Ejecutivo


Indicador:
3.1 Monto pendientes

Objetivo:
Identificar el monto asociado a la cantidad total de casos pendiente por parte del Ejecutivo en un periodo de tiempo

Fórmula:
Monto asociado a los casos pendientes


Indicador:
3.1 En curso

Objetivo:
Identificar la cantidad total de casos en progreso del Ejecutivo en un periodo de tiempo

Fórmula:
Número total de casos en curso del Ejecutivo


Indicador:
3.1 Monto en curso

Objetivo:
Identificar el monto asociado a la cantidad total de casos en curso del Ejecutivo en un periodo de tiempo

Fórmula:
Monto asociado a los casos en curso


Indicador:
3.1 Completadas

Objetivo:
Identificar la cantidad total de casos completados del Ejecutivo en un periodo de tiempo

Fórmula:
Número total de casos completados del Ejecutivo

Comentario:
Considera estados intermedios y no finales del proceso. Por ejemplo: "Completado Armador" "Completado Auditor" "Completado Ejecutivo"


Indicador:
3.1 Monto completadas

Objetivo:
Identificar el monto asociado a la cantidad total de casos completados del Ejecutivo en un periodo de tiempo

Fórmula:
Monto asociado a los casos completados


Indicador:
3.1 % Productividad

Objetivo:
Medir el porcentaje de devoluciones asignadas que han sido completadas durante el período analizado, con el fin de evaluar la productividad y el nivel de ejecución de la gestión operativa, identificando la capacidad del equipo para convertir las asignaciones recibidas en casos finalizados.

Fórmula:
%Productividad = (Completadas / Asignadas) x 100


Comentario:
un caso reasignado cuenta dos veces? lo consideraremos pero agregar una marca para mostrar cuántos fueron reasignados en el periodo


Indicador:
3.1 % Avance

Objetivo:
Medir el porcentaje de avance de las devoluciones asignadas, considerando aquellas que se encuentran En curso o Completadas, con el fin de evaluar el progreso de la gestión y dar seguimiento al nivel de ejecución del trabajo asignado durante el período analizado.

Fórmula:
%Avance = [(En curso + Completadas) / Asignadas] x 100%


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
  tu AS (
    SELECT
      CAST(id AS VARCHAR) AS id,
      user_name,
      profiles
    FROM
      temp_users
    WHERE
      partition_0 = '2026'
      AND partition_1 = '11'
      AND partition_2 = '19'
      AND partition_3 = 'run_06'
  ),
  b AS (
    SELECT
      tu.user_name AS usuario,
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
      JOIN tu ON tu.id = ic.assigned_user_id
      JOIN st ON st.id = ic.current_state_id
      LEFT JOIN inv ON inv.id = ic.id_invoice
    WHERE
      ic.assigned_user_id <> '0'
  )
SELECT
  usuario,
  COUNT(*) AS asignadas,
  ROUND(SUM(monto), 2) AS monto_asignadas,
  count_if (segmento = 'Pendiente') AS pendientes,
  ROUND(
    SUM(
      CASE
        WHEN segmento = 'Pendiente' THEN monto
      END
    ),
    2
  ) AS monto_pendientes,
  count_if (segmento = 'En curso') AS en_curso,
  ROUND(
    SUM(
      CASE
        WHEN segmento = 'En curso' THEN monto
      END
    ),
    2
  ) AS monto_en_curso,
  count_if (segmento = 'Completada') AS completadas,
  ROUND(
    SUM(
      CASE
        WHEN segmento = 'Completada' THEN monto
      END
    ),
    2
  ) AS monto_completadas,
  ROUND(100.0 * count_if (segmento = 'Completada') / COUNT(*), 1) AS productividad_pct,
  ROUND(
    100.0 * count_if (segmento IN ('En curso', 'Completada')) / COUNT(*),
    1
  ) AS avance_pct
FROM
  b
GROUP BY
  1
ORDER BY
  2 DESC