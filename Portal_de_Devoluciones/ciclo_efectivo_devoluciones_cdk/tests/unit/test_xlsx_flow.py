import json

import aws_cdk as cdk
import pytest
from aws_cdk.assertions import Match, Template

from ciclo_efectivo_devoluciones_cdk.analytics_stack import AnalyticsStack
from ciclo_efectivo_devoluciones_cdk.settings import ConfigError, cargar, cargar_tablas_xlsx


@pytest.fixture
def entorno_xlsx(entorno):
    entorno["XLSX_LANDING_BUCKET"] = "bucket-landing-qa"
    entorno["SAP_HIST_DATABASE"] = "auna-dl-qas-sap_bw-raw-db"
    return entorno


def plantilla(settings) -> Template:
    app = cdk.App()
    stack = AnalyticsStack(
        app, settings.nombre_stack, settings=settings,
        env=cdk.Environment(account=settings.account, region=settings.region),
    )
    return Template.from_stack(stack)


def estados(t) -> dict:
    definicion = t.find_resources("AWS::StepFunctions::StateMachine")
    cuerpo = next(
        v["Properties"]["DefinitionString"] for v in definicion.values()
        if v["Properties"]["StateMachineName"].endswith("xlsx_ingest-sfn")
    )
    crudo = "".join(x if isinstance(x, str) else "X" for x in cuerpo["Fn::Join"][1])
    return json.loads(crudo)["States"]


def test_sin_landing_no_se_crea_nada(settings):
    assert not settings.xlsx_activo
    t = plantilla(settings)
    t.resource_count_is("AWS::Lambda::Function", 2)
    t.resource_count_is("AWS::StepFunctions::StateMachine", 1)


@pytest.fixture
def entorno_prd(entorno_xlsx):
    entorno_xlsx.update(
        {
            "ENV": "prd", "GLUE_ROLE_NAME": "auna-dl-prd-full-role", "XLSX_LANDING_BUCKET": "bucket-landing-prd",
            "SAP_HIST_DATABASE": "auna-dl-prd-sap_bw-stage-db",
        }
    )
    return entorno_xlsx


def test_se_despliega_tambien_en_prd(entorno_prd):
    t = plantilla(cargar(entorno=entorno_prd))
    t.resource_count_is("AWS::Lambda::Function", 6)  # 2 del portal, 3 de xlsx y el de control de la ingesta automática
    t.resource_count_is("AWS::Glue::Job", 2)
    job = next(v for v in t.find_resources("AWS::Glue::Job").values() if v["Properties"]["Name"].endswith("crea_tablas_xlsx-job"))
    args = job["Properties"]["DefaultArguments"]
    assert job["Properties"]["Name"] == "auna-dlaprd-portaldev-crea_tablas_xlsx-job"
    assert (args["--sap_database"], args["--sap_table"]) == ("auna-dl-prd-sap_bw-stage-db", "zfi_hist_fact")
    assert ":role/auna-dl-prd-full-role" in json.dumps(job["Properties"]["Role"])


def test_en_prd_los_logs_del_flujo_xlsx_se_conservan(entorno_prd, entorno_xlsx):
    t = plantilla(cargar(entorno=entorno_prd))
    nombres = ("xlsx_to_raw-fn", "xlsx_resolve-fn", "xlsx_copy_stage-fn", "xlsx_ingest-sfn")
    grupos = {n: v for n, v in t.find_resources("AWS::Logs::LogGroup").items() if any(x in json.dumps(v["Properties"]["LogGroupName"]) for x in nombres)}
    assert len(grupos) == 4
    assert all(v["DeletionPolicy"] == "Retain" for v in grupos.values())


def test_en_qa_los_logs_del_flujo_xlsx_se_borran_con_el_stack(entorno_xlsx):
    t = plantilla(cargar(entorno=entorno_xlsx))
    nombres = ("xlsx_to_raw-fn", "xlsx_resolve-fn", "xlsx_copy_stage-fn", "xlsx_ingest-sfn")
    grupos = [v for v in t.find_resources("AWS::Logs::LogGroup").values() if any(x in json.dumps(v["Properties"]["LogGroupName"]) for x in nombres)]
    assert len(grupos) == 4 and all(v["DeletionPolicy"] == "Delete" for v in grupos)

