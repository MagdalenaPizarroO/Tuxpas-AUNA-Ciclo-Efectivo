"""Lambda xlsx_control: estado diario de la ingesta automática en DynamoDB (simulado en memoria)."""

import importlib.util
import json
from datetime import datetime, timezone
from pathlib import Path

import pytest

_RUTA = Path(__file__).resolve().parents[2] / "lambdas" / "xlsx_control" / "handler.py"
_spec = importlib.util.spec_from_file_location("handler_xlsx_control", _RUTA)
h = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(h)

PREFIJO = "structured-data/files/CicloEfectivoPE/devoluciones"
TABLAS = [
    {"table": "1_Devo_Fisicas", "sheet": "FISICO GENERAL", "format": "xlsx"},
    {"table": "3_Envio_AMedica", "sheet": "", "format": "csv"},
    {"table": "5_CI_Devoluciones", "sheet": "cartera_interna", "format": "xlsx"},
]
# 15:00 UTC del 23-dic = 10:00 en Lima
AHORA = datetime(2026, 12, 23, 15, 0, tzinfo=timezone.utc)


class CondicionFallida(Exception):
    """Imita ClientError(ConditionalCheckFailedException)."""

    def __str__(self):
        return "An error occurred (ConditionalCheckFailedException)"


class TablaFalsa:
    """get_item y put_item de una tabla DynamoDB, con las dos condiciones que usa el Lambda."""

    def __init__(self):
        self.items = {}
        self.antes_de_escribir = None  # para simular que otra ejecución escribe en medio

    def get_item(self, Key, ConsistentRead=False):
        # Con lectura eventual, DynamoDB puede devolver un dato anterior: el Lambda siempre debe pedirla consistente.
        assert ConsistentRead is True, "get_item sin ConsistentRead=True"
        item = self.items.get(Key["pk"])
        return {"Item": dict(item)} if item else {}

    def put_item(self, Item, ConditionExpression=None, ExpressionAttributeValues=None):
        if self.antes_de_escribir:
            accion, self.antes_de_escribir = self.antes_de_escribir, None
            accion(self)
        actual = self.items.get(Item["pk"])
        if ConditionExpression == "attribute_not_exists(pk)" and actual is not None:
            raise CondicionFallida()
        if ConditionExpression == "version = :v" and (actual is None or actual.get("version") != ExpressionAttributeValues[":v"]):
            raise CondicionFallida()
        self.items[Item["pk"]] = dict(Item)


class SnsFalso:
    def __init__(self):
        self.mensajes = []

    def publish(self, **kwargs):
        self.mensajes.append(kwargs)


@pytest.fixture(autouse=True)
def entorno(monkeypatch):
    monkeypatch.setenv("TABLE_NAME", "tabla")
    monkeypatch.setenv("TABLES_CONFIG", json.dumps(TABLAS))
    monkeypatch.setenv("LANDING_PREFIX", PREFIJO)
    monkeypatch.setenv("TOPIC_ARN", "arn:aws:sns:us-east-1:111111111111:topico")
    monkeypatch.setenv("ENV_NAME", "qa")
    monkeypatch.setenv("LOCK_MINUTES", "150")


def llamar(ddb, accion, ahora=AHORA, sns=None, **kwargs):
    return h.handler({"accion": accion, "ejecucion": "arn:exec:1", **kwargs}, ddb=ddb, sns=sns, ahora=ahora)


def llega(ddb, tabla, archivo, ahora=AHORA):
    return llamar(ddb, "llegada", ahora=ahora, key=f"{PREFIJO}/{tabla}/{archivo}", size=123)


def en_stage(ddb, tabla, ahora=AHORA):
    return llamar(ddb, "en_stage", ahora=ahora, table=tabla, particion="2026/12/23/run_15")


# ---------------------------------------------------------------- llegada
def test_llegada_valida_registra_recibido_con_fecha_de_peru():
    ddb = TablaFalsa()
    r = llega(ddb, "3_Envio_AMedica", "BASE_GENERAL%2023-12-26.csv")
    assert r == {"ignorar": False, "table": "3_Envio_AMedica", "sheet": "", "format": "csv", "fecha": "2026-12-23"}
    item = ddb.items["3_Envio_AMedica"]
    assert (item["estado"], item["fecha"], item["tamano"]) == ("RECIBIDO", "2026-12-23", 123)
    assert item["archivo"] == f"{PREFIJO}/3_Envio_AMedica/BASE_GENERAL 23-12-26.csv"
    assert item["hora_llegada"] == "2026-12-23 10:00:00"


def test_a_las_21_de_lima_todavia_es_el_mismo_dia():
    ddb = TablaFalsa()
    r = llega(ddb, "1_Devo_Fisicas", "x.xlsx", ahora=datetime(2026, 12, 24, 2, 0, tzinfo=timezone.utc))
    assert r["fecha"] == "2026-12-23"


