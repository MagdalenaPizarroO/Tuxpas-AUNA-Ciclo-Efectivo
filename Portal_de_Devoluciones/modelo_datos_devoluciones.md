# Modelo de datos del Portal de devoluciones: tablas, uniones y cobertura de indicadores

Base para análisis. Complementa `invoices_schema.md` (detalle de columnas de `invoices`) y `Portal de devoluciones indicadores.tsv` (requerimiento con la cobertura por indicador).

Fuente: carpeta `tablas devoluciones/` (extracción única, partición `2026/11/19/run_06`). Primera ronda: `invoice_cases`, `invoices`, `return_letters`, `case_history`, `case_record`, `workflow_states`. Segunda ronda: los catálogos y las demás tablas (sección 7). El significado de cada campo es **inferido**. Cada hallazgo indica su nivel de confianza.

> **Las secciones 2 a 6 corresponden a la primera ronda. Donde la sección 7 las contradice o completa (regla de `is_out_of_date`, usuarios, catálogos, blueprints, errores), vale la sección 7.**

## 1. Cambio de enfoque respecto del análisis anterior

- **`invoices` no es el universo de facturas de Auna: son solo facturas devueltas.** Las 18,820 filas tienen al menos un caso en `invoice_cases` (0 facturas sin caso). El archivo `tablas devoluciones/invoices.csv` es idéntico en perfil al `invoices-all.csv` analizado antes.
- **La tabla central de devoluciones es `invoice_cases`** (20,230 filas, un caso por factura y carta). `invoices` aporta monto, sede, aseguradora, tipo de atención y estado SAP, y se une por `invoice_cases.id_invoice`.
- Por eso la hipótesis anterior (base de devoluciones = facturas con `omni_last_invoice_status = DEVUELTO`) **queda descartada**. Solo 8,454 de 18,820 facturas están hoy en estado SAP DEVUELTO. El resto ya avanzó en SAP (RECIBIDO 10,282, ENVIADO 23, EMITIDO 5) tras la devolución. El estado SAP es un atributo de la factura devuelta (filtro Estado SAP), no la definición de devolución.

## 2. Mapa de uniones

```
return_letters (carta)  1 ──< N  invoice_cases (caso)  N >── 1  invoices (factura)
                                     │ 1                         │
                      ┌──────────────┼───────────────┐           ├─ id_site ........... sites            (pendiente)
                      N              1               N           └─ id_insurance_company insurance_companies (pendiente)
                case_history     case_record      workflow_states (current_state_id, from/to_state_id)
```

| Unión | Cardinalidad | Verificación |
|---|---|---|
| `invoice_cases.id_invoice` -> `invoices.id` | N:1 | 0 huérfanos; 18,820 facturas distintas. 17,543 facturas con 1 caso, 1,155 con 2, 112 con 3, 9 con 4, 1 con 5 |
| `invoice_cases.id_return_letter` -> `return_letters.id` | N:1 | 0 huérfanos; 8,325 cartas con casos; mediana 1 caso por carta, máx 69 |
| `invoice_cases.current_state_id` -> `workflow_states.id` | N:1 | Los 8 estados se usan |
| `case_history.id_invoice_case` -> `invoice_cases.id` | N:1 | 0 huérfanos; 3,036 casos con historial |
| `case_record.id_invoice_case` -> `invoice_cases.id` | 1:1 | 0 huérfanos; 3,028 casos (los que se trabajaron en el portal) |
| `case_history.from_state_id`, `to_state_id` -> `workflow_states.id` | N:1 | Coherente |
| `return_letters.id_gmail_email` -> `gmail_emails` | N:1 | **Tabla pendiente**. 5,216 cartas con id (todas MAIL), 5,009 correos distintos |
| `return_letters.id_insurance_blueprint` -> `insurance_blueprints` | N:1 | **Tabla pendiente** |
| `invoices.id_site`, `invoices.id_insurance_company` | N:1 | **Catálogos `sites` e `insurance_companies` pendientes** |
| `assigned_user_id` / `performed_by_user` -> usuarios | N:1 | **Tabla `temp_users` pendiente**. Ver 4.4 |
| `sap_bw-zfgl_o05.csv` | sin unión | No tiene llave común con ninguna de estas tablas (ver anexo de `invoices_schema.md`) |

Para unir con `invoices` usar `invoice_cases.id_invoice` (no `invoice_number`, que tiene 20 repetidos y 6 formatos).

## 3. Reglas de conteo recomendadas

