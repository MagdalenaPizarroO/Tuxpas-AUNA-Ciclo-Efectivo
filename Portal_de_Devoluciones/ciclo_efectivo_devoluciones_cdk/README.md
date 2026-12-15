# CDK - Capa analítica del Portal de devoluciones

Infraestructura y job de Glue que construyen la capa analítica (modelo estrella) del Portal de devoluciones para Power BI. La lógica de negocio es la misma validada en Athena en `capa_analitica/` del proyecto de análisis.

## Qué despliega

| Recurso | Nombre (patrón) | Notas |
|---|---|---|
| Base de datos del Glue Catalog | `auna-dl-{ENV}-analytics-{PROJECT}` (o `ANALYTICS_DATABASE`) | Sin ubicación (`LocationUri`). Las tablas las crea el job al escribir, cada una con su ruta explícita |
| Job de Glue (PySpark) | `auna-dla{ENV}-{PROJECT}-crea_tablas_analytics-job` | Glue 6.0, G.1X, 2 workers (configurable). Construye las 15 tablas y las escribe en Parquet con overwrite completo |
| Rol IAM del job | `GLUE_ROLE_NAME` (existente) | **No lo crea el stack.** Se importa por nombre y no se le adjuntan permisos (ver "Permisos del rol del job") |
| Lambda de partición | `auna-dla{ENV}-{PROJECT}-start_flow-fn` | Elige la partición del día (UTC) de las tablas de `SOURCE_REQUIRED_TABLES` (ver "Partición de origen"). Solo tiene `s3:ListBucket` sobre el prefijo de raw |
| Lambda de copia a stage | `auna-dla{ENV}-{PROJECT}-copy_stage-fn` | Copia esas tablas de raw a `STAGE_BUCKET` con overwrite y sin particiones (ver "Stage"). Rol `auna-dla{ENV}-{PROJECT}-copy_stage-fn-role` |
| Step Function | `auna-dla{ENV}-{PROJECT}-capa_analytics-sfn` | Se ejecuta a demanda y a diario según `config/programmer.csv`. Resuelve la partición, avisa por SNS si hay tablas atrasadas, copia raw a stage y lanza el job |
| Topic SNS | `auna-dla{ENV}-{PROJECT}-mensajes-sns` (o `SNS_TOPIC_NAME`) | Errores y avisos de partición, con suscripciones de `ALERT_EMAILS` |
| Log groups | `/aws/vendedlogs/states/auna-dla{ENV}-{PROJECT}-sfn` y `/aws/lambda/...` de cada Lambda | Retención `LOG_RETENTION_DAYS` |
| Permisos de Lake Formation | opcional | Solo con `USE_LAKE_FORMATION=true` |

Los buckets de stage y de analytics **no** los crea este stack: deben existir. En `prd` la base y el topic se conservan si se borra el stack; en los demás ambientes se borran con él.

## Estructura

```
app.py                                  punto de entrada (lee el .env)
lambdas/resolver_particion/
  handler.py                            Lambda que elige la partición del día
lambdas/copiar_a_stage/
  handler.py                            Lambda que copia raw a stage (overwrite, sin particiones)
ciclo_efectivo_devoluciones_cdk/
  settings.py                           lectura y validación del .env
  analytics_stack.py                    recursos del stack
glue_jobs/analytics/
  job_analytics.py                      script del job (argumentos y orquestación)
  lib/devoluciones_analytics/           lógica de negocio (se sube como --extra-py-files)
    staging.py                          equivale a capa_analitica/staging
    dimensiones.py                      11 dimensiones (capa_analitica/dim)
    hechos.py                           4 hechos (capa_analitica/fact)
    pipeline.py, lectura.py, parametros.py
tests/unit/                             pruebas de configuración y del stack (sin AWS)
tests/lambdas/                          pruebas de los Lambda de partición y de copia (S3 simulado)
tests/glue/                             prueba del job con PySpark local contra la extracción en CSV
```

## Requisitos

- Python 3.12 o superior.
- Node.js 22 o superior (Node 20 ya no tiene soporte).
- AWS CDK CLI **2.1149.0 o superior** (la librería instalada lo exige): `npm install -g aws-cdk@latest`.
- Para la prueba local del job: Java 17 o 21.

## Configuración

1. Copiar `.env.example` a `.env` (o `.env.qa`) y completar los valores. Cada variable está explicada en el archivo.
2. Si se usa un archivo con otro nombre, indicarlo con `ENV_FILE`:

