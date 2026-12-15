# Valores esperados para validar el dashboard

Partición **2026/12/01/run_06** (fecha de corte 2026-12-01). Calculados con el código del job de Glue (`ciclo_efectivo_devoluciones_cdk/glue_jobs/analytics/lib`) sobre los parquet de la carpeta `Tablas`. Sin ningún filtro aplicado en Power BI.

Las cifras de `DISENO.md`, `PLAN.md` y `validacion_indicadores.md` corresponden a la partición anterior (2026/11/19) y no sirven para comparar con esta data.

## Filas por tabla

| Tabla | Filas |
|---|---|
| `fact_caso_devolucion` | 21,392 (20,977 activos) |
| `fact_caso_evento` | 8,482 |
| `fact_carta` | 9,960 |
| `fact_factura_draft` | 15,216 |
| `dim_estado_flujo` | 8 |
| `dim_aseguradora` | 16 |
| `dim_sede` | 7 |
| `dim_sede_omni` | 13 |
| `dim_tipo_devolucion` | 2 |
| `dim_canal` | 2 |
| `dim_observacion` | 4 |
| `dim_tipo_atencion` | 4 |
| `dim_estado_sap` | 5 |
| `dim_usuario` | 71 |
| `dim_fecha` | 365 |

## Medidas base (sección 5.1 de `DISENO.md`)

| Medida | Valor esperado |
|---|---|
| `Casos` | 20,977 |
| `Facturas distintas` | 19,619 |
| `Monto` | 45,275,062.68 |
| `Completadas` | 2,574 |
| `Pendientes` | 473 |
| `% Cumplimiento` | 12.3% |
| `Base adherencia` | 15,886 |
| `Gestionadas` | 2,526 |
| `% Adherencia` | 15.9% |
| `Días promedio de gestión` | 6.75 |
| `Mediana de gestión` | 3.88 |
| `Cartas` | 9,960 |
| `Cartas con error` | 779 |
| `Facturas con error (únicas)` | 6,922 |
| `Facturas con error sin número` | 54 |
| `Importe facturas con error` | 13,769,327.63 |
| `Facturas con error sin importe` | 1,735 |
| `Asignaciones` | 3,270 |
| `Reasignaciones` | 38 |
| `Completadas del ejecutivo` | 2,574 |
| `% Productividad` | 78.7% |
| `Usuarios sin match` | 1 |

## Casos y monto por sede (`dim_sede[sede]`, indicador 1.9)

| Sede | Casos | Monto |
|---|---|---|
| Delgado | 9,887 | 21,639,246.44 |
| Vallesur | 6,773 | 9,256,793.08 |
| GSP Trujillo | 1,551 | 5,437,798.67 |
| Miraflores | 826 | 4,799,038.15 |
| Oncocenter | 550 | 2,103,391.84 |
| Bellavista | 1,229 | 1,944,324.21 |
| Servimedicos | 161 | 94,470.29 |

## Por aseguradora (`dim_aseguradora[aseguradora]`, indicador 1.2)

Ordenado por monto. Solo 11 de las 16 aseguradoras tienen casos activos. Las 2 últimas no tienen importe (Power BI muestra el monto vacío).

| Aseguradora | Casos | Facturas distintas | Monto | % del monto |
|---|---|---|---|---|
| Pacífico EPS | 10,718 | 9,854 | 19,936,366.20 | 44.0% |
| Pacífico Seguros y Reaseguros | 2,957 | 2,619 | 6,024,412.87 | 13.3% |
| Mapfre EPS | 1,146 | 1,142 | 5,183,358.64 | 11.4% |
| Rimac EPS | 3,042 | 3,009 | 4,576,916.59 | 10.1% |
| Rimac Seguros | 838 | 830 | 4,406,611.33 | 9.7% |
| Sanitas Perú EPS | 1,609 | 1,513 | 2,417,767.65 | 5.3% |
| Mapfre Seguros | 537 | 535 | 2,143,612.29 | 4.7% |
| Interseguro | 82 | 71 | 478,215.77 | 1.1% |
| Chubb Seguros | 45 | 43 | 107,801.34 | 0.2% |
| Serv Agua Potab y Alcant de Lima-Sedapal | 2 | 2 | (vacío) | 0.0% |
| Servicios Industriales de la Marina S.a | 1 | 1 | (vacío) | 0.0% |

