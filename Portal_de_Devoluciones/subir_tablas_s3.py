"""Sube los parquet de Tablas/ al bucket S3 de QA conservando la estructura de carpetas.

Estructura local:  Tablas/{tabla}/{año}/{mes}/{día}/{corrida}/{tabla}.parquet
Destino S3:        s3://BUCKET/PREFIJO/{tabla}/{año}/{mes}/{día}/{corrida}/{tabla}.parquet

Uso:
    python subir_tablas_s3.py --fecha 2026-12-07            # solo ese día
    python subir_tablas_s3.py                               # todos los días (omite lo ya subido)
    python subir_tablas_s3.py --fecha 2026-12-07 --dry-run  # solo muestra qué subiría

Requiere: pip install boto3 y una sesión activa del perfil (aws sso login --profile aunaqa).
"""
import argparse
import sys
from datetime import datetime
from pathlib import Path

import boto3
from botocore.exceptions import BotoCoreError, ClientError

# Ajusta estos valores si cambian.
PERFIL = "aunaqa"
BUCKET = "auna-dlaqa-raw-s3"
PREFIJO = "structured-data/OLTP/sol-toyota/portal-Dev"
CARPETA_TABLAS = Path(__file__).parent / "Tablas"


def listar_parquets(fecha):
    """Devuelve los parquet de Tablas/, filtrados por fecha si se indica."""
    archivos = []
    for ruta in sorted(CARPETA_TABLAS.rglob("*.parquet")):
        # partes relativas: tabla, año, mes, día, corrida, archivo
        partes = ruta.relative_to(CARPETA_TABLAS).parts
        if len(partes) != 6:
            continue
        if fecha and tuple(partes[1:4]) != (f"{fecha.year:04d}", f"{fecha.month:02d}", f"{fecha.day:02d}"):
            continue
        archivos.append(ruta)
    return archivos


def tamano_remoto(s3, key):
    try:
        return s3.head_object(Bucket=BUCKET, Key=key)["ContentLength"]
    except ClientError as e:
        if e.response["Error"]["Code"] in ("404", "NoSuchKey", "NotFound"):
            return None
        raise


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--fecha", type=lambda s: datetime.strptime(s, "%Y-%m-%d"),
                    help="Día a subir (AAAA-MM-DD). Sin esto se suben todos.")
    ap.add_argument("--dry-run", action="store_true", help="No sube nada, solo lista.")
    ap.add_argument("--forzar", action="store_true", help="Sube aunque ya exista con el mismo tamaño.")
    args = ap.parse_args()

    archivos = listar_parquets(args.fecha)
    if not archivos:
        print("No se encontraron parquet para subir.")
        return 1

    s3 = boto3.Session(profile_name=PERFIL).client("s3")
    subidos = omitidos = 0
    try:
        for ruta in archivos:
            key = f"{PREFIJO}/{ruta.relative_to(CARPETA_TABLAS).as_posix()}"
            if not args.forzar and tamano_remoto(s3, key) == ruta.stat().st_size:
                omitidos += 1
                print(f"= ya existe  s3://{BUCKET}/{key}")
                continue
            print(f"{'(dry-run) ' if args.dry_run else ''}^ s3://{BUCKET}/{key}")
            if not args.dry_run:
                s3.upload_file(str(ruta), BUCKET, key)
            subidos += 1
    except (BotoCoreError, ClientError) as e:
        print(f"\nError de AWS: {e}\nRevisa tu sesión: aws sso login --profile {PERFIL}")
        return 1

    print(f"\nSubidos: {subidos} | Omitidos: {omitidos} | Total: {len(archivos)}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
