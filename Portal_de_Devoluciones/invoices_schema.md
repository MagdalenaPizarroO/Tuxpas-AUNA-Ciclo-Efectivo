# Tabla `invoices`: esquema inferido, perfilado y calidad de datos

Este documento es la base de conocimiento para analizar la tabla sin releer los CSV.

## 0. Fuentes y alcance

| Archivo | Contenido |
|---|---|
| `invoices.csv` | Muestra de 50 filas. Ya no hace falta, el perfilado completo está aquí |
| `invoices-all.csv` | Extracción completa de **un día**: **18,820 filas, 54 columnas**. `partition_0..3` = `2026 / 11 / 19 / run_06` |

- **No existe diccionario de datos del cliente.** El significado de las columnas es **inferido** de nombres y valores. Cada columna indica su confianza: **Alta** (evidente), **Media** (razonable, falta confirmar), **Baja** (conjetura).
- Las cifras de este documento son del perfilado de `invoices-all.csv` (corte 2026-11-19). Cuando algo se dice "en la muestra" se refiere a las 50 filas de `invoices.csv`, que **no son representativas** (70% Valle Sur / Pacífico EPS).
- Contexto de negocio: clínicas Auna en Perú facturan atenciones a aseguradoras y EPS (IAFAS). Moneda PEN, DNI, facturas y notas de crédito electrónicas SUNAT. El objetivo general del proyecto es analizar el **ciclo de efectivo** de la facturación.
- Todos los CSV vienen con nulos como cadena vacía. Fechas `yyyy-MM-dd` (las propias del pipeline) o `yyyy-MM-dd 00:00:00.000` (las `omni_*`). Importación sugerida: leer todo como texto y convertir.

## 1. Modelo conceptual

- Cada fila es **una factura**. Normalmente corresponde a una atención (encounter) de un paciente, pero ver sección 7 (un mismo `omni_encounter` aparece en varias facturas).
- Prefijo `omni_`: datos traídos del sistema fuente (Omnicanal/HIS). Sin prefijo: datos del pipeline propio.
- `partition_*` indican que la tabla es una foto diaria de un data lake. La extracción cubre las facturas "vivas" y se refresca cada día (`updated_at` de 9,714 filas = 2026-11-19; el resto, días anteriores).
- Flujo de fechas probable (de izquierda a derecha):
  `omni_opening_encounter_date` -> `omni_closing_encounter_date` -> `omni_invoice_issue_date` -> `omni_insurer_send_date` / `omni_insurer_reception_date` -> `invoice_reception_date` -> `iafas_letter_date` -> cobro (**no hay fecha de cobro en la tabla**).

## 2. Resumen de completitud (18,820 filas)

| Grupo | Columnas | Observación |
|---|---|---|
| 100% vacías | `process_error`, `process_error_detail`, `process_error_at`, `omni_invoice_iso_date`, `omni_coverage`, `omni_insurer`, `omni_insurer_id`, `omni_benefit`, `reception_date_source` | Nunca tienen valor. Ignorar salvo que cambie la extracción |
| Constantes | `process_stage`=`OMNICHANNEL_VALIDATE`, `process_status`=`SUCCESS`, `state`=`true`, `is_out_of_date`=`false`, `benefit_type`=`false`, `partition_0..3`, `omni_currency`=`PEN` (cuando hay datos Omni) | Sin valor analítico |
| Con datos Omni (18,764) | todas las `omni_*` salvo las indicadas abajo | Faltan en las 56 filas `NO EXISTE` |
| Parciales | `invoice_reception_date` 6,415 (34%), `iafas_letter_date` 6,735 (36%), `omni_cn_*` (excepto `omni_cn_amount`) 11,094 (59%), `omni_closing_encounter_date` 18,246, `omni_company` 18,227, `omni_plan` 18,741, `omni_insurer_send_date` 18,758, `omni_insurer_reception_date` 18,756 | Ver detalles por columna |

Otras cantidades: `invoice_number` únicos 18,800; `invoice_number_normalized` únicos 18,796; `omni_encounter` únicos 18,039 (sobre 18,764); `nhc` únicos 14,546; pacientes (`omni_patient_document`) únicos 14,544.

## 3. Diccionario de columnas

### 3.1 Identificadores y llaves

