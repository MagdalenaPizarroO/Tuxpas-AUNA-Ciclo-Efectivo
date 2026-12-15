# Construyendo el dashboard en Power BI

Bitácora paso a paso para rehacer el dashboard de Devoluciones si hay que preparar la data de nuevo. Los nombres de menú están en inglés (Power BI en inglés).

Documentos relacionados: `DISENO.md` (modelo y medidas), `RELACIONES_POWERBI.md` (relaciones entre tablas), `VALORES_ESPERADOS.md` (valores para validar; se regenera con `scripts/valores_esperados.py` al llegar data nueva, ver `scripts/README.md`).

## Pendientes con el cliente

| # | Paso | Tema | Qué validar |
|---|---|---|---|
| 1 | 17 | Facturas devueltas por mes (1.7) | Si prefiere ver facturas distintas o casos. La línea de facturas no se agregó porque queda casi encima de la de casos. |
| 2 | 24 | Diseño de la página Resumen | Revisar la distribución (todo en una página, franja de filtros a la izquierda). |
| 3 | 26 | Cumplimiento médico (2.2) | Si quiere ver 0 en vez de vacío cuando no hay completadas. |
| 4 | 27 | Devoluciones por rol (2.4) | Si quiere el monto en una matriz aparte. |
| 5 | 27 | Casos médicos en estado del Ejecutivo | Unos 6,200 casos médicos están en el estado 1 (`ADMIN_PENDING_ASSIGNMENT`). Confirmar si es parte del flujo. |
| 6 | 28 | Fecha del eje de duración por mes (2.7) | Mes de llegada de la carta (diseño actual) o mes de cierre (`.sql` original). Por mes de llegada, los meses recientes muestran duraciones más bajas porque solo incluyen casos ya cerrados. |
| 7 | 28 y 29 | Definición de "últimos 6 meses" | El `.sql` de 2.7 incluye el mes actual y 6 meses atrás (7 meses calendario); el de 2.8 incluye el mes actual y 5 atrás (6 meses). Definir un criterio único. |
| 8 | 34 | Significado de los tipos de error de cartas (1.13) | Confirmar con el equipo del portal la lectura de `BEDROCK_INVOICES_LOW_CONFIDENCE`, `BEDROCK_MAX_LIMIT_PAGES` y `BEDROCK_EMPTY_LETTER`. |

## Paso 0: relaciones entre tablas

Las relaciones entre tablas se corrigieron en la vista **Model view** según lo descrito en `RELACIONES_POWERBI.md` (21 relaciones activas, 3 inactivas opcionales y 3 relaciones que no se crean).

## Paso 1: marcar `dim_fecha` como tabla de fechas

**Qué significa:** Power BI no sabe por sí solo que `dim_fecha` es un calendario. Para él es una tabla más. Si le dices que es la tabla de fechas, las funciones de tiempo, como "mes anterior" o "acumulado del año", funcionan bien. Además, Power BI deja de crear calendarios ocultos automáticos, que no queremos.

**Dónde está:** las tablas y los campos están en el panel **Data** (a la derecha de la pantalla).

### Cómo hacerlo

1. Mira la **barra vertical de la izquierda**. Tiene tres íconos: **Report view** (un gráfico de barras), **Table view** (una tabla) y **Model view** (tres cajas conectadas). Haz clic en **Table view**, el ícono de la tabla.
2. En el panel **Data** de la derecha, busca `dim_fecha`. Haz clic sobre su nombre para seleccionarla. Si no la ves, baja con el scroll o escribe `dim_fecha` en la caja de búsqueda del panel.
3. Arriba, en la cinta de opciones, aparece una pestaña llamada **Table tools**. Haz clic en ella.
4. Pulsa el botón **Mark as date table**. Si el botón es una flecha con menú, elige **Mark as date table** dentro del menú.
5. Se abre una ventana. En la lista desplegable **Date column** elige **`fecha`**.
6. Pulsa **OK**.

**Cómo saber que funcionó:** en el panel **Data**, junto a `dim_fecha` aparece un pequeño ícono de calendario. Si vuelves a abrir **Mark as date table**, el botón dirá que ya está marcada.

### Si algo falla

- **La lista "Date column" aparece vacía o `fecha` no se puede elegir, o sale un error.** La columna `fecha` debe ser de tipo **Date**. Para revisarlo:
  1. En **Table view**, haz clic en el **encabezado de la columna `fecha`**.
  2. Arriba aparece la pestaña **Column tools**. Mira el campo **Data type**.
  3. Debe decir **Date**. Si dice **Text** o **Date/time**, cámbialo a **Date** en esa misma lista.
- **Sale un error de que la columna tiene valores duplicados o vacíos.** En el diseño `fecha` es única, así que no debería pasar. Revisa la tabla `dim_fecha` en Athena.
- **No ves la pestaña Table tools.** Asegúrate de estar en **Table view** y de tener seleccionada la tabla `dim_fecha`, no una columna de otra tabla.

## Paso 2: ordenar columnas con "Sort by column"

**Qué significa:** por defecto Power BI ordena los textos alfabéticamente. Los meses saldrían abril, agosto, diciembre... en vez de enero, febrero, marzo. Para corregirlo, se le indica que ordene esa columna de texto usando otra columna numérica que ya existe en la tabla (por ejemplo `mes_num`, con 1 a 12).

### Cómo hacerlo (primer caso: `mes_nombre`)

1. Entra a **Table view** (ícono de la tabla en la barra izquierda).
2. En el panel **Data** haz clic en `dim_fecha` para que se muestre su contenido.
3. En la tabla que aparece al centro, haz clic en el **encabezado de la columna `mes_nombre`**. Queda resaltada.
4. En la cinta, pestaña **Column tools**, pulsa **Sort by column**.
5. En el menú que se abre, elige **`mes_num`**.

Para saber que funcionó, vuelve a abrir **Sort by column** con `mes_nombre` seleccionada. Verás una marca junto a `mes_num`.

### Lista completa de columnas a ordenar

Haz el mismo procedimiento (seleccionar la columna, **Sort by column**, elegir la columna de orden) para cada fila:

| Tabla | Columna que se selecciona | Ordenar por |
|---|---|---|
| `dim_fecha` | `mes_nombre` | `mes_num` |
| `dim_fecha` | `anio_mes` | `anio_mes_orden` |
| `dim_fecha` | `dia_semana_nombre` | `dia_semana_num` |
| `dim_estado_flujo` | `segmento` | `orden_segmento` |
| `dim_canal` | `canal_origen` | `orden` |
| `dim_observacion` | `observacion` | `orden` |
| `dim_sede_omni` | `sede_omni` | `orden` |
| `dim_tipo_atencion` | `tipo_atencion` | `orden` |
| `dim_estado_sap` | `estado_sap` | `orden` |

`rango_importe` no necesita este paso. Ya trae letras al inicio (`a. hasta 250`, `b. 250 a 500`, etc.) y se ordena bien sola.

### Si algo falla

- **Sale un error de que la columna no se puede ordenar o tiene varios valores.** Cada valor de la columna de texto debe tener un solo número de orden. Si un mismo texto tiene números distintos, Power BI no deja ordenar. Revisa los datos de esa tabla.
- **No ves `Sort by column`.** Debes tener seleccionada una **columna**, no la tabla completa, y estar en **Table view** o **Report view**.
- **Alguna de esas columnas no existe en la tabla.** Salta esa fila. La lista sale de `DISENO.md` y puede diferir de lo cargado.

### Nota sobre `dim_fecha`

`dim_fecha` tiene 365 filas, del 2026-01-01 al 2026-12-31. Se genera con un día por fila desde el 1 de enero del año más antiguo de los datos hasta el 31 de diciembre del año de la fecha de corte (`dim_fecha.sql` y `dimensiones.py`, función `dim_fecha`). Las fechas posteriores al corte (2026-11-19) tienen `es_futuro = true` y no tienen datos. Un gráfico solo muestra los días con datos, así que no verá todas las fechas aunque la tabla esté completa.

## Paso 3: ocultar las columnas técnicas

**Qué significa:** las tablas de hechos tienen muchas columnas que solo sirven para unir tablas o para calcular (llaves `id_*`, marcas de tiempo `ts_*`). Si se dejan visibles, el panel **Data** se llena de campos que no se arrastran a un visual y es fácil elegir uno equivocado. Ocultarlas **no las borra**: las relaciones y las medidas DAX siguen funcionando.

### Cómo ocultar una columna

1. Entra a **Model view** (ícono de tres cajas conectadas, en la barra izquierda).
2. Busca la caja de la tabla, por ejemplo `fact_caso_devolucion`.
3. Haz clic en la columna para seleccionarla.
4. Clic derecho sobre ella y elige **Hide in report view**. Queda en gris con un ícono de ojo tachado.

Para varias a la vez: selecciona la primera, mantén **Ctrl** y haz clic en las demás de la misma tabla. Clic derecho en una de ellas, **Hide in report view**.

Para comprobar: en **Report view**, panel **Data**, expande la tabla. Solo deben verse las columnas marcadas como "Mantener". Para ver las ocultas, clic derecho sobre la tabla y elige **View hidden**.

Criterio: se ocultan las llaves de relación, las marcas de tiempo exactas, las fechas que ya reemplaza `dim_fecha` y las columnas auxiliares de orden. Se mantiene lo que se usa como filtro, eje, valor o dentro de una medida DAX.

### fact_caso_devolucion

| Campo | Acción | Motivo |
|---|---|---|
| `codigo_canal` | Ocultar | Llave de relación |
| `codigo_observacion` | Ocultar | Llave de relación |
| `current_state_id` | Ocultar | Llave de relación |
| `dias_desde_apertura` | Mantener | Atributo |
| `dias_desde_carta` | Mantener | Atributo |
| `dias_gestion` | Mantener | Medidas 2.3 y 2.7 |
| `es_activo` | Mantener | Lo usan las medidas |
| `es_base_adherencia` | Mantener | Medida de adherencia |
| `es_completado` | Mantener | Medidas de cumplimiento |
| `es_duplicado` | Mantener | Filtro 0.9 y 1.7 |
| `es_gestionado` | Mantener | Medida de adherencia |
| `es_reasignado` | Mantener | Atributo |
| `es_reingreso` | Mantener | Filtro 0.9 y 1.7 |
| `estado_sap` | Ocultar | Llave de relación |
| `fecha_apertura` | Mantener | Atributo |
| `fecha_asignacion` | Mantener | Atributo |
| `fecha_baja` | Mantener | Detalle de casos desactivados |
| `fecha_carta` | Mantener | Atributo |
| `fecha_caso` | Ocultar | Reemplazada por dim_fecha |
| `fecha_cierre` | Mantener | Atributo |
| `fecha_corte` | Mantener | Referencia de los cálculos relativos |
| `fecha_devolucion` | Ocultar | Reemplazada por dim_fecha |
| `fecha_recepcion_factura` | Mantener | Atributo |
| `fecha_ref_apertura` | Mantener | Atributo |
| `fuera_de_fecha` | Mantener | Filtro 0.10 |
| `id_caso` | Ocultar | Llave de relación |
| `id_insurance_company` | Ocultar | Llave de relación |
| `id_invoice` | Ocultar | Llave de relación |
| `id_reason_type` | Ocultar | Llave de relación |
| `id_return_letter` | Ocultar | Llave de relación |
| `id_sede_omni` | Ocultar | Llave de relación |
| `id_site` | Ocultar | Llave de relación |
| `id_usuario_asignado` | Ocultar | Llave de relación |
| `invoice_number_normalized` | Mantener | Buscador 0.11 |
| `monto` | Mantener | Medida [Monto] |
| `motivo_baja` | Mantener | Detalle de casos desactivados |
| `n_asignaciones` | Mantener | Atributo |
| `omni_encounter` | Mantener | Buscador 0.11 |
| `origen_fecha_recepcion` | Mantener | Atributo |
| `rango_antiguedad_apertura` | Mantener | Filtro 0.14 |
| `rango_antiguedad_carta` | Mantener | Filtro 0.12 |
| `rango_importe` | Mantener | Filtro 0.15 |
| `sin_monto` | Mantener | Atributo |
| `tiene_datos_omni` | Mantener | Indicador 1.17 |
| `tipo_atencion` | Ocultar | Llave de relación |
| `ts_asignado` | Ocultar | Fecha y hora exacta; el eje usa dim_fecha |
| `ts_caso` | Ocultar | Fecha y hora exacta; el eje usa dim_fecha |
| `ts_completado` | Ocultar | Fecha y hora exacta; el eje usa dim_fecha |
| `ts_devolucion` | Ocultar | Fecha y hora exacta; el eje usa dim_fecha |
| `ts_inicio` | Ocultar | Fecha y hora exacta; el eje usa dim_fecha |

### fact_caso_evento