## Por tipo de devolución (`dim_tipo_devolucion[tipo_devolucion]`, indicador 1.4)

| Tipo | Casos | Facturas distintas | Monto | % del monto |
|---|---|---|---|---|
| Médico | 15,836 | 14,959 | 33,994,748.70 | 75.1% |
| Administrativo | 5,141 | 4,996 | 11,280,313.98 | 24.9% |

## Por tipo de atención (`dim_tipo_atencion[tipo_atencion]`, indicador 1.5)

| Tipo | Casos | Facturas distintas | Monto | % del monto |
|---|---|---|---|---|
| HOSP | 1,759 | 1,646 | 23,484,688.89 | 51.9% |
| CEX | 12,787 | 11,897 | 12,826,130.99 | 28.3% |
| URG | 6,394 | 6,039 | 8,964,242.80 | 19.8% |
| (sin dato) | 37 | 37 | (vacío) | 0.0% |

## Por canal de origen (`dim_canal[canal_origen]`, indicador 1.6)

| Canal | Casos | Facturas distintas | Monto | % del monto |
|---|---|---|---|---|
| Correo | 16,819 | 15,749 | 37,827,756.33 | 83.6% |
| Carga manual | 4,158 | 4,096 | 7,447,306.35 | 16.4% |

## Por mes de llegada de la carta (`dim_fecha[anio_mes]`, indicadores 1.7 y 1.8)

| Mes | Casos | Facturas distintas | Monto |
|---|---|---|---|
| 2026-02 | 1,264 | 1,219 | 2,565,331.24 |
| 2026-03 | 1,912 | 1,903 | 4,736,071.85 |
| 2026-04 | 1,664 | 1,622 | 3,613,076.70 |
| 2026-05 | 1,419 | 1,414 | 2,856,486.23 |
| 2026-06 | 590 | 589 | 1,237,468.91 |
| 2026-07 | 306 | 305 | 678,838.07 |
| 2026-08 | 2,550 | 2,372 | 5,265,500.00 |
| 2026-09 | 4,108 | 4,064 | 9,168,544.01 |
| 2026-10 | 3,760 | 3,683 | 7,741,810.49 |
| 2026-11 | 3,404 | 3,344 | 7,411,935.18 |

La suma de facturas distintas por mes es mayor que el total (19,619) porque una factura puede tener casos en meses distintos.

## Por segmento del estado (`dim_estado_flujo[segmento]`, indicador 1.1)

| Segmento | Casos | % casos | Facturas distintas | Monto | % monto |
|---|---|---|---|---|---|
| Sin asignar | 17,930 | 85.5% | 16,905 | 40,038,939.70 | 88.4% |
| Pendiente | 453 | 2.2% | 453 | 884,052.68 | 2.0% |
| En curso | 20 | 0.1% | 20 | 26,394.02 | 0.1% |
| Completada | 2,574 | 12.3% | 2,535 | 4,325,676.28 | 9.6% |
| **Total** | **20,977** | 100% | **19,619** | **45,275,062.68** | 100% |

La suma de facturas por segmento (19,913) es mayor que el total porque una factura puede tener casos en segmentos distintos.

### Por segmento y tipo de devolución

| Segmento | Tipo | Casos | Facturas distintas | Monto |
|---|---|---|---|---|
| Sin asignar | Administrativo | 2,107 | 2,072 | 6,057,929.07 |
| Sin asignar | Médico | 15,823 | 14,946 | 33,981,010.63 |
| Pendiente | Administrativo | 447 | 447 | 878,351.91 |
| Pendiente | Médico | 6 | 6 | 5,700.77 |
| En curso | Administrativo | 13 | 13 | 18,356.72 |
| En curso | Médico | 7 | 7 | 8,037.30 |
| Completada | Administrativo | 2,574 | 2,535 | 4,325,676.28 |

No hay casos médicos completados.

## Por tipo de devolución, cumplimiento (indicador 2.2)

| Tipo | Total devoluciones | Completadas | Pendientes | % Cumplimiento | Monto completadas | Monto pendientes |
|---|---|---|---|---|---|---|
| Administrativo | 5,141 | 2,574 | 460 | 50.1% | 4,325,676.28 | 896,708.63 |
| Médico | 15,836 | (vacío) | 13 | (vacío) | (vacío) | 13,738.07 |
| **Total** | **20,977** | **2,574** | **473** | **12.3%** | **4,325,676.28** | **910,446.70** |

