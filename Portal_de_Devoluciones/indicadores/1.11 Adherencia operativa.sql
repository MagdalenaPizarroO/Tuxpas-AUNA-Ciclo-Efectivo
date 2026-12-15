/*
1.11 Adherencia operativa

Objetivo:
Medir el grado de utilización del Portal de Devoluciones, identificando qué porcentaje de las devoluciones del negocio son registradas y gestionadas a través de la plataforma respecto al total de devoluciones recibidas.

Fórmula:
Adherencia (%) = (Número de devoluciones "dentro de fecha" gestionadas a través del Portal [Completados + En curso] / Total de devoluciones recibidas dentro de fecha) × 100

Ejemplo:
55% = [Casos completados (3,000) + Casos en curso (476)] /  Total de devoluciones recibidas dentro de fecha (6,320) Considerar cortes de la información: agrupada en semanas, meses

Comentario:
Actualmente la adherencia se viene calculando sobre los casos administrativos. Para este modelo queremos ver administrativos y médicos. Mantener visibilidad adherencia general + tipo gestión ; quedan fuera los fuera de fecha.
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
  rl AS (
    SELECT
      CAST(id AS VARCHAR) AS id,
      CAST(source AS VARCHAR) AS source,
      TRY_CAST (CAST(created_at AS VARCHAR) AS TIMESTAMP) AS fecha
    FROM
      return_letters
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
      date_format (date_trunc ('month', rl.fecha), '%Y-%m') AS mes,
      CASE
        WHEN st.code LIKE '%PENDING_ASSIGNMENT' THEN 'Sin asignar'
        WHEN st.code LIKE '%PENDING' THEN 'Pendiente'
        WHEN st.code LIKE '%IN_PROGRESS' THEN 'En curso'
        WHEN st.code LIKE '%COMPLETED' THEN 'Completada'
        ELSE 'Otro'
      END AS segmento
    FROM
      ic
      JOIN rl ON rl.id = ic.id_return_letter
      JOIN rt ON rt.id = ic.id_reason_type
      JOIN st ON st.id = ic.current_state_id
    WHERE
      rt.description = 'Administrativo'
      AND NOT ic.fuera_de_fecha
  )
SELECT
  CASE
    WHEN GROUPING(mes) = 1 THEN 'TOTAL'
    ELSE mes
  END AS periodo,
  COUNT(*) AS total_dentro_de_fecha,
  count_if (segmento IN ('Completada', 'En curso')) AS gestionadas_en_portal,
  ROUND(
    100.0 * count_if (segmento IN ('Completada', 'En curso')) / COUNT(*),
    1
  ) AS adherencia_pct
FROM
  b
GROUP BY
  ROLLUP (mes)
ORDER BY
  1