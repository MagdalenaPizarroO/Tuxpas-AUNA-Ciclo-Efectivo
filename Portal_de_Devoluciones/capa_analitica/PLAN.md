# Implementation Plan - Capa analítica de Devoluciones (Auna Ciclo Efectivo)

## Problem Statement
Los 38 queries `.sql` de `indicadores/` (37 validados y 1.14, pendiente de lógica) leen la capa raw, y cada uno repite los mismos CTEs, casts y joins. Hay que diseñar una capa analítica (modelo estrella) que pre-procese esa lógica para que Power BI la consuma sin recalcularla. Hoy el diseño se valida en Athena. Más adelante se implementará con Glue ETL (PySpark) y se guardará en S3.

## Requirements (respuestas del usuario)
1. **Partición:** se lee siempre la última, hardcodeada por ahora como `2026/11/19/run_06`. Todo query filtra las 4 particiones (`partition_0` a `partition_3`). En Glue será un parámetro. El query 3.1 no filtraba `partition_3`: era un error.
2. **Carga:** full refresh en cada corrida (cada corrida toma toda la data del portal), sin históricos. Volumen actual de unos 20k casos, con crecimiento esperado al sumar sedes.
3. **Materialización:** Glue ETL (PySpark) con tablas en un bucket de S3. Todavía no hay rutas definidas. El foco es el diseño. Las decisiones abiertas (rutas, base de datos, parámetro de partición, programación) se anotan en `capa_analitica/PENDIENTES.md`.
4. **Modelo:** estrella. Joins y filtros comunes van en la capa. Power BI hace cálculos simples (medidas DAX).
5. **Casos:** `fact_caso_devolucion` incluye todos los casos (20,230) con el flag `es_activo`. Las medidas de Power BI filtran por ese flag.
6. **Fechas relativas:** la capa calcula `fecha_corte` (derivada de la partición) y los rangos contra ella. Power BI puede aplicar sus propios filtros (último mes, 3 meses, etc.) sobre las fechas base y `dim_fecha`.
7. **Facturas con error:** `fact_factura_draft` tiene grano de clave (carta + `invoice_number`), con `n_error`, `n_ok` y `solo_error`. El importe se obtiene uniendo con `invoices`. Las claves sin match quedan con importe nulo y un flag `tiene_importe = false`, para visibilizarlas en el tablero. `invoice_drafts` está validada como fuente de facturas con error.
8. **Usuarios:** la llave se normaliza a minúsculas (`user_name_norm`), y hay un flag por perfil, porque un usuario puede tener varios (`es_exe_admin`, `es_supervisor`, `es_builder`, `es_auditor`). El rol de 3.2 sale de ahí.
9. **Restricción de permisos (SQL solo con CTEs):** por ahora no hay permisos para crear tablas ni vistas en Athena. Todo el SQL de esta fase usa únicamente CTEs, en un query autocontenido por tabla. No se usan `CREATE TABLE`, `CTAS` ni `CREATE VIEW`. Se acepta repetir código (por ejemplo, el bloque de staging y las dimensiones necesarias dentro de cada fact). Esa repetición se resuelve en la fase PySpark, donde Glue sí puede guardar las tablas y reutilizar los módulos.

## Background (hallazgos de los queries)
- Grano común: caso (`invoice_cases`) unido a `invoices`, `return_letters`, `workflow_states`, `reason_types`, `insurance_companies`, `sites` y `temp_users`.
- Reglas repetidas que pasan a columnas de la capa:
  - `segmento` y `rol`, derivados del código de estado.
  - `canal`, `observación` y `causal` (regex sobre `reason_text`).
  - `mes de devolución`, tomado de `return_letters.created_at`.
  - `fecha de referencia de apertura`, que usa `cierre` o `apertura` según el tipo de atención (en HOSP es la fecha de cierre).
  - Rangos de importe, de antigüedad de la carta y de apertura de la factura.
  - `ts_asignado`, `ts_inicio` y `ts_completado`, calculados desde `case_history` con la lógica de 2.8 y 2.3.
- Errores en los queries actuales: 3.1 no filtra `partition_3`. Los rangos y ventanas con `CURRENT_DATE` (0.12, 0.14, 2.7, 2.8) no son reproducibles. 1.14 no tiene lógica. 3.2 solo devuelve `exe-admin`.
- Reglas de calidad conocidas:
  - `bhuaman` no existe en `temp_users` (existe `bhuamanz`).
  - `return_letters.id_insurance_blueprint` se une con `insurance_blueprints.blueprint_id`.
  - Una factura con varios casos repite su monto.
  - Hay 37 casos sin monto (facturas `NO EXISTE`).
- Referencias: `modelo_datos_devoluciones.md`, `invoices_schema.md` y los `.sql` y `.csv` de `indicadores/`.