| Columna | Tipo | Significado probable | Conf. | Perfilado (18,820 filas) |
|---|---|---|---|---|
| `id` | int | PK sustituta del pipeline | Alta | 18,820 únicos |
| `invoice_number` | string | Número de factura de origen, formato inconsistente | Alta | 20 valores repetidos. Formatos (los 6 más comunes): `F.F77400332041` (9,759), `F77000699733` (6,100), `F.F771-141116` (2,003), `F.F771-14111` (268), `F771-00000001` (237), `F771-14111` (206). Patrón: opcional `F.` + `F` + serie (3-4 dígitos) + correlativo |
| `invoice_number_normalized` | string | Número normalizado `01-0Fxxx-nnnnnnn` (01 = tipo comprobante factura, serie `Fxxx`, correlativo). Mejor llave para cruzar | Alta | 24 valores repetidos (22 de ellos incluyen una fila `NO EXISTE`) |
| `id_site` | int | FK a catálogo de sitios/sedes del pipeline | Media | 7 valores. Ver 4.1 |
| `id_insurance_company` | int | FK a catálogo de aseguradoras del pipeline | Media | 11 valores. Ver 4.2. No es 1:1 con `omni_plan` |
| `omni_encounter` | string | Número de encuentro/episodio de atención en el HIS | Alta | Hay 550 `omni_encounter` repetidos en más de una factura (ver 7) |
| `omni_his_order_number` | string | Número de orden del HIS | Media | 2 repetidos |
| `omni_his_prefacture` | string | Prefactura del HIS, prefijos `F-`, `FV1-`, `FM1-`, `FBL2-`, `FD1-` (probable código de sede) | Media | 2 repetidos (p.ej. `FM1-01240897`, `FBL2-00126648`) |
| `nhc` | string | Número de historia clínica | Alta | 14,546 únicos |
| `omni_patient_document` | string | Documento de identidad del paciente | Alta | 8 dígitos en 18,289 (DNI), 9 en 430, 10 en 33, otros largos 1 a 12 en el resto. Conserva ceros a la izquierda: tratar como texto |
| `omni_patient_name` | string | Apellidos y nombres | Alta | 1,156 filas con el nombre duplicado ("X Y X Y") |

### 3.2 Control del pipeline

| Columna | Tipo | Significado probable | Conf. | Perfilado |
|---|---|---|---|---|
| `process_stage` | string | Etapa del flujo. Habrá otras etapas fuera de esta extracción | Media | Siempre `OMNICHANNEL_VALIDATE` |
| `process_status` | string | Resultado de la etapa | Media | Siempre `SUCCESS` (incluso en las filas `NO EXISTE`) |
| `process_error` / `process_error_detail` / `process_error_at` | string / string / timestamp | Error del proceso | Media | 100% vacías |
| `state` | bool | Activo/vigente | Baja | Siempre `true` |
| `is_out_of_date` | bool | Registro desactualizado | Baja | Siempre `false` |
| `benefit_type` | bool | Tipo de beneficio (nombre y tipo no cuadran) | Baja | Siempre `false` |
| `reception_date_source` | string | Origen de `invoice_reception_date` | Baja | 100% vacía |
| `created_at` | timestamp | Alta del registro. Rango 2026-02-11 a 2026-11-18. No cambia cuando se actualiza la fila | Alta | Por mes: feb 1,119; mar 735; abr 218; may 3,196; jun 835; jul 624; ago 2,298; sep 4,184; oct 3,441; nov 2,170 |
| `updated_at` | timestamp | Última actualización | Alta | 969 valores distintos. 9,714 filas el 2026-11-19; 3,634 el 11-18; 1,993 el 11-17; el resto en fechas anteriores (mín. 2026-08-28) |
| `partition_0..3` | string | Año / mes / día / corrida | Alta | `2026` / `11` / `19` / `run_06` |

### 3.3 Fechas del ciclo

