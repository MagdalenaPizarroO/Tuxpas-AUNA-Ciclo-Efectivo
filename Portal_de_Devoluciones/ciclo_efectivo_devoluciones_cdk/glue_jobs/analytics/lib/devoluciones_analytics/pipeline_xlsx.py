"""Orquestación del job de las tablas que combinan el portal con los xlsx cargados a mano.

Lee dos orígenes en stage: las tablas del portal (una carpeta por tabla) y los xlsx convertidos a Parquet
(otra raíz). Construye las tablas y las escribe en la misma base del Glue Catalog que el job del portal,
pero bajo otra ruta del bucket de analytics.
"""

from __future__ import annotations

import logging
from datetime import date
from typing import Dict, Optional, Tuple

from pyspark.sql import DataFrame, SparkSession
from pyspark.sql import functions as F

from . import cartera_ci, encuentros_devo, fisico_digital, origen_tablero, staging, xlsx_staging
from .staging import nulo_si_vacio, s

LOG = logging.getLogger(__name__)

# Tablas del portal que usa fact_devolucion_fisico_digital.
TABLAS_PORTAL = ("invoice_cases", "invoices", "return_letters", "sites", "insurance_companies", "reason_types")
# Tablas que no pueden quedar vacías: si alguna sale vacía, el job falla antes de escribir.
TABLAS_OBLIGATORIAS = (
    fisico_digital.TABLA,
    origen_tablero.TABLA_FISICAS,
    origen_tablero.TABLA_DIGITALES,
    origen_tablero.TABLA_ENVIO_AUDITORIA,
    origen_tablero.TABLA_CARTERA,
)


def tablas_obligatorias(tablas: Dict[str, DataFrame]) -> Tuple[str, ...]:
    """Las obligatorias, más fact_encuentros_devo cuando se construyó (solo si se configuraron sus orígenes)."""
    extra = (encuentros_devo.TABLA,) if encuentros_devo.TABLA in tablas else ()
    return TABLAS_OBLIGATORIAS + extra


def leer_diccionario(spark: SparkSession, ruta: str) -> DataFrame:
    """Diccionario de motivos (CSV con ";"): PRIORIDAD, PALABRA_CLAVE, TIPO_HOMOLOGADO, CATEGORIA_HOMOLOGADA, MOTIVO_HOMOLOGADO."""
    df = spark.read.option("header", True).option("sep", ";").option("encoding", "UTF-8").csv(ruta)
    df = df.toDF(*[c.strip().lower() for c in df.columns])
    faltan = {"prioridad", "palabra_clave", "motivo_homologado"} - set(df.columns)
    if faltan:
        raise ValueError(f"Al diccionario de motivos le faltan columnas: {sorted(faltan)}")
    return df.where(F.col("palabra_clave").isNotNull())


def leer_sap(spark: SparkSession, base_datos: str, tabla: str) -> DataFrame:
    """Historial de estados de SAP (zfi_hist_fact) desde el Glue Catalog, solo con las columnas que se usan.

    La base y la tabla son parámetros porque cambian por ambiente (QA: capa raw; PRD: capa stage). Se lee
    únicamente lo necesario: la tabla tiene decenas de millones de filas y trae nombres de usuarios de SAP.
    """
    df = spark.table(f"`{base_datos}`.`{tabla}`")
    faltan = [c for c in cartera_ci.COLUMNAS_SAP if c not in df.columns]
    if faltan:
        raise ValueError(f"A {base_datos}.{tabla} le faltan las columnas {faltan}. Tiene: {df.columns}")
    return df.select(*cartera_ci.COLUMNAS_SAP)


def leer_fuentes_encuentros(
    spark: SparkSession,
    sap_base: str,
    bwt_base: str,
    bwt_tabla: str = encuentros_devo.BWT_TABLA,
    his_base: str = "",
    tipo_episodio_tabla: str = encuentros_devo.HIS_TIPO_EPISODIO_TABLA,
    mecanismo_tabla: str = encuentros_devo.HIS_MECANISMO_TABLA,
    bill_tabla: str = encuentros_devo.SAP_BILL_TABLA,
) -> encuentros_devo.Fuentes:
    """Orígenes de fact_encuentros_devo en el Glue Catalog. 0bill_num está en la misma base de SAP que zfi_hist_fact."""
    return encuentros_devo.leer_fuentes(
        spark, bwt_base, bwt_tabla, his_base, tipo_episodio_tabla, mecanismo_tabla, sap_base, bill_tabla
    )


def observaciones_del_portal(lector_portal) -> DataFrame:
    """Texto de observación de cada caso (invoice_cases.reason_text).

    La capa del portal no lo lee. Aquí hace falta porque el PRD homologa los motivos a partir de ese texto.
    """
    return lector_portal.tabla("invoice_cases").select(
        s("id").alias("id_caso"), nulo_si_vacio(F.trim(s("reason_text"))).alias("observacion_detalle")
    )


def construir(
    lector_portal,
    lector_xlsx,
    diccionario: DataFrame,
    sap: DataFrame,
    fecha_corte: date,
    fecha_desde: date = fisico_digital.FECHA_DESDE_PORTAL,
    fuentes_encuentros: Optional[encuentros_devo.Fuentes] = None,
) -> Dict[str, DataFrame]:
    """Construye las tablas. fact_encuentros_devo solo se arma si se entregan sus orígenes (`fuentes_encuentros`)."""
    stg = staging.construir(lector_portal, TABLAS_PORTAL)
    xlsx = xlsx_staging.construir(lector_xlsx)
    LOG.info("Portal con casos desde %s; fecha de corte %s", fecha_desde, fecha_corte)
    tablas = fisico_digital.construir(
        stg, observaciones_del_portal(lector_portal), xlsx, diccionario, fecha_corte, fecha_desde
    )
    # Tablas de origen del tablero PRD: solo columnas fuente, el cálculo se queda en el tablero.
    tablas.update(origen_tablero.construir(stg, observaciones_del_portal(lector_portal), xlsx, sap, fecha_desde))
    if fuentes_encuentros is not None:
        # Reemplaza a data_encuentros_devo del sandbox. La lista de encuentros sale de la unión de físicas y digitales.
        tablas[encuentros_devo.TABLA] = encuentros_devo.construir(tablas[fisico_digital.TABLA], fuentes_encuentros, sap)
    else:
        LOG.info("%s no se construye: faltan los parámetros de sus orígenes", encuentros_devo.TABLA)
    return tablas
