# Consultas para el cliente y el dueño de las tablas

Contexto: estamos armando los indicadores del **Portal de devoluciones** (archivo `Portal de devoluciones indicadores.tsv`) sobre la BD de devoluciones. No hay diccionario de datos, así que los significados que usamos son **inferidos** de los nombres y los valores. Cada consulta indica la evidencia que nos llevó a la duda, para que se pueda responder rápido.

Las cifras salen de una extracción única (partición `2026/11/19/run_06`) de las tablas `invoice_cases`, `invoices`, `return_letters`, `case_history`, `case_record` y `workflow_states`. Detalle en `modelo_datos_devoluciones.md` e `invoices_schema.md`.

Prioridad: **[A]** bloquea un indicador, **[M]** cambia el resultado, **[B]** mejora de calidad.

**Uniones habituales entre tablas** (para ubicar la columna "Tablas y campos"):
- `invoice_cases.id_invoice` = `invoices.id`; `invoice_cases.id_return_letter` = `return_letters.id`; `invoice_cases.current_state_id` = `workflow_states.id`; `invoice_cases.assigned_user_id` = `temp_users.id`.
- `case_history.id_invoice_case` y `case_record.id_invoice_case` = `invoice_cases.id`.
- `invoices.id_insurance_company` = `insurance_companies.id`; `invoices.id_site` = `sites.id`.
- `return_letters.id_gmail_email` = `gmail_emails.id`; `return_letters.id_insurance_blueprint` = `insurance_blueprints.blueprint_id` (no `id`); `insurance_blueprints.insurance_company_id` = `insurance_companies.code`.
- `invoice_drafts.id_return_letter` = `return_letters.id`; `bedrock_percentage.return_letter_id` = `return_letters.id`.
---

## 1. Definiciones de negocio del requerimiento

