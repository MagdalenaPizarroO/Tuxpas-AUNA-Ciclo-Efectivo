import json

import aws_cdk as cdk
from aws_cdk.assertions import Match, Template

from ciclo_efectivo_devoluciones_cdk.analytics_stack import AnalyticsStack
from ciclo_efectivo_devoluciones_cdk.settings import cargar


def plantilla(settings) -> Template:
    app = cdk.App()
    stack = AnalyticsStack(
        app, settings.nombre_stack, settings=settings,
        env=cdk.Environment(account=settings.account, region=settings.region),
    )
    return Template.from_stack(stack)


def test_job_de_glue(settings):
    t = plantilla(settings)
    t.resource_count_is("AWS::Glue::Job", 1)
    t.has_resource_properties(
        "AWS::Glue::Job",
        {
            "Name": "auna-dlaqa-portaldev-crea_tablas_analytics-job",
            "GlueVersion": "6.0",
            "WorkerType": "G.1X",
            "NumberOfWorkers": 2,
            "ExecutionClass": "STANDARD",
            "MaxRetries": 0,
            "ExecutionProperty": {"MaxConcurrentRuns": 1},
            "Command": {"Name": "glueetl", "PythonVersion": "3"},
            "DefaultArguments": Match.object_like(
                {
                    "--enable-glue-datacatalog": "true",
                    "--source_root": "s3://bucket-stage-qa/structured-data/portal",
                    "--analytics_database": "auna-dl-qa-analytics-portaldev",
                    "--analytics_path": "s3://bucket-analytics-qa/structured-data/portal-devoluciones",
                    "--fecha_desde": "2026-08-10",  # el portal pasó a producción ese día
                }
            ),
        },
    )


def test_el_job_no_usa_particiones_ni_tiene_fecha_de_corte_por_defecto(settings):
    t = plantilla(settings)
    argumentos = next(iter(t.find_resources("AWS::Glue::Job").values()))["Properties"]["DefaultArguments"]
    assert not [k for k in argumentos if "partition" in k]
    assert "--fecha_corte" not in argumentos
    assert not {"--source_mode", "--source_path_template", "--source_database"} & set(argumentos)


def test_base_topic_y_suscripciones(settings):
    t = plantilla(settings)
    t.has_resource_properties(
        "AWS::Glue::Database",
        {"DatabaseInput": Match.object_like({"Name": "auna-dl-qa-analytics-portaldev"})},
    )
    base = next(iter(t.find_resources("AWS::Glue::Database").values()))
    assert "LocationUri" not in base["Properties"]["DatabaseInput"]
    t.has_resource("AWS::Glue::Database", {"DeletionPolicy": "Delete"})
    t.has_resource_properties("AWS::SNS::Topic", {"TopicName": "auna-dlaqa-portaldev-mensajes-sns"})
    t.resource_count_is("AWS::SNS::Subscription", 2)
    t.resource_count_is("AWS::S3::Bucket", 0)


def test_produccion_conserva_base_y_topic(entorno):
    entorno["ENV"] = "prd"
    t = plantilla(cargar(entorno=entorno))
    t.has_resource("AWS::Glue::Database", {"DeletionPolicy": "Retain"})
    t.has_resource("AWS::SNS::Topic", {"DeletionPolicy": "Retain"})


def test_usa_rol_existente_y_no_crea_roles_del_job(settings):
    t = plantilla(settings)
    job = json.dumps(t.find_resources("AWS::Glue::Job"))
    assert ":role/auna-dlaqa-roleGlueCF" in job and "111122223333" in job
    # Se crean el rol de la Step Function, el de EventBridge que la invoca y los de los dos Lambda; no hay roles ni políticas para el job.
    t.resource_count_is("AWS::IAM::Role", 4)
    t.resource_count_is("AWS::IAM::Policy", 4)
    assert "glue.amazonaws.com" not in json.dumps(t.find_resources("AWS::IAM::Role"))


def test_rol_de_produccion(entorno):
    entorno.update({"ENV": "prd", "GLUE_ROLE_NAME": "auna-dlaprd-roleGlueCF"})
    t = plantilla(cargar(entorno=entorno))
    job = json.dumps(t.find_resources("AWS::Glue::Job"))
    assert ":role/auna-dlaprd-roleGlueCF" in job and "qa-roleGlue" not in job

