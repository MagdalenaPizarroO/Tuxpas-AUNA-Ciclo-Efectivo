# Mejoras al tablero de Devoluciones: incorporación de indicadores del Portal

Documento de trabajo de la migración. Se actualiza conforme avanza cada paso.

## 1. Objetivo

Mostrar en el tablero productivo (`Migracion tablero Devoluciones 21-12-26.pbix`) los indicadores que hoy están en `Indicadores Portal de Devoluciones.pbix`, en páginas nuevas, sin alterar las 4 páginas actuales.

Archivos (carpeta `Portal_de_Devoluciones/PowerBI/`):

| Rol | Archivo |
|---|---|
| Origen (de aquí se copia) | `Indicadores Portal de Devoluciones.pbix` |
| Destino (aquí se agrega) | `Tablero PRD/Migracion tablero Devoluciones 21-12-26.pbix` |

## 2. Hallazgos de la revisión

- Ambos tableros usan el mismo origen: DSN `SimbaAthena_BI_PRD`, esquema `auna-dl-prd-analytics-portaldev`. No hay que configurar conexiones ni credenciales nuevas.
- El destino no tiene ninguna de las tablas ni medidas del portal. Hay que traer 15 tablas, la tabla `_Medidas` (46 medidas), 21 relaciones y 1 columna calculada.
- Los nombres no chocan con los del destino (`5_CI_Devoluciones`, `Med_CI`, etc.), por lo que no hay que renombrar nada.
- Las páginas actuales del destino se basan en `fact_cartera_ci` (tabla `5_CI_Devoluciones`). El portal se basa en `fact_caso_devolucion`. Las páginas nuevas filtrarán de forma independiente y las cifras pueden no coincidir con las de las páginas 1 a 3. Ver la sección 2.1 sobre cómo se cruzan hoy la cartera y las devoluciones.

### 2.1 Cómo cruza hoy `5_CI_Devoluciones` con `4_BD_FISICO_DIGITAL`

Revisado en `Mejoras Migracion tablero Devoluciones 21-12-26.pbix`.

- **No hay relación en el modelo** entre `5_CI_Devoluciones` y `4_BD_FISICO_DIGITAL`. Las únicas relaciones de `1_Devo_Fisicas` y `2_Devo_Digitales` son con dimensiones pequeñas (`Tipo_Registro`, `Estatus_Devo`, `Aseguradora`, `Fecha_Cosecha`, `Tipo_Encuentro`, `Tipo_Devolucion`).
- `4_BD_FISICO_DIGITAL` es una **tabla calculada (DAX)**: `UNION` de `2_Devo_Digitales` (digitales, `fact_devo_digitales` en Athena) y `1_Devo_Fisicas` (físicas, `fact_devo_fisicas`).
- El cruce se hace con **columnas calculadas en `5_CI_Devoluciones`** que buscan en `4_BD_FISICO_DIGITAL` por llave de texto:

| Lado | Llave |
|---|---|
| Cartera CI | `5_CI_Devoluciones[Key_Encuentro] = Referencia & "-" & Encuentro` |
| Devoluciones (1 y 2) | `Key_Encuentro = Factura & "-" & Encuentro` |

- La búsqueda solo considera filas con `Estado_Enc` igual a `UNICO` o `ULTIMA DEVOLUCION` (descarta `DUPLICADO`).
- Columnas de `5_CI_Devoluciones` que se llenan con ese cruce: `Tipo_Devolucion`, `Tipo_Registro`, `Detalle_Devo_Obs`, `Fecha_Devo_IAFA`. Si no hay coincidencia, devuelven "Otro canal de ingreso" o "No existe drive".
- `Fecha_Devo_IAFA` alimenta `FECHA_DEV_SAP_DRIVE`, `Rango_dias_trans_dev` y `ESTADO_DIAS_IAFA`, por lo que el cruce afecta los rangos de días y el estado de extemporaneidad.

Implicación para las páginas del portal: la llave equivalente en el modelo del portal sería `fact_caso_devolucion[invoice_number_normalized]` y `[omni_encounter]`. Es una hipótesis. Falta confirmar que el formato de esos campos coincide con `Referencia`, `Factura` y `Encuentro`, y que `fact_devo_digitales` y `fact_caso_devolucion` provienen de los mismos casos.