| Columna | Tipo | Significado probable | Conf. | Perfilado |
|---|---|---|---|---|
| `omni_opening_encounter_date` | datetime (solo fecha) | Apertura/ingreso de la atención | Alta | Siempre poblada. Rango 2020-11-30 a 2026-11-09 (casi todo ago-oct 2026) |
| `omni_opening_encounter_time` | time con `Z` | Hora de apertura. Viene como UTC, pero puede ser hora local. Perú es UTC-5 | Media | 1,806 valores |
| `omni_closing_encounter_date` | datetime | Cierre/alta de la atención | Alta | Nulo en 518 filas con datos Omni (CEX 510, HOSP 8). CEX/URG: igual a apertura en 10,849/11,460 y 4,863/5,754. HOSP: distinta en 992 de 1,542 |
| `omni_invoice_issue_date` | datetime | Emisión de la factura | Alta | Siempre poblada. Rango 2025-01-20 a 2026-11-13. Por mes: 2026-01 923, 02 1,902, 03 1,622, 04 1,282, 05 840, 06 703, 07 1,287, 08 3,501, 09 3,275, 10 3,038, 11 279. 2025: menos de 70 en total. Solo 1 emisión anterior a la apertura de la atención y 35 anteriores al cierre |
| `omni_invoice_iso_date` | datetime | Duplicado de la emisión | Baja | 100% vacía |
| `omni_insurer_send_date` | datetime | Envío a la aseguradora | Media | Nulo en 6. Casi siempre igual a `omni_insurer_reception_date` (difieren en 78 filas) |
| `omni_insurer_reception_date` | datetime | "Recepción" por la aseguradora según Omni. Parece el momento en que se marcó el envío, no un acuse real | Media | Nulo en 8. Rango 2025-03-10 a 2026-11-18. Nunca anterior a la emisión. Es igual a `omni_last_invoice_status_date` en 10,365 filas |
| `omni_last_invoice_status_date` | datetime | Fecha del último estado | Alta | Siempre poblada |
| `invoice_reception_date` | date | Recepción de la factura por la aseguradora, según el pipeline propio (probable lectura de cartas/correos). **Fuente distinta** de `omni_insurer_reception_date` | Media | 6,415 poblada (34%). Rango 2021-09-30 a 2026-07-24. Solo coincide con `omni_insurer_reception_date` en 1,234 de 6,399 filas donde ambas existen |
| `iafas_letter_date` | date | Fecha de la carta de la IAFAS (aseguradora) sobre la factura. Se desconoce el tipo de carta | Media | 6,735 poblada. Rango 2025-03-12 a 2026-08-03. Nunca anterior a `invoice_reception_date`. Días entre recepción y carta: mín 0, máx 1,686, promedio ~18; 11 casos > 90 días |
| `omni_cn_date` | datetime | Fecha de la nota de crédito | Alta | 11,094 pobladas (solo con NC). Rango 2025-10-31 a 2026-11-18. Nunca anterior a la emisión |

### 3.4 Estado

| Columna | Valores (conteo) | Significado probable | Conf. |
|---|---|---|---|
| `omni_last_invoice_status` | `RECIBIDO` 10,282; `DEVUELTO` 8,454; `ENVIADO` 23; `EMITIDO` 5; vacío 56 | Último estado en el flujo con la aseguradora. `RECIBIDO` = la aseguradora la recibió. `DEVUELTO` = la aseguradora la devolvió (probable observación/rechazo). `ENVIADO`/`EMITIDO` = estados previos | Media |
| `omni_invoice_status` | `COBRADO` 11,742; `PENDIENTE` 7,017; `NO EXISTE` 56; `ANULADO` 5 | Estado de cobranza. `NO EXISTE` = el pipeline no encontró la factura en Omni. `ANULADO` = factura anulada | Media |

Combinaciones (`omni_last_invoice_status` + `omni_invoice_status`):

| last status | invoice status | n |
|---|---|---|
| RECIBIDO | COBRADO | 5,988 |
| DEVUELTO | COBRADO | 5,748 |
| RECIBIDO | PENDIENTE | 4,294 |
| DEVUELTO | PENDIENTE | 2,701 |
| (vacío) | NO EXISTE | 56 |
| ENVIADO | PENDIENTE | 22 |
| DEVUELTO | ANULADO | 5 |
| EMITIDO | COBRADO | 5 |
| ENVIADO | COBRADO | 1 |

- `DEVUELTO + COBRADO` es el 31% de la tabla (68% de los DEVUELTO). No es un caso raro. Probable: devuelto, corregido/refacturado o compensado por NC, y luego cobrado. Pendiente de confirmar.
- Las 5 `ANULADO` son de la serie `F777` (`01-0F777-01771xx`), todas `DEVUELTO`, con `omni_cn_amount = 0.00` y montos de 745 a 1,274 PEN.

