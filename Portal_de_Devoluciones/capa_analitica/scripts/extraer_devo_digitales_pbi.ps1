<#
Extrae la tabla 2_Devo_Digitales de dos tableros abiertos en Power BI Desktop y la guarda en CSV.
Paso 1 de la validacion "Excel del tablero PRD vs portal (datalake)". El paso 2 es
comparar_devo_digitales.py (este script lo llama al final).

Uso (PowerShell, con los dos .pbix abiertos en Power BI Desktop):
  .\extraer_devo_digitales_pbi.ps1 -Fecha 28-12-26 `
      -PbixPrd "4. Devoluciones 28-12-26.pbix" `
      -PbixDatalake "Mejoras Migracion tablero Devoluciones.pbix"

Como funciona:
  - Busca el proceso PBIDesktop cuya linea de comandos contiene el nombre del .pbix, toma su
    proceso hijo msmdsrv (modelo local) y su puerto. No hay puertos fijos: cambian en cada apertura.
  - Se conecta con Microsoft.PowerBI.AdomdClient.dll (viene con Power BI Desktop) y ejecuta DAX.
  - No incluye "Detalle de observacion" ni datos de pacientes.
  - Solo lee los modelos; no modifica nada en los tableros.

Salida: carpeta _tmp_diferencias\ (junto a este script) con prd_<fecha>.csv y datalake_<fecha>.csv.
#>
param(
    [Parameter(Mandatory)] [string] $Fecha,
    [Parameter(Mandatory)] [string] $PbixPrd,
    [Parameter(Mandatory)] [string] $PbixDatalake,
    [string] $Salida = (Join-Path $PSScriptRoot '_tmp_diferencias'),
    [switch] $SoloExtraer
)
$ErrorActionPreference = 'Stop'

# DLL de ADOMD dentro de la instalacion de Power BI Desktop (Store o MSI).
$exe = (Get-CimInstance Win32_Process -Filter "Name='PBIDesktop.exe'" | Select-Object -First 1).ExecutablePath
if (-not $exe) { throw 'Power BI Desktop no esta abierto.' }
$dll = Join-Path (Split-Path $exe) 'Microsoft.PowerBI.AdomdClient.dll'
try { Add-Type -Path $dll } catch { }   # LoaderExceptions esperadas; el tipo igual queda cargado

function Get-PuertoModelo([string] $pbix) {
    $pbi = Get-CimInstance Win32_Process -Filter "Name='PBIDesktop.exe'" |
        Where-Object { $_.CommandLine -like "*$pbix*" } | Select-Object -First 1
    if (-not $pbi) { throw "No hay un Power BI Desktop abierto con '$pbix'." }
    $srv = Get-CimInstance Win32_Process -Filter "Name='msmdsrv.exe' AND ParentProcessId=$($pbi.ProcessId)" |
        Select-Object -First 1
    $port = Get-NetTCPConnection -State Listen -OwningProcess $srv.ProcessId |
        Where-Object LocalAddress -eq '127.0.0.1' | Select-Object -First 1 -ExpandProperty LocalPort
    if (-not $port) { throw "No se encontro el puerto del modelo de '$pbix'." }
    $port
}

function Invoke-Dax([int] $port, [string] $dax) {
    $c = New-Object Microsoft.AnalysisServices.AdomdClient.AdomdConnection("Data Source=localhost:$port")
    $c.Open()
    try {
        $cmd = $c.CreateCommand(); $cmd.CommandText = $dax; $cmd.CommandTimeout = 600
        $r = $cmd.ExecuteReader()
        $cols = 0..($r.FieldCount - 1) | ForEach-Object { $r.GetName($_) -replace '^\[|\]$', '' }
        while ($r.Read()) {
            $o = [ordered]@{}
            for ($i = 0; $i -lt $cols.Count; $i++) {
                $v = $r.GetValue($i)
                if ($v -is [DBNull] -or $null -eq $v) { $o[$cols[$i]] = '' }
                elseif ($v -is [datetime]) { $o[$cols[$i]] = $v.ToString('yyyy-MM-dd') }
                elseif ($v -is [double] -or $v -is [decimal]) { $o[$cols[$i]] = ([decimal]$v).ToString('0.00####', [Globalization.CultureInfo]::InvariantCulture) }
                else { $o[$cols[$i]] = [string]$v }
            }
            [pscustomobject]$o
        }
        $r.Close()
    } finally { $c.Close() }
}

# Columnas comparadas. Los nombres de columna son los mismos en ambos modelos (el del datalake los renombra en Power Query).
$dax = @'
EVALUATE SELECTCOLUMNS('2_Devo_Digitales',
  "factura", [Factura], "encuentro", [Encuentro],
  "tipo_devolucion", [Tipo Devolución],
  "estado_sap", [Estado SAP Actual],
  "fecha_recepcion_factura", [Fecha de Recepción de factura],
  "fecha_carta_iafas", [Fecha de Carta de la IAFAS],
  "importe_con_igv", [Importe (con IGV)],
  "aseguradora", [Aseguradora],
  "sede", [Sede], "sociedad", [Sociedad])
'@

New-Item -ItemType Directory -Force $Salida | Out-Null
foreach ($x in @(@('prd', $PbixPrd), @('datalake', $PbixDatalake))) {
    $port = Get-PuertoModelo $x[1]
    $filas = @(Invoke-Dax $port $dax)
    $ruta = Join-Path $Salida "$($x[0])_$Fecha.csv"
    $filas | Export-Csv $ruta -NoTypeInformation -Encoding UTF8
    Write-Host ("{0}: {1} filas (puerto {2}) -> {3}" -f $x[0], $filas.Count, $port, $ruta)
}

if (-not $SoloExtraer) {
    python (Join-Path $PSScriptRoot 'comparar_devo_digitales.py') --fecha $Fecha --entrada $Salida
}