### Inventario de páginas de origen

| Página | Visuales principales |
|---|---|
| Resumen | KPI de casos, facturas y monto. Combo mensual. 3 donas (canal, tipo de atención, tipo de devolución). Barras por aseguradora y sede. Ranking de aseguradoras. Matriz por segmento. |
| Gestión | KPI de cumplimiento, adherencia, días promedio y mediana. Matrices por rol/etapa, cumplimiento por tipo y adherencia mensual. Línea de duración y columnas de casos abiertos (6 meses). |
| Ejecutivos | Matriz por ejecutivo y matriz por perfil de usuario. |
| Calidad de cartas | KPI de cartas y facturas, barras por tipo de error, matriz por canal. |
| Detalle | Tabla de casos con buscadores por factura y encuentro. |
| Validación (oculta) | 7 tablas de cuadre de cifras. |

## 3. Pasos para agregar las tablas al modelo

Hacer una copia del destino antes de empezar (por ejemplo `Migracion tablero Devoluciones 21-12-26 - backup.pbix`). No trabajar sobre el único ejemplar.

### Paso 1. Abrir los dos archivos

Abrir ambos `.pbix` en Power BI Desktop. Se abrirán en dos ventanas separadas.

### Paso 2. Copiar las consultas de las tablas

1. En la ventana del **origen**, ir a **Home > Transform data**. Se abre el Power Query Editor.
2. En el panel izquierdo (**Queries**), seleccionar las 16 consultas de la lista (clic en la primera y `Ctrl` + clic en las demás, o `Ctrl+A` en el panel):

   `dim_aseguradora`, `dim_canal`, `dim_estado_flujo`, `dim_estado_sap`, `dim_fecha`, `dim_observacion`, `dim_sede`, `dim_sede_omni`, `dim_tipo_atencion`, `dim_tipo_devolucion`, `dim_usuario`, `fact_carta`, `fact_caso_devolucion`, `fact_caso_evento`, `fact_factura_draft`, `_Medidas`.

3. Copiar con `Ctrl+C`.
4. En la ventana del **destino**, ir a **Home > Transform data**. Se abre el Power Query Editor.
5. Hacer clic en un espacio vacío del panel **Queries** y pegar con `Ctrl+V`.
6. Comprobar que las 16 consultas aparecen sin errores y no se renombraron con sufijo `(2)`.

   Cada una de las 15 tablas tiene la misma forma de consulta, solo cambia el nombre de la tabla (Anexo A). Si el pegado falla, se puede crear cada una con **Home > New Source > Blank Query** y luego **Home > Advanced Editor**, pegando esa plantilla.

7. Opcional pero recomendado: crear un grupo `Portal` (clic derecho en el panel **Queries** > **New Group...**) y mover ahí las 16 consultas, para separarlas de las del tablero actual.
8. **Home > Close & Apply**. Aceptar el aviso de cambios pendientes si aparece.

La carga lee de Athena, así que puede tardar. `fact_caso_devolucion` y `fact_caso_evento` son las más grandes.

### Paso 3. Copiar medidas, columna calculada y relaciones (TMDL view)

La copia de consultas trae solo los datos. **No trae las medidas, la columna calculada ni las relaciones.**

Opción recomendada, conserva formatos, carpetas y orden de dependencias:

1. En el **origen**, abrir la **TMDL view** (icono en la barra izquierda, debajo de **Model view**).
2. Con la TMDL view abierta (el editor aparece vacío), arrastrar la tabla `_Medidas` desde el panel **Data** hacia el editor. También sirve clic derecho sobre la tabla en el panel **Data** > **Script TMDL** > nueva pestaña o portapapeles. El resultado es un script `createOrReplace` con las medidas y su carpeta.
3. Para la columna calculada, no scriptear la tabla `fact_caso_devolucion` completa. Expandir la tabla en el panel **Data** y arrastrar solo la columna `Control de fecha` al editor.
4. Copiar el texto de cada pestaña. En el **destino**, abrir la TMDL view y pegarlo en una pestaña vacía.

   El script de `_Medidas` se puede pegar completo, porque esa tabla no tiene datos propios. El de la columna `Control de fecha` debe quedar dentro de `fact_caso_devolucion`, sin reemplazar la tabla entera, para no perder lo que cargó el Paso 2.