- **Caso activo:** `invoice_cases.status = true` (19,819 de 20,230). Los 411 desactivados (`deactivation_reason = DEACTIVATED_BY_USER`) se excluyen.
- **Facturas distintas entre casos activos:** 18,556. Hay más casos que facturas por reingresos y duplicados.
- **`observation`:** `NO_OBS` 18,807 (18,528 activos), `REENTRY` 863 (861 activos), `DUPLICATED` 559 (429 activos), `INDETERMINATE` 1. Las facturas con más de un caso son casi siempre `NO_OBS + REENTRY` (714) o `NO_OBS + DUPLICATED` (437). Decidir si Total devoluciones cuenta casos (19,819), casos sin duplicados (19,390) o facturas.
- **Monto:** `invoices.omni_amount` vía `id_invoice`. 37 casos activos no tienen monto (facturas `NO EXISTE`). Si una factura tiene varios casos, su monto se repite en cada caso.
- **Fecha de recepción de la devolución en el portal (propuesta):** `return_letters.created_at`. Alternativas: `invoice_cases.created_at` (en promedio 8.8 días después, máx 122) o `iafas_letter_date` (fecha de la carta, en promedio 1.1 días antes de `created_at`). Confirmar con el cliente.

## 4. Tablas

### 4.1 `invoice_cases` (20,230 filas): el caso de devolución

| Columna | Significado probable | Confianza | Perfilado |
|---|---|---|---|
| `id` | PK del caso | Alta | |
| `id_invoice` | FK a `invoices.id` | Alta | 18,820 distintos |
| `id_return_letter` | FK a `return_letters.id` (UUID) | Alta | 8,325 distintos |
| `id_reason_type` | Tipo de devolución. 1 = Médico, 2 = Administrativo (inferido de `workflow_states` y de `reason_text`) | Media | 1: 15,058; 2: 5,172 (activos: 14,972 y 4,847) |
| `id_rule_set` | Conjunto de reglas del flujo. Idéntico a `id_reason_type` en toda la tabla | Media | 1: 15,058; 2: 5,172 |
| `current_state_id` | Estado actual en el portal (FK `workflow_states`) | Alta | 5: 8,823; 1: 8,547; 4: 2,391; 2: 441; 3: 13; 6: 6; 7: 7; 8: 2 |
| `reason_text` | Motivo de la devolución en texto libre copiado de la carta | Alta | 13,225 textos distintos. No hay código ni catálogo |
| `observation` | Marca de primera vez o repetición: `NO_OBS`, `REENTRY` (reingreso), `DUPLICATED`, `INDETERMINATE` | Alta | Ver sección 3 |
| `assigned_user_id` | Usuario asignado. `0` = sin asignar | Alta | 0 en 17,360 filas; 26 valores |
| `assignment_date` | Fecha de asignación | Alta | 3,036 pobladas (igual a los casos con historial) |
| `invoice_reception_date` | Fecha de recepción de la factura por la aseguradora | Media | 18,080 pobladas (6,415 en `invoices`). Coincide con `invoices` en 6,837, difiere en 131, solo existe aquí en 11,112 |
| `reception_date_source` | Origen de esa fecha: `IA_LETTER` 17,608 (leída de la carta), `SAP` 2,132 (sin fecha), `MANUAL` 472, nulo 18 | Alta | Con `SAP` la fecha queda vacía, aunque 2,124 de esos casos sí tienen `omni_insurer_reception_date` en `invoices` |
| `iafas_letter_date` | Fecha de la carta de la aseguradora | Alta | 100% poblada (6,735 en `invoices`). Coincide con `invoices` en 7,165 de 7,298 |
| `is_out_of_date` | **Fuera de fecha** (true) / dentro de fecha (false) | Alta | true 4,612 (4,589 activos), false 15,618. Regla deducida y verificada en 99.9% de los casos (ver sección 7.1): fuera de fecha cuando `iafas_letter_date` menos la fecha de recepción de la factura es mayor o igual a `insurance_companies.reception_max_days` |
| `priority` | Prioridad | Baja | Siempre `0` |
| `status` | Caso activo | Alta | true 19,819; false 411 |
| `deactivated_at`, `deactivated_by`, `deactivation_reason` | Baja manual del caso | Alta | 411; siempre `DEACTIVATED_BY_USER` |
| `created_at`, `updated_at` | Creación y última actualización | Alta | `created_at`: feb 2026 a nov 2026 |

### 4.2 `workflow_states` (8 filas)

