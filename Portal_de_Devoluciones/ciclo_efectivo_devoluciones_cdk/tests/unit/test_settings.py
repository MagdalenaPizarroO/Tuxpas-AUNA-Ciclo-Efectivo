import pytest

from ciclo_efectivo_devoluciones_cdk.settings import ConfigError, cargar


def test_valores_por_defecto_y_derivados(settings):
    assert settings.nombre_job == "auna-dlaqa-portaldev-crea_tablas_analytics-job"
    assert settings.raw_prefix == "structured-data/portal"
    assert settings.source_root == "s3://bucket-raw-qa/structured-data/portal"
    assert settings.analytics_path == "s3://bucket-analytics-qa/structured-data/portal-devoluciones"
    assert settings.glue_version == "6.0"
    assert (settings.glue_worker_type, settings.glue_num_workers) == ("G.1X", 2)
    assert settings.sns_topic_name == "auna-dlaqa-portaldev-mensajes-sns"
    assert settings.assets_bucket == "auna-dlaqa-artifacts-s3"
    assert settings.alert_emails == ("a@example.com", "b@example.com")
    assert len(settings.source_required_tables) == 11 and "invoice_cases" in settings.source_required_tables
    assert settings.tags == {
        "createdBy": "Magdalena Pizarro",
        "team": "data_prestacion",
        "environment": "qa",
        "project:name:first": "TableroPortalDevoluciones",
        "ManagedBy": "CDK",
    }
    assert not settings.es_produccion


def test_reune_todos_los_errores(entorno):
    entorno.update({"AWS_ACCOUNT": "123", "GLUE_NUM_WORKERS": "1", "SOURCE_REQUIRED_TABLES": "tabla mala", "ANALYTICS_BUCKET": ""})
    with pytest.raises(ConfigError) as error:
        cargar(entorno=entorno)
    mensaje = str(error.value)
    for clave in ("AWS_ACCOUNT", "GLUE_NUM_WORKERS", "SOURCE_REQUIRED_TABLES", "ANALYTICS_BUCKET"):
        assert clave in mensaje


def test_catalog_requiere_base_de_origen(entorno):
    entorno["SOURCE_MODE"] = "catalog"
    with pytest.raises(ConfigError, match="RAW_DATABASE"):
        cargar(entorno=entorno)
    entorno["RAW_DATABASE"] = "auna_raw"
    assert cargar(entorno=entorno).source_database == "auna_raw"


def test_stage_es_obligatorio_y_hereda_el_prefijo_de_raw(settings, entorno):
    assert settings.stage_root == "s3://bucket-stage-qa/structured-data/portal"
    entorno["STAGE_PREFIX"] = "/otro/prefijo/"
    assert cargar(entorno=entorno).stage_root == "s3://bucket-stage-qa/otro/prefijo"
    entorno["STAGE_BUCKET"] = ""
    with pytest.raises(ConfigError, match="STAGE_BUCKET"):
        cargar(entorno=entorno)
    entorno["STAGE_BUCKET"] = entorno["RAW_BUCKET"]
    with pytest.raises(ConfigError, match="distinto de RAW_BUCKET"):
        cargar(entorno=entorno)


def test_stage_usa_su_bucket(entorno):
    entorno.update({"SOURCE_LAYER": "stage", "STAGE_BUCKET": "bucket-stage-qa", "STAGE_PREFIX": "stage/portal"})
    s = cargar(entorno=entorno)
    assert s.source_root == "s3://bucket-stage-qa/stage/portal"


@pytest.mark.parametrize(
    "clave, valor",
    [
        ("SOURCE_PATH_TEMPLATE", "{p0}/{p1}"),
        ("SOURCE_PATH_TEMPLATE", "{tabla}/{p3}/{p0}/{p1}/{p2}"),
        ("SOURCE_REQUIRED_TABLES", "ok, mala-tabla"),
        ("SOURCE_PATH_TEMPLATE", "{tabla}/{otro}"),
        ("RAW_BUCKET", "s3://bucket"),
        ("GLUE_EXECUTION_CLASS", "CHEAP"),
        ("LOG_RETENTION_DAYS", "45"),
        ("ALERT_EMAILS", "no-es-correo"),
        ("USE_LAKE_FORMATION", "si"),
    ],
)
def test_valores_invalidos(entorno, clave, valor):
    entorno[clave] = valor
    with pytest.raises(ConfigError, match=clave):
        cargar(entorno=entorno)


def test_archivo_inexistente_indicado_explicitamente():
    with pytest.raises(ConfigError, match="No existe"):
        cargar(env_file="no-existe.env")


def test_rol_del_job_es_obligatorio_y_debe_ser_nombre(entorno):
    assert cargar(entorno=entorno).glue_role_name == "auna-dlaqa-roleGlueCF"
    entorno["GLUE_ROLE_NAME"] = ""
    with pytest.raises(ConfigError, match="GLUE_ROLE_NAME"):
        cargar(entorno=entorno)
    entorno["GLUE_ROLE_NAME"] = "arn:aws:iam::111122223333:role/x"
    with pytest.raises(ConfigError, match="GLUE_ROLE_NAME"):
        cargar(entorno=entorno)

def test_tablas_requeridas_configurables(entorno):
    entorno["SOURCE_REQUIRED_TABLES"] = "invoices, invoice_cases,invoices, tabla_nueva"
    assert cargar(entorno=entorno).source_required_tables == ("invoices", "invoice_cases", "tabla_nueva")
    entorno["SOURCE_REQUIRED_TABLES"] = " , "
    with pytest.raises(ConfigError, match="SOURCE_REQUIRED_TABLES"):
        cargar(entorno=entorno)


def test_la_particion_ya_no_se_configura(entorno):
    entorno["DEFAULT_PARTITION_0"] = "2026"
    assert not hasattr(cargar(entorno=entorno), "default_partition")


def test_nombres_de_recursos(settings):
    assert settings.nombre_stack == "auna-dlaqa-portaldev-capa-analytics-stack"
    assert settings.analytics_database == "auna-dl-qa-analytics-portaldev"
    assert settings.nombre_flujo == "auna-dlaqa-portaldev-capa_analytics-sfn"
    assert settings.nombre_rol_flujo == "auna-dlaqa-portaldev-capa_analytics-sfn-role"
    assert settings.nombre_rol_eventos == "auna-dlaqa-portaldev-capa_analytics-event-role"
    assert settings.nombre_rol_lambda == "auna-dlaqa-portaldev-capa_analytics-fn-role"
    assert settings.nombre_lambda == "auna-dlaqa-portaldev-start_flow-fn"
    assert settings.nombre_lambda_stage == "auna-dlaqa-portaldev-copy_stage-fn"
    assert settings.nombre_rol_lambda_stage == "auna-dlaqa-portaldev-copy_stage-fn-role"
    assert settings.nombre_grupo_logs_flujo == "/aws/vendedlogs/states/auna-dlaqa-portaldev-sfn"
    assert settings.nombre_regla_base == "auna-dlaqa-portaldev-sfn-start-sch"
