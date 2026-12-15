"""Descarga de S3 PRD los parquet de las tablas de Tablas/ para una particion (fecha) en particular.
Origen S3:   s3://BUCKET/PREFIJO/{tabla}/{año}/{mes}/{día}/{corrida}/{tabla}.parquet
Destino:     Tablas_prd/{tabla}/{año}/{mes}/{día}/{corrida}/{tabla}.parquet  (misma estructura que Tablas/)
Las tablas se toman de las carpetas que existen en Tablas/ (o de --tablas).
Por defecto se baja solo la ultima corrida de cada tabla en esa fecha.

Uso:
    python descargar_tablas_s3_prd.py --fecha 2026-12-07                     # ultima corrida de cada tabla
    python descargar_tablas_s3_prd.py --fecha 2026-12-07 --corrida run_06    # una corrida concreta
    python descargar_tablas_s3_prd.py --fecha 2026-12-07 --todas-corridas    # todas las corridas del día
    python descargar_tablas_s3_prd.py --fecha 2026-12-07 --tablas sites invoices
    python descargar_tablas_s3_prd.py --fecha 2026-12-07 --dry-run           # solo muestra qué bajaría
Requiere: pip install boto3 y una sesión activa (aws sso login --profile aunaprd).
"""
import argparse
import sys
from datetime import datetime
from pathlib import Path

import boto3
from botocore.exceptions import BotoCoreError, ClientError

# Ajusta estos valores si cambian.
PERFIL = "aunaprd"
BUCKET = "auna-dlaprd-raw-s3"
PREFIJO = "structured-data/OLTP/sol-toyota/portal-Dev"
CARPETA_TABLAS = Path(__file__).parent / "Tablas"        # define la lista de tablas
CARPETA_DESTINO = Path(__file__).parent / "Tablas_prd"   # distinta de Tablas/ para no pisar datos de QA


def tablas_locales():
    return sorted(p.name for p in CARPETA_TABLAS.iterdir() if p.is_dir())


def listar_corridas(s3, tabla, fecha):
    """Devuelve los nombres de corrida (run_XX) existentes para la tabla y fecha."""
    prefijo = f"{PREFIJO}/{tabla}/{fecha:%Y}/{fecha:%m}/{fecha:%d}/"
    corridas = set()
    for pagina in s3.get_paginator("list_objects_v2").paginate(Bucket=BUCKET, Prefix=prefijo, Delimiter="/"):
        for cp in pagina.get("CommonPrefixes", []):
            corridas.add(cp["Prefix"][len(prefijo):].strip("/"))
    return sorted(corridas)


def listar_objetos(s3, prefijo):
    for pagina in s3.get_paginator("list_objects_v2").paginate(Bucket=BUCKET, Prefix=prefijo):
        for obj in pagina.get("Contents", []):
            if not obj["Key"].endswith("/"):
                yield obj


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--fecha", required=True, type=lambda s: datetime.strptime(s, "%Y-%m-%d"),
                    help="Partición a descargar (AAAA-MM-DD).")
    ap.add_argument("--corrida", help="Corrida concreta, por ejemplo run_06. Por defecto, la última.")
    ap.add_argument("--todas-corridas", action="store_true", help="Descarga todas las corridas de la fecha.")
    ap.add_argument("--tablas", nargs="+", help="Tablas a descargar. Por defecto, las de Tablas/.")
    ap.add_argument("--destino", type=Path, default=CARPETA_DESTINO, help=f"Carpeta destino (def.: {CARPETA_DESTINO.name}).")
    ap.add_argument("--dry-run", action="store_true", help="No descarga nada, solo lista.")
    ap.add_argument("--forzar", action="store_true", help="Descarga aunque ya exista con el mismo tamaño.")
    args = ap.parse_args()

    tablas = args.tablas or tablas_locales()
    if not tablas:
        print(f"No hay tablas en {CARPETA_TABLAS}.")
        return 1

    fecha = args.fecha
    s3 = boto3.Session(profile_name=PERFIL).client("s3")
    bajados = omitidos = 0
    sin_datos = []
    try:
        for tabla in tablas:
            corridas = listar_corridas(s3, tabla, fecha)
            if args.corrida:
                corridas = [c for c in corridas if c == args.corrida]
            elif not args.todas_corridas:
                corridas = corridas[-1:]  # run_XX ordena bien mientras tenga 2 dígitos
            if not corridas:
                sin_datos.append(tabla)
                print(f"! sin datos  {tabla} ({fecha:%Y-%m-%d})")
                continue
            for corrida in corridas:
                prefijo = f"{PREFIJO}/{tabla}/{fecha:%Y}/{fecha:%m}/{fecha:%d}/{corrida}/"
                for obj in listar_objetos(s3, prefijo):
                    rel = obj["Key"][len(PREFIJO) + 1:]
                    destino = args.destino / rel
                    if not args.forzar and destino.exists() and destino.stat().st_size == obj["Size"]:
                        omitidos += 1
                        print(f"= ya existe  {destino}")
                        continue
                    print(f"{'(dry-run) ' if args.dry_run else ''}v s3://{BUCKET}/{obj['Key']}")
                    if not args.dry_run:
                        destino.parent.mkdir(parents=True, exist_ok=True)
                        s3.download_file(BUCKET, obj["Key"], str(destino))
                    bajados += 1
    except (BotoCoreError, ClientError) as e:
        print(f"\nError de AWS: {e}\nRevisa tu sesión: aws sso login --profile {PERFIL}")
        return 1

    print(f"\nDescargados: {bajados} | Omitidos: {omitidos} | Tablas sin datos: {len(sin_datos)}")
    return 1 if sin_datos else 0


if __name__ == "__main__":
    sys.exit(main())
