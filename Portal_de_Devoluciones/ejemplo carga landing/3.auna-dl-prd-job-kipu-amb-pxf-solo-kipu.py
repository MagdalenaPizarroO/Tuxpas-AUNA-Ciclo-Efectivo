# =====================================================================================
# Glue Job : auna-dl-prd-job-kipu-amb-pxf-solo-kipu
# Solucion : KIPU  (tabla SOLO KIPU, sin cruzar con el Excel)
#
# Genera una tabla con la MISMA granularidad (encuentro, mecanismo) que amb_pxf_merge,
# pero poblada UNICAMENTE desde kipu. No lee el Excel ni hace join con el.
#
#   - Grano de salida = (encuentro, mecanismo)
#   - Incluye TODOS los encuentros de kipu que pasan el filtro de terceros (importe>0).
#   - La tabla Parquet contiene SOLO las columnas con fuente real en kipu.
#     Las columnas del esquema completo que NO existen en kipu (dni, prioridad_admision
#     y las 37 columnas de gestion/Drive del Excel) NO se escriben aqui: se completan
#     como NULL en la VISTA Redshift vw_pxf_solo_kipu, para exponer el mismo esquema
#     y orden de columnas que vw_pxf_ambulatorio.
#
# Derivado de job_kipu_amb_pxf_merge.py: se reutiliza TAL CUAL el ensamblado del lado
# kipu (DataFrame `k`), eliminando la rama Excel y el full outer join.
#
# Argumentos (--key value):
#   --RAW_DB          auna-dl-prd-toyota_ambulatorio-raw-db
#   --HIS510_DB       auna_dl_staging_his510
#   --CURATED_DB      auna_dl_prd_analytics_kipu
#   --CURATED_PATH    s3://auna-dlaprd-stage-s3/.../pry-ambulatorio-curated/pxf_solo_kipu/
#   --SNAPSHOT        (opcional yyyy/mm/dd; si falta, usa la particion kipu mas reciente)
# =====================================================================================

import sys
from awsglue.utils import getResolvedOptions
from awsglue.context import GlueContext
from awsglue.job import Job
from awsglue.dynamicframe import DynamicFrame
from pyspark.context import SparkContext
from pyspark.sql import functions as F
import boto3

args = getResolvedOptions(sys.argv, [
    "JOB_NAME", "RAW_DB", "HIS510_DB", "CURATED_DB", "CURATED_PATH"
])
try:
    snap_arg = getResolvedOptions(sys.argv, ["SNAPSHOT"]).get("SNAPSHOT")
except Exception:
    snap_arg = None
try:
    cubo_path = getResolvedOptions(sys.argv, ["CUBO_PATH"])["CUBO_PATH"]
except Exception:
    cubo_path = "s3://auna-dlaprd-analytics-s3/structured-data/OLAP/bwt/CierreMes/utf-8/facturacion_seg/actual/"

# Filtros alineados con el merge y con el cuadre (py/cuadre_filtros_pxf.py) - 2026-11-18.
# Respaldo del job anterior: glue/backup/job_kipu_amb_pxf_solo_kipu_BK_20261118.py
GARANTES_EXCLUIDOS_KIPU = ["AUNA SALUD", "ONCOSALUD", "AUNA NO ONCOLOGICO", "ASTRAZENECA", "**PRIVADO**"]
MECANISMO_EN_BLANCO = "PAGO POR SERVICIOS"

sc = SparkContext()
glueContext = GlueContext(sc)
spark = glueContext.spark_session
job = Job(glueContext)
job.init(args["JOB_NAME"], args)

RAW = args["RAW_DB"]
HIS510 = args["HIS510_DB"]

def read_catalog(db, table):
    return glueContext.create_dynamic_frame.from_catalog(database=db, table_name=table).toDF()

def read_part(db, table, y, m, d):
    """Lectura de UNA particion empujando el predicado al catalogo (no escanea todas)."""
    pred = f"partition_0='{y}' and partition_1='{m}' and partition_2='{d}'"
    return glueContext.create_dynamic_frame.from_catalog(
        database=db, table_name=table, push_down_predicate=pred).toDF()

