"""fact_cartera_ci: equivalente a la tabla 5_CI_Devoluciones del tablero PRD (cartera interna).

Fuente: el xlsx 5_CI_Devoluciones, hoja cartera_interna (stage). Un archivo por día; la tabla es una foto del día.

Se le agregan:
  - El estado de SAP de cada referencia (EST_RECIBIDO, EST_DEVUELTO, FECHA_RECIBIDO, FECHA_DEVUELTO). En el PRD salen de
    la tabla de Athena Data_encuentros_CI, que cruza una lista de referencias (Encuentros_CI.csv, armada a mano a partir
    de esta misma cartera) con el historial de SAP (zfi_hist_fact). Aquí se cruza la cartera directamente con SAP, con
    la misma lógica de esa consulta: para cada sociedad y referencia, el último estado RECIBIDO y el último DEVUELTO.
  - Las columnas calculadas del PRD: Tipo_Devolucion, Tipo_Registro, Detalle_Devo_Obs y Fecha_Devo_IAFA (buscadas en
    fact_devolucion_fisico_digital), Rango_Dias_Cosecha, Dias diferencia, %Penalidad, FECHA_DEV_SAP_DRIVE,
    DIAS_TRANS_DEV_SAP_DRIVE, ESTADO_DIAS_IAFA y Rango_dias_trans_dev. Donde el PRD usa TODAY(), se usa la fecha de corte.

La tabla de SAP se indica por parámetro (base y tabla): en QA está en la capa raw y en PRD en stage, y pueden diferir
los nombres y tipos. Solo se leen cinco columnas: sociedad, referencia, sd_a_estado, fecha_sistema y hora_sistema.
No se leen nombres de usuarios de SAP.

Grano: una fila por fila de la hoja (la clave Key_Encuentro se repite en menos del 1% de los casos).
"""

from __future__ import annotations

from datetime import date
from typing import Dict

from pyspark.sql import Column, DataFrame, Window
from pyspark.sql import functions as F
from pyspark.sql.types import DateType, TimestampType

from .xlsx_staging import COLUMNAS_CI

TABLA = "fact_cartera_ci"
COLUMNAS_SAP = ("sociedad", "referencia", "sd_a_estado", "fecha_sistema", "hora_sistema")

COLUMNAS_CALCULADAS = (
    "tipo_devolucion",
    "tipo_registro",
    "detalle_devo_obs",
    "fecha_devo_iafa",
    "rango_dias_cosecha",
    "dias_diferencia",
    "pct_penalidad",
    "est_recibido",
    "est_devuelto",
    "fecha_recibido",
    "fecha_devuelto",
    "fecha_dev_sap_drive",
    "dias_trans_dev_sap_drive",
    "estado_dias_iafa",
    "rango_dias_trans_dev",
    "fecha_corte",
)
COLUMNAS = COLUMNAS_CI + COLUMNAS_CALCULADAS


# ---------------------------------------------------------------------------- SAP
def _texto_fecha(df: DataFrame, columna: str) -> Column:
    """fecha_sistema como AAAAMMDD. En QA (raw) es texto; si en otra capa viniera como fecha, se convierte."""
    tipo = df.schema[columna].dataType
    if isinstance(tipo, (DateType, TimestampType)):
        return F.date_format(F.col(columna), "yyyyMMdd")
    return F.trim(F.col(columna).cast("string"))


def _texto_hora(df: DataFrame, columna: str) -> Column:
    """hora_sistema como HHMMSS de 6 dígitos (la consulta de Athena la completa con ceros a la izquierda)."""
    if isinstance(df.schema[columna].dataType, TimestampType):
        return F.date_format(F.col(columna), "HHmmss")
    return F.lpad(F.trim(F.col(columna).cast("string")), 6, "0")


