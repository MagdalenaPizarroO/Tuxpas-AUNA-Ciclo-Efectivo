/*
Indicador:
3.2 Devoluciones por Rol (con opción de filtro)

Objetivo:
Identificar el rol asociado al Ejecutivo correspondiente. Debe permitir filtrar los registros. Roles:  - Casos Administrativos: Ejecutivo, Tramador, Resp. Envío - Casos Médicos: Armador, Auditor médico, Ejecutivo, Tramador, Resp. Envío

Fórmula:
Rol asociado al Ejecutivo (con opción de filtro).

Comentario:
Información no disponible para los roles Tramdor y Responsable de Envío (estos 2 nuevos roles se entregarán en 2027)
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
  tu AS (
    SELECT
      CAST(id AS VARCHAR) AS id,
      user_name,
      profiles
    FROM
      temp_users
    WHERE
      partition_0 = '2026'
      AND partition_1 = '11'
      AND partition_2 = '19'
      AND partition_3 = 'run_06'
  )
SELECT
  COALESCE(tu.profiles, '(sin perfil)') AS perfil_usuario,
  COUNT(DISTINCT tu.user_name) AS usuarios,
  COUNT(*) AS asignadas,
  count_if (st.code LIKE '%COMPLETED') AS completadas
FROM
  ic
  JOIN tu ON tu.id = ic.assigned_user_id
  JOIN st ON st.id = ic.current_state_id
WHERE
  ic.assigned_user_id <> '0'
GROUP BY
  1
ORDER BY
  3 DESC

  /*Solo devuelve exe-admin, validar qué está pasando*/