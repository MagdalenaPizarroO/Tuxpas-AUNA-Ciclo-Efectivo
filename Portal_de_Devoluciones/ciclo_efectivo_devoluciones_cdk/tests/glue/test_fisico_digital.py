"""fact_devolucion_fisico_digital: reglas de la tabla 4_BD_FISICO_DIGITAL del PRD, con datos sintéticos.

No necesita la extracción local: arma tablas pequeñas con el mismo esquema que deja el staging.
"""
from datetime import date, datetime
from pathlib import Path

import pytest

from devoluciones_analytics import fisico_digital as fd
from devoluciones_analytics import pipeline, pipeline_xlsx, xlsx_staging

from ._datos import df

FECHA_CORTE = date(2026, 12, 15)
DESDE = date(2026, 8, 10)
DICCIONARIO = Path(__file__).resolve().parents[2] / "config" / "diccionario_motivos.csv"


@pytest.fixture(scope="module", autouse=True)
def _como_en_el_job(spark):
    """El job desactiva el modo ANSI: un cast inválido da NULL, igual que TRY_CAST en Athena."""
    pipeline.configurar_spark(spark)


def portal(spark, casos, facturas, cartas):
    """Staging mínimo del portal. casos: (id, id_invoice, id_carta, tipo, fecha_carta, fecha_recep, activo)."""
    return {
        "invoice_cases": df(
            spark,
            [(c[0], c[1], c[2], c[3], c[4], c[5], c[6]) for c in casos],
            "id_caso string, id_invoice string, id_return_letter string, id_reason_type string, "
            "fecha_carta date, fecha_recepcion_factura date, es_activo boolean",
        ),
        "invoices": df(
            spark,
            facturas,
            "id_invoice string, invoice_number_normalized string, omni_encounter string, id_site string, "
            "id_insurance_company string, omni_head_quarter string, omni_attention_type string, "
            "omni_last_invoice_status string, monto double, fecha_recepcion_aseguradora date",
        ),
        "return_letters": df(spark, cartas, "id_carta string, ts_carta timestamp"),
        "sites": df(spark, [("1", "Delgado"), ("2", "Vallesur")], "id_site string, name string"),
        "insurance_companies": df(
            spark,
            [("1", "Pacífico EPS"), ("2", "Rimac Seguros"), ("3", "La Protectora")],
            "id_insurance_company string, name string",
        ),
        "reason_types": df(spark, [("1", "Médico"), ("2", "Administrativo")], "id_reason_type string, description string"),
    }


def fisicas_crudo(spark, filas):
    """Hoja FISICO GENERAL tal como queda en stage: encuentro como double y fechas e importes como texto."""
    return df(
        spark,
        filas,
        "sede string, compania string, factura string, encuentro double, importe_con_igv string, "
        "fecha_de_recepcion_de_factura string, fecha_de_carta_de_la_iafas_fecha_de_recepcion_del_expediente timestamp, "
        "tipo_devolucion string, detalle string",
    )


def ci_crudo(spark, filas):
    return df(
        spark,
        filas,
        "referencia string, encuentro string, estado_actual_cartera string, estado_actual_responsable string",
    )


def diccionario(spark):
    return pipeline_xlsx.leer_diccionario(spark, str(DICCIONARIO))


def construir(spark, stg, obs=None, fisicas=None, ci=None, desde=DESDE):
    obs = obs or df(spark, [], "id_caso string, observacion_detalle string")
    fisicas = fisicas or fisicas_crudo(spark, [])
    ci = ci or ci_crudo(spark, [])
    xlsx = {
        xlsx_staging.TABLA_DEVO_FISICAS: xlsx_staging.stg_devo_fisicas(fisicas),
        xlsx_staging.TABLA_CI: xlsx_staging.stg_ci(ci),
    }
    return fd.construir(stg, obs, xlsx, diccionario(spark), FECHA_CORTE, desde)[fd.TABLA]


def filas(tabla):
    return {(r["tipo_registro"], r["id_caso"] or r["key_encuentro"]): r.asDict() for r in tabla.collect()}


