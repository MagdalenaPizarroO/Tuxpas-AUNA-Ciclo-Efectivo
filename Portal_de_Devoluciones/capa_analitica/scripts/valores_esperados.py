"""Genera capa_analitica/VALORES_ESPERADOS.md a partir de los parquet locales de la carpeta Tablas.

Usa el mismo código del job de Glue (ciclo_efectivo_devoluciones_cdk/glue_jobs/analytics/lib) para construir
las 15 tablas de la capa analítica, y calcula los valores que debe mostrar cada visual del dashboard.

Uso (desde la raíz del proyecto):
    ciclo_efectivo_devoluciones_cdk\\.venv\\Scripts\\python.exe capa_analitica\\scripts\\valores_esperados.py --particion 2026/12/01/run_06

Ver capa_analitica/scripts/README.md para los requisitos.
"""
from __future__ import annotations

import argparse
import glob
import os
import sys
from datetime import date, datetime
from pathlib import Path

RAIZ = Path(__file__).resolve().parents[2]
LIB_GLUE = RAIZ / "ciclo_efectivo_devoluciones_cdk" / "glue_jobs" / "analytics" / "lib"
CARPETA_TABLAS = RAIZ / "Tablas"
SALIDA = RAIZ / "capa_analitica" / "VALORES_ESPERADOS.md"
LIBS_EXTRA = os.environ.get("DEVOLUCIONES_LIBS", os.path.join(os.environ.get("TEMP", "/tmp"), "pdlibs"))

if os.path.isdir(LIBS_EXTRA):
    sys.path.insert(0, LIBS_EXTRA)
sys.path.insert(0, str(LIB_GLUE))
os.environ.setdefault("PYSPARK_PYTHON", sys.executable)
os.environ.setdefault("PYSPARK_DRIVER_PYTHON", sys.executable)

import pandas as pd  # noqa: E402
from pyspark.sql import DataFrame, SparkSession  # noqa: E402
from pyspark.sql import functions as F  # noqa: E402
from pyspark.sql.types import StringType, StructField, StructType  # noqa: E402

from devoluciones_analytics import pipeline  # noqa: E402
from devoluciones_analytics.parametros import Particion  # noqa: E402


# ---------------------------------------------------------------- lectura

def _texto(valor):
    """Convierte cada valor a texto, como el lector CSV de las pruebas. El staging castea los tipos."""
    if valor is None:
        return None
    try:
        if pd.isna(valor):
            return None
    except (TypeError, ValueError):
        pass
    if isinstance(valor, (bytes, bytearray)):
        return valor.decode("utf-8", "ignore")
    if isinstance(valor, bool):
        return "true" if valor else "false"
    return str(valor)


class LectorParquetLocal:
    """Lee Tablas/{tabla}/{p0}/{p1}/{p2}/{cualquier corrida}/*.parquet con pandas.

    Se lee con pandas y no con spark.read.parquet porque en Windows Spark necesita hadoop.dll para listar
    archivos locales. Los datos pasan a Spark con Arrow, sin lanzar procesos de Python.
    """

    def __init__(self, spark: SparkSession, carpeta: Path, particion: Particion) -> None:
        self.spark = spark
        self.carpeta = carpeta
        self.particion = particion

    def tabla(self, nombre: str) -> DataFrame:
        p0, p1, p2, _ = self.particion.valores
        patron = str(self.carpeta / nombre / p0 / p1 / p2 / "*" / "*.parquet")
        archivos = sorted(glob.glob(patron))
        if not archivos:
            raise FileNotFoundError(f"No hay parquet para {nombre!r} en {patron}")
        pdf = pd.concat([pd.read_parquet(a) for a in archivos], ignore_index=True)
        pdf = pd.DataFrame({c: pd.Series([_texto(v) for v in pdf[c]], dtype="object") for c in pdf.columns})
        esquema = StructType([StructField(c, StringType(), True) for c in pdf.columns])
        return self.spark.createDataFrame(pdf, esquema)

    def describir(self) -> str:
        return f"parquet local {self.carpeta}"


def crear_spark() -> SparkSession:
    spark = (
        SparkSession.builder.master("local[2]")
        .appName("valores-esperados-devoluciones")
        .config("spark.ui.enabled", "false")
        .config("spark.sql.shuffle.partitions", "4")
        .config("spark.driver.memory", "3g")
        .config("spark.sql.execution.arrow.pyspark.enabled", "true")
        .config("spark.sql.execution.arrow.pyspark.fallback.enabled", "false")
        .getOrCreate()
    )
    spark.sparkContext.setLogLevel("ERROR")
    pipeline.configurar_spark(spark)
    return spark