def estados_sap(sap: DataFrame, claves: DataFrame) -> DataFrame:
    """Último estado RECIBIDO y último DEVUELTO de cada sociedad y referencia de SAP.

    Replica la consulta de Athena que arma Data_encuentros_CI:
      - se quedan los estados que contienen RECIBIDO o DEVUELTO (si contiene los dos, gana DEVUELTO);
      - por sociedad, referencia y tipo se toma el registro con fecha y hora de sistema más recientes;
      - de cada par salen EST_RECIBIDO, EST_DEVUELTO y sus fechas (fecha y hora; si la hora no es válida, solo la fecha).
    `claves` tiene la columna `key` (sociedad + referencia, como la clave de la cartera): se descarta de SAP todo lo
    que no es de la cartera antes de ordenar, porque la tabla tiene decenas de millones de filas.
    """
    estado = F.upper(F.trim(F.col("sd_a_estado").cast("string")))
    base = sap.select(
        F.trim(F.col("sociedad").cast("string")).alias("sociedad"),
        F.trim(F.col("referencia").cast("string")).alias("referencia"),
        estado.alias("estado"),
        _texto_fecha(sap, "fecha_sistema").alias("fecha"),
        _texto_hora(sap, "hora_sistema").alias("hora"),
    ).where(F.col("estado").contains("RECIBIDO") | F.col("estado").contains("DEVUELTO"))
    base = base.withColumn("key", F.concat(F.col("sociedad"), F.col("referencia")))
    base = base.join(F.broadcast(claves.select("key").distinct()), "key", "left_semi")
    base = base.withColumn("tipo", F.when(F.col("estado").contains("DEVUELTO"), F.lit("DEVUELTO")).otherwise(F.lit("RECIBIDO")))

    orden = Window.partitionBy("sociedad", "referencia", "tipo").orderBy(F.col("fecha").desc(), F.col("hora").desc())
    ultimos = base.withColumn("_rn", F.row_number().over(orden)).where(F.col("_rn") == 1)
    momento = F.coalesce(
        F.to_timestamp(F.concat(F.col("fecha"), F.col("hora")), "yyyyMMddHHmmss"),
        F.to_timestamp(F.col("fecha"), "yyyyMMdd"),
    )
    recibido, devuelto = F.col("tipo") == "RECIBIDO", F.col("tipo") == "DEVUELTO"
    return ultimos.groupBy("key").agg(
        F.max(F.when(recibido, F.col("estado"))).alias("est_recibido"),
        F.max(F.when(devuelto, F.col("estado"))).alias("est_devuelto"),
        F.max(F.when(recibido, momento)).alias("fecha_recibido"),
        F.max(F.when(devuelto, momento)).alias("fecha_devuelto"),
    )


# ---------------------------------------------------------------------------- fact_devolucion_fisico_digital
def desde_fisico_digital(fisico_digital: DataFrame) -> DataFrame:
    """Tipo_Devolucion, Tipo_Registro, Detalle_Devo_Obs y Fecha_Devo_IAFA por clave, como el PRD.

    Se consideran los registros de la clave que son UNICO o ULTIMA DEVOLUCION. Donde DAX usa SELECTEDVALUE (el valor
    solo si es único), aquí se cuenta cuántos valores distintos hay. El PRD busca primero entre los registros cuyo
    tipo de devolución es "Digital", que nunca ocurre (los valores son Medico y Administrativo); se replica igual.
    """
    clave = F.trim(F.coalesce(F.col("key_encuentro"), F.lit("")))
    tipo = F.trim(F.coalesce(F.col("tipo_devolucion"), F.lit("")))
    registro = F.trim(F.coalesce(F.col("tipo_registro"), F.lit("")))
    detalle = F.trim(F.coalesce(F.col("observacion_detalle"), F.lit("")))
    es_digital = F.upper(registro) == "DIGITAL"

    def unico(condicion: Column, valor: Column) -> Column:
        """El valor si todas las filas que cumplen la condición tienen el mismo (sin distinguir mayúsculas)."""
        return F.when(F.countDistinct(F.when(condicion, F.upper(valor))) == 1, F.min(F.when(condicion, valor)))

    vigentes = fisico_digital.where(F.col("estado_enc").isin("UNICO", "ULTIMA DEVOLUCION")).withColumn("_k", clave)
    con_tipo, con_detalle = tipo != "", detalle != ""
    return vigentes.groupBy("_k").agg(
        F.count(F.lit(1)).alias("_n"),
        unico(con_tipo & (F.upper(tipo) == "DIGITAL"), tipo).alias("_tipo_digital"),
        unico(con_tipo, tipo).alias("_tipo_general"),
        F.sum(es_digital.cast("int")).alias("_n_digitales"),
        unico(registro != "", registro).alias("_registro_general"),
        F.sum(con_detalle.cast("int")).alias("_n_detalles"),
        F.sum((con_detalle & es_digital).cast("int")).alias("_n_detalles_digitales"),
        unico(con_detalle & es_digital, F.col("observacion_detalle")).alias("_detalle_digital"),
        unico(con_detalle, F.col("observacion_detalle")).alias("_detalle_general"),
        F.max("fecha_devo_iafa").alias("fecha_devo_iafa"),
    ).withColumnRenamed("_k", "_clave")