### 3.5 Montos y notas de crédito

| Columna | Tipo | Significado probable | Conf. | Perfilado (18,764 filas con datos) |
|---|---|---|---|---|
| `omni_amount` | decimal | Monto de la factura (PEN). Se desconoce si es bruto o neto de NC e IGV | Alta | Mín 0.30, máx 242,591.17, promedio 2,143.94, suma 40,228,830.45. Nunca <= 0. Valor más repetido: 306.80 (182 veces) |
| `omni_currency` | string | Moneda | Alta | Siempre `PEN` |
| `omni_cn_amount` | decimal | Monto de NC aplicada, `0.00` si no hay | Alta | Nunca nulo. 7,670 con `0.00`. Mín 0, máx 200,797.84, suma 15,631,707.12 |
| `omni_cn_currency` | string | Moneda de la NC | Alta | `PEN` en las 11,094 con NC |
| `omni_cn_date` | datetime | Fecha de la NC | Alta | 11,094 |
| `omni_credit_note_number` | string | Número de NC (`07-0FF35-0039947`; 07 = NC SUNAT, serie `F...`) | Alta | 11,094. Una NC se repite dos veces (`07-0FF35-0039947`) |

- 11,094 facturas (59%) tienen NC. En **5,691** el monto de la NC es igual al monto de la factura (anulación total). En **76** la NC es mayor que la factura (anomalía).
- Siempre que hay `omni_credit_note_number` hay `omni_cn_amount > 0`, y viceversa. Los cuatro campos de NC son consistentes entre sí.
- Monto neto probable = `omni_amount - omni_cn_amount`. Si `omni_amount` ya fuera neto, la resta duplicaría el descuento. Sin confirmar.
- Cruce NC x estado: COBRADO con NC 8,506; COBRADO sin NC 3,236; PENDIENTE con NC 2,588; PENDIENTE sin NC 4,429.

### 3.6 Atención, cobertura y cliente

| Columna | Tipo | Significado probable | Conf. | Perfilado |
|---|---|---|---|---|
| `omni_attention_type` | string | Tipo de atención: `CEX` consulta externa 11,460; `URG` urgencias 5,754; `HOSP` hospitalización 1,550 | Alta | |
| `omni_service` | string | Servicio/especialidad con prefijo de sede + nombre + tipo de atención (ej. `VSU OFTALMOLOGIA CEX`) | Alta | 494 valores. Prefijos principales: DEL 8,365; VSU 6,288; ACH 1,065; BEL 1,034; MIR 513; AGC 339; CEM 331; CAN 262; SVM 146; OSB 141; CRE 116; PIU 106; SBO 21; SIS 13. Hay valores raros tipo `SBO*ONCOLOGIA`, `BEN*LABORATORIO` |
| `omni_head_quarter` / `omni_head_quarter_id` | string | Sede/clínica de la atención y su código | Alta | 12 valores, 1:1 entre nombre y código. Ver 4.1 |
| `omni_company` | string | Empresa contratante del asegurado (empleador), no la aseguradora | Media | 4,402 valores. `SOCIEDAD MINERA CERRO VERDE SAA` 4,195; ` INDIVIDUAL` (con espacio inicial) 1,032; `BANCO DE CREDITO DEL PERU` 242; `SUPERINT NAC DE ADUANAS Y DE ADM TRIBUTARIA SUNAT` 170. Nulo en 537 filas de las 18,764; 1,007 con el nombre duplicado ("X X") |
| `omni_plan` | string | Plan/producto o convenio. Mezcla aseguradora y producto | Media | 86 valores. Nulo en 23. Ver 4.3 |
| `omni_coverage`, `omni_insurer`, `omni_insurer_id`, `omni_benefit` | string | Cobertura, aseguradora, ID de aseguradora, beneficio | Baja | 100% vacías |

## 4. Catálogos inferidos

### 4.1 Sedes (`id_site` <-> `omni_head_quarter_id` <-> `omni_head_quarter`)

