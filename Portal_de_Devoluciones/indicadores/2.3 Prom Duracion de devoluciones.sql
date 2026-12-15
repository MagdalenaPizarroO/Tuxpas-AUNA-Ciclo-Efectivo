/*
2.3 Prom Duracion de devoluciones

Objetivo:
Medir el tiempo promedio de gestión de las devoluciones completadas, desde su recepción en el Portal de Devoluciones hasta su cierre, con el fin de evaluar la eficiencia del proceso e identificar oportunidades de mejora para reducir los tiempos de ciclo

Fórmula:
Tiempo promedio = Suma (Días desde recepción hasta completado) / Cantidad de devoluciones completadas. Debe estar expresado en días y considerar únicamente casos completados dentro del período consultado (desde su recepción en el portal hasta que alcanza el estado Completado).

Comentario:
Fecha será siempre la de return_letters.created_at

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
  ch AS (
    SELECT
      CAST(id_invoice_case AS VARCHAR) AS id_caso,
      CAST(to_state_id AS VARCHAR) AS to_state_id,
      TRY_CAST (CAST("timestamp" AS VARCHAR) AS TIMESTAMP) AS ts
    FROM
      case_history
    WHERE
      partition_0 = '2026'
      AND partition_1 = '11'
      AND partition_2 = '19'
      AND partition_3 = 'run_06'
  ),
  done AS (
    SELECT
      ch.id_caso,
      MAX(ch.ts) AS ts_completado
    FROM
      ch
      JOIN st ON st.id = ch.to_state_id
    WHERE
      st.es_final
    GROUP BY
      1
  )
SELECT
  COUNT(*) AS casos_completados,
  ROUND(
    AVG(
      date_diff ('second', rl.fecha, done.ts_completado) / 86400.0
    ),
    1
  ) AS dias_promedio,
  ROUND(
    approx_percentile (
      date_diff ('second', rl.fecha, done.ts_completado) / 86400.0,
      0.5
    ),
    1
  ) AS dias_mediana
FROM
  done
  JOIN ic ON ic.id_caso = done.id_caso
  JOIN rl ON rl.id = ic.id_return_letter