# =====================================================================================
# 1) KIPU: elegir snapshot (particion mas reciente si no se pasa SNAPSHOT)
# =====================================================================================
if snap_arg:
    y, m, d = snap_arg.split("/")
else:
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
print(f"[SOLO-KIPU] snapshot kipu = {y}/{m}/{d}")

cab = read_part(RAW, "kipu_cab_visit_occurrence", y, m, d)

# alcance PxF: solo importe > 0 (los filtros de garante y enc_pos se aplican despues de colapsar el par,
# igual que el merge y el cuadre)
cab = cab.filter(F.col("amount_total").isNotNull() & (F.col("amount_total") > 0))

def mec_norm(c):
    """Mecanismo limpio; en blanco/nulo -> PAGO POR SERVICIOS (ajuste manual del area, igual que el cuadre)."""
    t = F.trim(F.coalesce(c, F.lit("")))
    return F.when(F.upper(t).isin("", "NONE", "NAN", "NULL"), F.lit(MECANISMO_EN_BLANCO)).otherwise(t)

# colapsa a 1 fila por (visit_occurrence_id, mechanism)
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

# mecanismo en blanco -> PAGO POR SERVICIOS; si el par ya existia, el importe por mecanismo se SUMA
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

# FILTRO 1 - garante crudo fuera de la lista literal (no por palabra)
kcab = kcab.filter(~F.upper(F.trim(F.coalesce(F.col("nombre_cliente_k"), F.lit("")))).isin(GARANTES_EXCLUIDOS_KIPU))
n_kipu_1 = kcab.count()

# FILTRO 2 - enc_pos = 1 segun el cubo facturacion_seg/actual (encuentros que no estan en el cubo quedan fuera)
import unicodedata
def _norm(s):
    return unicodedata.normalize("NFKD", str(s)).encode("ascii", "ignore").decode("ascii").strip().lower()
_cubo = spark.read.option("header", "true").option("sep", ";").csv(cubo_path)
_cubo_map = {_norm(c): c for c in _cubo.columns}
cubo_ok = (_cubo.select(F.trim(F.col("`" + _cubo_map["encuentro"] + "`")).alias("enc_c"),
                        F.col("`" + _cubo_map["enc_pos"] + "`").cast("int").alias("enc_pos_c"))
           .groupBy("enc_c").agg(F.max("enc_pos_c").alias("enc_pos_c"))
           .filter(F.col("enc_pos_c") == 1).select("enc_c"))
if cubo_ok.count() == 0:
    raise RuntimeError(f"El cubo no devolvio encuentros con enc_pos=1 ({cubo_path}); se aborta para no vaciar la tabla")
kcab = kcab.join(F.broadcast(cubo_ok), F.expr("substring(visit_occurrence_id, 2)") == cubo_ok.enc_c, "left_semi")
n_kipu_2 = kcab.count()
print(f"[SOLO-KIPU] pares kipu: base={n_kipu_0} | tras filtro garante={n_kipu_1} | tras enc_pos=1={n_kipu_2}")

# ---- tablas de gestion / equivalencia (1 fila por encuentro) ----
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
            .dropDuplicates(["soc_name"]))
sedes = (read_catalog(args["CURATED_DB"], "equiv_homologacion_sedes")
         .select(F.col("care_site_name").alias("sede_key"),
                 F.col("institucion").alias("institucion_homologada_k"),
                 F.col("red_auna").alias("red_auna_k"))
         .dropDuplicates(["sede_key"]))

def garante_case(c):
    u = F.upper(F.coalesce(c, F.lit("")))
    return (F.when(u.contains("RIMAC"), "RIMAC").when(u.contains("PACIFIC"), "PACIFICO")
             .when(u.contains("SANITAS"), "SANITAS").when(u.contains("MAPFRE"), "MAPFRE")
             .when(u.contains("POSITIVA"), "LA POSITIVA").otherwise("OTROS"))

