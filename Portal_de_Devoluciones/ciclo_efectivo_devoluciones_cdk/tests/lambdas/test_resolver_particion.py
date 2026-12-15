"""Lambda resolver_particion: elige la partición más reciente (año, mes, día, corrida) de las tablas de origen.
S3 se simula con un cliente falso que responde list_objects_v2 con Delimiter, como el real.
"""
import sys
from pathlib import Path

import pytest

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "lambdas" / "resolver_particion"))

import handler  # noqa: E402
from handler import ParticionNoEncontrada  # noqa: E402

BUCKET = "bucket-raw"
PREFIJO = "structured-data/portal"
PLANTILLA = "{tabla}/{p0}/{p1}/{p2}/{p3}/"


class S3Falso:
    """Cliente S3 con claves tipo 'structured-data/portal/tabla/2026/11/27/run_06/part-0.parquet'."""

    def __init__(self, particiones_por_tabla, tamano_pagina=1000):
        self.claves = []
        for tabla, particiones in particiones_por_tabla.items():
            for p in particiones:
                self.claves.append(f"{PREFIJO}/{tabla}/{p}/part-0.parquet")
        self.tamano_pagina = tamano_pagina
        self.llamadas = 0

    def list_objects_v2(self, Bucket, Prefix, Delimiter, ContinuationToken=None):
        assert Bucket == BUCKET and Delimiter == "/"
        self.llamadas += 1
        carpetas = sorted({Prefix + c[len(Prefix):].split("/")[0] + "/" for c in self.claves if c.startswith(Prefix) and "/" in c[len(Prefix):]})
        inicio = int(ContinuationToken or 0)
        pagina = carpetas[inicio : inicio + self.tamano_pagina]
        respuesta = {"CommonPrefixes": [{"Prefix": c} for c in pagina]}
        if inicio + self.tamano_pagina < len(carpetas):
            respuesta.update(IsTruncated=True, NextContinuationToken=str(inicio + self.tamano_pagina))
        return respuesta


TABLAS = ["invoices", "invoice_cases"]


def resolver(s3, fijos=(), tablas=TABLAS):
    return handler.resolver(s3, BUCKET, PREFIJO, PLANTILLA, tablas, fijos)


def todas(*particiones, tablas=TABLAS):
    return {t: list(particiones) for t in tablas}


def test_elige_run_18_sobre_run_06_y_run_6():
    s3 = S3Falso(todas("2026/11/27/run_06", "2026/11/27/run_18", "2026/11/27/run_9"))
    r = resolver(s3)
    assert [r[f"partition_{i}"] for i in range(4)] == ["2026", "11", "27", "run_18"]
    assert r["has_warnings"] is False and r["warnings"] == [] and r["table_partitions"] == "NONE"


def test_elige_el_dia_mas_reciente_aunque_tenga_una_corrida_menor():
    s3 = S3Falso(todas("2026/11/26/run_18", "2026/11/27/run_06", "2026/10/31/run_18", "2025/12/31/run_30"))
    r = resolver(s3)
    assert (r["partition_0"], r["partition_1"], r["partition_2"], r["partition_3"]) == ("2026", "11", "27", "run_06")


def test_compara_por_valor_numerico_no_por_texto():
    s3 = S3Falso(todas("2026/09/30/run_02", "2026/10/01/run_01", "2026/10/01/run_10", "2026/10/01/run_9"))
    r = resolver(s3)
    assert (r["partition_1"], r["partition_2"], r["partition_3"]) == ("10", "01", "run_10")


def test_ignora_carpetas_con_otro_formato():
    s3 = S3Falso(todas("2026/11/27/run_06", "2026/11/27/tmp", "2026/11/27/_temporary", "2026/11/99x/run_99", "backup/11/27/run_99"))
    assert resolver(s3)["partition_3"] == "run_06"


