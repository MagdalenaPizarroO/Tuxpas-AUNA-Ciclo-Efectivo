import aws_cdk as cdk
import pytest
from aws_cdk.assertions import Match, Template

from ciclo_efectivo_devoluciones_cdk.analytics_stack import AnalyticsStack
from ciclo_efectivo_devoluciones_cdk.schedule import Programacion, ScheduleError, cargar_programaciones
from tests.unit.test_analytics_stack import plantilla

ENCABEZADO = (
    "CRON_MINUTES;CRON_HOURS;CRON_DAY_OF_MONTH;CRON_MONTH;CRON_DAY_OF_WEEK;CRON_YEAR;ENV;STATUS\n"
)


def csv(tmp_path, filas):
    ruta = tmp_path / "programmer.csv"
    ruta.write_text(ENCABEZADO + filas, encoding="utf-8")
    return ruta


def test_csv_del_proyecto_dispara_a_las_1100_utc():
    for env in ("qa", "prd"):
        (p,) = cargar_programaciones(env)
        assert p.cron == "cron(0 11 * * ? *)"
        assert p.activa


def test_filas_del_ambiente_con_su_estado(tmp_path):
    ruta = csv(tmp_path, "0;11;*;*;*;*;QA;a\n0;12;*;*;*;*;QA;i\n0;7;*;*;*;*;PRD;a\n")
    assert [(p.cron, p.activa) for p in cargar_programaciones("qa", ruta)] == [
        ("cron(0 11 * * ? *)", True),
        ("cron(0 12 * * ? *)", False),
    ]


def test_varias_horas_y_cruce_de_medianoche(tmp_path):
    ruta = csv(tmp_path, "0;2,6;*;*;*;*;QA;a\n")
    (p,) = cargar_programaciones("qa", ruta)
    assert p.cron == "cron(0 2,6 * * ? *)"


def test_dia_de_la_semana_especifico(tmp_path):
    (p,) = cargar_programaciones("qa", csv(tmp_path, "0;11;*;*;MON-FRI;*;QA;a\n"))
    assert p.cron == "cron(0 11 ? * MON-FRI *)"


@pytest.mark.parametrize(
    "fila",
    [
        "0;11;*;*;*;*;QA;x",  # STATUS inválido
        "0;11;15;*;MON;*;QA;a",  # día del mes y de la semana a la vez
        "0;11;*;*;*;*;;a",  # sin ENV
        "3 0;6;*;*;*;*;QA;a",  # campo cron con espacio
    ],
)
def test_filas_invalidas(tmp_path, fila):
    with pytest.raises(ScheduleError):
        cargar_programaciones("qa", csv(tmp_path, fila + "\n"))


def test_regla_en_el_stack(settings):
    t = plantilla(settings)
    t.has_resource_properties(
        "AWS::Events::Rule",
        {
            "ScheduleExpression": "cron(0 11 * * ? *)",
            "State": "ENABLED",
            "Targets": Match.array_with([Match.object_like({"Input": "{}"})]),
        },
    )


def test_regla_inactiva_se_crea_deshabilitada(settings):
    stack = AnalyticsStack(
        cdk.App(),
        settings.nombre_stack,
        settings=settings,
        env=cdk.Environment(account=settings.account, region=settings.region),
        programaciones=[Programacion("cron(0 11 * * ? *)", False, "m0-h11")],
    )
    Template.from_stack(stack).has_resource_properties("AWS::Events::Rule", {"State": "DISABLED"})


def test_sufijo_derivado_del_cron(tmp_path):
    ruta = csv(tmp_path, "0;11;*;*;*;*;QA;a\n30;8,12;*;*;MON-FRI;*;QA;a\n")
    assert [p.sufijo for p in cargar_programaciones("qa", ruta)] == ["m0-h11", "m30-h8_12-dowMON-FRI"]


def test_cron_repetido_en_el_mismo_ambiente(tmp_path):
    ruta = csv(tmp_path, "0;11;*;*;*;*;QA;a\n0;11;*;*;*;*;QA;i\n")
    with pytest.raises(ScheduleError):
        cargar_programaciones("qa", ruta)


def test_rol_de_eventbridge_con_nombre_y_permiso_minimo(settings):
    t = plantilla(settings)
    t.has_resource_properties("AWS::IAM::Role", {"RoleName": "auna-dlaqa-portaldev-capa_analytics-event-role"})
    t.has_resource_properties(
        "AWS::IAM::Policy",
        {
            "PolicyDocument": {
                "Statement": [
                    {
                        "Action": "states:StartExecution",
                        "Effect": "Allow",
                        "Resource": Match.any_value(),
                    }
                ],
                "Version": "2012-10-17",
            },
            "Roles": [Match.object_like({"Ref": Match.string_like_regexp("^RolEventos")})],
        },
    )
