param(
  [Parameter(Mandatory)][string]$Clasif,   # carpeta de la clasificación (clasificacion.jsonl)
  [string]$Prefijo = '',                   # ej. I202607 ; se antepone a cada id de -Si y -No
  [string]$Si = '', [string]$No = '',      # marcas leídas del localStorage de revision.html
  [int]$PrimerM = 0,                       # primer M libre; solo con -Copiar
  [switch]$Copiar,                         # arma a-drive.csv y copia al Drive (usa decisiones.csv ya guardado)
  [string]$Base = "$env:LOCALAPPDATA\CasaZaru\fototeca\icloud"
)
# Sin -Copiar: guarda decisiones.csv y compara las aprobadas entre sí y contra todo lo ya copiado de iCloud (rafagas.jpg).
# Con -Copiar: numera y copia con 6-a-drive.ps1. Nunca mueve ni borra originales.
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Drawing, System.Web.Extensions
$ser = New-Object System.Web.Script.Serialization.JavaScriptSerializer; $ser.MaxJsonLength = [int]::MaxValue
$cl = [ordered]@{}; Get-Content "$Clasif\clasificacion.jsonl" -Encoding UTF8 | % { $o = $ser.DeserializeObject($_); if ($o['id'] -ne '_grupo') { $cl[$o['id']] = $o } }

if (-not $Copiar) {
  $mSi = @{}; $mNo = @{}; $Si -split '\s+' | ? { $_ } | % { $mSi["$Prefijo$_"] = 1 }; $No -split '\s+' | ? { $_ } | % { $mNo["$Prefijo$_"] = 1 }
  $util = @($cl.Values | ? { $_['zaru'] -eq 'sí' -and $_['uso'] -ne 'descartar' -and [int]$_['calidad'] -ge 2 } | % { $_['id'] })
  $duda = @($cl.Values | ? { $_['zaru'] -eq 'duda' -and $_['uso'] -ne 'descartar' } | % { $_['id'] })
  $vistos = @{}; $util + $duda | % { $vistos[$_] = 1 }; $raros = @(@($mSi.Keys) + @($mNo.Keys) | ? { -not $vistos[$_] })
  if ($raros) { throw "marcas que no calzan: $($raros -join ' ')" }
  $out = @(); $sin = @()
  foreach ($i in $util) { $out += if ($mNo[$i]) { "$i,no" } else { "$i,si" } }
  foreach ($i in $duda) { if ($mSi[$i]) { $out += "$i,si" } elseif ($mNo[$i]) { $out += "$i,no" } else { $sin += $i } }
  $out | Set-Content "$Clasif\decisiones.csv" -Encoding UTF8
  "útiles $($util.Count)  dudosas $($duda.Count)  ->  entran $(@($out -like '*,si').Count)  no $(@($out -like '*,no').Count)  dudosas sin marcar $($sin.Count) $($sin -join ' ')"
}
$nuevas = @(Import-Csv "$Clasif\decisiones.csv" -Header id, d | ? { $_.d -eq 'si' } | % { $_.id } | Sort-Object)

function Mini($id) {
  $t = $id.Substring(1, $id.IndexOf('-') - 1); $t = $t.Substring(0, 4) + '-' + $t.Substring(4); $d = "$Base\$t\mini"
  $f = "$d\$id.jpg"; if (Test-Path $f) { return $f }; (Get-ChildItem $d -Filter "$($id)_*.jpg" | Sort-Object Name | select -First 1).FullName
}

