"""fact_cartera_ci: cruce con SAP y columnas calculadas del tablero PRD para 5_CI_Devoluciones, con datos sintéticos."""
from datetime import date, datetime

import pytest
from pyspark.sql import functions as F
from pyspark.sql.types import TimestampType

from devoluciones_analytics import cartera_ci as ci
from devoluciones_analytics import pipeline, xlsx_staging
from devoluciones_analytics.xlsx_staging import _DECIMALES_CI, _ENTEROS_CI, _FECHAS_CI, _TEXTO_CI

from ._datos import df

FECHA_CORTE = date(2026, 12, 15)
PERSONALES = ("nombre_paciente", "dni", "usuario", "ejecutivo_de_trama", "siniestro", "motivo_rechazo_observacion")


@pytest.fixture(scope="module", autouse=True)
def _como_en_el_job(spark):
    pipeline.configurar_spark(spark)


# ---------------------------------------------------------------------------- datos
def sap(spark, *filas, tipos="sociedad string, referencia string, sd_a_estado string, fecha_sistema string, hora_sistema string"):
    return df(spark, filas, tipos)


def claves(spark, *keys):
    return df(spark, [(k,) for k in keys], "key string")


def cartera_cruda(spark, *filas):
    """Hoja cartera_interna tal como queda en stage: fechas como texto, importes como double, y columnas personales."""
    texto = ("sociedad", "key", "referencia", "encuentro") + _TEXTO_CI + PERSONALES
    columnas = (
        [(c, "string") for c in texto + _FECHAS_CI + _ENTEROS_CI]
        + [(c, "double") for c in _DECIMALES_CI]
    )
    base = {
        "sociedad": "1400", "key": "1400R1", "referencia": "R1", "encuentro": "11111111", "garante_homologado": "MAPFRE",
        "sede": "Delgado", "fecha_data": "2026-12-01 00:00:00",
    }
    filas = [{**{c: None for c, _ in columnas}, **base, **f} for f in filas]
    return df(spark, [tuple(f[c] for c, _ in columnas) for f in filas], ", ".join(f"{c} {t}" for c, t in columnas))


def fd(spark, *filas):
    return df(
        spark, filas,
        "key_encuentro string, estado_enc string, tipo_registro string, tipo_devolucion string, "
        "observacion_detalle string, fecha_devo_iafa date",
    )


def construir(spark, *filas, fisico_digital=None, sap_df=None):
    fisico_digital = fisico_digital if fisico_digital is not None else fd(spark)
    sap_df = sap_df if sap_df is not None else sap(spark)
    cartera = xlsx_staging.stg_cartera(cartera_cruda(spark, *filas))
    return ci.construir(cartera, fisico_digital, sap_df, FECHA_CORTE)[ci.TABLA]


def texto_ts(t):
    """Las horas de SAP se guardan tal como vienen (09:00 queda como 09:00). Python las mostraría convertidas a la zona
    horaria de la máquina, así que las pruebas las comparan como texto."""
    return t.select(
        [F.date_format(c, "yyyy-MM-dd HH:mm:ss").alias(c) if isinstance(t.schema[c].dataType, TimestampType) else F.col(c) for c in t.columns]
    )


def por_referencia(t):
    return {r["referencia"]: r for r in texto_ts(t).collect()}


# ---------------------------------------------------------------------------- staging
def test_staging_tipos_clave_y_columnas_personales(spark):
    t = xlsx_staging.stg_cartera(
        cartera_cruda(
            spark,
            {"referencia": "01-0F774-0000001", "encuentro": "22222222", "fecha_nc": "05/12/2026", "cant_dias": "12.0",
             "monto": 1500.5, "nombre_paciente": "NOMBRE PERSONA", "dni": "12345678", "periodo_apert": "202612"},
        )
    )
    assert tuple(t.columns) == xlsx_staging.COLUMNAS_CI
    assert not set(PERSONALES) & set(t.columns)
    r = t.collect()[0]
    assert r["key_encuentro"] == "01-0F774-0000001-22222222"
    assert r["fecha_data"] == date(2026, 12, 1)
    assert r["fecha_nc"] == date(2026, 12, 5)  # texto día/mes/año
    assert (r["cant_dias"], r["periodo_apert"]) == (12, 202612)
    assert r["monto"] == 1500.5


