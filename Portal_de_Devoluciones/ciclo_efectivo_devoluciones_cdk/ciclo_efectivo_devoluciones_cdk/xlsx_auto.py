"""Ingesta automática de los archivos manuales: cada archivo que llega a landing se procesa solo, y el job de Glue se
ejecuta cuando las tres tablas del día están en stage.

Recursos (se crean junto con la ingesta de xlsx):
  - Tabla DynamoDB xlsx_control-ddb: una fila por tabla y una fila CONTROL con el estado del job. Se sobrescriben cada
    día; el historial queda en las ejecuciones de la Step Function.
  - Lambda xlsx_control-fn: registra la llegada y el paso a stage, decide si lanzar el job (escritura condicional, para
    que solo una ejecución lo lance) y hace el aviso diario de archivos faltantes.
  - Step Function xlsx_archivo-sfn (una ejecución por archivo): registra la llegada, convierte el archivo de landing a
    raw y a stage (los mismos Lambdas del flujo manual, solo para esa tabla), y si ya están las tres tablas del día
    ejecuta el job. Si llegó otro archivo mientras el job corría, lo vuelve a ejecutar al terminar.
  - Regla de EventBridge xlsx_llegada-rule: "Object Created" en las carpetas de las tablas de landing, con la extensión
    de su formato (config/xlsx_tables.csv). El bucket de landing debe tener activado el envío de eventos a EventBridge.
  - Reglas xlsx_aviso-sch-*: aviso por SNS de las tablas que faltan, según config/aviso_xlsx.csv (cron en UTC).

El flujo manual (xlsx_ingest-sfn) se mantiene para reprocesos y no usa la tabla DynamoDB.
"""

from __future__ import annotations

import json
from pathlib import Path

from aws_cdk import Duration, RemovalPolicy
from aws_cdk import aws_dynamodb as dynamodb
from aws_cdk import aws_events as events
from aws_cdk import aws_events_targets as targets
from aws_cdk import aws_iam as iam
from aws_cdk import aws_lambda as lambda_
from aws_cdk import aws_logs as logs
from aws_cdk import aws_sns as sns
from aws_cdk import aws_stepfunctions as sfn
from aws_cdk import aws_stepfunctions_tasks as tasks
from constructs import Construct

from .analytics_stack import RETENCIONES
from .schedule import cargar_programaciones

RAIZ = Path(__file__).resolve().parent.parent
CARPETA_CONTROL = RAIZ / "lambdas" / "xlsx_control"
ARCHIVO_AVISO = RAIZ / "config" / "aviso_xlsx.csv"
EXCLUIR = ["**/__pycache__", "**/__pycache__/**", "**/*.pyc"]
EXTENSIONES = {"xlsx": (".xlsx", ".XLSX"), "csv": (".csv", ".CSV")}


def patron_llegada(bucket: str, prefijo: str, tablas) -> dict:
    """Patrón de evento: objeto creado en {prefijo}/{tabla}/*.{extensión del formato}. El Lambda vuelve a validar."""
    base = f"{prefijo.strip('/')}/" if prefijo.strip("/") else ""
    claves = [{"wildcard": f"{base}{t}/*{ext}"} for t, _, f in tablas for ext in EXTENSIONES[f]]
    return {"bucket": {"name": [bucket]}, "object": {"key": claves}}


