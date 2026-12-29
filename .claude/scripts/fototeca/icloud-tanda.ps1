param(
  [Parameter(Mandatory)][string]$Zip,          # el .zip que bajó icloud.com ("Originales sin modificar")
  [Parameter(Mandatory)][string]$Tanda,        # ej. 2026-11
  [string]$Base = "$env:LOCALAPPDATA\CasaZaru\fototeca\icloud",
  [switch]$BorrarZip                           # borra el zip SOLO si todo se extrajo con el mismo tamaño
)
# Una tanda de iCloud: extrae el zip, saca lo que no sirve gratis (capturas PNG, .AAE, el video corto de
# los Live Photos), arma lista.csv, miniaturas y repetidas contra la Fototeca. No clasifica ni publica.
# Los originales siguen en iCloud: lo extraído es una copia de trabajo.
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.IO.Compression.FileSystem
$dir  = Join-Path $Base $Tanda
$orig = Join-Path $dir 'orig'
New-Item -ItemType Directory -Force $orig | Out-Null

# 1) extraer y verificar
$z = [IO.Compression.ZipFile]::OpenRead($Zip)
try {
  $esperado = @{}
  foreach ($e in $z.Entries) {
    if (-not $e.Name) { continue }
    $dest = Join-Path $orig $e.Name
    if ((Test-Path $dest) -and (Get-Item $dest).Length -eq $e.Length) { $esperado[$e.Name] = $e.Length; continue }
    if (Test-Path $dest) { $dest = Join-Path $orig ("{0}_{1}{2}" -f [IO.Path]::GetFileNameWithoutExtension($e.Name), $e.Crc32, [IO.Path]::GetExtension($e.Name)) }
    [IO.Compression.ZipFileExtensions]::ExtractToFile($e, $dest, $true)
    (Get-Item $dest).LastWriteTime = $e.LastWriteTime.DateTime
    $esperado[(Split-Path $dest -Leaf)] = $e.Length
  }
} finally { $z.Dispose() }
$malos = @($esperado.GetEnumerator() | ? { -not (Test-Path (Join-Path $orig $_.Key)) -or (Get-Item (Join-Path $orig $_.Key)).Length -ne $_.Value })
"extraídos: $($esperado.Count)   con problema: $($malos.Count)"
if ($BorrarZip -and $malos.Count -eq 0) { Remove-Item $Zip; 'zip borrado (verificado)' }

# 2) lista con filtros gratis
$todos = Get-ChildItem $orig -File
$bases = @{}; $todos | ? { $_.Extension -match '(?i)^\.(heic|jpe?g)$' } | % { $bases[$_.BaseName.ToUpper()] = 1 }
# lo que ya entró en otra tanda (las tandas se tocan en los bordes): mismo nombre y tamaño
$previas = @{}
Get-ChildItem $Base -Directory | ? { $_.Name -ne $Tanda -and (Test-Path (Join-Path $_.FullName 'lista.csv')) } | % {
  Import-Csv (Join-Path $_.FullName 'lista.csv') | % { $previas["$(Split-Path $_.ruta -Leaf)|$($_.bytes)"] = 1 } }
$filas = New-Object System.Collections.ArrayList; $fuera = @{ aae=0; captura=0; live=0; otro=0; otra_tanda=0 }; $n = 0
foreach ($f in ($todos | Sort-Object LastWriteTime, Name)) {
  $x = $f.Extension.ToLower()
  if ($x -eq '.aae') { $fuera.aae++; continue }
  if ($x -eq '.png') { $fuera.captura++; continue }                       # capturas del iPhone
  if ($x -match '^\.(mov|mp4)$' -and $bases[$f.BaseName.ToUpper()]) { $fuera.live++; continue }   # parte de video de un Live Photo
  if ($x -notmatch '^\.(heic|jpe?g|mov|mp4|m4v|webp)$') { $fuera.otro++; continue }
  if ($previas["$($f.Name)|$($f.Length)"]) { $fuera.otra_tanda++; continue }
  $n++
  $tipo = if ($x -match 'mov|mp4|m4v') { 'video' } else { 'foto' }
  [void]$filas.Add([pscustomobject]@{ id = ('I{0}-{1:D4}' -f $Tanda.Replace('-',''), $n); tipo = $tipo; ruta = $f.FullName; bytes = $f.Length; fecha = $f.LastWriteTime.ToString('yyyy-MM-dd HH:mm') })
}
$lista = Join-Path $dir 'lista.csv'
$filas | Export-Csv $lista -NoTypeInformation -Encoding UTF8
"lista: $($filas.Count) ($(@($filas | ? tipo -eq 'video').Count) videos)   fuera: aae $($fuera.aae), capturas $($fuera.captura), live $($fuera.live), otro $($fuera.otro), ya en otra tanda $($fuera.otra_tanda)"

# 3) miniaturas y repetidas con los programas de siempre
& "$PSScriptRoot\2-miniaturas.ps1" -Lista $lista -OutDir (Join-Path $dir 'mini')
& "$PSScriptRoot\4-repetidas.ps1" -Lista $lista -Mini (Join-Path $dir 'mini') -Out (Join-Path $dir 'repetidas.csv')
"Libre C: {0:N1} GB" -f ((Get-PSDrive C).Free / 1GB)