## Por rol y segmento (`dim_estado_flujo[rol]` y `[segmento]`, indicador 2.4)

| Rol | Sin asignar | Pendiente | En curso | Completada | Total casos | Monto total |
|---|---|---|---|---|---|---|
| Armador | 9,596 | 6 | 7 | | 9,609 | 21,822,460.00 |
| Auditor médico | 2 | | | | 2 | 5,146.97 |
| Ejecutivo | 8,332 | 447 | 13 | 2,574 | 11,366 | 23,447,455.71 |
| **Total** | **17,930** | **453** | **20** | **2,574** | **20,977** | **45,275,062.68** |

Monto por rol y segmento:

| Rol | Sin asignar | Pendiente | En curso | Completada |
|---|---|---|---|---|
| Armador | 21,808,721.93 | 5,700.77 | 8,037.30 | |
| Auditor médico | 5,146.97 | | | |
| Ejecutivo | 18,225,070.80 | 878,351.91 | 18,356.72 | 4,325,676.28 |

El rol sale del estado actual del caso (`dim_estado_flujo`): estados 1 a 4 Ejecutivo, 5 a 7 Armador, 8 Auditor médico.

## Duración por mes de llegada de la carta (indicador 2.7)

Casos activos con `ts_completado`, agrupados por `dim_fecha[anio_mes]` (mes de llegada de la carta).

| Mes | `meses_desde_corte` | Casos completados | Días promedio | Mediana |
|---|---|---|---|---|
| 2026-08 | 4 | 393 | 13.48 | 6.70 |
| 2026-09 | 3 | 720 | 8.56 | 5.87 |
| 2026-10 | 2 | 918 | 4.98 | 3.61 |
| 2026-11 | 1 | 544 | 2.48 | 1.99 |
| **Total** | | **2,575** | **6.75** | **3.88** |

Son 2,575 casos con fecha de completado, uno más que `Completadas` (2,574): un caso tiene `ts_completado` pero su estado actual no es Completada. Todos los casos completados llegaron entre agosto y noviembre, así que el filtro de últimos 6 meses no cambia el resultado con esta data.

## Casos abiertos al cierre de cada mes (indicador 2.8)

Casos activos que llegaron antes del cierre del mes (`ts_devolucion`) y que no estaban completados a esa fecha (`ts_completado` vacío o posterior). El segmento es el que tenía el caso a esa fecha: En curso si ya había pasado a un estado En proceso (`ts_inicio`), Pendiente si ya estaba asignado (`ts_asignado`), y Sin asignar en otro caso.

| Mes | Casos abiertos | Sin asignar | Pendiente | En curso | `meses_desde_corte` |
|---|---|---|---|---|---|
| 2026-06 | 6,849 | 6,849 | 0 | 0 | 6 |
| 2026-07 | 7,155 | 7,155 | 0 | 0 | 5 |
| 2026-08 | 9,514 | 9,403 | 110 | 1 | 4 |
| 2026-09 | 12,827 | 12,355 | 452 | 20 | 3 |
| 2026-10 | 15,634 | 15,099 | 507 | 28 | 2 |
| 2026-11 | 18,402 | 17,745 | 619 | 38 | 1 |
| 2026-12 | 18,402 | 17,745 | 619 | 38 | 0 |

Diciembre repite noviembre porque la data llega hasta el 1 de diciembre. Los abiertos de hoy por estado actual son 18,403 (17,930 + 453 + 20): la diferencia de 1 es el caso que tiene `ts_completado` pero no está en estado Completada. El segmento a la fecha no coincide con el segmento actual, porque usa el historial.

## Adherencia por mes y tipo (indicador 1.11)

Base: casos activos dentro de fecha (`es_base_adherencia`). Gestionadas: En curso o Completada (`es_gestionado`). Mes de llegada de la carta.