def tipo_desc(c):
    u = F.upper(F.trim(F.coalesce(c, F.lit(""))))
    return (F.when(u == "CEX", "CONSULTAS EXTERNAS")
             .when(u == "EMR", "EMERGENCIA")
             .when(u == "HOS", "HOSPITALIZACION")
             .otherwise(c))

# ensambla el lado kipu a grano (enc, mec)  -- identico al merge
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

# SALVAGUARDA de grano: 1 fila por (enc_k, mec_k)
k = k.dropDuplicates(["enc_k", "mec_k"])

# =====================================================================================
# 2) Proyeccion SOLO KIPU: solo columnas con fuente real en kipu.
#    (Las columnas sin origen kipu se completan como NULL en la vista Redshift.)
# =====================================================================================
out = k.select(
    # llave / grano  (encuentro = visit_occurrence_id sin el prefijo '1')
    F.expr("substring(enc_k,2)").alias("encuentro"),
    F.col("mec_k").alias("mecanismo"),
    F.col("enc_k").alias("visit_occurrence_id"),
    # institucion = NOMBRE HOMOLOGADO (igual criterio que el merge)
    F.col("institucion_homologada_k").alias("institucion"),
    tipo_desc(F.col("tipo_encuentro_k")).alias("tipo_encuentro"),
    F.col("fecha_apertura_k").alias("fecha_apertura"),
    F.col("paciente_k").alias("paciente"),
    F.col("hc_k").cast("string").alias("hc"),
    F.col("nombre_cliente_k").alias("nombre_cliente"),
    F.col("beneficio_k").alias("beneficio"),
    F.col("plan_k").alias("plan"),
    F.col("cod_autoriz_k").alias("cod_autoriz"),
    F.col("empresa_k").alias("empresa"),
    F.col("importe_mec_k").alias("importe"),            # importe por mecanismo (grano)
    F.col("sociedad_sap_k").alias("sociedad"),
    F.col("institucion_homologada_k").alias("institucion_homologada"),
    F.col("red_auna_k").alias("red_auna"),
    F.col("garante_homologado_k").alias("garante"),
    F.col("ejecutivo_responsable_k").alias("ejecutivo_responsable"),
    F.col("motivo_devolucion_k").alias("motivo_devolucion"),
    F.col("detalle_prestacion_k").alias("detalle_prestacion"),
    F.col("fecha_asignacion_k").cast("string").alias("fecha_asignacion"),
    F.col("motivo_devolucion_k").alias("motivo_dev_admision"),
    F.col("fecha_devolucion_admision_k").cast("string").alias("fecha_devolucion_admision"),
    F.col("estado_admision_k").alias("estado_admision"),
    F.col("fecha_regularizacion_k").cast("string").alias("fecha_regularizacion"),
    F.col("no_facturable_estado_k").alias("no_facturable_estado"),
    # ---- linaje ----
    F.lit("SOLO_KIPU").alias("fuente_registro"),
    F.lit(snapshot_date).alias("snapshot_date"),
)

# =====================================================================================
# 3) escribir Parquet particionado por snapshot_date + registrar particion automaticamente
# =====================================================================================
# IDEMPOTENCIA: limpiar la particion destino antes de escribir (ver nota en el job de merge).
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
    print(f"[SOLO-KIPU] particion limpiada snapshot_date={snap}: {len(to_del)} objetos borrados")

_clear_partition(args["CURATED_PATH"], snapshot_date)

dyf = DynamicFrame.fromDF(out.coalesce(1), glueContext, "dyf_solo_kipu")

sink = glueContext.getSink(
    path=args["CURATED_PATH"],
    connection_type="s3",
    updateBehavior="UPDATE_IN_DATABASE",
    partitionKeys=["snapshot_date"],
    compression="snappy",
    enableUpdateCatalog=True,
    transformation_ctx="sink_solo_kipu",
)
sink.setCatalogInfo(
    catalogDatabase=args["CURATED_DB"],
    catalogTableName="amb_pxf_solo_kipu",
)
sink.setFormat("glueparquet")
sink.writeFrame(dyf)

print(f"[SOLO-KIPU] escritura + registro de particion completados snapshot_date={snapshot_date}")
job.commit()
