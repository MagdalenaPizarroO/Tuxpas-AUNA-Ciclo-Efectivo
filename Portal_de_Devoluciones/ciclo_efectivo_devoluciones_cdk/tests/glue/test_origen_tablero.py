"""Tablas de origen del tablero PRD (fact_devo_fisicas, fact_devo_digitales, fact_envio_auditoria, fact_cartera_ci).

Solo columnas fuente, sin cálculos: la lógica se queda en el tablero. Datos sintéticos.
"""

from datetime import date, datetime

import pytest

from devoluciones_analytics import fisico_digital, origen_tablero as ot, pipeline, xlsx_staging
from ._datos import df
from .test_cartera_ci import PERSONALES as PERSONALES_CI, cartera_cruda, sap
from .test_envio_auditoria import crudo as envio_crudo
from .test_fisico_digital import fisicas_crudo, portal

FECHA_DESDE = date(2026, 8, 10)


@pytest.fixture(scope="module", autouse=True)
def _como_en_el_job(spark):
    pipeline.configurar_spark(spark)


def stg_portal(spark):
    casos = [
        ("c1", "i1", "l1", "1", date(2026, 8, 11), date(2026, 8, 1), True),
        ("c2", "i2", "l2", "2", date(2026, 9, 1), None, True),
        ("c3", "i3", "l3", "1", date(2026, 9, 2), date(2026, 8, 20), False),  # desactivado
        ("c4", "i4", "l4", "1", date(2026, 7, 1), date(2026, 6, 1), True),  # anterior al 10-ago
    ]
    facturas = [
        ("i1", "01-0F774-0000001", "11111111", "1", "1", "CLINICA DELGADO", "CEX", "RECIBIDO", 100.5, date(2026, 8, 2)),
        ("i2", "01-0F774-0000002", "22222222", "2", "2", "CLINICA VALLE SUR", "URG", "DEVUELTO", 200.0, date(2026, 8, 30)),
        ("i3", "01-0F774-0000003", "33333333", "1", "1", "CLINICA DELGADO", "HOSP", "RECIBIDO", 300.0, None),
        ("i4", "01-0F774-0000004", "44444444", "1", "1", "CLINICA DELGADO", "CEX", "RECIBIDO", 400.0, None),
    ]
    cartas = [
        ("l1", datetime(2026, 8, 11, 2, 0)),
        ("l2", datetime(2026, 9, 1, 15, 0)),
        ("l3", datetime(2026, 9, 2, 15, 0)),
        ("l4", datetime(2026, 7, 1, 15, 0)),
    ]
    return portal(spark, casos, facturas, cartas)


def test_devo_digitales_nombres_del_archivo_manual(spark):
    obs = df(spark, [("c1", "Falta firma"), ("c2", None)], "id_caso string, observacion_detalle string")
    t = ot.devo_digitales(stg_portal(spark), obs, FECHA_DESDE)
    assert tuple(t.columns) == ot.COLUMNAS_DIGITALES
    f = {r["encuentro"]: r for r in t.collect()}
    assert set(f) == {"11111111", "22222222"}  # c3 desactivado y c4 anterior al 10-ago quedan fuera
    r = f["11111111"]
    # En el PRD, 4_BD toma Sede de la columna Sociedad (nombre de la sede) y Sede_inst de la columna Sede.
    assert (r["sociedad"], r["sede"]) == ("Delgado", "CLINICA DELGADO")
    assert r["aseguradora"] == "Pacífico EPS"
    assert r["tipo_devolucion"] == "Medico"  # sin tilde, como el Power Query del PRD
    assert r["detalle_de_observacion"] == "Falta firma"
    assert r["factura"] == "01-0F774-0000001"
    assert r["importe_con_igv"] == 100.5
    assert r["fecha_de_carta_de_la_iafas"] == date(2026, 8, 11)
    assert r["fecha_de_recepcion_de_factura"] == date(2026, 8, 1)
    assert r["estado_sap_actual"] == "RECIBIDO"
    assert r["tipo_episodio"] == "CONSULTAS EXTERNAS"
    assert f["22222222"]["fecha_de_recepcion_de_factura"] == date(2026, 8, 30)  # vacía en el portal: usa SAP


