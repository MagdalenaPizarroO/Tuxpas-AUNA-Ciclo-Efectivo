/*
1.12 Total de cartas

Objetivo:
Mostrar el volumen total de cartas de devolución recibidas para dimensionar la carga operativa y servir como base para el cálculo de indicadores de productividad y eficiencia.

Fórmula:
Total de cartas = Número total de cartas recibidas (Total de cartas tomadas por el Portal)

Ejemplo:
3,450 cartas

Comentario:
Mantener todas las cartas que llegan por correo y manual
*/
WITH
  rl AS (
    SELECT
      CAST(source AS VARCHAR) AS source,
      CAST(state AS VARCHAR) = 'true' AS activa
    FROM
      return_letters
    WHERE
      partition_0 = '2026'
      AND partition_1 = '11'
      AND partition_2 = '19'
      AND partition_3 = 'run_06'
  )
SELECT
  CASE
    WHEN GROUPING(source) = 1 THEN 'TOTAL'
    ELSE source
  END AS canal,
  COUNT(*) AS cartas,
  count_if (activa) AS cartas_activas
FROM
  rl
GROUP BY
  ROLLUP (source)
ORDER BY
  2 DESC