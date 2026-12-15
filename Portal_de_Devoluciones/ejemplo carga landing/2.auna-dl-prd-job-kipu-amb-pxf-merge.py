# =====================================================================================
# Glue Job : auna-dl-prd-job-kipu-amb-pxf-merge
# Solucion : KIPU  (tabla que REEMPLAZA el Excel Ambulatorio "Pendiente por Facturar")
#
# Combina Excel (capa raw, archivo diario) + kipu (snapshot raw) con esta regla:
#   - Grano de salida = (encuentro, mecanismo)   [misma granularidad del Excel]
#   - FULL OUTER JOIN: incluye TODOS los encuentros, del Excel y de kipu
#   - COALESCE por campo PRIORIZANDO kipu; si kipu no tiene el dato, usa el del Excel
#   - El Excel se toma del archivo con la FECHA MAS RECIENTE en el nombre
#     (patron PXF_Terceros_DD.MM.YYYY.xlsx)
#
# Argumentos (--key value):
#   --RAW_DB          auna-dl-prd-toyota_ambulatorio-raw-db
#   --HIS510_DB       auna_dl_staging_his510
#   --CURATED_DB      auna_dl_prd_analytics_kipu
#   --CURATED_PATH    s3://auna-dlaprd-stage-s3/.../pry-ambulatorio-curated/pxf_merge/
#   --EXCEL_RAW_PATH  s3://auna-dlaprd-raw-s3/structured-data/files/kipu/pxf_terceros/
#                     (carpeta raw donde aterriza el Excel diario; el job elige el mas reciente)
#   --SNAPSHOT        (opcional yyyy/mm/dd; si falta, usa la particion kipu mas reciente)
#   --CUBO_PATH       (opcional) CSV del cubo facturacion_seg/actual (para el filtro enc_pos = 1)
#   --ANIO            (opcional, default 0 = sin filtro) filtra por anio de la fecha de apertura
#
# FILTROS ALINEADOS CON EL CUADRE (py/cuadre_filtros_pxf.py) - 2026-11-16
#   KIPU  : amount_total > 0 ; garante crudo NOT IN lista literal ; enc_pos = 1 (cubo) ;
#           mecanismo en blanco -> PAGO POR SERVICIOS (el importe se SUMA si el par ya existe)
#   EXCEL : tipo IN (CONSULTAS EXTERNAS, EMERGENCIA) ; garante <> PRIVADO ;
#           mecanismo en blanco -> PAGO POR SERVICIOS (importe SUMADO si el par ya existe)
#   Respaldo del job anterior: glue/backup/job_kipu_amb_pxf_merge_BK_20261116.py
#
# Nota de grano (validado 2026-10-22):
#   - Excel: (encuentro, mecanismo) es UNICO (45.172 filas = 45.172 pares).
#   - Kipu : (encuentro, mecanismo) puede tener hasta 3 filas (varia benefit_name), pero
#            amount_x_mechanism y amount_total son CONSTANTES dentro del par -> colapsa seguro.
#   - Llave join: kipu.visit_occurrence_id = concat('1', excel.encuentro) ; mechanism = mecanismo
# =====================================================================================

import sys, re
from awsglue.transforms import *
from awsglue.utils import getResolvedOptions
from awsglue.context import GlueContext
from awsglue.job import Job
from awsglue.dynamicframe import DynamicFrame
from pyspark.context import SparkContext
from pyspark.sql import functions as F
from pyspark.sql.window import Window
import boto3
from urllib.parse import urlparse

args = getResolvedOptions(sys.argv, [
    "JOB_NAME", "RAW_DB", "HIS510_DB", "CURATED_DB", "CURATED_PATH", "EXCEL_RAW_PATH"
])
try:
    snap_arg = getResolvedOptions(sys.argv, ["SNAPSHOT"]).get("SNAPSHOT")
except Exception:
    snap_arg = None
try:
    cubo_path = getResolvedOptions(sys.argv, ["CUBO_PATH"])["CUBO_PATH"]
except Exception:
    cubo_path = "s3://auna-dlaprd-analytics-s3/structured-data/OLAP/bwt/CierreMes/utf-8/facturacion_seg/actual/"
