"""fact_encuentros_devo: reemplaza la tabla data_encuentros_devo que el tablero PRD lee del sandbox (Athena, base auna-dl-cicloefectivo).

En el sandbox se crea con un CREATE TABLE AS que cruza una lista de encuentros y facturas (un CSV armado a mano a partir
de 4_BD_FISICO_DIGITAL) con tres orígenes. Aquí la lista sale de fact_devolucion_fisico_digital, que ya une las devoluciones
físicas y digitales, y los orígenes se leen del Glue Catalog:

  - Episodios (bwt_fact_completo): por encuentro (epis_pk), la menor fecha de apertura, la mayor fecha de alta médica y,
    con los catálogos xhisprd_tipo_episodio y xhisprd_mecanismo_fact, el tipo de episodio y el mecanismo de facturación
    (el mayor texto, si hay varios).
  - SAP (zfi_hist_fact): el último estado de cada referencia (factura), de cualquier tipo, ordenado por fecha y hora de sistema.
    Es distinto de fact_cartera_ci, que busca el último RECIBIDO y el último DEVUELTO por sociedad y referencia.
  - SAP (0bill_num): el importe neto de la factura (el mayor valor por documento de referencia).

Columnas (las mismas de data_encuentros_devo, en snake_case): encuentro, nro_factura, key_factura_encuentro, fecha_apertura,
fecha_alta, tipo_episodio_desc, mecan_fact_desc, estado_sap, fecha_hora_sistema e importe_neto_factura.

Grano: una fila por encuentro y factura. El CSV del sandbox puede repetir pares; aquí no (los valores serían iguales).
Solo se leen de los orígenes las filas de los encuentros y facturas de la lista, porque SAP tiene decenas de millones de filas.
"""

from __future__ import annotations

from dataclasses import dataclass
from typing import Optional

from pyspark.sql import Column, DataFrame, SparkSession, Window
from pyspark.sql import functions as F

from .cartera_ci import _texto_fecha, _texto_hora

TABLA = "fact_encuentros_devo"

# Valores por defecto de los nombres de tablas de origen (los bases y el catálogo los define el .env).
BWT_TABLA = "bwt_fact_completo"
HIS_TIPO_EPISODIO_TABLA = "xhisprd_tipo_episodio"
HIS_MECANISMO_TABLA = "xhisprd_mecanismo_fact"
SAP_BILL_TABLA = "0bill_num"

COLUMNAS_BWT = ("epis_pk", "epis_apertura_fech", "fecha_alta_medica", "tipo_episodio_pk", "mecan_fact_pk")
COLUMNAS_TIPO_EPISODIO = ("tipo_episodio_pk", "tipo_episodio_desc")
COLUMNAS_MECANISMO = ("mecan_fact_pk", "mecan_fact_desc")
COLUMNAS_SAP = ("referencia", "sd_a_estado", "fecha_sistema", "hora_sistema")
COLUMNAS_BILL = ("ref_doc_no", "netvalinv")

COLUMNAS = (
    "encuentro",
    "nro_factura",
    "key_factura_encuentro",
    "fecha_apertura",
    "fecha_alta",
    "tipo_episodio_desc",
    "mecan_fact_desc",
    "estado_sap",
    "fecha_hora_sistema",
    "importe_neto_factura",
)


@dataclass
class Fuentes:
    """Orígenes del Glue Catalog que usa fact_encuentros_devo (solo las columnas necesarias)."""

    bwt: DataFrame
    tipo_episodio: DataFrame
    mecanismo: DataFrame
    bill: DataFrame


def _nombre(base: str, tabla: str) -> str:
    """`base`.`tabla`, con cada parte entre comillas invertidas (las bases llevan guion)."""
    return f"`{base}`.`{tabla}`"


def leer_tabla(spark: SparkSession, base: str, tabla: str, columnas) -> DataFrame:
    """Lee una tabla del Glue Catalog y valida que tenga las columnas que se usan."""
    nombre = _nombre(base, tabla)
    df = spark.table(nombre)
    faltan = [c for c in columnas if c not in df.columns]
    if faltan:
        raise ValueError(f"A {nombre} le faltan las columnas {faltan}. Tiene: {df.columns}")
    return df.select(*columnas)


def leer_fuentes(
    spark: SparkSession,
    bwt_base: str,
    bwt_tabla: str,
    his_base: str,
    tipo_episodio_tabla: str,
    mecanismo_tabla: str,
    sap_base: str,
    bill_tabla: str,
) -> Fuentes:
    return Fuentes(
        bwt=leer_tabla(spark, bwt_base, bwt_tabla, COLUMNAS_BWT),
        tipo_episodio=leer_tabla(spark, his_base, tipo_episodio_tabla, COLUMNAS_TIPO_EPISODIO),
        mecanismo=leer_tabla(spark, his_base, mecanismo_tabla, COLUMNAS_MECANISMO),
        bill=leer_tabla(spark, sap_base, bill_tabla, COLUMNAS_BILL),
    )


def clave(columna: Column) -> Column:
    """Código como texto sin espacios ni ".0" final: el sandbox compara los códigos como VARCHAR y Spark escribiría un
    número decimal con ".0"."""
    return F.regexp_replace(F.trim(columna.cast("string")), r"\.0+$", "")


