"""Lambda xlsx_a_raw: convierte el xlsx más reciente de landing a Parquet en raw.
S3 se simula con un cliente falso en memoria (list_objects_v2, download_file y upload_file).
Necesita pyarrow y openpyxl (en AWS vienen en la capa AWS SDK for pandas).
"""
import importlib.util
import shutil
from datetime import datetime, timezone
from pathlib import Path

import pytest

pytest.importorskip("pyarrow")
openpyxl = pytest.importorskip("openpyxl")
import pyarrow as pa  # noqa: E402
import pyarrow.parquet as pq  # noqa: E402

_RUTA = Path(__file__).resolve().parents[2] / "lambdas" / "xlsx_a_raw" / "handler.py"
_spec = importlib.util.spec_from_file_location("handler_xlsx_a_raw", _RUTA)
handler = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(handler)
CargaFallida = handler.CargaFallida

LANDING = "bucket-landing"
RAW = "bucket-raw"
PREFIJO_LANDING = "structured-data/files/CicloEfectivoPE/devoluciones"
PREFIJO_RAW = "structured-data/files/CicloEfectivoPE/devoluciones"
INICIO = "2026-12-10T18:03:11.123Z"


def crear_xlsx(ruta: Path, hojas: dict) -> Path:
    libro = openpyxl.Workbook()
    libro.remove(libro.active)
    for nombre, filas in hojas.items():
        hoja = libro.create_sheet(nombre)
        for fila in filas:
            hoja.append(fila)
    libro.save(ruta)
    return ruta


class S3Falso:
    """{bucket: {clave: (ruta_local_o_bytes, fecha)}}."""

    def __init__(self, salida: Path):
        self.salida = salida
        self.landing = {}  # clave -> (Path, LastModified)
        self.subidos = {}  # (bucket, clave) -> Path copiado

    def poner(self, clave, ruta, fecha):
        self.landing[clave] = (ruta, fecha)

    def list_objects_v2(self, Bucket, Prefix, Delimiter=None, ContinuationToken=None):
        assert Bucket == LANDING and Delimiter == "/"
        contenido = [
            {"Key": k, "LastModified": f}
            for k, (_, f) in self.landing.items()
            if k.startswith(Prefix) and "/" not in k[len(Prefix):]
        ]
        return {"Contents": contenido}

    def download_file(self, bucket, clave, destino):
        shutil.copy(self.landing[clave][0], destino)

    def upload_file(self, origen, bucket, clave):
        copia = self.salida / ("subido_" + Path(clave).name)
        shutil.copy(origen, copia)
        self.subidos[(bucket, clave)] = copia


@pytest.fixture
def s3(tmp_path):
    (tmp_path / "subidos").mkdir()
    s3 = S3Falso(tmp_path / "subidos")
    viejo = crear_xlsx(tmp_path / "viejo.xlsx", {"DATOS": [["a"], [1]]})
    nuevo = crear_xlsx(
        tmp_path / "nuevo.xlsx",
        {
            "OTRA": [["x"], [1]],
            "FISICO GENERAL": [
                ["Compañía", "Importe (con IGV)", "Fecha de Recepción", "Mixta", None, "Compañía"],
                ["LA POSITIVA", 1461.26, datetime(2026, 1, 2), 5, None, "x"],
                [None, None, None, None, None, None],
                ["MAPFRE", 474.16, None, "#VALUE!", None, "y"],
            ],
        },
    )
    s3.poner(f"{PREFIJO_LANDING}/1_Devo_Fisicas/viejo.xlsx", viejo, datetime(2026, 12, 1, tzinfo=timezone.utc))
    s3.poner(f"{PREFIJO_LANDING}/1_Devo_Fisicas/nuevo.xlsx", nuevo, datetime(2026, 12, 9, tzinfo=timezone.utc))
    return s3


def cargar(s3, tabla="1_Devo_Fisicas", hoja="FISICO GENERAL", inicio=INICIO, tmp=None):
    return handler.cargar(s3, LANDING, PREFIJO_LANDING, RAW, PREFIJO_RAW, tabla, hoja, inicio, carpeta_tmp=str(tmp) if tmp else None)


def test_particion_usa_el_inicio_en_utc():
    assert handler.particion("2026-12-10T18:03:11.123Z") == ("2026", "12", "10", "run_18")
    assert handler.particion("2026-12-10T23:30:00-05:00") == ("2026", "12", "11", "run_04")
    assert handler.particion(None, datetime(2026, 1, 2, 6, 5, tzinfo=timezone.utc)) == ("2026", "01", "02", "run_06")
    with pytest.raises(CargaFallida):
        handler.particion("no es fecha")


