"""Ingesta de archivos xlsx: landing -> raw (Parquet particionado) -> stage (día en curso, última corrida).

Recursos (solo se crean con XLSX_LANDING_BUCKET):
  - Lambda xlsx_to_raw: lee el xlsx o csv más reciente de landing/<tabla>/ y escribe Parquet en
    raw/<tabla>/<año>/<mes>/<día>/run_<hora UTC>/. Usa la capa administrada "AWS SDK for pandas" (pyarrow y openpyxl).
  - Lambda de partición y Lambda de copia a stage: el mismo código del flujo analítico (lambdas/resolver_particion y
    lambdas/copiar_a_stage) con otro prefijo y otras tablas.
  - Job de Glue (crea_tablas_xlsx): combina el portal con los xlsx en stage y escribe las tablas analíticas en la misma
    base del Glue Catalog que el job del portal, bajo la ruta de los xlsx (XLSX_ANALYTICS_PREFIX). Usa el rol de Glue
    existente (GLUE_ROLE_NAME) y la misma librería del job del portal.
  - Step Function: carga las tablas en paralelo, elige la partición del día con la corrida más nueva, copia a stage
    (overwrite, sin particiones), ejecuta el job de Glue y avisa por el topic SNS si algo falla. Es el flujo manual
    (entrada {}), para reprocesos.
  - Ingesta automática (xlsx_auto): cada archivo que llega a landing dispara su propio procesamiento y, con las tres
    tablas del día en stage, el job. El estado del día se lleva en DynamoDB.
Las tablas y sus hojas salen de config/xlsx_tables.csv. Los buckets y la landing ya existen: este stack no los crea.
"""

from __future__ import annotations

from pathlib import Path

from aws_cdk import Duration, RemovalPolicy, Size, Tags
from aws_cdk import aws_glue as glue
from aws_cdk import aws_iam as iam
from aws_cdk import aws_lambda as lambda_
from aws_cdk import aws_logs as logs
from aws_cdk import aws_s3_assets as s3_assets
from aws_cdk import aws_sns as sns
from aws_cdk import aws_stepfunctions as sfn
from aws_cdk import aws_stepfunctions_tasks as tasks
from constructs import Construct

from .analytics_stack import RETENCIONES
from .settings import Settings

RAIZ = Path(__file__).resolve().parent.parent
CARPETA_XLSX = RAIZ / "lambdas" / "xlsx_a_raw"
CARPETA_RESOLVER = RAIZ / "lambdas" / "resolver_particion"
CARPETA_COPIADOR = RAIZ / "lambdas" / "copiar_a_stage"
CARPETA_JOB = RAIZ / "glue_jobs" / "xlsx_analytics"
CARPETA_LIBRERIA = RAIZ / "glue_jobs" / "analytics" / "lib"  # la misma librería que usa el job del portal
DICCIONARIO_MOTIVOS = RAIZ / "config" / "diccionario_motivos.csv"
EXCLUIR = ["**/__pycache__", "**/__pycache__/**", "**/*.pyc"]
PLANTILLA_RUTA = "{tabla}/{p0}/{p1}/{p2}/{p3}/"
# Capa administrada por el equipo de AWS SDK for pandas (awswrangler 3.18.0): trae pyarrow 24 y openpyxl 3.1.5.
# Versión verificada para Python 3.13 x86_64 en us-east-1 (https://aws-sdk-pandas.readthedocs.io/en/stable/layers.html).
CUENTA_CAPAS_SDK_PANDAS = "336392948345"
CAPA_SDK_PANDAS = "AWSSDKPandas-Python313:17"


def _etiquetar(recurso: Construct, nombre: str, descripcion: str) -> None:
    Tags.of(recurso).add("name", nombre)
    Tags.of(recurso).add("description", descripcion)