5. Pulsar **Apply**.

Si la TMDL view no está disponible en tu versión de Desktop, usar la opción manual:

1. En el destino, seleccionar la tabla `_Medidas` en el panel **Data** > **Home > New measure** (o clic derecho > **New measure**). Pegar una por una las medidas del **Anexo D**, en el orden en que aparecen (las posteriores dependen de las anteriores).
2. Tabla `fact_caso_devolucion` > **New column** (**Home > New column**). Pegar la del **Anexo C**.
3. Para cada medida, asignar la carpeta de visualización indicada en el Anexo D (propiedad **Display folder**, en el panel **Properties** de la **Model view**).
4. Revisar formatos (porcentaje, número entero, moneda) comparando con el origen, porque el anexo no incluye formatos.

### Paso 4. Crear las relaciones

En la **Model view** del destino, crear las 21 relaciones del **Anexo B**. Todas son de muchos a uno, filtro en una sola dirección y activas.

Forma rápida: arrastrar la columna de la tabla de hechos hasta la columna de la dimensión.

Si en el Paso 3 se pegó el script de relaciones por TMDL, solo hay que comprobar que estén las 21.

Sobre las fechas: `fact_caso_devolucion[fecha_devolucion]`, `fact_caso_evento[fecha_devolucion]`, `fact_carta[fecha_devolucion]` y `fact_factura_draft[fecha_devolucion]` se relacionan con `dim_fecha[fecha]`. Las demás columnas de fecha del origen usan tablas de fecha automáticas, que Desktop crea solo si **File > Options and settings > Options > CURRENT FILE > Data Load > Auto date/time** está activo. No se necesitan para las visuales actuales.

### Paso 5. Propiedades de columnas a revisar en el origen

Estas propiedades no se pueden leer del archivo y hay que replicarlas mirando el origen (**Model view** > seleccionar la columna > panel **Properties**):

- **Sort by column** (en la pestaña **Column tools**): por ejemplo `dim_fecha[anio_mes]` por `anio_mes_orden`, `dim_canal[canal_origen]` por `orden`, `dim_estado_sap[estado_sap]` por `orden`. Revisar todas las tablas `dim_*` que tengan columna `orden`.
- **Hidden** (columnas ocultas) (llaves, ids y columnas técnicas).
- **Format** de columnas de importe y fechas.
- Si `dim_fecha` está marcada como tabla de fechas (**Table tools > Mark as date table**).

### Paso 6. Validar las cifras

Antes de copiar visuales, comprobar que el modelo trae los mismos números que el origen:

1. En el origen, abrir la página oculta **Validación** (en Desktop se ve en las pestañas inferiores con un icono de ojo tachado; basta con hacer clic en ella) y anotar los valores de sus 7 tablas.
2. En el destino, crear una página temporal con 7 tarjetas o tablas con las mismas medidas (`Casos`, `Facturas distintas`, `Monto`, `Completadas`, `Pendientes`, `% Cumplimiento`, `Base adherencia`, `Gestionadas`, `% Adherencia`, `Cartas`, `Cartas con error`, etc.).
3. Comparar. Deben coincidir exactamente si ambos cargaron en la misma fecha de corte (medida `Fecha de corte`).

Si no coinciden, no avanzar con las visuales hasta entender la diferencia.

### Paso 7. Copiar las visuales (siguiente fase)

Pendiente de documentar. Plan: copiar por página (Resumen, Gestión, Ejecutivos, Calidad de cartas, Detalle, Validación oculta) con `Ctrl+C` / `Ctrl+V` entre ventanas y ajustar formato al estilo del tablero productivo.

## 4. Decisiones pendientes

| Tema | Pregunta | Estado |
|---|---|---|
| Estructura | ¿Una página o un grupo de páginas "5. Portal – ..."? El contenido equivale a 5 páginas. | Pendiente |
| Relación con `fact_cartera_ci` | La cartera cruza con `4_BD_FISICO_DIGITAL` por `Factura-Encuentro` (sección 2.1). Falta validar si `fact_caso_devolucion` coincide con esa llave y medir el porcentaje de coincidencia. | En análisis |
| Estilo | Adoptar cabecera, logo y fondo del productivo en las páginas nuevas. | Pendiente |

