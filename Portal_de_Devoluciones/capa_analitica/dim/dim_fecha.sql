/*
  dim_fecha  |  grano: 1 fila por día calendario
  Fuente: sin tabla propia. El rango sale de los datos y de la fecha de corte (params). Partición 2026/11/19/run_06.
  Rango: desde el 1 de enero del año de la fecha más antigua (casos, cartas y eventos) hasta el 31 de diciembre del año
  de la fecha de corte (o de la fecha más reciente, si fuera posterior). Hoy: 2026-01-01 a 2026-12-31 (365 días).

  Une con (una relación activa y el resto inactivas en Power BI):
    fact_caso_devolucion.fecha_devolucion  (relación activa: mes de devolución de 1.7, 1.8 y 1.11)
    fact_caso_devolucion.fecha_caso
    fact_caso_devolucion.ts_completado (usar su fecha: CAST(ts_completado AS DATE), mes de cierre de 2.7)
    fact_caso_evento.fecha_evento
    fact_carta.fecha_devolucion
    fact_factura_draft.fecha_devolucion

  Columnas relativas (para filtros de último mes, últimos 3 meses, etc.), todas respecto de fecha_corte:
    dias_desde_corte   = fecha_corte - fecha (0 = corte, positivo = pasado, negativo = futuro).
    meses_desde_corte  = diferencia de meses calendario (0 = mes del corte, 1 = mes anterior).
    es_futuro          = fecha posterior al corte.
  No cubre fechas fuera del rango: fecha_recepcion_factura, fecha_apertura y fecha_cierre pueden ser anteriores y no
  tienen relación con dim_fecha (se usan como atributos y en rangos de antigüedad).
*/
WITH
  params AS (
    SELECT
      DATE '2026-11-19' AS fecha_corte
  ),
  stg_invoice_cases AS (
    SELECT
      CAST(
        TRY_CAST (CAST(created_at AS VARCHAR) AS TIMESTAMP) AS DATE
      ) AS fecha
    FROM
      invoice_cases
    WHERE
      partition_0 = '2026'
      AND partition_1 = '11'
      AND partition_2 = '19'
      AND partition_3 = 'run_06'
  ),
  stg_return_letters AS (
    SELECT
      CAST(
        TRY_CAST (CAST(created_at AS VARCHAR) AS TIMESTAMP) AS DATE
      ) AS fecha
    FROM
      return_letters
    WHERE
      partition_0 = '2026'
      AND partition_1 = '11'
      AND partition_2 = '19'
      AND partition_3 = 'run_06'
  ),
  stg_case_history AS (
    SELECT
      CAST(
        TRY_CAST (CAST("timestamp" AS VARCHAR) AS TIMESTAMP) AS DATE
      ) AS fecha
    FROM
      case_history
    WHERE
      partition_0 = '2026'
      AND partition_1 = '11'
      AND partition_2 = '19'
      AND partition_3 = 'run_06'
  ),
  fechas_datos AS (
    SELECT fecha FROM stg_invoice_cases
    UNION ALL
    SELECT fecha FROM stg_return_letters
    UNION ALL
    SELECT fecha FROM stg_case_history
  ),
  rango AS (
    SELECT
      date_trunc ('year', MIN(d.fecha)) AS desde,
      date_add (
        'day',
        -1,
        date_add (
          'year',
          1,
          date_trunc ('year', GREATEST(MAX(d.fecha), MAX(p.fecha_corte)))
        )
      ) AS hasta,
      MAX(p.fecha_corte) AS fecha_corte
    FROM
      fechas_datos d
      CROSS JOIN params p
  ),
  dias AS (
    SELECT
      CAST(t.d AS DATE) AS fecha,
      r.fecha_corte
    FROM
      rango r
      CROSS JOIN UNNEST (sequence (r.desde, r.hasta, INTERVAL '1' DAY)) AS t (d)
  )
  -- === CONSULTA FINAL ===
SELECT
  fecha,
  year (fecha) AS anio,
  quarter (fecha) AS trimestre,
  month (fecha) AS mes_num,
  CASE month (fecha)
    WHEN 1 THEN 'Enero'
    WHEN 2 THEN 'Febrero'
    WHEN 3 THEN 'Marzo'
    WHEN 4 THEN 'Abril'
    WHEN 5 THEN 'Mayo'
    WHEN 6 THEN 'Junio'
    WHEN 7 THEN 'Julio'
    WHEN 8 THEN 'Agosto'
    WHEN 9 THEN 'Septiembre'
    WHEN 10 THEN 'Octubre'
    WHEN 11 THEN 'Noviembre'
    ELSE 'Diciembre'
  END AS mes_nombre,
  date_format (fecha, '%Y-%m') AS anio_mes,
  year (fecha) * 100 + month (fecha) AS anio_mes_orden,
  date_trunc ('month', fecha) AS inicio_mes,
  day (fecha) AS dia_mes,
  day_of_week (fecha) AS dia_semana_num,
  CASE day_of_week (fecha)
    WHEN 1 THEN 'Lunes'
    WHEN 2 THEN 'Martes'
    WHEN 3 THEN 'Miércoles'
    WHEN 4 THEN 'Jueves'
    WHEN 5 THEN 'Viernes'
    WHEN 6 THEN 'Sábado'
    ELSE 'Domingo'
  END AS dia_semana_nombre,
  day_of_week (fecha) >= 6 AS es_fin_de_semana,
  week (fecha) AS semana_iso,
  fecha = fecha_corte AS es_fecha_corte,
  fecha > fecha_corte AS es_futuro,
  date_diff ('day', fecha, fecha_corte) AS dias_desde_corte,
  date_diff (
    'month',
    date_trunc ('month', fecha),
    date_trunc ('month', fecha_corte)
  ) AS meses_desde_corte
FROM
  dias
ORDER BY
  fecha