| # | Prio | Consulta | Evidencia / por qué importa | Tablas y campos |
|---|---|---|---|---|
| 1.1 | A | ¿Qué cuenta **Total de devoluciones**: casos activos, casos sin `DUPLICATED` o facturas distintas? | 19,819 casos activos; 19,390 sin `DUPLICATED`; 18,556 facturas distintas. Una factura puede tener hasta 5 casos (reingresos y duplicados) | `invoice_cases`: status, observation, id_invoice; `invoices`: id |
| 1.2 | A | ¿Cuál es la fecha de **recepción de la devolución**? Opciones: llegada de la carta al portal (`return_letters.created_at`), fecha del correo (`gmail_emails`), creación del caso (`invoice_cases.created_at`) o fecha escrita en la carta (`iafas_letter_date`) | Nuevo dato: `return_letters.created_at` llega en mediana 5 minutos después de `gmail_emails.date_received` (cartas por correo). Es la base de los filtros de fechas, de los cortes de 30 días, de las devoluciones por mes y de la duración. La creación del caso ocurre en promedio 8.8 días después de la llegada de la carta (máx 122) | `return_letters`: created_at; `gmail_emails`: date_received; `invoice_cases`: created_at, iafas_letter_date |
| 1.3 | M | **Confirmar la regla de `is_out_of_date`** (4,612 casos en true). La deducimos así: fuera de fecha cuando `iafas_letter_date - fecha de recepción de la factura >= insurance_companies.reception_max_days`, en días calendario (15 para Rimac, Mapfre y Sanitas; 20 para el resto). ¿Es correcta? ¿Qué pasa con el valor exacto del plazo (mayor o mayor o igual)? | Coincide en 99.9% (18,067 de 18,080 casos). Con `reception_date_source = SAP` se usó `invoices.omni_insurer_reception_date` (2,119 de 2,124 coinciden). La columna se creó el 2026-07-16: ¿cómo se calculó en los casos de febrero a julio? | `invoice_cases`: is_out_of_date, iafas_letter_date, invoice_reception_date, reception_date_source; `insurance_companies`: reception_max_days; `invoices`: omni_insurer_reception_date |
| 1.4 | A | ¿Cómo se identifica una devolución **Mixta**? | No hay bandera en `invoice_cases` ni en `case_record.step_data`. El requerimiento dice que la marca la registra el usuario cuando llegan los casos médicos | `invoice_cases` y `case_record`: step_data (no existe un campo Mixto) |
| 1.5 | A | ¿Qué es el **importe reclamado** (filtro por rangos e indicadores de monto)? | Hoy solo hay el importe de la factura (`invoices.omni_amount`) y el de la nota de crédito (`omni_cn_amount`). 37 casos no tienen monto | `invoices`: omni_amount, omni_cn_amount |
| 1.6 | M | ¿El monto devuelto debe ser el importe de la factura, el neto de nota de crédito o el importe de la NC? | El 63% de las facturas en estado SAP DEVUELTO tiene nota de crédito igual al importe total. Si la factura tiene varios casos, su monto se repite | `invoices`: omni_amount, omni_cn_amount, omni_last_invoice_status |
| 1.7 | M | ¿Cómo se tratan los casos `DUPLICATED` (559) e `INDETERMINATE` (1) en el filtro **Observación**? | El requerimiento solo menciona Sin observación y Reingreso. En la tabla hay `NO_OBS` 18,807; `REENTRY` 863; `DUPLICATED` 559 | `invoice_cases`: observation |
| 1.8 | M | **Adherencia operativa:** ¿el denominador son los casos administrativos dentro de fecha, o todos los tipos? ¿"En curso" incluye los estados 3 y 7? | Administrativos: (2,326 + 12) / 3,846 = 60.8%. Todos los tipos: 15.4%. El requerimiento dice que hoy se calcula sobre administrativos | `invoice_cases`: current_state_id, is_out_of_date, id_reason_type; `workflow_states`: code |
| 1.9 | M | **Cumplimiento:** ¿Pendiente incluye "Sin asignar"? | El requerimiento define Pendientes = Pendiente + En curso. Con esa definición, 449 casos | `invoice_cases`: current_state_id; `workflow_states`: code, name |
| 1.10 | M | **Casos médicos:** ¿cómo se miden el Armador y el Auditor si no existe estado de completado? ¿Cuándo existirán los estados "Completado Armador / Auditor / Ejecutivo"? | `workflow_states` solo tiene 8 estados y un único estado final (`ADMIN_COMPLETED`). Hay 8,740 casos médicos en `BUILDER_PENDING_ASSIGNMENT` y ninguno completado | `workflow_states`: code, is_final_state, id_reason_type; `workflow_rules`; `invoice_cases`: current_state_id |
| 1.11 | M | **Sin asignar:** ¿qué hacemos con los **6,220 casos médicos antiguos** en `ADMIN_PENDING_ASSIGNMENT` (estado 1)? ¿Se excluyen del indicador o se reclasifican? | Se crearon casi todos entre febrero y julio de 2026, antes de que arrancara el flujo médico en agosto. Inflan Sin asignar y el rol Ejecutivo | `invoice_cases`: id_reason_type, current_state_id, created_at; `workflow_states`: code |
| 1.12 | M | ¿Las **cartas** del indicador Total de cartas incluyen las desactivadas por un usuario? ¿Y las que quedaron en `S3_UPLOAD`? | 9,228 cartas; 8,510 activas; 718 desactivadas; 125 en `S3_UPLOAD` sin casos | `return_letters`: state, deactivation_reason, process_stage |
| 1.13 | M | ¿Qué es una **carta procesada**: `process_status = SUCCESS` (8,450) o la que generó al menos un caso (8,325)? | Hay 125 con SUCCESS pero sin casos | `return_letters`: process_status, process_stage; `invoice_cases`: id_return_letter |
| 1.14 | A | ¿Las **cartas con error** (778 con `process_status = ERROR`) son las de la bandeja Facturas con errores? ¿Y las **facturas con error** son los `invoice_drafts` en ERROR cuya factura no existe en `invoices`? ¿De dónde sale su importe, si `invoice_drafts` no tiene monto? | Ninguna de las 778 cartas con error tiene casos. Errores: `BEDROCK_INVOICES_LOW_CONFIDENCE` 589, `BEDROCK_MAX_LIMIT_PAGES` 187, `BEDROCK_EMPTY_LETTER` 2. `invoice_drafts`: 7,132 en ERROR; 1,922 claves carta + factura ERROR no existen en `invoices` (1,728 números distintos); 133 ERROR sin número de factura | `return_letters`: process_status, process_error; `invoice_drafts`: process_status, invoice_number, id_return_letter; `invoices`: invoice_number; `bedrock_percentage`: error, percentage |
| 1.15 | M | ¿`invoices` equivale a la bandeja **Facturas validadas SAP**? | Las 18,820 facturas están en `OMNICHANNEL_VALIDATE` con `SUCCESS`, y todas tienen caso. Define los indicadores 17 y 18 | `invoices`: process_stage, process_status, invoice_number_normalized |
| 1.16 | M | ¿Cuál es el periodo y la fecha de corte de la **duración promedio** (casos completados "dentro del período consultado")? | Hoy 7.0 días desde la carta, 6.7 desde la creación del caso y 3.3 desde la asignación | `case_history`: timestamp, to_state_id, id_workflow_rule; `return_letters`: created_at; `invoice_cases`: created_at, assignment_date |
| 1.17 | M | **Últimos 6 meses:** ¿se acepta que solo haya historia desde agosto de 2026? | No hay casos completados antes de agosto: ago 192, sep 795, oct 953, nov (parcial) 453 | `case_history`: timestamp, id_workflow_rule |
| 1.18 | M | **Eficiencia del proceso:** ¿qué es un bloqueo y cómo se registra? (mesa del miércoles) | No existe estado ni evento de bloqueo. `case_history.comments` está vacío y `workflow_rules` solo tiene 6 reglas (asignar, procesar, completar), ninguna de bloqueo | `case_history`: comments; `workflow_rules`: action_name; `workflow_states`: code |
| 1.19 | M | **Rol:** ¿se toma el rol del usuario o el del estado del caso? ¿Cuándo se cargan Tramador y Responsable de Envío? | Por ahora el rol solo se deduce del prefijo del estado (ADMIN, BUILDER, AUDITOR) | `temp_users`: profiles; `workflow_states`: code; `workflow_rules`: required_role |
| 1.20 | B | **Mecanismo de contratación** (CPM, pago por servicios, cápita, red): ¿de qué tabla saldrá? | El requerimiento ya lo marca no disponible. No hay un campo equivalente | `invoices`: omni_plan, omni_company (no existe un campo equivalente) |
| 1.21 | B | **Causal:** ¿existe un catálogo de causales o solo el texto de la carta? | Solo `invoice_cases.reason_text`, con 13,225 textos distintos. Algunos administrativos empiezan con un código numérico (`153.`, `950.`); los médicos con "Otras observaciones de auditoria medica" | `invoice_cases`: reason_text; `reason_types`: description; `invoice_drafts`: reason_text; `bedrock_percentage`: percentage |
| 1.22 | B | Rangos de **importe**, y **ejemplos** del requerimiento (6,320 devoluciones, S/ 204,500): ¿son ilustrativos o corresponden a un periodo real? | No cuadran con nuestras cifras (19,819 casos, S/ 42.6 M) | `invoices`: omni_amount |

---

## 2. Tablas del portal: `invoice_cases`