def test_tabla_atrasada_genera_aviso_y_se_lee_su_ultima_particion():
    s3 = S3Falso({"invoices": ["2026/11/27/run_06", "2026/11/27/run_18"], "invoice_cases": ["2026/11/27/run_06"]})
    r = resolver(s3)
    assert r["partition_3"] == "run_18"
    assert r["table_partitions"] == "invoice_cases=2026/11/27/run_06"
    assert r["has_warnings"] is True
    assert len(r["warnings"]) == 1 and "invoice_cases" in r["warnings"][0] and "2026/11/27/run_18" in r["warnings"][0]
    assert "no un error" in r["warning_message"] and "invoice_cases" in r["warning_message"]


def test_tabla_con_dia_anterior_es_atrasada():
    s3 = S3Falso({"invoices": ["2026/11/27/run_06"], "invoice_cases": ["2026/11/26/run_18"]})
    r = resolver(s3)
    assert (r["partition_2"], r["partition_3"]) == ("27", "run_06")
    assert r["table_partitions"] == "invoice_cases=2026/11/26/run_18"


def test_varias_tablas_atrasadas_se_separan_por_coma():
    s3 = S3Falso({"a": ["2026/11/27/run_18"], "b": ["2026/11/27/run_06"], "c": ["2026/11/26/run_18"]})
    r = resolver(s3, tablas=["a", "b", "c"])
    assert r["table_partitions"] == "b=2026/11/27/run_06,c=2026/11/26/run_18"
    assert len(r["warnings"]) == 2


def test_tabla_sin_ninguna_particion_falla_con_su_nombre():
    s3 = S3Falso({"invoices": ["2026/11/27/run_06"]})
    with pytest.raises(ParticionNoEncontrada, match="invoice_cases"):
        resolver(s3)


def test_solo_revisa_las_tablas_configuradas():
    s3 = S3Falso({"invoices": ["2026/11/27/run_06"], "otra_tabla": ["2020/01/01/run_01"]})
    r = resolver(s3, tablas=["invoices"])
    assert r["has_warnings"] is False
    assert s3.llamadas == 4  # un listado por nivel (año, mes, día, corrida) y solo de la tabla configurada


def test_dia_fijo_busca_la_ultima_corrida_de_ese_dia():
    s3 = S3Falso(todas("2026/11/26/run_06", "2026/11/26/run_18", "2026/11/27/run_06"))
    r = resolver(s3, fijos=("2026", "11", "26"))
    assert (r["partition_2"], r["partition_3"]) == ("26", "run_18")


def test_mes_fijo_busca_el_ultimo_dia_de_ese_mes():
    s3 = S3Falso(todas("2026/10/30/run_06", "2026/10/31/run_06", "2026/11/01/run_06"))
    assert resolver(s3, fijos=("2026", "10"))["partition_2"] == "31"


def test_particion_completa_se_respeta():
    s3 = S3Falso(todas("2026/11/27/run_06", "2026/11/27/run_18"))
    r = resolver(s3, fijos=("2026", "11", "27", "run_06"))
    assert r["partition_3"] == "run_06" and r["has_warnings"] is False


def test_particion_completa_inexistente_en_una_tabla_falla():
    s3 = S3Falso({"invoices": ["2026/11/27/run_06"], "invoice_cases": ["2026/11/27/run_18"]})
    with pytest.raises(ParticionNoEncontrada, match="invoices"):
        resolver(s3, fijos=("2026", "11", "27", "run_18"))


def test_dia_sin_datos_falla():
    s3 = S3Falso(todas("2026/11/27/run_06"))
    with pytest.raises(ParticionNoEncontrada, match="2026/11/28"):
        resolver(s3, fijos=("2026", "11", "28"))


def test_pagina_los_listados_de_s3():
    corridas = [f"2026/11/27/run_{n:02d}" for n in range(1, 8)]
    s3 = S3Falso(todas(*corridas), tamano_pagina=2)
    assert resolver(s3)["partition_3"] == "run_07"