| Campo | Acción | Motivo |
|---|---|---|
| `current_state_id` | Ocultar | Llave de relación |
| `es_activo_caso` | Mantener | Lo usan las medidas |
| `es_asignacion` | Mantener | Medida [Asignaciones] |
| `es_asignacion_vigente` | Mantener | Medida de completadas del ejecutivo |
| `es_reasignacion` | Mantener | Medida [Reasignaciones] |
| `fecha_devolucion` | Ocultar | Reemplazada por dim_fecha |
| `fecha_evento` | Ocultar | Reemplazada por dim_fecha |
| `from_state_id` | Ocultar | Llave de relación |
| `id_caso` | Ocultar | Llave de relación |
| `id_evento` | Ocultar | Llave de relación |
| `id_invoice` | Ocultar | Llave de relación |
| `id_usuario` | Ocultar | Llave de relación |
| `id_workflow_rule` | Ocultar | Llave de relación |
| `monto` | Mantener | Importe por ejecutivo |
| `n_asignaciones_caso` | Mantener | Atributo |
| `numero_asignacion` | Mantener | Atributo |
| `segmento_caso` | Mantener | Medidas del indicador 3.1 |
| `to_state_id` | Ocultar | Llave de relación |
| `ts_evento` | Ocultar | Fecha y hora exacta; el eje usa dim_fecha |
| `user_name_norm` | Mantener | Nombre del usuario para las tablas del indicador 3.1 |
| `usuario_sin_match` | Mantener | Medida [Usuarios sin match] |

### fact_carta

| Campo | Acción | Motivo |
|---|---|---|
| `codigo_canal` | Ocultar | Llave de relación |
| `es_activa` | Mantener | Filtro de cartas activas (1.12) |
| `es_error` | Mantener | Medida [Cartas con error] |
| `es_exitosa` | Mantener | Indicador 1.16 |
| `fecha_devolucion` | Ocultar | Reemplazada por dim_fecha |
| `id_carta` | Ocultar | Llave de relación |
| `id_insurance_company` | Ocultar | Llave de relación |
| `letter_number` | Mantener | Buscador de cartas |
| `n_casos` | Mantener | Atributo |
| `n_casos_activos` | Mantener | Atributo |
| `origen_aseguradora` | Mantener | Atributo |
| `process_error` | Mantener | Atributo de procesamiento |
| `process_stage` | Mantener | Atributo de procesamiento |
| `process_status` | Mantener | Atributo de procesamiento |
| `tiene_casos` | Mantener | Indicador 1.16 |
| `tipo_error` | Mantener | Indicador 1.13 |
| `ts_carta` | Ocultar | Fecha y hora exacta; el eje usa dim_fecha |

### fact_factura_draft

| Campo | Acción | Motivo |
|---|---|---|
| `clave_draft` | Ocultar | Llave de relación |
| `es_primera_aparicion_numero` | Mantener | Medida de facturas únicas |
| `existe_en_invoices` | Mantener | Medida [Importe facturas con error] |
| `fecha_devolucion` | Ocultar | Reemplazada por dim_fecha |
| `id_carta` | Ocultar | Llave de relación |
| `id_insurance_company` | Ocultar | Llave de relación |
| `id_reason_type` | Ocultar | Llave de relación |
| `id_site` | Ocultar | Llave de relación |
| `invoice_number` | Mantener | Número de factura (1.14 visibiliza las que no tienen) |
| `monto` | Mantener | Importe de facturas con error (1.15) |
| `n_drafts` | Mantener | Atributo |
| `n_error` | Mantener | Atributo |
| `n_ok` | Mantener | Atributo |
| `sin_numero_factura` | Mantener | Indicador 1.14 |
| `solo_error` | Mantener | Medidas de facturas con error |
| `tiene_importe` | Mantener | Medida de facturas sin importe |
| `ts_primer_draft` | Ocultar | Fecha y hora exacta; el eje usa dim_fecha |

### dim_fecha

| Campo | Acción | Motivo |
|---|---|---|
| `anio` | Mantener | Eje y filtro |
| `anio_mes` | Mantener | Eje mensual |
| `anio_mes_orden` | Ocultar | Auxiliar de orden de anio_mes |
| `dia_mes` | Mantener | Atributo |
| `dia_semana_nombre` | Mantener | Atributo |
| `dia_semana_num` | Ocultar | Auxiliar de orden de dia_semana_nombre |
| `dias_desde_corte` | Mantener | Filtros de último mes o 3 meses |
| `es_fecha_corte` | Mantener | Atributo |
| `es_fin_de_semana` | Mantener | Atributo |
| `es_futuro` | Mantener | Filtrar fechas sin datos |
| `fecha` | Mantener | Llave de relación y slicer de fechas desde/hasta (0.7) |
| `inicio_mes` | Mantener | Atributo |
| `mes_nombre` | Mantener | Eje y filtro |
| `mes_num` | Ocultar | Auxiliar de orden de mes_nombre |
| `meses_desde_corte` | Mantener | Filtros de últimos 6 meses (2.7 y 2.8) |
| `semana_iso` | Mantener | Eje semanal (1.11) |
| `trimestre` | Mantener | Eje y filtro |

Nota: `fecha` se mantiene visible porque el slicer de fechas desde/hasta (0.7) la necesita.

### Dimensiones

#### dim_estado_flujo

| Campo | Acción | Motivo |
|---|---|---|
| `codigo_estado` | Mantener | Atributo |
| `es_final` | Mantener | Atributo |
| `es_inicial` | Mantener | Atributo |
| `estado_negocio` | Mantener | Filtro 0.6 |
| `estado_portal` | Mantener | Atributo |
| `id_estado` | Ocultar | Llave de relación |
| `id_reason_type` | Ocultar | Llave de relación |
| `orden_segmento` | Ocultar | Auxiliar de orden de segmento |
| `rol` | Mantener | Indicador 2.4 |
| `segmento` | Mantener | Filtro y eje |

#### dim_aseguradora

| Campo | Acción | Motivo |
|---|---|---|
| `aseguradora` | Mantener | Filtro 0.1 |
| `codigo_aseguradora` | Mantener | Atributo |
| `id_insurance_company` | Ocultar | Llave de relación |
| `plazo_dias` | Mantener | Atributo |

#### dim_sede

| Campo | Acción | Motivo |
|---|---|---|
| `codigo_sede` | Mantener | Atributo |
| `id_site` | Ocultar | Llave de relación |
| `sede` | Mantener | Indicador 1.9 |

#### dim_sede_omni

| Campo | Acción | Motivo |
|---|---|---|
| `id_sede_omni` | Ocultar | Llave de relación |
| `id_site` | Ocultar | Llave de relación |
| `orden` | Ocultar | Auxiliar de orden |
| `sede` | Mantener | Sede a la que pertenece |
| `sede_omni` | Mantener | Filtro 0.2 |

#### dim_tipo_devolucion

| Campo | Acción | Motivo |
|---|---|---|
| `codigo_tipo_devolucion` | Mantener | Atributo |
| `id_reason_type` | Ocultar | Llave de relación |
| `tipo_devolucion` | Mantener | Filtro 0.3 |

#### dim_usuario

| Campo | Acción | Motivo |
|---|---|---|
| `es_auditor` | Mantener | Indicador 3.2 |
| `es_builder` | Mantener | Indicador 3.2 |
| `es_exe_admin` | Mantener | Indicador 3.2 |
| `es_supervisor` | Mantener | Indicador 3.2 |
| `id_usuario` | Ocultar | Llave de relación |
| `n_perfiles` | Mantener | Atributo |
| `perfil_principal` | Mantener | Indicador 3.2 |
| `perfiles` | Mantener | Atributo |
| `user_name_norm` | Mantener | Nombre del usuario (3.1) |

#### dim_canal

| Campo | Acción | Motivo |
|---|---|---|
| `canal_origen` | Mantener | Filtro 0.5 |
| `codigo_canal` | Ocultar | Llave de relación |
| `orden` | Ocultar | Auxiliar de orden |

#### dim_observacion

| Campo | Acción | Motivo |
|---|---|---|
| `codigo_observacion` | Ocultar | Llave de relación |
| `observacion` | Mantener | Filtro 0.9 |
| `orden` | Ocultar | Auxiliar de orden |

#### dim_tipo_atencion

| Campo | Acción | Motivo |
|---|---|---|
| `orden` | Ocultar | Auxiliar de orden |
| `tipo_atencion` | Mantener | Filtro 0.4 (es la llave y también la etiqueta) |

#### dim_estado_sap

| Campo | Acción | Motivo |
|---|---|---|
| `estado_sap` | Mantener | Filtro 0.8 (es la llave y también la etiqueta) |
| `orden` | Ocultar | Auxiliar de orden |


## Paso 4: crear la tabla `_Medidas`

**Qué significa:** las medidas DAX (por ejemplo `[Casos]` o `[Monto]`) tienen que vivir dentro de una tabla. Las agrupamos en una tabla vacía llamada `_Medidas`, para encontrarlas todas juntas en el panel **Data**. El guion bajo `_` hace que quede arriba de la lista.

### Cómo crearla

1. Ve a **Report view** (ícono del gráfico de barras, barra izquierda).
2. En la cinta de opciones, pestaña **Home**, pulsa **Enter data**.
3. Se abre una ventana con una tabla vacía. En el encabezado de la primera columna, donde dice **Column1**, haz clic y escribe `x`. No hace falta llenar ninguna fila.
4. En la caja de abajo, **Name**, escribe `_Medidas`.
5. Pulsa **Load**. Si aparece **Transform Data** en lugar de **Load**, pulsa **Load** igualmente.

### Verificar

En el panel **Data** debe aparecer una tabla nueva llamada `_Medidas`, con una columna `x`.

### Si algo falla

- **No encuentras Enter data.** Está en la pestaña **Home**, a la izquierda de la cinta, junto a **Get data**. Si la ventana es pequeña, puede estar dentro de un menú **Data**.
- **No deja la columna sin nombre.** Escribe `x`.

La columna `x` se oculta después, cuando ya haya medidas dentro de la tabla.

## Paso 5: primera medida, `Casos`, y comprobación del modelo

**Qué significa:** una medida es una fórmula que Power BI calcula según los filtros que haya en pantalla. Se crea primero solo `Casos`, que cuenta los casos activos. Si da el número esperado, los datos y las relaciones están bien.

### Parte A: crear la medida

1. En el panel **Data** (derecha), haz clic sobre la tabla `_Medidas`. La medida se guarda en la tabla seleccionada.
2. En la cinta, pestaña **Home**, pulsa **New measure** (o clic derecho sobre `_Medidas` y **New measure**).
3. En la barra de fórmulas que aparece arriba, borra el texto `Measure =` y pega:

```dax
Casos = CALCULATE ( COUNTROWS ( fact_caso_devolucion ), fact_caso_devolucion[es_activo] = TRUE () )
```

4. Presiona **Enter**. En `_Medidas` aparece `Casos` con un ícono de calculadora.

La fórmula cuenta las filas de `fact_caso_devolucion` y deja solo las de `es_activo = TRUE`, es decir, excluye los casos desactivados.

### Parte B: probarla en una tarjeta

1. En **Report view**, haz clic en el lienzo vacío.
2. En el panel **Visualizations**, haz clic en **Card** (el cuadro con `123`).
3. En el panel **Data**, marca `Casos` dentro de `_Medidas`.

La tarjeta abrevia el número (por ejemplo `21K`). Para ver el número completo, con la tarjeta seleccionada, haz clic en el ícono **Table** del panel **Visualizations**: el visual pasa a tabla y muestra el valor sin abreviar. (La opción **Display units** de la tarjeta cambia de lugar según la versión de Power BI; se puede buscar escribiendo `display` en la caja **Search** del panel de formato.)

### Valor esperado

Con la partición **2026/12/01/run_06** (fecha de corte 2026-12-01):

| Dato | Valor |
|---|---|
| `[Casos]` (casos activos) | **20,977** |
| Filas de `fact_caso_devolucion` (activos y desactivados) | 21,392 |
| Monto de casos activos | S/ 45,275,062.68 |

Las cifras de 19,819 casos que aparecen en `DISENO.md` y `PLAN.md` corresponden a la partición anterior (2026/11/19).

### Si algo falla

- **Error rojo en la barra de fórmulas.** Revisa que `fact_caso_devolucion` y `es_activo` estén escritos exactos.
- **No aparece `es_activo` al escribir.** Está oculta en Report view, pero la fórmula la reconoce igual.
- **Da 21,392.** El filtro `es_activo` no se aplicó.
- **La medida quedó en otra tabla.** Arrástrala a `_Medidas` en el panel **Data**.

## Paso 6: medidas `Facturas distintas` y `Monto`, y formato de las medidas

### Parte A: crear `Facturas distintas`

1. En el panel **Data**, haz clic sobre la tabla `_Medidas`.
2. Pestaña **Home**, pulsa **New measure**.
3. En la barra de fórmulas, borra `Measure =` y pega:

```dax
Facturas distintas = CALCULATE ( DISTINCTCOUNT ( fact_caso_devolucion[id_invoice] ), fact_caso_devolucion[es_activo] = TRUE () )
```