def test_flujo_a_demanda(settings):
    t = plantilla(settings)
    t.resource_count_is("AWS::StepFunctions::StateMachine", 1)
    t.has_resource_properties("AWS::StepFunctions::StateMachine", {"StateMachineName": "auna-dlaqa-portaldev-capa_analytics-sfn"})
    definicion = json.dumps(t.find_resources("AWS::StepFunctions::StateMachine"))
    for fragmento in (
        "ResolverParticion", "HayAvisos", "NotificarAviso", "CopiarAStage", "NotificarError", "glue:startJobRun.sync",
        "$.resolved.partition_0", "$.resolved.partition_2", "--fecha_corte", "$.resolved.warning_message",
    ):
        assert fragmento in definicion, fragmento
    assert "States.JsonMerge" not in definicion
    t.resource_count_is("AWS::Events::Rule", 1)


def test_aviso_de_particion_usa_el_mismo_topic_con_otro_asunto(settings):
    t = plantilla(settings)
    definicion = json.dumps(t.find_resources("AWS::StepFunctions::StateMachine"))
    assert "[qa] AVISO (no es un error) - tablas sin la particion mas reciente" in definicion
    assert "[qa] Error en capa analitica devoluciones" in definicion
    t.resource_count_is("AWS::SNS::Topic", 1)


def test_lambda_resuelve_la_particion_solo_con_permiso_de_listar(settings):
    t = plantilla(settings)
    t.resource_count_is("AWS::Lambda::Function", 2)
    t.has_resource_properties(
        "AWS::Lambda::Function",
        {
            "FunctionName": "auna-dlaqa-portaldev-start_flow-fn",
            "Handler": "handler.handler",
            "Environment": {
                "Variables": Match.object_like(
                    {
                        "SOURCE_BUCKET": "bucket-raw-qa",
                        "SOURCE_PREFIX": "structured-data/portal",
                        "SOURCE_PATH_TEMPLATE": "{tabla}/{p0}/{p1}/{p2}/{p3}/",
                        "SOURCE_REQUIRED_TABLES": Match.string_like_regexp(r"^invoice_cases,invoices,.*invoice_drafts$"),
                    }
                )
            },
        },
    )
    politica = json.dumps(_politica_del_rol(t, "RolResolver"))
    assert "s3:ListBucket" in politica and "structured-data/portal/*" in politica
    assert "s3:GetObject" not in politica


def _politica_del_rol(t, id_rol):
    """Política en línea cuyo rol es el del recurso indicado (por prefijo del id lógico)."""
    for nombre, recurso in t.find_resources("AWS::IAM::Policy").items():
        if nombre.startswith(id_rol):
            return recurso
    raise AssertionError(f"Sin política para {id_rol}")


def test_lambda_copia_a_stage_con_los_permisos_justos(settings):
    t = plantilla(settings)
    t.has_resource_properties(
        "AWS::Lambda::Function",
        {
            "FunctionName": "auna-dlaqa-portaldev-copy_stage-fn",
            "Handler": "handler.handler",
            "Environment": {
                "Variables": Match.object_like(
                    {
                        "RAW_BUCKET": "bucket-raw-qa",
                        "RAW_PREFIX": "structured-data/portal",
                        "RAW_PATH_TEMPLATE": "{tabla}/{p0}/{p1}/{p2}/{p3}/",
                        "STAGE_BUCKET": "bucket-stage-qa",
                        "STAGE_PREFIX": "structured-data/portal",
                    }
                )
            },
        },
    )
    sentencias = _politica_del_rol(t, "RolCopiador")["Properties"]["PolicyDocument"]["Statement"]
    por_accion = {}
    for s in sentencias:
        acciones = s["Action"] if isinstance(s["Action"], list) else [s["Action"]]
        if any(a.startswith("kms:") for a in acciones):
            continue
        for a in acciones:
            por_accion[a] = json.dumps(s["Resource"])
    assert set(por_accion) == {"s3:ListBucket", "s3:GetObject", "s3:PutObject", "s3:DeleteObject"}
    assert "bucket-raw-qa/structured-data/portal/*" in por_accion["s3:GetObject"]
    assert "bucket-stage-qa/structured-data/portal/*" in por_accion["s3:PutObject"]
    assert "bucket-stage-qa/structured-data/portal/*" in por_accion["s3:DeleteObject"]
    assert "bucket-raw-qa" not in por_accion["s3:PutObject"] + por_accion["s3:DeleteObject"]


def test_lambda_copia_puede_usar_kms_solo_via_s3_y_solo_en_sus_buckets(settings):
    t = plantilla(settings)
    sentencias = _politica_del_rol(t, "RolCopiador")["Properties"]["PolicyDocument"]["Statement"]
    kms = [s for s in sentencias if any(a.startswith("kms:") for a in (s["Action"] if isinstance(s["Action"], list) else [s["Action"]]))]
    assert len(kms) == 2
    for s in kms:
        assert s["Resource"] == "*"
        assert "kms:ViaService" in json.dumps(s["Condition"]["StringEquals"])
        assert "kms:EncryptionContext:aws:s3:arn" in s["Condition"]["StringLike"]
    texto = {json.dumps(s["Condition"]["StringLike"]): s["Action"] for s in kms}
    raw = next(v for k, v in texto.items() if "bucket-raw-qa" in k)
    stage = next(v for k, v in texto.items() if "bucket-stage-qa" in k)
    assert raw == "kms:Decrypt"
    assert set(stage) == {"kms:Decrypt", "kms:GenerateDataKey"}


