"""fact_envio_auditoria: columnas del modelo del tablero PRD para 3_Envio_AMedica, con datos sintéticos."""
from datetime import date, timedelta

import pytest

from devoluciones_analytics import envio_auditoria as ea
from devoluciones_analytics import pipeline, xlsx_staging

from ._datos import df

FECHA_CORTE = date(2026, 12, 15)

TEXTO = (
    "tipo_atencion", "tipo_factura", "sede", "compania", "garante_homologado", "estado_parcial", "n_factura",
    "encuentro", "fecha_de_atencion", "validacion_monto", "contingente", "fecha_envio_auditoria", "mes_envio",
    "estado_final", "respuesta_en_zentra", "fecha_de_rpta_de_auditoria", "validacion_del_archivo", "tipo_de_encuentro",
    "tipo_de_atencion", "tiene_codigos_multiples", "fecha_de_recepcion_de_expendientes", "fecha_de_envio_medico_auna",
    "fecha_de_redireccion", "tipo_de_encuentro_2", "fecha_resolucion", "mes", "estado_respuesta", "rango_dias",
    "rango_monto", "pacifico_rm", "validar_data",
) + tuple("abcdefghijklmno")
# Columnas que el staging no debe dejar pasar (datos de pacientes, nombres de médicos y textos libres).
PERSONALES = ("datos_paciente", "hc_paciente", "medico_auditor", "medico_redirigido", "observacion", "concatenado", "cometario")
NUMEROS = ("importe_con_igv", "dias_de_resolucion")

BASE = {
    "tipo_atencion": "NO ONCOLOGICO", "tipo_factura": "DIGITAL", "sede": "Delgado", "compania": "MAPFRE EPS",
    "garante_homologado": "MAPFRE", "n_factura": "01-0F774-0000001", "encuentro": "11111111.0",
    "fecha_de_atencion": "2026-12-10 00:00:00", "fecha_envio_auditoria": "2026-12-01 00:00:00",
    "estado_respuesta": "RESUELTO", "validacion_del_archivo": "CONFORME", "importe_con_igv": 100.0,
    "fecha_resolucion": "2026-12-03 00:00:00",
}


def crudo(spark, *filas):
    """Hoja BASE GENERAL tal como queda en stage: fechas como texto (o fecha) y encuentro con decimales."""
    columnas = [(c, "string") for c in TEXTO + PERSONALES] + [(c, "double") for c in NUMEROS]
    filas = [{**{c: None for c, _ in columnas}, **BASE, **f} for f in filas]
    esquema = ", ".join(f"{c} {t}" for c, t in columnas)
    return df(spark, [tuple(f[c] for c, _ in columnas) for f in filas], esquema)


def fd(spark, *filas):
    """fact_devolucion_fisico_digital reducida a lo que usa fact_envio_auditoria."""
    return df(
        spark, filas,
        "key_encuentro string, estado_enc string, tipo_registro string, fecha_devo_iafa date, observacion_detalle string",
    )


def construir(spark, *filas, fisico_digital=None):
    fisico_digital = fisico_digital if fisico_digital is not None else fd(spark)
    return ea.construir(xlsx_staging.stg_envio(crudo(spark, *filas)), fisico_digital, FECHA_CORTE)[ea.TABLA]


def por(t, columna, **filtro):
    """Valores de una columna para las filas que cumplen el filtro, ordenados por fecha de envío."""
    salida = [r for r in t.collect() if all(r[k] == v for k, v in filtro.items())]
    salida.sort(key=lambda r: (r["fecha_envio_auditoria"] is None, r["fecha_envio_auditoria"]))
    return [r[columna] for r in salida]


@pytest.fixture(scope="module", autouse=True)
def _como_en_el_job(spark):
    pipeline.configurar_spark(spark)