# ---------------------------------------------------------------- formato

def n(v):
    return "" if v is None or v == 0 else f"{int(v):,}"


def n0(v):
    return f"{int(v or 0):,}"


def m(v):
    return "(vacío)" if v is None else f"{v:,.2f}"


def m_blank(v):
    return "" if v is None else f"{v:,.2f}"


def pct(a, b):
    if not a or not b:
        return "(vacío)"
    return f"{100 * a / b:.1f}%"


def pct_blank(a, b):
    return "" if not a or not b else f"{100 * a / b:.1f}%"


def tabla_md(encabezado, filas):
    lineas = ["| " + " | ".join(encabezado) + " |", "|" + "---|" * len(encabezado)]
    lineas += ["| " + " | ".join(str(c) for c in fila) + " |" for fila in filas]
    return "\n".join(lineas)


def cuenta_si(condicion):
    return F.sum(F.when(condicion, 1).otherwise(0))


def suma_si(condicion, columna="monto"):
    return F.sum(F.when(condicion, F.col(columna)))


# ---------------------------------------------------------------- secciones

def seccion_filas(t):
    orden = [
        "fact_caso_devolucion", "fact_caso_evento", "fact_carta", "fact_factura_draft",
        "dim_estado_flujo", "dim_aseguradora", "dim_sede", "dim_sede_omni", "dim_tipo_devolucion",
        "dim_canal", "dim_observacion", "dim_tipo_atencion", "dim_estado_sap", "dim_usuario", "dim_fecha",
    ]
    filas = []
    for nombre in orden:
        total = t[nombre].count()
        if nombre == "fact_caso_devolucion":
            activos = t[nombre].where("es_activo").count()
            filas.append([f"`{nombre}`", f"{total:,} ({activos:,} activos)"])
        else:
            filas.append([f"`{nombre}`", f"{total:,}"])
    return "## Filas por tabla\n\n" + tabla_md(["Tabla", "Filas"], filas)


def seccion_medidas(t):
    f = t["fact_caso_devolucion"].where("es_activo")
    e = t["dim_estado_flujo"].select(F.col("id_estado").alias("current_state_id"), "segmento")
    casos = f.count()
    completadas = f.where("es_completado").count()
    pendientes = f.join(e, "current_state_id", "left").where(F.col("segmento").isin("Pendiente", "En curso")).count()
    base = f.where("es_base_adherencia")
    n_base, n_gest = base.count(), base.where("es_gestionado").count()
    g = f.where(F.col("ts_completado").isNotNull()).agg(F.avg("dias_gestion").alias("a"), F.median("dias_gestion").alias("md")).first()
    c = t["fact_carta"]
    d = t["fact_factura_draft"].where("solo_error")
    ev = t["fact_caso_evento"].where("es_asignacion and es_activo_caso")
    n_asig = ev.count()
    comp_ej = ev.where("es_asignacion_vigente and segmento_caso = 'Completada'").count()
    filas = [
        ["`Casos`", n0(casos)],
        ["`Facturas distintas`", n0(f.select("id_invoice").distinct().count())],
        ["`Monto`", m(f.agg(F.sum("monto")).first()[0])],
        ["`Completadas`", n0(completadas)],
        ["`Pendientes`", n0(pendientes)],
        ["`% Cumplimiento`", pct(completadas, casos)],
        ["`Base adherencia`", n0(n_base)],
        ["`Gestionadas`", n0(n_gest)],
        ["`% Adherencia`", pct(n_gest, n_base)],
        ["`Días promedio de gestión`", f"{g['a']:.2f}" if g["a"] is not None else "(vacío)"],
        ["`Mediana de gestión`", f"{g['md']:.2f}" if g["md"] is not None else "(vacío)"],
        ["`Cartas`", n0(c.count())],
        ["`Cartas con error`", n0(c.where("es_error").count())],
        ["`Facturas con error (únicas)`", n0(d.where("es_primera_aparicion_numero").count())],
        ["`Facturas con error sin número`", n0(d.where("sin_numero_factura").count())],
        ["`Importe facturas con error`", m(d.where("es_primera_aparicion_numero and existe_en_invoices").agg(F.sum("monto")).first()[0])],
        ["`Facturas con error sin importe`", n0(d.where("es_primera_aparicion_numero and not tiene_importe").count())],
        ["`Asignaciones`", n0(n_asig)],
        ["`Reasignaciones`", n0(ev.where("es_reasignacion").count())],
        ["`Completadas del ejecutivo`", n0(comp_ej)],
        ["`% Productividad`", pct(comp_ej, n_asig)],
        ["`Usuarios sin match`", n0(t["fact_caso_evento"].where("usuario_sin_match").select("user_name_norm").distinct().count())],
    ]
    return "## Medidas base (sección 5.1 de `DISENO.md`)\n\n" + tabla_md(["Medida", "Valor esperado"], filas)