## Modelo propuesto

```mermaid
erDiagram
  fact_caso_devolucion }o--|| dim_estado_flujo : estado
  fact_caso_devolucion }o--|| dim_aseguradora : aseguradora
  fact_caso_devolucion }o--|| dim_sede : sede
  fact_caso_devolucion }o--|| dim_tipo_devolucion : tipo
  fact_caso_devolucion }o--|| dim_usuario : asignado
  fact_caso_devolucion }o--|| dim_fecha : fecha_devolucion
  fact_caso_devolucion }o--|| dim_canal : canal
  fact_caso_devolucion }o--|| dim_observacion : observacion
  fact_caso_devolucion }o--|| dim_tipo_atencion : atencion
  fact_caso_devolucion }o--|| dim_estado_sap : estado_sap
  fact_caso_devolucion ||--o{ fact_caso_evento : id_caso
  fact_caso_devolucion }o--|| fact_carta : id_carta
  fact_caso_evento }o--|| dim_usuario : usuario
  fact_factura_draft }o--|| fact_carta : id_carta
  fact_factura_draft }o--|| dim_aseguradora : aseguradora
  fact_factura_draft }o--|| dim_sede : sede
  fact_carta }o--|| dim_canal : canal
```

| Tabla | Grano y contenido clave |
|---|---|
| `fact_caso_devolucion` | 1 fila por caso (activo o no). Incluye `es_activo`, `motivo_baja`, `fecha_baja`, observación, `fuera_de_fecha`, `causal`, fechas base (caso, recepción de la factura, carta, devolución, apertura, cierre y apertura de referencia), `ts_asignado`, `ts_inicio`, `ts_completado`, `dias_gestion`, `dias_desde_carta`, rangos, atributos de la factura (aseguradora, sede, tipo de atención, estado SAP, número de factura normalizado, encounter), `monto`, `sin_monto` y `fecha_corte` |
| `fact_caso_evento` | 1 fila por transición de `case_history`: caso, estado origen y destino, regla, usuario normalizado y timestamp |
| `fact_carta` | 1 fila por carta: canal, `activa`, `process_status`, `process_error`, `tiene_casos`, `n_casos`, aseguradora (vía blueprint) y fecha de carta |
| `fact_factura_draft` | 1 fila por clave (carta + `invoice_number`): `n_error`, `n_ok`, `solo_error`, `existe_en_invoices`, `monto`, `tiene_importe`, sede, aseguradora y mes |
| `dim_estado_flujo` | Estados con `segmento`, `rol`, `es_final`, `es_inicial` y tipo de devolución |
| `dim_usuario` | `user_name_norm`, perfiles como flags, `perfil_principal` y fila para `0 = Sin asignar` |
| `dim_aseguradora`, `dim_sede`, `dim_tipo_devolucion` | Catálogos (la aseguradora lleva `plazo_dias`) |
| `dim_canal`, `dim_observacion`, `dim_tipo_atencion`, `dim_estado_sap` | Etiquetas de negocio y orden de despliegue |
| `dim_fecha` | Calendario con roles: carta, caso y completado |

Nota: con carga completa en cada corrida, no se crea una tabla `fact_casos_abiertos_mensual`. El indicador 2.8 se calcula desde `fact_caso_devolucion` y `fact_caso_evento`.

## Task Breakdown

**Regla para todas las tareas (SQL solo con CTEs):** cada tabla se define en un archivo `.sql` autocontenido (en `dim/` o `fact/`) que corre tal cual en Athena, sin crear objetos. Las dependencias entre tablas (por ejemplo, `dim_usuario` o `dim_estado_flujo` dentro de un fact) se incluyen como CTEs en el mismo query. La repetición de código es aceptada en esta fase.

### Task 1: Convenciones, parámetros y staging común
- **Objetivo:** crear la base del trabajo, con las convenciones de nombres, los parámetros y un bloque de staging estándar que se copia al inicio de cada query (en lugar de reescribir los CTEs de cada indicador).
- **Guía:** crear la carpeta `capa_analitica/` con subcarpetas `staging/`, `dim/` y `fact/`. Crear `PENDIENTES.md` (lista de decisiones abiertas con el cliente) y un `README.md` con las convenciones (`dim_`/`fact_`, snake_case en español, columnas de fecha con prefijo `fecha_` y `ts_`). Definir los parámetros `partition_0` a `partition_3` y `fecha_corte` (derivada de la partición). Crear el staging por tabla raw (`stg_invoice_cases`, `stg_invoices`, `stg_return_letters` y las demás), con casts, `TRY_CAST` y los 4 filtros de partición. Sin vistas, el staging es un bloque de CTEs `stg_*` en `staging/`, que se copia al inicio de cada query. Dejar escrita la equivalencia con PySpark, donde el staging pasa a ser un módulo compartido.
- **Tests:** conteos del staging contra el modelo documentado: 20,230 casos, 18,820 facturas, 9,228 cartas.
- **Demo:** los queries de staging corren en Athena y devuelven los conteos esperados.

