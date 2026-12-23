"""Zona horaria: los momentos del portal (UTC) se leen en hora de Perú; las fechas de negocio no se tocan."""

from datetime import date

import pytest
from pyspark.sql import functions as F

from devoluciones_analytics import pipeline, staging
from ._datos import df


@pytest.fixture(scope="module", autouse=True)
def _como_en_el_job(spark):
    pipeline.configurar_spark(spark)


def texto(columna):
    return F.date_format(columna, "yyyy-MM-dd HH:mm:ss")


def cartas(spark, *filas):
    columnas = "id string, id_insurance_company string, source string, process_stage string, process_status string, " \
        "process_error string, state string, id_insurance_blueprint string, letter_number string, created_at string"
    return df(spark, [("l%d" % i, "1", "MAIL", None, None, None, "true", None, None, c) for i, c in enumerate(filas)], columnas)


def casos(spark, *filas):
    columnas = (
        "id string, id_invoice string, id_return_letter string, id_reason_type string, current_state_id string, "
        "observation string, is_out_of_date string, assigned_user_id string, created_at string, assignment_date string, "
        "invoice_reception_date string, reception_date_source string, iafas_letter_date string, status string, "
        "deactivation_reason string, deactivated_at string"
    )
    datos = [
        ("c%d" % i, "i1", "l1", "1", "1", None, "false", None, f["created_at"], f.get("assignment_date"),
         f.get("invoice_reception_date"), None, f.get("iafas_letter_date"), "true", None, f.get("deactivated_at"))
        for i, f in enumerate(filas)
    ]
    return df(spark, datos, columnas)


def test_la_carta_se_lee_en_hora_de_peru(spark):
    t = staging.stg_return_letters(cartas(spark, "2026-08-10 03:30:00.000", "2026-08-10 15:00:00.000"))
    filas = t.select(texto("ts_carta").alias("ts"), F.col("ts_carta").cast("date").alias("fecha")).collect()
    # 03:30 UTC son las 22:30 del día anterior en Lima; 15:00 UTC son las 10:00 del mismo día.
    assert [(r["ts"], r["fecha"]) for r in filas] == [
        ("2026-08-09 22:30:00", date(2026, 8, 9)),
        ("2026-08-10 10:00:00", date(2026, 8, 10)),
    ]


def test_momentos_del_caso_en_hora_de_peru_y_fechas_de_negocio_sin_cambio(spark):
    t = staging.stg_invoice_cases(
        casos(
            spark,
            {
                "created_at": "2026-10-16 02:00:00.000",
                "assignment_date": "2026-10-16 04:59:59.000",
                "deactivated_at": "2026-10-16 05:00:00.000",
                "invoice_reception_date": "2026-10-16",
                "iafas_letter_date": "2026-10-16",
            },
        )
    )
    r = t.select(texto("ts_caso").alias("ts_caso"), "fecha_asignacion", "fecha_baja", "fecha_recepcion_factura", "fecha_carta").collect()[0]
    assert r["ts_caso"] == "2026-10-15 21:00:00"
    assert r["fecha_asignacion"] == date(2026, 10, 15)  # 23:59:59 en Lima
    assert r["fecha_baja"] == date(2026, 10, 16)  # 00:00:00 en Lima
    # Fechas de negocio sin hora: no se convierten (restar 5 horas las movería al día anterior).
    assert (r["fecha_recepcion_factura"], r["fecha_carta"]) == (date(2026, 10, 16), date(2026, 10, 16))


def test_fechas_de_omni_a_medianoche_no_se_convierten(spark):
    columnas = (
        "id string, invoice_number string, invoice_number_normalized string, omni_encounter string, "
        "id_insurance_company string, id_site string, omni_head_quarter_id string, omni_head_quarter string, "
        "omni_attention_type string, omni_invoice_status string, omni_last_invoice_status string, omni_amount string, "
        "omni_opening_encounter_date string, omni_closing_encounter_date string, omni_insurer_reception_date string"
    )
    fila = ("i1", "F1", "F1", "111", "1", "1", None, None, "CEX", None, "RECIBIDO", "10", "2026-03-09 00:00:00.000",
            "2026-03-10 00:00:00.000", "2026-04-27 00:00:00.000")
    crudo = df(spark, [fila], columnas)
    faltan = [c for c in ("omni_insurer_reception_date",) if c not in crudo.columns]
    assert not faltan
    t = staging.stg_invoices(crudo.select("*", *[F.lit(None).cast("string").alias(c) for c in _faltantes_invoices(crudo)]))
    r = t.select("fecha_apertura", "fecha_cierre", "fecha_recepcion_aseguradora").collect()[0]
    assert (r["fecha_apertura"], r["fecha_cierre"], r["fecha_recepcion_aseguradora"]) == (
        date(2026, 3, 9), date(2026, 3, 10), date(2026, 4, 27)
    )


def _faltantes_invoices(crudo):
    """Columnas que lee stg_invoices y no son de esta prueba."""
    import inspect, re

    fuente = inspect.getsource(staging.stg_invoices)
    usadas = set(re.findall(r'(?:s|dt|ts|ts_lima|dt_lima)\("([a-z_]+)"\)', fuente))
    return sorted(usadas - set(crudo.columns))


def test_el_filtro_desde_usa_la_fecha_de_peru(spark):
    # Una carta creada a las 03:30 UTC del 10-ago es del 9-ago en Lima: queda fuera del filtro desde el 10-ago.
    stg = {
        "return_letters": staging.stg_return_letters(cartas(spark, "2026-08-10 03:30:00.000", "2026-08-10 05:00:00.000")),
        "invoice_cases": df(spark, [], "id_caso string, id_return_letter string"),
        "case_history": df(spark, [], "id_caso string"),
        "invoice_drafts": df(spark, [], "id_return_letter string"),
    }
    t = staging.filtrar_desde(stg, date(2026, 8, 10))["return_letters"]
    assert [r["id_carta"] for r in t.collect()] == ["l1"]