| id | code | name | Rol | Final | Inicial | id_reason_type |
|---|---|---|---|---|---|---|
| 1 | ADMIN_PENDING_ASSIGNMENT | Administrativo pendiente de asignar | Ejecutivo | no | sí | 2 |
| 2 | ADMIN_PENDING | Administrativo pendiente | Ejecutivo | no | no | 2 |
| 3 | ADMIN_IN_PROGRESS | Administrativo en proceso | Ejecutivo | no | no | 2 |
| 4 | ADMIN_COMPLETED | Administrativo completado | Ejecutivo | **sí** | no | 2 |
| 5 | BUILDER_PENDING_ASSIGNMENT | Armador pendiente de asignar | Armador | no | sí | 1 |
| 6 | BUILDER_PENDING | Armador pendiente | Armador | no | no | 1 |
| 7 | BUILDER_IN_PROGRESS | Armador en proceso | Armador | no | no | 1 |
| 8 | AUDITOR_PENDING_ASSIGNMENT | Auditor de asignar | Auditor médico | no | no | 1 |

Agrupación propuesta para los segmentos del requerimiento:

| Segmento | Estados | Casos activos | Monto (`omni_amount`) |
|---|---|---|---|
| Sin asignar | 1, 5, 8 | 16,979 (8,237 + 8,740 + 2) | S/ 37,764,293 |
| Pendiente | 2, 6 | 429 (423 + 6) | S/ 873,960 |
| En curso | 3, 7 | 20 (13 + 7) | S/ 26,394 |
| Completada | 4 | 2,391 | S/ 3,979,760 |
| Total | | 19,819 | S/ 42,644,407 |

Hallazgos del flujo:
- **Solo el flujo administrativo está completo.** El flujo médico (Armador, Auditor) no tiene estado final ni estados de completado. Los estados "Completado Armador/Auditor/Ejecutivo" que menciona el requerimiento no existen en la tabla. Faltan estados o la tabla está incompleta.
- **El flujo médico arrancó en agosto de 2026.** De los 15,058 casos médicos, 8,823 están en el estado 5 (creados desde agosto) y 6,220 están en el estado 1 (ADMIN_PENDING_ASSIGNMENT), creados casi todos entre febrero y julio. Esos 6,220 casos médicos antiguos inflan "Sin asignar" y el rol Ejecutivo. Decidir cómo tratarlos.
- Los estados 3 y 7 (En curso) casi no se usan: en `case_history` la transición Pendiente -> En proceso (regla 3) y En proceso -> Completado (regla 4) ocurren con una diferencia promedio de menos de una hora.

### 4.3 `case_history` (7,898 filas): transiciones de estado

| Columna | Significado | Perfilado |
|---|---|---|
| `id_invoice_case` | FK al caso | 3,036 casos distintos |
| `id_workflow_rule`, `from_state_id`, `to_state_id` | Regla y transición | Regla 2: 1->2 (3,050); 3: 2->3 (2,418); 4: 3->4 (2,393); 5: 5->6 (24); 6: 6->7 (10); 7: 7->8 (3) |
| `performed_by_user` | Usuario que ejecutó la transición (username) | 27 usuarios, con capitalización inconsistente (`JCUMPA` / `jcumpa`) |
| `timestamp` | Momento de la transición | 7,898 valores únicos |
| `comments` | Comentario | 100% vacía |

- Cada caso trabajado suele tener 3 transiciones (asignar, iniciar, completar): 2,364 casos con 3, 604 con 1, 36 con 2, 31 con 4 y 1 con 6.
- No hay historial para los casos que nunca se asignaron (17,194).
- El último estado del historial coincide con `current_state_id` en 2,860 de 3,036 casos. En 176 casos no coincide (173 están hoy en estado 1 sin registro del regreso): probable reasignación o reinicio sin trazabilidad.
- Completadas por mes (regla 4): ago 192; sep 795; oct 953; nov (parcial) 453. **No hay completadas antes de agosto.**
- Duración de gestión (casos con regla 4, n = 2,392): `created_at` del caso -> completado, promedio 6.7 días (máx 86); asignación -> completado, 3.3 días; carta (`return_letters.created_at`) -> completado, 7.0 días (n = 2,393); `iafas_letter_date` -> completado, 8.6 días; `invoice_reception_date` -> completado, 17.7 días.

### 4.4 Usuarios (mapa inferido; falta `temp_users`)

`assigned_user_id` equivale uno a uno a `performed_by_user` de la regla 2 (asignación). Mapa inferido por co-ocurrencia (n = casos):

| id | username | n | id | username | n |
|---|---|---|---|---|---|
| 42 | JCUMPA | 325 | 56 | marruea | 96 |
| 47 | ext_fquispeh | 340 | 27 | yayvar | 71 |
| 51 | ext_epablo | 316 | 57 | ext_rzarate | 46 |
| 49 | amendozao | 296 | 43 | cjaicoz | 36 |
| 46 | ext_iinga | 237 | 41 | ext_fflores | 29 |
| 50 | ext_dtenorio | 234 | 40 | ext_rvillanueva | 24 |
| 52 | ext_jdominguezb | 225 | 38 | ext_nvasquezr | 20 |
| 45 | ext_cpoma | 207 | 39 | janaya | 9 |
| 48 | ext_kquiroz | 189 | 61 | ext_mcobenas | 8 |
| 44 | ext_aolivares | 138 | 108 | ext_iarroyo | 4 |
| 62 | user_executive | 3 | 36 / 37 / 35 / 55 | jcordovac / ext_aalba / cfarfanp / bhuaman(z) | 1-2 |