## 5. Bitácora

| Fecha | Cambio | Responsable |
|---|---|---|
| | Revisión de visuales y modelo de ambos tableros. Se crea este documento. | |

## 6. Pendientes y puntos por revisar

Se retoman después de cuadrar la medida `Pendientes`.

### 6.1 Medida `Pendientes` no cuadra (en revisión)

Definición actual: `CALCULATE([Casos], dim_estado_flujo[segmento] IN {"Pendiente","En curso"})`.

Datos del archivo `Indicadores Portal de Devoluciones.pbix` (fecha de corte 2026-12-23, solo casos con `es_activo = TRUE`):

| Segmento (`dim_estado_flujo`) | Casos |
|---|---|
| Sin asignar | 12,328 |
| Pendiente | 561 |
| En curso | 23 |
| Completada | 2,846 |
| **Total (`Casos`)** | **15,758** |

- `Pendientes` = Pendiente + En curso = **584**. Excluye los 12,328 casos "Sin asignar".
- `Completadas` + `Pendientes` = 3,430, que no suma `Casos` (15,758). La diferencia es el segmento "Sin asignar". Si se espera que `Completadas + Pendientes = Casos`, no cuadrará por diseño.
- `% Cumplimiento` = Completadas / Casos = 2,846 / 15,758 (18%). Incluye los "Sin asignar" en el denominador.
- Existen tres definiciones de "pendiente" en el modelo, con nombres parecidos:

| Medida | Qué cuenta |
|---|---|
| `Pendientes` | Segmento Pendiente + En curso |
| `Pendientes del ejecutivo` | Solo segmento Pendiente, sobre eventos de asignación vigentes (`fact_caso_evento`) |
| `Abiertos pendientes` | Casos abiertos al cierre del mes, asignados pero sin iniciar (se calcula con `ts_asignado` y `ts_inicio`, no con el segmento) |

- Casos abiertos con la lógica de fechas (corte dic-26): 12,911. Por segmento: Sin asignar 12,327, Pendiente 561, En curso 23. La suma por segmento activo (12,328 + 561 + 23 = 12,912) difiere en 1 caso.
- Inconsistencias entre estado y fechas (casos activos):
  - 195 "Sin asignar" tienen `ts_asignado`.
  - 17 "Sin asignar" tienen `ts_inicio`.
  - 1 "Sin asignar" tiene `ts_completado`.
  - 1 "Pendiente" tiene `ts_inicio`.
  - Estos casos se cuentan distinto según la medida use el segmento o las fechas.
- Por rol, los 584 son: Ejecutivo 539 Pendiente + 16 En curso, Armador 22 Pendiente + 7 En curso.
- Otros datos: 188 casos activos con `es_duplicado = TRUE`, 929 con `es_reingreso = TRUE`, 2,945 con `fuera_de_fecha = TRUE`. No afectan la lógica de `Pendientes`, pero sí el total de `Casos`.
- Por confirmar: contra qué cifra se compara (otro tablero, Excel, Athena, el portal) y con qué filtros.

### 6.2 Pendientes del proyecto