@pytest.fixture(scope="module")
def stg_base(spark):
    casos = [
        ("c1", "i1", "l1", "1", date(2026, 8, 11), date(2026, 8, 1), True),  # médico, dentro del rango
        ("c2", "i2", "l2", "2", date(2026, 9, 1), None, True),  # administrativo, fecha de recepción vacía
        ("c3", "i3", "l3", "1", date(2026, 9, 2), date(2026, 8, 20), False),  # desactivado: queda fuera
        ("c4", "i4", "l4", "1", date(2026, 7, 1), date(2026, 6, 1), True),  # carta anterior al 10-ago: queda fuera
        ("c5", "i5", "l5", "2", date(2026, 8, 10), date(2026, 8, 5), True),  # justo el 10-ago: entra
    ]
    facturas = [
        ("i1", "01-0F774-0000001", "11111111", "1", "1", "CLINICA DELGADO", "CEX", "RECIBIDO", 100.5, date(2026, 8, 2)),
        ("i2", "01-0F774-0000002", "22222222", "2", "2", "CLINICA VALLE SUR", "URG", "DEVUELTO", 200.0, date(2026, 8, 30)),
        ("i3", "01-0F774-0000003", "33333333", "1", "1", "CLINICA DELGADO", "HOSP", "RECIBIDO", 300.0, None),
        ("i4", "01-0F774-0000004", "44444444", "1", "1", "CLINICA DELGADO", "CEX", "RECIBIDO", 400.0, None),
        ("i5", "01-0F774-0000005", "55555555", "2", "3", "OF: BELLAVISTA", None, None, None, None),
    ]
    cartas = [
        ("l1", datetime(2026, 8, 11, 2, 0)),
        ("l2", datetime(2026, 9, 1, 15, 0)),
        ("l3", datetime(2026, 9, 2, 15, 0)),
        ("l4", datetime(2026, 7, 1, 15, 0)),
        ("l5", datetime(2026, 8, 10, 0, 30)),
    ]
    return portal(spark, casos, facturas, cartas)


def test_pata_digital_filtra_activos_y_desde_el_10_ago(spark, stg_base):
    t = construir(spark, stg_base)
    digitales = {r["id_caso"] for r in t.where("tipo_registro = 'Digital'").collect()}
    assert digitales == {"c1", "c2", "c5"}  # c3 desactivado, c4 anterior al 10-ago


def test_pata_digital_columnas(spark, stg_base):
    f = filas(construir(spark, stg_base))
    c1 = f[("Digital", "c1")]
    assert c1["key_encuentro"] == "01-0F774-0000001-11111111"
    assert (c1["sede"], c1["sede_inst"]) == ("Delgado", "CLINICA DELGADO")
    assert c1["importe_con_igv"] == 100.5
    assert (c1["garante"], c1["garante_hom"], c1["garante_ok"]) == ("Pacífico EPS", "Pacifico", "Pacifico")
    assert c1["tipo_devolucion"] == "Medico"  # sin tilde, como el Power Query del PRD
    assert c1["tipo_encuentro"] == "CONSULTAS EXTERNAS"
    assert c1["estado_sap"] == "RECIBIDO"
    assert c1["fecha_devo_iafa"] == date(2026, 8, 11)
    assert c1["fecha_devolucion"] == date(2026, 8, 11)  # fecha de la carta tal como viene del portal (UTC)
    assert f[("Digital", "c2")]["tipo_encuentro"] == "EMERGENCIA"
    assert f[("Digital", "c2")]["tipo_devolucion"] == "Administrativo"


def test_fecha_de_recepcion_se_completa_con_la_de_sap(spark, stg_base):
    f = filas(construir(spark, stg_base))
    assert f[("Digital", "c1")]["fecha_recibido_iafa"] == date(2026, 8, 1)  # la del portal manda
    assert f[("Digital", "c2")]["fecha_recibido_iafa"] == date(2026, 8, 30)  # vacía en el portal: usa SAP
    assert f[("Digital", "c5")]["tipo_encuentro"] is None  # sin tipo de atención


def test_pata_fisica_tipos_como_el_power_query_del_prd(spark, stg_base):
    fis = fisicas_crudo(
        spark,
        [
            ("Delgado", "LA POSITIVA", "01-0F119-0005052", 25265181.0, "1461.26", "2025-11-30 00:00:00",
             datetime(2026, 1, 2), "Administrativo", "FALTA CARTA"),
            ("Delgado", "RIMAC", "01-0F119-0005053", 25265182.0, "2026-01-15 00:00:00", None, None, "Medico", None),
            ("Delgado", "MAPFRE", "01-0F119-0005054", 25265183.0, "no es numero", "texto", None, "Medico", None),
            ("Delgado", "MAPFRE", "01-0F119-0005055", None, "10", None, None, "Medico", None),  # sin encuentro: se descarta
        ],
    )
    f = filas(construir(spark, stg_base, fisicas=fis))
    fisicos = {k[1]: v for k, v in f.items() if k[0] == "Fisico"}
    assert set(fisicos) == {
        "01-0F119-0005052-25265181", "01-0F119-0005053-25265182", "01-0F119-0005054-25265183",
    }
    a = fisicos["01-0F119-0005052-25265181"]
    assert a["encuentro"] == "25265181"  # sin ".0" ni notación científica
    assert a["importe_con_igv"] == 1461.26
    assert a["fecha_recibido_iafa"] == date(2025, 11, 30)
    assert a["fecha_devo_iafa"] == date(2026, 1, 2)
    assert (a["tipo_encuentro"], a["estado_sap"], a["id_caso"]) == (None, None, None)
    assert abs(fisicos["01-0F119-0005053-25265182"]["importe_con_igv"] - 2026.01) < 1e-9  # fecha: año + mes/100
    assert fisicos["01-0F119-0005054-25265183"]["importe_con_igv"] is None
    assert fisicos["01-0F119-0005054-25265183"]["fecha_recibido_iafa"] is None


