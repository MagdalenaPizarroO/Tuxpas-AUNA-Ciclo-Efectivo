"""Staging: lectura y tipado de las tablas de origen.

Equivale al bloque estándar de CTEs stg_* de capa_analitica/staging/stg_bloque_estandar.sql.
Cada tabla se lee y castea una sola vez; las dimensiones y los hechos reutilizan el resultado.

Reglas de cast (iguales a Athena): todo se lleva primero a texto y después al tipo final, y un valor
inválido queda en NULL. Por eso el job desactiva el modo ANSI de Spark (ver pipeline.configurar_spark).
No se leen nombres de personas, correos ni ARN.

Zona horaria: el portal guarda los momentos del sistema (created_at, timestamp, assignment_date, deactivated_at) en UTC.
El negocio los ve en hora de Perú, así que se convierten a America/Lima (UTC-5, sin horario de verano) al leerlos; las
fechas que se calculan a partir de ellos (fecha de la carta, del caso, del evento) son fechas de Lima. Las fechas de
negocio que el portal guarda sin hora (invoice_reception_date, iafas_letter_date) o a medianoche (las de OMNI) no son
momentos y no se convierten: restarles 5 horas las movería al día anterior.
"""

from __future__ import annotations

from datetime import date
from typing import Dict, Optional

from pyspark.sql import Column, DataFrame
from pyspark.sql import functions as F

TABLAS_ORIGEN = (
    "invoice_cases",
    "invoices",
    "return_letters",
    "case_history",
    "workflow_states",
    "reason_types",
    "insurance_companies",
    "insurance_blueprints",
    "sites",
    "temp_users",
    "invoice_drafts",
)


def s(columna: str) -> Column:
    """CAST(x AS VARCHAR)."""
    return F.col(columna).cast("string")


def nulo_si_vacio(expr: Column) -> Column:
    """NULLIF(x, '')."""
    return F.when(expr == F.lit(""), F.lit(None).cast("string")).otherwise(expr)


def ts(columna: str) -> Column:
    """TRY_CAST(CAST(x AS VARCHAR) AS TIMESTAMP)."""
    return s(columna).cast("timestamp")


ZONA_HORARIA = "America/Lima"


def ts_lima(columna: str) -> Column:
    """Momento del sistema (UTC en el portal) en hora de Perú."""
    return F.from_utc_timestamp(ts(columna), ZONA_HORARIA)


def dt_lima(columna: str) -> Column:
    """Fecha en Perú de un momento del sistema guardado en UTC."""
    return ts_lima(columna).cast("date")


def dt(columna: str) -> Column:
    """CAST(TRY_CAST(CAST(x AS VARCHAR) AS TIMESTAMP) AS DATE)."""
    return ts(columna).cast("date")


def es_true(columna: str) -> Column:
    """CAST(x AS VARCHAR) = 'true'."""
    return s(columna) == F.lit("true")


def stg_invoice_cases(df: DataFrame) -> DataFrame:
    return df.select(
        s("id").alias("id_caso"),
        s("id_invoice").alias("id_invoice"),
        s("id_return_letter").alias("id_return_letter"),
        s("id_reason_type").alias("id_reason_type"),
        s("current_state_id").alias("current_state_id"),
        s("observation").alias("observation"),
        es_true("is_out_of_date").alias("fuera_de_fecha"),
        F.coalesce(nulo_si_vacio(s("assigned_user_id")), F.lit("0")).alias("assigned_user_id"),
        ts_lima("created_at").alias("ts_caso"),
        dt_lima("assignment_date").alias("fecha_asignacion"),
        dt("invoice_reception_date").alias("fecha_recepcion_factura"),
        s("reception_date_source").alias("origen_fecha_recepcion"),
        dt("iafas_letter_date").alias("fecha_carta"),
        es_true("status").alias("es_activo"),
        s("deactivation_reason").alias("motivo_baja"),
        dt_lima("deactivated_at").alias("fecha_baja"),
    )


def stg_invoices(df: DataFrame) -> DataFrame:
    return df.select(
        s("id").alias("id_invoice"),
        s("invoice_number").alias("invoice_number"),
        s("invoice_number_normalized").alias("invoice_number_normalized"),
        s("omni_encounter").alias("omni_encounter"),
        s("id_insurance_company").alias("id_insurance_company"),
        s("id_site").alias("id_site"),
        s("omni_head_quarter_id").alias("omni_head_quarter_id"),
        s("omni_head_quarter").alias("omni_head_quarter"),
        s("omni_attention_type").alias("omni_attention_type"),
        s("omni_invoice_status").alias("omni_invoice_status"),
        s("omni_last_invoice_status").alias("omni_last_invoice_status"),
        s("omni_amount").cast("double").alias("monto"),
        dt("omni_opening_encounter_date").alias("fecha_apertura"),
        dt("omni_closing_encounter_date").alias("fecha_cierre"),
        dt("omni_insurer_reception_date").alias("fecha_recepcion_aseguradora"),
    )


def stg_return_letters(df: DataFrame) -> DataFrame:
    return df.select(
        s("id").alias("id_carta"),
        nulo_si_vacio(s("id_insurance_company")).alias("id_insurance_company"),
        s("source").alias("source"),
        s("process_stage").alias("process_stage"),
        s("process_status").alias("process_status"),
        nulo_si_vacio(s("process_error")).alias("process_error"),
        es_true("state").alias("es_activa"),
        s("id_insurance_blueprint").alias("id_insurance_blueprint"),
        s("letter_number").alias("letter_number"),
        ts_lima("created_at").alias("ts_carta"),
    )


