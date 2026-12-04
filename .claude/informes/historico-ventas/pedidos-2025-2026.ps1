# Planilla de revisión 2025-2026: una fila por venta (cliente, pedido, lo que pagó) con el detalle del taller al lado,
# semana a semana y qué falta. Es el paso previo a subir el histórico a la Gestión: se corrige en Excel y después se carga.
# Entrada: ventas-historico.csv (de consolidar.ps1), taller-historico.csv (ene-jul 2025), las hojas exportadas de
# «PEDIDOS CASA ZARU (2).xlsx» (jul 2025 -> abr 2026, con export-xlsx.ps1) y el último respaldo de Gestión en Drive.
# Salida: xlsx con nombres, correos y celulares -> Casa Zaru Planillas\historico y Drive. NUNCA al repo.
# Con -Anio 2024 arma el mismo libro para 2024: ventas sep-dic de VENTAS CASA ZARU 2024 y, para ene-ago (sin planilla
# de ventas), un pedido por cada grupo del taller (N°, o comprador + semana antes de que existiera la numeración).
param(
  [ValidateSet('2025-2026', '2024')][string]$Anio = '2025-2026',
  [string]$Taller2025 = '',                            # carpeta con los CSV de PEDIDOS CASA ZARU (2).xlsx (obligatoria en 2025-2026)
  [string]$VentasGeneral = '',
  [string]$Cartolas = '',                              # carpeta con los CSV de las cartolas BCI 7175 (Movimientos detallado)
  [string]$Pixel = '',                                 # carpeta con los CSV de PIXEL VENTAS.xlsx (fecha, correo, celular por venta)                         # carpeta con los CSV de VENTAS GENERAL 2025 - 2026 (4).xlsx (ago-sep 2025)
  [string]$Hist = 'C:\Users\dell\Casa Zaru Planillas\historico',
  [string]$Drive = 'G:\Mi unidad\Casa Zaru\Finanzas\Historico ventas',
  [string]$Respaldo = '',
  [switch]$SinDrive
)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'lib-hist.ps1')
$script:hojas = New-Object System.Collections.ArrayList
$modo24 = ($Anio -eq '2024')
if ($modo24) { $DESDE = '2024-01'; $HASTA = '2024-12' } else { $DESDE = '2025-01'; $HASTA = '2026-12' }
if (-not $modo24 -and -not $Taller2025) { throw 'Falta -Taller2025 (carpeta con los CSV de PEDIDOS CASA ZARU (2).xlsx).' }
$MESN = @{ ENE=1; FEB=2; MAR=3; ABR=4; MAY=5; JUN=6; JUL=7; AGO=8; GOS=8; SEP=9; OCT=10; NOV=11; DIC=12 }

function TxtNum($v) { $n = Num $v; if ($null -eq $n) { return '' } if ($n -eq [math]::Floor($n)) { return ([int64]$n).ToString() } return $n.ToString('0.##', $INV) }
# taller-historico.csv trae decimales con coma (0,24 / 63,5): Num los leería como 24 y 635
function NumC($v) { if ($null -eq $v) { return $null }; return (Num ("$v" -replace ',', '.')) }
function NumPedido($v) { $n = Num $v; if ($null -eq $n -or $n -le 0) { return '' } return ([int64]$n).ToString() }