| # | Prio | Consulta | Evidencia | Tablas y campos |
|---|---|---|---|---|
| 2.1 | B | `reason_types` confirma 1 = `MEDICAL` y 2 = `ADMIN`. ¿Habrá un tercer tipo o una bandera aparte para las devoluciones Mixtas? | 15,058 casos médicos y 5,172 administrativos. `reason_types` solo tiene 2 filas | `reason_types`: id, code, description; `invoice_cases`: id_reason_type; `workflow_rule_sets`: id_reason_type |
| 2.2 | M | ¿Qué diferencia hay entre `id_rule_set` y `id_reason_type`? | Son idénticos en las 20,230 filas | `invoice_cases`: id_rule_set, id_reason_type; `workflow_rule_sets`: id |
| 2.3 | M | ¿Qué significan `observation = REENTRY` y `DUPLICATED`? ¿Cómo y cuándo se asignan? | Las facturas con más de un caso son casi siempre `NO_OBS + REENTRY` (714) o `NO_OBS + DUPLICATED` (437) | `invoice_cases`: observation, id_invoice, id_return_letter |
| 2.4 | M | Confirmar: `reception_date_source = SAP` ¿indica que se usa `omni_insurer_reception_date` para calcular `is_out_of_date` aunque no se guarde la fecha en el caso? ¿Por qué no se guarda? | `IA_LETTER` 17,608 (fecha leída de la carta); `SAP` 2,132 sin fecha; `MANUAL` 472; nulo 18. Los casos `SAP` sí tienen `omni_insurer_reception_date` en `invoices` (2,124 de 2,132) | `invoice_cases`: reception_date_source, invoice_reception_date; `invoices`: omni_insurer_reception_date |
| 2.5 | M | ¿Qué fecha guarda `invoice_reception_date` (recepción de la factura por la aseguradora) y por qué difiere de `invoices.invoice_reception_date`? | 18,080 pobladas aquí vs 6,415 en `invoices`; coinciden en 6,837 y difieren en 131 | `invoice_cases`: invoice_reception_date; `invoices`: invoice_reception_date |
| 2.6 | M | ¿`iafas_letter_date` es la fecha impresa en la carta de la aseguradora? | Pobladas al 100%; en promedio 1.1 días antes de la llegada de la carta al portal (rango de -61 a 349) | `invoice_cases`: iafas_letter_date; `invoices`: iafas_letter_date; `return_letters`: created_at |
| 2.7 | M | ¿Cuándo se crea un caso respecto de la carta? ¿Por qué hay diferencias de hasta 122 días? | `invoice_cases.created_at` menos `return_letters.created_at`: promedio 8.8 días, máx 122 | `invoice_cases`: created_at; `return_letters`: created_at |
| 2.8 | M | ¿Qué ocurre cuando un usuario desactiva un caso (`status = false`)? ¿Se pueden reactivar? | 411 casos; `deactivation_reason` siempre `DEACTIVATED_BY_USER`. Estados al desactivar: 1 (310), 2 (18), 5 (83) | `invoice_cases`: status, deactivated_at, deactivated_by, deactivation_reason, current_state_id |
| 2.9 | B | ¿`priority` se usará? | Siempre `0` | `invoice_cases`: priority |
| 2.10 | B | ¿`assigned_user_id = 0` significa sin asignar? ¿A qué tabla apunta? | 0 en 17,360 filas; 25 usuarios distintos en casos activos | `invoice_cases`: assigned_user_id; `temp_users`: id |

## 3. Tablas del portal: `workflow_states`, `case_history`, `case_record`

| # | Prio | Consulta | Evidencia | Tablas y campos |
|---|---|---|---|---|
| 3.1 | A | ¿Por qué 176 casos tienen un `current_state_id` distinto del último estado de `case_history`? ¿El regreso a "pendiente de asignar" se registra? | 173 de los 176 están hoy en estado 1 sin registro del regreso. Afecta la reconstrucción de casos abiertos por mes | `invoice_cases`: current_state_id; `case_history`: to_state_id, timestamp |
| 3.2 | M | ¿Qué hace cada regla (`id_workflow_rule`)? Faltan `workflow_rules` y `workflow_rule_sets` | Reglas vistas: 2 (1→2), 3 (2→3), 4 (3→4), 5 (5→6), 6 (6→7), 7 (7→8) | `case_history`: id_workflow_rule, from_state_id, to_state_id; `workflow_rules`; `workflow_rule_sets` |
| 3.3 | M | ¿Se usa realmente el estado **En proceso**? ¿La transición a En proceso y a Completado ocurre automática o con un solo clic? | En `case_history` la diferencia entre ambas transiciones es de menos de una hora en promedio. Solo 13 casos están hoy en estado 3 | `case_history`: id_workflow_rule (reglas 3 y 4), timestamp; `workflow_states`: code; `invoice_cases`: current_state_id |
| 3.4 | M | ¿`workflow_states.name` del estado 8 ("Auditor de asignar") es correcto? ¿Por qué solo existe un estado para el Auditor? | Solo 2 casos activos en estado 8. Los otros estados Auditor no existen | `workflow_states`: id 8, name; `invoice_cases`: current_state_id |
| 3.5 | M | ¿Los casos pasan de Armador a Auditor y de Auditor a Ejecutivo? ¿Cuál es el flujo médico completo? | Solo vemos 24 transiciones 5→6, 10 de 6→7 y 3 de 7→8 | `case_history`: reglas 5 a 7; `workflow_rules`; `workflow_states`: ids 5 a 8 |
| 3.6 | M | `performed_by_user` tiene mayúsculas inconsistentes (`JCUMPA` y `jcumpa`) y un username que no existe en `temp_users` (`bhuaman`; existe `bhuamanz`). ¿Se puede normalizar en origen? | `assigned_user_id` = `temp_users.id` en los 25 usuarios asignados (resuelto). `performed_by_user` coincide con el usuario asignado en 2,860 de 2,890 asignaciones | `case_history`: performed_by_user; `temp_users`: id, user_name; `invoice_cases`: assigned_user_id |
| 3.7 | M | ¿Qué significa el prefijo `ext_` en los usuarios? ¿Son externos o tercerizados? ¿Se incluyen en la productividad? | 15 de los 27 usernames | `temp_users`: user_name, profiles; `case_history`: performed_by_user |
| 3.8 | B | ¿`case_history.comments` se llenará? | 100% vacío | `case_history`: comments |
| 3.9 | B | ¿`case_record` existe solo para los casos trabajados? ¿Qué significa `current_step` (0 a 3)? | 3,028 filas (15% de los casos); `current_step`: 2 (2,404), 0 (616), 1 (7), 3 (1) | `case_record`: current_step, id_invoice_case |
| 3.10 | M | ¿`step_data.step2.formData.proceeds` (procede o no procede) se necesita en el tablero? | Hay otros campos en `details` (`fixCopay`, `attachDocs`, `fixDeductible`, `insertPackage`, `attachGuarantee`, `approvedByConcurrency`) que no están en el requerimiento | `case_record`: step_data (step2.formData.proceeds) |
| 3.11 | A | **Seguridad:** `step_data.step3.finalPdf` guarda URLs prefirmadas de S3 con credenciales temporales (`X-Amz-Security-Token`). ¿Se pueden quitar de la base o enmascarar antes de exportar? | Aparecen en la extracción de `case_record`. Caducan a los 15 minutos, pero no deberían persistir | `case_record`: step_data (step3.finalPdf) |

