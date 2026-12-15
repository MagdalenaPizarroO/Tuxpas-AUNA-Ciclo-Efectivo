/*
  INFORME DE VALIDACIÓN PARA NEGOCIO - 03 Facturas con error por agrupación
  Base: facturas leídas de las cartas que quedaron solo con estado ERROR (invoice_drafts), incluidas las que no tienen
  número de factura. Un registro es una carta y un número de factura.
  Partición: 2026 / 11 / 27 / run_06. Fecha de corte: 2026-11-27.
  Lógica: la misma de la capa analítica validada (capa_analitica/dim y capa_analitica/fact), embebida como CTEs.
  Montos en soles, campo omni_amount, como DECIMAL(18,2) para que el CSV no salga en notación científica.
  Fecha de los filtros y de los meses: llegada de la carta al portal (return_letters.created_at).
  Agrupaciones: Total, Situación, Aseguradora, Sede, Tipo de devolución, Mes de llegada de la carta.
  Situación:
    1. Existe en invoices con importe   la factura se encontró y tiene omni_amount
    2. Existe en invoices sin importe   la factura se encontró, pero sin omni_amount
    3. No existe en invoices            no cruza con invoices, por eso no tiene importe
    4. Sin número de factura            el registro no trae número de factura
  Columnas:
    registros_con_error           registros (carta y número de factura)
    facturas_unicas               números de factura distintos (un número puede venir en varias cartas; se cuenta en
                                  la carta más antigua)
    registros_sin_numero          registros sin número de factura
    facturas_unicas_con_importe / facturas_unicas_sin_importe
    importe                       suma de omni_amount de las facturas únicas que existen en invoices
  invoice_drafts no trae importe propio: el importe solo existe para las facturas que cruzan con invoices.
*/
WITH
  dim_sede AS (
WITH
  stg_sites AS (
    SELECT
      CAST(id AS VARCHAR) AS id_site,
      CAST(code AS VARCHAR) AS code,
      name
    FROM
      sites
    WHERE
      partition_0 = '2026'
      AND partition_1 = '11'
      AND partition_2 = '27'
      AND partition_3 = 'run_06'
  )
  
SELECT
  id_site,
  code AS codigo_sede,
  name AS sede
FROM
  stg_sites
ORDER BY
  TRY_CAST (id_site AS INTEGER)
  ),
  dim_aseguradora AS (
WITH
  stg_insurance_companies AS (
    SELECT
      CAST(id AS VARCHAR) AS id_insurance_company,
      CAST(code AS VARCHAR) AS code,
      name,
      TRY_CAST (CAST(reception_max_days AS VARCHAR) AS INTEGER) AS plazo_dias
    FROM
      insurance_companies
    WHERE
      partition_0 = '2026'
      AND partition_1 = '11'
      AND partition_2 = '27'
      AND partition_3 = 'run_06'
  )
  
SELECT
  id_insurance_company,
  code AS codigo_aseguradora,
  name AS aseguradora,
  plazo_dias
FROM
  stg_insurance_companies
ORDER BY
  TRY_CAST (id_insurance_company AS INTEGER)
  ),
  dim_tipo_devolucion AS (
WITH
  stg_reason_types AS (
    SELECT
      CAST(id AS VARCHAR) AS id_reason_type,
      CAST(code AS VARCHAR) AS code,
      description
    FROM
      reason_types
    WHERE
      partition_0 = '2026'
      AND partition_1 = '11'
      AND partition_2 = '27'
      AND partition_3 = 'run_06'
  )
  
SELECT
  id_reason_type,
  code AS codigo_tipo_devolucion,
  description AS tipo_devolucion
FROM
  stg_reason_types
ORDER BY
  TRY_CAST (id_reason_type AS INTEGER)
  ),
  fact_factura_draft AS (
WITH
  stg_invoice_drafts AS (
    SELECT
      CAST(id AS VARCHAR) AS id_draft,
      NULLIF(TRIM(CAST(invoice_number AS VARCHAR)), '') AS invoice_number,
      CAST(id_return_letter AS VARCHAR) AS id_return_letter,
      CAST(process_status AS VARCHAR) AS process_status,
      NULLIF(CAST(id_site AS VARCHAR), '') AS id_site,
      NULLIF(CAST(id_insurance_company AS VARCHAR), '') AS id_insurance_company,
      NULLIF(CAST(id_reason_type AS VARCHAR), '') AS id_reason_type,
      TRY_CAST (CAST(created_at AS VARCHAR) AS TIMESTAMP) AS ts_draft
    FROM
      invoice_drafts
    WHERE
      partition_0 = '2026'
      AND partition_1 = '11'
      AND partition_2 = '27'
      AND partition_3 = 'run_06'
  ),
  stg_invoices AS (
    SELECT
      CAST(invoice_number AS VARCHAR) AS invoice_number,
      NULLIF(CAST(id_site AS VARCHAR), '') AS id_site,
      TRY_CAST (CAST(omni_amount AS VARCHAR) AS DOUBLE) AS monto
    FROM
      invoices
    WHERE
      partition_0 = '2026'
      AND partition_1 = '11'
      AND partition_2 = '27'
      AND partition_3 = 'run_06'
  ),
  stg_return_letters AS (
    SELECT
      CAST(id AS VARCHAR) AS id_carta,
      TRY_CAST (CAST(created_at AS VARCHAR) AS TIMESTAMP) AS ts_carta
    FROM
      return_letters
    WHERE
      partition_0 = '2026'
      AND partition_1 = '11'
      AND partition_2 = '27'
      AND partition_3 = 'run_06'
  ),
  invoices_por_numero AS (
    SELECT
      invoice_number,
      MAX(monto) AS monto,
      MAX(id_site) AS id_site
    FROM
      stg_invoices
    GROUP BY
      invoice_number
  ),
  claves AS (
    SELECT
      id_return_letter AS id_carta,
      invoice_number,
      COUNT(*) AS n_drafts,
      count_if (process_status = 'ERROR') AS n_error,
      count_if (process_status = 'SUCCESS') AS n_ok,
      MIN(ts_draft) AS ts_primer_draft,
      MAX(id_site) AS id_site,
      MAX(id_insurance_company) AS id_insurance_company,
      MAX(id_reason_type) AS id_reason_type
    FROM
      stg_invoice_drafts
    GROUP BY
      id_return_letter,
      invoice_number
  ),
  detalle AS (
    SELECT
      c.id_carta,
      c.invoice_number,
      c.invoice_number IS NULL AS sin_numero_factura,
      c.n_drafts,
      c.n_error,
      c.n_ok,
      c.n_error > 0
      AND c.n_ok = 0 AS solo_error,
      i.invoice_number IS NOT NULL AS existe_en_invoices,
      i.monto,
      i.monto IS NOT NULL AS tiene_importe,
      COALESCE(c.id_site, i.id_site) AS id_site,
      c.id_insurance_company,
      c.id_reason_type,
      c.ts_primer_draft,
      CAST(rl.ts_carta AS DATE) AS fecha_devolucion
    FROM
      claves c
      LEFT JOIN invoices_por_numero i ON i.invoice_number = c.invoice_number
      LEFT JOIN stg_return_letters rl ON rl.id_carta = c.id_carta
  )
  
SELECT
  id_carta || '|' || COALESCE(invoice_number, '') AS clave_draft,
  id_carta,
  invoice_number,
  sin_numero_factura,
  n_drafts,
  n_error,
  n_ok,
  solo_error,
  existe_en_invoices,
  monto,
  tiene_importe,
  CASE
    WHEN invoice_number IS NULL THEN FALSE
    ELSE ROW_NUMBER() OVER (
      PARTITION BY
        invoice_number,
        solo_error
      ORDER BY
        ts_primer_draft,
        id_carta
    ) = 1
  END AS es_primera_aparicion_numero,
  id_site,
  id_insurance_company,
  id_reason_type,
  ts_primer_draft,
  fecha_devolucion
FROM
  detalle
  ),
  base AS (
    SELECT
      f.sin_numero_factura,
      f.existe_en_invoices,
      f.tiene_importe,
      f.es_primera_aparicion_numero,
      f.monto,
      f.fecha_devolucion,
      COALESCE(s.sede, '(sin dato)') AS sede_nombre,
      COALESCE(a.aseguradora, '(sin dato)') AS aseguradora_nombre,
      COALESCE(t.tipo_devolucion, '(sin dato)') AS tipo_nombre,
      CASE
        WHEN f.sin_numero_factura THEN '4. Sin número de factura'
        WHEN NOT f.existe_en_invoices THEN '3. No existe en invoices'
        WHEN NOT f.tiene_importe THEN '2. Existe en invoices sin importe'
        ELSE '1. Existe en invoices con importe'
      END AS situacion
    FROM
      fact_factura_draft f
      LEFT JOIN dim_sede s ON s.id_site = f.id_site
      LEFT JOIN dim_aseguradora a ON a.id_insurance_company = f.id_insurance_company
      LEFT JOIN dim_tipo_devolucion t ON t.id_reason_type = f.id_reason_type
    WHERE
      f.solo_error
  ),
  largo AS (
    SELECT
      b.sin_numero_factura,
      b.existe_en_invoices,
      b.tiene_importe,
      b.es_primera_aparicion_numero,
      b.monto,
      g.orden,
      g.agrupacion,
      COALESCE(g.valor, '(sin dato)') AS valor
    FROM
      base b
      CROSS JOIN UNNEST (
        ARRAY[1, 2, 3, 4, 5, 6],
        ARRAY[
          CAST('Total' AS VARCHAR),
          CAST('Situación' AS VARCHAR),
          CAST('Aseguradora' AS VARCHAR),
          CAST('Sede' AS VARCHAR),
          CAST('Tipo de devolución' AS VARCHAR),
          CAST('Mes de llegada de la carta' AS VARCHAR)
        ],
        ARRAY[
          CAST('Total' AS VARCHAR),
          CAST(b.situacion AS VARCHAR),
          CAST(b.aseguradora_nombre AS VARCHAR),
          CAST(b.sede_nombre AS VARCHAR),
          CAST(b.tipo_nombre AS VARCHAR),
          CAST(date_format(b.fecha_devolucion, '%Y-%m') AS VARCHAR)
        ]
      ) AS g (orden, agrupacion, valor)
  )
SELECT
  orden,
  agrupacion,
  valor,
  COUNT(*) AS registros_con_error,
  count_if (es_primera_aparicion_numero) AS facturas_unicas,
  count_if (sin_numero_factura) AS registros_sin_numero,
  count_if (es_primera_aparicion_numero AND tiene_importe) AS facturas_unicas_con_importe,
  count_if (es_primera_aparicion_numero AND NOT tiene_importe) AS facturas_unicas_sin_importe,
  CAST(
    ROUND(
      COALESCE(SUM(CASE WHEN es_primera_aparicion_numero AND existe_en_invoices THEN monto END), 0),
      2
    ) AS DECIMAL(18, 2)
  ) AS importe
FROM
  largo
GROUP BY
  orden,
  agrupacion,
  valor
ORDER BY
  orden,
  CASE
    WHEN agrupacion IN ('Situación', 'Mes de llegada de la carta') THEN valor
  END,
  registros_con_error DESC,
  valor