def test_garante_pacifico_con_y_sin_tilde(spark, stg_base):
    # El PRD busca "pacífico" con tilde en las digitales y "pacifico" sin tilde en las físicas.
    fis = fisicas_crudo(
        spark,
        [
            ("Delgado", "PACÍFICO EPS", "01-0F119-0000001", 1.0, "1", None, None, "Medico", None),
            ("Delgado", "PACIFICO SEGUROS", "01-0F119-0000002", 2.0, "1", None, None, "Medico", None),
            ("Delgado", "Serv Agua Potab y Alcant de Lima-Sedapal", "01-0F119-0000003", 3.0, "1", None, None, "Medico", None),
        ],
    )
    f = {k[1]: v for k, v in filas(construir(spark, stg_base, fisicas=fis)).items() if k[0] == "Fisico"}
    assert f["01-0F119-0000001-1"]["garante_hom"] == "Otros"  # con tilde no coincide en las físicas
    assert f["01-0F119-0000001-1"]["garante_ok"] == "Pacifico"  # "Garante - ok" sí quita las tildes
    assert f["01-0F119-0000002-2"]["garante_hom"] == "Pacifico"
    assert f["01-0F119-0000003-3"]["garante_hom"] == "Otros"
    assert f["01-0F119-0000003-3"]["garante_ok"] == "La Protectora"


def test_estado_enc(spark, stg_base):
    casos = [
        ("c1", "i1", "l1", "1", date(2026, 8, 20), None, True),
        ("c2", "i1", "l2", "1", date(2026, 9, 20), None, True),  # misma factura y encuentro, carta más reciente
        ("c3", "i3", "l3", "1", None, None, True),
        ("c4", "i3", "l4", "2", None, None, True),  # misma clave, ambas sin fecha
        ("c5", "i5", "l5", "2", date(2026, 9, 1), None, True),
    ]
    facturas = [
        ("i1", "01-0F774-0000001", "11111111", "1", "1", "X", "CEX", "RECIBIDO", 1.0, None),
        ("i3", "01-0F774-0000003", "33333333", "1", "1", "X", "CEX", "RECIBIDO", 1.0, None),
        ("i5", "01-0F774-0000005", "55555555", "1", "1", "X", "CEX", "RECIBIDO", 1.0, None),
    ]
    cartas = [(f"l{i}", datetime(2026, 9, i, 12, 0)) for i in range(1, 6)]
    fis = fisicas_crudo(
        spark,
        [
            ("D", "RIMAC", "01-0F774-0000005", 55555555.0, "1", None, datetime(2026, 9, 1), "Medico", None),  # misma clave que c5
        ],
    )
    t = construir(spark, portal(spark, casos, facturas, cartas), fisicas=fis)
    f = filas(t)
    assert f[("Digital", "c1")]["estado_enc"] == "DUPLICADO"
    assert f[("Digital", "c2")]["estado_enc"] == "ULTIMA DEVOLUCION"
    # Sin fecha en ambas: BLANK = BLANK es verdadero en DAX, las dos quedan como última.
    assert f[("Digital", "c3")]["estado_enc"] == "ULTIMA DEVOLUCION"
    assert f[("Digital", "c4")]["estado_enc"] == "ULTIMA DEVOLUCION"
    # Cada tipo de registro cuenta por separado, como en el PRD: c5 y la física con la misma clave son UNICO.
    assert f[("Digital", "c5")]["estado_enc"] == "UNICO"
    assert f[("Fisico", "01-0F774-0000005-55555555")]["estado_enc"] == "UNICO"