| # | Pendiente | Estado |
|---|---|---|
| 1 | Cuadrar la medida `Pendientes` (6.1). | En revisión |
| 2 | Ejecutar los pasos 1 a 6 de la sección 3 en Power BI Desktop (tablas, medidas, relaciones, propiedades) y validar cifras. | No iniciado |
| 3 | Paso 7: copiar visuales por página y ajustar formato. Pendiente de documentar. | No iniciado |
| 4 | Decidir estructura: una página o un grupo de páginas "5. Portal – ...". | Pendiente |
| 5 | Medir con los CSV de `Data\` el porcentaje de coincidencia de la llave `Factura-Encuentro` entre la cartera y las devoluciones. | Pendiente |
| 6 | Confirmar con negocio si `fact_devo_digitales` y `fact_caso_devolucion` contienen los mismos casos. | Pendiente |
| 7 | Revisar en la página 1 del productivo si los campos de `4_BD_FISICO_DIGITAL` (`Estado_SAP`, `Estado_Enc`) son filtros que no afectan a las medidas de `Med_CI` por no haber relación. | Pendiente |
| 8 | Adoptar el estilo del productivo (cabecera, logo, fondo) en las páginas nuevas. | Pendiente |
| 9 | Usar un solo nombre de archivo para el productivo. Hoy hay `Migracion tablero Devoluciones 21-12-26.pbix`, `Mejoras Migracion ...` y `... - Copy.pbix` con el mismo contenido. | Pendiente |

---
---

## Anexo A. Consulta de cada tabla

Las 15 tablas siguen esta plantilla. Reemplazar `NOMBRE` por el nombre de la tabla.

```
let
    Source = Odbc.DataSource("dsn=SimbaAthena_BI_PRD", [HierarchicalNavigation=true]),
    AwsDataCatalog_Database = Source{[Name="AwsDataCatalog",Kind="Database"]}[Data],
    #"auna-dl-prd-analytics-portaldev_Schema" = AwsDataCatalog_Database{[Name="auna-dl-prd-analytics-portaldev",Kind="Schema"]}[Data],
    NOMBRE_Table = #"auna-dl-prd-analytics-portaldev_Schema"{[Name="NOMBRE",Kind="Table"]}[Data]
in
    NOMBRE_Table
```

Tablas: `dim_aseguradora`, `dim_canal`, `dim_estado_flujo`, `dim_estado_sap`, `dim_fecha`, `dim_observacion`, `dim_sede`, `dim_sede_omni`, `dim_tipo_atencion`, `dim_tipo_devolucion`, `dim_usuario`, `fact_carta`, `fact_caso_devolucion`, `fact_caso_evento`, `fact_factura_draft`

`_Medidas` es una tabla de una columna (`x`) sin datos, usada solo como contenedor de medidas:

```
let
    Source = Table.FromRows(Json.Document(Binary.Decompress(Binary.FromText("i44FAA==", BinaryEncoding.Base64), Compression.Deflate)), let _t = ((type nullable text) meta [Serialized.Text = true]) in type table [x = _t]),
    #"Changed Type" = Table.TransformColumnTypes(Source,{{"x", type text}})
in
    #"Changed Type"