Hay 25 usuarios asignados en casos activos. Los usuarios con prefijo `ext_` parecen externos (tercerizados). Faltan nombre completo y rol (temp_users).

### 4.5 `case_record` (3,028 filas): trabajo del caso

- Una fila por caso trabajado en el portal (casi todos administrativos). `current_step`: 2 (2,404), 0 (616), 1 (7), 3 (1).
- `step_data` es JSON con tres pasos. `step1.files[]` (archivos con `s3Key`, `source` = `UPLOAD` o `FORM_GENERATED`, `originalName`), `step2.formData` (`notes`, `proceeds` = procede o no procede, y `details` con banderas `fixCopay`, `attachDocs`, `fixDeductible`, `insertPackage`, `attachGuarantee`, `approvedByConcurrency`) y `step3` (`status`, `finalPdf`, `fileS3Key`). El PDF generado se llama "Levantamiento administrativo N° <factura> (Procede / No Procede)".
- **No existe una bandera Mixto** en `step_data` ni en otra columna.
- **Aviso de seguridad:** `step3.finalPdf` guarda URLs prefirmadas de S3 con credenciales temporales (`X-Amz-Security-Token`). Aunque caducan a los 15 minutos, no conviene copiarlas a documentos, correos ni repositorios, y conviene pedir al equipo de la BD que no las persistan. Para los indicadores no se necesita `step_data`.

### 4.6 `return_letters` (9,228 filas): la carta

| Columna | Significado | Perfilado |
|---|---|---|
| `id` | UUID de la carta | |
| `source` | Canal: `MAIL` (correo) o `DRIVE` (carga manual con `upload_by_user_id`) | MAIL 5,216; DRIVE 4,012. Casos activos: MAIL 15,890, DRIVE 3,929. Interpretación de DRIVE como carga manual sin confirmar |
| `id_gmail_email` | Correo de origen | 5,216 (todas MAIL) |
| `process_stage` | Etapa: `BEDROCK_VALIDATE` 9,103, `S3_UPLOAD` 125 | Bedrock es el motor de IA que lee la carta |
| `process_status` | `SUCCESS` 8,450, `ERROR` 778 | |
| `process_error` | `BEDROCK_INVOICES_LOW_CONFIDENCE` 589, `BEDROCK_MAX_LIMIT_PAGES` 187, `BEDROCK_EMPTY_LETTER` 2 | `process_error_detail` vacío |
| `state` | Carta activa: true 8,510, false 718 (690 desactivadas por usuario) | |
| `id_insurance_company` | Aseguradora de la carta | **Solo 3,211 pobladas (todas DRIVE)**. No usar para el filtro de aseguradora |
| `id_insurance_blueprint` | Plantilla de extracción por aseguradora | 15 valores. **Une con `insurance_blueprints.blueprint_id` (no con `insurance_blueprints.id`)**; ver sección 7. Una equivalencia deducida antes con los ids era incorrecta |
| `letter_number` | Número de carta | 8,291 pobladas; 7,851 distintos |
| `created_at` | Llegada de la carta al portal. Fecha propuesta de "recepción de devolución" | Por mes: feb 959; mar 291; abr 250; may 250; jun 221; jul 207; ago 1,050; sep 2,582; oct 2,162; nov 1,256 |
| `replaces_letter_id`, `replaced_by_letter_id` | Reemplazo de cartas | 100% vacías |

- **Las 778 cartas con error no generan casos** (0 casos). Además hay 125 cartas en etapa `S3_UPLOAD` (SUCCESS) sin casos. Total sin casos: 903.
- Las 8,325 cartas con casos son todas `SUCCESS` y activas.

### 4.7 `invoices` (18,820 filas)

Ver `invoices_schema.md`. Cambios respecto de lo documentado allí:
- Todas son facturas devueltas (cada una tiene caso).
- `invoice_reception_date` e `iafas_letter_date` están mejor poblados en `invoice_cases` (use esos).
- `is_out_of_date` de `invoices` es constante. Use `invoice_cases.is_out_of_date`.
- `process_stage` = `OMNICHANNEL_VALIDATE` y `process_status` = `SUCCESS` en todas: probablemente son las facturas que pasaron la validación (bandeja "Facturas validadas SAP"). Sin confirmar.

