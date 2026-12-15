"""Dimensiones de la capa analítica. Cada función equivale a un archivo de capa_analitica/dim/."""

from __future__ import annotations

from datetime import date
from typing import Dict

from pyspark.sql import Column, DataFrame
from pyspark.sql import functions as F
from pyspark.sql.types import BooleanType, LongType, StringType

SIN_DATO = "(sin dato)"
VACIO_SAP = "(vacío)"

MESES = ["Enero", "Febrero", "Marzo", "Abril", "Mayo", "Junio", "Julio", "Agosto",
         "Septiembre", "Octubre", "Noviembre", "Diciembre"]
DIAS = ["Lunes", "Martes", "Miércoles", "Jueves", "Viernes", "Sábado", "Domingo"]


def valor_o(expr: Column, defecto: str) -> Column:
    """COALESCE(NULLIF(TRIM(x), ''), defecto)."""
    limpio = F.trim(expr)
    return F.coalesce(F.when(limpio == F.lit(""), F.lit(None).cast("string")).otherwise(limpio), F.lit(defecto))


def rol(codigo: Column) -> Column:
    return (
        F.when(codigo.startswith("ADMIN"), "Ejecutivo")
        .when(codigo.startswith("BUILDER"), "Armador")
        .when(codigo.startswith("AUDITOR"), "Auditor médico")
        .otherwise("Otro")
    )


def segmento(codigo: Column) -> Column:
    """El orden importa: PENDING_ASSIGNMENT va antes que PENDING."""
    return (
        F.when(codigo.endswith("PENDING_ASSIGNMENT"), "Sin asignar")
        .when(codigo.endswith("PENDING"), "Pendiente")
        .when(codigo.endswith("IN_PROGRESS"), "En curso")
        .when(codigo.endswith("COMPLETED"), "Completada")
        .otherwise("Otro")
    )


def dim_estado_flujo(stg: Dict[str, DataFrame]) -> DataFrame:
    base = stg["workflow_states"].select(
        "id_estado", "code", "name", "id_reason_type", "es_final", "es_inicial",
        rol(F.col("code")).alias("rol"),
        segmento(F.col("code")).alias("segmento"),
    )
    frase = (
        F.when(F.col("segmento") == "Sin asignar", "pendiente de asignar")
        .when(F.col("segmento") == "Pendiente", "pendiente")
        .when(F.col("segmento") == "En curso", "en proceso")
        .when(F.col("segmento") == "Completada", "completado")
        .otherwise("")
    )
    orden = (
        F.when(F.col("segmento") == "Sin asignar", 1)
        .when(F.col("segmento") == "Pendiente", 2)
        .when(F.col("segmento") == "En curso", 3)
        .when(F.col("segmento") == "Completada", 4)
        .otherwise(5)
    )
    return base.select(
        "id_estado",
        F.col("code").alias("codigo_estado"),
        F.col("name").alias("estado_portal"),
        F.concat(F.col("rol"), F.lit(" "), frase).alias("estado_negocio"),
        "id_reason_type",
        "rol",
        "segmento",
        orden.alias("orden_segmento"),
        "es_final",
        "es_inicial",
    )


def dim_aseguradora(stg: Dict[str, DataFrame]) -> DataFrame:
    return stg["insurance_companies"].select(
        "id_insurance_company",
        F.col("code").alias("codigo_aseguradora"),
        F.col("name").alias("aseguradora"),
        "plazo_dias",
    )


def dim_sede(stg: Dict[str, DataFrame]) -> DataFrame:
    return stg["sites"].select("id_site", F.col("code").alias("codigo_sede"), F.col("name").alias("sede"))


def dim_sede_omni(stg: Dict[str, DataFrame]) -> DataFrame:
    """Las sedes de OMNI (invoices.omni_head_quarter) para el filtro 0.2, con la sede de dim_sede a la que pertenecen."""
    facturas = stg["invoices"].select(
        valor_o(F.col("omni_head_quarter_id"), SIN_DATO).alias("id_sede_omni"),
        F.when(F.trim(F.col("omni_head_quarter")) == "", None).otherwise(F.trim(F.col("omni_head_quarter"))).alias("sede_omni"),
        F.when(F.col("id_site") == "", None).otherwise(F.col("id_site")).alias("id_site"),
    )
    agrupado = facturas.groupBy("id_sede_omni").agg(
        F.max("sede_omni").alias("sede_omni"),
        F.max("id_site").alias("id_site_max"),
    ).select(
        "id_sede_omni",
        "sede_omni",
        F.when(F.col("id_sede_omni") == SIN_DATO, F.lit(None).cast("string")).otherwise(F.col("id_site_max")).alias("id_site"),
    )
    sedes = stg["sites"].select("id_site", F.col("name").alias("sede"))
    return agrupado.join(sedes, "id_site", "left").select(
        "id_sede_omni",
        F.coalesce(F.col("sede_omni"), F.lit(SIN_DATO)).alias("sede_omni"),
        "id_site",
        "sede",
        F.when(F.col("id_sede_omni") == SIN_DATO, 2).otherwise(1).alias("orden"),
    )