## 4. Tablas del portal: `return_letters`

| # | Prio | Consulta | Evidencia | Tablas y campos |
|---|---|---|---|---|
| 4.1 | A | ¿`source = DRIVE` es la **carga manual por Excel**? ¿Cómo llega la carta (Drive, formulario)? | MAIL 5,216; DRIVE 4,012. Las cartas DRIVE tienen `upload_by_user_id` | `return_letters`: source, upload_by_user_id, s3_path |
| 4.2 | M | ¿Por qué `id_insurance_company` está poblada solo en 3,211 cartas, todas DRIVE? ¿Cómo se identifica la aseguradora en las cartas por correo? | Las MAIL no tienen aseguradora; hoy la tomamos de `invoices.id_insurance_company` | `return_letters`: id_insurance_company, source, id_insurance_blueprint; `invoices`: id_insurance_company |
| 4.3 | M | Confirmar que `return_letters.id_insurance_blueprint` se une con `insurance_blueprints.blueprint_id` (no con `id`) y que `insurance_blueprints.insurance_company_id` guarda el **código** de `insurance_companies` | Con `blueprint_id` la aseguradora coincide en 3,211 de 3,211 cartas; con `id` solo en 12. Hay 41 cartas sin blueprint | `return_letters`: id_insurance_blueprint; `insurance_blueprints`: blueprint_id, id, insurance_company_id; `insurance_companies`: code |
| 4.4 | M | ¿Una carta puede traer varias facturas? ¿Cuál es el máximo esperado? | Mediana 1 caso por carta, p90 3, máx 69 | `invoice_cases`: id_return_letter; `return_letters`: id |
| 4.5 | M | ¿Qué significan `BEDROCK_INVOICES_LOW_CONFIDENCE`, `BEDROCK_MAX_LIMIT_PAGES` y `BEDROCK_EMPTY_LETTER`? ¿Qué se hace con esas cartas luego? | 778 cartas con error, ninguna con casos. `process_error_detail` está vacío | `return_letters`: process_error, process_status; `bedrock_percentage`: error, percentage |
| 4.6 | M | ¿Cuál es la diferencia entre `state = false` y `deactivation_reason`? ¿Qué cartas pueden reemplazarse (`replaces_letter_id`)? | 718 con `state = false` (690 con motivo). `replaces_letter_id` y `replaced_by_letter_id` vacíos | `return_letters`: state, deactivation_reason, deactivated_at, replaces_letter_id, replaced_by_letter_id |
| 4.7 | B | ¿`letter_number` es único por aseguradora? | 7,851 distintos en 8,291 pobladas; el valor `26` aparece 223 veces | `return_letters`: letter_number, id_insurance_company |
| 4.8 | B | ¿`original_file_name` se puede usar para cruzar con la factura? | Contiene números de factura en varios nombres (ej. `F74500004544 26-0152867.PDF`) | `return_letters`: original_file_name; `invoices`: invoice_number |
| 4.9 | M | `gmail_emails`: ¿por qué hay 129 correos sin cartas y 11 `message_id` repetidos? ¿Qué significa `processing_attempts = 0` con `process_status = SUCCESS` (1,705 correos)? | 5,138 correos; 5,216 cartas MAIL apuntan a 5,009 correos. La carta se crea en mediana 5 minutos después de `date_received` | `gmail_emails`: id, message_id, process_status, processing_attempts; `return_letters`: id_gmail_email |

## 5. Tablas del portal: `invoices`