| id_site | omni_head_quarter_id | omni_head_quarter | Filas |
|---|---|---|---|
| 1 | 2001 | Sede OC Corpac | 398 |
| 1 | 2007 | Sede OC San Isidro | 11 |
| 1 | 2013 | Sede OC C.Oncosalud | 32 |
| 1 | 2014 | Sede OC C.Delgado | 2 |
| 1 | 2015 | Sede OC San Borja | 20 |
| 2 | 9001 | Clinica Delgado | 8,830 |
| 3 | 5003 | C.Servimédicos | 146 |
| 4 | 6201 | Of: Bellavista (207) | 1,088 |
| 5 | 3001 | Clinica Camino Real | 59 |
| 5 | 5004 | C.Sipan | 1,300 |
| 6 | 4001 | Clinica Valle Sur | 6,136 |
| 7 | 5001 | C.Mirafl: Las Dalias | 742 |

- `id_site` agrupa sedes: 1 = oncológico/Sedes OC; 2 = Delgado; 3 = Servimédicos; 4 = Bellavista; 5 = Sipán + Camino Real; 6 = Valle Sur; 7 = Miraflores (Las Dalias). Es una agrupación probable, no confirmada.
- Hay filas con `id_site` poblado y sin sede Omni (las 56 `NO EXISTE`).

### 4.2 Aseguradora (`id_insurance_company`)

Se desconoce el catálogo. Probable agrupación del pipeline por aseguradora. Planes principales vistos:

| id_insurance_company | Filas | Planes más frecuentes | Aseguradora probable |
|---|---|---|---|
| 1 | 2,826 | EPS RIMAC 2,455; SCTR RIMAC EPS 170; PRIVADO 50; MAPFRE EPS 24 | Rimac EPS |
| 2 | 817 | RIMAC SEGUROS SALUD 458; SOAT RIMAC SEGUROS 126; EPS RIMAC 47 | Rimac Seguros |
| 3 | 9,759 | SALUD EPS PACIFICO 8,714; EPS RIMAC 190; MAPFRE EPS 154; PRIVADO 137 | Pacífico EPS |
| 4 | 2,533 | SEGURO DE SALUD PACIFICO 2,150; PRIVADO 53; MAPFRE SEGUROS 44; SALUD EPS PACIFICO 42 | Pacífico Seguros |
| 5 | 1,059 | MAPFRE EPS 447; MAPFRE SCTR 226; CORPORATIVO MAPFRE 164 | Mapfre EPS |
| 6 | 483 | MAPFRE SEGUROS 395; MAPFRE SEGUROS BACKUP 19 | Mapfre Seguros |
| 7 | 1,230 | SANITAS PERU EPS 552; SCTR SANITAS 541 | Sanitas |
| 8 | 70 | INTERSEGURO SOAT 35 | Interseguro |
| 14 | 40 | CHUBB SEGUROS PERU 29 | Chubb |
| 15 | 1 | (vacío) | desconocida |
| 16 | 2 | (vacío) | desconocida |

- El mapeo **no es limpio**: la aseguradora 3 incluye planes de Rimac, Mapfre y PRIVADO. Puede ser la aseguradora **que se factura** vs. el plan del paciente.
- Con las 11 aseguradoras y 7 sitios hay combinaciones muy desiguales. Concentración: ins 3 en sitios 2 (4,046) y 6 (4,898); ins 1 en sitio 2 (1,572); ins 4 en sitio 2 (1,990).

### 4.3 Planes (`omni_plan`, 86 valores). Top

`SALUD EPS PACIFICO` 8,882; `EPS RIMAC` 2,816; `SEGURO DE SALUD PACIFICO` 2,205; `MAPFRE EPS` 705; `SANITAS PERU EPS` 642; `MAPFRE SEGUROS` 610; `RIMAC SEGUROS SALUD` 609; `SCTR SANITAS` 546; `PRIVADO` 349; `MAPFRE SCTR` 240; `SCTR RIMAC EPS` 173; `CORPORATIVO MAPFRE` 164; `SOAT RIMAC SEGUROS` 127; `AFIL_ONCOSALUD` 105; `UMDG Q-TERAPIA  AMBULAT` 75; `PACIFICO EPS BACKUP` 50; `CORTESIA` 46; `SOAT PACIFICO SEGUROS` 41; `INTERSEGURO SOAT` 35; `CHUBB SEGUROS PERU` 30. El resto son 66 planes con menos de 30 filas cada uno (SOAT, SCTR, oncológicos, convenios corporativos, COVID).
- Valores sufijados `BACKUP` (Pacífico, Mapfre, Semefa) probablemente son planes de contingencia.
- Tipos: EPS, SCTR (riesgos laborales), SOAT (accidentes de tránsito), PRIVADO (paciente sin seguro), CORTESIA, convenios y planes oncológicos de Auna.