def dim_tipo_devolucion(stg: Dict[str, DataFrame]) -> DataFrame:
    return stg["reason_types"].select(
        "id_reason_type",
        F.col("code").alias("codigo_tipo_devolucion"),
        F.col("description").alias("tipo_devolucion"),
    )


def dim_canal(stg: Dict[str, DataFrame]) -> DataFrame:
    codigos = stg["return_letters"].select(valor_o(F.col("source"), SIN_DATO).alias("codigo_canal")).distinct()
    return codigos.select(
        "codigo_canal",
        F.when(F.col("codigo_canal") == "MAIL", "Correo")
        .when(F.col("codigo_canal") == "DRIVE", "Carga manual")
        .otherwise(F.col("codigo_canal")).alias("canal_origen"),
        F.when(F.col("codigo_canal") == "MAIL", 1).when(F.col("codigo_canal") == "DRIVE", 2).otherwise(3).alias("orden"),
    )


def dim_observacion(stg: Dict[str, DataFrame]) -> DataFrame:
    codigos = stg["invoice_cases"].select(valor_o(F.col("observation"), SIN_DATO).alias("codigo_observacion")).distinct()
    c = F.col("codigo_observacion")
    return codigos.select(
        "codigo_observacion",
        F.when(c == "NO_OBS", "Sin observación").when(c == "REENTRY", "Reingreso")
        .when(c == "DUPLICATED", "Duplicado").otherwise(c).alias("observacion"),
        F.when(c == "NO_OBS", 1).when(c == "REENTRY", 2).when(c == "DUPLICATED", 3).otherwise(4).alias("orden"),
    )


def dim_tipo_atencion(stg: Dict[str, DataFrame]) -> DataFrame:
    tipos = stg["invoices"].select(valor_o(F.col("omni_attention_type"), SIN_DATO).alias("tipo_atencion")).distinct()
    t = F.col("tipo_atencion")
    return tipos.select(
        "tipo_atencion",
        F.when(t == "CEX", 1).when(t == "URG", 2).when(t == "HOSP", 3).when(t == SIN_DATO, 5).otherwise(4).alias("orden"),
    )


def dim_estado_sap(stg: Dict[str, DataFrame]) -> DataFrame:
    estados = stg["invoices"].select(valor_o(F.col("omni_last_invoice_status"), VACIO_SAP).alias("estado_sap")).distinct()
    e = F.col("estado_sap")
    return estados.select(
        "estado_sap",
        F.when(e == "EMITIDO", 1).when(e == "ENVIADO", 2).when(e == "RECIBIDO", 3)
        .when(e == "DEVUELTO", 4).when(e == VACIO_SAP, 6).otherwise(5).alias("orden"),
    )