4. Presiona **Enter**.

Cuenta las facturas diferentes entre los casos activos. Es menor que `Casos` porque una factura puede tener varios casos.

### Parte B: crear `Monto`

Mismos pasos, con esta fórmula:

```dax
Monto = CALCULATE ( SUM ( fact_caso_devolucion[monto] ), fact_caso_devolucion[es_activo] = TRUE () )
```

Suma el importe de los casos activos.

### Parte C: formato de las medidas

El formato se configura una vez en la medida y se aplica en todos los visuales.

1. En el panel **Data**, haz clic sobre el **nombre** de la medida `Casos` (no en la casilla).
2. Haz clic en la pestaña **Measure tools**.
3. En la sección **Formatting**: en **Format** elige **Whole number** y pulsa el botón **`,`** (separador de miles).
4. Repite con `Facturas distintas`.
5. Selecciona `Monto`. En **Format** elige **Decimal number**, pulsa **`,`** y en la caja de decimales escribe `2`. Opcional: **Currency** con el símbolo de soles.

### Parte D: probar

1. Haz clic en la tabla del lienzo que muestra `Casos`.
2. En el panel **Data**, marca `Facturas distintas` y `Monto`. Se agregan como columnas.

| Medida | Valor esperado (2026/12/01) |
|---|---|
| `Casos` | 20,977 |
| `Facturas distintas` | 19,619 |
| `Monto` | 45,275,062.68 |

Resultado: coincide.

### Si algo falla

- **El formato no cambia.** La medida debe estar seleccionada en el panel **Data** antes de ir a **Measure tools**. Con el visual seleccionado, esa pestaña no aparece.
- **`Monto` es un poco mayor.** Falta el filtro `es_activo`.

## Paso 7: medidas de cumplimiento (`Completadas`, `Pendientes`, `% Cumplimiento`)

Una medida puede usar otra medida, escrita entre corchetes (por ejemplo `[Casos]`). Así no se repite el filtro `es_activo`. Este paso también prueba la relación con `dim_estado_flujo`.

Para cada medida: clic en `_Medidas` en el panel **Data**, **Home** → **New measure**, borrar `Measure =`, pegar la fórmula y **Enter**.

### `Completadas`

```dax
Completadas = CALCULATE ( [Casos], fact_caso_devolucion[es_completado] = TRUE () )
```

Casos activos en un estado final.

### `Pendientes`

```dax
Pendientes = CALCULATE ( [Casos], dim_estado_flujo[segmento] IN { "Pendiente", "En curso" } )
```

Casos activos cuyo estado actual está en el segmento "Pendiente" o "En curso". El filtro viaja desde `dim_estado_flujo` a `fact_caso_devolucion` por la relación `current_state_id` → `id_estado`.

### `% Cumplimiento`

```dax
% Cumplimiento = DIVIDE ( [Completadas], [Casos] )
```

`DIVIDE` devuelve vacío en vez de error si el total es cero.

### Formato

- `Completadas` y `Pendientes`: **Measure tools** → **Whole number** y botón **`,`**.
- `% Cumplimiento`: **Measure tools** → **Format** → **Percentage**, 1 decimal.

### Probar

Agrega las tres medidas a la tabla del lienzo.

| Medida | Valor esperado (2026/12/01) |
|---|---|
| `Completadas` | 2,574 |
| `Pendientes` | 473 |
| `% Cumplimiento` | 12.3% |

Resultado: coincide.

### Si algo falla

- **`Pendientes` da 20,977.** La relación `fact_caso_devolucion[current_state_id]` → `dim_estado_flujo[id_estado]` no existe o está inactiva.
- **`Pendientes` da vacío o 0.** Revisa los textos `"Pendiente"` y `"En curso"`.
- **`% Cumplimiento` muestra 0.12.** Falta el formato **Percentage**.

## Paso 8: medidas de adherencia (`Base adherencia`, `Gestionadas`, `% Adherencia`)

La adherencia operativa (1.11) mide qué parte de los casos que llegaron **dentro de fecha** ya se está trabajando (estado **En curso** o **Completada**). Los casos fuera de fecha no cuentan. La capa trae dos columnas para esto:

- `es_base_adherencia`: el caso está dentro de fecha (denominador).
- `es_gestionado`: el estado actual es En curso o Completada.

Para cada medida: clic en `_Medidas`, **Home** → **New measure**, borrar `Measure =`, pegar la fórmula y **Enter**.

```dax
Base adherencia = CALCULATE ( [Casos], fact_caso_devolucion[es_base_adherencia] = TRUE () )
```

```dax
Gestionadas = CALCULATE ( [Base adherencia], fact_caso_devolucion[es_gestionado] = TRUE () )
```

`Gestionadas` usa `[Base adherencia]` (no `[Casos]`) para heredar el filtro "dentro de fecha".

```dax
% Adherencia = DIVIDE ( [Gestionadas], [Base adherencia] )
```

### Formato

- `Base adherencia` y `Gestionadas`: **Whole number** y **`,`**.
- `% Adherencia`: **Percentage**, 1 decimal.

### Probar

| Medida | Valor esperado (2026/12/01) |
|---|---|
| `Base adherencia` | 15,886 |
| `Gestionadas` | 2,526 |
| `% Adherencia` | 15.9% |

Resultado: coincide.

La adherencia de 60.8% de `DISENO.md` era solo del tipo Administrativo y de la data del 19 de noviembre. Esta medida junta administrativo y médico. Para ver un solo tipo se filtra por `dim_tipo_devolucion`, sin cambiar la fórmula.

### Si algo falla

- **`Gestionadas` mayor que `Base adherencia`.** La fórmula usa `[Casos]` en lugar de `[Base adherencia]`.
- **`% Adherencia` muestra 0.16.** Falta el formato **Percentage**.

## Paso 9: medidas de duración (`Días promedio de gestión`, `Mediana de gestión`)

Miden los días desde que la carta llega al portal hasta que el caso se completa (2.3 y 2.7). La columna `dias_gestion` ya trae el cálculo, con decimales (2.5 = dos días y medio), y solo tiene valor en los casos completados.

- El **promedio** se mueve mucho con pocos casos muy largos.
- La **mediana** es el valor del medio (la mitad tardó menos, la otra mitad más) y representa mejor el caso típico.

Para cada medida: clic en `_Medidas`, **Home** → **New measure**, borrar `Measure =`, pegar la fórmula y **Enter**.

```dax
Días promedio de gestión = CALCULATE ( AVERAGE ( fact_caso_devolucion[dias_gestion] ), fact_caso_devolucion[es_activo] = TRUE (), NOT ISBLANK ( fact_caso_devolucion[ts_completado] ) )
```

```dax
Mediana de gestión = CALCULATE ( MEDIAN ( fact_caso_devolucion[dias_gestion] ), fact_caso_devolucion[es_activo] = TRUE (), NOT ISBLANK ( fact_caso_devolucion[ts_completado] ) )
```

Estas medidas no usan `[Casos]` porque promedian una columna en vez de contar filas. Por eso se repite el filtro `es_activo`.

### Formato

Las dos: **Decimal number**, 2 decimales.

### Probar

| Medida | Valor esperado (2026/12/01) |
|---|---|
| `Días promedio de gestión` | 6.75 |
| `Mediana de gestión` | 3.88 |

Resultado: coincide.

### Si algo falla

- **Error en `NOT ISBLANK`.** Revisa los paréntesis o copia la fórmula completa de nuevo.
- **Ves 7 y 4.** El formato tiene 0 decimales.
- **Muestra 0 o vacío.** `dias_gestion` debe ser **Decimal number** (**Table view** → columna → **Column tools** → **Data type**).

## Paso 10: medidas de cartas (`Cartas`, `Cartas con error`)

Estas medidas usan **otra tabla de hechos**, `fact_carta` (una fila por carta recibida en el portal, indicadores 1.12 y 1.13). Las medidas de cartas y las de casos **no se filtran entre sí**: un slicer de `dim_estado_flujo` cambia `[Casos]` pero no `[Cartas]`. Solo las dimensiones compartidas (aseguradora, canal y fecha) filtran las dos.

Para cada medida: clic en `_Medidas`, **Home** → **New measure**, borrar `Measure =`, pegar la fórmula y **Enter**.

```dax
Cartas = COUNTROWS ( fact_carta )
```

Cuenta todas las cartas, activas o no (definición de 1.12 en `DISENO.md`).

```dax
Cartas con error = CALCULATE ( COUNTROWS ( fact_carta ), fact_carta[es_error] = TRUE () )
```

Cartas con `process_status` = ERROR.

### Formato

Las dos: **Whole number** y **`,`**.

### Probar

En una **tabla nueva** del lienzo (clic en zona vacía, **Visualizations** → **Table**), marca `Cartas` y `Cartas con error`. Se separan de las medidas de casos.

| Medida | Valor esperado (2026/12/01) |
|---|---|
| `Cartas` | 9,960 |
| `Cartas con error` | 779 |

Resultado: coincide.

### Si algo falla

- **No encuentra `es_error`.** Revisa que la columna exista en `fact_carta`.
- **`Cartas con error` da 9,960.** Falta `= TRUE ()` en el filtro.

## Paso 11: medidas de facturas con error (1.14 y 1.15)

Usan la tabla `fact_factura_draft`. Tres ideas para entenderla:

1. **Draft.** Al llegar una carta, el portal lee sus facturas. Cada lectura es un draft que termina en ERROR o SUCCESS. Una factura puede tener varios drafts en la misma carta, así que la tabla tiene **una fila por carta y número de factura** (`clave_draft`).
2. **Factura con error.** Fila con `solo_error = TRUE`: al menos un ERROR y ningún SUCCESS.
3. **Únicas.** Un mismo número puede venir en varias cartas. `es_primera_aparicion_numero` marca solo la primera aparición de cada número, para contar cada factura una vez.

Para cada medida: clic en `_Medidas`, **Home** → **New measure**, borrar `Measure =`, pegar la fórmula y **Enter**.

```dax
Facturas con error (únicas) = CALCULATE ( COUNTROWS ( fact_factura_draft ), fact_factura_draft[solo_error] = TRUE (), fact_factura_draft[es_primera_aparicion_numero] = TRUE () )
```

```dax
Facturas con error sin número = CALCULATE ( COUNTROWS ( fact_factura_draft ), fact_factura_draft[solo_error] = TRUE (), fact_factura_draft[sin_numero_factura] = TRUE () )
```

Errores en los que no se pudo leer el número de factura (1.14 pide mostrarlos aparte).

```dax
Importe facturas con error = CALCULATE ( SUM ( fact_factura_draft[monto] ), fact_factura_draft[solo_error] = TRUE (), fact_factura_draft[es_primera_aparicion_numero] = TRUE (), fact_factura_draft[existe_en_invoices] = TRUE () )
```

El importe solo se conoce si la factura existe en `invoices` (regla de 1.15).

```dax
Facturas con error sin importe = CALCULATE ( COUNTROWS ( fact_factura_draft ), fact_factura_draft[solo_error] = TRUE (), fact_factura_draft[es_primera_aparicion_numero] = TRUE (), fact_factura_draft[tiene_importe] = FALSE () )
```

Facturas con error sin importe calculable. 1.15 pide mantenerlas visibles. El filtro es `= FALSE ()`.

### Formato

- Las tres que cuentan: **Whole number** y **`,`**.
- `Importe facturas con error`: **Decimal number**, **`,`** y 2 decimales.

### Probar

Agrega las cuatro medidas a la tabla de cartas del paso 10.

| Medida | Valor esperado (2026/12/01) |
|---|---|
| `Facturas con error (únicas)` | 6,922 |
| `Facturas con error sin número` | 54 |
| `Importe facturas con error` | 13,769,327.63 |
| `Facturas con error sin importe` | 1,735 |

Resultado: coincide.

### Si algo falla

- **Un nombre de columna da error.** Revisa que existan en `fact_factura_draft`: `solo_error`, `es_primera_aparicion_numero`, `sin_numero_factura`, `existe_en_invoices`, `tiene_importe`.
- **`Facturas con error (únicas)` da un número mayor.** Falta el filtro `es_primera_aparicion_numero`.
- **`Facturas con error sin importe` da vacío.** El final debe decir `= FALSE ()`.

## Paso 12: medidas de ejecutivos (3.1)

Usan la tabla `fact_caso_evento`: **una fila por cada cambio de estado de un caso** (qué caso, de qué estado a cuál, qué usuario y cuándo).

1. **Asignación** (`es_asignacion`): evento que lleva el caso a un estado Pendiente; el caso queda en manos de un ejecutivo.
2. **Reasignación** (`es_reasignacion`): asignación que no es la primera del caso.
3. **Asignación vigente** (`es_asignacion_vigente`): la última asignación del caso. Si el caso se completó, se atribuye solo a ese ejecutivo.
4. **`segmento_caso`**: copia del segmento actual del caso. Por eso esta tabla no necesita relación con `fact_caso_devolucion`.