def test_landing_distinto_de_raw_y_stage(entorno_xlsx):
    entorno_xlsx["XLSX_LANDING_BUCKET"] = entorno_xlsx["RAW_BUCKET"]
    with pytest.raises(ConfigError, match="distinto de RAW_BUCKET"):
        cargar(entorno=entorno_xlsx)


def test_prefijos_por_defecto_y_tablas(entorno_xlsx):
    s = cargar(entorno=entorno_xlsx)
    ruta = "structured-data/files/CicloEfectivoPE/devoluciones"
    assert (s.xlsx_landing_prefix, s.xlsx_raw_prefix, s.xlsx_stage_prefix) == (ruta, ruta, ruta)
    assert s.xlsx_tablas == (
        ("1_Devo_Fisicas", "FISICO GENERAL", "xlsx"),
        ("3_Envio_AMedica", "", "csv"),  # el cliente sube BASE_GENERAL.csv (un csv no tiene hoja)
        ("5_CI_Devoluciones", "cartera_interna", "xlsx"),
    )


def test_csv_de_tablas_invalido(tmp_path):
    ruta = tmp_path / "t.csv"
    ruta.write_text("TABLE;SHEET\na;H1\na;H2\n", encoding="utf-8")
    with pytest.raises(ConfigError, match="repetidas"):
        cargar_tablas_xlsx(ruta)
    ruta.write_text("TABLE;SHEET\nmala tabla;H1\n", encoding="utf-8")
    with pytest.raises(ConfigError, match="TABLE inválida"):
        cargar_tablas_xlsx(ruta)
    ruta.write_text("TABLE;SHEET\nok;\n", encoding="utf-8")
    with pytest.raises(ConfigError, match="falta SHEET"):
        cargar_tablas_xlsx(ruta)
    ruta.write_text("TABLE;SHEET;FORMAT\nok;H1;json\n", encoding="utf-8")
    with pytest.raises(ConfigError, match="FORMAT inválido"):
        cargar_tablas_xlsx(ruta)


def test_formato_por_defecto_y_csv_sin_hoja(tmp_path):
    ruta = tmp_path / "t.csv"
    # Sin la columna FORMAT todo es xlsx. Un csv no necesita hoja y, si trae una, se ignora.
    ruta.write_text("TABLE;SHEET\na;H1\n", encoding="utf-8")
    assert cargar_tablas_xlsx(ruta) == (("a", "H1", "xlsx"),)
    ruta.write_text("TABLE;SHEET;FORMAT\na;H1;XLSX\nb;;csv\nc;ignorada;CSV\n", encoding="utf-8")
    assert cargar_tablas_xlsx(ruta) == (("a", "H1", "xlsx"), ("b", "", "csv"), ("c", "", "csv"))


def test_recursos_de_la_ingesta(entorno_xlsx):
    t = plantilla(cargar(entorno=entorno_xlsx))
    t.resource_count_is("AWS::Lambda::Function", 6)
    t.resource_count_is("AWS::StepFunctions::StateMachine", 3)  # portal, xlsx manual y xlsx por archivo
    t.resource_count_is("AWS::Glue::Job", 2)
    t.has_resource_properties(
        "AWS::Lambda::Function",
        {
            "FunctionName": "auna-dlaqa-portaldev-xlsx_to_raw-fn",
            "Runtime": "python3.13",
            "Architectures": ["x86_64"],
            "MemorySize": 4096,
            "Timeout": 900,
            "EphemeralStorage": {"Size": 2048},
            "Environment": {
                "Variables": {
                    "LANDING_BUCKET": "bucket-landing-qa",
                    "LANDING_PREFIX": "structured-data/files/CicloEfectivoPE/devoluciones",
                    "RAW_BUCKET": "bucket-raw-qa",
                    "RAW_PREFIX": "structured-data/files/CicloEfectivoPE/devoluciones",
                }
            },
        },
    )
    capas = json.dumps(
        [v["Properties"].get("Layers") for v in t.find_resources("AWS::Lambda::Function").values()
         if v["Properties"]["FunctionName"].endswith("xlsx_to_raw-fn")]
    )
    assert ":lambda:us-east-1:336392948345:layer:AWSSDKPandas-Python313:17" in capas
    tablas = "1_Devo_Fisicas,3_Envio_AMedica,5_CI_Devoluciones"
    t.has_resource_properties(
        "AWS::Lambda::Function",
        {
            "FunctionName": "auna-dlaqa-portaldev-xlsx_resolve-fn",
            "Environment": {"Variables": Match.object_like({"SOURCE_REQUIRED_TABLES": tablas, "SOURCE_BUCKET": "bucket-raw-qa"})},
        },
    )
    t.has_resource_properties(
        "AWS::Lambda::Function",
        {
            "FunctionName": "auna-dlaqa-portaldev-xlsx_copy_stage-fn",
            "Environment": {
                "Variables": Match.object_like(
                    {
                        "SOURCE_REQUIRED_TABLES": tablas,
                        "RAW_BUCKET": "bucket-raw-qa",
                        "STAGE_BUCKET": "bucket-stage-qa",
                        "STAGE_PREFIX": "structured-data/files/CicloEfectivoPE/devoluciones",
                    }
                )
            },
        },
    )


