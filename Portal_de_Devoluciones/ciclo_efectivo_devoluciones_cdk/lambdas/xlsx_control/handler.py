"""Lambda de control de la ingesta automática de los archivos manuales (xlsx o csv).

Lleva en DynamoDB el estado del día de cada tabla y decide cuándo ejecutar el job de Glue. La tabla tiene una fila por
tabla de config/xlsx_tables.csv (clave `pk` = nombre de la tabla) y una fila `CONTROL` con el estado del job. Cada día se
sobrescriben las mismas filas: no se guarda historial (queda en las ejecuciones de la Step Function).

El día es el de Perú (UTC-5, sin horario de verano), el mismo que usa la capa analítica.

Acciones (campo `accion` de la entrada):
  llegada   un archivo llegó a landing. Valida la ruta y la extensión, y registra la tabla como RECIBIDO.
            Devuelve {ignorar, table, sheet, format, fecha}.
  en_stage  la tabla ya está en stage. La marca EN_STAGE y, si las tres tablas del día están en stage, reserva el job
            (fila CONTROL) con escritura condicional para que solo una ejecución lo lance. Si el job ya está corriendo,
            deja pedida una nueva corrida para cuando termine. Devuelve {lanzar, fecha_corte}.
  fin_glue  terminó el job (resultado OK o ERROR). Si mientras corría llegó otro archivo, pide relanzarlo.
            Devuelve {relanzar, fecha_corte}.
  error     falló el procesamiento de un archivo: marca la tabla como ERROR.
  aviso     revisión programada: si falta alguna tabla del día en stage, publica en SNS cuál falta.

Variables de entorno: TABLE_NAME, TABLES_CONFIG (JSON: [{"table", "sheet", "format"}]), LANDING_PREFIX, TOPIC_ARN,
ENV_NAME (para el asunto del aviso) y LOCK_MINUTES (minutos tras los que una reserva del job se considera abandonada).
"""

from __future__ import annotations

import json
import logging
import os
from datetime import datetime, timedelta, timezone
from typing import Any, Dict, List, Optional
from urllib.parse import unquote

LOG = logging.getLogger()
LOG.setLevel(logging.INFO)

PERU = timezone(timedelta(hours=-5), "America/Lima")  # Perú no tiene horario de verano
CONTROL = "CONTROL"
EXTENSION = {"xlsx": ".xlsx", "csv": ".csv"}
RECIBIDO, EN_STAGE, ERROR = "RECIBIDO", "EN_STAGE", "ERROR"
EN_CURSO, OK = "EN_CURSO", "OK"
INTENTOS_RESERVA = 5
LARGO_ERROR = 1000


class ControlError(Exception):
    """Entrada inválida."""


class Conflicto(Exception):
    """Otra ejecución cambió la fila CONTROL entre la lectura y la escritura."""


# ---------------------------------------------------------------- tiempo
def ahora_peru(ahora: Optional[datetime] = None) -> datetime:
    momento = ahora or datetime.now(timezone.utc)
    if momento.tzinfo is None:
        momento = momento.replace(tzinfo=timezone.utc)
    return momento.astimezone(PERU)


def hoy(ahora: Optional[datetime] = None) -> str:
    return ahora_peru(ahora).date().isoformat()


def marca(ahora: Optional[datetime] = None) -> str:
    """Fecha y hora de Perú, para leerla en la consola de DynamoDB."""
    return ahora_peru(ahora).strftime("%Y-%m-%d %H:%M:%S")


# ---------------------------------------------------------------- configuración
def configuracion(texto: str) -> Dict[str, dict]:
    tablas = json.loads(texto or "[]")
    if not tablas:
        raise ControlError("TABLES_CONFIG no tiene tablas")
    return {t["table"]: {"sheet": t.get("sheet", ""), "format": (t.get("format") or "xlsx").lower()} for t in tablas}


