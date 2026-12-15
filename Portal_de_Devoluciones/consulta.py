import json
import base64
import logging
import boto3
import re
from botocore.exceptions import ClientError
from pyspark.context import SparkContext
from pyspark.sql import DataFrame
from pyspark.sql.types import *
from pyspark.sql.functions import col
from awsglue.context import GlueContext
from awsglue.utils import getResolvedOptions
import sys
from datetime import datetime
from pyspark.sql import functions as F


args = getResolvedOptions(sys.argv, ["JOB_NAME"])
JOB_NAME = args["JOB_NAME"]

# Configuración global
SECRET_NAME = "toyota/rds/credentials"
REGION_NAME = "us-east-1"

# Ruta del JSON de schema en S3
SCHEMA_CONFIG_BUCKET = "auna-dlaqa-artifacts-s3"
SCHEMA_CONFIG_KEY = "sol-toyota/QA/Schema_qa/Schema_qa_amb.json"

# Ruta del JSON de paths en S3
PATHS_CONFIG_BUCKET = "auna-dlaqa-artifacts-s3"
PATHS_CONFIG_KEY = "sol-toyota/QA/Path_qa/Path_qa_amb.json"

TYPE_MAPPER = {
    "string": StringType(),
    "integer": LongType(),  # CORRECCIÓN: integer -> LongType
    "long": LongType(),
    "numeric": LongType(),
    "double": DoubleType(),
    "number": LongType(),
    "boolean": BooleanType(),
    "timestamp": TimestampType(),
    "date": DateType(),  # CORRECCIÓN: date -> DateType
    "decimal": DecimalType(38, 10)
}

# FUNCIONES AUXILIARES

def get_secret(secret_name: str, region_name: str = REGION_NAME) -> dict:
    """Obtiene secretos desde AWS Secrets Manager."""
    session = boto3.session.Session()
    client = session.client(service_name="secretsmanager", region_name=region_name)
    try:
        response = client.get_secret_value(SecretId=secret_name)
    except ClientError as e:
        raise Exception(f"Error obteniendo secreto {secret_name}: {e}")

    if "SecretString" in response:
        return json.loads(response["SecretString"])
    else:
        return json.loads(base64.b64decode(response["SecretBinary"]))


def load_json_from_s3(bucket: str, key: str) -> dict:
    """Lee cualquier JSON desde S3 y lo devuelve como dict."""
    s3 = boto3.client("s3")
    obj = s3.get_object(Bucket=bucket, Key=key)
    return json.loads(obj["Body"].read().decode("utf-8"))