def _acciones_por_recurso(t, prefijo_rol):
    for nombre, recurso in t.find_resources("AWS::IAM::Policy").items():
        if nombre.startswith(prefijo_rol):
            salida = {}
            for s in recurso["Properties"]["PolicyDocument"]["Statement"]:
                acciones = s["Action"] if isinstance(s["Action"], list) else [s["Action"]]
                for a in acciones:
                    salida.setdefault(a, []).append(json.dumps(s["Resource"]))
            return salida
    raise AssertionError(prefijo_rol)


def test_permisos_minimos_del_cargador(entorno_xlsx):
    por_accion = _acciones_por_recurso(plantilla(cargar(entorno=entorno_xlsx)), "IngestaXlsxRolCargadorXlsx")
    assert set(por_accion) == {"s3:ListBucket", "s3:GetObject", "s3:PutObject", "kms:Decrypt", "kms:GenerateDataKey"}
    assert all("bucket-landing-qa" in r for r in por_accion["s3:GetObject"])
    assert all("bucket-raw-qa" in r and "landing" not in r for r in por_accion["s3:PutObject"])


def test_el_resolver_solo_lista(entorno_xlsx):
    por_accion = _acciones_por_recurso(plantilla(cargar(entorno=entorno_xlsx)), "IngestaXlsxRolResolverXlsx")
    assert set(por_accion) == {"s3:ListBucket"}


def test_flujo_carga_resuelve_y_copia_en_orden(entorno_xlsx):
    e = estados(plantilla(cargar(entorno=entorno_xlsx)))
    assert e["TablasXlsx"]["Next"] == "CargarTablas"
    mapa = e["CargarTablas"]
    assert mapa["ItemsPath"] == "$.tables"
    assert mapa["MaxConcurrency"] == 3
    assert mapa["ItemSelector"]["started_at.$"] == "$$.Execution.StartTime"
    assert mapa["ItemSelector"]["format.$"] == "$$.Map.Item.Value.format"
    assert mapa["Next"] == "FijarDia"
    assert e["FijarDia"]["Next"] == "ResolverParticionXlsx"
    assert e["ResolverParticionXlsx"]["InputPath"] == "$.dia"
    assert e["ResolverParticionXlsx"]["Next"] == "CopiarXlsxAStage"
    assert e["CopiarXlsxAStage"]["InputPath"] == "$.resolved"
    assert e["CopiarXlsxAStage"]["Next"] == "EjecutarJobXlsx"
    assert e["EjecutarJobXlsx"]["Next"] == "IngestaXlsxTerminada"
    assert e["EjecutarJobXlsx"]["Parameters"]["Arguments"]["--fecha_corte.$"].startswith("States.Format('{}-{}-{}'")
    assert "glue:startJobRun.sync" in e["EjecutarJobXlsx"]["Resource"]
    for paso in ("CargarTablas", "ResolverParticionXlsx", "CopiarXlsxAStage", "EjecutarJobXlsx"):
        assert e[paso]["Catch"][0]["Next"] == "NotificarErrorXlsx"
    assert e["TablasXlsx"]["Result"] == [
        {"table": "1_Devo_Fisicas", "sheet": "FISICO GENERAL", "format": "xlsx"},
        {"table": "3_Envio_AMedica", "sheet": "", "format": "csv"},
        {"table": "5_CI_Devoluciones", "sheet": "cartera_interna", "format": "xlsx"},
    ]


