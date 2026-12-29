param([string]$Base = "$env:LOCALAPPDATA\CasaZaru\fototeca\camara-nikon", [double]$Parecido = 0.93, [double]$Color = 0.012, [int]$Segundos = 180, [switch]$Muestra)
# Agrupa las tomas casi iguales (misma sesión, seguidas en el tiempo) y arma datos.js + index.html.
# La primera de cada grupo es la mejor: más nítida y menos quemada. No borra ni descarta ninguna.
$ErrorActionPreference = 'Stop'
Add-Type -ReferencedAssemblies System.Drawing -TypeDefinition @'
using System; using System.Drawing;
public static class Par {
  public static double[] Vec(string h){ var a=new double[h.Length/2]; double m=0; for(int i=0;i<a.Length;i++){a[i]=Convert.ToInt32(h.Substring(2*i,2),16);m+=a[i];} m/=a.Length; double s=0; for(int i=0;i<a.Length;i++){a[i]-=m;s+=a[i]*a[i];} s=Math.Sqrt(s)+1e-6; for(int i=0;i<a.Length;i++)a[i]/=s; return a; }
  // proporción de color por zona (12x12): no cambia con la exposición, sí con la madera
  public static double[] Tono(string f){ using(var im=Image.FromFile(f)) using(var b=new Bitmap(12,12)) using(var g=Graphics.FromImage(b)){ g.InterpolationMode=System.Drawing.Drawing2D.InterpolationMode.HighQualityBilinear; g.DrawImage(im,0,0,12,12); var a=new double[288]; int k=0; for(int y=0;y<12;y++)for(int x=0;x<12;x++){var p=b.GetPixel(x,y); double s=p.R+p.G+p.B+1; a[k++]=p.R/s; a[k++]=p.B/s;} return a; } }
  public static double Dif(double[] a,double[] b){ double s=0; for(int i=0;i<a.Length;i++) s+=Math.Abs(a[i]-b[i]); return s/a.Length; }
  public static double Cor(double[] a,double[] b){ double s=0; for(int i=0;i<a.Length;i++) s+=a[i]*b[i]; return s; }
}
'@
$med = @{}; Get-ChildItem "$Base\medidas-*.csv" | ForEach-Object { Import-Csv $_.FullName | ForEach-Object { $med[$_.id] = $_ } }
$piezas = @(Import-Csv "$Base\piezas.csv"); $falta = @($piezas | Where-Object { $_.tipo -eq 'foto' -and -not $med[$_.id] })
if ($falta) { "OJO: $($falta.Count) fotos sin medir, quedan solas: $(($falta | Select-Object -First 5).id -join ', ')" }
$D = @(); $ng = 0
foreach ($s in $piezas | Group-Object sesion | Sort-Object Name) {
  $grupos = New-Object Collections.ArrayList; $act = $null; $ult = $null; $pri = $null; $tu = $null; $cp = $null
  foreach ($f in $s.Group | Where-Object tipo -eq 'foto' | Sort-Object fecha, id) {
    $t = [datetime]$f.fecha; $v = if ($med[$f.id]) { [Par]::Vec($med[$f.id].vec) } else { $null }
    $c = [Par]::Tono("$Base\m\$($f.id).jpg")
    $junta = $act -and $v -and $ult -and ($t - $tu).TotalSeconds -le $Segundos -and [Par]::Cor($v, $ult) -ge $Parecido -and [Par]::Cor($v, $pri) -ge ($Parecido - 0.03) -and [Par]::Dif($c, $cp) -le $Color
    if ($junta) { [void]$act.Add($f) } else { $act = New-Object Collections.ArrayList; [void]$act.Add($f); [void]$grupos.Add($act); $pri = $v; $cp = $c }
    $ult = $v; $tu = $t
  }
  $g = @()
  foreach ($x in $grupos) { $o = @($x | Sort-Object { if ($med[$_.id]) { - [double]$med[$_.id].nitidez * (1 - [math]::Min(0.9, 2 * [double]$med[$_.id].quemada)) } else { 0 } }); $g += , @($o | ForEach-Object { [ordered]@{ i = $_.id } }) }
  foreach ($x in $s.Group | Where-Object tipo -eq 'video' | Sort-Object fecha, id) { $g += , @([ordered]@{ i = $x.id; v = 1 }) }
  $ng += $g.Count
  $D += [ordered]@{ s = $s.Name; g = $g }
}
$js = 'const D=' + (ConvertTo-Json -InputObject $D -Depth 6 -Compress) + ';'
[IO.File]::WriteAllText("$Base\datos.js", $js, (New-Object Text.UTF8Encoding $false))
Copy-Item "$PSScriptRoot\camara-pagina.html" "$Base\index.html" -Force
"piezas $($piezas.Count) -> $ng a la vista"
$D | ForEach-Object { "  $($_.s): $(@($_.g).Count) de $((@($_.g) | ForEach-Object { @($_).Count } | Measure-Object -Sum).Sum)" }
if ($Muestra) {   # hoja con los grupos más grandes, para revisar a ojo que no junte fotos distintas
  Add-Type -AssemblyName System.Drawing; $gs = New-Object Collections.ArrayList; foreach ($x in $D) { foreach ($y in $x.g) { if (@($y).Count -gt 1) { [void]$gs.Add(@($y)) } } }; "grupos con parecidas: $($gs.Count)"
  $ord = 0..($gs.Count - 1) | Sort-Object { - $gs[$_].Count }; $ix = @($ord | Select-Object -First 12) + @($ord | Select-Object -Skip 12 | Get-Random -Count ([math]::Min(24, [math]::Max(1, $gs.Count - 12))) -SetSeed 3); $sel = foreach ($i in $ix) { , $gs[$i] }
  $bm = New-Object Drawing.Bitmap 1560, (36 * 90); $gr = [Drawing.Graphics]::FromImage($bm); $gr.Clear([Drawing.Color]::White)
  for ($r = 0; $r -lt $sel.Count; $r++) { $k = 0; foreach ($p in @($sel[$r]) | Select-Object -First 13) { $im = [Drawing.Image]::FromFile("$Base\m\$($p.i).jpg"); $e = [math]::Min(118 / $im.Width, 86 / $im.Height); $gr.DrawImage($im, [int]($k * 120), [int]($r * 90), [int]($im.Width * $e), [int]($im.Height * $e)); $im.Dispose(); $k++ } }
  $gr.Dispose(); $bm.Save("$Base\grupos-muestra.jpg", [Drawing.Imaging.ImageFormat]::Jpeg); $bm.Dispose()
}