def test_entrada_vacia_o_con_none_busca_la_mas_reciente():
    assert handler.particion_fija({}) == ()
    assert handler.particion_fija(None) == ()
    assert handler.particion_fija({"partition_0": "", "partition_3": None}) == ()
    assert handler.particion_fija({"partition_0": "2026", "partition_1": "11"}) == ("2026", "11")


@pytest.mark.parametrize(
    "evento",
    [
        {"partition_2": "27"},
        {"partition_0": "2026", "partition_3": "run_06"},
        {"partition_0": "26"},
        {"partition_0": "2026", "partition_1": "../.."},
        {"partition_0": 2026},
        {"partition_0": "2026", "partition_1": "11", "partition_2": "27", "partition_3": "run_x"},
    ],
)
def test_entrada_invalida(evento):
    with pytest.raises(ParticionNoEncontrada):
        handler.particion_fija(evento)


def test_prefijo_de_tabla():
    assert handler.prefijo_tabla("a/b/", "{tabla}/{p0}/{p1}/{p2}/{p3}/", "t") == "a/b/t/"
    assert handler.prefijo_tabla("", "/{tabla}/{p0}/{p1}/{p2}/{p3}/", "t") == "t/"
    assert handler.prefijo_tabla("a", "OLTP/{tabla}/data/{p0}/{p1}/{p2}/{p3}", "t") == "a/OLTP/t/data/"
    with pytest.raises(ValueError):
        handler.prefijo_tabla("a", "{tabla}/{p3}/{p0}", "t")


def test_sin_entrada_usa_el_dia_de_hoy_en_utc():
    from datetime import datetime, timezone

    s3 = S3Falso(todas("2026/11/26/run_30", "2026/11/27/run_06", "2026/11/27/run_18", "2026/11/28/run_01"))
    ahora = datetime(2026, 11, 27, 23, 59, tzinfo=timezone.utc)
    r = handler.resolver(s3, BUCKET, PREFIJO, PLANTILLA, TABLAS, handler.fijos_de_la_ejecucion({}, ahora))
    assert [r[f"partition_{i}"] for i in range(4)] == ["2026", "11", "27", "run_18"]


def test_sin_data_de_hoy_falla_aunque_haya_dias_anteriores():
    from datetime import datetime, timezone

    s3 = S3Falso(todas("2026/11/26/run_18"))
    ahora = datetime(2026, 11, 27, 0, 0, tzinfo=timezone.utc)
    with pytest.raises(ParticionNoEncontrada, match="2026/11/27"):
        handler.resolver(s3, BUCKET, PREFIJO, PLANTILLA, TABLAS, handler.fijos_de_la_ejecucion(None, ahora))


def test_la_entrada_manda_sobre_el_dia_de_hoy():
    from datetime import datetime, timezone

    ahora = datetime(2026, 11, 27, tzinfo=timezone.utc)
    assert handler.fijos_de_la_ejecucion({"partition_0": "2026", "partition_1": "10", "partition_2": "05"}, ahora) == ("2026", "10", "05")
    assert handler.fijos_de_la_ejecucion({"partition_0": "2025"}, ahora) == ("2025",)
    assert handler.fijos_de_la_ejecucion({}, datetime(2026, 1, 5, tzinfo=timezone.utc)) == ("2026", "01", "05")


def test_handler_lee_el_entorno(monkeypatch):
    monkeypatch.setenv("SOURCE_BUCKET", BUCKET)
    monkeypatch.setenv("SOURCE_PREFIX", PREFIJO)
    monkeypatch.setenv("SOURCE_PATH_TEMPLATE", PLANTILLA)
    monkeypatch.setenv("SOURCE_REQUIRED_TABLES", "invoices, invoice_cases")
    s3 = S3Falso(todas("2026/11/27/run_06", "2026/11/27/run_18"))
    r = handler.handler({"partition_0": "2026"}, None, s3=s3)
    assert r["partition_3"] == "run_18"
    monkeypatch.setenv("SOURCE_REQUIRED_TABLES", " , ")
    with pytest.raises(ParticionNoEncontrada):
        handler.handler({}, None, s3=s3)