def test_el_flujo_copia_a_stage_antes_del_job(settings):
    t = plantilla(settings)
    definicion = next(iter(t.find_resources("AWS::StepFunctions::StateMachine").values()))["Properties"]["DefinitionString"]
    texto = json.dumps(definicion)
    # DefinitionString es un Fn::Join: se concatenan los trozos de texto y se parsea el JSON resultante.
    trozos = definicion["Fn::Join"][1]
    crudo = "".join(x if isinstance(x, str) else "X" for x in trozos)
    estados = json.loads(crudo)["States"]
    # El Lambda de copia debe recibir el objeto de $.resolved, no el texto "$.resolved".
    assert estados["CopiarAStage"]["InputPath"] == "$.resolved"
    assert "Parameters" not in estados["CopiarAStage"]
    assert estados["CopiarAStage"]["Next"] == "EjecutarJobAnalytics"
    assert estados["HayAvisos"]["Default"] == "CopiarAStage"
    assert estados["NotificarAviso"]["Next"] == "CopiarAStage"
    assert estados["CopiarAStage"]["Catch"][0]["Next"] == "NotificarError"
    assert "--table_partitions" not in texto and "--partition_" not in texto
    argumentos = estados["EjecutarJobAnalytics"]["Parameters"]["Arguments"]
    assert set(argumentos) == {"--fecha_corte.$"}
    assert argumentos["--fecha_corte.$"].startswith("States.Format('{}-{}-{}'")


def test_tablas_requeridas_del_lambda_se_configuran_por_env(entorno):
    entorno["SOURCE_REQUIRED_TABLES"] = "invoices,tabla_nueva"
    t = plantilla(cargar(entorno=entorno))
    t.has_resource_properties(
        "AWS::Lambda::Function",
        {"Environment": {"Variables": Match.object_like({"SOURCE_REQUIRED_TABLES": "invoices,tabla_nueva"})}},
    )


def test_lake_formation_opcional(entorno):
    t = plantilla(cargar(entorno=entorno))
    t.resource_count_is("AWS::LakeFormation::PrincipalPermissions", 0)
    entorno["USE_LAKE_FORMATION"] = "true"
    t = plantilla(cargar(entorno=entorno))
    t.resource_count_is("AWS::LakeFormation::PrincipalPermissions", 2)


def test_tags_obligatorios_en_todos_los_recursos(settings):
    app = cdk.App()
    stack = AnalyticsStack(
        app, settings.nombre_stack, settings=settings,
        env=cdk.Environment(account=settings.account, region=settings.region),
    )
    for clave, valor in settings.tags.items():
        cdk.Tags.of(app).add(clave, valor)
    t = Template.from_stack(stack)

    def tags(recurso):
        crudos = recurso["Properties"].get("Tags") or recurso["Properties"].get("TagSpecifications") or {}
        if isinstance(crudos, dict):
            return crudos
        return {x["Key"]: x["Value"] for x in crudos}

    esperados = {
        "AWS::SNS::Topic": 1, "AWS::Glue::Job": 1,
        "AWS::StepFunctions::StateMachine": 1, "AWS::Logs::LogGroup": 3, "AWS::IAM::Role": 4, "AWS::Events::Rule": 1,
        "AWS::Lambda::Function": 2,
    }
    for tipo, cantidad in esperados.items():
        recursos = t.find_resources(tipo)
        assert len(recursos) == cantidad, tipo
        for recurso in recursos.values():
            etiquetas = tags(recurso)
            assert etiquetas.get("createdBy") == "Magdalena Pizarro", (tipo, etiquetas)
            assert etiquetas.get("team") == "data_prestacion", (tipo, etiquetas)
            assert etiquetas.get("environment") == "qa", (tipo, etiquetas)
            assert etiquetas.get("project:name:first") == "TableroPortalDevoluciones", (tipo, etiquetas)
            assert etiquetas.get("name"), (tipo, etiquetas)
            assert etiquetas.get("description"), (tipo, etiquetas)

def test_assets_en_el_bucket_de_artefactos(settings):
    t = plantilla(settings)
    job = json.dumps(t.find_resources("AWS::Glue::Job"))
    assert "auna-dlaqa-artifacts-s3" in job
    assert "structured-data/portal-devoluciones/" in job
    assert "cdk-hnb659fds" not in json.dumps(t.to_json())
