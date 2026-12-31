# Migración del tablero "4. Devoluciones" a AWS (esquema portaldev)

Bitácora paso a paso para modificar la **copia** del tablero de producción `4. Devoluciones.pbix` de modo que lea desde el esquema Athena de portaldev, en lugar de Excel, CSV, Google Sheets y el sandbox `auna-dl-cicloefectivo`.

**Alcance: solo se migran los orígenes de datos. La lógica del tablero no cambia.** Las columnas calculadas (DAX o Power Query), las medidas, la unión `4_BD_FISICO_DIGITAL` y los visuales se quedan como están. Lo único que cambia es de dónde llegan las columnas fuente.

Este documento se completa de forma incremental: cada vez que se migra una visualización se anota aquí qué hizo falta y qué se observó. Las secciones marcadas **(pendiente)** aún no se han ejecutado en Power BI Desktop.

> Los nombres de menú de Power BI Desktop se escriben en inglés (Home, Transform data, Model view, etc.).
> La guía se armó con el `.pbix` de producción del 21-dic-2026 (`PowerBI\Tablero PRD\4. Devoluciones (21-12-2026).pbix`), leyendo su modelo y sus visuales, y se actualizó con la versión del 22-dic-2026 (`4. Devoluciones 22-12-26.pbix`), que agregó el segmentador "Tipo de Mecanismo". Si la copia de trabajo difiere, ajustar los nombres.
>
> **Estado (23-dic-2026): la migración de orígenes está terminada en la copia de trabajo.** Quedan los pendientes con el cliente (tabla de abajo) y actualizar los textos de la página 4.

Documentos relacionados:

- `capa_analitica\construyendo_dashboard.md`: construcción del dashboard de indicadores del portal.
- `capa_analitica\DISENO.md`: diseño de la capa analítica. La sección 8 documenta, columna por columna, de qué tablas sale cada tabla de este tablero.
- `capa_analitica\diferencias_2_devo_digitales_portal_vs_excel.csv`: casos con diferencias entre el Excel del tablero y el portal (pendiente 5).
- `PowerBI\Tablero PRD\Hallazgos_Tablero_PRD.md`: hallazgos y reglas replicadas (§10).
- `ciclo_efectivo_devoluciones_cdk\README.md`: despliegue del flujo xlsx y del Glue job `crea_tablas_xlsx-job`.

---

## Principios de la migración

1. **Solo cambia el origen.** Si una columna ya se calcula en Power BI, se deja igual. Las tablas de AWS traen únicamente las columnas fuente que el tablero usa (en `snake_case`) y ningún cálculo.
2. **Replicar el comportamiento de PRD.** Si el tablero PRD tiene un error o regla rara, se replica y se reporta al cliente. No se corrige.
3. **Fechas del portal en hora de Perú** (decidido con el cliente el 23-dic-2026). La capa analytics convierte a `America/Lima` los momentos que el portal guarda en UTC; las fechas de negocio sin hora no se convierten. Detalle en Hallazgos §10.1.
4. **Datos de paciente.** El cliente confirmó que este tablero trabaja con ellos en una primera etapa. Solo se trae lo que el tablero muestra: `datos_paciente` de `3_Envio_AMedica`. No se traen DNI, historia clínica, médicos, usuarios ni textos libres que el tablero no usa.
5. **Filtro del portal desde el 10-ago-2026.** Aplica solo a los datos que vienen del portal (`fact_devo_digitales`), no a las tablas que vienen de xlsx.
6. **`data_encuentros_devo` se mantiene en el tablero** (el cliente confirmó que lo sigue necesitando). Se reemplaza su origen del sandbox por `fact_encuentros_devo`, que se construye en AWS con las mismas columnas.
7. **Cambios mínimos de nombre.** Los nombres pasan a `snake_case` (por ejemplo `'AA BB'` pasa a `aa_bb`). Cada cambio queda en las tablas de equivalencia del Paso 1.

---

## Pendientes con el cliente

| # | Paso | Tema | Qué validar |
|---|------|------|-------------|
| 1 | Todos | Zona horaria | **Decidido (23-dic-2026): hora de Perú.** Las fechas del portal venían en UTC y PRD muestra fecha Lima (coincidían 79.7%; 99.8% restando 5 h). La capa analytics convierte a `America/Lima` los momentos del portal (fecha de la carta, del caso, de asignación, de baja, de eventos y borradores). Pendiente: desplegar, ejecutar los flujos y refrescar el tablero. |
| 2 | Pasos 1, 2 y 7 | `data_encuentros_devo` | **Resuelto.** El cliente confirmó que el tablero la sigue usando. Se reemplazó por `fact_encuentros_devo` (ver pendiente 9 y Paso 7): `Tipo_episodio`, `Estado_SAP` y `Fecha_Data` de `1_Devo_Fisicas` y `2_Devo_Digitales`, `Fecha_Data_Cierre` y `Fecha_Dev_SAP` de `3_Envio_AMedica` y `Tipo_mencanismo` de `4_BD_FISICO_DIGITAL` ya salen de AWS. |
| 3 | Página 1 | Filtros sin efecto | Seis visuales de la página 1 tienen dos filtros sobre `4_BD_FISICO_DIGITAL` (`Estado_SAP = DEVUELTO` y `Estado_Enc` en `UNICO`, `ULTIMA DEVOLUCION`; se ven en el panel Filters al seleccionar el visual), pero solo muestran campos de `5_CI` y `4_BD` no tiene relación con `5_CI`: los filtros no hacen nada. Comprobado con DAX: `Importe_CI` (111,382,965.07) y `Encuentros_CI` (118,891) son iguales con y sin el filtro. Se replican tal cual. Visuales: (1) `ENCUENTROS POR TIPO DE DEVOLUCIÓN Y RANGO DE DIAS DEVUELTOS`, (2) `IMPORTE POR TIPO DE DEVOLUCIÓN Y RANGO DE DIAS DEVUELTOS`, (3) `IMPORTE POR ESTADO DE EXPEDIENTE`, (4) `TABLA DE DATOS GENERAL - DEVOLUCIONES`, (5) `IMPORTE SEGUN %PENALIDAD`, (6) `IMPORTE POR RANGO DE DIAS DEVOLUCION`. Decidir con el cliente si el filtro debe funcionar (cambiarían los números) o se quita. |
| 4 | Página 2 | `3_Envio_AMedica` desde CSV | PRD lee `BASE_GENERAL.csv`; AWS lee la hoja BASE GENERAL del xlsx. Se comparó el CSV del 21-dic con el xlsx del mismo día: el contenido es el mismo (69,003 de 69,016 filas idénticas; el resto son registros del 21-dic y unas 52 filas que el CSV, exportado 5 minutos antes, tenía sin fecha de atención ni paciente). Diferencias de formato: el CSV trae el importe redondeado a 2 decimales y el xlsx el valor completo (en la comparación fila a fila solo unas pocas filas difieren por ese redondeo), así que las sumas de importe pueden variar por centavos. Se usa el valor completo del xlsx. El cliente confirma que el CSV sale de ese xlsx. **Decidido (23-dic-2026): se sube el CSV.** Desde el 23-dic-2026 `3_Envio_AMedica` se carga desde `BASE_GENERAL.csv` (decisión del cliente: es el archivo que se sube al SFTP). El job tipa igual las columnas si vienen del xlsx o del csv: importe con coma de miles (`10,001.88`), fechas día/mes/año con barra o con guion, y el encabezado repetido `TIPO DE ENCUENTRO` queda como `tipo_de_encuentro_2`, igual que en el xlsx. Probado con los archivos reales del 21-dic: de 56,724 filas emparejadas, todas las columnas coinciden salvo las 51 filas que el CSV traía sin fecha de atención ni paciente y 3 importes que difieren por el redondeo a 2 decimales del CSV.|
| 5 | Pasos 1 y 2 | `2_Devo_Digitales` desde el portal | PRD lee un Excel manual (`1_Dev_Digitales_Aunados.xlsx`); AWS lo arma desde el portal desde el 10-ago-2026. Los datos coinciden en la gran mayoría de los registros (importe, aseguradora y sede coinciden en casi todos), pero hay casos con diferencias importantes: encuentros con tipo de devolución Médico en un lado y Administrativo en el otro, `Estado_SAP` distinto en unos 1,374 encuentros, fecha de recepción de la factura distinta en 177 y 107 encuentros que solo existen en el Excel. Detalle, ejemplos y archivo para validar en el origen en la sección "Detalle del pendiente 5" de abajo. Validar con el cliente cuál fuente muestra el dato correcto y si se acepta el cambio de fuente. |
| 6 | Todos | Unión en Spark | `fact_devolucion_fisico_digital` ya trae la unión calculada. Se presenta como mejor alternativa; la migración a esa tabla es una tarea posterior. |
| 7 | Todos | Reglas replicadas | Lista en Hallazgos §10.3. Confirmar si se mantienen. |
| 8 | Página 1 | Estado SAP de la cartera | En PRD salía de `data_encuentros_ci` (Athena, sandbox); en AWS sale del historial de SAP de producción (Glue Catalog) con la misma lógica. Comparado el 22-dic-2026 sobre las 118,891 filas de `5_CI_Devoluciones`: `EST_RECIBIDO` (8,670 filas con valor), `EST_DEVUELTO` (8,606), `FECHA_RECIBIDO` y `FECHA_DEVUELTO` son idénticos al original, sin una sola fila distinta ni una fila con valor de un lado y vacío del otro. Sin diferencias; solo informar al cliente. |
| 9 | Página 3 | `data_encuentros_devo` y segmentador "Tipo de Mecanismo" | El tablero de producción del 22-dic-2026 (`4. Devoluciones 22-12-26.pbix`) no quitó `data_encuentros_devo`: le agregó la columna `mecan_fact_desc` y en `4_BD_FISICO_DIGITAL` la columna calculada `Tipo_mencanismo` (`LOOKUPVALUE` por encuentro), que alimenta un segmentador nuevo "Tipo de Mecanismo" en la página 3. El cliente compartió cómo arma la tabla en el sandbox (`Data from origin\data_encuentros_devo\query.sql` y `Listado_encuentros_Devo.csv`). **Desarrollado y desplegado** como `fact_encuentros_devo` (ver `DISENO.md`, sección 8.9): la lista de encuentros sale de `fact_devolucion_fisico_digital` (el CSV es la lista de llaves de `4_BD_FISICO_DIGITAL`) y se cruza con `bwt_fact_completo`, `xhisprd_tipo_episodio`, `xhisprd_mecanismo_fact`, `zfi_hist_fact` y `0bill_num`. Comparada con la del sandbox (bitácora 23-dic): idéntica en tipo de episodio, fechas e importe; difiere en `estado_sap` y `fecha_hora_sistema` en 0.8% de las llaves (SAP más reciente en AWS) y en 1 mecanismo. **Pendiente:** confirmar con el cliente que se acepta ese estado SAP más reciente y que la lista de encuentros salga de `fact_devolucion_fisico_digital` en lugar del CSV manual. |