| # | Prio | Consulta | Evidencia | Tablas y campos |
|---|---|---|---|---|
| 5.1 | A | ¿`omni_last_invoice_status` es el **estado SAP** (Recibido, Devuelto, Emitido, Enviado, Conciliado)? ¿Por qué no aparece Conciliado? | Valores: RECIBIDO 10,282; DEVUELTO 8,454; ENVIADO 23; EMITIDO 5; vacío 56 | `invoices`: omni_last_invoice_status, omni_last_invoice_status_date |
| 5.2 | A | ¿Qué significa `omni_invoice_status` (COBRADO / PENDIENTE / NO EXISTE / ANULADO)? ¿Qué es COBRADO y por qué hay 5,748 facturas DEVUELTO y COBRADO a la vez? | COBRADO 11,742; PENDIENTE 7,017; NO EXISTE 56; ANULADO 5. El 31% de la tabla es DEVUELTO + COBRADO | `invoices`: omni_invoice_status, omni_last_invoice_status, omni_cn_amount |
| 5.3 | A | ¿`omni_amount` es bruto o neto de nota de crédito? ¿Incluye IGV? | 40.2 M en 18,764 facturas; hay 76 notas de crédito mayores que la factura y 5,691 iguales | `invoices`: omni_amount, omni_cn_amount, omni_cn_date |
| 5.4 | M | Confirmar que `invoices.id_insurance_company` = `insurance_companies.id` (16 aseguradoras) y explicar por qué no coincide 1 a 1 con `omni_plan` (el id 3 Pacífico EPS incluye planes de Rimac y Mapfre). ¿Es la aseguradora que se factura y no el plan del paciente? | `omni_insurer` y `omni_insurer_id` siguen vacíos | `invoices`: id_insurance_company, omni_plan, omni_insurer, omni_insurer_id; `insurance_companies`: id, name |
| 5.5 | M | Confirmar que `invoices.id_site` = `sites.id` y que cada sitio agrupa varias sedes Omni (`omni_head_quarter`) | 7 sitios y 12 sedes. `id_site = 1` (Oncocenter) agrupa cinco sedes "Sede OC ..." | `invoices`: id_site, omni_head_quarter, omni_head_quarter_id; `sites`: id, name, code |
| 5.6 | M | ¿Qué son los **56 registros `NO EXISTE`** y por qué están en el portal? ¿Se pueden excluir? | Sin ningún dato Omni. Generan 56 casos (37 activos, que son los casos activos sin monto). 19 de los 20 `invoice_number` repetidos incluyen una fila `NO EXISTE` | `invoices`: omni_invoice_status, invoice_number; `invoice_cases`: status, id_invoice |
| 5.7 | M | ¿Cómo se llega a tener facturas con el mismo `invoice_number` (20) o `omni_encounter` en varias facturas (550)? ¿Es refacturación? | Por ejemplo, dos facturas con series distintas, mismo monto, servicio y estado COBRADO | `invoices`: invoice_number, invoice_number_normalized, omni_encounter |
| 5.8 | M | ¿Cuál es la diferencia entre `omni_insurer_send_date` y `omni_insurer_reception_date`? ¿Y entre estas y `invoice_reception_date`? | Casi siempre idénticas (difieren en 78 filas); `omni_insurer_reception_date` coincide con `omni_last_invoice_status_date` en 10,365 filas | `invoices`: omni_insurer_send_date, omni_insurer_reception_date, omni_last_invoice_status_date; `invoice_cases`: invoice_reception_date |
| 5.9 | M | ¿Hay fecha de **cobro** o de **conciliación**? ¿En qué tabla? | Para ciclo de efectivo solo existe el estado COBRADO, sin fecha | `invoices`: omni_invoice_status, omni_cn_date; `sap_bw-zfgl_o05.csv`: 0clear_date |
| 5.10 | M | ¿Por qué las cartas de **Sanitas** casi nunca traen la fecha de recepción de la factura y se usa la fecha SAP? | En `invoice_cases`, Mapfre sí tiene la fecha leída de la carta (aseguradora 5: 1,008 de 1,065 `IA_LETTER`; aseguradora 6: 474 de 485), pero Sanitas (aseguradora 7) tiene 1,271 de 1,323 casos con `reception_date_source = SAP` y sin fecha guardada. En `invoices` Mapfre y Sanitas casi no tenían fecha | `invoice_cases`: reception_date_source, invoice_reception_date; `invoices`: id_insurance_company |
| 5.11 | M | ¿Qué significa `omni_company` ` INDIVIDUAL` (con espacio) y los nombres de empresa duplicados ("X X")? ¿Y los nombres de paciente duplicados? | 1,032 `INDIVIDUAL`; 1,007 empresas y 1,156 pacientes con nombre duplicado | `invoices`: omni_company, omni_patient_name |
| 5.12 | M | ¿`omni_opening_encounter_time` está en UTC o en hora de Perú? | Termina en `Z` (UTC) | `invoices`: omni_opening_encounter_time |
| 5.13 | B | ¿Para qué sirven `state`, `is_out_of_date`, `benefit_type`, `process_stage` y `process_status` de `invoices`? ¿Qué otros valores toman? | Constantes: `true`, `false`, `false`, `OMNICHANNEL_VALIDATE`, `SUCCESS` | `invoices`: state, is_out_of_date, benefit_type, process_stage, process_status |
| 5.14 | B | ¿Se llenarán `omni_coverage`, `omni_insurer`, `omni_insurer_id`, `omni_benefit`, `omni_invoice_iso_date`, `process_error*` y `reception_date_source`? | Vacías en las 18,820 filas | `invoices`: omni_coverage, omni_insurer, omni_insurer_id, omni_benefit, omni_invoice_iso_date, process_error, process_error_detail, process_error_at, reception_date_source |
| 5.15 | B | ¿Cuál es el significado de `omni_service`, de los prefijos (`DEL`, `VSU`, `ACH`, `BEL`, `MIR`, `AGC`, `CEM`, `CAN`, `SVM`, `OSB`, `CRE`, `PIU`, `SBO`) y de valores como `SBO*ONCOLOGIA` o `BEN*LABORATORIO`? | 494 servicios distintos | `invoices`: omni_service |
| 5.16 | B | ¿Cuáles son los formatos válidos de `invoice_number` y cuál es la regla de normalización? | 6 formatos; `invoice_number_normalized` repite 24 valores | `invoices`: invoice_number, invoice_number_normalized |
| 5.17 | B | ¿Qué tipos de documento tiene `omni_patient_document` (DNI, CE, pasaporte)? | 8 dígitos 18,289; otros largos de 5 a 12 | `invoices`: omni_patient_document, nhc |
| 5.18 | B | `omni_closing_encounter_date` nulo en 518 facturas y 35 con emisión anterior al cierre: ¿es un error de origen? | CEX 510, HOSP 8 | `invoices`: omni_closing_encounter_date, omni_invoice_issue_date, omni_opening_encounter_date |

