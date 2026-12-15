"""Las tablas por defecto de SOURCE_REQUIRED_TABLES deben ser las que lee el job."""
import pytest

pytest.importorskip("pyspark")

from ciclo_efectivo_devoluciones_cdk.settings import TABLAS_ORIGEN_POR_DEFECTO  # noqa: E402
from devoluciones_analytics.staging import TABLAS_ORIGEN  # noqa: E402


def test_tablas_requeridas_por_defecto_son_las_del_job():
    assert set(TABLAS_ORIGEN_POR_DEFECTO) == set(TABLAS_ORIGEN)