### Detalle del pendiente 5: diferencias entre el Excel del tablero y el portal

Comparación del 21-dic-2026 entre `2_Devo_Digitales` del tablero de producción (Excel) y `fact_devo_digitales` (portal en el datalake), emparejando por `key_encuentro` (`factura` + `-` + `encuentro`).

| | Excel (PRD) | Portal (AWS) |
|---|---|---|
| Filas | 15,521 | 15,412 |
| Encuentros distintos | 14,556 | 14,450 |
| Solo en un lado | 107 (solo en el Excel) | 1 (solo en el portal) |

De los 14,449 encuentros que están en las dos fuentes, estos son los que tienen diferencias:

| Campo | Encuentros con diferencia | Qué se observa |
|---|---|---|
| `estado_sap` | 1,374 | En 1,072 el portal dice RECIBIDO y el Excel DEVUELTO; en 102 el portal dice DEVUELTO y el Excel RECIBIDO (uno de ellos EMITIDO). |
| `fecha_recepcion_factura` | 177 | En los que tienen una sola fila por lado (152), el portal trae una fecha posterior a la del Excel en 151 (mediana 58 días, entre 14 y 126). |
| `tipo_devolucion` | 7 | Médico en un lado y Administrativo en el otro. Dos de ellos mueven 1,502 de importe entre Médico y Administrativo en la página 1. |
| `fecha_carta_iafas`, `importe_con_igv`, `aseguradora` | 3 | Son los mismos 3 encuentros: el Excel tiene una devolución más, con fecha de carta 18-dic-2026, que el portal no tiene. |
| `solo_en_excel` | 107 | Casi todos de diciembre de 2026. Sugiere que la carga del portal en stage es más antigua que el Excel. |

Ejemplos (valores tal como los ven el datalake y el Excel del tablero):

| Caso | Factura | Encuentro | Portal (datalake) | Excel (tablero PRD) |
|---|---|---|---|---|
| Tipo de devolución | 01-0F770-0681587 | 29107882 | Medico | Administrativo |
| Tipo de devolución | 01-0F770-0688922 | 29540542 | Medico | Administrativo |
| Estado SAP | 01-0F101-0014157 | 29876129 | RECIBIDO | DEVUELTO |
| Estado SAP | 01-0F116-0187345 | 28952072 | RECIBIDO | DEVUELTO |
| Estado SAP (al revés) | 01-0F116-0191862 | 29816800 | DEVUELTO | RECIBIDO |
| Fecha de recepción de la factura | 01-0F116-0189533 | 29380044 | 2026-11-16 | 2026-09-19 |
| Fecha de recepción de la factura | 01-0F119-0009086 | 28200591 | 2026-12-04 | 2026-11-12 |
| Devolución extra en el Excel | 01-0F116-0192286 | 29357632 | 1 fila (carta 2026-12-02) | 2 filas (cartas 2026-12-02 y 2026-12-18) |

**Archivo para validar en el origen:** `capa_analitica\diferencias_2_devo_digitales_portal_vs_excel.csv` (misma carpeta que este documento). Trae una fila por encuentro y campo con diferencia: `campo`, `factura`, `encuentro`, `key_encuentro`, `valor_portal_datalake`, `valor_excel_tablero_prd`, `filas_portal` y `filas_excel` (1,675 filas). Cuando una llave tiene varias filas, los valores van separados por ` | `. No incluye el texto del detalle de la observación ni datos de pacientes. La lista de los 110 casos del Excel que no están en el portal sigue en `validaciones\digitales_solo_en_excel_21-12-26.csv`; los 107 encuentros de esa lista también aparecen en el archivo nuevo, con `campo = solo_en_excel`.

**De dónde sale la fecha de recepción de la factura en el modelo AWS** (columna `fecha_de_recepcion_de_factura` de `fact_devo_digitales`, que alimenta `Fecha de Recepción de factura` de `2_Devo_Digitales`):

| Orden | Tabla del portal | Campo | Nombre en el staging |
|---|---|---|---|
| 1. Manda | `invoice_cases` | `invoice_reception_date` | `fecha_recepcion_factura` |
| 2. Solo si el anterior viene vacío | `invoices` | `omni_insurer_reception_date` | `fecha_recepcion_aseguradora` |