def tabla_del_archivo(clave: str, prefijo: str, tablas: Dict[str, dict]) -> tuple:
    """(tabla, motivo). Si el archivo no corresponde a ninguna tabla, tabla es None y motivo dice por qué."""
    clave = unquote(clave or "")
    base = prefijo.strip("/")
    resto = clave[len(base) + 1:] if base and clave.startswith(base + "/") else (clave if not base else None)
    if resto is None:
        return None, f"fuera del prefijo {base}/"
    partes = resto.split("/")
    if len(partes) != 2 or not partes[1]:
        return None, "no está directamente en la carpeta de una tabla"
    tabla, archivo = partes
    if tabla not in tablas:
        return None, f"carpeta {tabla!r} no es una tabla de config/xlsx_tables.csv"
    if archivo.startswith("~$"):
        return None, "archivo temporal de Excel"
    formato = tablas[tabla]["format"]
    if not archivo.lower().endswith(EXTENSION[formato]):
        return None, f"la tabla {tabla} se carga desde {formato}"
    return tabla, ""


# ---------------------------------------------------------------- DynamoDB
def leer(ddb, pk: str) -> dict:
    """Lectura fuertemente consistente: tres ejecuciones que terminan casi a la vez escriben su tabla y luego leen las
    demás; con lectura eventual una podría no ver la escritura de otra y ninguna lanzaría el job."""
    return ddb.get_item(Key={"pk": pk}, ConsistentRead=True).get("Item") or {}


def guardar_control(ddb, item: dict, version_anterior: Optional[int]) -> None:
    """Escribe CONTROL solo si nadie lo cambió desde que se leyó (bloqueo optimista con `version`)."""
    item = {**item, "pk": CONTROL, "version": (version_anterior or 0) + 1}
    try:
        if version_anterior is None:
            ddb.put_item(Item=item, ConditionExpression="attribute_not_exists(pk)")
        else:
            ddb.put_item(
                Item=item,
                ConditionExpression="version = :v",
                ExpressionAttributeValues={":v": version_anterior},
            )
    except Exception as exc:  # botocore.exceptions.ClientError
        if "ConditionalCheckFailed" in str(exc) or type(exc).__name__ == "ConditionalCheckFailedException":
            raise Conflicto() from exc
        raise


def _version(control: dict) -> Optional[int]:
    return int(control["version"]) if control.get("version") is not None else None


# ---------------------------------------------------------------- acciones
def llegada(ddb, evento: dict, tablas: Dict[str, dict], prefijo: str, ahora=None) -> dict:
    clave = evento.get("key") or ""
    tabla, motivo = tabla_del_archivo(clave, prefijo, tablas)
    if tabla is None:
        LOG.info("Archivo ignorado %s: %s", clave, motivo)
        return {"ignorar": True, "motivo": motivo, "key": clave}
    fecha = hoy(ahora)
    ddb.put_item(
        Item={
            "pk": tabla,
            "fecha": fecha,
            "estado": RECIBIDO,
            "archivo": unquote(clave),
            "tamano": int(evento.get("size") or 0),
            "hora_llegada": marca(ahora),
            "ejecucion": evento.get("ejecucion", ""),
        }
    )
    LOG.info("Tabla %s: llegó %s", tabla, clave)
    return {"ignorar": False, "table": tabla, "sheet": tablas[tabla]["sheet"], "format": tablas[tabla]["format"], "fecha": fecha}


def faltantes(ddb, tablas: Dict[str, dict], fecha: str) -> List[dict]:
    """Tablas que hoy no están en stage, con su estado."""
    salida = []
    for tabla in tablas:
        item = leer(ddb, tabla)
        if item.get("fecha") != fecha:
            salida.append({"table": tabla, "estado": "SIN_ARCHIVO"})
        elif item.get("estado") != EN_STAGE:
            salida.append({"table": tabla, "estado": item.get("estado", ""), "error": item.get("error", "")})
    return salida