def test_staging_tipos_y_filas(spark):
    t = xlsx_staging.stg_envio(
        crudo(
            spark,
            {"n_factura": "F1", "fecha_de_atencion": "2026-01-05 00:00:00"},
            {"n_factura": "F2", "fecha_de_atencion": "23/01/2026", "encuentro": "22222222"},
            {"n_factura": "F3", "fecha_de_atencion": "#N/A", "fecha_de_rpta_de_auditoria": "devoluciones@correo.org"},
            {"n_factura": "F4", "fecha_de_atencion": "1/2/2026", "fecha_de_rpta_de_auditoria": "05/12/2026"},
            {"n_factura": "F5", "tipo_atencion": None},  # sin tipo de atención: el PRD la descarta
            {"n_factura": "F6", "tipo_atencion": "  "},
        )
    )
    f = {r["n_factura"]: r for r in t.collect()}
    assert set(f) == {"F1", "F2", "F3", "F4"}
    assert f["F1"]["encuentro"] == "11111111"  # sin ".0"
    assert f["F1"]["fecha_de_atencion"] == date(2026, 1, 5)
    assert f["F2"]["fecha_de_atencion"] == date(2026, 1, 23)  # texto día/mes/año
    assert f["F3"]["fecha_de_atencion"] is None  # "#N/A" no es fecha
    assert f["F4"]["fecha_de_atencion"] == date(2026, 2, 1)  # 1 de febrero, no 2 de enero
    assert f["F3"]["fecha_rpta_auditoria"] is None  # un correo no es una fecha
    assert f["F4"]["fecha_rpta_auditoria"] == date(2026, 12, 5)
    # datos_paciente sí se conserva: el tablero lo muestra. El resto de los datos personales no pasa.
    assert not (set(PERSONALES) - {"datos_paciente"}) & set(t.columns)
    assert "datos_paciente" in t.columns
    assert "fecha_de_rpta_de_auditoria" not in t.columns  # trae correos


def test_clave_y_columnas_finales(spark):
    t = construir(spark, {})
    assert tuple(t.columns) == ea.COLUMNAS
    assert not set(PERSONALES) & set(t.columns)
    r = t.collect()[0]
    assert r["key_encuentro"] == "01-0F774-0000001-11111111"
    assert r["fecha_corte"] == FECHA_CORTE


def test_rango_30_fdev_con_fecha_vacia_es_menor_a_30(spark):
    t = construir(
        spark,
        {"n_factura": "A", "fecha_de_atencion": "2026-12-10 00:00:00"},  # 5 días
        {"n_factura": "B", "fecha_de_atencion": "2026-11-15 00:00:00"},  # 30 días: ya no es < 30
        {"n_factura": "C", "fecha_de_atencion": "2026-10-01 00:00:00"},
        {"n_factura": "D", "fecha_de_atencion": None},  # DAX compara un vacío con 30
    )
    assert {r["n_factura"]: r["rango_30_fdev"] for r in t.collect()} == {
        "A": "[< 30]", "B": "[> 30]", "C": "[> 30]", "D": "[< 30]",
    }


def test_rango_importe_con_las_etiquetas_del_prd(spark):
    importes = {"A": 500.0, "B": 500.01, "C": 2500.0, "D": 2500.01, "E": 10000.0, "F": 10000.01, "G": None}
    t = construir(spark, *[{"n_factura": k, "importe_con_igv": v} for k, v in importes.items()])
    assert {r["n_factura"]: r["rango_importe"] for r in t.collect()} == {
        "A": "2. [0 - 500]", "B": "3. [501 - 2,500]", "C": "3. [501 - 2,500]", "D": "3. [2501 - 10,000]",
        "E": "3. [2501 - 10,000]", "F": "4. [ + 10001]", "G": None,
    }