def stg_case_history(df: DataFrame) -> DataFrame:
    return df.select(
        s("id").alias("id_evento"),
        s("id_invoice_case").alias("id_caso"),
        s("id_workflow_rule").alias("id_workflow_rule"),
        s("from_state_id").alias("from_state_id"),
        s("to_state_id").alias("to_state_id"),
        F.lower(F.trim(s("performed_by_user"))).alias("user_name_norm"),
        ts_lima("timestamp").alias("ts_evento"),
    )


def stg_workflow_states(df: DataFrame) -> DataFrame:
    return df.select(
        s("id").alias("id_estado"),
        s("code").alias("code"),
        s("name").alias("name"),
        es_true("is_final_state").alias("es_final"),
        es_true("is_init_state").alias("es_inicial"),
        s("id_reason_type").alias("id_reason_type"),
    )


def stg_reason_types(df: DataFrame) -> DataFrame:
    return df.select(
        s("id").alias("id_reason_type"),
        s("code").alias("code"),
        s("description").alias("description"),
    )


def stg_insurance_companies(df: DataFrame) -> DataFrame:
    return df.select(
        s("id").alias("id_insurance_company"),
        s("code").alias("code"),
        s("name").alias("name"),
        s("reception_max_days").cast("int").alias("plazo_dias"),
    )


def stg_insurance_blueprints(df: DataFrame) -> DataFrame:
    return df.select(
        s("blueprint_id").alias("blueprint_id"),
        s("insurance_company_id").alias("insurance_company_code"),
    )


def stg_sites(df: DataFrame) -> DataFrame:
    return df.select(
        s("id").alias("id_site"),
        s("code").alias("code"),
        s("name").alias("name"),
    )


def stg_temp_users(df: DataFrame) -> DataFrame:
    return df.select(
        s("id").alias("id_usuario"),
        s("user_name").alias("user_name"),
        F.lower(F.trim(s("user_name"))).alias("user_name_norm"),
        s("profiles").alias("profiles"),
    )


def stg_invoice_drafts(df: DataFrame) -> DataFrame:
    return df.select(
        s("id").alias("id_draft"),
        nulo_si_vacio(F.trim(s("invoice_number"))).alias("invoice_number"),
        s("id_return_letter").alias("id_return_letter"),
        s("process_status").alias("process_status"),
        nulo_si_vacio(s("id_site")).alias("id_site"),
        nulo_si_vacio(s("id_insurance_company")).alias("id_insurance_company"),
        nulo_si_vacio(s("id_reason_type")).alias("id_reason_type"),
        ts_lima("created_at").alias("ts_draft"),
    )


_TRANSFORMACIONES = {
    "invoice_cases": stg_invoice_cases,
    "invoices": stg_invoices,
    "return_letters": stg_return_letters,
    "case_history": stg_case_history,
    "workflow_states": stg_workflow_states,
    "reason_types": stg_reason_types,
    "insurance_companies": stg_insurance_companies,
    "insurance_blueprints": stg_insurance_blueprints,
    "sites": stg_sites,
    "temp_users": stg_temp_users,
    "invoice_drafts": stg_invoice_drafts,
}


def filtrar_desde(stg: Dict[str, DataFrame], fecha_desde: Optional[date]) -> Dict[str, DataFrame]:
    """Deja solo lo que cuelga de cartas recibidas desde `fecha_desde` (fecha de la carta en hora de Perú).

    El portal pasó a producción el 2026-08-10: antes registraba devoluciones, pero el flujo administrativo que
    habilita la gestión y los cambios de estado de los casos recién funciona desde esa fecha.
    Se filtra aquí, antes de calcular dimensiones y hechos, para que los cálculos entre filas (por ejemplo
    la primera aparición de un número de factura) se hagan solo con los datos del periodo.
    Cartas -> casos de esas cartas -> eventos de esos casos; y borradores de factura de esas cartas.
    Sin fecha, no filtra. Las demás tablas (facturas, catálogos y usuarios) no cambian.
    """
    if fecha_desde is None:
        return stg
    cartas = stg["return_letters"].where(F.col("ts_carta").cast("date") >= F.lit(fecha_desde)).cache()
    ids_cartas = cartas.select(F.col("id_carta").alias("id_return_letter"))
    casos = stg["invoice_cases"].join(ids_cartas, "id_return_letter", "left_semi").cache()
    historial = stg["case_history"].join(casos.select("id_caso"), "id_caso", "left_semi")
    borradores = stg["invoice_drafts"].join(ids_cartas, "id_return_letter", "left_semi")
    return {**stg, "return_letters": cartas, "invoice_cases": casos, "case_history": historial, "invoice_drafts": borradores}


def construir(lector, tablas=TABLAS_ORIGEN) -> Dict[str, DataFrame]:
    """Lee y tipa las tablas de origen (por defecto las 11). Se dejan en caché porque cada una se usa varias veces.

    `tablas` permite leer solo un subconjunto, por ejemplo el job de las tablas que vienen de xlsx.
    """
    return {nombre: _TRANSFORMACIONES[nombre](lector.tabla(nombre)).cache() for nombre in tablas}