## 5. Disponibilidad de `invoice_reception_date` por aseguradora y sede

Esta fecha es clave para medir el ciclo y casi no existe para ciertas aseguradoras.

| id_insurance_company | Con fecha | Sin fecha | % con fecha |
|---|---|---|---|
| 1 | 583 | 2,243 | 21% |
| 2 | 236 | 581 | 29% |
| 3 | 4,330 | 5,429 | 44% |
| 4 | 1,254 | 1,279 | 50% |
| 5 | 4 | 1,055 | 0.4% |
| 6 | 2 | 481 | 0.4% |
| 7 | 0 | 1,230 | 0% |
| 8 | 6 | 64 | 9% |
| 14, 15, 16 | 0 | 43 | 0% |

| id_site | Con fecha | Sin fecha | % |
|---|---|---|---|
| 1 | 72 | 393 | 15% |
| 2 | 2,814 | 6,046 | 32% |
| 3 | 58 | 90 | 39% |
| 4 | 392 | 703 | 36% |
| 5 | 325 | 1,036 | 24% |
| 6 | 2,631 | 3,517 | 43% |
| 7 | 123 | 620 | 17% |

- Para **Mapfre (5 y 6) y Sanitas (7) prácticamente no hay recepción propia**. Sin fecha, hay que usar `omni_insurer_reception_date` como fallback, con las salvedades de 3.3.
- Por estado: `DEVUELTO` 2,414 con fecha / 6,040 sin; `RECIBIDO` 3,968 / 6,314; `ENVIADO` 17 / 6; `EMITIDO` 1 / 4.
- 320 filas tienen `iafas_letter_date` sin `invoice_reception_date` (212 de ellas `DEVUELTO + COBRADO`, 61 `RECIBIDO + PENDIENTE`).
- Las 56 filas `NO EXISTE`: 15 tienen `invoice_reception_date` y 20 tienen `iafas_letter_date` pese a no existir en Omni.

## 6. Filas fantasma `NO EXISTE`

- 56 filas con `omni_invoice_status = NO EXISTE`. Todas las columnas `omni_*` (incluidas montos, fechas, estado, sede, paciente) están vacías. Solo conservan los datos del pipeline (`invoice_number`, `id_site`, `id_insurance_company` y, a veces, `invoice_reception_date`/`iafas_letter_date`).
- Representan facturas de las que se tiene carta/recepción pero el pipeline no encontró en Omni.
- De los 20 `invoice_number` repetidos, **19 incluyen una fila `NO EXISTE`** (y 22 de 24 `invoice_number_normalized`). En los pares revisados, la fila fantasma se creó ~26 minutos antes que la fila real con datos.
- **Recomendación:** excluir `NO EXISTE` en cualquier análisis de montos o ciclo, y deduplicar `invoice_number` quedándose con la fila que tiene datos Omni.

## 7. Duplicidad de atenciones y refacturación

- 550 `omni_encounter` aparecen en más de una factura. En un ejemplo revisado, dos facturas con series distintas (`01-0F370-0037403` y `01-0F774-0397880`) tienen el mismo monto (854.47), servicio y estado COBRADO. Hipótesis: **refacturación** (la factura original se anula con NC y se emite otra) o reenvío a otra aseguradora. No verificado.
- Consecuencia: contar facturas, sumar `omni_amount` sin descontar NC, o contar pacientes, puede duplicar. Antes de agregar, decidir si una atención cuenta una vez.
- `omni_his_order_number` y `omni_his_prefacture` tienen solo 2 repeticiones cada uno, lo que refuerza que la repetición está en el encounter y no en la prefactura.

## 8. Calidad de datos: resumen de alertas