| Mes | Base adm. | Gest. adm. | % adm. | Base méd. | Gest. méd. | % méd. | Base total | Gest. total | % total |
|---|---|---|---|---|---|---|---|---|---|
| 2026-02 | 535 | | | 397 | | | 932 | | |
| 2026-03 | 62 | | | 1,252 | | | 1,314 | | |
| 2026-04 | 79 | | | 1,067 | | | 1,146 | | |
| 2026-05 | 115 | | | 463 | | | 578 | | |
| 2026-06 | 48 | | | 327 | | | 375 | | |
| 2026-07 | 16 | | | 119 | | | 135 | | |
| 2026-08 | 466 | 364 | 78.1% | 1,615 | | | 2,081 | 364 | 17.5% |
| 2026-09 | 909 | 704 | 77.4% | 2,654 | 6 | 0.2% | 3,563 | 710 | 19.9% |
| 2026-10 | 1,039 | 907 | 87.3% | 2,229 | 1 | 0.0% | 3,268 | 908 | 27.8% |
| 2026-11 | 734 | 544 | 74.1% | 1,760 | | | 2,494 | 544 | 21.8% |
| **Total** | **4,003** | **2,519** | **62.9%** | **11,883** | **7** | **0.1%** | **15,886** | **2,526** | **15.9%** |

Las celdas vacías son meses sin gestionadas: DAX devuelve vacío en vez de 0 (el `.csv` original muestra 0.0). La adherencia administrativa por mes es parecida a la del `.csv` original con la data anterior (77.9%, 77.3%, 87.1%, 63.7% de agosto a noviembre).

## Por ejecutivo (`fact_caso_evento[user_name_norm]`, indicador 3.1)

Asignaciones de casos activos. Pendientes, En curso y Completadas se atribuyen solo a la asignación vigente (la última del caso). Productividad = Completadas / Asignadas. Avance = (En curso + Completadas) / Asignadas.

| Usuario | Asignadas | Monto asignadas | Pendientes | Monto pend. | En curso | Monto en curso | Completadas | Monto compl. | % Productividad | % Avance | Reasignaciones |
|---|---|---|---|---|---|---|---|---|---|---|---|
| jcumpa | 403 | 1,031,020.38 | 20 | 42,583.79 | 7 | 8,037.30 | 352 | 933,243.17 | 87.3% | 89.1% | 1 |
| ext_fquispeh | 395 | 272,373.39 | 48 | 21,167.05 | | | 320 | 234,130.45 | 81.0% | 81.0% | 2 |
| ext_epablo | 335 | 244,414.16 | 58 | 59,569.62 | 1 | 642.34 | 269 | 177,564.24 | 80.3% | 80.6% | 3 |
| amendozao | 305 | 951,035.92 | 64 | 51,362.46 | 2 | 1,277.95 | 227 | 861,399.87 | 74.4% | 75.1% | 3 |
| ext_iinga | 303 | 212,036.41 | 34 | 19,579.48 | | | 265 | 181,820.37 | 87.5% | 87.5% | 1 |
| ext_cpoma | 255 | 485,787.22 | | | | | 190 | 361,074.70 | 74.5% | 74.5% | |
| ext_dtenorio | 252 | 252,729.00 | 81 | 44,135.23 | 3 | 2,293.83 | 160 | 199,734.73 | 63.5% | 64.7% | |
| ext_jdominguezb | 243 | 204,985.82 | 35 | 29,503.52 | | | 199 | 167,564.75 | 81.9% | 81.9% | |
| ext_kquiroz | 190 | 125,142.84 | | | | | 188 | 123,741.14 | 98.9% | 98.9% | |
| ext_aolivares | 154 | 525,224.56 | 13 | 67,681.94 | | | 131 | 438,382.62 | 85.1% | 85.1% | |
| marruea | 126 | 442,600.94 | 40 | 391,467.18 | | | 58 | 44,782.05 | 46.0% | 46.0% | 1 |
| yayvar | 85 | 97,295.71 | 25 | 30,938.07 | | | 58 | 64,402.05 | 68.2% | 68.2% | |
| ext_rzarate | 54 | 75,864.95 | 2 | 38,616.87 | | | 44 | 22,888.92 | 81.5% | 81.5% | 27 |
| cjaicoz | 39 | 271,100.44 | 2 | 1,435.49 | | | 34 | 253,896.47 | 87.2% | 87.2% | |
| ext_rvillanueva | 37 | 155,992.44 | 13 | 21,391.54 | | | 23 | 133,941.61 | 62.2% | 62.2% | |
| ext_fflores | 29 | 42,567.31 | 13 | 10,215.21 | | | 14 | 30,990.14 | 48.3% | 48.3% | |
| ext_nvasquezr | 21 | 60,660.56 | 1 | 5,754.64 | 3 | 7,837.41 | 16 | 45,921.07 | 76.2% | 90.5% | |
| janaya | 14 | 22,224.64 | | | 3 | 3,856.93 | 6 | 9,679.48 | 42.9% | 64.3% | |
| ext_mcobenas | 12 | 55,706.19 | 2 | 36,501.51 | | | 6 | 10,557.60 | 50.0% | 50.0% | |
| ext_iarroyo | 4 | 225.13 | | | | | 4 | 225.13 | 100.0% | 100.0% | |
| user_executive | 3 | 15,667.02 | 1 | 11,645.30 | | | 2 | 4,021.72 | 66.7% | 66.7% | |
| bhuaman (sin match) | 2 | 960.32 | 1 | 503.78 | | | 1 | 456.54 | 50.0% | 50.0% | |
| bhuamanz | 2 | 14,852.87 | | | | | 1 | 14,223.65 | 50.0% | 50.0% | |
| cfarfanp | 2 | 3,836.78 | | | 1 | 2,448.26 | 1 | 1,388.52 | 50.0% | 100.0% | |
| ext_aalba | 2 | 2,312.10 | | | | | 2 | 2,312.10 | 100.0% | 100.0% | |
| jcordovac | 2 | 6,775.47 | | | | | 2 | 6,775.47 | 100.0% | 100.0% | |
| kmendezg | 1 | 557.72 | | | | | 1 | 557.72 | 100.0% | 100.0% | |
| **Total** | **3,270** | **5,573,950.29** | **453** | **884,052.68** | **20** | **26,394.02** | **2,574** | **4,325,676.28** | **78.7%** | **79.3%** | **38** |