# ---------- 1. Taller: piezas ----------
$piezas = New-Object System.Collections.ArrayList
# 1a. ene -> jul 2025 ya consolidado
foreach ($t in (Import-Csv "$Hist\taller-historico.csv" -Delimiter ';' -Encoding UTF8)) {
  if ($t.mes -lt $DESDE -or $t.mes -gt $HASTA -or $t.duplicado -eq '1') { continue }
  $m1 = NumC $t.medida1; $m2a = NumC $t.medida2; $ca = NumC $t.cantidad
  $med = if ($m1) { (TxtNum $m1) + $(if ($m2a) { ' x ' + (TxtNum $m2a) } else { '' }) } else { $t.medida_txt }
  $m2 = NumC $t.m2; if ($null -eq $m2 -and $m1 -and $m2a) { $m2 = $m1 * $m2a / 10000 * $(if ($ca) { $ca } else { 1 }) }
  [void]$piezas.Add([pscustomobject]@{ num = (NumPedido $t.num); semana = $t.semana; comprador = (Limpio $t.comprador); producto = (Limpio $t.tipo)
    cantidad = (TxtNum $ca); madera = (Limpio $t.madera); medidas = (Limpio $med); canto = (Limpio $t.canto); acabado = (Limpio $t.acabado)
    espesor = (Limpio $t.espesor); m2 = $m2; venta = (NumC $t.venta_pedido); envio = ''; obs = (Limpio $t.obs); hoja = $t.hoja; archivo = 'PEDIDOS CASA ZARU TALLER 2024.xlsx'
    uid = "$($t.hoja)|$($t.fila)"; mes = $t.mes; precio = (NumC $t.precio_est); precioTipo = "$($t.precio_est_tipo)"; pagado = (NumC $t.pagado); medio = (Limpio $t.medio) })
}
if (-not $modo24) {
# 1b. jul 2025 -> abr 2026: hojas semanales, generales y «ENERO TODOS»
function LunesDeHoja([string]$nombre) {
  $n = ($nombre -replace '^\d+_', '').ToUpperInvariant()
  if ($n -match '(\d{1,2})\s+([A-ZÁÉÍÓÚ]{3,})' ) {
    $k = (Norm $matches[2]); $k = $k.Substring(0, 3); if (-not $MESN.ContainsKey($k)) { return '' }
    $m = $MESN[$k]; $y = if ($m -ge 7) { 2025 } else { 2026 }
    try { return (Lunes (Get-Date -Year $y -Month $m -Day ([int]$matches[1]))).ToString('yyyy-MM-dd') } catch { return '' }
  }
  return ''
}
$archivos = Get-ChildItem -LiteralPath $Taller2025 -Filter '*.csv' | Sort-Object Name
foreach ($a in $archivos) {
  $hoja = ($a.BaseName -replace '^\d+_', '')
  $semHoja = LunesDeHoja $a.BaseName
  $filas = @(Import-Csv -LiteralPath $a.FullName -Delimiter ';' -Encoding UTF8)
  if (-not $filas.Count) { continue }
  $cols = @($filas[0].PSObject.Properties.Name | Where-Object { $_ -ne 'fila' })
  $map = $null; $ultNum = ''; $ultComp = ''
  foreach ($r in $filas) {
    # ¿fila de encabezado?
    $h = @{}; foreach ($c in $cols) { $x = Norm (Celda $r $c); if ($x) { $h[$c] = $x } }
    if (($h.Values -contains 'PEDIDO') -and (@($h.Values | Where-Object { $_ -like 'COMPRADOR*' }).Count)) {
      $map = @{}
      foreach ($c in $cols) {
        if (-not $h.ContainsKey($c)) { continue }; $x = $h[$c]
        switch -Regex ($x) {
          '^PEDIDO$' { $map.num = $c } '^VENTA$' { $map.venta = $c } '^ENVIO$' { $map.envio = $c } '^CANTIDAD$' { $map.cant = $c }
          '^COMPRADOR' { $map.comp = $c } '^PRODUCTO' { $map.prod = $c } '^MADERA' { $map.madera = $c } '^(MEDIDA|LARGO)' { $map.largo = $c }
          '^ANCHO' { $map.ancho = $c } '^CANTO' { $map.canto = $c } '^ACABADO' { $map.acab = $c } '^ESPESOR' { $map.esp = $c }
          '^OBSERVACION' { $map.obs = $c } '^MTRS2' { $map.m2 = $c }
        }
      }
      if ($map.largo -and -not $map.ancho) { $map.ancho = ColSig $map.largo }
      # nombre partido en dos columnas: la(s) columna(s) sin encabezado justo antes de COMPRADOR
      $map.compPrev = @(); $p = ColIdx $map.comp
      while ($p -gt 1) { $p--; $cl = ColDeIdx $p; if ($h.ContainsKey($cl) -or -not ($cols -contains $cl)) { break }; $map.compPrev = @($cl) + $map.compPrev }
      $ultNum = ''; $ultComp = ''
      continue
    }
    if (-not $map) { continue }
    $prod = Limpio (Celda $r $map.prod)
    $comp = Limpio ((@($map.compPrev | ForEach-Object { Celda $r $_ }) + @(Celda $r $map.comp)) -join ' ')
    $num = NumPedido (Celda $r $map.num)
    if (-not $prod -and -not $comp) { continue }
    if (-not $prod -and -not (Celda $r $map.madera)) { if ($num) { $ultNum = $num; $ultComp = $comp }; if (-not $num) { continue } }
    if (-not $num) { if ($comp -and $ultComp -and (Norm $comp) -eq (Norm $ultComp)) { $num = $ultNum } elseif (-not $comp) { $num = $ultNum; $comp = $ultComp } }
    else { $ultNum = $num }
    if ($comp) { $ultComp = $comp }
    $med = ''; $l = TxtNum (Celda $r $map.largo); $an = TxtNum (Celda $r $map.ancho)
    if ($l -and $an) { $med = "$l x $an" } elseif ($l) { $med = $l } else { $med = Limpio (Celda $r $map.largo) }
    $env = Limpio (Celda $r $map.envio)
    $sem = $semHoja
    $fe = FechaDe $env; if ($fe) { $sem = (Lunes $fe).ToString('yyyy-MM-dd') }
    [void]$piezas.Add([pscustomobject]@{ num = $num; semana = $sem; comprador = $comp; producto = $prod; cantidad = (TxtNum (Celda $r $map.cant))
      madera = (Limpio (Celda $r $map.madera)); medidas = $med; canto = (Limpio (Celda $r $map.canto)); acabado = (Limpio (Celda $r $map.acab))
      espesor = (TxtNum (Celda $r $map.esp)); m2 = (Num (Celda $r $map.m2)); venta = (Num (Celda $r $map.venta)); envio = $env
      obs = (Limpio (Celda $r $map.obs)); hoja = $hoja; archivo = 'PEDIDOS CASA ZARU (2).xlsx' })
  }
}
# 1c. may 2026 -> hoy: Producción de la Gestión (fuente de verdad), del último respaldo diario
$dirResp = 'G:\Mi unidad\Casa Zaru\Finanzas\Boletas y Facturas - Ventas 2026\Respaldos Gestion'
$resp = if ($Respaldo) { Get-Item -LiteralPath $Respaldo } else { Get-ChildItem $dirResp -Filter 'respaldo-gestion-*.json' | Sort-Object LastWriteTime -Descending | Select-Object -First 1 }
$j = [IO.File]::ReadAllText($resp.FullName, [Text.Encoding]::UTF8) | ConvertFrom-Json
foreach ($pr in @($j.tablas.gestion_produccion)) {
  $d = $pr.data; $num = NumPedido $d.pedido; if (-not $num) { continue }
  $sem = ''; $fe = FechaDe "$($d.fecha)"
  if ("$($d.envio)".ToUpperInvariant() -match '(\d{1,2})\s+([A-ZÁÉÍÓÚ]{3,})') { $k = (Norm $matches[2]).Substring(0, 3); if ($MESN.ContainsKey($k)) { $y = if ($fe) { $fe.Year } else { 2026 }; try { $sem = (Lunes (Get-Date -Year $y -Month $MESN[$k] -Day ([int]$matches[1]))).ToString('yyyy-MM-dd') } catch {} } }
  $comp = Limpio "$($d.comprador) $($d.apellido)"
  foreach ($l in @($d.lineas)) {
    if (-not $l) { continue }
    $med = if ($l.largo) { (TxtNum $l.largo) + $(if ($l.ancho) { ' x ' + (TxtNum $l.ancho) } else { '' }) } else { '' }
    $m2 = $null; $la = Num $l.largo; $an = Num $l.ancho; $ca = Num $l.cantidad; if ($la -and $an) { $m2 = $la * $an / 10000 * $(if ($ca) { $ca } else { 1 }) }
    [void]$piezas.Add([pscustomobject]@{ num = $num; semana = $sem; comprador = $comp; producto = (Limpio "$($l.producto)"); cantidad = (TxtNum $l.cantidad)
      madera = (Limpio "$($l.madera)"); medidas = $med; canto = (Limpio "$($l.canto)"); acabado = (Limpio "$($l.acabado)"); espesor = (TxtNum $l.espesor)
      m2 = $m2; venta = $null; envio = (Limpio "$($d.envio)"); obs = (Limpio "$($l.observaciones)"); hoja = 'gestion_produccion'; archivo = $resp.Name })
  }
}
}   # fin de 1b-1c (solo 2025-2026)
# duplicados: la misma pieza aparece en la hoja semanal y en las generales. Vale la primera (semanal).
$visto = @{}; $piezasU = New-Object System.Collections.ArrayList; $dupl = 0
foreach ($p in $piezas) {
  $k = ($p.num, (Norm $p.comprador), (Norm $p.producto), (Norm $p.madera), (Norm $p.medidas), $p.cantidad) -join '|'
  if (-not $p.num) { $k = 'x' + $k }
  # 2024 sale solo de taller-historico, que ya marcó sus duplicados: dos piezas iguales del mismo pedido son dos piezas
  if ($modo24) { $k = $p.uid }
  if ($visto.ContainsKey($k)) { $visto[$k].hojas += ', ' + $p.hoja; $dupl++; continue }
  $p | Add-Member hojas $p.hoja; $visto[$k] = $p; [void]$piezasU.Add($p)
}
$porNum = @{}; foreach ($p in $piezasU) { if ($p.num) { if (-not $porNum.ContainsKey($p.num)) { $porNum[$p.num] = New-Object System.Collections.ArrayList }; [void]$porNum[$p.num].Add($p) } }

