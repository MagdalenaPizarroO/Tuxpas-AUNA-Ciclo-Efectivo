"""Staging de las tablas que vienen de los xlsx cargados a mano (stage: una carpeta Parquet por tabla).

El Lambda de ingesta convierte cada hoja a Parquet sin cambiar los valores; si una columna mezcla tipos
(por ejemplo números y fechas), la deja como texto. Un csv no trae tipos: todas sus columnas llegan como texto.
Aquí se vuelven a tipar con las mismas reglas que usa el tablero PRD en su Power Query y en sus columnas
calculadas, de modo que el resultado es el mismo si la tabla se cargó desde xlsx o desde csv.

De pacientes solo se lee datos_paciente de 3_Envio_AMedica (lo muestra el tablero). No se leen DNI ni usuarios.
"""

from __future__ import annotations

from typing import Dict

from pyspark.sql import Column, DataFrame
from pyspark.sql import functions as F
from pyspark.sql.types import NumericType

from .staging import dt, nulo_si_vacio, s

TABLA_DEVO_FISICAS = "1_Devo_Fisicas"
TABLA_CI = "5_CI_Devoluciones"
TABLA_ENVIO = "3_Envio_AMedica"
TABLAS_XLSX_FISICO_DIGITAL = (TABLA_DEVO_FISICAS, TABLA_CI)
TABLAS_XLSX = (TABLA_DEVO_FISICAS, TABLA_CI, TABLA_ENVIO)

# Texto con forma de fecha: así queda en Parquet una celda de fecha dentro de una columna que mezcla tipos.
_RE_FECHA_COMO_TEXTO = r"^\d{4}-\d{2}-\d{2}( \d{2}:\d{2}:\d{2}(\.\d+)?)?$"


def texto(columna: str) -> Column:
    """Texto sin espacios en los extremos; vacío pasa a NULL."""
    return nulo_si_vacio(F.trim(s(columna)))


def encuentro_texto(columna: str) -> Column:
    """Encuentro como texto sin decimales.

    La hoja de físicas trae el encuentro como número (25265181.0). Un double no se pasa directo a texto
    porque Spark lo escribe como 2.5265181E7; por eso se pasa antes por decimal sin decimales.
    """
    c = F.col(columna)
    return F.coalesce(c.cast("decimal(20,0)").cast("string"), nulo_si_vacio(F.trim(c.cast("string"))))


def importe_fisicas(columna: str) -> Column:
    """Regla del Power Query del PRD ("Importe corregido") para 1_Devo_Fisicas.

    Vacío -> NULL. Una celda de fecha -> año + mes/100 (por ejemplo 2026-01-15 -> 2026.01). Otro valor -> número,
    o NULL si no lo es. La regla de las fechas parece un error de la hoja de origen; se replica tal cual y se
    levanta con el cliente.

    Además, en el xlsx algunos importes vienen como texto con moneda y separador de miles ("S/ 1,234.56" o
    "1,234.56"), mientras que el Google Sheet que lee el PRD los entrega como número. Se limpian para obtener
    el mismo valor (en 1_Devo_Fisicas son unos 660 de 14.000).
    """
    t = F.trim(s(columna))
    como_fecha = t.rlike(_RE_FECHA_COMO_TEXTO)
    marca = t.cast("timestamp")
    return (
        F.when(t.isNull() | (t == F.lit("")), F.lit(None).cast("double"))
        .when(como_fecha, F.year(marca) + F.month(marca) / F.lit(100.0))
        .otherwise(numero_de_texto(t))
    )


def numero_de_texto(t: Column) -> Column:
    """Número escrito como texto: sin moneda ("S/"), con punto decimal y coma de miles opcional ("10,001.88").

    Es la cultura en-US que usa el Power Query del PRD para el importe de BASE_GENERAL.csv. Un texto que no es
    número queda en NULL.
    """
    sin_moneda = F.regexp_replace(F.trim(t), r"^S/\.?\s*", "")
    sin_miles = F.when(
        sin_moneda.rlike(r"^-?\d{1,3}(,\d{3})+(\.\d+)?$"), F.regexp_replace(sin_moneda, ",", "")
    ).otherwise(sin_moneda)
    return sin_miles.cast("double")