def find_parquet_files(s3_path: str, logger=None) -> str:
    """
    Busca archivos .parquet SOLO del día actual en la ruta S3 especificada.
    Si encuentra múltiples carpetas del mismo día, devuelve la más reciente (última modificación).
    Si no encuentra parquets de hoy, lanza una excepción y el job falla.
    """
    s3_path_clean = s3_path.rstrip('/')
    match = re.match(r's3://([^/]+)/(.+)', s3_path_clean)
    if not match:
        raise ValueError(f"Ruta S3 inválida: {s3_path}")
    
    bucket = match.group(1)
    base_prefix = match.group(2).rstrip('/')
    
    s3_client = boto3.client('s3')
    
    # Obtener fecha de hoy
    now = datetime.now()
    year = str(now.year)
    month = str(now.month)
    day = str(now.day)
    
    if logger:
        logger.info(f" Buscando parquets SOLO del día actual: {year}/{month}/{day}")
    
    # Intentar múltiples formatos de fecha
    date_patterns = [
        f"{year}/{month}/{day}",
        f"{year}/{month.zfill(2)}/{day}",
        f"{year}/{month}/{day.zfill(2)}",
        f"{year}/{month.zfill(2)}/{day.zfill(2)}"
    ]
    
    all_folders_with_files = []
    
    # Intentar cada patrón de fecha y recopilar TODAS las carpetas que contengan parquets
    for date_pattern in date_patterns:
        prefix = f"{base_prefix}/{date_pattern}"
        if logger:
            logger.info(f"  Intentando: s3://{bucket}/{prefix}/")
        
        paginator = s3_client.get_paginator('list_objects_v2')
        try:
            pages = paginator.paginate(Bucket=bucket, Prefix=prefix)
            
            folder_files = {}  # {folder_path: [(file_key, last_modified), ...]}
            
            for page in pages:
                if 'Contents' not in page:
                    continue
                for obj in page['Contents']:
                    key = obj['Key']
                    if key.endswith('.parquet'):
                        # Obtener la carpeta padre del archivo
                        folder = key.rsplit('/', 1)[0]
                        last_modified = obj['LastModified']
                        
                        if folder not in folder_files:
                            folder_files[folder] = []
                        folder_files[folder].append((key, last_modified))
                        
                        if logger:
                            logger.info(f"    ✓ Encontrado: {key} (modificado: {last_modified})")
            
            # Agregar todas las carpetas encontradas con este patrón
            for folder, files in folder_files.items():
                # Calcular la última modificación de la carpeta (el archivo más reciente)
                latest_file_time = max(f[1] for f in files)
                all_folders_with_files.append((folder, latest_file_time, len(files)))
                
        except Exception as e:
            if logger:
                logger.debug(f"    No encontrado en este formato: {str(e)}")
            continue
    
    # Si no se encontraron carpetas, FALLAR EL JOB
    if not all_folders_with_files:
        error_msg = (
            f" ERROR CRÍTICO: No se encontraron archivos .parquet del día actual ({year}/{month}/{day}) "
            f"en s3://{bucket}/{base_prefix}/\n"
            f"Patrones intentados: {date_patterns}\n"
            f"El job DEBE FALLAR porque no hay data actualizada de hoy."
        )
        if logger:
            logger.error(error_msg)
        raise FileNotFoundError(error_msg)
    
    # Ordenar por fecha de última modificación (más reciente primero)
    all_folders_with_files.sort(key=lambda x: x[1], reverse=True)
    
    # Seleccionar la carpeta MÁS RECIENTE
    most_recent_folder, most_recent_time, file_count = all_folders_with_files[0]
    
    if logger:
        logger.info(f" ÉXITO! Encontradas {len(all_folders_with_files)} carpeta(s) con data de hoy")
        if len(all_folders_with_files) > 1:
            logger.info(f"  Detectadas múltiples cargas del mismo día:")
            for i, (folder, mod_time, count) in enumerate(all_folders_with_files, 1):
                marker = " SELECCIONADA" if i == 1 else ""
                logger.info(f"     {i}. {folder}/ ({count} archivos, modificado: {mod_time}) {marker}")
        logger.info(f" Leyendo carpeta más reciente: s3://{bucket}/{most_recent_folder}/")
        logger.info(f"   Contiene {file_count} archivo(s) parquet")
        logger.info(f"   Última modificación: {most_recent_time}")
    
    return f"s3://{bucket}/{most_recent_folder}/"


def delete_old_partitions(base_path: str, logger=None):
    """
    Elimina todas las particiones de días anteriores en S3.
    Mantiene solo la estructura base para escribir la nueva partición.
    """
    s3_client = boto3.client('s3')
    
    # Extraer bucket y prefix de la ruta
    base_path_clean = base_path.rstrip('/')
    match = re.match(r's3://([^/]+)/(.+)', base_path_clean)
    if not match:
        if logger:
            logger.warning(f"No se pudo parsear la ruta S3: {base_path}")
        return
    
    bucket = match.group(1)
    base_prefix = match.group(2).rstrip('/')
    
    if logger:
        logger.info(f"Eliminando particiones antiguas en s3://{bucket}/{base_prefix}/")
    
    try:
        # Listar todos los objetos en el prefix base
        paginator = s3_client.get_paginator('list_objects_v2')
        pages = paginator.paginate(Bucket=bucket, Prefix=base_prefix)
        
        objects_to_delete = []
        for page in pages:
            if 'Contents' not in page:
                continue
            
            for obj in page['Contents']:
                key = obj['Key']
                objects_to_delete.append({'Key': key})
        
        # Eliminar objetos en lotes de 1000 (límite de S3)
        if objects_to_delete:
            for i in range(0, len(objects_to_delete), 1000):
                batch = objects_to_delete[i:i+1000]
                s3_client.delete_objects(
                    Bucket=bucket,
                    Delete={'Objects': batch}
                )
                if logger:
                    logger.info(f"Eliminados {len(batch)} objetos (lote {i//1000 + 1})")
            
            if logger:
                logger.info(f"✓ Total de objetos eliminados: {len(objects_to_delete)}")
        else:
            if logger:
                logger.info("No hay objetos para eliminar")
                
    except Exception as e:
        if logger:
            logger.error(f"Error eliminando particiones antiguas: {str(e)}")
        raise


