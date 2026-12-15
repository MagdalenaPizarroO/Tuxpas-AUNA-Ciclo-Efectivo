"""Capa analítica del Portal de devoluciones (Auna - Ciclo Efectivo).

Traduce a PySpark la lógica validada en Athena (capa_analitica/dim y capa_analitica/fact):
staging -> dimensiones -> hechos. El job de Glue (job_analytics.py) solo resuelve parámetros,
crea el lector del origen y llama a pipeline.construir y pipeline.escribir.
"""

__version__ = "1.0.0"