```powershell
$env:ENV_FILE = ".env.qa"
```

La configuración se valida al sintetizar: si falta una variable o tiene un formato inválido, el CDK muestra todos los errores juntos.

**Ruta del origen.** Con `SOURCE_MODE=s3`, cada tabla se lee de:

```
s3://{RAW_BUCKET}/{RAW_PREFIX}/{SOURCE_PATH_TEMPLATE}
```

con `{tabla}` = nombre de la tabla raw (`invoice_cases`, `invoices`, ...) y `{p0}` a `{p3}` = año, mes, día y corrida de la partición. La plantilla debe contener `{p0}/{p1}/{p2}/{p3}` en ese orden. El valor por defecto (`{tabla}/{p0}/{p1}/{p2}/{p3}/`) supone carpetas `.../invoice_cases/2026/11/27/run_06/`. Si en QA la estructura es otra, basta con ajustar la plantilla.

**Partición de origen.** No se configura en el `.env`: la elige un Lambda al inicio de cada ejecución.

- **Qué elige:** el día de la ejecución en UTC (año, mes y día) y su última corrida entre las tablas de `SOURCE_REQUIRED_TABLES`. La corrida se compara como número (`run_18` es más reciente que `run_06`). Es la partición de referencia: todas las tablas se copian de esa carpeta exacta, sin mezclar corridas.
- **Sin datos del día:** si alguna tabla no tiene datos de hoy, el Lambda falla, se envía el aviso de error y no se toca stage ni se ejecuta el job. Cerca de la medianoche UTC "hoy" cambia de día.
- **`SOURCE_REQUIRED_TABLES`:** tablas de origen que usa el flujo, separadas por comas. Por defecto las 11 que lee el job. El Lambda revisa solo esas. Si el modelo incorpora una tabla nueva, se agrega aquí (y al job).
- **Tabla atrasada:** si una tabla tiene datos de hoy pero no de la corrida de referencia (por ejemplo, una corrida falló al escribir), se copia la última corrida de hoy de esa tabla y se publica un aviso en el mismo topic SNS, con el asunto `[ENV] AVISO (no es un error) - tablas sin la particion mas reciente`. El flujo continúa. Si el aviso no se puede publicar, el flujo continúa igual.
- **Entrada de la ejecución (reprocesos):** se puede fijar el año; el año y el mes; el año, mes y día; o los cuatro valores. Lo que falte se busca (con año, mes y día, la última corrida de ese día). Con los cuatro valores, todas las tablas deben tenerlos o el flujo falla. Con un día pasado, stage queda con los datos de ese día y la fecha de corte del job es esa.

**Stage.** El Lambda `copy_stage-fn` copia cada tabla de `s3://RAW_BUCKET/RAW_PREFIX/{tabla}/año/mes/día/corrida/` a `s3://STAGE_BUCKET/STAGE_PREFIX/{tabla}/` (sin carpetas de partición; `STAGE_PREFIX` vacío usa el de `RAW_PREFIX`). La copia es dentro de S3 (los archivos no pasan por el Lambda). Orden de trabajo:

1. Lista el origen de todas las tablas. Si alguna no tiene archivos, falla y stage queda intacto.
2. Copia los archivos nuevos.
3. Borra de stage los archivos de cada tabla que no vienen en la copia nueva (overwrite). Si una copia falla, no se borra nada.

El job de Glue lee de stage (`--source_root` = `STAGE_BUCKET/STAGE_PREFIX`, carpeta `{tabla}/` sin particiones) y recibe la fecha de corte en `--fecha_corte` (AAAA-MM-DD), que la Step Function arma con el día de los datos copiados. Si el volumen crece (miles de archivos o archivos de varios GB; el Lambda tiene 5 minutos), la copia se puede migrar a un job de Glue. `SOURCE_LAYER` y `SOURCE_MODE` ya no influyen en el flujo.

## Tags

| Tag | Valor |
|---|---|
| `createdBy` | `CREATED_BY` |
| `team` | `TEAM` (por defecto `data_prestacion`) |
| `environment` | `ENV` (qa o prd) |
| `project:name:first` | `PROJECT_TAG` |
| `name` | Nombre del recurso (lo define el código, por recurso) |
| `description` | Descripción breve en español (por recurso) |

