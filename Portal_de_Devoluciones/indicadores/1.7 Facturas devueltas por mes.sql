/*
1.7 Facturas devueltas por mes.

Objetivo:
Controlar la cantidad de facturas devueltas durante cada mes para evaluar la calidad del proceso de facturación y monitorear tendencias de mejora o deterioro.

Fórmula:
Facturas devueltas por mes = Número total de facturas devueltas en el mes | Debe mostrar: Información agrupada por mes y dividas por tipo de devolución administrativo y médico.

Ejemplo:
Mes 1: 4,000 ; Mes 2: 4,500 ; Mes 3: 5,200 .... Mes 6: 7,300  [Segmentos] Mes 1 (segmento "Administativo"): Cantidad de casos - % del total del mes 1

Comentario:
Se toma la misma fecha que en 0.7;
Se cuenta por factura, la idea es poder identificar mediante filtros si son reingresos por ejemplo. En el dashboard de Power BI debemos poder aplicar ese tipo de filtro (crear flags si es necesario)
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
  )
SELECT
  date_format (date_trunc ('month', rl.fecha), '%Y-%m') AS mes,
  rt.description AS tipo_devolucion,
  COUNT(*) AS casos,
  COUNT(DISTINCT ic.id_invoice) AS facturas_distintas
FROM
  ic
  JOIN rl ON rl.id = ic.id_return_letter
  JOIN rt ON rt.id = ic.id_reason_type
GROUP BY
  1,
  2
ORDER BY
  1,
  2