1. 9 columnas 100% vacías y 5 constantes (sección 2).
2. 56 filas fantasma `NO EXISTE` y 20 `invoice_number` repetidos (sección 6).
3. 550 `omni_encounter` en más de una factura (sección 7).
4. `invoice_reception_date`: 34% poblada, casi nula para Mapfre/Sanitas (sección 5). Difiere de `omni_insurer_reception_date` en la mayoría de las filas.
5. `omni_insurer_send_date` y `omni_insurer_reception_date` son casi siempre idénticas (difieren en 78) y `omni_insurer_reception_date` = `omni_last_invoice_status_date` en 10,365 filas. No sirven como hitos independientes.
6. `DEVUELTO + COBRADO` en 5,748 filas (31%) sin explicación.
7. 76 NC mayores que la factura. 5,691 NC iguales a la factura (anulación total).
8. No existe fecha de cobro ni monto cobrado. Solo el estado `COBRADO`/`PENDIENTE`.
9. Nombres de paciente duplicados (1,156) y de empresa duplicados (1,007). Valor ` INDIVIDUAL` con espacio inicial. Aplicar `trim` y dedup de mitades repetidas.
10. `omni_opening_encounter_time` en formato UTC (`Z`), probable desfase respecto de hora Perú.
11. `omni_closing_encounter_date` nulo en 518 filas. Las 35 con emisión antes del cierre y la 1 con emisión antes de la apertura son posibles errores.
12. Fechas de apertura muy antiguas (mín 2020-11-30), `invoice_reception_date` mín 2021-09-30 y `omni_invoice_issue_date` mín 2025-01-20: la extracción incluye facturas "viejas" aún vivas. Casi toda la data es 2026 (ago-oct: 9,800 emisiones).
13. `omni_company` nulo en 537 y `omni_plan` nulo en 23 filas con datos Omni.
14. `omni_patient_document` con longitudes de 5 a 12. No todos son DNI (posibles CE/pasaportes) y se pierden ceros si se lee como número.
15. `invoice_number` con 6 formatos. Usar siempre `invoice_number_normalized` para cruces.
16. `created_at` no cambia en cada refresco, mientras que `omni_cn_date` puede ser posterior. No usar `created_at` como fecha de negocio.

## 9. Recomendaciones para el análisis

- Filtro base: `omni_invoice_status <> 'NO EXISTE'` y deduplicar por `invoice_number_normalized`.
- Considerar excluir `ANULADO` (5) y decidir tratamiento de NC total (`omni_cn_amount = omni_amount`).
- Llave de factura: `invoice_number_normalized`. Llave de atención: `omni_encounter`.
- Monto de referencia: `omni_amount - omni_cn_amount` (validar con el cliente).
- Fecha de recepción: `COALESCE(invoice_reception_date, omni_insurer_reception_date)`, documentando el sesgo. Para Mapfre y Sanitas casi siempre será la fecha Omni.
- Leer todas las columnas como texto, recortar espacios y convertir fechas explícitamente. No usar `omni_patient_document` como número.
- Para dimensiones (sede, aseguradora) usar `omni_head_quarter` y `omni_plan` para nombres, y `id_site`/`id_insurance_company` solo como agrupadores.

## 10. Preguntas abiertas para el cliente

1. Diferencia entre `invoice_reception_date` y `omni_insurer_reception_date`. Cuál es la fuente de verdad para el ciclo.
2. Qué es `iafas_letter_date` (conformidad, observación, pago) y por qué existe sin recepción en 320 filas.
3. Qué significa `COBRADO`: pago total, parcial o compensación por NC. Por qué hay 5,748 `DEVUELTO + COBRADO`.
4. Dónde está la fecha de cobro y el monto cobrado, necesarios para calcular el ciclo de efectivo.
5. `omni_amount` es bruto o neto de NC, y si incluye IGV.
6. Catálogo oficial de `id_site` e `id_insurance_company` y su relación con `omni_plan`.
7. Otras etapas/estados de `process_stage`/`process_status` y su efecto en la fila.
8. Significado de `state`, `is_out_of_date`, `benefit_type` y `reception_date_source`.
9. Cómo se refactura una atención y por qué un `omni_encounter` aparece en más de una factura.
10. Por qué existen filas `NO EXISTE`, y si las que tienen `invoice_reception_date` deben conservarse.
11. Por qué Mapfre y Sanitas no tienen `invoice_reception_date`.
12. Tabla/fuente de `omni_insurer`, `omni_coverage` y `omni_benefit`, vacías en la extracción.