# ---------- 2. Ventas ----------
$ventas = New-Object System.Collections.ArrayList
foreach ($v in (Import-Csv "$Hist\ventas-historico.csv" -Delimiter ';' -Encoding UTF8)) {
  if ($v.principal -ne '1' -or $v.mes -lt $DESDE -or $v.mes -gt $(if ($modo24) { $HASTA } else { '2026-08' }) -or $v.fuente -eq 'gestion') { continue }
  [void]$ventas.Add($v)
}
# 2024: ene-ago no tiene planilla de ventas. Cada pedido del taller (por N°; antes de la numeración, por comprador + semana)
# pasa a ser una venta. Valor: la venta anotada en el taller o, si no hay, el precio estimado de las piezas (fórmula o costo
# de Cristián × razón del mes, ver consolidar.ps1), marcado «valor estimado».
$deTaller = 0; $estimadoTaller = 0
if ($modo24) {
  $primerMesVentas = ($ventas | ForEach-Object { $_.mes } | Sort-Object | Select-Object -First 1)
  $grupos = [ordered]@{}
  foreach ($p in $piezasU) {
    if (-not $p.mes -or $p.mes -ge $primerMesVentas) { continue }
    $k = if ($p.num) { 'n' + $p.num } else { 's' + $p.semana + '|' + (Norm $p.comprador) }
    if (-not $grupos.Contains($k)) { $grupos[$k] = New-Object System.Collections.ArrayList }; [void]$grupos[$k].Add($p)
  }
  foreach ($k in $grupos.Keys) {
    $g = @($grupos[$k]); $p0 = $g[0]
    $vReal = @($g | Where-Object { $null -ne $_.venta } | Select-Object -First 1)
    $estim = $false
    if ($vReal.Count) { $val = $vReal[0].venta } else {
      $val = ($g | Where-Object { $null -ne $_.precio } | Measure-Object precio -Sum).Sum
      $estim = [bool]@($g | Where-Object { $_.precioTipo -notin 'valor_venta', 'venta_item' }).Count
    }
    $pag = @($g | Where-Object { $_.pagado } | Select-Object -First 1)
    $o = [pscustomobject]@{ mes = $p0.mes; num = $p0.num; fecha = ''; semana = $p0.semana; cliente = $p0.comprador; vendedor = ''; canal = ''
      medio = (@($g.medio | Where-Object { $_ } | Select-Object -Unique) -join ' / '); producto = ''; como = ''; valor = $(if ($val) { [int64]$val } else { '' }); total = ''; envio = ''
      abonos = $(if ($pag.Count) { [int64]$pag[0].pagado } else { '' }); pendiente = ''; doc = ''; estado = ''; tipo = 'VENTA'; correo = ''; celular = ''
      nota = $(if ($estim) { 'valor estimado desde el taller' } else { '' }); fuente = 'taller'; archivo = $p0.archivo; hoja = (@($g.hoja | Select-Object -Unique) -join ', '); fila = '' }
    if (-not $p0.num) { $o | Add-Member pzs $g }
    if ($estim) { $estimadoTaller++ }
    [void]$ventas.Add($o); $deTaller++
  }
}
# Correcciones revisadas a mano (correcciones-taller-2025-2026.csv en $Hist, privado: lleva nombres).
# taller;accion;venta;mes;cliente;valor;nota — accion: misma_venta (venta = N° o nombre exacto de una venta sin N°),
# no_venta (reposición, pieza repetida) o es_venta (venta que no está en ninguna planilla: se agrega desde el taller).
$corr = @(); $corrVentas = 0
$fCorr = Join-Path $Hist 'correcciones-taller-2025-2026.csv'
if (-not $modo24 -and (Test-Path -LiteralPath $fCorr)) {
  $corr = @(Import-Csv -LiteralPath $fCorr -Delimiter ';' -Encoding UTF8 | Where-Object { $_.taller })
  foreach ($c in ($corr | Where-Object { $_.accion -eq 'es_venta' })) {
    if (-not $porNum.ContainsKey($c.taller)) { Write-Warning "Corrección: el pedido $($c.taller) no está en el taller"; continue }
    $p0 = @($porNum[$c.taller])[0]
    $o = [pscustomobject]@{ mes = $c.mes; num = ''; fecha = ''; semana = $p0.semana; cliente = $(if ($c.cliente) { $c.cliente } else { $p0.comprador }); vendedor = ''; canal = ''
      medio = ''; producto = ''; como = ''; valor = $(if ($c.valor) { [int64]$c.valor } else { '' }); total = ''; envio = ''; abonos = ''; pendiente = ''; doc = ''; estado = ''; tipo = 'VENTA'
      correo = ''; celular = ''; nota = ''; fuente = 'correccion'; archivo = 'correcciones-taller-2025-2026.csv'; hoja = "pedido del taller $($c.taller)"; fila = ''; corrTaller = $c.taller; corrNota = $c.nota }
    [void]$ventas.Add($o); $corrVentas++
  }
}
# Gestión: principal desde sep 2026; may-ago 2026 solo completa lo que la planilla no trae
$gPed = @{}; $gFin = @{}
if (-not $modo24) {
foreach ($p in @($j.tablas.gestion_pedidos)) { $gPed["$($p.num)"] = $p.data }
foreach ($f in @($j.tablas.gestion_finanzas)) {
  $d = $f.data; $fs = if ($d.fecha_creacion) { "$($d.fecha_creacion)" } else { "$($d.fecha)" }
  $fd = FechaDe $fs; if (-not $fd) { continue }
  $ab = 0.0; foreach ($k in 'abono1', 'abono2', 'abono3') { $x = Num $d.$k; if ($null -ne $x) { $ab += $x } }
  $tot = Num $d.total; $vp = Num $d.val_prod; if ($null -eq $vp) { $vp = $tot }
  $prod = "$($d.producto)"; if (-not $prod -and $gPed.ContainsKey("$($f.num)")) { $prod = "$($gPed["$($f.num)"].producto)" }
  $docs = @(); foreach ($i in 1, 2, 3) { $t = Limpio ("$($d."doc$($i)_tipo") $($d."doc$($i)_num")"); if ($t) { $docs += $t } }
  $o = [pscustomobject]@{ mes = $fd.ToString('yyyy-MM'); num = "$($f.num)"; fecha = $fd.ToString('yyyy-MM-dd'); semana = "$($d.semana)"
    cliente = (Limpio "$($d.nombre) $($d.apellido)"); vendedor = (Limpio "$($d.vendedor)"); canal = (Limpio "$($d.canal_pago)"); medio = (Limpio "$($d.medio_pago)")
    producto = (Limpio $prod); como = (Limpio "$($d.como)"); valor = (Entero $vp); total = (Entero $tot); envio = (Entero (Num $d.val_envio))
    abonos = (Entero $ab); pendiente = (Entero ($tot - $ab)); doc = ($docs -join ' / '); estado = ''; tipo = $(if ("$($d.tipo)") { "$($d.tipo)" } else { 'VENTA' })
    correo = (Limpio "$($d.email)"); celular = (Limpio "$($d.celular)"); comuna = (Limpio "$($d.comuna)"); rut = (Limpio "$($d.rut)"); nota = ''; fuente = 'gestion'; archivo = $resp.Name; hoja = 'gestion_finanzas'; fila = '' }
  $gFin[$o.num] = $o
  if ($o.mes -ge '2026-09') { [void]$ventas.Add($o) }
}
$completados = 0
foreach ($v in $ventas) {
  if ($v.fuente -eq 'gestion' -or -not $gFin.ContainsKey("$($v.num)")) { continue }
  $g = $gFin["$($v.num)"]; $tocó = $false
  foreach ($k in 'fecha', 'producto', 'correo', 'celular', 'medio', 'doc', 'vendedor', 'como', 'total', 'envio', 'abonos', 'pendiente') {
    if (-not "$($v.$k)" -and "$($g.$k)") { $v.$k = $g.$k; $tocó = $true }
  }
  if ($tocó) { $completados++ }
}
}   # fin de Gestión (solo 2025-2026)
# ago-sep 2025: la hoja de VENTAS GENERAL (formato Meta, columnas ocultas) trae fecha y hora, correo, celular y documento
# que VENTAS CASA ZARU 2025 no tiene. Se cruza por nombre dentro del mismo mes (y por valor si el nombre se repite).
$deVG = 0; $difVG = 0
if ($VentasGeneral) {
  function Clave2([string]$s) { $w = @((Limpio $s).ToUpperInvariant() -split ' ' | Where-Object { $_ }); if ($w.Count -ge 2) { return (Norm $w[0]) + '|' + (Norm $w[1]) } return (Norm $s) }
  foreach ($hx in @(@{ f = '01_AGOSTO 2025.csv'; mes = '2025-08' }, @{ f = '02_SEPTIEMBRE 2025.csv'; mes = '2025-09' })) {
    $px = Join-Path $VentasGeneral $hx.f; if (-not (Test-Path -LiteralPath $px)) { continue }
    $libres = @($ventas | Where-Object { $_.mes -eq $hx.mes -and $_.fuente -ne 'gestion' })
    foreach ($r in (Import-Csv -LiteralPath $px -Delimiter ';' -Encoding UTF8)) {
      if ("$($r.U)" -match 'ELIMIN|DUPLIC') { continue }
      $fe = "$($r.K)"; if ($fe -notmatch '^\d{4}-\d{2}-\d{2}') { continue }
      $cl = Clave2 ("$($r.C) $($r.D)"); $val = Num $r.L
      $cands = @($libres | Where-Object { (Clave2 $_.cliente) -eq $cl })
      if ($cands.Count -gt 1) { $cands = @($cands | Where-Object { (Num $_.valor) -eq $val }) }
      if ($cands.Count -ne 1) { continue }
      $v = $cands[0]; $libres = @($libres | Where-Object { $_ -ne $v })
      if (-not $v.fecha) { $v.fecha = $fe.Substring(0, 10) }
      $dc = Limpio "$($r.N)"; if ($dc -match '^[BFbf]\s*\d' -and ("$($v.doc)" -notmatch '[A-Za-z]\s*\d{2}')) { $v.doc = $dc }
      if (-not $v.correo -and $r.A -match '@') { $v.correo = Limpio $r.A }
      $ce = Num $r.B; if (-not $v.celular -and $ce) { $v.celular = ([int64]$ce).ToString() }
      if ($null -ne $val -and $null -ne (Num $v.valor) -and [math]::Abs($val - (Num $v.valor)) -ge 1) { $v.nota = 'valor en VENTAS GENERAL: ' + ([int64]$val).ToString('N0', [Globalization.CultureInfo]'es-CL'); $difVG++ }
      $deVG++
    }
  }
}

