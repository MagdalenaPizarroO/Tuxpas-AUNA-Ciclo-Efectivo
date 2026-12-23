"""Tablas que reemplazan los orígenes del tablero PRD "4. Devoluciones", sin cambiar su lógica.

El tablero conserva sus columnas calculadas (DAX) y la unión de físicas y digitales (4_BD_FISICO_DIGITAL). Por eso estas
tablas traen solo las columnas fuente que el tablero usa, en snake_case, y ningún cálculo:

  fact_devo_fisicas     <- 1_Devo_Fisicas   (hoja FISICO GENERAL, xlsx en stage)
  fact_devo_digitales   <- 2_Devo_Digitales (casos activos del portal desde la fecha de inicio)
  fact_envio_auditoria  <- 3_Envio_AMedica  (hoja BASE GENERAL, xlsx en stage)
  fact_cartera_ci       <- 5_CI_Devoluciones (hoja cartera_interna, xlsx en stage) + estados de SAP

fact_cartera_ci incluye los estados de SAP (est_recibido, est_devuelto, fecha_recibido, fecha_devuelto) que en el PRD
salen de data_encuentros_ci mediante LOOKUPVALUE.

La tabla fact_devolucion_fisico_digital (unión ya calculada con Spark) se publica aparte, como alternativa.

Datos de pacientes: solo fact_envio_auditoria trae datos_paciente, porque el tablero lo muestra en dos tablas de detalle
de la página 2. Nada más de pacientes, médicos ni usuarios llega a estas tablas.
"""

from __future__ import annotations

from datetime import date
from typing import Dict

from pyspark.sql import DataFrame
from pyspark.sql import functions as F

from . import fisico_digital
from .cartera_ci import estados_sap
from .xlsx_staging import TABLA_CI, TABLA_DEVO_FISICAS, TABLA_ENVIO

TABLA_FISICAS = "fact_devo_fisicas"
TABLA_DIGITALES = "fact_devo_digitales"
TABLA_ENVIO_AUDITORIA = "fact_envio_auditoria"
TABLA_CARTERA = "fact_cartera_ci"

COLUMNAS_FISICAS = (
    "sede", "compania", "factura", "encuentro", "importe_con_igv", "fecha_recepcion_factura", "fecha_carta",
    "tipo_devolucion", "detalle",
)
COLUMNAS_DIGITALES = (
    "aseguradora", "tipo_devolucion", "detalle_de_observacion", "fecha_de_recepcion_de_factura",
    "fecha_de_carta_de_la_iafas", "encuentro", "sede", "sociedad", "factura", "estado_sap_actual", "importe_con_igv",
    "tipo_episodio",
)
COLUMNAS_ENVIO = (
    "tipo_atencion", "tipo_factura", "sede", "compania", "garante_homologado", "n_factura", "fecha_de_atencion",
    "datos_paciente", "encuentro", "importe_con_igv", "fecha_envio_auditoria", "fecha_de_rpta_de_auditoria",
    "validacion_del_archivo", "fecha_resolucion", "estado_respuesta",
)
COLUMNAS_SAP_CI = ("est_recibido", "est_devuelto", "fecha_recibido", "fecha_devuelto")
COLUMNAS_CARTERA = (
    "sociedad", "sede", "institucion", "referencia", "encuentro", "nombre_cliente", "garante", "garante_homologado",
    "tipo_encuentro", "mecanismo", "fecha_data", "monto_total", "estado_abono", "estado_actual_cartera",
    "estado_actual_responsable", "responsable", "red_auna",
) + COLUMNAS_SAP_CI


def devo_fisicas(fisicas: DataFrame) -> DataFrame:
    """1_Devo_Fisicas: sus columnas fuente, tipadas como el Power Query del PRD (staging de xlsx_staging)."""
    return fisicas.select(*COLUMNAS_FISICAS)


def devo_digitales(
    stg: Dict[str, DataFrame], observaciones: DataFrame, fecha_desde: date = fisico_digital.FECHA_DESDE_PORTAL
) -> DataFrame:
    """2_Devo_Digitales a partir del portal, con los nombres de columna del archivo manual.

    Las columnas se arman con la misma pata digital de fact_devolucion_fisico_digital. En el PRD, 4_BD toma
    Sede de la columna Sociedad (nombre de la sede) y Sede_inst de la columna Sede (sede de la institución).
    tipo_episodio sale de omni_attention_type (CEX, URG, HOSP traducidos); en el PRD sale de data_encuentros_devo.
    """
    digital = fisico_digital.pata_digital(stg, observaciones, fecha_desde)
    return digital.select(
        F.col("garante").alias("aseguradora"),
        F.col("tipo_devolucion"),
        F.col("observacion_detalle").alias("detalle_de_observacion"),
        F.col("fecha_recibido_iafa").alias("fecha_de_recepcion_de_factura"),
        F.col("fecha_devo_iafa").alias("fecha_de_carta_de_la_iafas"),
        F.col("encuentro"),
        F.col("sede_inst").alias("sede"),
        F.col("sede").alias("sociedad"),
        F.col("factura"),
        F.col("estado_sap").alias("estado_sap_actual"),
        F.col("importe_con_igv"),
        F.col("tipo_encuentro").alias("tipo_episodio"),
    ).select(*COLUMNAS_DIGITALES)


def envio_auditoria(envio: DataFrame) -> DataFrame:
    """3_Envio_AMedica: columnas fuente que usa el tablero.

    fecha_de_rpta_de_auditoria: en el PRD es texto (casi siempre un correo o vacío) y Estado_enc la lee con DATEVALUE.
    Aquí queda como texto AAAA-MM-DD cuando es una fecha y NULL en los demás casos; DATEVALUE lo interpreta igual
    en cualquier configuración regional.
    """
    return envio.withColumn(
        "fecha_de_rpta_de_auditoria", F.date_format(F.col("fecha_rpta_auditoria"), "yyyy-MM-dd")
    ).select(*COLUMNAS_ENVIO)


def cartera_ci(cartera: DataFrame, sap: DataFrame) -> DataFrame:
    """5_CI_Devoluciones: columnas fuente que usa el tablero y los estados de SAP por sociedad y referencia."""
    sap_por_clave = estados_sap(sap, cartera.select("key"))
    return cartera.join(F.broadcast(sap_por_clave), "key", "left").select(*COLUMNAS_CARTERA)


def construir(
    stg: Dict[str, DataFrame],
    observaciones: DataFrame,
    xlsx: Dict[str, DataFrame],
    sap: DataFrame,
    fecha_desde: date = fisico_digital.FECHA_DESDE_PORTAL,
) -> Dict[str, DataFrame]:
    """Devuelve las cuatro tablas de origen del tablero."""
    return {
        TABLA_FISICAS: devo_fisicas(xlsx[TABLA_DEVO_FISICAS]),
        TABLA_DIGITALES: devo_digitales(stg, observaciones, fecha_desde),
        TABLA_ENVIO_AUDITORIA: envio_auditoria(xlsx[TABLA_ENVIO]),
        TABLA_CARTERA: cartera_ci(xlsx[TABLA_CI], sap),
    }