class XlsxFlow(Construct):
    def __init__(self, scope: Construct, construct_id: str, *, settings: Settings, topic: sns.ITopic, stack) -> None:
        super().__init__(scope, construct_id)
        cfg = settings
        assert cfg.xlsx_landing_bucket, "XlsxFlow requiere XLSX_LANDING_BUCKET"
        self._cfg = cfg
        self._stack = stack
        # Igual que la base y el topic del stack: en producción los logs se conservan si se borra el stack.
        self._politica_borrado = RemovalPolicy.RETAIN if cfg.es_produccion else RemovalPolicy.DESTROY
        self.tablas = [t for t, _, _ in cfg.xlsx_tablas]
        self.cargador = self._lambda_cargador()
        self.resolver = self._lambda_resolver()
        self.copiador = self._lambda_copiador()
        self.job = self._job_glue()
        self.flujo = self._flujo(topic)
        # Ingesta automática: cada archivo que llega a landing se procesa solo (ver xlsx_auto).
        from .xlsx_auto import XlsxAuto

        self.automatica = XlsxAuto(self, "Automatica", flujo=self, topic=topic)
        for recurso, nombre, descripcion in (
            (self.cargador, cfg.nombre_lambda_xlsx, "Lambda que convierte los xlsx de landing a Parquet en raw"),
            (self.cargador.role, cfg.nombre_rol_lambda_xlsx, "Rol del Lambda que convierte los xlsx de landing a Parquet en raw"),
            (self.resolver, cfg.nombre_lambda_xlsx_resolver, "Lambda que elige la partición más reciente de las tablas xlsx en raw"),
            (self.resolver.role, cfg.nombre_rol_lambda_xlsx_resolver, "Rol del Lambda que elige la partición de las tablas xlsx"),
            (self.copiador, cfg.nombre_lambda_xlsx_stage, "Lambda que copia las tablas xlsx de raw a stage con overwrite"),
            (self.copiador.role, cfg.nombre_rol_lambda_xlsx_stage, "Rol del Lambda que copia las tablas xlsx de raw a stage"),
            (self.job, cfg.nombre_job_xlsx, "Job de Glue que combina el portal con los xlsx y escribe las tablas analíticas"),
            (self.flujo, cfg.nombre_flujo_xlsx, "Step Function que ingiere los xlsx de landing a raw y stage y arma las tablas analíticas"),
            (self.flujo.role, cfg.nombre_rol_flujo_xlsx, "Rol de ejecución de la Step Function de ingesta de xlsx"),
        ):
            _etiquetar(recurso, nombre, descripcion)

    # ------------------------------------------------------------------ utilidades
    @staticmethod
    def _etiquetar_recurso(recurso: Construct, nombre: str, descripcion: str) -> None:
        _etiquetar(recurso, nombre, descripcion)

    def _arn_bucket(self, bucket: str) -> str:
        return f"arn:{self._stack.partition}:s3:::{bucket}"

    @staticmethod
    def _objetos(arn: str, prefijo: str) -> str:
        return f"{arn}/{prefijo}/*" if prefijo else f"{arn}/*"

    @staticmethod
    def _listar(arn: str, prefijo: str) -> iam.PolicyStatement:
        return iam.PolicyStatement(
            actions=["s3:ListBucket"],
            resources=[arn],
            conditions={"StringLike": {"s3:prefix": [f"{prefijo}/*"]}} if prefijo else None,
        )

    def _via_s3(self, arn: str) -> dict:
        """Condición de KMS: solo a través de S3 y solo para objetos del bucket indicado."""
        return {
            "StringEquals": {"kms:ViaService": f"s3.{self._stack.region}.amazonaws.com"},
            "StringLike": {"kms:EncryptionContext:aws:s3:arn": [arn, f"{arn}/*"]},
        }

    def _rol_lambda(self, id_rol: str, nombre: str) -> iam.Role:
        return iam.Role(
            self,
            id_rol,
            role_name=nombre,
            assumed_by=iam.ServicePrincipal("lambda.amazonaws.com"),
            managed_policies=[iam.ManagedPolicy.from_aws_managed_policy_name("service-role/AWSLambdaBasicExecutionRole")],
        )

    def _grupo_logs(self, id_logs: str, nombre_lambda: str, descripcion: str) -> logs.LogGroup:
        grupo = logs.LogGroup(
            self,
            id_logs,
            log_group_name=f"/aws/lambda/{nombre_lambda}",
            retention=RETENCIONES[self._cfg.log_retention_days],
            removal_policy=self._politica_borrado,
        )
        _etiquetar(grupo, f"/aws/lambda/{nombre_lambda}", descripcion)
        return grupo

    # ------------------------------------------------------------------ lambdas
    def _lambda_cargador(self) -> lambda_.Function:
        cfg = self._cfg
        landing = self._arn_bucket(str(cfg.xlsx_landing_bucket))
        raw = self._arn_bucket(cfg.raw_bucket)
        rol = self._rol_lambda("RolCargadorXlsx", cfg.nombre_rol_lambda_xlsx)
        rol.add_to_policy(self._listar(landing, cfg.xlsx_landing_prefix))
        rol.add_to_policy(iam.PolicyStatement(actions=["s3:GetObject"], resources=[self._objetos(landing, cfg.xlsx_landing_prefix)]))
        rol.add_to_policy(iam.PolicyStatement(actions=["s3:PutObject"], resources=[self._objetos(raw, cfg.xlsx_raw_prefix)]))
        rol.add_to_policy(iam.PolicyStatement(actions=["kms:Decrypt"], resources=["*"], conditions=self._via_s3(landing)))
        rol.add_to_policy(
            iam.PolicyStatement(actions=["kms:Decrypt", "kms:GenerateDataKey"], resources=["*"], conditions=self._via_s3(raw))
        )
        grupo = self._grupo_logs("LogsCargadorXlsx", cfg.nombre_lambda_xlsx, "Logs del Lambda que convierte los xlsx de landing a Parquet en raw")
        capa = lambda_.LayerVersion.from_layer_version_arn(
            self,
            "CapaSdkPandas",
            f"arn:{self._stack.partition}:lambda:{self._stack.region}:{CUENTA_CAPAS_SDK_PANDAS}:layer:{CAPA_SDK_PANDAS}",
        )
        return lambda_.Function(
            self,
            "CargadorXlsx",
            function_name=cfg.nombre_lambda_xlsx,
            description="Convierte el xlsx o csv más reciente de landing a Parquet en raw (año/mes/día/corrida UTC).",
            runtime=lambda_.Runtime.PYTHON_3_13,
            architecture=lambda_.Architecture.X86_64,
            handler="handler.handler",
            code=lambda_.Code.from_asset(str(CARPETA_XLSX), exclude=EXCLUIR),
            layers=[capa],
            role=rol,
            # Los xlsx pesan hasta ~55 MB y openpyxl los lee en memoria: más memoria también da más CPU.
            timeout=Duration.minutes(15),
            memory_size=4096,
            ephemeral_storage_size=Size.mebibytes(2048),
            log_group=grupo,
            environment={
                "LANDING_BUCKET": str(cfg.xlsx_landing_bucket),
                "LANDING_PREFIX": cfg.xlsx_landing_prefix,
                "RAW_BUCKET": cfg.raw_bucket,
                "RAW_PREFIX": cfg.xlsx_raw_prefix,
            },
        )

    def _lambda_resolver(self) -> lambda_.Function:
        cfg = self._cfg
        rol = self._rol_lambda("RolResolverXlsx", cfg.nombre_rol_lambda_xlsx_resolver)
        rol.add_to_policy(self._listar(self._arn_bucket(cfg.raw_bucket), cfg.xlsx_raw_prefix))
        grupo = self._grupo_logs("LogsResolverXlsx", cfg.nombre_lambda_xlsx_resolver, "Logs del Lambda que elige la partición de las tablas xlsx")
        return lambda_.Function(
            self,
            "ResolverXlsx",
            function_name=cfg.nombre_lambda_xlsx_resolver,
            description="Elige la partición del día (UTC) con la corrida más nueva de las tablas xlsx en raw.",
            runtime=lambda_.Runtime.PYTHON_3_13,
            handler="handler.handler",
            code=lambda_.Code.from_asset(str(CARPETA_RESOLVER), exclude=EXCLUIR),
            role=rol,
            timeout=Duration.minutes(2),
            memory_size=256,
            log_group=grupo,
            environment={
                "SOURCE_BUCKET": cfg.raw_bucket,
                "SOURCE_PREFIX": cfg.xlsx_raw_prefix,
                "SOURCE_PATH_TEMPLATE": PLANTILLA_RUTA,
                "SOURCE_REQUIRED_TABLES": ",".join(self.tablas),
            },
        )

    def _lambda_copiador(self) -> lambda_.Function:
        cfg = self._cfg
        raw = self._arn_bucket(cfg.raw_bucket)
        stage = self._arn_bucket(str(cfg.stage_bucket))
        rol = self._rol_lambda("RolCopiadorXlsx", cfg.nombre_rol_lambda_xlsx_stage)
        rol.add_to_policy(self._listar(raw, cfg.xlsx_raw_prefix))
        rol.add_to_policy(iam.PolicyStatement(actions=["s3:GetObject"], resources=[self._objetos(raw, cfg.xlsx_raw_prefix)]))
        rol.add_to_policy(self._listar(stage, cfg.xlsx_stage_prefix))
        rol.add_to_policy(
            iam.PolicyStatement(actions=["s3:PutObject", "s3:DeleteObject"], resources=[self._objetos(stage, cfg.xlsx_stage_prefix)])
        )
        rol.add_to_policy(iam.PolicyStatement(actions=["kms:Decrypt"], resources=["*"], conditions=self._via_s3(raw)))
        rol.add_to_policy(
            iam.PolicyStatement(actions=["kms:Decrypt", "kms:GenerateDataKey"], resources=["*"], conditions=self._via_s3(stage))
        )
        grupo = self._grupo_logs("LogsCopiadorXlsx", cfg.nombre_lambda_xlsx_stage, "Logs del Lambda que copia las tablas xlsx de raw a stage")
        return lambda_.Function(
            self,
            "CopiadorXlsx",
            function_name=cfg.nombre_lambda_xlsx_stage,
            description="Copia las tablas xlsx del día de raw a stage (sin particiones) y borra de stage la carga anterior.",
            runtime=lambda_.Runtime.PYTHON_3_13,
            handler="handler.handler",
            code=lambda_.Code.from_asset(str(CARPETA_COPIADOR), exclude=EXCLUIR),
            role=rol,
            timeout=Duration.minutes(5),
            memory_size=512,
            log_group=grupo,
            environment={
                "RAW_BUCKET": cfg.raw_bucket,
                "RAW_PREFIX": cfg.xlsx_raw_prefix,
                "RAW_PATH_TEMPLATE": PLANTILLA_RUTA,
                "STAGE_BUCKET": str(cfg.stage_bucket),
                "STAGE_PREFIX": cfg.xlsx_stage_prefix,
                "SOURCE_REQUIRED_TABLES": ",".join(self.tablas),
            },
        )

    # ------------------------------------------------------------------ job de Glue
    def _job_glue(self) -> glue.CfnJob:
        """Job que arma las tablas analíticas con el portal y los xlsx. Usa el rol de Glue existente del stack."""
        cfg = self._cfg
        script = s3_assets.Asset(self, "ScriptJobXlsx", path=str(CARPETA_JOB / "job_xlsx_analytics.py"))
        libreria = s3_assets.Asset(
            self,
            "LibreriaJobXlsx",
            path=str(CARPETA_LIBRERIA),
            exclude=["**/__pycache__", "**/__pycache__/**", "**/*.pyc"],
        )
        diccionario = s3_assets.Asset(self, "DiccionarioMotivos", path=str(DICCIONARIO_MOTIVOS))
        job = glue.CfnJob(
            self,
            "JobXlsx",
            name=cfg.nombre_job_xlsx,
            description="Combina el portal de devoluciones con los xlsx cargados a mano y escribe las tablas analiticas (overwrite completo).",
            role=self._stack.rol_job.role_arn,
            command=glue.CfnJob.JobCommandProperty(name="glueetl", python_version="3", script_location=script.s3_object_url),
            glue_version=cfg.glue_version,
            worker_type=cfg.glue_worker_type,
            number_of_workers=cfg.glue_num_workers,
            execution_class=cfg.glue_execution_class,
            timeout=cfg.glue_timeout_min,
            max_retries=cfg.glue_max_retries,
            execution_property=glue.CfnJob.ExecutionPropertyProperty(max_concurrent_runs=1),
            default_arguments={
                "--job-language": "python",
                "--extra-py-files": libreria.s3_object_url,
                "--enable-glue-datacatalog": "true",
                "--enable-continuous-cloudwatch-log": "true",
                "--enable-metrics": "true",
                "--source_root": cfg.stage_root,
                "--xlsx_root": cfg.xlsx_stage_root,
                "--analytics_database": cfg.analytics_database,
                "--analytics_path": cfg.xlsx_analytics_path,
                "--diccionario_motivos": diccionario.s3_object_url,
                "--sap_database": cfg.sap_hist_database,
                "--sap_table": cfg.sap_hist_table,
                "--fecha_desde": cfg.portal_fecha_desde.isoformat(),
                # --fecha_corte la entrega la Step Function; no tiene valor por defecto.
                **self._argumentos_encuentros(),
            },
        )
        # La base del Glue Catalog la crea el stack del portal: el job espera a que exista.
        job.node.add_dependency(self._stack.base)
        return job

    def _argumentos_encuentros(self) -> dict:
        """Parámetros de fact_encuentros_devo. Sin ENCUENTROS_BWT_DATABASE no se agrega ninguno y el job omite la tabla."""
        cfg = self._cfg
        if not cfg.encuentros_activo:
            return {}
        return {
            "--encuentros_bwt_database": cfg.encuentros_bwt_database,
            "--encuentros_bwt_table": cfg.encuentros_bwt_table,
            "--encuentros_his_database": cfg.encuentros_his_database,
            "--encuentros_tipo_episodio_table": cfg.encuentros_tipo_episodio_table,
            "--encuentros_mecanismo_table": cfg.encuentros_mecanismo_table,
            "--sap_bill_table": cfg.sap_bill_table,
        }

    # ------------------------------------------------------------------ flujo
    def _flujo(self, topic: sns.ITopic) -> sfn.StateMachine:
        cfg = self._cfg
        lista = sfn.Pass(
            self,
            "TablasXlsx",
            comment="Tablas, hojas y formatos de config/xlsx_tables.csv.",
            result=sfn.Result.from_array([{"table": t, "sheet": h, "format": f} for t, h, f in cfg.xlsx_tablas]),
            result_path="$.tables",
        )
        cargar_una = tasks.LambdaInvoke(
            self,
            "CargarXlsxARaw",
            comment="Convierte el xlsx o csv de una tabla a Parquet en raw.",
            lambda_function=self.cargador,
            payload_response_only=True,
        )
        cargar_todas = sfn.Map(
            self,
            "CargarTablas",
            comment="Una carga por tabla, en paralelo. Todas usan la misma partición (inicio de la ejecución).",
            items_path="$.tables",
            item_selector={
                "table.$": "$$.Map.Item.Value.table",
                "sheet.$": "$$.Map.Item.Value.sheet",
                "format.$": "$$.Map.Item.Value.format",
                "started_at.$": "$$.Execution.StartTime",
            },
            max_concurrency=len(cfg.xlsx_tablas),
            result_path="$.loaded",
        )
        cargar_todas.item_processor(cargar_una)
        fijar_dia = sfn.Pass(
            self,
            "FijarDia",
            comment="Año, mes y día de la carga: el resolver elige la corrida más nueva de ese día.",
            parameters={
                "partition_0.$": "$.loaded[0].partition_0",
                "partition_1.$": "$.loaded[0].partition_1",
                "partition_2.$": "$.loaded[0].partition_2",
            },
            result_path="$.dia",
        )
        resolver = tasks.LambdaInvoke(
            self,
            "ResolverParticionXlsx",
            comment="Elige la corrida más nueva del día para cada tabla.",
            lambda_function=self.resolver,
            input_path="$.dia",
            payload_response_only=True,
            result_path="$.resolved",
        )
        copiar = tasks.LambdaInvoke(
            self,
            "CopiarXlsxAStage",
            comment="Copia la partición elegida de raw a stage (overwrite, sin particiones).",
            lambda_function=self.copiador,
            input_path="$.resolved",
            payload_response_only=True,
            result_path="$.copy",
        )
        ejecutar_job = tasks.GlueStartJobRun(
            self,
            "EjecutarJobXlsx",
            comment="Arma las tablas analíticas con el portal y los xlsx ya copiados a stage.",
            glue_job_name=cfg.nombre_job_xlsx,
            integration_pattern=sfn.IntegrationPattern.RUN_JOB,
            arguments=sfn.TaskInput.from_object(
                {
                    # Fecha de corte = día de los xlsx copiados a stage (AAAA-MM-DD).
                    "--fecha_corte": sfn.JsonPath.format(
                        "{}-{}-{}",
                        sfn.JsonPath.string_at("$.resolved.partition_0"),
                        sfn.JsonPath.string_at("$.resolved.partition_1"),
                        sfn.JsonPath.string_at("$.resolved.partition_2"),
                    ),
                }
            ),
            result_path="$.glue",
        )
        ejecutar_job.node.add_dependency(self.job)
        notificar = tasks.SnsPublish(
            self,
            "NotificarErrorXlsx",
            topic=topic,
            subject=f"[{cfg.env}] Error en ingesta de xlsx devoluciones",
            message=sfn.TaskInput.from_text(
                sfn.JsonPath.format(
                    "Falló el flujo {}. Ejecución: {}. Error: {}. Causa: {}",
                    sfn.JsonPath.string_at("$$.StateMachine.Name"),
                    sfn.JsonPath.string_at("$$.Execution.Id"),
                    sfn.JsonPath.string_at("$.error.Error"),
                    sfn.JsonPath.string_at("$.error.Cause"),
                )
            ),
            result_path=sfn.JsonPath.DISCARD,
        )
        fallo = sfn.Fail(self, "IngestaXlsxFallida", error="XlsxIngestFailed", cause="La ingesta de xlsx falló. Ver el aviso de SNS.")
        notificar.next(fallo)
        for paso in (cargar_todas, resolver, copiar, ejecutar_job):
            paso.add_catch(notificar, result_path="$.error")

        grupo_logs = logs.LogGroup(
            self,
            "LogsFlujoXlsx",
            log_group_name=cfg.nombre_grupo_logs_flujo_xlsx,
            retention=RETENCIONES[cfg.log_retention_days],
            removal_policy=self._politica_borrado,
        )
        _etiquetar(grupo_logs, cfg.nombre_grupo_logs_flujo_xlsx, "Logs de errores de la Step Function de ingesta de xlsx")
        nombre = cfg.nombre_flujo_xlsx
        rol = iam.Role(
            self,
            "RolFlujoXlsx",
            role_name=cfg.nombre_rol_flujo_xlsx,
            assumed_by=iam.PrincipalWithConditions(
                iam.ServicePrincipal("states.amazonaws.com"),
                {
                    "StringEquals": {"aws:SourceAccount": self._stack.account},
                    "ArnLike": {
                        "aws:SourceArn": f"arn:{self._stack.partition}:states:{self._stack.region}:{self._stack.account}:stateMachine:{nombre}"
                    },
                },
            ),
        )
        return sfn.StateMachine(
            self,
            "FlujoXlsx",
            state_machine_name=nombre,
            role=rol,
            definition_body=sfn.DefinitionBody.from_chainable(
                lista.next(cargar_todas)
                .next(fijar_dia)
                .next(resolver)
                .next(copiar)
                .next(ejecutar_job)
                .next(sfn.Succeed(self, "IngestaXlsxTerminada"))
            ),
            timeout=Duration.minutes(cfg.glue_timeout_min + 30),
            logs=sfn.LogOptions(destination=grupo_logs, level=sfn.LogLevel.ERROR, include_execution_data=False),
        )