def test_tags_en_los_recursos_nuevos(entorno_xlsx):
    t = plantilla(cargar(entorno=entorno_xlsx))
    for nombre, recurso in t.find_resources("AWS::Lambda::Function").items():
        etiquetas = {x["Key"] for x in recurso["Properties"]["Tags"]}
        assert {"name", "description"} <= etiquetas, nombre


def _job_xlsx(t):
    jobs = [v for v in t.find_resources("AWS::Glue::Job").values() if v["Properties"]["Name"].endswith("crea_tablas_xlsx-job")]
    assert len(jobs) == 1
    return jobs[0]


def test_job_de_glue_de_xlsx_escribe_en_la_misma_base_y_en_otra_ruta(entorno_xlsx):
    t = plantilla(cargar(entorno=entorno_xlsx))
    job = _job_xlsx(t)["Properties"]
    assert job["Name"] == "auna-dlaqa-portaldev-crea_tablas_xlsx-job"
    assert job["Command"]["Name"] == "glueetl"
    assert ":role/auna-dlaqa-roleGlueCF" in json.dumps(job["Role"])  # el mismo rol existente del job del portal
    args = job["DefaultArguments"]
    ruta = "structured-data/files/CicloEfectivoPE/devoluciones"
    assert args["--analytics_database"] == "auna-dl-qa-analytics-portaldev"  # una sola base para Athena
    assert args["--analytics_path"] == f"s3://bucket-analytics-qa/{ruta}"  # distinta de la del portal
    assert args["--xlsx_root"] == f"s3://bucket-stage-qa/{ruta}"
    assert args["--source_root"] == "s3://bucket-stage-qa/structured-data/portal"
    assert args["--fecha_desde"] == "2026-08-10"
    assert "--fecha_corte" not in args  # la entrega la Step Function
    assert {"--extra-py-files", "--diccionario_motivos"} <= set(args)
    # El historial de SAP se lee del catálogo; la base y la tabla son parámetros (cambian por ambiente).
    assert (args["--sap_database"], args["--sap_table"]) == ("auna-dl-qas-sap_bw-raw-db", "zfi_hist_fact")
    # El job del portal no cambia.
    portal = next(v for v in t.find_resources("AWS::Glue::Job").values() if not v["Properties"]["Name"].endswith("crea_tablas_xlsx-job"))
    assert portal["Properties"]["DefaultArguments"]["--analytics_path"] == "s3://bucket-analytics-qa/structured-data/portal-devoluciones"


def test_la_ruta_de_analytics_y_la_fecha_desde_se_configuran_por_env(entorno_xlsx):
    entorno_xlsx.update({"XLSX_ANALYTICS_PREFIX": "/otra/ruta/", "PORTAL_FECHA_DESDE": "2026-09-01"})
    args = _job_xlsx(plantilla(cargar(entorno=entorno_xlsx)))["Properties"]["DefaultArguments"]
    assert args["--analytics_path"] == "s3://bucket-analytics-qa/otra/ruta"
    assert args["--fecha_desde"] == "2026-09-01"


def test_fecha_desde_invalida(entorno_xlsx):
    entorno_xlsx["PORTAL_FECHA_DESDE"] = "10/08/2026"
    with pytest.raises(ConfigError, match="PORTAL_FECHA_DESDE"):
        cargar(entorno=entorno_xlsx)


def test_la_base_de_sap_es_obligatoria_con_la_ingesta_de_xlsx(entorno_xlsx):
    del entorno_xlsx["SAP_HIST_DATABASE"]
    with pytest.raises(ConfigError, match="SAP_HIST_DATABASE"):
        cargar(entorno=entorno_xlsx)


def test_la_base_de_sap_cambia_por_ambiente_sin_tocar_el_codigo(entorno_xlsx):
    entorno_xlsx.update({"SAP_HIST_DATABASE": "auna-dl-prd-sap_bw-stage-db", "SAP_HIST_TABLE": "otra_tabla"})
    args = _job_xlsx(plantilla(cargar(entorno=entorno_xlsx)))["Properties"]["DefaultArguments"]
    assert (args["--sap_database"], args["--sap_table"]) == ("auna-dl-prd-sap_bw-stage-db", "otra_tabla")


def test_nombre_de_base_de_sap_invalido(entorno_xlsx):
    entorno_xlsx["SAP_HIST_DATABASE"] = "base con espacios; drop"
    with pytest.raises(ConfigError, match="SAP_HIST_DATABASE"):
        cargar(entorno=entorno_xlsx)


