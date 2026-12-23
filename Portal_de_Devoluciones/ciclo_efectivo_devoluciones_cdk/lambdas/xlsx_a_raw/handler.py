"""Lambda que convierte un archivo de landing (xlsx o csv) a Parquet en raw, para una tabla.

Entrada (la arma la Step Function, una ejecución por tabla):
  table       nombre de la tabla; es la carpeta en landing y en raw.
  sheet       hoja del xlsx que se carga (no se usa con csv).
  format      "xlsx" (por defecto) o "csv".
  started_at  (opcional) inicio de la ejecución, ISO 8601. Define la partición; sin él se usa la hora actual (UTC).
Proceso:
  1. Toma el archivo más reciente (por fecha de modificación) con la extensión del formato (.xlsx o .csv) de
     {LANDING_PREFIX}/{table}/ en el bucket landing.
  2. xlsx: lee la hoja indicada. csv: detecta la codificación (UTF-8, con o sin BOM; si no, cp1252) y el separador
     (; , tabulador o |). En ambos casos la primera fila son los encabezados y las filas totalmente vacías se omiten.
  3. Escribe {RAW_PREFIX}/{table}/{año}/{mes}/{día}/run_{hora UTC}/{table}.parquet en el bucket raw.
     Si se repite la carga en la misma hora, el archivo se sobrescribe.
Columnas: los encabezados se pasan a minúsculas sin tildes, con guion bajo (nombre repetido: sufijo _2, _3; vacío: col_N).
Tipos: en un xlsx, una columna conserva su tipo si todos sus valores lo comparten (texto, número, fecha, booleano);
si mezcla tipos (por ejemplo números y "#N/A"), se guarda como texto. Un csv no trae tipos: todas las columnas quedan
como texto, igual que en la tabla de Athena que lo lee (se conservan los ceros a la izquierda).
Salida: la partición escrita (partition_0..3), para que el siguiente paso la resuelva.
Variables de entorno: LANDING_BUCKET, LANDING_PREFIX, RAW_BUCKET, RAW_PREFIX.
Dependencias (capa AWS SDK for pandas): pyarrow y openpyxl.
"""
from __future__ import annotations

import csv
import logging
import os
import re
import tempfile
import unicodedata
from datetime import datetime, timezone
from pathlib import Path
from typing import Any, List, Optional, Sequence, Tuple

LOG = logging.getLogger()
LOG.setLevel(logging.INFO)

_RE_TABLA = re.compile(r"^[A-Za-z0-9_]{1,128}$")
FILAS_POR_GRUPO = 100_000
EXTENSION = {"xlsx": ".xlsx", "csv": ".csv"}
SEPARADORES = (";", ",", "\t", "|")  # en orden de preferencia si hay empate


class CargaFallida(Exception):
    """El xlsx no existe, la hoja no está o la entrada es inválida."""


def particion(inicio: Optional[str], ahora: Optional[datetime] = None) -> Tuple[str, str, str, str]:
    """(año, mes, día, run_HH) en UTC a partir del inicio de la ejecución (ISO 8601) o de la hora actual."""
    if inicio:
        try:
            momento = datetime.fromisoformat(inicio.strip().replace("Z", "+00:00"))
        except ValueError as exc:
            raise CargaFallida(f"started_at inválido: {inicio!r}") from exc
        momento = momento.replace(tzinfo=timezone.utc) if momento.tzinfo is None else momento.astimezone(timezone.utc)
    else:
        momento = ahora or datetime.now(timezone.utc)
    return f"{momento.year:04d}", f"{momento.month:02d}", f"{momento.day:02d}", f"run_{momento.hour:02d}"


def ruta_tabla(prefijo: str, tabla: str) -> str:
    base = prefijo.strip("/")
    return f"{base}/{tabla}/" if base else f"{tabla}/"


