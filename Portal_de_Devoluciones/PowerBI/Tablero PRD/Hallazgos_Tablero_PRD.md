# Hallazgos: Tablero PRD de Devoluciones (Power BI)

Versión 2. Reemplaza el análisis inicial, que solo tenía los CSV. Ahora se suman:

- `Advanced Editor\*.txt`: el Power Query (M) de 12 consultas.
- `Data\4. Devoluciones.pbix`: el tablero PRD del cliente.
- `..\Indicadores Portal de Devoluciones.pbix`: un segundo tablero, ya construido sobre el datalake del portal.

De los `.pbix` extraje (con la librería `pbixray`, en un entorno temporal) el modelo completo: relaciones, medidas, columnas calculadas, tablas calculadas y estructura de páginas y visuales. Los archivos crudos están en `PowerBI\_extraccion\`:

| Archivo | Contenido |
|---|---|
| `prd_limpio.txt` | Modelo del tablero PRD: DAX y M completos |
| `ind_limpio.txt` | Modelo del tablero "Indicadores Portal": medidas, relaciones y esquema |
| `visuales_prd.txt`, `visuales_ind.txt` | Páginas, visuales, campos y filtros usados |
| `notas_dashboard_PRD.txt` | Textos de los cuadros de texto del tablero PRD |
| `modelo_*.txt` | Salida sin filtrar (incluye ~40 tablas de fecha automáticas que se pueden ignorar) |

Foto de datos: **14-Dic-2026** (`TODAY()` en el momento de la descarga). "Última actualización: 14 Dic. 2026, 10:30 am" figura en el propio tablero.

## 1. Conclusión principal

1. **Ya conocemos la lógica del tablero PRD.** De las columnas calculadas que antes no podía reproducir, todas salvo las que vienen de los Excel/CSV de origen tienen ahora su fórmula DAX completa. Reimplementé `%Penalidad`, `Motivo_Homologado` y `Estado_enc` con Python sobre tus CSV y coinciden con lo exportado (ver §5).
2. **Dos de las fuentes que creías faltantes ya están en el datalake.** `data_encuentros_devo` y `data_encuentros_ci` salen de Athena, base `auna-dl-cicloefectivo`, vía el DSN `SimbaAthena_PRD_OperacionesCiclo`.
3. **El segundo `.pbix` (Indicadores Portal de Devoluciones) es el tablero del portal.** Lee de Athena, base `auna-dl-prd-analytics-portaldev`, DSN `SimbaAthena_BI_PRD`. Es la capa que se está construyendo con el CDK.
4. **Lo que falta traer al datalake son tres archivos manuales y un Google Sheet** (§3).

## 2. Los dos tableros son distintos

| | Tablero PRD (cliente) | Indicadores Portal de Devoluciones |
|---|---|---|
| Foco | Cartera de devoluciones (SAP), auditoría médica, motivos | Gestión de casos del portal: flujo, ejecutivos, calidad de cartas |
| Fuentes | Google Sheet, 3 archivos en `G:\`, 2 tablas Athena | 16 tablas `dim_*`/`fact_*` en Athena (`portaldev`) |
| Modelo | Tablas planas + `LOOKUPVALUE`/DAX; relaciones solo con dimensiones pequeñas | Estrella: 1 hecho de casos, 1 de eventos, 1 de cartas, 1 de facturas borrador, 10 dimensiones |
| Medidas | 9 medidas | 46 medidas, organizadas en carpetas |
| Páginas | 4 | 6 |
| Cobertura | 1 de las 5 tablas de hechos (digitales) viene del portal | Solo datos del portal |

Implicación: la migración no consiste en reemplazar un tablero por el otro. Hay que **añadir al modelo del portal** las vistas de cartera, auditoría médica y motivos, que hoy solo existen en el tablero PRD.

## 3. Fuentes de datos reales

| Tabla PRD | Origen | Cómo se actualiza | Estado en AWS |
|---|---|---|---|
| `1_Devo_Fisicas` | Google Sheets, hoja "FISICO GENERAL" (id `1Buqx8PwNfZfeLg-3jQBXFeEsbDieGLWdWPBZdy0NMVQ`) | Carga manual (Torre de Control, "Eva") | No |
| `2_Devo_Digitales` | `G:\Ciclo de Efectivo\4. Friedman A\7. Devoluciones\1_Dev_Digitales_Aunados.xlsx`, hoja `Dev_Digitales` | Excel con carga manual de cuadros "Aunados" | Parcial: el portal registra estas devoluciones, pero el Excel agrega `Control Fecha`, `Estado SAP Actual`, `Fecha NC`, `N° Nota de Crédito`, `Importe de NC` |
| `3_Envio_AMedica` | `G:\...\7. Devoluciones\BASE_GENERAL.csv` (55 columnas) | Manual (auditoría médica, Drive/Zentra) | No |
| `5_CI_Devoluciones` | `G:\...\4. Carteras internas diarias\Cartera Interna 14.12.xlsx`, hoja `cartera_interna` | Un archivo por día | No (el proceso que genera el Excel es externo) |
| `data_encuentros_devo` | Athena `auna-dl-cicloefectivo.data_encuentros_devo` | Datalake | **Sí** |
| `data_encuentros_ci` | Athena `auna-dl-cicloefectivo.data_encuentros_ci` | Datalake | **Sí** |
| `Diccionario_Motivos` | `DATATABLE` escrita a mano dentro del `.pbix` (54 reglas) | Manual | No (hay que versionarla) |
| `Aseguradora`, `Sede_Institucion`, `Tipo_*`, `Estatus_Devo` | Listas escritas a mano en el `.pbix` | Manual | No |
| `Fecha_Cosecha`, `Fecha_Devolucion` | `CALENDAR(2015-01-01, 2027-12-31)` | Calculada | n/a (en el portal ya existe `dim_fecha`) |

Notas:
- `5_CI_Devoluciones` solo tipa 52 columnas en M. Las 88 columnas del CSV vienen así: 52 tipadas + otras ~20 que el Excel ya trae (`Sub-Estado`, `Familia Sub-Responsable`, `Linea de Factura`, `Sub Mecanismo`, `Monto Pactado CPM`, `Ing Fin Prorr`, etc.) + 16 calculadas en DAX (§4.3). Es decir, **toda la lógica de cartera (responsable, estado de cartera, mecanismo, abono) está dentro del Excel diario**, no en Power BI.
- `5_CI` apunta a un archivo con fecha en el nombre (`Cartera Interna 14.12.xlsx`). Cada vez que se actualiza hay que cambiar la ruta a mano. Es un riesgo operativo del tablero actual.
- `G:\` es una unidad de red. Por eso el tablero no se puede refrescar sin acceso a ella.

## 4. Lógica del tablero PRD

### 4.1 Relaciones (solo 12, todas muchos-a-uno hacia dimensiones pequeñas)

`1_Devo_Fisicas` y `2_Devo_Digitales` se relacionan con `Tipo_Devolucion`, `Tipo_Registro`, `Sede_Institucion` (por `Sede` / `Sociedad`), `Estatus_Devo`, `Aseguradora` (por `Garante`) y `Tipo_Encuentro` (por `Tipo_episodio`).

**No hay relaciones entre las tablas grandes.** Se enlazan con `LOOKUPVALUE`, `FILTER(ALL(...))` y columnas calculadas por `Key_Encuentro`. Los calendarios `Fecha_Cosecha` y `Fecha_Devolucion` tampoco tienen relación directa visible en el modelo.

### 4.2 Cadena de cálculo (cómo se encadenan las tablas)

```
1_Devo_Fisicas  ┐                       ┌─ Estado_Cartera (LOOKUP a 5_CI.Estado_Actual_Responsable)
2_Devo_Digitales┤─ UNION ─> 4_BD_FISICO_DIGITAL ─> Motivo_Homologado, Garante - ok
                │             │
                │             └─ (Estado_Enc UNICO/ULTIMA) ──> 5_CI: Tipo_Devolucion, Tipo_Registro,
                │                                              Detalle_Devo_Obs, Fecha_Devo_IAFA