def dim_usuario(stg: Dict[str, DataFrame]) -> DataFrame:
    """Usuarios con llave normalizada y un flag por perfil, más la fila 0 = (sin asignar)."""
    usuarios = stg["temp_users"].where(F.col("id_usuario") != "0")
    lista = F.transform(
        F.filter(F.split(F.coalesce(F.col("profiles"), F.lit("")), ","), lambda x: F.trim(x) != ""),
        lambda x: F.trim(x),
    )
    flags = usuarios.select(
        "id_usuario",
        "user_name_norm",
        F.col("profiles").alias("perfiles"),
        F.size(lista).cast(LongType()).alias("n_perfiles"),
        F.array_contains(lista, "invoice-return:exe-admin").alias("es_exe_admin"),
        F.array_contains(lista, "invoice-return:supervisor").alias("es_supervisor"),
        F.array_contains(lista, "invoice-return:builder").alias("es_builder"),
        F.array_contains(lista, "invoice-return:auditor").alias("es_auditor"),
    )
    con_perfil = flags.select(
        "id_usuario", "user_name_norm", "perfiles",
        "es_exe_admin", "es_supervisor", "es_builder", "es_auditor", "n_perfiles",
        F.when(F.col("es_supervisor"), "Supervisor")
        .when(F.col("es_auditor"), "Auditor médico")
        .when(F.col("es_builder"), "Armador")
        .when(F.col("es_exe_admin"), "Ejecutivo")
        .otherwise("Sin perfil").alias("perfil_principal"),
    )
    sin_asignar = usuarios.sparkSession.range(1).select(
        F.lit("0").alias("id_usuario"),
        F.lit("(sin asignar)").alias("user_name_norm"),
        F.lit(None).cast(StringType()).alias("perfiles"),
        F.lit(False).cast(BooleanType()).alias("es_exe_admin"),
        F.lit(False).cast(BooleanType()).alias("es_supervisor"),
        F.lit(False).cast(BooleanType()).alias("es_builder"),
        F.lit(False).cast(BooleanType()).alias("es_auditor"),
        F.lit(0).cast(LongType()).alias("n_perfiles"),
        F.lit("Sin asignar").alias("perfil_principal"),
    )
    return con_perfil.unionByName(sin_asignar)


def dim_fecha(stg: Dict[str, DataFrame], fecha_corte: date) -> DataFrame:
    """Calendario desde el 1 de enero del año más antiguo de los datos hasta el 31 de diciembre del año de corte."""
    corte = F.lit(fecha_corte)
    fechas = (
        stg["invoice_cases"].select(F.col("ts_caso").cast("date").alias("f"))
        .unionByName(stg["return_letters"].select(F.col("ts_carta").cast("date").alias("f")))
        .unionByName(stg["case_history"].select(F.col("ts_evento").cast("date").alias("f")))
    )
    rango = fechas.agg(F.min("f").alias("minimo"), F.max("f").alias("maximo")).select(
        F.trunc("minimo", "year").alias("desde"),
        F.date_sub(F.add_months(F.trunc(F.greatest(F.col("maximo"), corte), "year"), 12), 1).alias("hasta"),
    )
    dias = rango.select(F.explode(F.sequence("desde", "hasta", F.expr("interval 1 day"))).alias("fecha"))
    f = F.col("fecha")
    dia_iso = ((F.dayofweek(f) + 5) % 7) + 1  # lunes = 1 ... domingo = 7, como day_of_week de Athena
    return dias.select(
        f.cast("date").alias("fecha"),
        F.year(f).alias("anio"),
        F.quarter(f).alias("trimestre"),
        F.month(f).alias("mes_num"),
        F.element_at(F.array(*[F.lit(m) for m in MESES]), F.month(f)).alias("mes_nombre"),
        F.date_format(f, "yyyy-MM").alias("anio_mes"),
        (F.year(f) * 100 + F.month(f)).alias("anio_mes_orden"),
        F.trunc(f, "month").alias("inicio_mes"),
        F.dayofmonth(f).alias("dia_mes"),
        dia_iso.alias("dia_semana_num"),
        F.element_at(F.array(*[F.lit(d) for d in DIAS]), dia_iso).alias("dia_semana_nombre"),
        (dia_iso >= 6).alias("es_fin_de_semana"),
        F.weekofyear(f).alias("semana_iso"),
        (f == corte).alias("es_fecha_corte"),
        (f > corte).alias("es_futuro"),
        F.datediff(corte, f).alias("dias_desde_corte"),
        F.months_between(F.trunc(corte, "month"), F.trunc(f, "month")).cast("int").alias("meses_desde_corte"),
    )


def construir(stg: Dict[str, DataFrame], fecha_corte: date) -> Dict[str, DataFrame]:
    return {
        "dim_estado_flujo": dim_estado_flujo(stg),
        "dim_aseguradora": dim_aseguradora(stg),
        "dim_sede": dim_sede(stg),
        "dim_sede_omni": dim_sede_omni(stg),
        "dim_tipo_devolucion": dim_tipo_devolucion(stg),
        "dim_canal": dim_canal(stg),
        "dim_observacion": dim_observacion(stg),
        "dim_tipo_atencion": dim_tipo_atencion(stg),
        "dim_estado_sap": dim_estado_sap(stg),
        "dim_usuario": dim_usuario(stg),
        "dim_fecha": dim_fecha(stg, fecha_corte),
    }