@pytest.mark.parametrize(
    "clave, motivo",
    [
        (f"{PREFIJO}/3_Envio_AMedica/BASE.xlsx", "se carga desde csv"),
        (f"{PREFIJO}/1_Devo_Fisicas/~$Registro.xlsx", "temporal"),
        (f"{PREFIJO}/1_Devo_Fisicas/viejos/Registro.xlsx", "directamente"),
        (f"{PREFIJO}/Otra_Tabla/a.xlsx", "no es una tabla"),
        ("otro/prefijo/1_Devo_Fisicas/a.xlsx", "fuera del prefijo"),
    ],
)
def test_archivos_que_se_ignoran(clave, motivo):
    ddb = TablaFalsa()
    r = llamar(ddb, "llegada", key=clave, size=1)
    assert r["ignorar"] is True and motivo in r["motivo"]
    assert ddb.items == {}


def test_extension_en_mayusculas_se_acepta():
    assert llega(TablaFalsa(), "5_CI_Devoluciones", "Cartera Interna 23.12.XLSX")["ignorar"] is False


# ---------------------------------------------------------------- en_stage y reserva del job
def test_con_una_o_dos_tablas_no_se_lanza_el_job():
    ddb = TablaFalsa()
    r1 = en_stage(ddb, "1_Devo_Fisicas")
    r2 = en_stage(ddb, "3_Envio_AMedica")
    assert (r1["lanzar"], r2["lanzar"]) == (False, False)
    assert r2["faltan"] == ["5_CI_Devoluciones"]
    assert "CONTROL" not in ddb.items


def test_con_las_tres_tablas_del_dia_se_lanza_una_vez():
    ddb = TablaFalsa()
    en_stage(ddb, "1_Devo_Fisicas")
    en_stage(ddb, "3_Envio_AMedica")
    r = en_stage(ddb, "5_CI_Devoluciones")
    assert r == {"lanzar": True, "fecha_corte": "2026-12-23"}
    c = ddb.items["CONTROL"]
    assert (c["estado_glue"], c["fecha"], c["pendiente"], c["version"]) == ("EN_CURSO", "2026-12-23", False, 1)


def test_una_tabla_de_ayer_no_cuenta():
    ddb = TablaFalsa()
    ayer = datetime(2026, 12, 22, 15, 0, tzinfo=timezone.utc)
    en_stage(ddb, "1_Devo_Fisicas", ahora=ayer)
    en_stage(ddb, "3_Envio_AMedica")
    r = en_stage(ddb, "5_CI_Devoluciones")
    assert r["lanzar"] is False and r["faltan"] == ["1_Devo_Fisicas"]


def test_si_el_job_ya_corre_queda_pendiente_y_se_relanza_al_terminar():
    ddb = TablaFalsa()
    for t in ("1_Devo_Fisicas", "3_Envio_AMedica"):
        en_stage(ddb, t)
    assert en_stage(ddb, "5_CI_Devoluciones")["lanzar"] is True
    # Llega otra versión de un archivo mientras el job corre
    r = en_stage(ddb, "3_Envio_AMedica", ahora=datetime(2026, 12, 23, 15, 10, tzinfo=timezone.utc))
    assert r["lanzar"] is False and ddb.items["CONTROL"]["pendiente"] is True
    fin = llamar(ddb, "fin_glue", resultado="OK", ahora=datetime(2026, 12, 23, 15, 20, tzinfo=timezone.utc))
    assert fin == {"relanzar": True, "fecha_corte": "2026-12-23"}
    assert ddb.items["CONTROL"]["estado_glue"] == "EN_CURSO" and ddb.items["CONTROL"]["pendiente"] is False
    fin2 = llamar(ddb, "fin_glue", resultado="OK", ahora=datetime(2026, 12, 23, 15, 30, tzinfo=timezone.utc))
    assert fin2["relanzar"] is False
    c = ddb.items["CONTROL"]
    assert c["estado_glue"] == "OK" and c["ultima_ejecucion"]["estado"] == "OK" and c["hora_fin"] == "2026-12-23 10:30:00"


def test_archivo_nuevo_despues_de_que_el_job_termino_lo_vuelve_a_lanzar():
    ddb = TablaFalsa()
    for t in ("1_Devo_Fisicas", "3_Envio_AMedica", "5_CI_Devoluciones"):
        en_stage(ddb, t)
    llamar(ddb, "fin_glue", resultado="OK")
    r = en_stage(ddb, "1_Devo_Fisicas", ahora=datetime(2026, 12, 23, 16, 0, tzinfo=timezone.utc))
    assert r["lanzar"] is True


def test_una_reserva_abandonada_se_puede_retomar():
    ddb = TablaFalsa()
    for t in ("1_Devo_Fisicas", "3_Envio_AMedica", "5_CI_Devoluciones"):
        en_stage(ddb, t)
    # Tres horas después (LOCK_MINUTES = 150) la reserva se da por abandonada
    r = en_stage(ddb, "1_Devo_Fisicas", ahora=datetime(2026, 12, 23, 18, 0, tzinfo=timezone.utc))
    assert r["lanzar"] is True