data_encuentros_devo ─> Fecha_Data, Tipo_episodio, Estado_SAP (en 1 y 2)
                       Fecha_Data_Cierre y Fecha_Dev_SAP (en 3)
data_encuentros_ci   ─> EST_RECIBIDO/DEVUELTO, FECHA_RECIBIDO/DEVUELTO (en 5)
2_Devo_Digitales ──A_MEDICA──> existe la clave en 3_Envio_AMedica?
3_Envio_AMedica  ──Fecha_Devo_IAFA, Observaciones──> 4_BD_FISICO_DIGITAL
```

Hay una **dependencia circular lógica** entre 1/2, 5 y 4: `Estado_Cartera` (de 1 y 2) se lee de 5, y las columnas `Tipo_Devolucion`/`Detalle_Devo_Obs` de 5 se leen de 4, que se arma con 1 y 2. No es circular a nivel de columna, pero obliga a un orden de cálculo: primero 1, 2 y 3 (base), luego 4, luego 5.

### 4.3 Reglas por columna (DAX original)

**Comunes a 1 y 2**

| Columna | Regla |
|---|---|
| `Key_Encuentro` | `Factura & "-" & Encuentro` |
| `Tipo_Dev_Reg` | Constante: "Fisico" (1) / "Digital" (2) |
| `Garante` | Búsqueda por texto, en orden: `mapfre` → Mapfre, `la positiva` → La Positiva, `rimac` → Rimac, `pacifico` (2: `pacífico`) → Pacifico, `semefa` → Semefa, `sanitas` → Sanitas, resto → Otros. En 1 se evalúa sobre `Compañía`; en 2 sobre `Aseguradora` |
| `Estado_Cartera` | `LOOKUPVALUE(5_CI.Estado_Actual_Responsable, 5_CI.Key_Encuentro, Key_Encuentro)` |
| `Estatus` | "Pendiente" si `Estado_Cartera` tiene valor, si no "Resuelto" |
| `Fecha_Data` | `LOOKUPVALUE(data_encuentros_devo.Fecha_Data, ..encuentro, Encuentro)`, donde `Fecha_Data` de esa tabla = `COALESCE(fecha_alta, fecha_apertura)` |
| `Tipo_episodio` | `LOOKUPVALUE(data_encuentros_devo.tipo_episodio_desc, ..encuentro, Encuentro)` |
| `Estado_enc` | Cuenta filas con la misma `Key_Encuentro`. Si 1 → UNICO. Si la fecha de carta es la máxima del grupo → ULTIMA DEVOLUCION. Si no → DUPLICADO |

**Solo en 1:** `Fecha_Hoy = TODAY()`, `Estado_SAP = LOOKUPVALUE(data_encuentros_devo.estado_sap, ..key_factura_encuentro, Key_Encuentro)`.

**Solo en 2**

| Columna | Regla |
|---|---|
| `Dias_Trans` | `TODAY() − Fecha_Data` |
| `Dias_Trans_Devo` | `TODAY() − Fecha de Carta de la IAFAS` |
| `Rango_Dias_Devo` | Buckets: ≤5, ≤12, ≤19, ≤30, ≤45, ≤60, ≤90, >90 |
| `A_MEDICA` | "DRIVE MEDICO" si la clave existe en `3_Envio_AMedica`, si no "NO SE ENCUENTRA EN DRIVE" |
| `%Penalidad` | Ver tabla de penalidad más abajo. Usa `Garante`, `Sociedad` y `Dias_Trans` |
| `Control Fecha` | **No es DAX.** Viene ya calculada en el Excel `1_Dev_Digitales_Aunados.xlsx` |

**Tabla de penalidad** (misma lógica en 2 y en 5; en 2 la sede es `Sociedad` y los días son `Dias_Trans`; en 5 son `Sede` y `Dias diferencia = TODAY() − Fecha Data`)

| Garante | Sede | Días | Penalidad |
|---|---|---|---|
| Rimac | Vallesur | ≤90 / ≤120 / ≤150 / ≤180 / >180 | 0 / 2% / 4% / 8% / 10% |
| Rimac | Delgado, Bellavista, Miraflores, Camino Real, Oncocenter | ≤90 / ≤120 / ≤150 / ≤180 / >180 | 0 / 10% / 20% / 30% / 50% |
| Rimac | otras | cualquiera | 0 |
| Pacifico | cualquiera | ≤180 / ≤365 / >365 | 0 / 30% / 100% |
| Mapfre | cualquiera | ≤180 / ≤365 / ≤546 / >546 | 0 / 30% / 50% / 100% |
| Semefa | Delgado, Bellavista, Camino Real | ≤180 / ≤365 / >365 | 0 / 30% / 100% |
| Semefa | otras | cualquiera | 0 |
| La Positiva, Sanitas, Otros | cualquiera | cualquiera | 0 |

Observación clave: **la penalidad depende de los días desde `Fecha_Data` (fecha de alta o apertura del encuentro), no de los días desde la carta.** Esto cambia lo que dije en la versión 1.

Riesgo: si `Fecha_Data` es vacía (en 2 solo el 42% la tiene), DAX trata el vacío como 0 y el resultado es penalidad 0%. Esto subestima la penalidad en 58% de las devoluciones digitales. Hay que decidir si se replica o se corrige.

**`3_Envio_AMedica`**

| Columna | Regla |
|---|---|
| `Key_Encuentro` | `N° FACTURA & "-" & Encuentro` |
| `Fecha_HOY` | `TODAY()` |
| `Rango_30_fDev` | `TODAY() − FECHA DE ATENCIÓN` < 30 → "[< 30]", si no "[> 30]" |
| `Rango_Importe` | ≤500, ≤2,500, ≤10,000, resto (hay dos etiquetas "3." duplicadas, ver §6) |
| `Tiempo_respuesta_aud_medica` | `FECHA RESOLUCIÓN − FECHA ENVÍO AUDITORIA` en días |
| `GARANTE-FILTRO` | Misma búsqueda por texto que `Garante`, aplicada a `GARANTE HOMOLOGADO` |
| `Rango_fecha_Resuelto` | Si `ESTADO RESPUESTA` = Resuelto → "0.[Ya resuelto]". Si "sin resolver": días desde envío ≤7, ≤14, ≤21, ≤30, resto ("5.[Mas 60 Dias]") |
| `Validacion_Estado_Drive` | Por clave: 1 fila → UNICO. Si el último registro (por `FECHA ENVÍO AUDITORIA`) está RESUELTO y este no → PENDIENTE ACTUALIZAR DRIVE. Si ambos RESUELTO → ACTUALIZADO. Si este "sin resolver" → POR CERRAR ESTATUS. Resto DUPLICADO |
| `Sociedad` | Mapa de `SEDE` (sin tildes) a código SAP: Vallesur 1640, Delgado 1400, Camino Real/Chiclayo/GSP Trujillo 1630, Oncocenter/Guardia Civil 1210, Miraflores 1650, Bellavista 1620, Servimédicos 1610 |
| `Observaciones` | De `4_BD_FISICO_DIGITAL`: toma el registro de esa clave con `Estado_Enc` UNICO/ULTIMA y, a igualdad, prefiere "Digital" |
| `Fecha_Devo_IAFA` | `MAX(4_BD.Fecha_Devo_IAFA)` de la clave, solo filas UNICO/ULTIMA |
| `Fecha_Data_Cierre` | `LOOKUPVALUE(data_encuentros_devo.Fecha_Data, ..key_factura_encuentro, Key_Encuentro)` |
| `Fecha_Dev_SAP` | `MAX(data_encuentros_devo.fecha_hora_sistema)` con `estado_sap = "DEVUELTO"` |
| `Fecha_Dev_SAP_drive` | `Fecha_Devo_IAFA` si existe; si no, `Fecha_Dev_SAP` solo cuando `Validacion_Estado_Drive` = UNICO/ULTIMA DEVOLUCION |
| `Alerta_Secuencia_Validacion` | Por clave, compara la primera fecha CONFORME (o "CONFORME2") con la primera NO CONFORME. Casos: POR ASIGNAR, SIN FECHA DE ENVÍO, NO CONFORME A CONFORME (filas conformes / no conformes), ALERTA: CONFORME A NO CONFORME, SIN CAMBIO DE SECUENCIA (conforme / no conforme), OTROS |
| `Alerta_Secuencia_Validacion - Grupo` | CONFORME (NO CONFORME A CONFORME - CONFORME y SIN CAMBIO - CONFORME) / NO CONFORME (los otros tres) |
| `Estado_enc` | Distinto a 1 y 2: 1 fila → UNICO; si `DATEVALUE(FECHA DE RPTA DE AUDITORIA)` = última `FECHA ENVÍO AUDITORIA` → ULTIMA DEVOLUCION; si no, DUPLICADO. Como esa columna casi siempre está vacía o con correos (§6), prácticamente todo lo repetido cae en DUPLICADO |
| Resto (A–O, `MEDICO AUDITOR`, `ESTADO RESPUESTA`, `VALIDACIÓN DEL ARCHIVO`, etc.) | Vienen del CSV; no se calculan |

**`4_BD_FISICO_DIGITAL`** (tabla calculada)

`UNION` de 1 y 2 con 17 columnas homologadas (mapeo en `prd_limpio.txt`). Columnas propias:

| Columna | Regla |
|---|---|
| `Estado_Cartera` | `LOOKUPVALUE(5_CI.Estado_Actual_Cartera, ..Key_Encuentro, KEY_ENCUENTRO)`. Distinto a 1 y 2, que usan `Estado_Actual_Responsable` |
| `Observacion_Normalizada` | `UPPER`, quita saltos de línea y espacio duro, quita tildes y Ñ, `TRIM` |
| `Motivo_Homologado` | Vacío → "SIN OBSERVACION". Busca en `Diccionario_Motivos` las `PalabraClave` contenidas en el texto, toma la de menor `Prioridad`. Sin coincidencia → "POR VALIDAR" |
| `Garante - ok` | Búsqueda por texto: Mapfre, La Positiva, Rimac, Pacifico, Semefa, Sanitas. Además: sedapal, "serv agua potab", sima, "servicios industriales de la marina", petroperu y mef → "La Protectora". Resto → Otros |

**`5_CI_Devoluciones`** (16 columnas calculadas; las demás vienen del Excel)

| Columna | Regla |
|---|---|
| `Key_Encuentro` | `Referencia & "-" & Encuentro` |
| `Tipo_Devolucion` | Busca la clave en 4 (UNICO/ULTIMA). Sin coincidencia → "Otro canal de ingreso". Si hay, prioriza el registro Digital; si no, el general; si ninguno tiene tipo → "Por Clasificar" |
| `Tipo_Registro` | Misma lógica sobre `Tipo_Registro` |
| `Detalle_Devo_Obs` | Misma lógica sobre `Observación/Detalle`. Sin clave en 4 → "No existe drive"; sin observación → "Falta de observaciones - Drive" |
| `Fecha_Devo_IAFA` | `MAX(4.Fecha_Devo_IAFA)` de la clave, UNICO/ULTIMA |
| `Rango_Dias_Cosecha` | `TODAY() − Fecha Data` ≤180 → "< 180 Dias", si no ">180 Dias" |
| `EST_RECIBIDO`, `EST_DEVUELTO`, `FECHA_RECIBIDO`, `FECHA_DEVUELTO` | `LOOKUPVALUE` a `data_encuentros_ci` con `KEY = sociedad & referencia` (igual a `5_CI.Key`) |
| `FECHA_DEV_SAP_DRIVE` | `Fecha_Devo_IAFA` si existe; si no, `FECHA_DEVUELTO` |
| `DIAS_TRANS_DEV_SAP_DRIVE` | `FECHA_DEV_SAP_DRIVE − FECHA_RECIBIDO` en días |
| `ESTADO_DIAS_IAFA` | Sin fecha IAFA pero con `FECHA_DEVUELTO` → EXTEMPORANEO-SAP. Sin días → "SOLO CONTEMPLA TRANSITO DEVOLUCIONES". Días <0 → REVISAR. Plazo por garante: Rimac, Mapfre, Sanitas 15 días; Pacifico y La Positiva 20; otros 30. Dentro → NO EXTEMPORÁNEO, fuera → EXTEMPORÁNEO |
| `Rango_dias_trans_dev` | Días desde `FECHA_DEV_SAP_DRIVE` hasta hoy: ≤30, ≤60, ≤90, ≤120, ≤180, >180. Nota en el modelo: se mide con la fecha de devolución de SAP porque hay negociación con la IAFA |
| `Dias diferencia` | `TODAY() − Fecha Data` |
| `%Penalidad` | Tabla de penalidad de arriba |

**Plazos por garante (reglas de negocio nuevas, no estaban en los datos):** 15 días (Rimac, Mapfre, Sanitas), 20 (Pacifico, La Positiva), 30 (otros). El portal ya tiene `dim_aseguradora.plazo_dias`, que probablemente guarda lo mismo.

### 4.4 Medidas del tablero PRD

| Medida | Fórmula |
|---|---|
| `Encuentros_Q`, `Encuentros_DM` | `COUNT` sobre `3_Envio_AMedica[Encuentro]` / `[Key_Encuentro]` (cuenta filas) |
| `Importe_devo`, `Importe_DM` | `SUM(3_Envio_AMedica[IMPORTE (CON IGV)])` (duplicadas) |
| `Encuentros_CI`, `Importe_CI` | `COUNT(5_CI[Key_Encuentro])` / `SUM(5_CI[Monto Total])` |
| `Ticket_prom_DM` | `Importe_DM / Encuentros_DM` |
| `Encuentros Recuperados` | Por clave: 1 si la primera fecha de envío NO CONFORME es anterior a la primera CONFORME |
| `Encuentros Unicos No Conformes` | Por clave: 1 si tiene una sola fila y es NO CONFORME |

Las dos medidas con `SUMX` son las únicas con lógica propia. `Encuentros Recuperados` y `Encuentros Unicos No Conformes` **no aparecen en ningún visual** del PRD; solo existen en el modelo.

### 4.5 Páginas del tablero PRD

| Página | Contenido |
|---|---|
| 1. Devoluciones (tamaño 2400×3650) | Basada en `5_CI`. Tarjetas de importe y encuentros por Tipo_Devolucion; gráficos de importe por garante, institución, cliente, fecha cosecha y fecha devolución; combo importe/encuentros por `Rango_dias_trans_dev`; matrices por tipo de devolución y rango; importe por estado de expediente (`ESTADO_DIAS_IAFA`), por `%Penalidad` y por `Rango_Dias_Cosecha`; tabla de detalle. Filtros de página: `Estado Abono`, `Estado_Actual_Cartera`, `Responsable`. Segmentadores: garante, garante homologado, institución, tipo de encuentro, mecanismo, fechas, búsqueda por factura y por encuentro |
| 2. Devoluciones Médicas (2450×6500) | Basada en `3_Envio_AMedica`. Importe y encuentros por estado de respuesta, tipo de atención, validación de archivo, garante, sede y fecha; combo por rango de días; pivot "Importe y encuentros en auditoría médica"; pivot "Tabla de validación de expedientes" (`Alerta_Secuencia_Validacion` × `Estado_enc`); tablas de detalle. Hay dos bloques: "Pendiente de revisión" y "Expedientes resueltos por Auditoría Médica", con filtros distintos por `ESTADO RESPUESTA` |
| 3. Motivos de devolución (2400×2400) | Basada en `4_BD_FISICO_DIGITAL`. Importe por tipo de devolución, por garante, drive y aunados; tabla general de motivos con búsqueda por observación, factura y encuentro |
| 4. Consideraciones BI | Nota de negocio (ver abajo) |

Nota de negocio que aparece en el tablero: *para que un expediente sea "CONFORME" en "Validación de Archivo", dentro del PDF de la devolución deben coincidir con el registro del masivo: carta de observación, factura, encuentro y monto.*

Observación: los cuadros de texto de la página 4 están repetidos tres veces con el mismo texto.

### 4.6 Qué cubre ya el tablero "Indicadores Portal"

Páginas: Resumen, Gestión, Ejecutivos, Calidad de cartas, Detalle, Validación. Mide casos (activos), facturas, monto, completadas/pendientes, adherencia, días de gestión, cartas con error, asignaciones por ejecutivo. Cruces con el PRD:

| Concepto PRD | Equivalente en el portal | Brecha |
|---|---|---|
| `2_Devo_Digitales` | `fact_caso_devolucion` (+ `dim_*`) | Falta `Control Fecha` (existe `fuera_de_fecha`), `Estado SAP` (existe `estado_sap`), NC y penalidad |
| `Tipo_Devolucion`, `Garante`, `Sede`, `Tipo_Atencion` | `dim_tipo_devolucion`, `dim_aseguradora`, `dim_sede`/`dim_sede_omni`, `dim_tipo_atencion` | Hay que homologar nombres con los del PRD |
| Estados de gestión | `dim_estado_flujo` (portal, negocio, rol, segmento) | Distinto al `Estatus` PRD (Pendiente/Resuelto por cartera) |
| `1_Devo_Fisicas` | `dim_canal` ("canal de origen") quizás incluya físicas | Confirmar qué canales existen |
| `3_Envio_AMedica`, `4_BD`, `5_CI`, diccionario de motivos | No existen | Hay que ingestar y modelar |

## 5. Verificación de lo extraído contra los CSV

Reimplementé en Python las reglas y comparé con las columnas exportadas:

| Regla | Resultado |
|---|---|
| `%Penalidad` en `2_Devo_Digitales` | 100% de coincidencia (14,751 filas) |
| `%Penalidad` en `5_CI_Devoluciones` | 99.99% (122,397 de 122,404). Las 7 restantes tienen `Fecha Data` vacía; DAX da 0%, mi script no |
| `Estado_enc` en `1_Devo_Fisicas` | 100% |
| `Garante` en `2_Devo_Digitales` | 100% |
| `Motivo_Homologado` | 99.98% (7 filas que mi script deja en "POR VALIDAR" y el tablero clasifica como "Atención no califica como emergencia"; causa sin identificar) |
| `Observacion_Normalizada` | 96%. Difiere en el 4% restante por una causa que no identifiqué (probablemente caracteres especiales); no afecta al resultado de `Motivo_Homologado` |
| `Dias_Trans_Devo`, `Rango_Dias_Devo`, `Estatus` | Coinciden (verificado en la v1) |

El `.pbix` es consistente con los CSV; estas reglas son la lógica vigente de la foto del 14-Dic-2026.

## 6. Problemas de calidad y de lógica

**Datos (de la v1, siguen vigentes)**
- `Key_Encuentro` no es única en ninguna tabla.
- Cinco formatos de fecha distintos; el M usa `es`, `es-PE` y `en-US` según la consulta.
- `1_Devo_Fisicas`: 11 columnas vacías, 1 casi vacía.
- `3_Envio_AMedica`: `FECHA DE RPTA DE AUDITORIA` contiene correos y "AMBULATORIO"; hay `#REF!` y `#N/A`.
- `4_BD`: `Motivo_Homologado` queda en "POR VALIDAR" en 83% de las filas.

