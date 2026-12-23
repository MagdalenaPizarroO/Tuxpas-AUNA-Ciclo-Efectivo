"""fact_devolucion_fisico_digital: equivalente a la tabla calculada 4_BD_FISICO_DIGITAL del tablero PRD.

Une dos patas con las mismas columnas:
  - Digital: los casos activos del portal (invoice_cases, invoices, return_letters), desde la fecha de inicio del
    portal en producción. En el PRD esta pata sale de la tabla 2_Devo_Digitales (un Excel manual); se validó que el
    portal trae lo mismo (importe, aseguradora, sede y tipo de atención coinciden al 100%).
  - Físico: la hoja FISICO GENERAL del xlsx 1_Devo_Fisicas (stage).
Sobre la unión se calculan las columnas del PRD: Estado_enc, Estado_Cartera y Estatus (buscados en 5_CI_Devoluciones),
Observacion_Normalizada, Motivo_Homologado (diccionario de 54 reglas) y Garante - ok.

Grano: una fila por caso del portal (digital) o por fila de la hoja (físico). La clave KEY_ENCUENTRO no es única.

Diferencias frente al PRD, a propósito:
  - tipo_encuentro de las digitales sale de omni_attention_type (CEX, URG, HOSP traducidos). El PRD lo busca en
    data_encuentros_devo, que el cliente dejará de usar; coincide en el 100% de las filas donde el PRD lo trae.
  - tipo_encuentro y estado_sap de las físicas quedan en NULL: el PRD los toma de data_encuentros_devo.
  - Sin nombres de pacientes ni de usuarios.
"""

from __future__ import annotations

from datetime import date
from typing import Dict

from pyspark.sql import Column, DataFrame, Window
from pyspark.sql import functions as F

from .xlsx_staging import TABLA_CI, TABLA_DEVO_FISICAS

TABLA = "fact_devolucion_fisico_digital"
# Desde esta fecha el portal está en producción y el flujo administrativo habilita la gestión de los casos.
# Aplica solo a la pata del portal, igual que el tablero PRD.
FECHA_DESDE_PORTAL = date(2026, 8, 10)

COLUMNAS = (
    "key_encuentro",
    "encuentro",
    "factura",
    "tipo_registro",
    "sede",
    "sede_inst",
    "importe_con_igv",
    "garante",
    "garante_hom",
    "garante_ok",
    "fecha_devo_iafa",
    "fecha_recibido_iafa",
    "tipo_encuentro",
    "tipo_devolucion",
    "estatus_expediente",
    "estado_cartera",
    "estado_sap",
    "estado_enc",
    "observacion_detalle",
    "observacion_normalizada",
    "motivo_homologado",
    "id_caso",
    "fecha_devolucion",
    "fecha_corte",
)


def _nulo(tipo: str) -> Column:
    return F.lit(None).cast(tipo)


def clave_encuentro(factura: Column, encuentro: Column) -> Column:
    """Factura & "-" & Encuentro. En DAX un vacío se concatena como texto vacío."""
    return F.concat(F.coalesce(factura, F.lit("")), F.lit("-"), F.coalesce(encuentro, F.lit("")))


def garante_hom(nombre: Column, pacifico: str) -> Column:
    """Columna Garante del PRD: busca el nombre dentro del texto, en este orden; el resto es "Otros".

    El PRD busca "pacífico" con tilde en las digitales y "pacifico" sin tilde en las físicas; se replica.
    """
    n = F.lower(F.coalesce(nombre, F.lit("")))
    return (
        F.when(n.contains("mapfre"), F.lit("Mapfre"))
        .when(n.contains("la positiva"), F.lit("La Positiva"))
        .when(n.contains("rimac"), F.lit("Rimac"))
        .when(n.contains(pacifico), F.lit("Pacifico"))
        .when(n.contains("semefa"), F.lit("Semefa"))
        .when(n.contains("sanitas"), F.lit("Sanitas"))
        .otherwise(F.lit("Otros"))
    )


