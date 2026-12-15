# =====================================================================================
# Glue Job (Python Shell) : auna-dl-prd-job-kipu-prepara-excel
# Solucion : KIPU  -  PREPARADOR del Excel diario "Pendiente por Facturar"
#
# OBJETIVO: que el negocio solo tenga que dejar UN archivo .xlsx en el landing S3.
#   Este job lo parte en sus dos hojas, las convierte a CSV limpio y las deja en las
#   rutas que consumen las tablas, de modo que el resto del pipeline fluya.
#
# FLUJO:
#   1. Toma el .xlsx mas reciente del LANDING (patron PXF_Terceros_DD.MM.YYYY.xlsx).
#   2. Hoja 'Ambulatorio'  -> CSV limpio -> raw   AMB_OUT  (fuente del Glue Job merge).
#   3. Hoja 'Hospitalario' -> CSV limpio -> stage HOSP_OUT (fuente de la tabla
#      pxf_hospitalario; se borran los CSV anteriores del prefijo porque la tabla
#      lee TODO el prefijo).
#   4. (Opcional) Dispara el Glue Job de merge si --TRIGGER_MERGE = 'true'.
#
# LIMPIEZA CLAVE: se eliminan los saltos de linea (\r, \n) DENTRO de los campos, porque
#   el OpenCSVSerde de Athena/Spectrum (tabla hospitalario) NO soporta saltos embebidos
#   y rompe con "Missing data for not-null field".
#
# Tipo de job: Python Shell (NO Spark). Requiere:
#   --additional-python-modules  pandas==2.2.2,openpyxl==3.1.5
#
# Argumentos (--key value):
#   --LANDING_PREFIX   s3://auna-dlaprd-raw-s3/structured-data/files/kipu/pxf_landing/
#   --AMB_OUT_PREFIX   s3://auna-dlaprd-raw-s3/structured-data/files/kipu/pxf_terceros/
#   --HOSP_OUT_PREFIX  s3://auna-dlaprd-stage-s3/structured-data/OLTP/sol-kipu/pry-hospitalario/pxf_hospitalario/
#   --MERGE_JOB_NAME   auna-dl-prd-job-kipu-amb-pxf-merge
#   --TRIGGER_MERGE    true | false        (si 'true', lanza el job de merge al final)
# =====================================================================================

import sys
import re
import io
import csv
from urllib.parse import urlparse

from awsglue.utils import getResolvedOptions
import boto3
import pandas as pd

args = getResolvedOptions(sys.argv, [
    "LANDING_PREFIX", "AMB_OUT_PREFIX", "HOSP_OUT_PREFIX", "MERGE_JOB_NAME", "TRIGGER_MERGE"
])

s3 = boto3.client("s3")
glue = boto3.client("glue")

RX_XLSX = re.compile(r"PXF_Terceros_(\d{2})\.(\d{2})\.(\d{4})\.xlsx$", re.IGNORECASE)


def split_uri(uri):
    p = urlparse(uri)
    return p.netloc, p.path.lstrip("/")


def latest_xlsx(landing_uri):
    """Devuelve (bucket, key, 'DD.MM.YYYY') del .xlsx mas reciente del landing."""
    bucket, prefix = split_uri(landing_uri)
    best = None  # (datekey_int, key, ddmmyyyy)
    paginator = s3.get_paginator("list_objects_v2")
    for page in paginator.paginate(Bucket=bucket, Prefix=prefix):
        for obj in page.get("Contents", []):
            m = RX_XLSX.search(obj["Key"])
            if m:
                dd, mm, yyyy = m.groups()
                dnum = int(yyyy) * 10000 + int(mm) * 100 + int(dd)
                if best is None or dnum > best[0]:
                    best = (dnum, obj["Key"], f"{dd}.{mm}.{yyyy}")
    if best is None:
        raise RuntimeError(f"No se encontro PXF_Terceros_DD.MM.YYYY.xlsx en {landing_uri}")
    return bucket, best[1], best[2]


