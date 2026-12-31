"""3_Envio_AMedica cargada desde BASE_GENERAL.csv: todas las columnas llegan como texto y el resultado debe ser el mismo
que desde el xlsx."""

from datetime import date

import pytest

from devoluciones_analytics import origen_tablero, pipeline, xlsx_staging
from ._datos import df
from .test_envio_auditoria import BASE, NUMEROS, PERSONALES, TEXTO


@pytest.fixture(scope="module", autouse=True)
def _como_en_el_job(spark):
    pipeline.configurar_spark(spark)


def crudo_csv(spark, *filas):
    """Hoja BASE GENERAL tal como queda en stage si se subió el csv: todo texto, fechas día/mes/año."""
    columnas = TEXTO + PERSONALES + NUMEROS
    base = {**BASE, "importe_con_igv": "100.00", "fecha_de_atencion": "10/12/2026", "fecha_envio_auditoria": "1/12/2026",
            "fecha_resolucion": "03/12/2026", "encuentro": "11111111"}
    filas = [{**{c: None for c in columnas}, **base, **f} for f in filas]
    return df(spark, [tuple(f[c] for c in columnas) for f in filas], ", ".join(f"{c} string" for c in columnas))


def por_factura(t):
    return {r["n_factura"]: r for r in t.collect()}


def test_importe_con_coma_de_miles_y_moneda(spark):
    t = por_factura(
        xlsx_staging.stg_envio(
            crudo_csv(
                spark,
                {"n_factura": "F1", "importe_con_igv": "10,001.88"},
                {"n_factura": "F2", "importe_con_igv": "1,234,567.5"},
                {"n_factura": "F3", "importe_con_igv": "S/ 892.24"},
                {"n_factura": "F4", "importe_con_igv": "586.25"},
                {"n_factura": "F5", "importe_con_igv": "-12.5"},
                {"n_factura": "F6", "importe_con_igv": "#N/A"},
                {"n_factura": "F7", "importe_con_igv": ""},
            )
        )
    )
    assert [t[f]["importe_con_igv"] for f in ("F1", "F2", "F3", "F4", "F5")] == [10001.88, 1234567.5, 892.24, 586.25, -12.5]
    assert (t["F6"]["importe_con_igv"], t["F7"]["importe_con_igv"]) == (None, None)


def test_fechas_con_barra_y_con_guion(spark):
    t = por_factura(
        xlsx_staging.stg_envio(
            crudo_csv(
                spark,
                {"n_factura": "F1", "fecha_de_atencion": "5/10/2024"},
                {"n_factura": "F2", "fecha_de_atencion": "05-09-2025"},  # así vienen algunas columnas del csv
                {"n_factura": "F3", "fecha_de_atencion": "22/05/20216"},  # año con 5 dígitos: error de la hoja
                {"n_factura": "F4", "fecha_de_atencion": "2026-01-15 00:00:00"},  # fecha real del xlsx
                {"n_factura": "F5", "fecha_de_atencion": "31/02/2026"},  # no existe
            )
        )
    )
    assert t["F1"]["fecha_de_atencion"] == date(2024, 10, 5)  # día/mes/año
    assert t["F2"]["fecha_de_atencion"] == date(2025, 9, 5)
    assert t["F3"]["fecha_de_atencion"] is None
    assert t["F4"]["fecha_de_atencion"] == date(2026, 1, 15)
    assert t["F5"]["fecha_de_atencion"] is None


def test_el_resultado_es_el_mismo_desde_csv_y_desde_xlsx(spark):
    from .test_envio_auditoria import crudo as crudo_xlsx

    desde_xlsx = origen_tablero.envio_auditoria(
        xlsx_staging.stg_envio(
            crudo_xlsx(spark, {"importe_con_igv": 10001.88, "fecha_de_atencion": "2024-10-05 00:00:00", "encuentro": "23761714.0",
                               "datos_paciente": "PEREZ JUAN", "fecha_de_rpta_de_auditoria": "2026-12-05 00:00:00"})
        )
    ).collect()[0]
    desde_csv = origen_tablero.envio_auditoria(
        xlsx_staging.stg_envio(
            crudo_csv(spark, {"importe_con_igv": "10,001.88", "fecha_de_atencion": "05/10/2024", "encuentro": "23761714",
                              "datos_paciente": "PEREZ JUAN", "fecha_de_rpta_de_auditoria": "05/12/2026",
                              "fecha_envio_auditoria": "2026-12-01 00:00:00", "fecha_resolucion": "2026-12-03 00:00:00"})
        )
    ).collect()[0]
    assert desde_csv.asDict() == desde_xlsx.asDict()