# ---------------------------------------------------------------------------- SAP
def test_estados_de_sap_toma_el_ultimo_recibido_y_el_ultimo_devuelto(spark):
    s = sap(
        spark,
        ("1400", "A", "RECIBIDO", "20260101", "100000"),
        ("1400", "A", "recibido ", "20260105", "090000"),  # el más reciente de los RECIBIDO
        ("1400", "A", "DEVUELTO", "20260110", "235959"),
        ("1400", "B", " devuelto parcial", "20260201", "10101"),  # hora de 5 dígitos: se completa a 010101
        ("1400", "C", "RECIBIDO Y DEVUELTO", "20260301", "120000"),  # si trae las dos palabras, gana DEVUELTO
        ("1400", "D", "ANULADO", "20260301", "120000"),  # otro estado: se descarta
        ("1400", "E", "RECIBIDO", "20260301", "080000"),
        ("1400", "E", "RECIBIDO", "20260301", "170000"),  # misma fecha: gana la hora mayor
        ("1400", "F", "DEVUELTO", "20260401", "XX"),  # hora inválida: queda solo la fecha
        ("1400", "FUERA", "RECIBIDO", "20260101", "100000"),  # no es de la cartera
    )
    t = ci.estados_sap(s, claves(spark, "1400A", "1400B", "1400C", "1400D", "1400E", "1400F"))
    f = {r["key"]: r for r in texto_ts(t).collect()}
    assert set(f) == {"1400A", "1400B", "1400C", "1400E", "1400F"}  # D y FUERA no salen
    a = f["1400A"]
    assert (a["est_recibido"], a["fecha_recibido"]) == ("RECIBIDO", "2026-01-05 09:00:00")
    assert (a["est_devuelto"], a["fecha_devuelto"]) == ("DEVUELTO", "2026-01-10 23:59:59")
    b = f["1400B"]
    assert (b["est_recibido"], b["est_devuelto"], b["fecha_devuelto"]) == (None, "DEVUELTO PARCIAL", "2026-02-01 01:01:01")
    c = f["1400C"]
    assert (c["est_recibido"], c["est_devuelto"]) == (None, "RECIBIDO Y DEVUELTO")
    assert f["1400E"]["fecha_recibido"] == "2026-03-01 17:00:00"
    assert f["1400F"]["fecha_devuelto"] == "2026-04-01 00:00:00"


def test_sap_con_fecha_y_hora_de_otro_tipo(spark):
    # En otra capa la fecha podría venir como fecha y la hora como número.
    s = df(
        spark,
        [("1400", "A", "DEVUELTO", date(2026, 5, 6), 84239)],
        "sociedad string, referencia string, sd_a_estado string, fecha_sistema date, hora_sistema int",
    )
    r = texto_ts(ci.estados_sap(s, claves(spark, "1400A"))).collect()[0]
    assert r["fecha_devuelto"] == "2026-05-06 08:42:39"


def test_sap_con_columnas_de_mas_no_las_usa(spark):
    s = df(
        spark,
        [("1400", "A", "RECIBIDO", "20260101", "100000", "NOMBRE USUARIO")],
        "sociedad string, referencia string, sd_a_estado string, fecha_sistema string, hora_sistema string, nombre_usuario string",
    )
    t = ci.estados_sap(s.select(*ci.COLUMNAS_SAP), claves(spark, "1400A"))
    assert "nombre_usuario" not in t.columns and t.count() == 1