def test_tiempo_de_respuesta_garante_y_sociedad(spark):
    t = construir(
        spark,
        {"n_factura": "A", "fecha_envio_auditoria": "2026-12-01", "fecha_resolucion": "2026-12-04", "garante_homologado": "PACIFICO SEGUROS", "sede": " Servimédicos "},
        {"n_factura": "B", "fecha_resolucion": None, "garante_homologado": "PACÍFICO EPS", "sede": "GSP Trujillo"},
        {"n_factura": "C", "garante_homologado": "RIMAC EPS", "sede": "Of: Bellavista (207)"},
        {"n_factura": "D", "garante_homologado": None, "sede": "AUNA GUARDIA CIVIL"},
    )
    f = {r["n_factura"]: r for r in t.collect()}
    assert f["A"]["tiempo_respuesta_aud_medica"] == 3
    assert f["B"]["tiempo_respuesta_aud_medica"] is None
    assert (f["A"]["garante_filtro"], f["B"]["garante_filtro"], f["C"]["garante_filtro"], f["D"]["garante_filtro"]) == (
        "Pacifico", "Otros", "Rimac", "Otros",  # sin tilde coincide; con tilde no, como en el PRD
    )
    assert f["A"]["sociedad"] == "1610"
    assert f["B"]["sociedad"] == "1630"
    assert f["C"]["sociedad"] is None  # no está en el mapa del PRD
    assert f["D"]["sociedad"] == "1210"


def test_rango_fecha_resuelto(spark):
    def dias(n):  # fecha de envío n días antes del corte
        return (FECHA_CORTE - timedelta(days=n)).isoformat()

    casos = {
        "A": ("RESUELTO", dias(3)), "B": ("sin resolver", dias(3)), "C": ("SIN RESOLVER", dias(10)),
        "D": ("SIN RESOLVER", dias(20)), "E": ("SIN RESOLVER", dias(30)), "F": ("SIN RESOLVER", dias(60)),
        "G": ("SIN RESOLVER", None), "H": ("SIN RESOLVER", "2026-12-20 00:00:00"), "I": (None, dias(3)),
    }
    t = construir(spark, *[{"n_factura": k, "estado_respuesta": e, "fecha_envio_auditoria": d} for k, (e, d) in casos.items()])
    assert {r["n_factura"]: r["rango_fecha_resuelto"] for r in t.collect()} == {
        "A": "0.[Ya resuelto]", "B": "1.[0-7 días]", "C": "2.[8-14 días]", "D": "3.[15-21 días]", "E": "4.[22-30]",
        "F": "5.[Mas 60 Dias]", "G": "Sin fecha", "H": "Fecha futura", "I": None,
    }


def test_validacion_estado_drive(spark):
    def fila(clave, envio, estado):
        return {"n_factura": clave, "fecha_envio_auditoria": envio, "estado_respuesta": estado}

    t = construir(
        spark,
        fila("K1", "2026-12-01", "RESUELTO"),
        fila("K2", "2026-12-01", "RESUELTO"), fila("K2", "2026-12-05", "RESUELTO"),
        fila("K3", "2026-12-01", "SIN RESOLVER"), fila("K3", "2026-12-05", "RESUELTO"),
        fila("K4", "2026-12-01", "RESUELTO"), fila("K4", "2026-12-05", "SIN RESOLVER"),
    )
    assert por(t, "validacion_estado_drive", n_factura="K1") == ["UNICO"]
    assert por(t, "validacion_estado_drive", n_factura="K2") == ["ACTUALIZADO", "ACTUALIZADO"]
    assert por(t, "validacion_estado_drive", n_factura="K3") == ["PENDIENTE ACTUALIZAR DRIVE", "ACTUALIZADO"]
    assert por(t, "validacion_estado_drive", n_factura="K4") == ["DUPLICADO", "POR CERRAR ESTATUS"]