def test_sin_origenes_de_encuentros_el_job_no_recibe_esos_parametros(entorno_xlsx):
    cfg = cargar(entorno=entorno_xlsx)
    assert not cfg.encuentros_activo
    args = _job_xlsx(plantilla(cfg))["Properties"]["DefaultArguments"]
    assert not [a for a in args if a.startswith("--encuentros_") or a == "--sap_bill_table"]


def test_con_la_base_de_bwt_el_job_recibe_los_parametros_de_fact_encuentros_devo(entorno_xlsx):
    entorno_xlsx["ENCUENTROS_BWT_DATABASE"] = "auna-dl-prd-analytics-cubofoundation"
    cfg = cargar(entorno=entorno_xlsx)
    assert cfg.encuentros_activo
    args = _job_xlsx(plantilla(cfg))["Properties"]["DefaultArguments"]
    assert args["--encuentros_bwt_database"] == "auna-dl-prd-analytics-cubofoundation"
    # Nombres por defecto, tomados del query del sandbox
    assert args["--encuentros_bwt_table"] == "bwt_fact_completo"
    assert args["--encuentros_his_database"] == "auna_dl_staging_his510"
    assert args["--encuentros_tipo_episodio_table"] == "xhisprd_tipo_episodio"
    assert args["--encuentros_mecanismo_table"] == "xhisprd_mecanismo_fact"
    assert args["--sap_bill_table"] == "0bill_num"


def test_los_origenes_de_encuentros_se_configuran_por_env(entorno_xlsx):
    entorno_xlsx.update(
        {
            "ENCUENTROS_BWT_DATABASE": "auna-dl-prd-analytics-cubofoundation",
            "ENCUENTROS_BWT_TABLE": "otra_bwt",
            "ENCUENTROS_HIS_DATABASE": "otra_his",
            "ENCUENTROS_TIPO_EPISODIO_TABLE": "otro_tipo",
            "ENCUENTROS_MECANISMO_TABLE": "otro_mecanismo",
            "SAP_BILL_TABLE": "otra_bill",
        }
    )
    args = _job_xlsx(plantilla(cargar(entorno=entorno_xlsx)))["Properties"]["DefaultArguments"]
    assert (args["--encuentros_bwt_table"], args["--encuentros_his_database"]) == ("otra_bwt", "otra_his")
    assert (args["--encuentros_tipo_episodio_table"], args["--encuentros_mecanismo_table"]) == ("otro_tipo", "otro_mecanismo")
    assert args["--sap_bill_table"] == "otra_bill"


def test_sin_ingesta_de_xlsx_los_origenes_de_encuentros_no_activan_nada(entorno):
    entorno["ENCUENTROS_BWT_DATABASE"] = "auna-dl-prd-analytics-cubofoundation"
    assert not cargar(entorno=entorno).encuentros_activo


@pytest.mark.parametrize("variable", ["ENCUENTROS_BWT_DATABASE", "ENCUENTROS_BWT_TABLE", "SAP_BILL_TABLE"])
def test_nombre_invalido_en_los_origenes_de_encuentros(entorno_xlsx, variable):
    entorno_xlsx[variable] = "nombre con espacios; drop"
    with pytest.raises(ConfigError, match=variable):
        cargar(entorno=entorno_xlsx)


# ---------------------------------------------------------------- ingesta automática
def _recurso(t, tipo, nombre_clave, sufijo):
    return next(v for v in t.find_resources(tipo).values() if json.dumps(v["Properties"].get(nombre_clave, "")).find(sufijo) >= 0)


def _estados_archivo(t) -> dict:
    sm = _recurso(t, "AWS::StepFunctions::StateMachine", "StateMachineName", "xlsx_archivo-sfn")
    crudo = "".join(x if isinstance(x, str) else "X" for x in sm["Properties"]["DefinitionString"]["Fn::Join"][1])
    return json.loads(crudo)


def test_ingesta_automatica_recursos(entorno_xlsx):
    t = plantilla(cargar(entorno=entorno_xlsx))
    t.resource_count_is("AWS::DynamoDB::Table", 1)
    t.has_resource_properties(
        "AWS::DynamoDB::Table",
        {"TableName": "auna-dlaqa-portaldev-xlsx_control-ddb", "BillingMode": "PAY_PER_REQUEST",
         "KeySchema": [{"AttributeName": "pk", "KeyType": "HASH"}]},
    )
    t.has_resource_properties("AWS::Lambda::Function", {"FunctionName": "auna-dlaqa-portaldev-xlsx_control-fn"})
    t.has_resource_properties("AWS::StepFunctions::StateMachine", {"StateMachineName": "auna-dlaqa-portaldev-xlsx_archivo-sfn"})


