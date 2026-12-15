-- =====================================================================================
-- Portal de devoluciones: queries de muestra para Athena (una por indicador o filtro)
-- Base de datos: auna-dl-prd-devoluciones-raw-db (las tablas van sin prefijo).
-- Cada consulta es independiente y solo usa CTE (no crea objetos). Todas filtran la extraccion:
--   partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19'
-- La columna "Query Athena (muestra)" de "Portal de devoluciones indicadores.tsv" trae las mismas
-- consultas en una sola linea, junto con el resultado de referencia obtenido en una prueba local.
-- Complementa a athena_indicadores_devoluciones.sql (version completa con filtros opcionales).
-- No se ejecutaron en Athena: se probaron localmente (sintaxis Trino con sqlglot; logica con DuckDB sobre los CSV).
-- =====================================================================================


-- Fila 3: Aseguradora
-- Filtro Aseguradora: valores y casos
WITH ic AS (
  SELECT CAST(id AS VARCHAR) AS id_caso, CAST(id_invoice AS VARCHAR) AS id_invoice,
         CAST(id_return_letter AS VARCHAR) AS id_return_letter, CAST(id_reason_type AS VARCHAR) AS id_reason_type,
         CAST(current_state_id AS VARCHAR) AS current_state_id, CAST(observation AS VARCHAR) AS observation,
         CAST(is_out_of_date AS VARCHAR) = 'true' AS fuera_de_fecha,
         COALESCE(NULLIF(CAST(assigned_user_id AS VARCHAR), ''), '0') AS assigned_user_id,
         reason_text,
         TRY_CAST(CAST(created_at AS VARCHAR) AS TIMESTAMP) AS fecha_caso,
         CAST(TRY_CAST(CAST(invoice_reception_date AS VARCHAR) AS TIMESTAMP) AS DATE) AS fecha_recepcion_factura,
         CAST(TRY_CAST(CAST(iafas_letter_date AS VARCHAR) AS TIMESTAMP) AS DATE) AS fecha_carta
  FROM invoice_cases
  WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19' AND CAST(status AS VARCHAR) = 'true'), inv AS (
  SELECT CAST(id AS VARCHAR) AS id, invoice_number_normalized, omni_encounter,
         CAST(id_insurance_company AS VARCHAR) AS id_insurance_company, CAST(id_site AS VARCHAR) AS id_site,
         omni_attention_type, omni_last_invoice_status,
         TRY_CAST(CAST(omni_amount AS VARCHAR) AS DOUBLE) AS monto,
         CAST(TRY_CAST(CAST(omni_opening_encounter_date AS VARCHAR) AS TIMESTAMP) AS DATE) AS fecha_apertura,
         CAST(TRY_CAST(CAST(omni_closing_encounter_date AS VARCHAR) AS TIMESTAMP) AS DATE) AS fecha_cierre
  FROM invoices WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19'), ins AS (
  SELECT CAST(id AS VARCHAR) AS id, name, TRY_CAST(CAST(reception_max_days AS VARCHAR) AS INTEGER) AS plazo
  FROM insurance_companies WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19')
SELECT ins.name AS aseguradora, count(*) AS casos
FROM ic
JOIN inv ON inv.id = ic.id_invoice
JOIN ins ON ins.id = inv.id_insurance_company
GROUP BY 1
ORDER BY 2 DESC;


-- Fila 4: Sede
-- Filtro Sede: valores y casos
WITH ic AS (
  SELECT CAST(id AS VARCHAR) AS id_caso, CAST(id_invoice AS VARCHAR) AS id_invoice,
         CAST(id_return_letter AS VARCHAR) AS id_return_letter, CAST(id_reason_type AS VARCHAR) AS id_reason_type,
         CAST(current_state_id AS VARCHAR) AS current_state_id, CAST(observation AS VARCHAR) AS observation,
         CAST(is_out_of_date AS VARCHAR) = 'true' AS fuera_de_fecha,
         COALESCE(NULLIF(CAST(assigned_user_id AS VARCHAR), ''), '0') AS assigned_user_id,
         reason_text,
         TRY_CAST(CAST(created_at AS VARCHAR) AS TIMESTAMP) AS fecha_caso,
         CAST(TRY_CAST(CAST(invoice_reception_date AS VARCHAR) AS TIMESTAMP) AS DATE) AS fecha_recepcion_factura,
         CAST(TRY_CAST(CAST(iafas_letter_date AS VARCHAR) AS TIMESTAMP) AS DATE) AS fecha_carta
  FROM invoice_cases
  WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19' AND CAST(status AS VARCHAR) = 'true'), inv AS (
  SELECT CAST(id AS VARCHAR) AS id, invoice_number_normalized, omni_encounter,
         CAST(id_insurance_company AS VARCHAR) AS id_insurance_company, CAST(id_site AS VARCHAR) AS id_site,
         omni_attention_type, omni_last_invoice_status,
         TRY_CAST(CAST(omni_amount AS VARCHAR) AS DOUBLE) AS monto,
         CAST(TRY_CAST(CAST(omni_opening_encounter_date AS VARCHAR) AS TIMESTAMP) AS DATE) AS fecha_apertura,
         CAST(TRY_CAST(CAST(omni_closing_encounter_date AS VARCHAR) AS TIMESTAMP) AS DATE) AS fecha_cierre
  FROM invoices WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19'), si AS (SELECT CAST(id AS VARCHAR) AS id, name FROM sites WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19')
SELECT si.name AS sede, count(*) AS casos
FROM ic
JOIN inv ON inv.id = ic.id_invoice
JOIN si ON si.id = inv.id_site
GROUP BY 1
ORDER BY 2 DESC;


-- Fila 5: Tipo de devolución
-- Filtro Tipo de devolución: valores y casos
WITH ic AS (
  SELECT CAST(id AS VARCHAR) AS id_caso, CAST(id_invoice AS VARCHAR) AS id_invoice,
         CAST(id_return_letter AS VARCHAR) AS id_return_letter, CAST(id_reason_type AS VARCHAR) AS id_reason_type,
         CAST(current_state_id AS VARCHAR) AS current_state_id, CAST(observation AS VARCHAR) AS observation,
         CAST(is_out_of_date AS VARCHAR) = 'true' AS fuera_de_fecha,
         COALESCE(NULLIF(CAST(assigned_user_id AS VARCHAR), ''), '0') AS assigned_user_id,
         reason_text,
         TRY_CAST(CAST(created_at AS VARCHAR) AS TIMESTAMP) AS fecha_caso,
         CAST(TRY_CAST(CAST(invoice_reception_date AS VARCHAR) AS TIMESTAMP) AS DATE) AS fecha_recepcion_factura,
         CAST(TRY_CAST(CAST(iafas_letter_date AS VARCHAR) AS TIMESTAMP) AS DATE) AS fecha_carta
  FROM invoice_cases
  WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19' AND CAST(status AS VARCHAR) = 'true'), rt AS (SELECT CAST(id AS VARCHAR) AS id, description FROM reason_types WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19')
SELECT rt.description AS tipo_devolucion, count(*) AS casos
FROM ic
JOIN rt ON rt.id = ic.id_reason_type
GROUP BY 1
ORDER BY 2 DESC;


-- Fila 6: Tipo de atención
-- Filtro Tipo de atención: valores y casos
WITH ic AS (
  SELECT CAST(id AS VARCHAR) AS id_caso, CAST(id_invoice AS VARCHAR) AS id_invoice,
         CAST(id_return_letter AS VARCHAR) AS id_return_letter, CAST(id_reason_type AS VARCHAR) AS id_reason_type,
         CAST(current_state_id AS VARCHAR) AS current_state_id, CAST(observation AS VARCHAR) AS observation,
         CAST(is_out_of_date AS VARCHAR) = 'true' AS fuera_de_fecha,
         COALESCE(NULLIF(CAST(assigned_user_id AS VARCHAR), ''), '0') AS assigned_user_id,
         reason_text,
         TRY_CAST(CAST(created_at AS VARCHAR) AS TIMESTAMP) AS fecha_caso,
         CAST(TRY_CAST(CAST(invoice_reception_date AS VARCHAR) AS TIMESTAMP) AS DATE) AS fecha_recepcion_factura,
         CAST(TRY_CAST(CAST(iafas_letter_date AS VARCHAR) AS TIMESTAMP) AS DATE) AS fecha_carta
  FROM invoice_cases
  WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19' AND CAST(status AS VARCHAR) = 'true'), inv AS (
  SELECT CAST(id AS VARCHAR) AS id, invoice_number_normalized, omni_encounter,
         CAST(id_insurance_company AS VARCHAR) AS id_insurance_company, CAST(id_site AS VARCHAR) AS id_site,
         omni_attention_type, omni_last_invoice_status,
         TRY_CAST(CAST(omni_amount AS VARCHAR) AS DOUBLE) AS monto,
         CAST(TRY_CAST(CAST(omni_opening_encounter_date AS VARCHAR) AS TIMESTAMP) AS DATE) AS fecha_apertura,
         CAST(TRY_CAST(CAST(omni_closing_encounter_date AS VARCHAR) AS TIMESTAMP) AS DATE) AS fecha_cierre
  FROM invoices WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19')
SELECT COALESCE(inv.omni_attention_type, '(sin dato)') AS tipo_atencion, count(*) AS casos
FROM ic
JOIN inv ON inv.id = ic.id_invoice
GROUP BY 1
ORDER BY 2 DESC;


-- Fila 7: Canal de origen
-- Filtro Canal de origen: valores y casos
WITH ic AS (
  SELECT CAST(id AS VARCHAR) AS id_caso, CAST(id_invoice AS VARCHAR) AS id_invoice,
         CAST(id_return_letter AS VARCHAR) AS id_return_letter, CAST(id_reason_type AS VARCHAR) AS id_reason_type,
         CAST(current_state_id AS VARCHAR) AS current_state_id, CAST(observation AS VARCHAR) AS observation,
         CAST(is_out_of_date AS VARCHAR) = 'true' AS fuera_de_fecha,
         COALESCE(NULLIF(CAST(assigned_user_id AS VARCHAR), ''), '0') AS assigned_user_id,
         reason_text,
         TRY_CAST(CAST(created_at AS VARCHAR) AS TIMESTAMP) AS fecha_caso,
         CAST(TRY_CAST(CAST(invoice_reception_date AS VARCHAR) AS TIMESTAMP) AS DATE) AS fecha_recepcion_factura,
         CAST(TRY_CAST(CAST(iafas_letter_date AS VARCHAR) AS TIMESTAMP) AS DATE) AS fecha_carta
  FROM invoice_cases
  WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19' AND CAST(status AS VARCHAR) = 'true'), rl AS (
  SELECT CAST(id AS VARCHAR) AS id, CAST(source AS VARCHAR) AS source,
         TRY_CAST(CAST(created_at AS VARCHAR) AS TIMESTAMP) AS fecha
  FROM return_letters WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19')
SELECT CASE rl.source WHEN 'MAIL' THEN 'Correo' WHEN 'DRIVE' THEN 'Carga manual' ELSE rl.source END AS canal_origen,
       count(*) AS casos
FROM ic
JOIN rl ON rl.id = ic.id_return_letter
GROUP BY 1
ORDER BY 2 DESC;


-- Fila 8: Estado de facturación (estado en portal de devoluciones)
-- Filtro Estado de facturación (estado en el portal): valores, segmento y casos
WITH ic AS (
  SELECT CAST(id AS VARCHAR) AS id_caso, CAST(id_invoice AS VARCHAR) AS id_invoice,
         CAST(id_return_letter AS VARCHAR) AS id_return_letter, CAST(id_reason_type AS VARCHAR) AS id_reason_type,
         CAST(current_state_id AS VARCHAR) AS current_state_id, CAST(observation AS VARCHAR) AS observation,
         CAST(is_out_of_date AS VARCHAR) = 'true' AS fuera_de_fecha,
         COALESCE(NULLIF(CAST(assigned_user_id AS VARCHAR), ''), '0') AS assigned_user_id,
         reason_text,
         TRY_CAST(CAST(created_at AS VARCHAR) AS TIMESTAMP) AS fecha_caso,
         CAST(TRY_CAST(CAST(invoice_reception_date AS VARCHAR) AS TIMESTAMP) AS DATE) AS fecha_recepcion_factura,
         CAST(TRY_CAST(CAST(iafas_letter_date AS VARCHAR) AS TIMESTAMP) AS DATE) AS fecha_carta
  FROM invoice_cases
  WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19' AND CAST(status AS VARCHAR) = 'true'), st AS (
  SELECT CAST(id AS VARCHAR) AS id, CAST(code AS VARCHAR) AS code, name,
         CAST(is_final_state AS VARCHAR) = 'true' AS es_final
  FROM workflow_states WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19')
SELECT st.name AS estado_portal, CASE WHEN st.code LIKE '%PENDING_ASSIGNMENT' THEN 'Sin asignar' WHEN st.code LIKE '%PENDING' THEN 'Pendiente' WHEN st.code LIKE '%IN_PROGRESS' THEN 'En curso' WHEN st.code LIKE '%COMPLETED' THEN 'Completada' ELSE 'Otro' END AS segmento, count(*) AS casos
FROM ic
JOIN st ON st.id = ic.current_state_id
GROUP BY 1, 2
ORDER BY 3 DESC;


-- Fila 9: Fecha desde
-- Filtro Fecha desde / hasta (ejemplo del requerimiento: 02/07/2026 a 02/09/2026)
WITH ic AS (
  SELECT CAST(id AS VARCHAR) AS id_caso, CAST(id_invoice AS VARCHAR) AS id_invoice,
         CAST(id_return_letter AS VARCHAR) AS id_return_letter, CAST(id_reason_type AS VARCHAR) AS id_reason_type,
         CAST(current_state_id AS VARCHAR) AS current_state_id, CAST(observation AS VARCHAR) AS observation,
         CAST(is_out_of_date AS VARCHAR) = 'true' AS fuera_de_fecha,
         COALESCE(NULLIF(CAST(assigned_user_id AS VARCHAR), ''), '0') AS assigned_user_id,
         reason_text,
         TRY_CAST(CAST(created_at AS VARCHAR) AS TIMESTAMP) AS fecha_caso,
         CAST(TRY_CAST(CAST(invoice_reception_date AS VARCHAR) AS TIMESTAMP) AS DATE) AS fecha_recepcion_factura,
         CAST(TRY_CAST(CAST(iafas_letter_date AS VARCHAR) AS TIMESTAMP) AS DATE) AS fecha_carta
  FROM invoice_cases
  WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19' AND CAST(status AS VARCHAR) = 'true'), rl AS (
  SELECT CAST(id AS VARCHAR) AS id, CAST(source AS VARCHAR) AS source,
         TRY_CAST(CAST(created_at AS VARCHAR) AS TIMESTAMP) AS fecha
  FROM return_letters WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19')
SELECT count(*) AS casos, count(DISTINCT ic.id_invoice) AS facturas_distintas
FROM ic
JOIN rl ON rl.id = ic.id_return_letter
WHERE rl.fecha >= TIMESTAMP '2026-07-02 00:00:00'
  AND rl.fecha <  TIMESTAMP '2026-09-03 00:00:00';


-- Fila 11: Estado SAP
-- Filtro Estado SAP: valores y casos
WITH ic AS (
  SELECT CAST(id AS VARCHAR) AS id_caso, CAST(id_invoice AS VARCHAR) AS id_invoice,
         CAST(id_return_letter AS VARCHAR) AS id_return_letter, CAST(id_reason_type AS VARCHAR) AS id_reason_type,
         CAST(current_state_id AS VARCHAR) AS current_state_id, CAST(observation AS VARCHAR) AS observation,
         CAST(is_out_of_date AS VARCHAR) = 'true' AS fuera_de_fecha,
         COALESCE(NULLIF(CAST(assigned_user_id AS VARCHAR), ''), '0') AS assigned_user_id,
         reason_text,
         TRY_CAST(CAST(created_at AS VARCHAR) AS TIMESTAMP) AS fecha_caso,
         CAST(TRY_CAST(CAST(invoice_reception_date AS VARCHAR) AS TIMESTAMP) AS DATE) AS fecha_recepcion_factura,
         CAST(TRY_CAST(CAST(iafas_letter_date AS VARCHAR) AS TIMESTAMP) AS DATE) AS fecha_carta
  FROM invoice_cases
  WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19' AND CAST(status AS VARCHAR) = 'true'), inv AS (
  SELECT CAST(id AS VARCHAR) AS id, invoice_number_normalized, omni_encounter,
         CAST(id_insurance_company AS VARCHAR) AS id_insurance_company, CAST(id_site AS VARCHAR) AS id_site,
         omni_attention_type, omni_last_invoice_status,
         TRY_CAST(CAST(omni_amount AS VARCHAR) AS DOUBLE) AS monto,
         CAST(TRY_CAST(CAST(omni_opening_encounter_date AS VARCHAR) AS TIMESTAMP) AS DATE) AS fecha_apertura,
         CAST(TRY_CAST(CAST(omni_closing_encounter_date AS VARCHAR) AS TIMESTAMP) AS DATE) AS fecha_cierre
  FROM invoices WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19')
SELECT COALESCE(inv.omni_last_invoice_status, '(vacío)') AS estado_sap, count(*) AS casos
FROM ic
JOIN inv ON inv.id = ic.id_invoice
GROUP BY 1
ORDER BY 2 DESC;


-- Fila 12: Observación
-- Filtro Observación: valores y casos
WITH ic AS (
  SELECT CAST(id AS VARCHAR) AS id_caso, CAST(id_invoice AS VARCHAR) AS id_invoice,
         CAST(id_return_letter AS VARCHAR) AS id_return_letter, CAST(id_reason_type AS VARCHAR) AS id_reason_type,
         CAST(current_state_id AS VARCHAR) AS current_state_id, CAST(observation AS VARCHAR) AS observation,
         CAST(is_out_of_date AS VARCHAR) = 'true' AS fuera_de_fecha,
         COALESCE(NULLIF(CAST(assigned_user_id AS VARCHAR), ''), '0') AS assigned_user_id,
         reason_text,
         TRY_CAST(CAST(created_at AS VARCHAR) AS TIMESTAMP) AS fecha_caso,
         CAST(TRY_CAST(CAST(invoice_reception_date AS VARCHAR) AS TIMESTAMP) AS DATE) AS fecha_recepcion_factura,
         CAST(TRY_CAST(CAST(iafas_letter_date AS VARCHAR) AS TIMESTAMP) AS DATE) AS fecha_carta
  FROM invoice_cases
  WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19' AND CAST(status AS VARCHAR) = 'true')
SELECT CASE ic.observation WHEN 'NO_OBS' THEN 'Sin observación (1ra devolución)' WHEN 'REENTRY' THEN 'Reingreso'
                           WHEN 'DUPLICATED' THEN 'Duplicado' ELSE ic.observation END AS observacion,
       count(*) AS casos
FROM ic
GROUP BY 1
ORDER BY 2 DESC;


-- Fila 13: Control de fecha (Dentro de fecha / Fuera de fecha)
-- Filtro Control de fecha: casos y comprobación de la regla deducida (plazo de la aseguradora)
WITH ic AS (
  SELECT CAST(id AS VARCHAR) AS id_caso, CAST(id_invoice AS VARCHAR) AS id_invoice,
         CAST(id_return_letter AS VARCHAR) AS id_return_letter, CAST(id_reason_type AS VARCHAR) AS id_reason_type,
         CAST(current_state_id AS VARCHAR) AS current_state_id, CAST(observation AS VARCHAR) AS observation,
         CAST(is_out_of_date AS VARCHAR) = 'true' AS fuera_de_fecha,
         COALESCE(NULLIF(CAST(assigned_user_id AS VARCHAR), ''), '0') AS assigned_user_id,
         reason_text,
         TRY_CAST(CAST(created_at AS VARCHAR) AS TIMESTAMP) AS fecha_caso,
         CAST(TRY_CAST(CAST(invoice_reception_date AS VARCHAR) AS TIMESTAMP) AS DATE) AS fecha_recepcion_factura,
         CAST(TRY_CAST(CAST(iafas_letter_date AS VARCHAR) AS TIMESTAMP) AS DATE) AS fecha_carta
  FROM invoice_cases
  WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19' AND CAST(status AS VARCHAR) = 'true'), inv AS (
  SELECT CAST(id AS VARCHAR) AS id, invoice_number_normalized, omni_encounter,
         CAST(id_insurance_company AS VARCHAR) AS id_insurance_company, CAST(id_site AS VARCHAR) AS id_site,
         omni_attention_type, omni_last_invoice_status,
         TRY_CAST(CAST(omni_amount AS VARCHAR) AS DOUBLE) AS monto,
         CAST(TRY_CAST(CAST(omni_opening_encounter_date AS VARCHAR) AS TIMESTAMP) AS DATE) AS fecha_apertura,
         CAST(TRY_CAST(CAST(omni_closing_encounter_date AS VARCHAR) AS TIMESTAMP) AS DATE) AS fecha_cierre
  FROM invoices WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19'), ins AS (
  SELECT CAST(id AS VARCHAR) AS id, name, TRY_CAST(CAST(reception_max_days AS VARCHAR) AS INTEGER) AS plazo
  FROM insurance_companies WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19')
SELECT CASE WHEN ic.fuera_de_fecha THEN 'Fuera de fecha' ELSE 'Dentro de fecha' END AS control_fecha,
       count(*) AS casos,
       count_if(date_diff('day', ic.fecha_recepcion_factura, ic.fecha_carta) >= ins.plazo) AS regla_indica_fuera,
       count_if(ic.fecha_recepcion_factura IS NULL) AS sin_fecha_recepcion
FROM ic
JOIN inv ON inv.id = ic.id_invoice
JOIN ins ON ins.id = inv.id_insurance_company
GROUP BY 1
ORDER BY 1;


-- Fila 14: Buscador por:
-- Buscador por Nro. de factura y/o encuentro (ejemplo)
WITH ic AS (
  SELECT CAST(id AS VARCHAR) AS id_caso, CAST(id_invoice AS VARCHAR) AS id_invoice,
         CAST(id_return_letter AS VARCHAR) AS id_return_letter, CAST(id_reason_type AS VARCHAR) AS id_reason_type,
         CAST(current_state_id AS VARCHAR) AS current_state_id, CAST(observation AS VARCHAR) AS observation,
         CAST(is_out_of_date AS VARCHAR) = 'true' AS fuera_de_fecha,
         COALESCE(NULLIF(CAST(assigned_user_id AS VARCHAR), ''), '0') AS assigned_user_id,
         reason_text,
         TRY_CAST(CAST(created_at AS VARCHAR) AS TIMESTAMP) AS fecha_caso,
         CAST(TRY_CAST(CAST(invoice_reception_date AS VARCHAR) AS TIMESTAMP) AS DATE) AS fecha_recepcion_factura,
         CAST(TRY_CAST(CAST(iafas_letter_date AS VARCHAR) AS TIMESTAMP) AS DATE) AS fecha_carta
  FROM invoice_cases
  WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19' AND CAST(status AS VARCHAR) = 'true'), inv AS (
  SELECT CAST(id AS VARCHAR) AS id, invoice_number_normalized, omni_encounter,
         CAST(id_insurance_company AS VARCHAR) AS id_insurance_company, CAST(id_site AS VARCHAR) AS id_site,
         omni_attention_type, omni_last_invoice_status,
         TRY_CAST(CAST(omni_amount AS VARCHAR) AS DOUBLE) AS monto,
         CAST(TRY_CAST(CAST(omni_opening_encounter_date AS VARCHAR) AS TIMESTAMP) AS DATE) AS fecha_apertura,
         CAST(TRY_CAST(CAST(omni_closing_encounter_date AS VARCHAR) AS TIMESTAMP) AS DATE) AS fecha_cierre
  FROM invoices WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19')
SELECT ic.id_caso, inv.invoice_number_normalized, inv.omni_encounter, ic.observation, inv.monto
FROM ic
JOIN inv ON inv.id = ic.id_invoice
WHERE inv.invoice_number_normalized = '01-0F770-0624457' OR inv.omni_encounter = '28653821';


-- Fila 15: Fecha de recepción de devolución
-- Filtro Fecha de recepción de devolución: menos y más de 30 días
WITH ic AS (
  SELECT CAST(id AS VARCHAR) AS id_caso, CAST(id_invoice AS VARCHAR) AS id_invoice,
         CAST(id_return_letter AS VARCHAR) AS id_return_letter, CAST(id_reason_type AS VARCHAR) AS id_reason_type,
         CAST(current_state_id AS VARCHAR) AS current_state_id, CAST(observation AS VARCHAR) AS observation,
         CAST(is_out_of_date AS VARCHAR) = 'true' AS fuera_de_fecha,
         COALESCE(NULLIF(CAST(assigned_user_id AS VARCHAR), ''), '0') AS assigned_user_id,
         reason_text,
         TRY_CAST(CAST(created_at AS VARCHAR) AS TIMESTAMP) AS fecha_caso,
         CAST(TRY_CAST(CAST(invoice_reception_date AS VARCHAR) AS TIMESTAMP) AS DATE) AS fecha_recepcion_factura,
         CAST(TRY_CAST(CAST(iafas_letter_date AS VARCHAR) AS TIMESTAMP) AS DATE) AS fecha_carta
  FROM invoice_cases
  WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19' AND CAST(status AS VARCHAR) = 'true'), rl AS (
  SELECT CAST(id AS VARCHAR) AS id, CAST(source AS VARCHAR) AS source,
         TRY_CAST(CAST(created_at AS VARCHAR) AS TIMESTAMP) AS fecha
  FROM return_letters WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19')
SELECT CASE WHEN date_diff('day', CAST(rl.fecha AS DATE), current_date) <= 30 THEN '<= 30 días' ELSE '> 30 días' END AS rango_recepcion,
       count(*) AS casos
FROM ic
JOIN rl ON rl.id = ic.id_return_letter
GROUP BY 1
ORDER BY 1;


-- Fila 17: Fecha de apertura ( CEX , URG) / Fecha de alta (HOSP)
-- Filtro Fecha de apertura (CEX, URG) / alta (HOSP): menos y más de 180 días
WITH ic AS (
  SELECT CAST(id AS VARCHAR) AS id_caso, CAST(id_invoice AS VARCHAR) AS id_invoice,
         CAST(id_return_letter AS VARCHAR) AS id_return_letter, CAST(id_reason_type AS VARCHAR) AS id_reason_type,
         CAST(current_state_id AS VARCHAR) AS current_state_id, CAST(observation AS VARCHAR) AS observation,
         CAST(is_out_of_date AS VARCHAR) = 'true' AS fuera_de_fecha,
         COALESCE(NULLIF(CAST(assigned_user_id AS VARCHAR), ''), '0') AS assigned_user_id,
         reason_text,
         TRY_CAST(CAST(created_at AS VARCHAR) AS TIMESTAMP) AS fecha_caso,
         CAST(TRY_CAST(CAST(invoice_reception_date AS VARCHAR) AS TIMESTAMP) AS DATE) AS fecha_recepcion_factura,
         CAST(TRY_CAST(CAST(iafas_letter_date AS VARCHAR) AS TIMESTAMP) AS DATE) AS fecha_carta
  FROM invoice_cases
  WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19' AND CAST(status AS VARCHAR) = 'true'), inv AS (
  SELECT CAST(id AS VARCHAR) AS id, invoice_number_normalized, omni_encounter,
         CAST(id_insurance_company AS VARCHAR) AS id_insurance_company, CAST(id_site AS VARCHAR) AS id_site,
         omni_attention_type, omni_last_invoice_status,
         TRY_CAST(CAST(omni_amount AS VARCHAR) AS DOUBLE) AS monto,
         CAST(TRY_CAST(CAST(omni_opening_encounter_date AS VARCHAR) AS TIMESTAMP) AS DATE) AS fecha_apertura,
         CAST(TRY_CAST(CAST(omni_closing_encounter_date AS VARCHAR) AS TIMESTAMP) AS DATE) AS fecha_cierre
  FROM invoices WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19')
SELECT CASE WHEN date_diff('day',
                           CASE WHEN inv.omni_attention_type = 'HOSP' THEN COALESCE(inv.fecha_cierre, inv.fecha_apertura) ELSE inv.fecha_apertura END,
                           current_date) <= 180
            THEN '<= 180 días' ELSE '> 180 días' END AS antiguedad_atencion,
       count(*) AS casos
FROM ic
JOIN inv ON inv.id = ic.id_invoice
GROUP BY 1
ORDER BY 1;


-- Fila 18: Importe reclamado (rangos)
-- Filtro Importe (rangos de ejemplo, por definir con negocio)
WITH ic AS (
  SELECT CAST(id AS VARCHAR) AS id_caso, CAST(id_invoice AS VARCHAR) AS id_invoice,
         CAST(id_return_letter AS VARCHAR) AS id_return_letter, CAST(id_reason_type AS VARCHAR) AS id_reason_type,
         CAST(current_state_id AS VARCHAR) AS current_state_id, CAST(observation AS VARCHAR) AS observation,
         CAST(is_out_of_date AS VARCHAR) = 'true' AS fuera_de_fecha,
         COALESCE(NULLIF(CAST(assigned_user_id AS VARCHAR), ''), '0') AS assigned_user_id,
         reason_text,
         TRY_CAST(CAST(created_at AS VARCHAR) AS TIMESTAMP) AS fecha_caso,
         CAST(TRY_CAST(CAST(invoice_reception_date AS VARCHAR) AS TIMESTAMP) AS DATE) AS fecha_recepcion_factura,
         CAST(TRY_CAST(CAST(iafas_letter_date AS VARCHAR) AS TIMESTAMP) AS DATE) AS fecha_carta
  FROM invoice_cases
  WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19' AND CAST(status AS VARCHAR) = 'true'), inv AS (
  SELECT CAST(id AS VARCHAR) AS id, invoice_number_normalized, omni_encounter,
         CAST(id_insurance_company AS VARCHAR) AS id_insurance_company, CAST(id_site AS VARCHAR) AS id_site,
         omni_attention_type, omni_last_invoice_status,
         TRY_CAST(CAST(omni_amount AS VARCHAR) AS DOUBLE) AS monto,
         CAST(TRY_CAST(CAST(omni_opening_encounter_date AS VARCHAR) AS TIMESTAMP) AS DATE) AS fecha_apertura,
         CAST(TRY_CAST(CAST(omni_closing_encounter_date AS VARCHAR) AS TIMESTAMP) AS DATE) AS fecha_cierre
  FROM invoices WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19')
SELECT CASE WHEN inv.monto IS NULL THEN '(sin monto)' WHEN inv.monto <= 100 THEN 'a. hasta 100'
            WHEN inv.monto <= 500 THEN 'b. 100 a 500' WHEN inv.monto <= 1000 THEN 'c. 500 a 1,000'
            WHEN inv.monto <= 5000 THEN 'd. 1,000 a 5,000' ELSE 'e. más de 5,000' END AS rango_importe,
       count(*) AS casos, round(sum(inv.monto), 2) AS monto
FROM ic
JOIN inv ON inv.id = ic.id_invoice
GROUP BY 1
ORDER BY 1;


-- Fila 20: Total de devoluciones
-- Indicador 1: Total de devoluciones, con segmentos de estado
WITH ic AS (
  SELECT CAST(id AS VARCHAR) AS id_caso, CAST(id_invoice AS VARCHAR) AS id_invoice,
         CAST(id_return_letter AS VARCHAR) AS id_return_letter, CAST(id_reason_type AS VARCHAR) AS id_reason_type,
         CAST(current_state_id AS VARCHAR) AS current_state_id, CAST(observation AS VARCHAR) AS observation,
         CAST(is_out_of_date AS VARCHAR) = 'true' AS fuera_de_fecha,
         COALESCE(NULLIF(CAST(assigned_user_id AS VARCHAR), ''), '0') AS assigned_user_id,
         reason_text,
         TRY_CAST(CAST(created_at AS VARCHAR) AS TIMESTAMP) AS fecha_caso,
         CAST(TRY_CAST(CAST(invoice_reception_date AS VARCHAR) AS TIMESTAMP) AS DATE) AS fecha_recepcion_factura,
         CAST(TRY_CAST(CAST(iafas_letter_date AS VARCHAR) AS TIMESTAMP) AS DATE) AS fecha_carta
  FROM invoice_cases
  WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19' AND CAST(status AS VARCHAR) = 'true'), inv AS (
  SELECT CAST(id AS VARCHAR) AS id, invoice_number_normalized, omni_encounter,
         CAST(id_insurance_company AS VARCHAR) AS id_insurance_company, CAST(id_site AS VARCHAR) AS id_site,
         omni_attention_type, omni_last_invoice_status,
         TRY_CAST(CAST(omni_amount AS VARCHAR) AS DOUBLE) AS monto,
         CAST(TRY_CAST(CAST(omni_opening_encounter_date AS VARCHAR) AS TIMESTAMP) AS DATE) AS fecha_apertura,
         CAST(TRY_CAST(CAST(omni_closing_encounter_date AS VARCHAR) AS TIMESTAMP) AS DATE) AS fecha_cierre
  FROM invoices WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19'), st AS (
  SELECT CAST(id AS VARCHAR) AS id, CAST(code AS VARCHAR) AS code, name,
         CAST(is_final_state AS VARCHAR) = 'true' AS es_final
  FROM workflow_states WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19'),
b AS (
  SELECT ic.id_invoice, CASE WHEN st.code LIKE '%PENDING_ASSIGNMENT' THEN 'Sin asignar' WHEN st.code LIKE '%PENDING' THEN 'Pendiente' WHEN st.code LIKE '%IN_PROGRESS' THEN 'En curso' WHEN st.code LIKE '%COMPLETED' THEN 'Completada' ELSE 'Otro' END AS segmento, inv.monto
  FROM ic
  JOIN st ON st.id = ic.current_state_id
  LEFT JOIN inv ON inv.id = ic.id_invoice)
SELECT CASE WHEN grouping(segmento) = 1 THEN 'TOTAL' ELSE segmento END AS segmento,
       count(*) AS casos, count(DISTINCT id_invoice) AS facturas_distintas, round(sum(monto), 2) AS monto
FROM b
GROUP BY ROLLUP (segmento)
ORDER BY 2 DESC;


-- Fila 21: Total de devoluciones por aseguradora
-- Indicador 2: Total de devoluciones por aseguradora (cantidad y monto)
WITH ic AS (
  SELECT CAST(id AS VARCHAR) AS id_caso, CAST(id_invoice AS VARCHAR) AS id_invoice,
         CAST(id_return_letter AS VARCHAR) AS id_return_letter, CAST(id_reason_type AS VARCHAR) AS id_reason_type,
         CAST(current_state_id AS VARCHAR) AS current_state_id, CAST(observation AS VARCHAR) AS observation,
         CAST(is_out_of_date AS VARCHAR) = 'true' AS fuera_de_fecha,
         COALESCE(NULLIF(CAST(assigned_user_id AS VARCHAR), ''), '0') AS assigned_user_id,
         reason_text,
         TRY_CAST(CAST(created_at AS VARCHAR) AS TIMESTAMP) AS fecha_caso,
         CAST(TRY_CAST(CAST(invoice_reception_date AS VARCHAR) AS TIMESTAMP) AS DATE) AS fecha_recepcion_factura,
         CAST(TRY_CAST(CAST(iafas_letter_date AS VARCHAR) AS TIMESTAMP) AS DATE) AS fecha_carta
  FROM invoice_cases
  WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19' AND CAST(status AS VARCHAR) = 'true'), inv AS (
  SELECT CAST(id AS VARCHAR) AS id, invoice_number_normalized, omni_encounter,
         CAST(id_insurance_company AS VARCHAR) AS id_insurance_company, CAST(id_site AS VARCHAR) AS id_site,
         omni_attention_type, omni_last_invoice_status,
         TRY_CAST(CAST(omni_amount AS VARCHAR) AS DOUBLE) AS monto,
         CAST(TRY_CAST(CAST(omni_opening_encounter_date AS VARCHAR) AS TIMESTAMP) AS DATE) AS fecha_apertura,
         CAST(TRY_CAST(CAST(omni_closing_encounter_date AS VARCHAR) AS TIMESTAMP) AS DATE) AS fecha_cierre
  FROM invoices WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19'), ins AS (
  SELECT CAST(id AS VARCHAR) AS id, name, TRY_CAST(CAST(reception_max_days AS VARCHAR) AS INTEGER) AS plazo
  FROM insurance_companies WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19')
SELECT ins.name AS aseguradora, count(*) AS casos, round(sum(inv.monto), 2) AS monto,
       round(100.0 * sum(inv.monto) / sum(sum(inv.monto)) OVER (), 1) AS pct_monto
FROM ic
JOIN inv ON inv.id = ic.id_invoice
JOIN ins ON ins.id = inv.id_insurance_company
GROUP BY 1
ORDER BY 3 DESC;


-- Fila 22: Ranking de devoluciones por causal (tabla de causales)
-- Indicador 3: Ranking de devoluciones por causal (aproximación con el código inicial del texto)
WITH ic AS (
  SELECT CAST(id AS VARCHAR) AS id_caso, CAST(id_invoice AS VARCHAR) AS id_invoice,
         CAST(id_return_letter AS VARCHAR) AS id_return_letter, CAST(id_reason_type AS VARCHAR) AS id_reason_type,
         CAST(current_state_id AS VARCHAR) AS current_state_id, CAST(observation AS VARCHAR) AS observation,
         CAST(is_out_of_date AS VARCHAR) = 'true' AS fuera_de_fecha,
         COALESCE(NULLIF(CAST(assigned_user_id AS VARCHAR), ''), '0') AS assigned_user_id,
         reason_text,
         TRY_CAST(CAST(created_at AS VARCHAR) AS TIMESTAMP) AS fecha_caso,
         CAST(TRY_CAST(CAST(invoice_reception_date AS VARCHAR) AS TIMESTAMP) AS DATE) AS fecha_recepcion_factura,
         CAST(TRY_CAST(CAST(iafas_letter_date AS VARCHAR) AS TIMESTAMP) AS DATE) AS fecha_carta
  FROM invoice_cases
  WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19' AND CAST(status AS VARCHAR) = 'true'), rt AS (SELECT CAST(id AS VARCHAR) AS id, description FROM reason_types WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19')
SELECT rt.description AS tipo_devolucion,
       CASE WHEN regexp_like(ic.reason_text, '^\s*\d+\s*\.') THEN regexp_extract(ic.reason_text, '^\s*(\d+)\s*\.', 1)
            ELSE lower(substr(trim(ic.reason_text), 1, 60)) END AS causal,
       count(*) AS casos, round(100.0 * count(*) / sum(count(*)) OVER (), 2) AS pct_participacion
FROM ic
JOIN rt ON rt.id = ic.id_reason_type
GROUP BY 1, 2
ORDER BY 3 DESC
LIMIT 15;


-- Fila 23: Devoluciones por tipo de devolución
-- Indicador 4: Devoluciones por tipo de devolución (la bandera Mixto no existe)
WITH ic AS (
  SELECT CAST(id AS VARCHAR) AS id_caso, CAST(id_invoice AS VARCHAR) AS id_invoice,
         CAST(id_return_letter AS VARCHAR) AS id_return_letter, CAST(id_reason_type AS VARCHAR) AS id_reason_type,
         CAST(current_state_id AS VARCHAR) AS current_state_id, CAST(observation AS VARCHAR) AS observation,
         CAST(is_out_of_date AS VARCHAR) = 'true' AS fuera_de_fecha,
         COALESCE(NULLIF(CAST(assigned_user_id AS VARCHAR), ''), '0') AS assigned_user_id,
         reason_text,
         TRY_CAST(CAST(created_at AS VARCHAR) AS TIMESTAMP) AS fecha_caso,
         CAST(TRY_CAST(CAST(invoice_reception_date AS VARCHAR) AS TIMESTAMP) AS DATE) AS fecha_recepcion_factura,
         CAST(TRY_CAST(CAST(iafas_letter_date AS VARCHAR) AS TIMESTAMP) AS DATE) AS fecha_carta
  FROM invoice_cases
  WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19' AND CAST(status AS VARCHAR) = 'true'), inv AS (
  SELECT CAST(id AS VARCHAR) AS id, invoice_number_normalized, omni_encounter,
         CAST(id_insurance_company AS VARCHAR) AS id_insurance_company, CAST(id_site AS VARCHAR) AS id_site,
         omni_attention_type, omni_last_invoice_status,
         TRY_CAST(CAST(omni_amount AS VARCHAR) AS DOUBLE) AS monto,
         CAST(TRY_CAST(CAST(omni_opening_encounter_date AS VARCHAR) AS TIMESTAMP) AS DATE) AS fecha_apertura,
         CAST(TRY_CAST(CAST(omni_closing_encounter_date AS VARCHAR) AS TIMESTAMP) AS DATE) AS fecha_cierre
  FROM invoices WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19'), rt AS (SELECT CAST(id AS VARCHAR) AS id, description FROM reason_types WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19')
SELECT rt.description AS tipo_devolucion, count(*) AS casos,
       round(100.0 * count(*) / sum(count(*)) OVER (), 1) AS pct_casos, round(sum(inv.monto), 2) AS monto
FROM ic
JOIN inv ON inv.id = ic.id_invoice
JOIN rt ON rt.id = ic.id_reason_type
GROUP BY 1
ORDER BY 2 DESC;


-- Fila 24: Devoluciones por tipo de atención
-- Indicador 5: Devoluciones por tipo de atención
WITH ic AS (
  SELECT CAST(id AS VARCHAR) AS id_caso, CAST(id_invoice AS VARCHAR) AS id_invoice,
         CAST(id_return_letter AS VARCHAR) AS id_return_letter, CAST(id_reason_type AS VARCHAR) AS id_reason_type,
         CAST(current_state_id AS VARCHAR) AS current_state_id, CAST(observation AS VARCHAR) AS observation,
         CAST(is_out_of_date AS VARCHAR) = 'true' AS fuera_de_fecha,
         COALESCE(NULLIF(CAST(assigned_user_id AS VARCHAR), ''), '0') AS assigned_user_id,
         reason_text,
         TRY_CAST(CAST(created_at AS VARCHAR) AS TIMESTAMP) AS fecha_caso,
         CAST(TRY_CAST(CAST(invoice_reception_date AS VARCHAR) AS TIMESTAMP) AS DATE) AS fecha_recepcion_factura,
         CAST(TRY_CAST(CAST(iafas_letter_date AS VARCHAR) AS TIMESTAMP) AS DATE) AS fecha_carta
  FROM invoice_cases
  WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19' AND CAST(status AS VARCHAR) = 'true'), inv AS (
  SELECT CAST(id AS VARCHAR) AS id, invoice_number_normalized, omni_encounter,
         CAST(id_insurance_company AS VARCHAR) AS id_insurance_company, CAST(id_site AS VARCHAR) AS id_site,
         omni_attention_type, omni_last_invoice_status,
         TRY_CAST(CAST(omni_amount AS VARCHAR) AS DOUBLE) AS monto,
         CAST(TRY_CAST(CAST(omni_opening_encounter_date AS VARCHAR) AS TIMESTAMP) AS DATE) AS fecha_apertura,
         CAST(TRY_CAST(CAST(omni_closing_encounter_date AS VARCHAR) AS TIMESTAMP) AS DATE) AS fecha_cierre
  FROM invoices WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19')
SELECT COALESCE(inv.omni_attention_type, '(sin dato)') AS tipo_atencion, count(*) AS casos,
       round(100.0 * count(*) / sum(count(*)) OVER (), 1) AS pct_casos, round(sum(inv.monto), 2) AS monto
FROM ic
JOIN inv ON inv.id = ic.id_invoice
GROUP BY 1
ORDER BY 2 DESC;


-- Fila 25: Devoluciones por canal de origen
-- Indicador 6: Devoluciones por canal de origen
WITH ic AS (
  SELECT CAST(id AS VARCHAR) AS id_caso, CAST(id_invoice AS VARCHAR) AS id_invoice,
         CAST(id_return_letter AS VARCHAR) AS id_return_letter, CAST(id_reason_type AS VARCHAR) AS id_reason_type,
         CAST(current_state_id AS VARCHAR) AS current_state_id, CAST(observation AS VARCHAR) AS observation,
         CAST(is_out_of_date AS VARCHAR) = 'true' AS fuera_de_fecha,
         COALESCE(NULLIF(CAST(assigned_user_id AS VARCHAR), ''), '0') AS assigned_user_id,
         reason_text,
         TRY_CAST(CAST(created_at AS VARCHAR) AS TIMESTAMP) AS fecha_caso,
         CAST(TRY_CAST(CAST(invoice_reception_date AS VARCHAR) AS TIMESTAMP) AS DATE) AS fecha_recepcion_factura,
         CAST(TRY_CAST(CAST(iafas_letter_date AS VARCHAR) AS TIMESTAMP) AS DATE) AS fecha_carta
  FROM invoice_cases
  WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19' AND CAST(status AS VARCHAR) = 'true'), inv AS (
  SELECT CAST(id AS VARCHAR) AS id, invoice_number_normalized, omni_encounter,
         CAST(id_insurance_company AS VARCHAR) AS id_insurance_company, CAST(id_site AS VARCHAR) AS id_site,
         omni_attention_type, omni_last_invoice_status,
         TRY_CAST(CAST(omni_amount AS VARCHAR) AS DOUBLE) AS monto,
         CAST(TRY_CAST(CAST(omni_opening_encounter_date AS VARCHAR) AS TIMESTAMP) AS DATE) AS fecha_apertura,
         CAST(TRY_CAST(CAST(omni_closing_encounter_date AS VARCHAR) AS TIMESTAMP) AS DATE) AS fecha_cierre
  FROM invoices WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19'), rl AS (
  SELECT CAST(id AS VARCHAR) AS id, CAST(source AS VARCHAR) AS source,
         TRY_CAST(CAST(created_at AS VARCHAR) AS TIMESTAMP) AS fecha
  FROM return_letters WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19')
SELECT CASE rl.source WHEN 'MAIL' THEN 'Correo' WHEN 'DRIVE' THEN 'Carga manual' ELSE rl.source END AS canal_origen,
       count(*) AS casos, round(100.0 * count(*) / sum(count(*)) OVER (), 1) AS pct_casos, round(sum(inv.monto), 2) AS monto
FROM ic
JOIN inv ON inv.id = ic.id_invoice
JOIN rl ON rl.id = ic.id_return_letter
GROUP BY 1
ORDER BY 2 DESC;


-- Fila 26: Facturas devueltas por mes
-- Indicador 7: Facturas devueltas por mes (administrativo y médico)
WITH ic AS (
  SELECT CAST(id AS VARCHAR) AS id_caso, CAST(id_invoice AS VARCHAR) AS id_invoice,
         CAST(id_return_letter AS VARCHAR) AS id_return_letter, CAST(id_reason_type AS VARCHAR) AS id_reason_type,
         CAST(current_state_id AS VARCHAR) AS current_state_id, CAST(observation AS VARCHAR) AS observation,
         CAST(is_out_of_date AS VARCHAR) = 'true' AS fuera_de_fecha,
         COALESCE(NULLIF(CAST(assigned_user_id AS VARCHAR), ''), '0') AS assigned_user_id,
         reason_text,
         TRY_CAST(CAST(created_at AS VARCHAR) AS TIMESTAMP) AS fecha_caso,
         CAST(TRY_CAST(CAST(invoice_reception_date AS VARCHAR) AS TIMESTAMP) AS DATE) AS fecha_recepcion_factura,
         CAST(TRY_CAST(CAST(iafas_letter_date AS VARCHAR) AS TIMESTAMP) AS DATE) AS fecha_carta
  FROM invoice_cases
  WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19' AND CAST(status AS VARCHAR) = 'true'), rl AS (
  SELECT CAST(id AS VARCHAR) AS id, CAST(source AS VARCHAR) AS source,
         TRY_CAST(CAST(created_at AS VARCHAR) AS TIMESTAMP) AS fecha
  FROM return_letters WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19'), rt AS (SELECT CAST(id AS VARCHAR) AS id, description FROM reason_types WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19')
SELECT date_format(date_trunc('month', rl.fecha), '%Y-%m') AS mes, rt.description AS tipo_devolucion,
       count(*) AS casos, count(DISTINCT ic.id_invoice) AS facturas_distintas
FROM ic
JOIN rl ON rl.id = ic.id_return_letter
JOIN rt ON rt.id = ic.id_reason_type
GROUP BY 1, 2
ORDER BY 1, 2;


-- Fila 27: Monto devuelto por periodo
-- Indicador 8: Monto devuelto por periodo (mes, administrativo y médico)
WITH ic AS (
  SELECT CAST(id AS VARCHAR) AS id_caso, CAST(id_invoice AS VARCHAR) AS id_invoice,
         CAST(id_return_letter AS VARCHAR) AS id_return_letter, CAST(id_reason_type AS VARCHAR) AS id_reason_type,
         CAST(current_state_id AS VARCHAR) AS current_state_id, CAST(observation AS VARCHAR) AS observation,
         CAST(is_out_of_date AS VARCHAR) = 'true' AS fuera_de_fecha,
         COALESCE(NULLIF(CAST(assigned_user_id AS VARCHAR), ''), '0') AS assigned_user_id,
         reason_text,
         TRY_CAST(CAST(created_at AS VARCHAR) AS TIMESTAMP) AS fecha_caso,
         CAST(TRY_CAST(CAST(invoice_reception_date AS VARCHAR) AS TIMESTAMP) AS DATE) AS fecha_recepcion_factura,
         CAST(TRY_CAST(CAST(iafas_letter_date AS VARCHAR) AS TIMESTAMP) AS DATE) AS fecha_carta
  FROM invoice_cases
  WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19' AND CAST(status AS VARCHAR) = 'true'), inv AS (
  SELECT CAST(id AS VARCHAR) AS id, invoice_number_normalized, omni_encounter,
         CAST(id_insurance_company AS VARCHAR) AS id_insurance_company, CAST(id_site AS VARCHAR) AS id_site,
         omni_attention_type, omni_last_invoice_status,
         TRY_CAST(CAST(omni_amount AS VARCHAR) AS DOUBLE) AS monto,
         CAST(TRY_CAST(CAST(omni_opening_encounter_date AS VARCHAR) AS TIMESTAMP) AS DATE) AS fecha_apertura,
         CAST(TRY_CAST(CAST(omni_closing_encounter_date AS VARCHAR) AS TIMESTAMP) AS DATE) AS fecha_cierre
  FROM invoices WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19'), rl AS (
  SELECT CAST(id AS VARCHAR) AS id, CAST(source AS VARCHAR) AS source,
         TRY_CAST(CAST(created_at AS VARCHAR) AS TIMESTAMP) AS fecha
  FROM return_letters WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19'), rt AS (SELECT CAST(id AS VARCHAR) AS id, description FROM reason_types WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19')
SELECT date_format(date_trunc('month', rl.fecha), '%Y-%m') AS mes, rt.description AS tipo_devolucion,
       round(sum(inv.monto), 2) AS monto
FROM ic
JOIN inv ON inv.id = ic.id_invoice
JOIN rl ON rl.id = ic.id_return_letter
JOIN rt ON rt.id = ic.id_reason_type
GROUP BY 1, 2
ORDER BY 1, 2;


-- Fila 28: Monto devuelto por Sede
-- Indicador 9: Monto devuelto por sede (ranking)
WITH ic AS (
  SELECT CAST(id AS VARCHAR) AS id_caso, CAST(id_invoice AS VARCHAR) AS id_invoice,
         CAST(id_return_letter AS VARCHAR) AS id_return_letter, CAST(id_reason_type AS VARCHAR) AS id_reason_type,
         CAST(current_state_id AS VARCHAR) AS current_state_id, CAST(observation AS VARCHAR) AS observation,
         CAST(is_out_of_date AS VARCHAR) = 'true' AS fuera_de_fecha,
         COALESCE(NULLIF(CAST(assigned_user_id AS VARCHAR), ''), '0') AS assigned_user_id,
         reason_text,
         TRY_CAST(CAST(created_at AS VARCHAR) AS TIMESTAMP) AS fecha_caso,
         CAST(TRY_CAST(CAST(invoice_reception_date AS VARCHAR) AS TIMESTAMP) AS DATE) AS fecha_recepcion_factura,
         CAST(TRY_CAST(CAST(iafas_letter_date AS VARCHAR) AS TIMESTAMP) AS DATE) AS fecha_carta
  FROM invoice_cases
  WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19' AND CAST(status AS VARCHAR) = 'true'), inv AS (
  SELECT CAST(id AS VARCHAR) AS id, invoice_number_normalized, omni_encounter,
         CAST(id_insurance_company AS VARCHAR) AS id_insurance_company, CAST(id_site AS VARCHAR) AS id_site,
         omni_attention_type, omni_last_invoice_status,
         TRY_CAST(CAST(omni_amount AS VARCHAR) AS DOUBLE) AS monto,
         CAST(TRY_CAST(CAST(omni_opening_encounter_date AS VARCHAR) AS TIMESTAMP) AS DATE) AS fecha_apertura,
         CAST(TRY_CAST(CAST(omni_closing_encounter_date AS VARCHAR) AS TIMESTAMP) AS DATE) AS fecha_cierre
  FROM invoices WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19'), si AS (SELECT CAST(id AS VARCHAR) AS id, name FROM sites WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19')
SELECT rank() OVER (ORDER BY sum(inv.monto) DESC) AS ranking, si.name AS sede, count(*) AS casos,
       round(sum(inv.monto), 2) AS monto, round(100.0 * sum(inv.monto) / sum(sum(inv.monto)) OVER (), 1) AS pct_monto
FROM ic
JOIN inv ON inv.id = ic.id_invoice
JOIN si ON si.id = inv.id_site
GROUP BY si.name
ORDER BY 1;


-- Fila 29: Ranking de Aseguradoras por cantidad de devoluciones y monto devuelto
-- Indicador 10: Ranking de aseguradoras por cantidad de devoluciones y monto devuelto
WITH ic AS (
  SELECT CAST(id AS VARCHAR) AS id_caso, CAST(id_invoice AS VARCHAR) AS id_invoice,
         CAST(id_return_letter AS VARCHAR) AS id_return_letter, CAST(id_reason_type AS VARCHAR) AS id_reason_type,
         CAST(current_state_id AS VARCHAR) AS current_state_id, CAST(observation AS VARCHAR) AS observation,
         CAST(is_out_of_date AS VARCHAR) = 'true' AS fuera_de_fecha,
         COALESCE(NULLIF(CAST(assigned_user_id AS VARCHAR), ''), '0') AS assigned_user_id,
         reason_text,
         TRY_CAST(CAST(created_at AS VARCHAR) AS TIMESTAMP) AS fecha_caso,
         CAST(TRY_CAST(CAST(invoice_reception_date AS VARCHAR) AS TIMESTAMP) AS DATE) AS fecha_recepcion_factura,
         CAST(TRY_CAST(CAST(iafas_letter_date AS VARCHAR) AS TIMESTAMP) AS DATE) AS fecha_carta
  FROM invoice_cases
  WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19' AND CAST(status AS VARCHAR) = 'true'), inv AS (
  SELECT CAST(id AS VARCHAR) AS id, invoice_number_normalized, omni_encounter,
         CAST(id_insurance_company AS VARCHAR) AS id_insurance_company, CAST(id_site AS VARCHAR) AS id_site,
         omni_attention_type, omni_last_invoice_status,
         TRY_CAST(CAST(omni_amount AS VARCHAR) AS DOUBLE) AS monto,
         CAST(TRY_CAST(CAST(omni_opening_encounter_date AS VARCHAR) AS TIMESTAMP) AS DATE) AS fecha_apertura,
         CAST(TRY_CAST(CAST(omni_closing_encounter_date AS VARCHAR) AS TIMESTAMP) AS DATE) AS fecha_cierre
  FROM invoices WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19'), ins AS (
  SELECT CAST(id AS VARCHAR) AS id, name, TRY_CAST(CAST(reception_max_days AS VARCHAR) AS INTEGER) AS plazo
  FROM insurance_companies WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19')
SELECT rank() OVER (ORDER BY sum(inv.monto) DESC) AS ranking_monto, rank() OVER (ORDER BY count(*) DESC) AS ranking_casos,
       ins.name AS aseguradora, count(*) AS casos, round(sum(inv.monto), 2) AS monto
FROM ic
JOIN inv ON inv.id = ic.id_invoice
JOIN ins ON ins.id = inv.id_insurance_company
GROUP BY ins.name
ORDER BY 1;


-- Fila 30: Adherencia operativa
-- Indicador 11: Adherencia operativa (administrativos dentro de fecha, por mes)
WITH ic AS (
  SELECT CAST(id AS VARCHAR) AS id_caso, CAST(id_invoice AS VARCHAR) AS id_invoice,
         CAST(id_return_letter AS VARCHAR) AS id_return_letter, CAST(id_reason_type AS VARCHAR) AS id_reason_type,
         CAST(current_state_id AS VARCHAR) AS current_state_id, CAST(observation AS VARCHAR) AS observation,
         CAST(is_out_of_date AS VARCHAR) = 'true' AS fuera_de_fecha,
         COALESCE(NULLIF(CAST(assigned_user_id AS VARCHAR), ''), '0') AS assigned_user_id,
         reason_text,
         TRY_CAST(CAST(created_at AS VARCHAR) AS TIMESTAMP) AS fecha_caso,
         CAST(TRY_CAST(CAST(invoice_reception_date AS VARCHAR) AS TIMESTAMP) AS DATE) AS fecha_recepcion_factura,
         CAST(TRY_CAST(CAST(iafas_letter_date AS VARCHAR) AS TIMESTAMP) AS DATE) AS fecha_carta
  FROM invoice_cases
  WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19' AND CAST(status AS VARCHAR) = 'true'), rl AS (
  SELECT CAST(id AS VARCHAR) AS id, CAST(source AS VARCHAR) AS source,
         TRY_CAST(CAST(created_at AS VARCHAR) AS TIMESTAMP) AS fecha
  FROM return_letters WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19'), rt AS (SELECT CAST(id AS VARCHAR) AS id, description FROM reason_types WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19'), st AS (
  SELECT CAST(id AS VARCHAR) AS id, CAST(code AS VARCHAR) AS code, name,
         CAST(is_final_state AS VARCHAR) = 'true' AS es_final
  FROM workflow_states WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19'),
b AS (
  SELECT date_format(date_trunc('month', rl.fecha), '%Y-%m') AS mes, CASE WHEN st.code LIKE '%PENDING_ASSIGNMENT' THEN 'Sin asignar' WHEN st.code LIKE '%PENDING' THEN 'Pendiente' WHEN st.code LIKE '%IN_PROGRESS' THEN 'En curso' WHEN st.code LIKE '%COMPLETED' THEN 'Completada' ELSE 'Otro' END AS segmento
  FROM ic
  JOIN rl ON rl.id = ic.id_return_letter
  JOIN rt ON rt.id = ic.id_reason_type
  JOIN st ON st.id = ic.current_state_id
  WHERE rt.description = 'Administrativo' AND NOT ic.fuera_de_fecha)
SELECT CASE WHEN grouping(mes) = 1 THEN 'TOTAL' ELSE mes END AS periodo,
       count(*) AS total_dentro_de_fecha,
       count_if(segmento IN ('Completada', 'En curso')) AS gestionadas_en_portal,
       round(100.0 * count_if(segmento IN ('Completada', 'En curso')) / count(*), 1) AS adherencia_pct
FROM b
GROUP BY ROLLUP (mes)
ORDER BY 1;


-- Fila 31: Total de cartas
-- Indicador 12: Total de cartas
WITH rl AS (
  SELECT CAST(source AS VARCHAR) AS source, CAST(state AS VARCHAR) = 'true' AS activa
  FROM return_letters WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19')
SELECT CASE WHEN grouping(source) = 1 THEN 'TOTAL' ELSE source END AS canal, count(*) AS cartas, count_if(activa) AS cartas_activas
FROM rl
GROUP BY ROLLUP (source)
ORDER BY 2 DESC;


-- Fila 32: Cartas con error
-- Indicador 13: Cartas con error
WITH rl AS (
  SELECT CAST(process_status AS VARCHAR) AS estado, NULLIF(CAST(process_error AS VARCHAR), '') AS error
  FROM return_letters WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19')
SELECT COALESCE(error, '(sin tipo de error)') AS tipo_error, count(*) AS cartas
FROM rl
WHERE estado = 'ERROR'
GROUP BY 1
ORDER BY 2 DESC;


-- Fila 33: Facturas con errores
-- Indicador 14: Facturas con errores (hipótesis: drafts en ERROR sin factura en invoices)
WITH d AS (
  SELECT CAST(id_return_letter AS VARCHAR) AS id_carta, NULLIF(trim(CAST(invoice_number AS VARCHAR)), '') AS invoice_number,
         CAST(process_status AS VARCHAR) AS estado
  FROM invoice_drafts WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19'),
i AS (SELECT DISTINCT CAST(invoice_number AS VARCHAR) AS invoice_number FROM invoices WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19'),
k AS (
  SELECT d.id_carta, d.invoice_number, count_if(d.estado = 'ERROR') AS n_error, count_if(d.estado = 'SUCCESS') AS n_ok,
         max(i.invoice_number) IS NOT NULL AS existe_en_invoices
  FROM d LEFT JOIN i ON i.invoice_number = d.invoice_number
  GROUP BY 1, 2)
SELECT CASE WHEN n_error > 0 AND n_ok = 0 THEN 'SOLO_ERROR' WHEN n_ok > 0 AND n_error = 0 THEN 'SOLO_SUCCESS' ELSE 'AMBOS' END AS estado_draft,
       existe_en_invoices, invoice_number IS NULL AS sin_numero_de_factura,
       count(*) AS claves_carta_factura, count(DISTINCT invoice_number) AS numeros_distintos
FROM k
GROUP BY 1, 2, 3
ORDER BY 1, 2, 3;


-- Fila 34: Importe  (asociado a facturas con errores)
-- Indicador 15: Importe de facturas con errores (solo existe si la factura ya está en invoices)
WITH d AS (
  SELECT CAST(id_return_letter AS VARCHAR) AS id_carta, NULLIF(trim(CAST(invoice_number AS VARCHAR)), '') AS invoice_number,
         CAST(process_status AS VARCHAR) AS estado
  FROM invoice_drafts WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19'),
i AS (
  SELECT CAST(invoice_number AS VARCHAR) AS invoice_number, max(TRY_CAST(CAST(omni_amount AS VARCHAR) AS DOUBLE)) AS monto
  FROM invoices WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19' GROUP BY 1),
k AS (
  SELECT d.id_carta, d.invoice_number, count_if(d.estado = 'ERROR') AS n_error, count_if(d.estado = 'SUCCESS') AS n_ok,
         max(i.invoice_number) IS NOT NULL AS existe_en_invoices, max(i.monto) AS monto
  FROM d LEFT JOIN i ON i.invoice_number = d.invoice_number
  GROUP BY 1, 2)
SELECT existe_en_invoices, count(*) AS claves_solo_error, round(sum(monto), 2) AS importe_disponible
FROM k
WHERE n_error > 0 AND n_ok = 0
GROUP BY 1
ORDER BY 1;


-- Fila 35: Cartas procesadas
-- Indicador 16: Cartas procesadas
WITH rl AS (SELECT CAST(id AS VARCHAR) AS id, CAST(process_status AS VARCHAR) AS estado FROM return_letters WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19'),
cs AS (SELECT DISTINCT CAST(id_return_letter AS VARCHAR) AS id FROM invoice_cases WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19')
SELECT count_if(rl.estado = 'SUCCESS') AS cartas_success,
       count_if(rl.estado = 'SUCCESS' AND cs.id IS NOT NULL) AS cartas_success_con_casos
FROM rl
LEFT JOIN cs ON cs.id = rl.id;


-- Fila 36: Facturas procesadas
-- Indicadores 17 y 18: Facturas procesadas e importe (hipótesis: todas las filas de invoices)
WITH inv AS (
  SELECT CAST(omni_invoice_status AS VARCHAR) AS estado_cobranza, TRY_CAST(CAST(omni_amount AS VARCHAR) AS DOUBLE) AS monto
  FROM invoices WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19')
SELECT count(*) AS filas_invoices, count_if(estado_cobranza <> 'NO EXISTE') AS facturas_con_datos_omni,
       round(sum(CASE WHEN estado_cobranza <> 'NO EXISTE' THEN monto END), 2) AS importe
FROM inv;


-- Fila 40: % Cumplimiento
-- Proceso 2: % Cumplimiento (por tipo de devolución)
WITH ic AS (
  SELECT CAST(id AS VARCHAR) AS id_caso, CAST(id_invoice AS VARCHAR) AS id_invoice,
         CAST(id_return_letter AS VARCHAR) AS id_return_letter, CAST(id_reason_type AS VARCHAR) AS id_reason_type,
         CAST(current_state_id AS VARCHAR) AS current_state_id, CAST(observation AS VARCHAR) AS observation,
         CAST(is_out_of_date AS VARCHAR) = 'true' AS fuera_de_fecha,
         COALESCE(NULLIF(CAST(assigned_user_id AS VARCHAR), ''), '0') AS assigned_user_id,
         reason_text,
         TRY_CAST(CAST(created_at AS VARCHAR) AS TIMESTAMP) AS fecha_caso,
         CAST(TRY_CAST(CAST(invoice_reception_date AS VARCHAR) AS TIMESTAMP) AS DATE) AS fecha_recepcion_factura,
         CAST(TRY_CAST(CAST(iafas_letter_date AS VARCHAR) AS TIMESTAMP) AS DATE) AS fecha_carta
  FROM invoice_cases
  WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19' AND CAST(status AS VARCHAR) = 'true'), inv AS (
  SELECT CAST(id AS VARCHAR) AS id, invoice_number_normalized, omni_encounter,
         CAST(id_insurance_company AS VARCHAR) AS id_insurance_company, CAST(id_site AS VARCHAR) AS id_site,
         omni_attention_type, omni_last_invoice_status,
         TRY_CAST(CAST(omni_amount AS VARCHAR) AS DOUBLE) AS monto,
         CAST(TRY_CAST(CAST(omni_opening_encounter_date AS VARCHAR) AS TIMESTAMP) AS DATE) AS fecha_apertura,
         CAST(TRY_CAST(CAST(omni_closing_encounter_date AS VARCHAR) AS TIMESTAMP) AS DATE) AS fecha_cierre
  FROM invoices WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19'), st AS (
  SELECT CAST(id AS VARCHAR) AS id, CAST(code AS VARCHAR) AS code, name,
         CAST(is_final_state AS VARCHAR) = 'true' AS es_final
  FROM workflow_states WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19'), rt AS (SELECT CAST(id AS VARCHAR) AS id, description FROM reason_types WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19'),
b AS (
  SELECT rt.description AS tipo, CASE WHEN st.code LIKE '%PENDING_ASSIGNMENT' THEN 'Sin asignar' WHEN st.code LIKE '%PENDING' THEN 'Pendiente' WHEN st.code LIKE '%IN_PROGRESS' THEN 'En curso' WHEN st.code LIKE '%COMPLETED' THEN 'Completada' ELSE 'Otro' END AS segmento
  FROM ic
  JOIN st ON st.id = ic.current_state_id
  JOIN rt ON rt.id = ic.id_reason_type)
SELECT CASE WHEN grouping(tipo) = 1 THEN 'TOTAL' ELSE tipo END AS tipo,
       count(*) AS total_devoluciones, count_if(segmento = 'Completada') AS completadas,
       count_if(segmento IN ('Pendiente', 'En curso')) AS pendientes,
       round(100.0 * count_if(segmento = 'Completada') / count(*), 1) AS cumplimiento_pct
FROM b
GROUP BY ROLLUP (tipo)
ORDER BY 2 DESC;


-- Fila 41: Prom. Duración de devoluciones
-- Proceso 3: Promedio de duración de devoluciones completadas (días desde la llegada de la carta)
WITH ic AS (
  SELECT CAST(id AS VARCHAR) AS id_caso, CAST(id_invoice AS VARCHAR) AS id_invoice,
         CAST(id_return_letter AS VARCHAR) AS id_return_letter, CAST(id_reason_type AS VARCHAR) AS id_reason_type,
         CAST(current_state_id AS VARCHAR) AS current_state_id, CAST(observation AS VARCHAR) AS observation,
         CAST(is_out_of_date AS VARCHAR) = 'true' AS fuera_de_fecha,
         COALESCE(NULLIF(CAST(assigned_user_id AS VARCHAR), ''), '0') AS assigned_user_id,
         reason_text,
         TRY_CAST(CAST(created_at AS VARCHAR) AS TIMESTAMP) AS fecha_caso,
         CAST(TRY_CAST(CAST(invoice_reception_date AS VARCHAR) AS TIMESTAMP) AS DATE) AS fecha_recepcion_factura,
         CAST(TRY_CAST(CAST(iafas_letter_date AS VARCHAR) AS TIMESTAMP) AS DATE) AS fecha_carta
  FROM invoice_cases
  WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19' AND CAST(status AS VARCHAR) = 'true'), rl AS (
  SELECT CAST(id AS VARCHAR) AS id, CAST(source AS VARCHAR) AS source,
         TRY_CAST(CAST(created_at AS VARCHAR) AS TIMESTAMP) AS fecha
  FROM return_letters WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19'), st AS (
  SELECT CAST(id AS VARCHAR) AS id, CAST(code AS VARCHAR) AS code, name,
         CAST(is_final_state AS VARCHAR) = 'true' AS es_final
  FROM workflow_states WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19'), ch AS (
  SELECT CAST(id_invoice_case AS VARCHAR) AS id_caso, CAST(to_state_id AS VARCHAR) AS to_state_id,
         TRY_CAST(CAST("timestamp" AS VARCHAR) AS TIMESTAMP) AS ts
  FROM case_history WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19'),
done AS (
  SELECT ch.id_caso, max(ch.ts) AS ts_completado
  FROM ch JOIN st ON st.id = ch.to_state_id
  WHERE st.es_final
  GROUP BY 1)
SELECT count(*) AS casos_completados,
       round(avg(date_diff('second', rl.fecha, done.ts_completado) / 86400.0), 1) AS dias_promedio,
       round(approx_percentile(date_diff('second', rl.fecha, done.ts_completado) / 86400.0, 0.5), 1) AS dias_mediana
FROM done
JOIN ic ON ic.id_caso = done.id_caso
JOIN rl ON rl.id = ic.id_return_letter;


-- Fila 43: Devoluciones en Armador
-- Proceso 4, 5 y 6: Devoluciones por rol (Armador, Auditor médico, Ejecutivo) con montos
WITH ic AS (
  SELECT CAST(id AS VARCHAR) AS id_caso, CAST(id_invoice AS VARCHAR) AS id_invoice,
         CAST(id_return_letter AS VARCHAR) AS id_return_letter, CAST(id_reason_type AS VARCHAR) AS id_reason_type,
         CAST(current_state_id AS VARCHAR) AS current_state_id, CAST(observation AS VARCHAR) AS observation,
         CAST(is_out_of_date AS VARCHAR) = 'true' AS fuera_de_fecha,
         COALESCE(NULLIF(CAST(assigned_user_id AS VARCHAR), ''), '0') AS assigned_user_id,
         reason_text,
         TRY_CAST(CAST(created_at AS VARCHAR) AS TIMESTAMP) AS fecha_caso,
         CAST(TRY_CAST(CAST(invoice_reception_date AS VARCHAR) AS TIMESTAMP) AS DATE) AS fecha_recepcion_factura,
         CAST(TRY_CAST(CAST(iafas_letter_date AS VARCHAR) AS TIMESTAMP) AS DATE) AS fecha_carta
  FROM invoice_cases
  WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19' AND CAST(status AS VARCHAR) = 'true'), inv AS (
  SELECT CAST(id AS VARCHAR) AS id, invoice_number_normalized, omni_encounter,
         CAST(id_insurance_company AS VARCHAR) AS id_insurance_company, CAST(id_site AS VARCHAR) AS id_site,
         omni_attention_type, omni_last_invoice_status,
         TRY_CAST(CAST(omni_amount AS VARCHAR) AS DOUBLE) AS monto,
         CAST(TRY_CAST(CAST(omni_opening_encounter_date AS VARCHAR) AS TIMESTAMP) AS DATE) AS fecha_apertura,
         CAST(TRY_CAST(CAST(omni_closing_encounter_date AS VARCHAR) AS TIMESTAMP) AS DATE) AS fecha_cierre
  FROM invoices WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19'), st AS (
  SELECT CAST(id AS VARCHAR) AS id, CAST(code AS VARCHAR) AS code, name,
         CAST(is_final_state AS VARCHAR) = 'true' AS es_final
  FROM workflow_states WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19'),
b AS (
  SELECT CASE WHEN st.code LIKE 'ADMIN%' THEN 'Ejecutivo' WHEN st.code LIKE 'BUILDER%' THEN 'Armador'
              WHEN st.code LIKE 'AUDITOR%' THEN 'Auditor médico' ELSE 'Otro' END AS rol,
         CASE WHEN st.code LIKE '%PENDING_ASSIGNMENT' THEN 'Sin asignar' WHEN st.code LIKE '%PENDING' THEN 'Pendiente' WHEN st.code LIKE '%IN_PROGRESS' THEN 'En curso' WHEN st.code LIKE '%COMPLETED' THEN 'Completada' ELSE 'Otro' END AS segmento, inv.monto
  FROM ic
  JOIN st ON st.id = ic.current_state_id
  LEFT JOIN inv ON inv.id = ic.id_invoice)
SELECT rol, count(*) AS total, count_if(segmento = 'Sin asignar') AS sin_asignar, count_if(segmento = 'Pendiente') AS pendientes,
       count_if(segmento = 'En curso') AS en_curso, count_if(segmento = 'Completada') AS completadas, round(sum(monto), 2) AS monto_total
FROM b
GROUP BY 1
ORDER BY 2 DESC;


-- Fila 46: Prom. Duración de Devoluciones (últimos 6 meses)
-- Proceso 7: Promedio de duración por mes de cierre (últimos 6 meses)
WITH ic AS (
  SELECT CAST(id AS VARCHAR) AS id_caso, CAST(id_invoice AS VARCHAR) AS id_invoice,
         CAST(id_return_letter AS VARCHAR) AS id_return_letter, CAST(id_reason_type AS VARCHAR) AS id_reason_type,
         CAST(current_state_id AS VARCHAR) AS current_state_id, CAST(observation AS VARCHAR) AS observation,
         CAST(is_out_of_date AS VARCHAR) = 'true' AS fuera_de_fecha,
         COALESCE(NULLIF(CAST(assigned_user_id AS VARCHAR), ''), '0') AS assigned_user_id,
         reason_text,
         TRY_CAST(CAST(created_at AS VARCHAR) AS TIMESTAMP) AS fecha_caso,
         CAST(TRY_CAST(CAST(invoice_reception_date AS VARCHAR) AS TIMESTAMP) AS DATE) AS fecha_recepcion_factura,
         CAST(TRY_CAST(CAST(iafas_letter_date AS VARCHAR) AS TIMESTAMP) AS DATE) AS fecha_carta
  FROM invoice_cases
  WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19' AND CAST(status AS VARCHAR) = 'true'), rl AS (
  SELECT CAST(id AS VARCHAR) AS id, CAST(source AS VARCHAR) AS source,
         TRY_CAST(CAST(created_at AS VARCHAR) AS TIMESTAMP) AS fecha
  FROM return_letters WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19'), st AS (
  SELECT CAST(id AS VARCHAR) AS id, CAST(code AS VARCHAR) AS code, name,
         CAST(is_final_state AS VARCHAR) = 'true' AS es_final
  FROM workflow_states WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19'), ch AS (
  SELECT CAST(id_invoice_case AS VARCHAR) AS id_caso, CAST(to_state_id AS VARCHAR) AS to_state_id,
         TRY_CAST(CAST("timestamp" AS VARCHAR) AS TIMESTAMP) AS ts
  FROM case_history WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19'),
done AS (
  SELECT ch.id_caso, max(ch.ts) AS ts_completado
  FROM ch JOIN st ON st.id = ch.to_state_id
  WHERE st.es_final
  GROUP BY 1)
SELECT date_format(date_trunc('month', done.ts_completado), '%Y-%m') AS mes_cierre, count(*) AS casos_completados,
       round(avg(date_diff('second', rl.fecha, done.ts_completado) / 86400.0), 1) AS dias_promedio
FROM done
JOIN ic ON ic.id_caso = done.id_caso
JOIN rl ON rl.id = ic.id_return_letter
WHERE done.ts_completado >= date_add('month', -6, CAST(date_trunc('month', current_date) AS TIMESTAMP))
GROUP BY 1
ORDER BY 1;


-- Fila 47: Evolución de casos abiertos (últimos 6 meses)
-- Proceso 8: Evolución de casos abiertos (últimos 6 meses, reconstruida con case_history)
WITH ic AS (
  SELECT CAST(id AS VARCHAR) AS id_caso, CAST(id_invoice AS VARCHAR) AS id_invoice,
         CAST(id_return_letter AS VARCHAR) AS id_return_letter, CAST(id_reason_type AS VARCHAR) AS id_reason_type,
         CAST(current_state_id AS VARCHAR) AS current_state_id, CAST(observation AS VARCHAR) AS observation,
         CAST(is_out_of_date AS VARCHAR) = 'true' AS fuera_de_fecha,
         COALESCE(NULLIF(CAST(assigned_user_id AS VARCHAR), ''), '0') AS assigned_user_id,
         reason_text,
         TRY_CAST(CAST(created_at AS VARCHAR) AS TIMESTAMP) AS fecha_caso,
         CAST(TRY_CAST(CAST(invoice_reception_date AS VARCHAR) AS TIMESTAMP) AS DATE) AS fecha_recepcion_factura,
         CAST(TRY_CAST(CAST(iafas_letter_date AS VARCHAR) AS TIMESTAMP) AS DATE) AS fecha_carta
  FROM invoice_cases
  WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19' AND CAST(status AS VARCHAR) = 'true'), st AS (
  SELECT CAST(id AS VARCHAR) AS id, CAST(code AS VARCHAR) AS code, name,
         CAST(is_final_state AS VARCHAR) = 'true' AS es_final
  FROM workflow_states WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19'), ch AS (
  SELECT CAST(id_invoice_case AS VARCHAR) AS id_caso, CAST(to_state_id AS VARCHAR) AS to_state_id,
         TRY_CAST(CAST("timestamp" AS VARCHAR) AS TIMESTAMP) AS ts
  FROM case_history WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19'),
ev AS (
  SELECT ch.id_caso,
         min(CASE WHEN st.code LIKE '%PENDING' AND st.code NOT LIKE '%PENDING_ASSIGNMENT' THEN ch.ts END) AS ts_asignado,
         min(CASE WHEN st.code LIKE '%IN_PROGRESS' THEN ch.ts END) AS ts_inicio,
         max(CASE WHEN st.es_final THEN ch.ts END) AS ts_completado
  FROM ch JOIN st ON st.id = ch.to_state_id
  GROUP BY 1),
meses AS (
  SELECT CAST(date_add('month', -n, date_trunc('month', current_date)) AS TIMESTAMP) AS mes_inicio,
         CAST(date_add('month', 1 - n, date_trunc('month', current_date)) AS TIMESTAMP) AS corte
  FROM UNNEST(sequence(0, 5)) AS t(n))
SELECT date_format(m.mes_inicio, '%Y-%m') AS mes, count(*) AS casos_abiertos,
       count_if(COALESCE(e.ts_inicio < m.corte, false)) AS en_curso,
       count_if(NOT COALESCE(e.ts_inicio < m.corte, false) AND COALESCE(e.ts_asignado < m.corte, false)) AS pendientes,
       count_if(NOT COALESCE(e.ts_inicio < m.corte, false) AND NOT COALESCE(e.ts_asignado < m.corte, false)) AS sin_asignar
FROM meses m
CROSS JOIN ic
LEFT JOIN ev e ON e.id_caso = ic.id_caso
WHERE ic.fecha_caso < m.corte AND (e.ts_completado IS NULL OR e.ts_completado >= m.corte)
GROUP BY m.mes_inicio
ORDER BY m.mes_inicio;


-- Fila 49: Devoluciones por Ejecutivo (con opción de filtro)
-- Detalle: Devoluciones por ejecutivo (asignadas, pendientes, en curso, completadas, montos, productividad y avance)
WITH ic AS (
  SELECT CAST(id AS VARCHAR) AS id_caso, CAST(id_invoice AS VARCHAR) AS id_invoice,
         CAST(id_return_letter AS VARCHAR) AS id_return_letter, CAST(id_reason_type AS VARCHAR) AS id_reason_type,
         CAST(current_state_id AS VARCHAR) AS current_state_id, CAST(observation AS VARCHAR) AS observation,
         CAST(is_out_of_date AS VARCHAR) = 'true' AS fuera_de_fecha,
         COALESCE(NULLIF(CAST(assigned_user_id AS VARCHAR), ''), '0') AS assigned_user_id,
         reason_text,
         TRY_CAST(CAST(created_at AS VARCHAR) AS TIMESTAMP) AS fecha_caso,
         CAST(TRY_CAST(CAST(invoice_reception_date AS VARCHAR) AS TIMESTAMP) AS DATE) AS fecha_recepcion_factura,
         CAST(TRY_CAST(CAST(iafas_letter_date AS VARCHAR) AS TIMESTAMP) AS DATE) AS fecha_carta
  FROM invoice_cases
  WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19' AND CAST(status AS VARCHAR) = 'true'), inv AS (
  SELECT CAST(id AS VARCHAR) AS id, invoice_number_normalized, omni_encounter,
         CAST(id_insurance_company AS VARCHAR) AS id_insurance_company, CAST(id_site AS VARCHAR) AS id_site,
         omni_attention_type, omni_last_invoice_status,
         TRY_CAST(CAST(omni_amount AS VARCHAR) AS DOUBLE) AS monto,
         CAST(TRY_CAST(CAST(omni_opening_encounter_date AS VARCHAR) AS TIMESTAMP) AS DATE) AS fecha_apertura,
         CAST(TRY_CAST(CAST(omni_closing_encounter_date AS VARCHAR) AS TIMESTAMP) AS DATE) AS fecha_cierre
  FROM invoices WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19'), st AS (
  SELECT CAST(id AS VARCHAR) AS id, CAST(code AS VARCHAR) AS code, name,
         CAST(is_final_state AS VARCHAR) = 'true' AS es_final
  FROM workflow_states WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19'), tu AS (SELECT CAST(id AS VARCHAR) AS id, user_name, profiles FROM temp_users WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19'),
b AS (
  SELECT tu.user_name AS usuario, CASE WHEN st.code LIKE '%PENDING_ASSIGNMENT' THEN 'Sin asignar' WHEN st.code LIKE '%PENDING' THEN 'Pendiente' WHEN st.code LIKE '%IN_PROGRESS' THEN 'En curso' WHEN st.code LIKE '%COMPLETED' THEN 'Completada' ELSE 'Otro' END AS segmento, inv.monto
  FROM ic
  JOIN tu ON tu.id = ic.assigned_user_id
  JOIN st ON st.id = ic.current_state_id
  LEFT JOIN inv ON inv.id = ic.id_invoice
  WHERE ic.assigned_user_id <> '0')
SELECT usuario, count(*) AS asignadas, round(sum(monto), 2) AS monto_asignadas,
       count_if(segmento = 'Pendiente') AS pendientes, round(sum(CASE WHEN segmento = 'Pendiente' THEN monto END), 2) AS monto_pendientes,
       count_if(segmento = 'En curso') AS en_curso, round(sum(CASE WHEN segmento = 'En curso' THEN monto END), 2) AS monto_en_curso,
       count_if(segmento = 'Completada') AS completadas, round(sum(CASE WHEN segmento = 'Completada' THEN monto END), 2) AS monto_completadas,
       round(100.0 * count_if(segmento = 'Completada') / count(*), 1) AS productividad_pct,
       round(100.0 * count_if(segmento IN ('En curso', 'Completada')) / count(*), 1) AS avance_pct
FROM b
GROUP BY 1
ORDER BY 2 DESC;


-- Fila 50: Devoluciones por Rol (con opción de filtro)
-- Detalle: Devoluciones por rol (perfil del usuario asignado)
WITH ic AS (
  SELECT CAST(id AS VARCHAR) AS id_caso, CAST(id_invoice AS VARCHAR) AS id_invoice,
         CAST(id_return_letter AS VARCHAR) AS id_return_letter, CAST(id_reason_type AS VARCHAR) AS id_reason_type,
         CAST(current_state_id AS VARCHAR) AS current_state_id, CAST(observation AS VARCHAR) AS observation,
         CAST(is_out_of_date AS VARCHAR) = 'true' AS fuera_de_fecha,
         COALESCE(NULLIF(CAST(assigned_user_id AS VARCHAR), ''), '0') AS assigned_user_id,
         reason_text,
         TRY_CAST(CAST(created_at AS VARCHAR) AS TIMESTAMP) AS fecha_caso,
         CAST(TRY_CAST(CAST(invoice_reception_date AS VARCHAR) AS TIMESTAMP) AS DATE) AS fecha_recepcion_factura,
         CAST(TRY_CAST(CAST(iafas_letter_date AS VARCHAR) AS TIMESTAMP) AS DATE) AS fecha_carta
  FROM invoice_cases
  WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19' AND CAST(status AS VARCHAR) = 'true'), st AS (
  SELECT CAST(id AS VARCHAR) AS id, CAST(code AS VARCHAR) AS code, name,
         CAST(is_final_state AS VARCHAR) = 'true' AS es_final
  FROM workflow_states WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19'), tu AS (SELECT CAST(id AS VARCHAR) AS id, user_name, profiles FROM temp_users WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19')
SELECT COALESCE(tu.profiles, '(sin perfil)') AS perfil_usuario, count(DISTINCT tu.user_name) AS usuarios,
       count(*) AS asignadas, count_if(st.code LIKE '%COMPLETED') AS completadas
FROM ic
JOIN tu ON tu.id = ic.assigned_user_id
JOIN st ON st.id = ic.current_state_id
WHERE ic.assigned_user_id <> '0'
GROUP BY 1
ORDER BY 3 DESC;
