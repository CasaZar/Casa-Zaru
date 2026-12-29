param(
  [Parameter(Mandatory)][string]$Clasif,      # carpeta de la clasificación (clasificacion.jsonl + a-drive.csv ya copiado al Drive)
  [Parameter(Mandatory)][int]$Hoja,           # primera hoja sNN libre
  [Parameter(Mandatory)][string]$DatosBase,   # datos-2.json vigente (el que está en el bucket)
  [string]$Base = "$env:LOCALAPPDATA\CasaZaru\fototeca\icloud",
  [switch]$SinDrive                           # arma igual aunque falten ids de Drive (solo para probar)
)
# Arma las hojas sNN.jpg y el datos-2.json nuevo con las piezas de iCloud de a-drive.csv. No toca el bucket ni el Drive.
# Los ids de Drive salen de metadata_sqlite_db: hay que esperar a que Drive suba los archivos.
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Drawing, System.Web.Extensions
$ser = New-Object System.Web.Script.Serialization.JavaScriptSerializer; $ser.MaxJsonLength = [int]::MaxValue
$out = Join-Path $Clasif 'publicar'; New-Item -ItemType Directory -Force $out | Out-Null

$cl = @{}; Get-Content (Join-Path $Clasif 'clasificacion.jsonl') -Encoding UTF8 | % { $o = $ser.DeserializeObject($_); if ($o['id'] -ne '_grupo') { $cl[$o['id']] = $o } }
$plan = @(Import-Csv (Join-Path $Clasif 'a-drive.csv') | Sort-Object mid)
$datos = Get-Content -Raw $DatosBase -Encoding UTF8 | ConvertFrom-Json
$ya = @{}; $datos.items | % { $ya[$_.id] = 1 }
$rep = @($plan | ? { $ya[$_.mid] }); if ($rep) { throw "ya están en datos-2.json: $($rep.mid -join ' ')" }

$sq = "$PSScriptRoot\..\sqlite-lectura.ps1"
$db = (Get-ChildItem "$env:LOCALAPPDATA\Google\DriveFS" -Directory | ? { Test-Path "$($_.FullName)\metadata_sqlite_db" } | select -First 1).FullName + '\metadata_sqlite_db'
$dr = @{}; $nombres = ($plan | % { "'" + (Split-Path $_.destino -Leaf) + "'" }) -join ','
& $sq -Db $db -Sql "select local_title t, id from items where is_folder=0 and local_title in ($nombres)" | % { if ($_.id -notlike 'local*') { $dr[$_.t] = $_.id } }
$faltan = @($plan | ? { -not $dr[(Split-Path $_.destino -Leaf)] })
if ($faltan -and -not $SinDrive) { throw "Drive todavía no sube $($faltan.Count) de $($plan.Count). Esperar y repetir." }

function Mini($id) {
  $t = $id.Substring(1, $id.IndexOf('-') - 1); $t = $t.Substring(0,4) + '-' + $t.Substring(4); $m = Join-Path $Base "$t\mini"
  $f = Join-Path $m "$id.jpg"; if (Test-Path $f) { return $f }
  $cu = @(Get-ChildItem $m -Filter "$($id)_*.jpg" | Sort-Object Name); $cu[[math]::Floor(($cu.Count - 1) / 2)].FullName
}
$log = @{}; Get-ChildItem $Base -Directory | ? { Test-Path "$($_.FullName)\mini\_log.csv" } | % { Import-Csv "$($_.FullName)\mini\_log.csv" | % { $log[$_.id] = $_ } }

$jpg = [System.Drawing.Imaging.ImageCodecInfo]::GetImageEncoders() | ? { $_.MimeType -eq 'image/jpeg' }
$ep = New-Object System.Drawing.Imaging.EncoderParameters 1; $ep.Param[0] = New-Object System.Drawing.Imaging.EncoderParameter([System.Drawing.Imaging.Encoder]::Quality, [long]72)
$nuevos = New-Object System.Collections.Generic.List[object]
for ($s = 0; $s * 100 -lt $plan.Count; $s++) {
  $bm = New-Object System.Drawing.Bitmap 2800, 2800; $g = [System.Drawing.Graphics]::FromImage($bm)
  $g.Clear([System.Drawing.Color]::FromArgb(235,232,226)); $g.InterpolationMode = 'HighQualityBicubic'
  for ($k = 0; $k -lt 100 -and ($s * 100 + $k) -lt $plan.Count; $k++) {
    $a = $plan[$s * 100 + $k]; $c = $cl[$a.id]; $x = $k % 10; $y = [math]::Floor($k / 10)
    $im = [System.Drawing.Image]::FromFile((Mini $a.id)); $l = [math]::Min($im.Width, $im.Height)
    $g.DrawImage($im, (New-Object System.Drawing.Rectangle ($x*280), ($y*280), 280, 280), (New-Object System.Drawing.Rectangle ([int](($im.Width-$l)/2)), ([int](($im.Height-$l)/2)), $l, $l), [System.Drawing.GraphicsUnit]::Pixel); $im.Dispose()
    $nom = Split-Path $a.destino -Leaf
    $tipo = if ($a.origen -match '(?i)\.(mp4|mov|m4v)$') { 'video' } else { 'foto' }
    $et = @(); if ($c['etiquetas']) { $et = @($c['etiquetas']) }; $et += 'icloud'
    $nuevos.Add([ordered]@{ id=$a.mid; tipo=$tipo; producto=[string]$c['producto']; madera=[string]$c['madera']; confianza=[string]$c['confianza']; etapa=[string]$c['etapa']
      ambiente=[string]$c['ambiente']; forma=[string]$c['forma']; uso=[string]$c['uso']; calidad=[int]$c['calidad']; ia=[string]$c['ia']; ia_nota=''
      orientacion=[string]$c['orientacion']; personas=[bool]$c['personas']; descripcion=[string]$c['descripcion']; gancho=''; que_pasa=''; tipo_video=''
      etiquetas=$et; dur=[int]("0" + $log[$a.id].duracion_s); nombre=$nom
      ruta=('Casa Zaru\' + ((Split-Path $a.destino -Parent) -replace '^G:\\Mi unidad\\Casa Zaru\\', '')); drive=[string]$dr[$nom]
      s=$Hoja + $s; x=$x; y=$y; anio=$nom.Substring(0,4) })
  }
  $g.Dispose(); $bm.Save((Join-Path $out ('s{0:D2}.jpg' -f ($Hoja + $s))), $jpg, $ep); $bm.Dispose()
}
$todos = New-Object System.Collections.Generic.List[object]
$datos.items | % { $todos.Add($_) }; $nuevos | % { $todos.Add($_) }
$json = [ordered]@{ meta = $datos.meta; items = $todos } | ConvertTo-Json -Depth 6 -Compress
[IO.File]::WriteAllText((Join-Path $out 'datos-2.json'), $json, [Text.UTF8Encoding]::new($false))
$chk = Get-Content -Raw (Join-Path $out 'datos-2.json') -Encoding UTF8 | ConvertFrom-Json
"antes: $($datos.items.Count)  ahora: $($chk.items.Count)  nuevos: $($nuevos.Count)  hojas: s$Hoja..s$($Hoja+$s-1)  sin Drive: $($faltan.Count)  datos-2.json: {0:N0} KB" -f ((Get-Item (Join-Path $out 'datos-2.json')).Length / 1KB)
