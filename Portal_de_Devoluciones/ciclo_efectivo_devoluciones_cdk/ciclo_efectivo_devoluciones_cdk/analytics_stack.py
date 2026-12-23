"""Stack de la capa analítica del Portal de devoluciones.

Recursos:
  - Base de datos del Glue Catalog para las tablas analíticas.
  - Job de Glue (PySpark) que construye las 15 tablas y las escribe en el bucket de analytics (ya existente).
  - El job usa un rol IAM existente (GLUE_ROLE_NAME); este stack no crea ni modifica roles del job.
  - Lambda que resuelve la partición del día (UTC) de las tablas de origen (S3) antes del job.
  - Lambda que copia las tablas de raw a stage (sin particiones, con overwrite). El job lee de stage.
  - Step Function: resuelve la partición, avisa por SNS si alguna tabla está atrasada, copia a stage y ejecuta el job.
  - Topic SNS para alertas de error.
  - Permisos de Lake Formation (opcionales, USE_LAKE_FORMATION=true).

Todos los nombres salen de Settings (.env). El bucket de analytics no lo crea este stack.
"""

from __future__ import annotations

from pathlib import Path

from aws_cdk import CfnOutput, CliCredentialsStackSynthesizer, Duration, RemovalPolicy, Stack, Tags
from aws_cdk import aws_events as events
from aws_cdk import aws_events_targets as targets
from aws_cdk import aws_glue as glue
from aws_cdk import aws_iam as iam
from aws_cdk import aws_lambda as lambda_
from aws_cdk import aws_lakeformation as lakeformation
from aws_cdk import aws_logs as logs
from aws_cdk import aws_s3_assets as s3_assets
from aws_cdk import aws_sns as sns
from aws_cdk import aws_sns_subscriptions as subs
from aws_cdk import aws_stepfunctions as sfn
from aws_cdk import aws_stepfunctions_tasks as tasks
from constructs import Construct

from .schedule import cargar_programaciones
from .settings import Settings

CARPETA_JOB = Path(__file__).resolve().parent.parent / "glue_jobs" / "analytics"
CARPETA_LAMBDA = Path(__file__).resolve().parent.parent / "lambdas" / "resolver_particion"
CARPETA_LAMBDA_STAGE = Path(__file__).resolve().parent.parent / "lambdas" / "copiar_a_stage"

RETENCIONES = {
    1: logs.RetentionDays.ONE_DAY, 3: logs.RetentionDays.THREE_DAYS, 5: logs.RetentionDays.FIVE_DAYS,
    7: logs.RetentionDays.ONE_WEEK, 14: logs.RetentionDays.TWO_WEEKS, 30: logs.RetentionDays.ONE_MONTH,
    60: logs.RetentionDays.TWO_MONTHS, 90: logs.RetentionDays.THREE_MONTHS, 120: logs.RetentionDays.FOUR_MONTHS,
    150: logs.RetentionDays.FIVE_MONTHS, 180: logs.RetentionDays.SIX_MONTHS, 365: logs.RetentionDays.ONE_YEAR,
    400: logs.RetentionDays.THIRTEEN_MONTHS, 545: logs.RetentionDays.EIGHTEEN_MONTHS,
    731: logs.RetentionDays.TWO_YEARS, 1827: logs.RetentionDays.FIVE_YEARS, 3653: logs.RetentionDays.TEN_YEARS,
}


