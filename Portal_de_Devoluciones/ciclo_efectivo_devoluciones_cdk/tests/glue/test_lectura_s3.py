"""LectorS3: lee la carpeta de cada tabla en stage (sin particiones).
No escribe archivos: en Windows, Hadoop necesita winutils para el sistema de archivos local. Se simula
la existencia de la carpeta y la lectura de Spark.
"""
import pytest

pytest.importorskip("pyspark")

from devoluciones_analytics.lectura import LectorS3  # noqa: E402

RAIZ = "s3://bucket-stage/structured-data/portal"


class SparkFalso:
    """Registra las rutas que se leen."""

    def __init__(self):
        self.leidas = []
        self.read = self

    def parquet(self, ruta):
        self.leidas.append(ruta)
        return f"df:{ruta}"


class LectorPrueba(LectorS3):
    """LectorS3 con S3 simulado: `existentes` son las rutas que existen."""

    def __init__(self, existentes):
        super().__init__(SparkFalso(), RAIZ)
        self._existentes = set(existentes)

    def existe(self, tabla):
        return self.ruta(tabla) in self._existentes


def test_ruta_es_la_carpeta_de_la_tabla():
    assert LectorS3(None, RAIZ + "/").ruta("invoice_cases") == f"{RAIZ}/invoice_cases/"


def test_lee_la_carpeta_de_la_tabla():
    lector = LectorPrueba({f"{RAIZ}/invoices/"})
    assert lector.tabla("invoices") == f"df:{RAIZ}/invoices/"
    assert lector.spark.leidas == [f"{RAIZ}/invoices/"]


def test_registro_escribe_info_en_stdout_sin_duplicar(capsys):
    import logging

    from devoluciones_analytics import registro

    raiz = logging.getLogger(registro.RAIZ)
    previos, propagaba = list(raiz.handlers), raiz.propagate
    try:
        registro.configurar()
        registro.configurar()  # dos veces: no debe duplicar la salida
        lector = LectorPrueba({f"{RAIZ}/invoices/"})
        lector.tabla("invoices")
        registro.obtener("job").info("fin")
        salida = capsys.readouterr().out
        assert salida.count("Tabla invoices") == 1
        assert "[devoluciones] devoluciones_analytics.lectura" in salida
        assert "INFO [devoluciones] devoluciones_analytics.job - fin" in salida
    finally:
        raiz.handlers[:] = previos
        raiz.propagate = propagaba


def test_tabla_sin_datos_en_stage_da_error_claro():
    lector = LectorPrueba({f"{RAIZ}/invoice_cases/"})
    with pytest.raises(FileNotFoundError, match=rf"'invoices'.*{RAIZ}/invoices/"):
        lector.tabla("invoices")
    assert lector.spark.leidas == []
