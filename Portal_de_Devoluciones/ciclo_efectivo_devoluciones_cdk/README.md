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
lambdas/xlsx_a_raw/
  handler.py                            Lambda que convierte xlsx o csv de landing a Parquet en raw
config/
  programmer.csv                        programación diaria de la Step Function del portal
  xlsx_tables.csv                       tablas de xlsx o csv que se ingieren (tabla, hoja, formato)
  diccionario_motivos.csv               reglas para homologar los motivos de devolución (se sube como asset)
ciclo_efectivo_devoluciones_cdk/
  settings.py                           lectura y validación del .env
  analytics_stack.py                    recursos del stack
  schedule.py                           lectura de config/programmer.csv y reglas de EventBridge
  xlsx_flow.py                          flujo de ingesta de xlsx: Lambdas, Step Function y job de Glue
glue_jobs/analytics/
  job_analytics.py                      script del job del portal (argumentos y orquestación)
  lib/devoluciones_analytics/           lógica de negocio (se sube como --extra-py-files)
    staging.py                          equivale a capa_analitica/staging
    dimensiones.py                      11 dimensiones (capa_analitica/dim)
    hechos.py                           4 hechos (capa_analitica/fact)
    pipeline.py, lectura.py, parametros.py, registro.py
    xlsx_staging.py                     lectura y tipado de las hojas de xlsx (reglas del Power Query de PRD)
    origen_tablero.py                   fact_devo_fisicas, fact_devo_digitales, fact_envio_auditoria, fact_cartera_ci
    fisico_digital.py                   fact_devolucion_fisico_digital (unión calculada de físicas y digitales)
    encuentros_devo.py                  fact_encuentros_devo (reemplaza a data_encuentros_devo del sandbox)
    cartera_ci.py, envio_auditoria.py   cruce con SAP (estados_sap); sus cálculos de PRD hoy el job no los publica
    pipeline_xlsx.py                    orquestación del job de xlsx
glue_jobs/xlsx_analytics/
  job_xlsx_analytics.py                 script del job de las tablas con xlsx (argumentos y orquestación)
tests/unit/                             pruebas de configuración y del stack (sin AWS)
tests/lambdas/                          pruebas de los Lambda de partición, de copia y de xlsx (S3 simulado)
tests/glue/                             pruebas del job con PySpark local: portal contra la extracción en CSV y tablas de xlsx con datos sintéticos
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

## Ingesta de xlsx y csv, y tablas que combinan el portal con esos archivos

Flujo aparte del job del portal, para los archivos (xlsx o csv) que el negocio sube a mano. Se crea solo si `XLSX_LANDING_BUCKET` tiene valor, así que se activa por ambiente (QA y PRD) en su archivo `.env`. En `prd` los grupos de logs se conservan si se borra el stack.

```
landing (xlsx)  ->  raw (Parquet por año/mes/día/corrida UTC)  ->  stage (día en curso, corrida más nueva)  ->  analytics
```

| Capa | Bucket | Ruta |
|---|---|---|
| Landing | `XLSX_LANDING_BUCKET` | `{XLSX_LANDING_PREFIX}/{tabla}/archivo.xlsx` o `.csv`, según el formato de la tabla (se toma el más reciente) |
| Raw | `RAW_BUCKET` | `{XLSX_RAW_PREFIX}/{tabla}/{año}/{mes}/{día}/run_{HH}/{tabla}.parquet` |
| Stage | `STAGE_BUCKET` | `{XLSX_STAGE_PREFIX}/{tabla}/{tabla}.parquet` (sobrescribe) |
| Analytics, tablas del portal | `ANALYTICS_BUCKET` | `ANALYTICS_PREFIX/{tabla}/` (job del portal) |
| Analytics, tablas con xlsx | `ANALYTICS_BUCKET` | `{XLSX_ANALYTICS_PREFIX}/{tabla}/` (job de xlsx) |