def garante_ok(nombre: Column) -> Column:
    """Columna "Garante - ok" del PRD: igual que garante_hom (sin tildes) y además agrupa a La Protectora.

    "sima" y "mef" buscan dentro del texto, así que pueden dar falsos positivos; se replica el PRD tal cual.
    """
    n = F.translate(F.lower(F.coalesce(nombre, F.lit(""))), "áéíóú", "aeiou")
    return (
        F.when(n.contains("mapfre"), F.lit("Mapfre"))
        .when(n.contains("la positiva"), F.lit("La Positiva"))
        .when(n.contains("rimac"), F.lit("Rimac"))
        .when(n.contains("pacifico"), F.lit("Pacifico"))
        .when(n.contains("semefa"), F.lit("Semefa"))
        .when(n.contains("sanitas"), F.lit("Sanitas"))
        .when(n.contains("sedapal"), F.lit("La Protectora"))
        .when(n.contains("serv agua potab"), F.lit("La Protectora"))
        .when(n.contains("sima"), F.lit("La Protectora"))
        .when(n.contains("servicios industriales de la marina"), F.lit("La Protectora"))
        .when(n.contains("petroperu"), F.lit("La Protectora"))
        .when(n.contains("mef"), F.lit("La Protectora"))
        .otherwise(F.lit("Otros"))
    )


def tipo_encuentro_desde_atencion(atencion: Column) -> Column:
    """CEX, URG y HOSP con los nombres que usa el PRD en tipo_episodio_desc."""
    return (
        F.when(atencion == F.lit("CEX"), F.lit("CONSULTAS EXTERNAS"))
        .when(atencion == F.lit("URG"), F.lit("EMERGENCIA"))
        .when(atencion == F.lit("HOSP"), F.lit("HOSPITALIZACION"))
        .otherwise(_nulo("string"))
    )


def sin_tildes_minuscula(texto: Column) -> Column:
    """El Power Query del PRD quita las tildes en minúscula del tipo de devolución (Médico -> Medico)."""
    return F.translate(texto, "áéíóú", "aeiou")


def observacion_normalizada(texto: Column) -> Column:
    """Columna Observacion_Normalizada del PRD.

    Mayúsculas, saltos de línea y espacio duro a espacio, sin tildes ni Ñ, y TRIM de DAX
    (quita los espacios de los extremos y deja un solo espacio entre palabras).
    """
    t = F.upper(F.coalesce(texto, F.lit("")))
    t = F.regexp_replace(t, "[\n\r\u00a0]", " ")
    t = F.translate(t, "ÁÉÍÓÚÑ", "AEIOUN")
    return F.trim(F.regexp_replace(t, " +", " "))