## 5. Cobertura de indicadores (resumen)

El detalle fila por fila está en `Portal de devoluciones indicadores.tsv` (columnas H a K).

| Resuelto con estas tablas | Parcial | Pendiente de más tablas |
|---|---|---|
| Total de devoluciones y segmentos de estado; por aseguradora, sede, tipo de devolución (Médico/Administrativo), tipo de atención y canal; por mes y monto por mes; adherencia (administrativa 60.8%); cartas totales, con error y procesadas; facturas procesadas; % cumplimiento; duración promedio (7.0 días, últimos 6 meses con datos desde agosto); casos abiertos por mes (reconstruibles con `case_history`); asignadas, pendientes, en curso, completadas, productividad y avance por ejecutivo; filtros de Observación, Control de fecha, Estado SAP, Estado del portal, Canal, Buscador | Ranking de causales (solo `reason_text` libre); devoluciones Mixtas; roles (solo por prefijo de estado); Importe reclamado (se usa el importe de factura); Armador y Auditor (flujo médico sin completados) | Facturas con errores e importe (`invoice_drafts`/`lambda_errors`); nombres de aseguradora y sede (`insurance_companies`, `sites`); nombres y roles de usuarios (`temp_users`); Mecanismo de contratación (no existe); Eficiencia del proceso (falta definir bloqueo; `workflow_rules`); Mixto |

Cifras de referencia (casos activos, corte 2026-11-19):
- Total 19,819 casos por S/ 42,644,407 (18,556 facturas distintas).
- Médico 14,972 (S/ 31,945,207); Administrativo 4,847 (S/ 10,699,201).
- Dentro de fecha 15,230 (S/ 32,699,987); Fuera de fecha 4,589 (S/ 9,944,420).
- Tipo de atención: CEX 12,130; URG 6,003; HOSP 1,649; sin dato 37.
- Aseguradora (`invoices.id_insurance_company`): 3 = 10,340; 1 = 2,851; 4 = 2,830; 7 = 1,318; 5 = 1,063; 2 = 806; 6 = 485; 8 = 81; 14 = 42; 16 = 2; 15 = 1.
- Casos por mes de llegada de la carta: feb 1,264; mar 1,912; abr 1,664; may 1,419; jun 590; jul 306; ago 2,550; sep 4,108; oct 3,760; nov (parcial) 2,246.
- Adherencia sobre casos administrativos dentro de fecha: (2,326 completados + 12 en curso) / 3,846 = 60.8%. Sobre todos los tipos: (2,326 + 12 + 7) / 15,230 = 15.4%. El requerimiento indica que hoy se calcula solo sobre administrativos.
- % cumplimiento global: 2,391 / 19,819 = 12.1%.
- Estado SAP de los casos activos: ver `omni_last_invoice_status` (DEVUELTO, RECIBIDO, ENVIADO, EMITIDO; 37 vacíos por `NO EXISTE`).

## 6. Pendientes y preguntas para el cliente

Tablas que faltan, en este orden:
1. `insurance_companies` y `sites`: nombres de aseguradoras y sedes.
2. `temp_users` (y la tabla de roles si es otra): nombres, roles y correspondencia con `assigned_user_id`.
3. `invoice_drafts` y `lambda_errors`: facturas con errores e importe (indicadores 14 y 15).
4. `workflow_rules` y `workflow_rule_sets`: transiciones permitidas, posibles plazos y definición de bloqueo.
5. `reason_types`: confirma 1 = Médico y 2 = Administrativo, y si existe la bandera Mixto.
6. `gmail_emails`: fecha real de llegada del correo, remitente y asunto.
7. `insurance_blueprints`: confirmar la equivalencia entre plantilla y aseguradora.

Preguntas abiertas:
1. ¿Total devoluciones cuenta casos activos, excluye `DUPLICATED`, o cuenta facturas?
2. ¿Qué fecha es la "recepción de la devolución": `return_letters.created_at`, la fecha del correo o `iafas_letter_date`?
3. ¿`DRIVE` es la Carga manual por Excel?
4. ¿Qué hacer con los 6,220 casos médicos antiguos en estado `ADMIN_PENDING_ASSIGNMENT`?
5. ¿Por qué faltan estados de completado para el flujo médico, y cuándo existirán?
6. ¿Cuál es la regla exacta de `is_out_of_date`?
7. ¿Cómo se marca una devolución Mixta?
8. ¿Qué indica `reception_date_source = SAP` si la fecha queda vacía?
9. ¿Por qué 176 casos tienen un estado distinto del último registro de `case_history`?
10. ¿De dónde sale el "importe reclamado"? Hoy solo hay el importe de la factura (`omni_amount`) y la nota de crédito (`omni_cn_amount`).