def _agrupar_casos(t, dim, llave, etiqueta, orden_por_monto=True):
    f = t["fact_caso_devolucion"].where("es_activo")
    total = f.agg(F.sum("monto")).first()[0] or 0
    d = (
        f.join(t[dim].select(llave, etiqueta), llave, "left")
        .groupBy(etiqueta)
        .agg(F.count(F.lit(1)).alias("n"), F.countDistinct("id_invoice").alias("fd"), F.sum("monto").alias("m"))
    )
    orden = [F.desc_nulls_last("m"), F.desc("n")] if orden_por_monto else [etiqueta]
    filas = []
    for r in d.orderBy(*orden).collect():
        filas.append([r[etiqueta], n0(r["n"]), n0(r["fd"]), m(r["m"]), f"{100 * (r['m'] or 0) / total:.1f}%" if total else ""])
    return filas


def seccion_sede(t):
    filas = [[r[0], r[1], r[3]] for r in _agrupar_casos(t, "dim_sede", "id_site", "sede")]
    return "## Casos y monto por sede (`dim_sede[sede]`, indicador 1.9)\n\n" + tabla_md(["Sede", "Casos", "Monto"], filas)


def seccion_aseguradora(t):
    filas = _agrupar_casos(t, "dim_aseguradora", "id_insurance_company", "aseguradora")
    f = t["fact_caso_devolucion"].where("es_activo")
    a = f.join(t["dim_aseguradora"].select("id_insurance_company", "aseguradora"), "id_insurance_company", "left")
    rk_casos = {}
    for i, r in enumerate(a.groupBy("aseguradora").agg(F.count(F.lit(1)).alias("n")).orderBy(F.desc("n")).collect()):
        rk_casos[r["aseguradora"]] = r["n"]
    # Ranking DENSE como RANKX ( ..., DESC, DENSE )
    def dense(valores):
        distintos = sorted({v for v in valores}, reverse=True)
        return {v: i + 1 for i, v in enumerate(distintos)}
    rango_m = dense([float(x[3].replace(",", "")) if x[3] != "(vacío)" else 0.0 for x in filas])
    rango_n = dense(list(rk_casos.values()))
    salida = []
    for fila in filas:
        monto = float(fila[3].replace(",", "")) if fila[3] != "(vacío)" else 0.0
        salida.append([rango_m[monto], fila[0], fila[1], fila[2], fila[3], fila[4], rango_n[rk_casos[fila[0]]]])
    return (
        "## Por aseguradora (`dim_aseguradora[aseguradora]`, indicadores 1.2 y 1.10)\n\n"
        "Ordenado por monto. Ranking denso (empates comparten puesto), como `RANKX ( ..., DESC, DENSE )`.\n\n"
        + tabla_md(["Ranking por monto", "Aseguradora", "Casos", "Facturas distintas", "Monto", "% del monto", "Ranking por casos"], salida)
    )


def seccion_clasificaciones(t):
    partes = []
    for titulo, dim, llave, etiqueta in [
        ("Por tipo de devolución (`dim_tipo_devolucion[tipo_devolucion]`, indicador 1.4)", "dim_tipo_devolucion", "id_reason_type", "tipo_devolucion"),
        ("Por tipo de atención (`dim_tipo_atencion[tipo_atencion]`, indicador 1.5)", "dim_tipo_atencion", "tipo_atencion", "tipo_atencion"),
        ("Por canal de origen (`dim_canal[canal_origen]`, indicador 1.6)", "dim_canal", "codigo_canal", "canal_origen"),
    ]:
        filas = _agrupar_casos(t, dim, llave, etiqueta)
        partes.append(f"## {titulo}\n\n" + tabla_md(["Categoría", "Casos", "Facturas distintas", "Monto", "% del monto"], filas))
    return "\n\n".join(partes)


