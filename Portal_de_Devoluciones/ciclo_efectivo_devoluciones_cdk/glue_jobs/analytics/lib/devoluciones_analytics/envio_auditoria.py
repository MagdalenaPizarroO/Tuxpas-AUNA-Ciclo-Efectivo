"""fact_envio_auditoria: equivalente a la tabla 3_Envio_AMedica del tablero PRD (expedientes enviados a auditoría médica).

Fuente: el xlsx 3_Envio_AMedica, hoja BASE GENERAL (stage). Se conservan las columnas del PRD que no son datos de
pacientes ni nombres de personas, y se calculan las columnas del modelo del PRD:
  Key_Encuentro, Rango_30_fDev, Rango_Importe, Tiempo_respuesta_aud_medica, GARANTE-FILTRO, Rango_fecha_Resuelto,
  Validacion_Estado_Drive, Sociedad, Observaciones, Fecha_Devo_IAFA, Alerta_Secuencia_Validacion (y su grupo)
  y Estado_enc.
Las que en el PRD usan TODAY() usan la fecha de corte.

Observaciones y Fecha_Devo_IAFA se buscan en fact_devolucion_fisico_digital (4_BD_FISICO_DIGITAL del PRD).

No se calculan Fecha_Data_Cierre, Fecha_Dev_SAP ni Fecha_Dev_SAP_drive: en el PRD salen de data_encuentros_devo,
que el cliente dejará de usar. Queda pendiente definir de dónde sale la fecha de cosecha.

Grano: una fila por fila de la hoja (la clave Key_Encuentro se repite en cerca del 7% de los casos).
"""

from __future__ import annotations

from datetime import date
from typing import Dict

from pyspark.sql import Column, DataFrame, Window
from pyspark.sql import functions as F

from .fisico_digital import garante_hom

TABLA = "fact_envio_auditoria"

# Sede (sin tildes, en mayúsculas) -> sociedad SAP, tal como la define el PRD.
SOCIEDAD_POR_SEDE = {
    "VALLESUR": "1640",
    "DELGADO": "1400",
    "CAMINO REAL": "1630",
    "ONCOCENTER": "1210",
    "MIRAFLORES": "1650",
    "BELLAVISTA": "1620",
    "SERVIMEDICOS": "1610",
    "AUNA CLINICA CHICLAYO": "1630",
    "GSP TRUJILLO": "1630",
    "AUNA GUARDIA CIVIL": "1210",
    "SEDE OC C.ONCOSALUD": "1210",
    "CHICLAYO": "1630",
    "GUARDIA CIVIL": "1210",
}

MARCAS = tuple("abcdefghijklmno") + ("pacifico_rm", "validar_data")

COLUMNAS_ORIGEN = (
    "tipo_atencion", "tipo_factura", "sede", "compania", "garante_homologado", "estado_parcial", "n_factura",
    "encuentro", "fecha_de_atencion", "importe_con_igv", "validacion_monto", "contingente", "fecha_envio_auditoria",
    "mes_envio", "estado_final", "respuesta_en_zentra", "fecha_rpta_auditoria", "validacion_del_archivo",
    "tipo_de_encuentro", "tipo_de_atencion", "tiene_codigos_multiples", "fecha_de_recepcion_de_expendientes",
    "fecha_de_envio_medico_auna", "fecha_de_redireccion", "tipo_de_encuentro_2", "fecha_resolucion", "mes",
    "estado_respuesta", "dias_de_resolucion", "rango_dias", "rango_monto",
) + MARCAS

COLUMNAS_CALCULADAS = (
    "key_encuentro",
    "rango_30_fdev",
    "rango_importe",
    "tiempo_respuesta_aud_medica",
    "garante_filtro",
    "rango_fecha_resuelto",
    "validacion_estado_drive",
    "sociedad",
    "observaciones",
    "fecha_devo_iafa",
    "alerta_secuencia_validacion",
    "alerta_secuencia_grupo",
    "estado_enc",
    "fecha_corte",
)

COLUMNAS = ("key_encuentro",) + COLUMNAS_ORIGEN + COLUMNAS_CALCULADAS[1:]


def _trim_dax(texto: Column) -> Column:
    """TRIM de DAX: quita los espacios de los extremos y deja un solo espacio entre palabras."""
    return F.trim(F.regexp_replace(F.coalesce(texto, F.lit("")), " +", " "))


def rango_30_fdev(dias_desde_atencion: Column) -> Column:
    """"[< 30]" o "[> 30]". Sin fecha de atención, DAX compara un vacío con 30 y da "[< 30]"; se replica."""
    return F.when(dias_desde_atencion.isNull() | (dias_desde_atencion < 30), F.lit("[< 30]")).otherwise(F.lit("[> 30]"))