---

## 7. Segunda ronda: catálogos y tablas restantes

Tablas analizadas: `sites`, `insurance_companies`, `reason_types`, `workflow_rule_sets`, `workflow_rules`, `temp_users`, `insurance_blueprints`, `gmail_emails`, `invoice_drafts`, `bedrock_percentage`, `lambda_errors` y `_prisma_migrations`. Todo se procesó en local.

**Privacidad:** no se copiaron a este documento correos, asuntos, nombres de personas, ni los ARN de `insurance_blueprints` (contienen el id de la cuenta AWS). Solo se usan nombres de usuario (username), dominios de remitente y conteos. `case_record.step_data` sigue siendo la tabla con credenciales temporales.

### 7.1 Regla de `is_out_of_date` (resuelta)

`insurance_companies.reception_max_days` es el plazo en días calendario: **15** para Rimac EPS, Rimac Seguros, Mapfre EPS, Mapfre Seguros y Sanitas; **20** para el resto.

Regla: **fuera de fecha** cuando `iafas_letter_date - fecha de recepción de la factura >= reception_max_days`.
- La fecha de recepción es `invoice_cases.invoice_reception_date`. Coincide con la bandera en **18,067 de 18,080** casos (99.9%).
- Si el caso no tiene esa fecha (`reception_date_source = SAP`), se usa `invoices.omni_insurer_reception_date`: coincide en 2,119 de 2,124 casos (8 más no tienen fecha SAP).
- Los días hábiles no explican la bandera (83% de coincidencia). La regla usa días calendario.
- Sin confirmar con negocio el comparador exacto (mayor o igual) y el uso de la fecha SAP.

### 7.2 Catálogos

`sites` (7): 1 Oncocenter (code 1210); 2 Delgado (1400); 3 Servimedicos (1610); 4 Bellavista (1620); 5 GSP Trujillo (1630); 6 Vallesur (1640); 7 Miraflores (1650).
- El `code` coincide con la sociedad (`0comp_code`) del extracto SAP BW (7 de sus 9 sociedades; faltan 1500 y 1660). Es la única relación posible con SAP, y solo a nivel de sede.

`insurance_companies` (16, el `id` coincide con `invoices.id_insurance_company`; `code` es otro identificador de 2 dígitos):

| id | code | nombre | reception_max_days |
|---|---|---|---|
| 1 | 04 | Rimac EPS | 15 |
| 2 | 10 | Rimac Seguros | 15 |
| 3 | 06 | Pacífico EPS | 20 |
| 4 | 13 | Pacífico Seguros y Reaseguros | 20 |
| 5 | 07 | Mapfre EPS | 15 |
| 6 | 05 | Mapfre Seguros | 15 |
| 7 | 09 | Sanitas Perú EPS | 15 |
| 8 | 12 | Interseguro | 20 |
| 9 | 08 | La Protectora | 20 |
| 10 | 01 | La Positiva Seguros y Reaseguros | 20 |
| 11 | 02 | Oncosalud | 20 |
| 12 | 03 | Oncocenter | 20 |
| 13 | 11 | La Positiva EPS | 20 |
| 14 | 14 | Chubb Seguros | 20 |
| 15 | 15 | Servicios Industriales de la Marina S.A. | 20 |
| 16 | 16 | Sedapal | 20 |

`parsing_rules` y `format_regex_rule` de `insurance_companies` están vacíos.

`reason_types`: 1 = `MEDICAL` (Médico), 2 = `ADMIN` (Administrativo). Confirma la inferencia. No hay bandera Mixto ni catálogo de causales.

### 7.3 Reglas del flujo

`workflow_rule_sets`: 1 = Reglas médicas, 2 = Reglas administrativas (ambas activas, versión 1; igual a `id_reason_type`).

`workflow_rules` (6 reglas):

| id | set | transición | acción | rol requerido |
|---|---|---|---|---|
| 2 | admin | 1 → 2 | `admin_pending` | supervisor |
| 3 | admin | 2 → 3 | `admin_process` | `exe_return_admin` |
| 4 | admin | 3 → 4 | `admin_complete` | `exe_return_admin` |
| 5 | médico | 5 → 6 | `builder_pending` | supervisor |
| 6 | médico | 6 → 7 | `builder_process` | builder |
| 7 | médico | 7 → 8 | `auditor_complete` | builder |

- No hay reglas de bloqueo, de reasignación ni de regreso a "pendiente de asignar". Eso explica por qué `case_history` no registra los 176 retornos.
- La regla 2 exige perfil supervisor, pero el historial la registra a nombre del ejecutivo asignado (2,860 de 2,890 asignaciones).
- No hay regla que termine el flujo médico: la 7 llega al estado 8 "Auditor de asignar" y no existe un estado final médico.

