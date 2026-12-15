/*
  fact_caso_evento  |  grano: 1 fila por transición de estado de un caso (case_history)
  Fuente: case_history + invoice_cases + invoices + return_letters + workflow_states + temp_users.
  Partición 2026/11/19/run_06. Filas esperadas: 7,898 (3,036 casos distintos). Solo hay eventos desde agosto de 2026.

  Llaves hacia dimensiones y hechos:
    id_caso           -> fact_caso_devolucion.id_caso
    from_state_id     -> dim_estado_flujo.id_estado  (estado de origen)
    to_state_id       -> dim_estado_flujo.id_estado  (estado de destino; usar una relación inactiva en Power BI)
    id_usuario        -> dim_usuario.id_usuario      (NULL si el usuario no existe en temp_users)
    fecha_devolucion  -> dim_fecha                   (fecha de todos los filtros del tablero: llegada de la carta del caso)
    fecha_evento      -> dim_fecha                   (relación inactiva)

  Reglas (workflow_rules): 2 = 1>2 asignar, 3 = 2>3 iniciar, 4 = 3>4 completar (flujo administrativo);
                           5 = 5>6, 6 = 6>7, 7 = 7>8 (flujo médico, piloto).
  - user_name_norm = lower(trim(performed_by_user)): JCUMPA y jcumpa son el mismo usuario.
  - usuario_sin_match = true cuando el usuario del historial no existe en temp_users. Hoy: 'bhuaman'
    (2 eventos; existe 'bhuamanz'). No se corrige el dato; se deja visible (3.1).
  - es_activo_caso: el caso del evento sigue activo. 19 eventos pertenecen a casos desactivados.

  Asignaciones (indicador 3.1):
    - es_asignacion: el evento lleva el caso a un estado ...PENDING (reglas 2 y 5). El usuario del evento es el
      ejecutivo asignado (el historial registra la asignación a nombre del ejecutivo, 2,860 de 2,890 casos).
    - numero_asignacion: 1, 2, ... por caso, en orden de tiempo. Nulo si el evento no es una asignación.
    - n_asignaciones_caso: total de asignaciones del caso.
    - es_reasignacion: no es la primera asignación del caso. Un caso reasignado cuenta una vez por cada asignación (3.1).
    - es_asignacion_vigente: es la última asignación del caso. Pendientes, En curso y Completadas se atribuyen
      solo a la asignación vigente, usando segmento_caso (estado actual del caso). Asignadas cuenta todas.
    - segmento_caso, monto e id_invoice son del caso, para que 3.1 se calcule solo con esta tabla.
*/
WITH
  stg_case_history AS (
    SELECT
      CAST(id AS VARCHAR) AS id_evento,
      CAST(id_invoice_case AS VARCHAR) AS id_caso,
      CAST(id_workflow_rule AS VARCHAR) AS id_workflow_rule,
      CAST(from_state_id AS VARCHAR) AS from_state_id,
      CAST(to_state_id AS VARCHAR) AS to_state_id,
      LOWER(TRIM(CAST(performed_by_user AS VARCHAR))) AS user_name_norm,
      TRY_CAST (CAST("timestamp" AS VARCHAR) AS TIMESTAMP) AS ts_evento
    FROM
      case_history
    WHERE
      partition_0 = '2026'
      AND partition_1 = '11'
      AND partition_2 = '19'
      AND partition_3 = 'run_06'
  ),
  stg_invoice_cases AS (
    SELECT
      CAST(id AS VARCHAR) AS id_caso,
      CAST(id_invoice AS VARCHAR) AS id_invoice,
      CAST(id_return_letter AS VARCHAR) AS id_return_letter,
      CAST(current_state_id AS VARCHAR) AS current_state_id,
      CAST(status AS VARCHAR) = 'true' AS es_activo
    FROM
      invoice_cases
    WHERE
      partition_0 = '2026'
      AND partition_1 = '11'
      AND partition_2 = '19'
      AND partition_3 = 'run_06'
  ),
  stg_invoices AS (
    SELECT
      CAST(id AS VARCHAR) AS id_invoice,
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
      TRY_CAST (CAST(created_at AS VARCHAR) AS TIMESTAMP) AS ts_carta
    FROM
      return_letters
    WHERE
      partition_0 = '2026'
      AND partition_1 = '11'
      AND partition_2 = '19'
      AND partition_3 = 'run_06'
  ),
  stg_workflow_states AS (
    SELECT
      CAST(id AS VARCHAR) AS id_estado,
      CAST(code AS VARCHAR) AS code
    FROM
      workflow_states
    WHERE
      partition_0 = '2026'
      AND partition_1 = '11'
      AND partition_2 = '19'
      AND partition_3 = 'run_06'
  ),
  stg_temp_users AS (
    SELECT
      CAST(id AS VARCHAR) AS id_usuario,
      LOWER(TRIM(CAST(user_name AS VARCHAR))) AS user_name_norm
    FROM
      temp_users
    WHERE
      partition_0 = '2026'
      AND partition_1 = '11'
      AND partition_2 = '19'
      AND partition_3 = 'run_06'
  ),
  eventos AS (
    SELECT
      h.*,
      COALESCE(
        s.code LIKE '%PENDING'
        AND s.code NOT LIKE '%PENDING_ASSIGNMENT',
        FALSE
      ) AS es_asignacion
    FROM
      stg_case_history h
      LEFT JOIN stg_workflow_states s ON s.id_estado = h.to_state_id
  ),
  numerados AS (
    SELECT
      e.*,
      CASE
        WHEN e.es_asignacion THEN ROW_NUMBER() OVER (
          PARTITION BY
            e.id_caso,
            e.es_asignacion
          ORDER BY
            e.ts_evento,
            e.id_evento
        )
      END AS numero_asignacion,
      SUM(CASE WHEN e.es_asignacion THEN 1 ELSE 0 END) OVER (
        PARTITION BY
          e.id_caso
      ) AS n_asignaciones_caso
    FROM
      eventos e
  )
  -- === CONSULTA FINAL ===