def rango_importe(importe: Column) -> Column:
    """Rangos del PRD. Hay dos etiquetas "3." (la segunda debería ser "4."); se replica y se levanta con el cliente."""
    return (
        F.when(importe.isNull(), F.lit(None).cast("string"))
        .when(importe <= 500, F.lit("2. [0 - 500]"))
        .when(importe <= 2500, F.lit("3. [501 - 2,500]"))
        .when(importe <= 10000, F.lit("3. [2501 - 10,000]"))
        .otherwise(F.lit("4. [ + 10001]"))
    )


def rango_fecha_resuelto(estado: Column, fecha_envio: Column, fecha_corte: date) -> Column:
    """Antigüedad de los expedientes sin resolver. DAX compara el estado sin distinguir mayúsculas."""
    e = F.upper(F.coalesce(estado, F.lit("")))
    dias = F.datediff(F.lit(fecha_corte), fecha_envio)
    sin_resolver = e == F.lit("SIN RESOLVER")
    return (
        F.when(e == F.lit("RESUELTO"), F.lit("0.[Ya resuelto]"))
        .when(sin_resolver & fecha_envio.isNull(), F.lit("Sin fecha"))
        .when(sin_resolver & (dias < 0), F.lit("Fecha futura"))
        .when(sin_resolver & (dias <= 7), F.lit("1.[0-7 días]"))
        .when(sin_resolver & (dias <= 14), F.lit("2.[8-14 días]"))
        .when(sin_resolver & (dias <= 21), F.lit("3.[15-21 días]"))
        .when(sin_resolver & (dias <= 30), F.lit("4.[22-30]"))
        .when(sin_resolver, F.lit("5.[Mas 60 Dias]"))  # el rango empieza en más de 30 días
        .otherwise(F.lit(None).cast("string"))
    )


def sociedad(sede: Column) -> Column:
    """Código de sociedad SAP a partir de la sede, sin tildes ni diferencias de mayúsculas."""
    normal = F.translate(F.upper(_trim_dax(sede)), "ÁÉÍÓÚÜ", "AEIOUU")
    pares = [F.lit(x) for par in SOCIEDAD_POR_SEDE.items() for x in par]
    return F.create_map(*pares)[normal]


def con_estado_por_clave(df: DataFrame) -> DataFrame:
    """Validacion_Estado_Drive, Alerta_Secuencia_Validacion, Estado_enc: todas se calculan por Key_Encuentro."""
    por_clave = Window.partitionBy("key_encuentro")
    estado = F.upper(F.coalesce(F.col("estado_respuesta"), F.lit("")))
    validacion = F.upper(_trim_dax(F.col("validacion_del_archivo")))
    envio = F.col("fecha_envio_auditoria")

    es_conforme = validacion.isin("CONFORME", "CONFORME2")
    es_no_conforme = validacion == F.lit("NO CONFORME")

    df = (
        df.withColumn("_n", F.count(F.lit(1)).over(por_clave))
        .withColumn("_ultimo_envio", F.max(envio).over(por_clave))
        # Estado del último registro: el mayor texto entre los registros con la fecha de envío más reciente.
        .withColumn("_estado_ultimo", F.max(F.when(envio.eqNullSafe(F.col("_ultimo_envio")), estado)).over(por_clave))
        .withColumn("_primera_conforme", F.min(F.when(es_conforme & envio.isNotNull(), envio)).over(por_clave))
        .withColumn("_primera_no_conforme", F.min(F.when(es_no_conforme & envio.isNotNull(), envio)).over(por_clave))
    )
    resuelto = F.lit("RESUELTO")
    drive = (
        F.when(F.col("_n") == 1, F.lit("UNICO"))
        .when((F.col("_estado_ultimo") == resuelto) & (estado != resuelto), F.lit("PENDIENTE ACTUALIZAR DRIVE"))
        .when((F.col("_estado_ultimo") == resuelto) & (estado == resuelto), F.lit("ACTUALIZADO"))
        .when(estado == F.lit("SIN RESOLVER"), F.lit("POR CERRAR ESTATUS"))
        .otherwise(F.lit("DUPLICADO"))
    )
    no_conforme_a_conforme = (
        F.col("_primera_no_conforme").isNotNull()
        & F.col("_primera_conforme").isNotNull()
        & (F.col("_primera_no_conforme") < F.col("_primera_conforme"))
    )
    conforme_a_no_conforme = (
        F.col("_primera_conforme").isNotNull()
        & F.col("_primera_no_conforme").isNotNull()
        & (F.col("_primera_conforme") < F.col("_primera_no_conforme"))
    )
    alerta = (
        F.when(validacion == F.lit(""), F.lit("POR ASIGNAR"))
        .when(envio.isNull(), F.lit("SIN FECHA DE ENVÍO"))
        .when(no_conforme_a_conforme & es_conforme & (envio >= F.col("_primera_conforme")), F.lit("NO CONFORME A CONFORME - CONFORME"))
        .when(
            no_conforme_a_conforme & es_no_conforme & (envio >= F.col("_primera_no_conforme")),
            F.lit("NO CONFORME A CONFORME - NO CONFORME"),
        )
        .when(conforme_a_no_conforme, F.lit("ALERTA: CONFORME A NO CONFORME"))
        .when(es_conforme, F.lit("SIN CAMBIO DE SECUENCIA - CONFORME"))
        .when(es_no_conforme, F.lit("SIN CAMBIO DE SECUENCIA - NO CONFORME"))
        .otherwise(F.lit("OTROS"))
    )
    grupo = (
        F.when(
            F.col("alerta_secuencia_validacion").isin("NO CONFORME A CONFORME - CONFORME", "SIN CAMBIO DE SECUENCIA - CONFORME"),
            F.lit("CONFORME"),
        )
        .when(
            F.col("alerta_secuencia_validacion").isin(
                "ALERTA: CONFORME A NO CONFORME", "NO CONFORME A CONFORME - NO CONFORME", "SIN CAMBIO DE SECUENCIA - NO CONFORME"
            ),
            F.lit("NO CONFORME"),
        )
        .otherwise(F.col("alerta_secuencia_validacion"))
    )
    # Estado_enc: la fecha de respuesta de auditoría casi siempre está vacía, así que "ULTIMA DEVOLUCION" casi no aparece.
    estado_enc = (
        F.when(F.col("_n") == 1, F.lit("UNICO"))
        .when(
            F.col("fecha_rpta_auditoria").isNotNull() & (F.col("fecha_rpta_auditoria") == F.col("_ultimo_envio")),
            F.lit("ULTIMA DEVOLUCION"),
        )
        .otherwise(F.lit("DUPLICADO"))
    )
    return (
        df.withColumn("validacion_estado_drive", drive)
        .withColumn("alerta_secuencia_validacion", alerta)
        .withColumn("alerta_secuencia_grupo", grupo)
        .withColumn("estado_enc", estado_enc)
        .drop("_n", "_ultimo_envio", "_estado_ultimo", "_primera_conforme", "_primera_no_conforme")
    )