try:
    anio_arg = int(getResolvedOptions(sys.argv, ["ANIO"])["ANIO"])
except Exception:
    anio_arg = 0

# Filtros de homologacion con el cuadre (listas literales acordadas; en kipu el privado viene como **PRIVADO**)
GARANTES_EXCLUIDOS_KIPU = ["AUNA SALUD", "ONCOSALUD", "AUNA NO ONCOLOGICO", "ASTRAZENECA", "**PRIVADO**"]
TIPOS_EXCEL = ["CONSULTAS EXTERNAS", "EMERGENCIA"]
MECANISMO_EN_BLANCO = "PAGO POR SERVICIOS"

sc = SparkContext()
glueContext = GlueContext(sc)
spark = glueContext.spark_session
job = Job(glueContext)
job.init(args["JOB_NAME"], args)

RAW = args["RAW_DB"]
HIS510 = args["HIS510_DB"]

def read_catalog(db, table):
    """Lectura simple (para tablas sin particion, p.ej. xhisprd_conversion o equiv_sedes)."""
    return glueContext.create_dynamic_frame.from_catalog(database=db, table_name=table).toDF()

def read_part(db, table, y, m, d):
    """Lectura de UNA particion empujando el predicado al catalogo (NO escanea todas las particiones).
    Correccion de rendimiento: antes se leian todas las particiones diarias y se filtraba en Spark."""
    pred = f"partition_0='{y}' and partition_1='{m}' and partition_2='{d}'"
    return glueContext.create_dynamic_frame.from_catalog(
        database=db, table_name=table, push_down_predicate=pred).toDF()

def part(df, y, m, d):
    return df.filter((F.col("partition_0") == y) & (F.col("partition_1") == m) & (F.col("partition_2") == d))

# =====================================================================================
# 1) EXCEL: elegir el archivo mas reciente por la fecha del nombre
# =====================================================================================
def latest_excel(excel_uri):
    """Lista el prefijo S3 y devuelve el URI del PXF_Terceros_DD.MM.YYYY.xlsx mas reciente."""
    p = urlparse(excel_uri)
    bucket, prefix = p.netloc, p.path.lstrip("/")
    s3 = boto3.client("s3")
    best_key, best_date = None, None
    paginator = s3.get_paginator("list_objects_v2")
    rx = re.compile(r"PXF_Terceros_(\d{2})\.(\d{2})\.(\d{4})\.(?:xlsx|csv)$", re.IGNORECASE)
    for page in paginator.paginate(Bucket=bucket, Prefix=prefix):
        for obj in page.get("Contents", []):
            mobj = rx.search(obj["Key"])
            if mobj:
                dd, mm, yyyy = mobj.groups()
                dnum = int(yyyy) * 10000 + int(mm) * 100 + int(dd)
                if best_date is None or dnum > best_date:
                    best_date, best_key = dnum, obj["Key"]
    if best_key is None:
        raise RuntimeError(f"No se encontro PXF_Terceros_DD.MM.YYYY.xlsx en {excel_uri}")
    return f"s3://{bucket}/{best_key}", best_date

excel_uri, excel_datekey = latest_excel(args["EXCEL_RAW_PATH"])
print(f"[KIPU-MERGE] Excel elegido: {excel_uri} (fecha_nombre={excel_datekey})")

# Lee el Excel. Dos modos segun extension del archivo elegido:
#   .csv  -> lectura nativa Spark (RECOMENDADO: el landing convierte el xlsx a csv al subirlo)
#   .xlsx -> requiere el conector com.crealytics.spark.excel en --extra-jars
if excel_uri.lower().endswith(".csv"):
    xl = (spark.read.option("header", "true").option("multiLine", "true")
          .option("quote", '"').option("escape", '"').csv(excel_uri))
else:
    xl = (spark.read.format("com.crealytics.spark.excel")
          .option("header", "true").option("dataAddress", "'Ambulatorio'!A1")
          .option("inferSchema", "false").load(excel_uri))
# acceso a columnas ROBUSTO a acentos/espacios: mapea nombre normalizado -> nombre real del CSV
import unicodedata
def _norm(s):
    s = unicodedata.normalize("NFKD", str(s)).encode("ascii", "ignore").decode("ascii")
    return s.strip().lower()