def get_date_partition_path(base_path: str) -> str:
    """Genera la ruta de salida con particiones de fecha (mes/día)."""
    now = datetime.now()
    month = str(now.month)
    day = str(now.day)
    
    base_path = base_path.rstrip('/') + '/'
    partitioned_path = f"{base_path}{month}/{day}/"
    
    logging.info(f"Ruta de salida con particiones: {partitioned_path}")
    return partitioned_path


def sanitize_identifier(name: str) -> str:
    """
    Limpia nombres de tabla o columna para PostgreSQL.
    """
    name = name.lower()
    name = re.sub(r'[^a-z0-9_]', '_', name)
    name = re.sub(r'_+', '_', name)
    return name.strip("_")


def get_rds_table_name(table_name: str) -> str:
    """Genera el nombre de tabla en RDS"""
    clean_name = table_name.split(".")[-1]
    return f"{sanitize_identifier(clean_name)}"


def spark_to_postgres_type(spark_type):
    """Mapea tipos de Spark a tipos PostgreSQL."""
    if isinstance(spark_type, StringType):
        return "VARCHAR"
    elif isinstance(spark_type, IntegerType):
        return "BIGINT"  # CORRECCIÓN: INTEGER -> BIGINT
    elif isinstance(spark_type, LongType):
        return "BIGINT"
    elif isinstance(spark_type, FloatType):
        return "REAL"
    elif isinstance(spark_type, DoubleType) or isinstance(spark_type, DecimalType):
        return "DECIMAL(38,10)"
    elif isinstance(spark_type, BooleanType):
        return "BOOLEAN"
    elif isinstance(spark_type, DateType):
        return "DATE"  # CORRECCIÓN: Ahora se mapea correctamente
    elif isinstance(spark_type, TimestampType):
        return "TIMESTAMP"
    else:
        return "VARCHAR"


def generate_column_types(df):
    """Genera el string para .option("createTableColumnTypes", ...)"""
    col_defs = []
    for field in df.schema.fields:
        col_name = field.name
        col_type = spark_to_postgres_type(field.dataType)
        col_defs.append(f"{col_name} {col_type}")
    return ", ".join(col_defs)

# FUNCIONES DE TRANSFORMACIÓN DE DATOS

def flatten_struct_column(df: DataFrame, struct_col: str, prefix: str = "", sep: str = "_") -> DataFrame:
    """
    Aplana una columna struct en múltiples columnas.
    Esta es una versión simplificada y robusta que evita errores de referencia.
    """
    from pyspark.sql.types import StructType, ArrayType
    from pyspark.sql.functions import col, to_json
    
    schema = df.schema[struct_col].dataType
    
    if not isinstance(schema, StructType):
        return df
    
    # Construir el prefijo para las nuevas columnas
    col_prefix = f"{prefix}{sep}" if prefix else ""
    
    new_columns = []
    
    for field in schema.fields:
        new_col_name = f"{col_prefix}{field.name}"
        field_path = f"{struct_col}.{field.name}"
        
        if isinstance(field.dataType, StructType):
            # Struct anidado: convertir a JSON
            new_columns.append(to_json(col(field_path)).alias(new_col_name))
        elif isinstance(field.dataType, ArrayType):
            # Array: convertir a JSON
            new_columns.append(to_json(col(field_path)).alias(new_col_name))
        else:
            # Campo simple
            new_columns.append(col(field_path).alias(new_col_name))
    
    # Seleccionar todas las columnas existentes excepto la struct, más las nuevas
    existing_cols = [col(c) for c in df.columns if c != struct_col]
    all_columns = existing_cols + new_columns
    
    return df.select(all_columns)


