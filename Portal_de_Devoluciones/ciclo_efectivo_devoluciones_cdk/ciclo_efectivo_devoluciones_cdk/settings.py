"""Configuración del proyecto, leída desde variables de entorno (archivo .env).

Ningún nombre de bucket, base de datos o recurso se escribe en el código: todo sale de aquí.
El archivo se elige con la variable ENV_FILE (por defecto ".env", relativo a la raíz del proyecto).
"""

from __future__ import annotations

import csv
import os
import re
from dataclasses import dataclass
from datetime import date
from pathlib import Path
from typing import Mapping, Optional, Tuple

RAIZ_PROYECTO = Path(__file__).resolve().parent.parent

# Valores aceptados por CloudWatch Logs para la retención (días).
RETENCIONES_VALIDAS = (1, 3, 5, 7, 14, 30, 60, 90, 120, 150, 180, 365, 400, 545, 731, 1827, 3653)

_RE_ENV = re.compile(r"^[a-z][a-z0-9]{1,9}$")
_RE_PROYECTO = re.compile(r"^[a-z][a-z0-9-]{1,40}[a-z0-9]$")
_RE_TAG_PROYECTO = re.compile(r"^[A-Za-z][A-Za-z0-9-]{1,40}[A-Za-z0-9]$")
_RE_BUCKET = re.compile(r"^[a-z0-9][a-z0-9.-]{1,61}[a-z0-9]$")
_RE_BASE = re.compile(r"^[a-z0-9_-]{1,255}$")
_RE_CUENTA = re.compile(r"^\d{12}$")
_RE_REGION = re.compile(r"^[a-z]{2}(-[a-z]+)+-\d$")
_RE_TOPIC = re.compile(r"^[A-Za-z0-9_-]{1,256}$")
_RE_ROL = re.compile(r"^[A-Za-z0-9+=,.@_-]{1,64}$")
_RE_EMAIL = re.compile(r"^[^@\s]+@[^@\s]+\.[^@\s]+$")
_RE_TABLA = re.compile(r"^[A-Za-z0-9_]{1,128}$")
# Tablas de origen que lee el job (staging.TABLAS_ORIGEN). Es el valor por defecto de SOURCE_REQUIRED_TABLES.
TABLAS_ORIGEN_POR_DEFECTO = (
    "invoice_cases",
    "invoices",
    "return_letters",
    "case_history",
    "workflow_states",
    "reason_types",
    "insurance_companies",
    "insurance_blueprints",
    "sites",
    "temp_users",
    "invoice_drafts",
)


class ConfigError(ValueError):
    """La configuración del .env es inválida o incompleta."""