También se aplica `ManagedBy=CDK`. `createdBy`, `team`, `environment`, `project:name:first` y `ManagedBy` se aplican a todo el stack en `app.py`; `name` y `description` se agregan por recurso en `analytics_stack.py`. No se etiquetan el rol del job (existe fuera del stack) ni la base del Glue Catalog (CloudFormation no admite tags en `AWS::Glue::Database`).

## Permisos del rol del job

El job usa el rol existente indicado en `GLUE_ROLE_NAME` (QA: `auna-dlaqa-roleGlueCF`, PRD: `auna-dlaprd-roleGlueCF`). Un ambiente, un archivo `.env.*`, un rol. El CDK solo lo referencia, así que el rol debe cumplir esto antes de desplegar:

- **Confianza:** `glue.amazonaws.com`.
- **S3 origen:** `s3:ListBucket` y `s3:GetObject` sobre `STAGE_BUCKET/STAGE_PREFIX` (el job lee de stage). No necesita acceso a raw.
- **S3 destino:** `s3:ListBucket`, `s3:GetObject`, `s3:PutObject`, `s3:DeleteObject`, `s3:AbortMultipartUpload` y `s3:ListMultipartUploadParts` sobre `ANALYTICS_BUCKET/ANALYTICS_PREFIX`. `s3:GetBucketLocation` y `s3:ListBucketMultipartUploads` sobre ambos buckets.
- **S3 de artefactos:** `s3:GetObject` sobre `ASSETS_BUCKET/{ANALYTICS_PREFIX}/*` (por defecto `auna-dla{ENV}-artifacts-s3`), donde `cdk deploy` sube el script y la librería del job.
- **Glue Catalog:** `GetDatabase(s)`, `GetTable(s)`, `CreateTable`, `UpdateTable`, `DeleteTable` y las acciones de particiones sobre la base `ANALYTICS_DATABASE` y sobre `default`.
- **Logs y métricas:** `logs:CreateLogGroup`, `CreateLogStream`, `PutLogEvents` sobre `/aws-glue/*` y `cloudwatch:PutMetricData`.
- **Lake Formation** (si se usa `USE_LAKE_FORMATION=true`): `lakeformation:GetDataAccess` en el rol. El stack crea los permisos de Lake Formation, pero no puede agregar esta acción al rol.

Quien despliega necesita `iam:PassRole` sobre ese rol para crear el job. La Step Function y el Lambda crean sus propios roles.

## Instalación

```powershell
python -m venv .venv
.venv\Scripts\Activate.ps1
pip install -r requirements.txt -r requirements-dev.txt
```

## Pruebas

```powershell
# Configuración y stack (no necesita AWS)
python -m pytest tests\unit -q

# Lambda de partición y de copia a stage (no necesita AWS)
python -m pytest tests\lambdas -q

# Job de Glue con PySpark local contra la extracción en CSV (carga 2026/11/19/run_06 de la extracción).
# Busca la carpeta en ..\tablas devoluciones o en DEVOLUCIONES_CSV_DIR. Tarda 1 a 2 minutos.
python -m pytest tests\glue -q
```

`tests\glue` compara el resultado con las cifras validadas en Athena (20,230 casos, monto S/ 42,644,407.27, adherencia, duración promedio, cartas, facturas con error, etc.).

## Despliegue

```powershell
cdk synth          # genera la plantilla en cdk.out
cdk diff           # muestra los cambios contra lo desplegado
cdk deploy         # despliega (pide confirmar los cambios de IAM)
```

**Sin bootstrap de CDK.** El stack usa `CliCredentialsStackSynthesizer`: no usa el bucket ni los roles del bootstrap. Sube el script, la librería del job y la plantilla a `ASSETS_BUCKET` (por defecto `auna-dla{ENV}-artifacts-s3`, bajo el mismo prefijo de `ANALYTICS_PREFIX`) y despliega con las credenciales de la CLI, que deben durar todo el despliegue. El bucket debe existir, y esas credenciales necesitan `s3:PutObject` y `s3:GetObject` sobre él, además de permisos para crear los recursos del stack (incluido el rol de la Step Function) y `iam:PassRole` sobre el rol de Glue.

Las suscripciones de correo quedan pendientes hasta que cada destinatario confirme el correo de AWS.

## Ejecución

Desde la consola de Step Functions (Iniciar ejecución) o con la CLI. La entrada es opcional; si no se envía, se usa el día de hoy en UTC (su última corrida). Se puede fijar cualquier prefijo (año; año y mes; año, mes y día; o los cuatro):