En esta tabla el filtro de casos activos se llama `es_activo_caso`.

Para cada medida: clic en `_Medidas`, **Home** → **New measure**, borrar `Measure =`, pegar la fórmula y **Enter**.

```dax
Asignaciones = CALCULATE ( COUNTROWS ( fact_caso_evento ), fact_caso_evento[es_asignacion] = TRUE (), fact_caso_evento[es_activo_caso] = TRUE () )
```

```dax
Reasignaciones = CALCULATE ( [Asignaciones], fact_caso_evento[es_reasignacion] = TRUE () )
```

```dax
Completadas del ejecutivo = CALCULATE ( [Asignaciones], fact_caso_evento[es_asignacion_vigente] = TRUE (), fact_caso_evento[segmento_caso] = "Completada" )
```

```dax
% Productividad = DIVIDE ( [Completadas del ejecutivo], [Asignaciones] )
```

```dax
Usuarios sin match = CALCULATE ( DISTINCTCOUNT ( fact_caso_evento[user_name_norm] ), fact_caso_evento[usuario_sin_match] = TRUE () )
```

`Usuarios sin match` es un control de calidad: usuarios del historial que no existen en la tabla de usuarios (caso conocido: `bhuaman`).

### Formato

- `Asignaciones`, `Reasignaciones`, `Completadas del ejecutivo`, `Usuarios sin match`: **Whole number** y **`,`**.
- `% Productividad`: **Percentage**, 1 decimal.

### Probar

En una **tabla nueva** del lienzo:

| Medida | Valor esperado (2026/12/01) |
|---|---|
| `Asignaciones` | 3,270 |
| `Reasignaciones` | 38 |
| `Completadas del ejecutivo` | 2,574 |
| `% Productividad` | 78.7% |
| `Usuarios sin match` | 1 |

Resultado: coincide. Con esta data, `Completadas del ejecutivo` coincide sin filtros con `Completadas` del paso 7. Los dos números se separan al filtrar por ejecutivo.

### Si algo falla

- **`Completadas del ejecutivo` da 0 o vacío.** Revisa `"Completada"` (singular, mayúscula inicial).
- **`Asignaciones` da 8,482.** Es el total de filas: faltan los filtros `es_asignacion` y `es_activo_caso`.

## Paso 13: medidas en carpetas y ocultar la columna `x`

Las carpetas (**Display folder**) solo ordenan el panel **Data**; no cambian ningún cálculo.

### Crear carpetas

1. **Model view** → panel **Data** → expandir `_Medidas`.
2. Seleccionar las medidas del grupo (clic en la primera, **Ctrl** + clic en las demás).
3. En el panel **Properties**, caja **Display folder**, escribir el nombre de la carpeta y **Enter**.

| Carpeta | Medidas |
|---|---|
| `1. Casos` | `Casos`, `Facturas distintas`, `Monto` |
| `2. Gestión` | `Completadas`, `Pendientes`, `% Cumplimiento`, `Base adherencia`, `Gestionadas`, `% Adherencia`, `Días promedio de gestión`, `Mediana de gestión` |
| `3. Cartas y errores` | `Cartas`, `Cartas con error`, `Facturas con error (únicas)`, `Facturas con error sin número`, `Importe facturas con error`, `Facturas con error sin importe` |
| `4. Ejecutivos` | `Asignaciones`, `Reasignaciones`, `Completadas del ejecutivo`, `% Productividad`, `Usuarios sin match` |

El número al inicio mantiene el orden de las carpetas.

### Ocultar `x`

En **Model view**, clic derecho sobre la columna `x` de `_Medidas` → **Hide in report view**. Con solo medidas visibles, la tabla toma un ícono de calculadora y sube en la lista (puede requerir guardar con **Ctrl + S**).

### Guardar

**Ctrl + S** al final de cada paso.

### Si algo falla

- **No se ve el panel Properties.** **Model view** → pestaña **View** → activar **Properties**.
- **No aparece Display folder.** Hay que seleccionar medidas, no la tabla.
- **La selección múltiple no funciona.** Hacerlo de a una medida, escribiendo exactamente el mismo nombre de carpeta.

## Paso 14: página de validación y página Resumen con tarjetas

### Página de validación

La primera página, con las tablas de prueba de los pasos 5 a 12, se mantiene como **Validación**. Sirve para comparar contra `VALORES_ESPERADOS.md` cada vez que se actualiza la data.

1. En las pestañas de páginas (parte inferior), doble clic sobre **Page 1**.
2. Escribir `Validación` y **Enter**.

### Página Resumen

1. Clic en el botón **+** junto a las pestañas. Doble clic en la pestaña nueva, escribir `Resumen` y **Enter**.
2. Arrastrar la pestaña `Resumen` a la izquierda de `Validación`.

### Tarjetas

1. En `Resumen`, clic en el lienzo vacío → **Visualizations** → **Card**.
2. Panel **Data** → `_Medidas` → `1. Casos` → marcar `Casos`. Ubicarla arriba a la izquierda (mover desde el borde, cambiar tamaño desde las esquinas).
3. Copiar la tarjeta (**Ctrl + C**, **Ctrl + V**) y moverla a la derecha.
4. En la copia: en la caja **Fields** de **Visualizations**, quitar `Casos` con la **X** y marcar `Facturas distintas`.
5. Repetir para `Monto`.

Para cambiar el texto que muestra la tarjeta: en la caja **Fields**, doble clic sobre la medida (o clic derecho → **Rename for this visual**). Solo cambia en ese visual.

En el resumen se deja la abreviatura (`21K`).

| Tarjeta | Valor esperado (2026/12/01) |
|---|---|
| `Casos` | 21K (20,977) |
| `Facturas distintas` | 20K (19,619) |
| `Monto` | 45M (45,275,062.68) |

### Si algo falla

- **Al marcar la medida se crea otro visual.** Primero seleccionar la tarjeta y después marcar la medida.

## Paso 15: gráfico de monto por aseguradora (1.2)

### Crear el gráfico

1. En `Resumen`, clic en una zona vacía bajo las tarjetas → **Visualizations** → **Clustered bar chart** (barras horizontales).
2. Arrastrar desde el panel **Data**:
   - `dim_aseguradora` → `aseguradora` a **Y-axis**.
   - `_Medidas` → `1. Casos` → `Monto` a **X-axis**.
3. Agrandar el gráfico desde las esquinas.

### Ordenar de mayor a menor

Tres puntos (**...**) del gráfico → **Sort axis** → **Monto**. Luego **...** → **Sort axis** → **Sort descending**.

### Tooltip

Arrastrar `Casos` a la caja **Tooltips** (en **Visualizations**, más abajo).

### Etiquetas

Pincel (**Format visual**) → activar **Data labels**. Se dejó mostrando el **monto**.

Alternativa sin fórmula para ver porcentaje: flechita junto a `Monto` en **X-axis** → **Show value as** → **Percent of grand total** (convierte todo el gráfico a porcentaje).

### Resultado esperado (2026/12/01)

| Aseguradora | Monto | % del monto |
|---|---|---|
| Pacífico EPS | 19,936,366.20 | 44.0% |
| Pacífico Seguros y Reaseguros | 6,024,412.87 | 13.3% |
| Mapfre EPS | 5,183,358.64 | 11.4% |
| Rimac EPS | 4,576,916.59 | 10.1% |

Lista completa en `VALORES_ESPERADOS.md`. 11 de las 16 aseguradoras tienen casos; Sedapal y Servicios Industriales de la Marina no tienen importe y no muestran barra.

### Si algo falla

- **Todas las barras miden 45M.** Revisar la relación `fact_caso_devolucion[id_insurance_company]` → `dim_aseguradora[id_insurance_company]`.
- **Aparece "(Blank)".** Hay casos con una aseguradora que no está en `dim_aseguradora`.
- **El gráfico es vertical.** Se eligió **Clustered column chart**; cambiar a **Clustered bar chart**.

## Paso 16: gráfico de monto por sede (1.9)

El modelo tiene dos tablas de sedes:

- `dim_sede`: las **7 sedes** del portal. La usa el indicador 1.9 y este gráfico.
- `dim_sede_omni`: las **12 sedes de OMNI** (y "(sin dato)"). Es para el filtro 0.2.

### Copiar el gráfico de aseguradoras

1. Seleccionar el gráfico de aseguradoras, **Ctrl + C**, **Ctrl + V** y mover la copia a la derecha.
2. En la caja **Y-axis** de la copia, quitar `aseguradora` con la **X** y arrastrar `dim_sede` → `sede`.
3. Revisar el orden: **...** → **Sort axis** → **Monto** y **Sort descending**.

### Títulos

Pincel → pestaña **General** → **Title** → **Text**:

- Gráfico de sedes: `Monto por sede`.
- Gráfico de aseguradoras: `Monto por aseguradora`.

### Resultado esperado (2026/12/01)

| Sede | Casos (tooltip) | Monto |
|---|---|---|
| Delgado | 9,887 | 21,639,246.44 |
| Vallesur | 6,773 | 9,256,793.08 |
| GSP Trujillo | 1,551 | 5,437,798.67 |
| Miraflores | 826 | 4,799,038.15 |
| Oncocenter | 550 | 2,103,391.84 |
| Bellavista | 1,229 | 1,944,324.21 |
| Servimedicos | 161 | 94,470.29 |

Resultado: coincide.

### Si algo falla

- **Aparecen 12 o 13 sedes.** Se usó `dim_sede_omni`; cambiar a `dim_sede`.
- **Todas las barras miden 45M.** Revisar la relación `fact_caso_devolucion[id_site]` → `dim_sede[id_site]`.
- **No aparece Title.** Está en la pestaña **General** del pincel, o buscar `title` en **Search**.

## Paso 17: gráfico por mes (1.7 y 1.8)

Gráfico combinado: **monto en columnas** (eje izquierdo) y **casos en línea** (eje derecho). Dos ejes porque el monto está en millones y los casos en miles. El mes es el de **llegada de la carta al portal** (`fecha_devolucion`, relación activa con `dim_fecha`).

### Crear el gráfico

1. En `Resumen`, clic en una zona vacía → **Visualizations** → **Line and clustered column chart**.
2. Arrastrar:
   - `dim_fecha` → `anio_mes` a **X-axis**.
   - `Monto` a **Column y-axis**.
   - `Casos` a **Line y-axis**.

### Orden cronológico

**...** → **Sort axis** → **anio_mes**. Luego **...** → **Sort axis** → **Sort ascending**.

### Título

Pincel → **General** → **Title** → `Monto y casos por mes de llegada de la carta`.

### Facturas distintas (pendiente con el cliente)

1.7 habla de "facturas devueltas". Se puede agregar `Facturas distintas` a **Line y-axis** como segunda línea. **No se agregó**: queda casi encima de la línea de casos. Pendiente consultar al cliente si prefiere ver facturas o casos.

### Resultado esperado (2026/12/01)

| Mes | Casos | Monto |
|---|---|---|
| 2026-02 | 1,264 | 2,565,331.24 |
| 2026-03 | 1,912 | 4,736,071.85 |
| 2026-04 | 1,664 | 3,613,076.70 |
| 2026-05 | 1,419 | 2,856,486.23 |
| 2026-06 | 590 | 1,237,468.91 |
| 2026-07 | 306 | 678,838.07 |
| 2026-08 | 2,550 | 5,265,500.00 |
| 2026-09 | 4,108 | 9,168,544.01 |
| 2026-10 | 3,760 | 7,741,810.49 |
| 2026-11 | 3,404 | 7,411,935.18 |

Resultado: coincide. Enero no tiene cartas y diciembre no tiene datos (corte el 1 de diciembre), por eso no aparecen.

### Si algo falla

- **Una sola columna con 45M.** Revisar que la relación `fact_caso_devolucion[fecha_devolucion]` → `dim_fecha[fecha]` esté activa.
- **Meses desordenados.** Repetir el orden.
- **El eje muestra Year, Quarter, Month, Day.** Se arrastró `fecha` en vez de `anio_mes`.
- **Línea de casos plana.** `Casos` debe estar en **Line y-axis** y `Monto` en **Column y-axis**.

## Paso 18: donas por tipo de devolución, tipo de atención y canal (1.4, 1.5 y 1.6)

Tres gráficos de dona con el reparto del monto y su porcentaje; los casos van en el tooltip.

### Primera dona: tipo de devolución

1. Clic en una zona vacía → **Visualizations** → **Donut chart**.
2. Arrastrar:
   - `dim_tipo_devolucion` → `tipo_devolucion` a **Legend**.
   - `Monto` a **Values**.
   - `Casos` a **Tooltips**.
3. Pincel → **Visual** → **Detail labels** → **Label contents** → **Category, percent of total** (o buscar `label contents` en **Search**).
4. Pincel → **General** → **Title** → `Monto por tipo de devolución`.

### Las otras dos

Copiar la dona (**Ctrl + C**, **Ctrl + V**), cambiar el campo de **Legend** y el título:

| Dona | Legend | Título |
|---|---|---|
| 2 | `dim_tipo_atencion` → `tipo_atencion` | `Monto por tipo de atención` |
| 3 | `dim_canal` → `canal_origen` | `Monto por canal de origen` |

### Resultado esperado (2026/12/01)

| Dona | Categoría | % del monto | Casos |
|---|---|---|---|
| Tipo de devolución | Médico | 75.1% | 15,836 |
| | Administrativo | 24.9% | 5,141 |
| Tipo de atención | HOSP | 51.9% | 1,759 |
| | CEX | 28.3% | 12,787 |
| | URG | 19.8% | 6,394 |
| Canal | Correo | 83.6% | 16,819 |
| | Carga manual | 16.4% | 4,158 |

Resultado: coincide. "(sin dato)" en tipo de atención tiene 37 casos sin importe y no aparece en la dona.

### Si algo falla

- **Un solo color.** Revisar la relación de la dimensión (`id_reason_type`, `tipo_atencion` o `codigo_canal`).
- **Etiquetas con monto en vez de %.** Revisar **Label contents**.
- **Aparecen "MAIL" y "DRIVE".** Se usó `codigo_canal`; cambiar a `canal_origen`.

## Paso 19: primeros slicers (0.7, 0.1, 0.2 y 0.3)

Un slicer es un visual que filtra. A diferencia de Qlik, solo filtra lo que está conectado por relaciones.

| Filtro | Indicador | Campo | Estilo |
|---|---|---|---|
| Fecha de llegada de la carta | 0.7 | `dim_fecha` → `fecha` | Between |
| Aseguradora | 0.1 | `dim_aseguradora` → `aseguradora` | Dropdown |
| Sede | 0.2 | `dim_sede_omni` → `sede_omni` (12 sedes de OMNI) | Dropdown |
| Tipo de devolución | 0.3 | `dim_tipo_devolucion` → `tipo_devolucion` | Dropdown |

### Slicer de fechas

1. Clic en una zona vacía → **Visualizations** → **Slicer**.
2. Arrastrar `dim_fecha` → `fecha` a **Field**. Debe verse con dos cajas de fecha y una barra (estilo **Between**).
3. Si aparece una jerarquía (Year, Quarter, Month, Day): flechita junto a `fecha` en **Field** → elegir **fecha** en vez de **Date Hierarchy**. Luego pincel → **Visual** → **Slicer settings** → **Options** → **Style** → **Between**.

### Slicers desplegables

1. Clic en una zona vacía → **Slicer** → arrastrar `dim_aseguradora` → `aseguradora` a **Field**.
2. Pincel → **Visual** → **Slicer settings** → **Options** → **Style** → **Dropdown**.
3. **Slicer settings** → **Selection**: permitir selección múltiple (**Multi-select with CTRL** o desactivar **Single select**) y activar **Show "Select all" option**.
4. Para los demás: copiar este slicer (**Ctrl + C**, **Ctrl + V**) y cambiar el campo en **Field**.

### Títulos

Pincel → **Visual** → **Slicer header** → **Title text**: `Fecha de llegada de la carta`, `Aseguradora`, `Sede`, `Tipo de devolución`.

### Pruebas (2026/12/01)

| Selección | `Casos` esperado |
|---|---|
| Fecha del 01/09/2026 al 30/09/2026 | 4,108 |
| Aseguradora = Pacífico EPS | 10,718 |
| Tipo de devolución = Administrativo | 5,141 |

Resultado: coincide. Volver cada slicer a **All** (o al rango completo) después de probar.

### Si algo falla

- **Un valor elegido no cambia nada.** Revisar la relación de esa dimensión.
- **En sede aparece "(sin dato)".** Es correcto: facturas sin sede en OMNI.
- **No aparece Style.** Buscar `style` en **Search**. Si la versión ofrece varios tipos de slicer, usar el que se llama solo **Slicer**.
- **La fecha no se acepta al escribir.** Usar la barra o el ícono de calendario.

## Paso 20: el resto de los slicers (0.4, 0.5, 0.6, 0.8, 0.9, 0.12, 0.14 y 0.15)

Mismo método del paso 19: copiar un slicer desplegable (**Ctrl + C**, **Ctrl + V**), cambiar el campo en **Field** y el título en pincel → **Visual** → **Slicer header** → **Title text**.

| Filtro | Indicador | Tabla → campo |
|---|---|---|
| Tipo de atención | 0.4 | `dim_tipo_atencion` → `tipo_atencion` |
| Canal de origen | 0.5 | `dim_canal` → `canal_origen` |
| Estado de facturación | 0.6 | `dim_estado_flujo` → `estado_negocio` |
| Estado SAP | 0.8 | `dim_estado_sap` → `estado_sap` |
| Observación | 0.9 | `dim_observacion` → `observacion` |
| Fecha de recepción de devolución | 0.12 | `fact_caso_devolucion` → `rango_antiguedad_carta` |
| Fecha de apertura | 0.14 | `fact_caso_devolucion` → `rango_antiguedad_apertura` |
| Importe reclamado | 0.15 | `fact_caso_devolucion` → `rango_importe` |

Quedan para pasos propios: **0.10 Control de fecha** (paso 21, necesita una columna con etiqueta) y **0.11 Buscador** (página de detalle).

### Rangos

Las antigüedades se calculan contra la **fecha de corte** (2026-12-01), no contra la fecha de hoy.

- **0.12** `rango_antiguedad_carta`: `<= 30 días`, `> 30 días`.
- **0.14** `rango_antiguedad_apertura`: `<= 180 días`, `> 180 días`, `(sin fecha)`. En HOSP usa la fecha de alta.
- **0.15** `rango_importe`: 9 rangos del negocio y `(sin monto)`, ordenados por la letra inicial.

### Pruebas (2026/12/01)

| Selección | `Casos` esperado |
|---|---|
| Tipo de atención = CEX | 12,787 |
| Canal de origen = Correo | 16,819 |

Resultado: coincide. Para los demás, comprobar que `Casos` baja al elegir un valor. Volver cada slicer a **All**.

### Ubicación (pendiente)

Por ahora los slicers quedaron donde cabían. Opciones para el paso de diseño: una franja de filtros desplegables, o un panel que se abre y cierra con un botón (bookmarks).

### Si algo falla

- **No aparece un rango.** Se ocultó por error; en **Model view**, clic derecho → **Unhide**.
- **Estado SAP muestra `(vacío)`.** Es correcto: facturas sin estado SAP.
- **Estado de facturación no filtra.** Revisar la relación `current_state_id` → `dim_estado_flujo[id_estado]`.
- **Rangos desordenados.** Tres puntos del slicer → **Sort ascending**.

## Paso 21: slicer de Control de fecha (0.10) con columna calculada

`fuera_de_fecha` es verdadero/falso. Para mostrar textos legibles se crea una **columna calculada** (columna nueva calculada fila por fila al cargar los datos, como un campo del script de carga de Qlik). Las columnas calculadas sirven para filtrar y agrupar; las medidas, para los números de los visuales.

**Esta columna no viene de Glue.** Si se rehace el dashboard, hay que crearla de nuevo.

### Crear la columna

1. **Table view** → panel **Data** → clic en `fact_caso_devolucion`.
2. **Table tools** → **New column**.
3. Borrar `Column =`, pegar y **Enter**:

```dax
Control de fecha =
SWITCH (
    TRUE (),
    ISBLANK ( fact_caso_devolucion[fuera_de_fecha] ), "(sin dato)",
    fact_caso_devolucion[fuera_de_fecha], "Fuera de fecha",
    "Dentro de fecha"
)
```

`SWITCH ( TRUE (), ...)` revisa las condiciones en orden y usa la primera que se cumple.

### Crear el slicer

En `Resumen`, copiar un slicer desplegable, poner `fact_caso_devolucion` → `Control de fecha` en **Field** y el título `Control de fecha`.

### Pruebas (2026/12/01)

| Selección | `Casos` esperado |
|---|---|
| Dentro de fecha | 15,886 (igual a `Base adherencia`) |
| Fuera de fecha | 5,091 |

Resultado: coincide. No aparece la opción `(sin dato)`.

### Si algo falla

- **Error en la fórmula.** Pegar la fórmula completa, con los paréntesis finales.
- **La columna quedó en otra tabla.** Borrarla (clic derecho → **Delete from model**) y repetir con `fact_caso_devolucion` seleccionada.
- **Solo aparece "Dentro de fecha".** `fuera_de_fecha` debe ser **True/False** (**Column tools** → **Data type**).

## Paso 22: matriz de total de devoluciones por segmento (1.1)

Una **Matrix** es como una tabla pivote de Qlik: filas expandibles y subtotales automáticos.

### Crear la matriz

1. Clic en una zona vacía → **Visualizations** → **Matrix**.
2. **Rows**: `dim_estado_flujo` → `segmento` y, debajo, `dim_tipo_devolucion` → `tipo_devolucion`.
3. **Values**, en este orden: `Casos`, `Casos`, `Facturas distintas`, `Monto`, `Monto`.
4. En la **segunda** `Casos` y la **segunda** `Monto`: flechita → **Show value as** → **Percent of grand total**.
5. Renombrar en **Values** (doble clic o **Rename for this visual**): `Casos`, `% casos`, `Facturas`, `Monto`, `% monto`.
6. Si los segmentos no salen en orden del flujo: **...** → **Sort by** → **segmento** → **Sort ascending**.
7. Expandir por tipo: ícono de **flecha doble hacia abajo** sobre la matriz, o activar pincel → **Visual** → **Row headers** → **+/- icons**.
8. Título: `Total de devoluciones por segmento`.

### Resultado esperado (2026/12/01, sin expandir)

| Segmento | Casos | % casos | Facturas | Monto | % monto |
|---|---|---|---|---|---|
| Sin asignar | 17,930 | 85.5% | 16,905 | 40,038,939.70 | 88.4% |
| Pendiente | 453 | 2.2% | 453 | 884,052.68 | 2.0% |
| En curso | 20 | 0.1% | 20 | 26,394.02 | 0.1% |
| Completada | 2,574 | 12.3% | 2,535 | 4,325,676.28 | 9.6% |
| **Total** | **20,977** | 100% | **19,619** | **45,275,062.68** | 100% |

Resultado: coincide. Desglose por tipo en `VALORES_ESPERADOS.md` (hoy no hay casos médicos completados). La suma de facturas por segmento supera el total porque una factura puede tener casos en distintos segmentos.

### Si algo falla

- **Todas las filas muestran 20,977.** Revisar la relación `current_state_id` → `dim_estado_flujo[id_estado]`.
- **Porcentajes en 100%.** Se eligió **Percent of row total**; cambiar a **Percent of grand total**.
- **No aparece Total.** Pincel → **Visual** → **Row subtotals** → **On**.
- **El tipo aparece como columna.** Moverlo de **Columns** a **Rows**.

## Paso 23: ranking de aseguradoras (1.10)

El `.sql` y `.csv` originales de 1.10 piden `ranking_monto`, `ranking_casos`, `aseguradora`, `casos` y `monto`. La posición se calcula con `RANKX`.

### Medidas (carpeta `1. Casos`, formato **Whole number**)

```dax
Ranking por monto =
IF (
    ISINSCOPE ( dim_aseguradora[aseguradora] ) && NOT ISBLANK ( [Casos] ),
    RANKX ( ALLSELECTED ( dim_aseguradora[aseguradora] ), [Monto], , DESC, DENSE )
)
```

```dax
Ranking por casos =
IF (
    ISINSCOPE ( dim_aseguradora[aseguradora] ) && NOT ISBLANK ( [Casos] ),
    RANKX ( ALLSELECTED ( dim_aseguradora[aseguradora] ), [Casos], , DESC, DENSE )
)
```

- `RANKX ( ALLSELECTED (...), [Monto], , DESC, DENSE )`: posición contra las aseguradoras seleccionadas en los slicers; el mayor es 1; los empates comparten puesto sin saltar números. Las dos comas seguidas son un parámetro opcional vacío.
- `ISINSCOPE`: no calcula ranking en la fila Total.
- `NOT ISBLANK ( [Casos] )`: oculta las 5 aseguradoras sin casos.

### Tabla

1. Zona vacía → **Visualizations** → **Table**.
2. **Columns**, en orden: `Ranking por monto`, `dim_aseguradora` → `aseguradora`, `Monto`, `Monto` (**Show value as** → **Percent of grand total**, renombrar `% monto`), `Casos`, `Ranking por casos`.
3. Clic en el encabezado `Ranking por monto` hasta que empiece en 1.
4. Título: `Ranking de aseguradoras`.

### Resultado esperado (2026/12/01)

