"""Lambda copiar_a_stage: copia las tablas de raw a stage con overwrite y sin particiones.
S3 se simula con un cliente falso en memoria (list_objects_v2, copy y delete_objects).
"""
import importlib.util
from pathlib import Path

import pytest

_RUTA = Path(__file__).resolve().parents[2] / "lambdas" / "copiar_a_stage" / "handler.py"
_spec = importlib.util.spec_from_file_location("handler_copiar_a_stage", _RUTA)
handler = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(handler)
CopiaFallida = handler.CopiaFallida

RAW = "bucket-raw"
STAGE = "bucket-stage"
PREFIJO = "structured-data/portal"
PLANTILLA = "{tabla}/{p0}/{p1}/{p2}/{p3}/"
TABLAS = ["invoices", "invoice_cases"]
EVENTO = {
    "partition_0": "2026", "partition_1": "11", "partition_2": "27", "partition_3": "run_18",
    "table_partitions": "NONE",
}


class S3Falso:
    """Buckets en memoria: {bucket: {clave: contenido}}."""

    def __init__(self, raw=None, stage=None, pagina=1000):
        self.buckets = {RAW: dict(raw or {}), STAGE: dict(stage or {})}
        self.pagina = pagina
        self.fallar_copia_de = None

    def list_objects_v2(self, Bucket, Prefix, ContinuationToken=None, **otros):
        assert "Delimiter" not in otros
        claves = sorted(k for k in self.buckets[Bucket] if k.startswith(Prefix))
        inicio = int(ContinuationToken or 0)
        respuesta = {"Contents": [{"Key": k} for k in claves[inicio : inicio + self.pagina]]}
        if inicio + self.pagina < len(claves):
            respuesta.update(IsTruncated=True, NextContinuationToken=str(inicio + self.pagina))
        return respuesta

    def copy(self, CopySource, Bucket, Key):
        if self.fallar_copia_de and CopySource["Key"] == self.fallar_copia_de:
            raise RuntimeError("AccessDenied")
        self.buckets[Bucket][Key] = self.buckets[CopySource["Bucket"]][CopySource["Key"]]

    def delete_objects(self, Bucket, Delete, **otros):
        for o in Delete["Objects"]:
            self.buckets[Bucket].pop(o["Key"], None)
        return {}


def raw_de(*partes):
    """partes: (tabla, 'año/mes/día/corrida', 'archivo', contenido)."""
    return {f"{PREFIJO}/{t}/{p}/{a}": c for t, p, a, c in partes}


def correr(s3, evento=EVENTO, tablas=TABLAS, hilos=2):
    return handler.copiar(
        s3, RAW, PREFIJO, PLANTILLA, STAGE, PREFIJO, tablas, handler.particiones(evento, tablas), hilos
    )


def test_copia_sin_particiones_y_conserva_los_nombres():
    s3 = S3Falso(
        raw_de(
            ("invoices", "2026/11/27/run_18", "part-0.parquet", "i0"),
            ("invoices", "2026/11/27/run_18", "part-1.parquet", "i1"),
            ("invoice_cases", "2026/11/27/run_18", "part-0.parquet", "c0"),
        )
    )
    r = correr(s3)
    assert s3.buckets[STAGE] == {
        f"{PREFIJO}/invoices/part-0.parquet": "i0",
        f"{PREFIJO}/invoices/part-1.parquet": "i1",
        f"{PREFIJO}/invoice_cases/part-0.parquet": "c0",
    }
    assert r["total_copied"] == 3 and r["total_deleted"] == 0
    assert r["tables"]["invoices"] == {"partition": "2026/11/27/run_18", "copied": 2, "deleted": 0}


def test_solo_copia_la_particion_pedida():
    s3 = S3Falso(
        raw_de(
            ("invoices", "2026/11/26/run_18", "part-0.parquet", "ayer"),
            ("invoices", "2026/11/27/run_06", "part-0.parquet", "corrida anterior"),
            ("invoices", "2026/11/27/run_18", "part-0.parquet", "hoy"),
            ("invoice_cases", "2026/11/27/run_18", "part-0.parquet", "c"),
        )
    )
    correr(s3)
    assert s3.buckets[STAGE][f"{PREFIJO}/invoices/part-0.parquet"] == "hoy"
    assert len(s3.buckets[STAGE]) == 2