## 6. Carga y partición

| # | Prio | Consulta | Tablas y campos |
|---|---|---|---|
| 6.1 | A | ¿Se puede **conservar historial de las tablas** (foto diaria o tabla de eventos)? `invoices` solo muestra el estado actual (SAP), así que las devoluciones por mes de meses pasados cambian con el tiempo | `invoices`, `invoice_cases`, `case_history` y el resto de las tablas: partition_0..3 |
| 6.2 | M | ¿Cada partición (`partition_0..3` = año/mes/día/corrida) es una foto completa o incremental? ¿Qué es `run_06`? | Todas las tablas: partition_0, partition_1, partition_2, partition_3 |
| 6.3 | M | ¿Por qué `updated_at` de las facturas es mayormente del mismo día (9,714 de 18,820 el 2026-11-19)? ¿Todas se refrescan a diario? | `invoices`: updated_at |
| 6.4 | B | Ya recibimos las 18 tablas de la BD. ¿Hay otras fuentes que alimenten el portal (por ejemplo, la tabla donde se registra la devolución Mixta, el bloqueo o la carga manual por Excel)? | Las 18 tablas de la BD |

## 7. Extracto SAP BW (`sap_bw-zfgl_o05.csv`)

| # | Prio | Consulta | Evidencia | Tablas y campos |
|---|---|---|---|---|
| 7.1 | A | ¿Qué proceso representa este extracto? ¿Se esperaba que cruzara con las facturas? | 186 líneas, 39 asientos `FT NEG` (factura negociable), con débito a `4212000001` y crédito a una cuenta `1041001xxx`. Parece un pago a proveedores o financieras, no una cobranza | `sap_bw-zfgl_o05.csv`: 0gl_account, zgl_tpos, 0comp_code, 0ac_doc_no |
| 7.2 | A | ¿Existe un extracto SAP de **cuentas por cobrar de clientes** donde la referencia (`0ab_xblnr`) sea el número de factura? | `0ab_xblnr` es igual al número de asiento (`0ac_doc_no`), `0ref_doc_no` está vacío y ningún número de asiento aparece en `invoices` | `sap_bw-zfgl_o05.csv`: 0ab_xblnr, 0ref_doc_no; `invoices`: invoice_number_normalized |
| 7.3 | M | ¿Hay una tabla que indique el estado Conciliado y la fecha de compensación de las facturas devueltas? | Hoy `invoices` no tiene el estado Conciliado | `invoices`: omni_last_invoice_status (falta la tabla SAP de cuentas por cobrar) |

---

## Resumen de lo que más urgen (reunión)

1. Definición de Total de devoluciones, fecha de recepción de la devolución y regla de Dentro de fecha (1.1 a 1.3).
2. Bandera Mixto, importe reclamado y estados de completado del flujo médico (1.4, 1.5, 1.10).
3. Los 6,220 casos médicos antiguos en `ADMIN_PENDING_ASSIGNMENT` y el historial de estados (1.11, 3.1).
4. Catálogos: `insurance_companies`, `sites`, `reason_types`, `temp_users`, más `invoice_drafts` y `lambda_errors` para facturas con error (5.4, 5.5, 1.14, 6.4).
5. Significado de `omni_last_invoice_status`, `omni_invoice_status` y `omni_amount` (5.1 a 5.3).
6. Aviso de seguridad por las URLs prefirmadas en `case_record` (3.11).

---

## 8. Consultas nuevas tras recibir las 12 tablas restantes

Las tablas `sites`, `insurance_companies`, `reason_types`, `temp_users`, `workflow_rules`, `workflow_rule_sets`, `insurance_blueprints`, `gmail_emails`, `invoice_drafts`, `bedrock_percentage`, `lambda_errors` y `_prisma_migrations` ya se analizaron (detalle en `modelo_datos_devoluciones.md`, sección 7). Resolvieron varias dudas anteriores (marcadas arriba) y abrieron las siguientes.

### 8.1 `invoice_drafts`