### 7.4 Usuarios (`temp_users`, resuelta)

- 70 usuarios. Perfiles: `invoice-return:exe-admin` 45; `supervisor` 18; `builder` 3 (2 también supervisor); `auditor` 1; 3 sin perfil (incluye `default`, id 0).
- `invoice_cases.assigned_user_id` = `temp_users.id` (los 25 usuarios asignados existen y todos son `exe-admin`). El mapa inferido de la sección 4.4 era correcto.
- Comparar `performed_by_user` con `temp_users.user_name` **sin distinguir mayúsculas** (hay `JCUMPA` y `jcumpa`). El username `bhuaman` (1 evento) no existe; existe `bhuamanz`.
- Los pasos del flujo médico (reglas 5, 6 y 7: 24, 10 y 3 eventos) los ejecutaron usuarios `exe-admin`, no los 3 builders ni el auditor. Parece una prueba piloto del flujo médico.
- Faltan perfiles Tramador y Responsable de Envío (2027).

### 7.5 `gmail_emails` (5,138 correos)

- `return_letters.id_gmail_email` -> `gmail_emails.id`: 0 huérfanos; 129 correos sin cartas; `message_id` repetido en 11 correos.
- `return_letters.created_at` llega en mediana **5 minutos** después de `date_received` (p90 5 minutos, p99 19.7 horas, máx 146 horas, n = 5,216). Es un buen sustituto de la fecha de recepción para las cartas por correo.
- Remitentes por dominio: pacifico.com.pe 1,924; MAPFRE.COM.PE 1,586; sanitasperu.com 1,166; rimac.com.pe 182; medahome.com.pe 144; medi-k.com.pe 66; qualitatasesoria.com 64; auna.org 6 (17 direcciones distintas).
- Correos por mes: feb 155; mar 278; abr 200; may 232; jun 165; jul 197; ago 513; sep 1,427; oct 1,273; nov (parcial) 698.
- `process_status`: SUCCESS 5,137; ERROR 1. `processing_attempts`: 0 en 1,705; 1 en 3,273; 2 en 105; 3 en 15; 4 en 40.
- Contiene direcciones y asuntos (datos personales): no exportar.

### 7.6 `insurance_blueprints` (16 plantillas de lectura con Bedrock)

- **`return_letters.id_insurance_blueprint` se une con `insurance_blueprints.blueprint_id`**, no con `id`. Con `blueprint_id`, la aseguradora de la plantilla coincide con la de la carta en 3,211 de 3,211 cartas (con `id` solo 12). Esto corrige la tabla del primer análisis.
- `insurance_blueprints.insurance_company_id` guarda el **código** (`insurance_companies.code`), no el id.
- Plantillas (id → `blueprint_id`, nombre, código): 1→3 pacifico-eps-1 (06); 2→2 rimac-soat-1 (10); 3→1 pacifico-seguro-1 (13); 4→5 rimac-4 Rimac Seguros (10); 5→6 rimac-4 Rimac EPS (04); 6→9 interseguro-3 (12); 7→4 mapfre-1 Mapfre Seguros (05); 8→10 mapfre-1 Mapfre EPS (07); 9→7 positiva-1 Positiva Seguros (01); 10→8 positiva-1 Positiva EPS (11); 11→13 chubb-old-1 (14); 12→12 chubb-new-1 (14); 13→11 sanitas (09); 14→14 pacifico-medahome (13); 15→15 sima-sedapal SIMA (15); 16→16 sima-sedapal Sedapal (16).
- Con esto la aseguradora de **cualquier carta** (9,187 con plantilla) se obtiene sin depender de `return_letters.id_insurance_company` (solo 3,211).

### 7.7 `invoice_drafts` (14,547 filas, 3,980 cartas)

- Registros de facturas leídas de las cartas, con el estado de su validación: `process_status` SUCCESS 7,415; ERROR 7,132. Columnas: `invoice_number` (14,414 pobladas), `invoice_reception_date`, `iafas_letter_date`, `id_site`, `id_insurance_company`, `id_return_letter`, `id_reason_type`, `reason_text`, `letter_number`. **No tiene monto.**
- 0 cartas huérfanas. 589 de las cartas con drafts no tienen casos; 4,934 cartas con casos no tienen drafts.
- Por clave (carta + `invoice_number`): 14,400 claves; 6,997 solo ERROR; 7,401 solo SUCCESS; 2 con ambos estados.
- De las 6,997 claves solo ERROR, 5,075 existen en `invoices` (probable reproceso o duplicado) y **1,922 no existen** (1,728 números de factura distintos). Hay 133 drafts ERROR sin número de factura.
- Los formatos de `invoice_number` de los ERROR son más irregulares (por ejemplo `F777`, `F774` o sin el prefijo `F.`), lo que sugiere errores de lectura.
- Drafts por mes: ERROR entre 478 y 1,328; sep 1,328 y oct 1,239 son los picos.
- No está claro el ciclo de vida del draft ni qué significa ERROR: pendiente de confirmar con el dueño de la tabla.