def test_overwrite_reemplaza_el_contenido_y_borra_los_archivos_de_la_carga_anterior():
    s3 = S3Falso(
        raw_de(
            ("invoices", "2026/11/27/run_18", "part-nuevo.parquet", "nuevo"),
            ("invoice_cases", "2026/11/27/run_18", "part-0.parquet", "c-nuevo"),
        ),
        stage={
            f"{PREFIJO}/invoices/part-viejo-0.parquet": "viejo0",
            f"{PREFIJO}/invoices/part-viejo-1.parquet": "viejo1",
            f"{PREFIJO}/invoice_cases/part-0.parquet": "c-viejo",
            f"{PREFIJO}/otra_tabla/part-0.parquet": "no se toca",
        },
    )
    r = correr(s3)
    assert s3.buckets[STAGE] == {
        f"{PREFIJO}/invoices/part-nuevo.parquet": "nuevo",
        f"{PREFIJO}/invoice_cases/part-0.parquet": "c-nuevo",
        f"{PREFIJO}/otra_tabla/part-0.parquet": "no se toca",
    }
    assert r["tables"]["invoices"]["deleted"] == 2 and r["tables"]["invoice_cases"]["deleted"] == 0


def test_el_prefijo_de_una_tabla_no_alcanza_a_otra_con_nombre_parecido():
    s3 = S3Falso(
        raw_de(("invoices", "2026/11/27/run_18", "p.parquet", "i")),
        stage={f"{PREFIJO}/invoices_extra/p.parquet": "otra"},
    )
    correr(s3, tablas=["invoices"])
    assert s3.buckets[STAGE][f"{PREFIJO}/invoices_extra/p.parquet"] == "otra"


def test_si_falta_una_tabla_falla_sin_tocar_stage():
    s3 = S3Falso(
        raw_de(("invoices", "2026/11/27/run_18", "part-0.parquet", "nuevo")),
        stage={f"{PREFIJO}/invoices/part-viejo.parquet": "viejo"},
    )
    with pytest.raises(CopiaFallida, match="invoice_cases"):
        correr(s3)
    assert s3.buckets[STAGE] == {f"{PREFIJO}/invoices/part-viejo.parquet": "viejo"}


def test_si_falla_una_copia_no_borra_nada():
    s3 = S3Falso(
        raw_de(
            ("invoices", "2026/11/27/run_18", "part-0.parquet", "nuevo"),
            ("invoice_cases", "2026/11/27/run_18", "part-0.parquet", "c-nuevo"),
        ),
        stage={f"{PREFIJO}/invoices/part-viejo.parquet": "viejo"},
    )
    s3.fallar_copia_de = f"{PREFIJO}/invoice_cases/2026/11/27/run_18/part-0.parquet"
    with pytest.raises(RuntimeError, match="AccessDenied"):
        correr(s3)
    assert f"{PREFIJO}/invoices/part-viejo.parquet" in s3.buckets[STAGE]


def test_tabla_con_particion_propia_usa_la_suya():
    s3 = S3Falso(
        raw_de(
            ("invoices", "2026/11/27/run_18", "part-0.parquet", "i-18"),
            ("invoice_cases", "2026/11/27/run_06", "part-0.parquet", "c-06"),
            ("invoice_cases", "2026/11/27/run_18", "part-0.parquet", "no debe copiarse"),
        )
    )
    evento = dict(EVENTO, table_partitions="invoice_cases=2026/11/27/run_06")
    r = correr(s3, evento)
    assert s3.buckets[STAGE][f"{PREFIJO}/invoice_cases/part-0.parquet"] == "c-06"
    assert r["tables"]["invoice_cases"]["partition"] == "2026/11/27/run_06"


def test_ignora_marcadores_de_carpeta_y_conserva_subcarpetas():
    s3 = S3Falso(
        {
            f"{PREFIJO}/invoices/2026/11/27/run_18/": "",
            f"{PREFIJO}/invoices/2026/11/27/run_18/sub/part-0.parquet": "i",
        }
    )
    correr(s3, tablas=["invoices"])
    assert s3.buckets[STAGE] == {f"{PREFIJO}/invoices/sub/part-0.parquet": "i"}


def test_pagina_los_listados_y_borra_en_lotes(monkeypatch):
    monkeypatch.setattr(handler, "LOTE_BORRADO", 2)
    nuevos = [("invoices", "2026/11/27/run_18", f"p{n}.parquet", str(n)) for n in range(5)]
    viejos = {f"{PREFIJO}/invoices/viejo{n}.parquet": "v" for n in range(5)}
    s3 = S3Falso(raw_de(*nuevos), stage=viejos, pagina=2)
    r = correr(s3, tablas=["invoices"])
    assert sorted(s3.buckets[STAGE]) == [f"{PREFIJO}/invoices/p{n}.parquet" for n in range(5)]
    assert r["total_copied"] == 5 and r["total_deleted"] == 5