Los dos jobs registran sus tablas en **la misma base** del Glue Catalog (`ANALYTICS_DATABASE`), para conectarse a una sola base desde Athena y Power BI. Por defecto los prefijos de xlsx son `structured-data/files/CicloEfectivoPE/devoluciones`; cada uno hereda del anterior si se deja vacío.

Las tablas que se ingieren están en `config/xlsx_tables.csv`: `TABLE`, `SHEET` y `FORMAT` (`xlsx` por defecto, o `csv`). Un xlsx necesita su hoja; un csv no la usa.

Un csv se lee así: UTF-8 con o sin BOM (si no es UTF-8, cp1252), separador detectado en la primera línea (`;` `,` tabulador o `|`), primera fila como encabezados, filas vacías omitidas y todas las columnas como texto, para conservar los ceros a la izquierda. Hoy las 3 tablas son xlsx; el soporte de csv queda disponible, sin tablas que lo usen. **Todas las tablas de la lista son obligatorias:** si falta el archivo de una en landing, la Step Function falla y no ejecuta el job. Para agregar una tabla se agrega una fila a ese archivo. El diccionario de 54 reglas de motivos está en `config/diccionario_motivos.csv`. Estos CSV no se versionan por la regla `*.csv` del `.gitignore`: agregarlos con `git add -f`.

Recursos: 3 Lambdas (`xlsx_to_raw`, `xlsx_resolve`, `xlsx_copy_stage`), el job de Glue `crea_tablas_xlsx-job` (mismo rol `GLUE_ROLE_NAME` y misma librería `devoluciones_analytics` que el job del portal) y la Step Function `xlsx_ingest-sfn`, que carga las tablas en paralelo, copia a stage, ejecuta el job y avisa por SNS si falla. Se ejecuta a demanda (entrada `{}`); todavía no tiene programación.

### Tablas

| Tabla | Fuente | Equivale a (tablero PRD) |
|---|---|---|
| `fact_devo_fisicas` | `1_Devo_Fisicas` (hoja FISICO GENERAL): solo columnas fuente | `1_Devo_Fisicas` |
| `fact_devo_digitales` | Casos activos del portal desde `PORTAL_FECHA_DESDE`, con las columnas de `2_Devo_Digitales` | `2_Devo_Digitales` |
| `fact_envio_auditoria` | `3_Envio_AMedica` (hoja BASE GENERAL): solo columnas fuente, incluido `datos_paciente` | `3_Envio_AMedica` |
| `fact_cartera_ci` | `5_CI_Devoluciones` (hoja cartera_interna): columnas fuente más el estado de SAP (`zfi_hist_fact`) por referencia | `5_CI_Devoluciones` y `data_encuentros_ci` |
| `fact_devolucion_fisico_digital` | Unión ya calculada de físicas y digitales (alternativa a la unión que hace el tablero) | `4_BD_FISICO_DIGITAL` |
| `fact_encuentros_devo` | Lista de encuentros y facturas de `fact_devolucion_fisico_digital`, con episodios (`bwt_fact_completo` y catálogos de tipo de episodio y mecanismo), último estado de `zfi_hist_fact` e importe de `0bill_num`. **Solo se construye si se configura `ENCUENTROS_BWT_DATABASE`** | `data_encuentros_devo` (sandbox) |

De qué tablas y campos sale cada tabla, columna por columna, está en `capa_analitica/DISENO.md`, sección 8. La guía para conectar el tablero de producción a estas tablas está en `capa_analitica/migracion_tablero_devoluciones.md`.