# ---------------------------------------------------------------------------- búsquedas en físicas y digitales
def test_tipo_devolucion_tipo_registro_y_detalle(spark):
    f = fd(
        spark,
        ("K1-1", "UNICO", "Digital", "Medico", "texto A", date(2026, 11, 1)),
        ("K3-3", "UNICO", "Fisico", "Medico", "  ", date(2026, 9, 1)),  # observación en blanco
        ("K4-4", "ULTIMA DEVOLUCION", "Fisico", "Medico", "obs fisico", date(2026, 10, 1)),
        ("K4-4", "UNICO", "Digital", "Administrativo", "obsD", date(2026, 11, 5)),  # dos tipos distintos
        ("K5-5", "DUPLICADO", "Digital", "Medico", "x", date(2026, 11, 1)),  # no es UNICO ni ULTIMA: no cuenta
        ("K6-6", "UNICO", "Fisico", "Medico", "o1", date(2026, 8, 1)),
        ("K6-6", "ULTIMA DEVOLUCION", "Fisico", "Medico", "o2", date(2026, 9, 1)),  # dos detalles distintos
    )
    filas = [{"referencia": f"K{i}", "encuentro": str(i), "key": f"1400K{i}"} for i in range(1, 7)]
    r = por_referencia(construir(spark, *filas, fisico_digital=f))
    assert (r["K1"]["tipo_devolucion"], r["K1"]["tipo_registro"], r["K1"]["detalle_devo_obs"]) == ("Medico", "Digital", "texto A")
    assert r["K1"]["fecha_devo_iafa"] == date(2026, 11, 1)
    for k in ("K2", "K5"):  # sin registros vigentes
        assert (r[k]["tipo_devolucion"], r[k]["tipo_registro"], r[k]["detalle_devo_obs"]) == (
            "Otro canal de ingreso", "Otro canal de ingreso", "No existe drive",
        )
        assert r[k]["fecha_devo_iafa"] is None
    assert (r["K3"]["tipo_devolucion"], r["K3"]["tipo_registro"], r["K3"]["detalle_devo_obs"]) == (
        "Medico", "Fisico", "Falta de observaciones - Drive",
    )
    # Dos tipos de devolución distintos: SELECTEDVALUE de DAX queda vacío y cae en "Por Clasificar".
    assert r["K4"]["tipo_devolucion"] == "Por Clasificar"
    assert r["K4"]["tipo_registro"] == "Digital"  # si alguno es digital, gana el digital
    assert r["K4"]["detalle_devo_obs"] == "obsD"
    assert r["K4"]["fecha_devo_iafa"] == date(2026, 11, 5)  # la mayor fecha de los registros vigentes
    assert (r["K6"]["tipo_devolucion"], r["K6"]["detalle_devo_obs"]) == ("Medico", "Por Clasificar")


# ---------------------------------------------------------------------------- reglas del PRD
def test_antiguedad_de_la_cosecha(spark):
    t = construir(
        spark,
        {"referencia": "A", "fecha_data": "2026-12-01 00:00:00"},  # 14 días
        {"referencia": "B", "fecha_data": "2026-06-18 00:00:00"},  # 180 días: todavía "< 180"
        {"referencia": "C", "fecha_data": "2026-06-17 00:00:00"},  # 181 días
        {"referencia": "D", "fecha_data": None},  # DAX compara un vacío con 180 y da "< 180"
    )
    r = por_referencia(t)
    assert (r["A"]["dias_diferencia"], r["A"]["rango_dias_cosecha"]) == (14, "< 180 Dias")
    assert r["B"]["rango_dias_cosecha"] == "< 180 Dias"
    assert (r["C"]["dias_diferencia"], r["C"]["rango_dias_cosecha"]) == (181, ">180 Dias")
    assert (r["D"]["dias_diferencia"], r["D"]["rango_dias_cosecha"]) == (None, "< 180 Dias")