def test_escribe_parquet_en_la_particion_del_dia_con_el_xlsx_mas_reciente(s3, tmp_path):
    r = cargar(s3, tmp=tmp_path)
    clave = f"{PREFIJO_RAW}/1_Devo_Fisicas/2026/12/10/run_18/1_Devo_Fisicas.parquet"
    assert list(s3.subidos) == [(RAW, clave)]
    assert (r["partition_0"], r["partition_1"]) == ("2026", "12")
    assert (r["partition_2"], r["partition_3"]) == ("10", "run_18")
    assert r["source_file"].endswith("/nuevo.xlsx")
    assert r["rows"] == 2 and r["columns"] == 6


def test_columnas_tipos_y_filas_vacias(s3, tmp_path):
    cargar(s3, tmp=tmp_path)
    tabla = pq.read_table(next(iter(s3.subidos.values())))
    assert tabla.column_names == ["compania", "importe_con_igv", "fecha_de_recepcion", "mixta", "col_5", "compania_2"]
    assert pa.types.is_string(tabla.schema.field("compania").type)
    assert pa.types.is_floating(tabla.schema.field("importe_con_igv").type)
    assert pa.types.is_timestamp(tabla.schema.field("fecha_de_recepcion").type)
    # Mezcla de número y texto: se guarda como texto.
    assert pa.types.is_string(tabla.schema.field("mixta").type)
    assert tabla.column("mixta").to_pylist() == ["5", "#VALUE!"]
    assert tabla.column("compania").to_pylist() == ["LA POSITIVA", "MAPFRE"]
    assert pa.types.is_string(tabla.schema.field("col_5").type)
    assert tabla.column("fecha_de_recepcion").to_pylist()[1] is None


def test_columna_sin_valores_queda_como_texto(s3, tmp_path):
    crear_xlsx(tmp_path / "v.xlsx", {"H": [["a", "b"], [1, None], [2, None]]})
    s3.poner(f"{PREFIJO_LANDING}/t/v.xlsx", tmp_path / "v.xlsx", datetime(2026, 1, 1, tzinfo=timezone.utc))
    cargar(s3, tabla="t", hoja="H", tmp=tmp_path)
    tabla = pq.read_table(next(iter(s3.subidos.values())))
    assert pa.types.is_string(tabla.schema.field("b").type)


def test_hoja_inexistente_lista_las_que_hay(s3, tmp_path):
    with pytest.raises(CargaFallida, match="FISICO.*OTRA|OTRA.*FISICO"):
        cargar(s3, hoja="NO EXISTE", tmp=tmp_path)
    assert not s3.subidos


def test_sin_xlsx_falla(s3, tmp_path):
    with pytest.raises(CargaFallida, match="No hay archivos .xlsx"):
        cargar(s3, tabla="otra_tabla", tmp=tmp_path)


def test_ignora_temporales_de_excel_y_otros_formatos(s3, tmp_path):
    f = datetime(2026, 12, 20, tzinfo=timezone.utc)
    s3.poner(f"{PREFIJO_LANDING}/1_Devo_Fisicas/~$nuevo.xlsx", tmp_path / "nuevo.xlsx", f)
    s3.poner(f"{PREFIJO_LANDING}/1_Devo_Fisicas/notas.csv", tmp_path / "nuevo.xlsx", f)
    assert handler.archivo_mas_reciente(s3, LANDING, f"{PREFIJO_LANDING}/1_Devo_Fisicas/").endswith("/nuevo.xlsx")


def test_hoja_vacia_falla(s3, tmp_path):
    crear_xlsx(tmp_path / "vacio.xlsx", {"H": []})
    s3.poner(f"{PREFIJO_LANDING}/t/vacio.xlsx", tmp_path / "vacio.xlsx", datetime(2026, 1, 1, tzinfo=timezone.utc))
    with pytest.raises(CargaFallida, match="vacía"):
        cargar(s3, tabla="t", hoja="H", tmp=tmp_path)


def test_entrada_invalida(s3, tmp_path):
    with pytest.raises(CargaFallida, match="tabla inválido"):
        cargar(s3, tabla="../x", tmp=tmp_path)
    with pytest.raises(CargaFallida, match="Falta la hoja"):
        cargar(s3, hoja=" ", tmp=tmp_path)


def test_nombres_de_columna():
    assert handler.nombres_columnas(["Compañía", "N° FACTURA", None, "Importe (con IGV)", "importe con igv"]) == [
        "compania", "n_factura", "col_3", "importe_con_igv", "importe_con_igv_2",
    ]


# ---------------- csv ----------------
CSV_CRLF = (
    "\ufeffSociedad;Referencia;Encuentro\r\n"
    '1400;"01-0F774-0000001";00012345\r\n'
    "\r\n"  # fila vacía
    "1630;01-0F774-0000002;\r\n"  # encuentro vacío
    ";;\r\n"  # fila con separadores pero sin valores
    "1210;01-0F774-0000003;99999999;sobrante\r\n"  # una columna de más: se ignora
    '1400;ref;"con;punto y coma"\r\n'
)