def test_alerta_de_secuencia(spark):
    def fila(clave, envio, validacion):
        return {"n_factura": clave, "fecha_envio_auditoria": envio, "validacion_del_archivo": validacion}

    t = construir(
        spark,
        fila("A", "2026-12-01", "CONFORME"),
        fila("B", "2026-12-01", "NO CONFORME"), fila("B", "2026-12-05", "CONFORME"),
        fila("C", "2026-12-01", "CONFORME"), fila("C", "2026-12-05", "NO CONFORME"),
        fila("D", "2026-12-01", None),
        fila("E", None, "CONFORME"),
        fila("F", "2026-12-01", " conforme2 "),
        fila("G", "2026-12-01", "OTRO TEXTO"),
    )
    a = lambda k: por(t, "alerta_secuencia_validacion", n_factura=k)  # noqa: E731
    g = lambda k: por(t, "alerta_secuencia_grupo", n_factura=k)  # noqa: E731
    assert a("A") == ["SIN CAMBIO DE SECUENCIA - CONFORME"] and g("A") == ["CONFORME"]
    assert a("B") == ["NO CONFORME A CONFORME - NO CONFORME", "NO CONFORME A CONFORME - CONFORME"]
    assert g("B") == ["NO CONFORME", "CONFORME"]
    assert a("C") == ["ALERTA: CONFORME A NO CONFORME"] * 2 and g("C") == ["NO CONFORME"] * 2
    assert a("D") == ["POR ASIGNAR"] and g("D") == ["POR ASIGNAR"]
    assert a("E") == ["SIN FECHA DE ENVÍO"]
    assert a("F") == ["SIN CAMBIO DE SECUENCIA - CONFORME"]  # CONFORME2 cuenta como conforme; el TRIM de DAX quita espacios
    assert a("G") == ["OTROS"]


def test_estado_enc(spark):
    t = construir(
        spark,
        {"n_factura": "U"},
        {"n_factura": "D", "fecha_envio_auditoria": "2026-12-01"},
        {"n_factura": "D", "fecha_envio_auditoria": "2026-12-05", "fecha_de_rpta_de_auditoria": "05/12/2026"},
        {"n_factura": "X", "fecha_envio_auditoria": "2026-12-01", "fecha_de_rpta_de_auditoria": "correo@auna.org"},
        {"n_factura": "X", "fecha_envio_auditoria": "2026-12-05"},
    )
    assert por(t, "estado_enc", n_factura="U") == ["UNICO"]
    assert por(t, "estado_enc", n_factura="D") == ["DUPLICADO", "ULTIMA DEVOLUCION"]
    # La fecha de respuesta casi siempre está vacía: sin ella, nadie llega a "ULTIMA DEVOLUCION".
    assert por(t, "estado_enc", n_factura="X") == ["DUPLICADO", "DUPLICADO"]


def test_observaciones_y_fecha_devo_iafa_salen_de_fisico_digital(spark):
    d = fd(
        spark,
        # K1: solo el físico es UNICO o ULTIMA; el digital es DUPLICADO y no cuenta
        ("01-0F774-0000001-11111111", "UNICO", "Fisico", date(2026, 9, 1), "obs fisico"),
        ("01-0F774-0000001-11111111", "DUPLICADO", "Digital", date(2026, 10, 1), "obs digital"),
        # K2: los dos cuentan; a igualdad se prefiere el digital, y la fecha es la mayor
        ("01-0F774-0000002-22222222", "ULTIMA DEVOLUCION", "Fisico", date(2026, 11, 1), "obs fisico 2"),
        ("01-0F774-0000002-22222222", "UNICO", "Digital", date(2026, 8, 1), "obs digital 2"),
    )
    t = construir(
        spark,
        {"n_factura": "01-0F774-0000001", "encuentro": "11111111.0"},
        {"n_factura": "01-0F774-0000002", "encuentro": "22222222"},
        {"n_factura": "01-0F774-0000003", "encuentro": "33333333"},
        fisico_digital=d,
    )
    f = {r["n_factura"]: r for r in t.collect()}
    assert (f["01-0F774-0000001"]["observaciones"], f["01-0F774-0000001"]["fecha_devo_iafa"]) == ("obs fisico", date(2026, 9, 1))
    assert (f["01-0F774-0000002"]["observaciones"], f["01-0F774-0000002"]["fecha_devo_iafa"]) == ("obs digital 2", date(2026, 11, 1))
    assert (f["01-0F774-0000003"]["observaciones"], f["01-0F774-0000003"]["fecha_devo_iafa"]) == (None, None)