def test_no_permite_mismo_bucket_de_origen_y_destino():
    with pytest.raises(CopiaFallida, match="mismo"):
        handler.copiar(S3Falso(), RAW, PREFIJO, PLANTILLA, RAW, PREFIJO, TABLAS, {}, 1)


@pytest.mark.parametrize(
    "evento",
    [
        {},
        {"partition_0": "2026", "partition_1": "11", "partition_2": "27"},
        dict(EVENTO, partition_3="run_x"),
        dict(EVENTO, partition_1="../.."),
        dict(EVENTO, table_partitions="invoices"),
        dict(EVENTO, table_partitions="invoices=2026/11/27"),
        dict(EVENTO, table_partitions="../x=2026/11/27/run_01"),
    ],
)
def test_entrada_invalida(evento):
    with pytest.raises(CopiaFallida):
        handler.particiones(evento, TABLAS)


def test_particiones_sin_propias():
    assert handler.particiones(EVENTO, TABLAS) == {t: ("2026", "11", "27", "run_18") for t in TABLAS}
    assert handler.particiones(dict(EVENTO, table_partitions=""), ["a"]) == {"a": ("2026", "11", "27", "run_18")}


def test_handler_lee_el_entorno(monkeypatch):
    for clave, valor in {
        "RAW_BUCKET": RAW, "RAW_PREFIX": PREFIJO, "RAW_PATH_TEMPLATE": PLANTILLA,
        "STAGE_BUCKET": STAGE, "STAGE_PREFIX": PREFIJO, "SOURCE_REQUIRED_TABLES": "invoices, invoice_cases",
    }.items():
        monkeypatch.setenv(clave, valor)
    s3 = S3Falso(
        raw_de(
            ("invoices", "2026/11/27/run_18", "part-0.parquet", "i"),
            ("invoice_cases", "2026/11/27/run_18", "part-0.parquet", "c"),
        )
    )
    r = handler.handler(EVENTO, None, s3=s3)
    assert r["total_copied"] == 2
    monkeypatch.setenv("SOURCE_REQUIRED_TABLES", " , ")
    with pytest.raises(CopiaFallida):
        handler.handler(EVENTO, None, s3=s3)


def test_prefijos():
    assert handler.prefijo_origen("a/b/", "{tabla}/{p0}/{p1}/{p2}/{p3}/", "t", ("2026", "11", "27", "run_01")) == "a/b/t/2026/11/27/run_01/"
    assert handler.prefijo_origen("", "/{tabla}/{p0}/{p1}/{p2}/{p3}", "t", ("2026", "11", "27", "run_01")) == "t/2026/11/27/run_01/"
    assert handler.prefijo_destino("a/b/", "t") == "a/b/t/"
    assert handler.prefijo_destino("", "t") == "t/"


def test_con_tables_copia_solo_esas_y_no_toca_las_demas(monkeypatch):
    for clave, valor in {
        "RAW_BUCKET": RAW, "RAW_PREFIX": PREFIJO, "RAW_PATH_TEMPLATE": PLANTILLA,
        "STAGE_BUCKET": STAGE, "STAGE_PREFIX": PREFIJO, "SOURCE_REQUIRED_TABLES": "invoices,invoice_cases",
    }.items():
        monkeypatch.setenv(clave, valor)
    # invoice_cases no tiene datos en esta partición: con tables=[invoices] no importa
    s3 = S3Falso(
        raw_de(("invoices", "2026/11/27/run_18", "part-0.parquet", "nuevo")),
        stage={f"{PREFIJO}/invoice_cases/part-0.parquet": "de antes", f"{PREFIJO}/invoices/part-0.parquet": "viejo"},
    )
    r = handler.handler({**EVENTO, "tables": ["invoices"]}, None, s3=s3)
    assert r["total_copied"] == 1
    assert s3.buckets[STAGE] == {f"{PREFIJO}/invoices/part-0.parquet": "nuevo", f"{PREFIJO}/invoice_cases/part-0.parquet": "de antes"}


def test_tables_que_no_estan_configuradas_falla():
    with pytest.raises(CopiaFallida, match="no configuradas"):
        handler.solo_algunas(["invoices"], ["otra"])
    assert handler.solo_algunas(["a", "b"], None) == ["a", "b"]
    assert handler.solo_algunas(["a", "b"], "b") == ["b"]