class AnalyticsStack(Stack):
    def __init__(
        self, scope: Construct, construct_id: str, *, settings: Settings, programaciones=None, **kwargs
    ) -> None:
        # Los assets van al bucket de artefactos del ambiente y el despliegue usa las credenciales de la CLI:
        # no se usa el bucket ni los roles del bootstrap de CDK.
        kwargs.setdefault(
            "synthesizer",
            CliCredentialsStackSynthesizer(
                file_assets_bucket_name=settings.assets_bucket, bucket_prefix=settings.assets_prefix
            ),
        )
        super().__init__(scope, construct_id, **kwargs)
        cfg = settings
        politica_borrado = RemovalPolicy.RETAIN if cfg.es_produccion else RemovalPolicy.DESTROY
        nombre_job = cfg.nombre_job
        nombre_flujo = cfg.nombre_flujo

        # ---------------- Alertas ----------------
        self.topic = sns.Topic(
            self,
            "TopicAlertas",
            topic_name=cfg.sns_topic_name,
            display_name="Alertas capa analitica devoluciones",
            enforce_ssl=True,
        )
        self.topic.apply_removal_policy(politica_borrado)
        for correo in cfg.alert_emails:
            self.topic.add_subscription(subs.EmailSubscription(correo))

        # ---------------- Catálogo ----------------
        # Sin LocationUri: con Lake Formation activo, definirla exige DATA_LOCATION_ACCESS a quien crea la base.
        # Cada tabla se escribe con su ruta explícita, así que el job no la necesita.
        self.base = glue.CfnDatabase(
            self,
            "BaseAnalytics",
            catalog_id=self.account,
            database_input=glue.CfnDatabase.DatabaseInputProperty(
                name=cfg.analytics_database,
                description=f"Capa analitica del Portal de devoluciones ({cfg.env}). Tablas escritas por {nombre_job}.",
            ),
        )
        self.base.apply_removal_policy(politica_borrado)

        # ---------------- Código del job ----------------
        script = s3_assets.Asset(self, "ScriptJob", path=str(CARPETA_JOB / "job_analytics.py"))
        libreria = s3_assets.Asset(
            self,
            "LibreriaJob",
            path=str(CARPETA_JOB / "lib"),
            exclude=["**/__pycache__", "**/__pycache__/**", "**/*.pyc"],
        )

        # ---------------- Rol del job (existente, no lo crea este stack) ----------------
        # Inmutable: CDK no le adjunta políticas. Sus permisos los administra el equipo dueño del rol.
        self.rol_job = iam.Role.from_role_arn(
            self,
            "RolJob",
            f"arn:{self.partition}:iam::{self.account}:role/{cfg.glue_role_name}",
            mutable=False,
        )

        # ---------------- Job de Glue ----------------
        self.job = glue.CfnJob(
            self,
            "JobAnalytics",
            name=nombre_job,
            description="Construye las tablas de la capa analitica del Portal de devoluciones (overwrite completo).",
            role=self.rol_job.role_arn,
            command=glue.CfnJob.JobCommandProperty(
                name="glueetl", python_version="3", script_location=script.s3_object_url
            ),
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
                # El job lee siempre de stage (sin particiones); el Lambda de copia lo deja actualizado antes.
                "--source_root": cfg.stage_root,
                "--analytics_database": cfg.analytics_database,
                "--analytics_path": cfg.analytics_path,
                # Primer día de cartas del portal que entra a la capa (el portal pasó a producción el 2026-08-10).
                "--fecha_desde": cfg.portal_fecha_desde.isoformat(),
                # --fecha_corte (AAAA-MM-DD) la entrega la Step Function; no tiene valor por defecto.
            },
        )
        self.job.node.add_dependency(self.base)

        # ---------------- Lambda que resuelve la partición más reciente ----------------
        self.resolver = self._lambda_resolver(cfg, politica_borrado)
        self.copiador = self._lambda_copiador(cfg, politica_borrado)

        # ---------------- Lake Formation (opcional) ----------------
        if cfg.use_lake_formation:
            self._permisos_lake_formation(cfg)

        # ---------------- Step Function a demanda ----------------
        self.flujo = self._flujo(cfg, nombre_job, nombre_flujo, politica_borrado)
        self.flujo.node.add_dependency(self.job)
        # ---------------- Disparo programado (config/programmer.csv) ----------------
        self.reglas = self._programar(
            cfg, nombre_flujo, cargar_programaciones(cfg.env) if programaciones is None else programaciones
        )
        # ---------------- Tags por recurso (los comunes se aplican en app.py) ----------------
        # El rol del job es existente e inmutable: sus tags no se tocan desde este stack.
        self._etiquetar(self.topic, cfg.sns_topic_name, "Topic SNS de alertas de error de la capa analítica de devoluciones")
        self._etiquetar(self.job, nombre_job, "Job de Glue que construye las tablas analíticas de devoluciones")
        self._etiquetar(self.resolver, cfg.nombre_lambda, "Lambda que elige la partición más reciente de las tablas de origen de devoluciones")
        self._etiquetar(
            self.resolver.role, cfg.nombre_rol_lambda, "Rol del Lambda que elige la partición más reciente de las tablas de origen"
        )
        self._etiquetar(self.copiador, cfg.nombre_lambda_stage, "Lambda que copia las tablas de raw a stage con overwrite")
        self._etiquetar(self.copiador.role, cfg.nombre_rol_lambda_stage, "Rol del Lambda que copia las tablas de raw a stage")
        self._etiquetar(self.flujo, nombre_flujo, "Step Function que ejecuta a demanda el job analítico de devoluciones")
        self._etiquetar(
            self.flujo.role, cfg.nombre_rol_flujo, "Rol de ejecución de la Step Function del job analítico de devoluciones"
        )

        # ---------------- Ingesta de xlsx (opcional, solo QA) ----------------
        self.xlsx = None
        if cfg.xlsx_activo:
            from .xlsx_flow import XlsxFlow  # import local: xlsx_flow importa RETENCIONES de este módulo

            self.xlsx = XlsxFlow(self, "IngestaXlsx", settings=cfg, topic=self.topic, stack=self)
            CfnOutput(self, "ArnFlujoXlsx", value=self.xlsx.flujo.state_machine_arn)
            CfnOutput(self, "RutaLandingXlsx", value=f"s3://{cfg.xlsx_landing_bucket}/{cfg.xlsx_landing_prefix}/")
            CfnOutput(self, "RutaRawXlsx", value=f"s3://{cfg.raw_bucket}/{cfg.xlsx_raw_prefix}/")
            CfnOutput(self, "RutaStageXlsx", value=f"s3://{cfg.stage_bucket}/{cfg.xlsx_stage_prefix}/")
            CfnOutput(self, "NombreJobXlsx", value=cfg.nombre_job_xlsx)
            CfnOutput(self, "RutaAnalyticsXlsx", value=cfg.xlsx_analytics_path)

        # ---------------- Salidas ----------------
        CfnOutput(self, "NombreJob", value=nombre_job)
        CfnOutput(self, "ArnFlujo", value=self.flujo.state_machine_arn)
        CfnOutput(self, "NombreLambdaResolver", value=self.resolver.function_name)
        CfnOutput(self, "NombreLambdaCopiaStage", value=self.copiador.function_name)
        CfnOutput(self, "RutaStage", value=cfg.stage_root)
        CfnOutput(self, "ArnTopicAlertas", value=self.topic.topic_arn)
        CfnOutput(self, "BaseDatosAnalytics", value=cfg.analytics_database)
        CfnOutput(self, "RutaAnalytics", value=cfg.analytics_path)

    def _lambda_resolver(self, cfg: Settings, politica_borrado: RemovalPolicy) -> lambda_.Function:
        """Lambda que lista las carpetas de las tablas de raw y devuelve la partición del día (o la pedida)."""
        nombre = cfg.nombre_lambda
        rol = iam.Role(
            self,
            "RolResolver",
            role_name=cfg.nombre_rol_lambda,
            assumed_by=iam.ServicePrincipal("lambda.amazonaws.com"),
            managed_policies=[iam.ManagedPolicy.from_aws_managed_policy_name("service-role/AWSLambdaBasicExecutionRole")],
        )
        # Solo puede listar el prefijo del origen: no lee objetos.
        condicion = {"StringLike": {"s3:prefix": [f"{cfg.raw_prefix}/*"]}} if cfg.raw_prefix else None
        rol.add_to_policy(
            iam.PolicyStatement(
                actions=["s3:ListBucket"],
                resources=[f"arn:{self.partition}:s3:::{cfg.raw_bucket}"],
                conditions=condicion,
            )
        )
        grupo_logs = logs.LogGroup(
            self,
            "LogsResolver",
            log_group_name=f"/aws/lambda/{nombre}",
            retention=RETENCIONES[cfg.log_retention_days],
            removal_policy=politica_borrado,
        )
        self._etiquetar(grupo_logs, f"/aws/lambda/{nombre}", "Logs del Lambda que elige la partición más reciente de las tablas de origen")
        funcion = lambda_.Function(
            self,
            "Resolver",
            function_name=nombre,
            description="Elige la partición del día en UTC (última corrida) de las tablas de raw y avisa si alguna está atrasada.",
            runtime=lambda_.Runtime.PYTHON_3_13,
            handler="handler.handler",
            code=lambda_.Code.from_asset(str(CARPETA_LAMBDA), exclude=["**/__pycache__", "**/__pycache__/**", "**/*.pyc"]),
            role=rol,
            timeout=Duration.minutes(2),
            memory_size=256,
            log_group=grupo_logs,
            environment={
                "SOURCE_BUCKET": cfg.raw_bucket,
                "SOURCE_PREFIX": cfg.raw_prefix,
                "SOURCE_PATH_TEMPLATE": cfg.source_path_template,
                "SOURCE_REQUIRED_TABLES": ",".join(cfg.source_required_tables),
            },
        )
        return funcion

    def _lambda_copiador(self, cfg: Settings, politica_borrado: RemovalPolicy) -> lambda_.Function:
        """Lambda que copia las tablas de raw a stage (copia dentro de S3) y borra de stage lo que sobra."""
        nombre = cfg.nombre_lambda_stage
        rol = iam.Role(
            self,
            "RolCopiador",
            role_name=cfg.nombre_rol_lambda_stage,
            assumed_by=iam.ServicePrincipal("lambda.amazonaws.com"),
            managed_policies=[iam.ManagedPolicy.from_aws_managed_policy_name("service-role/AWSLambdaBasicExecutionRole")],
        )
        bucket_raw = f"arn:{self.partition}:s3:::{cfg.raw_bucket}"
        bucket_stage = f"arn:{self.partition}:s3:::{cfg.stage_bucket}"

        def listar(arn: str, prefijo: str) -> iam.PolicyStatement:
            return iam.PolicyStatement(
                actions=["s3:ListBucket"],
                resources=[arn],
                conditions={"StringLike": {"s3:prefix": [f"{prefijo}/*"]}} if prefijo else None,
            )

        def objetos(arn: str, prefijo: str) -> str:
            return f"{arn}/{prefijo}/*" if prefijo else f"{arn}/*"

        rol.add_to_policy(listar(bucket_raw, cfg.raw_prefix))
        rol.add_to_policy(iam.PolicyStatement(actions=["s3:GetObject"], resources=[objetos(bucket_raw, cfg.raw_prefix)]))
        rol.add_to_policy(listar(bucket_stage, cfg.stage_prefix))
        rol.add_to_policy(
            iam.PolicyStatement(
                actions=["s3:PutObject", "s3:DeleteObject"], resources=[objetos(bucket_stage, cfg.stage_prefix)]
            )
        )

        # Los buckets pueden cifrar con una clave KMS propia (prd). Se permite usar cualquier clave, pero solo
        # a través de S3 y solo para objetos de estos buckets (el bucket ARN cubre el caso de S3 Bucket Keys).
        def via_s3(arn: str) -> dict:
            return {
                "StringEquals": {"kms:ViaService": f"s3.{self.region}.amazonaws.com"},
                "StringLike": {"kms:EncryptionContext:aws:s3:arn": [arn, f"{arn}/*"]},
            }

        rol.add_to_policy(iam.PolicyStatement(actions=["kms:Decrypt"], resources=["*"], conditions=via_s3(bucket_raw)))
        rol.add_to_policy(
            iam.PolicyStatement(
                actions=["kms:Decrypt", "kms:GenerateDataKey"], resources=["*"], conditions=via_s3(bucket_stage)
            )
        )
        grupo_logs = logs.LogGroup(
            self,
            "LogsCopiador",
            log_group_name=f"/aws/lambda/{nombre}",
            retention=RETENCIONES[cfg.log_retention_days],
            removal_policy=politica_borrado,
        )
        self._etiquetar(grupo_logs, f"/aws/lambda/{nombre}", "Logs del Lambda que copia las tablas de raw a stage")
        return lambda_.Function(
            self,
            "Copiador",
            function_name=nombre,
            description="Copia las tablas del día de raw a stage (sin particiones) y borra de stage los archivos de la carga anterior.",
            runtime=lambda_.Runtime.PYTHON_3_13,
            handler="handler.handler",
            code=lambda_.Code.from_asset(
                str(CARPETA_LAMBDA_STAGE), exclude=["**/__pycache__", "**/__pycache__/**", "**/*.pyc"]
            ),
            role=rol,
            timeout=Duration.minutes(5),
            memory_size=512,
            log_group=grupo_logs,
            environment={
                "RAW_BUCKET": cfg.raw_bucket,
                "RAW_PREFIX": cfg.raw_prefix,
                "RAW_PATH_TEMPLATE": cfg.source_path_template,
                "STAGE_BUCKET": str(cfg.stage_bucket),
                "STAGE_PREFIX": cfg.stage_prefix,
                "SOURCE_REQUIRED_TABLES": ",".join(cfg.source_required_tables),
            },
        )

    def _programar(self, cfg: Settings, nombre_flujo: str, programaciones) -> list:
        """Una regla de EventBridge por fila del CSV para este ambiente (deshabilitada si STATUS=i). El cron se evalúa en UTC."""
        reglas = []
        rol_eventos = self._rol_eventos(cfg.nombre_rol_eventos, cfg.nombre_regla_base) if programaciones else None
        for p in programaciones:
            # El nombre lleva siempre el sufijo del cron: si cambia el cron, CloudFormation crea la regla nueva antes de borrar la anterior y los nombres no deben chocar.
            nombre_regla = f"{cfg.nombre_regla_base}-{p.sufijo}"
            if len(nombre_regla) > 64:
                raise ValueError(f"Nombre de regla demasiado largo ({len(nombre_regla)} > 64): {nombre_regla}")
            regla = events.Rule(
                self,
                f"Disparo-{p.sufijo}",
                rule_name=nombre_regla,
                description=f"Ejecuta {nombre_flujo}. {p.cron} (UTC).",
                schedule=events.Schedule.expression(p.cron),
                enabled=p.activa,
            )
            regla.add_target(targets.SfnStateMachine(self.flujo, input=events.RuleTargetInput.from_object({}), role=rol_eventos))
            self._etiquetar(regla, nombre_regla, "Disparo programado del flujo analítico de devoluciones")
            reglas.append(regla)
        return reglas
    def _rol_eventos(self, nombre: str, base_reglas: str) -> iam.Role:
        """Rol que EventBridge asume para iniciar la Step Function. El target le agrega states:StartExecution sobre el flujo."""
        rol = iam.Role(
            self,
            "RolEventos",
            role_name=nombre,
            assumed_by=iam.PrincipalWithConditions(
                iam.ServicePrincipal("events.amazonaws.com"),
                {
                    "StringEquals": {"aws:SourceAccount": self.account},
                    "ArnLike": {
                        "aws:SourceArn": f"arn:{self.partition}:events:{self.region}:{self.account}:rule/{base_reglas}*"
                    },
                },
            ),
        )
        self._etiquetar(rol, nombre, "Rol de EventBridge que inicia la Step Function del job analítico de devoluciones")
        return rol
    @staticmethod
    def _etiquetar(recurso: Construct, nombre: str, descripcion: str) -> None:
        """Agrega los tags name y description del recurso."""
        Tags.of(recurso).add("name", nombre)
        Tags.of(recurso).add("description", descripcion)

    # ------------------------------------------------------------------ permisos
    def _permisos_lake_formation(self, cfg: Settings) -> None:
        """Permisos de Lake Formation para el rol del job (lakeformation:GetDataAccess debe estar en el rol). Pendiente validar con el cliente (PENDIENTES.md)."""
        principal = lakeformation.CfnPrincipalPermissions.DataLakePrincipalProperty(
            data_lake_principal_identifier=self.rol_job.role_arn
        )
        sobre_base = lakeformation.CfnPrincipalPermissions(
            self,
            "LfBaseAnalytics",
            principal=principal,
            resource=lakeformation.CfnPrincipalPermissions.ResourceProperty(
                database=lakeformation.CfnPrincipalPermissions.DatabaseResourceProperty(
                    catalog_id=self.account, name=cfg.analytics_database
                )
            ),
            permissions=["CREATE_TABLE", "ALTER", "DROP", "DESCRIBE"],
            permissions_with_grant_option=[],
        )
        sobre_base.node.add_dependency(self.base)
        sobre_tablas = lakeformation.CfnPrincipalPermissions(
            self,
            "LfTablasAnalytics",
            principal=principal,
            resource=lakeformation.CfnPrincipalPermissions.ResourceProperty(
                table=lakeformation.CfnPrincipalPermissions.TableResourceProperty(
                    catalog_id=self.account, database_name=cfg.analytics_database, table_wildcard={}
                )
            ),
            permissions=["ALL"],
            permissions_with_grant_option=[],
        )
        sobre_tablas.node.add_dependency(self.base)
        if cfg.source_mode == "catalog" and cfg.source_database:
            lakeformation.CfnPrincipalPermissions(
                self,
                "LfTablasOrigen",
                principal=principal,
                resource=lakeformation.CfnPrincipalPermissions.ResourceProperty(
                    table=lakeformation.CfnPrincipalPermissions.TableResourceProperty(
                        catalog_id=self.account, database_name=cfg.source_database, table_wildcard={}
                    )
                ),
                permissions=["SELECT", "DESCRIBE"],
                permissions_with_grant_option=[],
            )

    # ------------------------------------------------------------------ flujo
    def _flujo(self, cfg: Settings, nombre_job: str, nombre_flujo: str, politica_borrado: RemovalPolicy) -> sfn.StateMachine:
        resolver = tasks.LambdaInvoke(
            self,
            "ResolverParticion",
            comment="Elige la partición del día (UTC) de las tablas de raw. La entrada de la ejecución puede fijar año, mes, día y corrida.",
            lambda_function=self.resolver,
            # Sin payload: el Lambda recibe la entrada de la ejecución tal cual.
            payload_response_only=True,
            result_path="$.resolved",
        )
        copiar = tasks.LambdaInvoke(
            self,
            "CopiarAStage",
            comment="Copia las tablas de la partición elegida de raw a stage (overwrite, sin particiones).",
            lambda_function=self.copiador,
            # El Lambda recibe solo la salida del resolver (partition_0..3 y table_partitions), sin payload propio.
            input_path="$.resolved",
            payload_response_only=True,
            result_path="$.copy",
        )
        ejecutar_job = tasks.GlueStartJobRun(
            self,
            "EjecutarJobAnalytics",
            glue_job_name=nombre_job,
            integration_pattern=sfn.IntegrationPattern.RUN_JOB,
            arguments=sfn.TaskInput.from_object(
                {
                    # Fecha de corte = día de los datos copiados a stage (AAAA-MM-DD).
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
        notificar = tasks.SnsPublish(
            self,
            "NotificarError",
            topic=self.topic,
            subject=f"[{cfg.env}] Error en capa analitica devoluciones",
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
        fallo = sfn.Fail(self, "FlujoFallido", error="AnalyticsJobFailed", cause="El flujo de la capa analitica falló. Ver el aviso de SNS.")
        notificar.next(fallo)
        resolver.add_catch(notificar, result_path="$.error")
        copiar.add_catch(notificar, result_path="$.error")
        ejecutar_job.add_catch(notificar, result_path="$.error")

        # Aviso (no error): hay tablas cuya última partición es más antigua que la de referencia. La copia y el job siguen igual.
        avisar = tasks.SnsPublish(
            self,
            "NotificarAviso",
            topic=self.topic,
            subject=f"[{cfg.env}] AVISO (no es un error) - tablas sin la particion mas reciente",
            message=sfn.TaskInput.from_text(sfn.JsonPath.string_at("$.resolved.warning_message")),
            result_path=sfn.JsonPath.DISCARD,
        )
        # Si el aviso no se puede publicar, el flujo sigue: no debe impedir la carga.
        avisar.add_catch(copiar, result_path="$.error_aviso")
        avisar.next(copiar)
        copiar.next(ejecutar_job)
        ejecutar_job.next(sfn.Succeed(self, "FlujoTerminado"))
        hay_avisos = sfn.Choice(self, "HayAvisos")
        hay_avisos.when(sfn.Condition.boolean_equals("$.resolved.has_warnings", True), avisar)
        hay_avisos.otherwise(copiar)

        grupo_logs = logs.LogGroup(
            self,
            "LogsFlujo",
            log_group_name=cfg.nombre_grupo_logs_flujo,
            retention=RETENCIONES[cfg.log_retention_days],
            removal_policy=politica_borrado,
        )
        self._etiquetar(grupo_logs, cfg.nombre_grupo_logs_flujo, "Logs de errores de la Step Function del job analítico de devoluciones")
        rol_flujo = iam.Role(
            self,
            "RolFlujo",
            role_name=cfg.nombre_rol_flujo,
            assumed_by=iam.PrincipalWithConditions(
                iam.ServicePrincipal("states.amazonaws.com"),
                {
                    "StringEquals": {"aws:SourceAccount": self.account},
                    "ArnLike": {
                        "aws:SourceArn": f"arn:{self.partition}:states:{self.region}:{self.account}:stateMachine:{nombre_flujo}"
                    },
                },
            ),
        )
        return sfn.StateMachine(
            self,
            "FlujoAnalytics",
            state_machine_name=nombre_flujo,
            role=rol_flujo,
            definition_body=sfn.DefinitionBody.from_chainable(
                resolver.next(hay_avisos)
            ),
            timeout=Duration.minutes(cfg.glue_timeout_min + 15),
            logs=sfn.LogOptions(destination=grupo_logs, level=sfn.LogLevel.ERROR, include_execution_data=False),
        )