def numero(df: DataFrame, columna: str) -> Column:
    """Número de una columna que viene como número (xlsx) o como texto (csv, o xlsx con tipos mezclados).

    Un número no se pasa por texto: Spark escribiría los valores grandes en notación científica.
    """
    if isinstance(df.schema[columna].dataType, NumericType):
        return F.col(columna).cast("double")
    return numero_de_texto(F.col(columna).cast("string"))


def fecha_flexible(columna: str) -> Column:
    """Fecha de una celda que puede ser fecha real o texto día/mes/año (cultura es-PE del Power Query del PRD).

    El texto puede venir con barra o con guion ("5/10/2024", "05-09-2025"; así llega del csv). El año debe tener
    4 dígitos: un valor como "22/05/20216" queda en NULL. Un valor que no es fecha ("#N/A", un correo) queda en NULL.
    """
    t = F.trim(F.col(columna).cast("string"))
    dia_mes_anio = F.regexp_replace(t, "-", "/")
    texto_valido = dia_mes_anio.rlike(r"^\d{1,2}/\d{1,2}/\d{4}$")
    return F.coalesce(
        t.cast("timestamp").cast("date"),
        F.when(texto_valido, F.to_date(dia_mes_anio, "d/M/yyyy")),
    )


def stg_devo_fisicas(df: DataFrame) -> DataFrame:
    """1_Devo_Fisicas (hoja FISICO GENERAL). Se descartan las filas sin encuentro, igual que el Power Query."""
    return df.select(
        texto("sede").alias("sede"),
        texto("compania").alias("compania"),
        s("factura").alias("factura"),
        encuentro_texto("encuentro").alias("encuentro"),
        importe_fisicas("importe_con_igv").alias("importe_con_igv"),
        dt("fecha_de_recepcion_de_factura").alias("fecha_recepcion_factura"),
        dt("fecha_de_carta_de_la_iafas_fecha_de_recepcion_del_expediente").alias("fecha_carta"),
        texto("tipo_devolucion").alias("tipo_devolucion"),
        texto("detalle").alias("detalle"),
    ).where(F.col("encuentro").isNotNull())


def stg_ci(df: DataFrame) -> DataFrame:
    """5_CI_Devoluciones (hoja cartera_interna): solo lo necesario para buscar el estado de cartera por clave.

    La clave es Referencia & "-" & Encuentro, como en el PRD.
    """
    return df.select(
        F.concat(F.coalesce(s("referencia"), F.lit("")), F.lit("-"), F.coalesce(s("encuentro"), F.lit(""))).alias(
            "key_encuentro"
        ),
        texto("estado_actual_cartera").alias("estado_actual_cartera"),
        texto("estado_actual_responsable").alias("estado_actual_responsable"),
    )


# Columnas de texto de 3_Envio_AMedica que se conservan tal cual (sin espacios en los extremos).
_TEXTO_ENVIO = (
    "tipo_atencion", "tipo_factura", "sede", "compania", "garante_homologado", "estado_parcial", "validacion_monto",
    "contingente", "estado_final", "respuesta_en_zentra", "validacion_del_archivo", "tipo_de_encuentro",
    "tipo_de_atencion", "tiene_codigos_multiples", "tipo_de_encuentro_2", "estado_respuesta", "rango_dias",
    "rango_monto",
)
# Marcas de la auditoría médica (columnas A a O de la hoja), pacifico_rm y validar_data.
_MARCAS_ENVIO = tuple("abcdefghijklmno") + ("pacifico_rm", "validar_data")
_FECHAS_ENVIO = (
    "fecha_de_atencion", "fecha_envio_auditoria", "mes_envio", "fecha_de_recepcion_de_expendientes",
    "fecha_de_envio_medico_auna", "fecha_de_redireccion", "fecha_resolucion", "mes",
)


def stg_envio(df: DataFrame) -> DataFrame:
    """3_Envio_AMedica (hoja BASE GENERAL). Se descartan las filas sin tipo de atención, igual que el Power Query.

    Se conserva datos_paciente porque el tablero lo muestra en dos tablas de detalle. Se omiten a propósito
    hc_paciente, los nombres de los médicos (medico_auditor, medico_redirigido) y los textos libres (observacion,
    concatenado, cometario).
    fecha_de_rpta_de_auditoria trae casi siempre correos o está vacía: solo se conserva si es una fecha, y sirve
    para Estado_enc.
    """
    columnas = (
        [texto(c).alias(c) for c in _TEXTO_ENVIO]
        + [fecha_flexible(c).alias(c) for c in _FECHAS_ENVIO]
        + [
            s("n_factura").alias("n_factura"),
            texto("datos_paciente").alias("datos_paciente"),
            encuentro_texto("encuentro").alias("encuentro"),
            numero(df, "importe_con_igv").alias("importe_con_igv"),
            fecha_flexible("fecha_de_rpta_de_auditoria").alias("fecha_rpta_auditoria"),
            s("dias_de_resolucion").cast("double").cast("int").alias("dias_de_resolucion"),
        ]
        + [texto(c).alias(c) for c in _MARCAS_ENVIO]
    )
    return df.select(*columnas).where(F.col("tipo_atencion").isNotNull())