def pata_digital(stg: Dict[str, DataFrame], observaciones: DataFrame, fecha_desde: date) -> DataFrame:
    """Casos activos del portal con carta recibida desde `fecha_desde` (fecha tal como viene del portal, UTC)."""
    casos = stg["invoice_cases"].where(F.col("es_activo")).select(
        "id_caso", "id_invoice", "id_return_letter", "id_reason_type", "fecha_carta", "fecha_recepcion_factura"
    )
    cartas = stg["return_letters"].select(
        F.col("id_carta").alias("id_return_letter"), F.col("ts_carta").cast("date").alias("fecha_devolucion")
    )
    facturas = stg["invoices"].select(
        "id_invoice",
        F.col("invoice_number_normalized").alias("factura"),
        F.col("omni_encounter").alias("encuentro"),
        "id_site",
        "id_insurance_company",
        F.col("omni_head_quarter").alias("sede_inst"),
        F.col("omni_attention_type").alias("atencion"),
        F.col("omni_last_invoice_status").alias("estado_sap"),
        F.col("monto").alias("importe_con_igv"),
        "fecha_recepcion_aseguradora",
    )
    sedes = stg["sites"].select("id_site", F.col("name").alias("sede"))
    aseguradoras = stg["insurance_companies"].select("id_insurance_company", F.col("name").alias("garante"))
    tipos = stg["reason_types"].select("id_reason_type", F.col("description").alias("tipo_devolucion_portal"))
    df = (
        casos.join(cartas, "id_return_letter", "left")
        .join(facturas, "id_invoice", "left")
        .join(sedes, "id_site", "left")
        .join(aseguradoras, "id_insurance_company", "left")
        .join(tipos, "id_reason_type", "left")
        .join(observaciones, "id_caso", "left")
        .where(F.col("fecha_devolucion") >= F.lit(fecha_desde))
    )
    return df.select(
        clave_encuentro(F.col("factura"), F.col("encuentro")).alias("key_encuentro"),
        F.col("encuentro"),
        F.col("factura"),
        F.lit("Digital").alias("tipo_registro"),
        F.col("sede"),
        F.col("sede_inst"),
        F.col("importe_con_igv"),
        F.col("garante"),
        garante_hom(F.col("garante"), "pacífico").alias("garante_hom"),
        F.col("fecha_carta").alias("fecha_devo_iafa"),
        # Regla del PRD: si el portal trae vacía la fecha de recepción de la factura, se completa con la de SAP.
        F.coalesce(F.col("fecha_recepcion_factura"), F.col("fecha_recepcion_aseguradora")).alias("fecha_recibido_iafa"),
        tipo_encuentro_desde_atencion(F.col("atencion")).alias("tipo_encuentro"),
        sin_tildes_minuscula(F.col("tipo_devolucion_portal")).alias("tipo_devolucion"),
        F.col("estado_sap"),
        F.col("observacion_detalle"),
        F.col("id_caso"),
        F.col("fecha_devolucion"),
    )


def pata_fisica(fisicas: DataFrame) -> DataFrame:
    return fisicas.select(
        clave_encuentro(F.col("factura"), F.col("encuentro")).alias("key_encuentro"),
        F.col("encuentro"),
        F.col("factura"),
        F.lit("Fisico").alias("tipo_registro"),
        F.col("sede"),
        F.col("sede").alias("sede_inst"),
        F.col("importe_con_igv"),
        F.col("compania").alias("garante"),
        garante_hom(F.col("compania"), "pacifico").alias("garante_hom"),
        F.col("fecha_carta").alias("fecha_devo_iafa"),
        F.col("fecha_recepcion_factura").alias("fecha_recibido_iafa"),
        _nulo("string").alias("tipo_encuentro"),
        F.col("tipo_devolucion"),
        _nulo("string").alias("estado_sap"),
        F.col("detalle").alias("observacion_detalle"),
        _nulo("string").alias("id_caso"),
        _nulo("date").alias("fecha_devolucion"),
    )


def con_estado_enc(df: DataFrame) -> DataFrame:
    """Estado_enc: UNICO si la clave aparece una vez; ULTIMA DEVOLUCION si la fecha es la más reciente de la clave; si no, DUPLICADO.

    Se calcula dentro de cada tipo de registro, como en el PRD (cada tabla de origen lo calcula por separado).
    Un vacío se compara como vacío (DAX trata BLANK = BLANK como verdadero).
    """
    ventana = Window.partitionBy("tipo_registro", "key_encuentro")
    return (
        df.withColumn("_n", F.count(F.lit(1)).over(ventana))
        .withColumn("_ultima", F.max("fecha_devo_iafa").over(ventana))
        .withColumn(
            "estado_enc",
            F.when(F.col("_n") == 1, F.lit("UNICO"))
            .when(F.col("fecha_devo_iafa").eqNullSafe(F.col("_ultima")), F.lit("ULTIMA DEVOLUCION"))
            .otherwise(F.lit("DUPLICADO")),
        )
        .drop("_n", "_ultima")
    )