# Planilla del pixel (PIXEL VENTAS.xlsx, formato carga offline de Meta): una fila por venta con fecha y hora, correo,
# celular y comuna, jun 2022 -> hoy. Hojas repetidas (ENERO / VENTAS ENERO 2026): se deduplica por order_id + fecha.
# Cruce por nombre (dos primeras palabras) con la venta del mismo mes o el vecino; si hay varias, la de monto más cercano.
$dePixel = 0; $fechaPixel = 0
if ($Pixel) {
  if (-not (Get-Command Clave2 -ErrorAction SilentlyContinue)) { function Clave2([string]$s) { $w = @((Limpio $s).ToUpperInvariant() -split ' ' | Where-Object { $_ }); if ($w.Count -ge 2) { return (Norm $w[0]) + '|' + (Norm $w[1]) } return (Norm $s) } }
  $ev = @{}
  foreach ($fx in (Get-ChildItem -LiteralPath $Pixel -Filter '*.csv')) {
    $rows = @(Import-Csv -LiteralPath $fx.FullName -Delimiter ';' -Encoding UTF8); if ($rows.Count -lt 2) { continue }
    $m = @{}; foreach ($p in $rows[0].PSObject.Properties) { $n = Norm $p.Value; switch -Regex ($n) { '^(EMAIL|EMIL)$' { $m.mail = $p.Name } '^PHONE' { $m.tel = $p.Name } '^FN$' { $m.fn = $p.Name } '^LN$' { $m.ln = $p.Name } '^CT$' { $m.ct = $p.Name } '^EVENTTIME$' { $m.t = $p.Name } '^VALUE$' { $m.val = $p.Name } '^ORDERID$' { $m.oid = $p.Name } } }
    if (-not $m.t -or -not $m.fn) { continue }
    # la hoja de agosto 2025 no tiene título en la columna del correo
    if (-not $m.mail) { $m.mail = 'A' }
    foreach ($r in ($rows | Select-Object -Skip 1)) {
      $t = "$($r.($m.t))"; if ($t -notmatch '^(\d{4}-\d{2}-\d{2})') { continue }; $f = $matches[1]
      $nom = Limpio ("$($r.($m.fn)) $($r.($m.ln))"); if (-not $nom) { continue }
      $k = "$($r.($m.oid))|$f|$(Norm $nom)"; if ($ev.ContainsKey($k)) { continue }
      $tel = Num $r.($m.tel); $mail = Limpio "$($r.($m.mail))"
      $ev[$k] = [pscustomobject]@{ fecha = $f; mes = $f.Substring(0, 7); clave = (Clave2 $nom); nombre = $nom; valor = (Num $r.($m.val)); correo = $(if ($mail -match '@') { $mail } else { '' }); celular = $(if ($tel) { ([int64]$tel).ToString() } else { '' }); usado = $false }
    }
  }
  $porClave = @{}; foreach ($e in $ev.Values) { if (-not $porClave.ContainsKey($e.clave)) { $porClave[$e.clave] = New-Object System.Collections.ArrayList }; [void]$porClave[$e.clave].Add($e) }
  function PalabrasSueltas([string]$s) { @((Limpio $s).ToUpperInvariant() -split ' ' | ForEach-Object { Norm $_ } | Where-Object { $_.Length -ge 2 }) }
  function MesDif([string]$a, [string]$b) { ([int]$a.Substring(0, 4) * 12 + [int]$a.Substring(5, 2)) - ([int]$b.Substring(0, 4) * 12 + [int]$b.Substring(5, 2)) }
  foreach ($v in $ventas) {
    $c = Clave2 $v.cliente; if (-not $porClave.ContainsKey($c)) { continue }
    $vv = Num $v.valor
    $cands = @($porClave[$c] | Where-Object { -not $_.usado -and [math]::Abs((MesDif $_.mes $v.mes)) -le 1 })
    if (-not $cands.Count) { continue }
    $e = $cands | Sort-Object @{ e = { [math]::Abs((MesDif $_.mes $v.mes)) } }, @{ e = { if ($null -ne $vv -and $null -ne $_.valor) { [math]::Abs($_.valor - $vv) } else { 0 } } } | Select-Object -First 1
    $e.usado = $true; $dePixel++
    if (-not $v.fecha) { $v.fecha = $e.fecha; $fechaPixel++ }
    if (-not $v.correo -and $e.correo) { $v.correo = $e.correo }
    if (-not $v.celular -and $e.celular) { $v.celular = $e.celular }
  }
  # cliente anotado solo con el nombre (taller 2024: «SONIA»): mismo primer nombre, mes igual o vecino y monto ±15 %,
  # solo si hay un único candidato. Se marca con el nombre completo del pixel para revisar.
  foreach ($v in $ventas) {
    $w = @(PalabrasSueltas $v.cliente); if ($w.Count -ne 1) { continue }
    $vv = Num $v.valor; if (-not $vv) { continue }
    $cands = @($ev.Values | Where-Object { -not $_.usado -and $_.clave.Split('|')[0] -eq $w[0] -and [math]::Abs((MesDif $_.mes $v.mes)) -le 1 -and $_.valor -and [math]::Abs($_.valor - $vv) -le $vv * 0.15 })
    if ($cands.Count -ne 1) { continue }
    $e = $cands[0]; $e.usado = $true; $dePixel++
    if (-not $v.fecha) { $v.fecha = $e.fecha; $fechaPixel++ }
    if (-not $v.correo -and $e.correo) { $v.correo = $e.correo }
    if (-not $v.celular -and $e.celular) { $v.celular = $e.celular }
    $v | Add-Member -Force marcaNombre $e.nombre
  }
}

# Coincidencia de nombre «persona»: el primer nombre del cliente y alguna otra palabra suya (apellido) están en el otro
# nombre. Sirve para «MARIELA MUÑOZ» vs «Mariela Judith Munoz». Un cliente de una sola palabra no se cruza.
function PalabrasN([string]$s) { @((Limpio $s).ToUpperInvariant() -split '[\s\.]+' | ForEach-Object { Norm $_ } | Where-Object { $_.Length -ge 3 }) }
function MismaPersona([string]$cliente, [string]$otro) {
  $a = PalabrasN $cliente; $b = PalabrasN $otro
  if ($a.Count -lt 2 -or $b.Count -lt 2) { return $false }
  return (($b -contains $a[0]) -and @($a | Select-Object -Skip 1 | Where-Object { $b -contains $_ }).Count -ge 1)
}

# Contactos de clientes de Shopify (shopify-clientes-faltantes.csv: nombre;correo;celular), buscados por nombre en solo
# lectura. Solo completa celdas vacías y se marca para revisar: un nombre común puede ser otra persona.
$deShopify = 0
$fShop = Join-Path $Hist 'shopify-clientes-faltantes.csv'
if (Test-Path -LiteralPath $fShop) {
  $shop = @(Import-Csv -LiteralPath $fShop -Delimiter ';' -Encoding UTF8)
  foreach ($v in $ventas) {
    if ($v.correo -and $v.celular) { continue }
    $c = @($shop | Where-Object { MismaPersona $v.cliente $_.nombre }); if ($c.Count -ne 1) { continue }
    $tocó = $false
    if (-not $v.correo -and $c[0].correo) { $v.correo = $c[0].correo; $tocó = $true }
    if (-not $v.celular -and $c[0].celular) { $v.celular = $c[0].celular; $tocó = $true }
    if ($tocó) { $v | Add-Member -Force marcaShopify 1; $deShopify++ }
  }
}

# Pagos desde las cartolas BCI 7175 (Movimientos detallado exportado con export-xlsx.ps1, una carpeta por archivo).
# Solo para ventas sin abonos: transferencias recibidas de alguien con el mismo nombre, desde un mes antes hasta dos meses
# después del mes de la venta, hasta cubrir el total. Cada transferencia se usa una vez. Transbank/MP van en lote: no se asignan.
$deBCI = 0; $montoBCI = 0
if ($Cartolas) {
  $mov = New-Object System.Collections.ArrayList
  foreach ($fx in (Get-ChildItem -LiteralPath $Cartolas -Recurse -Filter '*.csv')) {
    foreach ($r in (Import-Csv -LiteralPath $fx.FullName -Delimiter ';' -Encoding UTF8)) {
      $ing = Num $r.I; $fd = FechaDe "$($r.A)"
      if (-not $ing -or -not $fd -or "$($r.F)" -ne 'TRANSFERENCIA' -or -not "$($r.L)") { continue }
      if ((Norm $r.L) -like 'MUVALE*') { continue }   # traspasos propios
      $k = "$($r.E)|$($r.A)|$ing"
      [void]$mov.Add([pscustomobject]@{ k = $k; fecha = $fd; monto = $ing; nombre = (Limpio $r.L); correo = (Limpio "$($r.Q)"); usado = $false })
    }
  }
  $vistoMov = @{}; $mov = @($mov | Where-Object { if ($vistoMov.ContainsKey($_.k)) { $false } else { $vistoMov[$_.k] = 1; $true } } | Sort-Object fecha)
  foreach ($v in ($ventas | Sort-Object mes)) {
    if ("$($v.abonos)" -and "$($v.abonos)" -ne '0') { continue }
    $obj = Num $v.total; if (-not $obj) { $obj = Num $v.valor }; if (-not $obj) { continue }
    $ini = (Get-Date -Year ([int]$v.mes.Substring(0, 4)) -Month ([int]$v.mes.Substring(5, 2)) -Day 1).AddMonths(-1); $fin = $ini.AddMonths(4)
    $suma = 0.0; $usados = @()
    foreach ($m in $mov) {
      if ($m.usado -or $m.fecha -lt $ini -or $m.fecha -ge $fin) { continue }
      if (-not (MismaPersona $v.cliente $m.nombre)) { continue }
      if ($suma + $m.monto -gt $obj * 1.15 + 5000) { continue }
      $suma += $m.monto; $usados += $m
      if ($suma -ge $obj * 0.97) { break }
    }
    if (-not $usados.Count) { continue }
    foreach ($m in $usados) { $m.usado = $true }
    $v.abonos = [int64]$suma; $v.pendiente = [int64]($obj - $suma); $deBCI++; $montoBCI += $suma
    if (-not $v.correo -and $usados[0].correo -match '@' -and $usados[0].correo -notmatch 'casazaru') { $v.correo = $usados[0].correo }
    $v | Add-Member -Force marcaBCI (($usados | ForEach-Object { $_.fecha.ToString('dd-MM-yyyy') + ' $' + ([int64]$_.monto).ToString('N0', [Globalization.CultureInfo]'es-CL') }) -join ' + ')
  }
}

