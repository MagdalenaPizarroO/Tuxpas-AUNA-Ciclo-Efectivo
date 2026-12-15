-- =====================================================================================
-- Portal de devoluciones: consultas para Athena (motor v3 / Trino)
-- Base de datos: auna-dl-prd-devoluciones-raw-db (se asume como base activa; las tablas
-- van sin prefijo de base de datos).
--
-- COMO USAR
--   * Cada consulta es independiente: copia UNA completa (desde su linea "-- CONSULTA nn"
--     hasta el punto y coma) y ejecutala. No se crea ningun objeto en Athena: todo son CTE.
--   * Todas parten de un primer CTE por tabla (t_<tabla>) con el filtro de la extraccion:
--       partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19'
--     Para otra extraccion, cambia esos valores (busca y reemplaza en todo el archivo).
--   * Los CTE base se repiten en cada consulta, por eso el archivo es largo. El cuerpo
--     propio de cada indicador esta al final de cada consulta, a partir del comentario
--     "-- >>> INDICADOR".
--
-- VALIDACION: no pude ejecutar estas consultas en Athena. Se revisaron localmente: la sintaxis se
-- verifico con el parser de Trino de sqlglot y la logica se ejecuto (traducida a DuckDB) sobre los
-- CSV de "tablas devoluciones". Las 15 consultas corren y reproducen los valores esperados que se
-- indican en cada una. Pueden quedar diferencias de tipos o funciones propias de Athena: si una falla,
-- pasame el mensaje de error.
--
-- SUPUESTOS (ver modelo_datos_devoluciones.md)
--   * No conozco los tipos de columna de Glue. Por eso se castea todo a VARCHAR antes de
--     convertir (TRY_CAST) y las llaves se comparan como VARCHAR.
--   * Caso activo = invoice_cases.status = true (se excluyen los 411 desactivados).
--   * Tipo de devolucion: reason_types 1 = Medico, 2 = Administrativo.
--   * Segmentos de estado (derivados del codigo de workflow_states):
--       Sin asignar = *_PENDING_ASSIGNMENT | Pendiente = *_PENDING | En curso = *_IN_PROGRESS
--       Completada  = *_COMPLETED (unico estado final hoy: ADMIN_COMPLETED)
--   * Fecha de recepcion de la devolucion = return_letters.created_at (llega ~5 minutos
--     despues de gmail_emails.date_received). Pendiente de confirmar con negocio.
--   * Monto = invoices.omni_amount de la factura del caso. Si una factura tiene varios
--     casos, el monto se repite en cada caso.
--
-- FILTROS OPCIONALES: en las consultas basadas en casos, el CTE "f" (o el WHERE 1 = 1 del
-- cuerpo) esta marcado con "-- + filtros opcionales". Pega ahi lineas como:
--   AND aseguradora IN ('Pacífico EPS', 'Rimac EPS')
--   AND sede IN ('Delgado')
--   AND tipo_devolucion IN ('Administrativo')
--   AND tipo_atencion IN ('URG')
--   AND canal_origen IN ('Correo')                       -- Correo | Carga manual
--   AND estado_portal IN ('Administrativo pendiente de asignar')
--   AND fecha_recepcion_devolucion >= TIMESTAMP '2026-07-02 00:00:00'
--   AND fecha_recepcion_devolucion <  TIMESTAMP '2026-09-03 00:00:00'
--   AND estado_sap IN ('DEVUELTO')                       -- RECIBIDO | DEVUELTO | ENVIADO | EMITIDO
--   AND observacion IN ('Sin observación')               -- Sin observación | Reingreso | Duplicado
--   AND control_fecha = 'Dentro de fecha'
--   AND (invoice_number_normalized = '01-0F774-0332041' OR omni_encounter = '27931597')
--   AND rango_recepcion_devolucion = '<= 30 días'        -- <= 30 días | > 30 días
--   AND rango_antiguedad_atencion  = '<= 180 días'       -- <= 180 días | > 180 días
--   AND monto BETWEEN 0 AND 500                          -- rangos de importe: por definir
-- No existe en las tablas: Mecanismo de contratacion, bandera Mixto.
--
-- VALORES ESPERADOS (extraccion 2026/11/19): casos activos 19,819 | facturas distintas
-- 18,556 | monto S/ 42,644,407.27. Cada consulta indica los suyos.
--
-- INDICE
--   01 Controles de integridad
--   02 Valores disponibles para los filtros
--   03 Resumen por dimension: Ind. 1, 2, 4, 5, 6, 9 y 10 (total, estado, aseguradora, tipo, atencion, canal, sede)
--   04 Ind. 3  Ranking de causales (aproximacion)
--   05 Ind. 7 y 8  Devoluciones y monto por mes
--   06 Ind. 11 Adherencia operativa
--   07 Ind. 12, 13 y 16  Cartas: total, con error, procesadas
--   08 Ind. 14 y 15  Facturas con errores e importe (parcial)
--   09 Ind. 17 y 18  Facturas procesadas e importe (hipotesis)
--   10 Proceso 2  % Cumplimiento
--   11 Proceso 4, 5 y 6  Devoluciones por rol
--   12 Proceso 3 y 7  Duracion promedio
--   13 Proceso 8  Evolucion de casos abiertos (6 meses)
--   14 Detalle por ejecutivo
--   15 Detalle por rol (perfil)
--   Eficiencia del proceso: no se puede calcular (no existe bloqueo).
-- =====================================================================================