def flatten_all_structs(df: DataFrame, logger=None, max_iterations: int = 10) -> DataFrame:
    """
    Aplana iterativamente todas las columnas struct del DataFrame.
    Se detiene cuando no hay más structs o alcanza el máximo de iteraciones.
    """
    from pyspark.sql.types import StructType, ArrayType
    
    iteration = 0
    
    while iteration < max_iterations:
        # Buscar columnas struct
        struct_columns = [
            field.name for field in df.schema.fields 
            if isinstance(field.dataType, StructType)
        ]
        
        if not struct_columns:
            if logger:
                logger.info(f"No hay más structs para aplanar después de {iteration} iteraciones")
            break
        
        if logger:
            logger.info(f"Iteración {iteration + 1}: Aplanando {len(struct_columns)} structs: {struct_columns}")
        
        # Aplanar cada struct encontrado
        for struct_col in struct_columns:
            try:
                df = flatten_struct_column(df, struct_col, prefix=struct_col)
                if logger:
                    logger.info(f"  ✓ Struct '{struct_col}' aplanado exitosamente")
            except Exception as e:
                if logger:
                    logger.warning(f"  ✗ Error aplanando '{struct_col}': {str(e)}")
                # Si falla, convertir a JSON como fallback
                df = df.withColumn(struct_col, F.to_json(F.col(struct_col)))
        
        iteration += 1
    
    # Convertir arrays restantes a JSON
    for field in df.schema.fields:
        if isinstance(field.dataType, ArrayType):
            if logger:
                logger.info(f"Convirtiendo array '{field.name}' a JSON")
            df = df.withColumn(field.name, F.to_json(F.col(field.name)))
    
    return df


def convert_json_strings_to_columns(df: DataFrame, spark_session, logger=None) -> DataFrame:
    """
    Detecta columnas que contienen JSON strings y las convierte a structs,
    luego las aplana.
    """
    from pyspark.sql.functions import from_json, col
    from pyspark.sql.types import StringType
    import json as json_lib
    
    if logger:
        logger.info("Detectando columnas JSON string...")
    
    for field in df.schema.fields:
        col_name = field.name
        
        # Solo procesar columnas String
        if not isinstance(field.dataType, StringType):
            continue
        
        # Tomar muestra para detectar JSON
        sample = df.select(col_name).filter(
            col(col_name).isNotNull() & (col(col_name) != "")
        ).limit(10).collect()
        
        if not sample:
            continue
        
        is_json = False
        
        for row in sample:
            val = row[0]
            if val and isinstance(val, str):
                val_stripped = val.strip()
                if val_stripped.startswith('{') and val_stripped.endswith('}'):
                    try:
                        json_lib.loads(val_stripped)
                        is_json = True
                        break
                    except:
                        continue
        
        if is_json:
            if logger:
                logger.info(f"✓ Columna '{col_name}' detectada como JSON, procesando...")
            
            try:
                # Inferir schema del JSON
                sample_df = df.select(col_name).filter(
                    col(col_name).isNotNull() & 
                    (col(col_name) != "")
                ).limit(100)
                
                json_schema = spark_session.read.json(
                    sample_df.rdd.map(lambda row: row[0])
                ).schema
                
                # Parsear JSON a struct temporal
                temp_col = f"{col_name}_parsed"
                df = df.withColumn(
                    temp_col,
                    from_json(col(col_name), json_schema)
                )
                
                # Eliminar la columna JSON string original
                df = df.drop(col_name)
                
                # Aplanar el struct temporal
                df = flatten_struct_column(df, temp_col, prefix=col_name)
                
                if logger:
                    logger.info(f"  ✓ Columna '{col_name}' procesada exitosamente")
                    
            except Exception as e:
                if logger:
                    logger.warning(f"  ✗ No se pudo procesar '{col_name}': {str(e)}")
                continue
    
    return df