- Regla: `COALESCE(invoice_cases.invoice_reception_date, invoices.omni_insurer_reception_date)`, uniendo `invoice_cases.id_invoice` con `invoices.id` (una fila por caso). Es la misma regla del Power Query de PRD: si el portal no trae la fecha, se usa la de SAP. Código: función `pata_digital` de `fisico_digital.py`.
- Es una fecha de negocio sin hora: no se le aplica el ajuste a hora de Perú.
- `invoice_cases` tiene además `reception_date_source`, que indica de dónde salió la fecha. En la extracción local del 19-nov-2026 (20,230 casos): `IA_LETTER` 17,608 (87%), `SAP` 2,132, `MANUAL` 472 y vacío 18. En 2,150 casos `invoice_reception_date` viene vacío (11%) y se usa el respaldo de SAP.
- **Hipótesis (no verificada):** en la mayoría de los casos la fecha la lee una IA desde la carta (`IA_LETTER`) y el Excel tiene una fecha cargada a mano. Eso explicaría que el portal traiga una fecha posterior a la del Excel en 151 de los 152 casos comparables (mediana 58 días). No se pudo verificar porque la extracción local es del 19-nov y los casos con diferencia son de diciembre.
- **Para verificarla:** pedir al equipo con acceso al portal que revise `reception_date_source` de unos 10 encuentros de `campo = fecha_recepcion_factura` del archivo de diferencias, para saber si la diferencia depende de la fuente de la fecha (IA contra manual).
**Qué hacer con el archivo:** pedir al equipo con acceso al portal que revise algunos casos de cada `campo` y diga cuál valor es el correcto (portal o Excel). Si el portal está bien, el Excel estaba desactualizado o con errores manuales. Si el Excel está bien, hay que revisar cómo se arma `fact_devo_digitales` (por ejemplo, de dónde sale `Estado_SAP` y la fecha de recepción) y la antigüedad de la última carga del portal en stage.

---

## Paso 0: Preparación

### Cómo hacerlo

1. Guardar una copia de seguridad de la copia de trabajo (`4. Devoluciones - respaldo.pbix`).
2. Verificar que el DSN ODBC `SimbaAthena_BI_PRD` existe en la máquina (ODBC Data Sources 64-bit). Es el mismo que usa `Indicadores Portal de Devoluciones.pbix`.
3. Base de datos Athena: `auna-dl-prd-analytics-portaldev`.
4. Confirmar en Athena que las tablas existen y tienen filas:

```sql
SELECT 'fact_devo_fisicas' t, count(*) n FROM "auna-dl-prd-analytics-portaldev"."fact_devo_fisicas"
UNION ALL SELECT 'fact_devo_digitales', count(*) FROM "auna-dl-prd-analytics-portaldev"."fact_devo_digitales"
UNION ALL SELECT 'fact_envio_auditoria', count(*) FROM "auna-dl-prd-analytics-portaldev"."fact_envio_auditoria"
UNION ALL SELECT 'fact_cartera_ci', count(*) FROM "auna-dl-prd-analytics-portaldev"."fact_cartera_ci";
```

### Resultado esperado

Las cuatro consultas devuelven filas. El DSN conecta sin error.

### Si algo falla

- *DSN no existe*: crearlo igual que en `construyendo_dashboard.md`.
- *Tabla vacía o inexistente*: revisar la ejecución de la Step Function `...-xlsx_ingest-sfn` y del Glue job `...-crea_tablas_xlsx-job`.

---

## Paso 1: Cambiar los orígenes (Power Query)

### Mapa de tablas

| Tabla en el tablero | Origen en PRD | Tabla en AWS | Notas |
|---|---|---|---|
| `1_Devo_Fisicas` | Google Sheets, hoja `FISICO GENERAL` | `fact_devo_fisicas` | Solo columnas fuente. |
| `2_Devo_Digitales` | Excel `1_Dev_Digitales_Aunados.xlsx` | `fact_devo_digitales` | Armada desde el portal, desde el 10-ago-2026. |
| `3_Envio_AMedica` | `BASE_GENERAL.csv` | `fact_envio_auditoria` | Solo columnas fuente, incluye `datos_paciente`. AWS también lee el CSV (desde el 23-dic). |
| `5_CI_Devoluciones` | Excel `Cartera Interna <fecha>.xlsx`, hoja `cartera_interna` | `fact_cartera_ci` | Solo columnas fuente más los estados de SAP. |
| `data_encuentros_ci` | Athena `auna-dl-cicloefectivo` | (incluida en `fact_cartera_ci`) | Se elimina la tabla. |
| `data_encuentros_devo` | Athena `auna-dl-cicloefectivo` (sandbox) | `fact_encuentros_devo` | Se recrea con el mismo nombre (Paso 7). |
| `4_BD_FISICO_DIGITAL` | Tabla calculada (`UNION` de las dos primeras) | **sin cambio** | Se queda igual. Alternativa posterior: `fact_devolucion_fisico_digital`. |
| `Diccionario_Motivos`, `Tabla_encuentros`, dimensiones, calendarios | Dentro del modelo | **sin cambio** | |

### Cómo hacerlo

Para cada una de las cuatro tablas: **Home → Transform data**, seleccionar la consulta, **Home → Advanced Editor**, borrar el código y pegar la consulta de abajo. Dejar el nombre de la consulta igual que en PRD. Cada consulta navega al esquema `auna-dl-prd-analytics-portaldev` (igual que en `Indicadores Portal de Devoluciones.pbix`), renombra las columnas `snake_case` al nombre que ya conoce el tablero y asigna los tipos.

**1_Devo_Fisicas**

```m
let
    Origen = Odbc.DataSource("dsn=SimbaAthena_BI_PRD", [HierarchicalNavigation=true]),
    Catalogo = Origen{[Name="AwsDataCatalog",Kind="Database"]}[Data],
    Esquema = Catalogo{[Name="auna-dl-prd-analytics-portaldev",Kind="Schema"]}[Data],
    Tabla = Esquema{[Name="fact_devo_fisicas",Kind="Table"]}[Data],
    Renombrado = Table.RenameColumns(Tabla, {
        {"sede", "Sede"},
        {"compania", "Compañía"},
        {"factura", "Factura"},
        {"encuentro", "Encuentro"},
        {"importe_con_igv", "Importe (con IGV)"},
        {"fecha_recepcion_factura", "Fecha de Recepción de factura"},
        {"fecha_carta", "Fecha de Carta de la IAFAS / Fecha de Recepcion del Expediente "},
        {"tipo_devolucion", "Tipo Devolucion"},
        {"detalle", "Detalle"}
    }),
    Tipos = Table.TransformColumnTypes(Renombrado, {
        {"Sede", type text},
        {"Compañía", type text},
        {"Factura", type text},
        {"Encuentro", type text},
        {"Importe (con IGV)", type number},
        {"Fecha de Recepción de factura", type date},
        {"Fecha de Carta de la IAFAS / Fecha de Recepcion del Expediente ", type date},
        {"Tipo Devolucion", type text},
        {"Detalle", type text}
    }, "en-US")
in
    Tipos
```

**2_Devo_Digitales**