def poner_csv(s3, tmp_path, contenido, nombre="Encuentros_CI.csv", tabla="encuentros_ci", codificacion="utf-8"):
    ruta = tmp_path / nombre
    ruta.write_bytes(contenido.encode(codificacion))
    s3.poner(f"{PREFIJO_LANDING}/{tabla}/{nombre}", ruta, datetime(2026, 12, 9, tzinfo=timezone.utc))


def cargar_csv(s3, tmp_path, tabla="encuentros_ci"):
    return handler.cargar(
        s3, LANDING, PREFIJO_LANDING, RAW, PREFIJO_RAW, tabla, "", INICIO, carpeta_tmp=str(tmp_path), formato="csv"
    )


def test_csv_todo_queda_como_texto_y_conserva_ceros(s3, tmp_path):
    poner_csv(s3, tmp_path, CSV_CRLF)
    r = cargar_csv(s3, tmp_path)
    clave = f"{PREFIJO_RAW}/encuentros_ci/2026/12/10/run_18/encuentros_ci.parquet"
    assert list(s3.subidos) == [(RAW, clave)]
    assert (r["rows"], r["columns"]) == (4, 3)
    tabla = pq.read_table(s3.subidos[(RAW, clave)])
    assert tabla.column_names == ["sociedad", "referencia", "encuentro"]
    assert all(pa.types.is_string(tabla.schema.field(c).type) for c in tabla.column_names)
    assert tabla.column("sociedad").to_pylist() == ["1400", "1630", "1210", "1400"]
    assert tabla.column("encuentro").to_pylist() == ["00012345", None, "99999999", "con;punto y coma"]  # ceros intactos
    assert tabla.column("referencia").to_pylist()[0] == "01-0F774-0000001"  # sin las comillas


def test_csv_cp1252_y_coma_como_separador(s3, tmp_path):
    poner_csv(s3, tmp_path, "Código,Descripción\n1,Año nuevo\n2,Señor\n", codificacion="cp1252")
    cargar_csv(s3, tmp_path)
    tabla = pq.read_table(next(iter(s3.subidos.values())))
    assert tabla.column_names == ["codigo", "descripcion"]
    assert tabla.column("descripcion").to_pylist() == ["Año nuevo", "Señor"]


@pytest.mark.parametrize("separador", [";", ",", "\t", "|"])
def test_csv_detecta_el_separador(s3, tmp_path, separador):
    poner_csv(s3, tmp_path, f"a{separador}b\n1{separador}2\n")
    r = cargar_csv(s3, tmp_path)
    assert (r["rows"], r["columns"]) == (1, 2)


def test_csv_vacio_falla(s3, tmp_path):
    poner_csv(s3, tmp_path, "\r\n\r\n  \r\n")
    with pytest.raises(CargaFallida, match="vacío"):
        cargar_csv(s3, tmp_path)
    assert not s3.subidos


def test_csv_pide_un_csv_y_no_un_xlsx(s3, tmp_path):
    # En la carpeta de la tabla solo hay xlsx: un csv no lo toma, y un xlsx no toma un csv.
    with pytest.raises(CargaFallida, match="No hay archivos .csv"):
        cargar_csv(s3, tmp_path, tabla="1_Devo_Fisicas")
    poner_csv(s3, tmp_path, "a;b\n1;2\n", tabla="1_Devo_Fisicas", nombre="otro.csv")
    assert handler.archivo_mas_reciente(s3, LANDING, f"{PREFIJO_LANDING}/1_Devo_Fisicas/", "xlsx").endswith("/nuevo.xlsx")


def test_formato_invalido(s3, tmp_path):
    with pytest.raises(CargaFallida, match="Formato inválido"):
        handler.cargar(s3, LANDING, PREFIJO_LANDING, RAW, PREFIJO_RAW, "t", "", INICIO, carpeta_tmp=str(tmp_path), formato="json")


def test_handler_usa_el_formato_del_evento(s3, tmp_path, monkeypatch):
    monkeypatch.setenv("LANDING_BUCKET", LANDING)
    monkeypatch.setenv("LANDING_PREFIX", PREFIJO_LANDING)
    monkeypatch.setenv("RAW_BUCKET", RAW)
    monkeypatch.setenv("RAW_PREFIX", PREFIJO_RAW)
    poner_csv(s3, tmp_path, "a;b\n1;2\n")
    r = handler.handler({"table": "encuentros_ci", "sheet": "", "format": "csv", "started_at": INICIO}, s3=s3)
    assert r["rows"] == 1 and r["source_file"].endswith("/Encuentros_CI.csv")