_colmap = { _norm(c): c for c in xl.columns }
def col(df, name):
    real = _colmap.get(_norm(name))
    if real is None:
        raise RuntimeError(f"Columna no encontrada (norm): {name!r}. Disponibles: {list(xl.columns)[:60]}")
    return F.col("`" + real + "`")

# Nombre tecnico (snake_case) para cada columna del Excel -> nombre de columna en la tabla Parquet.
# Se usa para conservar TODAS las columnas del Excel (65) en la salida.
def snake(name):
    s = _norm(name)                      # minuscula, sin acentos
    s = re.sub(r"[^a-z0-9]+", "_", s)     # no alfanumerico -> _
    return s.strip("_")

# mapa posicional: nombre real Excel -> alias snake, resolviendo duplicados
_excel_snake = {}
_seen = {}
for _c in xl.columns:
    base = snake(_c) or "col"
    if base in _seen:
        _seen[base] += 1; alias = f"{base}_{_seen[base]}"
    else:
        _seen[base] = 0; alias = base
    _excel_snake[_c] = alias

def mec_norm(c):
    """Mecanismo limpio; en blanco/nulo -> PAGO POR SERVICIOS (ajuste manual del area, igual que el cuadre)."""
    t = F.trim(F.coalesce(c, F.lit("")))
    return F.when(F.upper(t).isin("", "NONE", "NAN", "NULL"), F.lit(MECANISMO_EN_BLANCO)).otherwise(t)

# DataFrame Excel con TODAS las columnas (sufijo _xls) + llaves de join normalizadas
xe_all = xl.select([F.col("`"+c+"`").alias(_excel_snake[c] + "_xls") for c in xl.columns])
xe = (xe_all
      .withColumn("enc_e", F.trim(F.col("encuentro_xls")))
      .withColumn("mec_e", mec_norm(F.col("mecanismo_xls")))
      .withColumn("enc_k_from_e", F.concat(F.lit("1"), F.trim(F.col("encuentro_xls")))))

# Alias cortos (compatibilidad con el resto del script) para las columnas con origen kipu:
xe = (xe
    .withColumn("institucion_e", F.col("institucion_xls"))
    .withColumn("tipo_encuentro_e", F.col("tipo_encuentro_xls"))
    .withColumn("fecha_apertura_e", F.to_date(F.col("fecha_de_apertura_xls")))
    .withColumn("paciente_e", F.col("paciente_xls"))
    .withColumn("hc_e", F.col("hc_xls"))
    .withColumn("nombre_cliente_e", F.col("nombre_cliente_xls"))
    .withColumn("beneficio_e", F.col("beneficio_xls"))
    .withColumn("plan_e", F.col("plan_xls"))
    .withColumn("cod_autoriz_e", F.col("cod_autoriz_xls"))
    .withColumn("empresa_e", F.col("empresa_xls"))
    .withColumn("garante_e", F.col("garante_xls"))
    .withColumn("importe_e", F.col("importe_xls").cast("decimal(18,2)"))
    .withColumn("sociedad_e", F.col("sociedad_xls"))
    .withColumn("institucion_homologada_e", F.col("institucion_homologada_xls"))
    .withColumn("red_auna_e", F.col("red_auna_xls"))
    .withColumn("dni_e", F.col("dni_xls"))
    .withColumn("ejecutivo_responsable_e", F.col("ejecutivo_responsable_xls"))
    .withColumn("motivo_devolucion_e", F.col("motivo_devolucion_xls"))
    .withColumn("detalle_prestacion_e", F.col("detalle_de_la_prestacion_detalle_observado_xls"))
    .withColumn("fecha_asignacion_e", F.col("fecha_de_asignacion_xls"))
    .withColumn("motivo_dev_admision_e", F.col("motivo_de_devolucion_a_admision_xls"))
    .withColumn("fecha_devolucion_admision_e", F.col("fecha_de_devolucion_a_admision_xls"))
    .withColumn("prioridad_admision_e", F.col("prioridad_admision_xls"))
    .withColumn("estado_admision_e", F.col("estado_admision_xls"))
    .withColumn("fecha_regularizacion_e", F.col("fecha_de_regularizacion_xls"))
    .withColumn("no_facturable_estado_e", F.col("no_facturable_estado_xls"))
)