## 11. Anexo: `sap_bw-zfgl_o05.csv` (revisado, no cruza con `invoices`)

- **Contenido:** 186 líneas de partidas contables de SAP BW (tabla tipo FI-GL, columnas `0...`), periodo fiscal 2026011. Todas con `0doc_date` = 2026-10-31 y `0pstng_date` = 2026-11-01. Un solo usuario (`AVERAL`), una sola carga (`dtlk_load_timestamp` 2026-11-19 08:32).
- **Estructura:** 39 asientos (`0ac_doc_no`, rango 2200001516 a 2200023328) con 3 a 7 líneas cada uno. Cada asiento cuadra en 0. Sociedades (`0comp_code`): 1210, 1400, 1500, 1610, 1620, 1630, 1640, 1650, 1660.
- **Tipo de operación:** `zgl_tpos` = `FT NEG ...` con entidad financiera: BCP (162 líneas), PRESTAMYPE 9, CRECE CAPITAL 4, EUROCAPITAL 4, INTERBANK 4, TOTAL SF 3. Hipótesis: FT NEG = factura negociable (factoring).
- **Patrón contable:** débito a `4212000001` y crédito a una cuenta `1041001xxx` (por sociedad), más líneas pequeñas en `4011400001`, `6391000001`, `7761000001` y `6761000001`. Según el plan contable peruano, 42 es cuentas por pagar comerciales y 1041 es banco. Es decir, parece **pago a proveedores/entidades financieras (lado cuentas por pagar)**, no cobranza de aseguradoras. Interpretación inferida, sin confirmar.
- **Estado:** `0fi_docstat` C (compensado) en 38 líneas, O (abierto) en 148. 38 asientos tienen `0clr_doc_no` y fecha de compensación 2026-11-01.
- **Columnas vacías:** `0ref_doc_no`, `0plant`, `0material`, `0base_uom`, `0pcompany`, `0vendor`. Constantes: `0vtype`=010, `0currency`=PEN, `0quant_b`=0.
- **Sin llave de cruce con `invoices`:** `0ab_xblnr` es idéntica a `0ac_doc_no` (número de asiento, no número de factura), `0ref_doc_no` está vacío y no hay paciente, encuentro ni factura. Ningún número de asiento aparece en `invoice_number`, `omni_encounter`, `omni_his_order_number`, `omni_his_prefacture`, `omni_credit_note_number` ni `nhc`. De 76 importes distintos >= 1,000, solo 1 coincide con un `omni_amount` (coincidencia casual).
- **Conclusión:** no aporta al Portal de devoluciones ni se puede unir a `invoices`. Podría servir a un análisis de ciclo de efectivo del lado de pagos (días de pago), pero con un solo día de datos y sin proveedor.
- **Qué pedir al cliente:** un extracto SAP de **cuentas por cobrar de clientes** (partidas de deudor), donde la referencia (`0ab_xblnr`) lleve el número de factura. Con eso se obtendría fecha de compensación/cobro y el estado SAP (incluido Conciliado), que hoy faltan en `invoices`.

## 12. Actualización: relación con las demás tablas del portal

Ver `modelo_datos_devoluciones.md`. Cambios que afectan a este documento:
- **`invoices` contiene solo facturas devueltas.** Las 18,820 filas tienen al menos un caso en `invoice_cases` (unión por `invoice_cases.id_invoice` = `invoices.id`). Las secciones 6 a 9 que tratan `DEVUELTO` como definición de devolución quedan superadas: el estado SAP (`omni_last_invoice_status`) es un atributo de la factura devuelta, no el criterio para contarla.
- **`invoice_reception_date`, `iafas_letter_date` e `is_out_of_date`** deben tomarse de `invoice_cases`. Allí `invoice_reception_date` está poblada en 18,080 casos (vs 6,415 aquí), `iafas_letter_date` en el 100% (vs 6,735) e `is_out_of_date` tiene valores reales (4,612 en true).
- `reception_date_source` (vacía aquí) existe en `invoice_cases`: `IA_LETTER`, `SAP` o `MANUAL`.
- La pregunta abierta sobre Mapfre y Sanitas sin fecha de recepción debe revisarse con la fecha del caso.