def seccion_mes(t):
    f = t["fact_caso_devolucion"].where("es_activo")
    df = t["dim_fecha"].select(F.col("fecha").alias("fecha_devolucion"), "anio_mes")
    d = f.join(df, "fecha_devolucion", "left").groupBy("anio_mes").agg(
        F.count(F.lit(1)).alias("n"), F.countDistinct("id_invoice").alias("fd"), F.sum("monto").alias("m"))
    filas = [[r["anio_mes"], n0(r["n"]), n0(r["fd"]), m(r["m"])] for r in d.orderBy("anio_mes").collect()]
    return (
        "## Por mes de llegada de la carta (`dim_fecha[anio_mes]`, indicadores 1.7 y 1.8)\n\n"
        + tabla_md(["Mes", "Casos", "Facturas distintas", "Monto"], filas)
        + "\n\nLa suma de facturas distintas por mes puede superar el total porque una factura puede tener casos en meses distintos."
    )


def _con_estado(t):
    f = t["fact_caso_devolucion"].where("es_activo")
    e = t["dim_estado_flujo"].select(F.col("id_estado").alias("current_state_id"), "segmento", "orden_segmento", "rol")
    tp = t["dim_tipo_devolucion"].select("id_reason_type", "tipo_devolucion")
    return f.join(e, "current_state_id", "left").join(tp, "id_reason_type", "left")


def seccion_segmento(t):
    x = _con_estado(t)
    tot = x.agg(F.count(F.lit(1)).alias("n"), F.countDistinct("id_invoice").alias("fd"), F.sum("monto").alias("m")).first()
    filas = []
    for r in x.groupBy("orden_segmento", "segmento").agg(F.count(F.lit(1)).alias("n"), F.countDistinct("id_invoice").alias("fd"), F.sum("monto").alias("m")).orderBy("orden_segmento").collect():
        filas.append([r["segmento"], n0(r["n"]), pct(r["n"], tot["n"]), n0(r["fd"]), m(r["m"]), pct(r["m"], tot["m"])])
    filas.append(["**Total**", f"**{n0(tot['n'])}**", "100%", f"**{n0(tot['fd'])}**", f"**{m(tot['m'])}**", "100%"])
    detalle = []
    for r in x.groupBy("orden_segmento", "segmento", "tipo_devolucion").agg(F.count(F.lit(1)).alias("n"), F.countDistinct("id_invoice").alias("fd"), F.sum("monto").alias("m")).orderBy("orden_segmento", "tipo_devolucion").collect():
        detalle.append([r["segmento"], r["tipo_devolucion"], n0(r["n"]), n0(r["fd"]), m(r["m"])])
    return (
        "## Por segmento del estado (`dim_estado_flujo[segmento]`, indicadores 1.1 y 2.1)\n\n"
        + tabla_md(["Segmento", "Casos", "% casos", "Facturas distintas", "Monto", "% monto"], filas)
        + "\n\n### Por segmento y tipo de devolución\n\n"
        + tabla_md(["Segmento", "Tipo", "Casos", "Facturas distintas", "Monto"], detalle)
    )


def seccion_cumplimiento(t):
    x = _con_estado(t)
    pend = F.col("segmento").isin("Pendiente", "En curso")
    agg = [F.count(F.lit(1)).alias("n"), cuenta_si(F.col("es_completado")).alias("c"), cuenta_si(pend).alias("p"),
           suma_si(F.col("es_completado")).alias("mc"), suma_si(pend).alias("mp")]
    filas = []
    for r in x.groupBy("tipo_devolucion").agg(*agg).orderBy("tipo_devolucion").collect():
        filas.append([r["tipo_devolucion"], n0(r["n"]), n(r["c"]) or "(vacío)", n(r["p"]) or "(vacío)", pct(r["c"], r["n"]), m(r["mc"]), m(r["mp"])])
    r = x.agg(*agg).first()
    filas.append(["**Total**", f"**{n0(r['n'])}**", f"**{n0(r['c'])}**", f"**{n0(r['p'])}**", f"**{pct(r['c'], r['n'])}**", f"**{m(r['mc'])}**", f"**{m(r['mp'])}**"])
    return (
        "## Por tipo de devolución, cumplimiento (indicador 2.2)\n\n"
        + tabla_md(["Tipo", "Total devoluciones", "Completadas", "Pendientes", "% Cumplimiento", "Monto completadas", "Monto pendientes"], filas)
        + "\n\nDAX muestra vacío (no 0) cuando no hay filas."
    )