### 7.8 `bedrock_percentage` (8,963 filas, 8,961 cartas)

- JSON `percentage` con la confianza de lectura por factura: `{"confidence": [{"id", "message", "invoiceNumber", "columns": {...}}]}` y columnas `recepcionDate`, `letterNumber`, `invoiceNumber`, `letterDate`, `site`, `observationType`, `observations`. 24,527 elementos. Cada columna lleva valor y confianza. Contiene los valores leídos de la carta (puede traer datos de pacientes u observaciones): no exportar.
- `error`: `INVOICE` 5,022; `INVOICE_DRAFT` 3,939; `BEDROCK_EMPTY_LETTER` 2. Probablemente indica la etapa en la que se evaluó la confianza.
- `message` más comunes: campo obligatorio faltante (`recepcionDate` 372; `observations` 79; `letterNumber` 51; `site` 25) y campos con confianza menor a 50%.
- `insurance_company_code` (código, no id): 7,875 pobladas, consistentes con la aseguradora de la carta en 3,032 de 3,032 comparables.
- Aporta el motivo de las cartas con error (indicador 13) y una medida de calidad de la lectura de la IA.

### 7.9 `lambda_errors` (276 filas)

- Logs operativos de dos funciones: `pe-returnportal-invoice-bedrock-lambda` (227) y `pe-returnportal-invoice-normalization-lambda` (49). `type` siempre `BEDROCK_ERROR`.
- Causas: PDF con más de 20 páginas 181; fallo al guardar items 45; fallo al obtener el blueprint 9; modelo sin habilitar en la cuenta (casos de uso de Anthropic) 5; el resto, fallos al obtener la carta o el código de aseguradora.
- Meses: sep 184; oct 72; feb 10; nov 4; jul 3; ago 3.
- No tiene llave de unión: el id de carta aparece solo dentro del texto del mensaje y solo 53 de 269 coinciden con `return_letters.id` (todas cartas en SUCCESS). `error_detail` puede traer información interna: no exportar.
- No sirve para contar cartas con error; para eso se usa `return_letters.process_status`.

### 7.10 `_prisma_migrations` (historia del esquema)

- Esquema reiniciado el 2025-11-20; tablas creadas entre nov 2025 y feb 2026 (`invoice_drafts` 2025-12-02, `temp_users` 2025-12-10, `bedrock_percentage` 2026-01-13, `case_record` 2026-02-26).
- Cambios recientes que explican columnas nuevas: `reception_date_source` (2026-07-02, renombrada `IA_LETTER` el 07-07); `iafas_letter_date` en el caso (2026-07-15); `is_out_of_date` en el caso (2026-07-16); `gmail_emails` con mecanismo de unicidad (2026-08-27).
- Implicación: `is_out_of_date` y `iafas_letter_date` de `invoice_cases` existen desde mediados de julio. Hay que confirmar cómo se calcularon para los casos creados antes (feb a jul).

### 7.11 Cobertura de indicadores tras la segunda ronda

| Indicador | Antes | Ahora |
|---|---|---|
| Filtros Aseguradora y Sede | Sin nombres | **Resuelto** con `insurance_companies` y `sites` |
| Tipo de devolución | Inferido | **Confirmado** con `reason_types` |
| Control de fecha | Bandera sin regla | **Regla verificada** (7.1) |
| Detalle por Ejecutivo y por Rol, Asignadas, Productividad | Sin nombres ni roles | **Resuelto** con `temp_users` |
| Cartas con error (13) | Cantidad | Cantidad y motivo (`bedrock_percentage`, `lambda_errors`) |
| Facturas con errores (14) y su importe (15) | No disponible | **Parcial** con `invoice_drafts` (7.7): 1,922 claves ERROR sin factura; importe disponible solo si la factura existe |
| Eficiencia del proceso | Sin definición | Sigue sin definición: no hay regla de bloqueo en `workflow_rules` |
| Mixto, causal, mecanismo de contratación | No disponible | Sin cambio (ninguna tabla nueva los trae) |
| Fecha de recepción de la devolución | Por definir | `return_letters.created_at` ≈ `gmail_emails.date_received` + 5 minutos |
