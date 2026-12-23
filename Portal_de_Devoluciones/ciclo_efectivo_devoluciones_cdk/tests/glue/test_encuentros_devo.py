"""fact_encuentros_devo: reemplazo de data_encuentros_devo del sandbox, con datos sintéticos."""

from datetime import date, datetime

import pytest
from pyspark.sql import functions as F

from devoluciones_analytics import encuentros_devo as ed
from devoluciones_analytics import pipeline, pipeline_xlsx
from ._datos import df

# Lista de encuentros y facturas: lo único que se toma de fact_devolucion_fisico_digital.
FD = "encuentro string, factura string"


@pytest.fixture(scope="module", autouse=True)
def _como_en_el_job(spark):
    pipeline.configurar_spark(spark)


def fd(spark, *filas):
    return df(spark, filas, FD)


def bwt(spark, *filas):
    return df(
        spark,
        filas,
        "epis_pk bigint, epis_apertura_fech timestamp, fecha_alta_medica timestamp, tipo_episodio_pk string, mecan_fact_pk string",
    )


def tipo(spark, *filas):
    return df(spark, filas, "tipo_episodio_pk string, tipo_episodio_desc string")


def mecanismo(spark, *filas):
    return df(spark, filas, "mecan_fact_pk string, mecan_fact_desc string")


def sap(spark, *filas):
    return df(spark, filas, "sociedad string, referencia string, sd_a_estado string, fecha_sistema string, hora_sistema string")


def bill(spark, *filas):
    return df(spark, filas, "ref_doc_no string, netvalinv double")


def fuentes(spark, b=(), t=(), m=(), bl=()):
    return ed.Fuentes(bwt=bwt(spark, *b), tipo_episodio=tipo(spark, *t), mecanismo=mecanismo(spark, *m), bill=bill(spark, *bl))


def construir(spark, lista, b=(), t=(), m=(), bl=(), s=()):
    return ed.construir(fd(spark, *lista), fuentes(spark, b, t, m, bl), sap(spark, *s))


def por_clave(tabla):
    """Filas por llave. Las fechas con hora se pasan a texto en Spark: Python las mostraría convertidas a la zona horaria
    de la máquina."""
    texto = tabla.withColumn("fecha_hora_sistema", F.date_format("fecha_hora_sistema", "yyyy-MM-dd HH:mm:ss"))
    return {r["key_factura_encuentro"]: r for r in texto.collect()}


def test_columnas_y_lista_sin_repetidos(spark):
    t = construir(spark, [("111", "F1"), ("111", "F1"), ("222", "F2"), (None, "F3"), ("", "F4")])
    assert tuple(t.columns) == ed.COLUMNAS
    assert sorted(r["key_factura_encuentro"] for r in t.collect()) == ["F1-111", "F2-222"]  # sin repetidos ni encuentros vacíos


def test_encuentro_texto_se_cruza_con_epis_pk_numerico(spark):
    # fact_devolucion_fisico_digital trae el encuentro como texto; epis_pk de bwt es un número.
    t = construir(
        spark,
        [("28000001", "F1")],
        b=[(28000001, datetime(2026, 1, 5, 8, 0), datetime(2026, 1, 9, 12, 0), "1", "10")],
        t=[("1", "CONSULTAS EXTERNAS")],
        m=[("10", "PARTICULAR")],
    )
    r = por_clave(t)["F1-28000001"]
    assert (r["tipo_episodio_desc"], r["mecan_fact_desc"]) == ("CONSULTAS EXTERNAS", "PARTICULAR")


def test_episodio_toma_apertura_minima_alta_maxima_y_mayor_texto(spark):
    # bwt tiene varias filas por episodio: el sandbox usa MIN de apertura y MAX de alta, tipo y mecanismo.
    t = construir(
        spark,
        [("111", "F1")],
        b=[
            (111, datetime(2026, 3, 1, 8, 0), datetime(2026, 3, 5, 10, 0), "1", "10"),
            (111, datetime(2026, 2, 1, 8, 0), datetime(2026, 3, 9, 10, 0), "2", "20"),
        ],
        t=[("1", "CONSULTAS EXTERNAS"), ("2", "HOSPITALIZACION")],
        m=[("10", "EPS"), ("20", "SEGURO")],
    )
    r = texto_dia(t, "F1-111")
    assert r["fecha_apertura"] == "2026-02-01"
    assert r["fecha_alta"] == "2026-03-09"
    assert (r["tipo_episodio_desc"], r["mecan_fact_desc"]) == ("HOSPITALIZACION", "SEGURO")  # el mayor texto


def texto_dia(tabla, clave_):
    r = por_clave(tabla)[clave_]
    return {
        **r.asDict(),
        "fecha_apertura": r["fecha_apertura"].strftime("%Y-%m-%d") if r["fecha_apertura"] else None,
        "fecha_alta": r["fecha_alta"].strftime("%Y-%m-%d") if r["fecha_alta"] else None,
    }


def test_encuentro_sin_episodio_ni_catalogos_queda_vacio(spark):
    t = construir(spark, [("111", "F1")], b=[(999, datetime(2026, 1, 1), datetime(2026, 1, 2), "1", "10")])
    r = por_clave(t)["F1-111"]
    assert (r["fecha_apertura"], r["fecha_alta"], r["tipo_episodio_desc"], r["mecan_fact_desc"]) == (None, None, None, None)