```m
let
    Origen = Odbc.DataSource("dsn=SimbaAthena_BI_PRD", [HierarchicalNavigation=true]),
    Catalogo = Origen{[Name="AwsDataCatalog",Kind="Database"]}[Data],
    Esquema = Catalogo{[Name="auna-dl-prd-analytics-portaldev",Kind="Schema"]}[Data],
    Origen2 = Esquema{[Name="fact_devo_digitales",Kind="Table"]}[Data],
    Tabla = Table.RemoveColumns(Origen2, {"tipo_episodio"}),
    Renombrado = Table.RenameColumns(Tabla, {
        {"aseguradora", "Aseguradora"},
        {"tipo_devolucion", "Tipo Devolución"},
        {"detalle_de_observacion", "Detalle de observación"},
        {"fecha_de_recepcion_de_factura", "Fecha de Recepción de factura"},
        {"fecha_de_carta_de_la_iafas", "Fecha de Carta de la IAFAS"},
        {"encuentro", "Encuentro"},
        {"sede", "Sede"},
        {"sociedad", "Sociedad"},
        {"factura", "Factura"},
        {"estado_sap_actual", "Estado SAP Actual"},
        {"importe_con_igv", "Importe (con IGV)"}
    }),
    Tipos = Table.TransformColumnTypes(Renombrado, {
        {"Aseguradora", type text},
        {"Tipo Devolución", type text},
        {"Detalle de observación", type text},
        {"Fecha de Recepción de factura", type date},
        {"Fecha de Carta de la IAFAS", type date},
        {"Encuentro", type text},
        {"Sede", type text},
        {"Sociedad", type text},
        {"Factura", type text},
        {"Estado SAP Actual", type text},
        {"Importe (con IGV)", type number}
    }, "en-US")
in
    Tipos
```

**3_Envio_AMedica**

```m
let
    Origen = Odbc.DataSource("dsn=SimbaAthena_BI_PRD", [HierarchicalNavigation=true]),
    Catalogo = Origen{[Name="AwsDataCatalog",Kind="Database"]}[Data],
    Esquema = Catalogo{[Name="auna-dl-prd-analytics-portaldev",Kind="Schema"]}[Data],
    Tabla = Esquema{[Name="fact_envio_auditoria",Kind="Table"]}[Data],
    Renombrado = Table.RenameColumns(Tabla, {
        {"tipo_atencion", "TIPO ATENCIÓN"},
        {"tipo_factura", "TIPO FACTURA"},
        {"sede", "SEDE"},
        {"compania", "COMPAÑIA"},
        {"garante_homologado", "GARANTE HOMOLOGADO"},
        {"n_factura", "N° FACTURA"},
        {"fecha_de_atencion", "FECHA DE ATENCIÓN"},
        {"datos_paciente", "DATOS PACIENTE"},
        {"encuentro", "ENCUENTRO"},
        {"importe_con_igv", "IMPORTE (CON IGV)"},
        {"fecha_envio_auditoria", "FECHA ENVÍO AUDITORIA"},
        {"fecha_de_rpta_de_auditoria", "FECHA DE RPTA DE AUDITORIA"},
        {"validacion_del_archivo", "VALIDACIÓN DEL ARCHIVO"},
        {"fecha_resolucion", "FECHA RESOLUCIÓN"},
        {"estado_respuesta", "ESTADO RESPUESTA"}
    }),
    Tipos = Table.TransformColumnTypes(Renombrado, {
        {"TIPO ATENCIÓN", type text},
        {"TIPO FACTURA", type text},
        {"SEDE", type text},
        {"COMPAÑIA", type text},
        {"GARANTE HOMOLOGADO", type text},
        {"N° FACTURA", type text},
        {"FECHA DE ATENCIÓN", type date},
        {"DATOS PACIENTE", type text},
        {"ENCUENTRO", type text},
        {"IMPORTE (CON IGV)", type number},
        {"FECHA ENVÍO AUDITORIA", type date},
        {"FECHA DE RPTA DE AUDITORIA", type text},
        {"VALIDACIÓN DEL ARCHIVO", type text},
        {"FECHA RESOLUCIÓN", type date},
        {"ESTADO RESPUESTA", type text}
    }, "en-US")
in
    Tipos
```

**5_CI_Devoluciones**

```m
let
    Origen = Odbc.DataSource("dsn=SimbaAthena_BI_PRD", [HierarchicalNavigation=true]),
    Catalogo = Origen{[Name="AwsDataCatalog",Kind="Database"]}[Data],
    Esquema = Catalogo{[Name="auna-dl-prd-analytics-portaldev",Kind="Schema"]}[Data],
    Tabla = Esquema{[Name="fact_cartera_ci",Kind="Table"]}[Data],
    Renombrado = Table.RenameColumns(Tabla, {
        {"sociedad", "Sociedad"},
        {"sede", "Sede"},
        {"institucion", "Institución"},
        {"referencia", "Referencia"},
        {"encuentro", "Encuentro"},
        {"nombre_cliente", "Nombre Cliente"},
        {"garante", "Garante"},
        {"garante_homologado", "Garante Homologado"},
        {"tipo_encuentro", "Tipo Encuentro"},
        {"mecanismo", "Mecanismo"},
        {"fecha_data", "Fecha Data"},
        {"monto_total", "Monto Total"},
        {"estado_abono", "Estado Abono"},
        {"estado_actual_cartera", "Estado_Actual_Cartera"},
        {"estado_actual_responsable", "Estado_Actual_Responsable"},
        {"responsable", "Responsable"},
        {"red_auna", "Red - Auna"},
        {"est_recibido", "sap_est_recibido"},
        {"est_devuelto", "sap_est_devuelto"},
        {"fecha_recibido", "sap_fecha_recibido"},
        {"fecha_devuelto", "sap_fecha_devuelto"}
    }),
    Tipos = Table.TransformColumnTypes(Renombrado, {
        {"Sociedad", Int64.Type},
        {"Sede", type text},
        {"Institución", type text},
        {"Referencia", type text},
        {"Encuentro", type text},
        {"Nombre Cliente", type text},
        {"Garante", type text},
        {"Garante Homologado", type text},
        {"Tipo Encuentro", type text},
        {"Mecanismo", type text},
        {"Fecha Data", type date},
        {"Monto Total", type number},
        {"Estado Abono", type text},
        {"Estado_Actual_Cartera", type text},
        {"Estado_Actual_Responsable", type text},
        {"Responsable", type text},
        {"Red - Auna", type text},
        {"sap_est_recibido", type text},
        {"sap_est_devuelto", type text},
        {"sap_fecha_recibido", type datetime},
        {"sap_fecha_devuelto", type datetime}
    }, "en-US"),
    ConKey = Table.AddColumn(Tipos, "Key", each Text.From([Sociedad]) & [Referencia], type text)
in
    ConKey
```

Notas:

