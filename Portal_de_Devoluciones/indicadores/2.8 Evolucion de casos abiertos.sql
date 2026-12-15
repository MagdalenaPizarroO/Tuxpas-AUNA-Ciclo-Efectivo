/*
2.8 Evolucion de casos abiertos (últimos 6 meses)

Objetivo:
Monitorear la evolución mensual de los casos abiertos durante los últimos seis meses, considerando los estados Sin asignar, Pendiente y En curso, con el fin de identificar tendencias en la carga operativa, detectar acumulaciones de trabajo y evaluar la capacidad del proceso para atender oportunamente las devoluciones.

Fórmula:
Casos abiertos = Pendientes + En curso + Sin asignar | Debe mostrar: Evolución mensual de los últimos seis meses

Ejemplo:
Mes 1: 450 ; Mes 2: 623 ; Mes 3: 358 .... Mes 6: 276 [segmentos] Sin asignar / Pendiente / En curso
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
  ev AS (
    SELECT
      ch.id_caso,
      MIN(
        CASE
          WHEN st.code LIKE '%PENDING'
          AND st.code NOT LIKE '%PENDING_ASSIGNMENT' THEN ch.ts
        END
      ) AS ts_asignado,
      MIN(
        CASE
          WHEN st.code LIKE '%IN_PROGRESS' THEN ch.ts
        END
      ) AS ts_inicio,
      MAX(
        CASE
          WHEN st.es_final THEN ch.ts
        END
      ) AS ts_completado
    FROM
      ch
      JOIN st ON st.id = ch.to_state_id
    GROUP BY
      1
  ),
  meses AS (
    SELECT
      CAST(
        date_add ('month', - n, date_trunc ('month', CURRENT_DATE)) AS TIMESTAMP
      ) AS mes_inicio,
      CAST(
        date_add ('month', 1 - n, date_trunc ('month', CURRENT_DATE)) AS TIMESTAMP
      ) AS corte
    FROM
      UNNEST (sequence (0, 5)) AS t (n)
  )
SELECT
  date_format (m.mes_inicio, '%Y-%m') AS mes,
  COUNT(*) AS casos_abiertos,
  count_if (COALESCE(e.ts_inicio < m.corte, FALSE)) AS en_curso,
  count_if (
    NOT COALESCE(e.ts_inicio < m.corte, FALSE)
    AND COALESCE(e.ts_asignado < m.corte, FALSE)
  ) AS pendientes,
  count_if (
    NOT COALESCE(e.ts_inicio < m.corte, FALSE)
    AND NOT COALESCE(e.ts_asignado < m.corte, FALSE)
  ) AS sin_asignar
FROM
  meses m
  CROSS JOIN ic
  LEFT JOIN ev e ON e.id_caso = ic.id_caso
WHERE
  ic.fecha_caso < m.corte
  AND (
    e.ts_completado IS NULL
    OR e.ts_completado >= m.corte
  )
GROUP BY
  m.mes_inicio
ORDER BY
  m.mes_inicio