def en_stage(ddb, evento: dict, tablas: Dict[str, dict], minutos_bloqueo: int, ahora=None) -> dict:
    tabla = evento.get("table")
    if tabla not in tablas:
        raise ControlError(f"Tabla inválida: {tabla!r}")
    fecha = hoy(ahora)
    item = leer(ddb, tabla)
    ddb.put_item(
        Item={
            **item,
            "pk": tabla,
            "fecha": fecha,
            "estado": EN_STAGE,
            "hora_stage": marca(ahora),
            "particion_raw": evento.get("particion", ""),
            "ejecucion": evento.get("ejecucion", item.get("ejecucion", "")),
            "error": "",
        }
    )
    faltan = faltantes(ddb, tablas, fecha)
    if faltan:
        LOG.info("Tabla %s en stage. Faltan: %s", tabla, [f["table"] for f in faltan])
        return {"lanzar": False, "fecha_corte": fecha, "faltan": [f["table"] for f in faltan]}
    return reservar_job(ddb, fecha, evento.get("ejecucion", ""), minutos_bloqueo, ahora)


def _reserva_vigente(control: dict, minutos_bloqueo: int, ahora=None) -> bool:
    if control.get("estado_glue") != EN_CURSO or not control.get("hora_inicio"):
        return False
    inicio = datetime.strptime(control["hora_inicio"], "%Y-%m-%d %H:%M:%S").replace(tzinfo=PERU)
    return ahora_peru(ahora) - inicio < timedelta(minutes=minutos_bloqueo)


def reservar_job(ddb, fecha: str, ejecucion: str, minutos_bloqueo: int, ahora=None) -> dict:
    """Reserva el job para esta ejecución. Si ya corre (reserva vigente), deja pedida una corrida más."""
    for _ in range(INTENTOS_RESERVA):
        control = leer(ddb, CONTROL)
        version = _version(control)
        try:
            if _reserva_vigente(control, minutos_bloqueo, ahora):
                guardar_control(ddb, {**control, "pendiente": True}, version)
                LOG.info("El job ya está corriendo (%s): se relanzará al terminar", control.get("ejecucion_glue"))
                return {"lanzar": False, "fecha_corte": fecha, "motivo": "job en curso; se relanza al terminar"}
            guardar_control(
                ddb,
                {
                    **control,
                    "fecha": fecha,
                    "estado_glue": EN_CURSO,
                    "hora_inicio": marca(ahora),
                    "hora_fin": "",
                    "ejecucion_glue": ejecucion,
                    "pendiente": False,
                    "error": "",
                },
                version,
            )
            LOG.info("Las tablas del %s están en stage: se lanza el job", fecha)
            return {"lanzar": True, "fecha_corte": fecha}
        except Conflicto:
            LOG.info("CONTROL cambió mientras se reservaba; se vuelve a leer")
    raise ControlError("No se pudo reservar el job: CONTROL cambia demasiado seguido")


def fin_glue(ddb, evento: dict, ahora=None) -> dict:
    resultado = (evento.get("resultado") or "").upper()
    if resultado not in (OK, ERROR):
        raise ControlError(f"resultado inválido: {resultado!r}")
    fecha = hoy(ahora)
    for _ in range(INTENTOS_RESERVA):
        control = leer(ddb, CONTROL)
        version = _version(control)
        try:
            if resultado == OK and control.get("pendiente"):
                # Llegó otro archivo mientras corría: se vuelve a correr con lo que hay en stage, sin soltar la reserva.
                guardar_control(ddb, {**control, "pendiente": False, "hora_inicio": marca(ahora), "fecha": fecha}, version)
                LOG.info("Llegó otro archivo durante el job: se relanza")
                return {"relanzar": True, "fecha_corte": fecha}
            guardar_control(
                ddb,
                {
                    **control,
                    "estado_glue": resultado,
                    "hora_fin": marca(ahora),
                    "pendiente": False,
                    "ultima_ejecucion": {
                        "fecha": control.get("fecha", fecha),
                        "estado": resultado,
                        "hora_inicio": control.get("hora_inicio", ""),
                        "hora_fin": marca(ahora),
                        "ejecucion": evento.get("ejecucion", control.get("ejecucion_glue", "")),
                    },
                    "error": _texto_error(evento.get("error")) if resultado == ERROR else "",
                },
                version,
            )
            return {"relanzar": False, "fecha_corte": fecha}
        except Conflicto:
            LOG.info("CONTROL cambió mientras se cerraba la corrida; se vuelve a leer")
    raise ControlError("No se pudo actualizar CONTROL")