1. **Los nombres del tablero se conservan** (`Sede`, `IMPORTE (CON IGV)`, `Red - Auna`...), así que las medidas, las columnas DAX y los visuales no se enteran del cambio. Cuidado con los espacios del final: la fecha de carta de `1_Devo_Fisicas` termina en un espacio, igual que en PRD.
2. **Las columnas que no aparecen en las consultas desaparecen del modelo** (por ejemplo `Usuario` o `HC PACIENTE`). Se verificó contra el modelo del 21-dic que ninguna fórmula DAX ni visual las usa.
3. **`5_CI_Devoluciones`:** el modelo ya tiene columnas calculadas `EST_RECIBIDO`, `EST_DEVUELTO`, `FECHA_RECIBIDO` y `FECHA_DEVUELTO` (el `LOOKUPVALUE` a `data_encuentros_ci`). Power BI no distingue mayúsculas en los nombres de columna, así que `est_recibido` y `EST_RECIBIDO` chocan. Por eso la consulta trae las columnas de SAP como `sap_est_recibido`, `sap_est_devuelto`, `sap_fecha_recibido` y `sap_fecha_devuelto`. También agrega la columna `Key` (`Sociedad` + `Referencia`), que existía en el Excel y que esas cuatro fórmulas usan; así el modelo no se rompe al aplicar la consulta. Después de aplicarla, en **Table view** se cambia la fórmula de cada columna calculada: `EST_RECIBIDO = [sap_est_recibido]`, `EST_DEVUELTO = [sap_est_devuelto]`, `FECHA_RECIBIDO = [sap_fecha_recibido]` y `FECHA_DEVUELTO = [sap_fecha_devuelto]`. Así `ESTADO_DIAS_IAFA`, `FECHA_DEV_SAP_DRIVE` y `DIAS_TRANS_DEV_SAP_DRIVE` siguen funcionando sin tocarlas. Cuando todo cuadre, se elimina la tabla `data_encuentros_ci`.
4. **`2_Devo_Digitales`:** la columna `tipo_episodio` de `fact_devo_digitales` no se trae: la consulta la quita con `Table.RemoveColumns`, porque `Tipo_episodio` es una columna calculada del modelo (`LOOKUPVALUE` a `data_encuentros_devo`) con una relación hacia la dimensión `Tipo_Encuentro`, y los nombres solo se distinguen por la mayúscula. Esa columna lee ahora de `fact_encuentros_devo` (Paso 7).
5. **Fechas:** `fecha_recepcion_factura` de `1_Devo_Fisicas` era texto en PRD y ahora es fecha, como la de `2_Devo_Digitales`. Si `4_BD_FISICO_DIGITAL` o un visual mostraba un formato distinto, revisar ahí.
6. **Orden recomendado:** `5_CI_Devoluciones` primero (para ajustar sus cuatro fórmulas), luego `3_Envio_AMedica`, `1_Devo_Fisicas` y `2_Devo_Digitales`. Aplicar con **Close & Apply** una tabla a la vez y revisar el número de filas.
### Equivalencias de columnas

**`1_Devo_Fisicas` ← `fact_devo_fisicas`**

| Original (PRD) | Nuevo (AWS) | Nota |
|---|---|---|
| Sede | sede | |
| Compañía | compania | |
| Factura | factura | |
| Encuentro | encuentro | Texto sin decimales. |
| Importe (con IGV) | importe_con_igv | Se replica la regla del Power Query de PRD (una celda con fecha se convierte en año + mes/100). |
| Fecha de Recepción de factura | fecha_recepcion_factura | Fecha. |
| Fecha de Carta de la IAFAS / Fecha de Recepcion del Expediente | fecha_carta | Nombre acortado. Fecha. |
| Tipo Devolucion | tipo_devolucion | |
| Detalle | detalle | |