def _valor_unico(columna: str, alias: str) -> Column:
    """LOOKUPVALUE de DAX: el valor si todas las filas de la clave coinciden; si no, NULL."""
    return F.when(F.countDistinct(columna) <= 1, F.min(columna)).alias(alias)


def con_cartera(df: DataFrame, ci: DataFrame) -> DataFrame:
    """Busca en 5_CI_Devoluciones, por clave, el estado de cartera (4_BD) y el estado del responsable (Estatus)."""
    por_clave = ci.groupBy("key_encuentro").agg(
        _valor_unico("estado_actual_cartera", "estado_cartera"),
        _valor_unico("estado_actual_responsable", "_estado_responsable"),
    )
    return (
        df.join(F.broadcast(por_clave), "key_encuentro", "left")
        .withColumn(
            "estatus_expediente",
            F.when(F.col("_estado_responsable").isNotNull(), F.lit("Pendiente")).otherwise(F.lit("Resuelto")),
        )
        .drop("_estado_responsable")
    )


def con_motivo(df: DataFrame, diccionario: DataFrame) -> DataFrame:
    """Motivo_Homologado: la regla de menor prioridad cuyo texto clave aparece en la observación normalizada.

    Texto vacío -> SIN OBSERVACION. Sin coincidencia -> POR VALIDAR. Se resuelve por texto distinto.
    """
    textos = df.select("observacion_normalizada").where(F.col("observacion_normalizada") != F.lit("")).distinct()
    reglas = diccionario.select(
        F.col("prioridad").cast("int").alias("prioridad"),
        F.upper(F.trim(F.col("palabra_clave"))).alias("palabra_clave"),
        F.col("motivo_homologado").alias("_motivo"),
    )
    candidatas = textos.crossJoin(F.broadcast(reglas)).where(
        F.instr(F.col("observacion_normalizada"), F.col("palabra_clave")) > 0
    )
    orden = Window.partitionBy("observacion_normalizada").orderBy(F.col("prioridad").asc())
    elegida = (
        candidatas.withColumn("_rn", F.row_number().over(orden))
        .where(F.col("_rn") == 1)
        .select("observacion_normalizada", "_motivo")
    )
    return (
        df.join(elegida, "observacion_normalizada", "left")
        .withColumn(
            "motivo_homologado",
            F.when(F.col("observacion_normalizada") == F.lit(""), F.lit("SIN OBSERVACION"))
            .when(F.col("_motivo").isNull(), F.lit("POR VALIDAR"))
            .otherwise(F.col("_motivo")),
        )
        .drop("_motivo")
    )


def construir(
    stg: Dict[str, DataFrame],
    observaciones: DataFrame,
    xlsx: Dict[str, DataFrame],
    diccionario: DataFrame,
    fecha_corte: date,
    fecha_desde: date = FECHA_DESDE_PORTAL,
) -> Dict[str, DataFrame]:
    """Devuelve {fact_devolucion_fisico_digital: DataFrame}.

    stg: staging del portal (invoice_cases, invoices, return_letters, sites, insurance_companies, reason_types).
    observaciones: id_caso y observacion_detalle (invoice_cases.reason_text).
    xlsx: staging de 1_Devo_Fisicas y 5_CI_Devoluciones.
    diccionario: reglas de motivos (prioridad, palabra_clave, motivo_homologado).
    """
    union = pata_digital(stg, observaciones, fecha_desde).unionByName(pata_fisica(xlsx[TABLA_DEVO_FISICAS]))
    df = con_estado_enc(union)
    df = con_cartera(df, xlsx[TABLA_CI])
    df = df.withColumn("observacion_normalizada", observacion_normalizada(F.col("observacion_detalle")))
    df = con_motivo(df, diccionario)
    df = df.withColumn("garante_ok", garante_ok(F.col("garante"))).withColumn("fecha_corte", F.lit(fecha_corte))
    return {TABLA: df.select(*COLUMNAS)}