def archivo_mas_reciente(s3, bucket: str, prefijo: str, formato: str = "xlsx") -> str:
    """Clave del archivo más reciente de ese formato bajo el prefijo (sin entrar a subcarpetas).

    Ignora los archivos temporales de Excel (~$).
    """
    extension = EXTENSION[formato]
    candidatos: List[dict] = []
    token = None
    while True:
        parametros = {"Bucket": bucket, "Prefix": prefijo, "Delimiter": "/"}
        if token:
            parametros["ContinuationToken"] = token
        respuesta = s3.list_objects_v2(**parametros)
        for o in respuesta.get("Contents", []):
            nombre = o["Key"][len(prefijo):]
            if nombre.lower().endswith(extension) and not nombre.startswith("~$"):
                candidatos.append(o)
        if not respuesta.get("IsTruncated"):
            break
        token = respuesta["NextContinuationToken"]
    if not candidatos:
        raise CargaFallida(f"No hay archivos {extension} en s3://{bucket}/{prefijo}")
    return max(candidatos, key=lambda o: o["LastModified"])["Key"]


def nombre_columna(texto: Any, posicion: int) -> str:
    """Encabezado en minúsculas, sin tildes y con guion bajo; vacío: col_N."""
    sin_tildes = unicodedata.normalize("NFKD", "" if texto is None else str(texto))
    sin_tildes = "".join(c for c in sin_tildes if not unicodedata.combining(c))
    limpio = re.sub(r"[^a-z0-9]+", "_", sin_tildes.lower()).strip("_")
    return limpio or f"col_{posicion + 1}"


def nombres_columnas(encabezados: Sequence[Any]) -> List[str]:
    """Nombres únicos: si uno se repite, se agrega _2, _3..."""
    vistos: dict = {}
    nombres: List[str] = []
    for i, encabezado in enumerate(encabezados):
        base = nombre_columna(encabezado, i)
        vistos[base] = vistos.get(base, 0) + 1
        nombres.append(base if vistos[base] == 1 else f"{base}_{vistos[base]}")
    return nombres


def leer_hoja(ruta: Path, hoja: str) -> Tuple[List[Any], List[List[Any]]]:
    """(encabezados, columnas). Lee en modo streaming; las filas vacías se omiten y las filas se ajustan al ancho del encabezado."""
    from openpyxl import load_workbook

    libro = load_workbook(ruta, read_only=True, data_only=True)
    try:
        if hoja not in libro.sheetnames:
            raise CargaFallida(f"La hoja {hoja!r} no existe. Hojas del archivo: {', '.join(libro.sheetnames)}")
        filas = libro[hoja].iter_rows(values_only=True)
        encabezados: List[Any] = []
        for fila in filas:
            if any(v is not None for v in fila):
                encabezados = list(fila)
                break
        while encabezados and encabezados[-1] is None:
            encabezados.pop()
        if not encabezados:
            raise CargaFallida(f"La hoja {hoja!r} está vacía")
        ancho = len(encabezados)
        columnas: List[List[Any]] = [[] for _ in range(ancho)]
        for fila in filas:
            if not any(v is not None for v in fila):
                continue
            valores = list(fila[:ancho])
            valores += [None] * (ancho - len(valores))
            for columna, valor in zip(columnas, valores):
                columna.append(valor)
    finally:
        libro.close()
    return encabezados, columnas


def _codificacion(ruta: Path) -> str:
    """UTF-8 (con o sin BOM) si el archivo lo es; si no, cp1252 (el de Excel en Windows)."""
    try:
        with open(ruta, "r", encoding="utf-8-sig", newline="") as f:
            while f.read(1 << 20):
                pass
        return "utf-8-sig"
    except UnicodeDecodeError:
        return "cp1252"


def _separador(linea: str) -> str:
    """El separador más frecuente en la primera línea; sin ninguno (una sola columna), la coma."""
    mejor = max(SEPARADORES, key=lambda s: linea.count(s))
    return mejor if linea.count(mejor) else ","


def leer_csv(ruta: Path) -> Tuple[List[Any], List[List[Any]]]:
    """(encabezados, columnas) de un csv. Todo queda como texto; una celda vacía queda en NULL.

    Las filas totalmente vacías se omiten y las demás se ajustan al ancho del encabezado.
    """
    csv.field_size_limit(10_000_000)
    with open(ruta, "r", encoding=_codificacion(ruta), newline="") as f:
        separador = _separador(f.readline())
        f.seek(0)
        encabezados: List[Any] = []
        columnas: List[List[Any]] = []
        ancho = 0
        for fila in csv.reader(f, delimiter=separador, quotechar=chr(34)):
            if not any(v.strip() for v in fila):
                continue
            if not encabezados:
                encabezados = [v.strip() for v in fila]
                while encabezados and not encabezados[-1]:
                    encabezados.pop()
                ancho = len(encabezados)
                columnas = [[] for _ in range(ancho)]
                continue
            valores = fila[:ancho] + [""] * (ancho - len(fila))
            for columna, valor in zip(columnas, valores):
                columna.append(valor if valor != "" else None)
    if not encabezados:
        raise CargaFallida("El archivo csv está vacío")
    return encabezados, columnas