# Columnas de 5_CI_Devoluciones (hoja cartera_interna) que se conservan.
_TEXTO_CI = (
    "sede", "institucion", "remesa", "nombre_cliente", "poliza", "garante", "garante_homologado", "garante_homologado_2",
    "tipo_encuentro", "tipo_encuentro_homologado", "mecanismo", "sub_mecanismo", "plan", "empresa",
    "buckets_de_anticuamiento", "estado_actual", "condiciones_de_pago", "linea_de_factura", "linea_pagada",
    "estado_abono", "usuario_agrupado", "estado_actual_responsable", "estado_actual_responsable_final",
    "estado_actual_cartera", "responsable", "sub_estado", "familia_sub_responsable", "mesa", "red_auna",
    "estado_trama", "estado_concurrencia",
)
_FECHAS_CI = (
    "fecha_de_apertura", "fecha_de_alta", "fecha", "fecha_data", "fecha_de_cierre", "fecha_sistema",
    "fecha_de_emision", "fecha_de_envio", "fecha_de_estado", "f_prim_recibido", "f_ult_recibido",
    "f_prim_devuelto", "f_ult_devuelto", "fecha_de_envio_am", "fecha_nc", "fecha_de_aprobacion",
)
_DECIMALES_CI = (
    "monto", "monto_igv", "monto_total", "monto_pactado_cpm", "monto_final_cpm", "ing_fin_prorr", "porcentaje_abono",
    "monto_nc_total",
)
_ENTEROS_CI = (
    "cruce_ano", "periodo_apert", "periodo_alta", "cantidad_nc_aplicadas", "cantidad_nc_fantasma", "cant_dias",
    "dias_en_am",
)
COLUMNAS_CI = (
    ("sociedad", "key", "referencia", "encuentro", "key_encuentro")
    + _TEXTO_CI + _FECHAS_CI + _DECIMALES_CI + _ENTEROS_CI
)


def stg_cartera(df: DataFrame) -> DataFrame:
    """5_CI_Devoluciones completa, tipada como el Power Query del PRD (fechas como fecha, importes como número).

    key_encuentro = Referencia & "-" & Encuentro, igual que el PRD. Se omiten a propósito los datos de pacientes
    (nombre_paciente, dni), los usuarios y ejecutivos (usuario, ejecutivo_de_trama), el número de siniestro y
    el texto libre del motivo de rechazo. Incluye las columnas que usa stg_ci, así que sirve también para buscar
    el estado de cartera por clave.
    """
    columnas = (
        [texto("sociedad").alias("sociedad"), texto("key").alias("key"),
         s("referencia").alias("referencia"), s("encuentro").alias("encuentro"),
         F.concat(F.coalesce(s("referencia"), F.lit("")), F.lit("-"), F.coalesce(s("encuentro"), F.lit(""))).alias("key_encuentro")]
        + [texto(c).alias(c) for c in _TEXTO_CI]
        + [fecha_flexible(c).alias(c) for c in _FECHAS_CI]
        + [F.col(c).cast("double").alias(c) for c in _DECIMALES_CI]
        + [s(c).cast("double").cast("int").alias(c) for c in _ENTEROS_CI]
    )
    return df.select(*columnas)


_TRANSFORMACIONES = {
    TABLA_DEVO_FISICAS: stg_devo_fisicas,
    TABLA_CI: stg_cartera,
    TABLA_ENVIO: stg_envio,
}


def construir(lector, tablas=TABLAS_XLSX) -> Dict[str, DataFrame]:
    """Lee y tipa las tablas de xlsx indicadas. Quedan en caché porque se usan más de una vez."""
    return {nombre: _TRANSFORMACIONES[nombre](lector.tabla(nombre)).cache() for nombre in tablas}