# Lista de columnas passthrough del Excel (las 37 que NO tienen origen kipu): se emiten tal cual.
# Son todas las *_xls EXCEPTO las que ya se mapean con COALESCE (esas usan el alias corto _e).
_mapeadas_xls = {
    "institucion_xls","encuentro_xls","tipo_encuentro_xls","mecanismo_xls","fecha_de_apertura_xls",
    "paciente_xls","hc_xls","nombre_cliente_xls","beneficio_xls","plan_xls","cod_autoriz_xls",
    "empresa_xls","garante_xls","importe_xls","sociedad_xls","institucion_homologada_xls",
    "red_auna_xls","dni_xls","ejecutivo_responsable_xls","motivo_devolucion_xls",
    "detalle_de_la_prestacion_detalle_observado_xls","fecha_de_asignacion_xls",
    "motivo_de_devolucion_a_admision_xls","fecha_de_devolucion_a_admision_xls",
    "prioridad_admision_xls","estado_admision_xls","fecha_de_regularizacion_xls","no_facturable_estado_xls",
}
_passthrough = [f"{v}_xls" for v in _excel_snake.values() if f"{v}_xls" not in _mapeadas_xls]

# =====================================================================================
# 2) KIPU: snapshot -> grano (encuentro, mecanismo), 1 fila por par
# =====================================================================================
if snap_arg:
    y, m, d = snap_arg.split("/")
else:
    # particion mas reciente via Glue API (barato: NO escanea datos)
    gl = boto3.client("glue")
    parts = []
    paginator = gl.get_paginator("get_partitions")
    for pg in paginator.paginate(DatabaseName=RAW, TableName="kipu_cab_visit_occurrence"):
        for p in pg.get("Partitions", []):
            v = p["Values"]  # [yyyy, mm, dd]
            if len(v) == 3:
                parts.append((int(v[0]) * 10000 + int(v[1]) * 100 + int(v[2]), v[0], v[1], v[2]))
    if not parts:
        raise RuntimeError("Sin particiones en kipu_cab_visit_occurrence")
    _, y, m, d = max(parts)
snapshot_date = f"{y}-{int(m):02d}-{int(d):02d}"
print(f"[KIPU-MERGE] snapshot kipu = {y}/{m}/{d}")

cab = read_part(RAW, "kipu_cab_visit_occurrence", y, m, d)

# alcance PxF: solo importe > 0 (los filtros de garante y enc_pos se aplican despues de colapsar el par,
# igual que el cuadre, para que ambos den el mismo resultado)
cab = cab.filter(F.col("amount_total").isNotNull() & (F.col("amount_total") > 0))

# colapsa a 1 fila por (visit_occurrence_id, mechanism): monto es constante dentro del par
kcab = (cab.groupBy("visit_occurrence_id", "mechanism")
        .agg(
            F.max("amount_total").alias("importe_total_k"),
            F.max("amount_x_mechanism").alias("importe_mec_k"),
            F.max("care_site_name").alias("institucion_k"),
            F.max("visit_type_source_value").alias("tipo_encuentro_k"),
            F.max("start_date").alias("fecha_apertura_k"),
            F.max("person_name").alias("paciente_k"),
            F.max("nhc").alias("hc_k"),
            F.max("payer_source_value").alias("nombre_cliente_k"),
            F.max("benefit_name").alias("beneficio_k"),
            F.max("plan_source_value").alias("plan_k"),
            F.max("company_name").alias("empresa_k"),
        ))

# mecanismo en blanco -> PAGO POR SERVICIOS. Si el par resultante ya existia, el importe por mecanismo se SUMA
# (amount_x_mechanism es constante dentro de cada par original; el resto de campos se toma con MAX).
kcab = (kcab.withColumn("mechanism", mec_norm(F.col("mechanism")))
        .groupBy("visit_occurrence_id", "mechanism")
        .agg(
            F.max("importe_total_k").alias("importe_total_k"),
            F.sum("importe_mec_k").alias("importe_mec_k"),
            F.max("institucion_k").alias("institucion_k"),
            F.max("tipo_encuentro_k").alias("tipo_encuentro_k"),
            F.max("fecha_apertura_k").alias("fecha_apertura_k"),
            F.max("paciente_k").alias("paciente_k"),
            F.max("hc_k").alias("hc_k"),
            F.max("nombre_cliente_k").alias("nombre_cliente_k"),
            F.max("beneficio_k").alias("beneficio_k"),
            F.max("plan_k").alias("plan_k"),
            F.max("empresa_k").alias("empresa_k"),
        ))
