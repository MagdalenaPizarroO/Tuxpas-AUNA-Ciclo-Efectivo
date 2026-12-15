"""Lector del origen: la capa stage, con una carpeta de archivos Parquet por tabla (sin particiones).

El Lambda de la Step Function deja stage actualizado antes de ejecutar el job.
"""

from __future__ import annotations

import logging

from pyspark.sql import DataFrame, SparkSession

LOG = logging.getLogger(__name__)


class LectorS3:
    """Lee {raiz}/{tabla}/ (archivos Parquet) desde S3."""

    def __init__(self, spark: SparkSession, raiz: str) -> None:
        self.spark = spark
        self.raiz = raiz.rstrip("/")

    def ruta(self, tabla: str) -> str:
        return f"{self.raiz}/{tabla}/"

    def existe(self, tabla: str) -> bool:
        ruta = self.spark._jvm.org.apache.hadoop.fs.Path(self.ruta(tabla))
        sistema = ruta.getFileSystem(self.spark._jsc.hadoopConfiguration())
        return bool(sistema.exists(ruta))

    def tabla(self, tabla: str) -> DataFrame:
        if not self.existe(tabla):
            raise FileNotFoundError(f"La tabla {tabla!r} no tiene datos en {self.ruta(tabla)}")
        LOG.info("Tabla %s: %s", tabla, self.ruta(tabla))
        return self.spark.read.parquet(self.ruta(tabla))

    def describir(self) -> str:
        return f"S3 {self.ruta('<tabla>')}"