def seccion_rol(t):
    x = _con_estado(t)
    segs = [r["segmento"] for r in t["dim_estado_flujo"].select("segmento", "orden_segmento").distinct().orderBy("orden_segmento").collect()]
    datos = {}
    for r in x.groupBy("rol", "segmento").agg(F.count(F.lit(1)).alias("n"), F.sum("monto").alias("m")).collect():
        datos[(r["rol"], r["segmento"])] = (r["n"], r["m"])
    roles = sorted({k[0] for k in datos})
    casos, montos = [], []
    for rol in roles:
        fila_n = [n(datos.get((rol, s), (0, None))[0]) for s in segs]
        tot_n = sum(datos.get((rol, s), (0, None))[0] for s in segs)
        tot_m = sum((datos.get((rol, s), (0, None))[1] or 0) for s in segs)
        casos.append([rol] + fila_n + [n0(tot_n), m(tot_m)])
        montos.append([rol] + [m_blank(datos.get((rol, s), (0, None))[1]) for s in segs])
    tot = [f"**{n0(sum(datos.get((r, s), (0, None))[0] for r in roles))}**" for s in segs]
    r = x.agg(F.count(F.lit(1)).alias("n"), F.sum("monto").alias("m")).first()
    casos.append(["**Total**"] + tot + [f"**{n0(r['n'])}**", f"**{m(r['m'])}**"])
    return (
        "## Por rol y segmento (`dim_estado_flujo[rol]` y `[segmento]`, indicador 2.4)\n\n"
        + tabla_md(["Rol"] + segs + ["Total casos", "Monto total"], casos)
        + "\n\nMonto por rol y segmento:\n\n"
        + tabla_md(["Rol"] + segs, montos)
    )


def seccion_duracion(t):
    f = t["fact_caso_devolucion"].where("es_activo").where(F.col("ts_completado").isNotNull())
    df = t["dim_fecha"].select(F.col("fecha").alias("fecha_devolucion"), "anio_mes", "meses_desde_corte")
    x = f.join(df, "fecha_devolucion", "left")
    filas = []
    for r in x.groupBy("anio_mes", "meses_desde_corte").agg(F.count(F.lit(1)).alias("n"), F.avg("dias_gestion").alias("a"), F.median("dias_gestion").alias("md")).orderBy("anio_mes").collect():
        filas.append([r["anio_mes"], r["meses_desde_corte"], n0(r["n"]), f"{r['a']:.2f}", f"{r['md']:.2f}"])
    r = x.agg(F.count(F.lit(1)).alias("n"), F.avg("dias_gestion").alias("a"), F.median("dias_gestion").alias("md")).first()
    if r["n"]:
        filas.append(["**Total**", "", f"**{n0(r['n'])}**", f"**{r['a']:.2f}**", f"**{r['md']:.2f}**"])
    return (
        "## Duración por mes de llegada de la carta (indicador 2.7)\n\n"
        "Casos activos con `ts_completado`. El visual filtra `meses_desde_corte <= 6`.\n\n"
        + tabla_md(["Mes", "`meses_desde_corte`", "Casos completados", "Días promedio", "Mediana"], filas)
    )


def _meses_hasta_corte(fecha_corte: date, cuantos: int):
    """Meses desde (mes de corte - cuantos) hasta el mes de corte, con el día 1 del mes siguiente como corte."""
    salida = []
    anio, mes = fecha_corte.year, fecha_corte.month
    for k in range(cuantos, -1, -1):
        a, mm = anio, mes - k
        while mm <= 0:
            mm += 12
            a -= 1
        sig_a, sig_m = (a + 1, 1) if mm == 12 else (a, mm + 1)
        salida.append((f"{a:04d}-{mm:02d}", k, datetime(sig_a, sig_m, 1)))
    return salida