def cast_dataframe_complete(df: DataFrame, schema: dict, logger=None) -> DataFrame:
    """
    Cast completo con manejo de ambos problemas: INTEGER/BIGINT y DATE/TIMESTAMP.
    """
    if not schema:
        if logger:
            logger.warning("No se proporcionó schema para cast")
        return df
    
    if logger:
        logger.info(f"Aplicando cast completo para {len(schema)} columnas")
    
    # Separar columnas por tipo
    date_timestamp_columns = {}
    numeric_columns = {}
    other_columns = {}
    
    for col_name, expected_type in schema.items():
        if col_name not in df.columns:
            if logger:
                logger.warning(f"Columna '{col_name}' no encontrada, saltando")
            continue
        
        if expected_type in ["date", "timestamp"]:
            date_timestamp_columns[col_name] = expected_type
        elif expected_type in ["integer", "long", "numeric", "number", "double", "decimal"]:
            numeric_columns[col_name] = expected_type
        else:
            other_columns[col_name] = expected_type
    
    # 1. Procesar columnas numéricas (INTEGER/BIGINT)
    if logger:
        logger.info(f"Procesando {len(numeric_columns)} columnas numéricas")
    
    for col_name, expected_type in numeric_columns.items():
        try:
            target_type = TYPE_MAPPER[expected_type]
            
            # Verificar rango para columnas que podrían ser INTEGER
            if expected_type == "integer":
                sample = df.select(col_name).filter(col(col_name).isNotNull()).limit(1000)
                max_val = sample.agg(F.max(col(col_name)).alias('max')).collect()[0].max
                
                if max_val and max_val > 2147483647:
                    if logger:
                        logger.warning(f"  ⚠️  {col_name}: valor {max_val} excede INTEGER, usando LONG")
                    target_type = LongType()
                elif max_val and max_val <= 2147483647:
                    if logger:
                        logger.info(f"  ✓ {col_name}: rango válido para INTEGER")
            
            # Aplicar cast
            df = df.withColumn(col_name, col(col_name).cast(target_type))
            
            if logger:
                logger.info(f"  ✓ {col_name} → {expected_type}")
                
        except Exception as e:
            if logger:
                logger.error(f"  ✗ Error casteando {col_name}: {e}")
                # Fallback a STRING
                df = df.withColumn(col_name, col(col_name).cast(StringType()))
                logger.info(f"  🔄 Fallback: {col_name} → STRING")
    
    # 2. Procesar columnas de fecha (DATE/TIMESTAMP)
    if logger:
        logger.info(f"Procesando {len(date_timestamp_columns)} columnas de fecha")
    
    for col_name, expected_type in date_timestamp_columns.items():
        try:
            # Validar antes del cast
            sample = df.select(col_name).filter(col(col_name).isNotNull()).limit(5)
            sample_data = sample.collect()
            
            has_time = any(' ' in str(row[0]) or ':' in str(row[0]) for row in sample_data)
            
            # Ajustar tipo si es necesario
            if expected_type == "date" and has_time:
                if logger:
                    logger.warning(f"  ⚠️  {col_name}: tiene tiempo pero schema espera DATE")
                    logger.info(f"  🔄 Ajustando: DATE → TIMESTAMP")
                expected_type = "timestamp"
            
            # Aplicar cast
            target_type = DateType() if expected_type == "date" else TimestampType()
            df = df.withColumn(col_name, col(col_name).cast(target_type))
            
            if logger:
                logger.info(f"  ✓ {col_name} → {expected_type}")
                
        except Exception as e:
            if logger:
                logger.error(f"  ✗ Error casteando fecha {col_name}: {e}")
                # Fallback a STRING
                df = df.withColumn(col_name, col(col_name).cast(StringType()))
                logger.info(f"  🔄 Fallback: {col_name} → STRING")
    
    # 3. Procesar otros tipos
    if logger:
        logger.info(f"Procesando {len(other_columns)} otras columnas")
    
    for col_name, expected_type in other_columns.items():
        try:
            target_type = TYPE_MAPPER.get(expected_type, StringType())
            df = df.withColumn(col_name, col(col_name).cast(target_type))
            
            if logger:
                logger.info(f"  ✓ {col_name} → {expected_type}")
                
        except Exception as e:
            if logger:
                logger.error(f"  ✗ Error casteando {col_name}: {e}")
                # Fallback a STRING
                df = df.withColumn(col_name, col(col_name).cast(StringType()))
                logger.info(f"  🔄 Fallback: {col_name} → STRING")
    
    if logger:
        logger.info("✅ Cast completo finalizado")
    
    return df

# CLASE PRINCIPAL

