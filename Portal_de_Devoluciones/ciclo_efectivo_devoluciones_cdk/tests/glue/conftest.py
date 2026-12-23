"""Sesión de Spark local y tablas construidas una vez para todas las pruebas del job.

Las pruebas leen la extracción local en CSV (carpeta "tablas devoluciones" del proyecto de análisis,
carga 2026/11/19/run_06). Esa carpeta no está en este repositorio: se indica con la variable
DEVOLUCIONES_CSV_DIR o se busca en ../tablas devoluciones. Si no existe, las pruebas se saltan.
"""

import os
import sys
from datetime import date
from pathlib import Path

import pytest

RAIZ = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(RAIZ / "glue_jobs" / "analytics" / "lib"))

CARPETA_CSV = Path(os.environ.get("DEVOLUCIONES_CSV_DIR", RAIZ.parent / "tablas devoluciones"))

# La extracción en CSV trae varias cargas (columnas partition_0 a partition_3); las pruebas usan esta.
PARTICION_CSV = ("2026", "11", "19", "run_06")
FECHA_CORTE = date(2026, 11, 19)


class LectorCsv:
    """Lee la extracción local (un CSV por tabla) y deja solo las filas de una carga. Solo para pruebas."""

    def __init__(self, spark, carpeta, particion):
        self.spark = spark
        self.carpeta = Path(carpeta)
        self.particion = particion

    def tabla(self, tabla):
        from pyspark.sql import functions as F

        ruta = self.carpeta / f"{tabla}.csv"
        if not ruta.exists():
            raise FileNotFoundError(ruta)
        df = (
            self.spark.read.option("header", True)
            .option("multiLine", True)
            .option("quote", '"')
            .option("escape", '"')
            .option("encoding", "UTF-8")
            .csv(str(ruta))
        )
        for i, valor in enumerate(self.particion):
            df = df.where(F.col(f"partition_{i}") == valor)
        return df

    def describir(self):
        return f"CSV {self.carpeta}"


@pytest.fixture(scope="session")
def spark():
    pyspark = pytest.importorskip("pyspark")
    from pyspark.sql import SparkSession

    os.environ.setdefault("PYSPARK_PYTHON", sys.executable)
    os.environ.setdefault("PYSPARK_DRIVER_PYTHON", sys.executable)
    sesion = (
        SparkSession.builder.master("local[2]")
        .appName("pruebas-devoluciones-analytics")
        .config("spark.sql.shuffle.partitions", "4")
        .config("spark.ui.enabled", "false")
        .config("spark.driver.memory", "2g")
        .getOrCreate()
    )
    sesion.sparkContext.setLogLevel("ERROR")
    yield sesion
    sesion.stop()


@pytest.fixture(scope="session")
def tablas(spark):
    if not (CARPETA_CSV / "invoice_cases.csv").exists():
        pytest.skip(f"No se encontró la extracción local en {CARPETA_CSV}")
    from devoluciones_analytics import pipeline

    pipeline.configurar_spark(spark)
    resultado = pipeline.construir(LectorCsv(spark, CARPETA_CSV, PARTICION_CSV), FECHA_CORTE)
    for df in resultado.values():
        df.cache()
    return resultado


FECHA_DESDE = date(2026, 8, 10)  # el portal pasó a producción ese día


@pytest.fixture(scope="session")
def tablas_desde(spark):
    """Las mismas tablas, pero solo con cartas del portal recibidas desde FECHA_DESDE."""
    if not (CARPETA_CSV / "invoice_cases.csv").exists():
        pytest.skip(f"No se encontró la extracción local en {CARPETA_CSV}")
    from devoluciones_analytics import pipeline

    pipeline.configurar_spark(spark)
    resultado = pipeline.construir(LectorCsv(spark, CARPETA_CSV, PARTICION_CSV), FECHA_CORTE, FECHA_DESDE)
    for df in resultado.values():
        df.cache()
    return resultado
