"""El job en PySpark debe reproducir los resultados validados en Athena (capa_analitica/validacion_*.sql).

Valores esperados: partición 2026/11/19/run_06, casos activos salvo que se indique otra cosa.
"""

from datetime import date

import pytest
from pyspark.sql import functions as F


def contar(df, condicion=None):
    return df.count() if condicion is None else df.where(condicion).count()


def distribucion(df, columna, condicion=None):
    if condicion is not None:
        df = df.where(condicion)
    return {fila[columna]: fila["n"] for fila in df.groupBy(columna).agg(F.count(F.lit(1)).alias("n")).collect()}


def suma(df, columna, condicion=None):
    if condicion is not None:
        df = df.where(condicion)
    return df.agg(F.sum(columna).alias("s")).collect()[0]["s"]


def activo():
    return F.col("es_activo")


# ---------------- Dimensiones ----------------

@pytest.mark.parametrize(
    "tabla, filas",
    [
        ("dim_estado_flujo", 8), ("dim_aseguradora", 16), ("dim_sede", 7), ("dim_sede_omni", 13),
        ("dim_tipo_devolucion", 2), ("dim_canal", 2), ("dim_observacion", 4), ("dim_tipo_atencion", 4),
        ("dim_estado_sap", 5), ("dim_usuario", 70), ("dim_fecha", 365),
    ],
)
def test_filas_de_dimensiones(tablas, tabla, filas):
    assert contar(tablas[tabla]) == filas


def test_segmentos_roles_y_estado_negocio(tablas):
    filas = {f["id_estado"]: f for f in tablas["dim_estado_flujo"].collect()}
    segmentos = {}
    for f in filas.values():
        segmentos.setdefault(f["segmento"], set()).add(f["id_estado"])
    assert segmentos == {"Sin asignar": {"1", "5", "8"}, "Pendiente": {"2", "6"}, "En curso": {"3", "7"}, "Completada": {"4"}}
    assert {i for i, f in filas.items() if f["rol"] == "Armador"} == {"5", "6", "7"}
    assert filas["1"]["estado_negocio"] == "Ejecutivo pendiente de asignar"
    assert filas["4"]["estado_negocio"] == "Ejecutivo completado"


def test_dim_usuario(tablas):
    u = tablas["dim_usuario"]
    assert contar(u, F.col("es_exe_admin")) == 45
    assert contar(u, F.col("es_supervisor")) == 20
    assert contar(u, F.col("es_builder")) == 3
    assert contar(u, F.col("es_auditor")) == 1
    assert contar(u, F.col("perfil_principal") == "Sin perfil") == 2
    assert contar(u, (F.col("id_usuario") == "0") & (F.col("perfil_principal") == "Sin asignar")) == 1
    assert u.select("user_name_norm").distinct().count() == 70


def test_dim_fecha(tablas):
    d = tablas["dim_fecha"]
    limites = d.agg(F.min("fecha").alias("a"), F.max("fecha").alias("b")).collect()[0]
    assert (limites["a"], limites["b"]) == (date(2026, 1, 1), date(2026, 12, 31))
    corte = d.where(F.col("es_fecha_corte")).collect()
    assert len(corte) == 1 and corte[0]["fecha"] == date(2026, 11, 19)
    assert (corte[0]["mes_nombre"], corte[0]["dia_semana_nombre"], corte[0]["dias_desde_corte"]) == ("Noviembre", "Jueves", 0)
    octubre = d.where(F.col("fecha") == F.lit(date(2026, 10, 15))).collect()[0]
    assert (octubre["meses_desde_corte"], octubre["dias_desde_corte"]) == (1, 35)
    assert contar(d, F.col("es_futuro")) == 42


def test_dim_sede_omni(tablas):
    filas = {f["sede_omni"]: f["sede"] for f in tablas["dim_sede_omni"].collect()}
    assert filas["Clinica Delgado"] == "Delgado"
    assert filas["Sede OC Corpac"] == "Oncocenter"
    assert filas["(sin dato)"] is None


# ---------------- fact_caso_devolucion ----------------