@dataclass(frozen=True)
class Settings:
    # Identidad y tags
    env: str
    project: str
    # Nombre completo del proyecto: va en el tag project:name:first
    project_tag: str
    account: str
    region: str
    # Tags obligatorios de la organización
    created_by: str
    team: str
    # Rol IAM existente que usa el job de Glue (este proyecto no lo crea)
    glue_role_name: str
    # Bucket donde se suben los assets del despliegue (script y librería del job, plantilla)
    assets_bucket: str
    # Origen de datos
    source_layer: str
    source_mode: str
    raw_bucket: str
    raw_prefix: str
    raw_database: Optional[str]
    stage_bucket: Optional[str]
    stage_prefix: str
    stage_database: Optional[str]
    source_path_template: str
    # Tablas de origen cuya partición revisa el Lambda que resuelve la partición más reciente
    source_required_tables: Tuple[str, ...]
    # Destino analítico
    analytics_bucket: str
    analytics_prefix: str
    analytics_database: str
    # Glue
    glue_version: str
    glue_worker_type: str
    glue_num_workers: int
    glue_execution_class: str
    glue_timeout_min: int
    glue_max_retries: int
    # Alertas y operación
    sns_topic_name: str
    alert_emails: Tuple[str, ...]
    use_lake_formation: bool
    log_retention_days: int
    # Ingesta de archivos xlsx (landing -> raw -> stage). Sin XLSX_LANDING_BUCKET no se crea nada.
    xlsx_landing_bucket: Optional[str] = None
    xlsx_landing_prefix: str = ""
    xlsx_raw_prefix: str = ""
    xlsx_stage_prefix: str = ""
    # (tabla, hoja, formato) leídos de config/xlsx_tables.csv. Formato: xlsx o csv (el csv no usa hoja).
    xlsx_tablas: Tuple[Tuple[str, str, str], ...] = ()
    # Ruta de las tablas analíticas que combinan el portal con los xlsx, bajo ANALYTICS_BUCKET
    xlsx_analytics_prefix: str = ""
    # Primer día de casos del portal que entra a esas tablas (el portal pasó a producción el 10-ago-2026)
    portal_fecha_desde: date = date(2026, 8, 10)
    # Historial de estados de SAP en el Glue Catalog. La base cambia por ambiente (QA: raw; PRD: stage).
    sap_hist_database: str = ""
    sap_hist_table: str = "zfi_hist_fact"
    # fact_encuentros_devo (reemplaza a data_encuentros_devo del sandbox). Se construye solo si hay
    # ENCUENTROS_BWT_DATABASE; sin ella el job omite la tabla. 0bill_num está en la base de SAP_HIST_DATABASE.
    encuentros_bwt_database: str = ""
    encuentros_bwt_table: str = "bwt_fact_completo"
    encuentros_his_database: str = "auna_dl_staging_his510"
    encuentros_tipo_episodio_table: str = "xhisprd_tipo_episodio"
    encuentros_mecanismo_table: str = "xhisprd_mecanismo_fact"
    sap_bill_table: str = "0bill_num"

    # ---- Derivados ----
    # Nombres de recursos. Base común: auna-dla{ENV}-{PROJECT}. Guion bajo en los nombres de recursos
    # (job, Step Function, Lambda, roles); CloudFormation no admite guion bajo, por eso el stack lleva guion.
    @property
    def name_prefix(self) -> str:
        return f"auna-dla{self.env}-{self.project}"

    def nombre(self, componente: str) -> str:
        """Nombre de recurso: auna-dla{ENV}-{PROJECT}-{componente}."""
        return f"{self.name_prefix}-{componente}"

    @property
    def nombre_stack(self) -> str:
        return self.nombre("capa-analytics-stack")

    @property
    def nombre_base_analytics(self) -> str:
        """Base de datos del Glue Catalog por defecto: auna-dl-{ENV}-analytics-{PROJECT}."""
        return f"auna-dl{self.env}-analytics-{self.project}"

    @property
    def nombre_job(self) -> str:
        return self.nombre("crea_tablas_analytics-job")

    @property
    def nombre_flujo(self) -> str:
        return self.nombre("capa_analytics-sfn")

    @property
    def nombre_rol_flujo(self) -> str:
        return self.nombre("capa_analytics-sfn-role")

    @property
    def nombre_rol_eventos(self) -> str:
        return self.nombre("capa_analytics-event-role")

    @property
    def nombre_lambda(self) -> str:
        return self.nombre("start_flow-fn")

    @property
    def nombre_rol_lambda(self) -> str:
        return self.nombre("capa_analytics-fn-role")

    @property
    def nombre_lambda_stage(self) -> str:
        return self.nombre("copy_stage-fn")

    @property
    def nombre_rol_lambda_stage(self) -> str:
        return self.nombre("copy_stage-fn-role")

    @property
    def xlsx_activo(self) -> bool:
        return bool(self.xlsx_landing_bucket)

    @property
    def encuentros_activo(self) -> bool:
        """fact_encuentros_devo se construye solo con la ingesta de xlsx activa y ENCUENTROS_BWT_DATABASE configurada."""
        return self.xlsx_activo and bool(self.encuentros_bwt_database)

    # Ingesta xlsx: nombres de recursos (auna-dla{ENV}-{PROJECT}-xlsx_...)
    @property
    def nombre_lambda_xlsx(self) -> str:
        return self.nombre("xlsx_to_raw-fn")

    @property
    def nombre_rol_lambda_xlsx(self) -> str:
        return self.nombre("xlsx_to_raw-fn-role")

    @property
    def nombre_lambda_xlsx_resolver(self) -> str:
        return self.nombre("xlsx_resolve-fn")

    @property
    def nombre_rol_lambda_xlsx_resolver(self) -> str:
        return self.nombre("xlsx_resolve-fn-role")

    @property
    def nombre_lambda_xlsx_stage(self) -> str:
        return self.nombre("xlsx_copy_stage-fn")

    @property
    def nombre_rol_lambda_xlsx_stage(self) -> str:
        return self.nombre("xlsx_copy_stage-fn-role")

    @property
    def nombre_flujo_xlsx(self) -> str:
        return self.nombre("xlsx_ingest-sfn")

    @property
    def nombre_rol_flujo_xlsx(self) -> str:
        return self.nombre("xlsx_ingest-sfn-role")

    @property
    def nombre_grupo_logs_flujo_xlsx(self) -> str:
        return f"/aws/vendedlogs/states/{self.nombre('xlsx_ingest-sfn')}"

    # Ingesta automática: un archivo que llega a landing dispara su procesamiento; con las tres tablas del día en
    # stage se ejecuta el job. El estado del día se lleva en DynamoDB.
    @property
    def nombre_tabla_control_xlsx(self) -> str:
        return self.nombre("xlsx_control-ddb")

    @property
    def nombre_lambda_xlsx_control(self) -> str:
        return self.nombre("xlsx_control-fn")

    @property
    def nombre_rol_lambda_xlsx_control(self) -> str:
        return self.nombre("xlsx_control-fn-role")

    @property
    def nombre_flujo_xlsx_archivo(self) -> str:
        return self.nombre("xlsx_archivo-sfn")

    @property
    def nombre_rol_flujo_xlsx_archivo(self) -> str:
        return self.nombre("xlsx_archivo-sfn-role")

    @property
    def nombre_grupo_logs_flujo_xlsx_archivo(self) -> str:
        return f"/aws/vendedlogs/states/{self.nombre('xlsx_archivo-sfn')}"

    @property
    def nombre_regla_xlsx_llegada(self) -> str:
        return self.nombre("xlsx_llegada-rule")

    @property
    def nombre_rol_eventos_xlsx(self) -> str:
        return self.nombre("xlsx_llegada-event-role")

    @property
    def nombre_regla_xlsx_aviso_base(self) -> str:
        return self.nombre("xlsx_aviso-sch")

    @property
    def nombre_job_xlsx(self) -> str:
        return self.nombre("crea_tablas_xlsx-job")

    @property
    def xlsx_stage_root(self) -> str:
        return _s3_uri(str(self.stage_bucket), self.xlsx_stage_prefix)

    @property
    def xlsx_analytics_path(self) -> str:
        return _s3_uri(self.analytics_bucket, self.xlsx_analytics_prefix)

    @property
    def nombre_topic(self) -> str:
        return self.nombre("mensajes-sns")

    @property
    def nombre_grupo_logs_flujo(self) -> str:
        return f"/aws/vendedlogs/states/{self.nombre('sfn')}"

    @property
    def nombre_regla_base(self) -> str:
        """Base del nombre de las reglas de EventBridge. Con varias programaciones se agrega el sufijo del cron."""
        return self.nombre("sfn-start-sch")
    @property
    def assets_prefix(self) -> str:
        """Prefijo de los assets en el bucket de artefactos: el mismo de ANALYTICS_PREFIX."""
        return f"{self.analytics_prefix}/"

    @property
    def es_produccion(self) -> bool:
        return self.env in ("prd", "prod")

    @property
    def source_bucket(self) -> str:
        return self.raw_bucket if self.source_layer == "raw" else str(self.stage_bucket)

    @property
    def source_prefix(self) -> str:
        return self.raw_prefix if self.source_layer == "raw" else self.stage_prefix

    @property
    def source_database(self) -> Optional[str]:
        return self.raw_database if self.source_layer == "raw" else self.stage_database

    @property
    def source_root(self) -> str:
        return _s3_uri(self.source_bucket, self.source_prefix)

    @property
    def stage_root(self) -> str:
        return _s3_uri(str(self.stage_bucket), self.stage_prefix)

    @property
    def analytics_path(self) -> str:
        return _s3_uri(self.analytics_bucket, self.analytics_prefix)

    @property
    def tags(self) -> dict:
        etiquetas = {
            "createdBy": self.created_by,
            "team": self.team,
            "environment": self.env,
            "project:name:first": self.project_tag,
            "ManagedBy": "CDK",
        }
        return etiquetas