**Lógica (nuevo)**
1. `3_Envio.Estado_enc` usa `FECHA DE RPTA DE AUDITORIA`. Esa columna está casi vacía (21 valores, 18 son correos), así que `ULTIMA DEVOLUCION` casi nunca se asigna. Probablemente debía usar `FECHA ENVÍO AUDITORIA`.
2. `Rango_Importe` tiene dos etiquetas "3." (`3. [501 - 2,500]` y `3. [2501 - 10,000]`); la segunda debería ser "4." y la última "5.". Resultado: dos rangos se ordenan mal.
3. `Rango_Dias_Devo`: etiqueta `"3. [3 - 19]"` en vez de `[13 - 19]`.
4. `Rango_fecha_Resuelto`: el último rango se llama "5.[Mas 60 Dias]" pero empieza en >30. Además falta una categoría 31-60.
5. `Rango_dias_trans_dev`: salta de "4." a "6." (no hay "5.").
6. `ESTADO_DIAS_IAFA`: compara `Garante Homologado` con "RÍMAC" y "RIMAC" (el dato no trae tilde), y el 92.5% de las filas cae en "SOLO CONTEMPLA TRANSITO DEVOLUCIONES" por no tener días calculados.
7. Penalidad con `Fecha_Data` vacía = 0% (ver §4.3).
8. `Rango_30_fDev` y `Rango_fecha_Resuelto` dependen de `TODAY()`: cualquier export histórico los cambia.
9. `Garante - ok` clasifica por texto contenido (`"mef"`, `"sima"`); puede dar falsos positivos (cualquier garante que contenga esas letras).
10. `Motivo_Homologado` se arma con coincidencia de texto; el diccionario ocupa 54 reglas y cubre 17% del texto.
11. Tabla `4_BD` incluye `Sede_inst` con valores mezclados (Delgado vs Clínica Delgado).

