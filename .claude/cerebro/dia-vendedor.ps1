# Cerebro Zaru - bloque "El dia del vendedor" de Mi dia (02-12-2026). Junta Cotizador, Gestion y revision de WhatsApp.
# Uso (desde Bash):
#   powershell.exe -NoProfile -ExecutionPolicy Bypass -File .claude/cerebro/dia-vendedor.ps1 -Cotizador <cot.json> -Gestion <ges.json> -Salida <vendedor.json>
# Entradas: los resultados TAL CUAL de sql/cotizador-vendedor.sql y sql/gestion-vendedor.sql.
# Rato activo = tramos con 15 min o menos entre registros del panel y el cotizador, mas 5 min por tramo. No es la jornada.
# Sin datos en el repo (es publico). Solo ASCII: PowerShell 5.1 lee mal los acentos sin BOM.
param(
  [Parameter(Mandatory=$true)][string]$Cotizador,
  [Parameter(Mandatory=$true)][string]$Gestion,
  [Parameter(Mandatory=$true)][string]$Salida,
  [string]$Revision = 'G:\Mi unidad\Casa Zaru\Revision WhatsApp'
)
$ErrorActionPreference = 'Stop'
$utf8 = New-Object System.Text.UTF8Encoding($false)
function Read-Resultado([string]$ruta) {
  $x = [System.IO.File]::ReadAllText($ruta, $utf8)
  # Acepta el JSON limpio o la respuesta completa del MCP, con las comillas escapadas.
  if ($x.Contains('[{\"r\":')) { $x = $x.Replace('\"', '"') }
  $i = $x.IndexOf('[{"r":')
  if ($i -ge 0) { $x = $x.Substring($i, $x.LastIndexOf('}]') + 2 - $i) }
  $o = $x | ConvertFrom-Json; if ($o -is [array]) { $o = $o[0] }
  if ($o.PSObject.Properties.Name -contains 'r') { $o = $o.r }
  return $o
}
function Get-Segundos([string]$t) { return [TimeSpan]::Parse($t).TotalSeconds }
$c = Read-Resultado $Cotizador
$g = Read-Resultado $Gestion
if (-not $c.fecha -or $c.fecha -ne $g.fecha) { throw "Las fechas no calzan: '$($c.fecha)' y '$($g.fecha)'" }
$dia = [string]$c.fecha

$ev = New-Object System.Collections.ArrayList
foreach ($e in @($c.eventos)) { if ($e) { [void]$ev.Add([pscustomobject]@{ s=(Get-Segundos $e.t); k=[string]$e.k }) } }
foreach ($a in @($g.avisos)) { if ($a) { [void]$ev.Add([pscustomobject]@{ s=(Get-Segundos $a); k='a' }) } }
# WhatsApp: respuestas del vendedor que guardo la revision (solo una parte de las que mando).
$corpus = Join-Path $Revision 'corpus-respuestas.jsonl'
if (Test-Path -LiteralPath $corpus) {
  foreach ($l in [System.IO.File]::ReadAllLines($corpus, $utf8)) {
    if (-not $l.Trim()) { continue }
    try { $o = $l | ConvertFrom-Json } catch { continue }
    $hr = [string]$o.hora_respuesta
    if ($o.quien -eq $c.nombre -and $hr.Length -ge 16 -and $hr.StartsWith($dia)) { [void]$ev.Add([pscustomobject]@{ s=(Get-Segundos $hr.Substring(11,5)); k='w' }) }
  }
}
$ev = @($ev | Sort-Object s)
function Get-Cuenta($lista, [string]$k) { return @($lista | Where-Object { $_.k -eq $k }).Count }
$h0 = 9; $h1 = 17
foreach ($e in $ev) { $q = [int][math]::Floor($e.s / 3600); if ($q -lt $h0) { $h0 = $q }; if ($q -gt $h1) { $h1 = $q } }
$horas = @(for ($q = $h0; $q -le $h1; $q++) {
  $de = @($ev | Where-Object { [int][math]::Floor($_.s / 3600) -eq $q })
  [pscustomobject]@{ h=$q; s=(Get-Cuenta $de 's'); c=(Get-Cuenta $de 'c'); w=(Get-Cuenta $de 'w'); a=(Get-Cuenta $de 'a') }
})
# Hueco mas largo entre dos registros seguidos, de cualquier tipo.
$hueco = $null; $mayor = -1
for ($i = 1; $i -lt $ev.Count; $i++) {
  $x = $ev[$i].s - $ev[$i-1].s
  if ($x -gt $mayor) { $mayor = $x; $hueco = [pscustomobject]@{ de=[TimeSpan]::FromSeconds($ev[$i-1].s).ToString('hh\:mm'); a=[TimeSpan]::FromSeconds($ev[$i].s).ToString('hh\:mm'); min=[int][math]::Round($x / 60) } }
}
$pc = @($ev | Where-Object { $_.k -eq 's' -or $_.k -eq 'c' })
$activo = $null
if ($pc.Count) {
  $seg = 0; $tramos = 1
  for ($i = 1; $i -lt $pc.Count; $i++) { $x = $pc[$i].s - $pc[$i-1].s; if ($x -le 900) { $seg += $x } else { $tramos++ } }
  $activo = [int]([math]::Round($seg / 60) + 5 * $tramos)
}
# Conteos del dia: los deja la primera revision de la manana siguiente; si faltan, publicar-whatsapp.ps1 los completa.
$wa = $null; $csv = Join-Path $Revision 'conteos-diarios.csv'
if (Test-Path -LiteralPath $csv) {
  $f = Import-Csv -LiteralPath $csv -Encoding UTF8 | Where-Object { $_.dia -eq $dia } | Select-Object -Last 1
  if ($f) { $wa = [pscustomobject]@{ chats=$f.chats; sin_responder=$f.sin_responder; mediana_espera_min=$f.mediana_espera_min } }
}
$r = [pscustomobject]@{
  fecha=$dia; nombre=$c.nombre; horas=$horas
  seguimientos=(Get-Cuenta $ev 's'); meta=$c.meta; cotizaciones=(Get-Cuenta $ev 'c'); clientes=$c.clientes
  avisos=(Get-Cuenta $ev 'a'); avisos_sin_autor=$g.avisos_sin_autor; respuestas_wa=(Get-Cuenta $ev 'w')
  whatsapp=$wa; primer_contacto_n=$c.primer_contacto_n; primer_contacto_horas=$c.primer_contacto_horas
  ventas_n=$g.ventas_n; ventas_monto=$g.ventas_monto; hueco=$hueco; activo_min=$activo
}
[System.IO.File]::WriteAllText($Salida, ($r | ConvertTo-Json -Depth 6), $utf8)
Write-Output "OK $Salida dia=$dia registros=$($ev.Count) activo=$activo"