ARCHIVO_TABLAS_XLSX = RAIZ_PROYECTO / "config" / "xlsx_tables.csv"


FORMATOS_ARCHIVO = ("xlsx", "csv")


def cargar_tablas_xlsx(ruta: Path) -> Tuple[Tuple[str, str, str], ...]:
    """Lee config/xlsx_tables.csv (separador ";"): TABLE, SHEET y FORMAT (opcional; por defecto xlsx).

    Devuelve (tabla, hoja, formato). Un xlsx necesita su hoja; un csv no la usa.
    """
    if not ruta.exists():
        raise ConfigError(f"No existe {ruta.name} (archivos a ingerir)")
    tablas: list[Tuple[str, str, str]] = []
    with ruta.open(encoding="utf-8-sig", newline="") as f:
        for n, fila in enumerate(csv.DictReader(f, delimiter=";"), start=2):
            tabla = (fila.get("TABLE") or "").strip()
            hoja = (fila.get("SHEET") or "").strip()
            formato = (fila.get("FORMAT") or "xlsx").strip().lower()
            if not tabla and not hoja:
                continue
            if not _RE_TABLA.match(tabla):
                raise ConfigError(f"{ruta.name} línea {n}: TABLE inválida {tabla!r} (letras, números y guion bajo)")
            if formato not in FORMATOS_ARCHIVO:
                raise ConfigError(f"{ruta.name} línea {n}: FORMAT inválido {formato!r} (xlsx o csv)")
            if formato == "xlsx" and not hoja:
                raise ConfigError(f"{ruta.name} línea {n}: falta SHEET para {tabla}")
            tablas.append((tabla, hoja if formato == "xlsx" else "", formato))
    nombres = [t for t, _, _ in tablas]
    repetidas = sorted({t for t in nombres if nombres.count(t) > 1})
    if repetidas:
        raise ConfigError(f"{ruta.name}: tablas repetidas: {', '.join(repetidas)}")
    if not tablas:
        raise ConfigError(f"{ruta.name}: debe tener al menos una tabla")
    return tuple(tablas)

