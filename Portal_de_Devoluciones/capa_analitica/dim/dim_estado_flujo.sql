/*
  dim_estado_flujo  |  grano: 1 fila por estado del flujo (workflow_states)
  Fuente: workflow_states. Partición 2026/11/19/run_06.
  Une con: fact_caso_devolucion.current_state_id, fact_caso_evento.from_state_id / to_state_id.
  Reglas de negocio (de 2.2, 2.4 y 1.11):
    segmento: PENDING_ASSIGNMENT = Sin asignar, PENDING = Pendiente,
              IN_PROGRESS = En curso, COMPLETED = Completada.
              El orden de los WHEN importa: PENDING_ASSIGNMENT va antes que PENDING.
    rol:      ADMIN = Ejecutivo, BUILDER = Armador, AUDITOR = Auditor médico.
    estado_negocio: rol + segmento con el lenguaje del filtro 0.6 ("Ejecutivo pendiente de asignar",
              "Ejecutivo completado"). Sin asignar = pendiente de asignar, En curso = en proceso,
              Completada = completado. estado_portal conserva el nombre original del portal.
*/
WITH
  stg_workflow_states AS (
    SELECT
      CAST(id AS VARCHAR) AS id_estado,
      CAST(code AS VARCHAR) AS code,
      name,
      CAST(is_final_state AS VARCHAR) = 'true' AS es_final,
      CAST(is_init_state AS VARCHAR) = 'true' AS es_inicial,
      CAST(id_reason_type AS VARCHAR) AS id_reason_type
    FROM
      workflow_states
    WHERE
      partition_0 = '2026'
      AND partition_1 = '11'
      AND partition_2 = '19'
      AND partition_3 = 'run_06'
  ),
  base AS (
    SELECT
      id_estado,
      code,
      name,
      id_reason_type,
      es_final,
      es_inicial,
      CASE
        WHEN code LIKE 'ADMIN%' THEN 'Ejecutivo'
        WHEN code LIKE 'BUILDER%' THEN 'Armador'
        WHEN code LIKE 'AUDITOR%' THEN 'Auditor médico'
        ELSE 'Otro'
      END AS rol,
      CASE
        WHEN code LIKE '%PENDING_ASSIGNMENT' THEN 'Sin asignar'
        WHEN code LIKE '%PENDING' THEN 'Pendiente'
        WHEN code LIKE '%IN_PROGRESS' THEN 'En curso'
        WHEN code LIKE '%COMPLETED' THEN 'Completada'
        ELSE 'Otro'
      END AS segmento
    FROM
      stg_workflow_states
  )
  -- === CONSULTA FINAL ===
SELECT
  id_estado,
  code AS codigo_estado,
  name AS estado_portal,
  rol || ' ' || CASE segmento
    WHEN 'Sin asignar' THEN 'pendiente de asignar'
    WHEN 'Pendiente' THEN 'pendiente'
    WHEN 'En curso' THEN 'en proceso'
    WHEN 'Completada' THEN 'completado'
    ELSE ''
  END AS estado_negocio,
  id_reason_type,
  rol,
  segmento,
  CASE segmento
    WHEN 'Sin asignar' THEN 1
    WHEN 'Pendiente' THEN 2
    WHEN 'En curso' THEN 3
    WHEN 'Completada' THEN 4
    ELSE 5
  END AS orden_segmento,
  es_final,
  es_inicial
FROM
  base
ORDER BY
  TRY_CAST (id_estado AS INTEGER)