# Pagos de Mercado Pago (mercadopago-cobros.csv: fecha;monto;nombre;descripcion;correo), leídos en solo lectura de la
# actividad de MP (cada cobro con su cliente y la descripción del link, que suele traer el nombre del comprador).
# Misma regla que la cartola: ventas sin abonos, ventana de un mes antes a tres después, hasta cubrir el total.
$deMP = 0; $montoMP = 0
$fMP = Join-Path $Hist 'mercadopago-cobros.csv'
if (Test-Path -LiteralPath $fMP) {
  $ruido = '(?i)\b(abono|pago|saldo|cubiertas?|casta[ñn]o|compra|casa|zaru|venta|link|mesa|comedor|con|en|de|primer|segundo|final|redonda|cms|cuot\w*|puertas?|reporte|cobros|cuenta|mariajose|correo|monto|por|y)\b|\d+\s*%|\d+'
  $cob = @(Import-Csv -LiteralPath $fMP -Delimiter ';' -Encoding UTF8 | ForEach-Object {
    $fd = FechaDe $_.fecha; $mo = Num $_.monto
    if ($fd -and $mo -gt 0) { [pscustomobject]@{ fecha = $fd; monto = $mo; nombre = (Limpio $_.nombre); desc = ((Limpio $_.descripcion) -replace $ruido, ' '); correo = (Limpio $_.correo); usado = $false } }
  } | Sort-Object fecha)
  foreach ($v in ($ventas | Sort-Object mes)) {
    if ("$($v.abonos)" -and "$($v.abonos)" -ne '0') { continue }
    $obj = Num $v.total; if (-not $obj) { $obj = Num $v.valor }; if (-not $obj) { continue }
    $ini = (Get-Date -Year ([int]$v.mes.Substring(0, 4)) -Month ([int]$v.mes.Substring(5, 2)) -Day 1).AddMonths(-1); $fin = $ini.AddMonths(4)
    $suma = 0.0; $usados = @()
    # cliente anotado solo con el nombre («LORENA»): vale si la descripción del link lo nombra y los pagos cubren 90-115 %
    $wc = @(PalabrasN $v.cliente); $solo = if ($wc.Count -eq 1) { $wc[0] } else { '' }
    foreach ($m in $cob) {
      if ($m.usado -or $m.fecha -lt $ini -or $m.fecha -ge $fin) { continue }
      if (-not ((MismaPersona $v.cliente $m.nombre) -or (MismaPersona $v.cliente $m.desc) -or ($solo -and (@(PalabrasN $m.desc) -contains $solo)))) { continue }
      if ($suma + $m.monto -gt $obj * 1.15 + 5000) { continue }
      $suma += $m.monto; $usados += $m
      if ($suma -ge $obj * 0.97) { break }
    }
    if (-not $usados.Count) { continue }
    if ($solo -and $suma -lt $obj * 0.9) { continue }
    foreach ($m in $usados) { $m.usado = $true }
    $v.abonos = [int64]$suma; $v.pendiente = [int64]($obj - $suma); $deMP++; $montoMP += $suma
    if (-not $v.correo -and $usados[0].correo -match '@') { $v.correo = $usados[0].correo }
    $v | Add-Member -Force marcaMP (($usados | ForEach-Object { $_.fecha.ToString('dd-MM-yyyy') + ' $' + ([int64]$_.monto).ToString('N0', [Globalization.CultureInfo]'es-CL') }) -join ' + ')
  }
}

# ---------- 3. Semana (lunes) de cada venta ----------
function SemanaDe($v) {
  $fd = FechaDe $v.fecha; if ($fd) { return (Lunes $fd).ToString('yyyy-MM-dd') }
  if ("$($v.semana)" -match '^\d{4}-\d{2}-\d{2}$') { return "$($v.semana)" }   # pedidos armados desde el taller (2024)
  $s = "$($v.semana)".ToUpperInvariant()
  if ($s -match '(\d{1,2})\s*(DE\s+)?([A-ZÁÉÍÓÚ]{3,})') {
    $k = (Norm $matches[3]).Substring(0, 3)
    if ($MESN.ContainsKey($k)) { $m = $MESN[$k]; $y = [int]$v.mes.Substring(0, 4); $mv = [int]$v.mes.Substring(5, 2); if ($m -eq 12 -and $mv -eq 1) { $y-- } elseif ($m -eq 1 -and $mv -eq 12) { $y++ }
      try { return (Lunes (Get-Date -Year $y -Month $m -Day ([int]$matches[1]))).ToString('yyyy-MM-dd') } catch {} }
  }
  if ($v.num -and $porNum.ContainsKey("$($v.num)")) { $s2 = @($porNum["$($v.num)"] | Where-Object { $_.semana } | Select-Object -First 1); if ($s2.Count) { return $s2[0].semana } }
  return ''
}

# ---------- 4. Cruce venta <-> taller ----------
# por número; si la venta no trae número, por nombre (mismo mes o el siguiente) entre los pedidos del taller sin venta
$numsConVenta = @{}; foreach ($v in $ventas) { if ($v.num) { $numsConVenta["$($v.num)"] = 1 } }
$tallerSinVenta = @{}; foreach ($n in $porNum.Keys) { if (-not $numsConVenta.ContainsKey($n)) { $tallerSinVenta[$n] = 1 } }
function ClaveNombre([string]$s) { $w = @((Limpio $s).ToUpperInvariant() -split ' ' | Where-Object { $_.Length -ge 2 }); if ($w.Count -ge 2) { return (Norm $w[0]) + '|' + (Norm $w[1]) } return (Norm $s) }
$porNombre = @{}
foreach ($n in $tallerSinVenta.Keys) { $c = ClaveNombre $porNum[$n][0].comprador; if ($c) { if (-not $porNombre.ContainsKey($c)) { $porNombre[$c] = @() }; $porNombre[$c] += $n } }