n_kipu_0 = kcab.count()

# FILTRO 1 - garante crudo fuera de la lista literal (no por palabra: "VENTAS ONCOSALUD S.A.C" o
# "INTERCOMPANY BELLAVISTA" SI son terceros en el Excel)
kcab = kcab.filter(~F.upper(F.trim(F.coalesce(F.col("nombre_cliente_k"), F.lit("")))).isin(GARANTES_EXCLUIDOS_KIPU))
n_kipu_1 = kcab.count()

# FILTRO 2 - enc_pos = 1 segun el cubo facturacion_seg/actual (encuentros que no estan en el cubo quedan fuera)
_cubo = (spark.read.option("header", "true").option("sep", ";").csv(cubo_path))
_cubo_map = { _norm(c): c for c in _cubo.columns }
cubo_ok = (_cubo.select(F.trim(F.col("`" + _cubo_map["encuentro"] + "`")).alias("enc_c"),
                        F.col("`" + _cubo_map["enc_pos"] + "`").cast("int").alias("enc_pos_c"))
           .groupBy("enc_c").agg(F.max("enc_pos_c").alias("enc_pos_c"))
           .filter(F.col("enc_pos_c") == 1).select("enc_c"))
if cubo_ok.count() == 0:
    raise RuntimeError(f"El cubo no devolvio encuentros con enc_pos=1 ({cubo_path}); se aborta para no vaciar la tabla")
kcab = kcab.join(F.broadcast(cubo_ok), F.expr("substring(visit_occurrence_id, 2)") == cubo_ok.enc_c, "left_semi")
n_kipu_2 = kcab.count()
print(f"[KIPU-MERGE] pares kipu: base={n_kipu_0} | tras filtro garante={n_kipu_1} | tras enc_pos=1={n_kipu_2}")

# ---- tablas de gestion / equivalencia (1 fila por encuentro; se unen por enc) ----
detail = (read_part(RAW, "kipu_detail_visit_occurrence", y, m, d)
          .groupBy("visit_occurrence_id").agg(F.max("authorization_code").alias("cod_autoriz_k")))

rr = read_part(RAW, "kipu_return_visit_occurrence_reasons", y, m, d).filter(F.col("reason_master_id").isNotNull())
rm = read_part(RAW, "kipu_reason_master", y, m, d).select(F.col("id").alias("rm_id"), F.col("description").alias("rm_desc"))
motivo = (rr.join(F.broadcast(rm), rr.reason_master_id == rm.rm_id, "left")
          .groupBy("visit_occurrence_id")
          .agg(F.concat_ws(" / ", F.collect_set("rm_desc")).alias("motivo_devolucion_k")))

retv = (read_part(RAW, "kipu_return_visit_occurrence", y, m, d)
        .groupBy("visit_occurrence_id").agg(F.max("createdat").alias("fecha_devolucion_admision_k")))

mab = (read_part(RAW, "kipu_my_assign_billing", y, m, d)
       .groupBy("visit_occurrence_id")
       .agg(F.max(F.when((F.col("resp_assignment").isNotNull()) & (F.trim("resp_assignment") != ""),
                         F.col("resp_assignment"))).alias("ejecutivo_responsable_k"),
            F.max("createdat").alias("fecha_asignacion_k"),
            F.max(F.when((F.col("service_provision").isNotNull()) & (F.trim("service_provision") != ""),
                         F.col("service_provision"))).alias("detalle_prestacion_k")))

ess = (read_part(RAW, "kipu_encounters_sub_status", y, m, d)
       .groupBy("visit_occurrence_id").agg(F.max("phases_id").alias("phases_id")))