def seccion_abiertos(t, fecha_corte):
    f = t["fact_caso_devolucion"].where("es_activo").cache()
    filas = []
    for anio_mes, k, corte in _meses_hasta_corte(fecha_corte, 6):
        c = F.lit(corte.strftime("%Y-%m-%d %H:%M:%S")).cast("timestamp")
        ab = f.where(F.col("ts_devolucion").isNotNull() & (F.col("ts_devolucion") < c) & (F.col("ts_completado").isNull() | (F.col("ts_completado") >= c)))
        inicio = F.col("ts_inicio").isNotNull() & (F.col("ts_inicio") < c)
        asignado = F.col("ts_asignado").isNotNull() & (F.col("ts_asignado") < c)
        r = ab.agg(F.count(F.lit(1)).alias("n"), cuenta_si(inicio).alias("ec"), cuenta_si(~inicio & asignado).alias("pe")).first()
        filas.append([anio_mes, n0(r["n"]), n0(r["n"] - r["ec"] - r["pe"]), n0(r["pe"]), n0(r["ec"]), k])
    return (
        "## Casos abiertos al cierre de cada mes (indicador 2.8)\n\n"
        "Casos activos que llegaron antes del cierre del mes y no estaban completados a esa fecha. Segmento a la fecha: "
        "En curso si ya pasó a En proceso (`ts_inicio`), Pendiente si ya estaba asignado (`ts_asignado`), Sin asignar en otro caso. "
        "El visual filtra `meses_desde_corte <= 5`.\n\n"
        + tabla_md(["Mes", "Casos abiertos", "Sin asignar", "Pendiente", "En curso", "`meses_desde_corte`"], filas)
    )


def seccion_adherencia(t):
    f = t["fact_caso_devolucion"].where("es_activo").where("es_base_adherencia")
    df = t["dim_fecha"].select(F.col("fecha").alias("fecha_devolucion"), "anio_mes")
    tp = t["dim_tipo_devolucion"].select("id_reason_type", "tipo_devolucion")
    x = f.join(df, "fecha_devolucion", "left").join(tp, "id_reason_type", "left")
    agg = [F.count(F.lit(1)).alias("b"), cuenta_si(F.col("es_gestionado")).alias("g")]
    datos = {(r["anio_mes"], r["tipo_devolucion"]): (r["b"], r["g"]) for r in x.groupBy("anio_mes", "tipo_devolucion").agg(*agg).collect()}
    meses = sorted({k[0] for k in datos})
    tipos = sorted({k[1] for k in datos})
    total_mes = {r["anio_mes"]: (r["b"], r["g"]) for r in x.groupBy("anio_mes").agg(*agg).collect()}
    total_tipo = {r["tipo_devolucion"]: (r["b"], r["g"]) for r in x.groupBy("tipo_devolucion").agg(*agg).collect()}
    tot = x.agg(*agg).first()
    encabezado = ["Mes"]
    for tipo in tipos:
        encabezado += [f"Base {tipo}", f"Gest. {tipo}", f"% {tipo}"]
    encabezado += ["Base total", "Gest. total", "% total"]
    filas = []
    for mes in meses:
        fila = [mes]
        for tipo in tipos:
            b, g = datos.get((mes, tipo), (0, 0))
            fila += [n(b), n(g), pct_blank(g, b)]
        b, g = total_mes[mes]
        fila += [n(b), n(g), pct_blank(g, b)]
        filas.append(fila)
    fila = ["**Total**"]
    for tipo in tipos:
        b, g = total_tipo.get(tipo, (0, 0))
        fila += [f"**{n0(b)}**", f"**{n0(g)}**", f"**{pct_blank(g, b)}**"]
    fila += [f"**{n0(tot['b'])}**", f"**{n0(tot['g'])}**", f"**{pct_blank(tot['g'], tot['b'])}**"]
    filas.append(fila)
    return (
        "## Adherencia por mes y tipo (indicador 1.11)\n\n"
        "Base: casos activos dentro de fecha (`es_base_adherencia`). Gestionadas: En curso o Completada (`es_gestionado`). "
        "Las celdas vacías son meses sin gestionadas (DAX devuelve vacío).\n\n"
        + tabla_md(encabezado, filas)
    )


