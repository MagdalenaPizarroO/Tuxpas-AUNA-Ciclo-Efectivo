"""Job de Glue: construye la capa analítica del Portal de devoluciones.

Argumentos (los valores por defecto los define el CDK a partir del .env; la Step Function entrega
la fecha de corte en cada ejecución):
  --source_root            s3://bucket/prefijo de stage: una carpeta de archivos Parquet por tabla, sin particiones
  --analytics_database     base del Glue Catalog de destino
  --analytics_path         s3://bucket/prefijo de destino
  --fecha_desde            primer día de cartas del portal que entra a la capa (AAAA-MM-DD). Los casos, eventos,
                           cartas y borradores de factura anteriores no se incluyen (el portal pasó a producción el
                           2026-08-10). Stage conserva todo.
  --fecha_corte            fecha de corte de la capa (AAAA-MM-DD), obligatoria. La arma la Step Function con el día
                           de los datos copiados a stage.

La lógica de negocio está en la librería devoluciones_analytics (--extra-py-files).
Los mensajes del job van a stdout: log group /aws-glue/jobs/output, stream = id de la ejecución
(buscar "[devoluciones]").
"""

import sys

from awsglue.context import GlueContext
from awsglue.job import Job
from awsglue.utils import getResolvedOptions
from pyspark.context import SparkContext

from devoluciones_analytics import pipeline, registro
from devoluciones_analytics.lectura import LectorS3
from devoluciones_analytics.parametros import fecha_corte_desde_texto, fecha_desde_de_texto

ARGUMENTOS = [
    "JOB_NAME",
    "source_root",
    "analytics_database",
    "analytics_path",
    "fecha_desde",
    "fecha_corte",
]


def main() -> None:
    args = getResolvedOptions(sys.argv, ARGUMENTOS)
    contexto = GlueContext(SparkContext.getOrCreate())
    spark = contexto.spark_session
    job = Job(contexto)
    job.init(args["JOB_NAME"], args)
    registro.configurar()
    log = registro.obtener("job")

    pipeline.configurar_spark(spark)
    fecha_corte = fecha_corte_desde_texto(args["fecha_corte"])
    fecha_desde = fecha_desde_de_texto(args["fecha_desde"])
    lector = LectorS3(spark, args["source_root"])
    log.info(f"Origen: {lector.describir()} | fecha de corte {fecha_corte} | cartas desde {fecha_desde}")

    tablas = pipeline.construir(lector, fecha_corte, fecha_desde)
    resumen = pipeline.escribir(tablas, args["analytics_database"], args["analytics_path"], log=log.info)
    log.info(f"Capa analítica escrita: {len(resumen)} tablas en {args['analytics_database']}")

    job.commit()


if __name__ == "__main__":
    main()