class ToyotaGlueETL:
    def __init__(self):
        # Logging
        self.logger = logging.getLogger("ToyotaGlueETL")
        logging.basicConfig(level=logging.INFO, format='%(asctime)s | %(levelname)s | %(message)s')

        # Spark / GlueContext
        self.sc = SparkContext.getOrCreate()
        self.sc.setLogLevel("ERROR")
        self.glueContext = GlueContext(self.sc)
        self.spark = self.glueContext.spark_session

        # Credenciales DB
        self.db_config = get_secret(SECRET_NAME)

        # Cargar schema desde S3
        self.schema_config = load_json_from_s3(SCHEMA_CONFIG_BUCKET, SCHEMA_CONFIG_KEY)
        self.logger.info("Schema cargado desde S3 correctamente")

        # Cargar paths desde S3
        self.tables_config = load_json_from_s3(PATHS_CONFIG_BUCKET, PATHS_CONFIG_KEY)
        self.logger.info("Paths de tablas cargados desde S3 correctamente")

    def read_from_s3(self, table_name: str) -> DataFrame:
        """
        Lee archivos parquet desde S3 SOLO del día actual.
        Si no encuentra data de hoy, lanza excepción y el job falla.
        """
        base_path = self.tables_config[table_name]["input"]
        self.logger.info(f"Ruta base configurada: {base_path}")
        
        try:
            # Esta función lanzará FileNotFoundError si no hay data de hoy
            parquet_path = find_parquet_files(base_path, logger=self.logger)
            self.logger.info(f"Leyendo {table_name} desde {parquet_path}")
            return self.spark.read.parquet(parquet_path)
        except FileNotFoundError as e:
            # Re-lanzar la excepción para que el job falle
            self.logger.error(f" NO HAY DATA DEL DÍA ACTUAL para {table_name}")
            self.logger.error(f"El job FALLARÁ como se espera")
            raise
        except Exception as e:
            self.logger.error(f"Error inesperado leyendo {table_name}: {e}")
            raise

    def write_to_s3(self, df: DataFrame, table_name: str):
        """
        Escribe el DataFrame en S3 con particiones de fecha.
        Elimina las particiones anteriores antes de escribir la nueva.
        """
        base_path = self.tables_config[table_name]["output"]
        
        # PASO 1: Eliminar particiones antiguas
        self.logger.info(f"Eliminando particiones antiguas de {table_name}...")
        delete_old_partitions(base_path, logger=self.logger)
        
        # PASO 2: Generar ruta de salida con fecha del día actual
        output_path = get_date_partition_path(base_path)
        
        # PASO 3: Escribir el DataFrame (sin columnas de partición)
        self.logger.info(f"Escribiendo {table_name} en {output_path}")
        df.write.mode("overwrite").parquet(output_path)
        
        self.logger.info(f"✓ Escrito {table_name} en {output_path}")

    def write_to_rds(self, df: DataFrame, table_name: str):
        """Escribe en RDS en el esquema especificado."""
        rds_table = get_rds_table_name(table_name)
        
        # Definir el esquema de destino
        schema_name = "auna-dl-qa-pg-rep-pry_toyota"
        full_table_name = f'"{schema_name}".{rds_table}'
        
        jdbc_url = f"jdbc:postgresql://{self.db_config['host']}:{self.db_config['port']}/{self.db_config['database']}?sslmode=require"
        
        self.logger.info(f"Escribiendo en tabla RDS: {full_table_name}")
        
        # Estrategia 1: Con createTableColumnTypes
        try:
            col_types_str = generate_column_types(df)
            self.logger.info(f"Intento 1: Con createTableColumnTypes")
            
            df.write.format("jdbc") \
                .option("url", jdbc_url) \
                .option("dbtable", full_table_name) \
                .option("user", self.db_config["user"]) \
                .option("password", self.db_config["password"]) \
                .option("driver", "org.postgresql.Driver") \
                .mode("overwrite") \
                .option("createTableColumnTypes", col_types_str) \
                .save()
            
            self.logger.info(f"✓ Éxito con createTableColumnTypes: {full_table_name}")
            return
            
        except Exception as e1:
            self.logger.warning(f"Intento 1 falló: {str(e1)[:200]}")
            
            # Estrategia 2: Sin createTableColumnTypes
            try:
                self.logger.info(f"Intento 2: Sin createTableColumnTypes")
                
                df.write.format("jdbc") \
                    .option("url", jdbc_url) \
                    .option("dbtable", full_table_name) \
                    .option("user", self.db_config["user"]) \
                    .option("password", self.db_config["password"]) \
                    .option("driver", "org.postgresql.Driver") \
                    .mode("overwrite") \
                    .save()
                
                self.logger.info(f"✓ Éxito con inferencia automática: {full_table_name}")
                return
                
            except Exception as e2:
                self.logger.warning(f"Intento 2 falló: {str(e2)[:200]}")
                
                # Estrategia 3: Truncar strings largos
                try:
                    self.logger.info(f"Intento 3: Truncando strings a 5000 caracteres")
                    
                    from pyspark.sql.functions import substring, when
                    
                    df_truncated = df
                    for field in df.schema.fields:
                        if isinstance(field.dataType, StringType):
                            df_truncated = df_truncated.withColumn(
                                field.name,
                                when(col(field.name).isNotNull(), 
                                     substring(col(field.name), 1, 5000)
                                ).otherwise(None)
                            )
                    
                    df_truncated.write.format("jdbc") \
                        .option("url", jdbc_url) \
                        .option("dbtable", full_table_name) \
                        .option("user", self.db_config["user"]) \
                        .option("password", self.db_config["password"]) \
                        .option("driver", "org.postgresql.Driver") \
                        .mode("overwrite") \
                        .save()
                    
                    self.logger.info(f"✓ Éxito con truncamiento: {full_table_name}")
                    return
                    
                except Exception as e3:
                    self.logger.error(f"✗ TODOS LOS INTENTOS FALLARON para {full_table_name}")
                    self.logger.error(f"Error 1: {str(e1)[:100]}")
                    self.logger.error(f"Error 2: {str(e2)[:100]}")
                    self.logger.error(f"Error 3: {str(e3)[:100]}")
                    raise Exception(f"No se pudo escribir {full_table_name} después de 3 intentos")

    def validate_rds(self, table_name: str):
        """Valida la escritura en RDS desde el esquema especificado."""
        rds_table = get_rds_table_name(table_name)
        
        # Definir el esquema de destino
        schema_name = "auna-dl-qa-pg-rep-pry_toyota"
        full_table_name = f'"{schema_name}".{rds_table}'
        
        jdbc_url = f"jdbc:postgresql://{self.db_config['host']}:{self.db_config['port']}/{self.db_config['database']}?sslmode=require"
        
        df = self.spark.read.format("jdbc") \
            .option("url", jdbc_url) \
            .option("dbtable", full_table_name) \
            .option("user", self.db_config["user"]) \
            .option("password", self.db_config["password"]) \
            .option("driver", "org.postgresql.Driver") \
            .load()

        count = df.count()
        self.logger.info(f"Validación RDS {full_table_name}: {count} registros")

        return df

    def log_count(self, table_name: str, proceso: str, conteo: int):
        """Inserta un registro de conteo en toyota_control_registros."""
        try:
            rds_table = "toyota_control_registros"
            
            # Usar el esquema correcto también para la tabla de control
            schema_name = "auna-dl-qa-pg-rep-pry_toyota"
            full_table_name = f'"{schema_name}".{rds_table}'
            
            jdbc_url = f"jdbc:postgresql://{self.db_config['host']}:{self.db_config['port']}/{self.db_config['database']}?sslmode=require"

            fuente = self.tables_config.get(table_name, {}).get("input", "S3")
            data = [(datetime.now(), fuente, table_name, proceso, int(conteo))]
            schema = ["fecha_ejecucion", "fuente", "tabla", "proceso", "conteo"]

            df_log = self.spark.createDataFrame(data, schema=schema)
            df_log.write.format("jdbc") \
                .option("url", jdbc_url) \
                .option("dbtable", full_table_name) \
                .option("user", self.db_config["user"]) \
                .option("password", self.db_config["password"]) \
                .option("driver", "org.postgresql.Driver") \
                .mode("append") \
                .save()
            
            self.logger.info(f"Insertado log {table_name} [{proceso}] = {conteo}")
        except Exception as e:
            self.logger.error(f"Error insertando log_count para {table_name}: {e}")

    def process_table(self, table_name: str):
        """
        Procesa una tabla completa: lee, transforma y escribe.
        Si no hay data del día actual, el job falla inmediatamente.
        """
        try:
            # 1. Leer desde S3 (falla si no hay data de hoy)
            self.logger.info(f"=== PASO 1: Leer desde S3 {table_name} ===")
            df = self.read_from_s3(table_name)
            
            self.logger.info(f"Schema inicial:")
            df.printSchema()
            
            # 2. Convertir JSON strings a columnas (datos de DynamoDB)
            self.logger.info(f"=== PASO 2: Convertir JSON strings a columnas ===")
            df = convert_json_strings_to_columns(df, self.spark, logger=self.logger)
            
            # 3. Aplanar estructuras anidadas
            self.logger.info(f"=== PASO 3: Aplanar estructuras anidadas ===")
            df = flatten_all_structs(df, logger=self.logger)
            
            # 4. Sanitizar nombres de columnas
            self.logger.info(f"=== PASO 4: Sanitizar nombres de columnas ===")
            df = df.toDF(*[sanitize_identifier(c) for c in df.columns])
            
            self.logger.info(f"Schema después de transformaciones:")
            df.printSchema()
            
            # 5. Contar registros iniciales
            self.logger.info(f"=== PASO 5: Contar registros ===")
            input_count = df.count()
            self.logger.info(f"Total de registros: {input_count}")
            self.log_count(table_name, "input", input_count)
            
            # 6. Casteo completo con manejo de INTEGER/BIGINT y DATE/TIMESTAMP
            self.logger.info(f"=== PASO 6: Casteo completo según schema ===")

            table_schema = self.schema_config.get(table_name, {})
            if table_schema:
                # Aplicar cast completo
                df = cast_dataframe_complete(df, table_schema, logger=self.logger)
                
                # Mostrar schema final
                self.logger.info(f"Schema final después del cast completo:")
                df.printSchema()
            else:
                self.logger.warning("No se encontró schema para la tabla, saltando cast")

            # 7. Guardar en S3 (elimina particiones antiguas y escribe la nueva)
            self.logger.info(f"=== PASO 7: Guardar en S3 ===")
            self.write_to_s3(df, table_name)
            self.log_count(table_name, "write_s3", df.count())
            
            # 8. Guardar en RDS
            self.logger.info(f"=== PASO 8: Guardar en RDS ===")
            self.write_to_rds(df, table_name)

            # 9. Validar RDS
            self.logger.info(f"=== PASO 9: Validar RDS ===")
            df_rds = self.validate_rds(table_name)
            output_count = df_rds.count()
            self.log_count(table_name, "output", output_count)

            # 10. Verificar mismatch
            if input_count != output_count:
                diff = abs(input_count - output_count)
                self.logger.warning(f"[MISMATCH] {table_name} input={input_count} output={output_count}")
                self.log_count(table_name, "mismatch", diff)
                return False

            self.logger.info(f"✓ Tabla {table_name} procesada exitosamente")
            return True
            
        except FileNotFoundError as e:
            # Error esperado: no hay data del día actual
            self.logger.error(f" {table_name}: {str(e)}")
            self.logger.error(f"El job FALLA porque no hay data actualizada de hoy")
            try:
                self.log_count(table_name, "no_data_today", 0)
            except Exception:
                pass
            # Re-lanzar para que el job falle
            raise
        except Exception as e:
            self.logger.error(f" Error procesando tabla {table_name}: {e}")
            import traceback
            self.logger.error(traceback.format_exc())
            try:
                self.log_count(table_name, "error", 0)
            except Exception:
                pass
            return False

    def run(self):
        """
        Ejecuta el pipeline completo para todas las tablas.
        Si alguna tabla no tiene data del día actual, el job falla.
        """
        response = {"correctos": [], "incorrectos": []}
        
        for table_name in self.tables_config.keys():
            self.logger.info(f"\n{'='*80}")
            self.logger.info(f"PROCESANDO TABLA: {table_name}")
            self.logger.info(f"{'='*80}\n")
            
            flag_validation = self.process_table(table_name)
            
            if flag_validation:
                response["correctos"].append(table_name)
            else:
                response["incorrectos"].append(table_name)
        
        self.logger.info(f"\n{'='*80}")
        self.logger.info("PIPELINE COMPLETADO")
        self.logger.info(f"{'='*80}")
        self.logger.info(f"Tablas correctas: {len(response['correctos'])}")
        self.logger.info(f"Tablas incorrectas: {len(response['incorrectos'])}")
        
        if response['incorrectos']:
            self.logger.warning(f"Tablas con errores: {response['incorrectos']}")
        
        self.sc.stop()
        return response

# EJECUCIÓN

if __name__ == "__main__":
    etl = ToyotaGlueETL()
    result = etl.run()
    print(json.dumps(result, indent=2))