if (-not $Copiar) {
  Add-Type -ReferencedAssemblies System.Drawing -TypeDefinition @"
using System; using System.Drawing;
public static class CmpMini {
  public static int[] Vec(string f) { using (var im = Image.FromFile(f)) using (var bm = new Bitmap(24, 24)) using (var g = Graphics.FromImage(bm)) {
    int l = Math.Min(im.Width, im.Height); g.DrawImage(im, new Rectangle(0, 0, 24, 24), new Rectangle((im.Width - l) / 2, (im.Height - l) / 2, l, l), GraphicsUnit.Pixel);
    var a = new int[1728]; int k = 0; for (int y = 0; y < 24; y++) for (int x = 0; x < 24; x++) { var p = bm.GetPixel(x, y); a[k++] = p.R; a[k++] = p.G; a[k++] = p.B; } return a; } }
  public static double Dif(int[] a, int[] b) { double s = 0; for (int i = 0; i < 1728; i++) s += Math.Abs(a[i] - b[i]); return s / 1728; }
}
"@
  $ant = @(Get-ChildItem $Base -Directory | ? { $_.FullName -ne (Resolve-Path $Clasif).Path -and (Test-Path "$($_.FullName)\a-drive.csv") } | % { Import-Csv "$($_.FullName)\a-drive.csv" | % { $_.id } })
  $todas = $nuevas + $ant; $v = @{}; foreach ($i in $todas) { $v[$i] = [CmpMini]::Vec((Mini $i)) }
  $res = @(); for ($i = 0; $i -lt $nuevas.Count; $i++) { for ($j = $i + 1; $j -lt $todas.Count; $j++) { $d = [CmpMini]::Dif($v[$todas[$i]], $v[$todas[$j]]); if ($d -lt 20) { $res += [pscustomobject]@{ a = $todas[$i]; b = $todas[$j]; dif = [math]::Round($d, 1) } } } }
  $res = @($res | Sort-Object dif); $res | Export-Csv "$Clasif\rafagas.csv" -NoTypeInformation -Encoding UTF8
  "comparadas contra $($ant.Count) ya copiadas; parejas parecidas: $($res.Count)"
  $pp = @($res | select -First 30)
  if ($pp.Count) {
    $bm = New-Object System.Drawing.Bitmap 1500, ([int](210 * [math]::Ceiling($pp.Count / 3))); $g = [System.Drawing.Graphics]::FromImage($bm); $g.Clear([System.Drawing.Color]::White); $fu = New-Object System.Drawing.Font 'Arial', 10
    for ($i = 0; $i -lt $pp.Count; $i++) {
      $cx = ($i % 3) * 500; $cy = [math]::Floor($i / 3) * 210; $q = 0
      foreach ($id in $pp[$i].a, $pp[$i].b) { $im = [System.Drawing.Image]::FromFile((Mini $id)); $k = [math]::Min(235 / $im.Width, 180 / $im.Height); $g.DrawImage($im, [int]($cx + 5 + $q * 245), [int]($cy + 20), [int]($im.Width * $k), [int]($im.Height * $k)); $im.Dispose(); $q++ }
      $g.DrawString("$($i+1)) $($pp[$i].a) | $($pp[$i].b) | $($pp[$i].dif)", $fu, [System.Drawing.Brushes]::Black, [float]($cx + 5), [float]($cy + 2))
    }
    $g.Dispose(); $bm.Save("$Clasif\rafagas.jpg", [System.Drawing.Imaging.ImageFormat]::Jpeg); $bm.Dispose()
  }
  return
}

if ($PrimerM -le 0) { throw 'falta -PrimerM' }
$usados = @(Get-ChildItem $Base -Directory | ? { $_.FullName -ne (Resolve-Path $Clasif).Path -and (Test-Path "$($_.FullName)\a-drive.csv") } | % { Import-Csv "$($_.FullName)\a-drive.csv" | % { [int]$_.mid.Substring(1) } })
$max = ($usados | Measure-Object -Maximum).Maximum; if ($PrimerM -le $max) { throw "M$PrimerM ya está usado; el mayor es M$max" }
$li = @{}; Get-ChildItem $Base -Directory | ? { Test-Path "$($_.FullName)\lista.csv" } | % { Import-Csv "$($_.FullName)\lista.csv" | % { $li[$_.id] = $_ } }
$ti = (Get-Culture).TextInfo; $n = $PrimerM
$filas = @(foreach ($id in $nuevas) {
  $l = $li[$id]; $anio = $id.Substring(1, 4); $prod = $ti.ToTitleCase([string]$cl[$id]['producto']); if (-not $prod) { $prod = 'Otro' }; $prod = $prod -replace '[<>:"/\\|?*]', '-'
  [pscustomobject]@{ id = $id; mid = "M$n"; origen = $l.ruta; destino = "G:\Mi unidad\Casa Zaru\Biblioteca\iCloud\$anio\1 Utiles\$prod\${anio}_M$n$([IO.Path]::GetExtension($l.ruta).ToLower())"; bytes = $l.bytes }; $n++
})
$choque = @($filas | ? { Test-Path -LiteralPath $_.destino }); if ($choque) { throw "ya existen $($choque.Count) destinos" }
$filas | Export-Csv "$Clasif\a-drive.csv" -NoTypeInformation -Encoding UTF8
"filas $($filas.Count)  $($filas[0].mid)..$($filas[-1].mid)  videos $(@($filas | ? { $_.origen -match '(?i)\.(mov|mp4|m4v)$' }).Count)  {0:N0} MB" -f (($filas | Measure-Object bytes -Sum).Sum / 1MB)
& "$PSScriptRoot\6-a-drive.ps1" -Plan "$Clasif\a-drive.csv" -Log "$Clasif\a-drive-log.csv"