/*
1.13 Cartas con error

Objetivo:
Identificar la cantidad de cartas que presentan inconsistencias de procesamiento (registro), permitiendo monitorear la calidad de la información recibida y detectar focos de mejora en los procesos de origen.

Fórmula:
Cartas con error = Número total de cartas con error (derivadas a bandeja de Facturas con errores)

Ejemplo:
254 cartas que cayeron en la bandeja de Facturas con errores

*/
WITH
  rl AS (
    SELECT
      CAST(process_status AS VARCHAR) AS estado,
      NULLIF(CAST(process_error AS VARCHAR), '') AS error
    FROM
      return_letters
    WHERE
      partition_0 = '2026'
      AND partition_1 = '11'
      AND partition_2 = '19'
      AND partition_3 = 'run_06'
  )
SELECT
  COALESCE(error, '(sin tipo de error)') AS tipo_error,
  COUNT(*) AS cartas
FROM
  rl
WHERE
  estado = 'ERROR'
GROUP BY
  1
ORDER BY
  2 DESC