SELECT
  n.id_evento,
  n.id_caso,
  n.id_workflow_rule,
  n.from_state_id,
  n.to_state_id,
  n.user_name_norm,
  u.id_usuario,
  u.id_usuario IS NULL AS usuario_sin_match,
  COALESCE(c.es_activo, FALSE) AS es_activo_caso,
  n.es_asignacion,
  n.numero_asignacion,
  n.n_asignaciones_caso,
  COALESCE(n.numero_asignacion > 1, FALSE) AS es_reasignacion,
  COALESCE(n.numero_asignacion = n.n_asignaciones_caso, FALSE) AS es_asignacion_vigente,
  c.id_invoice,
  c.current_state_id,
  CASE
    WHEN sc.code LIKE '%PENDING_ASSIGNMENT' THEN 'Sin asignar'
    WHEN sc.code LIKE '%PENDING' THEN 'Pendiente'
    WHEN sc.code LIKE '%IN_PROGRESS' THEN 'En curso'
    WHEN sc.code LIKE '%COMPLETED' THEN 'Completada'
    ELSE 'Otro'
  END AS segmento_caso,
  i.monto,
  n.ts_evento,
  CAST(n.ts_evento AS DATE) AS fecha_evento,
  CAST(rl.ts_carta AS DATE) AS fecha_devolucion
FROM
  numerados n
  LEFT JOIN stg_temp_users u ON u.user_name_norm = n.user_name_norm
  AND u.id_usuario <> '0'
  LEFT JOIN stg_invoice_cases c ON c.id_caso = n.id_caso
  LEFT JOIN stg_workflow_states sc ON sc.id_estado = c.current_state_id
  LEFT JOIN stg_invoices i ON i.id_invoice = c.id_invoice
  LEFT JOIN stg_return_letters rl ON rl.id_carta = c.id_return_letter
