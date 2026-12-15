#!/usr/bin/env python3
"""Punto de entrada del CDK. La configuración sale del .env (o del archivo indicado en ENV_FILE)."""

import aws_cdk as cdk

from ciclo_efectivo_devoluciones_cdk.analytics_stack import AnalyticsStack
from ciclo_efectivo_devoluciones_cdk.settings import cargar

settings = cargar()

app = cdk.App()
stack = AnalyticsStack(
    app,
    settings.nombre_stack,
    settings=settings,
    env=cdk.Environment(account=settings.account, region=settings.region),
    description=f"Capa analitica del Portal de devoluciones ({settings.env})",
)
for clave, valor in settings.tags.items():
    cdk.Tags.of(app).add(clave, valor)

app.synth()