```

## Anexo B. Relaciones (muchos a uno, una dirección, activas)

Total: 21

| # | Desde (muchos) | Hacia (uno) |
|---|---|---|
| 1 | `fact_caso_devolucion[current_state_id]` | `dim_estado_flujo[id_estado]` |
| 2 | `fact_caso_devolucion[id_reason_type]` | `dim_tipo_devolucion[id_reason_type]` |
| 3 | `fact_caso_devolucion[id_insurance_company]` | `dim_aseguradora[id_insurance_company]` |
| 4 | `fact_caso_devolucion[id_site]` | `dim_sede[id_site]` |
| 5 | `fact_caso_devolucion[id_sede_omni]` | `dim_sede_omni[id_sede_omni]` |
| 6 | `fact_caso_devolucion[id_usuario_asignado]` | `dim_usuario[id_usuario]` |
| 7 | `fact_caso_devolucion[codigo_canal]` | `dim_canal[codigo_canal]` |
| 8 | `fact_caso_devolucion[codigo_observacion]` | `dim_observacion[observacion]` |
| 9 | `fact_caso_devolucion[tipo_atencion]` | `dim_tipo_atencion[tipo_atencion]` |
| 10 | `fact_caso_devolucion[estado_sap]` | `dim_estado_sap[estado_sap]` |
| 11 | `fact_caso_devolucion[fecha_devolucion]` | `dim_fecha[fecha]` |
| 12 | `fact_caso_evento[to_state_id]` | `dim_estado_flujo[id_estado]` |
| 13 | `fact_caso_evento[id_usuario]` | `dim_usuario[id_usuario]` |
| 14 | `fact_caso_evento[fecha_devolucion]` | `dim_fecha[fecha]` |
| 15 | `fact_carta[codigo_canal]` | `dim_canal[codigo_canal]` |
| 16 | `fact_carta[id_insurance_company]` | `dim_aseguradora[id_insurance_company]` |
| 17 | `fact_carta[fecha_devolucion]` | `dim_fecha[fecha]` |
| 18 | `fact_factura_draft[id_site]` | `dim_sede[id_site]` |
| 19 | `fact_factura_draft[id_insurance_company]` | `dim_aseguradora[id_insurance_company]` |
| 20 | `fact_factura_draft[id_reason_type]` | `dim_tipo_devolucion[id_reason_type]` |
| 21 | `fact_factura_draft[fecha_devolucion]` | `dim_fecha[fecha]` |

## Anexo C. Columna calculada

Tabla `fact_caso_devolucion`, columna `Control de fecha`:

```dax
SWITCH (
    TRUE (),
    ISBLANK ( fact_caso_devolucion[fuera_de_fecha] ), "(sin dato)",
    fact_caso_devolucion[fuera_de_fecha], "Fuera de fecha",
    "Dentro de fecha"
)
```

## Anexo D. Medidas de `_Medidas`

Total: 46. Crear en el orden mostrado.

### `Casos`

Carpeta: 1. Casos

```dax
CALCULATE ( COUNTROWS ( fact_caso_devolucion ), fact_caso_devolucion[es_activo] = TRUE () )
```

### `Facturas distintas`

Carpeta: 1. Casos

```dax
CALCULATE ( DISTINCTCOUNT ( fact_caso_devolucion[id_invoice] ), fact_caso_devolucion[es_activo] = TRUE () )
```

### `Monto`

Carpeta: 1. Casos

```dax
CALCULATE ( SUM ( fact_caso_devolucion[monto] ), fact_caso_devolucion[es_activo] = TRUE () )
```

### `Completadas`

Carpeta: 2. Gestión

```dax
CALCULATE ( [Casos], fact_caso_devolucion[es_completado] = TRUE () )
```

### `Pendientes`

Carpeta: 2. Gestión

```dax
CALCULATE ( [Casos], dim_estado_flujo[segmento] IN { "Pendiente", "En curso" } )
```

### `% Cumplimiento`

Carpeta: 2. Gestión

```dax
DIVIDE ( [Completadas], [Casos] )
```

### `Base adherencia`

Carpeta: 2. Gestión

```dax
CALCULATE ( [Casos], fact_caso_devolucion[es_base_adherencia] = TRUE () )
```

### `Gestionadas`

Carpeta: 2. Gestión

```dax
CALCULATE ( [Base adherencia], fact_caso_devolucion[es_gestionado] = TRUE () )
```

### `% Adherencia`

Carpeta: 2. Gestión

```dax
DIVIDE ( [Gestionadas], [Base adherencia] )
```

### `Días promedio de gestión`

Carpeta: 2. Gestión

```dax
CALCULATE ( AVERAGE ( fact_caso_devolucion[dias_gestion] ), fact_caso_devolucion[es_activo] = TRUE (), NOT ISBLANK ( fact_caso_devolucion[ts_completado] ) )
```

### `Mediana de gestión`

Carpeta: 2. Gestión

```dax
CALCULATE ( MEDIAN ( fact_caso_devolucion[dias_gestion] ), fact_caso_devolucion[es_activo] = TRUE (), NOT ISBLANK ( fact_caso_devolucion[ts_completado] ) )
```

### `Cartas`

Carpeta: 3. Cartas y errores

```dax
COUNTROWS ( fact_carta )
```

### `Cartas con error`

Carpeta: 3. Cartas y errores

```dax
CALCULATE ( COUNTROWS ( fact_carta ), fact_carta[es_error] = TRUE () )
```

### `Facturas con error (únicas)`

Carpeta: 3. Cartas y errores

```dax
CALCULATE ( COUNTROWS ( fact_factura_draft ), fact_factura_draft[solo_error] = TRUE (), fact_factura_draft[es_primera_aparicion_numero] = TRUE () )
```

### `Facturas con error sin número`

Carpeta: 3. Cartas y errores

```dax
CALCULATE ( COUNTROWS ( fact_factura_draft ), fact_factura_draft[solo_error] = TRUE (), fact_factura_draft[sin_numero_factura] = TRUE () )
```

### `Importe facturas con error`

Carpeta: 3. Cartas y errores

```dax
CALCULATE ( SUM ( fact_factura_draft[monto] ), fact_factura_draft[solo_error] = TRUE (), fact_factura_draft[es_primera_aparicion_numero] = TRUE (), fact_factura_draft[existe_en_invoices] = TRUE () )
```

### `Facturas con error sin importe`

Carpeta: 3. Cartas y errores

```dax
CALCULATE ( COUNTROWS ( fact_factura_draft ), fact_factura_draft[solo_error] = TRUE (), fact_factura_draft[es_primera_aparicion_numero] = TRUE (), fact_factura_draft[tiene_importe] = FALSE () )
```

### `Asignaciones`

Carpeta: 4. Ejecutivos

```dax
CALCULATE ( COUNTROWS ( fact_caso_evento ), fact_caso_evento[es_asignacion] = TRUE (), fact_caso_evento[es_activo_caso] = TRUE () )
```

### `Reasignaciones`

Carpeta: 4. Ejecutivos

```dax
CALCULATE ( [Asignaciones], fact_caso_evento[es_reasignacion] = TRUE () )
```

### `Completadas del ejecutivo`

Carpeta: 4. Ejecutivos

```dax
CALCULATE ( [Asignaciones], fact_caso_evento[es_asignacion_vigente] = TRUE (), fact_caso_evento[segmento_caso] = "Completada" )
```

### `% Productividad`

Carpeta: 4. Ejecutivos

```dax
DIVIDE ( [Completadas del ejecutivo], [Asignaciones] )
```

### `Usuarios sin match`

Carpeta: 4. Ejecutivos

```dax
CALCULATE ( DISTINCTCOUNT ( fact_caso_evento[user_name_norm] ), fact_caso_evento[usuario_sin_match] = TRUE () )
```

### `Ranking por monto`

Carpeta: 1. Casos

```dax
IF (
    ISINSCOPE ( dim_aseguradora[aseguradora] ) && NOT ISBLANK ( [Casos] ),
    RANKX ( ALLSELECTED ( dim_aseguradora[aseguradora] ), [Monto], , DESC, DENSE )
)
```

### `Ranking por casos`

Carpeta: 1. Casos

```dax
IF (
    ISINSCOPE ( dim_aseguradora[aseguradora] ) && NOT ISBLANK ( [Casos] ),
    RANKX ( ALLSELECTED ( dim_aseguradora[aseguradora] ), [Casos], , DESC, DENSE )
)
```

### `Monto completadas`

Carpeta: 2. Gestión

```dax
CALCULATE ( [Monto], fact_caso_devolucion[es_completado] = TRUE () )
```

### `Monto pendientes`

Carpeta: 2. Gestión

```dax
CALCULATE ( [Monto], dim_estado_flujo[segmento] IN { "Pendiente", "En curso" } )
```

### `Casos abiertos`

Carpeta: 2. Gestión

```dax
VAR Corte = EOMONTH ( MAX ( dim_fecha[fecha] ), 0 ) + 1
RETURN
    CALCULATE (
        [Casos],
        REMOVEFILTERS ( dim_fecha ),
        NOT ISBLANK ( fact_caso_devolucion[ts_devolucion] ) && fact_caso_devolucion[ts_devolucion] < Corte,
        ISBLANK ( fact_caso_devolucion[ts_completado] ) || fact_caso_devolucion[ts_completado] >= Corte
    )