class XlsxAuto(Construct):
    def __init__(self, scope: Construct, construct_id: str, *, flujo, topic: sns.ITopic, programaciones_aviso=None) -> None:
        super().__init__(scope, construct_id)
        cfg = flujo._cfg
        self._cfg, self._flujo_xlsx, self._stack = cfg, flujo, flujo._stack
        self._politica_borrado = RemovalPolicy.RETAIN if cfg.es_produccion else RemovalPolicy.DESTROY
        self.tabla = self._tabla()
        self.control = self._lambda_control(topic)
        self.flujo = self._flujo(topic)
        self.regla_llegada = self._regla_llegada()
        avisos = cargar_programaciones(cfg.env, ARCHIVO_AVISO) if programaciones_aviso is None else programaciones_aviso
        self.reglas_aviso = self._reglas_aviso(avisos)
        etiquetar = flujo._etiquetar_recurso
        etiquetar(self.tabla, cfg.nombre_tabla_control_xlsx, "Estado diario de la ingesta automática de los archivos de devoluciones")
        etiquetar(self.control, cfg.nombre_lambda_xlsx_control, "Lambda que lleva el estado de la ingesta automática y avisa de archivos faltantes")
        etiquetar(self.control.role, cfg.nombre_rol_lambda_xlsx_control, "Rol del Lambda de control de la ingesta automática")
        etiquetar(self.flujo, cfg.nombre_flujo_xlsx_archivo, "Step Function que procesa un archivo de landing y ejecuta el job con las tres tablas del día")
        etiquetar(self.flujo.role, cfg.nombre_rol_flujo_xlsx_archivo, "Rol de ejecución de la Step Function de la ingesta automática")
        etiquetar(self.regla_llegada, cfg.nombre_regla_xlsx_llegada, "Dispara la ingesta automática cuando llega un archivo a landing")

    # ------------------------------------------------------------------ DynamoDB
    def _tabla(self) -> dynamodb.Table:
        return dynamodb.Table(
            self,
            "TablaControl",
            table_name=self._cfg.nombre_tabla_control_xlsx,
            partition_key=dynamodb.Attribute(name="pk", type=dynamodb.AttributeType.STRING),
            billing_mode=dynamodb.BillingMode.PAY_PER_REQUEST,
            removal_policy=self._politica_borrado,
        )

    # ------------------------------------------------------------------ Lambda de control
    def _lambda_control(self, topic: sns.ITopic) -> lambda_.Function:
        cfg = self._cfg
        rol = iam.Role(
            self,
            "RolControl",
            role_name=cfg.nombre_rol_lambda_xlsx_control,
            assumed_by=iam.ServicePrincipal("lambda.amazonaws.com"),
            managed_policies=[iam.ManagedPolicy.from_aws_managed_policy_name("service-role/AWSLambdaBasicExecutionRole")],
        )
        rol.add_to_policy(
            iam.PolicyStatement(actions=["dynamodb:GetItem", "dynamodb:PutItem"], resources=[self.tabla.table_arn])
        )
        rol.add_to_policy(iam.PolicyStatement(actions=["sns:Publish"], resources=[topic.topic_arn]))
        grupo = logs.LogGroup(
            self,
            "LogsControl",
            log_group_name=f"/aws/lambda/{cfg.nombre_lambda_xlsx_control}",
            retention=RETENCIONES[cfg.log_retention_days],
            removal_policy=self._politica_borrado,
        )
        self._flujo_xlsx._etiquetar_recurso(grupo, f"/aws/lambda/{cfg.nombre_lambda_xlsx_control}", "Logs del Lambda de control de la ingesta automática")
        return lambda_.Function(
            self,
            "Control",
            function_name=cfg.nombre_lambda_xlsx_control,
            description="Registra en DynamoDB la llegada de cada archivo, decide cuándo ejecutar el job y avisa de archivos faltantes.",
            runtime=lambda_.Runtime.PYTHON_3_13,
            handler="handler.handler",
            code=lambda_.Code.from_asset(str(CARPETA_CONTROL), exclude=EXCLUIR),
            role=rol,
            timeout=Duration.seconds(30),
            memory_size=256,
            log_group=grupo,
            environment={
                "TABLE_NAME": cfg.nombre_tabla_control_xlsx,
                "TABLES_CONFIG": json.dumps([{"table": t, "sheet": h, "format": f} for t, h, f in cfg.xlsx_tablas]),
                "LANDING_PREFIX": cfg.xlsx_landing_prefix,
                "TOPIC_ARN": topic.topic_arn,
                "ENV_NAME": cfg.env,
                # Una reserva del job más vieja que esto se da por abandonada (por ejemplo, si se canceló la ejecución).
                "LOCK_MINUTES": str(cfg.glue_timeout_min + 30),
            },
        )

    def _control(self, id_paso: str, comentario: str, payload: dict, result_path) -> tasks.LambdaInvoke:
        return tasks.LambdaInvoke(
            self,
            id_paso,
            comment=comentario,
            lambda_function=self.control,
            payload=sfn.TaskInput.from_object({**payload, "ejecucion.$": "$$.Execution.Id"}),
            payload_response_only=True,
            result_path=result_path,
            retry_on_service_exceptions=True,
        )

    # ------------------------------------------------------------------ Step Function por archivo
    def _flujo(self, topic: sns.ITopic) -> sfn.StateMachine:
        cfg, xlsx = self._cfg, self._flujo_xlsx
        llegada = self._control(
            "RegistrarLlegada",
            "Valida el archivo y registra la tabla como RECIBIDO en DynamoDB.",
            {"accion": "llegada", "key.$": "$.detail.object.key", "size.$": "$.detail.object.size"},
            "$.llegada",
        )
        cargar = tasks.LambdaInvoke(
            self,
            "CargarArchivoARaw",
            comment="Convierte el archivo de la tabla a Parquet en raw.",
            lambda_function=xlsx.cargador,
            payload=sfn.TaskInput.from_object(
                {
                    "table.$": "$.llegada.table",
                    "sheet.$": "$.llegada.sheet",
                    "format.$": "$.llegada.format",
                    "started_at.$": "$$.Execution.StartTime",
                }
            ),
            payload_response_only=True,
            result_path="$.carga",
        )
        copiar = tasks.LambdaInvoke(
            self,
            "CopiarTablaAStage",
            comment="Copia la partición recién escrita de esa tabla de raw a stage (overwrite). Las demás tablas no se tocan.",
            lambda_function=xlsx.copiador,
            payload=sfn.TaskInput.from_object(
                {
                    "partition_0.$": "$.carga.partition_0",
                    "partition_1.$": "$.carga.partition_1",
                    "partition_2.$": "$.carga.partition_2",
                    "partition_3.$": "$.carga.partition_3",
                    "tables.$": "States.Array($.llegada.table)",
                }
            ),
            payload_response_only=True,
            result_path="$.copia",
        )
        en_stage = self._control(
            "RegistrarEnStage",
            "Marca la tabla EN_STAGE y, si están las tres tablas del día, reserva el job.",
            {
                "accion": "en_stage",
                "table.$": "$.llegada.table",
                "particion.$": "States.Format('{}/{}/{}/{}', $.carga.partition_0, $.carga.partition_1, $.carga.partition_2, $.carga.partition_3)",
            },
            "$.control",
        )
        ejecutar_job = tasks.GlueStartJobRun(
            self,
            "EjecutarJob",
            comment="Arma las tablas analíticas con las tres tablas del día en stage.",
            glue_job_name=cfg.nombre_job_xlsx,
            integration_pattern=sfn.IntegrationPattern.RUN_JOB,
            arguments=sfn.TaskInput.from_object({"--fecha_corte.$": "$.control.fecha_corte"}),
            result_path="$.glue",
        )
        # El job admite una corrida a la vez: si el flujo manual lo está usando, se espera.
        ejecutar_job.add_retry(
            errors=["Glue.ConcurrentRunsExceededException"], interval=Duration.minutes(2), max_attempts=10, backoff_rate=1.5
        )
        ejecutar_job.node.add_dependency(xlsx.job)
        fin_ok = self._control(
            "RegistrarFinJob",
            "Registra el fin del job. Si llegó otro archivo mientras corría, pide relanzarlo.",
            {"accion": "fin_glue", "resultado": "OK"},
            "$.control",
        )
        fin_error = self._control(
            "RegistrarErrorJob",
            "Registra que el job falló.",
            {"accion": "fin_glue", "resultado": "ERROR", "error.$": "$.error"},
            sfn.JsonPath.DISCARD,
        )
        marcar_error = self._control(
            "RegistrarErrorArchivo",
            "Marca la tabla como ERROR en DynamoDB.",
            {"accion": "error", "estado.$": "$"},
            sfn.JsonPath.DISCARD,
        )
        notificar = tasks.SnsPublish(
            self,
            "NotificarErrorArchivo",
            topic=topic,
            subject=f"[{cfg.env}] Error en la ingesta automática de devoluciones",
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
        fallo = sfn.Fail(self, "ArchivoFallido", error="XlsxAutoFailed", cause="La ingesta automática falló. Ver el aviso de SNS.")
        notificar.next(fallo)
        marcar_error.next(notificar)
        fin_error.next(notificar)
        # Si registrar el error también falla, se avisa igual.
        marcar_error.add_catch(notificar, result_path=sfn.JsonPath.DISCARD)
        fin_error.add_catch(notificar, result_path=sfn.JsonPath.DISCARD)
        for paso in (llegada, cargar, copiar, en_stage):
            paso.add_catch(marcar_error, result_path="$.error")
        ejecutar_job.add_catch(fin_error, result_path="$.error")
        fin_ok.add_catch(notificar, result_path="$.error")

        ignorado = sfn.Succeed(self, "ArchivoIgnorado", comment="El archivo no corresponde a ninguna tabla (ver el log del Lambda de control).")
        esperando = sfn.Succeed(self, "EsperandoOtrosArchivos", comment="Faltan tablas del día en stage, o el job ya corre y se relanzará.")
        terminado = sfn.Succeed(self, "JobTerminado")
        relanzar = sfn.Choice(self, "RelanzarJob").when(sfn.Condition.boolean_equals("$.control.relanzar", True), ejecutar_job).otherwise(terminado)
        ejecutar_job.next(fin_ok)
        fin_ok.next(relanzar)
        lanzar = sfn.Choice(self, "LanzarJob").when(sfn.Condition.boolean_equals("$.control.lanzar", True), ejecutar_job).otherwise(esperando)
        procesar = cargar.next(copiar).next(en_stage).next(lanzar)
        definicion = llegada.next(
            sfn.Choice(self, "ArchivoValido").when(sfn.Condition.boolean_equals("$.llegada.ignorar", True), ignorado).otherwise(procesar)
        )

        grupo_logs = logs.LogGroup(
            self,
            "LogsFlujoArchivo",
            log_group_name=cfg.nombre_grupo_logs_flujo_xlsx_archivo,
            retention=RETENCIONES[cfg.log_retention_days],
            removal_policy=self._politica_borrado,
        )
        xlsx._etiquetar_recurso(grupo_logs, cfg.nombre_grupo_logs_flujo_xlsx_archivo, "Logs de errores de la Step Function de la ingesta automática")
        nombre = cfg.nombre_flujo_xlsx_archivo
        rol = iam.Role(
            self,
            "RolFlujoArchivo",
            role_name=cfg.nombre_rol_flujo_xlsx_archivo,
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
            "FlujoArchivo",
            state_machine_name=nombre,
            role=rol,
            definition_body=sfn.DefinitionBody.from_chainable(definicion),
            # Conversión, copia y hasta dos corridas del job (la segunda si llegó otro archivo mientras corría).
            timeout=Duration.minutes(2 * cfg.glue_timeout_min + 60),
            logs=sfn.LogOptions(destination=grupo_logs, level=sfn.LogLevel.ERROR, include_execution_data=False),
        )

    # ------------------------------------------------------------------ EventBridge
    def _regla_llegada(self) -> events.Rule:
        cfg = self._cfg
        nombre_regla = cfg.nombre_regla_xlsx_llegada
        rol = iam.Role(
            self,
            "RolEventos",
            role_name=cfg.nombre_rol_eventos_xlsx,
            assumed_by=iam.PrincipalWithConditions(
                iam.ServicePrincipal("events.amazonaws.com"),
                {
                    "StringEquals": {"aws:SourceAccount": self._stack.account},
                    "ArnLike": {"aws:SourceArn": f"arn:{self._stack.partition}:events:{self._stack.region}:{self._stack.account}:rule/{nombre_regla}"},
                },
            ),
        )
        self._flujo_xlsx._etiquetar_recurso(rol, cfg.nombre_rol_eventos_xlsx, "Rol con el que EventBridge inicia la ingesta automática")
        regla = events.Rule(
            self,
            "ReglaLlegada",
            rule_name=nombre_regla,
            description=f"Inicia {cfg.nombre_flujo_xlsx_archivo} cuando llega un archivo a las carpetas de las tablas de landing.",
            event_pattern=events.EventPattern(
                source=["aws.s3"],
                detail_type=["Object Created"],
                detail=patron_llegada(str(cfg.xlsx_landing_bucket), cfg.xlsx_landing_prefix, cfg.xlsx_tablas),
            ),
        )
        regla.add_target(targets.SfnStateMachine(self.flujo, role=rol))
        return regla

    def _reglas_aviso(self, programaciones) -> list:
        cfg = self._cfg
        reglas = []
        for p in programaciones:
            nombre_regla = f"{cfg.nombre_regla_xlsx_aviso_base}-{p.sufijo}"
            if len(nombre_regla) > 64:
                raise ValueError(f"Nombre de regla demasiado largo ({len(nombre_regla)} > 64): {nombre_regla}")
            regla = events.Rule(
                self,
                f"Aviso-{p.sufijo}",
                rule_name=nombre_regla,
                description=f"Avisa por SNS qué archivos de devoluciones faltan hoy. {p.cron} (UTC).",
                schedule=events.Schedule.expression(p.cron),
                enabled=p.activa,
            )
            regla.add_target(targets.LambdaFunction(self.control, event=events.RuleTargetInput.from_object({"accion": "aviso"})))
            self._flujo_xlsx._etiquetar_recurso(regla, nombre_regla, "Aviso programado de archivos de devoluciones faltantes")
            reglas.append(regla)
        return reglas