def test_cartera_y_estatus(spark, stg_base):
    ci = ci_crudo(
        spark,
        [
            ("01-0F774-0000001", "11111111", "VENCIDA", "COBRANZA"),
            ("01-0F774-0000002", "22222222", "AL DIA", "CONFLICTO A"),
            ("01-0F774-0000002", "22222222", "AL DIA", "CONFLICTO B"),  # mismo valor de cartera, responsable distinto
        ],
    )
    f = filas(construir(spark, stg_base, ci=ci))
    c1, c2, c5 = f[("Digital", "c1")], f[("Digital", "c2")], f[("Digital", "c5")]
    assert (c1["estado_cartera"], c1["estatus_expediente"]) == ("VENCIDA", "Pendiente")
    # LOOKUPVALUE con valores distintos para la misma clave no devuelve nada.
    assert c2["estado_cartera"] == "AL DIA"
    assert c2["estatus_expediente"] == "Resuelto"
    assert (c5["estado_cartera"], c5["estatus_expediente"]) == (None, "Resuelto")  # sin fila en cartera


def test_observacion_normalizada_y_motivo_homologado(spark, stg_base):
    obs = df(
        spark,
        [
            ("c1", "Diagnóstico NO es\n  emergencia, favor revisar\u00a0"),
            ("c2", None),
            ("c5", "texto sin ninguna regla"),
        ],
        "id_caso string, observacion_detalle string",
    )
    f = filas(construir(spark, stg_base, obs=obs))
    assert f[("Digital", "c1")]["observacion_normalizada"] == "DIAGNOSTICO NO ES EMERGENCIA, FAVOR REVISAR"
    assert f[("Digital", "c1")]["motivo_homologado"] == "Atención no califica como emergencia"
    assert f[("Digital", "c2")]["observacion_normalizada"] == ""
    assert f[("Digital", "c2")]["motivo_homologado"] == "SIN OBSERVACION"
    assert f[("Digital", "c5")]["motivo_homologado"] == "POR VALIDAR"


def test_motivo_homologado_elige_la_regla_de_menor_prioridad(spark, stg_base):
    # "MEDICAMENTO NO PERTINENTE" (prioridad 14) y "PROCEDIMIENTO NO PERTINENTE" (24) aparecen juntas.
    obs = df(
        spark,
        [("c1", "MEDICAMENTO NO PERTINENTE y PROCEDIMIENTO NO PERTINENTE")],
        "id_caso string, observacion_detalle string",
    )
    f = filas(construir(spark, stg_base, obs=obs))
    assert f[("Digital", "c1")]["motivo_homologado"] == "Medicamento no pertinente o duplicado"


def test_el_diccionario_del_proyecto_tiene_las_54_reglas(spark):
    d = diccionario(spark)
    assert d.count() == 54
    assert sorted(int(r["prioridad"]) for r in d.select("prioridad").collect()) == list(range(1, 55))
    assert {"prioridad", "palabra_clave", "motivo_homologado"} <= set(d.columns)
    assert d.where("palabra_clave is null or trim(palabra_clave) = ''").count() == 0


def test_columnas_finales_y_sin_datos_personales(spark, stg_base):
    t = construir(spark, stg_base)
    assert tuple(t.columns) == fd.COLUMNAS
    prohibidas = {"datos_paciente", "nombre_paciente", "dni", "usuario", "persona_asignada", "omni_patient_name"}
    assert not prohibidas & set(t.columns)
    assert set(r["fecha_corte"] for r in t.select("fecha_corte").distinct().collect()) == {FECHA_CORTE}


def test_importe_fisicas_regla_del_prd(spark):
    t = xlsx_staging.stg_devo_fisicas(
        fisicas_crudo(
            spark,
            [
                ("S", "C", "F1", 1.0, "  500  ", None, None, "M", None),
                ("S", "C", "F2", 2.0, "2026-03-31", None, None, "M", None),
                ("S", "C", "F3", 3.0, "", None, None, "M", None),
                ("S", "C", "F4", 4.0, None, None, None, "M", None),
                ("S", "C", "F5", 5.0, "S/ 125.50", None, None, "M", None),
                ("S", "C", "F6", 6.0, "S/ 1,234.56", None, None, "M", None),
                ("S", "C", "F7", 7.0, "12,345.60", None, None, "M", None),
                ("S", "C", "F8", 8.0, "S/. 99", None, None, "M", None),
                ("S", "C", "F9", 9.0, "1,23", None, None, "M", None),  # coma que no es de miles: no es un número válido
            ],
        )
    )
    valores = {r["factura"]: r["importe_con_igv"] for r in t.collect()}
    assert valores["F1"] == 500.0
    assert abs(valores["F2"] - 2026.03) < 1e-9
    assert valores["F3"] is None and valores["F4"] is None
    assert valores["F5"] == 125.5  # texto con moneda en el xlsx; el Google Sheet del PRD lo entrega como número
    assert valores["F6"] == 1234.56
    assert valores["F7"] == 12345.6
    assert valores["F8"] == 99.0
    assert valores["F9"] is None