@pytest.mark.parametrize(
    "garante, sede, dias, esperado",
    [
        ("RIMAC", "Vallesur", 90, 0.0), ("RIMAC", "Vallesur", 91, 0.02), ("RIMAC", "Vallesur", 151, 0.08),
        ("RIMAC", "Vallesur", 181, 0.10), ("rimac", "VALLESUR", 121, 0.04),
        ("RIMAC", "Delgado", 100, 0.10), ("RIMAC", "Oncocenter", 181, 0.50), ("RIMAC", "Camino Real", 130, 0.20),
        ("RIMAC", "GSP Trujillo", 500, 0.0),
        ("PACIFICO", "Delgado", 180, 0.0), ("PACIFICO", "Delgado", 365, 0.30), ("PACIFICO", "Delgado", 366, 1.0),
        ("MAPFRE", "Delgado", 546, 0.50), ("MAPFRE", "Delgado", 547, 1.0), ("MAPFRE", "Delgado", 200, 0.30),
        ("SEMEFA", "Delgado", 300, 0.30), ("SEMEFA", "Vallesur", 900, 0.0),
        ("LA POSITIVA", "Delgado", 900, 0.0), ("SANITAS", "Delgado", 900, 0.0), ("OTROS", "Delgado", 900, 0.0),
        ("OTRO GARANTE", "Delgado", 10, None),
        ("RIMAC", "Vallesur", None, 0.0),  # sin fecha de cosecha: DAX trata el vacío como 0
    ],
)
def test_penalidad(spark, garante, sede, dias, esperado):
    d = df(spark, [(garante, sede, dias)], "garante string, sede string, dias int")
    r = d.select(ci.penalidad(d["garante"], d["sede"], d["dias"]).alias("p")).collect()[0]["p"]
    assert r == esperado


@pytest.mark.parametrize(
    "garante, dias, iafa, devuelto, esperado",
    [
        ("RIMAC", 15, date(2026, 1, 1), None, "NO EXTEMPORÁNEO"),
        ("RIMAC", 16, date(2026, 1, 1), None, "EXTEMPORÁNEO"),
        (" Rímac ", 15, date(2026, 1, 1), None, "NO EXTEMPORÁNEO"),
        ("MAPFRE", 16, date(2026, 1, 1), None, "EXTEMPORÁNEO"),
        ("SANITAS", 0, date(2026, 1, 1), None, "NO EXTEMPORÁNEO"),
        ("PACÍFICO", 20, date(2026, 1, 1), None, "NO EXTEMPORÁNEO"),
        ("PACIFICO", 21, date(2026, 1, 1), None, "EXTEMPORÁNEO"),
        ("LA POSITIVA", 21, date(2026, 1, 1), None, "EXTEMPORÁNEO"),
        ("OTROS", 30, date(2026, 1, 1), None, "NO EXTEMPORÁNEO"),
        ("OTROS", 31, date(2026, 1, 1), None, "EXTEMPORÁNEO"),
        ("RIMAC", -1, date(2026, 1, 1), None, "REVISAR"),
        ("RIMAC", None, date(2026, 1, 1), None, "SOLO CONTEMPLA TRANSITO DEVOLUCIONES"),
        ("RIMAC", None, None, datetime(2026, 1, 1), "EXTEMPORANEO-SAP"),  # sin fecha del Drive pero con fecha de SAP
        ("RIMAC", 5, None, datetime(2026, 1, 1), "EXTEMPORANEO-SAP"),
    ],
)
def test_estado_dias_iafa(spark, garante, dias, iafa, devuelto, esperado):
    d = df(spark, [(garante, dias, iafa, devuelto)], "garante string, dias int, iafa date, devuelto timestamp")
    r = d.select(ci.estado_dias_iafa(d["garante"], d["dias"], d["iafa"], d["devuelto"]).alias("e")).collect()[0]["e"]
    assert r == esperado


