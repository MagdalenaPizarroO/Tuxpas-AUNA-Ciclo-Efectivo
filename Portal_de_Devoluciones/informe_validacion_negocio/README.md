# Informe de validación de datos para negocio

Consultas para Athena que devuelven los totales del Portal de devoluciones en productivo, para que el negocio los compare con lo que ve en el portal.

- **Partición:** `2026 / 11 / 27 / run_06`. Fecha de corte: `2026-11-27`.
- **Lógica:** la misma de la capa analítica (`capa_analitica/dim` y `capa_analitica/fact`), embebida como CTEs. Cada archivo corre completo y solo, sin crear tablas.
- **Montos:** en soles, campo `omni_amount`, como `DECIMAL(18,2)`. Así el CSV de Athena sale con números normales y no en notación científica.
- **Fecha de los meses:** llegada de la carta al portal (`return_letters.created_at`).

## Archivos

| Archivo | Qué devuelve | Base |
|---|---|---|
| `00_resumen_general.sql` | Una fila por cifra clave: casos, facturas, montos, cartas y facturas con error | Todas las tablas |
| `01_devoluciones_por_agrupacion.sql` | Casos, facturas y montos por tipo (administrativo y médico), estado, sede, sede OMNI, aseguradora, tipo de atención, canal, observación, estado SAP, control de fecha, rango de importe y mes | Casos activos |
| `02_cartas_por_agrupacion.sql` | Cartas por canal, estado de procesamiento, tipo de error, aseguradora y mes | Todas las cartas |
| `03_facturas_con_error_por_agrupacion.sql` | Facturas con error por situación (con o sin importe, sin número), aseguradora, sede, tipo y mes | Registros solo con estado ERROR |

Los archivos 01, 02 y 03 vienen en formato largo: una fila por agrupación y valor. En Excel basta filtrar la columna `agrupacion` para ver cada corte, o usar una tabla dinámica.

## Qué tener en cuenta al validar

1. **Casos activos:** los totales de casos y montos excluyen los casos desactivados por usuario. El archivo 00 muestra cuántos son.
2. **Monto por caso o por factura:** una factura puede tener más de un caso (por ejemplo, un reingreso). La columna `monto` suma por caso, como lo mostrará el tablero. `monto_facturas_distintas` cuenta cada factura una sola vez y es la que se debe comparar contra SAP u OMNI.
3. **Sede y Sede OMNI:** "Sede" son las 7 sedes del portal. "Sede OMNI" son las 12 sedes de `invoices.omni_head_quarter`, que es la lista del filtro del tablero.
4. **Aseguradora de las cartas:** sale de la plantilla de lectura de la carta. Las cartas sin plantilla aparecen como "(sin dato)".
5. **Facturas con error:** el importe solo existe para las facturas que cruzan con `invoices`. Las demás se muestran con su cantidad y sin importe.
6. **Rango de importe:** el límite superior es inclusivo. Por ejemplo, una factura de S/ 250 cae en "hasta 250".
7. **Valores "(sin dato)":** registros sin ese atributo en el origen. Se muestran para que el total cuadre.

## Cómo generarlas de nuevo

Se generaron a partir de los `.sql` de `capa_analitica/`, cambiando solo los valores de partición y la fecha de corte. Si cambia la capa o la partición, hay que regenerarlas (o buscar y reemplazar `partition_2 = '27'` y `DATE '2026-11-27'`).