```

### `Abiertos en curso`

Carpeta: 2. Gestión

```dax
VAR Corte = EOMONTH ( MAX ( dim_fecha[fecha] ), 0 ) + 1
RETURN
    CALCULATE (
        [Casos abiertos],
        NOT ISBLANK ( fact_caso_devolucion[ts_inicio] ) && fact_caso_devolucion[ts_inicio] < Corte
    )
```

### `Abiertos pendientes`

Carpeta: 2. Gestión

```dax
VAR Corte = EOMONTH ( MAX ( dim_fecha[fecha] ), 0 ) + 1
RETURN
    CALCULATE (
        [Casos abiertos],
        ISBLANK ( fact_caso_devolucion[ts_inicio] ) || fact_caso_devolucion[ts_inicio] >= Corte,
        NOT ISBLANK ( fact_caso_devolucion[ts_asignado] ) && fact_caso_devolucion[ts_asignado] < Corte
    )
```

### `Abiertos sin asignar`

Carpeta: 2. Gestión

```dax
[Casos abiertos] - [Abiertos en curso] - [Abiertos pendientes]
```

### `Monto asignadas`

Carpeta: 4. Ejecutivos

```dax
CALCULATE ( SUM ( fact_caso_evento[monto] ), fact_caso_evento[es_asignacion] = TRUE (), fact_caso_evento[es_activo_caso] = TRUE () )
```

### `Pendientes del ejecutivo`

Carpeta: 4. Ejecutivos

```dax
CALCULATE ( [Asignaciones], fact_caso_evento[es_asignacion_vigente] = TRUE (), fact_caso_evento[segmento_caso] = "Pendiente" )
```

### `Monto pendientes del ejecutivo`

Carpeta: 4. Ejecutivos

```dax
CALCULATE ( [Monto asignadas], fact_caso_evento[es_asignacion_vigente] = TRUE (), fact_caso_evento[segmento_caso] = "Pendiente" )
```

### `En curso del ejecutivo`

Carpeta: 4. Ejecutivos

```dax
CALCULATE ( [Asignaciones], fact_caso_evento[es_asignacion_vigente] = TRUE (), fact_caso_evento[segmento_caso] = "En curso" )
```

### `Monto en curso del ejecutivo`

Carpeta: 4. Ejecutivos

```dax
CALCULATE ( [Monto asignadas], fact_caso_evento[es_asignacion_vigente] = TRUE (), fact_caso_evento[segmento_caso] = "En curso" )
```

### `Monto completadas del ejecutivo`

Carpeta: 4. Ejecutivos

```dax
CALCULATE ( [Monto asignadas], fact_caso_evento[es_asignacion_vigente] = TRUE (), fact_caso_evento[segmento_caso] = "Completada" )
```

### `% Avance`

Carpeta: 4. Ejecutivos

```dax
DIVIDE ( [En curso del ejecutivo] + [Completadas del ejecutivo], [Asignaciones] )
```

### `Ejecutivos con asignaciones`

Carpeta: 4. Ejecutivos

```dax
CALCULATE ( DISTINCTCOUNT ( fact_caso_evento[user_name_norm] ), fact_caso_evento[es_asignacion] = TRUE (), fact_caso_evento[es_activo_caso] = TRUE () )
```

### `Cartas activas`

Carpeta: 3. Cartas y errores

```dax
CALCULATE ( [Cartas], fact_carta[es_activa] = TRUE () )
```

### `Cartas procesadas`

Carpeta: 3. Cartas y errores

```dax
CALCULATE ( [Cartas], fact_carta[es_exitosa] = TRUE () )
```

### `Cartas procesadas con casos`

Carpeta: 3. Cartas y errores

```dax
CALCULATE ( [Cartas], fact_carta[es_exitosa] = TRUE (), fact_carta[tiene_casos] = TRUE () )
```

### `Facturas procesadas`

Carpeta: 3. Cartas y errores

```dax
CALCULATE ( DISTINCTCOUNT ( fact_caso_devolucion[id_invoice] ), fact_caso_devolucion[tiene_datos_omni] = TRUE () )
```

### `Importe facturas procesadas`

Carpeta: 3. Cartas y errores

```dax
CALCULATE (
    SUMX ( VALUES ( fact_caso_devolucion[id_invoice] ), CALCULATE ( MAX ( fact_caso_devolucion[monto] ) ) ),
    fact_caso_devolucion[tiene_datos_omni] = TRUE ()
)
```

### `Fecha de corte`

Carpeta: (sin carpeta)

```dax
CALCULATE ( MAX ( fact_caso_devolucion[fecha_corte] ), REMOVEFILTERS () )
```

### `Monto real`

Carpeta: 1. Casos

```dax
CALCULATE ( [Monto], fact_caso_devolucion[estado_sap] = "DEVUELTO" )
```

### `Facturas con error vigentes`

Carpeta: 1. Casos

```dax
CALCULATE ( COUNTROWS ( fact_factura_draft ), fact_factura_draft[es_error_vigente] = TRUE (), fact_factura_draft[es_primera_aparicion_numero] = TRUE () || fact_factura_draft[sin_numero_factura] = TRUE () )
```