def con_fisico_digital(cartera: DataFrame, fisico_digital: DataFrame) -> DataFrame:
    p = desde_fisico_digital(fisico_digital)
    clave = F.trim(F.coalesce(F.col("key_encuentro"), F.lit("")))
    df = cartera.withColumn("_clave", clave).join(F.broadcast(p), "_clave", "left")
    sin_registros = (clave == "") | (F.coalesce(F.col("_n"), F.lit(0)) == 0)
    return (
        df.withColumn(
            "tipo_devolucion",
            F.when(sin_registros, F.lit("Otro canal de ingreso"))
            .when(F.col("_tipo_digital").isNotNull(), F.col("_tipo_digital"))
            .when(F.col("_tipo_general").isNotNull(), F.col("_tipo_general"))
            .otherwise(F.lit("Por Clasificar")),
        )
        .withColumn(
            "tipo_registro",
            F.when(sin_registros, F.lit("Otro canal de ingreso"))
            .when(F.col("_n_digitales") > 0, F.lit("Digital"))
            .when(F.col("_registro_general").isNotNull(), F.col("_registro_general"))
            .otherwise(F.lit("Por Clasificar")),
        )
        .withColumn(
            "detalle_devo_obs",
            F.when(sin_registros, F.lit("No existe drive"))
            .when(F.col("_n_detalles") == 0, F.lit("Falta de observaciones - Drive"))
            .when((F.col("_n_detalles_digitales") > 0) & F.col("_detalle_digital").isNotNull(), F.col("_detalle_digital"))
            .when(F.col("_detalle_general").isNotNull(), F.col("_detalle_general"))
            .otherwise(F.lit("Por Clasificar")),
        )
        .withColumn("fecha_devo_iafa", F.when(clave == "", F.lit(None).cast("date")).otherwise(F.col("fecha_devo_iafa")))
    )


# ---------------------------------------------------------------------------- reglas del PRD
def penalidad(garante: Column, sede: Column, dias: Column) -> Column:
    """%Penalidad. Un vacío se compara como cero en DAX (BLANK <= 90 es verdadero), y las comparaciones de texto no distinguen mayúsculas."""
    g, sd, d = F.upper(garante), F.upper(sede), F.coalesce(dias, F.lit(0))
    rimac = g == F.lit("RIMAC")
    sedes_rimac_alta = sd.isin("DELGADO", "BELLAVISTA", "MIRAFLORES", "CAMINO REAL", "ONCOCENTER")
    return (
        F.when(rimac & (sd == F.lit("VALLESUR")),
               F.when(d <= 90, 0.0).when(d <= 120, 0.02).when(d <= 150, 0.04).when(d <= 180, 0.08).otherwise(0.10))
        .when(rimac & sedes_rimac_alta,
              F.when(d <= 90, 0.0).when(d <= 120, 0.10).when(d <= 150, 0.20).when(d <= 180, 0.30).otherwise(0.50))
        .when(rimac, F.lit(0.0))
        .when(g == F.lit("PACIFICO"), F.when(d <= 180, 0.0).when(d <= 365, 0.30).otherwise(1.0))
        .when(g == F.lit("MAPFRE"), F.when(d <= 180, 0.0).when(d <= 365, 0.30).when(d <= 546, 0.50).otherwise(1.0))
        .when((g == F.lit("SEMEFA")) & sd.isin("DELGADO", "BELLAVISTA", "CAMINO REAL"),
              F.when(d <= 180, 0.0).when(d <= 365, 0.30).otherwise(1.0))
        .when(g == F.lit("SEMEFA"), F.lit(0.0))
        .when(g.isin("LA POSITIVA", "OTROS", "SANITAS"), F.lit(0.0))
        .otherwise(F.lit(None).cast("double"))
    )


