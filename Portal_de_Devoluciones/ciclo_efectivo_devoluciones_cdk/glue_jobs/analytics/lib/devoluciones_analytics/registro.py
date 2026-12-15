"""Logging del job.

Todos los módulos usan loggers hijos de "devoluciones_analytics" (logging.getLogger(__name__)).
configurar() les agrega una salida a stdout: en Glue 5.0 o superior, stdout va al log group
/aws-glue/jobs/output (stream = id de la ejecución). El GlueLogger, en cambio, escribe en
/aws-glue/jobs/error mezclado con los logs de Spark, y un logger de Python sin configurar
descarta los mensajes INFO.
"""
from __future__ import annotations

import logging
import sys

RAIZ = "devoluciones_analytics"
FORMATO = "%(asctime)s %(levelname)s [devoluciones] %(name)s - %(message)s"


def configurar(nivel: int = logging.INFO) -> logging.Logger:
    """Envía los mensajes de la librería y del job a stdout. Se puede llamar más de una vez."""
    raiz = logging.getLogger(RAIZ)
    raiz.setLevel(nivel)
    if not any(getattr(h, "_devoluciones", False) for h in raiz.handlers):
        salida = logging.StreamHandler(sys.stdout)
        salida.setFormatter(logging.Formatter(FORMATO))
        salida._devoluciones = True  # marca para no duplicar la salida
        raiz.addHandler(salida)
    # Sin propagar: evita que el mensaje salga dos veces si Glue o Spark configuran el logger raíz.
    raiz.propagate = False
    return raiz


def obtener(nombre: str) -> logging.Logger:
    """Logger hijo de la librería, por ejemplo obtener("job")."""
    return logging.getLogger(f"{RAIZ}.{nombre}")