function Palabras([string]$s) { @((Limpio $s).ToUpperInvariant() -split ' ' | ForEach-Object { Norm $_ } | Where-Object { $_.Length -ge 3 }) }
function Coinciden([string]$cliente, $ps) {
  $wv = Palabras $cliente; $wt = Palabras ((@($ps) | ForEach-Object { $_.comprador }) -join ' ')
  if (-not $wt.Count -or -not $wv.Count) { return $true }   # sin nombre en el taller: no se puede decir que no calce
  return [bool]@($wv | Where-Object { $wt -contains $_ }).Count
}
$filas = New-Object System.Collections.ArrayList; $vistoNum = @{}; $cruceNombre = 0; $corridos = 0
$vs = @($ventas | Sort-Object @{ e = { $_.mes } }, @{ e = { [int64]("0" + ($_.num -replace '\D', '')) } })
# Asignación venta -> pedido del taller, en pasadas para que un cruce dudoso no le quite el pedido a uno seguro:
#  0) ventas sin N°: por nombre, si hay un solo candidato; 1) N° y nombre calzan; 2) nombre en un N° vecino (±5, mar-jun 2025
#  vienen corridos); 3) lo que queda: su propio N° aunque el nombre no calce (se marca para revisar).
$asig = @{}; $via = @{}; $corrNota = @{}; $corrAplicadas = 0; $corrNo = 0
# primero las correcciones revisadas a mano: ganan sobre cualquier cruce automático
foreach ($c in $corr) {
  $tn = "$($c.taller)"; $ok = $false
  switch ($c.accion) {
    'es_venta' { for ($i = 0; $i -lt $vs.Count; $i++) { if ($vs[$i].PSObject.Properties['corrTaller'] -and $vs[$i].corrTaller -eq $tn) { $asig[$i] = $tn; $via[$i] = 'corrección'; $corrNota[$i] = $c.nota; $ok = $true } } }
    'no_venta' { $ok = $true; $corrNo++ }
    'misma_venta' {
      if ($c.venta -match '^\d+$') {
        if ($porNum.ContainsKey($c.venta)) { $ok = $true }   # la venta ya tiene su propio pedido en el taller: este solo deja de contar como «sin venta»
        else { for ($i = 0; $i -lt $vs.Count; $i++) { if ("$($vs[$i].num)" -eq $c.venta -and -not $asig.ContainsKey($i)) { $asig[$i] = $tn; $corrNota[$i] = $c.nota; $ok = $true; break } } }
      } else {
        for ($i = 0; $i -lt $vs.Count; $i++) { if (-not $vs[$i].num -and -not $asig.ContainsKey($i) -and (Norm (Limpio $vs[$i].cliente)) -eq (Norm (Limpio $c.venta))) { $asig[$i] = $tn; $via[$i] = 'corrección'; $corrNota[$i] = $c.nota; $ok = $true; break } }
      }
    }
  }
  if ($ok) { $vistoNum[$tn] = 1; $corrAplicadas++ } else { Write-Warning "Corrección sin aplicar: pedido $tn ($($c.accion) $($c.venta))" }
}
for ($i = 0; $i -lt $vs.Count; $i++) {
  if ($vs[$i].num -or $vs[$i].PSObject.Properties['pzs'] -or $asig.ContainsKey($i)) { continue }
  $c = ClaveNombre $vs[$i].cliente
  if ($c -and $porNombre.ContainsKey($c) -and $porNombre[$c].Count -eq 1 -and -not $vistoNum.ContainsKey($porNombre[$c][0])) { $n = $porNombre[$c][0]; $porNombre.Remove($c); $asig[$i] = $n; $via[$i] = 'nombre'; $vistoNum[$n] = 1; $cruceNombre++ }
}
for ($i = 0; $i -lt $vs.Count; $i++) {
  $n = "$($vs[$i].num)"
  if ($n -and -not $asig.ContainsKey($i) -and $porNum.ContainsKey($n) -and -not $vistoNum.ContainsKey($n) -and (Coinciden $vs[$i].cliente $porNum[$n])) { $asig[$i] = $n; $vistoNum[$n] = 1 }
}
for ($i = 0; $i -lt $vs.Count; $i++) {
  $n = "$($vs[$i].num)"; if ($n -notmatch '^\d+$' -or $asig.ContainsKey($i) -or -not $vs[$i].cliente) { continue }
  $n0 = [int64]$n
  foreach ($dlt in 1, -1, 2, -2, 3, -3, 4, -4, 5, -5) {
    $c = ($n0 + $dlt).ToString()
    if ($porNum.ContainsKey($c) -and -not $vistoNum.ContainsKey($c) -and (Coinciden $vs[$i].cliente $porNum[$c])) { $asig[$i] = $c; $vistoNum[$c] = 1; $corridos++; break }
  }
}
for ($i = 0; $i -lt $vs.Count; $i++) {
  $n = "$($vs[$i].num)"
  if ($n -and -not $asig.ContainsKey($i) -and $porNum.ContainsKey($n) -and -not $vistoNum.ContainsKey($n)) { $asig[$i] = $n; $vistoNum[$n] = 1 }
}
for ($i = 0; $i -lt $vs.Count; $i++) {
  $v = $vs[$i]
  $num = if ($via[$i]) { $asig[$i] } else { "$($v.num)" }
  $viaI = "$($via[$i])"
  $numT = if ($asig.ContainsKey($i)) { $asig[$i] } else { '' }
  # @(...) por fuera: en PS 5.1 un pscustomobject suelto no tiene .Count y el pedido de una pieza quedaba «sin detalle»
  $ps = @(if ($numT) { $porNum[$numT] } elseif ($v.PSObject.Properties['pzs']) { $v.pzs })
  if (-not $numT) { $numT = $num }
  $detalle = ($ps | ForEach-Object { (@($_.cantidad, $_.producto, $_.madera, $_.medidas, $_.canto, $_.acabado) | Where-Object { $_ -and $_ -ne '1' }) -join ' ' }) -join ' · '
  $m2 = ($ps | Where-Object { $null -ne $_.m2 } | Measure-Object m2 -Sum).Sum
  $prod = if ($v.producto) { $v.producto } else { (($ps | ForEach-Object { $_.producto } | Where-Object { $_ } | Select-Object -Unique) -join ', ') }
  $sem = SemanaDe $v
  $falta = @()
  if ($corrNota.ContainsKey($i)) { $falta += ('corrección: ' + $(if ($corrNota[$i]) { $corrNota[$i] } else { "pedido $numT del taller" })) }
  if ($v.PSObject.Properties['corrTaller'] -and -not "$($v.valor)") { $falta += 'valor' }
  if (-not $v.num) { $falta += $(if ($viaI -eq 'corrección') { 'N° según el taller' } elseif ($viaI) { 'N° (cruzado por nombre)' } elseif ($v.PSObject.Properties['pzs']) { 'sin N° (pedido armado desde el taller)' } else { 'N° pedido' }) }
  if ("$($v.nota)" -eq 'valor estimado desde el taller') { $falta += 'valor estimado desde el taller' }
  if ($v.PSObject.Properties['marcaNombre']) { $falta += ('en PIXEL: ' + $v.marcaNombre + ' (revisar)') }
  elseif ($v.fuente -eq 'taller' -and (Palabras $v.cliente).Count -lt 2) { $falta += 'apellido' }
  if (-not $v.fecha) { $falta += 'fecha' }
  if (-not $prod -and -not $detalle) { $falta += 'producto' }
  if (-not $ps.Count) { $falta += 'detalle taller' }
  elseif ($numT -and $numT -ne $num) { $falta += "en el taller es el N° $numT" }
  elseif (-not $viaI -and $v.cliente -and -not (Coinciden $v.cliente $ps)) { $falta += ('taller dice «' + $ps[0].comprador + '»') }
  if (-not $v.celular) { $falta += 'celular' }
  if (-not $v.correo) { $falta += 'correo' }
  if (-not "$($v.abonos)" -or "$($v.abonos)" -eq '0') { $falta += 'pagos' }
  if ("$($v.nota)" -like 'valor en VENTAS GENERAL*') { $falta += $v.nota }
  if ($v.PSObject.Properties['marcaBCI']) { $falta += ('pagos según cartola BCI: ' + $v.marcaBCI + ' (revisar)') }
  if ($v.PSObject.Properties['marcaMP']) { $falta += ('pagos según Mercado Pago: ' + $v.marcaMP + ' (revisar)') }
  if ($v.PSObject.Properties['marcaShopify']) { $falta += 'contacto según Shopify (revisar)' }
  if ("$($v.fecha)" -match '^\d{4}-\d{2}' -and "$($v.fecha)".Substring(0, 7) -ne $v.mes) { $falta += 'fecha de otro mes (revisar)' }
  [void]$filas.Add([pscustomobject]@{ anio = $v.mes.Substring(0, 4); mes = $v.mes; semana = $sem; num = $num; numVia = $viaI; fecha = $v.fecha; cliente = $v.cliente
    celular = $v.celular; correo = $v.correo; producto = $prod; detalle = $detalle; m2 = $m2; valor = (Num $v.valor); envio = (Num $v.envio); total = (Num $v.total)
    abonos = (Num $v.abonos); pendiente = (Num $v.pendiente); medio = $v.medio; doc = $v.doc; vendedor = $v.vendedor; como = $v.como; tipo = $v.tipo; estado = $v.estado
    fuente = ("$($v.archivo) · $($v.hoja)" + $(if ($v.fila) { " · fila $($v.fila)" } else { '' })); falta = ($falta -join ', ') })
}