def desde_fisico_digital(fisico_digital: DataFrame) -> DataFrame:
    """Observaciones y Fecha_Devo_IAFA por clave, buscadas en fact_devolucion_fisico_digital.

    Fecha_Devo_IAFA: la mayor fecha entre los registros UNICO o ULTIMA DEVOLUCION de la clave.
    Observaciones: del registro prioritario (primero UNICO o ULTIMA DEVOLUCION y, a igualdad, el digital).
    Si hay empate, DAX toma el mayor texto (MAXX).
    """
    vigente = F.col("estado_enc").isin("UNICO", "ULTIMA DEVOLUCION")
    fechas = (
        fisico_digital.where(vigente)
        .groupBy("key_encuentro")
        .agg(F.max("fecha_devo_iafa").alias("fecha_devo_iafa"))
    )
    puntaje = vigente.cast("int") * 2 + (F.col("tipo_registro") == "Digital").cast("int")
    por_clave = Window.partitionBy("key_encuentro")
    observaciones = (
        fisico_digital.withColumn("_p", puntaje)
        .withColumn("_mejor", F.max("_p").over(por_clave))
        .where(F.col("_p") == F.col("_mejor"))
        .groupBy("key_encuentro")
        .agg(F.max("observacion_detalle").alias("observaciones"))
    )
    return fechas.join(observaciones, "key_encuentro", "full_outer")


def construir(envio: DataFrame, fisico_digital: DataFrame, fecha_corte: date) -> Dict[str, DataFrame]:
    """Devuelve {fact_envio_auditoria: DataFrame}.

    envio: staging de 3_Envio_AMedica (xlsx_staging.stg_envio).
    fisico_digital: la tabla fact_devolucion_fisico_digital ya construida.
    """
    base = envio.withColumn(
        "key_encuentro", F.concat(F.coalesce(F.col("n_factura"), F.lit("")), F.lit("-"), F.coalesce(F.col("encuentro"), F.lit("")))
    )
    base = con_estado_por_clave(base)
    df = (
        base.join(F.broadcast(desde_fisico_digital(fisico_digital)), "key_encuentro", "left")
        .withColumn("rango_30_fdev", rango_30_fdev(F.datediff(F.lit(fecha_corte), F.col("fecha_de_atencion"))))
        .withColumn("rango_importe", rango_importe(F.col("importe_con_igv")))
        .withColumn(
            "tiempo_respuesta_aud_medica",
            F.when(
                F.col("fecha_envio_auditoria").isNotNull() & F.col("fecha_resolucion").isNotNull(),
                F.datediff(F.col("fecha_resolucion"), F.col("fecha_envio_auditoria")),
            ),
        )
        .withColumn("garante_filtro", garante_hom(F.col("garante_homologado"), "pacifico"))
        .withColumn("rango_fecha_resuelto", rango_fecha_resuelto(F.col("estado_respuesta"), F.col("fecha_envio_auditoria"), fecha_corte))
        .withColumn("sociedad", sociedad(F.col("sede")))
        .withColumn("fecha_corte", F.lit(fecha_corte))
    )
    return {TABLA: df.select(*COLUMNAS)}
