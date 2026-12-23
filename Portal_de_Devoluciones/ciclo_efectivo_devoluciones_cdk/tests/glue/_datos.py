"""Datos de prueba para Spark sin lanzar procesos de Python (en Windows spark.createDataFrame los cierra)."""
from datetime import date, datetime


def _literal(v):
    """Valor de Python como literal de Spark SQL."""
    if v is None:
        return "NULL"
    if isinstance(v, bool):
        return "TRUE" if v else "FALSE"
    if isinstance(v, datetime):
        return f"TIMESTAMP'{v:%Y-%m-%d %H:%M:%S}'"
    if isinstance(v, date):
        return f"DATE'{v:%Y-%m-%d}'"
    if isinstance(v, (int, float)):
        return repr(v)
    texto = (
        str(v).replace("\\", "\\\\").replace("'", "\\'").replace("\n", "\\n").replace("\r", "\\r").replace("\u00a0", "\\u00a0")
    )
    return f"'{texto}'"


def df(spark, filas, esquema):
    """DataFrame desde filas de Python usando SQL (VALUES).

    spark.createDataFrame lanza un proceso de Python que en Windows se cierra solo; con SQL no hace falta.
    """
    columnas = [tuple(c.strip().split(" ", 1)) for c in esquema.split(",")]
    seleccion = ", ".join(f"CAST({n} AS {t}) AS {n}" for n, t in columnas)
    nombres = ", ".join(n for n, _ in columnas)
    if not filas:
        nulos = ", ".join(f"CAST(NULL AS {t}) AS {n}" for n, t in columnas)
        return spark.sql(f"SELECT {nulos} WHERE 1 = 0")
    valores = ", ".join("(" + ", ".join(_literal(v) for v in fila) + ")" for fila in filas)
    return spark.sql(f"SELECT {seleccion} FROM VALUES {valores} AS t({nombres})")
