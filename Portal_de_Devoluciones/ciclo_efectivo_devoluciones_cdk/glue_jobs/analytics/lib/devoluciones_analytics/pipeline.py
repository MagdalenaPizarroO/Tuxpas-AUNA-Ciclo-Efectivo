"""Orquestación del job: construye las 15 tablas y las escribe en S3 registrándolas en el Glue Catalog."""

from __future__ import annotations

from datetime import date
from typing import Callable, Dict, List, Optional, Tuple

from pyspark.sql import DataFrame, SparkSession

from . import dimensiones, hechos, staging

# Tablas que no pueden quedar vacías. Si alguna sale vacía, el job falla antes de escribir,
# para no reemplazar datos buenos con una carga incompleta (cada corrida sobrescribe todo).
TABLAS_OBLIGATORIAS = ("fact_caso_devolucion", "fact_carta", "dim_estado_flujo", "dim_aseguradora", "dim_sede")


def configurar_spark(spark: SparkSession) -> None:
    """Ajustes para reproducir la semántica de Athena.

    - ANSI desactivado: en Spark 4 (Glue 6.0) viene activado y un cast inválido lanza error;
      la capa espera NULL, igual que TRY_CAST en Athena.
    - Zona horaria UTC: los timestamps se leen y escriben sin desplazamientos.
    """
    spark.conf.set("spark.sql.ansi.enabled", "false")
    spark.conf.set("spark.sql.session.timeZone", "UTC")


def construir(lector, fecha_corte: date, fecha_desde: Optional[date] = None) -> Dict[str, DataFrame]:
    """Construye las 15 tablas. Con `fecha_desde`, solo con lo que cuelga de cartas recibidas desde esa fecha."""
    stg = staging.filtrar_desde(staging.construir(lector), fecha_desde)
    tablas = {}
    tablas.update(dimensiones.construir(stg, fecha_corte))
    tablas.update(hechos.construir(stg, fecha_corte))
    return tablas


def validar(conteos: Dict[str, int], obligatorias=TABLAS_OBLIGATORIAS) -> None:
    vacias = [t for t in obligatorias if conteos.get(t, 0) == 0]
    if vacias:
        raise RuntimeError(
            "Se detuvo la escritura: estas tablas salieron vacías, revisar los datos de stage: " + ", ".join(vacias)
        )


def escribir(
    tablas: Dict[str, DataFrame],
    base: str,
    ruta: str,
    log: Callable[[str], None] = print,
    obligatorias=TABLAS_OBLIGATORIAS,
) -> List[Tuple[str, int]]:
    """Escribe cada tabla en {ruta}/{tabla}/ como Parquet (overwrite completo) y la registra en {base}.{tabla}.

    Se cuentan las filas de todas las tablas antes de escribir la primera, así una carga incompleta
    no deja la capa a medio reemplazar. `obligatorias` son las tablas que no pueden salir vacías.
    """
    for df in tablas.values():
        df.cache()
    conteos = {nombre: df.count() for nombre, df in tablas.items()}
    validar(conteos, obligatorias)
    resumen = []
    ruta = ruta.rstrip("/")
    for nombre, df in tablas.items():
        destino = f"{ruta}/{nombre}"
        (
            df.coalesce(1)
            .write.mode("overwrite")
            .format("parquet")
            .option("path", destino)
            .saveAsTable(f"`{base}`.`{nombre}`")
        )
        log(f"{nombre}: {conteos[nombre]} filas -> {destino}")
        resumen.append((nombre, conteos[nombre]))
    return resumen