## 7. Qué falta

Marcado como **Imprescindible** si bloquea la migración, **Útil** si acelera.

### Ya no hace falta
- Power Query y DAX de las tablas del PRD (los extraje del `.pbix`).
- Reglas de penalidad, `Estado_enc`, `Motivo_Homologado`, `Garante`.

### Imprescindible

**1. Cómo se genera `Cartera Interna dd.mm.xlsx`.** Es el origen de `5_CI` y trae más del 80% de las columnas (72 de 88). Hace falta saber quién lo genera, de qué sistema (SAP/Excel/Python) y con qué reglas se calculan `Responsable`, `Estado_Actual_Cartera`, `Estado Abono`, `Sub-Estado`, `Mesa`, `Red - Auna`. Esto **no está en Power BI**; la respuesta es una persona o un proceso. Pregunta a quien hace la cartera interna diaria (carpeta `4. Carteras internas diarias`, equipo "Friedman A").

**2. Cómo se genera `1_Dev_Digitales_Aunados.xlsx`.** Quién llena `Control Fecha`, `Estado SAP Actual`, `Fecha NC`, `N° Nota de Crédito`, `Importe de NC`. ¿Son datos que ya existen en el portal (`fuera_de_fecha`, `estado_sap`) o son manuales?

**3. Cómo se llena `BASE_GENERAL.csv` (auditoría médica)** y el Google Sheet "FISICO GENERAL". Queremos saber si se pueden sustituir por un formulario/flujo en el portal o si siguen como están.