| # | Prio | Consulta | Evidencia | Tablas y campos |
|---|---|---|---|---|
| 8.1.1 | A | ¿Cuál es el ciclo de vida de un draft? ¿Qué significa `process_status = ERROR` y cuándo pasa a ser una factura en `invoices`? | 7,415 SUCCESS y 7,132 ERROR. De las 6,997 claves (carta + factura) solo ERROR, 5,075 ya existen en `invoices` y 1,922 no | `invoice_drafts`: process_status, invoice_number, id_return_letter; `invoices`: invoice_number |
| 8.1.2 | A | ¿El indicador **Facturas con errores** (bandeja) corresponde a los drafts ERROR sin factura, a todos los ERROR o a otra cosa? ¿Cómo se obtiene su **importe**? | `invoice_drafts` no tiene monto. Sin factura en `invoices` no hay `omni_amount` | `invoice_drafts`: process_status, invoice_number; `invoices`: omni_amount; `return_letters` |
| 8.1.3 | M | ¿Por qué solo 3,391 de las 8,325 cartas con casos tienen drafts? ¿Los drafts se purgan o solo se guardan algunas cartas? | 4,934 cartas con casos no tienen drafts; 589 cartas con drafts no tienen casos | `invoice_drafts`: id_return_letter; `invoice_cases`: id_return_letter |
| 8.1.4 | M | ¿Por qué hay 133 drafts ERROR sin `invoice_number` y formatos incompletos (`F777`, `F774`, sin prefijo `F.`)? ¿Son errores de lectura de la IA? | 133 sin número; 56 con menos de 10 caracteres | `invoice_drafts`: invoice_number, process_status |
| 8.1.5 | B | ¿`id_reason_type` y `reason_text` de los drafts son los mismos que se copian a `invoice_cases`? | 851 drafts sin tipo (551 ERROR y 300 SUCCESS) | `invoice_drafts`: id_reason_type, reason_text; `invoice_cases`: id_reason_type, reason_text |

### 8.2 `workflow_rules`, `workflow_states` y usuarios

| # | Prio | Consulta | Evidencia | Tablas y campos |
|---|---|---|---|---|
| 8.2.1 | A | La regla 2 (asignar) exige rol `supervisor`, pero en el historial la registra el ejecutivo asignado. ¿La asignación la hace el supervisor, el propio ejecutivo (autoasignación) o un proceso? | 2,860 de 2,890 asignaciones aparecen a nombre del ejecutivo asignado. Los usuarios con perfil supervisor casi no aparecen en el historial | `workflow_rules`: required_role, action_name (regla 2); `case_history`: performed_by_user; `temp_users`: profiles |
| 8.2.2 | A | ¿Cuándo se definirán las reglas de bloqueo, reasignación y regreso a "pendiente de asignar"? `workflow_rules` solo tiene 6 reglas | Faltan para Eficiencia del proceso. Explican por qué no se registran los 176 casos con estado distinto del historial | `workflow_rules`; `case_history`; `invoice_cases`: current_state_id |
| 8.2.3 | A | ¿Cuál es el flujo médico completo? La regla 7 (`auditor_complete`, requiere rol builder) lleva a "Auditor de asignar" y no hay reglas posteriores ni estado final | Solo 24, 10 y 3 transiciones médicas registradas | `workflow_rules` (reglas 5 a 7); `workflow_states` (ids 5 a 8); `case_history` |
| 8.2.4 | M | Los pasos médicos (reglas 5 a 7) los ejecutaron usuarios `exe-admin`, no los 3 usuarios con perfil builder ni el auditor. ¿Fue una prueba piloto? ¿Esos casos cuentan en los indicadores? | 37 eventos médicos en total | `case_history`: performed_by_user (reglas 5 a 7); `temp_users`: profiles |
| 8.2.5 | M | ¿Qué es el usuario `default` (id 0) y los 2 usuarios sin perfil? ¿`assigned_user_id = 0` equivale a `default`? | `temp_users` tiene 3 usuarios sin perfil. 17,360 casos con `assigned_user_id = 0` | `temp_users`: id 0, user_name, profiles; `invoice_cases`: assigned_user_id |
| 8.2.6 | M | ¿Un usuario con dos perfiles (builder y supervisor) cuenta en ambos roles en el detalle por Rol? | 2 usuarios con `builder` y `supervisor` | `temp_users`: profiles |
| 8.2.7 | B | ¿Los perfiles se llaman `exe-admin` en `temp_users` y `exe_return_admin` en `workflow_rules`? ¿Es el mismo rol (Ejecutivo)? | Nombres distintos para el mismo concepto | `temp_users`: profiles; `workflow_rules`: required_role |

### 8.3 `insurance_companies` e `insurance_blueprints`

| # | Prio | Consulta | Evidencia | Tablas y campos |
|---|---|---|---|---|
| 8.3.1 | A | ¿`reception_max_days` es el plazo contractual en días calendario para que la aseguradora comunique devoluciones (15 para Rimac, Mapfre y Sanitas; 20 para el resto)? ¿Aplica a todos los tipos de atención? | Explica `is_out_of_date` (99.9%). Rimac, Mapfre y Sanitas = 15 días; todas las demás 20 | `insurance_companies`: reception_max_days; `invoice_cases`: is_out_of_date |
| 8.3.2 | M | ¿Qué aseguradoras no tienen cartas todavía (La Protectora, Oncosalud, Oncocenter, La Positiva Seguros)? ¿Por qué `invoices` no tiene facturas con id 9 a 13? | En casos activos no hay aseguradoras 9, 10, 11, 12 ni 13 | `insurance_companies`: id 9 a 13; `invoices`: id_insurance_company |
| 8.3.3 | M | `parsing_rules` y `format_regex_rule` de `insurance_companies` están vacíos. ¿Se usan? ¿Se llenarán? | 16 de 16 vacíos | `insurance_companies`: parsing_rules, format_regex_rule |
| 8.3.4 | M | ¿Por qué hay dos plantillas para Rimac (`rimac-4` Rimac Seguros y Rimac EPS) y dos para Chubb (antiguo y nuevo)? ¿Qué diferencia hay? ¿Y `sima-sedapal` para SIMA y Sedapal? | 16 plantillas con nombres repetidos | `insurance_blueprints`: blueprint_name, display_name, insurance_company_id |
| 8.3.5 | B | `blueprint_arn` en `insurance_blueprints` contiene el id de la cuenta AWS. ¿Debe enmascararse en los extractos que se comparten? | Solo informativo | `insurance_blueprints`: blueprint_arn |