def seccion_ejecutivos(t):
    ev = t["fact_caso_evento"].where("es_asignacion and es_activo_caso")
    vig = F.col("es_asignacion_vigente")
    seg = lambda s: vig & (F.col("segmento_caso") == s)  # noqa: E731
    agg = [
        F.count(F.lit(1)).alias("a"), F.sum("monto").alias("ma"),
        cuenta_si(seg("Pendiente")).alias("p"), suma_si(seg("Pendiente")).alias("mp"),
        cuenta_si(seg("En curso")).alias("c"), suma_si(seg("En curso")).alias("mc"),
        cuenta_si(seg("Completada")).alias("co"), suma_si(seg("Completada")).alias("mco"),
        cuenta_si(F.col("es_reasignacion")).alias("r"),
    ]

    def fila(nombre, r):
        return [nombre, n0(r["a"]), m_blank(r["ma"]), n(r["p"]), m_blank(r["mp"]), n(r["c"]), m_blank(r["mc"]),
                n(r["co"]), m_blank(r["mco"]), pct_blank(r["co"], r["a"]), pct_blank((r["c"] or 0) + (r["co"] or 0), r["a"]), n(r["r"])]

    filas = []
    for r in ev.groupBy("user_name_norm", "usuario_sin_match").agg(*agg).orderBy(F.desc("a"), "user_name_norm").collect():
        nombre = r["user_name_norm"] + (" (sin match)" if r["usuario_sin_match"] else "")
        filas.append(fila(nombre, r))
    filas.append([f"**{c}**" if c else "" for c in fila("Total", ev.agg(*agg).first())])
    return (
        "## Por ejecutivo (`fact_caso_evento[user_name_norm]`, indicador 3.1)\n\n"
        "Pendientes, En curso y Completadas se atribuyen solo a la asignación vigente. Un caso reasignado cuenta una vez por "
        "asignación. Las celdas vacías son ceros.\n\n"
        + tabla_md(["Usuario", "Asignadas", "Monto asignadas", "Pendientes", "Monto pend.", "En curso", "Monto en curso",
                     "Completadas", "Monto compl.", "% Productividad", "% Avance", "Reasignaciones"], filas)
    )


def seccion_perfil(t):
    ev = t["fact_caso_evento"].where("es_asignacion and es_activo_caso")
    u = t["dim_usuario"].select("id_usuario", "perfil_principal")
    x = ev.join(u, "id_usuario", "left")
    comp = F.col("es_asignacion_vigente") & (F.col("segmento_caso") == "Completada")
    agg = [F.countDistinct("user_name_norm").alias("u"), F.count(F.lit(1)).alias("a"), cuenta_si(comp).alias("c")]
    filas = []
    for r in x.groupBy("perfil_principal").agg(*agg).orderBy(F.col("perfil_principal").asc_nulls_first()).collect():
        filas.append([r["perfil_principal"] or "(Blank)", n0(r["u"]), n0(r["a"]), n0(r["c"]), pct(r["c"], r["a"])])
    r = x.agg(*agg).first()
    filas.append(["**Total**", f"**{n0(r['u'])}**", f"**{n0(r['a'])}**", f"**{n0(r['c'])}**", f"**{pct(r['c'], r['a'])}**"])
    return (
        "## Por perfil del usuario (`dim_usuario[perfil_principal]`, indicador 3.2)\n\n"
        "(Blank) son usuarios del historial que no existen en `temp_users`.\n\n"
        + tabla_md(["Perfil principal", "Usuarios con asignaciones", "Asignadas", "Completadas", "% Productividad"], filas)
    )


def seccion_cartas(t):
    c = t["fact_carta"].join(t["dim_canal"].select("codigo_canal", "canal_origen"), "codigo_canal", "left")
    agg = [F.count(F.lit(1)).alias("n"), cuenta_si(F.col("es_activa")).alias("a"), cuenta_si(F.col("es_error")).alias("e"),
           cuenta_si(F.col("es_exitosa")).alias("s"), cuenta_si(F.col("es_exitosa") & F.col("tiene_casos")).alias("sc")]
    filas = [[r["canal_origen"], n0(r["n"]), n0(r["a"]), n0(r["s"]), n0(r["sc"]), n0(r["e"])]
             for r in c.groupBy("canal_origen").agg(*agg).orderBy(F.desc("n")).collect()]
    r = c.agg(*agg).first()
    filas.append(["**Total**"] + [f"**{n0(r[k])}**" for k in ("n", "a", "s", "sc", "e")])
    errores = [[r["tipo_error"], n0(r["n"])] for r in c.where("es_error").groupBy("tipo_error").agg(F.count(F.lit(1)).alias("n")).orderBy(F.desc("n")).collect()]
    errores.append(["**Total**", f"**{n0(c.where('es_error').count())}**"])
    return (
        "## Cartas (`fact_carta`, indicadores 1.12, 1.13 y 1.16)\n\n"
        + tabla_md(["Canal", "Cartas", "Activas", "Procesadas (SUCCESS)", "Procesadas con casos", "Con error"], filas)
        + "\n\n### Cartas con error por tipo (1.13)\n\n"
        + tabla_md(["Tipo de error", "Cartas"], errores)
    )