-- =====================================================================================
-- CONSULTA 01. Controles de integridad (compara con los valores esperados)
-- Esperado: casos_activos 19,819 | facturas_distintas 18,556 | casos sin factura / carta / estado / tipo / aseguradora / sede = 0
--           casos_sin_monto 37 | cartas_total 9,228 | drafts_total 14,547
-- =====================================================================================
WITH
t_invoice_cases AS (SELECT * FROM invoice_cases WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19'),
t_invoices AS (SELECT * FROM invoices WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19'),
t_return_letters AS (SELECT * FROM return_letters WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19'),
t_gmail_emails AS (SELECT * FROM gmail_emails WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19'),
t_workflow_states AS (SELECT * FROM workflow_states WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19'),
t_reason_types AS (SELECT * FROM reason_types WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19'),
t_insurance_companies AS (SELECT * FROM insurance_companies WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19'),
t_sites AS (SELECT * FROM sites WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19'),
t_temp_users AS (SELECT * FROM temp_users WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19'),
ic AS (
  SELECT
    CAST(id AS VARCHAR)                                  AS id_caso,
    CAST(id_invoice AS VARCHAR)                          AS id_invoice,
    CAST(id_return_letter AS VARCHAR)                    AS id_return_letter,
    CAST(id_reason_type AS VARCHAR)                      AS id_reason_type,
    CAST(current_state_id AS VARCHAR)                    AS current_state_id,
    reason_text,
    CAST(observation AS VARCHAR)                         AS observation,
    COALESCE(NULLIF(CAST(assigned_user_id AS VARCHAR), ''), '0') AS assigned_user_id,
    TRY_CAST(CAST(created_at AS VARCHAR) AS TIMESTAMP)       AS fecha_caso,
    TRY_CAST(CAST(assignment_date AS VARCHAR) AS TIMESTAMP)  AS fecha_asignacion,
    CAST(TRY_CAST(CAST(invoice_reception_date AS VARCHAR) AS TIMESTAMP) AS DATE) AS fecha_recepcion_factura,
    NULLIF(CAST(reception_date_source AS VARCHAR), '')       AS origen_fecha_recepcion,
    CAST(TRY_CAST(CAST(iafas_letter_date AS VARCHAR) AS TIMESTAMP) AS DATE)      AS fecha_carta,
    CAST(is_out_of_date AS VARCHAR) = 'true'                 AS fuera_de_fecha
  FROM t_invoice_cases
  WHERE CAST(status AS VARCHAR) = 'true'
),
inv AS (
  SELECT
    CAST(id AS VARCHAR)                                  AS id,
    invoice_number,
    invoice_number_normalized,
    CAST(id_site AS VARCHAR)                             AS id_site,
    CAST(id_insurance_company AS VARCHAR)                AS id_insurance_company,
    TRY_CAST(CAST(omni_amount AS VARCHAR) AS DOUBLE)     AS monto,
    TRY_CAST(CAST(omni_cn_amount AS VARCHAR) AS DOUBLE)  AS monto_nc,
    NULLIF(CAST(omni_attention_type AS VARCHAR), '')     AS omni_attention_type,
    NULLIF(CAST(omni_head_quarter AS VARCHAR), '')       AS omni_head_quarter,
    omni_encounter,
    NULLIF(CAST(omni_last_invoice_status AS VARCHAR), '') AS omni_last_invoice_status,
    NULLIF(CAST(omni_invoice_status AS VARCHAR), '')     AS omni_invoice_status,
    CAST(TRY_CAST(CAST(omni_opening_encounter_date AS VARCHAR) AS TIMESTAMP) AS DATE) AS fecha_apertura_atencion,
    CAST(TRY_CAST(CAST(omni_closing_encounter_date AS VARCHAR) AS TIMESTAMP) AS DATE) AS fecha_cierre_atencion
  FROM t_invoices
),
rl AS (
  SELECT
    CAST(id AS VARCHAR)                                  AS id,
    CAST(source AS VARCHAR)                              AS source,
    letter_number,
    NULLIF(CAST(id_gmail_email AS VARCHAR), '')          AS id_gmail_email,
    TRY_CAST(CAST(created_at AS VARCHAR) AS TIMESTAMP)   AS created_at
  FROM t_return_letters
),
ge AS (
  SELECT CAST(id AS VARCHAR) AS id,
         TRY_CAST(CAST(date_received AS VARCHAR) AS TIMESTAMP) AS date_received
  FROM t_gmail_emails
),
st AS (
  SELECT CAST(id AS VARCHAR) AS id, CAST(code AS VARCHAR) AS code, name,
         CAST(is_final_state AS VARCHAR) = 'true' AS es_final
  FROM t_workflow_states
),
rt AS (SELECT CAST(id AS VARCHAR) AS id, description FROM t_reason_types),
ins AS (
  SELECT CAST(id AS VARCHAR) AS id, name,
         TRY_CAST(CAST(reception_max_days AS VARCHAR) AS INTEGER) AS plazo
  FROM t_insurance_companies
),
si AS (SELECT CAST(id AS VARCHAR) AS id, name FROM t_sites),
tu AS (SELECT CAST(id AS VARCHAR) AS id, user_name, profiles FROM t_temp_users),
casos AS (
  SELECT
    ic.id_caso,
    ic.id_invoice,
    inv.invoice_number,
    inv.invoice_number_normalized,
    inv.omni_encounter,
    ic.id_return_letter,
    rl.letter_number,
    CASE rl.source WHEN 'MAIL' THEN 'Correo' WHEN 'DRIVE' THEN 'Carga manual' ELSE rl.source END AS canal_origen,
    ic.id_reason_type,
    rt.description                                         AS tipo_devolucion,
    ic.current_state_id,
    st.code                                                AS estado_codigo,
    st.name                                                AS estado_portal,
    CASE WHEN st.code LIKE '%PENDING_ASSIGNMENT' THEN 'Sin asignar'
         WHEN st.code LIKE '%PENDING'            THEN 'Pendiente'
         WHEN st.code LIKE '%IN_PROGRESS'        THEN 'En curso'
         WHEN st.code LIKE '%COMPLETED'          THEN 'Completada'
         ELSE 'Otro' END                                   AS segmento_estado,
    CASE WHEN st.code LIKE 'ADMIN%'   THEN 'Ejecutivo'
         WHEN st.code LIKE 'BUILDER%' THEN 'Armador'
         WHEN st.code LIKE 'AUDITOR%' THEN 'Auditor médico'
         ELSE 'Otro' END                                   AS rol_estado,
    ic.observation,
    CASE ic.observation WHEN 'NO_OBS' THEN 'Sin observación' WHEN 'REENTRY' THEN 'Reingreso'
                        WHEN 'DUPLICATED' THEN 'Duplicado' ELSE ic.observation END AS observacion,
    CASE WHEN ic.fuera_de_fecha THEN 'Fuera de fecha' ELSE 'Dentro de fecha' END    AS control_fecha,
    ic.reason_text,
    ic.assigned_user_id,
    tu.user_name                                           AS usuario,
    tu.profiles                                            AS perfiles_usuario,
    ic.fecha_caso,
    ic.fecha_asignacion,
    rl.created_at                                          AS fecha_recepcion_devolucion,
    ge.date_received                                       AS fecha_correo,
    ic.fecha_carta,
    ic.fecha_recepcion_factura,
    ic.origen_fecha_recepcion,
    inv.id_site,
    si.name                                                AS sede,
    inv.omni_head_quarter                                  AS sede_omni,
    inv.id_insurance_company,
    ins.name                                               AS aseguradora,
    ins.plazo                                              AS plazo_recepcion_dias,
    inv.omni_attention_type                                AS tipo_atencion,
    inv.omni_last_invoice_status                           AS estado_sap,
    inv.omni_invoice_status                                AS estado_cobranza,
    inv.monto,
    inv.monto_nc,
    CASE WHEN inv.omni_attention_type = 'HOSP'
         THEN COALESCE(inv.fecha_cierre_atencion, inv.fecha_apertura_atencion)
         ELSE inv.fecha_apertura_atencion END              AS fecha_atencion_ref,
    date_diff('day', CAST(rl.created_at AS DATE), current_date)                    AS dias_desde_recepcion_devolucion,
    CASE WHEN date_diff('day', CAST(rl.created_at AS DATE), current_date) <= 30
         THEN '<= 30 días' ELSE '> 30 días' END            AS rango_recepcion_devolucion,
    date_diff('day',
              CASE WHEN inv.omni_attention_type = 'HOSP'
                   THEN COALESCE(inv.fecha_cierre_atencion, inv.fecha_apertura_atencion)
                   ELSE inv.fecha_apertura_atencion END,
              current_date)                                AS dias_desde_atencion,
    CASE WHEN date_diff('day',
                        CASE WHEN inv.omni_attention_type = 'HOSP'
                             THEN COALESCE(inv.fecha_cierre_atencion, inv.fecha_apertura_atencion)
                             ELSE inv.fecha_apertura_atencion END,
                        current_date) <= 180
         THEN '<= 180 días' ELSE '> 180 días' END          AS rango_antiguedad_atencion
  FROM ic
  LEFT JOIN inv ON inv.id = ic.id_invoice
  LEFT JOIN rl  ON rl.id  = ic.id_return_letter
  LEFT JOIN ge  ON ge.id  = rl.id_gmail_email
  LEFT JOIN st  ON st.id  = ic.current_state_id
  LEFT JOIN rt  ON rt.id  = ic.id_reason_type
  LEFT JOIN ins ON ins.id = inv.id_insurance_company
  LEFT JOIN si  ON si.id  = inv.id_site
  LEFT JOIN tu  ON tu.id  = ic.assigned_user_id AND ic.assigned_user_id <> '0'
),
-- eventos: fechas clave por caso a partir de case_history
--   ts_asignado   = primera vez que el caso pasa a *_PENDING (asignacion)
--   ts_inicio     = primera vez que pasa a *_IN_PROGRESS
--   ts_completado = ultima vez que llega a un estado final
t_case_history AS (SELECT * FROM case_history WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19'),
ch AS (
  SELECT
    CAST(id_invoice_case AS VARCHAR)                       AS id_caso,
    CAST(to_state_id AS VARCHAR)                           AS to_state_id,
    lower(CAST(performed_by_user AS VARCHAR))              AS usuario,
    TRY_CAST(CAST("timestamp" AS VARCHAR) AS TIMESTAMP)    AS ts
  FROM t_case_history
),
eventos AS (
  SELECT
    ch.id_caso,
    min(CASE WHEN st.code LIKE '%PENDING' AND st.code NOT LIKE '%PENDING_ASSIGNMENT' THEN ch.ts END) AS ts_asignado,
    min(CASE WHEN st.code LIKE '%IN_PROGRESS' THEN ch.ts END)                                          AS ts_inicio,
    max(CASE WHEN st.es_final THEN ch.ts END)                                                          AS ts_completado,
    max_by(ch.usuario, ch.ts) FILTER (WHERE st.es_final)                                               AS usuario_completo,
    count(*)                                                                                           AS n_eventos
  FROM ch
  JOIN st ON st.id = ch.to_state_id
  GROUP BY ch.id_caso
),
t_invoice_drafts AS (SELECT * FROM invoice_drafts WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19')
-- >>> INDICADOR
SELECT 'casos_activos' AS control, count(*) AS valor, '19,819' AS esperado FROM casos
UNION ALL SELECT 'facturas_distintas',        count(DISTINCT id_invoice),                   '18,556' FROM casos
UNION ALL SELECT 'casos_sin_factura',         count_if(invoice_number IS NULL),             '0'      FROM casos
UNION ALL SELECT 'casos_sin_carta',           count_if(fecha_recepcion_devolucion IS NULL), '0'      FROM casos
UNION ALL SELECT 'casos_sin_estado',          count_if(estado_codigo IS NULL),              '0'      FROM casos
UNION ALL SELECT 'casos_sin_tipo_devolucion', count_if(tipo_devolucion IS NULL),            '0'      FROM casos
UNION ALL SELECT 'casos_sin_aseguradora',     count_if(aseguradora IS NULL),                '0'      FROM casos
UNION ALL SELECT 'casos_sin_sede',            count_if(sede IS NULL),                       '0'      FROM casos
UNION ALL SELECT 'casos_sin_monto',           count_if(monto IS NULL),                      '37'     FROM casos
UNION ALL SELECT 'cartas_total',              count(*),                                     '9,228'  FROM t_return_letters
UNION ALL SELECT 'drafts_total',              count(*),                                     '14,547' FROM t_invoice_drafts
UNION ALL SELECT 'historial_eventos',         count(*),                                     '7,898'  FROM t_case_history
UNION ALL SELECT 'casos_con_historial',       count(*),                                     '3,036'  FROM eventos;

-- =====================================================================================
-- CONSULTA 02. Valores disponibles para los filtros multiselect (verifica que los nombres coincidan)
-- =====================================================================================
WITH
t_invoice_cases AS (SELECT * FROM invoice_cases WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19'),
t_invoices AS (SELECT * FROM invoices WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19'),
t_return_letters AS (SELECT * FROM return_letters WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19'),
t_gmail_emails AS (SELECT * FROM gmail_emails WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19'),
t_workflow_states AS (SELECT * FROM workflow_states WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19'),
t_reason_types AS (SELECT * FROM reason_types WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19'),
t_insurance_companies AS (SELECT * FROM insurance_companies WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19'),
t_sites AS (SELECT * FROM sites WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19'),
t_temp_users AS (SELECT * FROM temp_users WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19'),
ic AS (
  SELECT
    CAST(id AS VARCHAR)                                  AS id_caso,
    CAST(id_invoice AS VARCHAR)                          AS id_invoice,
    CAST(id_return_letter AS VARCHAR)                    AS id_return_letter,
    CAST(id_reason_type AS VARCHAR)                      AS id_reason_type,
    CAST(current_state_id AS VARCHAR)                    AS current_state_id,
    reason_text,
    CAST(observation AS VARCHAR)                         AS observation,
    COALESCE(NULLIF(CAST(assigned_user_id AS VARCHAR), ''), '0') AS assigned_user_id,
    TRY_CAST(CAST(created_at AS VARCHAR) AS TIMESTAMP)       AS fecha_caso,
    TRY_CAST(CAST(assignment_date AS VARCHAR) AS TIMESTAMP)  AS fecha_asignacion,
    CAST(TRY_CAST(CAST(invoice_reception_date AS VARCHAR) AS TIMESTAMP) AS DATE) AS fecha_recepcion_factura,
    NULLIF(CAST(reception_date_source AS VARCHAR), '')       AS origen_fecha_recepcion,
    CAST(TRY_CAST(CAST(iafas_letter_date AS VARCHAR) AS TIMESTAMP) AS DATE)      AS fecha_carta,
    CAST(is_out_of_date AS VARCHAR) = 'true'                 AS fuera_de_fecha
  FROM t_invoice_cases
  WHERE CAST(status AS VARCHAR) = 'true'
),
inv AS (
  SELECT
    CAST(id AS VARCHAR)                                  AS id,
    invoice_number,
    invoice_number_normalized,
    CAST(id_site AS VARCHAR)                             AS id_site,
    CAST(id_insurance_company AS VARCHAR)                AS id_insurance_company,
    TRY_CAST(CAST(omni_amount AS VARCHAR) AS DOUBLE)     AS monto,
    TRY_CAST(CAST(omni_cn_amount AS VARCHAR) AS DOUBLE)  AS monto_nc,
    NULLIF(CAST(omni_attention_type AS VARCHAR), '')     AS omni_attention_type,
    NULLIF(CAST(omni_head_quarter AS VARCHAR), '')       AS omni_head_quarter,
    omni_encounter,
    NULLIF(CAST(omni_last_invoice_status AS VARCHAR), '') AS omni_last_invoice_status,
    NULLIF(CAST(omni_invoice_status AS VARCHAR), '')     AS omni_invoice_status,
    CAST(TRY_CAST(CAST(omni_opening_encounter_date AS VARCHAR) AS TIMESTAMP) AS DATE) AS fecha_apertura_atencion,
    CAST(TRY_CAST(CAST(omni_closing_encounter_date AS VARCHAR) AS TIMESTAMP) AS DATE) AS fecha_cierre_atencion
  FROM t_invoices
),
rl AS (
  SELECT
    CAST(id AS VARCHAR)                                  AS id,
    CAST(source AS VARCHAR)                              AS source,
    letter_number,
    NULLIF(CAST(id_gmail_email AS VARCHAR), '')          AS id_gmail_email,
    TRY_CAST(CAST(created_at AS VARCHAR) AS TIMESTAMP)   AS created_at
  FROM t_return_letters
),
ge AS (
  SELECT CAST(id AS VARCHAR) AS id,
         TRY_CAST(CAST(date_received AS VARCHAR) AS TIMESTAMP) AS date_received
  FROM t_gmail_emails
),
st AS (
  SELECT CAST(id AS VARCHAR) AS id, CAST(code AS VARCHAR) AS code, name,
         CAST(is_final_state AS VARCHAR) = 'true' AS es_final
  FROM t_workflow_states
),
rt AS (SELECT CAST(id AS VARCHAR) AS id, description FROM t_reason_types),
ins AS (
  SELECT CAST(id AS VARCHAR) AS id, name,
         TRY_CAST(CAST(reception_max_days AS VARCHAR) AS INTEGER) AS plazo
  FROM t_insurance_companies
),
si AS (SELECT CAST(id AS VARCHAR) AS id, name FROM t_sites),
tu AS (SELECT CAST(id AS VARCHAR) AS id, user_name, profiles FROM t_temp_users),
casos AS (
  SELECT
    ic.id_caso,
    ic.id_invoice,
    inv.invoice_number,
    inv.invoice_number_normalized,
    inv.omni_encounter,
    ic.id_return_letter,
    rl.letter_number,
    CASE rl.source WHEN 'MAIL' THEN 'Correo' WHEN 'DRIVE' THEN 'Carga manual' ELSE rl.source END AS canal_origen,
    ic.id_reason_type,
    rt.description                                         AS tipo_devolucion,
    ic.current_state_id,
    st.code                                                AS estado_codigo,
    st.name                                                AS estado_portal,
    CASE WHEN st.code LIKE '%PENDING_ASSIGNMENT' THEN 'Sin asignar'
         WHEN st.code LIKE '%PENDING'            THEN 'Pendiente'
         WHEN st.code LIKE '%IN_PROGRESS'        THEN 'En curso'
         WHEN st.code LIKE '%COMPLETED'          THEN 'Completada'
         ELSE 'Otro' END                                   AS segmento_estado,
    CASE WHEN st.code LIKE 'ADMIN%'   THEN 'Ejecutivo'
         WHEN st.code LIKE 'BUILDER%' THEN 'Armador'
         WHEN st.code LIKE 'AUDITOR%' THEN 'Auditor médico'
         ELSE 'Otro' END                                   AS rol_estado,
    ic.observation,
    CASE ic.observation WHEN 'NO_OBS' THEN 'Sin observación' WHEN 'REENTRY' THEN 'Reingreso'
                        WHEN 'DUPLICATED' THEN 'Duplicado' ELSE ic.observation END AS observacion,
    CASE WHEN ic.fuera_de_fecha THEN 'Fuera de fecha' ELSE 'Dentro de fecha' END    AS control_fecha,
    ic.reason_text,
    ic.assigned_user_id,
    tu.user_name                                           AS usuario,
    tu.profiles                                            AS perfiles_usuario,
    ic.fecha_caso,
    ic.fecha_asignacion,
    rl.created_at                                          AS fecha_recepcion_devolucion,
    ge.date_received                                       AS fecha_correo,
    ic.fecha_carta,
    ic.fecha_recepcion_factura,
    ic.origen_fecha_recepcion,
    inv.id_site,
    si.name                                                AS sede,
    inv.omni_head_quarter                                  AS sede_omni,
    inv.id_insurance_company,
    ins.name                                               AS aseguradora,
    ins.plazo                                              AS plazo_recepcion_dias,
    inv.omni_attention_type                                AS tipo_atencion,
    inv.omni_last_invoice_status                           AS estado_sap,
    inv.omni_invoice_status                                AS estado_cobranza,
    inv.monto,
    inv.monto_nc,
    CASE WHEN inv.omni_attention_type = 'HOSP'
         THEN COALESCE(inv.fecha_cierre_atencion, inv.fecha_apertura_atencion)
         ELSE inv.fecha_apertura_atencion END              AS fecha_atencion_ref,
    date_diff('day', CAST(rl.created_at AS DATE), current_date)                    AS dias_desde_recepcion_devolucion,
    CASE WHEN date_diff('day', CAST(rl.created_at AS DATE), current_date) <= 30
         THEN '<= 30 días' ELSE '> 30 días' END            AS rango_recepcion_devolucion,
    date_diff('day',
              CASE WHEN inv.omni_attention_type = 'HOSP'
                   THEN COALESCE(inv.fecha_cierre_atencion, inv.fecha_apertura_atencion)
                   ELSE inv.fecha_apertura_atencion END,
              current_date)                                AS dias_desde_atencion,
    CASE WHEN date_diff('day',
                        CASE WHEN inv.omni_attention_type = 'HOSP'
                             THEN COALESCE(inv.fecha_cierre_atencion, inv.fecha_apertura_atencion)
                             ELSE inv.fecha_apertura_atencion END,
                        current_date) <= 180
         THEN '<= 180 días' ELSE '> 180 días' END          AS rango_antiguedad_atencion
  FROM ic
  LEFT JOIN inv ON inv.id = ic.id_invoice
  LEFT JOIN rl  ON rl.id  = ic.id_return_letter
  LEFT JOIN ge  ON ge.id  = rl.id_gmail_email
  LEFT JOIN st  ON st.id  = ic.current_state_id
  LEFT JOIN rt  ON rt.id  = ic.id_reason_type
  LEFT JOIN ins ON ins.id = inv.id_insurance_company
  LEFT JOIN si  ON si.id  = inv.id_site
  LEFT JOIN tu  ON tu.id  = ic.assigned_user_id AND ic.assigned_user_id <> '0'
)
-- >>> INDICADOR
SELECT 'aseguradora' AS filtro, aseguradora AS valor, count(*) AS casos FROM casos GROUP BY 2
UNION ALL SELECT 'sede',            sede,            count(*) FROM casos GROUP BY 2
UNION ALL SELECT 'tipo_devolucion', tipo_devolucion, count(*) FROM casos GROUP BY 2
UNION ALL SELECT 'tipo_atencion',   tipo_atencion,   count(*) FROM casos GROUP BY 2
UNION ALL SELECT 'canal_origen',    canal_origen,    count(*) FROM casos GROUP BY 2
UNION ALL SELECT 'estado_portal',   estado_portal,   count(*) FROM casos GROUP BY 2
UNION ALL SELECT 'estado_sap',      estado_sap,      count(*) FROM casos GROUP BY 2
UNION ALL SELECT 'observacion',     observacion,     count(*) FROM casos GROUP BY 2
UNION ALL SELECT 'control_fecha',   control_fecha,   count(*) FROM casos GROUP BY 2
ORDER BY 1, 3 DESC;

-- =====================================================================================
-- CONSULTA 03. Resumen por dimension: Ind. 1 (total y segmentos), 2 y 10 (aseguradora), 4 (tipo de devolucion),
--              5 (tipo de atencion), 6 (canal de origen), 9 (sede)
-- Formato largo: una fila por (dimension, categoria). pct_* es el porcentaje dentro de cada dimension;
-- ranking_monto ordena las categorias de cada dimension de mayor a menor monto.
-- Esperado: Total 19,819 casos / S/ 42,644,407
--   Segmento: Sin asignar 16,979 | Pendiente 429 | En curso 20 | Completada 2,391
--   Aseguradora (casos): Pacífico EPS 10,340 | Rimac EPS 2,851 | Pacífico Seguros 2,830 | Sanitas 1,318 | Mapfre EPS 1,063 | Rimac Seguros 806 | Mapfre Seguros 485 | Interseguro 81 | Chubb 42
--   Tipo de devolucion: Médico 14,972 (S/ 31,945,207) | Administrativo 4,847 (S/ 10,699,201). Mixto no existe en las tablas.
--   Tipo de atencion: CEX 12,130 | URG 6,003 | HOSP 1,649 | sin dato 37
--   Canal: Correo 15,890 | Carga manual 3,929 (se asume DRIVE = carga manual)
--   Sede: Delgado 9,332 | Vallesur 6,543 | GSP Trujillo 1,420 | Bellavista 1,126 | Miraflores 761 | Oncocenter 486 | Servimedicos 151
-- Contar "casos" o "facturas distintas" esta pendiente de definir (consulta 1.1).
-- =====================================================================================
WITH
t_invoice_cases AS (SELECT * FROM invoice_cases WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19'),
t_invoices AS (SELECT * FROM invoices WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19'),
t_return_letters AS (SELECT * FROM return_letters WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19'),
t_gmail_emails AS (SELECT * FROM gmail_emails WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19'),
t_workflow_states AS (SELECT * FROM workflow_states WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19'),
t_reason_types AS (SELECT * FROM reason_types WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19'),
t_insurance_companies AS (SELECT * FROM insurance_companies WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19'),
t_sites AS (SELECT * FROM sites WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19'),
t_temp_users AS (SELECT * FROM temp_users WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19'),
ic AS (
  SELECT
    CAST(id AS VARCHAR)                                  AS id_caso,
    CAST(id_invoice AS VARCHAR)                          AS id_invoice,
    CAST(id_return_letter AS VARCHAR)                    AS id_return_letter,
    CAST(id_reason_type AS VARCHAR)                      AS id_reason_type,
    CAST(current_state_id AS VARCHAR)                    AS current_state_id,
    reason_text,
    CAST(observation AS VARCHAR)                         AS observation,
    COALESCE(NULLIF(CAST(assigned_user_id AS VARCHAR), ''), '0') AS assigned_user_id,
    TRY_CAST(CAST(created_at AS VARCHAR) AS TIMESTAMP)       AS fecha_caso,
    TRY_CAST(CAST(assignment_date AS VARCHAR) AS TIMESTAMP)  AS fecha_asignacion,
    CAST(TRY_CAST(CAST(invoice_reception_date AS VARCHAR) AS TIMESTAMP) AS DATE) AS fecha_recepcion_factura,
    NULLIF(CAST(reception_date_source AS VARCHAR), '')       AS origen_fecha_recepcion,
    CAST(TRY_CAST(CAST(iafas_letter_date AS VARCHAR) AS TIMESTAMP) AS DATE)      AS fecha_carta,
    CAST(is_out_of_date AS VARCHAR) = 'true'                 AS fuera_de_fecha
  FROM t_invoice_cases
  WHERE CAST(status AS VARCHAR) = 'true'
),
inv AS (
  SELECT
    CAST(id AS VARCHAR)                                  AS id,
    invoice_number,
    invoice_number_normalized,
    CAST(id_site AS VARCHAR)                             AS id_site,
    CAST(id_insurance_company AS VARCHAR)                AS id_insurance_company,
    TRY_CAST(CAST(omni_amount AS VARCHAR) AS DOUBLE)     AS monto,
    TRY_CAST(CAST(omni_cn_amount AS VARCHAR) AS DOUBLE)  AS monto_nc,
    NULLIF(CAST(omni_attention_type AS VARCHAR), '')     AS omni_attention_type,
    NULLIF(CAST(omni_head_quarter AS VARCHAR), '')       AS omni_head_quarter,
    omni_encounter,
    NULLIF(CAST(omni_last_invoice_status AS VARCHAR), '') AS omni_last_invoice_status,
    NULLIF(CAST(omni_invoice_status AS VARCHAR), '')     AS omni_invoice_status,
    CAST(TRY_CAST(CAST(omni_opening_encounter_date AS VARCHAR) AS TIMESTAMP) AS DATE) AS fecha_apertura_atencion,
    CAST(TRY_CAST(CAST(omni_closing_encounter_date AS VARCHAR) AS TIMESTAMP) AS DATE) AS fecha_cierre_atencion
  FROM t_invoices
),
rl AS (
  SELECT
    CAST(id AS VARCHAR)                                  AS id,
    CAST(source AS VARCHAR)                              AS source,
    letter_number,
    NULLIF(CAST(id_gmail_email AS VARCHAR), '')          AS id_gmail_email,
    TRY_CAST(CAST(created_at AS VARCHAR) AS TIMESTAMP)   AS created_at
  FROM t_return_letters
),
ge AS (
  SELECT CAST(id AS VARCHAR) AS id,
         TRY_CAST(CAST(date_received AS VARCHAR) AS TIMESTAMP) AS date_received
  FROM t_gmail_emails
),
st AS (
  SELECT CAST(id AS VARCHAR) AS id, CAST(code AS VARCHAR) AS code, name,
         CAST(is_final_state AS VARCHAR) = 'true' AS es_final
  FROM t_workflow_states
),
rt AS (SELECT CAST(id AS VARCHAR) AS id, description FROM t_reason_types),
ins AS (
  SELECT CAST(id AS VARCHAR) AS id, name,
         TRY_CAST(CAST(reception_max_days AS VARCHAR) AS INTEGER) AS plazo
  FROM t_insurance_companies
),
si AS (SELECT CAST(id AS VARCHAR) AS id, name FROM t_sites),
tu AS (SELECT CAST(id AS VARCHAR) AS id, user_name, profiles FROM t_temp_users),
casos AS (
  SELECT
    ic.id_caso,
    ic.id_invoice,
    inv.invoice_number,
    inv.invoice_number_normalized,
    inv.omni_encounter,
    ic.id_return_letter,
    rl.letter_number,
    CASE rl.source WHEN 'MAIL' THEN 'Correo' WHEN 'DRIVE' THEN 'Carga manual' ELSE rl.source END AS canal_origen,
    ic.id_reason_type,
    rt.description                                         AS tipo_devolucion,
    ic.current_state_id,
    st.code                                                AS estado_codigo,
    st.name                                                AS estado_portal,
    CASE WHEN st.code LIKE '%PENDING_ASSIGNMENT' THEN 'Sin asignar'
         WHEN st.code LIKE '%PENDING'            THEN 'Pendiente'
         WHEN st.code LIKE '%IN_PROGRESS'        THEN 'En curso'
         WHEN st.code LIKE '%COMPLETED'          THEN 'Completada'
         ELSE 'Otro' END                                   AS segmento_estado,
    CASE WHEN st.code LIKE 'ADMIN%'   THEN 'Ejecutivo'
         WHEN st.code LIKE 'BUILDER%' THEN 'Armador'
         WHEN st.code LIKE 'AUDITOR%' THEN 'Auditor médico'
         ELSE 'Otro' END                                   AS rol_estado,
    ic.observation,
    CASE ic.observation WHEN 'NO_OBS' THEN 'Sin observación' WHEN 'REENTRY' THEN 'Reingreso'
                        WHEN 'DUPLICATED' THEN 'Duplicado' ELSE ic.observation END AS observacion,
    CASE WHEN ic.fuera_de_fecha THEN 'Fuera de fecha' ELSE 'Dentro de fecha' END    AS control_fecha,
    ic.reason_text,
    ic.assigned_user_id,
    tu.user_name                                           AS usuario,
    tu.profiles                                            AS perfiles_usuario,
    ic.fecha_caso,
    ic.fecha_asignacion,
    rl.created_at                                          AS fecha_recepcion_devolucion,
    ge.date_received                                       AS fecha_correo,
    ic.fecha_carta,
    ic.fecha_recepcion_factura,
    ic.origen_fecha_recepcion,
    inv.id_site,
    si.name                                                AS sede,
    inv.omni_head_quarter                                  AS sede_omni,
    inv.id_insurance_company,
    ins.name                                               AS aseguradora,
    ins.plazo                                              AS plazo_recepcion_dias,
    inv.omni_attention_type                                AS tipo_atencion,
    inv.omni_last_invoice_status                           AS estado_sap,
    inv.omni_invoice_status                                AS estado_cobranza,
    inv.monto,
    inv.monto_nc,
    CASE WHEN inv.omni_attention_type = 'HOSP'
         THEN COALESCE(inv.fecha_cierre_atencion, inv.fecha_apertura_atencion)
         ELSE inv.fecha_apertura_atencion END              AS fecha_atencion_ref,
    date_diff('day', CAST(rl.created_at AS DATE), current_date)                    AS dias_desde_recepcion_devolucion,
    CASE WHEN date_diff('day', CAST(rl.created_at AS DATE), current_date) <= 30
         THEN '<= 30 días' ELSE '> 30 días' END            AS rango_recepcion_devolucion,
    date_diff('day',
              CASE WHEN inv.omni_attention_type = 'HOSP'
                   THEN COALESCE(inv.fecha_cierre_atencion, inv.fecha_apertura_atencion)
                   ELSE inv.fecha_apertura_atencion END,
              current_date)                                AS dias_desde_atencion,
    CASE WHEN date_diff('day',
                        CASE WHEN inv.omni_attention_type = 'HOSP'
                             THEN COALESCE(inv.fecha_cierre_atencion, inv.fecha_apertura_atencion)
                             ELSE inv.fecha_apertura_atencion END,
                        current_date) <= 180
         THEN '<= 180 días' ELSE '> 180 días' END          AS rango_antiguedad_atencion
  FROM ic
  LEFT JOIN inv ON inv.id = ic.id_invoice
  LEFT JOIN rl  ON rl.id  = ic.id_return_letter
  LEFT JOIN ge  ON ge.id  = rl.id_gmail_email
  LEFT JOIN st  ON st.id  = ic.current_state_id
  LEFT JOIN rt  ON rt.id  = ic.id_reason_type
  LEFT JOIN ins ON ins.id = inv.id_insurance_company
  LEFT JOIN si  ON si.id  = inv.id_site
  LEFT JOIN tu  ON tu.id  = ic.assigned_user_id AND ic.assigned_user_id <> '0'
)
-- >>> INDICADOR
, f AS (
  SELECT * FROM casos
  WHERE 1 = 1   -- + filtros opcionales
),
r AS (
  SELECT '1. Total' AS dimension, 'TOTAL' AS categoria, count(*) AS casos, count(DISTINCT id_invoice) AS facturas_distintas, round(sum(monto), 2) AS monto FROM f
  UNION ALL SELECT '2. Segmento de estado', segmento_estado, count(*), count(DISTINCT id_invoice), round(sum(monto), 2) FROM f GROUP BY segmento_estado
  UNION ALL SELECT '3. Aseguradora', COALESCE(aseguradora, '(sin dato)'), count(*), count(DISTINCT id_invoice), round(sum(monto), 2) FROM f GROUP BY aseguradora
  UNION ALL SELECT '4. Tipo de devolución', COALESCE(tipo_devolucion, '(sin dato)'), count(*), count(DISTINCT id_invoice), round(sum(monto), 2) FROM f GROUP BY tipo_devolucion
  UNION ALL SELECT '5. Tipo de atención', COALESCE(tipo_atencion, '(sin dato)'), count(*), count(DISTINCT id_invoice), round(sum(monto), 2) FROM f GROUP BY tipo_atencion
  UNION ALL SELECT '6. Canal de origen', COALESCE(canal_origen, '(sin dato)'), count(*), count(DISTINCT id_invoice), round(sum(monto), 2) FROM f GROUP BY canal_origen
  UNION ALL SELECT '7. Sede', COALESCE(sede, '(sin dato)'), count(*), count(DISTINCT id_invoice), round(sum(monto), 2) FROM f GROUP BY sede
)
SELECT
  dimension,
  categoria,
  casos,
  round(100.0 * casos / sum(casos) OVER (PARTITION BY dimension), 1) AS pct_casos,
  facturas_distintas,
  monto,
  round(100.0 * monto / sum(monto) OVER (PARTITION BY dimension), 1) AS pct_monto,
  rank() OVER (PARTITION BY dimension ORDER BY monto DESC)           AS ranking_monto
FROM r
ORDER BY dimension, monto DESC;

-- =====================================================================================
-- CONSULTA 04. Ind. 3  Ranking de causales (aproximacion)
-- No existe un catalogo de causales: se agrupa por el codigo numerico inicial del texto
-- (administrativos: '153.TRAMA...', '950.PENALIDAD...') o, si no tiene, por los primeros 60 caracteres.
-- Ojo: un codigo de 1 o 2 digitos puede ser numeracion de lista y no una causal (ej. '1. DIAGNOSTICO NO ES EMERGENCIA...');
-- el mismo codigo puede aparecer en ambos tipos de devolucion, por eso se separa por tipo. Es solo una aproximacion.
-- =====================================================================================
WITH
t_invoice_cases AS (SELECT * FROM invoice_cases WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19'),
t_invoices AS (SELECT * FROM invoices WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19'),
t_return_letters AS (SELECT * FROM return_letters WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19'),
t_gmail_emails AS (SELECT * FROM gmail_emails WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19'),
t_workflow_states AS (SELECT * FROM workflow_states WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19'),
t_reason_types AS (SELECT * FROM reason_types WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19'),
t_insurance_companies AS (SELECT * FROM insurance_companies WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19'),
t_sites AS (SELECT * FROM sites WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19'),
t_temp_users AS (SELECT * FROM temp_users WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19'),
ic AS (
  SELECT
    CAST(id AS VARCHAR)                                  AS id_caso,
    CAST(id_invoice AS VARCHAR)                          AS id_invoice,
    CAST(id_return_letter AS VARCHAR)                    AS id_return_letter,
    CAST(id_reason_type AS VARCHAR)                      AS id_reason_type,
    CAST(current_state_id AS VARCHAR)                    AS current_state_id,
    reason_text,
    CAST(observation AS VARCHAR)                         AS observation,
    COALESCE(NULLIF(CAST(assigned_user_id AS VARCHAR), ''), '0') AS assigned_user_id,
    TRY_CAST(CAST(created_at AS VARCHAR) AS TIMESTAMP)       AS fecha_caso,
    TRY_CAST(CAST(assignment_date AS VARCHAR) AS TIMESTAMP)  AS fecha_asignacion,
    CAST(TRY_CAST(CAST(invoice_reception_date AS VARCHAR) AS TIMESTAMP) AS DATE) AS fecha_recepcion_factura,
    NULLIF(CAST(reception_date_source AS VARCHAR), '')       AS origen_fecha_recepcion,
    CAST(TRY_CAST(CAST(iafas_letter_date AS VARCHAR) AS TIMESTAMP) AS DATE)      AS fecha_carta,
    CAST(is_out_of_date AS VARCHAR) = 'true'                 AS fuera_de_fecha
  FROM t_invoice_cases
  WHERE CAST(status AS VARCHAR) = 'true'
),
inv AS (
  SELECT
    CAST(id AS VARCHAR)                                  AS id,
    invoice_number,
    invoice_number_normalized,
    CAST(id_site AS VARCHAR)                             AS id_site,
    CAST(id_insurance_company AS VARCHAR)                AS id_insurance_company,
    TRY_CAST(CAST(omni_amount AS VARCHAR) AS DOUBLE)     AS monto,
    TRY_CAST(CAST(omni_cn_amount AS VARCHAR) AS DOUBLE)  AS monto_nc,
    NULLIF(CAST(omni_attention_type AS VARCHAR), '')     AS omni_attention_type,
    NULLIF(CAST(omni_head_quarter AS VARCHAR), '')       AS omni_head_quarter,
    omni_encounter,
    NULLIF(CAST(omni_last_invoice_status AS VARCHAR), '') AS omni_last_invoice_status,
    NULLIF(CAST(omni_invoice_status AS VARCHAR), '')     AS omni_invoice_status,
    CAST(TRY_CAST(CAST(omni_opening_encounter_date AS VARCHAR) AS TIMESTAMP) AS DATE) AS fecha_apertura_atencion,
    CAST(TRY_CAST(CAST(omni_closing_encounter_date AS VARCHAR) AS TIMESTAMP) AS DATE) AS fecha_cierre_atencion
  FROM t_invoices
),
rl AS (
  SELECT
    CAST(id AS VARCHAR)                                  AS id,
    CAST(source AS VARCHAR)                              AS source,
    letter_number,
    NULLIF(CAST(id_gmail_email AS VARCHAR), '')          AS id_gmail_email,
    TRY_CAST(CAST(created_at AS VARCHAR) AS TIMESTAMP)   AS created_at
  FROM t_return_letters
),
ge AS (
  SELECT CAST(id AS VARCHAR) AS id,
         TRY_CAST(CAST(date_received AS VARCHAR) AS TIMESTAMP) AS date_received
  FROM t_gmail_emails
),
st AS (
  SELECT CAST(id AS VARCHAR) AS id, CAST(code AS VARCHAR) AS code, name,
         CAST(is_final_state AS VARCHAR) = 'true' AS es_final
  FROM t_workflow_states
),
rt AS (SELECT CAST(id AS VARCHAR) AS id, description FROM t_reason_types),
ins AS (
  SELECT CAST(id AS VARCHAR) AS id, name,
         TRY_CAST(CAST(reception_max_days AS VARCHAR) AS INTEGER) AS plazo
  FROM t_insurance_companies
),
si AS (SELECT CAST(id AS VARCHAR) AS id, name FROM t_sites),
tu AS (SELECT CAST(id AS VARCHAR) AS id, user_name, profiles FROM t_temp_users),
casos AS (
  SELECT
    ic.id_caso,
    ic.id_invoice,
    inv.invoice_number,
    inv.invoice_number_normalized,
    inv.omni_encounter,
    ic.id_return_letter,
    rl.letter_number,
    CASE rl.source WHEN 'MAIL' THEN 'Correo' WHEN 'DRIVE' THEN 'Carga manual' ELSE rl.source END AS canal_origen,
    ic.id_reason_type,
    rt.description                                         AS tipo_devolucion,
    ic.current_state_id,
    st.code                                                AS estado_codigo,
    st.name                                                AS estado_portal,
    CASE WHEN st.code LIKE '%PENDING_ASSIGNMENT' THEN 'Sin asignar'
         WHEN st.code LIKE '%PENDING'            THEN 'Pendiente'
         WHEN st.code LIKE '%IN_PROGRESS'        THEN 'En curso'
         WHEN st.code LIKE '%COMPLETED'          THEN 'Completada'
         ELSE 'Otro' END                                   AS segmento_estado,
    CASE WHEN st.code LIKE 'ADMIN%'   THEN 'Ejecutivo'
         WHEN st.code LIKE 'BUILDER%' THEN 'Armador'
         WHEN st.code LIKE 'AUDITOR%' THEN 'Auditor médico'
         ELSE 'Otro' END                                   AS rol_estado,
    ic.observation,
    CASE ic.observation WHEN 'NO_OBS' THEN 'Sin observación' WHEN 'REENTRY' THEN 'Reingreso'
                        WHEN 'DUPLICATED' THEN 'Duplicado' ELSE ic.observation END AS observacion,
    CASE WHEN ic.fuera_de_fecha THEN 'Fuera de fecha' ELSE 'Dentro de fecha' END    AS control_fecha,
    ic.reason_text,
    ic.assigned_user_id,
    tu.user_name                                           AS usuario,
    tu.profiles                                            AS perfiles_usuario,
    ic.fecha_caso,
    ic.fecha_asignacion,
    rl.created_at                                          AS fecha_recepcion_devolucion,
    ge.date_received                                       AS fecha_correo,
    ic.fecha_carta,
    ic.fecha_recepcion_factura,
    ic.origen_fecha_recepcion,
    inv.id_site,
    si.name                                                AS sede,
    inv.omni_head_quarter                                  AS sede_omni,
    inv.id_insurance_company,
    ins.name                                               AS aseguradora,
    ins.plazo                                              AS plazo_recepcion_dias,
    inv.omni_attention_type                                AS tipo_atencion,
    inv.omni_last_invoice_status                           AS estado_sap,
    inv.omni_invoice_status                                AS estado_cobranza,
    inv.monto,
    inv.monto_nc,
    CASE WHEN inv.omni_attention_type = 'HOSP'
         THEN COALESCE(inv.fecha_cierre_atencion, inv.fecha_apertura_atencion)
         ELSE inv.fecha_apertura_atencion END              AS fecha_atencion_ref,
    date_diff('day', CAST(rl.created_at AS DATE), current_date)                    AS dias_desde_recepcion_devolucion,
    CASE WHEN date_diff('day', CAST(rl.created_at AS DATE), current_date) <= 30
         THEN '<= 30 días' ELSE '> 30 días' END            AS rango_recepcion_devolucion,
    date_diff('day',
              CASE WHEN inv.omni_attention_type = 'HOSP'
                   THEN COALESCE(inv.fecha_cierre_atencion, inv.fecha_apertura_atencion)
                   ELSE inv.fecha_apertura_atencion END,
              current_date)                                AS dias_desde_atencion,
    CASE WHEN date_diff('day',
                        CASE WHEN inv.omni_attention_type = 'HOSP'
                             THEN COALESCE(inv.fecha_cierre_atencion, inv.fecha_apertura_atencion)
                             ELSE inv.fecha_apertura_atencion END,
                        current_date) <= 180
         THEN '<= 180 días' ELSE '> 180 días' END          AS rango_antiguedad_atencion
  FROM ic
  LEFT JOIN inv ON inv.id = ic.id_invoice
  LEFT JOIN rl  ON rl.id  = ic.id_return_letter
  LEFT JOIN ge  ON ge.id  = rl.id_gmail_email
  LEFT JOIN st  ON st.id  = ic.current_state_id
  LEFT JOIN rt  ON rt.id  = ic.id_reason_type
  LEFT JOIN ins ON ins.id = inv.id_insurance_company
  LEFT JOIN si  ON si.id  = inv.id_site
  LEFT JOIN tu  ON tu.id  = ic.assigned_user_id AND ic.assigned_user_id <> '0'
)
-- >>> INDICADOR
SELECT
  tipo_devolucion,
  CASE WHEN regexp_like(reason_text, '^\s*\d+\s*\.')
       THEN regexp_extract(reason_text, '^\s*(\d+)\s*\.', 1)
       ELSE lower(substr(trim(reason_text), 1, 60)) END    AS causal,
  min(substr(reason_text, 1, 120))                          AS ejemplo_texto,
  count(*)                                                  AS casos,
  round(100.0 * count(*) / sum(count(*)) OVER (), 2)        AS pct_participacion,
  round(sum(monto), 2)                                      AS monto
FROM casos
WHERE 1 = 1   -- + filtros opcionales
GROUP BY 1, 2
ORDER BY casos DESC
LIMIT 50;

-- =====================================================================================
-- CONSULTA 05. Ind. 7 (facturas devueltas por mes) e Ind. 8 (monto devuelto por periodo), por tipo de devolucion
-- Mes = mes de llegada de la carta. Esperado de casos por mes (todos los tipos):
-- feb 1,264 | mar 1,912 | abr 1,664 | may 1,419 | jun 590 | jul 306 | ago 2,550 | sep 4,108 | oct 3,760 | nov (parcial) 2,246
-- =====================================================================================
WITH
t_invoice_cases AS (SELECT * FROM invoice_cases WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19'),
t_invoices AS (SELECT * FROM invoices WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19'),
t_return_letters AS (SELECT * FROM return_letters WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19'),
t_gmail_emails AS (SELECT * FROM gmail_emails WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19'),
t_workflow_states AS (SELECT * FROM workflow_states WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19'),
t_reason_types AS (SELECT * FROM reason_types WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19'),
t_insurance_companies AS (SELECT * FROM insurance_companies WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19'),
t_sites AS (SELECT * FROM sites WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19'),
t_temp_users AS (SELECT * FROM temp_users WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19'),
ic AS (
  SELECT
    CAST(id AS VARCHAR)                                  AS id_caso,
    CAST(id_invoice AS VARCHAR)                          AS id_invoice,
    CAST(id_return_letter AS VARCHAR)                    AS id_return_letter,
    CAST(id_reason_type AS VARCHAR)                      AS id_reason_type,
    CAST(current_state_id AS VARCHAR)                    AS current_state_id,
    reason_text,
    CAST(observation AS VARCHAR)                         AS observation,
    COALESCE(NULLIF(CAST(assigned_user_id AS VARCHAR), ''), '0') AS assigned_user_id,
    TRY_CAST(CAST(created_at AS VARCHAR) AS TIMESTAMP)       AS fecha_caso,
    TRY_CAST(CAST(assignment_date AS VARCHAR) AS TIMESTAMP)  AS fecha_asignacion,
    CAST(TRY_CAST(CAST(invoice_reception_date AS VARCHAR) AS TIMESTAMP) AS DATE) AS fecha_recepcion_factura,
    NULLIF(CAST(reception_date_source AS VARCHAR), '')       AS origen_fecha_recepcion,
    CAST(TRY_CAST(CAST(iafas_letter_date AS VARCHAR) AS TIMESTAMP) AS DATE)      AS fecha_carta,
    CAST(is_out_of_date AS VARCHAR) = 'true'                 AS fuera_de_fecha
  FROM t_invoice_cases
  WHERE CAST(status AS VARCHAR) = 'true'
),
inv AS (
  SELECT
    CAST(id AS VARCHAR)                                  AS id,
    invoice_number,
    invoice_number_normalized,
    CAST(id_site AS VARCHAR)                             AS id_site,
    CAST(id_insurance_company AS VARCHAR)                AS id_insurance_company,
    TRY_CAST(CAST(omni_amount AS VARCHAR) AS DOUBLE)     AS monto,
    TRY_CAST(CAST(omni_cn_amount AS VARCHAR) AS DOUBLE)  AS monto_nc,
    NULLIF(CAST(omni_attention_type AS VARCHAR), '')     AS omni_attention_type,
    NULLIF(CAST(omni_head_quarter AS VARCHAR), '')       AS omni_head_quarter,
    omni_encounter,
    NULLIF(CAST(omni_last_invoice_status AS VARCHAR), '') AS omni_last_invoice_status,
    NULLIF(CAST(omni_invoice_status AS VARCHAR), '')     AS omni_invoice_status,
    CAST(TRY_CAST(CAST(omni_opening_encounter_date AS VARCHAR) AS TIMESTAMP) AS DATE) AS fecha_apertura_atencion,
    CAST(TRY_CAST(CAST(omni_closing_encounter_date AS VARCHAR) AS TIMESTAMP) AS DATE) AS fecha_cierre_atencion
  FROM t_invoices
),
rl AS (
  SELECT
    CAST(id AS VARCHAR)                                  AS id,
    CAST(source AS VARCHAR)                              AS source,
    letter_number,
    NULLIF(CAST(id_gmail_email AS VARCHAR), '')          AS id_gmail_email,
    TRY_CAST(CAST(created_at AS VARCHAR) AS TIMESTAMP)   AS created_at
  FROM t_return_letters
),
ge AS (
  SELECT CAST(id AS VARCHAR) AS id,
         TRY_CAST(CAST(date_received AS VARCHAR) AS TIMESTAMP) AS date_received
  FROM t_gmail_emails
),
st AS (
  SELECT CAST(id AS VARCHAR) AS id, CAST(code AS VARCHAR) AS code, name,
         CAST(is_final_state AS VARCHAR) = 'true' AS es_final
  FROM t_workflow_states
),
rt AS (SELECT CAST(id AS VARCHAR) AS id, description FROM t_reason_types),
ins AS (
  SELECT CAST(id AS VARCHAR) AS id, name,
         TRY_CAST(CAST(reception_max_days AS VARCHAR) AS INTEGER) AS plazo
  FROM t_insurance_companies
),
si AS (SELECT CAST(id AS VARCHAR) AS id, name FROM t_sites),
tu AS (SELECT CAST(id AS VARCHAR) AS id, user_name, profiles FROM t_temp_users),
casos AS (
  SELECT
    ic.id_caso,
    ic.id_invoice,
    inv.invoice_number,
    inv.invoice_number_normalized,
    inv.omni_encounter,
    ic.id_return_letter,
    rl.letter_number,
    CASE rl.source WHEN 'MAIL' THEN 'Correo' WHEN 'DRIVE' THEN 'Carga manual' ELSE rl.source END AS canal_origen,
    ic.id_reason_type,
    rt.description                                         AS tipo_devolucion,
    ic.current_state_id,
    st.code                                                AS estado_codigo,
    st.name                                                AS estado_portal,
    CASE WHEN st.code LIKE '%PENDING_ASSIGNMENT' THEN 'Sin asignar'
         WHEN st.code LIKE '%PENDING'            THEN 'Pendiente'
         WHEN st.code LIKE '%IN_PROGRESS'        THEN 'En curso'
         WHEN st.code LIKE '%COMPLETED'          THEN 'Completada'
         ELSE 'Otro' END                                   AS segmento_estado,
    CASE WHEN st.code LIKE 'ADMIN%'   THEN 'Ejecutivo'
         WHEN st.code LIKE 'BUILDER%' THEN 'Armador'
         WHEN st.code LIKE 'AUDITOR%' THEN 'Auditor médico'
         ELSE 'Otro' END                                   AS rol_estado,
    ic.observation,
    CASE ic.observation WHEN 'NO_OBS' THEN 'Sin observación' WHEN 'REENTRY' THEN 'Reingreso'
                        WHEN 'DUPLICATED' THEN 'Duplicado' ELSE ic.observation END AS observacion,
    CASE WHEN ic.fuera_de_fecha THEN 'Fuera de fecha' ELSE 'Dentro de fecha' END    AS control_fecha,
    ic.reason_text,
    ic.assigned_user_id,
    tu.user_name                                           AS usuario,
    tu.profiles                                            AS perfiles_usuario,
    ic.fecha_caso,
    ic.fecha_asignacion,
    rl.created_at                                          AS fecha_recepcion_devolucion,
    ge.date_received                                       AS fecha_correo,
    ic.fecha_carta,
    ic.fecha_recepcion_factura,
    ic.origen_fecha_recepcion,
    inv.id_site,
    si.name                                                AS sede,
    inv.omni_head_quarter                                  AS sede_omni,
    inv.id_insurance_company,
    ins.name                                               AS aseguradora,
    ins.plazo                                              AS plazo_recepcion_dias,
    inv.omni_attention_type                                AS tipo_atencion,
    inv.omni_last_invoice_status                           AS estado_sap,
    inv.omni_invoice_status                                AS estado_cobranza,
    inv.monto,
    inv.monto_nc,
    CASE WHEN inv.omni_attention_type = 'HOSP'
         THEN COALESCE(inv.fecha_cierre_atencion, inv.fecha_apertura_atencion)
         ELSE inv.fecha_apertura_atencion END              AS fecha_atencion_ref,
    date_diff('day', CAST(rl.created_at AS DATE), current_date)                    AS dias_desde_recepcion_devolucion,
    CASE WHEN date_diff('day', CAST(rl.created_at AS DATE), current_date) <= 30
         THEN '<= 30 días' ELSE '> 30 días' END            AS rango_recepcion_devolucion,
    date_diff('day',
              CASE WHEN inv.omni_attention_type = 'HOSP'
                   THEN COALESCE(inv.fecha_cierre_atencion, inv.fecha_apertura_atencion)
                   ELSE inv.fecha_apertura_atencion END,
              current_date)                                AS dias_desde_atencion,
    CASE WHEN date_diff('day',
                        CASE WHEN inv.omni_attention_type = 'HOSP'
                             THEN COALESCE(inv.fecha_cierre_atencion, inv.fecha_apertura_atencion)
                             ELSE inv.fecha_apertura_atencion END,
                        current_date) <= 180
         THEN '<= 180 días' ELSE '> 180 días' END          AS rango_antiguedad_atencion
  FROM ic
  LEFT JOIN inv ON inv.id = ic.id_invoice
  LEFT JOIN rl  ON rl.id  = ic.id_return_letter
  LEFT JOIN ge  ON ge.id  = rl.id_gmail_email
  LEFT JOIN st  ON st.id  = ic.current_state_id
  LEFT JOIN rt  ON rt.id  = ic.id_reason_type
  LEFT JOIN ins ON ins.id = inv.id_insurance_company
  LEFT JOIN si  ON si.id  = inv.id_site
  LEFT JOIN tu  ON tu.id  = ic.assigned_user_id AND ic.assigned_user_id <> '0'
)
-- >>> INDICADOR
, f AS (
  SELECT * FROM casos
  WHERE 1 = 1   -- + filtros opcionales
),
m AS (
  SELECT date_format(date_trunc('month', fecha_recepcion_devolucion), '%Y-%m') AS mes,
         tipo_devolucion,
         count(*)                   AS casos,
         count(DISTINCT id_invoice) AS facturas_distintas,
         round(sum(monto), 2)       AS monto
  FROM f
  GROUP BY 1, 2
)
SELECT mes, tipo_devolucion, casos, facturas_distintas,
       round(100.0 * casos / sum(casos) OVER (PARTITION BY mes), 1) AS pct_casos_del_mes,
       monto,
       round(100.0 * monto / sum(monto) OVER (PARTITION BY mes), 1) AS pct_monto_del_mes
FROM m
ORDER BY mes, tipo_devolucion;

-- =====================================================================================
-- CONSULTA 06. Ind. 11  Adherencia operativa
-- (Completadas + En curso) / total de devoluciones "dentro de fecha". Hoy se calcula solo sobre casos administrativos.
-- Esperado administrativos: (2,326 + 12) / 3,846 = 60.8%. Todos los tipos: (2,326 + 12 + 7) / 15,230 = 15.4%
-- (para todos los tipos, quita la linea del filtro de tipo).
-- Corte por mes de llegada de la carta (cambia 'month' por 'week' para corte semanal).
-- =====================================================================================
WITH
t_invoice_cases AS (SELECT * FROM invoice_cases WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19'),
t_invoices AS (SELECT * FROM invoices WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19'),
t_return_letters AS (SELECT * FROM return_letters WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19'),
t_gmail_emails AS (SELECT * FROM gmail_emails WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19'),
t_workflow_states AS (SELECT * FROM workflow_states WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19'),
t_reason_types AS (SELECT * FROM reason_types WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19'),
t_insurance_companies AS (SELECT * FROM insurance_companies WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19'),
t_sites AS (SELECT * FROM sites WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19'),
t_temp_users AS (SELECT * FROM temp_users WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19'),
ic AS (
  SELECT
    CAST(id AS VARCHAR)                                  AS id_caso,
    CAST(id_invoice AS VARCHAR)                          AS id_invoice,
    CAST(id_return_letter AS VARCHAR)                    AS id_return_letter,
    CAST(id_reason_type AS VARCHAR)                      AS id_reason_type,
    CAST(current_state_id AS VARCHAR)                    AS current_state_id,
    reason_text,
    CAST(observation AS VARCHAR)                         AS observation,
    COALESCE(NULLIF(CAST(assigned_user_id AS VARCHAR), ''), '0') AS assigned_user_id,
    TRY_CAST(CAST(created_at AS VARCHAR) AS TIMESTAMP)       AS fecha_caso,
    TRY_CAST(CAST(assignment_date AS VARCHAR) AS TIMESTAMP)  AS fecha_asignacion,
    CAST(TRY_CAST(CAST(invoice_reception_date AS VARCHAR) AS TIMESTAMP) AS DATE) AS fecha_recepcion_factura,
    NULLIF(CAST(reception_date_source AS VARCHAR), '')       AS origen_fecha_recepcion,
    CAST(TRY_CAST(CAST(iafas_letter_date AS VARCHAR) AS TIMESTAMP) AS DATE)      AS fecha_carta,
    CAST(is_out_of_date AS VARCHAR) = 'true'                 AS fuera_de_fecha
  FROM t_invoice_cases
  WHERE CAST(status AS VARCHAR) = 'true'
),
inv AS (
  SELECT
    CAST(id AS VARCHAR)                                  AS id,
    invoice_number,
    invoice_number_normalized,
    CAST(id_site AS VARCHAR)                             AS id_site,
    CAST(id_insurance_company AS VARCHAR)                AS id_insurance_company,
    TRY_CAST(CAST(omni_amount AS VARCHAR) AS DOUBLE)     AS monto,
    TRY_CAST(CAST(omni_cn_amount AS VARCHAR) AS DOUBLE)  AS monto_nc,
    NULLIF(CAST(omni_attention_type AS VARCHAR), '')     AS omni_attention_type,
    NULLIF(CAST(omni_head_quarter AS VARCHAR), '')       AS omni_head_quarter,
    omni_encounter,
    NULLIF(CAST(omni_last_invoice_status AS VARCHAR), '') AS omni_last_invoice_status,
    NULLIF(CAST(omni_invoice_status AS VARCHAR), '')     AS omni_invoice_status,
    CAST(TRY_CAST(CAST(omni_opening_encounter_date AS VARCHAR) AS TIMESTAMP) AS DATE) AS fecha_apertura_atencion,
    CAST(TRY_CAST(CAST(omni_closing_encounter_date AS VARCHAR) AS TIMESTAMP) AS DATE) AS fecha_cierre_atencion
  FROM t_invoices
),
rl AS (
  SELECT
    CAST(id AS VARCHAR)                                  AS id,
    CAST(source AS VARCHAR)                              AS source,
    letter_number,
    NULLIF(CAST(id_gmail_email AS VARCHAR), '')          AS id_gmail_email,
    TRY_CAST(CAST(created_at AS VARCHAR) AS TIMESTAMP)   AS created_at
  FROM t_return_letters
),
ge AS (
  SELECT CAST(id AS VARCHAR) AS id,
         TRY_CAST(CAST(date_received AS VARCHAR) AS TIMESTAMP) AS date_received
  FROM t_gmail_emails
),
st AS (
  SELECT CAST(id AS VARCHAR) AS id, CAST(code AS VARCHAR) AS code, name,
         CAST(is_final_state AS VARCHAR) = 'true' AS es_final
  FROM t_workflow_states
),
rt AS (SELECT CAST(id AS VARCHAR) AS id, description FROM t_reason_types),
ins AS (
  SELECT CAST(id AS VARCHAR) AS id, name,
         TRY_CAST(CAST(reception_max_days AS VARCHAR) AS INTEGER) AS plazo
  FROM t_insurance_companies
),
si AS (SELECT CAST(id AS VARCHAR) AS id, name FROM t_sites),
tu AS (SELECT CAST(id AS VARCHAR) AS id, user_name, profiles FROM t_temp_users),
casos AS (
  SELECT
    ic.id_caso,
    ic.id_invoice,
    inv.invoice_number,
    inv.invoice_number_normalized,
    inv.omni_encounter,
    ic.id_return_letter,
    rl.letter_number,
    CASE rl.source WHEN 'MAIL' THEN 'Correo' WHEN 'DRIVE' THEN 'Carga manual' ELSE rl.source END AS canal_origen,
    ic.id_reason_type,
    rt.description                                         AS tipo_devolucion,
    ic.current_state_id,
    st.code                                                AS estado_codigo,
    st.name                                                AS estado_portal,
    CASE WHEN st.code LIKE '%PENDING_ASSIGNMENT' THEN 'Sin asignar'
         WHEN st.code LIKE '%PENDING'            THEN 'Pendiente'
         WHEN st.code LIKE '%IN_PROGRESS'        THEN 'En curso'
         WHEN st.code LIKE '%COMPLETED'          THEN 'Completada'
         ELSE 'Otro' END                                   AS segmento_estado,
    CASE WHEN st.code LIKE 'ADMIN%'   THEN 'Ejecutivo'
         WHEN st.code LIKE 'BUILDER%' THEN 'Armador'
         WHEN st.code LIKE 'AUDITOR%' THEN 'Auditor médico'
         ELSE 'Otro' END                                   AS rol_estado,
    ic.observation,
    CASE ic.observation WHEN 'NO_OBS' THEN 'Sin observación' WHEN 'REENTRY' THEN 'Reingreso'
                        WHEN 'DUPLICATED' THEN 'Duplicado' ELSE ic.observation END AS observacion,
    CASE WHEN ic.fuera_de_fecha THEN 'Fuera de fecha' ELSE 'Dentro de fecha' END    AS control_fecha,
    ic.reason_text,
    ic.assigned_user_id,
    tu.user_name                                           AS usuario,
    tu.profiles                                            AS perfiles_usuario,
    ic.fecha_caso,
    ic.fecha_asignacion,
    rl.created_at                                          AS fecha_recepcion_devolucion,
    ge.date_received                                       AS fecha_correo,
    ic.fecha_carta,
    ic.fecha_recepcion_factura,
    ic.origen_fecha_recepcion,
    inv.id_site,
    si.name                                                AS sede,
    inv.omni_head_quarter                                  AS sede_omni,
    inv.id_insurance_company,
    ins.name                                               AS aseguradora,
    ins.plazo                                              AS plazo_recepcion_dias,
    inv.omni_attention_type                                AS tipo_atencion,
    inv.omni_last_invoice_status                           AS estado_sap,
    inv.omni_invoice_status                                AS estado_cobranza,
    inv.monto,
    inv.monto_nc,
    CASE WHEN inv.omni_attention_type = 'HOSP'
         THEN COALESCE(inv.fecha_cierre_atencion, inv.fecha_apertura_atencion)
         ELSE inv.fecha_apertura_atencion END              AS fecha_atencion_ref,
    date_diff('day', CAST(rl.created_at AS DATE), current_date)                    AS dias_desde_recepcion_devolucion,
    CASE WHEN date_diff('day', CAST(rl.created_at AS DATE), current_date) <= 30
         THEN '<= 30 días' ELSE '> 30 días' END            AS rango_recepcion_devolucion,
    date_diff('day',
              CASE WHEN inv.omni_attention_type = 'HOSP'
                   THEN COALESCE(inv.fecha_cierre_atencion, inv.fecha_apertura_atencion)
                   ELSE inv.fecha_apertura_atencion END,
              current_date)                                AS dias_desde_atencion,
    CASE WHEN date_diff('day',
                        CASE WHEN inv.omni_attention_type = 'HOSP'
                             THEN COALESCE(inv.fecha_cierre_atencion, inv.fecha_apertura_atencion)
                             ELSE inv.fecha_apertura_atencion END,
                        current_date) <= 180
         THEN '<= 180 días' ELSE '> 180 días' END          AS rango_antiguedad_atencion
  FROM ic
  LEFT JOIN inv ON inv.id = ic.id_invoice
  LEFT JOIN rl  ON rl.id  = ic.id_return_letter
  LEFT JOIN ge  ON ge.id  = rl.id_gmail_email
  LEFT JOIN st  ON st.id  = ic.current_state_id
  LEFT JOIN rt  ON rt.id  = ic.id_reason_type
  LEFT JOIN ins ON ins.id = inv.id_insurance_company
  LEFT JOIN si  ON si.id  = inv.id_site
  LEFT JOIN tu  ON tu.id  = ic.assigned_user_id AND ic.assigned_user_id <> '0'
)
-- >>> INDICADOR
, b AS (
  SELECT date_format(date_trunc('month', fecha_recepcion_devolucion), '%Y-%m') AS mes,
         segmento_estado
  FROM casos
  WHERE tipo_devolucion = 'Administrativo'
    AND control_fecha = 'Dentro de fecha'
    -- + filtros opcionales
)
SELECT
  CASE WHEN grouping(mes) = 1 THEN 'TOTAL' ELSE mes END            AS periodo,
  count(*)                                                         AS total_dentro_de_fecha,
  count_if(segmento_estado = 'Completada')                         AS completadas,
  count_if(segmento_estado = 'En curso')                           AS en_curso,
  count_if(segmento_estado IN ('Completada', 'En curso'))          AS gestionadas_en_portal,
  round(100.0 * count_if(segmento_estado IN ('Completada', 'En curso')) / count(*), 1) AS adherencia_pct
FROM b
GROUP BY ROLLUP (mes)
ORDER BY periodo;

-- =====================================================================================
-- CONSULTA 07. Ind. 12 (total de cartas), 13 (cartas con error) e Ind. 16 (cartas procesadas)
-- Esperado: Ind. 12: 9,228 cartas | activas 8,510
--           Ind. 13: 778 con error = BEDROCK_INVOICES_LOW_CONFIDENCE 589 + BEDROCK_MAX_LIMIT_PAGES 187 + BEDROCK_EMPTY_LETTER 2
--           Ind. 16: SUCCESS 8,450 | SUCCESS con al menos un caso 8,325 (125 SUCCESS sin casos en etapa S3_UPLOAD)
-- =====================================================================================
WITH
-- cartas: una fila por carta. La aseguradora se obtiene con
-- return_letters.id_insurance_blueprint = insurance_blueprints.blueprint_id (NO con insurance_blueprints.id)
-- y de ahi el codigo de insurance_companies; si no hay blueprint, se usa return_letters.id_insurance_company.
t_return_letters AS (SELECT * FROM return_letters WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19'),
t_insurance_blueprints AS (SELECT * FROM insurance_blueprints WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19'),
t_insurance_companies AS (SELECT * FROM insurance_companies WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19'),
t_gmail_emails AS (SELECT * FROM gmail_emails WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19'),
t_invoice_cases AS (SELECT * FROM invoice_cases WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19'),
rl AS (
  SELECT
    CAST(id AS VARCHAR)                                   AS id_carta,
    CAST(source AS VARCHAR)                               AS source,
    CAST(process_stage AS VARCHAR)                        AS process_stage,
    CAST(process_status AS VARCHAR)                       AS process_status,
    NULLIF(CAST(process_error AS VARCHAR), '')            AS process_error,
    CAST(state AS VARCHAR) = 'true'                       AS carta_activa,
    TRY_CAST(CAST(created_at AS VARCHAR) AS TIMESTAMP)    AS fecha_recepcion,
    NULLIF(CAST(id_gmail_email AS VARCHAR), '')           AS id_gmail_email,
    NULLIF(CAST(id_insurance_blueprint AS VARCHAR), '')   AS id_blueprint,
    NULLIF(CAST(id_insurance_company AS VARCHAR), '')     AS id_ins_carta,
    letter_number
  FROM t_return_letters
),
bp AS (
  SELECT CAST(blueprint_id AS VARCHAR) AS blueprint_id,
         CAST(insurance_company_id AS VARCHAR) AS company_code
  FROM t_insurance_blueprints
),
ins AS (SELECT CAST(id AS VARCHAR) AS id, CAST(code AS VARCHAR) AS code, name FROM t_insurance_companies),
ge AS (
  SELECT CAST(id AS VARCHAR) AS id,
         TRY_CAST(CAST(date_received AS VARCHAR) AS TIMESTAMP) AS date_received
  FROM t_gmail_emails
),
cs AS (
  SELECT CAST(id_return_letter AS VARCHAR) AS id_carta,
         count(*) AS n_casos_total,
         count_if(CAST(status AS VARCHAR) = 'true') AS n_casos_activos
  FROM t_invoice_cases
  GROUP BY 1
),
cartas AS (
  SELECT
    rl.id_carta,
    CASE rl.source WHEN 'MAIL' THEN 'Correo' WHEN 'DRIVE' THEN 'Carga manual' ELSE rl.source END AS canal_origen,
    rl.process_stage,
    rl.process_status,
    rl.process_error,
    rl.carta_activa,
    rl.fecha_recepcion,
    ge.date_received                                        AS fecha_correo,
    rl.letter_number,
    COALESCE(ins_bp.name, ins_dir.name)                     AS aseguradora,
    COALESCE(cs.n_casos_total, 0)                           AS n_casos_total,
    COALESCE(cs.n_casos_activos, 0)                         AS n_casos_activos
  FROM rl
  LEFT JOIN bp                 ON bp.blueprint_id = rl.id_blueprint
  LEFT JOIN ins AS ins_bp      ON ins_bp.code = bp.company_code
  LEFT JOIN ins AS ins_dir     ON ins_dir.id = rl.id_ins_carta
  LEFT JOIN ge                 ON ge.id = rl.id_gmail_email
  LEFT JOIN cs                 ON cs.id_carta = rl.id_carta
)
-- >>> INDICADOR
SELECT 'Ind. 12 Total de cartas' AS indicador, 'todas' AS detalle,
       CASE WHEN grouping(canal_origen) = 1 THEN 'TOTAL' ELSE canal_origen END AS canal, count(*) AS cartas
FROM cartas GROUP BY ROLLUP (canal_origen)
UNION ALL
SELECT 'Ind. 12 Total de cartas', 'activas',
       CASE WHEN grouping(canal_origen) = 1 THEN 'TOTAL' ELSE canal_origen END, count_if(carta_activa)
FROM cartas GROUP BY ROLLUP (canal_origen)
UNION ALL
SELECT 'Ind. 13 Cartas con error', COALESCE(process_error, '(sin tipo de error)'), canal_origen, count(*)
FROM cartas WHERE process_status = 'ERROR' GROUP BY 2, 3
UNION ALL
SELECT 'Ind. 13 Cartas con error', 'TOTAL', 'TOTAL', count_if(process_status = 'ERROR')
FROM cartas
UNION ALL
SELECT 'Ind. 16 Cartas procesadas', 'SUCCESS',
       CASE WHEN grouping(canal_origen) = 1 THEN 'TOTAL' ELSE canal_origen END, count_if(process_status = 'SUCCESS')
FROM cartas GROUP BY ROLLUP (canal_origen)
UNION ALL
SELECT 'Ind. 16 Cartas procesadas', 'SUCCESS con al menos un caso',
       CASE WHEN grouping(canal_origen) = 1 THEN 'TOTAL' ELSE canal_origen END, count_if(process_status = 'SUCCESS' AND n_casos_total > 0)
FROM cartas GROUP BY ROLLUP (canal_origen)
ORDER BY 1, 2, 3;

-- =====================================================================================
-- CONSULTA 08. Ind. 14 y 15  Facturas con errores e importe (PARCIAL, por confirmar)
-- Hipotesis: factura con error = draft en ERROR cuya factura aun no existe en invoices.
-- invoice_drafts no trae monto; el importe solo existe si la factura ya esta en invoices.
-- Esperado: SOLO_ERROR sin factura en invoices 1,922 claves (1,728 numeros distintos);
--           SOLO_ERROR con factura 5,075; SOLO_ERROR sin numero de factura 54 claves (133 drafts); SOLO_SUCCESS 7,401 (1,741 sin factura + 5,660 con factura); AMBOS 2.
--           Importe disponible: S/ 13,269,135 para SOLO_ERROR con factura en invoices. Para las 1,922 sin factura no hay importe.
-- =====================================================================================
WITH
-- drafts: facturas leidas de las cartas (invoice_drafts), una fila por carta + numero de factura.
--   estado_resumen: SOLO_ERROR | SOLO_SUCCESS | AMBOS
--   existe_en_invoices: la factura (invoice_number exacto) ya esta en invoices
t_invoice_drafts AS (SELECT * FROM invoice_drafts WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19'),
t_invoices AS (SELECT * FROM invoices WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19'),
dr AS (
  SELECT
    CAST(id_return_letter AS VARCHAR)                    AS id_carta,
    NULLIF(trim(CAST(invoice_number AS VARCHAR)), '')    AS invoice_number,
    CAST(process_status AS VARCHAR)                      AS process_status
  FROM t_invoice_drafts
),
inv AS (
  SELECT CAST(invoice_number AS VARCHAR) AS invoice_number,
         max(TRY_CAST(CAST(omni_amount AS VARCHAR) AS DOUBLE)) AS monto
  FROM t_invoices
  GROUP BY 1
),
drafts AS (
  SELECT
    dr.id_carta,
    dr.invoice_number,
    count(*)                                                AS n_drafts,
    count_if(dr.process_status = 'ERROR')                   AS n_error,
    count_if(dr.process_status = 'SUCCESS')                 AS n_success,
    CASE WHEN count_if(dr.process_status = 'ERROR') > 0 AND count_if(dr.process_status = 'SUCCESS') = 0 THEN 'SOLO_ERROR'
         WHEN count_if(dr.process_status = 'SUCCESS') > 0 AND count_if(dr.process_status = 'ERROR') = 0 THEN 'SOLO_SUCCESS'
         ELSE 'AMBOS' END                                   AS estado_resumen,
    max(inv.invoice_number) IS NOT NULL                     AS existe_en_invoices,
    max(inv.monto)                                          AS monto
  FROM dr
  LEFT JOIN inv ON inv.invoice_number = dr.invoice_number
  GROUP BY dr.id_carta, dr.invoice_number
)
-- >>> INDICADOR
SELECT
  estado_resumen,
  existe_en_invoices,
  invoice_number IS NULL                   AS sin_numero_de_factura,
  count(*)                                 AS claves_carta_factura,
  count(DISTINCT invoice_number)           AS numeros_de_factura_distintos,
  round(sum(monto), 2)                     AS importe_disponible
FROM drafts
GROUP BY 1, 2, 3
ORDER BY 1, 2, 3;

-- =====================================================================================
-- CONSULTA 09. Ind. 17 y 18  Facturas procesadas e importe (HIPOTESIS)
-- Supuesto: invoices = bandeja "Facturas validadas SAP" (todas estan en OMNICHANNEL_VALIDATE / SUCCESS).
-- Esperado: 18,820 filas | 18,764 con datos Omni | importe S/ 40,228,830 (sobre las facturas con datos Omni).
-- =====================================================================================
WITH
t_invoices AS (SELECT * FROM invoices WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19')
-- >>> INDICADOR
SELECT
  count(*)                                                      AS filas_invoices,
  count(DISTINCT invoice_number_normalized)                     AS facturas_distintas,
  count_if(CAST(omni_invoice_status AS VARCHAR) <> 'NO EXISTE') AS facturas_con_datos_omni,
  round(sum(CASE WHEN CAST(omni_invoice_status AS VARCHAR) <> 'NO EXISTE'
                 THEN TRY_CAST(CAST(omni_amount AS VARCHAR) AS DOUBLE) END), 2) AS importe
FROM t_invoices;

-- =====================================================================================
-- CONSULTA 10. Proceso 2  % Cumplimiento
-- Esperado: TOTAL 2,391 / 19,819 = 12.1% | pendientes (Pendiente + En curso) 449 (S/ 900,354)
--           Administrativo 2,391 / 4,847 = 49.3% | Medico 0 completadas (el flujo medico no tiene estado final)
-- =====================================================================================
WITH
t_invoice_cases AS (SELECT * FROM invoice_cases WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19'),
t_invoices AS (SELECT * FROM invoices WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19'),
t_return_letters AS (SELECT * FROM return_letters WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19'),
t_gmail_emails AS (SELECT * FROM gmail_emails WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19'),
t_workflow_states AS (SELECT * FROM workflow_states WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19'),
t_reason_types AS (SELECT * FROM reason_types WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19'),
t_insurance_companies AS (SELECT * FROM insurance_companies WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19'),
t_sites AS (SELECT * FROM sites WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19'),
t_temp_users AS (SELECT * FROM temp_users WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19'),
ic AS (
  SELECT
    CAST(id AS VARCHAR)                                  AS id_caso,
    CAST(id_invoice AS VARCHAR)                          AS id_invoice,
    CAST(id_return_letter AS VARCHAR)                    AS id_return_letter,
    CAST(id_reason_type AS VARCHAR)                      AS id_reason_type,
    CAST(current_state_id AS VARCHAR)                    AS current_state_id,
    reason_text,
    CAST(observation AS VARCHAR)                         AS observation,
    COALESCE(NULLIF(CAST(assigned_user_id AS VARCHAR), ''), '0') AS assigned_user_id,
    TRY_CAST(CAST(created_at AS VARCHAR) AS TIMESTAMP)       AS fecha_caso,
    TRY_CAST(CAST(assignment_date AS VARCHAR) AS TIMESTAMP)  AS fecha_asignacion,
    CAST(TRY_CAST(CAST(invoice_reception_date AS VARCHAR) AS TIMESTAMP) AS DATE) AS fecha_recepcion_factura,
    NULLIF(CAST(reception_date_source AS VARCHAR), '')       AS origen_fecha_recepcion,
    CAST(TRY_CAST(CAST(iafas_letter_date AS VARCHAR) AS TIMESTAMP) AS DATE)      AS fecha_carta,
    CAST(is_out_of_date AS VARCHAR) = 'true'                 AS fuera_de_fecha
  FROM t_invoice_cases
  WHERE CAST(status AS VARCHAR) = 'true'
),
inv AS (
  SELECT
    CAST(id AS VARCHAR)                                  AS id,
    invoice_number,
    invoice_number_normalized,
    CAST(id_site AS VARCHAR)                             AS id_site,
    CAST(id_insurance_company AS VARCHAR)                AS id_insurance_company,
    TRY_CAST(CAST(omni_amount AS VARCHAR) AS DOUBLE)     AS monto,
    TRY_CAST(CAST(omni_cn_amount AS VARCHAR) AS DOUBLE)  AS monto_nc,
    NULLIF(CAST(omni_attention_type AS VARCHAR), '')     AS omni_attention_type,
    NULLIF(CAST(omni_head_quarter AS VARCHAR), '')       AS omni_head_quarter,
    omni_encounter,
    NULLIF(CAST(omni_last_invoice_status AS VARCHAR), '') AS omni_last_invoice_status,
    NULLIF(CAST(omni_invoice_status AS VARCHAR), '')     AS omni_invoice_status,
    CAST(TRY_CAST(CAST(omni_opening_encounter_date AS VARCHAR) AS TIMESTAMP) AS DATE) AS fecha_apertura_atencion,
    CAST(TRY_CAST(CAST(omni_closing_encounter_date AS VARCHAR) AS TIMESTAMP) AS DATE) AS fecha_cierre_atencion
  FROM t_invoices
),
rl AS (
  SELECT
    CAST(id AS VARCHAR)                                  AS id,
    CAST(source AS VARCHAR)                              AS source,
    letter_number,
    NULLIF(CAST(id_gmail_email AS VARCHAR), '')          AS id_gmail_email,
    TRY_CAST(CAST(created_at AS VARCHAR) AS TIMESTAMP)   AS created_at
  FROM t_return_letters
),
ge AS (
  SELECT CAST(id AS VARCHAR) AS id,
         TRY_CAST(CAST(date_received AS VARCHAR) AS TIMESTAMP) AS date_received
  FROM t_gmail_emails
),
st AS (
  SELECT CAST(id AS VARCHAR) AS id, CAST(code AS VARCHAR) AS code, name,
         CAST(is_final_state AS VARCHAR) = 'true' AS es_final
  FROM t_workflow_states
),
rt AS (SELECT CAST(id AS VARCHAR) AS id, description FROM t_reason_types),
ins AS (
  SELECT CAST(id AS VARCHAR) AS id, name,
         TRY_CAST(CAST(reception_max_days AS VARCHAR) AS INTEGER) AS plazo
  FROM t_insurance_companies
),
si AS (SELECT CAST(id AS VARCHAR) AS id, name FROM t_sites),
tu AS (SELECT CAST(id AS VARCHAR) AS id, user_name, profiles FROM t_temp_users),
casos AS (
  SELECT
    ic.id_caso,
    ic.id_invoice,
    inv.invoice_number,
    inv.invoice_number_normalized,
    inv.omni_encounter,
    ic.id_return_letter,
    rl.letter_number,
    CASE rl.source WHEN 'MAIL' THEN 'Correo' WHEN 'DRIVE' THEN 'Carga manual' ELSE rl.source END AS canal_origen,
    ic.id_reason_type,
    rt.description                                         AS tipo_devolucion,
    ic.current_state_id,
    st.code                                                AS estado_codigo,
    st.name                                                AS estado_portal,
    CASE WHEN st.code LIKE '%PENDING_ASSIGNMENT' THEN 'Sin asignar'
         WHEN st.code LIKE '%PENDING'            THEN 'Pendiente'
         WHEN st.code LIKE '%IN_PROGRESS'        THEN 'En curso'
         WHEN st.code LIKE '%COMPLETED'          THEN 'Completada'
         ELSE 'Otro' END                                   AS segmento_estado,
    CASE WHEN st.code LIKE 'ADMIN%'   THEN 'Ejecutivo'
         WHEN st.code LIKE 'BUILDER%' THEN 'Armador'
         WHEN st.code LIKE 'AUDITOR%' THEN 'Auditor médico'
         ELSE 'Otro' END                                   AS rol_estado,
    ic.observation,
    CASE ic.observation WHEN 'NO_OBS' THEN 'Sin observación' WHEN 'REENTRY' THEN 'Reingreso'
                        WHEN 'DUPLICATED' THEN 'Duplicado' ELSE ic.observation END AS observacion,
    CASE WHEN ic.fuera_de_fecha THEN 'Fuera de fecha' ELSE 'Dentro de fecha' END    AS control_fecha,
    ic.reason_text,
    ic.assigned_user_id,
    tu.user_name                                           AS usuario,
    tu.profiles                                            AS perfiles_usuario,
    ic.fecha_caso,
    ic.fecha_asignacion,
    rl.created_at                                          AS fecha_recepcion_devolucion,
    ge.date_received                                       AS fecha_correo,
    ic.fecha_carta,
    ic.fecha_recepcion_factura,
    ic.origen_fecha_recepcion,
    inv.id_site,
    si.name                                                AS sede,
    inv.omni_head_quarter                                  AS sede_omni,
    inv.id_insurance_company,
    ins.name                                               AS aseguradora,
    ins.plazo                                              AS plazo_recepcion_dias,
    inv.omni_attention_type                                AS tipo_atencion,
    inv.omni_last_invoice_status                           AS estado_sap,
    inv.omni_invoice_status                                AS estado_cobranza,
    inv.monto,
    inv.monto_nc,
    CASE WHEN inv.omni_attention_type = 'HOSP'
         THEN COALESCE(inv.fecha_cierre_atencion, inv.fecha_apertura_atencion)
         ELSE inv.fecha_apertura_atencion END              AS fecha_atencion_ref,
    date_diff('day', CAST(rl.created_at AS DATE), current_date)                    AS dias_desde_recepcion_devolucion,
    CASE WHEN date_diff('day', CAST(rl.created_at AS DATE), current_date) <= 30
         THEN '<= 30 días' ELSE '> 30 días' END            AS rango_recepcion_devolucion,
    date_diff('day',
              CASE WHEN inv.omni_attention_type = 'HOSP'
                   THEN COALESCE(inv.fecha_cierre_atencion, inv.fecha_apertura_atencion)
                   ELSE inv.fecha_apertura_atencion END,
              current_date)                                AS dias_desde_atencion,
    CASE WHEN date_diff('day',
                        CASE WHEN inv.omni_attention_type = 'HOSP'
                             THEN COALESCE(inv.fecha_cierre_atencion, inv.fecha_apertura_atencion)
                             ELSE inv.fecha_apertura_atencion END,
                        current_date) <= 180
         THEN '<= 180 días' ELSE '> 180 días' END          AS rango_antiguedad_atencion
  FROM ic
  LEFT JOIN inv ON inv.id = ic.id_invoice
  LEFT JOIN rl  ON rl.id  = ic.id_return_letter
  LEFT JOIN ge  ON ge.id  = rl.id_gmail_email
  LEFT JOIN st  ON st.id  = ic.current_state_id
  LEFT JOIN rt  ON rt.id  = ic.id_reason_type
  LEFT JOIN ins ON ins.id = inv.id_insurance_company
  LEFT JOIN si  ON si.id  = inv.id_site
  LEFT JOIN tu  ON tu.id  = ic.assigned_user_id AND ic.assigned_user_id <> '0'
)
-- >>> INDICADOR
SELECT
  CASE WHEN grouping(tipo_devolucion) = 1 THEN 'TOTAL' ELSE tipo_devolucion END AS tipo,
  count(*)                                                                   AS total_devoluciones,
  count_if(segmento_estado = 'Completada')                                   AS completadas,
  round(sum(CASE WHEN segmento_estado = 'Completada' THEN monto END), 2)     AS monto_completadas,
  count_if(segmento_estado IN ('Pendiente', 'En curso'))                     AS pendientes,
  round(sum(CASE WHEN segmento_estado IN ('Pendiente', 'En curso') THEN monto END), 2) AS monto_pendientes,
  round(100.0 * count_if(segmento_estado = 'Completada') / count(*), 1)      AS cumplimiento_pct
FROM casos
WHERE 1 = 1   -- + filtros opcionales
GROUP BY ROLLUP (tipo_devolucion)
ORDER BY tipo;

-- =====================================================================================
-- CONSULTA 11. Proceso 4, 5 y 6  Devoluciones por rol (Armador / Auditor medico / Ejecutivo)
-- El rol se deduce del prefijo del estado del caso (BUILDER_, AUDITOR_, ADMIN_).
-- Ojo: ~6,000 casos medicos antiguos estan en estados ADMIN_* (el flujo medico arranco en agosto).
-- Esperado: Ejecutivo 11,064 (8,237 sin asignar | 423 pendientes | 13 en curso | 2,391 completadas)
--           Armador 8,753 (8,740 | 6 | 7 | 0) | Auditor medico 2 (todos sin asignar)
-- =====================================================================================
WITH
t_invoice_cases AS (SELECT * FROM invoice_cases WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19'),
t_invoices AS (SELECT * FROM invoices WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19'),
t_return_letters AS (SELECT * FROM return_letters WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19'),
t_gmail_emails AS (SELECT * FROM gmail_emails WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19'),
t_workflow_states AS (SELECT * FROM workflow_states WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19'),
t_reason_types AS (SELECT * FROM reason_types WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19'),
t_insurance_companies AS (SELECT * FROM insurance_companies WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19'),
t_sites AS (SELECT * FROM sites WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19'),
t_temp_users AS (SELECT * FROM temp_users WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19'),
ic AS (
  SELECT
    CAST(id AS VARCHAR)                                  AS id_caso,
    CAST(id_invoice AS VARCHAR)                          AS id_invoice,
    CAST(id_return_letter AS VARCHAR)                    AS id_return_letter,
    CAST(id_reason_type AS VARCHAR)                      AS id_reason_type,
    CAST(current_state_id AS VARCHAR)                    AS current_state_id,
    reason_text,
    CAST(observation AS VARCHAR)                         AS observation,
    COALESCE(NULLIF(CAST(assigned_user_id AS VARCHAR), ''), '0') AS assigned_user_id,
    TRY_CAST(CAST(created_at AS VARCHAR) AS TIMESTAMP)       AS fecha_caso,
    TRY_CAST(CAST(assignment_date AS VARCHAR) AS TIMESTAMP)  AS fecha_asignacion,
    CAST(TRY_CAST(CAST(invoice_reception_date AS VARCHAR) AS TIMESTAMP) AS DATE) AS fecha_recepcion_factura,
    NULLIF(CAST(reception_date_source AS VARCHAR), '')       AS origen_fecha_recepcion,
    CAST(TRY_CAST(CAST(iafas_letter_date AS VARCHAR) AS TIMESTAMP) AS DATE)      AS fecha_carta,
    CAST(is_out_of_date AS VARCHAR) = 'true'                 AS fuera_de_fecha
  FROM t_invoice_cases
  WHERE CAST(status AS VARCHAR) = 'true'
),
inv AS (
  SELECT
    CAST(id AS VARCHAR)                                  AS id,
    invoice_number,
    invoice_number_normalized,
    CAST(id_site AS VARCHAR)                             AS id_site,
    CAST(id_insurance_company AS VARCHAR)                AS id_insurance_company,
    TRY_CAST(CAST(omni_amount AS VARCHAR) AS DOUBLE)     AS monto,
    TRY_CAST(CAST(omni_cn_amount AS VARCHAR) AS DOUBLE)  AS monto_nc,
    NULLIF(CAST(omni_attention_type AS VARCHAR), '')     AS omni_attention_type,
    NULLIF(CAST(omni_head_quarter AS VARCHAR), '')       AS omni_head_quarter,
    omni_encounter,
    NULLIF(CAST(omni_last_invoice_status AS VARCHAR), '') AS omni_last_invoice_status,
    NULLIF(CAST(omni_invoice_status AS VARCHAR), '')     AS omni_invoice_status,
    CAST(TRY_CAST(CAST(omni_opening_encounter_date AS VARCHAR) AS TIMESTAMP) AS DATE) AS fecha_apertura_atencion,
    CAST(TRY_CAST(CAST(omni_closing_encounter_date AS VARCHAR) AS TIMESTAMP) AS DATE) AS fecha_cierre_atencion
  FROM t_invoices
),
rl AS (
  SELECT
    CAST(id AS VARCHAR)                                  AS id,
    CAST(source AS VARCHAR)                              AS source,
    letter_number,
    NULLIF(CAST(id_gmail_email AS VARCHAR), '')          AS id_gmail_email,
    TRY_CAST(CAST(created_at AS VARCHAR) AS TIMESTAMP)   AS created_at
  FROM t_return_letters
),
ge AS (
  SELECT CAST(id AS VARCHAR) AS id,
         TRY_CAST(CAST(date_received AS VARCHAR) AS TIMESTAMP) AS date_received
  FROM t_gmail_emails
),
st AS (
  SELECT CAST(id AS VARCHAR) AS id, CAST(code AS VARCHAR) AS code, name,
         CAST(is_final_state AS VARCHAR) = 'true' AS es_final
  FROM t_workflow_states
),
rt AS (SELECT CAST(id AS VARCHAR) AS id, description FROM t_reason_types),
ins AS (
  SELECT CAST(id AS VARCHAR) AS id, name,
         TRY_CAST(CAST(reception_max_days AS VARCHAR) AS INTEGER) AS plazo
  FROM t_insurance_companies
),
si AS (SELECT CAST(id AS VARCHAR) AS id, name FROM t_sites),
tu AS (SELECT CAST(id AS VARCHAR) AS id, user_name, profiles FROM t_temp_users),
casos AS (
  SELECT
    ic.id_caso,
    ic.id_invoice,
    inv.invoice_number,
    inv.invoice_number_normalized,
    inv.omni_encounter,
    ic.id_return_letter,
    rl.letter_number,
    CASE rl.source WHEN 'MAIL' THEN 'Correo' WHEN 'DRIVE' THEN 'Carga manual' ELSE rl.source END AS canal_origen,
    ic.id_reason_type,
    rt.description                                         AS tipo_devolucion,
    ic.current_state_id,
    st.code                                                AS estado_codigo,
    st.name                                                AS estado_portal,
    CASE WHEN st.code LIKE '%PENDING_ASSIGNMENT' THEN 'Sin asignar'
         WHEN st.code LIKE '%PENDING'            THEN 'Pendiente'
         WHEN st.code LIKE '%IN_PROGRESS'        THEN 'En curso'
         WHEN st.code LIKE '%COMPLETED'          THEN 'Completada'
         ELSE 'Otro' END                                   AS segmento_estado,
    CASE WHEN st.code LIKE 'ADMIN%'   THEN 'Ejecutivo'
         WHEN st.code LIKE 'BUILDER%' THEN 'Armador'
         WHEN st.code LIKE 'AUDITOR%' THEN 'Auditor médico'
         ELSE 'Otro' END                                   AS rol_estado,
    ic.observation,
    CASE ic.observation WHEN 'NO_OBS' THEN 'Sin observación' WHEN 'REENTRY' THEN 'Reingreso'
                        WHEN 'DUPLICATED' THEN 'Duplicado' ELSE ic.observation END AS observacion,
    CASE WHEN ic.fuera_de_fecha THEN 'Fuera de fecha' ELSE 'Dentro de fecha' END    AS control_fecha,
    ic.reason_text,
    ic.assigned_user_id,
    tu.user_name                                           AS usuario,
    tu.profiles                                            AS perfiles_usuario,
    ic.fecha_caso,
    ic.fecha_asignacion,
    rl.created_at                                          AS fecha_recepcion_devolucion,
    ge.date_received                                       AS fecha_correo,
    ic.fecha_carta,
    ic.fecha_recepcion_factura,
    ic.origen_fecha_recepcion,
    inv.id_site,
    si.name                                                AS sede,
    inv.omni_head_quarter                                  AS sede_omni,
    inv.id_insurance_company,
    ins.name                                               AS aseguradora,
    ins.plazo                                              AS plazo_recepcion_dias,
    inv.omni_attention_type                                AS tipo_atencion,
    inv.omni_last_invoice_status                           AS estado_sap,
    inv.omni_invoice_status                                AS estado_cobranza,
    inv.monto,
    inv.monto_nc,
    CASE WHEN inv.omni_attention_type = 'HOSP'
         THEN COALESCE(inv.fecha_cierre_atencion, inv.fecha_apertura_atencion)
         ELSE inv.fecha_apertura_atencion END              AS fecha_atencion_ref,
    date_diff('day', CAST(rl.created_at AS DATE), current_date)                    AS dias_desde_recepcion_devolucion,
    CASE WHEN date_diff('day', CAST(rl.created_at AS DATE), current_date) <= 30
         THEN '<= 30 días' ELSE '> 30 días' END            AS rango_recepcion_devolucion,
    date_diff('day',
              CASE WHEN inv.omni_attention_type = 'HOSP'
                   THEN COALESCE(inv.fecha_cierre_atencion, inv.fecha_apertura_atencion)
                   ELSE inv.fecha_apertura_atencion END,
              current_date)                                AS dias_desde_atencion,
    CASE WHEN date_diff('day',
                        CASE WHEN inv.omni_attention_type = 'HOSP'
                             THEN COALESCE(inv.fecha_cierre_atencion, inv.fecha_apertura_atencion)
                             ELSE inv.fecha_apertura_atencion END,
                        current_date) <= 180
         THEN '<= 180 días' ELSE '> 180 días' END          AS rango_antiguedad_atencion
  FROM ic
  LEFT JOIN inv ON inv.id = ic.id_invoice
  LEFT JOIN rl  ON rl.id  = ic.id_return_letter
  LEFT JOIN ge  ON ge.id  = rl.id_gmail_email
  LEFT JOIN st  ON st.id  = ic.current_state_id
  LEFT JOIN rt  ON rt.id  = ic.id_reason_type
  LEFT JOIN ins ON ins.id = inv.id_insurance_company
  LEFT JOIN si  ON si.id  = inv.id_site
  LEFT JOIN tu  ON tu.id  = ic.assigned_user_id AND ic.assigned_user_id <> '0'
)
-- >>> INDICADOR
SELECT
  rol_estado,
  count(*)                                                  AS total,
  count_if(segmento_estado = 'Sin asignar')                 AS sin_asignar,
  count_if(segmento_estado = 'Pendiente')                   AS pendientes,
  count_if(segmento_estado = 'En curso')                    AS en_curso,
  count_if(segmento_estado = 'Completada')                  AS completadas,
  round(sum(monto), 2)                                      AS monto_total,
  round(sum(CASE WHEN segmento_estado = 'Sin asignar' THEN monto END), 2) AS monto_sin_asignar,
  round(sum(CASE WHEN segmento_estado = 'Pendiente'   THEN monto END), 2) AS monto_pendientes,
  round(sum(CASE WHEN segmento_estado = 'En curso'    THEN monto END), 2) AS monto_en_curso,
  round(sum(CASE WHEN segmento_estado = 'Completada'  THEN monto END), 2) AS monto_completadas
FROM casos
WHERE 1 = 1   -- + filtros opcionales
GROUP BY rol_estado
ORDER BY total DESC;

-- =====================================================================================
-- CONSULTA 12. Proceso 3 y 7  Promedio de duracion de devoluciones (ultimos 6 meses)
-- Solo casos completados. Dias = fecha de completado - fecha de recepcion de la devolucion (llegada de la carta).
-- Se incluyen otras dos referencias para comparar.
-- Esperado: TOTAL 2,392 casos completados | desde la carta 7.0 dias (mediana 4.0, max 86.3) | desde la creacion del caso 6.7 | desde la asignacion 3.4.
--           Casos completados por mes: ago 191 | sep 795 | oct 953 | nov (parcial) 453 (un caso se completo dos veces; se toma la ultima).
-- Para un periodo puntual, cambia el filtro sobre e.ts_completado.
-- =====================================================================================
WITH
t_invoice_cases AS (SELECT * FROM invoice_cases WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19'),
t_invoices AS (SELECT * FROM invoices WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19'),
t_return_letters AS (SELECT * FROM return_letters WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19'),
t_gmail_emails AS (SELECT * FROM gmail_emails WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19'),
t_workflow_states AS (SELECT * FROM workflow_states WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19'),
t_reason_types AS (SELECT * FROM reason_types WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19'),
t_insurance_companies AS (SELECT * FROM insurance_companies WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19'),
t_sites AS (SELECT * FROM sites WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19'),
t_temp_users AS (SELECT * FROM temp_users WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19'),
ic AS (
  SELECT
    CAST(id AS VARCHAR)                                  AS id_caso,
    CAST(id_invoice AS VARCHAR)                          AS id_invoice,
    CAST(id_return_letter AS VARCHAR)                    AS id_return_letter,
    CAST(id_reason_type AS VARCHAR)                      AS id_reason_type,
    CAST(current_state_id AS VARCHAR)                    AS current_state_id,
    reason_text,
    CAST(observation AS VARCHAR)                         AS observation,
    COALESCE(NULLIF(CAST(assigned_user_id AS VARCHAR), ''), '0') AS assigned_user_id,
    TRY_CAST(CAST(created_at AS VARCHAR) AS TIMESTAMP)       AS fecha_caso,
    TRY_CAST(CAST(assignment_date AS VARCHAR) AS TIMESTAMP)  AS fecha_asignacion,
    CAST(TRY_CAST(CAST(invoice_reception_date AS VARCHAR) AS TIMESTAMP) AS DATE) AS fecha_recepcion_factura,
    NULLIF(CAST(reception_date_source AS VARCHAR), '')       AS origen_fecha_recepcion,
    CAST(TRY_CAST(CAST(iafas_letter_date AS VARCHAR) AS TIMESTAMP) AS DATE)      AS fecha_carta,
    CAST(is_out_of_date AS VARCHAR) = 'true'                 AS fuera_de_fecha
  FROM t_invoice_cases
  WHERE CAST(status AS VARCHAR) = 'true'
),
inv AS (
  SELECT
    CAST(id AS VARCHAR)                                  AS id,
    invoice_number,
    invoice_number_normalized,
    CAST(id_site AS VARCHAR)                             AS id_site,
    CAST(id_insurance_company AS VARCHAR)                AS id_insurance_company,
    TRY_CAST(CAST(omni_amount AS VARCHAR) AS DOUBLE)     AS monto,
    TRY_CAST(CAST(omni_cn_amount AS VARCHAR) AS DOUBLE)  AS monto_nc,
    NULLIF(CAST(omni_attention_type AS VARCHAR), '')     AS omni_attention_type,
    NULLIF(CAST(omni_head_quarter AS VARCHAR), '')       AS omni_head_quarter,
    omni_encounter,
    NULLIF(CAST(omni_last_invoice_status AS VARCHAR), '') AS omni_last_invoice_status,
    NULLIF(CAST(omni_invoice_status AS VARCHAR), '')     AS omni_invoice_status,
    CAST(TRY_CAST(CAST(omni_opening_encounter_date AS VARCHAR) AS TIMESTAMP) AS DATE) AS fecha_apertura_atencion,
    CAST(TRY_CAST(CAST(omni_closing_encounter_date AS VARCHAR) AS TIMESTAMP) AS DATE) AS fecha_cierre_atencion
  FROM t_invoices
),
rl AS (
  SELECT
    CAST(id AS VARCHAR)                                  AS id,
    CAST(source AS VARCHAR)                              AS source,
    letter_number,
    NULLIF(CAST(id_gmail_email AS VARCHAR), '')          AS id_gmail_email,
    TRY_CAST(CAST(created_at AS VARCHAR) AS TIMESTAMP)   AS created_at
  FROM t_return_letters
),
ge AS (
  SELECT CAST(id AS VARCHAR) AS id,
         TRY_CAST(CAST(date_received AS VARCHAR) AS TIMESTAMP) AS date_received
  FROM t_gmail_emails
),
st AS (
  SELECT CAST(id AS VARCHAR) AS id, CAST(code AS VARCHAR) AS code, name,
         CAST(is_final_state AS VARCHAR) = 'true' AS es_final
  FROM t_workflow_states
),
rt AS (SELECT CAST(id AS VARCHAR) AS id, description FROM t_reason_types),
ins AS (
  SELECT CAST(id AS VARCHAR) AS id, name,
         TRY_CAST(CAST(reception_max_days AS VARCHAR) AS INTEGER) AS plazo
  FROM t_insurance_companies
),
si AS (SELECT CAST(id AS VARCHAR) AS id, name FROM t_sites),
tu AS (SELECT CAST(id AS VARCHAR) AS id, user_name, profiles FROM t_temp_users),
casos AS (
  SELECT
    ic.id_caso,
    ic.id_invoice,
    inv.invoice_number,
    inv.invoice_number_normalized,
    inv.omni_encounter,
    ic.id_return_letter,
    rl.letter_number,
    CASE rl.source WHEN 'MAIL' THEN 'Correo' WHEN 'DRIVE' THEN 'Carga manual' ELSE rl.source END AS canal_origen,
    ic.id_reason_type,
    rt.description                                         AS tipo_devolucion,
    ic.current_state_id,
    st.code                                                AS estado_codigo,
    st.name                                                AS estado_portal,
    CASE WHEN st.code LIKE '%PENDING_ASSIGNMENT' THEN 'Sin asignar'
         WHEN st.code LIKE '%PENDING'            THEN 'Pendiente'
         WHEN st.code LIKE '%IN_PROGRESS'        THEN 'En curso'
         WHEN st.code LIKE '%COMPLETED'          THEN 'Completada'
         ELSE 'Otro' END                                   AS segmento_estado,
    CASE WHEN st.code LIKE 'ADMIN%'   THEN 'Ejecutivo'
         WHEN st.code LIKE 'BUILDER%' THEN 'Armador'
         WHEN st.code LIKE 'AUDITOR%' THEN 'Auditor médico'
         ELSE 'Otro' END                                   AS rol_estado,
    ic.observation,
    CASE ic.observation WHEN 'NO_OBS' THEN 'Sin observación' WHEN 'REENTRY' THEN 'Reingreso'
                        WHEN 'DUPLICATED' THEN 'Duplicado' ELSE ic.observation END AS observacion,
    CASE WHEN ic.fuera_de_fecha THEN 'Fuera de fecha' ELSE 'Dentro de fecha' END    AS control_fecha,
    ic.reason_text,
    ic.assigned_user_id,
    tu.user_name                                           AS usuario,
    tu.profiles                                            AS perfiles_usuario,
    ic.fecha_caso,
    ic.fecha_asignacion,
    rl.created_at                                          AS fecha_recepcion_devolucion,
    ge.date_received                                       AS fecha_correo,
    ic.fecha_carta,
    ic.fecha_recepcion_factura,
    ic.origen_fecha_recepcion,
    inv.id_site,
    si.name                                                AS sede,
    inv.omni_head_quarter                                  AS sede_omni,
    inv.id_insurance_company,
    ins.name                                               AS aseguradora,
    ins.plazo                                              AS plazo_recepcion_dias,
    inv.omni_attention_type                                AS tipo_atencion,
    inv.omni_last_invoice_status                           AS estado_sap,
    inv.omni_invoice_status                                AS estado_cobranza,
    inv.monto,
    inv.monto_nc,
    CASE WHEN inv.omni_attention_type = 'HOSP'
         THEN COALESCE(inv.fecha_cierre_atencion, inv.fecha_apertura_atencion)
         ELSE inv.fecha_apertura_atencion END              AS fecha_atencion_ref,
    date_diff('day', CAST(rl.created_at AS DATE), current_date)                    AS dias_desde_recepcion_devolucion,
    CASE WHEN date_diff('day', CAST(rl.created_at AS DATE), current_date) <= 30
         THEN '<= 30 días' ELSE '> 30 días' END            AS rango_recepcion_devolucion,
    date_diff('day',
              CASE WHEN inv.omni_attention_type = 'HOSP'
                   THEN COALESCE(inv.fecha_cierre_atencion, inv.fecha_apertura_atencion)
                   ELSE inv.fecha_apertura_atencion END,
              current_date)                                AS dias_desde_atencion,
    CASE WHEN date_diff('day',
                        CASE WHEN inv.omni_attention_type = 'HOSP'
                             THEN COALESCE(inv.fecha_cierre_atencion, inv.fecha_apertura_atencion)
                             ELSE inv.fecha_apertura_atencion END,
                        current_date) <= 180
         THEN '<= 180 días' ELSE '> 180 días' END          AS rango_antiguedad_atencion
  FROM ic
  LEFT JOIN inv ON inv.id = ic.id_invoice
  LEFT JOIN rl  ON rl.id  = ic.id_return_letter
  LEFT JOIN ge  ON ge.id  = rl.id_gmail_email
  LEFT JOIN st  ON st.id  = ic.current_state_id
  LEFT JOIN rt  ON rt.id  = ic.id_reason_type
  LEFT JOIN ins ON ins.id = inv.id_insurance_company
  LEFT JOIN si  ON si.id  = inv.id_site
  LEFT JOIN tu  ON tu.id  = ic.assigned_user_id AND ic.assigned_user_id <> '0'
),
-- eventos: fechas clave por caso a partir de case_history
--   ts_asignado   = primera vez que el caso pasa a *_PENDING (asignacion)
--   ts_inicio     = primera vez que pasa a *_IN_PROGRESS
--   ts_completado = ultima vez que llega a un estado final
t_case_history AS (SELECT * FROM case_history WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19'),
ch AS (
  SELECT
    CAST(id_invoice_case AS VARCHAR)                       AS id_caso,
    CAST(to_state_id AS VARCHAR)                           AS to_state_id,
    lower(CAST(performed_by_user AS VARCHAR))              AS usuario,
    TRY_CAST(CAST("timestamp" AS VARCHAR) AS TIMESTAMP)    AS ts
  FROM t_case_history
),
eventos AS (
  SELECT
    ch.id_caso,
    min(CASE WHEN st.code LIKE '%PENDING' AND st.code NOT LIKE '%PENDING_ASSIGNMENT' THEN ch.ts END) AS ts_asignado,
    min(CASE WHEN st.code LIKE '%IN_PROGRESS' THEN ch.ts END)                                          AS ts_inicio,
    max(CASE WHEN st.es_final THEN ch.ts END)                                                          AS ts_completado,
    max_by(ch.usuario, ch.ts) FILTER (WHERE st.es_final)                                               AS usuario_completo,
    count(*)                                                                                           AS n_eventos
  FROM ch
  JOIN st ON st.id = ch.to_state_id
  GROUP BY ch.id_caso
)
-- >>> INDICADOR
, d AS (
  SELECT
    date_format(date_trunc('month', e.ts_completado), '%Y-%m')                                        AS mes_completado,
    date_diff('second', c.fecha_recepcion_devolucion, e.ts_completado) / 86400.0                      AS dias_carta,
    date_diff('second', c.fecha_caso, e.ts_completado) / 86400.0                                      AS dias_caso,
    date_diff('second', COALESCE(e.ts_asignado, c.fecha_asignacion), e.ts_completado) / 86400.0       AS dias_asignacion
  FROM casos c
  JOIN eventos e ON e.id_caso = c.id_caso
  WHERE e.ts_completado IS NOT NULL
    AND e.ts_completado >= date_add('month', -6, CAST(date_trunc('month', current_date) AS TIMESTAMP))
    -- + filtros opcionales (prefija las columnas con c.)
)
SELECT
  CASE WHEN grouping(mes_completado) = 1 THEN 'TOTAL' ELSE mes_completado END AS mes_completado,
  count(*)                              AS casos_completados,
  round(avg(dias_carta), 1)             AS dias_desde_carta,
  round(avg(dias_caso), 1)              AS dias_desde_creacion_caso,
  round(avg(dias_asignacion), 1)        AS dias_desde_asignacion,
  round(approx_percentile(dias_carta, 0.5), 1) AS mediana_dias_desde_carta,
  round(max(dias_carta), 1)             AS max_dias_desde_carta
FROM d
GROUP BY ROLLUP (mes_completado)
ORDER BY 1;

-- =====================================================================================
-- CONSULTA 13. Proceso 8  Evolucion de casos abiertos (ultimos 6 meses)
-- Caso abierto a fin de mes = creado antes del corte y no completado antes del corte.
-- Segmento al corte: En curso si inicio antes del corte; Pendiente si se asigno antes; si no, Sin asignar.
-- Reconstruido con case_history. Limitaciones: solo casos hoy activos; 176 casos tienen un estado actual
-- distinto del ultimo evento del historial, por lo que los meses antiguos son aproximados.
-- Resultado de referencia: jun 6,505 | jul 7,154 | ago 9,497 | sep 12,826 | oct 15,596 | nov 17,427 abiertos.
-- El ultimo mes deberia parecerse al estado actual (17,428 abiertos = Sin asignar 16,979 + Pendiente 429 + En curso 20).
-- Los abiertos coinciden, pero el segmento difiere (nov: en curso 35 y pendientes 590 vs 20 y 429 reales)
-- porque hay casos que regresaron a "pendiente de asignar" sin evento en el historial (los 176 casos).
-- =====================================================================================
WITH
t_invoice_cases AS (SELECT * FROM invoice_cases WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19'),
t_invoices AS (SELECT * FROM invoices WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19'),
t_return_letters AS (SELECT * FROM return_letters WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19'),
t_gmail_emails AS (SELECT * FROM gmail_emails WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19'),
t_workflow_states AS (SELECT * FROM workflow_states WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19'),
t_reason_types AS (SELECT * FROM reason_types WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19'),
t_insurance_companies AS (SELECT * FROM insurance_companies WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19'),
t_sites AS (SELECT * FROM sites WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19'),
t_temp_users AS (SELECT * FROM temp_users WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19'),
ic AS (
  SELECT
    CAST(id AS VARCHAR)                                  AS id_caso,
    CAST(id_invoice AS VARCHAR)                          AS id_invoice,
    CAST(id_return_letter AS VARCHAR)                    AS id_return_letter,
    CAST(id_reason_type AS VARCHAR)                      AS id_reason_type,
    CAST(current_state_id AS VARCHAR)                    AS current_state_id,
    reason_text,
    CAST(observation AS VARCHAR)                         AS observation,
    COALESCE(NULLIF(CAST(assigned_user_id AS VARCHAR), ''), '0') AS assigned_user_id,
    TRY_CAST(CAST(created_at AS VARCHAR) AS TIMESTAMP)       AS fecha_caso,
    TRY_CAST(CAST(assignment_date AS VARCHAR) AS TIMESTAMP)  AS fecha_asignacion,
    CAST(TRY_CAST(CAST(invoice_reception_date AS VARCHAR) AS TIMESTAMP) AS DATE) AS fecha_recepcion_factura,
    NULLIF(CAST(reception_date_source AS VARCHAR), '')       AS origen_fecha_recepcion,
    CAST(TRY_CAST(CAST(iafas_letter_date AS VARCHAR) AS TIMESTAMP) AS DATE)      AS fecha_carta,
    CAST(is_out_of_date AS VARCHAR) = 'true'                 AS fuera_de_fecha
  FROM t_invoice_cases
  WHERE CAST(status AS VARCHAR) = 'true'
),
inv AS (
  SELECT
    CAST(id AS VARCHAR)                                  AS id,
    invoice_number,
    invoice_number_normalized,
    CAST(id_site AS VARCHAR)                             AS id_site,
    CAST(id_insurance_company AS VARCHAR)                AS id_insurance_company,
    TRY_CAST(CAST(omni_amount AS VARCHAR) AS DOUBLE)     AS monto,
    TRY_CAST(CAST(omni_cn_amount AS VARCHAR) AS DOUBLE)  AS monto_nc,
    NULLIF(CAST(omni_attention_type AS VARCHAR), '')     AS omni_attention_type,
    NULLIF(CAST(omni_head_quarter AS VARCHAR), '')       AS omni_head_quarter,
    omni_encounter,
    NULLIF(CAST(omni_last_invoice_status AS VARCHAR), '') AS omni_last_invoice_status,
    NULLIF(CAST(omni_invoice_status AS VARCHAR), '')     AS omni_invoice_status,
    CAST(TRY_CAST(CAST(omni_opening_encounter_date AS VARCHAR) AS TIMESTAMP) AS DATE) AS fecha_apertura_atencion,
    CAST(TRY_CAST(CAST(omni_closing_encounter_date AS VARCHAR) AS TIMESTAMP) AS DATE) AS fecha_cierre_atencion
  FROM t_invoices
),
rl AS (
  SELECT
    CAST(id AS VARCHAR)                                  AS id,
    CAST(source AS VARCHAR)                              AS source,
    letter_number,
    NULLIF(CAST(id_gmail_email AS VARCHAR), '')          AS id_gmail_email,
    TRY_CAST(CAST(created_at AS VARCHAR) AS TIMESTAMP)   AS created_at
  FROM t_return_letters
),
ge AS (
  SELECT CAST(id AS VARCHAR) AS id,
         TRY_CAST(CAST(date_received AS VARCHAR) AS TIMESTAMP) AS date_received
  FROM t_gmail_emails
),
st AS (
  SELECT CAST(id AS VARCHAR) AS id, CAST(code AS VARCHAR) AS code, name,
         CAST(is_final_state AS VARCHAR) = 'true' AS es_final
  FROM t_workflow_states
),
rt AS (SELECT CAST(id AS VARCHAR) AS id, description FROM t_reason_types),
ins AS (
  SELECT CAST(id AS VARCHAR) AS id, name,
         TRY_CAST(CAST(reception_max_days AS VARCHAR) AS INTEGER) AS plazo
  FROM t_insurance_companies
),
si AS (SELECT CAST(id AS VARCHAR) AS id, name FROM t_sites),
tu AS (SELECT CAST(id AS VARCHAR) AS id, user_name, profiles FROM t_temp_users),
casos AS (
  SELECT
    ic.id_caso,
    ic.id_invoice,
    inv.invoice_number,
    inv.invoice_number_normalized,
    inv.omni_encounter,
    ic.id_return_letter,
    rl.letter_number,
    CASE rl.source WHEN 'MAIL' THEN 'Correo' WHEN 'DRIVE' THEN 'Carga manual' ELSE rl.source END AS canal_origen,
    ic.id_reason_type,
    rt.description                                         AS tipo_devolucion,
    ic.current_state_id,
    st.code                                                AS estado_codigo,
    st.name                                                AS estado_portal,
    CASE WHEN st.code LIKE '%PENDING_ASSIGNMENT' THEN 'Sin asignar'
         WHEN st.code LIKE '%PENDING'            THEN 'Pendiente'
         WHEN st.code LIKE '%IN_PROGRESS'        THEN 'En curso'
         WHEN st.code LIKE '%COMPLETED'          THEN 'Completada'
         ELSE 'Otro' END                                   AS segmento_estado,
    CASE WHEN st.code LIKE 'ADMIN%'   THEN 'Ejecutivo'
         WHEN st.code LIKE 'BUILDER%' THEN 'Armador'
         WHEN st.code LIKE 'AUDITOR%' THEN 'Auditor médico'
         ELSE 'Otro' END                                   AS rol_estado,
    ic.observation,
    CASE ic.observation WHEN 'NO_OBS' THEN 'Sin observación' WHEN 'REENTRY' THEN 'Reingreso'
                        WHEN 'DUPLICATED' THEN 'Duplicado' ELSE ic.observation END AS observacion,
    CASE WHEN ic.fuera_de_fecha THEN 'Fuera de fecha' ELSE 'Dentro de fecha' END    AS control_fecha,
    ic.reason_text,
    ic.assigned_user_id,
    tu.user_name                                           AS usuario,
    tu.profiles                                            AS perfiles_usuario,
    ic.fecha_caso,
    ic.fecha_asignacion,
    rl.created_at                                          AS fecha_recepcion_devolucion,
    ge.date_received                                       AS fecha_correo,
    ic.fecha_carta,
    ic.fecha_recepcion_factura,
    ic.origen_fecha_recepcion,
    inv.id_site,
    si.name                                                AS sede,
    inv.omni_head_quarter                                  AS sede_omni,
    inv.id_insurance_company,
    ins.name                                               AS aseguradora,
    ins.plazo                                              AS plazo_recepcion_dias,
    inv.omni_attention_type                                AS tipo_atencion,
    inv.omni_last_invoice_status                           AS estado_sap,
    inv.omni_invoice_status                                AS estado_cobranza,
    inv.monto,
    inv.monto_nc,
    CASE WHEN inv.omni_attention_type = 'HOSP'
         THEN COALESCE(inv.fecha_cierre_atencion, inv.fecha_apertura_atencion)
         ELSE inv.fecha_apertura_atencion END              AS fecha_atencion_ref,
    date_diff('day', CAST(rl.created_at AS DATE), current_date)                    AS dias_desde_recepcion_devolucion,
    CASE WHEN date_diff('day', CAST(rl.created_at AS DATE), current_date) <= 30
         THEN '<= 30 días' ELSE '> 30 días' END            AS rango_recepcion_devolucion,
    date_diff('day',
              CASE WHEN inv.omni_attention_type = 'HOSP'
                   THEN COALESCE(inv.fecha_cierre_atencion, inv.fecha_apertura_atencion)
                   ELSE inv.fecha_apertura_atencion END,
              current_date)                                AS dias_desde_atencion,
    CASE WHEN date_diff('day',
                        CASE WHEN inv.omni_attention_type = 'HOSP'
                             THEN COALESCE(inv.fecha_cierre_atencion, inv.fecha_apertura_atencion)
                             ELSE inv.fecha_apertura_atencion END,
                        current_date) <= 180
         THEN '<= 180 días' ELSE '> 180 días' END          AS rango_antiguedad_atencion
  FROM ic
  LEFT JOIN inv ON inv.id = ic.id_invoice
  LEFT JOIN rl  ON rl.id  = ic.id_return_letter
  LEFT JOIN ge  ON ge.id  = rl.id_gmail_email
  LEFT JOIN st  ON st.id  = ic.current_state_id
  LEFT JOIN rt  ON rt.id  = ic.id_reason_type
  LEFT JOIN ins ON ins.id = inv.id_insurance_company
  LEFT JOIN si  ON si.id  = inv.id_site
  LEFT JOIN tu  ON tu.id  = ic.assigned_user_id AND ic.assigned_user_id <> '0'
),
-- eventos: fechas clave por caso a partir de case_history
--   ts_asignado   = primera vez que el caso pasa a *_PENDING (asignacion)
--   ts_inicio     = primera vez que pasa a *_IN_PROGRESS
--   ts_completado = ultima vez que llega a un estado final
t_case_history AS (SELECT * FROM case_history WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19'),
ch AS (
  SELECT
    CAST(id_invoice_case AS VARCHAR)                       AS id_caso,
    CAST(to_state_id AS VARCHAR)                           AS to_state_id,
    lower(CAST(performed_by_user AS VARCHAR))              AS usuario,
    TRY_CAST(CAST("timestamp" AS VARCHAR) AS TIMESTAMP)    AS ts
  FROM t_case_history
),
eventos AS (
  SELECT
    ch.id_caso,
    min(CASE WHEN st.code LIKE '%PENDING' AND st.code NOT LIKE '%PENDING_ASSIGNMENT' THEN ch.ts END) AS ts_asignado,
    min(CASE WHEN st.code LIKE '%IN_PROGRESS' THEN ch.ts END)                                          AS ts_inicio,
    max(CASE WHEN st.es_final THEN ch.ts END)                                                          AS ts_completado,
    max_by(ch.usuario, ch.ts) FILTER (WHERE st.es_final)                                               AS usuario_completo,
    count(*)                                                                                           AS n_eventos
  FROM ch
  JOIN st ON st.id = ch.to_state_id
  GROUP BY ch.id_caso
)
-- >>> INDICADOR
, meses AS (
  SELECT CAST(date_add('month', -n, date_trunc('month', current_date)) AS TIMESTAMP)     AS mes_inicio,
         CAST(date_add('month', 1 - n, date_trunc('month', current_date)) AS TIMESTAMP)  AS corte
  FROM UNNEST(sequence(0, 5)) AS t(n)
)
SELECT
  date_format(m.mes_inicio, '%Y-%m')                                                       AS mes,
  count(*)                                                                                  AS casos_abiertos,
  count_if(e.ts_inicio IS NOT NULL AND e.ts_inicio < m.corte)                               AS en_curso,
  count_if(NOT (e.ts_inicio IS NOT NULL AND e.ts_inicio < m.corte)
           AND e.ts_asignado IS NOT NULL AND e.ts_asignado < m.corte)                       AS pendientes,
  count_if(NOT (e.ts_inicio IS NOT NULL AND e.ts_inicio < m.corte)
           AND NOT (e.ts_asignado IS NOT NULL AND e.ts_asignado < m.corte))                 AS sin_asignar
FROM meses m
CROSS JOIN casos c
LEFT JOIN eventos e ON e.id_caso = c.id_caso
WHERE c.fecha_caso < m.corte
  AND (e.ts_completado IS NULL OR e.ts_completado >= m.corte)
GROUP BY m.mes_inicio
ORDER BY m.mes_inicio;

-- =====================================================================================
-- CONSULTA 14. Detalle: devoluciones por ejecutivo (con filtros)
-- Asignadas = casos con assigned_user_id distinto de 0 (estado actual). Productividad = completadas / asignadas.
-- Avance = (en curso + completadas) / asignadas. Se usa user_name; los nombres completos estan en temp_users
-- (no se incluyen aqui por privacidad).
-- =====================================================================================
WITH
t_invoice_cases AS (SELECT * FROM invoice_cases WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19'),
t_invoices AS (SELECT * FROM invoices WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19'),
t_return_letters AS (SELECT * FROM return_letters WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19'),
t_gmail_emails AS (SELECT * FROM gmail_emails WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19'),
t_workflow_states AS (SELECT * FROM workflow_states WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19'),
t_reason_types AS (SELECT * FROM reason_types WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19'),
t_insurance_companies AS (SELECT * FROM insurance_companies WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19'),
t_sites AS (SELECT * FROM sites WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19'),
t_temp_users AS (SELECT * FROM temp_users WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19'),
ic AS (
  SELECT
    CAST(id AS VARCHAR)                                  AS id_caso,
    CAST(id_invoice AS VARCHAR)                          AS id_invoice,
    CAST(id_return_letter AS VARCHAR)                    AS id_return_letter,
    CAST(id_reason_type AS VARCHAR)                      AS id_reason_type,
    CAST(current_state_id AS VARCHAR)                    AS current_state_id,
    reason_text,
    CAST(observation AS VARCHAR)                         AS observation,
    COALESCE(NULLIF(CAST(assigned_user_id AS VARCHAR), ''), '0') AS assigned_user_id,
    TRY_CAST(CAST(created_at AS VARCHAR) AS TIMESTAMP)       AS fecha_caso,
    TRY_CAST(CAST(assignment_date AS VARCHAR) AS TIMESTAMP)  AS fecha_asignacion,
    CAST(TRY_CAST(CAST(invoice_reception_date AS VARCHAR) AS TIMESTAMP) AS DATE) AS fecha_recepcion_factura,
    NULLIF(CAST(reception_date_source AS VARCHAR), '')       AS origen_fecha_recepcion,
    CAST(TRY_CAST(CAST(iafas_letter_date AS VARCHAR) AS TIMESTAMP) AS DATE)      AS fecha_carta,
    CAST(is_out_of_date AS VARCHAR) = 'true'                 AS fuera_de_fecha
  FROM t_invoice_cases
  WHERE CAST(status AS VARCHAR) = 'true'
),
inv AS (
  SELECT
    CAST(id AS VARCHAR)                                  AS id,
    invoice_number,
    invoice_number_normalized,
    CAST(id_site AS VARCHAR)                             AS id_site,
    CAST(id_insurance_company AS VARCHAR)                AS id_insurance_company,
    TRY_CAST(CAST(omni_amount AS VARCHAR) AS DOUBLE)     AS monto,
    TRY_CAST(CAST(omni_cn_amount AS VARCHAR) AS DOUBLE)  AS monto_nc,
    NULLIF(CAST(omni_attention_type AS VARCHAR), '')     AS omni_attention_type,
    NULLIF(CAST(omni_head_quarter AS VARCHAR), '')       AS omni_head_quarter,
    omni_encounter,
    NULLIF(CAST(omni_last_invoice_status AS VARCHAR), '') AS omni_last_invoice_status,
    NULLIF(CAST(omni_invoice_status AS VARCHAR), '')     AS omni_invoice_status,
    CAST(TRY_CAST(CAST(omni_opening_encounter_date AS VARCHAR) AS TIMESTAMP) AS DATE) AS fecha_apertura_atencion,
    CAST(TRY_CAST(CAST(omni_closing_encounter_date AS VARCHAR) AS TIMESTAMP) AS DATE) AS fecha_cierre_atencion
  FROM t_invoices
),
rl AS (
  SELECT
    CAST(id AS VARCHAR)                                  AS id,
    CAST(source AS VARCHAR)                              AS source,
    letter_number,
    NULLIF(CAST(id_gmail_email AS VARCHAR), '')          AS id_gmail_email,
    TRY_CAST(CAST(created_at AS VARCHAR) AS TIMESTAMP)   AS created_at
  FROM t_return_letters
),
ge AS (
  SELECT CAST(id AS VARCHAR) AS id,
         TRY_CAST(CAST(date_received AS VARCHAR) AS TIMESTAMP) AS date_received
  FROM t_gmail_emails
),
st AS (
  SELECT CAST(id AS VARCHAR) AS id, CAST(code AS VARCHAR) AS code, name,
         CAST(is_final_state AS VARCHAR) = 'true' AS es_final
  FROM t_workflow_states
),
rt AS (SELECT CAST(id AS VARCHAR) AS id, description FROM t_reason_types),
ins AS (
  SELECT CAST(id AS VARCHAR) AS id, name,
         TRY_CAST(CAST(reception_max_days AS VARCHAR) AS INTEGER) AS plazo
  FROM t_insurance_companies
),
si AS (SELECT CAST(id AS VARCHAR) AS id, name FROM t_sites),
tu AS (SELECT CAST(id AS VARCHAR) AS id, user_name, profiles FROM t_temp_users),
casos AS (
  SELECT
    ic.id_caso,
    ic.id_invoice,
    inv.invoice_number,
    inv.invoice_number_normalized,
    inv.omni_encounter,
    ic.id_return_letter,
    rl.letter_number,
    CASE rl.source WHEN 'MAIL' THEN 'Correo' WHEN 'DRIVE' THEN 'Carga manual' ELSE rl.source END AS canal_origen,
    ic.id_reason_type,
    rt.description                                         AS tipo_devolucion,
    ic.current_state_id,
    st.code                                                AS estado_codigo,
    st.name                                                AS estado_portal,
    CASE WHEN st.code LIKE '%PENDING_ASSIGNMENT' THEN 'Sin asignar'
         WHEN st.code LIKE '%PENDING'            THEN 'Pendiente'
         WHEN st.code LIKE '%IN_PROGRESS'        THEN 'En curso'
         WHEN st.code LIKE '%COMPLETED'          THEN 'Completada'
         ELSE 'Otro' END                                   AS segmento_estado,
    CASE WHEN st.code LIKE 'ADMIN%'   THEN 'Ejecutivo'
         WHEN st.code LIKE 'BUILDER%' THEN 'Armador'
         WHEN st.code LIKE 'AUDITOR%' THEN 'Auditor médico'
         ELSE 'Otro' END                                   AS rol_estado,
    ic.observation,
    CASE ic.observation WHEN 'NO_OBS' THEN 'Sin observación' WHEN 'REENTRY' THEN 'Reingreso'
                        WHEN 'DUPLICATED' THEN 'Duplicado' ELSE ic.observation END AS observacion,
    CASE WHEN ic.fuera_de_fecha THEN 'Fuera de fecha' ELSE 'Dentro de fecha' END    AS control_fecha,
    ic.reason_text,
    ic.assigned_user_id,
    tu.user_name                                           AS usuario,
    tu.profiles                                            AS perfiles_usuario,
    ic.fecha_caso,
    ic.fecha_asignacion,
    rl.created_at                                          AS fecha_recepcion_devolucion,
    ge.date_received                                       AS fecha_correo,
    ic.fecha_carta,
    ic.fecha_recepcion_factura,
    ic.origen_fecha_recepcion,
    inv.id_site,
    si.name                                                AS sede,
    inv.omni_head_quarter                                  AS sede_omni,
    inv.id_insurance_company,
    ins.name                                               AS aseguradora,
    ins.plazo                                              AS plazo_recepcion_dias,
    inv.omni_attention_type                                AS tipo_atencion,
    inv.omni_last_invoice_status                           AS estado_sap,
    inv.omni_invoice_status                                AS estado_cobranza,
    inv.monto,
    inv.monto_nc,
    CASE WHEN inv.omni_attention_type = 'HOSP'
         THEN COALESCE(inv.fecha_cierre_atencion, inv.fecha_apertura_atencion)
         ELSE inv.fecha_apertura_atencion END              AS fecha_atencion_ref,
    date_diff('day', CAST(rl.created_at AS DATE), current_date)                    AS dias_desde_recepcion_devolucion,
    CASE WHEN date_diff('day', CAST(rl.created_at AS DATE), current_date) <= 30
         THEN '<= 30 días' ELSE '> 30 días' END            AS rango_recepcion_devolucion,
    date_diff('day',
              CASE WHEN inv.omni_attention_type = 'HOSP'
                   THEN COALESCE(inv.fecha_cierre_atencion, inv.fecha_apertura_atencion)
                   ELSE inv.fecha_apertura_atencion END,
              current_date)                                AS dias_desde_atencion,
    CASE WHEN date_diff('day',
                        CASE WHEN inv.omni_attention_type = 'HOSP'
                             THEN COALESCE(inv.fecha_cierre_atencion, inv.fecha_apertura_atencion)
                             ELSE inv.fecha_apertura_atencion END,
                        current_date) <= 180
         THEN '<= 180 días' ELSE '> 180 días' END          AS rango_antiguedad_atencion
  FROM ic
  LEFT JOIN inv ON inv.id = ic.id_invoice
  LEFT JOIN rl  ON rl.id  = ic.id_return_letter
  LEFT JOIN ge  ON ge.id  = rl.id_gmail_email
  LEFT JOIN st  ON st.id  = ic.current_state_id
  LEFT JOIN rt  ON rt.id  = ic.id_reason_type
  LEFT JOIN ins ON ins.id = inv.id_insurance_company
  LEFT JOIN si  ON si.id  = inv.id_site
  LEFT JOIN tu  ON tu.id  = ic.assigned_user_id AND ic.assigned_user_id <> '0'
)
-- >>> INDICADOR
SELECT
  usuario,
  perfiles_usuario,
  count(*)                                                    AS asignadas,
  round(sum(monto), 2)                                        AS monto_asignadas,
  count_if(segmento_estado = 'Pendiente')                     AS pendientes,
  round(sum(CASE WHEN segmento_estado = 'Pendiente'  THEN monto END), 2) AS monto_pendientes,
  count_if(segmento_estado = 'En curso')                      AS en_curso,
  round(sum(CASE WHEN segmento_estado = 'En curso'   THEN monto END), 2) AS monto_en_curso,
  count_if(segmento_estado = 'Completada')                    AS completadas,
  round(sum(CASE WHEN segmento_estado = 'Completada' THEN monto END), 2) AS monto_completadas,
  round(100.0 * count_if(segmento_estado = 'Completada') / count(*), 1)  AS productividad_pct,
  round(100.0 * count_if(segmento_estado IN ('En curso', 'Completada')) / count(*), 1) AS avance_pct
FROM casos
WHERE assigned_user_id <> '0'
  -- + filtros opcionales (por ejemplo, AND usuario = 'jcumpa')
GROUP BY usuario, perfiles_usuario
ORDER BY asignadas DESC;

-- =====================================================================================
-- CONSULTA 15. Detalle: devoluciones por rol (perfil del usuario)
-- Un usuario puede tener varios perfiles (ej. builder y supervisor): aparece en el perfil combinado.
-- Hoy todos los usuarios asignados tienen perfil invoice-return:exe-admin.
-- Esperado: 25 usuarios | 2,852 asignadas | 428 pendientes | 20 en curso | 2,391 completadas
-- =====================================================================================
WITH
t_invoice_cases AS (SELECT * FROM invoice_cases WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19'),
t_invoices AS (SELECT * FROM invoices WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19'),
t_return_letters AS (SELECT * FROM return_letters WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19'),
t_gmail_emails AS (SELECT * FROM gmail_emails WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19'),
t_workflow_states AS (SELECT * FROM workflow_states WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19'),
t_reason_types AS (SELECT * FROM reason_types WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19'),
t_insurance_companies AS (SELECT * FROM insurance_companies WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19'),
t_sites AS (SELECT * FROM sites WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19'),
t_temp_users AS (SELECT * FROM temp_users WHERE partition_0 = '2026' AND partition_1 = '11' AND partition_2 = '19'),
ic AS (
  SELECT
    CAST(id AS VARCHAR)                                  AS id_caso,
    CAST(id_invoice AS VARCHAR)                          AS id_invoice,
    CAST(id_return_letter AS VARCHAR)                    AS id_return_letter,
    CAST(id_reason_type AS VARCHAR)                      AS id_reason_type,
    CAST(current_state_id AS VARCHAR)                    AS current_state_id,
    reason_text,
    CAST(observation AS VARCHAR)                         AS observation,
    COALESCE(NULLIF(CAST(assigned_user_id AS VARCHAR), ''), '0') AS assigned_user_id,
    TRY_CAST(CAST(created_at AS VARCHAR) AS TIMESTAMP)       AS fecha_caso,
    TRY_CAST(CAST(assignment_date AS VARCHAR) AS TIMESTAMP)  AS fecha_asignacion,
    CAST(TRY_CAST(CAST(invoice_reception_date AS VARCHAR) AS TIMESTAMP) AS DATE) AS fecha_recepcion_factura,
    NULLIF(CAST(reception_date_source AS VARCHAR), '')       AS origen_fecha_recepcion,
    CAST(TRY_CAST(CAST(iafas_letter_date AS VARCHAR) AS TIMESTAMP) AS DATE)      AS fecha_carta,
    CAST(is_out_of_date AS VARCHAR) = 'true'                 AS fuera_de_fecha
  FROM t_invoice_cases
  WHERE CAST(status AS VARCHAR) = 'true'
),
inv AS (
  SELECT
    CAST(id AS VARCHAR)                                  AS id,
    invoice_number,
    invoice_number_normalized,
    CAST(id_site AS VARCHAR)                             AS id_site,
    CAST(id_insurance_company AS VARCHAR)                AS id_insurance_company,
    TRY_CAST(CAST(omni_amount AS VARCHAR) AS DOUBLE)     AS monto,
    TRY_CAST(CAST(omni_cn_amount AS VARCHAR) AS DOUBLE)  AS monto_nc,
    NULLIF(CAST(omni_attention_type AS VARCHAR), '')     AS omni_attention_type,
    NULLIF(CAST(omni_head_quarter AS VARCHAR), '')       AS omni_head_quarter,
    omni_encounter,
    NULLIF(CAST(omni_last_invoice_status AS VARCHAR), '') AS omni_last_invoice_status,
    NULLIF(CAST(omni_invoice_status AS VARCHAR), '')     AS omni_invoice_status,
    CAST(TRY_CAST(CAST(omni_opening_encounter_date AS VARCHAR) AS TIMESTAMP) AS DATE) AS fecha_apertura_atencion,
    CAST(TRY_CAST(CAST(omni_closing_encounter_date AS VARCHAR) AS TIMESTAMP) AS DATE) AS fecha_cierre_atencion
  FROM t_invoices
),
rl AS (
  SELECT
    CAST(id AS VARCHAR)                                  AS id,
    CAST(source AS VARCHAR)                              AS source,
    letter_number,
    NULLIF(CAST(id_gmail_email AS VARCHAR), '')          AS id_gmail_email,
    TRY_CAST(CAST(created_at AS VARCHAR) AS TIMESTAMP)   AS created_at
  FROM t_return_letters
),
ge AS (
  SELECT CAST(id AS VARCHAR) AS id,
         TRY_CAST(CAST(date_received AS VARCHAR) AS TIMESTAMP) AS date_received
  FROM t_gmail_emails
),
st AS (
  SELECT CAST(id AS VARCHAR) AS id, CAST(code AS VARCHAR) AS code, name,
         CAST(is_final_state AS VARCHAR) = 'true' AS es_final
  FROM t_workflow_states
),
rt AS (SELECT CAST(id AS VARCHAR) AS id, description FROM t_reason_types),
ins AS (
  SELECT CAST(id AS VARCHAR) AS id, name,
         TRY_CAST(CAST(reception_max_days AS VARCHAR) AS INTEGER) AS plazo
  FROM t_insurance_companies
),
si AS (SELECT CAST(id AS VARCHAR) AS id, name FROM t_sites),
tu AS (SELECT CAST(id AS VARCHAR) AS id, user_name, profiles FROM t_temp_users),
casos AS (
  SELECT
    ic.id_caso,
    ic.id_invoice,
    inv.invoice_number,
    inv.invoice_number_normalized,
    inv.omni_encounter,
    ic.id_return_letter,
    rl.letter_number,
    CASE rl.source WHEN 'MAIL' THEN 'Correo' WHEN 'DRIVE' THEN 'Carga manual' ELSE rl.source END AS canal_origen,
    ic.id_reason_type,
    rt.description                                         AS tipo_devolucion,
    ic.current_state_id,
    st.code                                                AS estado_codigo,
    st.name                                                AS estado_portal,
    CASE WHEN st.code LIKE '%PENDING_ASSIGNMENT' THEN 'Sin asignar'
         WHEN st.code LIKE '%PENDING'            THEN 'Pendiente'
         WHEN st.code LIKE '%IN_PROGRESS'        THEN 'En curso'
         WHEN st.code LIKE '%COMPLETED'          THEN 'Completada'
         ELSE 'Otro' END                                   AS segmento_estado,
    CASE WHEN st.code LIKE 'ADMIN%'   THEN 'Ejecutivo'
         WHEN st.code LIKE 'BUILDER%' THEN 'Armador'
         WHEN st.code LIKE 'AUDITOR%' THEN 'Auditor médico'
         ELSE 'Otro' END                                   AS rol_estado,
    ic.observation,
    CASE ic.observation WHEN 'NO_OBS' THEN 'Sin observación' WHEN 'REENTRY' THEN 'Reingreso'
                        WHEN 'DUPLICATED' THEN 'Duplicado' ELSE ic.observation END AS observacion,
    CASE WHEN ic.fuera_de_fecha THEN 'Fuera de fecha' ELSE 'Dentro de fecha' END    AS control_fecha,
    ic.reason_text,
    ic.assigned_user_id,
    tu.user_name                                           AS usuario,
    tu.profiles                                            AS perfiles_usuario,
    ic.fecha_caso,
    ic.fecha_asignacion,
    rl.created_at                                          AS fecha_recepcion_devolucion,
    ge.date_received                                       AS fecha_correo,
    ic.fecha_carta,
    ic.fecha_recepcion_factura,
    ic.origen_fecha_recepcion,
    inv.id_site,
    si.name                                                AS sede,
    inv.omni_head_quarter                                  AS sede_omni,
    inv.id_insurance_company,
    ins.name                                               AS aseguradora,
    ins.plazo                                              AS plazo_recepcion_dias,
    inv.omni_attention_type                                AS tipo_atencion,
    inv.omni_last_invoice_status                           AS estado_sap,
    inv.omni_invoice_status                                AS estado_cobranza,
    inv.monto,
    inv.monto_nc,
    CASE WHEN inv.omni_attention_type = 'HOSP'
         THEN COALESCE(inv.fecha_cierre_atencion, inv.fecha_apertura_atencion)
         ELSE inv.fecha_apertura_atencion END              AS fecha_atencion_ref,
    date_diff('day', CAST(rl.created_at AS DATE), current_date)                    AS dias_desde_recepcion_devolucion,
    CASE WHEN date_diff('day', CAST(rl.created_at AS DATE), current_date) <= 30
         THEN '<= 30 días' ELSE '> 30 días' END            AS rango_recepcion_devolucion,
    date_diff('day',
              CASE WHEN inv.omni_attention_type = 'HOSP'
                   THEN COALESCE(inv.fecha_cierre_atencion, inv.fecha_apertura_atencion)
                   ELSE inv.fecha_apertura_atencion END,
              current_date)                                AS dias_desde_atencion,
    CASE WHEN date_diff('day',
                        CASE WHEN inv.omni_attention_type = 'HOSP'
                             THEN COALESCE(inv.fecha_cierre_atencion, inv.fecha_apertura_atencion)
                             ELSE inv.fecha_apertura_atencion END,
                        current_date) <= 180
         THEN '<= 180 días' ELSE '> 180 días' END          AS rango_antiguedad_atencion
  FROM ic
  LEFT JOIN inv ON inv.id = ic.id_invoice
  LEFT JOIN rl  ON rl.id  = ic.id_return_letter
  LEFT JOIN ge  ON ge.id  = rl.id_gmail_email
  LEFT JOIN st  ON st.id  = ic.current_state_id
  LEFT JOIN rt  ON rt.id  = ic.id_reason_type
  LEFT JOIN ins ON ins.id = inv.id_insurance_company
  LEFT JOIN si  ON si.id  = inv.id_site
  LEFT JOIN tu  ON tu.id  = ic.assigned_user_id AND ic.assigned_user_id <> '0'
)
-- >>> INDICADOR
SELECT
  COALESCE(perfiles_usuario, '(sin perfil)')                  AS perfil_usuario,
  count(DISTINCT usuario)                                     AS usuarios,
  count(*)                                                    AS asignadas,
  count_if(segmento_estado = 'Pendiente')                     AS pendientes,
  count_if(segmento_estado = 'En curso')                      AS en_curso,
  count_if(segmento_estado = 'Completada')                    AS completadas
FROM casos
WHERE assigned_user_id <> '0'
GROUP BY perfiles_usuario
ORDER BY asignadas DESC;
