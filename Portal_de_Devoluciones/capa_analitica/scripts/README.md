# Scripts de la capa analítica

## `valores_esperados.py`

Regenera `capa_analitica/VALORES_ESPERADOS.md` con los valores que debe mostrar cada visual del dashboard, para una partición de la data raw. Sirve para validar el dashboard cada vez que llega data nueva.

El script construye las 15 tablas de la capa con el **mismo código del job de Glue** (`ciclo_efectivo_devoluciones_cdk/glue_jobs/analytics/lib`), leyendo los parquet locales de la carpeta `Tablas`. Después calcula cada sección: medidas base, desgloses de la página Resumen, Gestión, Ejecutivos, Calidad de cartas y las pruebas del buscador.

### Requisitos

- El entorno virtual del CDK (`ciclo_efectivo_devoluciones_cdk/.venv`), que ya tiene `pyspark`.
- Java instalado (Spark lo necesita). Hoy está Java 21.
- `pandas` y `pyarrow`. El `.venv` del CDK no los trae. Hay dos formas de instalarlos:
  - En una carpeta aparte, sin tocar el `.venv` (así está hoy):

    ```powershell
    ciclo_efectivo_devoluciones_cdk\.venv\Scripts\python.exe -m pip install --target $env:TEMP\pdlibs pandas pyarrow
    ```

    El script busca esa carpeta en `%TEMP%\pdlibs`. Para usar otra, define la variable `DEVOLUCIONES_LIBS` con su ruta.
  - Directo en el `.venv`: `ciclo_efectivo_devoluciones_cdk\.venv\Scripts\python.exe -m pip install pandas pyarrow`.

### Datos de entrada

Los parquet van en `Tablas/{tabla}/{año}/{mes}/{día}/{corrida}/*.parquet`, igual que en el bucket raw. Por ejemplo:

```
Tablas/invoice_cases/2026/12/01/run_06/invoice_cases.parquet
```

Se necesitan las 11 tablas raw que lee el job: `invoice_cases`, `invoices`, `return_letters`, `case_history`, `workflow_states`, `reason_types`, `insurance_companies`, `insurance_blueprints`, `sites`, `temp_users` e `invoice_drafts`. Como el job de Glue, el script lee cualquier corrida del día indicado.

### Uso

Desde la raíz del proyecto (`Auna-Ciclo-Efectivo`):

```powershell
ciclo_efectivo_devoluciones_cdk\.venv\Scripts\python.exe capa_analitica\scripts\valores_esperados.py --particion 2026/12/01/run_06
```

Opciones:

| Opción | Uso |
|---|---|
| `--particion` | Obligatoria. `año/mes/día/corrida`. La fecha de corte sale de aquí. |
| `--tablas` | Carpeta de los parquet. Por defecto `Tablas`. |
| `--salida` | Archivo de salida. Por defecto `capa_analitica/VALORES_ESPERADOS.md`. Para no reemplazar el actual, indica otro archivo. |

Tarda unos 3 a 5 minutos. Al terminar imprime `Escrito: <archivo>`.

**El archivo de salida se reemplaza completo.** Las notas que se hayan escrito a mano en `VALORES_ESPERADOS.md` se pierden. Si quieres conservarlas, usa `--salida` con otro nombre y compara.

### Por qué lee con pandas y no con Spark

En Windows, `spark.read.parquet` sobre archivos locales falla si no está `hadoop.dll` (en `C:\hadoop\bin` solo está `winutils.exe`). El script lee cada parquet con pandas y lo pasa a Spark con Arrow, que no necesita lanzar procesos de Python. Las transformaciones son las mismas del job.

### Cuando el dashboard cambie

Si se agrega o cambia una medida o un visual en `construyendo_dashboard.md`, hay que agregar o ajustar la sección correspondiente en el script (una función `seccion_*` por bloque).
