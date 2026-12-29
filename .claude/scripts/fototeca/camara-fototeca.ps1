param([string]$Base="$env:LOCALAPPDATA\CasaZaru\fototeca\camara-nikon")
# Arma las hojas cNN.jpg y camara.json (el índice de la cámara para «Listas para anuncios» de la Fototeca).
# No sube nada ni toca el Drive. Los ids de Drive salen de drive-ids.csv (nombre, id, carpeta).
# Fuera a propósito: 107D3500__DSC0445 a 0447 (traen datos de un cliente).
$ErrorActionPreference='Stop'
Add-Type -AssemblyName System.Drawing
$out="$Base\publicar";[void](New-Item -ItemType Directory -Force $out)
$pz=[ordered]@{};Import-Csv "$Base\piezas.csv"|Sort-Object fecha,id|Where-Object{$_.id -notmatch '107D3500_+DSC_?044[567]$'}|ForEach-Object{$pz[$_.id]=$_}
$dr=@{};Import-Csv "$Base\drive-ids.csv"|ForEach-Object{$dr["$($_.pa)|$($_.t)"]=$_.id}
$marca=@{};(Get-Content "$Base\marcas.json" -Raw -Encoding UTF8|ConvertFrom-Json).marcas.PSObject.Properties.Name|ForEach-Object{$marca[$_]=1}
# cabeza de cada grupo de tomas casi iguales (la primera de datos.js); una marcada por Tomás va siempre a la vista
$js=(Get-Content "$Base\datos.js" -Raw -Encoding UTF8) -replace '^\s*const D=','' -replace ';\s*$',''
$cab=@{};foreach($s in ($js|ConvertFrom-Json)){foreach($g in $s.g){$g=@($g);for($k=1;$k -lt $g.Count;$k++){if(!$marca[$g[$k].i]){$cab[$g[$k].i]=$g[0].i}}}}
function Cid($id){if($id -notmatch '^(\d{3})D3500_+DSC_?(\d{4})$'){throw "id raro: $id"};"C$($Matches[1])-$($Matches[2])"}
function Grupo($id,$s){$n=[int]$id.Substring($id.Length-4);$c=$id.Substring(0,3)
 if($c -eq '107' -and $n -ge 462 -and $n -le 468){return 'Mesas'}
 if($c -eq '108' -and (($n -ge 152 -and $n -le 169) -or ($n -ge 272 -and $n -le 278))){return 'Tablas y otros'}
 if($s -match 'Escritorio'){'Escritorio'}elseif($s -match 'Puertas'){'Puertas'}elseif($s -match 'Pulido|Taller'){'Taller y embalaje'}
 elseif($s -match 'Tablas? de picar y mesa'){'Mesas'}elseif($s -match '^2025.*(Tablas|Posavasos)|^2025.*Posavasos'){'Tablas y otros'}
 elseif($s -match '2025-06-29'){'Mesas'}elseif($s -match 'mesa' -and $s -notmatch 'terraza y mesa'){'Mesas'}else{'Cubiertas'}}
$it=New-Object Collections.ArrayList
foreach($n in '0283','0285','0295','0310','0313'){[void]$it.Add([pscustomobject]@{id="C108-${n}c";tipo='foto';g='Escritorio';lista=1;p='';img="$Base\anuncios\escritorio\$n-0.jpg";drive='';b="anuncios/escritorio/$n-0.jpg";nombre="$n con fondo claro";ruta='';ses='2025-08-04 Escritorio desde arriba'})}
foreach($q in $pz.Values){$car=Split-Path (Split-Path $q.copia) -Leaf;$nom=Split-Path $q.copia -Leaf;$d=$dr["$car|$nom"];if(!$d){throw "sin id de Drive: $($q.id)"}
 $p='';if($cab[$q.id] -and $pz.Contains($cab[$q.id])){$p=Cid $cab[$q.id]}
 [void]$it.Add([pscustomobject]@{id=(Cid $q.id);tipo=$q.tipo;g=(Grupo $q.id $q.sesion);lista=[int][bool]$marca[$q.id];p=$p;img="$Base\m\$($q.id).jpg";drive=$d;b='';nombre=$nom;ruta="Casa Zaru\Biblioteca\Camara Nikon 2026-12-23\$car";ses=$q.sesion})}