Un caso reasignado cuenta una vez por cada asignación (comentario del `.sql` original de 3.1), por eso el monto asignado total supera el monto de los casos asignados. Las celdas vacías son ceros.

## Por perfil del usuario (`dim_usuario[perfil_principal]`, indicador 3.2)

Asignaciones de casos activos (`fact_caso_evento`), por el perfil principal del usuario que recibió la asignación.

| Perfil principal | Usuarios con asignaciones | Asignadas | Completadas | % Productividad |
|---|---|---|---|---|
| Ejecutivo | 25 | 3,267 | 2,572 | 78.7% |
| Supervisor | 1 (kmendezg) | 1 | 1 | 100.0% |
| (Blank) | 1 (bhuaman, sin match) | 2 | 1 | 50.0% |
| **Total** | **27** | **3,270** | **2,574** | **78.7%** |

`dim_usuario` tiene 71 usuarios: Ejecutivo 45, Supervisor 21, Sin perfil 2, Armador 1, Auditor médico 1 y la fila Sin asignar. Hoy solo usuarios Ejecutivo y un Supervisor reciben asignaciones. Los roles Tramador y Responsable de Envío llegan en 2027.

Por usuario asignado actualmente al caso (`fact_caso_devolucion[id_usuario_asignado]`): Sin asignar 17,918 casos; Ejecutivo 3,059 casos (2,574 completados).

## Cartas (`fact_carta`, indicadores 1.12, 1.13 y 1.16)

| Canal | Cartas | Activas | Con error | Procesadas (SUCCESS) | Procesadas con casos |
|---|---|---|---|---|---|
| Correo | 5,717 | 5,241 | 532 | 5,185 | 5,134 |
| Carga manual | 4,243 | 3,996 | 247 | 3,996 | 3,922 |
| **Total** | **9,960** | **9,237** | **779** | **9,181** | **9,056** |

Cartas con al menos un caso (`tiene_casos`): 9,056; todas son SUCCESS.

### Cartas con error por tipo (1.13)

| Tipo de error | Cartas |
|---|---|
| BEDROCK_INVOICES_LOW_CONFIDENCE | 589 |
| BEDROCK_MAX_LIMIT_PAGES | 188 |
| BEDROCK_EMPTY_LETTER | 2 |
| **Total** | **779** |

## Facturas procesadas (`fact_caso_devolucion`, todos los casos, indicador 1.17)

| Dato | Valor |
|---|---|
| Facturas con al menos un caso | 19,883 |
| Facturas con datos de OMNI (`tiene_datos_omni`) | 19,827 |
| Importe de facturas con datos de OMNI (una vez por factura) | 42,672,436.30 |

1.17 cuenta todos los casos, activos o no (como el `.sql` original, que lee `invoices` sin filtrar). El importe suma cada factura una sola vez, aunque tenga varios casos.