### Task 2: Dimensiones de catálogo
- **Objetivo:** construir `dim_estado_flujo`, `dim_aseguradora`, `dim_sede`, `dim_tipo_devolucion`, `dim_canal`, `dim_observacion`, `dim_tipo_atencion` y `dim_estado_sap`.
- **Guía:**
  - `dim_estado_flujo` deriva `segmento` y `rol` del código de estado, con la lógica de 2.2, 2.4 y 1.11.
  - `dim_canal` traduce MAIL a Correo y DRIVE a Carga manual.
  - `dim_observacion` traduce NO_OBS, REENTRY y DUPLICATED.
  - Cada dimensión incluye una columna de orden para los visuales.
- **Tests:** 8 estados, 16 aseguradoras, 7 sedes, 2 tipos de devolución. El segmento de cada estado coincide con la tabla del modelo (Sin asignar = 1, 5 y 8, etc.).
- **Demo:** cada dimensión se consulta en Athena y reproduce los filtros 0.1 a 0.9.

### Task 3: `dim_usuario`
- **Objetivo:** unificar usuarios con una llave normalizada y flags de perfil.
- **Guía:** `user_name_norm = lower(trim(user_name))`. Descomponer `profiles` en `es_exe_admin`, `es_supervisor`, `es_builder` y `es_auditor`, más `perfil_principal` con una regla de prioridad definida. Incluir la fila `0 = Sin asignar`. Documentar el caso `bhuaman` sin match.
- **Tests:** 70 usuarios, 25 asignados todos con `es_exe_admin`, y `JCUMPA` y `jcumpa` convergen a la misma llave.
- **Demo:** query de usuarios con sus flags. Reproduce 3.2 usando el perfil.

### Task 4: `fact_caso_devolucion` (versión base)
- **Objetivo:** tabla central, con todos los casos y las columnas que no dependen de `case_history`.
- **Guía:** unir caso, factura, carta y catálogos. Incluir `es_activo`, `motivo_baja`, `fecha_baja`, `fuera_de_fecha`, `observación`, `causal` (regex de 1.3), canal, atributos de factura, `monto`, `sin_monto`, `tiene_datos_omni` (`omni_invoice_status` distinto de `NO EXISTE`, para 1.17), `fecha_devolucion` (de `return_letters.created_at`) y `fecha_ref_apertura` (HOSP usa cierre). Dejar `monto` repetido por caso y anotar en `PENDIENTES.md` la decisión sobre un flag `es_caso_principal_factura`.
- **Tests:** 20,230 filas, de las cuales 19,819 con `es_activo`. Con `es_activo`, reproducir 1.1 (total 19,819 por S/ 42,644,407), 0.3, 1.2, 1.4, 1.5, 1.6, 1.9, 1.10 y 0.9. Reproducir 1.17 con `COUNT(DISTINCT id_invoice)` sobre todos los casos (18,820 facturas) y `tiene_datos_omni`.
- **Demo:** los totales por estado, tipo, aseguradora y sede coinciden con los CSV validados de `indicadores/`.

### Task 5: `fact_caso_evento`
- **Objetivo:** historial de transiciones normalizado.
- **Guía:** desde `case_history`, con `user_name_norm`, estado origen y destino, `id_workflow_rule` y `ts`. El `id_usuario` sale de unir con `dim_usuario` (incluida como CTE en el mismo query), y los usuarios sin match se marcan con un flag.
- **Tests:** 7,898 filas, 3,036 casos con historial, y el conteo por regla coincide con el modelo (por ejemplo, regla 4 con 2,393).
- **Demo:** la distribución de eventos por mes y regla coincide con el modelo.

### Task 6: Enriquecer `fact_caso_devolucion` con tiempos, rangos y `fecha_corte`
- **Objetivo:** añadir las columnas que dependen de `case_history` y de la fecha de corte.
- **Guía:**
  - Como no se pueden guardar tablas, el query de `fact_caso_devolucion` incorpora como CTEs el staging, `dim_estado_flujo` y la lógica de eventos que necesite. Es un solo query autocontenido.
  - `ts_asignado`, `ts_inicio` y `ts_completado` con la lógica de 2.8 y 2.3.
  - `dias_gestion` (carta a completado), `dias_desde_carta` y `dias_desde_apertura`, calculados contra `fecha_corte`.
  - Los rangos de 0.12, 0.14 y 0.15, más la columna `fecha_corte`.
  - Flags que simplifican las medidas: `es_base_adherencia` (administrativo y dentro de fecha) y `es_gestionado` (En curso o Completada).