### Útil (se obtiene desde Power BI Desktop o el Servicio)

**4. Esquema de las tablas Athena que ya existen**, para confirmar columnas y origen:
   - En la consola de AWS → **Athena** → elegir la base `auna-dl-cicloefectivo` → ejecutar `SHOW CREATE TABLE data_encuentros_devo;` y `SHOW CREATE TABLE data_encuentros_ci;`. Copia el resultado en un `.txt`.
   - Si son vistas (aparecen con otro ícono en el panel izquierdo), `SHOW CREATE VIEW <nombre>;` da la consulta SQL.
   - Haz lo mismo para `auna-dl-prd-analytics-portaldev` si necesitas la definición de `fact_caso_devolucion`.
   - Si no tienes permiso para Athena, pídele a quien administre el datalake que ejecute esos comandos.

**5. Valores de referencia del tablero (para validar la migración).**
   - En Power BI Desktop, abre `4. Devoluciones.pbix` → ve a cada página → **Archivo → Exportar → Exportar a PDF**. Guarda el PDF aquí. Así tendremos las cifras tal como las ve el cliente, con los filtros por defecto, para comparar después.
   - Repite para `Indicadores Portal de Devoluciones.pbix`.

**6. Lista de usuarios/roles con acceso al tablero.** En el **Power BI Service** (app.powerbi.com): abre el área de trabajo → el conjunto de datos → **Permisos** (o **Administrar permisos**). Interesa saber si existe seguridad por fila (RLS). En Power BI Desktop: **Modelado → Administrar roles**. Si el diálogo aparece vacío, no hay RLS.