```json
{
  "partition_0": "2026",
  "partition_1": "11",
  "partition_2": "27",
  "partition_3": "run_06"
}
```

```powershell
aws stepfunctions start-execution --state-machine-arn <ArnFlujo> --input file://entrada.json
```

El ARN aparece en las salidas del stack (`ArnFlujo`). Si el job se ejecuta directo desde Glue, hay que pasar `--fecha_corte` (AAAA-MM-DD, sin valor por defecto) y stage debe tener ya los datos.

## Ejecución programada
La Step Function se dispara con una regla de EventBridge por cada fila de `config/programmer.csv` cuyo `ENV` coincide con el `ENV` del `.env`. El archivo usa `;` como separador:

```csv
CRON_MINUTES;CRON_HOURS;CRON_DAY_OF_MONTH;CRON_MONTH;CRON_DAY_OF_WEEK;CRON_YEAR;ENV;STATUS
0;11;*;*;*;*;QA;a
0;11;*;*;*;*;PRD;a
```

- Los campos `CRON_*` van en UTC y se arman como `cron(0 11 * * ? *)`. Si día del mes y día de la semana son ambos `*`, el día de la semana pasa a `?` (lo exige EventBridge).
- Hoy corre a diario a las 11:00 UTC, que son las 06:00 en Lima (UTC-05:00, sin horario de verano).
- `STATUS=a` crea la regla habilitada. `STATUS=i` la crea deshabilitada (visible en EventBridge, sin disparar). La regla se llama `auna-dla{ENV}-{PROJECT}-sfn-start-sch`. Si el ambiente tiene varias filas, cada nombre termina en un sufijo derivado del cron: `0;11` da `...-sfn-start-sch-m0-h11`. Los campos que no son comodín se agregan (`-dowMON-FRI`) y las comas pasan a `_`. No puede haber dos filas con el mismo cron en un ambiente. Cambiar el horario es editar el CSV y desplegar.
- La ejecución programada usa el día de hoy en UTC (entrada `{}`). A las 11:00 UTC raw debe tener ya la carga del día; si no, el flujo falla y avisa.
- `config/programmer.ejemplo.csv` es el archivo de referencia con el formato original (con `ENDPOINT_NAME`, `INSTANCE` y `GROUP_TABLE`); este proyecto no lo lee.
## Comprobar después de la primera ejecución

En Athena, con la misma partición, los conteos deben coincidir con `informe_validacion_negocio/00_resumen_general.sql`:

```sql
SELECT es_activo, COUNT(*) AS casos, ROUND(SUM(monto), 2) AS monto
FROM "<ANALYTICS_DATABASE>"."fact_caso_devolucion"
GROUP BY es_activo;
```

## Notas técnicas

- **Glue 6.0 (Spark 4.1):** el modo ANSI viene activado y haría fallar los casts inválidos. El job lo desactiva para reproducir `TRY_CAST` de Athena (un valor inválido queda en NULL). La zona horaria de la sesión es UTC.
- **Logs:** los mensajes del job van a stdout, en el log group `/aws-glue/jobs/output`, stream con el id de la ejecución. Buscar `[devoluciones]`. Ahí aparecen la ruta de origen, la fecha de corte, la carpeta que se leyó de cada tabla y las filas escritas por tabla. El Lambda de partición deja en `/aws/lambda/auna-dla{ENV}-{PROJECT}-start_flow-fn` la partición elegida y las tablas atrasadas, y el de copia, en `/aws/lambda/auna-dla{ENV}-{PROJECT}-copy_stage-fn`, los archivos copiados y borrados por tabla. Los errores y los logs de Spark quedan en `/aws-glue/jobs/error`.
- **Overwrite completo:** antes de escribir la primera tabla, el job cuenta todas y se detiene si alguna tabla clave sale vacía, para no reemplazar datos buenos con una carga incompleta.
- **Registro en el catálogo:** cada tabla se escribe con `saveAsTable` en `ANALYTICS_DATABASE`, en `{ANALYTICS_PREFIX}/{tabla}/`, como un solo archivo Parquet.
- **Lake Formation:** la cuenta lo tiene activo. Si el job falla por permisos al crear tablas, activar `USE_LAKE_FORMATION=true` (el usuario que despliega debe ser administrador de Lake Formation) o pedir los permisos al equipo del cliente.