def test_estado_sap_es_el_ultimo_de_cualquier_tipo_por_referencia(spark):
    # A diferencia de fact_cartera_ci: no se filtra RECIBIDO/DEVUELTO ni se separa por sociedad.
    t = construir(
        spark,
        [("111", "F1"), ("222", "F2"), ("333", "F3")],
        s=[
            ("1400", "F1", "RECIBIDO", "20261001", "080000"),
            ("1400", "F1", "DEVUELTO", "20261020", "100000"),
            ("1400", "F1", "EMITIDO", "20261005", "090000"),  # más viejo que el devuelto
            ("1400", "F2", "RECIBIDO", "20261001", "93000"),  # la hora sin cero a la izquierda es 09:30:00
            ("1650", "F2", "PAGADO", "20261001", "100000"),  # otra sociedad, más tarde: gana (solo se agrupa por referencia)
            ("1400", "F3", "RECIBIDO", "fecha rara", "xx"),  # fecha inválida: queda al final y sin hora
            ("1400", "F3", "EMITIDO", "20260101", "000000"),
            ("1400", "OTRA", "DEVUELTO", "20261001", "080000"),  # referencia que no está en la lista
        ],
    )
    r = por_clave(t)
    assert (r["F1-111"]["estado_sap"], r["F1-111"]["fecha_hora_sistema"]) == ("DEVUELTO", "2026-10-20 10:00:00")
    assert (r["F2-222"]["estado_sap"], r["F2-222"]["fecha_hora_sistema"]) == ("PAGADO", "2026-10-01 10:00:00")
    assert (r["F3-333"]["estado_sap"], r["F3-333"]["fecha_hora_sistema"]) == ("EMITIDO", "2026-01-01 00:00:00")


def test_estado_sap_con_empate_es_siempre_el_mismo(spark):
    t = construir(spark, [("111", "F1")], s=[("1400", "F1", "RECIBIDO", "20261001", "080000"), ("1400", "F1", "DEVUELTO", "20261001", "080000")])
    assert por_clave(t)["F1-111"]["estado_sap"] == "DEVUELTO"  # menor orden alfabético


def test_referencia_con_espacios_se_cruza(spark):
    t = construir(spark, [("111", "F1")], s=[("1400", " F1 ", "RECIBIDO", "20261001", "080000")], bl=[(" F1 ", 100.5)])
    r = por_clave(t)["F1-111"]
    assert r["estado_sap"] == "RECIBIDO"
    assert r["importe_neto_factura"] == 100.5


def test_importe_neto_es_el_mayor_por_documento(spark):
    t = construir(spark, [("111", "F1"), ("222", "F2")], bl=[("F1", 100.0), ("F1", 250.5), ("F1", -30.0), ("F9", 999.0)])
    r = por_clave(t)
    assert r["F1-111"]["importe_neto_factura"] == 250.5
    assert r["F2-222"]["importe_neto_factura"] is None


def test_una_fila_por_encuentro_y_factura_aunque_haya_varios_orígenes(spark):
    t = construir(
        spark,
        [("111", "F1")],
        b=[(111, datetime(2026, 1, 1), datetime(2026, 1, 2), "1", "10"), (111, datetime(2026, 1, 3), datetime(2026, 1, 4), "1", "10")],
        t=[("1", "CEX"), ("1", "CEX")],  # catálogo con repetidos
        m=[("10", "EPS")],
        s=[("1400", "F1", "RECIBIDO", "20261001", "080000"), ("1400", "F1", "DEVUELTO", "20261002", "080000")],
        bl=[("F1", 10.0), ("F1", 10.0)],
    )
    assert t.count() == 1


def test_clave_de_la_factura_y_encuentro(spark):
    t = construir(spark, [("28000001", "01-0F774-0000001")])
    r = t.collect()[0]
    assert r["key_factura_encuentro"] == "01-0F774-0000001-28000001"
    assert (r["encuentro"], r["nro_factura"]) == ("28000001", "01-0F774-0000001")


def test_a_una_fuente_le_falta_una_columna(spark):
    class SparkFalso:
        def table(self, nombre):
            return df(spark, [], "epis_pk bigint")

    with pytest.raises(ValueError, match="le faltan las columnas"):
        ed.leer_tabla(SparkFalso(), "base-x", "bwt_fact_completo", ed.COLUMNAS_BWT)


def test_nombre_con_comillas_para_bases_con_guion(spark):
    visto = []

    class SparkFalso:
        def table(self, nombre):
            visto.append(nombre)
            return df(spark, [], "tipo_episodio_pk string, tipo_episodio_desc string")

    ed.leer_tabla(SparkFalso(), "auna-dl-prd-analytics-cubofoundation", "t", ed.COLUMNAS_TIPO_EPISODIO)
    ed.leer_tabla(SparkFalso(), "auna_dl_staging_his510", "t", ed.COLUMNAS_TIPO_EPISODIO)
    assert visto == ["`auna-dl-prd-analytics-cubofoundation`.`t`", "`auna_dl_staging_his510`.`t`"]


def test_es_obligatoria_solo_si_se_construyo():
    assert ed.TABLA not in pipeline_xlsx.TABLAS_OBLIGATORIAS
    assert ed.TABLA in pipeline_xlsx.tablas_obligatorias({ed.TABLA: object()})
    assert pipeline_xlsx.tablas_obligatorias({}) == pipeline_xlsx.TABLAS_OBLIGATORIAS