def test_rango_de_dias_desde_la_devolucion(spark):
    dias = [None, 1, 30, 31, 60, 61, 90, 91, 120, 121, 180, 181]
    d = df(spark, [(x,) for x in dias], "dias int")
    r = [x["r"] for x in d.select(ci.rango_dias_trans_dev(d["dias"]).alias("r")).collect()]
    assert r == [
        None, "1. [1 - 30]", "1. [1 - 30]", "2. [31 - 60]", "2. [31 - 60]", "3. [61 - 90]", "3. [61 - 90]",
        "4. [91 - 120]", "4. [91 - 120]", "6. [121 - 180]", "6. [121 - 180]", "7. [Más de 181]",
    ]  # el PRD salta del 4 al 6


# ---------------------------------------------------------------------------- de punta a punta
def test_cruce_con_sap_y_fecha_de_devolucion(spark):
    s = sap(
        spark,
        ("1400", "01-0F774-0000001", "RECIBIDO", "20261001", "080000"),
        ("1400", "01-0F774-0000001", "DEVUELTO", "20261020", "100000"),
        ("1400", "01-0F774-0000002", "RECIBIDO", "20261001", "080000"),
        ("1400", "01-0F774-0000002", "DEVUELTO", "20261020", "100000"),
        ("1400", "01-0F774-0000003", "RECIBIDO", "20261001", "080000"),
    )
    f = fd(spark, ("01-0F774-0000001-11111111", "UNICO", "Digital", "Medico", "obs", date(2026, 10, 15)))
    filas = [
        {"referencia": "01-0F774-0000001", "key": "140001-0F774-0000001", "garante_homologado": "MAPFRE"},
        {"referencia": "01-0F774-0000002", "key": "140001-0F774-0000002", "garante_homologado": "RIMAC"},
        {"referencia": "01-0F774-0000003", "key": "140001-0F774-0000003", "garante_homologado": "RIMAC"},
        {"referencia": "01-0F774-0000004", "key": "140001-0F774-0000004", "garante_homologado": "RIMAC"},  # sin datos de SAP
    ]
    r = por_referencia(construir(spark, *filas, fisico_digital=f, sap_df=s))
    a = r["01-0F774-0000001"]
    # Con fecha del Drive: se usa esa (15-oct) y se cuenta desde el recibido (1-oct): 14 días, dentro del plazo de 15.
    assert a["fecha_dev_sap_drive"] == "2026-10-15 00:00:00"
    assert (a["dias_trans_dev_sap_drive"], a["estado_dias_iafa"]) == (14, "NO EXTEMPORÁNEO")
    assert a["rango_dias_trans_dev"] == "3. [61 - 90]"  # 61 días hasta el 15-dic
    assert (a["est_recibido"], a["est_devuelto"]) == ("RECIBIDO", "DEVUELTO")
    # Sin fecha del Drive: se usa la devolución de SAP, y por eso queda como extemporáneo de SAP.
    b = r["01-0F774-0000002"]
    assert b["fecha_dev_sap_drive"] == "2026-10-20 10:00:00"
    assert (b["dias_trans_dev_sap_drive"], b["estado_dias_iafa"]) == (19, "EXTEMPORANEO-SAP")
    # Solo recibido en SAP: no hay fecha de devolución, así que no hay días.
    c = r["01-0F774-0000003"]
    assert (c["fecha_dev_sap_drive"], c["dias_trans_dev_sap_drive"]) == (None, None)
    assert (c["estado_dias_iafa"], c["rango_dias_trans_dev"]) == ("SOLO CONTEMPLA TRANSITO DEVOLUCIONES", None)
    d = r["01-0F774-0000004"]
    assert (d["est_recibido"], d["est_devuelto"], d["fecha_devuelto"]) == (None, None, None)


def test_columnas_finales_y_sin_datos_personales(spark):
    t = construir(spark, {})
    assert tuple(t.columns) == ci.COLUMNAS
    assert not set(PERSONALES) & set(t.columns)
    assert {r["fecha_corte"] for r in t.select("fecha_corte").collect()} == {FECHA_CORTE}