def lista_encuentros(fisico_digital: DataFrame) -> DataFrame:
    """Pares (encuentro, nro_factura) únicos de fact_devolucion_fisico_digital. Reemplaza al CSV armado a mano."""
    return (
        fisico_digital.select(
            clave(F.col("encuentro")).alias("encuentro"), F.trim(F.col("factura").cast("string")).alias("nro_factura")
        )
        .where(F.col("encuentro").isNotNull() & (F.col("encuentro") != F.lit("")))
        .distinct()
    )


def episodios(lista: DataFrame, fuentes: Fuentes) -> DataFrame:
    """Por encuentro (epis_pk): fecha de apertura, fecha de alta, tipo de episodio y mecanismo de facturación."""
    claves = lista.select(F.col("encuentro").alias("epis_pk")).distinct()
    bwt = fuentes.bwt.select(
        clave(F.col("epis_pk")).alias("epis_pk"),
        F.col("epis_apertura_fech"),
        F.col("fecha_alta_medica"),
        clave(F.col("tipo_episodio_pk")).alias("tipo_episodio_pk"),
        clave(F.col("mecan_fact_pk")).alias("mecan_fact_pk"),
    ).join(F.broadcast(claves), "epis_pk", "left_semi")
    tipo = fuentes.tipo_episodio.select(clave(F.col("tipo_episodio_pk")).alias("tipo_episodio_pk"), "tipo_episodio_desc")
    mecanismo = fuentes.mecanismo.select(clave(F.col("mecan_fact_pk")).alias("mecan_fact_pk"), "mecan_fact_desc")
    return (
        bwt.join(tipo, "tipo_episodio_pk", "left")
        .join(mecanismo, "mecan_fact_pk", "left")
        .groupBy("epis_pk")
        .agg(
            F.min("epis_apertura_fech").alias("fecha_apertura"),
            F.max("fecha_alta_medica").alias("fecha_alta"),
            F.max("tipo_episodio_desc").alias("tipo_episodio_desc"),
            F.max("mecan_fact_desc").alias("mecan_fact_desc"),
        )
    )


def ultimo_estado_sap(sap: DataFrame, lista: DataFrame) -> DataFrame:
    """Último estado de cada referencia (factura), sin filtrar por tipo de estado ni por sociedad.

    Se ordena por fecha y hora de sistema (una fecha u hora inválida queda al final). Si hay empate, se toma el
    estado de menor orden alfabético para que el resultado sea siempre el mismo (el sandbox elige uno al azar).
    """
    facturas = lista.select(F.col("nro_factura").alias("referencia")).where(F.col("referencia").isNotNull()).distinct()
    momento = F.to_timestamp(F.concat(_texto_fecha(sap, "fecha_sistema"), _texto_hora(sap, "hora_sistema")), "yyyyMMddHHmmss")
    base = sap.select(
        F.trim(F.col("referencia").cast("string")).alias("referencia"),
        F.col("sd_a_estado").alias("estado_sap"),
        momento.alias("fecha_hora_sistema"),
    ).join(F.broadcast(facturas), "referencia", "left_semi")
    orden = Window.partitionBy("referencia").orderBy(F.col("fecha_hora_sistema").desc_nulls_last(), F.col("estado_sap").asc())
    return base.withColumn("_rn", F.row_number().over(orden)).where(F.col("_rn") == 1).drop("_rn")


def importe_neto(bill: DataFrame, lista: DataFrame) -> DataFrame:
    """Importe neto de la factura: el mayor netvalinv de cada documento de referencia (ref_doc_no)."""
    facturas = lista.select(F.col("nro_factura").alias("ref_doc_no")).where(F.col("ref_doc_no").isNotNull()).distinct()
    base = bill.select(F.trim(F.col("ref_doc_no").cast("string")).alias("ref_doc_no"), F.col("netvalinv")).join(
        F.broadcast(facturas), "ref_doc_no", "left_semi"
    )
    return base.groupBy("ref_doc_no").agg(F.max("netvalinv").cast("double").alias("importe_neto_factura"))


def construir(fisico_digital: DataFrame, fuentes: Fuentes, sap: DataFrame) -> DataFrame:
    """Devuelve fact_encuentros_devo.

    fisico_digital: fact_devolucion_fisico_digital ya construida (de ahí sale la lista de encuentros y facturas).
    fuentes: bwt_fact_completo, tipo de episodio, mecanismo de facturación y 0bill_num.
    sap: zfi_hist_fact con al menos las columnas COLUMNAS_SAP.
    """
    lista = lista_encuentros(fisico_digital)
    ep = episodios(lista, fuentes)
    estado = ultimo_estado_sap(sap, lista)
    importe = importe_neto(fuentes.bill, lista).withColumnRenamed("ref_doc_no", "ref_doc_importe")
    df = (
        lista.join(ep, lista["encuentro"] == ep["epis_pk"], "left")
        .join(estado, lista["nro_factura"] == estado["referencia"], "left")
        .join(importe, lista["nro_factura"] == importe["ref_doc_importe"], "left")
    )
    return df.select(
        F.col("encuentro"),
        F.col("nro_factura"),
        F.concat(F.col("nro_factura"), F.lit("-"), F.col("encuentro")).alias("key_factura_encuentro"),
        F.col("fecha_apertura"),
        F.col("fecha_alta"),
        F.col("tipo_episodio_desc"),
        F.col("mecan_fact_desc"),
        F.col("estado_sap"),
        F.col("fecha_hora_sistema"),
        F.col("importe_neto_factura"),
    )