phases = read_part(RAW, "kipu_phases", y, m, d).select(F.col("id").alias("ph_id"), F.col("description").alias("estado_admision_k"))
estado = ess.join(F.broadcast(phases), ess.phases_id == phases.ph_id, "left").select("visit_occurrence_id", "estado_admision_k")

sh = read_part(RAW, "kipu_visit_occurrence_status_history", y, m, d)
regul = (sh.filter(F.col("status_master_toyota_id") == 3).groupBy("visit_occurrence_id")
         .agg(F.max("createdat").alias("fecha_regularizacion_k")))
nofact = (sh.filter(F.col("status_master_toyota_id") == 4).groupBy("visit_occurrence_id")
          .agg(F.lit("NO FACTURABLE").alias("no_facturable_estado_k")))

# sociedad SAP (HIS510) y homologacion de sedes (catalogo), por care_site_name
care = read_part(RAW, "kipu_care_sites", y, m, d).select(F.col("id").cast("string").alias("cs_id"), F.col("name").alias("cs_name"))
conv = (read_catalog(HIS510, "xhisprd_conversion").filter(F.col("tipo_conver_pk") == F.lit(690465))
        .select(F.col("codigo_novahis").alias("cv_novahis"), F.col("codigo_conver").alias("sociedad_sap_k")))
sociedad = (care.join(F.broadcast(conv), care.cs_id == conv.cv_novahis, "left")
            .select(F.col("cs_name").alias("soc_name"), "sociedad_sap_k")
            .dropDuplicates(["soc_name"]))   # 1 fila por care_site_name (evita multiplicar el join)
sedes = (read_catalog(args["CURATED_DB"], "equiv_homologacion_sedes")
         .select(F.col("care_site_name").alias("sede_key"),
                 F.col("institucion").alias("institucion_homologada_k"),
                 F.col("red_auna").alias("red_auna_k"))
         .dropDuplicates(["sede_key"]))      # 1 fila por care_site_name

# garante homologado (CASE)
def garante_case(c):
    u = F.upper(F.coalesce(c, F.lit("")))
    return (F.when(u.contains("RIMAC"), "RIMAC").when(u.contains("PACIFIC"), "PACIFICO")
             .when(u.contains("SANITAS"), "SANITAS").when(u.contains("MAPFRE"), "MAPFRE")
             .when(u.contains("POSITIVA"), "LA POSITIVA").otherwise("OTROS"))

# tipo encuentro: kipu usa CODIGO (CEX/EMR/HOS), el Excel el DESCRIPTIVO -> traducir
# (validado 2026-10-22: con descriptivo el match sube de 0% a 100%)
def tipo_desc(c):
    u = F.upper(F.trim(F.coalesce(c, F.lit(""))))
    return (F.when(u == "CEX", "CONSULTAS EXTERNAS")
             .when(u == "EMR", "EMERGENCIA")
             .when(u == "HOS", "HOSPITALIZACION")
             .otherwise(c))

# ensambla el lado kipu a grano (enc, mec)
k = (kcab
     .join(detail, "visit_occurrence_id", "left")
     .join(motivo, "visit_occurrence_id", "left")
     .join(retv, "visit_occurrence_id", "left")
     .join(mab, "visit_occurrence_id", "left")
     .join(estado, "visit_occurrence_id", "left")
     .join(regul, "visit_occurrence_id", "left")
     .join(nofact, "visit_occurrence_id", "left")
     .join(F.broadcast(sociedad), kcab.institucion_k == sociedad.soc_name, "left")
     .join(F.broadcast(sedes), kcab.institucion_k == sedes.sede_key, "left")
     .withColumn("garante_homologado_k", garante_case(F.col("nombre_cliente_k")))
     .withColumnRenamed("visit_occurrence_id", "enc_k")
     .withColumnRenamed("mechanism", "mec_k"))

