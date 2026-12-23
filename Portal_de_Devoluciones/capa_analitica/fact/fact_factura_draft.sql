/*
  fact_factura_draft  |  grano: 1 fila por clave (carta + invoice_number) de invoice_drafts
  Fuente: invoice_drafts + invoices (importe) + return_letters (fecha). Partición 2026/11/19/run_06.
  Filas esperadas: 14,454 claves (14,547 drafts, 3,980 cartas). 54 claves no tienen número de factura.

  invoice_drafts son las facturas leídas de las cartas, con el estado de su validación (SUCCESS o ERROR).
  No tiene importe: el importe se obtiene uniendo por invoice_number con invoices.

  Llaves hacia dimensiones y hechos:
    id_carta              -> fact_carta.id_carta
    id_site               -> dim_sede.id_site
    id_insurance_company  -> dim_aseguradora.id_insurance_company
    id_reason_type        -> dim_tipo_devolucion.id_reason_type
    fecha_devolucion      -> dim_fecha (Task 9)

  Reglas:
    - solo_error = la clave tiene al menos un draft ERROR y ningún SUCCESS (regla de 1.15). Son las "facturas con error".
      Hoy 7,051 claves (6,997 con número y 54 sin número). 2 claves tienen ambos estados y no cuentan como solo_error.
    - es_error_vigente = solo_error, NO existe en invoices y la carta esta activa (es_carta_activa). Son las facturas con
      error que siguen sin resolver: excluye las ya recuperadas en un reproceso (tienen caso) y las de cartas que un
      usuario desactivo. En run_06 son 118 claves (22 sin numero). El 18/12 eran 19 (17 con numero, 16 unicas, y 2 sin
      numero), frente a 3,988 "facturas con error unicas" historicas. Para contar facturas unicas: es_error_vigente
      Y (es_primera_aparicion_numero O sin_numero_factura).
    - existe_en_invoices: el invoice_number (tal cual, sin normalizar) existe en invoices. Las solo_error que existen
      ya fueron recuperadas en un reproceso (todas tienen caso). Las demás no tienen importe.
    - monto = MAX(omni_amount) por invoice_number (invoices repite 20 números; 19 con montos distintos, igual que 1.15).
    - tiene_importe = existe_en_invoices con monto. Las claves sin importe deben mostrarse en el tablero, no ocultarse.
    - sin_numero_factura: drafts sin invoice_number (se agrupan por carta). Se conservan como filas; no cruzan con invoices.
    - es_primera_aparicion_numero: un mismo número puede estar en varias cartas (303 números solo_error). La marca es TRUE
      en la clave más antigua de cada número, dentro de su grupo (solo_error o no). Para contar facturas únicas con error
      o sumar su importe sin duplicar: solo_error = true Y es_primera_aparicion_numero = true. Siempre FALSE si no hay número.
    - id_site: el del draft; si falta (296 drafts), el de la factura en invoices.
    - fecha_devolucion = return_letters.created_at de la carta (llegada al portal).
*/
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
      AND partition_2 = '19'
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
      AND partition_2 = '19'
      AND partition_3 = 'run_06'
  ),
  stg_return_letters AS (
    SELECT
      CAST(id AS VARCHAR) AS id_carta,
      TRY_CAST (CAST(created_at AS VARCHAR) AS TIMESTAMP) AS ts_carta,
      CAST(state AS VARCHAR) = 'true' AS es_activa
    FROM
      return_letters
    WHERE
      partition_0 = '2026'
      AND partition_1 = '11'
      AND partition_2 = '19'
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
      COALESCE(rl.es_activa, FALSE) AS es_carta_activa,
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
  -- === CONSULTA FINAL ===
SELECT
  id_carta || '|' || COALESCE(invoice_number, '') AS clave_draft,
  id_carta,
  invoice_number,
  sin_numero_factura,
  n_drafts,
  n_error,
  n_ok,
  solo_error,
  es_carta_activa,
  solo_error
  AND NOT existe_en_invoices
  AND es_carta_activa AS es_error_vigente,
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