### 8.4 `gmail_emails`, `return_letters`, `bedrock_percentage` y `lambda_errors`

| # | Prio | Consulta | Evidencia | Tablas y campos |
|---|---|---|---|---|
| 8.4.1 | M | ¿Cuándo se crea la carta DRIVE respecto de la fecha en que el usuario sube el archivo? ¿Hay otra fecha de recepción para la carga manual? | Solo `return_letters.created_at`; `upload_by_user_id` en 4,012 cartas | `return_letters`: created_at, source, upload_by_user_id |
| 8.4.2 | M | ¿Qué significa `bedrock_percentage.error` (`INVOICE`, `INVOICE_DRAFT`, `BEDROCK_EMPTY_LETTER`)? ¿Son las etapas en las que se evalúa la confianza? | 5,022, 3,939 y 2 filas. 8,963 filas para 8,961 cartas | `bedrock_percentage`: error, percentage |
| 8.4.3 | M | ¿Cuál es el umbral de confianza para rechazar una factura leída (el mensaje menciona 50%)? ¿Se puede exponer el porcentaje como indicador de calidad? | Mensajes como "campo obligatorio faltante: `recepcionDate`" (372) y confianza menor a 50% | `bedrock_percentage`: percentage (message, columns) |
| 8.4.4 | M | ¿Qué se hace con las 181 cartas con más de 20 páginas (`BEDROCK_MAX_LIMIT_PAGES`)? ¿Se procesan a mano? | 187 cartas con ese error; `lambda_errors` registra 181 PDF con más de 20 páginas | `return_letters`: process_error; `lambda_errors`: error_message |
| 8.4.5 | B | `lambda_errors` no tiene id de carta, solo texto. ¿Se puede agregar `id_return_letter`? | 53 de 269 mensajes con UUID coinciden con una carta (todas en SUCCESS) | `lambda_errors`: error_message, lambda_name |
| 8.4.6 | B | ¿Existe una tabla o proceso de carga manual de Excel (el requerimiento la menciona como parte del Canal de origen)? | El canal Carga manual hoy se deduce de `source = DRIVE` | `return_letters`: source, upload_by_user_id |

### 8.5 Historia del esquema (`_prisma_migrations`)

| # | Prio | Consulta | Evidencia | Tablas y campos |
|---|---|---|---|---|
| 8.5.1 | M | `is_out_of_date`, `iafas_letter_date` (2026-07-15 y 07-16) y `reception_date_source` (2026-07-02) se agregaron a `invoice_cases` a mitad de año. ¿Los casos de febrero a julio se rellenaron con las mismas reglas? | Los casos creados antes de esas fechas tienen los campos poblados al 100% (`iafas_letter_date`) | `_prisma_migrations`: migration_name; `invoice_cases`: is_out_of_date, iafas_letter_date, reception_date_source |
| 8.5.2 | B | ¿Existen migraciones con nombre vacío (`20260219150455`, `20260317164921`, `20260703204426`)? ¿Qué cambiaron? | 3 migraciones sin nombre | `_prisma_migrations`: migration_name, logs |

### 8.6 Privacidad y seguridad

| # | Prio | Consulta | Tablas y campos |
|---|---|---|---|
| 8.6.1 | A | `case_record.step_data` guarda URLs prefirmadas de S3 con credenciales temporales. ¿Se pueden quitar de la base o enmascarar? (ver 3.11) | `case_record`: step_data |
| 8.6.2 | M | `gmail_emails` (remitentes, destinatarios, asuntos), `invoices` (nombre y documento del paciente) y `bedrock_percentage` (valores leídos de la carta) tienen datos personales. ¿Existe una versión enmascarada para análisis, o un lineamiento de qué columnas se pueden compartir fuera del ambiente productivo? | `gmail_emails`: from_address, to_address, subject; `invoices`: omni_patient_name, omni_patient_document; `bedrock_percentage`: percentage |
| 8.6.3 | B | `lambda_errors.error_detail` puede traer información técnica interna. ¿Hay política sobre su exposición? | `lambda_errors`: error_detail |

### 8.7 Complementos (detectados al revisar este archivo)

| # | Prio | Consulta | Evidencia | Tablas y campos |
|---|---|---|---|---|
| 8.7.1 | M | `sites.code` (1210, 1400, 1610, 1620, 1630, 1640, 1650) coincide con la sociedad (`0comp_code`) del extracto SAP BW. ¿Es el mismo código de sociedad? ¿Qué son las sociedades 1500 y 1660 del extracto, que no están en `sites`? | 7 de las 9 sociedades del extracto coinciden. Es la única relación posible entre SAP y las tablas del portal, a nivel de sede | `sites`: code; `sap_bw-zfgl_o05.csv`: 0comp_code |
| 8.7.2 | M | ¿Por qué las cartas de **Rimac EPS** llegan casi todas por DRIVE (carga manual) y casi no por correo? | 2,418 cartas de Rimac EPS en DRIVE (código 04) frente a 182 correos de dominio rimac.com.pe en total | `return_letters`: source, id_insurance_blueprint; `bedrock_percentage`: insurance_company_code; `gmail_emails`: from_address |
| 8.7.3 | B | Hay correos de remitentes que no son aseguradoras (medi-k.com.pe, qualitatasesoria.com, auna.org, medahome.com.pe). ¿Qué son y generan devoluciones? | 66, 64, 6 y 144 correos respectivamente | `gmail_emails`: from_address |
| 8.7.4 | B | ¿Se deben incluir en el tablero las facturas emitidas antes de 2026? | 112 facturas con `omni_invoice_issue_date` anterior al 2026-01-01, y fechas de apertura de atención desde 2020 | `invoices`: omni_invoice_issue_date, omni_opening_encounter_date |