def _texto_error(error: Any) -> str:
    if isinstance(error, dict):
        texto = f"{error.get('Error', '')}: {error.get('Cause', '')}"
    else:
        texto = str(error or "")
    return texto[:LARGO_ERROR]


def registrar_error(ddb, evento: dict, tablas: Dict[str, dict], ahora=None) -> dict:
    estado = evento.get("estado") or {}
    tabla = (estado.get("llegada") or {}).get("table") if isinstance(estado, dict) else None
    if tabla in tablas:
        item = leer(ddb, tabla)
        ddb.put_item(Item={**item, "pk": tabla, "fecha": hoy(ahora), "estado": ERROR, "error": _texto_error(estado.get("error"))})
        return {"table": tabla}
    return {"table": None}


def aviso(ddb, sns, topico: str, tablas: Dict[str, dict], entorno: str, ahora=None) -> dict:
    fecha = hoy(ahora)
    faltan = faltantes(ddb, tablas, fecha)
    if not faltan:
        LOG.info("Las tablas del %s están en stage", fecha)
        return {"faltan": []}
    lineas = []
    for f in faltan:
        if f["estado"] == "SIN_ARCHIVO":
            lineas.append(f"- {f['table']}: no llegó el archivo de hoy")
        elif f["estado"] == ERROR:
            lineas.append(f"- {f['table']}: el archivo de hoy falló al procesarse ({f.get('error', '')})")
        else:
            lineas.append(f"- {f['table']}: el archivo llegó y todavía se está procesando ({f['estado']})")
    mensaje = (
        f"Revisión de los archivos de devoluciones del {fecha} ({marca(ahora)}, hora de Perú).\n"
        "Faltan tablas en stage, así que el job de Glue no se ejecutó con los archivos de hoy:\n"
        + "\n".join(lineas)
        + "\n\nCuando se suba el archivo que falta, el flujo se ejecuta solo."
    )
    sns.publish(TopicArn=topico, Subject=f"[{entorno}] Faltan archivos de devoluciones del {fecha}"[:100], Message=mensaje)
    return {"faltan": [f["table"] for f in faltan]}


# ---------------------------------------------------------------- entrada
def handler(evento, contexto=None, ddb=None, sns=None, ahora: Optional[datetime] = None) -> dict:
    evento = evento or {}
    if ddb is None:
        import boto3  # disponible en el runtime de Lambda

        ddb = boto3.resource("dynamodb").Table(os.environ["TABLE_NAME"])
    tablas = configuracion(os.environ.get("TABLES_CONFIG", ""))
    accion = evento.get("accion")
    if accion == "llegada":
        return llegada(ddb, evento, tablas, os.environ.get("LANDING_PREFIX", ""), ahora)
    if accion == "en_stage":
        return en_stage(ddb, evento, tablas, int(os.environ.get("LOCK_MINUTES", "120")), ahora)
    if accion == "fin_glue":
        return fin_glue(ddb, evento, ahora)
    if accion == "error":
        return registrar_error(ddb, evento, tablas, ahora)
    if accion == "aviso":
        if sns is None:
            import boto3

            sns = boto3.client("sns")
        return aviso(ddb, sns, os.environ["TOPIC_ARN"], tablas, os.environ.get("ENV_NAME", ""), ahora)
    raise ControlError(f"Acción inválida: {accion!r}")