def test_casos_totales_y_montos(tablas):
    f = tablas["fact_caso_devolucion"]
    assert contar(f) == 20230
    assert f.select("id_caso").distinct().count() == 20230
    assert contar(f, activo()) == 19819
    assert contar(f, ~activo() & (F.col("motivo_baja") == "DEACTIVATED_BY_USER")) == 411
    assert f.where(activo()).select("id_invoice").distinct().count() == 18556
    assert suma(f, "monto", activo()) == pytest.approx(42644407.27, abs=0.05)
    assert contar(f, activo() & F.col("sin_monto")) == 37
    assert contar(f, F.col("ts_devolucion").isNull()) == 0


def test_distribuciones_de_filtros(tablas):
    f = tablas["fact_caso_devolucion"]
    assert distribucion(f, "id_reason_type", activo()) == {"1": 14972, "2": 4847}
    assert distribucion(f, "tipo_atencion", activo()) == {"CEX": 12130, "URG": 6003, "HOSP": 1649, "(sin dato)": 37}
    assert distribucion(f, "codigo_canal", activo()) == {"MAIL": 15890, "DRIVE": 3929}
    assert distribucion(f, "estado_sap", activo()) == {"RECIBIDO": 10830, "DEVUELTO": 8924, "(vacío)": 37, "ENVIADO": 23, "EMITIDO": 5}
    assert distribucion(f, "codigo_observacion", activo()) == {"NO_OBS": 18528, "REENTRY": 861, "DUPLICATED": 429, "INDETERMINATE": 1}
    assert distribucion(f, "fuera_de_fecha", activo()) == {False: 15230, True: 4589}
    assert contar(f, activo() & F.col("es_reingreso")) == 861
    assert contar(f, activo() & F.col("es_duplicado")) == 429


def test_rango_importe(tablas):
    esperado = {
        "(sin monto)": 37, "a. hasta 250": 2010, "b. 250 a 500": 1696, "c. 500 a 1,000": 6961,
        "d. 1,000 a 5,000": 7783, "e. 5,000 a 10,000": 572, "f. 10,000 a 20,000": 449,
        "g. 20,000 a 30,000": 166, "h. 30,000 a 50,000": 89, "i. más de 50,000": 56,
    }
    assert distribucion(tablas["fact_caso_devolucion"], "rango_importe", activo()) == esperado


def test_rangos_de_antiguedad_al_corte(tablas):
    f = tablas["fact_caso_devolucion"]
    # Con la fecha de la carta en hora de Perú (antes UTC: 3,868 y 15,951). 36 cartas creadas entre las 19:00 y las
    # 23:59 de Lima caían en el día siguiente en UTC y por eso quedaban dentro de los 30 días.
    assert distribucion(f, "rango_antiguedad_carta", activo()) == {"<= 30 días": 3832, "> 30 días": 15987}
    assert distribucion(f, "rango_antiguedad_apertura", activo()) == {"(sin fecha)": 37, "<= 180 días": 11828, "> 180 días": 7954}


def test_flags_cumplimiento_y_adherencia(tablas):
    f = tablas["fact_caso_devolucion"].where(activo())
    assert contar(f, F.col("es_completado")) == 2391
    assert contar(f, F.col("es_gestionado")) == 2411
    assert contar(f, F.col("es_base_adherencia")) == 15230
    base_admin = f.where(F.col("es_base_adherencia") & (F.col("id_reason_type") == "2"))
    assert (contar(base_admin), contar(base_admin, F.col("es_gestionado"))) == (3846, 2338)
    base_medico = f.where(F.col("es_base_adherencia") & (F.col("id_reason_type") == "1"))
    assert (contar(base_medico), contar(base_medico, F.col("es_gestionado"))) == (11384, 7)


def test_tiempos_de_gestion(tablas):
    f = tablas["fact_caso_devolucion"].where(activo() & F.col("ts_completado").isNotNull())
    assert contar(f) == 2392
    promedio = f.agg(F.avg("dias_gestion").alias("p")).collect()[0]["p"]
    assert round(promedio, 1) == 7.0
    todos = tablas["fact_caso_devolucion"]
    assert contar(todos, F.col("dias_gestion").isNull() != F.col("ts_completado").isNull()) == 0


def test_asignaciones_por_caso(tablas):
    f = tablas["fact_caso_devolucion"]
    assert distribucion(f, "n_asignaciones") == {0: 17194, 1: 2998, 2: 38}
    assert contar(f, F.col("es_reasignado")) == 38


