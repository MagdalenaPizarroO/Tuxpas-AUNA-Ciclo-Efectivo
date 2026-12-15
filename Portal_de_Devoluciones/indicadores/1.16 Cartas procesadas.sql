/*
1.16 Cartas procesadas

Objetivo:
Mostrar la cantidad de cartas procesadas exitosamente, permitiendo evaluar la capacidad operativa, el avance de gestión y la efectividad del proceso de atención de devoluciones.

Fórmula:
Cartas procesadas = Número total de cartas validadas (derivadas a bandeja de "Facturas validadas SAP")

Ejemplo:
3,196 cartas

*/
WITH
  rl AS (
    SELECT
      CAST(id AS VARCHAR) AS id,
      CAST(process_status AS VARCHAR) AS estado
    FROM
      return_letters
    WHERE
      partition_0 = '2026'
      AND partition_1 = '11'
      AND partition_2 = '19'
      AND partition_3 = 'run_06'
  ),
  cs AS (
    SELECT DISTINCT
      CAST(id_return_letter AS VARCHAR) AS id
    FROM
      invoice_cases
    WHERE
      partition_0 = '2026'
      AND partition_1 = '11'
      AND partition_2 = '19'
      AND partition_3 = 'run_06'
  )
SELECT
  count_if (rl.estado = 'SUCCESS') AS cartas_success,
  count_if (
    rl.estado = 'SUCCESS'
    AND cs.id IS NOT NULL
  ) AS cartas_success_con_casos
FROM
  rl
  LEFT JOIN cs ON cs.id = rl.id