def _s3_uri(bucket: str, prefijo: str) -> str:
    return f"s3://{bucket}/{prefijo}" if prefijo else f"s3://{bucket}"


def _prefijo(valor: str) -> str:
    """Normaliza un prefijo de S3: sin barras al inicio ni al final."""
    return valor.strip().strip("/")


def cargar(env_file: Optional[str] = None, entorno: Optional[Mapping[str, str]] = None) -> Settings:
    """Lee la configuración.

    - entorno: si se entrega (por ejemplo en pruebas), se usa ese diccionario y no se lee ningún archivo.
    - Si no, se carga el archivo indicado por env_file o por ENV_FILE (por defecto .env) y luego os.environ.
      Las variables ya definidas en el sistema tienen prioridad sobre el archivo.
    """
    if entorno is None:
        archivo = env_file or os.environ.get("ENV_FILE", ".env")
        ruta = Path(archivo)
        if not ruta.is_absolute():
            ruta = RAIZ_PROYECTO / ruta
        if ruta.exists():
            try:
                from dotenv import load_dotenv
            except ImportError as exc:  # pragma: no cover
                raise ConfigError("Falta el paquete python-dotenv (pip install -r requirements.txt)") from exc
            load_dotenv(ruta, override=False)
        elif env_file or "ENV_FILE" in os.environ:
            raise ConfigError(f"No existe el archivo de configuración: {ruta}")
        entorno = os.environ
    return _construir(entorno)