def test_casos_asignados_segun_assignment_date(tablas):
    f = tablas["fact_caso_devolucion"]
    assert contar(f, F.col("es_asignado")) == 3036
    assert contar(f, F.col("es_asignado") & activo()) == 3017
    assert contar(f, F.col("es_asignado") != F.col("fecha_asignacion").isNotNull()) == 0


def test_sede_omni_por_caso(tablas):
    d = distribucion(tablas["fact_caso_devolucion"], "id_sede_omni", activo())
    assert d["(sin dato)"] == 37
    assert sum(d.values()) == 19819
    assert len(d) == 13


# ---------------- fact_caso_evento ----------------

def test_eventos(tablas):
    e = tablas["fact_caso_evento"]
    assert contar(e) == 7898
    assert e.select("id_evento").distinct().count() == 7898
    assert e.select("id_caso").distinct().count() == 3036
    assert distribucion(e, "id_workflow_rule") == {"2": 3050, "3": 2418, "4": 2393, "5": 24, "6": 10, "7": 3}
    assert contar(e, ~F.col("es_activo_caso")) == 19
    assert contar(e, F.col("usuario_sin_match")) == 2
    assert [f["user_name_norm"] for f in e.where(F.col("usuario_sin_match")).select("user_name_norm").distinct().collect()] == ["bhuaman"]
    assert contar(e, F.col("user_name_norm") == "jcumpa") == 974


def test_asignaciones_para_3_1(tablas):
    e = tablas["fact_caso_evento"]
    assert contar(e, F.col("es_asignacion")) == 3074
    assert contar(e, F.col("es_reasignacion")) == 38
    assert contar(e, F.col("es_asignacion_vigente")) == 3036
    assert contar(e, F.col("es_asignacion") & F.col("es_activo_caso")) == 3055


# ---------------- fact_carta ----------------

def test_cartas(tablas):
    c = tablas["fact_carta"]
    assert contar(c) == 9228
    assert contar(c, F.col("es_activa")) == 8510
    assert contar(c, F.col("es_error")) == 778
    assert contar(c, F.col("es_error_vigente")) == 88  # ERROR y carta activa; es lo que muestra el portal
    assert contar(c, F.col("es_error_vigente") & ~F.col("es_activa")) == 0
    assert contar(c, F.col("es_exitosa")) == 8450
    assert contar(c, F.col("es_exitosa") & F.col("tiene_casos")) == 8325
    assert contar(c, ~F.col("tiene_casos")) == 903
    assert distribucion(c, "tipo_error", F.col("es_error")) == {
        "BEDROCK_INVOICES_LOW_CONFIDENCE": 589, "BEDROCK_MAX_LIMIT_PAGES": 187, "BEDROCK_EMPTY_LETTER": 2,
    }
    assert distribucion(c, "origen_aseguradora") == {"BLUEPRINT": 9187, "SIN DATO": 41}
    assert suma(c, "n_casos") == 20230
    assert suma(c, "n_casos_activos") == 19819


# ---------------- fact_factura_draft ----------------

def test_facturas_con_error(tablas):
    d = tablas["fact_factura_draft"]
    error = F.col("solo_error")
    unica = error & F.col("es_primera_aparicion_numero")
    assert contar(d) == 14454
    assert d.select("clave_draft").distinct().count() == 14454
    assert suma(d, "n_drafts") == 14547
    assert contar(d, error) == 7051
    assert contar(d, (F.col("n_error") > 0) & (F.col("n_ok") > 0)) == 2
    assert contar(d, F.col("sin_numero_factura")) == 54
    assert contar(d, error & F.col("existe_en_invoices")) == 5075
    assert contar(d, error & F.col("tiene_importe")) == 5061
    assert suma(d, "monto", error) == pytest.approx(13269134.69, abs=0.05)
    # Vigente = solo_error, sin factura en invoices y carta activa.
    vigente = F.col("es_error_vigente")
    assert contar(d, vigente) == 118
    assert contar(d, vigente & F.col("sin_numero_factura")) == 22
    assert contar(d, vigente & (~error | F.col("existe_en_invoices") | ~F.col("es_carta_activa"))) == 0
    assert contar(d, unica) == 6535
    assert contar(d, unica & F.col("existe_en_invoices")) == 4807
    assert suma(d, "monto", unica & F.col("existe_en_invoices")) == pytest.approx(12656014.33, abs=0.05)
    assert contar(d, F.col("id_site").isNull()) == 205