def test_devo_fisicas_solo_columnas_fuente(spark):
    fis = fisicas_crudo(
        spark,
        [("Delgado", "LA POSITIVA", "01-0F119-0005052", 25265181.0, "1461.26", "2025-11-30 00:00:00",
          datetime(2026, 1, 15), "Médico", "Falta firma"),
         ("Delgado", "LA POSITIVA", "01-0F119-0005053", None, "10", None, None, None, None)],  # sin encuentro: se descarta
    )
    t = ot.devo_fisicas(xlsx_staging.stg_devo_fisicas(fis))
    assert tuple(t.columns) == ot.COLUMNAS_FISICAS
    (r,) = t.collect()
    assert (r["encuentro"], r["compania"], r["importe_con_igv"]) == ("25265181", "LA POSITIVA", 1461.26)
    assert r["fecha_carta"] == date(2026, 1, 15)
    assert r["detalle"] == "Falta firma"


def test_envio_auditoria_con_datos_paciente_y_sin_calculos(spark):
    crudo = envio_crudo(
        spark,
        {"datos_paciente": " PEREZ JUAN ", "medico_auditor": "DR X", "hc_paciente": "123", "observacion": "texto libre"},
        {"n_factura": "F2", "fecha_de_rpta_de_auditoria": "devoluciones@correo.org"},
        {"n_factura": "F3", "fecha_de_rpta_de_auditoria": "2026-12-05 00:00:00"},
    )
    t = ot.envio_auditoria(xlsx_staging.stg_envio(crudo))
    assert tuple(t.columns) == ot.COLUMNAS_ENVIO
    f = {r["n_factura"]: r for r in t.collect()}
    assert f["01-0F774-0000001"]["datos_paciente"] == "PEREZ JUAN"
    assert f["F2"]["fecha_de_rpta_de_auditoria"] is None  # un correo no es una fecha
    assert f["F3"]["fecha_de_rpta_de_auditoria"] == "2026-12-05"
    assert f["F3"]["fecha_de_atencion"] == date(2026, 12, 10)
    assert f["F3"]["importe_con_igv"] == 100.0
    prohibidas = {"hc_paciente", "medico_auditor", "medico_redirigido", "observacion", "concatenado", "cometario"}
    assert not prohibidas & set(t.columns)


def test_cartera_ci_con_estados_de_sap_y_sin_datos_personales(spark):
    s = sap(
        spark,
        ("1400", "R1", "RECIBIDO", "20261001", "080000"),
        ("1400", "R1", "DEVUELTO", "20261020", "100000"),
    )
    crudo = cartera_cruda(
        spark,
        {"referencia": "R1", "key": "1400R1", "nombre_cliente": "MAPFRE PERU", "monto_total": 500.0,
         "estado_actual_cartera": "En gestión", "estado_actual_responsable": "Cartera", "responsable": "Ana",
         "nombre_paciente": "PEREZ JUAN", "dni": "12345678"},
        {"referencia": "R2", "key": "1400R2"},  # sin datos en SAP
    )
    t = ot.cartera_ci(xlsx_staging.stg_cartera(crudo), s)
    assert tuple(t.columns) == ot.COLUMNAS_CARTERA
    assert not set(PERSONALES_CI) & set(t.columns)
    assert t.count() == 2  # el cruce con SAP no repite filas
    r = {x["referencia"]: x for x in t.collect()}
    assert (r["R1"]["est_recibido"], r["R1"]["est_devuelto"]) == ("RECIBIDO", "DEVUELTO")
    assert r["R1"]["fecha_devuelto"] is not None and r["R1"]["fecha_recibido"] is not None
    assert (r["R1"]["nombre_cliente"], r["R1"]["monto_total"], r["R1"]["responsable"]) == ("MAPFRE PERU", 500.0, "Ana")
    assert r["R1"]["estado_actual_responsable"] == "Cartera"
    assert (r["R2"]["est_recibido"], r["R2"]["fecha_devuelto"]) == (None, None)


def test_pipeline_publica_cinco_tablas_y_son_obligatorias():
    from devoluciones_analytics import pipeline_xlsx

    esperadas = {
        fisico_digital.TABLA, ot.TABLA_FISICAS, ot.TABLA_DIGITALES, ot.TABLA_ENVIO_AUDITORIA, ot.TABLA_CARTERA,
    }
    assert set(pipeline_xlsx.TABLAS_OBLIGATORIAS) == esperadas