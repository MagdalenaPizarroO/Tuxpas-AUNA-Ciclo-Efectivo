"""Fecha de corte del job: llega como texto AAAA-MM-DD desde la Step Function."""
from datetime import date

import pytest

from devoluciones_analytics.parametros import fecha_corte_desde_texto


def test_fecha_valida():
    assert fecha_corte_desde_texto("2026-11-27") == date(2026, 11, 27)
    assert fecha_corte_desde_texto(" 2026-01-05 ") == date(2026, 1, 5)


@pytest.mark.parametrize("texto", ["", None, "NONE", "2026-13-01", "2026-02-30", "2026/11/27", "26-11-27", "2026-1-5"])
def test_fecha_invalida(texto):
    with pytest.raises(ValueError, match="Fecha de corte inválida"):
        fecha_corte_desde_texto(texto)