Las columnas calculadas de la tabla (`Garante`, `Key_Encuentro`, `Estado_Cartera`, `Estatus`, `Estado_enc`, `Tipo_Dev_Reg`, `Fecha_Hoy`) se quedan con su DAX. `Fecha_Data`, `Tipo_episodio` y `Estado_SAP` dependen de `data_encuentros_devo` (pendiente #2).

**`2_Devo_Digitales` ← `fact_devo_digitales`**

| Original (PRD) | Nuevo (AWS) | Nota |
|---|---|---|
| Aseguradora | aseguradora | |
| Tipo Devolución | tipo_devolucion | Sin tildes, como en PRD. |
| Detalle de observación | detalle_de_observacion | |
| Fecha de Recepción de factura | fecha_de_recepcion_de_factura | Si el portal la trae vacía, se completa con la de SAP (regla de PRD). |
| Fecha de Carta de la IAFAS | fecha_de_carta_de_la_iafas | Fecha de negocio del portal (`iafas_letter_date`), sin hora: no se convierte. |
| Encuentro | encuentro | |
| Sede | sede | Sede de la institución (`omni_head_quarter`). |
| Sociedad | sociedad | Nombre de la sede del portal. |
| Factura | factura | |
| Estado SAP Actual | estado_sap_actual | |
| Importe (con IGV) | importe_con_igv | |
| Tipo_episodio (DAX en PRD) | tipo_episodio | Columna fuente disponible, pero **no se trae todavía** (nota 4 del Paso 1). Sale de `omni_attention_type` (CEX → CONSULTAS EXTERNAS, URG → EMERGENCIA, HOSP → HOSPITALIZACION) y podrá reemplazar al `LOOKUPVALUE` a `data_encuentros_devo`. |

Las demás columnas del Excel (`Usuario`, `Persona asignada`, `Datos Paciente`, `Moneda`, `Fecha NC`, etc.) no se usan en el tablero y no se migran. Las columnas DAX (`Garante`, `Key_Encuentro`, `Estado_Cartera`, `Estatus`, `Estado_enc`, `Tipo_Dev_Reg`) se quedan.

**`3_Envio_AMedica` ← `fact_envio_auditoria`**

| Original (PRD) | Nuevo (AWS) | Nota |
|---|---|---|
| TIPO ATENCIÓN | tipo_atencion | |
| TIPO FACTURA | tipo_factura | |
| SEDE | sede | |
| COMPAÑIA | compania | |
| GARANTE HOMOLOGADO | garante_homologado | |
| N° FACTURA | n_factura | |
| FECHA DE ATENCIÓN | fecha_de_atencion | Fecha. |
| DATOS PACIENTE | datos_paciente | Dato personal. Lo muestran dos tablas de la página 2. |
| ENCUENTRO | encuentro | |
| IMPORTE (CON IGV) | importe_con_igv | Número. Desde el CSV llega como texto con coma de miles y redondeado a 2 decimales, igual que en PRD (pendiente #4). |
| FECHA ENVÍO AUDITORIA | fecha_envio_auditoria | Fecha. |
| FECHA DE RPTA DE AUDITORIA | fecha_de_rpta_de_auditoria | Texto `AAAA-MM-DD` si es una fecha y vacío si no (en PRD casi siempre es un correo o vacío). El DAX `DATEVALUE` de `Estado_enc` lo interpreta igual. |
| VALIDACIÓN DEL ARCHIVO | validacion_del_archivo | |
| FECHA RESOLUCIÓN | fecha_resolucion | Fecha. |
| ESTADO RESPUESTA | estado_respuesta | |

Las 17 columnas DAX de la tabla se quedan, excepto `Fecha_Data_Cierre`, `Fecha_Dev_SAP` y `Fecha_Dev_SAP_drive` (dependen de `data_encuentros_devo`; ningún visual las usa). Las demás columnas del CSV (`MEDICO AUDITOR`, `HC PACIENTE`, `OBSERVACION`, `CONCATENADO`, `COMETARIO`, las marcas A a O, etc.) no se usan y no se migran.

**`5_CI_Devoluciones` ← `fact_cartera_ci`**

| Original (PRD) | Nuevo (AWS) | Nota |
|---|---|---|
| Sociedad | sociedad | |
| Sede | sede | |
| Institución | institucion | |
| Referencia | referencia | |
| Encuentro | encuentro | |
| Nombre Cliente | nombre_cliente | Aseguradora o empresa, no es persona. |
| Garante | garante | |
| Garante Homologado | garante_homologado | |
| Tipo Encuentro | tipo_encuentro | |
| Mecanismo | mecanismo | |
| Fecha Data | fecha_data | Fecha. |
| Monto Total | monto_total | |
| Estado Abono | estado_abono | |
| Estado_Actual_Cartera | estado_actual_cartera | |
| Estado_Actual_Responsable | estado_actual_responsable | Lo usa el DAX `Estatus` de las tablas de devoluciones. |
| Responsable | responsable | |
| Red - Auna | red_auna | |
| EST_RECIBIDO (DAX en PRD) | est_recibido | Se trae como `sap_est_recibido` (el nombre `EST_RECIBIDO` lo ocupa la columna calculada). |
| EST_DEVUELTO (DAX en PRD) | est_devuelto | Se trae como `sap_est_devuelto`. |
| FECHA_RECIBIDO (DAX en PRD) | fecha_recibido | Se trae como `sap_fecha_recibido` (fecha y hora). |
| FECHA_DEVUELTO (DAX en PRD) | fecha_devuelto | Se trae como `sap_fecha_devuelto` (fecha y hora). |

En PRD las cuatro últimas son `LOOKUPVALUE` a `data_encuentros_ci`. En la tabla nueva ya vienen calculadas por AWS con la misma lógica (último estado RECIBIDO y último DEVUELTO por sociedad y referencia). En Power BI las cuatro columnas nuevas se traen como `sap_est_recibido`, `sap_est_devuelto`, `sap_fecha_recibido` y `sap_fecha_devuelto` y se cambia la fórmula de las cuatro columnas calculadas para que apunten a ellas (nota 3 del Paso 1). Así `ESTADO_DIAS_IAFA`, `FECHA_DEV_SAP_DRIVE` y `DIAS_TRANS_DEV_SAP_DRIVE` siguen funcionando sin tocarlas. Luego se elimina `data_encuentros_ci`.

No se migran `Nombre Paciente`, `DNI`, `Usuario`, `EJECUTIVO DE TRAMA`, `SINIESTRO` ni `MOTIVO RECHAZO / OBSERVACION` (el tablero no los usa). El resto de las columnas calculadas de la tabla (`Key_Encuentro`, `Tipo_Devolucion`, `Tipo_Registro`, `Detalle_Devo_Obs`, `Fecha_Devo_IAFA`, `Rango_Dias_Cosecha`, `Dias diferencia`, `%Penalidad`, `Rango_dias_trans_dev`, `ESTADO_DIAS_IAFA`, `FECHA_DEV_SAP_DRIVE`, `DIAS_TRANS_DEV_SAP_DRIVE`) se queda con su DAX.

### Resultado esperado

Las cuatro consultas cargan sin error y el número de filas es cercano al de PRD (diferencias por el filtro 10-ago en los digitales y por la fecha de corte).

### Si algo falla

- *Columna no encontrada*: el nombre nuevo difiere; revisar con `SHOW COLUMNS IN <tabla>` en Athena.
- *Fechas como texto*: Athena entrega `date` y `timestamp`; reasignar el tipo en Power Query.
- *Error en una columna DAX*: la fórmula usa una columna que ya no se migra; revisar contra las tablas de arriba.

---

## Paso 2: Modelo y relaciones

### Cómo hacerlo

El modelo se mantiene. Las 12 relaciones M:1 de `1_Devo_Fisicas` y `2_Devo_Digitales` hacia las dimensiones (`Tipo_Registro`, `Sede_Institucion`, `Estatus_Devo`, `Aseguradora`, `Tipo_Encuentro`, `Fecha_Cosecha`) siguen igual, porque dependen de columnas que se conservan.

Las relaciones `Fecha_Data` → `Fecha_Cosecha` y `Tipo_episodio` → `Tipo_Encuentro` dependen de columnas calculadas que leen de `data_encuentros_devo`. Mientras esa tabla no estuvo (entre el Paso 6 y el Paso 7) esas columnas quedaron vacías, sin eliminar las relaciones ni las dimensiones. Con la tabla recreada desde `fact_encuentros_devo` (Paso 7) vuelven a tener valores.

1. En **Model view**, verificar las relaciones después de cambiar los orígenes.
2. Eliminar la tabla `data_encuentros_ci` (ya incluida en `fact_cartera_ci`; Paso 6).
3. Recrear `data_encuentros_devo` desde AWS (Paso 7).

### Resultado esperado

El modelo no muestra relaciones rotas.

---

## Paso 3: Medidas

Las medidas no cambian (siguen los mismos nombres de columna si se renombró en el Paso 1):

| Medida | DAX |
|---|---|
| Importe_CI | `SUM('5_CI_Devoluciones'[Monto Total])` |
| Encuentros_CI | `COUNT('5_CI_Devoluciones'[Key_Encuentro])` |
| Importe_DM | `SUM('3_Envio_AMedica'[IMPORTE (CON IGV)])` |
| Encuentros_DM | `COUNT('3_Envio_AMedica'[Key_Encuentro])` |
| Ticket_prom_DM | `DIVIDE([Importe_DM],[Encuentros_DM])` |

`Dev_medico`: Encuentros_Q, Importe_devo, Encuentros Unicos No Conformes y Encuentros Recuperados usan `ENCUENTRO`, `IMPORTE (CON IGV)`, `VALIDACIÓN DEL ARCHIVO`, `FECHA ENVÍO AUDITORIA` y `Key_Encuentro`. Todas se migran.

### Resultado esperado

Importe_CI, Importe_DM y los conteos coinciden con PRD dentro de las diferencias documentadas (99.6–100% por llave).

---

## Paso 4: Revisión visual por visual

Como la lógica no cambia, esta revisión comprueba que cada visual siga mostrando lo mismo. Formato: **Campos que usa** / **Cambio** / **Estado**. Estado **revisado**: se comparó con el tablero de producción y se abrió sin errores (22-dic-2026). Al cambiar los orígenes, los visuales con jerarquía de fechas (Año y Mes) perdieron los niveles: ver el Paso 8.

### Página 1: "1. Devoluciones" (base `5_CI_Devoluciones`)

| Visual | Campos | Cambio | Estado |
|---|---|---|---|
| Pie % importe por Tipo Encuentro | Tipo Encuentro, Importe_CI | Ninguno | revisado |
| Pie % importe por Tipo_Devolucion | Tipo_Devolucion (DAX), Importe_CI | Ninguno | revisado |
| Barras por Garante Homologado / Nombre Cliente / Institución | `garante_homologado`, `nombre_cliente`, `institucion` | Solo el nombre de la columna | revisado |
| Barras por Fecha Cosecha y Fecha Devolución | calendarios `Fecha_Cosecha`, `Fecha_Devolucion` | Pierde los niveles Año y Mes de `Fecha Data`: se rearman (Paso 8) | revisado |
| Pivots y combo por Rango_dias_trans_dev | `FECHA_DEV_SAP_DRIVE` (DAX) usa `fecha_devuelto` de SAP | Verificar que `fecha_recibido` y `fecha_devuelto` tengan valores | revisado |
| Barras por ESTADO_DIAS_IAFA, %Penalidad, Rango_Dias_Cosecha | DAX | Ninguno | revisado |
| Tarjetas, slicers y filtros de texto | Importe_CI, Encuentros_CI, Garante, Mecanismo, Referencia, Encuentro | Ninguno | revisado |
| Tabla "TABLA DE DATOS GENERAL - DEVOLUCIONES" | 17 campos de `5_CI` | Ninguno (no incluye datos de paciente) | revisado |
| Filtros `4_BD.Estado_SAP = 'DEVUELTO'` y `Estado_Enc` | | Sin efecto en PRD (pendiente #3); se replican | revisado |

### Página 2: "2. Devoluciones Medicas" (base `3_Envio_AMedica`)

| Visual | Campos | Cambio | Estado |
|---|---|---|---|
| Pies: ESTADO RESPUESTA, TIPO ATENCIÓN, VALIDACIÓN DEL ARCHIVO | `estado_respuesta`, `tipo_atencion`, `validacion_del_archivo` | Solo el nombre | revisado |
| Barras por GARANTE-FILTRO / COMPAÑIA / SEDE | `GARANTE-FILTRO` (DAX), `compania`, `sede` | Solo el nombre | revisado |
| Pivots y combos por rangos | Rango_fecha_Resuelto, Alerta_Secuencia_Validacion, Estado_enc (DAX) | Ninguno | revisado |
| Combos por año y mes de FECHA RESOLUCIÓN | `fecha_resolucion` | Jerarquía de fechas: verificar que el tipo sea `Date` | revisado |
| 2 tablas de detalle | Key_Encuentro, ENCUENTRO, N° FACTURA, IMPORTE, GARANTE-FILTRO, COMPAÑIA, TIPO FACTURA, TIPO ATENCIÓN, SEDE, **DATOS PACIENTE**, FECHA ENVÍO AUDITORIA, FECHA RESOLUCIÓN, Observaciones | `DATOS PACIENTE` ahora viene de `datos_paciente` | revisado |
| Tarjetas Importe_DM, Encuentros_DM, Ticket_prom_DM | | Ninguno | revisado |
| Slicers y filtros de texto (Buscar Encuentro/Factura) | incluye `2_Devo_Digitales.Factura` | Ninguno | revisado |

### Página 3: "3. Motivos de devolucion" (base `4_BD_FISICO_DIGITAL`)

| Visual | Campos | Cambio | Estado |
|---|---|---|---|
| Slicers: Fecha Devolución, Garante Homologado (`Garante - ok`), Garante, Tipo de Encuentro | | `Tipo_Encuentro` de las físicas viene ahora de `fact_encuentros_devo` (Paso 7) | revisado |
| Slicer nuevo "Tipo de Mecanismo" (versión del 22-dic) | `4_BD_FISICO_DIGITAL.Tipo_mencanismo` | Se copia del tablero del cliente (Paso 7) | revisado |
| Filtros de texto: Observación/Detalle, Factura, `3_Envio.ENCUENTRO` | | Ninguno | revisado |
| Área apilada, pie y columnas de importe | Importe_con_IGV, Tipo_Devolucion, Garante - ok | Ninguno. `DATOS PACIENTE` aparece solo como filtro sin condición | revisado |
| Tabla de detalle | ENCUENTROS, Estado_Enc, Factura, Fecha_Devo_IAFA, Fecha_Recibido_IAFA, Garante, Garante - ok, Importe_con_IGV, KEY_ENCUENTRO, Observación/Detalle, Tipo_Devolucion, Tipo_Registro | Ninguno | revisado |

### Página 4: "4. Consideraciones BI"

Solo cuadros de texto. Actualizar para reflejar el nuevo origen. **(pendiente)**

---

## Paso 5: Validación contra PRD

### Cómo hacerlo

1. Exportar la tabla de detalle de cada página en PRD y en la copia (misma fecha de corte).
2. Comparar por llave (`Key_Encuentro`).
3. Si hay diferencias, calcular la misma regla en Athena sobre las tablas fuente para ver de dónde sale.

### Resultado esperado

Diferencias explicables por: zona horaria (#1), filtro 10-ago y fuente de las digitales (#5), SAP más reciente en AWS que en el sandbox (#8 y #9) y reglas replicadas (#7). Los resultados de las comparaciones del 21 al 23-dic están en la bitácora de abajo.

---

## Paso 6: Quitar `data_encuentros_ci`

Sus datos ya vienen en `5_CI_Devoluciones` (columnas `sap_est_recibido`, `sap_est_devuelto`, `sap_fecha_recibido`, `sap_fecha_devuelto`; las cuatro columnas calculadas `EST_RECIBIDO`, `EST_DEVUELTO`, `FECHA_RECIBIDO` y `FECHA_DEVUELTO` apuntan a ellas, nota 3 del Paso 1).

1. **Model view**, clic derecho en el encabezado de `data_encuentros_ci` → **Delete from model**.
2. Si Power BI avisa de dependencias, no continuar y revisar que las cuatro columnas ya apunten a las `sap_*`.

---

## Paso 7: Recrear `data_encuentros_devo` desde AWS

El cliente sigue usando la tabla (pendiente 9). Si el tablero migrado se refresca sin ella, falla por la autenticación del sandbox. Se hizo en dos tiempos: primero se quitó la tabla (las siete columnas calculadas que dependen de ella se pusieron en vacío con `CONVERT(BLANK(), DATETIME)` o `CONVERT(BLANK(), STRING)` y se borró la tabla, para poder refrescar), y después se recreó desde `fact_encuentros_devo`.

**7.1 Consulta.** **Transform data → New Source → Blank Query → Advanced Editor**, pegar el código siguiente y renombrar la consulta a `data_encuentros_devo`. Las columnas de `fact_encuentros_devo` ya se llaman como las de la tabla original, así que no hay que renombrar.

```m
let
    Origen = Odbc.DataSource("dsn=SimbaAthena_BI_PRD", [HierarchicalNavigation=true]),
    Catalogo = Origen{[Name="AwsDataCatalog",Kind="Database"]}[Data],
    Esquema = Catalogo{[Name="auna-dl-prd-analytics-portaldev",Kind="Schema"]}[Data],
    Tabla = Esquema{[Name="fact_encuentros_devo",Kind="Table"]}[Data],
    Tipos = Table.TransformColumnTypes(Tabla, {
        {"encuentro", type text},
        {"nro_factura", type text},
        {"key_factura_encuentro", type text},
        {"fecha_apertura", type datetime},
        {"fecha_alta", type datetime},
        {"tipo_episodio_desc", type text},
        {"mecan_fact_desc", type text},
        {"estado_sap", type text},
        {"fecha_hora_sistema", type datetime},
        {"importe_neto_factura", type number}
    }, "en-US")
in
    Tipos
```

**7.2 Columna `Fecha_Data`** (es una columna calculada de la tabla original). **Table view**, tabla `data_encuentros_devo`, **Table tools → New column**:

```
Fecha_Data = COALESCE(data_encuentros_devo[fecha_alta], data_encuentros_devo[fecha_apertura])
```

Opcional: ocultar la tabla (**Hide in report view**), como en el original.

**7.3 Fórmulas originales de las siete columnas** (en **Table view**, seleccionar la columna y pegar en la barra de fórmulas):

| Tabla | Fórmula |
|---|---|
| `1_Devo_Fisicas` | `Fecha_Data = LOOKUPVALUE(data_encuentros_devo[Fecha_Data], data_encuentros_devo[encuentro], [Encuentro])` |
| `1_Devo_Fisicas` | `Tipo_episodio = LOOKUPVALUE(data_encuentros_devo[tipo_episodio_desc], data_encuentros_devo[encuentro], [Encuentro])` |
| `1_Devo_Fisicas` | `Estado_SAP = LOOKUPVALUE(data_encuentros_devo[estado_sap], data_encuentros_devo[key_factura_encuentro], [Key_Encuentro])` |
| `2_Devo_Digitales` | `Fecha_Data = LOOKUPVALUE(data_encuentros_devo[Fecha_Data], data_encuentros_devo[encuentro], [Encuentro])` |
| `2_Devo_Digitales` | `Tipo_episodio = LOOKUPVALUE(data_encuentros_devo[tipo_episodio_desc], data_encuentros_devo[encuentro], [Encuentro])` |
| `3_Envio_AMedica` | `Fecha_Data_Cierre = LOOKUPVALUE(data_encuentros_devo[Fecha_Data], data_encuentros_devo[key_factura_encuentro], '3_Envio_AMedica'[Key_Encuentro])` |
| `3_Envio_AMedica` | `Fecha_Dev_SAP = VAR EncuentroActual = '3_Envio_AMedica'[Key_Encuentro] RETURN CALCULATE(MAX(data_encuentros_devo[fecha_hora_sistema]), FILTER(data_encuentros_devo, data_encuentros_devo[key_factura_encuentro] = EncuentroActual && data_encuentros_devo[estado_sap] = "DEVUELTO"))` |

**7.4 Columna nueva de la versión del 22-dic** en `4_BD_FISICO_DIGITAL` (**Table tools → New column**; el nombre lleva el typo del cliente):

```
Tipo_mencanismo = LOOKUPVALUE(data_encuentros_devo[mecan_fact_desc], data_encuentros_devo[encuentro], '4_BD_FISICO_DIGITAL'[ENCUENTROS])
```

**7.5 Segmentador "Tipo de Mecanismo".** En el tablero del cliente (página 3) seleccionar el segmentador, **Ctrl+C**; en la copia, página 3, **Ctrl+V**. El campo se llama igual y se conecta solo.

**Resultado esperado.** `data_encuentros_devo` con 27,601 filas (23-dic); las siete columnas y `Tipo_mencanismo` con valores; el segmentador con opciones. Comparación con la tabla del sandbox en la bitácora (23-dic).

---

## Paso 8: Rearmar los niveles Año y Mes de los visuales con fechas

Al cambiar el origen de una tabla, Power BI recrea el calendario automático de sus columnas de fecha y los visuales pierden los niveles de la jerarquía (el eje queda con un solo campo, por ejemplo `Fecha Data`). Se rearman así:

1. Seleccionar el visual. En **Visualizations → Build visual**, quitar el campo de fecha del eje (**X**).
2. En el panel **Data**, abrir la tabla, abrir el campo de fecha (triángulo) y abrir `Jerarquía de fechas`.
3. Arrastrar `Año` y debajo `Mes` al eje.
4. En el gráfico, usar **Expand all down one level in the hierarchy** (icono de dos flechas en horquilla) para ver año y mes juntos.

Visuales con esa jerarquía en el tablero (se revisaron todos, el 22-dic):

| Página | Visual | Campo |
|---|---|---|
| 1 | Gráfico **Importe (S/.) por Fecha Cosecha** y segmentador **Fecha de Cosecha** | `5_CI_Devoluciones.Fecha Data` |
| 2 | Combos **IMPORTE Y ENCUENTROS POR RANGO DE DIAS DE DEVOLUCION** (dos), tabla dinámica **IMPORTE Y ENCUENTROS EN AUDITORIA MEDICA**, tabla dinámica **...SEGUN DIA DE RESOLUCIÓN** (nivel `Día`), segmentadores **Fecha Resolución** y **Fecha de Envio** | `3_Envio_AMedica.FECHA ENVÍO AUDITORIA` y `FECHA RESOLUCIÓN` |

Los visuales que usan `FECHA_DEV_SAP_DRIVE`, `Fecha_Data_Cierre` y `Fecha_Devo_IAFA` (calculadas) no cambiaron.

---

## Bitácora de avance

| Fecha | Visual / Paso | Qué se hizo | Observaciones |
|---|---|---|---|
| 21-dic-26 | Paso 1: `1_Devo_Fisicas` | Origen cambiado a `fact_devo_fisicas`. | 14,077 filas, sin errores. |
| 21-dic-26 | Paso 1: `2_Devo_Digitales` | Origen cambiado a `fact_devo_digitales`. | 15,412 filas (desde el portal, 10-ago-2026), sin errores. |
| 21-dic-26 | Paso 1: `3_Envio_AMedica` | Origen cambiado a `fact_envio_auditoria`. | 56,736 filas, igual que las filas con tipo de atención del xlsx. |
| 21-dic-26 | Paso 1: `5_CI_Devoluciones` | Origen cambiado a `fact_cartera_ci`; las cuatro columnas de SAP se leen de `sap_*`. | 118,891 filas, igual que PRD. Suma de `Monto Total` igual a PRD. |
| 21-dic-26 | Página 1, tarjetas por Tipo_Devolucion | Comparación con PRD. | Total igual (importe 3,989,593; 2,442 encuentros). Dos encuentros digitales cambian de Administrativo (Excel manual) a Médico (portal): `01-0F770-0681587-29107882` ($803.83) y `01-0F774-0394321-29538296` ($698.43). Pendiente con el cliente. Además 21 filas de `Detalle_Devo_Obs` difieren (18 solo por mayúsculas). |
| 21-dic-26 | Paso 6: `data_encuentros_ci` | Tabla eliminada del modelo sin dependencias. | |
| 22-dic-26 | `5_CI_Devoluciones`: SAP contra `data_encuentros_ci` | Comparación fila por fila con el tablero original (118,891 filas) de `EST_RECIBIDO`, `EST_DEVUELTO`, `FECHA_RECIBIDO` y `FECHA_DEVUELTO`. | Sin diferencias en ninguna columna. El sandbox y el SAP de producción dan lo mismo. |
| 23-dic-26 | `data_encuentros_devo` desde AWS (`fact_encuentros_devo`) | Tabla recreada en el tablero migrado con 27,601 filas y las 7 columnas calculadas con su fórmula original (`1_Devo_Fisicas`: `Fecha_Data`, `Tipo_episodio`, `Estado_SAP`; `2_Devo_Digitales`: `Fecha_Data`, `Tipo_episodio`; `3_Envio_AMedica`: `Fecha_Data_Cierre`, `Fecha_Dev_SAP`). Comparada con la del tablero del cliente (22-dic): en las 27,490 llaves comunes `tipo_episodio_desc`, `fecha_apertura`, `fecha_alta` e `importe_neto_factura` son idénticos; `mecan_fact_desc` difiere en 1 (PAGO POR SERVICIOS contra CPM); `estado_sap` y `fecha_hora_sistema` difieren en 228 (0.8%), con SAP más reciente en AWS (22-dic) que en el sandbox (por ejemplo, 17-dic). `Fecha_Data_Cierre` sin diferencias; `Fecha_Dev_SAP` difiere en 143 de 56,791 filas por el mismo motivo. | Las llaves difieren (111 solo en AWS y 23 solo en el sandbox) porque la lista del sandbox es un CSV de otra fecha. |
| 21-dic-26 | Páginas 1 a 3, comparación de 46 agrupaciones contra PRD (medidas por campo de cada visual) | Se consultaron ambos modelos con DAX. Página 1: iguales salvo los 2 encuentros de Tipo_Devolucion y diferencias de centavos. Página 2: 56,736 filas contra 56,743 en PRD (coincide con las 7 filas que el CSV tenía y el xlsx no). Página 3: `Tipo_Registro` Digital tiene 15,412 filas contra 15,521 en PRD. 110 casos digitales están solo en el Excel (108 de diciembre 2026, importe 274,849.33); la lista está en `validaciones\digitales_solo_en_excel_21-12-26.csv`. `Estado_SAP` de las digitales difiere en unas 1,465 filas (el Excel suele decir DEVUELTO donde el portal dice RECIBIDO). `DATOS PACIENTE` vacío en 3,597 filas, igual que en el xlsx (en PRD el CSV las trae como texto vacío, no como vacío de Power BI). | Pendiente con el cliente: fuente de los 110 casos y de `Estado_SAP`. Revisar la fecha de la última carga del portal en stage. |