| Ranking por monto | Aseguradora | Monto | % monto | Casos | Ranking por casos |
|---|---|---|---|---|---|
| 1 | Pacífico EPS | 19,936,366.20 | 44.0% | 10,718 | 1 |
| 2 | Pacífico Seguros y Reaseguros | 6,024,412.87 | 13.3% | 2,957 | 3 |
| 3 | Mapfre EPS | 5,183,358.64 | 11.4% | 1,146 | 5 |
| 4 | Rimac EPS | 4,576,916.59 | 10.1% | 3,042 | 2 |
| 5 | Rimac Seguros | 4,406,611.33 | 9.7% | 838 | 6 |
| 6 | Sanitas Perú EPS | 2,417,767.65 | 5.3% | 1,609 | 4 |
| 7 | Mapfre Seguros | 2,143,612.29 | 4.7% | 537 | 7 |
| 8 | Interseguro | 478,215.77 | 1.1% | 82 | 8 |
| 9 | Chubb Seguros | 107,801.34 | 0.2% | 45 | 9 |
| 10 | Serv Agua Potab y Alcant de Lima-Sedapal | (vacío) | | 2 | 10 |
| 10 | Servicios Industriales de la Marina S.a | (vacío) | | 1 | 11 |

Resultado: coincide. El empate en el puesto 10 también aparece en el `.csv` original de 1.10.

Prueba: con una sola aseguradora elegida en el slicer, su ranking pasa a 1 (`ALLSELECTED` compara solo contra lo seleccionado).

### Si algo falla

- **Todas en 1.** Revisar que dentro de `ALLSELECTED` esté la columna `dim_aseguradora[aseguradora]`.
- **Aparecen 16 aseguradoras.** Falta `NOT ISBLANK ( [Casos] )`.
- **La fila Total muestra ranking.** Falta `ISINSCOPE`.

## Paso 24: estructura de la página Resumen

La página tenía demasiados visuales para 1280 × 720. Se evaluaron estas opciones:

- Visuales: **A** dividir en `Resumen` y `Resumen detalle`, o **B** una sola página más alta.
- Slicers: **A** franja de filtros a la izquierda, **B** panel con botón (bookmarks) o **C** panel nativo **Filters**.

### Decisión tomada

- **Slicers:** franja de filtros a la izquierda, con los slicers desplegables uno debajo de otro.
- **Visuales:** todo en la página `Resumen`. La matriz por segmento (1.1) y el ranking de aseguradoras (1.10) quedaron debajo de los gráficos de monto por aseguradora y por sede.

```
Página "Resumen"
┌───────────┬──────────────────────────────────────────────────┐
│ FILTROS   │ [Casos]   [Facturas]   [Monto]                   │
│           ├──────────────────────────────────────────────────┤
│ Fecha     │ Monto y casos por mes de llegada de la carta     │
│ Asegurad. ├────────────────┬────────────────┬────────────────┤
│ Sede      │ Dona tipo dev. │ Dona atención  │ Dona canal     │
│ Tipo dev. ├────────────────┴───────┬────────┴────────────────┤
│ Atención  │ Monto por aseguradora  │ Monto por sede          │
│ Canal     ├────────────────────────┴─────────────────────────┤
│ Estado    │ Total de devoluciones por segmento (matriz)      │
│ ...       ├──────────────────────────────────────────────────┤
│           │ Ranking de aseguradoras (tabla)                  │
└───────────┴──────────────────────────────────────────────────┘
```

**Pendiente:** revisar el diseño con el cliente.

## Paso 25: página Gestión, slicers sincronizados y tarjetas de KPI

**Sincronizar** slicers: la selección se mantiene al cambiar de página (como en Qlik).

### Crear la página

Botón **+** → doble clic en la pestaña → `Gestión`. Ubicarla entre `Resumen` y `Validación`.

### Copiar los slicers sincronizados

1. En `Resumen`, seleccionar todos los slicers (**Ctrl** + clic, o rectángulo con el mouse) y **Ctrl + C**.
2. En `Gestión`, **Ctrl + V**. En el mensaje **Sync visuals**, elegir **Sync**.

Sincronización manual: **View** → **Sync slicers**. Con cada slicer seleccionado, marcar la casilla de la **flecha circular** en las páginas que deben compartir la selección (la del **ojo** controla si se ve).

Prueba: tipo de devolución = Administrativo en `Gestión` → en `Resumen` el slicer muestra Administrativo y `Casos` = 5,141. Resultado: coincide.

### Tarjetas de KPI

Fila de tarjetas arriba (**Card**), con medidas de la carpeta `2. Gestión`:

| Tarjeta | Medida | Indicador | Valor esperado (2026/12/01) |
|---|---|---|---|
| 1 | `% Cumplimiento` | 2.2 | 12.3% |
| 2 | `% Adherencia` | 1.11 | 15.9% |
| 3 | `Días promedio de gestión` | 2.3 | 6.75 |
| 4 | `Mediana de gestión` | 2.3 | 3.88 |
| 5 | `Completadas` | 2.2 | 2,574 |
| 6 | `Pendientes` | 2.2 | 473 |

Resultado: coincide.

- **% Cumplimiento:** completadas sobre casos activos.
- **% Adherencia:** en curso o completadas sobre casos dentro de fecha.
- **Días promedio / mediana:** días desde la llegada de la carta hasta el cierre, solo completados.
- **Pendientes:** segmentos Pendiente y En curso (no incluye Sin asignar).

### Si algo falla

- **No aparece el mensaje de sincronización.** Usar **Sync slicers**.
- **Porcentaje como 0.12.** Revisar el formato **Percentage** de la medida.

## Paso 26: matriz de cumplimiento por tipo de devolución (2.2)

2.2 pide % de cumplimiento y la cantidad y monto de Completadas y Pendientes (Pendiente + En curso), por tipo. El `.csv` original tiene `tipo`, `total_devoluciones`, `completadas`, `pendientes` y `cumplimiento_pct`, con total.

### Medidas nuevas (carpeta `2. Gestión`, **Decimal number**, **`,`**, 2 decimales)

```dax
Monto completadas = CALCULATE ( [Monto], fact_caso_devolucion[es_completado] = TRUE () )
```

```dax
Monto pendientes = CALCULATE ( [Monto], dim_estado_flujo[segmento] IN { "Pendiente", "En curso" } )
```

### Matriz

1. En `Gestión`: zona vacía → **Matrix**.
2. **Rows**: `dim_tipo_devolucion` → `tipo_devolucion`.
3. **Values**: `Casos` (renombrar `Total devoluciones`), `Completadas`, `Pendientes`, `% Cumplimiento`, `Monto completadas`, `Monto pendientes`.
4. Título: `% Cumplimiento por tipo de devolución`.

### Resultado esperado (2026/12/01)

| Tipo | Total devoluciones | Completadas | Pendientes | % Cumplimiento | Monto completadas | Monto pendientes |
|---|---|---|---|---|---|---|
| Administrativo | 5,141 | 2,574 | 460 | 50.1% | 4,325,676.28 | 896,708.63 |
| Médico | 15,836 | (vacío) | 13 | (vacío) | (vacío) | 13,738.07 |
| **Total** | **20,977** | **2,574** | **473** | **12.3%** | **4,325,676.28** | **910,446.70** |

Resultado: coincide. Médico sale vacío (no 0) porque no hay casos médicos completados: en DAX, contar cero filas da vacío. El `.csv` original muestra 0. Pendiente con el cliente si prefiere ver 0.

### Si algo falla

- **Todas las filas iguales.** Revisar la relación `id_reason_type` → `dim_tipo_devolucion`.
- **`Monto pendientes` da el monto total.** Revisar los textos `"Pendiente"` y `"En curso"`.
- **No aparece Total.** Pincel → **Visual** → **Row subtotals** → **On**.

## Paso 27: matriz de devoluciones por rol (2.4)

2.4 pide volumen y monto por **rol** (Ejecutivo, Armador, Auditor médico) y etapa (Sin asignar, Pendiente, En curso, Completada). El `.csv` original tiene `rol`, `total`, `sin_asignar`, `pendientes`, `en_curso`, `completadas` y `monto_total`.

El rol sale del **estado actual** del caso (`dim_estado_flujo[rol]`): estados 1 a 4 Ejecutivo, 5 a 7 Armador, 8 Auditor médico. No necesita medidas nuevas.

### Matriz

1. En `Gestión`: zona vacía → **Matrix**.
2. **Rows**: `dim_estado_flujo` → `rol`. **Columns**: `dim_estado_flujo` → `segmento`. **Values**: `Casos` y `Monto`.
3. Título: `Devoluciones por rol y etapa`.

Se dejaron casos y monto en la **misma matriz** (cada etapa con dos sub-columnas). **Pendiente:** confirmar con el cliente si prefiere el monto en una matriz aparte.

Los segmentos siguen el orden del paso 2. Los roles salen en orden alfabético (no hay columna de orden para el rol).

### Resultado esperado (2026/12/01)

| Rol | Sin asignar | Pendiente | En curso | Completada | Total casos | Monto total |
|---|---|---|---|---|---|---|
| Armador | 9,596 | 6 | 7 | | 9,609 | 21,822,460.00 |
| Auditor médico | 2 | | | | 2 | 5,146.97 |
| Ejecutivo | 8,332 | 447 | 13 | 2,574 | 11,366 | 23,447,455.71 |
| **Total** | **17,930** | **453** | **20** | **2,574** | **20,977** | **45,275,062.68** |

Resultado: coincide. Montos por etapa en `VALORES_ESPERADOS.md`.

**Pendiente de confirmar con el negocio:** Ejecutivo tiene 8,332 casos sin asignar, pero solo 2,107 administrativos están sin asignar. Unos 6,200 casos **médicos** están en el estado 1 (`ADMIN_PENDING_ASSIGNMENT`, del Ejecutivo). Con la data anterior pasaba lo mismo (el `.csv` original muestra 8,237).

### Si algo falla

- **Aparecen nombres de estado.** Se usó `estado_portal` o `estado_negocio`; cambiar a `segmento`.
- **No aparece la columna Total.** Pincel → **Visual** → **Column subtotals** → **On**.


## Paso 28: duración promedio por mes, últimos 6 meses (2.7)