def a_tabla_arrow(encabezados: Sequence[Any], columnas: Sequence[Sequence[Any]]):
    """Tabla de pyarrow. Columna con tipos mezclados o sin valores: texto."""
    import pyarrow as pa

    arreglos = []
    for valores in columnas:
        try:
            arreglo = pa.array(valores)
            if pa.types.is_null(arreglo.type):
                arreglo = arreglo.cast(pa.string())
        except (pa.ArrowInvalid, pa.ArrowTypeError, OverflowError):
            arreglo = pa.array([None if v is None else str(v) for v in valores], type=pa.string())
        arreglos.append(arreglo)
    return pa.table(arreglos, names=nombres_columnas(encabezados))


def cargar(
    s3,
    landing_bucket: str,
    landing_prefijo: str,
    raw_bucket: str,
    raw_prefijo: str,
    tabla: str,
    hoja: str,
    inicio: Optional[str] = None,
    carpeta_tmp: Optional[str] = None,
    ahora: Optional[datetime] = None,
    formato: str = "xlsx",
) -> dict:
    import pyarrow.parquet as pq

    if not _RE_TABLA.match(tabla or ""):
        raise CargaFallida(f"Nombre de tabla inválido: {tabla!r}")
    if formato not in EXTENSION:
        raise CargaFallida(f"Formato inválido: {formato!r} (xlsx o csv)")
    if formato == "xlsx" and (not hoja or not hoja.strip()):
        raise CargaFallida(f"Falta la hoja para la tabla {tabla}")
    p0, p1, p2, p3 = particion(inicio, ahora)
    clave_xlsx = archivo_mas_reciente(s3, landing_bucket, ruta_tabla(landing_prefijo, tabla), formato)
    LOG.info("Tabla %s: leyendo s3://%s/%s (%s%s)", tabla, landing_bucket, clave_xlsx, formato, f", hoja {hoja}" if formato == "xlsx" else "")
    with tempfile.TemporaryDirectory(dir=carpeta_tmp) as tmp:
        origen = Path(tmp) / f"origen{EXTENSION[formato]}"
        destino = Path(tmp) / f"{tabla}.parquet"
        s3.download_file(landing_bucket, clave_xlsx, str(origen))
        encabezados, columnas = leer_hoja(origen, hoja) if formato == "xlsx" else leer_csv(origen)
        filas = len(columnas[0]) if columnas else 0
        tabla_arrow = a_tabla_arrow(encabezados, columnas)
        del columnas
        pq.write_table(tabla_arrow, destino, compression="snappy", row_group_size=FILAS_POR_GRUPO)
        clave_raw = f"{ruta_tabla(raw_prefijo, tabla)}{p0}/{p1}/{p2}/{p3}/{tabla}.parquet"
        s3.upload_file(str(destino), raw_bucket, clave_raw)
    LOG.info("Tabla %s: %d filas, %d columnas -> s3://%s/%s", tabla, filas, tabla_arrow.num_columns, raw_bucket, clave_raw)
    return {
        "table": tabla,
        "partition_0": p0,
        "partition_1": p1,
        "partition_2": p2,
        "partition_3": p3,
        "source_file": f"s3://{landing_bucket}/{clave_xlsx}",
        "target_file": f"s3://{raw_bucket}/{clave_raw}",
        "rows": filas,
        "columns": tabla_arrow.num_columns,
    }


def handler(evento, contexto=None, s3=None) -> dict:
    if s3 is None:
        import boto3  # disponible en el runtime de Lambda

        s3 = boto3.client("s3")
    evento = evento or {}
    return cargar(
        s3,
        os.environ["LANDING_BUCKET"],
        os.environ.get("LANDING_PREFIX", ""),
        os.environ["RAW_BUCKET"],
        os.environ.get("RAW_PREFIX", ""),
        evento.get("table", ""),
        evento.get("sheet", ""),
        evento.get("started_at"),
        formato=evento.get("format") or "xlsx",
    )