# semana según boleta/factura (dic 2025 - abr 2026 la planilla no trae fecha). Fechas de Wasabil leídas en solo lectura
# (wasabil-documentos-*.csv: tipo;folio;fecha). Folio >= 7000 es boleta aunque la planilla diga «F7026».
# Se usa el documento más antiguo de la venta, solo si es del mismo mes y no salió en una tanda (8+ documentos el mismo
# día = regularización: la fecha es la de emisión, no la de la venta).
$docFecha = @{}; $porDia = @{}; $porBoleta = 0; $tanda = 0
foreach ($fx in (Get-ChildItem $Hist -Filter 'wasabil-documentos-*.csv')) {
  foreach ($dx in (Import-Csv $fx.FullName -Delimiter ';')) { if ($dx.tipo -in '33', '39') { $docFecha[$dx.folio] = $dx.fecha; $porDia[$dx.fecha] = 1 + [int]$porDia[$dx.fecha] } }
}
foreach ($r in $filas) {
  if ($r.semana -or -not $r.doc) { continue }
  $fs = @([regex]::Matches("$($r.doc)", '(?i)\b[BF]\s*-?\s*(\d{2,4})\b') | ForEach-Object { $docFecha[$_.Groups[1].Value] } | Where-Object { $_ } | Sort-Object)
  if (-not $fs.Count) { continue }
  $fd = $fs[0]
  if ($porDia[$fd] -ge 8) { $r.falta = (@($r.falta, "documento emitido en tanda el $fd") | Where-Object { $_ }) -join ', '; $tanda++; continue }
  if ($fd.Substring(0, 7) -ne $r.mes) { $r.falta = (@($r.falta, "documento del $fd (otro mes)") | Where-Object { $_ }) -join ', '; continue }
  $r.semana = (Lunes (FechaDe $fd)).ToString('yyyy-MM-dd'); $r.falta = (@($r.falta, "semana según documento ($fd)") | Where-Object { $_ }) -join ', '; $porBoleta++
}
# semana estimada: los N° van en orden de venta, así que la venta sin semana toma la del N° más cercano del mismo mes
$conSem = @($filas | Where-Object { $_.semana -and $_.num -match '^\d+$' })
$estimadas = 0
foreach ($r in $filas) {
  if ($r.semana -or $r.num -notmatch '^\d+$') { continue }
  $n0 = [int64]$r.num
  $mejor = $conSem | Where-Object { $_.mes -eq $r.mes } | Sort-Object { [math]::Abs([int64]$_.num - $n0) } | Select-Object -First 1
  if ($mejor -and [math]::Abs([int64]$mejor.num - $n0) -le 6) { $r.semana = $mejor.semana; $r.falta = (@($r.falta) + 'semana estimada' | Where-Object { $_ }) -join ', '; $estimadas++ }
}
# taller sin venta = pedidos del taller que ninguna venta tomó (ni por su N°, ni corrido, ni por nombre)
$tallerSinVenta = @{}; foreach ($n in $porNum.Keys) { if (-not $vistoNum.ContainsKey($n)) { $tallerSinVenta[$n] = 1 } }

# ---------- 5. Libro ----------
$hoy = (Get-Date).ToString('dd-MM-yyyy')
$f0 = New-Object System.Collections.ArrayList
Titulo $f0 "Ventas y pedidos $Anio — planilla de revisión" "Armada el $hoy desde las planillas de ventas, las del taller y la Gestión. Es para corregir antes de subir el histórico a la Gestión."
Sub $f0 'Cómo usarla'
foreach ($t in @(
  '1. «Pedidos»: una fila por venta. Corrige directo en la celda (nombre, celular, producto, montos). La columna «Falta» dice qué le falta a cada fila.',
  '2. No cambies la columna «Fuente»: dice de qué archivo, hoja y fila salió el dato, para poder rastrearlo.',
  '3. Si una venta no está, agrégala al final con su N°. Si una fila sobra (duplicada, no era venta), escribe BORRAR en «Corrección».',
  '4. «Piezas taller»: el detalle de producción (madera, medidas, canto, acabado) de cada pedido, una fila por pieza.',
  '5. «Taller sin venta»: pedidos que el taller fabricó y que no aparecen en la planilla de ventas. Son ventas que faltan o números mal puestos.',
  '6. «Semana a semana» y «Qué falta» se calculan con lo que hay hoy; no hace falta tocarlas.')) { Nota $f0 $t }
[void]$f0.Add(@())
Sub $f0 'De dónde sale cada época'
$solo24 = @(
  "2024 tiene menos fuentes que 2025-2026. Ventas sep-dic: VENTAS CASA ZARU 2024 .xlsx (sin fecha, contacto ni documento; abonos solo en noviembre).",
  "Ene-ago 2024 no tiene planilla de ventas: cada pedido del taller (PEDIDOS CASA ZARU TALLER 2024.xlsx) se convirtió en una venta ($deTaller pedidos). Antes de junio el taller no anotaba N° ni apellido: se agrupó por comprador y semana. Corrige el nombre completo si lo sabes.",
  "Valor de esos pedidos: la venta anotada en el taller; si no había, el precio estimado de las piezas (fórmula del taller o costo de Cristián × la razón precio/costo del mes). $estimadoTaller pedidos quedaron con «valor estimado desde el taller».",
  'Las ventas de 2024 no anotan el folio de la boleta, así que la fecha de Wasabil no se puede usar para la semana.')
$general = @(
  'Ventas ene-jun 2025: VENTAS CASA ZARU 2024 .xlsx · jul-sep 2025: VENTAS CASA ZARU 2025 (1).xlsx · oct 2025-ago 2026: VENTAS GENERAL 2025 - 2026 (4).xlsx · sep 2026 en adelante: la Gestión.',
  "May-ago 2026 está en la planilla y en la Gestión: manda la planilla y la Gestión completa lo que falta (fecha, producto, contacto). Filas completadas así: $completados.",
  'Taller ene-jul 2025: PEDIDOS CASA ZARU TALLER 2024.xlsx · jul 2025-abr 2026: PEDIDOS CASA ZARU (2).xlsx (hojas semanales + «GENERAL DICIEMBRE» + «ENERO TODOS», que llega al pedido 447) · desde el #1447 (may 2026): Producción de la Gestión.',
  "Entre marzo y junio 2025 la planilla de ventas y la del taller tienen los números corridos 1 a 3. Cuando el nombre calza con un N° vecino del taller se usó ese y «Falta» dice «en el taller es el N° …» ($corridos casos): hay que decidir cuál número queda.",
  'Si «Falta» dice «taller dice …», el mismo N° aparece con otro nombre en el taller y no se encontró el nombre en los números vecinos.',
  "Las piezas repetidas entre la hoja semanal y las generales se cuentan una vez ($dupl repetidas descartadas). Las ventas sin N° se cruzaron con el taller por nombre cuando había un único candidato ($cruceNombre casos).",
  "Ago-sep 2025: fecha, correo, celular y documento salen de las hojas AGOSTO y SEPTIEMBRE 2025 de VENTAS GENERAL (columnas ocultas), cruzadas por nombre ($deVG ventas). Si el valor no coincide con VENTAS CASA ZARU 2025, «Falta» muestra el de VENTAS GENERAL ($difVG casos).",
  "PIXEL VENTAS.xlsx (carga offline a Meta): $dePixel ventas cruzadas por nombre en el mismo mes o el vecino; dio la fecha exacta a $fechaPixel que no la tenían y completó correo y celular donde faltaban.",
  "Pagos: las ventas sin abonos se buscaron en las cartolas BCI 7175 (transferencias recibidas a nombre del cliente, de un mes antes a dos después). Se encontraron en $deBCI ventas por $([int64]$montoBCI | % { $_.ToString('N0', [Globalization.CultureInfo]'es-CL') }) pesos; «Falta» dice qué transferencias. Pagos con tarjeta (Transbank) o Mercado Pago llegan en lote y no se pueden asignar así.",
  "Mercado Pago: $deMP ventas sin abonos tomaron pagos de mercadopago-cobros.csv por `$$(([int64]$montoMP).ToString('N0', [Globalization.CultureInfo]'es-CL')) (marcado para revisar).",
  "Contactos de Shopify: $deShopify ventas completaron correo o celular con el cliente de Shopify del mismo nombre (marcado para revisar).",
  "Dic 2025 - abr 2026 no traen fecha de venta: la semana sale del día de la boleta o factura en Wasabil ($porBoleta casos, «semana según documento»). Si el documento salió en una tanda de regularización (8+ el mismo día) o en otro mes, no se usa ($tanda en tanda).",
  "Semana: la del día de venta o la que anotó la planilla/el taller. Cuando no había, se tomó la del N° de pedido más cercano del mismo mes ($estimadas casos, «Falta» dice «semana estimada»).",
  "Correcciones revisadas a mano (correcciones-taller-2025-2026.csv): $corrAplicadas pedidos del taller resueltos. $corrVentas ventas que no estaban en ninguna planilla se agregaron desde el taller; $corrNo pedidos no eran venta (reposición o pieza repetida). «Falta» dice «corrección: …» en cada fila tocada.",
  'Montos: valor del producto con IVA según la planilla; «Total» incluye envío cuando la planilla lo traía. Vacío = la planilla no lo tenía, no es cero.',
  "Respaldo de Gestión usado: $($resp.Name).")