$og='Escritorio','Cubiertas','Mesas','Taller y embalaje','Puertas','Tablas y otros'
$todo=@($it|Sort-Object @{e={-$_.lista}},@{e={[int][bool]$_.p}},@{e={$og.IndexOf($_.g)}},ses,id)
$jp=[Drawing.Imaging.ImageCodecInfo]::GetImageEncoders()|Where-Object MimeType -eq 'image/jpeg';$ep=New-Object Drawing.Imaging.EncoderParameters 1;$ep.Param[0]=New-Object Drawing.Imaging.EncoderParameter ([Drawing.Imaging.Encoder]::Quality),([long]72)
Get-ChildItem $out -Filter 'c??.jpg'|Remove-Item
$sal=New-Object Collections.ArrayList;$h=0
for($a=0;$a -lt $todo.Count;$a+=100){$bm=New-Object Drawing.Bitmap 2800,2800;$g=[Drawing.Graphics]::FromImage($bm);$g.Clear([Drawing.Color]::FromArgb(235,232,226));$g.InterpolationMode='HighQualityBicubic'
 for($k=0;$k -lt 100 -and $a+$k -lt $todo.Count;$k++){$q=$todo[$a+$k];$x=$k%10;$y=[int][Math]::Floor($k/10)
  $im=[Drawing.Image]::FromFile($q.img);$l=[Math]::Min($im.Width,$im.Height);$g.DrawImage($im,(New-Object Drawing.Rectangle ($x*280),($y*280),280,280),(New-Object Drawing.Rectangle ([int](($im.Width-$l)/2)),([int](($im.Height-$l)/2)),$l,$l),[Drawing.GraphicsUnit]::Pixel);$im.Dispose()
  $o=[ordered]@{id=$q.id;tipo=$q.tipo;g=$q.g;s=1000+$h;x=$x;y=$y;drive=$q.drive;nombre=$q.nombre;ses=$q.ses};if($q.p){$o.p=$q.p};if($q.b){$o.b=$q.b};if($q.ruta){$o.ruta=$q.ruta};[void]$sal.Add($o)}
 $g.Dispose();$bm.Save("$out\c$($h.ToString('00')).jpg",$jp,$ep);$bm.Dispose();$h++}
[IO.File]::WriteAllText("$out\camara.json",(ConvertTo-Json -InputObject ([ordered]@{generado=(Get-Date -Format 'yyyy-MM-dd HH:mm');items=$sal.ToArray()}) -Depth 5 -Compress),(New-Object Text.UTF8Encoding $false))
[IO.File]::WriteAllText("$out\listas.json",(ConvertTo-Json -InputObject @($todo|Where-Object lista|ForEach-Object id) -Compress),(New-Object Text.UTF8Encoding $false))
"piezas $($sal.Count) · listas $(@($todo|Where-Object lista).Count) · a la vista $(@($todo|Where-Object{!$_.p}).Count) · hojas $h · ids únicos $(@($todo.id|Sort-Object -Unique).Count) · camara.json $([int]((Get-Item "$out\camara.json").Length/1KB)) KB · MB $([Math]::Round((Get-ChildItem $out|Measure-Object Length -Sum).Sum/1MB,1))"
$todo|Group-Object g|ForEach-Object{"$($_.Name): $($_.Count), listas $(@($_.Group|Where-Object lista).Count), videos $(@($_.Group|Where-Object tipo -eq 'video').Count)"}
if($sal|Where-Object{$_.id -match 'C107-044[567]'}){throw 'se colaron las fotos con datos de un cliente'}