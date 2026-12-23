"""Filtro de cartas del portal desde el 2026-08-10, aplicado en el staging (antes de dimensiones y hechos).

Se compara la capa filtrada contra la completa (fixture `tablas`, partición 2026/11/19/run_06).
"""
from datetime import date

import pytest
from pyspark.sql import functions as F

from devoluciones_analytics import staging
from devoluciones_analytics.parametros import fecha_desde_de_texto

DESDE = date(2026, 8, 10)


def n(df, condicion=None):
    return df.count() if condicion is None else df.where(condicion).count()


def test_sin_fecha_no_filtra():
    stg = {"return_letters": object()}
    assert staging.filtrar_desde(stg, None) is stg


def test_fecha_desde_de_texto():
    assert fecha_desde_de_texto("2026-08-10") == date(2026, 8, 10)
    with pytest.raises(ValueError, match="Fecha desde inválida"):
        fecha_desde_de_texto("10/08/2026")


def test_casos_solo_con_carta_desde_la_fecha(tablas, tablas_desde):
    todos, f = tablas["fact_caso_devolucion"], tablas_desde["fact_caso_devolucion"]
    esperado = n(todos, F.col("fecha_devolucion") >= DESDE)
    assert 0 < esperado < n(todos)  # el filtro saca casos, pero no todos
    assert n(f) == esperado
    assert n(f, F.col("fecha_devolucion").isNull() | (F.col("fecha_devolucion") < DESDE)) == 0
    assert f.select("id_caso").distinct().count() == n(f)


def test_los_casos_filtrados_son_un_subconjunto_con_los_mismos_valores(tablas, tablas_desde):
    todos = tablas["fact_caso_devolucion"].where(F.col("fecha_devolucion") >= DESDE)
    f = tablas_desde["fact_caso_devolucion"]
    assert todos.exceptAll(f).count() == 0 and f.exceptAll(todos).count() == 0


def test_eventos_de_los_casos_que_quedan(tablas, tablas_desde):
    todos, f = tablas["fact_caso_evento"], tablas_desde["fact_caso_evento"]
    assert n(f) == n(todos, F.col("fecha_devolucion") >= DESDE)
    assert n(f, F.col("fecha_devolucion") < DESDE) == 0
    ids = tablas_desde["fact_caso_devolucion"].select("id_caso")
    assert f.join(ids, "id_caso", "left_anti").count() == 0


def test_cartas(tablas, tablas_desde):
    todas, f = tablas["fact_carta"], tablas_desde["fact_carta"]
    assert n(f) == n(todas, F.col("fecha_devolucion") >= DESDE)
    assert n(f, F.col("fecha_devolucion") < DESDE) == 0
    # Cada caso que queda cuelga de una carta que queda: la suma de casos por carta es el total de casos.
    assert f.agg(F.sum("n_casos")).collect()[0][0] == n(tablas_desde["fact_caso_devolucion"])


def test_borradores_de_factura(tablas, tablas_desde):
    todos, f = tablas["fact_factura_draft"], tablas_desde["fact_factura_draft"]
    assert n(f) == n(todos, F.col("fecha_devolucion") >= DESDE)
    assert n(f, F.col("fecha_devolucion") < DESDE) == 0


def test_primera_aparicion_de_un_numero_se_calcula_dentro_del_periodo(tablas_desde):
    # Si el filtro se aplicara al final, un número cuya primera aparición fue antes del corte quedaría sin ninguna
    # fila marcada. Con el filtro en el staging, cada grupo con número tiene exactamente una.
    f = tablas_desde["fact_factura_draft"].where(F.col("invoice_number").isNotNull())
    por_grupo = f.groupBy("invoice_number", "solo_error").agg(
        F.sum(F.when(F.col("es_primera_aparicion_numero"), 1).otherwise(0)).alias("primeras")
    )
    assert n(por_grupo, F.col("primeras") != 1) == 0


@pytest.mark.parametrize("tabla", ["dim_estado_flujo", "dim_aseguradora", "dim_sede", "dim_tipo_devolucion", "dim_usuario", "dim_fecha"])
def test_las_dimensiones_de_catalogo_no_cambian(tablas, tablas_desde, tabla):
    assert n(tablas_desde[tabla]) == n(tablas[tabla])