Reglas a tener en cuenta:
- El filtro `PORTAL_FECHA_DESDE` (por defecto 2026-08-10, día en que el portal pasó a producción) aplica solo a los datos del portal, como en el tablero PRD: las tablas de xlsx no se filtran. Stage guarda todo. Lo reciben los dos jobs: el de xlsx y el del portal.
- En el job del portal el filtro se aplica en el staging, antes de calcular dimensiones y hechos: quedan las cartas recibidas desde esa fecha, sus casos y los eventos de esos casos, y los borradores de factura de esas cartas. Así, cálculos como `es_primera_aparicion_numero` se hacen solo con los datos del periodo. Los conteos del análisis original (20.230 casos, 19.819 activos) son de la carga completa, sin este filtro.
- **SAP.** `fact_cartera_ci` obtiene el último estado RECIBIDO y el último DEVUELTO de cada referencia de la cartera desde el historial de SAP, con la misma lógica de la consulta de Athena que arma `Data_encuentros_CI` en el PRD. Ya no hace falta subir `Encuentros_CI.csv`: esa lista sale de la propia cartera. La tabla se lee del Glue Catalog y su base se configura con `SAP_HIST_DATABASE` (QA: `auna-dl-qas-sap_bw-raw-db`, capa raw; PRD: `auna-dl-prd-sap_bw-stage-db`, capa stage) y `SAP_HIST_TABLE` (por defecto `zfi_hist_fact`). Solo se leen cinco columnas (`sociedad`, `referencia`, `sd_a_estado`, `fecha_sistema`, `hora_sistema`), sin los nombres de usuario de SAP. El rol `GLUE_ROLE_NAME` necesita permiso de lectura sobre esa tabla (y de Lake Formation si está activo). Si en PRD las fechas y horas vienen con otro tipo, el job las convierte; si faltan columnas, falla con un mensaje que lista las que tiene.
- **`fact_encuentros_devo`** reemplaza a `data_encuentros_devo`, que el tablero PRD lee del sandbox (`auna-dl-cicloefectivo`). El job la construye solo si recibe `--encuentros_bwt_database`; sin ese parámetro la omite y escribe las demás tablas. Variables del `.env` (todas opcionales; los nombres de las tablas tienen valores por defecto; todas las tablas se leen del catálogo de la cuenta): `ENCUENTROS_BWT_DATABASE` (base de `bwt_fact_completo`; es la que activa la tabla), `ENCUENTROS_BWT_TABLE` (`bwt_fact_completo`), `ENCUENTROS_HIS_DATABASE` (`auna_dl_staging_his510`), `ENCUENTROS_TIPO_EPISODIO_TABLE` (`xhisprd_tipo_episodio`), `ENCUENTROS_MECANISMO_TABLE` (`xhisprd_mecanismo_fact`) y `SAP_BILL_TABLE` (`0bill_num`, en la base de `SAP_HIST_DATABASE`). El rol `GLUE_ROLE_NAME` necesita permiso de lectura sobre esas tablas. Detalle de columnas y reglas en `capa_analitica/DISENO.md`, sección 8.9.
- El tablero PRD conserva su lógica: las cuatro primeras tablas traen solo columnas fuente (sin columnas calculadas) y Power BI sigue calculándolas con su DAX. `fact_devolucion_fisico_digital` se publica aparte como alternativa para una migración posterior.
- `fact_cartera_ci` no incluye nombre del paciente, DNI, usuarios ni ejecutivos de trama, número de siniestro ni el texto libre del motivo de rechazo.
- `fact_envio_auditoria` incluye `datos_paciente` (lo muestra el tablero en dos tablas de detalle de la página 2) y no incluye `hc_paciente`, nombres de médicos ni textos libres del xlsx. Las columnas `Fecha_Data_Cierre`, `Fecha_Dev_SAP` y `Fecha_Dev_SAP_drive` del PRD no se calculan: salen de `data_encuentros_devo`, que el cliente dejará de usar.
- **Hora de Perú.** En los dos jobs, los momentos que el portal registra en UTC (`invoice_cases.created_at`, `assignment_date` y `deactivated_at`, `return_letters.created_at`, `case_history.timestamp` e `invoice_drafts.created_at`) se convierten a hora de Perú (`America/Lima`, UTC-5, sin horario de verano) en el staging. Las fechas que salen de ellos (fecha de la carta, del caso, del evento, de asignación y de baja) son fechas de Lima. Las fechas de negocio que el portal guarda sin hora (`invoice_reception_date`, `iafas_letter_date`) o a medianoche (las de OMNI) no se convierten, porque restarles 5 horas las movería al día anterior. Las fechas de los archivos xlsx se usan como vienen. La zona está en `staging.ZONA_HORARIA`. Ver `PowerBI/Tablero PRD/Hallazgos_Tablero_PRD.md`, sección 10.1.
- Se replican las reglas del PRD, incluidas las que parecen errores (por ejemplo, un importe de la hoja física que viene como fecha se convierte en año + mes/100). Se levantan con el cliente.
- La fecha de recepción de la factura se completa con la de SAP cuando el portal la trae vacía.
- En `fact_devolucion_fisico_digital`, `tipo_encuentro` de las digitales sale del tipo de atención del portal y en las físicas `tipo_encuentro` y `estado_sap` quedan vacíos (el PRD los toma de `data_encuentros_devo`). El tablero no usa esa tabla: sus columnas de `data_encuentros_devo` leen de `fact_encuentros_devo`, que sí trae tipo de episodio, mecanismo y estado SAP para físicas y digitales.
- `observacion_detalle` lee `invoice_cases.reason_text` (texto libre), que el job del portal no lee. El PRD homologa los motivos a partir de ese texto. No se leen nombres de pacientes ni de usuarios.
- El job necesita que el rol `GLUE_ROLE_NAME` pueda leer stage (portal y xlsx) y escribir en `{XLSX_ANALYTICS_PREFIX}` del bucket de analytics. El stack no modifica ese rol.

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
- **Glue Catalog, orígenes del job de xlsx:** `GetDatabase`, `GetTable(s)` y `GetPartitions` sobre las bases que lee: `SAP_HIST_DATABASE` (`zfi_hist_fact` y `0bill_num`) y, si se configura `fact_encuentros_devo`, `ENCUENTROS_BWT_DATABASE` (`bwt_fact_completo`) y `ENCUENTROS_HIS_DATABASE` (`xhisprd_tipo_episodio` y `xhisprd_mecanismo_fact`). Además `s3:GetObject` y `s3:ListBucket` sobre las ubicaciones de esas tablas (y permiso de Lake Formation, si está activo). Si falta alguno, el job falla al leer y el mensaje nombra la tabla.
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