def test_si_otra_ejecucion_escribe_en_medio_se_vuelve_a_leer_y_no_se_lanza_dos_veces():
    ddb = TablaFalsa()
    for t in ("1_Devo_Fisicas", "3_Envio_AMedica"):
        en_stage(ddb, t)
    item_5 = {"pk": "5_CI_Devoluciones", "fecha": "2026-12-23", "estado": "EN_STAGE"}
    ddb.items["5_CI_Devoluciones"] = item_5

    def otra_ejecucion_reserva(tabla):
        # Simula que otra ejecución reservó el job justo antes que esta (antes del put de CONTROL de esta).
        tabla.items["CONTROL"] = {"pk": "CONTROL", "version": 1, "estado_glue": "EN_CURSO", "hora_inicio": "2026-12-23 10:00:00", "fecha": "2026-12-23"}

    # El primer put es el de la tabla 1_Devo_Fisicas en en_stage; la simulación debe ocurrir antes del put de CONTROL.
    original = ddb.put_item

    def put(Item, **kw):
        if Item["pk"] == "CONTROL" and "CONTROL" not in ddb.items:
            otra_ejecucion_reserva(ddb)
        return original(Item, **kw)

    ddb.put_item = put
    r = en_stage(ddb, "1_Devo_Fisicas")
    assert r["lanzar"] is False  # la otra ejecución ya lo tiene: esta deja pedida una corrida más
    assert ddb.items["CONTROL"]["pendiente"] is True and ddb.items["CONTROL"]["version"] == 2


# ---------------------------------------------------------------- errores
def test_error_de_un_archivo_marca_la_tabla():
    ddb = TablaFalsa()
    llega(ddb, "5_CI_Devoluciones", "c.xlsx")
    estado = {"llegada": {"table": "5_CI_Devoluciones"}, "error": {"Error": "CargaFallida", "Cause": "No existe la hoja"}}
    assert llamar(ddb, "error", estado=estado) == {"table": "5_CI_Devoluciones"}
    item = ddb.items["5_CI_Devoluciones"]
    assert item["estado"] == "ERROR" and "No existe la hoja" in item["error"]


def test_error_antes_de_saber_la_tabla_no_falla():
    assert llamar(TablaFalsa(), "error", estado={"detail": {}, "error": {"Error": "x"}}) == {"table": None}


def test_fin_con_error_registra_el_error_y_no_relanza():
    ddb = TablaFalsa()
    for t in ("1_Devo_Fisicas", "3_Envio_AMedica", "5_CI_Devoluciones"):
        en_stage(ddb, t)
    r = llamar(ddb, "fin_glue", resultado="ERROR", error={"Error": "States.TaskFailed", "Cause": "Job falló"})
    assert r["relanzar"] is False
    assert ddb.items["CONTROL"]["estado_glue"] == "ERROR" and "Job falló" in ddb.items["CONTROL"]["error"]


# ---------------------------------------------------------------- aviso
def test_aviso_lista_lo_que_falta():
    ddb, sns = TablaFalsa(), SnsFalso()
    en_stage(ddb, "1_Devo_Fisicas")
    llega(ddb, "5_CI_Devoluciones", "c.xlsx")
    r = llamar(ddb, "aviso", sns=sns, ahora=datetime(2026, 12, 23, 16, 15, tzinfo=timezone.utc))
    assert r == {"faltan": ["3_Envio_AMedica", "5_CI_Devoluciones"]}
    (m,) = sns.mensajes
    assert m["Subject"] == "[qa] Faltan archivos de devoluciones del 2026-12-23"
    assert "3_Envio_AMedica: no llegó el archivo de hoy" in m["Message"]
    assert "5_CI_Devoluciones: el archivo llegó y todavía se está procesando" in m["Message"]
    assert "11:15:00" in m["Message"]


def test_sin_faltantes_no_avisa():
    ddb, sns = TablaFalsa(), SnsFalso()
    for t in ("1_Devo_Fisicas", "3_Envio_AMedica", "5_CI_Devoluciones"):
        en_stage(ddb, t)
    assert llamar(ddb, "aviso", sns=sns) == {"faltan": []}
    assert sns.mensajes == []


def test_accion_invalida():
    with pytest.raises(h.ControlError):
        llamar(TablaFalsa(), "otra")


def test_tres_ejecuciones_casi_simultaneas_lanzan_el_job_exactamente_una_vez():
    """Cada ejecución escribe su tabla y después lee las demás: con las tres escrituras hechas, solo una reserva el job."""
    ddb = TablaFalsa()
    # A y B ya escribieron su tabla EN_STAGE cuando C escribe la suya y lee
    ddb.items["1_Devo_Fisicas"] = {"pk": "1_Devo_Fisicas", "fecha": "2026-12-23", "estado": "EN_STAGE"}
    ddb.items["3_Envio_AMedica"] = {"pk": "3_Envio_AMedica", "fecha": "2026-12-23", "estado": "EN_STAGE"}
    resultados = [en_stage(ddb, "5_CI_Devoluciones")]
    # A y B terminan después y vuelven a evaluar: ven el job ya reservado y solo piden una corrida más
    resultados += [en_stage(ddb, "1_Devo_Fisicas"), en_stage(ddb, "3_Envio_AMedica")]
    assert [r["lanzar"] for r in resultados] == [True, False, False]