def clean_df(df):
    """Todo a texto y sin saltos de linea embebidos (OpenCSVSerde no los soporta)."""
    def clean(v):
        if v is None or (isinstance(v, float) and pd.isna(v)):
            return ""
        return str(v).replace("\r\n", " ").replace("\n", " ").replace("\r", " ").strip()
    return df.applymap(clean)


def df_to_csv_bytes(df):
    buf = io.StringIO()
    df.to_csv(buf, index=False, quoting=csv.QUOTE_MINIMAL, lineterminator="\n")
    return buf.getvalue().encode("utf-8")  # UTF-8 sin BOM


def put_csv(uri_prefix, filename, data_bytes):
    bucket, prefix = split_uri(uri_prefix)
    if not prefix.endswith("/"):
        prefix += "/"
    key = prefix + filename
    s3.put_object(Bucket=bucket, Key=key, Body=data_bytes)
    return f"s3://{bucket}/{key}"


def clear_prefix_csvs(uri_prefix):
    """Borra los .csv del prefijo (la tabla hospitalario lee TODO el prefijo)."""
    bucket, prefix = split_uri(uri_prefix)
    if not prefix.endswith("/"):
        prefix += "/"
    paginator = s3.get_paginator("list_objects_v2")
    to_del = []
    for page in paginator.paginate(Bucket=bucket, Prefix=prefix):
        for obj in page.get("Contents", []):
            if obj["Key"].lower().endswith(".csv"):
                to_del.append({"Key": obj["Key"]})
    if to_del:
        for i in range(0, len(to_del), 1000):
            s3.delete_objects(Bucket=bucket, Delete={"Objects": to_del[i:i + 1000]})
    return len(to_del)


# =====================================================================================
# 1) localizar el .xlsx mas reciente y descargarlo a memoria
# =====================================================================================
bucket, key, ddmmyyyy = latest_xlsx(args["LANDING_PREFIX"])
print(f"[PREPARA] xlsx elegido: s3://{bucket}/{key}  (fecha={ddmmyyyy})")

obj = s3.get_object(Bucket=bucket, Key=key)
xls_bytes = obj["Body"].read()
xls = pd.ExcelFile(io.BytesIO(xls_bytes), engine="openpyxl")
print(f"[PREPARA] hojas en el archivo: {xls.sheet_names}")

csv_name = f"PXF_Terceros_{ddmmyyyy}.csv"

# =====================================================================================
# 2) Hoja Ambulatorio -> CSV -> raw pxf_terceros/  (el job de merge toma el mas reciente)
# =====================================================================================
amb = pd.read_excel(xls, sheet_name="Ambulatorio", dtype=str)
amb = clean_df(amb)
amb_uri = put_csv(args["AMB_OUT_PREFIX"], csv_name, df_to_csv_bytes(amb))
print(f"[PREPARA] Ambulatorio -> {amb_uri}  ({len(amb)} filas, {len(amb.columns)} cols)")

# =====================================================================================
# 3) Hoja Hospitalario -> CSV -> stage pxf_hospitalario/ (limpiando el prefijo antes)
# =====================================================================================
hosp = pd.read_excel(xls, sheet_name="Hospitalario", dtype=str)
hosp = clean_df(hosp)
n_del = clear_prefix_csvs(args["HOSP_OUT_PREFIX"])
print(f"[PREPARA] CSV previos borrados en prefijo hospitalario: {n_del}")
hosp_uri = put_csv(args["HOSP_OUT_PREFIX"], csv_name, df_to_csv_bytes(hosp))
print(f"[PREPARA] Hospitalario -> {hosp_uri}  ({len(hosp)} filas, {len(hosp.columns)} cols)")

# =====================================================================================
# 4) (opcional) disparar el Glue Job de merge
# =====================================================================================
if str(args.get("TRIGGER_MERGE", "false")).lower() == "true":
    run = glue.start_job_run(JobName=args["MERGE_JOB_NAME"])
    print(f"[PREPARA] Glue Job de merge disparado: {args['MERGE_JOB_NAME']} runId={run['JobRunId']}")
else:
    print("[PREPARA] TRIGGER_MERGE=false -> no se dispara el job de merge")

print("[PREPARA] COMPLETADO")
