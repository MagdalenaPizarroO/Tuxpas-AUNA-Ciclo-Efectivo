import pytest

from ciclo_efectivo_devoluciones_cdk.settings import cargar

BASE = {
    "ENV": "qa",
    "PROJECT": "portaldev",
    "PROJECT_TAG": "TableroPortalDevoluciones",
    "AWS_ACCOUNT": "111122223333",
    "AWS_REGION": "us-east-1",
    "CREATED_BY": "Magdalena Pizarro",
    "GLUE_ROLE_NAME": "auna-dlaqa-roleGlueCF",
    "SOURCE_LAYER": "raw",
    "SOURCE_MODE": "s3",
    "RAW_BUCKET": "bucket-raw-qa",
    "STAGE_BUCKET": "bucket-stage-qa",
    "RAW_PREFIX": "/structured-data/portal/",
    "ANALYTICS_BUCKET": "bucket-analytics-qa",
    "ANALYTICS_PREFIX": "structured-data/portal-devoluciones",
    "ALERT_EMAILS": "a@example.com, b@example.com",
}


@pytest.fixture
def entorno():
    return dict(BASE)


@pytest.fixture
def settings(entorno):
    return cargar(entorno=entorno)