def estado_dias_iafa(garante: Column, dias: Column, fecha_iafa: Column, fecha_devuelto: Column) -> Column:
    """Si la devolución llegó dentro del plazo de cada garante: 15 días (Rimac, Mapfre, Sanitas), 20 (Pacífico, La Positiva), 30 el resto."""
    g = F.upper(F.trim(F.coalesce(garante, F.lit(""))))
    plazo = (
        F.when(g.isin("RÍMAC", "RIMAC", "MAPFRE", "SANITAS"), F.lit(15))
        .when(g.isin("PACÍFICO", "PACIFICO", "LA POSITIVA"), F.lit(20))
        .otherwise(F.lit(30))
    )
    return (
        F.when(fecha_iafa.isNull() & fecha_devuelto.isNotNull(), F.lit("EXTEMPORANEO-SAP"))
        .when(dias.isNull(), F.lit("SOLO CONTEMPLA TRANSITO DEVOLUCIONES"))
        .when(dias < 0, F.lit("REVISAR"))
        .when(dias <= plazo, F.lit("NO EXTEMPORÁNEO"))
        .otherwise(F.lit("EXTEMPORÁNEO"))
    )


def rango_dias_trans_dev(dias: Column) -> Column:
    """Antigüedad desde la devolución en SAP o en el Drive. El PRD salta del rango 4 al 6; se replica."""
    return (
        F.when(dias.isNull(), F.lit(None).cast("string"))
        .when(dias <= 30, F.lit("1. [1 - 30]"))
        .when(dias <= 60, F.lit("2. [31 - 60]"))
        .when(dias <= 90, F.lit("3. [61 - 90]"))
        .when(dias <= 120, F.lit("4. [91 - 120]"))
        .when(dias <= 180, F.lit("6. [121 - 180]"))
        .otherwise(F.lit("7. [Más de 181]"))
    )


def construir(
    cartera: DataFrame, fisico_digital: DataFrame, sap: DataFrame, fecha_corte: date
) -> Dict[str, DataFrame]:
    """Devuelve {fact_cartera_ci: DataFrame}.

    cartera: staging de 5_CI_Devoluciones (xlsx_staging.stg_cartera).
    fisico_digital: la tabla fact_devolucion_fisico_digital ya construida.
    sap: zfi_hist_fact con al menos las columnas COLUMNAS_SAP.
    """
    corte = F.lit(fecha_corte)
    df = con_fisico_digital(cartera, fisico_digital)
    sap_por_clave = estados_sap(sap, cartera.select(F.col("key")))
    df = df.join(F.broadcast(sap_por_clave), "key", "left")
    dias_cosecha = F.datediff(corte, F.col("fecha_data"))
    df = (
        df.withColumn("dias_diferencia", dias_cosecha)
        # DATEDIFF de DAX con un vacío da vacío, y un vacío cumple "<= 180": sin fecha de cosecha, "< 180 Dias".
        .withColumn("rango_dias_cosecha", F.when(dias_cosecha.isNull() | (dias_cosecha <= 180), F.lit("< 180 Dias")).otherwise(F.lit(">180 Dias")))
        .withColumn("pct_penalidad", penalidad(F.col("garante_homologado"), F.col("sede"), F.col("dias_diferencia")))
        # Si no hay fecha de la devolución al garante (Drive), se usa la de SAP.
        .withColumn("fecha_dev_sap_drive", F.coalesce(F.col("fecha_devo_iafa").cast("timestamp"), F.col("fecha_devuelto")))
        .withColumn(
            "dias_trans_dev_sap_drive",
            F.datediff(F.to_date(F.col("fecha_dev_sap_drive")), F.to_date(F.col("fecha_recibido"))),
        )
        .withColumn(
            "estado_dias_iafa",
            estado_dias_iafa(
                F.col("garante_homologado"), F.col("dias_trans_dev_sap_drive"), F.col("fecha_devo_iafa"), F.col("fecha_devuelto")
            ),
        )
        .withColumn(
            "rango_dias_trans_dev",
            rango_dias_trans_dev(F.datediff(corte, F.to_date(F.col("fecha_dev_sap_drive")))),
        )
        .withColumn("fecha_corte", corte)
    )
    return {TABLA: df.select(*COLUMNAS)}