- **Glue 6.0 (Spark 4.1):** el modo ANSI viene activado y haría fallar los casts inválidos. El job lo desactiva para reproducir `TRY_CAST` de Athena (un valor inválido queda en NULL). La zona horaria de la sesión es UTC; la conversión a hora de Perú de los momentos del portal se hace explícitamente en el staging (`staging.ts_lima`).
- **Logs:** los mensajes del job van a stdout, en el log group `/aws-glue/jobs/output`, stream con el id de la ejecución. Buscar `[devoluciones]`. Ahí aparecen la ruta de origen, la fecha de corte, la carpeta que se leyó de cada tabla y las filas escritas por tabla. El Lambda de partición deja en `/aws/lambda/auna-dla{ENV}-{PROJECT}-start_flow-fn` la partición elegida y las tablas atrasadas, y el de copia, en `/aws/lambda/auna-dla{ENV}-{PROJECT}-copy_stage-fn`, los archivos copiados y borrados por tabla. Los errores y los logs de Spark quedan en `/aws-glue/jobs/error`.
- **Overwrite completo:** antes de escribir la primera tabla, el job cuenta todas y se detiene si alguna tabla clave sale vacía, para no reemplazar datos buenos con una carga incompleta.
- **Registro en el catálogo:** cada tabla se escribe con `saveAsTable` en `ANALYTICS_DATABASE`, en `{ANALYTICS_PREFIX}/{tabla}/`, como un solo archivo Parquet.
- **Lake Formation:** la cuenta lo tiene activo. Si el job falla por permisos al crear tablas, activar `USE_LAKE_FORMATION=true` (el usuario que despliega debe ser administrador de Lake Formation) o pedir los permisos al equipo del cliente.