- **Tests:** reproducir 2.2 (cumplimiento 12.1% global), 2.3 (promedio de 7.0 días), 1.11 (adherencia administrativa de 60.8%), 0.12, 0.14 y 0.15.
- **Demo:** se puede reproducir 2.8 (casos abiertos por mes) con el fact y los eventos, sin el `CROSS JOIN` original.

### Task 7: `fact_carta`
- **Objetivo:** modelar las cartas y su calidad de procesamiento.
- **Guía:** desde `return_letters`, con `tiene_casos` y `n_casos` (por conteo en `invoice_cases`, contando todos los casos, activos o no, como hace 1.16), canal, `process_status` y `process_error`. La aseguradora sale del blueprint (`blueprint_id`).
- **Tests:** 9,228 cartas, 8,325 con casos, 778 con error y 903 sin casos. Reproducir 1.12, 1.13 y 1.16.
- **Demo:** totales de cartas por canal y por tipo de error.

### Task 8: `fact_factura_draft`
- **Objetivo:** facturas con error, con importe cuando exista.
- **Guía:** agrupar `invoice_drafts` por clave (carta + `invoice_number`) con `n_error`, `n_ok` y `solo_error`. Unir con `invoices` por `invoice_number` para obtener el `monto`. Calcular `existe_en_invoices` y `tiene_importe`. Mantener las claves sin número de factura (133 drafts) con un flag propio.
- **Tests:** 14,454 claves (14,400 con número y 54 sin número), 7,051 solo ERROR (6,997 con número: 5,075 existen en `invoices`, 1,922 no; 54 sin número). Se agrega `es_primera_aparicion_numero` para contar facturas únicas (6,535 números solo ERROR; 303 aparecen en más de una carta). Reproducir 1.15 y recuperar el cálculo que falta en 1.14.
- **Demo:** conteo e importe de facturas con error, con la cuenta separada de las que no tienen importe.

### Task 9: `dim_fecha` y validación integral contra los indicadores
- **Objetivo:** cerrar el modelo y comprobar que reproduce los 37 indicadores con lógica (1.14 se completa en la Task 8).
- **Guía:** generar `dim_fecha` con calendario continuo (mínimo y máximo con margen) y columnas de mes, trimestre y orden. Reescribir cada indicador de `indicadores/` consultando solo la capa analítica, y comparar contra el `.csv` correspondiente. Registrar diferencias y causas (por ejemplo, el efecto de `CURRENT_DATE`). Corregir en cuanto se detecte el problema de 3.1 (falta `partition_3`).
- **Tests:** tabla de conciliación indicador por indicador, con estado OK o diferencia explicada.
- **Demo:** reporte `capa_analitica/validacion_indicadores.md` con el resultado de cada indicador.

### Task 10: Documento de diseño final y guía hacia Glue/Power BI
- **Objetivo:** dejar el diseño listo para implementar en Glue y conectar Power BI.
- **Guía:** documentar el diagrama del modelo, el diccionario de columnas y el mapeo indicador → tabla → medida DAX sugerida (adherencia, cumplimiento, productividad, etc.). Describir cómo se traduce el staging a PySpark (lectura por partición, `fecha_corte`, escritura en Parquet con full refresh). Indicar cómo PySpark elimina la repetición de los CTEs: staging y dimensiones se calculan una vez, se guardan como tablas y los facts las leen. Cerrar `PENDIENTES.md` con lo que se debe definir con el cliente: base de datos y rutas S3, parámetro de partición, programación y orquestación, nombres de columnas finales, decisión sobre `es_caso_principal_factura`, reglas del flujo médico y del rol Armador/Auditor, y la definición de "Mixto".
- **Tests:** revisión cruzada de que cada indicador figure en el mapeo y que cada tabla tenga una fuente y un grano documentados.
- **Demo:** documento único de diseño que el equipo y el cliente pueden revisar.

## Supuestos
- El rol de 3.2 usa el perfil del usuario, aunque los casos del flujo médico los ejecutaron usuarios `exe-admin` (piloto).
- `fecha_corte` se toma de la partición (`2026-11-19`).
- No hay permisos para crear tablas ni vistas en Athena. El SQL usa solo CTEs y se acepta repetir código. PySpark (Glue) resolverá la repetición al poder guardar las tablas.

## Estado
Las 10 tareas del plan están completas en su fase de diseño y SQL. Todas las validaciones se ejecutaron en Athena con resultado `OK` (ver `validacion_indicadores.md`). Quedan la implementación en Glue (PySpark), la conexión con Power BI y las decisiones con el cliente de `PENDIENTES.md`. Documento de diseño final: `DISENO.md`.