def test_regla_de_llegada_filtra_carpetas_y_extensiones(entorno_xlsx):
    t = plantilla(cargar(entorno=entorno_xlsx))
    regla = _recurso(t, "AWS::Events::Rule", "Name", "xlsx_llegada-rule")["Properties"]
    patron = regla["EventPattern"]
    assert patron["source"] == ["aws.s3"] and patron["detail-type"] == ["Object Created"]
    assert patron["detail"]["bucket"]["name"] == ["bucket-landing-qa"]
    ruta = "structured-data/files/CicloEfectivoPE/devoluciones"
    claves = [c["wildcard"] for c in patron["detail"]["object"]["key"]]
    assert f"{ruta}/1_Devo_Fisicas/*.xlsx" in claves and f"{ruta}/3_Envio_AMedica/*.csv" in claves
    assert f"{ruta}/3_Envio_AMedica/*.xlsx" not in claves  # 3_Envio_AMedica se carga desde csv
    assert regla["State"] == "ENABLED"


def test_aviso_segun_config_aviso_xlsx(entorno_xlsx):
    t = plantilla(cargar(entorno=entorno_xlsx))
    regla = _recurso(t, "AWS::Events::Rule", "Name", "xlsx_aviso-sch")["Properties"]
    assert regla["Name"] == "auna-dlaqa-portaldev-xlsx_aviso-sch-m15-h16"
    assert regla["ScheduleExpression"] == "cron(15 16 * * ? *)"  # 11:15 en Lima
    assert json.loads(regla["Targets"][0]["Input"]) == {"accion": "aviso"}


def test_flujo_por_archivo_en_orden(entorno_xlsx):
    d = _estados_archivo(plantilla(cargar(entorno=entorno_xlsx)))
    e = d["States"]
    assert d["StartAt"] == "RegistrarLlegada"
    assert e["RegistrarLlegada"]["Next"] == "ArchivoValido"
    assert e["CargarArchivoARaw"]["Next"] == "CopiarTablaAStage"
    assert e["CopiarTablaAStage"]["Next"] == "RegistrarEnStage"
    assert e["CopiarTablaAStage"]["Parameters"]["tables.$"] == "States.Array($.llegada.table)"
    assert e["RegistrarEnStage"]["Next"] == "LanzarJob"
    assert e["LanzarJob"]["Choices"][0]["Next"] == "EjecutarJob" and e["LanzarJob"]["Default"] == "EsperandoOtrosArchivos"
    assert e["EjecutarJob"]["Next"] == "RegistrarFinJob"
    assert e["EjecutarJob"]["Parameters"]["Arguments"] == {"--fecha_corte.$": "$.control.fecha_corte"}
    assert e["EjecutarJob"]["Retry"][0]["ErrorEquals"] == ["Glue.ConcurrentRunsExceededException"]
    assert e["RelanzarJob"]["Choices"][0]["Next"] == "EjecutarJob"
    for paso in ("RegistrarLlegada", "CargarArchivoARaw", "CopiarTablaAStage", "RegistrarEnStage"):
        assert e[paso]["Catch"][0]["Next"] == "RegistrarErrorArchivo"
    assert e["EjecutarJob"]["Catch"][0]["Next"] == "RegistrarErrorJob"
    assert e["RegistrarErrorArchivo"]["Next"] == "NotificarErrorArchivo"


def test_permisos_del_lambda_de_control(entorno_xlsx):
    t = plantilla(cargar(entorno=entorno_xlsx))
    rol = _recurso(t, "AWS::IAM::Role", "RoleName", "xlsx_control-fn-role")
    texto = json.dumps(t.find_resources("AWS::IAM::Policy"))
    assert "dynamodb:GetItem" in texto and "dynamodb:PutItem" in texto
    assert "dynamodb:DeleteItem" not in texto and "dynamodb:Scan" not in texto
    assert rol["Properties"]["AssumeRolePolicyDocument"]["Statement"][0]["Principal"] == {"Service": "lambda.amazonaws.com"}

