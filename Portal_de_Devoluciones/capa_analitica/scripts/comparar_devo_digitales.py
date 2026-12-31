"""Compara 2_Devo_Digitales del tablero PRD (Excel) contra el portal (datalake).

Paso 2 de la validacion; el paso 1 es extraer_devo_digitales_pbi.ps1, que deja
prd_<fecha>.csv y datalake_<fecha>.csv en --entrada (por defecto _tmp_diferencias\\).

Uso:
    python comparar_devo_digitales.py --fecha 28-12-26

Salida: capa_analitica\\diferencias_2_devo_digitales_portal_vs_excel_<fecha>.csv
(una fila por encuentro y campo con diferencia). Solo biblioteca estandar.

Reglas de comparacion (deducidas del archivo del 22-dic-2026; el script original no se guardo):
  - Se empareja por key_encuentro = factura + "-" + encuentro. La llave no es unica: cada lado
    puede tener varias filas por llave.
  - Por llave se arma, para cada campo, la lista ordenada de valores de todas sus filas.
  - tipo_devolucion, fecha_recepcion_factura, fecha_carta_iafas, importe_con_igv y aseguradora:
    hay diferencia si las listas ordenadas (con repetidos) no son iguales.
  - estado_sap: hay diferencia si el conjunto de valores distintos no es igual (una devolucion extra
    con el mismo estado no cuenta; el archivo del 22-dic no la marcaba).
  - Importe se compara a 2 decimales. Los textos se comparan sin espacios sobrantes; no se
    normalizan mayusculas ni tildes (el Power Query del tablero PRD ya quita tildes en Tipo Devolucion).
  - Llaves que estan solo en un lado salen como campo solo_en_excel / solo_en_portal.
  - Valores con varias filas se separan con " | ".
  - sede y sociedad se comparan solo para informar por consola (no van al CSV, igual que antes).
"""
import argparse
import csv
import sys
from collections import defaultdict
from pathlib import Path

AQUI = Path(__file__).resolve().parent
CAPA = AQUI.parent

CAMPOS = ['tipo_devolucion', 'estado_sap', 'fecha_recepcion_factura',
          'fecha_carta_iafas', 'importe_con_igv', 'aseguradora']
CAMPOS_COMO_CONJUNTO = {'estado_sap'}
CAMPOS_INFORMATIVOS = ['sede', 'sociedad']
SEP = ' | '


def leer(ruta):
    """Devuelve {key_encuentro: [fila, ...]} con los valores ya limpios."""
    por_llave = defaultdict(list)
    with open(ruta, newline='', encoding='utf-8-sig') as f:
        for fila in csv.DictReader(f):
            fila = {k: (v or '').strip() for k, v in fila.items()}
            fila['importe_con_igv'] = f"{float(fila['importe_con_igv']):.2f}" if fila['importe_con_igv'] else ''
            por_llave[f"{fila['factura']}-{fila['encuentro']}"].append(fila)
    return por_llave


def valores(filas, campo):
    return sorted(f[campo] for f in filas)


def difiere(campo, p, e):
    if campo in CAMPOS_COMO_CONJUNTO:
        return set(p) != set(e)
    return p != e


def resumen_fila(f):
    return f"carta {f['fecha_carta_iafas']}; sap {f['estado_sap']}; importe {f['importe_con_igv']}"


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--fecha', required=True, help='Sufijo de fecha, por ejemplo 28-12-26')
    ap.add_argument('--entrada', default=str(AQUI / '_tmp_diferencias'))
    ap.add_argument('--salida', default=None)
    a = ap.parse_args()

    entrada = Path(a.entrada)
    excel = leer(entrada / f'prd_{a.fecha}.csv')
    portal = leer(entrada / f'datalake_{a.fecha}.csv')
    salida = Path(a.salida) if a.salida else CAPA / f'diferencias_2_devo_digitales_portal_vs_excel_{a.fecha}.csv'

    filas_out = []
    ambos = sorted(set(excel) & set(portal))
    for campo in CAMPOS:
        for k in ambos:
            p, e = valores(portal[k], campo), valores(excel[k], campo)
            if difiere(campo, p, e):
                fac, enc = excel[k][0]['factura'], excel[k][0]['encuentro']
                filas_out.append([campo, fac, enc, k, SEP.join(p), SEP.join(e), len(portal[k]), len(excel[k])])
    for k in sorted(set(excel) - set(portal)):
        f0 = excel[k][0]
        filas_out.append(['solo_en_excel', f0['factura'], f0['encuentro'], k, '(no está en el portal)',
                          SEP.join(resumen_fila(f) for f in excel[k]), 0, len(excel[k])])
    for k in sorted(set(portal) - set(excel)):
        f0 = portal[k][0]
        filas_out.append(['solo_en_portal', f0['factura'], f0['encuentro'], k,
                          SEP.join(resumen_fila(f) for f in portal[k]), '(no está en el Excel)', len(portal[k]), 0])

    orden = {c: i for i, c in enumerate(CAMPOS + ['solo_en_excel', 'solo_en_portal'])}
    filas_out.sort(key=lambda r: (orden[r[0]], r[3]))

    with open(salida, 'w', newline='', encoding='utf-8-sig') as f:
        w = csv.writer(f)
        w.writerow(['campo', 'factura', 'encuentro', 'key_encuentro', 'valor_portal_datalake',
                    'valor_excel_tablero_prd', 'filas_portal', 'filas_excel'])
        w.writerows(filas_out)

    n = lambda d: sum(len(v) for v in d.values())
    print(f'Excel (PRD): {n(excel):,} filas, {len(excel):,} llaves | Portal: {n(portal):,} filas, {len(portal):,} llaves')
    print(f'Llaves en ambos: {len(ambos):,}')
    conteo = defaultdict(int)
    for r in filas_out:
        conteo[r[0]] += 1
    for c in CAMPOS + ['solo_en_excel', 'solo_en_portal']:
        print(f'  {c}: {conteo[c]:,}')
    for c in CAMPOS_INFORMATIVOS:
        m = sum(1 for k in ambos if valores(portal[k], c) != valores(excel[k], c))
        print(f'  (informativo, no va al CSV) {c}: {m:,} llaves con diferencia')
    print(f'Archivo: {salida} ({len(filas_out):,} filas)')


if __name__ == '__main__':
    sys.exit(main())