El `.sql` original agrupaba por **mes de cierre**. `DISENO.md` usa el **mes de llegada de la carta** para todos los ejes (decisión del negocio en 0.7 y 2.7). Se siguió el diseño. **Pendiente** con el cliente (ver tabla de pendientes, #6).

### Gráfico

1. En `Gestión`: zona vacía → **Line chart**.
2. **X-axis**: `dim_fecha` → `anio_mes`. **Y-axis**: `Días promedio de gestión` y `Mediana de gestión`.
3. **...** → **Sort axis** → **anio_mes** → **Sort ascending**.
4. Título: `Duración promedio por mes de llegada (últimos 6 meses)`.

### Filtro del visual: últimos 6 meses

Un **filtro del visual** afecta solo a ese gráfico y el usuario no lo ve.

1. Con el gráfico seleccionado, panel **Filters** → sección **Filters on this visual**.
2. Arrastrar `dim_fecha` → `meses_desde_corte` a **Add data fields here**.
3. **Filter type** → **Advanced filtering** → **is less than or equal to** → `6` → **Apply filter**.

`meses_desde_corte`: meses entre cada fecha y el mes de la fecha de corte (diciembre 2026 = 0, noviembre = 1... junio = 6). `<= 6` reproduce la ventana del `.sql` original de 2.7. La ventana se mueve sola al actualizar la data.

### Resultado esperado (2026/12/01)

| Mes | Días promedio | Mediana |
|---|---|---|
| 2026-08 | 13.48 | 6.70 |
| 2026-09 | 8.56 | 5.87 |
| 2026-10 | 4.98 | 3.61 |
| 2026-11 | 2.48 | 1.99 |

Resultado: coincide. Junio y julio no tienen casos completados.

**Comentario para el cliente:** la duración baja mes a mes, pero no implica que el equipo sea más rápido. Por mes de llegada, los meses recientes solo incluyen los casos ya cerrados, que son los más rápidos; los lentos siguen abiertos. Por mes de cierre no existe ese sesgo. Para agregar esa vista, `DISENO.md` propone una columna `fecha_completado` con relación inactiva a `dim_fecha`.

### Si algo falla

- **No aparece `meses_desde_corte`.** Revisar que esté visible en `dim_fecha`.
- **Un solo punto.** El eje debe tener `anio_mes`.
- **El filtro quedó en Filters on this page.** Quitarlo con la **X** y ponerlo en **Filters on this visual**.

## Paso 29: evolución de casos abiertos (2.8)

Un caso estaba abierto al cierre de un mes si **ya había llegado** (`ts_devolucion` antes del día 1 del mes siguiente) y **no estaba completado** (`ts_completado` vacío o posterior). Un caso que sigue abierto cuenta en todos los meses desde su llegada, así que la medida ignora el filtro de `dim_fecha`.

**Corrección a `DISENO.md`:** la fórmula original de `DISENO.md` usaba `FILTER ( ALL ( fact_caso_devolucion ), ...)`. En DAX, `ALL` sobre la tabla de hechos también borra los filtros de sus dimensiones, y los slicers no afectarían el gráfico. Se usa una versión que solo quita el filtro de fecha. `DISENO.md` (sección 5.1) ya quedó corregido con esta versión.

### Medidas (carpeta `2. Gestión`, **Whole number**, **`,`**)

```dax
Casos abiertos =
VAR Corte = EOMONTH ( MAX ( dim_fecha[fecha] ), 0 ) + 1
RETURN
    CALCULATE (
        [Casos],
        REMOVEFILTERS ( dim_fecha ),
        NOT ISBLANK ( fact_caso_devolucion[ts_devolucion] ) && fact_caso_devolucion[ts_devolucion] < Corte,
        ISBLANK ( fact_caso_devolucion[ts_completado] ) || fact_caso_devolucion[ts_completado] >= Corte
    )
```

- `Corte`: día siguiente al último día del mes del eje (`EOMONTH` + 1).
- `REMOVEFILTERS ( dim_fecha )`: cuenta también los casos que llegaron en meses anteriores.
- `NOT ISBLANK`: en DAX un vacío comparado con una fecha vale 0, y "0 < fecha" da verdadero.

El segmento es el que tenía el caso **a esa fecha** (lógica del `.sql` original de 2.8):

```dax
Abiertos en curso =
VAR Corte = EOMONTH ( MAX ( dim_fecha[fecha] ), 0 ) + 1
RETURN
    CALCULATE (
        [Casos abiertos],
        NOT ISBLANK ( fact_caso_devolucion[ts_inicio] ) && fact_caso_devolucion[ts_inicio] < Corte
    )
```

```dax
Abiertos pendientes =
VAR Corte = EOMONTH ( MAX ( dim_fecha[fecha] ), 0 ) + 1
RETURN
    CALCULATE (
        [Casos abiertos],
        ISBLANK ( fact_caso_devolucion[ts_inicio] ) || fact_caso_devolucion[ts_inicio] >= Corte,
        NOT ISBLANK ( fact_caso_devolucion[ts_asignado] ) && fact_caso_devolucion[ts_asignado] < Corte
    )
```

```dax
Abiertos sin asignar = [Casos abiertos] - [Abiertos en curso] - [Abiertos pendientes]
```

### Gráfico

1. En `Gestión`: zona vacía → **Stacked column chart**.
2. **X-axis**: `dim_fecha` → `anio_mes`. **Y-axis**: `Abiertos sin asignar`, `Abiertos pendientes`, `Abiertos en curso`. **Tooltips**: `Casos abiertos`.
3. **...** → **Sort axis** → **anio_mes** → **Sort ascending**.
4. Filtro del visual: `meses_desde_corte` **is less than or equal to** `5` (mes actual y 5 anteriores, como el `.sql` original de 2.8; ver pendiente #7).
5. Título: `Evolución de casos abiertos (últimos 6 meses)`.

### Resultado esperado (2026/12/01)

| Mes | Casos abiertos | Sin asignar | Pendiente | En curso |
|---|---|---|---|---|
| 2026-07 | 7,155 | 7,155 | 0 | 0 |
| 2026-08 | 9,514 | 9,403 | 110 | 1 |
| 2026-09 | 12,827 | 12,355 | 452 | 20 |
| 2026-10 | 15,634 | 15,099 | 507 | 28 |
| 2026-11 | 18,402 | 17,745 | 619 | 38 |
| 2026-12 | 18,402 | 17,745 | 619 | 38 |

Resultado: coincide. Diciembre repite noviembre (data hasta el 1 de diciembre). Prueba: con tipo de devolución = Administrativo las columnas bajan mucho; si no cambian, la medida tiene el problema de `ALL`.

### Si algo falla

- **Solo febrero a noviembre y números chicos.** Falta `REMOVEFILTERS ( dim_fecha )`.
- **Diciembre no aparece.** Clic derecho sobre `anio_mes` en **X-axis** → **Show items with no data**.
- **Error "CALCULATE has been used in a True/False expression".** Revisar comas entre condiciones y `&&` / `||` dentro de cada una.

## Paso 30: adherencia por mes y por tipo (1.11)

El `.sql` original pide adherencia de **administrativos y médicos**, **general y por tipo**, agrupada **por semanas y meses**, sin los casos fuera de fecha.

### Matriz

1. En `Gestión`: zona vacía → **Matrix**.
2. **Rows**: `dim_fecha` → `anio_mes` y debajo `dim_fecha` → `semana_iso`. **Columns**: `dim_tipo_devolucion` → `tipo_devolucion`. **Values**: `Base adherencia` (renombrar `Dentro de fecha`), `Gestionadas` (renombrar `Gestionadas en portal`), `% Adherencia`.
3. Título: `Adherencia operativa por mes y tipo`.

La columna Total es la adherencia general. Las flechas sobre la matriz abren cada mes en semanas. `semana_iso` es el número de semana del año: una semana que cruza dos meses se parte en dos filas.

Se probó un gráfico de línea con `% Adherencia` por mes y `tipo_devolucion` en **Legend**, y **se eliminó**: queda solo la matriz. (La línea solo dibuja los meses con gestionadas: administrativo de agosto a noviembre, médico septiembre y octubre.)

### Resultado esperado (2026/12/01)

| Mes | Adm. dentro de fecha | Adm. gestionadas | % adm. | % méd. | % total |
|---|---|---|---|---|---|
| 2026-08 | 466 | 364 | 78.1% | (vacío) | 17.5% |
| 2026-09 | 909 | 704 | 77.4% | 0.2% | 19.9% |
| 2026-10 | 1,039 | 907 | 87.3% | 0.0% | 27.8% |
| 2026-11 | 734 | 544 | 74.1% | (vacío) | 21.8% |
| **Total** | **4,003** | **2,519** | **62.9%** | **0.1%** | **15.9%** |

Resultado: coincide. Tabla completa en `VALORES_ESPERADOS.md`. De febrero a julio no hay gestionadas y los porcentajes salen vacíos (pendiente #3).

Para el cliente: la adherencia administrativa por mes es parecida a la del `.csv` original con la data anterior (77.9%, 77.3%, 87.1%, 63.7%). La médica es casi 0% (7 de 11,883) y baja la general a 15.9%.

### Si algo falla

- **El Total no coincide con la tarjeta.** Revisar que la matriz no tenga filtros de visual.
- **No aparecen semanas.** `semana_iso` debe estar en **Rows**, debajo de `anio_mes`.

## Paso 31: página Ejecutivos y matriz por ejecutivo (3.1)

3.1 pide por ejecutivo: asignadas, pendientes, en curso y completadas con su monto, **% Productividad** (completadas / asignadas), **% Avance** ((en curso + completadas) / asignadas), una marca de **reasignados** (un caso reasignado cuenta una vez por asignación) y visibilizar usuarios sin match como `bhuaman`.

No comparar con el `.csv` original de 3.1: ese query no filtraba `partition_3` y sus números están multiplicados. Usar `VALORES_ESPERADOS.md`.

### Slicers de esta página

`fact_caso_evento` solo se relaciona con `dim_fecha`, `dim_usuario` y `dim_estado_flujo`. Aseguradora, sede, tipo, canal, etc. **no filtran** esta página, y estado de facturación filtraría por el estado destino del evento. Va **solo el slicer de fecha**, sincronizado.

1. Botón **+** → página `Ejecutivos`, después de `Gestión`.
2. Copiar solo el slicer de fecha desde `Resumen` y pegarlo con **Sync**.

### Medidas nuevas (carpeta `4. Ejecutivos`)

```dax
Monto asignadas = CALCULATE ( SUM ( fact_caso_evento[monto] ), fact_caso_evento[es_asignacion] = TRUE (), fact_caso_evento[es_activo_caso] = TRUE () )
```

```dax
Pendientes del ejecutivo = CALCULATE ( [Asignaciones], fact_caso_evento[es_asignacion_vigente] = TRUE (), fact_caso_evento[segmento_caso] = "Pendiente" )
```

```dax
Monto pendientes del ejecutivo = CALCULATE ( [Monto asignadas], fact_caso_evento[es_asignacion_vigente] = TRUE (), fact_caso_evento[segmento_caso] = "Pendiente" )
```

```dax
En curso del ejecutivo = CALCULATE ( [Asignaciones], fact_caso_evento[es_asignacion_vigente] = TRUE (), fact_caso_evento[segmento_caso] = "En curso" )
```

```dax
Monto en curso del ejecutivo = CALCULATE ( [Monto asignadas], fact_caso_evento[es_asignacion_vigente] = TRUE (), fact_caso_evento[segmento_caso] = "En curso" )
```

```dax
Monto completadas del ejecutivo = CALCULATE ( [Monto asignadas], fact_caso_evento[es_asignacion_vigente] = TRUE (), fact_caso_evento[segmento_caso] = "Completada" )
```

```dax
% Avance = DIVIDE ( [En curso del ejecutivo] + [Completadas del ejecutivo], [Asignaciones] )
```

El estado actual del caso se atribuye **solo a la última asignación** (`es_asignacion_vigente`).

Formato: conteos **Whole number** y **`,`**; montos **Decimal number**, **`,`**, 2 decimales; `% Avance` **Percentage**, 1 decimal.

### Matriz

1. Zona vacía → **Matrix**.
2. **Rows**: `fact_caso_evento` → `user_name_norm` (no `dim_usuario`: así `bhuaman` aparece con su nombre y no como "(Blank)").
3. **Values**, renombrados: `Asignaciones` (`Asignadas`), `Monto asignadas` (`Monto asig.`), `Pendientes del ejecutivo` (`Pendientes`), `Monto pendientes del ejecutivo` (`Monto pend.`), `En curso del ejecutivo` (`En curso`), `Monto en curso del ejecutivo` (`Monto en curso`), `Completadas del ejecutivo` (`Completadas`), `Monto completadas del ejecutivo` (`Monto compl.`), `% Productividad`, `% Avance`, `Reasignaciones`.
4. Ordenar por `Asignadas` de mayor a menor.
5. Título: `Devoluciones por ejecutivo`.

Opcional: agregar `Usuarios sin match` al final; solo `bhuaman` muestra 1.

### Resultado esperado (2026/12/01)

| Usuario | Asignadas | Pendientes | En curso | Completadas | % Productividad | % Avance | Reasignaciones |
|---|---|---|---|---|---|---|---|
| jcumpa | 403 | 20 | 7 | 352 | 87.3% | 89.1% | 1 |
| ext_fquispeh | 395 | 48 | | 320 | 81.0% | 81.0% | 2 |
| ext_epablo | 335 | 58 | 1 | 269 | 80.3% | 80.6% | 3 |
| amendozao | 305 | 64 | 2 | 227 | 74.4% | 75.1% | 3 |
| bhuaman | 2 | 1 | | 1 | 50.0% | 50.0% | |
| **Total** | **3,270** | **453** | **20** | **2,574** | **78.7%** | **79.3%** | **38** |

Resultado: coincide. Monto asignadas total 5,573,950.29. Tabla completa (27 usuarios) en `VALORES_ESPERADOS.md`. Los totales de Pendientes, En curso y Completadas coinciden con la matriz por segmento del paso 22.

Para el cliente: `ext_rzarate` tiene 27 de las 38 reasignaciones.

### Si algo falla

- **Fila "(Blank)".** Se usó `dim_usuario[user_name_norm]`; cambiar a `fact_caso_evento[user_name_norm]`.
- **Pendientes total mayor a 453.** Falta `es_asignacion_vigente`.
- **Monto asignado de 45M.** Se usó `[Monto]` en vez de `[Monto asignadas]`.

## Paso 32: devoluciones por perfil del usuario (3.2)

3.2 pide el **rol de cada ejecutivo** y poder filtrar por él. Roles previstos: administrativos (Ejecutivo, Tramador, Resp. Envío) y médicos (Armador, Auditor médico, Ejecutivo, Tramador, Resp. Envío). **Tramador y Responsable de Envío llegan en 2027.**

El rol sale de `dim_usuario[perfil_principal]` (un usuario puede tener varios perfiles; la capa elige uno principal). Es distinto del rol del paso 27: allí es el rol del **estado** del caso, aquí el perfil del **usuario** asignado. Explicarlo al cliente, porque los dos se llaman "rol".

Hoy casi todas las asignaciones son de usuarios **Ejecutivo** (25 usuarios, 3,267 de 3,270). Existen 1 Armador y 1 Auditor médico sin asignaciones: en el piloto los casos médicos también los gestionan usuarios Ejecutivo (`PLAN.md`).

### Medida (carpeta `4. Ejecutivos`, **Whole number**)

```dax
Ejecutivos con asignaciones = CALCULATE ( DISTINCTCOUNT ( fact_caso_evento[user_name_norm] ), fact_caso_evento[es_asignacion] = TRUE (), fact_caso_evento[es_activo_caso] = TRUE () )
```

### Slicer de perfil (solo en `Ejecutivos`)

Slicer desplegable con `dim_usuario` → `perfil_principal`, título `Perfil del usuario`. No se copia a otras páginas.

Prueba: perfil = Ejecutivo → desaparecen `bhuaman` (sin match) y `kmendezg` (Supervisor) de la matriz del paso 31 y las asignadas bajan a 3,267. Resultado: coincide.

### Matriz por perfil

1. Zona vacía → **Matrix**.
2. **Rows**: `dim_usuario` → `perfil_principal` (opcional: debajo `fact_caso_evento` → `user_name_norm`).
3. **Values**: `Ejecutivos con asignaciones` (`Usuarios`), `Asignaciones` (`Asignadas`), `Completadas del ejecutivo` (`Completadas`), `% Productividad`.
4. Título: `Devoluciones por perfil del usuario`.

### Resultado esperado (2026/12/01)

| Perfil | Usuarios | Asignadas | Completadas | % Productividad |
|---|---|---|---|---|
| (Blank) | 1 | 2 | 1 | 50.0% |
| Ejecutivo | 25 | 3,267 | 2,572 | 78.7% |
| Supervisor | 1 | 1 | 1 | 100.0% |
| **Total** | **27** | **3,270** | **2,574** | **78.7%** |

Resultado: coincide. (Blank) es `bhuaman`, que no existe en la tabla de usuarios; desaparece cuando se corrija en el portal.

### Si algo falla

- **Todas las filas con 3,270.** Revisar la relación `fact_caso_evento[id_usuario]` → `dim_usuario[id_usuario]`.
- **Aparecen perfiles sin números.** Revisar que no esté activo **Show items with no data**.

## Paso 33: página Calidad de cartas, slicers, medidas y tarjetas (1.12 a 1.17)

Única página con **tres tablas de hechos**:

| Indicador | Qué mide | Tabla |
|---|---|---|
| 1.12 | Cartas recibidas y activas | `fact_carta` |
| 1.13 | Cartas con error por tipo | `fact_carta` |
| 1.14 | Facturas con errores | `fact_factura_draft` |
| 1.15 | Importe de facturas con error | `fact_factura_draft` |
| 1.16 | Cartas en SUCCESS y las que generaron casos | `fact_carta` |
| 1.17 | Facturas con datos de OMNI e importe | `fact_caso_devolucion` |

### Slicers

| Slicer | Cartas | Facturas con error | Facturas procesadas |
|---|---|---|---|
| Fecha de llegada de la carta | Sí | Sí | Sí |
| Aseguradora | Sí | Sí | Sí |
| Canal de origen | Sí | **No** | Sí |

Solo **fecha** y **aseguradora** (filtran todo de forma pareja), copiados desde `Resumen` con **Sync**. El canal se muestra como columna (paso 34). "(Blank)" en aseguradora son cartas sin aseguradora identificada.

### Página

Botón **+** → `Calidad de cartas`, después de `Ejecutivos`.

### Medidas nuevas (carpeta `3. Cartas y errores`)

```dax
Cartas activas = CALCULATE ( [Cartas], fact_carta[es_activa] = TRUE () )
```

```dax
Cartas procesadas = CALCULATE ( [Cartas], fact_carta[es_exitosa] = TRUE () )
```

```dax
Cartas procesadas con casos = CALCULATE ( [Cartas], fact_carta[es_exitosa] = TRUE (), fact_carta[tiene_casos] = TRUE () )
```

```dax
Facturas procesadas = CALCULATE ( DISTINCTCOUNT ( fact_caso_devolucion[id_invoice] ), fact_caso_devolucion[tiene_datos_omni] = TRUE () )
```

```dax
Importe facturas procesadas =
CALCULATE (
    SUMX ( VALUES ( fact_caso_devolucion[id_invoice] ), CALCULATE ( MAX ( fact_caso_devolucion[monto] ) ) ),
    fact_caso_devolucion[tiene_datos_omni] = TRUE ()
)
```

- `Facturas procesadas` **no** filtra `es_activo`: el `.sql` original de 1.17 cuenta todas las facturas.
- `Importe facturas procesadas` toma el importe **una vez por factura** (`SUMX` sobre `VALUES ( id_invoice )` con `MAX`); `Monto` lo repetiría por cada caso.

Formato: conteos **Whole number** y **`,`**; importe **Decimal number**, **`,`**, 2 decimales.

### Tarjetas

| Fila | Medida | Valor esperado (2026/12/01) |
|---|---|---|
| Cartas | `Cartas` | 9,960 |
| | `Cartas activas` | 9,237 |
| | `Cartas procesadas` | 9,181 |
| | `Cartas procesadas con casos` | 9,056 |
| | `Cartas con error` | 779 |
| Facturas | `Facturas procesadas` | 19,827 |
| | `Importe facturas procesadas` | 42,672,436.30 |
| | `Facturas con error (únicas)` | 6,922 |
| | `Importe facturas con error` | 13,769,327.63 |
| | `Facturas con error sin importe` | 1,735 |

Resultado: coincide. Comprobación: `Cartas procesadas` + `Cartas con error` = 9,960 = `Cartas`.

### Si algo falla

- **`Facturas procesadas` menor a lo esperado.** Se agregó el filtro `es_activo`.
- **`Importe facturas procesadas` mayor a 42.67M.** Se usó `SUM` en vez de `SUMX ( VALUES ...)`.
- **Aseguradora no filtra las cartas.** Revisar la relación `fact_carta[id_insurance_company]` → `dim_aseguradora`.

## Paso 34: detalle por canal, por tipo de error y facturas sin número

### Matriz de cartas por canal (1.12 y 1.16)

**Matrix** → **Rows**: `dim_canal` → `canal_origen`. **Values**: `Cartas`, `Cartas activas` (`Activas`), `Cartas procesadas` (`Procesadas`), `Cartas procesadas con casos` (`Procesadas con casos`), `Cartas con error` (`Con error`). Título: `Cartas por canal de origen`.

| Canal | Cartas | Activas | Procesadas | Procesadas con casos | Con error |
|---|---|---|---|---|---|
| Correo | 5,717 | 5,241 | 5,185 | 5,134 | 532 |
| Carga manual | 4,243 | 3,996 | 3,996 | 3,922 | 247 |
| **Total** | **9,960** | **9,237** | **9,181** | **9,056** | **779** |

### Cartas con error por tipo (1.13)

**Clustered bar chart** → **Y-axis**: `fact_carta` → `tipo_error`. **X-axis**: `Cartas con error`. **Data labels** → **On**. Orden descendente por `Cartas con error`. Título: `Cartas con error por tipo`.

| Tipo de error | Cartas |
|---|---|
| BEDROCK_INVOICES_LOW_CONFIDENCE | 589 |
| BEDROCK_MAX_LIMIT_PAGES | 188 |
| BEDROCK_EMPTY_LETTER | 2 |

Lectura de los nombres (**pendiente** confirmar con el equipo del portal, #8): LOW_CONFIDENCE = la IA (Bedrock) leyó la carta con poca confianza en las facturas detectadas; MAX_LIMIT_PAGES = la carta supera el máximo de páginas; EMPTY_LETTER = carta vacía o sin contenido legible.

Si aparece una barra "(Blank)" con unas 9,000 cartas, en **X-axis** quedó `Cartas` en vez de `Cartas con error`.

### Tarjeta de facturas con error sin número (1.14)

Copiar una tarjeta de facturas con error y cambiar la medida por `Facturas con error sin número`. Valor esperado: **54**.

| Tarjeta | Valor esperado (2026/12/01) |
|---|---|
| Facturas con error (únicas) | 6,922 |
| Facturas con error sin número | 54 |
| Importe facturas con error | 13,769,327.63 |
| Facturas con error sin importe | 1,735 |

Resultado: coincide.

Para el cliente: de las 6,922 facturas con error, 1,735 no existen en `invoices` y no tienen importe, así que los 13.77M corresponden solo a las que sí lo tienen (regla de 1.15). Los 54 son errores donde no se pudo leer el número de factura.

### Si algo falla

- **Aparecen MAIL y DRIVE.** Cambiar `codigo_canal` por `canal_origen`.
- **Tarjeta sin número vacía.** Revisar el filtro `sin_numero_factura = TRUE ()` (paso 11).

## Paso 35: indicador 2.1 y buscador 0.11

### 2.1 Total devoluciones (página Gestión)

2.1 usa las mismas medidas que 1.1 (`DISENO.md`); el `.sql` original es solo un comentario. Se copió la matriz `Total de devoluciones por segmento` del paso 22 desde `Resumen` a `Gestión` (**Ctrl + C**, **Ctrl + V**). Totales esperados: 20,977 casos y 45,275,062.68.

### 0.11 Buscador por factura o encounter (página Detalle)

1. Botón **+** → página `Detalle`, después de `Calidad de cartas`.
2. Copiar todos los slicers de `Resumen` y pegarlos con **Sync** (la página usa `fact_caso_devolucion`, así que todos aplican).
3. Slicer de búsqueda: `fact_caso_devolucion` → `invoice_number_normalized`, estilo **Vertical list**, **...** → **Search** (o pincel → **Slicer settings** → **Options** → **Search**). Título `Buscar por número de factura`.
4. Copia con `fact_caso_devolucion` → `omni_encounter`. Título `Buscar por encounter`.
5. **Los dos slicers de búsqueda no se sincronizan** con otras páginas (**View** → **Sync slicers**): si no, el dashboard completo quedaría filtrado a una factura.

### Tabla de detalle

**Table** → **Columns**, en orden:

| Columna | Tabla → campo |
|---|---|
| Número de factura | `fact_caso_devolucion` → `invoice_number_normalized` |
| Encounter | `fact_caso_devolucion` → `omni_encounter` |
| Fecha de llegada | `dim_fecha` → `fecha` |
| Aseguradora | `dim_aseguradora` → `aseguradora` |
| Sede | `dim_sede_omni` → `sede_omni` |
| Tipo | `dim_tipo_devolucion` → `tipo_devolucion` |
| Estado | `dim_estado_flujo` → `estado_negocio` |
| Observación | `dim_observacion` → `observacion` |
| Control de fecha | `fact_caso_devolucion` → `Control de fecha` |
| Días de gestión | `fact_caso_devolucion` → `dias_gestion` (**Don't summarize**) |
| Casos | `Casos` |
| Monto | `Monto` |

Título: `Detalle de casos`. La medida `Casos` filtra los activos y muestra cuántos casos tiene cada fila.

### Pruebas (2026/12/01)

| Búsqueda | Encounter | Casos | Monto |
|---|---|---|---|
| `01-0F770-0673251` | 29353655 | 2 | 6,898.80 |
| `01-0F770-0522607` | 27111013 | 1 | 44.80 |

Resultado: coincide. La primera factura tiene importe 3,449.40, pero `Monto` suma por caso y la repite (regla del diseño). Limpiar la selección con el ícono de borrador (**Clear selections**).

### Si algo falla

- **La tabla tarda sin filtros.** Muestra unos 21,000 casos; es normal.
- **Buscar en Detalle filtra Resumen.** Quitar la sincronización de los slicers de búsqueda.
- **"Sum of dias_gestion".** Cambiar a **Don't summarize**.

## Estado al paso 35

Los 38 indicadores en alcance están construidos y validados contra la partición 2026/12/01 (1.3 quedó fuera por decisión del negocio). Páginas: `Resumen`, `Gestión`, `Ejecutivos`, `Calidad de cartas`, `Detalle` y `Validación`.

## Paso 36: indicador de fecha de los datos

Se usa la **fecha de corte** (`fact_caso_devolucion[fecha_corte]`): la fecha de la partición que procesó Glue. Todas las filas tienen el mismo valor.

### Medida

```dax
Fecha de corte = CALCULATE ( MAX ( fact_caso_devolucion[fecha_corte] ), REMOVEFILTERS () )
```

`REMOVEFILTERS ()` sin argumentos ignora todos los slicers, para que la fecha no quede vacía si una selección no tiene casos. Formato de fecha `dd/mm/yyyy`.

Alternativa en texto (no se usó):

```dax
Texto fecha de corte = "Datos al " & FORMAT ( [Fecha de corte], "dd/mm/yyyy" )
```

### Tarjeta

**Card** pequeña con `Fecha de corte`, renombrada "Fecha de corte de los datos" (**Rename for this visual**), en una esquina de `Resumen`. Copiada (**Ctrl + C**, **Ctrl + V**) a las demás páginas.

Valor esperado (2026/12/01): **01/12/2026**. Resultado: coincide.

### Fecha de corte y fecha de refresco

| Fecha | Qué significa | De dónde sale |
|---|---|---|
| **Fecha de corte** (la usada) | Hasta qué día llegan los datos | Partición de Glue (`fecha_corte`) |
| Fecha de refresco | Cuándo Power BI recargó los datos desde Athena | Power BI Service, al publicar |

Pueden diferir: si Glue no corre pero Power BI se refresca, cambia la fecha de refresco y no los datos. Si el cliente quiere también la de refresco, se agrega con una tabla en Power Query al publicar.
