/*
  dim_usuario  |  grano: 1 fila por usuario del portal (temp_users) + 1 fila "(sin asignar)" con id 0
  Fuente: temp_users. Partición 2026/11/19/run_06.
  Une con:
    - fact_caso_devolucion.assigned_user_id  ->  id_usuario  ('0' = sin asignar)
    - fact_caso_evento.performed_by_user      ->  user_name_norm  (comparación sin distinguir mayúsculas)
  Reglas:
    - user_name_norm = lower(trim(user_name)). No hay duplicados tras normalizar (70 usuarios, 70 llaves).
    - Un usuario puede tener varios perfiles (texto separado por coma). Cada perfil es un flag:
        invoice-return:exe-admin   -> es_exe_admin
        invoice-return:supervisor  -> es_supervisor
        invoice-return:builder     -> es_builder
        invoice-return:auditor     -> es_auditor
    - perfil_principal (propuesta, ver PENDIENTES.md #9): Supervisor > Auditor médico > Armador > Ejecutivo.
      Sin ningún perfil: 'Sin perfil'. La fila id 0: 'Sin asignar'.
      Las etiquetas Ejecutivo, Armador y Auditor médico coinciden con dim_estado_flujo.rol.
    - No se lee first_name ni last_name (datos personales).
    - El usuario 'bhuaman' del historial no existe en temp_users (existe 'bhuamanz'): no se corrige, se marca en fact_caso_evento.
*/
WITH
  stg_temp_users AS (
    SELECT
      CAST(id AS VARCHAR) AS id_usuario,
      user_name,
      LOWER(TRIM(CAST(user_name AS VARCHAR))) AS user_name_norm,
      CAST(profiles AS VARCHAR) AS profiles
    FROM
      temp_users
    WHERE
      partition_0 = '2026'
      AND partition_1 = '11'
      AND partition_2 = '19'
      AND partition_3 = 'run_06'
  ),
  perfiles AS (
    SELECT
      id_usuario,
      user_name_norm,
      profiles,
      transform (
        filter (
          split (COALESCE(profiles, ''), ','),
          x -> TRIM(x) <> ''
        ),
        x -> TRIM(x)
      ) AS lista
    FROM
      stg_temp_users
    WHERE
      id_usuario <> '0'
  ),
  flags AS (
    SELECT
      id_usuario,
      user_name_norm,
      profiles AS perfiles,
      cardinality (lista) AS n_perfiles,
      contains (lista, 'invoice-return:exe-admin') AS es_exe_admin,
      contains (lista, 'invoice-return:supervisor') AS es_supervisor,
      contains (lista, 'invoice-return:builder') AS es_builder,
      contains (lista, 'invoice-return:auditor') AS es_auditor
    FROM
      perfiles
  )
  -- === CONSULTA FINAL ===
SELECT
  id_usuario,
  user_name_norm,
  perfiles,
  es_exe_admin,
  es_supervisor,
  es_builder,
  es_auditor,
  n_perfiles,
  CASE
    WHEN es_supervisor THEN 'Supervisor'
    WHEN es_auditor THEN 'Auditor médico'
    WHEN es_builder THEN 'Armador'
    WHEN es_exe_admin THEN 'Ejecutivo'
    ELSE 'Sin perfil'
  END AS perfil_principal
FROM
  flags
UNION ALL
SELECT
  '0',
  '(sin asignar)',
  CAST(NULL AS VARCHAR),
  FALSE,
  FALSE,
  FALSE,
  FALSE,
  CAST(0 AS BIGINT),
  'Sin asignar'
ORDER BY
  TRY_CAST (id_usuario AS INTEGER)