# SALVAGUARDA de grano: garantizar 1 fila por (enc_k, mec_k) en el lado kipu y 1 por (enc,mec)
# en el Excel ANTES del full outer, para que el join no multiplique filas.
k  = k.dropDuplicates(["enc_k", "mec_k"])
# Excel: si el mecanismo en blanco colisiona con un par PAGO POR SERVICIOS existente, se SUMA el importe
xe = xe.withColumn("importe_e", F.sum("importe_e").over(Window.partitionBy("enc_k_from_e", "mec_e")))
xe = xe.dropDuplicates(["enc_k_from_e", "mec_e"])
# Filtros del lado Excel (mismos del cuadre): tipo CEX/EMR y garante distinto de PRIVADO
_gar_x = F.trim(F.regexp_replace(F.upper(F.coalesce(F.col("garante_e"), F.lit(""))), r"\*", ""))
_tipo_x = F.upper(F.trim(F.coalesce(F.col("tipo_encuentro_e"), F.lit(""))))
xe = xe.filter(_tipo_x.isin(TIPOS_EXCEL) & (_gar_x != F.lit("PRIVADO")))

# =====================================================================================
# 3) FULL OUTER JOIN por (encuentro, mecanismo) + COALESCE priorizando kipu
# =====================================================================================
j = k.join(xe, (k.enc_k == xe.enc_k_from_e) & (k.mec_k == xe.mec_e), "full_outer")

def cz(k_col, e_col):
    return F.coalesce(F.col(k_col), F.col(e_col))

prioridad_calc = None  # prioridad admision del lado kipu se calcula aparte si se requiere

out = j.select(
    # llave / grano
    F.coalesce(F.expr("substring(enc_k,2)"), F.col("enc_e")).alias("encuentro"),
    F.coalesce(F.col("mec_k"), F.col("mec_e")).alias("mecanismo"),
    F.coalesce(F.col("enc_k"), F.col("enc_k_from_e")).alias("visit_occurrence_id"),
    # ---- campos con COALESCE(kipu, excel) ----
    # institucion = NOMBRE HOMOLOGADO (el Excel muestra el homologado, no el care_site crudo).
    #   validado: usar institucion_homologada sube el match de 59% a 96.6%.
    F.coalesce(F.col("institucion_homologada_k"), F.col("institucion_e")).alias("institucion"),
    # tipo encuentro: traducir el codigo kipu (CEX/EMR/HOS) al descriptivo del Excel (0% -> 100%)
    F.coalesce(tipo_desc(F.col("tipo_encuentro_k")), F.col("tipo_encuentro_e")).alias("tipo_encuentro"),
    cz("fecha_apertura_k", "fecha_apertura_e").alias("fecha_apertura"),
    cz("paciente_k", "paciente_e").alias("paciente"),
    F.coalesce(F.col("hc_k").cast("string"), F.col("hc_e")).alias("hc"),
    cz("nombre_cliente_k", "nombre_cliente_e").alias("nombre_cliente"),
    cz("beneficio_k", "beneficio_e").alias("beneficio"),
    cz("plan_k", "plan_e").alias("plan"),
    cz("cod_autoriz_k", "cod_autoriz_e").alias("cod_autoriz"),
    cz("empresa_k", "empresa_e").alias("empresa"),
    # importe: por mecanismo (grano). Kipu amount_x_mechanism; si no, importe del Excel
    F.coalesce(F.col("importe_mec_k"), F.col("importe_e")).alias("importe"),
    cz("sociedad_sap_k", "sociedad_e").alias("sociedad"),
    cz("institucion_homologada_k", "institucion_homologada_e").alias("institucion_homologada"),
    cz("red_auna_k", "red_auna_e").alias("red_auna"),
    cz("garante_homologado_k", "garante_e").alias("garante"),
    cz("ejecutivo_responsable_k", "ejecutivo_responsable_e").alias("ejecutivo_responsable"),
    cz("motivo_devolucion_k", "motivo_devolucion_e").alias("motivo_devolucion"),
    cz("detalle_prestacion_k", "detalle_prestacion_e").alias("detalle_prestacion"),
    F.coalesce(F.col("fecha_asignacion_k").cast("string"), F.col("fecha_asignacion_e")).alias("fecha_asignacion"),
    cz("motivo_devolucion_k", "motivo_dev_admision_e").alias("motivo_dev_admision"),
    F.coalesce(F.col("fecha_devolucion_admision_k").cast("string"), F.col("fecha_devolucion_admision_e")).alias("fecha_devolucion_admision"),
    cz("estado_admision_k", "estado_admision_e").alias("estado_admision"),
    F.coalesce(F.col("fecha_regularizacion_k").cast("string"), F.col("fecha_regularizacion_e")).alias("fecha_regularizacion"),
    cz("no_facturable_estado_k", "no_facturable_estado_e").alias("no_facturable_estado"),
    F.col("prioridad_admision_e").alias("prioridad_admision"),  # prioridad: solo Excel por ahora (kipu se calcula)
    F.coalesce(F.col("dni_e"), F.lit(None).cast("string")).alias("dni"),
    # ---- 37 columnas passthrough del Excel (Drive/gestion; kipu no las tiene) ----
    #   se emiten tal cual el Excel; en registros SOLO_KIPU quedan NULL (no existen en Excel).
    *[F.col(c).alias(c[:-4]) for c in _passthrough],   # quita sufijo _xls en el nombre final
    # ---- linaje ----
    F.when(F.col("enc_k").isNotNull() & F.col("enc_e").isNotNull(), "AMBOS")
     .when(F.col("enc_k").isNotNull(), "SOLO_KIPU")
     .otherwise("SOLO_EXCEL").alias("fuente_registro"),
    F.lit(snapshot_date).alias("snapshot_date"),
)
# filtro opcional por anio de apertura (default 0 = no filtra; el cuadre usa 2026)
if anio_arg:
    out = out.filter(F.substring(F.col("fecha_apertura").cast("string"), 1, 4) == str(anio_arg))
    print(f"[KIPU-MERGE] filtro de anio aplicado: {anio_arg}")