**7. Frecuencia de actualización y dueños.** En el Service: **área de trabajo → conjunto de datos → ⋯ → Configuración → Actualización programada** y **Credenciales de origen de datos**. Ahí se ve cada cuánto se actualiza, qué puerta de enlace (gateway) usa y quién es el propietario. Anota la frecuencia y el nombre del gateway.

**8. Capturas (opcional).** Una captura de **Vista de modelo** (ícono de diagrama en la barra izquierda de Desktop) del tablero PRD. Mis relaciones vienen de la extracción, pero la captura confirma cuáles están activas e inactivas y su dirección.

### Decisiones que no son técnicas (preguntas para el cliente)

1. ¿Se replican las inconsistencias de §6 (por ejemplo, penalidad 0% sin `Fecha_Data`) o se corrigen? Corregirlas cambia las cifras históricas.
2. ¿Los plazos por garante (15/20/30 días) y la tabla de penalidad están vigentes? Están escritos en el código sin fecha ni referencia al contrato.
3. ¿`Encuentros_CI` / `Encuentros_DM` deben contar filas o encuentros únicos? Hoy cuentan filas (`COUNT`).
4. ¿El tablero final es uno nuevo (portal + cartera + auditoría médica + motivos) o el cliente mantiene dos tableros?

## 8. Propuesta de siguiente paso

Con lo que ya tenemos se puede avanzar sin esperar las respuestas del §7:

1. **Modelo objetivo en el datalake.** Definir las tablas a crear en la capa `analytics` para cartera (`fact_cartera_ci`), auditoría médica (`fact_envio_auditoria`), devoluciones físicas, `dim_motivo` (con la tabla de 54 reglas versionada) y `dim_garante` (con plazos y penalidades como datos, no como código).
2. **Vistas Athena** que repliquen las columnas calculadas (todas se pueden hacer en SQL: `LOOKUPVALUE` = join, `FILTER(ALL(...))` = ventana, `CONTAINSSTRING` = `LIKE`/`strpos`). Las dependencias del §4.2 marcan el orden.
3. **Prueba de equivalencia**: ejecutar las vistas sobre tus CSV (cargados en un Athena temporal, o con DuckDB local) y comparar columna a columna con lo exportado. Ya lo hice para penalidad, motivo y estado, falta el resto.

Dime si empiezo por el punto 3 (lo puedo hacer ahora mismo con los CSV, sin necesidad de AWS) o por el diseño del modelo objetivo.