$comunes = @($general | Where-Object { $_ -match '^(PIXEL|Pagos|Mercado Pago|Contactos de Shopify|Semana:|Montos)' })
foreach ($t in $(if ($modo24) { $solo24 + $comunes } else { $general })) { Nota $f0 $t }
Hoja 'Léeme' $f0 @(150) 0

$cols = 'Año', 'Mes', 'Semana (lunes)', 'N° pedido', 'Fecha', 'Cliente', 'Celular', 'Correo', 'Producto', 'Detalle taller', 'm²', 'Valor producto', 'Envío', 'Total', 'Pagado', 'Pendiente', 'Medio de pago', 'Documento', 'Vendedor', 'Cómo llegó', 'Tipo', 'Estado', 'Falta', 'Corrección', 'Fuente'
$f1 = New-Object System.Collections.ArrayList
[void]$f1.Add(@($cols | ForEach-Object { C $_ 1 }))
foreach ($r in $filas) {
  $numC = if ($r.numVia) { C $r.num 10 } else { C $r.num }
  [void]$f1.Add(@((C $r.anio), (C $r.mes), (C $r.semana), $numC, (C $r.fecha), (C $r.cliente), (C $r.celular), (C $r.correo), (C $r.producto), (C $r.detalle),
    $(if ($r.m2) { C ([double][math]::Round($r.m2, 3)) 8 } else { C '' }), (C $r.valor 2), (C $r.envio 2), (C $r.total 2), (C $r.abonos 2), (C $r.pendiente 2),
    (C $r.medio), (C $r.doc), (C $r.vendedor), (C $r.como), (C $r.tipo), (C $r.estado), $(if ($r.falta) { C $r.falta 10 } else { C '' }), (C ''), (C $r.fuente 6)))
}
Hoja 'Pedidos' $f1 @(6, 9, 12, 9, 11, 26, 14, 26, 26, 50, 7, 13, 11, 13, 13, 12, 14, 16, 11, 14, 10, 12, 30, 16, 50) 1

$f2 = New-Object System.Collections.ArrayList
[void]$f2.Add(@('N° pedido', 'Semana (lunes)', 'Comprador', 'Producto', 'Cant.', 'Madera', 'Medidas (cm)', 'Canto', 'Acabado', 'Espesor', 'm²', 'Venta (taller)', 'Envío / día', 'Observación', 'Hoja(s)', 'Archivo' | ForEach-Object { C $_ 1 }))
foreach ($p in ($piezasU | Sort-Object @{ e = { $_.semana } }, @{ e = { [int64]("0" + $_.num) } })) {
  [void]$f2.Add(@((C $p.num), (C $p.semana), (C $p.comprador), (C $p.producto), (C $p.cantidad), (C $p.madera), (C $p.medidas), (C $p.canto), (C $p.acabado), (C $p.espesor),
    $(if ($null -ne $p.m2) { C ([double][math]::Round($p.m2, 3)) 8 } else { C '' }), (C $p.venta 2), (C $p.envio), (C $p.obs), (C $p.hojas 6), (C $p.archivo 6)))
}
Hoja 'Piezas taller' $f2 @(9, 12, 24, 22, 6, 14, 14, 10, 14, 8, 8, 13, 14, 30, 30, 30) 1

$f3 = New-Object System.Collections.ArrayList
[void]$f3.Add(@('N° pedido', 'Semana (lunes)', 'Comprador', 'Productos', 'Piezas', 'm²', 'Venta según taller' | ForEach-Object { C $_ 1 }))
foreach ($n in ($tallerSinVenta.Keys | Sort-Object { [int64]$_ })) {
  $ps = @($porNum[$n]); $m2 = ($ps | Where-Object { $null -ne $_.m2 } | Measure-Object m2 -Sum).Sum; $vt = ($ps | Where-Object { $null -ne $_.venta } | Measure-Object venta -Sum).Sum
  [void]$f3.Add(@((C $n), (C $ps[0].semana), (C $ps[0].comprador), (C (($ps.producto | Where-Object { $_ } | Select-Object -Unique) -join ', ')), (C $ps.Count),
    $(if ($m2) { C ([double][math]::Round($m2, 3)) 8 } else { C '' }), $(if ($vt) { C $vt 2 } else { C '' })))
}
Hoja 'Taller sin venta' $f3 @(9, 12, 26, 40, 7, 8, 14) 1

$f4 = New-Object System.Collections.ArrayList
[void]$f4.Add(@('Semana (lunes)', 'Mes', 'Ventas', 'Valor producto', 'Total', 'Pagado', 'm² (taller)' | ForEach-Object { C $_ 1 }))
foreach ($g in ($filas | Where-Object { $_.tipo -eq 'VENTA' } | Group-Object { if ($_.semana) { $_.semana } else { 'sin semana · ' + $_.mes } } | Sort-Object Name)) {
  $gr = $g.Group
  [void]$f4.Add(@((C $g.Name), (C $gr[0].mes), (C $gr.Count), (C ([double]($gr | Where-Object { $null -ne $_.valor } | Measure-Object valor -Sum).Sum) 2),
    (C ([double]($gr | Where-Object { $null -ne $_.total } | Measure-Object total -Sum).Sum) 2), (C ([double]($gr | Where-Object { $null -ne $_.abonos } | Measure-Object abonos -Sum).Sum) 2),
    (C ([double][math]::Round(($gr | Where-Object { $_.m2 } | Measure-Object m2 -Sum).Sum, 3)) 8)))
}
Hoja 'Semana a semana' $f4 @(22, 9, 8, 15, 15, 15, 11) 1

$f5 = New-Object System.Collections.ArrayList
[void]$f5.Add(@('Mes', 'Filas', 'Sin N°', 'Sin fecha', 'Sin producto', 'Sin detalle taller', 'Sin celular', 'Sin correo', 'Sin pagos', 'N° corrido vs taller', 'N° con otro nombre en taller', 'Taller sin venta' | ForEach-Object { C $_ 1 }))
$tsvMes = @{}; foreach ($n in $tallerSinVenta.Keys) { $s = $porNum[$n][0].semana; if ($s) { $m = $s.Substring(0, 7); $tsvMes[$m] = 1 + [int]$tsvMes[$m] } }
foreach ($g in ($filas | Group-Object mes | Sort-Object Name)) {
  $gr = $g.Group; function Cu($t) { @($gr | Where-Object { $_.falta -match [regex]::Escape($t) }).Count }
  [void]$f5.Add(@((C $g.Name), (C $gr.Count), (C (@($gr | Where-Object { -not $_.num -or $_.numVia }).Count)), (C (Cu 'fecha')), (C (Cu 'producto')), (C (Cu 'detalle taller')),
    (C (Cu 'celular')), (C (Cu 'correo')), (C (Cu 'pagos')), (C (Cu 'en el taller es')), (C (Cu 'taller dice')), (C ([int]$tsvMes[$g.Name]))))
}
Hoja 'Qué falta' $f5 @(9, 7, 8, 9, 12, 15, 11, 10, 10, 13, 15, 15) 1

$nombre = "Ventas y pedidos $Anio (para revisar).xlsx"
GuardarXlsx (Join-Path $Hist $nombre)
if (-not $SinDrive) { Copy-Item -LiteralPath (Join-Path $Hist $nombre) -Destination (Join-Path $Drive $nombre) -Force }
Write-Output ("Ventas: {0} · piezas taller: {1} (repetidas {2}) · pedidos taller: {3} · taller sin venta: {4} · cruzadas por nombre: {5} · completadas con Gestión: {6}" -f $filas.Count, $piezasU.Count, $dupl, $porNum.Count, $tallerSinVenta.Count, $cruceNombre, $completados)
