"""Job de Glue: tablas analíticas que combinan el portal de devoluciones con los xlsx cargados a mano.

Es independiente del job del portal (glue_jobs/analytics/job_analytics.py): lee de stage, escribe en otra ruta del
bucket de analytics y registra las tablas en la misma base del Glue Catalog.

Argumentos (los valores por defecto los define el CDK a partir del .env; la Step Function entrega la fecha de corte):
  --source_root            s3://bucket/prefijo de stage con las tablas del portal (una carpeta Parquet por tabla)
  --xlsx_root              s3://bucket/prefijo de stage con los xlsx convertidos (una carpeta Parquet por tabla)
  --analytics_database     base del Glue Catalog de destino (la misma del job del portal)
  --analytics_path         s3://bucket/prefijo de destino de estas tablas; cada tabla va en {ruta}/{tabla}/
  --diccionario_motivos    s3://.../diccionario_motivos.csv (reglas para homologar los motivos)
  --sap_database           base del Glue Catalog con el historial de estados de SAP (QA: capa raw; PRD: capa stage)
  --sap_table              tabla del historial de SAP (zfi_hist_fact)
  --fecha_desde            primer día de casos del portal que se incluye (AAAA-MM-DD)
  --fecha_corte            fecha de corte (AAAA-MM-DD), obligatoria. La arma la Step Function.
Opcionales (fact_encuentros_devo, que reemplaza a data_encuentros_devo; solo se construye con --encuentros_bwt_database):
  --encuentros_bwt_database        base de bwt_fact_completo (activa la tabla)
  --encuentros_bwt_table           por defecto bwt_fact_completo
  --encuentros_his_database        base de los catálogos de tipo de episodio y mecanismo (por defecto auna_dl_staging_his510)
  --encuentros_tipo_episodio_table por defecto xhisprd_tipo_episodio
  --encuentros_mecanismo_table     por defecto xhisprd_mecanismo_fact
  --sap_bill_table                 tabla 0bill_num, en la base de --sap_database (por defecto 0bill_num)
La lógica está en la librería devoluciones_analytics (--extra-py-files), módulos fisico_digital y pipeline_xlsx.
Los mensajes van a stdout: log group /aws-glue/jobs/output (buscar "[devoluciones]").
"""
import sys

from awsglue.context import GlueContext
from awsglue.job import Job
from awsglue.utils import getResolvedOptions
from pyspark.context import SparkContext

from devoluciones_analytics import encuentros_devo, pipeline, pipeline_xlsx, registro
from devoluciones_analytics.lectura import LectorS3
from devoluciones_analytics.parametros import fecha_corte_desde_texto, fecha_desde_de_texto

ARGUMENTOS = [
    "JOB_NAME",
    "source_root",
    "xlsx_root",
    "analytics_database",
    "analytics_path",
    "diccionario_motivos",
    "sap_database",
    "sap_table",
    "fecha_desde",
    "fecha_corte",
]


# Argumentos opcionales: solo se leen si vienen en la línea de comandos del job.
OPCIONALES = [
    "encuentros_bwt_database",
    "encuentros_bwt_table",
    "encuentros_his_database",
    "encuentros_tipo_episodio_table",
    "encuentros_mecanismo_table",
    "sap_bill_table",
]
HIS_BASE_POR_DEFECTO = "auna_dl_staging_his510"


def leer_argumentos() -> dict:
    args = getResolvedOptions(sys.argv, ARGUMENTOS)
    presentes = [a for a in OPCIONALES if f"--{a}" in sys.argv]
    if presentes:
        args.update(getResolvedOptions(sys.argv, presentes))
    return args


def main() -> None:
    args = leer_argumentos()
    contexto = GlueContext(SparkContext.getOrCreate())
    spark = contexto.spark_session
    job = Job(contexto)
    job.init(args["JOB_NAME"], args)
    registro.configurar()
    log = registro.obtener("job_xlsx")
    pipeline.configurar_spark(spark)
    fecha_corte = fecha_corte_desde_texto(args["fecha_corte"])
    fecha_desde = fecha_desde_de_texto(args["fecha_desde"])
    lector_portal = LectorS3(spark, args["source_root"])
    lector_xlsx = LectorS3(spark, args["xlsx_root"])
    log.info(f"Portal: {lector_portal.describir()} | xlsx: {lector_xlsx.describir()} | corte {fecha_corte}")
    diccionario = pipeline_xlsx.leer_diccionario(spark, args["diccionario_motivos"])
    sap = pipeline_xlsx.leer_sap(spark, args["sap_database"], args["sap_table"])
    fuentes_encuentros = None
    if args.get("encuentros_bwt_database"):
        fuentes_encuentros = pipeline_xlsx.leer_fuentes_encuentros(
            spark,
            sap_base=args["sap_database"],
            bwt_base=args["encuentros_bwt_database"],
            bwt_tabla=args.get("encuentros_bwt_table", encuentros_devo.BWT_TABLA),
            his_base=args.get("encuentros_his_database", HIS_BASE_POR_DEFECTO),
            tipo_episodio_tabla=args.get("encuentros_tipo_episodio_table", encuentros_devo.HIS_TIPO_EPISODIO_TABLA),
            mecanismo_tabla=args.get("encuentros_mecanismo_table", encuentros_devo.HIS_MECANISMO_TABLA),
            bill_tabla=args.get("sap_bill_table", encuentros_devo.SAP_BILL_TABLA),
        )
    else:
        log.info("fact_encuentros_devo no se construye: falta --encuentros_bwt_database")
    tablas = pipeline_xlsx.construir(
        lector_portal, lector_xlsx, diccionario, sap, fecha_corte, fecha_desde, fuentes_encuentros=fuentes_encuentros
    )
    resumen = pipeline.escribir(
        tablas,
        args["analytics_database"],
        args["analytics_path"],
        log=log.info,
        obligatorias=pipeline_xlsx.tablas_obligatorias(tablas),
    )
    log.info(f"Tablas de xlsx escritas: {len(resumen)} en {args['analytics_database']}")
    job.commit()


if __name__ == "__main__":
    main()