def seccion_facturas_procesadas(t):
    fa = t["fact_caso_devolucion"]
    inv = fa.select("id_invoice", "monto", "tiene_datos_omni").groupBy("id_invoice").agg(
        F.max("monto").alias("monto"), F.max(F.col("tiene_datos_omni").cast("int")).alias("omni"))
    con_omni = inv.where("omni = 1")
    filas = [
        ["Facturas con al menos un caso", n0(inv.count())],
        ["`Facturas procesadas` (con datos de OMNI)", n0(con_omni.count())],
        ["`Importe facturas procesadas` (una vez por factura)", m(con_omni.agg(F.sum("monto")).first()[0])],
    ]
    return (
        "## Facturas procesadas (`fact_caso_devolucion`, todos los casos, indicador 1.17)\n\n"
        + tabla_md(["Dato", "Valor"], filas)
        + "\n\n1.17 cuenta todos los casos, activos o no."
    )


def seccion_buscador(t):
    f = t["fact_caso_devolucion"].where("es_activo")
    por_factura = f.groupBy("id_invoice", "invoice_number_normalized", "omni_encounter").agg(
        F.count(F.lit(1)).alias("n"), F.sum("monto").alias("m"))
    filas = []
    for casos in (2, 1):
        r = por_factura.where(F.col("n") == casos).where(F.col("invoice_number_normalized").isNotNull()).orderBy("id_invoice").first()
        if r:
            filas.append([f"`{r['invoice_number_normalized']}`", r["omni_encounter"], n0(r["n"]), m(r["m"])])
    return (
        "## Pruebas del buscador (página Detalle, indicador 0.11)\n\n"
        "`Monto` suma por caso: una factura con 2 casos muestra su importe dos veces.\n\n"
        + tabla_md(["Número de factura", "Encounter", "Casos", "Monto"], filas)
    )


# ---------------------------------------------------------------- principal

def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--particion", required=True, help="año/mes/día/corrida, por ejemplo 2026/12/01/run_06")
    parser.add_argument("--tablas", default=str(CARPETA_TABLAS), help="carpeta con los parquet (por defecto: Tablas)")
    parser.add_argument("--salida", default=str(SALIDA), help="archivo de salida (por defecto: capa_analitica/VALORES_ESPERADOS.md)")
    args = parser.parse_args()

    partes = args.particion.strip("/").split("/")
    if len(partes) != 4:
        parser.error("--particion debe tener 4 partes: año/mes/día/corrida")
    particion = Particion(*partes)

    spark = crear_spark()
    try:
        t = pipeline.construir(LectorParquetLocal(spark, Path(args.tablas), particion), particion.fecha_corte)
        for df in t.values():
            df.cache()
        secciones = [
            "# Valores esperados para validar el dashboard",
            f"Partición **{particion}** (fecha de corte {particion.fecha_corte.isoformat()}). Generado con "
            "`capa_analitica/scripts/valores_esperados.py`, que usa el código del job de Glue sobre los parquet de la carpeta "
            "`Tablas`. Sin filtros aplicados en Power BI, salvo que se indique.",
            seccion_filas(t),
            seccion_medidas(t),
            seccion_sede(t),
            seccion_aseguradora(t),
            seccion_clasificaciones(t),
            seccion_mes(t),
            seccion_segmento(t),
            seccion_cumplimiento(t),
            seccion_rol(t),
            seccion_duracion(t),
            seccion_abiertos(t, particion.fecha_corte),
            seccion_adherencia(t),
            seccion_ejecutivos(t),
            seccion_perfil(t),
            seccion_cartas(t),
            seccion_facturas_procesadas(t),
            seccion_buscador(t),
        ]
        Path(args.salida).write_text("\n\n".join(secciones) + "\n", encoding="utf-8")
        print(f"Escrito: {args.salida}")
    finally:
        spark.stop()


if __name__ == "__main__":
    main()