def _construir(e: Mapping[str, str]) -> Settings:
    errores: list[str] = []

    def leer(clave: str, defecto: Optional[str] = None, obligatorio: bool = True) -> str:
        valor = (e.get(clave) or "").strip()
        if not valor:
            if defecto is not None:
                return defecto
            if obligatorio:
                errores.append(f"{clave}: es obligatoria")
            return ""
        return valor

    def entero(clave: str, defecto: str, minimo: int, maximo: int) -> int:
        texto = leer(clave, defecto)
        try:
            numero = int(texto)
        except ValueError:
            errores.append(f"{clave}: debe ser un número entero (valor: {texto!r})")
            return minimo
        if not minimo <= numero <= maximo:
            errores.append(f"{clave}: debe estar entre {minimo} y {maximo} (valor: {numero})")
        return numero

    def booleano(clave: str, defecto: str) -> bool:
        texto = leer(clave, defecto).lower()
        if texto not in ("true", "false"):
            errores.append(f"{clave}: debe ser true o false (valor: {texto!r})")
        return texto == "true"

    def validar(clave: str, valor: str, patron: re.Pattern, ayuda: str) -> None:
        if valor and not patron.match(valor):
            errores.append(f"{clave}: {ayuda} (valor: {valor!r})")

    env = leer("ENV").lower()
    validar("ENV", env, _RE_ENV, "solo minúsculas y números, por ejemplo qa o prd")
    project = leer("PROJECT").lower()
    validar("PROJECT", project, _RE_PROYECTO, "minúsculas, números y guiones")
    project_tag = leer("PROJECT_TAG")
    validar("PROJECT_TAG", project_tag, _RE_TAG_PROYECTO, "letras, números y guiones, por ejemplo TableroPortalDevoluciones")
    account = leer("AWS_ACCOUNT")
    validar("AWS_ACCOUNT", account, _RE_CUENTA, "debe tener 12 dígitos")
    region = leer("AWS_REGION")
    validar("AWS_REGION", region, _RE_REGION, "formato de región inválido, por ejemplo us-east-1")
    created_by = leer("CREATED_BY")
    team = leer("TEAM", "data_prestacion")
    glue_role_name = leer("GLUE_ROLE_NAME")
    validar("GLUE_ROLE_NAME", glue_role_name, _RE_ROL, "debe ser el nombre del rol, no el ARN")

    assets_bucket = leer("ASSETS_BUCKET", f"auna-dla{env}-artifacts-s3")
    validar("ASSETS_BUCKET", assets_bucket, _RE_BUCKET, "nombre de bucket inválido (sin s3://)")
    source_layer = leer("SOURCE_LAYER", "raw").lower()
    if source_layer not in ("raw", "stage"):
        errores.append(f"SOURCE_LAYER: debe ser raw o stage (valor: {source_layer!r})")
    source_mode = leer("SOURCE_MODE", "s3").lower()
    if source_mode not in ("s3", "catalog"):
        errores.append(f"SOURCE_MODE: debe ser s3 o catalog (valor: {source_mode!r})")

    raw_bucket = leer("RAW_BUCKET")
    validar("RAW_BUCKET", raw_bucket, _RE_BUCKET, "nombre de bucket inválido (sin s3://)")
    raw_prefix = _prefijo(leer("RAW_PREFIX", ""))
    raw_database = leer("RAW_DATABASE", obligatorio=False) or None
    stage_bucket = leer("STAGE_BUCKET") or None
    validar("STAGE_BUCKET", stage_bucket or "", _RE_BUCKET, "nombre de bucket inválido (sin s3://)")
    stage_prefix = _prefijo(leer("STAGE_PREFIX", raw_prefix))
    stage_database = leer("STAGE_DATABASE", obligatorio=False) or None
    if source_mode == "catalog":
        base_origen = raw_database if source_layer == "raw" else stage_database
        if not base_origen:
            errores.append(f"{source_layer.upper()}_DATABASE: es obligatoria cuando SOURCE_MODE=catalog")
    for clave, valor in (("RAW_DATABASE", raw_database), ("STAGE_DATABASE", stage_database)):
        validar(clave, valor or "", _RE_BASE, "minúsculas, números, guion bajo o guion")

    plantilla = leer("SOURCE_PATH_TEMPLATE", "{tabla}/{p0}/{p1}/{p2}/{p3}/")
    if "{tabla}" not in plantilla:
        errores.append("SOURCE_PATH_TEMPLATE: debe incluir {tabla}")
    elif "{p0}/{p1}/{p2}/{p3}" not in plantilla:
        errores.append("SOURCE_PATH_TEMPLATE: debe contener {p0}/{p1}/{p2}/{p3}, en ese orden")
    else:
        try:
            plantilla.format(tabla="t", p0="2026", p1="01", p2="01", p3="run_00")
        except (KeyError, IndexError, ValueError) as exc:
            errores.append(f"SOURCE_PATH_TEMPLATE: solo admite {{tabla}}, {{p0}}, {{p1}}, {{p2}} y {{p3}} ({exc})")

    tablas_requeridas = tuple(
        dict.fromkeys(t.strip() for t in leer("SOURCE_REQUIRED_TABLES", ",".join(TABLAS_ORIGEN_POR_DEFECTO)).split(",") if t.strip())
    )
    if not tablas_requeridas:
        errores.append("SOURCE_REQUIRED_TABLES: debe tener al menos una tabla")
    for tabla in tablas_requeridas:
        validar("SOURCE_REQUIRED_TABLES", tabla, _RE_TABLA, "nombres de tabla separados por comas (letras, números y guion bajo)")
    if stage_bucket and stage_bucket == raw_bucket:
        errores.append("STAGE_BUCKET: debe ser distinto de RAW_BUCKET")
    analytics_bucket = leer("ANALYTICS_BUCKET")
    validar("ANALYTICS_BUCKET", analytics_bucket, _RE_BUCKET, "nombre de bucket inválido (sin s3://)")
    analytics_prefix = _prefijo(leer("ANALYTICS_PREFIX"))
    analytics_database = leer("ANALYTICS_DATABASE", f"auna-dl-{env}-analytics-{project}").lower()
    validar("ANALYTICS_DATABASE", analytics_database, _RE_BASE, "minúsculas, números, guion bajo o guion")

    glue_version = leer("GLUE_VERSION", "6.0")
    glue_worker_type = leer("GLUE_WORKER_TYPE", "G.1X")
    glue_num_workers = entero("GLUE_NUM_WORKERS", "2", 2, 100)
    glue_execution_class = leer("GLUE_EXECUTION_CLASS", "STANDARD").upper()
    if glue_execution_class not in ("STANDARD", "FLEX"):
        errores.append(f"GLUE_EXECUTION_CLASS: debe ser STANDARD o FLEX (valor: {glue_execution_class!r})")
    glue_timeout_min = entero("GLUE_TIMEOUT_MIN", "60", 1, 2880)
    glue_max_retries = entero("GLUE_MAX_RETRIES", "0", 0, 10)


    sns_topic_name = leer("SNS_TOPIC_NAME", f"auna-dla{env}-{project}-mensajes-sns")
    validar("SNS_TOPIC_NAME", sns_topic_name, _RE_TOPIC, "letras, números, guion o guion bajo")
    correos = tuple(c.strip() for c in leer("ALERT_EMAILS", "").split(",") if c.strip())
    for correo in correos:
        validar("ALERT_EMAILS", correo, _RE_EMAIL, "correo inválido")

    use_lake_formation = booleano("USE_LAKE_FORMATION", "false")
    log_retention_days = entero("LOG_RETENTION_DAYS", "30", 1, 3653)
    if log_retention_days not in RETENCIONES_VALIDAS:
        errores.append(f"LOG_RETENTION_DAYS: debe ser uno de {RETENCIONES_VALIDAS} (valor: {log_retention_days})")

    # ---- Ingesta de xlsx (opcional) ----
    xlsx_landing_bucket = leer("XLSX_LANDING_BUCKET", obligatorio=False) or None
    validar("XLSX_LANDING_BUCKET", xlsx_landing_bucket or "", _RE_BUCKET, "nombre de bucket inválido (sin s3://)")
    xlsx_landing_prefix = _prefijo(leer("XLSX_LANDING_PREFIX", "structured-data/files/CicloEfectivoPE/devoluciones"))
    xlsx_raw_prefix = _prefijo(leer("XLSX_RAW_PREFIX", xlsx_landing_prefix))
    xlsx_stage_prefix = _prefijo(leer("XLSX_STAGE_PREFIX", xlsx_raw_prefix))
    xlsx_analytics_prefix = _prefijo(leer("XLSX_ANALYTICS_PREFIX", xlsx_stage_prefix))
    sap_hist_database = leer("SAP_HIST_DATABASE", obligatorio=False)
    sap_hist_table = leer("SAP_HIST_TABLE", "zfi_hist_fact")
    validar("SAP_HIST_DATABASE", sap_hist_database, _RE_BASE, "minúsculas, números, guion bajo o guion")
    validar("SAP_HIST_TABLE", sap_hist_table, _RE_BASE, "minúsculas, números, guion bajo o guion")
    encuentros_bwt_database = leer("ENCUENTROS_BWT_DATABASE", obligatorio=False)
    encuentros_bwt_table = leer("ENCUENTROS_BWT_TABLE", "bwt_fact_completo")
    encuentros_his_database = leer("ENCUENTROS_HIS_DATABASE", "auna_dl_staging_his510")
    encuentros_tipo_episodio_table = leer("ENCUENTROS_TIPO_EPISODIO_TABLE", "xhisprd_tipo_episodio")
    encuentros_mecanismo_table = leer("ENCUENTROS_MECANISMO_TABLE", "xhisprd_mecanismo_fact")
    sap_bill_table = leer("SAP_BILL_TABLE", "0bill_num")
    for _clave, _valor in (
        ("ENCUENTROS_BWT_DATABASE", encuentros_bwt_database),
        ("ENCUENTROS_BWT_TABLE", encuentros_bwt_table),
        ("ENCUENTROS_HIS_DATABASE", encuentros_his_database),
        ("ENCUENTROS_TIPO_EPISODIO_TABLE", encuentros_tipo_episodio_table),
        ("ENCUENTROS_MECANISMO_TABLE", encuentros_mecanismo_table),
        ("SAP_BILL_TABLE", sap_bill_table),
    ):
        validar(_clave, _valor, _RE_BASE, "minúsculas, números, guion bajo o guion")
    texto_desde = leer("PORTAL_FECHA_DESDE", "2026-08-10")
    portal_fecha_desde = date(2026, 8, 10)
    try:
        portal_fecha_desde = date.fromisoformat(texto_desde)
    except ValueError:
        errores.append(f"PORTAL_FECHA_DESDE: debe ser una fecha AAAA-MM-DD (valor: {texto_desde!r})")
    xlsx_tablas: Tuple[Tuple[str, str, str], ...] = ()
    if xlsx_landing_bucket:
        if not sap_hist_database:
            errores.append("SAP_HIST_DATABASE: es obligatoria con la ingesta de xlsx (base del historial de SAP)")
        if xlsx_landing_bucket in (raw_bucket, stage_bucket):
            errores.append("XLSX_LANDING_BUCKET: debe ser distinto de RAW_BUCKET y STAGE_BUCKET")
        try:
            xlsx_tablas = cargar_tablas_xlsx(ARCHIVO_TABLAS_XLSX)
        except ConfigError as exc:
            errores.append(str(exc))

    if errores:
        raise ConfigError("Configuración inválida:\n  - " + "\n  - ".join(errores))

    return Settings(
        env=env,
        project=project,
        project_tag=project_tag,
        account=account,
        region=region,
        created_by=created_by,
        team=team,
        glue_role_name=glue_role_name,
        assets_bucket=assets_bucket,
        source_layer=source_layer,
        source_mode=source_mode,
        raw_bucket=raw_bucket,
        raw_prefix=raw_prefix,
        raw_database=raw_database,
        stage_bucket=stage_bucket,
        stage_prefix=stage_prefix,
        stage_database=stage_database,
        source_path_template=plantilla,
        source_required_tables=tablas_requeridas,
        analytics_bucket=analytics_bucket,
        analytics_prefix=analytics_prefix,
        analytics_database=analytics_database,
        glue_version=glue_version,
        glue_worker_type=glue_worker_type,
        glue_num_workers=glue_num_workers,
        glue_execution_class=glue_execution_class,
        glue_timeout_min=glue_timeout_min,
        glue_max_retries=glue_max_retries,
        sns_topic_name=sns_topic_name,
        alert_emails=correos,
        use_lake_formation=use_lake_formation,
        log_retention_days=log_retention_days,
        xlsx_landing_bucket=xlsx_landing_bucket,
        xlsx_landing_prefix=xlsx_landing_prefix,
        xlsx_raw_prefix=xlsx_raw_prefix,
        xlsx_stage_prefix=xlsx_stage_prefix,
        xlsx_tablas=xlsx_tablas,
        xlsx_analytics_prefix=xlsx_analytics_prefix,
        portal_fecha_desde=portal_fecha_desde,
        sap_hist_database=sap_hist_database,
        sap_hist_table=sap_hist_table,
        encuentros_bwt_database=encuentros_bwt_database,
        encuentros_bwt_table=encuentros_bwt_table,
        encuentros_his_database=encuentros_his_database,
        encuentros_tipo_episodio_table=encuentros_tipo_episodio_table,
        encuentros_mecanismo_table=encuentros_mecanismo_table,
        sap_bill_table=sap_bill_table,
    )
