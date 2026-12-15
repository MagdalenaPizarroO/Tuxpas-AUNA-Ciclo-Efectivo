# Relaciones en Power BI

Guía para crear las relaciones en la vista Modelo. Basada en `DISENO.md` (secciones 2 y 4), con tres ajustes para evitar caminos ambiguos en Power BI.

## Reglas generales

- Todas son de **varios a uno** (`*:1`), del hecho a la dimensión.
- Dirección del filtro: **única** (de la dimensión al hecho). No usar bidireccional.
- Una **activa** se dibuja con línea continua. Una **inactiva**, con línea punteada.
- Marcar `dim_fecha` como tabla de fechas (columna `fecha`).
- Cada visual debe usar medidas de un solo hecho.

## Diagrama

```mermaid
erDiagram
  dim_estado_flujo ||--o{ fact_caso_devolucion : "id_estado = current_state_id"
  dim_tipo_devolucion ||--o{ fact_caso_devolucion : "id_reason_type"
  dim_aseguradora ||--o{ fact_caso_devolucion : "id_insurance_company"
  dim_sede ||--o{ fact_caso_devolucion : "id_site"
  dim_sede_omni ||--o{ fact_caso_devolucion : "id_sede_omni"
  dim_usuario ||--o{ fact_caso_devolucion : "id_usuario = id_usuario_asignado"
  dim_canal ||--o{ fact_caso_devolucion : "codigo_canal"
  dim_observacion ||--o{ fact_caso_devolucion : "codigo_observacion"
  dim_tipo_atencion ||--o{ fact_caso_devolucion : "tipo_atencion"
  dim_estado_sap ||--o{ fact_caso_devolucion : "estado_sap"
  dim_fecha ||--o{ fact_caso_devolucion : "fecha = fecha_devolucion"

  dim_estado_flujo ||--o{ fact_caso_evento : "id_estado = to_state_id"
  dim_usuario ||--o{ fact_caso_evento : "id_usuario"
  dim_fecha ||--o{ fact_caso_evento : "fecha = fecha_devolucion"

  dim_canal ||--o{ fact_carta : "codigo_canal"
  dim_aseguradora ||--o{ fact_carta : "id_insurance_company"
  dim_fecha ||--o{ fact_carta : "fecha = fecha_devolucion"

  dim_sede ||--o{ fact_factura_draft : "id_site"
  dim_aseguradora ||--o{ fact_factura_draft : "id_insurance_company"
  dim_tipo_devolucion ||--o{ fact_factura_draft : "id_reason_type"
  dim_fecha ||--o{ fact_factura_draft : "fecha = fecha_devolucion"
```

## Relaciones activas (crear)

### `fact_caso_devolucion`

| Columna del hecho | Dimensión | Columna de la dimensión |
|---|---|---|
| `current_state_id` | `dim_estado_flujo` | `id_estado` |
| `id_reason_type` | `dim_tipo_devolucion` | `id_reason_type` |
| `id_insurance_company` | `dim_aseguradora` | `id_insurance_company` |
| `id_site` | `dim_sede` | `id_site` |
| `id_sede_omni` | `dim_sede_omni` | `id_sede_omni` |
| `id_usuario_asignado` | `dim_usuario` | `id_usuario` |
| `codigo_canal` | `dim_canal` | `codigo_canal` |
| `codigo_observacion` | `dim_observacion` | `codigo_observacion` |
| `tipo_atencion` | `dim_tipo_atencion` | `tipo_atencion` |
| `estado_sap` | `dim_estado_sap` | `estado_sap` |
| `fecha_devolucion` | `dim_fecha` | `fecha` |

### `fact_caso_evento`

| Columna del hecho | Dimensión | Columna de la dimensión |
|---|---|---|
| `to_state_id` | `dim_estado_flujo` | `id_estado` |
| `id_usuario` | `dim_usuario` | `id_usuario` |
| `fecha_devolucion` | `dim_fecha` | `fecha` |

### `fact_carta`

| Columna del hecho | Dimensión | Columna de la dimensión |
|---|---|---|
| `codigo_canal` | `dim_canal` | `codigo_canal` |
| `id_insurance_company` | `dim_aseguradora` | `id_insurance_company` |
| `fecha_devolucion` | `dim_fecha` | `fecha` |

### `fact_factura_draft`

| Columna del hecho | Dimensión | Columna de la dimensión |
|---|---|---|
| `id_site` | `dim_sede` | `id_site` |
| `id_insurance_company` | `dim_aseguradora` | `id_insurance_company` |
| `id_reason_type` | `dim_tipo_devolucion` | `id_reason_type` |
| `fecha_devolucion` | `dim_fecha` | `fecha` |

## Relaciones inactivas (crear solo si las necesitas)

Se usan dentro de una medida con `USERELATIONSHIP`.

| Columna del hecho | Dimensión | Uso |
|---|---|---|
| `fact_caso_devolucion[fecha_caso]` | `dim_fecha[fecha]` | Analizar por fecha de creación del caso |
| `fact_caso_evento[fecha_evento]` | `dim_fecha[fecha]` | Analizar por fecha de la transición |
| `fact_caso_evento[from_state_id]` | `dim_estado_flujo[id_estado]` | Analizar por estado de origen |

Ejemplo:

```dax
Casos por fecha de caso =
CALCULATE ( [Casos], USERELATIONSHIP ( fact_caso_devolucion[fecha_caso], dim_fecha[fecha] ) )
```

## Relaciones que NO se crean

Se omiten para evitar caminos ambiguos.

| Relación | Motivo |
|---|---|
| `fact_caso_devolucion[id_return_letter]` → `fact_carta[id_carta]` | Crea un segundo camino entre ambos hechos y las dimensiones compartidas (`dim_canal`, `dim_aseguradora`, `dim_fecha`) |
| `fact_factura_draft[id_carta]` → `fact_carta[id_carta]` | `fact_factura_draft` ya llega a `dim_aseguradora` y `dim_fecha` por relación directa |
| `fact_caso_evento[id_caso]` → `fact_caso_devolucion[id_caso]` | `fact_caso_evento` trae las columnas del caso (`id_invoice`, `current_state_id`, `segmento_caso`, `monto`, `es_activo_caso`). El indicador 3.1 se calcula solo con esa tabla |

Si necesitas una de estas más adelante, créala como **inactiva** y actívala con `USERELATIONSHIP` dentro de la medida.

## Lista de verificación

1. Total de relaciones activas: 11 + 3 + 3 + 4 = **21**.
2. No hay líneas punteadas, salvo las inactivas que creaste a propósito.
3. Ninguna relación es bidireccional ni de varios a varios.
4. Sin filtros, `[Casos]` = 19,819.
5. Con un segmentador de `dim_aseguradora`, cambian los valores de `fact_caso_devolucion`, `fact_carta` y `fact_factura_draft`.
6. Con un segmentador de `dim_estado_flujo`, `[Cartas]` **no** cambia (es correcto: son hechos separados).
7. Con un segmentador de `dim_fecha`, cambian los cuatro hechos.