# =====================================================================================
# 4) escribir Parquet particionado por snapshot_date Y REGISTRAR LA PARTICION automaticamente
# =====================================================================================
# Se escribe via write_dynamic_frame con enableUpdateCatalog=True: Glue crea/actualiza la
# particion (snapshot_date) en el Data Catalog en la misma operacion. Asi la particion queda
# visible para Athena/Redshift Spectrum SIN necesidad de MSCK REPAIR manual.
#   - updateBehavior=UPDATE_IN_DATABASE: refleja particiones nuevas en el catalogo.
#   - partitionKeys=["snapshot_date"]: misma clave de particion del DDL.
# coalesce(1): dato pequeño -> un solo archivo por particion. NO usar out.count().
#
# IDEMPOTENCIA: borrar primero el contenido de la particion destino snapshot_date=<fecha>.
# El sink con UPDATE_IN_DATABASE AGREGA archivos; si se re-ejecuta el mismo dia, la particion
# acumularia duplicados. Limpiar la particion antes de escribir garantiza "reemplazo".
def _clear_partition(curated_path, snap):
    from urllib.parse import urlparse
    p = urlparse(curated_path)
    bucket = p.netloc
    base = p.path.lstrip("/")
    if not base.endswith("/"):
        base += "/"
    prefix = f"{base}snapshot_date={snap}/"
    s3c = boto3.client("s3")
    paginator = s3c.get_paginator("list_objects_v2")
    to_del = []
    for page in paginator.paginate(Bucket=bucket, Prefix=prefix):
        for o in page.get("Contents", []):
            to_del.append({"Key": o["Key"]})
    for i in range(0, len(to_del), 1000):
        s3c.delete_objects(Bucket=bucket, Delete={"Objects": to_del[i:i + 1000]})
    print(f"[KIPU-MERGE] particion limpiada snapshot_date={snap}: {len(to_del)} objetos borrados")

_clear_partition(args["CURATED_PATH"], snapshot_date)

dyf = DynamicFrame.fromDF(out.coalesce(1), glueContext, "dyf_merge")

sink = glueContext.getSink(
    path=args["CURATED_PATH"],
    connection_type="s3",
    updateBehavior="UPDATE_IN_DATABASE",
    partitionKeys=["snapshot_date"],
    compression="snappy",
    enableUpdateCatalog=True,
    transformation_ctx="sink_merge",
)
sink.setCatalogInfo(
    catalogDatabase=args["CURATED_DB"],
    catalogTableName="amb_pxf_merge",
)
sink.setFormat("glueparquet")
sink.writeFrame(dyf)

print(f"[KIPU-MERGE] escritura + registro de particion completados snapshot_date={snapshot_date}")
job.commit()
